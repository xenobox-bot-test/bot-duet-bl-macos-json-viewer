#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

"dist/JSON Viewer.app/Contents/MacOS/JSONViewer" &
pid=$!
sleep 4
kill -0 "$pid"
echo "app is running with pid $pid"
kill "$pid"
wait "$pid" || true
