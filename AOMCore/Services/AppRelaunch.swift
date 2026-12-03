import Foundation

public enum AppRelaunch {
    public static func arguments(pid: Int32, bundlePath: String) -> [String] {
        // Parameters are positional, never interpolated shell source. Wait for
        // termination cleanup (HID mappings, output route, settings) to finish.
        // 7.27: at most 30 s of waiting, and `--` before the path.
        ["-c", "n=0; while /bin/kill -0 \"$1\" 2>/dev/null && [ $n -lt 300 ]; do /bin/sleep 0.1; n=$((n+1)); done; exec /usr/bin/open -- \"$2\"",
         "aom-relaunch", String(pid), bundlePath]
    }
}
