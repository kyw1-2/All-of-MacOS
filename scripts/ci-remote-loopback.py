#!/usr/bin/env python3
"""CI-only: actual AOMCore client IO against inert numeric loopback listeners."""

import argparse
import base64
import contextlib
import http.server
import importlib.util
import time

import os
from pathlib import Path
import plistlib
import secrets
import signal
import socket
import subprocess
import sys
import threading
from urllib.parse import parse_qs, urlsplit


class Fixture(http.server.BaseHTTPRequestHandler):
    def setup(self):
        self.request.settimeout(3)
        super().setup()

    def log_message(self, *args):
        pass  # No request paths, headers, credentials, or peer addresses.

    def reply(self, code, body=b""):
        self.send_response_only(code)
        self.send_header("Content-Type", "application/xml")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def do_PROPFIND(self):
        expected = "Basic " + base64.b64encode(b"ci-fixture:ci-fixture-value").decode("ascii")
        folder = f"/dav/{self.server.nonce}/"
        if (self.path != folder or self.headers.get("Authorization") != expected
                or self.headers.get("Depth") != "1"):
            self.reply(400)
            return
        length = self.headers.get("Content-Length", "")
        if not length.isdecimal() or not 1 <= int(length) <= 4096:
            self.reply(400)
            return
        self.rfile.read(int(length))
        self.server.checked.append("WebDAV")
        self.reply(207, (
            '<d:multistatus xmlns:d="DAV:"><d:response>'
            f'<d:href>{folder}</d:href>'
            '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>'
            '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response><d:response>'
            f'<d:href>{folder}smoke.txt</d:href>'
            '<d:propstat><d:prop><d:resourcetype/><d:getcontentlength>5</d:getcontentlength></d:prop>'
            '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>'
        ).encode("ascii"))

    def do_GET(self):
        url = urlsplit(self.path)
        auth = self.headers.get("Authorization", "")
        if (url.path != f"/fixture-{self.server.nonce}" or
                parse_qs(url.query, keep_blank_values=True) != {"list-type": ["2"], "delimiter": ["/"], "prefix": [""]} or
                not auth.startswith("AWS4-HMAC-SHA256 Credential=ci-fixture-key/") or
                ", SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=" not in auth):
            self.reply(400)
            return
        self.server.checked.append("S3")
        self.reply(200, b'<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">'
                   b'<IsTruncated>false</IsTruncated><Contents><Key>smoke.txt</Key><Size>5</Size></Contents></ListBucketResult>')


class IPv6Loopback(http.server.ThreadingHTTPServer):
    address_family = socket.AF_INET6

    def server_bind(self):
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
        super().server_bind()


@contextlib.contextmanager
def serve(server_type, address, nonce):
    with server_type((address, 0), Fixture) as server:
        server.nonce, server.checked = nonce, []
        thread = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.1}, daemon=True)
        thread.start()
        try:
            yield server
        finally:
            server.shutdown()
            thread.join(timeout=1)


def check_plist():
    with Path("AllOfMacOS/App/Info.plist").open("rb") as handle:
        ats = plistlib.load(handle)["NSAppTransportSecurity"]
    exceptions = ats["NSExceptionDomains"]
    if (set(ats) != {"NSExceptionDomains"} or set(exceptions) != {"127.0.0.0/8", "::1"}
            or any(set(v) != {"NSExceptionAllowsInsecureHTTPLoads"}
                   or v["NSExceptionAllowsInsecureHTTPLoads"] is not True for v in exceptions.values())):
        raise SystemExit("Packaged ATS policy must grant only the two numeric loopback exceptions")


def main():
    if os.environ.get("GITHUB_ACTIONS") != "true":
        raise SystemExit("The loopback smoke test runs only on CI")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, required=True)
    jobs = parser.parse_args().jobs
    if not 1 <= jobs <= 256:
        parser.error("Unexpected compiler job count")
    check_plist()
    # Exercise the shipping TLS transfer against a fixture-only CA before
    # compiling the suite. Never change a keychain or use real clipboard data.
    subprocess.run([sys.executable, "-I", "-B", str(Path(__file__).with_name("ci-preview-tls.py"))],
                   check=True, timeout=120)
    nonce = secrets.token_hex(8)
    with serve(http.server.ThreadingHTTPServer, "127.0.0.1", nonce) as ipv4, serve(IPv6Loopback, "::1", nonce) as ipv6:
        # Preserve package-resolution settings; the clients themselves
        # disable proxies for every numeric HTTP loopback request.
        env = os.environ.copy()
        env.update(AOM_TEST_REMOTE_LOOPBACK_V4=str(ipv4.server_port),
                   AOM_TEST_REMOTE_LOOPBACK_V6=str(ipv6.server_port), AOM_TEST_REMOTE_LOOPBACK_NONCE=nonce)
        args = ["swift", "test", "-j", str(jobs)]
        if os.environ.get("AOM_CI_COVERAGE") == "1":
            args += ["--enable-code-coverage", "--scratch-path", str(Path(os.environ["RUNNER_TEMP"]) / "coverage-spm")]
        spec = importlib.util.spec_from_file_location("suite_report", Path(__file__).with_name("ci-suite-report.py"))
        reporter = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(reporter)
        report = reporter.SuiteReport()
        # The log is streamed even when the suite hangs; no auto-retry.
        with subprocess.Popen(args, env=env, start_new_session=True, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, errors="replace", bufsize=1) as run:
            reader = threading.Thread(target=report.read, args=(run.stdout,), daemon=True)
            reader.start()
            start = time.monotonic()
            budget_failure = None
            coverage = env.get("AOM_CI_COVERAGE") == "1"
            try:
                while True:
                    try:
                        status = run.wait(timeout=2)
                        break
                    except subprocess.TimeoutExpired:
                        slow = report.over_budget(180)
                        deadline = report.coverage_budget(start) if coverage else start + 25 * 60
                        if slow or time.monotonic() >= deadline:
                            budget_failure = slow or "whole-suite budget"
                            break
            finally:
                if run.poll() is None:
                    with contextlib.suppress(ProcessLookupError):
                        os.killpg(run.pid, signal.SIGKILL)
                    run.wait(timeout=5)
                reader.join(timeout=10)
        if reader.is_alive() or budget_failure:
            report.summary(strict=False)
            raise SystemExit(f"Regression watchdog: {budget_failure}" if budget_failure else "Regression log did not close")
        # Preserve the original compiler/XCTest failure while still reporting
        # any parseable failing, slow and skipped cases already observed.
        report.summary(strict=(status == 0))
        if status != 0:
            raise SystemExit(status)
        if any(set(server.checked) != {"S3", "WebDAV"} for server in (ipv4, ipv6)):
            raise SystemExit("Missing successful WebDAV/S3 fixture observations for IPv4 or IPv6")
    print("IPv4/IPv6 loopback HTTP passed with live AOMCore WebDAV/S3 clients.")
    print("Production Info.plist exceptions checked separately; this SwiftPM host does not prove bundled ATS behavior.")


if __name__ == "__main__":
    main()
