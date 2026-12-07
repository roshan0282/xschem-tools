"""A stand-in for klayout-tools' listener (contract/messages.md, section 2), for tests/test_layout.sh.

    python3 mock_klayout.py PORT LOG [--mode normal|silent|refuse_all|error:CODE] [--known NAME,NAME]

Listens on 127.0.0.1:PORT. Each request line is checked against contract/messages.schema.json and logged to LOG
as one JSON line {"valid": bool, "error": str, "message": ...}. Replies as the contract says: pong, an ack
(select_instances: paths in --known are found, others missing), or error CODE. silent never replies.
"""
import json
import pathlib
import socketserver
import sys
import threading

import jsonschema

HERE = pathlib.Path(__file__).resolve().parents[2]
SCHEMA = json.loads((HERE / "contract" / "messages.schema.json").read_text())
port, log = int(sys.argv[1]), pathlib.Path(sys.argv[2])
args = dict(zip(sys.argv[3::2], sys.argv[4::2]))
mode = args.get("--mode", "normal")
known = set(filter(None, args.get("--known", "").split(",")))
lock = threading.Lock()


def record(entry):
    with lock, log.open("a") as f:
        f.write(json.dumps(entry) + "\n")


def reply_to(msg):
    base = {"version": "0.1.0", "in_reply_to": msg.get("id")}
    if msg["type"] == "ping":
        return {**base, "type": "pong", "app": "klayout-tools", "app_version": "0.0.0-mock"}
    if mode.startswith("error:"):
        code = mode.split(":", 1)[1]
        return {**base, "type": "error", "code": code, "message": f"mock {code}"}
    layout = {"file": "/foss/designs/demo/top.gds", "cell": "top"}
    if msg["type"] == "select_instances":
        found = [p for p in msg["instances"] if p in known]
        missing = [p for p in msg["instances"] if p not in known]
        return {**base, "type": "ack", "found": found, "missing": missing, "layout": layout}
    return {**base, "type": "ack", "layout": layout}


class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        for raw in self.rfile:
            line = raw.decode("utf-8")
            entry = {"valid": True, "error": "", "length": len(raw), "one_line": raw.endswith(b"\n")}
            try:
                msg = json.loads(line)
                jsonschema.validate(msg, SCHEMA)
            except Exception as e:  # noqa: BLE001 - logged for the test
                entry.update(valid=False, error=str(e)[:300])
                msg = None
            entry["message"] = msg
            record(entry)
            if mode == "silent" or msg is None:
                continue
            reply = reply_to(msg)
            jsonschema.validate(reply, SCHEMA)
            self.wfile.write((json.dumps(reply) + "\n").encode())


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


with Server(("127.0.0.1", port), Handler) as srv:
    print("listening", flush=True)
    srv.serve_forever()
