#!/bin/bash
# Runs INSIDE the ci/Containerfile image. Builds the 2024 game and stages
# it as an AppDir, then packs it with appimagetool into /out.
set -euo pipefail

src=/src
work=/tmp/work
out=/out

echo "== Copying sources =="
rm -rf "$work"
mkdir -p "$work"
cp -a "$src/." "$work/"
cd "$work"

echo "== Configuring (2024 autoconf build) =="
./configure --prefix=/usr

echo "== Building the Tcl/Tk UI only (default original experience) =="
# Serial build: the x11 tools link ../kernel/libconqlow.a but do not declare
# the dependency, so -j can race kernel's rebuild and fail intermittently.
make all-tkconq

echo "== Staging the AppDir =="
appdir="$out/AppDir"
rm -rf "$appdir"
mkdir -p "$appdir"/usr/bin \
         "$appdir"/usr/lib \
         "$appdir"/usr/share/xconq/{lib,images,tcltk,sounds} \
         "$appdir"/usr/share/tcltk

# The Tcl/Tk UI binary. On Linux the install target names it 'xconq'.
cp tcltk/xconq "$appdir/usr/bin/xconq"

# Game data: library modules, image families, Tcl scripts, BWidget, sounds.
cp lib/*.g lib/*.dir lib/*.imf lib/news.txt "$appdir/usr/share/xconq/lib/"
cp images/*.gif images/*.bmp "$appdir/usr/share/xconq/images/"
cp tcltk/tkconq.tcl tcltk/imfapp.tcl "$appdir/usr/share/xconq/tcltk/"
cp -a tcltk/BWidget "$appdir/usr/share/xconq/tcltk/"
cp sounds/* "$appdir/usr/share/xconq/sounds/"

# Tcl/Tk's own script libraries (tcl8.6 / tk8.6 on Ubuntu bionic).
cp -a /usr/share/tcltk/tcl8.6 "$appdir/usr/share/tcltk/"
cp -a /usr/share/tcltk/tk8.6 "$appdir/usr/share/tcltk/"

echo "== Bundling non-glibc runtime libraries =="
# Everything the binary needs except the glibc core (host-provided by any
# kernel running AppImages). Basenames as printed by ldd are the SONAMEs
# the loader looks up, so copying them verbatim is enough.
ldd "$appdir/usr/bin/xconq" | awk '/=> \//{print $3}' | while read -r lib; do
  case "$(basename "$lib")" in
    libc.so.6|libm.so.6|libdl.so.2|libpthread.so.0|librt.so.1|libutil.so.1 \
    |ld-linux-x86-64.so.2) ;;
    *) cp --dereference "$lib" "$appdir/usr/lib/$(basename "$lib")" ;;
  esac
done

echo "== Bundling fonts and fontconfig config =="
# The bundled libfontconfig only works if it can find fonts and a config,
# so ship DejaVu (present in the CI image via fonts-dejavu-core) and a
# template config that AppRun points FONTCONFIG_FILE at per run.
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

# The kernel and the Tcl side both honor these env overrides; this is what
# makes the AppImage relocatable.
export XCONQLIB="$here/usr/share/xconq/lib"
export XCONQIMAGES="$here/usr/share/xconq/images"
export XCONQ_SCORES="${XCONQ_SCORES:-$HOME/.local/share/xconq/scores}"
mkdir -p "$XCONQ_SCORES"

# Find the bundled Tcl/Tk script libraries regardless of host layout.
export TCL_LIBRARY="$here/usr/share/tcltk/tcl8.6"
export TK_LIBRARY="$here/usr/share/tcltk/tk8.6"
export LD_LIBRARY_PATH="$here/usr/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# Use the bundled DejaVu fonts and fontconfig config.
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
Comment=General turn-based 2D strategy game system (2024 preservation build)
Exec=xconq
Icon=xconq
Terminal=false
Categories=Game;StrategyGame;
EOF

cp xconq.png "$appdir/xconq.png"

echo "== Packing the AppImage =="
ARCH=x86_64 \
VERSION="2024.01.10-a159065" \
  /opt/appimagetool --appimage-extract-and-run "$appdir" "$out/Xconq-2024.AppImage"

echo "== Done =="
