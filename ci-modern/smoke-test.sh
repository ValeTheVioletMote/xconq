#!/bin/bash
# Headless startup smoke test for the modernized Tcl/Tk UI.
# Run from the repository root after building tcltk/xconq.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

xconq=${XCONQ_BIN:-"$root/tcltk/xconq"}
if [ ! -x "$xconq" ]; then
    echo "xconq executable not found: $xconq" >&2
    exit 1
fi

tmp=$(mktemp -d)
display=:99
xpid=
pid=
cleanup() {
    [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
    [ -n "$xpid" ] && kill "$xpid" 2>/dev/null || true
    rm -rf "$tmp"
}
trap cleanup EXIT

mkdir -p "$tmp/home" "$tmp/scores"
export HOME="$tmp/home"
export XCONQLIB="$root/lib"
export XCONQIMAGES="$root/images"
export XCONQ_SCORES="$tmp/scores"
export DISPLAY="$display"

Xvfb "$display" -screen 0 1280x1024x24 >"$tmp/xvfb.log" 2>&1 &
xpid=$!
sleep 1

"$xconq" >"$tmp/xconq.log" 2>&1 &
pid=$!

if ! timeout 15 xdotool search --sync --onlyvisible --name 'Xconq Welcome' \
     >/dev/null 2>&1; then
    echo "FAIL: Xconq Welcome window did not appear" >&2
    cat "$tmp/xconq.log" >&2 || true
    exit 1
fi

sleep 1
if ! kill -0 "$pid" 2>/dev/null; then
    echo "FAIL: xconq exited during smoke test" >&2
    cat "$tmp/xconq.log" >&2 || true
    exit 1
fi

if grep -qiE 'Tcl_Init failed|invalid command name|Error reading tcl|TCL_BGERROR' \
      "$tmp/xconq.log"; then
    echo "FAIL: Tcl error during startup" >&2
    cat "$tmp/xconq.log" >&2
    exit 1
fi

echo "OK: Xconq Welcome started without Tcl errors"
