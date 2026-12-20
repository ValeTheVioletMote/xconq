# Preservation build (podman CI)

This directory holds the containerized build used to produce a frozen,
runnable copy of **Xconq as of 2024-01-10 (commit `a159065`, branch
`remaster`)** — the last 2024-era snapshot of the game — without depending
on anything about a modern host. The output is an AppImage.

Only the **Tcl/Tk UI** (`xconq` / historically `tkconq`) is shipped, since
that is the original, canonical way to experience this version of the game.
The 2024 SDL UI is not included here.

## Layout

- `Containerfile` — the build image (Ubuntu 18.04, GCC 7, Tcl/Tk 8.6).
- `build-appimage.sh` — host-side entry point; builds the image and runs
  the build inside it. Output goes to `../out/` (override: pass a directory).
- `inner-build.sh` — runs inside the container: configure, make, stage
  `/out/AppDir`, pack with appimagetool.

## Usage

```sh
ci/build-appimage.sh            # writes out/Xconq-2024.AppImage
./out/Xconq-2024.AppImage       # play (needs an X server / XWayland)
```

Requirements: `podman`. No sudo needed — the build runs rootless.

## Notes

- Ubuntu 18.04 is deliberate: it is the newest userspace whose default
  toolchain still accepts this 2005-era C++ (`-fpermissive` era code) and
  whose glibc (2.27) is low enough to run essentially anywhere.
- The AppImage bundles `libX11`/`libXmu`/`libXext`, Tcl/Tk and its script
  libraries, and all non-glibc runtime libraries. glibc itself is taken
  from the host, as AppImage intends.
- `AppRun` points the kernel at the bundled game library
  (`XCONQLIB`/`XCONQIMAGES`), the bundled Tcl/Tk script libraries, and
  keeps the score files under `$XCONQ_SCORES`
  (default `$HOME/.local/share/xconq/scores`).
- The Tcl/Tk UI needs a display; use XWayland or an X server. There is no
  headless mode in the 2024 UI.
