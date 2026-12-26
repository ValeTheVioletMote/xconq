# Reproducible Linux AppImage packaging image for Mercurius.
#
# Ubuntu 20.04 supplies glibc 2.31, clang/lld for the pinned static Odin
# compiler, and a build environment whose generated binaries can execute on
# Steam Deck and other distributions with a >= 2.31 glibc floor. SDL3 3.4.2 is
# built from a pinned source archive with dynamic X11/Wayland loading and no
# audio backend dependencies, so the AppImage only needs to bundle
# libSDL3.so.0 (its remaining dependencies are host glibc core libraries).
FROM docker.io/library/ubuntu:20.04

ENV DEBIAN_FRONTEND=noninteractive
ENV LIBRARY_PATH=/usr/local/lib
ENV LD_LIBRARY_PATH=/usr/local/lib

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential ca-certificates curl file binutils \
      clang lld libc6-dev pkg-config \
      cmake \
      libx11-dev libxext-dev libxrandr-dev libxfixes-dev libxi-dev \
      libxcursor-dev libxss-dev libxtst-dev libxkbcommon-dev \
      libwayland-dev wayland-protocols libegl1-mesa-dev \
      libgl1-mesa-dev libgles2-mesa-dev \
      libfribidi-dev libthai-dev \
      libgl1-mesa-dri libgles2-mesa libegl1 \
      weston xvfb xauth \
      xz-utils gawk \
 && rm -rf /var/lib/apt/lists/*

# Build minimal SDL3 3.4.2 against glibc 2.31 with dynamic video deps.
RUN set -eux; \
    mkdir -p /tmp/sdl3; cd /tmp/sdl3; \
    curl -fL --retry 3 -o SDL3-3.4.2.tar.gz \
      https://github.com/libsdl-org/SDL/archive/refs/tags/release-3.4.2.tar.gz; \
    echo "515ee4ad6e910e0ad8d8bbccb24ac52dd16c419e23eea3fb83541d20130c7aaa  SDL3-3.4.2.tar.gz" | sha256sum -c -; \
    tar -xzf SDL3-3.4.2.tar.gz; \
    cmake -S SDL-release-3.4.2 -B build \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX=/usr/local \
      -DSDL_SHARED=ON -DSDL_STATIC=OFF \
      -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF \
      -DSDL_DEPS_SHARED=ON \
      -DSDL_X11=ON -DSDL_X11_SHARED=ON \
      -DSDL_WAYLAND=ON -DSDL_WAYLAND_SHARED=ON -DSDL_WAYLAND_LIBDECOR=OFF \
      -DSDL_KMSDRM=OFF -DSDL_RPI=OFF -DSDL_ROCKCHIP=OFF -DSDL_VIVANTE=OFF \
      -DSDL_VULKAN=OFF -DSDL_OPENGL=ON -DSDL_OPENGLES=ON \
      -DSDL_GPU=OFF -DSDL_CAMERA=OFF -DSDL_DIALOG=OFF \
      -DSDL_ALSA=OFF -DSDL_PULSEAUDIO=OFF -DSDL_PIPEWIRE=OFF \
      -DSDL_JACK=OFF -DSDL_SNDIO=OFF -DSDL_OSS=OFF \
      -DSDL_DISKAUDIO=OFF -DSDL_DUMMYAUDIO=ON \
      -DSDL_DBUS=OFF -DSDL_IBUS=OFF -DSDL_LIBURING=OFF \
      -DSDL_LIBTHAI=OFF -DSDL_HIDAPI=OFF; \
    cmake --build build -j2; \
    cmake --install build; \
    ldconfig; \
    rm -rf /tmp/sdl3

# AppImageKit appimagetool packs the staged AppDir into the final AppImage.
RUN curl -fL --retry 3 \
      -o /opt/appimagetool \
      https://github.com/AppImage/AppImageKit/releases/download/continuous/appimagetool-x86_64.AppImage \
 && chmod +x /opt/appimagetool
