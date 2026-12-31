#!/usr/bin/env python3
"""bclient — talk to a running Blender bridge from the shell.

  bclient.py ping
  bclient.py scene
  bclient.py exec < script.py        # run Python inside Blender (stdin)
  bclient.py save [path]
  bclient.py open <path>
"""
import json
import os
import socket
import sys

HOST = "127.0.0.1"
PORT = int(os.environ.get("CETO_BLENDER_PORT", "9876"))


def send(req):
    try:
        s = socket.create_connection((HOST, PORT), timeout=120)
    except OSError as e:
        sys.stderr.write(
            "cannot reach Blender bridge at %s:%d (%s)\n"
            "is Blender running with tools/blender/bridge/start_bridge.sh ?\n" % (HOST, PORT, e)
        )
        sys.exit(2)
    with s:
        f = s.makefile("rwb")
        f.write((json.dumps(req) + "\n").encode())
        f.flush()
        line = f.readline()
    if not line:
        return {"error": "empty response"}
    return json.loads(line)


def main():
    argv = sys.argv[1:]
    op = argv[0] if argv else "ping"

    if op == "exec":
        req = {"op": "exec", "code": sys.stdin.read()}
    elif op == "scene":
        req = {"op": "scene_info"}
    elif op == "save":
        req = {"op": "save", "path": argv[1] if len(argv) > 1 else None}
    elif op == "open":
        req = {"op": "open", "path": argv[1] if len(argv) > 1 else None}
    else:
        req = {"op": op}

    resp = send(req)
    if "error" in resp and "result" not in resp:
        sys.stderr.write(resp["error"] + "\n")
        sys.exit(1)

    result = resp.get("result")
    if op == "exec" and isinstance(result, dict):
        if result.get("stdout"):
            sys.stdout.write(result["stdout"])
        if result.get("result") is not None:
            print("=> " + result["result"])
        if result.get("error"):
            sys.stderr.write(result["error"] + "\n")
            sys.exit(1)
    else:
        print(json.dumps(result, indent=2))


main()
