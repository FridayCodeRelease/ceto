# blender_bridge.py — a tiny local RPC bridge that lets external tools drive a running
# Blender GUI (pi via the MCP stdio server, or bclient.py directly).
#
# Start it inside Blender (GUI):
#   blender --python tools/blender/bridge/blender_bridge.py
# or: tools/blender/bridge/start_bridge.sh
#
# It opens a TCP server on 127.0.0.1:<CETO_BLENDER_PORT or 9876>. Requests are executed
# on Blender's MAIN thread via bpy.app.timers, so calling bpy is safe.
#
# Wire protocol: newline-delimited JSON.
#   request:  {"id": <int>, "op": "<name>", ...}
#   response: {"id": <int>, "result": {...}}      (or {"error": "..."} on transport error)
#
# Ops: ping | exec {code} | scene_info | save {path?} | open {path} | shutdown

import bpy
import io
import json
import os
import queue
import socket
import sys
import threading
import traceback
import contextlib

HOST = "127.0.0.1"
PORT = int(os.environ.get("CETO_BLENDER_PORT", "9876"))

_pending = queue.Queue()      # work handed from TCP threads to the main thread
_namespace = {"bpy": bpy}     # persistent exec namespace (imports persist between calls)


def _op(req):
    op = req.get("op")
    try:
        if op == "ping":
            return {
                "pong": True,
                "blender": bpy.app.version_string,
                "file": bpy.data.filepath,
                "background": bpy.app.background,
            }

        if op == "exec":
            code = req.get("code", "")
            buf = io.StringIO()
            try:
                with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(buf):
                    exec(compile(code, "<bridge>", "exec"), _namespace)
            except Exception:
                return {"stdout": buf.getvalue(), "error": traceback.format_exc()}
            result = _namespace.pop("result", None)
            return {
                "stdout": buf.getvalue(),
                "result": None if result is None else repr(result),
            }

        if op == "scene_info":
            objects = []
            for o in bpy.data.objects:
                objects.append({
                    "name": o.name,
                    "type": o.type,
                    "location": [round(v, 4) for v in o.location],
                    "scale": [round(v, 4) for v in o.scale],
                    "parent": o.parent.name if o.parent else None,
                    "verts": len(o.data.vertices) if o.type == 'MESH' else None,
                })
            return {
                "file": bpy.data.filepath,
                "objects": objects,
                "object_count": len(bpy.data.objects),
                "collections": [c.name for c in bpy.data.collections],
                "materials": [m.name for m in bpy.data.materials],
            }

        if op == "save":
            path = req.get("path") or bpy.data.filepath
            if not path:
                return {"error": "no path given and the file is unsaved"}
            bpy.ops.wm.save_as_mainfile(filepath=path)
            return {"saved": path}

        if op == "open":
            path = req.get("path")
            if not path or not os.path.exists(path):
                return {"error": "file not found: %r" % (path,)}
            bpy.ops.wm.open_mainfile(filepath=path)
            return {"opened": path}

        if op == "shutdown":
            os._exit(0)

        return {"error": "unknown op: %r" % (op,)}
    except Exception:
        return {"error": traceback.format_exc()}


def _pump():
    # Runs on Blender's main thread; drains queued work and replies.
    while True:
        try:
            req, reply, ev = _pending.get_nowait()
        except queue.Empty:
            break
        reply.append(_op(req))
        ev.set()
    return 0.02  # call again in ~20 ms (returning None would unregister the timer)


def _send(f, msg):
    try:
        f.write((json.dumps(msg) + "\n").encode())
        f.flush()
    except Exception:
        pass


def _handle(conn):
    with conn:
        f = conn.makefile("rwb")
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                req = json.loads(line)
            except Exception:
                _send(f, {"error": "bad json"})
                continue
            reply, ev = [], threading.Event()
            _pending.put((req, reply, ev))
            if not ev.wait(120):
                _send(f, {"id": req.get("id"), "error": "timeout"})
                continue
            _send(f, {"id": req.get("id"), "result": reply[0]})


def _serve():
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((HOST, PORT))
    srv.listen(8)
    while True:
        conn, _ = srv.accept()
        threading.Thread(target=_handle, args=(conn,), daemon=True).start()


def start():
    bpy.app.timers.register(_pump, first_interval=0.0, persistent=True)
    threading.Thread(target=_serve, daemon=True).start()
    print("[ceto-bridge] listening on %s:%d (Blender %s)" % (HOST, PORT, bpy.app.version_string))


if not globals().get("_ceto_bridge_started"):
    _ceto_bridge_started = True
    start()
