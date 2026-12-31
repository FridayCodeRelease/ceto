#!/usr/bin/env bash
# Launch the Blender GUI with the ceto RPC bridge enabled.
#   tools/blender/bridge/start_bridge.sh [any extra blender args]
# The MCP server (~/.pi/agent/mcp.json "blender") and bclient.py talk to this.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export CETO_BLENDER_PORT="${CETO_BLENDER_PORT:-9876}"
exec blender --python "$HERE/blender_bridge.py" "$@"
