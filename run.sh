#!/usr/bin/env bash
# Build and run ceto. Extra args are passed through to the binary.
#   CETO_SHOT=shot.png ./run.sh   -> render one frame to a PNG and quit
set -euo pipefail
cd "$(dirname "$0")"
make build
exec "./ceto" "$@"
