# Modernized build (Ubuntu 26.04, Tcl/Tk 9)

This directory holds the containerized build for the modernized Xconq
Tcl/Tk UI. It is separate from the frozen 2024 preservation build in
`../ci/`, which continues to produce `../out/Xconq-2024.AppImage` from
commit `a159065` and tag `0.1.0`.

## Layout

- `Containerfile` — the build image (Ubuntu 26.04, GCC 15, Tcl/Tk 9.0
  and 8.6).
- `build-appimage.sh` — host-side entry point; builds the image and runs
  the build inside it. Output goes to `../out/Xconq-modern.AppImage`
  (override: pass a directory).
- `inner-build.sh` — runs inside the container: configure against
  Tcl/Tk 9, build with strict flags, run the smoke test, stage the
  AppDir, pack with appimagetool.
- `smoke-test.sh` — headless Xvfb startup check for the built UI.

## Usage

```sh
ci-modern/build-appimage.sh            # writes out/Xconq-modern.AppImage
./out/Xconq-modern.AppImage            # play (needs an X server / XWayland)
```

Requirements: `podman`. No sudo needed — the build runs rootless.

## CI coverage

`.github/workflows/modern.yml` runs the strict build on Ubuntu 26.04 for
both **Tcl/Tk 9.0** and **Tcl/Tk 8.6** (system libraries), with the
startup smoke test. The AppImage packaging path uses Tcl/Tk 9.

## Notes

- The source drops `-fpermissive` and `-Wno-write-strings`; the Tcl/Tk
  build is warning-free without them.
- `tcltk/tkcompat.h` provides the Tcl/Tk 9 compatibility shims
  (`Tk_Offset`, `Tcl_Obj`-based `Tk_ConfigureWidget`, Tcl-owned result
  strings, and the `Tcl_FreeProc` signature).
- The bundled BWidget 1.7 has been patched for Tcl/Tk 9 namespace and
  `trace add/remove variable` semantics.
- `AppRun` bundles Tcl/Tk 9's `/usr/lib/{tcl9.0,tk9.0}` script libraries,
  non-glibc runtime libraries, DejaVu fonts, and a relocatable fontconfig
  configuration, and keeps scores under `$XCONQ_SCORES`.
