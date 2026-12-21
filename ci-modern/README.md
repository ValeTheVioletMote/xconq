# Modernized build (Tcl/Tk 9, portable AppImage)

This directory holds the containerized build for the modernized Xconq
Tcl/Tk UI. It is separate from the frozen 2024 preservation build in
`../ci/`, which continues to produce `../out/Xconq-2024.AppImage` from
commit `a159065` and tag `0.1.0`.

## Layout

- `Containerfile` — the packaging image (Ubuntu 18.04, glibc 2.27). It
  builds Tcl/Tk 9.0.5 from pinned upstream source archives so the
  bundled libraries do not inherit the much newer glibc requirements of
  a rolling distribution. It applies `patches/tk-menubar-double-buffer.patch`
  so the X11 menubar is redrawn atomically without flicker.
- `build-appimage.sh` — host-side entry point; builds the image and runs
  the build inside it. Output goes to `../out/Xconq-modern.AppImage`
  (override: pass a directory).
- `inner-build.sh` — runs inside the container: configure against the
  source-built Tcl/Tk 9, build with strict flags, run the smoke test,
  stage the AppDir, verify the GLIBC_2.27 symbol floor and complete
  library bundling, smoke-test the staged AppDir, and pack it with
  appimagetool.
- `smoke-test.sh` — headless Xvfb startup check for the built UI or a
  staged AppDir (`XCONQ_BIN=/path/to/AppRun`).

## Usage

```sh
ci-modern/build-appimage.sh            # writes out/Xconq-modern.AppImage
./out/Xconq-modern.AppImage            # play (needs an X server / XWayland)
```

Requirements: `podman`. No sudo needed — the build runs rootless.

## CI coverage

`.github/workflows/modern.yml` runs the strict build on Ubuntu 26.04 for
both **Tcl/Tk 9.0** and **Tcl/Tk 8.6** (system libraries), with the
startup smoke test. The portable AppImage packaging path uses Ubuntu
18.04 (glibc 2.27) with source-built Tcl/Tk 9.0.5.

## Notes

- The source drops `-fpermissive` and `-Wno-write-strings`; the Tcl/Tk
  build is warning-free without them.
- `tcltk/tkcompat.h` provides the Tcl/Tk 9 compatibility shims
  (`Tk_Offset`, `Tcl_Obj`-based `Tk_ConfigureWidget`, Tcl-owned result
  strings, and the `Tcl_FreeProc` signature).
- The bundled BWidget 1.7 has been patched for Tcl/Tk 9 namespace and
  `trace add/remove variable` semantics.
- `AppRun` bundles Tcl/Tk 9's `tcl9.0`/`tk9.0` script libraries,
  non-glibc runtime libraries, DejaVu fonts, and a relocatable fontconfig
  configuration, and keeps scores under `$XCONQ_SCORES`.
- The Tk interface scales its fonts, icons, padding, and controls with the
  active monitor resolution (reference 1920x1080, never below the desktop's
  own DPI scale). Set `XCONQ_UI_SCALE` to a numeric factor to override it.
  Map zoom now has 13 steps from 1 to 174 pixels per cell, interpolating
  intermediate magnifications instead of jumping in coarse powers of two.
- The packaging build fails if any bundled ELF or the AppImage runtime
  requires GLIBC symbols newer than 2.27, or if a non-glibc dependency is
  missing from the AppDir. Both the staged AppDir and the packed AppImage
  are smoke-tested through their own `AppRun`.
