# Reproducible Linux development/build image for Mercurius.
# Ubuntu 26.04 provides clang/lld (required by Odin), SDL3, and the historical
# oracle's tcl/tk config files. The repository is mounted at /src at runtime.
FROM docker.io/library/ubuntu:26.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential ca-certificates clang lld \
      libsdl3-dev libsdl3-image-dev pkg-config \
      tcl-dev tk-dev xvfb xauth file \
      python3 curl tar gzip xz-utils \
 && rm -rf /var/lib/apt/lists/*

# AppImageKit's appimagetool is itself an AppImage; it is run with
# --appimage-extract-and-run / extracted in the packaging scripts.
RUN curl -fL --retry 3 -o /opt/appimagetool \
      https://github.com/AppImage/AppImageKit/releases/download/continuous/appimagetool-x86_64.AppImage \
 && chmod +x /opt/appimagetool
