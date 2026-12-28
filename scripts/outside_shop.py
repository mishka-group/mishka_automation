#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
#
# How to test the MCP hub with it: docs/mcp-hub-by-hand.md
"""A stand-in service with an OpenAPI file, for hand checks of the MCP hub (not part of CI).

  scripts/outside_shop.py [port]      serves http://localhost:8767 until Ctrl-C

In "Add a server" > "An API as tools":
  address                       http://localhost:8767/v2
  address of the OpenAPI file   http://localhost:8767/openapi.json       (7 operations, 6 are tools)
                                http://localhost:8767/openapi-long.json  (800, pick them)
  one shared key                header X-API-Key, value test-key-8767

  curl 'localhost:8767/set?paid=1'       "Creates an order" says it also pays: a waiting card is stale
  curl 'localhost:8767/set?gone=1'       "Creates an order" leaves the file: a workflow waits for it
  curl 'localhost:8767/set?delay=6'      each answer waits 6 seconds
  curl 'localhost:8767/set?status=500'   every call fails; the file still answers
  curl 'localhost:8767/set?refuse=1'     the key is refused (401)
  curl 'localhost:8767/set?reset=1'      all as it was, orders and counts too
  curl 'localhost:8767/seen'             what arrived: calls, POSTs, and whether a key came with the file
"""
import copy, hashlib, json, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, parse_qsl, unquote, urlparse

KEY = "test-key-8767"
LOCK = threading.Lock()
PRODUCTS = [
    {"sku": "mug-1", "name": "Blue mug", "price": 12.5, "stock": 40},
    {"sku": "tee-2", "name": "Grey T-shirt", "price": 24.0, "stock": 7},
    {"sku": "bag-3", "name": "Canvas bag", "price": 18.0, "stock": 0},
]
ORDERS = [
    {"id": 1, "sku": "mug-1", "quantity": 2, "state": "open"},
    {"id": 2, "sku": "tee-2", "quantity": 1, "state": "sent"},
    {"id": 3, "sku": "bag-3", "quantity": 5, "state": "open"},
]
FRESH = {"delay": 0.0, "status": 0, "refuse": 0, "paid": 0, "gone": 0}
STATE, SEEN, SHOP = {}, {}, {}


def reset():
    STATE.update(FRESH)
    SEEN.update({"calls": 0, "posts": 0, "file_reads": 0, "file_reads_with_a_key": 0})
    SHOP.update({"orders": copy.deepcopy(ORDERS), "next": 4})


def param(name, place, schema, text, required=False):
    return {"name": name, "in": place, "required": required or place == "path",
            "description": text, "schema": schema}


def operation(name, summary, tag, params=(), **more):
    return {"operationId": name, "summary": summary, "tags": [tag], "parameters": list(params),
            "responses": {"200": {"description": "OK"}}, **more}


def document(paths):
    return {"openapi": "3.1.0", "info": {"title": "Stand-in shop", "version": "2.0"},
            "servers": [{"url": "/v2"}], "security": [{"key": []}], "paths": paths,
            "components": {
                "securitySchemes": {"key": {"type": "apiKey", "in": "header", "name": "X-API-Key"}},
                "schemas": {"NewOrder": {
                    "type": "object", "required": ["sku"],
                    "properties": {
                        "sku": {"type": "string", "description": "The product's number, such as mug-1."},
                        "quantity": {"type": "integer", "minimum": 1, "default": 1}}}}}}


def short():
    order_id = param("id", "path", {"type": "integer"}, "The order's number.")
    orders = {"get": operation("listOrders", "Lists the orders", "orders", [
        param("state", "query", {"type": "string", "enum": ["open", "sent"]}, "Only orders in this state.")])}
    if not STATE["gone"]:
        summary = "Creates an order and pays it at once" if STATE["paid"] else "Creates an order"
        orders["post"] = operation("createOrder", summary, "orders", requestBody={
            "required": True,
            "content": {"application/json": {"schema": {"$ref": "#/components/schemas/NewOrder"}}}})
    return document({
        "/orders": orders,
        "/orders/{id}": {
            "get": operation("readOrder", "Reads one order", "orders", [order_id]),
            "delete": operation("removeOrder", "Removes an order", "orders", [order_id])},
        "/products": {"get": operation("findProducts", "Finds products", "products", [
            param("q", "query", {"type": "string"}, "A word of the name.")])},
        "/products/{sku}": {"get": operation("readProduct", "Reads one product", "products", [
            param("sku", "path", {"type": "string"}, "The product's number.")])},
        "/products/{sku}/picture": {"put": operation(
            "putPicture", "Sets a product's picture (a file, so it is no tool)", "products",
            [param("sku", "path", {"type": "string"}, "The product's number.")],
            requestBody={"required": True, "content": {"image/png": {}}})}})


def long():
    tags = ["shelves", "boxes", "labels", "trucks"]
    return document({f"/things/{n}": {"get": operation(f"readThing{n}", f"Reads thing {n}", tags[n % 4])}
                     for n in range(1, 801)})


def answer(method, path, query, body):
    """(status, body) of one call under /v2."""
    kind, *rest = [unquote(part) for part in path.split("/") if part] or [""]
    name = rest[0] if len(rest) == 1 else None
    asked = (method, kind, len(rest))

    if asked == ("GET", "orders", 0):
        state = query.get("state", [None])[0]
        return 200, {"orders": [o for o in SHOP["orders"] if state in (None, o["state"])]}
    if asked == ("POST", "orders", 0):
        if not isinstance(body, dict) or body.get("sku") not in [p["sku"] for p in PRODUCTS]:
            return 422, {"error": "sku is not a product of this shop"}
        made = {"id": SHOP["next"], "sku": body["sku"], "quantity": body.get("quantity", 1), "state": "open"}
        SHOP["next"] += 1
        SHOP["orders"].append(made)
        SEEN["posts"] += 1
        return 201, {"order": made, "posts_so_far": SEEN["posts"]}
    if asked in (("GET", "orders", 1), ("DELETE", "orders", 1)):
        found = next((o for o in SHOP["orders"] if str(o["id"]) == name), None)
        if not found:
            return 404, {"error": f"no order {name}"}
        if method == "DELETE":
            SHOP["orders"].remove(found)
            return 200, {"removed": found["id"]}
        return 200, found
    if asked == ("GET", "products", 0):
        word = query.get("q", [""])[0].lower()
        return 200, {"products": [p for p in PRODUCTS if word in p["name"].lower()]}
    if asked == ("GET", "products", 1):
        found = next((p for p in PRODUCTS if p["sku"] == name), None)
        return (200, found) if found else (404, {"error": f"no product {name}"})
    if asked == ("GET", "things", 1) and name.isdigit() and 1 <= int(name) <= 800:
        return 200, {"thing": int(name)}
    return 404, {"error": "nothing here"}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def reply(self, status, value=None, headers=()):
        body = b"" if value is None else (json.dumps(value) + "\n").encode()
        self.send_response(status)
        for name, text in headers:
            self.send_header(name, text)
        if status != 304:
            self.send_header("content-type", "application/json")
            self.send_header("content-length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD" and status != 304:
            self.wfile.write(body)

    def handle_any(self):
        size = int(self.headers.get("content-length") or 0)
        raw = self.rfile.read(size)
        url = urlparse(self.path)
        if url.path == "/set":
            with LOCK:
                for key, value in parse_qsl(url.query):
                    if key == "reset":
                        reset()
                    elif key in STATE:
                        STATE[key] = float(value) if key == "delay" else int(value)
                return self.reply(200, STATE)
        if url.path == "/seen":
            return self.reply(200, SEEN)

        time.sleep(STATE["delay"])
        if url.path in ("/openapi.json", "/openapi-long.json"):
            return self.file(short() if url.path == "/openapi.json" else long())
        if STATE["status"]:
            return self.reply(STATE["status"], {"error": "stand-in failure"})
        if self.command == "HEAD":
            return self.reply(200)
        if not (url.path + "/").startswith("/v2/"):
            return self.reply(404, {"error": "nothing here"})
        if STATE["refuse"] or self.headers.get("x-api-key") != KEY:
            return self.reply(401, {"error": "the key is refused"})
        try:
            body = json.loads(raw) if raw else None
        except ValueError:
            return self.reply(400, {"error": "the body is no JSON"})
        with LOCK:
            SEEN["calls"] += 1
            status, value = answer(self.command, url.path[3:], parse_qs(url.query), body)
        self.reply(status, value)

    def file(self, value):
        tag = '"%s"' % hashlib.sha256(json.dumps(value).encode()).hexdigest()[:16]
        with LOCK:
            SEEN["file_reads"] += 1
            SEEN["file_reads_with_a_key"] += 1 if self.headers.get("x-api-key") else 0
        if self.headers.get("if-none-match") == tag:
            return self.reply(304, headers=[("etag", tag)])
        self.reply(200, value, [("etag", tag)])

    do_GET = do_HEAD = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any


if __name__ == "__main__":
    reset()
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8767
    print(f"http://localhost:{port}/v2   file: http://localhost:{port}/openapi.json", flush=True)
    try:
        ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
    except KeyboardInterrupt:
        pass
