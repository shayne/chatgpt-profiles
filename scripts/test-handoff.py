"""Run after scripts/build-app on a Mac with ChatGPT installed. No sign-in needed."""

import contextlib
import http.server
import json
import os
from pathlib import Path
import queue
import socket
import subprocess
import tempfile
import threading
import time
import uuid

BRIDGE = Path(__file__).resolve().parents[1] / ".build/ChatGPT Profiles.app/Contents/MacOS/ProfileBridge"
CLI = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"


class HoldTurn(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        # Keep a real turn active until the test closes the local connection.
        self.server.done.wait(30)


class Client:
    def __init__(self, root, home):
        self.process = subprocess.Popen(
            [BRIDGE, CLI, "app-server", "--analytics-default-enabled"],
            env=dict(PATH=os.environ["PATH"], HOME=root, CODEX_HOME=home, CODEX_SQLITE_HOME=root / "a"),
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )
        self.replies = queue.Queue()
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.process.stdout:
            msg = json.loads(line)
            if "id" in msg:
                self.replies.put(msg)

    def call(self, method, request_id=None, **params):
        if request_id is None:
            request_id = f"{method}:{uuid.uuid4()}"
        data = dict(id=request_id, method=method, params=params)
        self.process.stdin.write(json.dumps(data).encode() + b"\n")
        self.process.stdin.flush()
        reply = self.replies.get(timeout=12)
        assert reply["id"] == request_id, reply
        return reply

    def initialize(self):
        self.call("initialize", clientInfo=dict(name="release_test", version="1"),
                  capabilities=dict(experimentalApi=True))["result"]
        self.process.stdin.write(b'{"method":"initialized"}\n')
        self.process.stdin.flush()

    def release(self, thread):
        pid = subprocess.check_output(["pgrep", "-P", str(self.process.pid)], text=True).strip()
        folder = Path(subprocess.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip())
        with socket.socket(socket.AF_UNIX) as client:
            client.settimeout(9)
            client.connect(str(folder / f"chatgpt-profiles-{pid}.sock"))
            client.sendall(uuid.UUID(thread).bytes)
            return client.recv(1)

    def close(self):
        self.process.stdin.close()
        self.process.wait(timeout=15)


def check(root, endpoint):
    profiles = ("a", "b", "c")
    for name in profiles:
        home = root / name
        home.mkdir()
        (home / "config.toml").write_text(
            'model_provider="fixture"\n[model_providers.fixture]\nname="Fixture"\n'
            f'base_url="{endpoint}/v1"\nwire_api="responses"\n'
        )
    for name in ("sessions", "thread-writer-locks"):
        (root / "a" / name).mkdir()
        for profile in profiles[1:]:
            (root / profile / name).symlink_to(root / "a" / name)

    with contextlib.ExitStack() as stack:
        a, b, c = [stack.enter_context(contextlib.closing(Client(root, root / i))) for i in profiles]
        a.initialize()
        b.initialize()
        c.initialize()
        idle, busy = [a.call("thread/start", cwd=str(root))["result"]["thread"]["id"] for _ in range(2)]
        a.call("thread/inject_items", threadId=idle, items=[
            dict(type="message", role="user", content=[dict(type="input_text", text="handoff fixture")])
        ])["result"]
        turn = a.call("turn/start", threadId=busy, input=[dict(type="text", text="hold")])["result"]["turn"]
        try:
            # Background refreshes must never take a thread, even when repeated.
            for request_id in ("__slingshot_backend_notification_thread_resume__1",
                               "__slingshot_backend_notification_thread_resume__2", 42):
                assert "active writer" in c.call("thread/resume", request_id=request_id,
                                                 threadId=idle)["error"]["message"]
            assert "active writer" in b.call("thread/resume", threadId=busy)["error"]["message"]
            assert "active writer" in b.call("thread/resume", threadId=busy)["error"]["message"]
            assert a.release(busy) == b"\x01"
            assert idle in a.call("thread/loaded/list")["result"]["data"]
            # The first foreground open transfers only the idle thread.
            assert b.call("thread/resume", threadId=idle)["result"]["thread"]["id"] == idle
            assert idle not in a.call("thread/loaded/list")["result"]["data"]
            assert c.call("thread/resume", threadId=idle)["result"]["thread"]["id"] == idle
            assert idle not in b.call("thread/loaded/list")["result"]["data"]
            assert a.call("thread/resume", threadId=idle)["result"]["thread"]["id"] == idle
            assert idle not in c.call("thread/loaded/list")["result"]["data"]
            # Manual release still works as a fallback.
            assert a.release(idle) == b"\x00"
            deadline = time.monotonic() + 8
            while idle in a.call("thread/loaded/list")["result"]["data"]:
                assert time.monotonic() < deadline, "Idle thread did not unload"
                time.sleep(0.2)
            assert b.call("thread/resume", threadId=idle)["result"]["thread"]["id"] == idle
            assert a.call("thread/read", threadId=busy)["result"]["thread"]["status"]["type"] == "active"
        finally:
            a.call("turn/interrupt", threadId=busy, turnId=turn["id"])


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory, http.server.ThreadingHTTPServer(("127.0.0.1", 0), HoldTurn) as server:
        server.done = threading.Event()
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            check(Path(directory).resolve(), f"http://127.0.0.1:{server.server_port}")
            print("First-open handoff, background refresh, busy protection and manual release passed.")
        finally:
            server.done.set()
            server.shutdown()
