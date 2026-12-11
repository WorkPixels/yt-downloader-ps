import base64
import hashlib
import json
import os
import socket
import struct
import subprocess
import sys
import time
import urllib.parse
import urllib.request


def find_browser():
    local_app = os.environ.get("LOCALAPPDATA", "")
    candidates = [
        r"C:\Program Files\Google\Chrome\Application\chrome.exe",
        r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
        os.path.join(local_app, r"Google\Chrome\Application\chrome.exe"),
        r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
        r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
    ]
    for path in candidates:
        if path and os.path.isfile(path):
            return path
    return None


def find_free_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class SimpleWebSocket:
    def __init__(self, ws_url):
        parsed = urllib.parse.urlparse(ws_url)
        host = parsed.hostname or "127.0.0.1"
        port = parsed.port or 80
        path = parsed.path or "/"
        if parsed.query:
            path += "?" + parsed.query

        self.sock = socket.create_connection((host, port), timeout=10)
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        req = (
            f"GET {path} HTTP/1.1\r\n"
            f"Host: {host}:{port}\r\n"
            f"Upgrade: websocket\r\n"
            f"Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\n"
            f"Sec-WebSocket-Version: 13\r\n\r\n"
        )
        self.sock.sendall(req.encode("ascii"))

        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise RuntimeError("WebSocket handshake failed")
            buf += chunk

        header = buf.split(b"\r\n\r\n", 1)[0].decode("latin-1")
        if "101" not in header.splitlines()[0]:
            raise RuntimeError(f"Unexpected WebSocket response: {header.splitlines()[0]}")

    def _recv_exact(self, n):
        data = bytearray()
        while len(data) < n:
            chunk = self.sock.recv(n - len(data))
            if not chunk:
                raise EOFError("WebSocket closed")
            data.extend(chunk)
        return bytes(data)

    def send_text(self, text):
        payload = text.encode("utf-8")
        header = bytearray([0x81])
        length = len(payload)
        if length < 126:
            header.append(0x80 | length)
        elif length < 65536:
            header.append(0x80 | 126)
            header.extend(struct.pack("!H", length))
        else:
            header.append(0x80 | 127)
            header.extend(struct.pack("!Q", length))

        mask = os.urandom(4)
        header.extend(mask)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        self.sock.sendall(bytes(header) + masked)

    def recv_text(self):
        chunks = []
        while True:
            b1, b2 = self._recv_exact(2)
            fin = (b1 & 0x80) != 0
            opcode = b1 & 0x0F
            masked = (b2 & 0x80) != 0
            length = b2 & 0x7F

            if length == 126:
                length = struct.unpack("!H", self._recv_exact(2))[0]
            elif length == 127:
                length = struct.unpack("!Q", self._recv_exact(8))[0]

            mask = self._recv_exact(4) if masked else None
            payload = self._recv_exact(length)
            if masked and mask:
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))

            if opcode == 0x8:  # close
                raise EOFError("WebSocket closed by remote")
            if opcode == 0x9:  # ping -> pong
                continue
            if opcode in (0x1, 0x0):
                chunks.append(payload)
                if fin:
                    return b"".join(chunks).decode("utf-8")

    def close(self):
        try:
            self.sock.close()
        except Exception:
            pass


def get_ws_debugger_url(port):
    url = f"http://127.0.0.1:{port}/json/version"
    for _ in range(30):
        try:
            with urllib.request.urlopen(url, timeout=2) as resp:
                data = json.loads(resp.read().decode("utf-8"))
                if data.get("webSocketDebuggerUrl"):
                    return data["webSocketDebuggerUrl"]
        except Exception:
            time.sleep(0.3)
    return None


def fetch_cookies(ws, msg_id):
    ws.send_text(json.dumps({"id": msg_id, "method": "Storage.getCookies"}))
    while True:
        raw = ws.recv_text()
        msg = json.loads(raw)
        if msg.get("id") == msg_id:
            return msg.get("result", {}).get("cookies", [])


def write_netscape_cookies(cookies, out_path):
    reddit_cookies = [
        c for c in cookies
        if "reddit.com" in c.get("domain", "").lower() or "redd.it" in c.get("domain", "").lower()
    ]
    if not reddit_cookies:
        return 0

    default_expiry = int(time.time()) + 31536000
    lines = [
        "# Netscape HTTP Cookie File",
        "# Generated by Universal Media Downloader",
        "",
    ]
    for c in reddit_cookies:
        domain = c.get("domain", ".reddit.com")
        include_sub = "TRUE" if domain.startswith(".") else "FALSE"
        path = c.get("path", "/")
        secure = "TRUE" if c.get("secure", False) else "FALSE"
        expires = int(c.get("expires", -1))
        if expires <= 0:
            expires = default_expiry
        name = c.get("name", "")
        value = c.get("value", "")
        if name:
            lines.append(f"{domain}\t{include_sub}\t{path}\t{secure}\t{expires}\t{name}\t{value}")

    with open(out_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    return len(reddit_cookies)


def main():
    if len(sys.argv) < 2:
        print("Usage: reddit_login.py <output_cookies_path>", flush=True)
        sys.exit(2)

    out_path = sys.argv[1]
    browser = find_browser()
    if not browser:
        print("ERROR: Neither Chrome nor Edge was found.", flush=True)
        sys.exit(1)

    port = find_free_port()
    local_app = os.environ.get("LOCALAPPDATA", os.path.expanduser("~"))
    profile_dir = os.path.join(local_app, "UniversalMediaDownloader", "reddit-profile")
    os.makedirs(profile_dir, exist_ok=True)

    cmd = [
        browser,
        f"--user-data-dir={profile_dir}",
        f"--remote-debugging-port={port}",
        "--window-size=520,740",
        "--no-first-run",
        "--no-default-browser-check",
        "--app=https://www.reddit.com/login/",
    ]

    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    ws = None
    try:
        ws_url = get_ws_debugger_url(port)
        if not ws_url:
            print("ERROR: Could not connect to browser debugger.", flush=True)
            sys.exit(1)

        ws = SimpleWebSocket(ws_url)
        msg_id = 1
        while proc.poll() is None:
            try:
                cookies = fetch_cookies(ws, msg_id)
                msg_id += 1
                has_session = any(
                    c.get("name") in ("reddit_session", "token_v2")
                    and "reddit.com" in c.get("domain", "").lower()
                    for c in cookies
                )
                if has_session:
                    time.sleep(2.0)
                    cookies = fetch_cookies(ws, msg_id)
                    count = write_netscape_cookies(cookies, out_path)
                    if count > 0:
                        print(f"SAVED:{count}", flush=True)
                        proc.terminate()
                        sys.exit(0)
            except (EOFError, OSError):
                break
            time.sleep(1.5)

        print("CANCELLED", flush=True)
        sys.exit(1)
    finally:
        if ws:
            ws.close()
        if proc.poll() is None:
            try:
                proc.terminate()
            except Exception:
                pass


if __name__ == "__main__":
    main()
