#!/bin/bash
# Runs INSIDE the ci-modern/Containerfile image. Builds the modernized Tcl/Tk
# UI against Tcl/Tk 9, stages an AppDir, and packs it with appimagetool.
set -euo pipefail

src=/src
work=/tmp/work
out=/out
appdir=/tmp/xconq-modern-AppDir

echo "== Copying sources =="
rm -rf "$work" "$appdir"
mkdir -p "$work"
cp -a "$src/." "$work/"
cd "$work"

echo "== Configuring for Tcl/Tk 9 =="
./configure --prefix=/usr \
  --with-tclconfig=/usr/lib/tcl9.0 \
  --with-tkconfig=/usr/lib/tk9.0

echo "== Building the Tcl/Tk UI with strict flags =="
# Serial build: the x11 tools link ../kernel/libconqlow.a but do not declare
# the dependency, so -j can race kernel's rebuild and fail intermittently.
make all-tkconq CFLAGS="-g -O2" CXXFLAGS="-g -O2"

echo "== Running startup smoke test =="
./ci-modern/smoke-test.sh

echo "== Staging the AppDir =="
mkdir -p "$appdir"/usr/bin \
         "$appdir"/usr/lib \
         "$appdir"/usr/share/xconq/{lib,images,tcltk,sounds} \
         "$appdir"/usr/share/tcltk

cp tcltk/xconq "$appdir/usr/bin/xconq"

# Game data: library modules, image families, Tcl scripts, BWidget, sounds.
cp lib/*.g lib/*.dir lib/*.imf lib/news.txt "$appdir/usr/share/xconq/lib/"
cp images/*.gif images/*.bmp "$appdir/usr/share/xconq/images/"
cp tcltk/tkconq.tcl tcltk/imfapp.tcl "$appdir/usr/share/xconq/tcltk/"
cp -a tcltk/BWidget "$appdir/usr/share/xconq/tcltk/"
cp sounds/* "$appdir/usr/share/xconq/sounds/"

# Tcl/Tk 9's script libraries live under /usr/lib/tcl9.0 and /usr/lib/tk9.0
# on Ubuntu 26.04.
cp -a /usr/lib/tcl9.0 "$appdir/usr/share/tcltk/tcl9.0"
cp -a /usr/lib/tk9.0 "$appdir/usr/share/tcltk/tk9.0"

echo "== Bundling non-glibc runtime libraries =="
ldd "$appdir/usr/bin/xconq" | awk '/=> \//{print $3}' | while read -r lib; do
  case "$(basename "$lib")" in
    libc.so.6|libm.so.6|libdl.so.2|libpthread.so.0|librt.so.1|libutil.so.1 \
    |ld-linux-x86-64.so.2) ;;
    *) cp --dereference "$lib" "$appdir/usr/lib/$(basename "$lib")" ;;
  esac
done

echo "== Bundling fonts and fontconfig config =="
mkdir -p "$appdir/usr/share/fonts" "$appdir/etc/fonts"
cp -a /usr/share/fonts/truetype "$appdir/usr/share/fonts/"
cat > "$appdir/etc/fonts/xconq-fonts.conf.in" <<'EOF'
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<fontconfig>
  <dir>@APPDIR@/usr/share/fonts</dir>
  <cachedir>@CACHEDIR@</cachedir>
</fontconfig>
EOF

cat > "$appdir/AppRun" <<'EOF'
#!/bin/bash
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

export XCONQLIB="$here/usr/share/xconq/lib"
export XCONQIMAGES="$here/usr/share/xconq/images"
export XCONQ_SCORES="${XCONQ_SCORES:-$HOME/.local/share/xconq/scores}"
mkdir -p "$XCONQ_SCORES"

export TCL_LIBRARY="$here/usr/share/tcltk/tcl9.0"
export TK_LIBRARY="$here/usr/share/tcltk/tk9.0"
export LD_LIBRARY_PATH="$here/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

fontcache="${XDG_CACHE_HOME:-$HOME/.cache}/xconq/fontconfig"
mkdir -p "$fontcache"
sed -e "s#@APPDIR@#$here#g" -e "s#@CACHEDIR@#$fontcache#g" \
    "$here/etc/fonts/xconq-fonts.conf.in" > "$fontcache/fonts.conf"
export FONTCONFIG_FILE="$fontcache/fonts.conf"

exec "$here/usr/bin/xconq" "$@"
EOF
chmod +x "$appdir/AppRun"

cat > "$appdir/Xconq.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Version=1.0
Name=Xconq
Comment=General turn-based 2D strategy game system (modernized Tcl/Tk 9 build)
Exec=xconq
Icon=xconq
Terminal=false
Categories=Game;StrategyGame;
EOF

cp xconq.png "$appdir/xconq.png"

echo "== Packing the AppImage =="
ARCH=x86_64 \
VERSION="7.5.0-modern" \
  /opt/appimagetool --appimage-extract-and-run "$appdir" "$out/Xconq-modern.AppImage"

echo "== Done =="
