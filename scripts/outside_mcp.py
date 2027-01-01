#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
#
# How to test the MCP hub with it: docs/mcp-hub-by-hand.md
"""A stand-in outside MCP server for hand checks of the MCP hub (not part of CI).

  scripts/outside_mcp.py [port]          serves http://localhost:8766/mcp until Ctrl-C
  curl 'localhost:8766/set?delay=6'      each answer waits 6 seconds
  curl 'localhost:8766/set?status=503'   every request fails
  curl 'localhost:8766/set?delay=0&status=0'   as it was
"""
import json, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qsl

STATE = {"delay": 0.0, "status": 0}


def tool(name, text, props=None, **hints):
    return {"name": name, "description": text,
            "inputSchema": {"type": "object", "properties": props or {}, "required": list(props or {})},
            "annotations": hints}


TOOLS = [
    tool("list_issues", "Lists the open issues.", readOnlyHint=True),
    tool("close_issue", "Closes an issue.", {"number": {"type": "integer"}}, readOnlyHint=False),
    tool("delete_everything", "Deletes every issue for good.", destructiveHint=True),
]
INFO = {"name": "stand-in", "version": "1.0.0"}


def result(method, params):
    if method == "server/discover":
        return {"supportedVersions": ["2026-07-28"], "capabilities": {"tools": {}},
                "_meta": {"io.modelcontextprotocol/serverInfo": INFO}}
    if method == "tools/list":
        return {"tools": TOOLS}
    if method == "tools/call":
        said = {"list_issues": "2 open issues: #4 and #7"}.get(params.get("name"), "done")
        return {"content": [{"type": "text", "text": said}], "isError": False}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def reply(self, status, body=b"", kind="application/json"):
        self.send_response(status)
        self.send_header("content-type", kind)
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        url = urlparse(self.path)
        if url.path != "/set":
            return self.reply(405)
        for key, value in parse_qsl(url.query):
            if key in STATE:
                STATE[key] = float(value) if key == "delay" else int(value)
        self.reply(200, (json.dumps(STATE) + "\n").encode())

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("content-length", 0)))
        time.sleep(STATE["delay"])
        if STATE["status"]:
            return self.reply(STATE["status"], b'{"error":"stand-in failure"}')
        message = json.loads(body)
        if "id" not in message:
            return self.reply(202)
        found = result(message.get("method"), message.get("params") or {})
        answer = {"jsonrpc": "2.0", "id": message["id"]}
        if found is None:
            answer["error"] = {"code": -32601, "message": "Method not found"}
        else:
            answer["result"] = found
        self.reply(404 if found is None else 200, json.dumps(answer).encode())


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8766
    print(f"http://localhost:{port}/mcp")
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
