#!/usr/bin/env python3
"""mcp_server — zero-dependency stdio MCP server that proxies to the ceto Blender bridge.

Configured in ~/.pi/agent/mcp.json as the `blender` server. Tools map onto the bridge
(tools/blender/bridge/blender_bridge.py) running inside a Blender GUI.

Protocol: newline-delimited JSON-RPC 2.0 on stdin/stdout.
"""
import json
import os
import socket
import sys

HOST = "127.0.0.1"
PORT = int(os.environ.get("CETO_BLENDER_PORT", "9876"))
FALLBACK_PROTOCOL = "2025-06-18"

TOOLS = [
    {
        "name": "execute_blender_code",
        "description": (
            "Execute Python inside the running Blender GUI. `bpy` is in scope. "
            "Captured print() output is returned; assign to `result` to return a value. "
            "Use this for modelling (bpy.data / bpy.ops), inspection, and export."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {"code": {"type": "string", "description": "Python source to run inside Blender"}},
            "required": ["code"],
        },
    },
    {
        "name": "get_scene_info",
        "description": "Summarise the open Blender scene: objects (name/type/location/parent), collections, materials.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "save_blend",
        "description": "Save the current Blender file, optionally to a new path.",
        "inputSchema": {"type": "object", "properties": {"path": {"type": "string"}}},
    },
    {
        "name": "open_blend",
        "description": "Open a .blend file in Blender.",
        "inputSchema": {"type": "object", "properties": {"path": {"type": "string"}}, "required": ["path"]},
    },
]


def bridge(req):
    try:
        s = socket.create_connection((HOST, PORT), timeout=120)
    except OSError as e:
        return {"error": "Blender bridge not reachable at %s:%d (%s). Is Blender running with start_bridge.sh?" % (HOST, PORT, e)}
    with s:
        f = s.makefile("rwb")
        f.write((json.dumps(req) + "\n").encode())
        f.flush()
        line = f.readline()
    if not line:
        return {"error": "empty response from bridge"}
    try:
        return json.loads(line).get("result", {})
    except Exception as e:
        return {"error": "bad bridge response: %s" % e}


def call_tool(name, args):
    if name == "execute_blender_code":
        r = bridge({"op": "exec", "code": args.get("code", "")})
        text = r.get("stdout") or ""
        if r.get("result") is not None:
            text += ("\n=> " + r["result"])
        if r.get("error"):
            text += ("\nERROR:\n" + r["error"])
        return (text.strip() or "(no output)", bool(r.get("error")))
    if name == "get_scene_info":
        r = bridge({"op": "scene_info"})
        return json.dumps(r, indent=2), bool(r.get("error"))
    if name == "save_blend":
        r = bridge({"op": "save", "path": args.get("path")})
        return json.dumps(r, indent=2), bool(r.get("error"))
    if name == "open_blend":
        r = bridge({"op": "open", "path": args.get("path")})
        return json.dumps(r, indent=2), bool(r.get("error"))
    return "unknown tool: " + name, True


def write(msg):
    sys.stdout.write(json.dumps(msg) + "\n")
    sys.stdout.flush()


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except Exception:
            continue
        method = msg.get("method")
        mid = msg.get("id")
        if mid is None:
            # notification (e.g. notifications/initialized) — no reply
            continue
        if method == "initialize":
            params = msg.get("params") or {}
            proto = params.get("protocolVersion") or FALLBACK_PROTOCOL
            write({
                "jsonrpc": "2.0", "id": mid,
                "result": {
                    "protocolVersion": proto,
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "ceto-blender", "version": "0.1.0"},
                },
            })
        elif method == "ping":
            write({"jsonrpc": "2.0", "id": mid, "result": {}})
        elif method == "tools/list":
            write({"jsonrpc": "2.0", "id": mid, "result": {"tools": TOOLS}})
        elif method == "tools/call":
            params = msg.get("params") or {}
            try:
                text, is_err = call_tool(params.get("name"), params.get("arguments") or {})
            except Exception as e:
                text, is_err = "tool error: %s" % e, True
            write({
                "jsonrpc": "2.0", "id": mid,
                "result": {"content": [{"type": "text", "text": text}], "isError": is_err},
            })
        elif method == "resources/list":
            write({"jsonrpc": "2.0", "id": mid, "result": {"resources": []}})
        elif method == "prompts/list":
            write({"jsonrpc": "2.0", "id": mid, "result": {"prompts": []}})
        else:
            write({"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": "method not found: %s" % method}})


if __name__ == "__main__":
    main()
