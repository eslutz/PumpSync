"""Capture a native simulator display when the listing UI test requests a frame."""

import os
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread


def main(device_id, display, test_command):
    class ScreenshotHandler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path != "/screenshot":
                self.send_error(404)
                return

            try:
                with TemporaryDirectory() as directory:
                    frame = Path(directory) / "screenshot.png"
                    subprocess.run(
                        ["xcrun", "simctl", "io", device_id, "screenshot",
                         f"--display={display}", "--mask=ignored", str(frame)],
                        check=True,
                        timeout=15,
                    )
                    png = frame.read_bytes()
            except (subprocess.SubprocessError, OSError) as error:
                self.send_error(500, "Could not capture the simulator display", str(error))
                return

            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Content-Length", str(len(png)))
            self.end_headers()
            self.wfile.write(png)

    with HTTPServer(("127.0.0.1", 0), ScreenshotHandler) as server:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        url = f"http://127.0.0.1:{server.server_port}/screenshot"
        try:
            return subprocess.call(
                test_command,
                env={**os.environ, "TEST_RUNNER_PUMPSYNC_LISTING_SCREENSHOT_URL": url},
            )
        finally:
            server.shutdown()
            thread.join()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2], sys.argv[3:]))
