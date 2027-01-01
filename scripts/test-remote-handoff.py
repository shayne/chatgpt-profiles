# /// script
# requires-python = ">=3.10"
# dependencies = ["aiohttp>=3.10,<4"]
# ///
"""Run after scripts/build-app. Both profiles use disposable homes and a local
fixture for enrollment and WebSocket traffic. No real accounts are needed.
"""

import asyncio
import base64
import contextlib
import datetime
import json
import runpy
import tempfile
import time
import uuid
from pathlib import Path

from aiohttp import web

Client = runpy.run_path(str(Path(__file__).with_name("test-handoff.py")))["Client"]


def segment(d):
    return base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip("=")


def fixture(home, url):
    (home / "config.toml").write_text(
        f"""cli_auth_credentials_store = "file"
chatgpt_base_url = "{url}/backend-api/"
model_provider = "fixture"
[features]
plugins = false
[model_providers.fixture]
name = "Fixture"
base_url = "{url}/v1"
wire_api = "responses"
"""
    )
    aid = f"test-{home.name}"
    claims = {
        "email": aid + "@example.com",
        "exp": int(time.time()) + 3600,
        "https://api.openai.com/auth": dict(
            chatgpt_account_id=aid, chatgpt_user_id=aid, chatgpt_plan_type="plus"
        ),
    }
    (home / "auth.json").write_text(
        json.dumps(
            dict(
                auth_mode="chatgpt",
                tokens=dict(
                    id_token=segment({}) + "." + segment(claims) + ".test",
                    access_token="test-only",
                    refresh_token="test-only",
                    account_id=aid,
                ),
                last_refresh=datetime.datetime.now(datetime.timezone.utc).isoformat(),
            )
        )
    )


class Remote:
    def __init__(self):
        self.q = asyncio.Queue()
        self.ready = asyncio.Event()
        self.seq = 0

    async def handler(self, request):
        if request.headers.get("Upgrade", "").lower() == "websocket":
            self.ws = web.WebSocketResponse()
            await self.ws.prepare(request)
            self.ready.set()
            async for msg in self.ws:
                data = json.loads(msg.data)
                if data["type"] == "server_message" and "id" in data["message"]:
                    await self.q.put(data["message"])
            return self.ws
        if "enroll" in request.path:
            return web.json_response(
                dict(
                    server_id="server-test",
                    environment_id="env-test",
                    remote_control_token="test-only",
                    expires_at="3026-05-22T12:34:56Z",
                )
            )
        if request.path.endswith("/models"):
            return web.json_response(dict(models=[]))
        return web.json_response({}, status=404)

    async def call(self, method, **params):
        rid = f"{method}:{uuid.uuid4()}"
        msg = (
            dict(id=rid, method=method, params=params)
            if method != "initialized"
            else dict(method=method)
        )
        await self.ws.send_json(
            dict(
                type="client_message",
                client_id="client-id",
                stream_id="stream-id",
                seq_id=self.seq,
                message=msg,
            )
        )
        self.seq += 1
        if method == "initialized":
            return
        data = await asyncio.wait_for(self.q.get(), 8)
        assert data["id"] == rid, data
        return data

    async def start(self, client):
        assert "result" in await asyncio.to_thread(
            client.call, "remoteControl/enable", ephemeral=True
        )
        await asyncio.wait_for(self.ready.wait(), 8)
        assert "result" in await self.call(
            "initialize", clientInfo=dict(name="remote-test-client", version="0.1.0")
        )
        await self.call("initialized")
        print("remote connected")


async def wait_unloaded(client, thread):
    for _ in range(25):
        reply = await asyncio.to_thread(client.call, "thread/loaded/list")
        if thread not in reply["result"]["data"]:
            return
        await asyncio.sleep(0.2)
    raise AssertionError("Thread did not unload")


async def main(root):
    remote = Remote()
    app = web.Application()
    app.router.add_route("*", "/{tail:.*}", remote.handler)
    runner = web.AppRunner(app)
    await runner.setup()
    site = web.TCPSite(runner, "127.0.0.1", 0)
    await site.start()
    url = "http://127.0.0.1:" + str(runner.addresses[0][1])
    for name in ("a", "b"):
        home = root / name
        home.mkdir()
        fixture(home, url)
    for name in ("sessions", "thread-writer-locks"):
        (root / "a" / name).mkdir()
        (root / "b" / name).symlink_to(root / "a" / name)

    async def local(client, method, **params):
        return await asyncio.to_thread(client.call, method, **params)

    with contextlib.ExitStack() as stack:
        a, b = [stack.enter_context(contextlib.closing(Client(root, root / i))) for i in ("a", "b")]
        try:
            for client in (a, b):
                await asyncio.to_thread(client.initialize)
            await remote.start(b)
            thread = (await local(a, "thread/start", cwd=str(root)))["result"]["thread"]["id"]
            (
                await local(
                    a,
                    "thread/inject_items",
                    threadId=thread,
                    items=[
                        dict(
                            type="message",
                            role="user",
                            content=[dict(type="input_text", text="handoff fixture")],
                        )
                    ],
                )
            )["result"]

            async def resume():
                return await remote.call("thread/resume", threadId=thread, excludeTurns=True)

            error = await resume()
            assert "active writer" in error["error"]["message"], error
            print("remote sees writer lock")
            assert await asyncio.to_thread(a.release, thread) == bytes([0])
            await wait_unloaded(a, thread)
            assert (await resume())["result"]["thread"]["id"] == thread
            print("host button -> remote passed")
            # Only the remote connection is subscribed. The host cannot release it.
            assert await asyncio.to_thread(b.release, thread) == bytes([4])
            assert (
                "active writer"
                in (await local(a, "thread/resume", threadId=thread))["error"]["message"]
            )
            print("remote-only subscription respected")
            assert (await local(b, "thread/resume", threadId=thread))["result"]["thread"][
                "id"
            ] == thread
            assert await asyncio.to_thread(b.release, thread) == bytes([0])
            await asyncio.sleep(1.5)
            assert thread in (await local(b, "thread/loaded/list"))["result"]["data"]
            print("mixed remote and desktop subscription retained")
            assert (await remote.call("thread/unsubscribe", threadId=thread))["result"][
                "status"
            ] == "unsubscribed"
            await wait_unloaded(b, thread)
            assert (await local(a, "thread/resume", threadId=thread))["result"]["thread"][
                "id"
            ] == thread
            print("remote close -> desktop passed")
        finally:
            if remote.ready.is_set():
                await remote.ws.close()
            await runner.cleanup()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as d:
        asyncio.run(main(Path(d).resolve()))
