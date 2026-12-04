#!/usr/bin/env python3
"""Fake provider upstream for light-ai-gateway verification.

Serves the xKiro quota shape on GET /v1/usage, an OpenAI-compatible
/v1/chat/completions (JSON and SSE), a /v1/responses surface (JSON and SSE)
and /v1/models on one loopback listener.
Every request is appended to --log as one JSON line, so a run can prove what
the gateway actually sent upstream.
"""

import argparse
import json
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MODEL = "z-ai/glm-5.3-flash"
USAGE = {
    "plan": "verify",
    "windows": [
        {
            "kind": "short",
            "window_sec": 18000,
            "spent_usd": "0.050000",
            "cap_usd": "2.000000",
            "remaining_usd": "1.950000",
            "resets_in_sec": 3600,
        },
        {
            "kind": "long",
            "window_sec": 604800,
            "spent_usd": "1.000000",
            "cap_usd": "10.000000",
            "remaining_usd": "9.000000",
            "resets_in_sec": 86400,
        },
    ],
    "free_tokens": {"used_today": 1200, "limit_per_day": 10000, "remaining": 8800},
    "wallet": {"balance_usd": "5.000000", "held_usd": "0.000000"},
}
CATALOG = {
    "object": "list",
    "data": [
        {
            "id": MODEL,
            "object": "model",
            "owned_by": "xkiro",
            "context_length": 200000,
            "display_name": "GLM 5.3 Flash (fake)",
        }
    ],
}


def completion():
    return {
        "id": "chatcmpl-verify",
        "object": "chat.completion",
        "created": int(time.time()),
        "model": MODEL,
        "choices": [
            {
                "index": 0,
                "message": {"role": "assistant", "content": "Pong from the fake provider."},
                "finish_reason": "stop",
            }
        ],
        "usage": {"prompt_tokens": 9, "completion_tokens": 5, "total_tokens": 14},
    }


def sse_body() -> bytes:
    chunks = [
        {"id": "chatcmpl-verify", "object": "chat.completion.chunk", "choices": [{"index": 0, "delta": {"role": "assistant"}, "finish_reason": None}]},
        {"id": "chatcmpl-verify", "object": "chat.completion.chunk", "choices": [{"index": 0, "delta": {"content": "Pong from the fake provider."}, "finish_reason": None}]},
        {"id": "chatcmpl-verify", "object": "chat.completion.chunk", "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}]},
        {"id": "chatcmpl-verify", "object": "chat.completion.chunk", "choices": [], "usage": {"prompt_tokens": 9, "completion_tokens": 5, "total_tokens": 14}},
    ]
    out = "".join("data: " + json.dumps(chunk) + "\n\n" for chunk in chunks)
    return (out + "data: [DONE]\n\n").encode()


RESPONSE_ID = "resp_verify"
RESPONSE_USAGE = {
    "input_tokens": 9,
    "output_tokens": 5,
    "total_tokens": 14,
    "input_tokens_details": {"cached_tokens": 2},
    "output_tokens_details": {"reasoning_tokens": 1},
}


def response_body(status: str = "completed", usage=RESPONSE_USAGE) -> dict:
    return {
        "id": RESPONSE_ID,
        "object": "response",
        "created_at": int(time.time()),
        "status": status,
        "model": MODEL,
        "output": [
            {
                "type": "message",
                "id": "msg_verify",
                "role": "assistant",
                "status": "completed",
                "content": [
                    {
                        "type": "output_text",
                        "text": "Pong from the fake provider.",
                        "annotations": [],
                    }
                ],
            }
        ],
        "usage": usage,
    }


def responses_sse_body() -> bytes:
    """The event sequence a streaming Responses call carries.

    The gateway relays these bytes unchanged, so the names and the order are
    part of the payload a proof compares against.
    """
    in_progress = response_body(status="in_progress", usage=None)
    in_progress["output"] = []
    events = [
        ("response.created", {"type": "response.created", "sequence_number": 0, "response": in_progress}),
        (
            "response.output_text.delta",
            {
                "type": "response.output_text.delta",
                "item_id": "msg_verify",
                "output_index": 0,
                "content_index": 0,
                "delta": "Pong from the fake provider.",
                "sequence_number": 1,
            },
        ),
        ("response.completed", {"type": "response.completed", "sequence_number": 2, "response": response_body()}),
    ]
    out = "".join(
        "event: " + name + "\ndata: " + json.dumps(payload) + "\n\n"
        for name, payload in events
    )
    return out.encode()


class Handler(BaseHTTPRequestHandler):
    server_version = "FakeProvider/1.0"

    def log_message(self, fmt, *args):
        sys.stderr.write("fake-upstream: " + (fmt % args) + "\n")

    def record(self, body):
        entry = {
            "ts": time.time(),
            "method": self.command,
            "path": self.path,
            "authorization": self.headers.get("Authorization", ""),
            "body": body,
        }
        with self.server.lock:
            self.server.requests.append(entry)
            with open(self.server.log_path, "a", encoding="utf-8") as log:
                log.write(json.dumps(entry) + "\n")

    def reply(self, status, payload, content_type="application/json"):
        raw = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
        try:
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
        except BrokenPipeError:
            pass

    def do_GET(self):
        self.record(None)
        if self.path == "/v1/usage":
            self.reply(200, USAGE)
        elif self.path == "/v1/models":
            self.reply(200, CATALOG)
        elif self.path == "/__stats":
            with self.server.lock:
                self.reply(200, {"requests": len(self.server.requests)})
        else:
            self.reply(404, {"error": {"message": "not found"}})

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length) if length else b""
        try:
            body = json.loads(raw) if raw else None
        except json.JSONDecodeError:
            body = raw.decode(errors="replace")
        self.record(body)

        if self.path not in ("/v1/chat/completions", "/v1/responses"):
            self.reply(404, {"error": {"message": "not found"}})
            return
        if not self.headers.get("Authorization", "").startswith("Bearer "):
            self.reply(401, {"error": {"message": "missing bearer"}})
            return

        if self.path == "/v1/responses":
            if isinstance(body, dict) and body.get("stream") is True:
                self.reply(200, responses_sse_body(), "text/event-stream")
            else:
                self.reply(200, response_body())
            return

        stream = isinstance(body, dict) and body.get("stream") is True
        if stream:
            self.reply(200, sse_body(), "text/event-stream")
        else:
            self.reply(200, completion())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=0)
    parser.add_argument("--log", required=True)
    parser.add_argument("--ready-file")
    args = parser.parse_args()

    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    server.lock = threading.Lock()
    server.requests = []
    server.log_path = args.log
    port = server.server_address[1]
    if args.ready_file:
        tmp = args.ready_file + ".tmp"
        with open(tmp, "w", encoding="utf-8") as handle:
            json.dump({"url": f"http://127.0.0.1:{port}"}, handle)
        os.replace(tmp, args.ready_file)
    print(f"fake-upstream: listening on http://127.0.0.1:{port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()