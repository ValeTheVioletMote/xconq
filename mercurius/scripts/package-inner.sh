#!/bin/bash
# Runs inside the pinned glibc-2.31 packaging container. Stages a self-contained
# Linux AppDir (native GUI + headless CLI + classic assets + minimal bundled
# libSDL3), verifies the GLIBC symbol floor, smoke-tests it headlessly, and packs
# an AppImage suitable for Steam Deck and modern Linux distributions.
set -euo pipefail

src=/src
out=${1:-$src/out}
appdir=/tmp/xconq-mercurius-AppDir
version=${MERCURIUS_APPIMAGE_VERSION:-0.1.0-dev}

GLIBC_FLOOR=2.31
check_glibc_floor() {
  local label=$1 max_glibc
  max_glibc=$(
    for f in "$@"; do
      objdump -T "$f" 2>/dev/null || true
    done | grep -oE 'GLIBC_[0-9]+(\.[0-9]+)+' | sed 's/^GLIBC_//' | sort -Vu | tail -n 1
  )
  echo "Maximum required GLIBC symbol version ($label): ${max_glibc:-none}"
  if [ -z "$max_glibc" ]; then
    echo "ERROR: could not determine GLIBC symbol floor for $label" >&2
    exit 1
  fi
  if [ "$(printf '%s\n%s\n' "$GLIBC_FLOOR" "$max_glibc" | sort -V | tail -n 1)" != "$GLIBC_FLOOR" ]; then
    echo "ERROR: $label requires GLIBC_${max_glibc}, newer than the ${GLIBC_FLOOR} floor" >&2
    exit 1
  fi
}

preview="$src/out/mercurius/bin/mercurius"
cli="$src/out/mercurius/bin/xconq"
[ -x "$preview" ] || { echo "missing preview binary: $preview (run build.sh)" >&2; exit 1; }
[ -x "$cli" ] || { echo "missing CLI binary: $cli (run build.sh)" >&2; exit 1; }
[ -x /opt/appimagetool ] || { echo "missing /opt/appimagetool in packaging image" >&2; exit 1; }

rm -rf "$appdir"
mkdir -p "$appdir/usr/bin" "$appdir/usr/lib" \
  "$appdir/usr/share/xconq/lib" "$appdir/usr/share/xconq/images" \
  "$appdir/usr/share/xconq/sounds" "$appdir/usr/share/xconq/fonts" \
  "$appdir/usr/share/doc/mercurius" \
  "$appdir/usr/share/icons/hicolor/256x256/apps" \
  "$appdir/usr/share/metainfo"

cp "$preview" "$appdir/usr/bin/mercurius"
cp "$cli" "$appdir/usr/bin/xconq-cli"
chmod 0755 "$appdir/usr/bin/mercurius" "$appdir/usr/bin/xconq-cli"

# Historical data/assets stay read-only inputs copied from the repository.
cp "$src"/lib/*.g "$src"/lib/*.dir "$src"/lib/*.imf "$src"/lib/news.txt \
  "$appdir/usr/share/xconq/lib/"
cp "$src"/images/*.gif "$src"/images/*.bmp "$appdir/usr/share/xconq/images/"
cp "$src"/sounds/* "$appdir/usr/share/xconq/sounds/" 2>/dev/null || true

# Bundle one system UI TrueType face so the AppImage renders the same crisp
# text on hosts without DejaVu installed; native builds discover host fonts.
ui_font=""
for f in /usr/share/fonts/truetype/dejavu/DejaVuSans.ttf \
         /usr/share/fonts/truetype/liberation2/LiberationSans-Regular.ttf \
         /usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf; do
  if [ -f "$f" ]; then ui_font="$f"; break; fi
done
if [ -z "$ui_font" ]; then
  echo "ERROR: no system UI TrueType font found in packaging image" >&2
  exit 1
fi
cp "$ui_font" "$appdir/usr/share/xconq/fonts/ui.ttf"

cp "$src/COPYING" "$src/COPYING.txt" "$src/MERCURIUS-PLAN.md" \
  "$src/mercurius/README.md" "$src/mercurius/STATUS.md" \
  "$src/mercurius/PARITY.md" "$src/mercurius/PERF.md" \
  "$appdir/usr/share/doc/mercurius/"

# Bundle the full non-glibc dynamic library closure recursively. glibc core
# libraries stay host-provided as expected for AppImage compatibility.
declare -A bundled=()
bundle_deps_of() {
  local pending=("$@")
  while [ "${#pending[@]}" -gt 0 ]; do
    local target="${pending[0]}"
    pending=("${pending[@]:1}")
    while IFS= read -r lib; do
      [ -n "$lib" ] || continue
      local base
      base=$(basename "$lib")
      case "$base" in
        libc.so.6|libm.so.6|libmvec.so.1|libdl.so.2|libpthread.so.0|librt.so.1|libutil.so.1|ld-linux-x86-64.so.2)
          continue
          ;;
      esac
      if [ -z "${bundled[$base]+x}" ]; then
        bundled["$base"]=1
        cp --dereference "$lib" "$appdir/usr/lib/$base"
        pending+=("$appdir/usr/lib/$base")
      fi
    done < <(ldd "$target" 2>/dev/null | awk '/=> \// {print $3} /^\// {print $1}')
  done
}

echo "== Bundling runtime libraries =="
bundle_deps_of "$appdir/usr/bin/mercurius" "$appdir/usr/bin/xconq-cli"

# Fail if any binary/library has an unresolved dependency (including libs
# reached only indirectly from SDL3).
for f in "$appdir/usr/bin/mercurius" "$appdir/usr/bin/xconq-cli" "$appdir"/usr/lib/*.so*; do
  ldd_out=$(LD_LIBRARY_PATH="$appdir/usr/lib" ldd "$f" 2>&1 || true)
  if printf '%s\n' "$ldd_out" | grep -q 'not found'; then
    echo "ERROR: unresolved runtime libraries for $f:" >&2
    printf '%s\n' "$ldd_out" | grep 'not found' >&2
    exit 1
  fi
done

cp "$src/xconq.png" "$appdir/xconq-mercurius.png"
cp "$src/xconq.png" "$appdir/usr/share/icons/hicolor/256x256/apps/xconq-mercurius.png"

cat > "$appdir/AppRun" <<'APPRUN_EOF'
#!/bin/bash
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export XCONQLIB="$here/usr/share/xconq/lib"
export XCONQIMAGES="$here/usr/share/xconq/images"
export XCONQSOUNDS="$here/usr/share/xconq/sounds"
export LD_LIBRARY_PATH="$here/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export XCONQ_UI_FONT="$here/usr/share/xconq/fonts/ui.ttf"

if [ "${1:-}" = "--cli" ]; then
  shift
  exec "$here/usr/bin/xconq-cli" "$@"
fi
exec "$here/usr/bin/mercurius" "$@"
APPRUN_EOF
chmod 0755 "$appdir/AppRun"

cat > "$appdir/xconq-mercurius.desktop" <<'DESKTOP_EOF'
[Desktop Entry]
Type=Application
Version=1.0
Name=Xconq Mercurius
Comment=Native Odin implementation of classic Xconq/remaster
Exec=mercurius
Icon=xconq-mercurius
Terminal=false
Categories=Game;StrategyGame;
DESKTOP_EOF

cat > "$appdir/usr/share/metainfo/xconq-mercurius.appdata.xml" <<'APPDATA_EOF'
<?xml version="1.0" encoding="UTF-8"?>
<component type="desktop-application">
  <id>xconq-mercurius.desktop</id>
  <name>Xconq Mercurius</name>
  <summary>Native Odin implementation of classic Xconq/remaster</summary>
  <description>
    <p>Progress preview for the native Odin Mercurius implementation.
    This build demonstrates the pinned Odin toolchain, SDL3/software
    framebuffer platform layer, historical initialization, command framework,
    oracle-parity movement/transport/ZOC rules, combat, economy/production/
    construction/research/supply, turn lifecycle/world simulation, plans,
    doctrines, scorekeepers, persistence/historical save compatibility, and
    authoritative headless server networking, design/authoring/GDL/IMF tools,
    and the native CPU-framebuffer UI (setup ledger, map renderer, menus,
    snapshots, input/DPI/IME paths) are implemented.</p>
  </description>
  <launchable type="desktop-id">xconq-mercurius.desktop</launchable>
</component>
APPDATA_EOF

echo "== Smoke-testing staged AppDir =="
SDL_VIDEODRIVER=dummy timeout -k 1 10 "$appdir/AppRun" --frames 1 \
  --screenshot /tmp/mercurius-appdir-smoke.ppm | grep -q 'Mercurius preview OK'
"$appdir/AppRun" --cli version | grep -q '^Mercurius '

echo "== Verifying GLIBC symbol floor (${GLIBC_FLOOR}) =="
check_glibc_floor "bundled binaries" "$appdir/usr/bin/mercurius" "$appdir/usr/bin/xconq-cli" "$appdir"/usr/lib/*.so*

echo "== Packing AppImage =="
mkdir -p "$out"
rm -f "$out/Xconq-mercurius.AppImage"
tool_dir=/tmp/mercurius-appimagetool
rm -rf "$tool_dir"
mkdir -p "$tool_dir"
(cd "$tool_dir" && /opt/appimagetool --appimage-extract >/dev/null 2>&1)
log=/tmp/mercurius-appimagetool.log
if ! env -u SOURCE_DATE_EPOCH ARCH=x86_64 VERSION="$version" \
  "$tool_dir/squashfs-root/AppRun" --no-appstream \
  "$appdir" "$out/Xconq-mercurius.AppImage" >"$log" 2>&1; then
  cat "$log" >&2
  echo "ERROR: appimagetool failed" >&2
  exit 1
fi

size=$(stat -c %s "$out/Xconq-mercurius.AppImage")
echo "AppImage size: $size bytes"
if [ "$size" -gt $((45 * 1024 * 1024)) ]; then
  echo "ERROR: preview AppImage exceeds 45 MiB budget ($size bytes)" >&2
  exit 1
fi

echo "== Smoke-testing packed AppImage =="
"$out/Xconq-mercurius.AppImage" --appimage-extract-and-run --cli version \
  | grep -q '^Mercurius '
SDL_VIDEODRIVER=dummy timeout -k 1 15 \
  "$out/Xconq-mercurius.AppImage" --appimage-extract-and-run --frames 1 \
  --screenshot /tmp/mercurius-packed-smoke.ppm | grep -q 'Mercurius preview OK'

packed_extract=/tmp/mercurius-packed-extract
rm -rf "$packed_extract"
mkdir -p "$packed_extract"
(cd "$packed_extract" && "$out/Xconq-mercurius.AppImage" --appimage-extract >/dev/null 2>&1)
SDL_VIDEODRIVER=dummy timeout -k 1 15 \
  "$packed_extract/squashfs-root/AppRun" --frames 1 \
  --screenshot /tmp/mercurius-packed-extract-smoke.ppm | grep -q 'Mercurius preview OK'
SDL_VIDEODRIVER=dummy timeout -k 1 15 \
  "$packed_extract/squashfs-root/AppRun" --module duel --frames 1 \
  --screenshot /tmp/mercurius-packed-extract-game.ppm | tee /tmp/mercurius-packed-extract-game.txt \
  | grep -q 'screen=game'
test -s /tmp/mercurius-packed-extract-game.ppm

# Wayland does not expose a native software window framebuffer; verify the
# SDL OpenGL/GLES presentation path and the X11 software path with the minimal
# bundled libSDL3 against real window backends.
(
  set -euo pipefail
  wayland_dir=/tmp/mercurius-wayland-runtime
  rm -rf "$wayland_dir"
  mkdir -p "$wayland_dir"
  chmod 700 "$wayland_dir"
  XDG_RUNTIME_DIR="$wayland_dir" weston --backend=headless-backend.so \
    --socket=mercurius-test --width=1024 --height=768 --idle-time=0 --use-pixman \
    > /tmp/mercurius-weston.log 2>&1 &
  weston_pid=$!
  trap 'kill "$weston_pid" 2>/dev/null || true; wait "$weston_pid" 2>/dev/null || true' EXIT
  for _ in $(seq 1 100); do
    [ -S "$wayland_dir/mercurius-test" ] && break
    sleep 0.1
  done
  if [ ! -S "$wayland_dir/mercurius-test" ]; then
    echo "ERROR: headless Wayland compositor did not start" >&2
    cat /tmp/mercurius-weston.log >&2
    exit 1
  fi
  XDG_RUNTIME_DIR="$wayland_dir" WAYLAND_DISPLAY=mercurius-test \
    SDL_VIDEODRIVER=wayland timeout -k 1 15 \
    "$packed_extract/squashfs-root/AppRun" --frames 1 \
    --screenshot /tmp/mercurius-packed-wayland.ppm | grep -q 'Mercurius preview OK'
  test -s /tmp/mercurius-packed-wayland.ppm
)
(
  set -euo pipefail
  Xvfb :97 -screen 0 1280x1024x24 -nolisten tcp > /tmp/mercurius-xvfb-pack.log 2>&1 &
  xvfb_pid=$!
  trap 'kill "$xvfb_pid" 2>/dev/null || true; wait "$xvfb_pid" 2>/dev/null || true' EXIT
  sleep 1
  DISPLAY=:97 XDG_RUNTIME_DIR=/tmp SDL_VIDEODRIVER=x11 \
    timeout -k 1 15 "$packed_extract/squashfs-root/AppRun" --frames 1 \
    --screenshot /tmp/mercurius-packed-x11.ppm | grep -q 'Mercurius preview OK'
  test -s /tmp/mercurius-packed-x11.ppm
)
# M15 headless UI script/snapshot smoke from extracted AppImage (XCONQLIB set by AppRun).
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 20 \
  "$packed_extract/squashfs-root/AppRun" --cli ui-script --save-root . \
  --eval $'select duel\nstart 12345\nclick-cell 10 7\nclick-cell 10 7\nclick-cell 10 8\ndump' \
  > /tmp/mercurius-packed-ui-script.txt 2>&1
grep -q 'action-done' /tmp/mercurius-packed-ui-script.txt
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 20 \
  "$packed_extract/squashfs-root/AppRun" --cli ui-snapshot --module intro \
  --out /tmp/mercurius-packed-ui-setup.ppm
test -s /tmp/mercurius-packed-ui-setup.ppm
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 20 \
  "$packed_extract/squashfs-root/AppRun" --cli ui-script --save-root . \
  --eval $'select duel\nstart 12345\nselect-unit 1\nchoose-action move\ntarget-cell 10 8\nassert-status action-done\ndump\n' \
  > /tmp/mercurius-packed-ui-structured.txt 2>&1
grep -q 'action-done' /tmp/mercurius-packed-ui-structured.txt
# P6 packaged pointer/menu/zoom/build smoke from a structured fixture save.
packed_econ_dir=/tmp/mercurius-packed-econ
rm -rf "$packed_econ_dir"
mkdir -p "$packed_econ_dir"
rm -f /tmp/mercurius-packed-pointer.txt
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 20 \
  "$packed_extract/squashfs-root/AppRun" --cli save-state \
  --game "$src/mercurius/tests/fixtures/m7_economy.g" --seed 12345 \
  --out "$packed_econ_dir/econ.mrcs" --save-root "$packed_econ_dir" >/dev/null
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 20 \
  "$packed_extract/squashfs-root/AppRun" --cli ui-script --save-root "$packed_econ_dir" \
  --eval $'mouse-hot setupopen\nmouse-hot fileentry econ.mrcs\nmouse-hot dialogconfirm\nmouse-hot menubar View\nmouse-hot menuitem Grid\nmouse-cell 3 3\nmouse-hot gamecontrol Zoom in\nmouse-hot gamecontrol Build/produce\nassert-dialog actionargs\ndump' \
  > /tmp/mercurius-packed-pointer.txt 2>&1
grep -q 'screen=game' /tmp/mercurius-packed-pointer.txt
grep -q 'dialog=15' /tmp/mercurius-packed-pointer.txt
grep -q 'Selected your factory' /tmp/mercurius-packed-pointer.txt
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 20 \
  "$packed_extract/squashfs-root/AppRun" --cli audio-probe --cue laser \
  | grep -q '^audio cue=laser samples=[1-9][0-9]* rate=22050 ok=true$'
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 20 \
  "$packed_extract/squashfs-root/AppRun" --cli audio-probe --cue pop \
  | grep -q '^audio cue=pop samples=[1-9][0-9]* rate=22050 ok=true$' 

# M13 headless server/client loopback smoke from the extracted AppImage.
net_log=/tmp/mercurius-packed-net.log
rm -f "$net_log"
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 20 \
  "$packed_extract/squashfs-root/AppRun" --cli --server --module duel \
  --seed 12345 --port 0 --bind 127.0.0.1 --max-requests 3 \
  > "$net_log" 2>&1 &
net_pid=$!
net_port=""
for _ in $(seq 1 200); do
  if grep -q 'MRCNET server listening' "$net_log"; then break; fi
  sleep 0.05
done
net_port=$(sed -n 's/.* port=\([0-9]*\).*/\1/p' "$net_log" | head -1)
[ -n "$net_port" ] || { echo "packed server did not listen" >&2; cat "$net_log" >&2; exit 1; }
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 10 \
  "$packed_extract/squashfs-root/AppRun" --cli client --port "$net_port" \
  --name Packed --side 1 --command '(1 1 fin)' \
  > /tmp/mercurius-packed-net-client.txt 2>&1
grep -q '^ok fin$' /tmp/mercurius-packed-net-client.txt
wait "$net_pid" || true
grep -q 'MRCNET server shutdown' "$net_log"

# M14 design-edit and GDL/IMF tool smoke from the extracted AppImage.
rm -f /tmp/mercurius-packed-map.gdl
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 15   "$packed_extract/squashfs-root/AppRun" --cli design-edit --module duel \
  --seed 12345 --eval '(cell 10 7 hills 1)' \
  --export-map /tmp/mercurius-packed-map.gdl > /tmp/mercurius-packed-design.txt 2>&1
grep -q '^ok cell$' /tmp/mercurius-packed-design.txt
test -s /tmp/mercurius-packed-map.gdl
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 15   "$packed_extract/squashfs-root/AppRun" --cli \
  gdl-inspect "$packed_extract/squashfs-root/usr/share/xconq/lib/duel.g" \
  | grep -q 'forms=10 .* malformed=0'
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 15 \
  "$packed_extract/squashfs-root/AppRun" --cli \
  imf-inspect "$packed_extract/squashfs-root/usr/share/xconq/lib/ancient.imf" \
  | grep -q 'images=92 .* valid=1'

# M16 headless action and large-module determinism smoke from the extracted AppImage.
printf '(1 1 move 10 8 0)\n(1 1 fin)\n' > /tmp/mercurius-packed-m16.s
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 20 \
  "$packed_extract/squashfs-root/AppRun" --cli run-script --module duel \
  --seed 12345 --script /tmp/mercurius-packed-m16.s \
  > /tmp/mercurius-packed-m16-action.txt 2>&1
grep -q 'action-done' /tmp/mercurius-packed-m16-action.txt
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 20 \
  "$packed_extract/squashfs-root/AppRun" --cli state-snapshot --module opal \
  --seed 12345 > /tmp/mercurius-packed-opal-a.snap
env -u DISPLAY -u WAYLAND_DISPLAY timeout -k 1 20 \
  "$packed_extract/squashfs-root/AppRun" --cli state-snapshot --module opal \
  --seed 12345 > /tmp/mercurius-packed-opal-b.snap
cmp /tmp/mercurius-packed-opal-a.snap /tmp/mercurius-packed-opal-b.snap
grep -q '^unit 1 ' /tmp/mercurius-packed-opal-a.snap
rm -rf "$packed_extract"

echo "== Verifying packed AppImage runtime GLIBC floor =="
check_glibc_floor "packed AppImage runtime" "$out/Xconq-mercurius.AppImage"

echo "== Artifact =="
stat -c '%s bytes  %n' "$out/Xconq-mercurius.AppImage"
sha256sum "$out/Xconq-mercurius.AppImage"
