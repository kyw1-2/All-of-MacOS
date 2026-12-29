#!/usr/bin/env python3
"""CI only: a hermetic HTTPS card fixture, never a user's URL or trust store."""

import http.server
import os
from pathlib import Path
import ssl
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parent.parent
HOST = "aom-preview.invalid"


class Preview(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        host = f"{HOST}:{self.server.server_port}"
        if self.headers.get("Host") != host or getattr(self.connection, "observed_sni", None) != HOST:
            self.send_error(400)
            return
        replies = {
            "/first": (302, b""),
            "/page": (200, b"<title>CI fixture</title>"),
            "/bounded": (200, b"A" * 2048),
        }
        if self.path not in replies:
            self.send_error(404)
            return
        self.server.observed.append(self.path)
        code, body = replies[self.path]
        self.send_response(code)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        if code == 302:
            self.send_header("Location", "/page")
        self.end_headers()
        self.wfile.write(body)


def run():
    if os.environ.get("GITHUB_ACTIONS") != "true":
        raise SystemExit("The preview transport fixture is CI-only")
    with tempfile.TemporaryDirectory(prefix="aom-preview-tls-") as temp:
        temp = Path(temp)
        # The fixture keys never leave this temporary directory or enter a keychain.
        opts = dict(cwd=temp, check=True, timeout=20, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        (temp / "fixture.cnf").write_text("""[req]
prompt=no
distinguished_name=dn
x509_extensions=root
[dn]
CN=AOM disposable preview root
[root]
basicConstraints=critical,CA:TRUE,pathlen:0
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
[leaf]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:aom-preview.invalid
authorityKeyIdentifier=keyid
""")
        openssl = "/usr/bin/openssl"
        subprocess.run([openssl, "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes",
                        "-days", "2", "-config", "fixture.cnf", "-keyout", "ca.key", "-out", "ca.pem"], **opts)
        subprocess.run([openssl, "req", "-new", "-newkey", "rsa:2048", "-sha256", "-nodes",
                        "-subj", f"/CN={HOST}", "-keyout", "leaf.key", "-out", "leaf.csr"], **opts)
        subprocess.run([openssl, "x509", "-req", "-in", "leaf.csr", "-CA", "ca.pem", "-CAkey", "ca.key",
                        "-set_serial", "2", "-days", "2", "-sha256", "-extfile", "fixture.cnf",
                        "-extensions", "leaf", "-out", "leaf.pem"], **opts)
        probe = temp / "preview-tls-probe"
        subprocess.run(["/usr/bin/xcrun", "--sdk", "macosx", "clang", "-fobjc-arc",
                        "-I", str(ROOT / "AOMMenuBarNative/include"),
                        str(ROOT / "scripts/fixtures/preview-tls-probe.m"),
                        "-framework", "Foundation", "-lcurl", "-o", str(probe)],
                       cwd=temp, check=True, timeout=40)

        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        # Specifically exercise the TLS 1.2 PFS cipher policy on the runner's
        # real system libcurl. Nothing relaxes the shipping identity checks.
        ctx.minimum_version = ctx.maximum_version = ssl.TLSVersion.TLSv1_2
        ctx.set_ciphers("ECDHE-RSA-AES128-GCM-SHA256")
        ctx.load_cert_chain(temp / "leaf.pem", temp / "leaf.key")

        def observe_sni(connection, server_name, unused_context):
            connection.observed_sni = server_name

        ctx.set_servername_callback(observe_sni)
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Preview) as server:
            server.observed = []
            server.socket = ctx.wrap_socket(server.socket, server_side=True)
            background = threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
            background.start()
            try:
                subprocess.run([str(probe), str(server.server_port), str(temp / "ca.pem")],
                               check=True, cwd=temp, timeout=25,
                               env={"PATH": "/usr/bin:/bin", "HOME": str(temp), "TMPDIR": str(temp)})
                if server.observed != ["/first", "/page", "/bounded"]:
                    raise SystemExit("The authenticated SNI/Host request sequence did not match")
            finally:
                server.shutdown()
                background.join(timeout=1)
    print("System libcurl preview: trusted private fixture, expected SNI/Host, exact redirect/body/bounds; wrong host/root rejected.")


if __name__ == "__main__":
    run()
