#!/bin/bash
# Build the untouched historical headless skelconq into out/mercurius/oracle.
# Source is extracted read-only from the persisted remaster branch (or the ref
# in MERCURIUS_ORACLE_REF), so this branch carries no historical C sources.
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/.." && pwd)
oracle_root=${MERCURIUS_ORACLE_DIR:-"$repo_root/out/mercurius/oracle"}
src_copy="$oracle_root/build"
skel="$src_copy/kernel/skelconq"

if [ -x "$skel" ]; then
  echo "oracle already built: $skel"
  exit 0
fi

oracle_ref=${MERCURIUS_ORACLE_REF:-remaster}
git_repo() {
  git -C "$repo_root" -c safe.directory="$repo_root" "$@"
}
resolved_ref=""
for candidate in "$oracle_ref" "origin/$oracle_ref" "github/$oracle_ref" "gitlab/$oracle_ref"; do
  if git_repo rev-parse --verify --quiet "${candidate}^{commit}" >/dev/null; then
    resolved_ref="$candidate"
    break
  fi
done
if [ -z "$resolved_ref" ]; then
  echo "cannot resolve historical oracle ref '$oracle_ref' (fetch remaster or set MERCURIUS_ORACLE_REF)" >&2
  exit 1
fi

rm -rf "$src_copy"
mkdir -p "$src_copy"
echo "extracting historical oracle source from $resolved_ref"
git_repo archive --format=tar "$resolved_ref" | (cd "$src_copy" && tar -xf -)

# Prefer the reproducible container toolchain when available; fall back to a
# native compiler only when clang/lld/make/tcl configs are installed locally.
run_native() {
  ./configure --prefix="$oracle_root/install" \
    --with-tclconfig=/usr/lib --with-tkconfig=/usr/lib >/dev/null
  make -C kernel -j"${JOBS:-2}" skelconq >/dev/null
}

run_container() {
  local image=${MERCURIUS_CONTAINER_IMAGE:-localhost/mercurius-dev:latest}
  if ! podman image exists "$image" >/dev/null 2>&1; then
    echo "building container image $image" >&2
    podman build -t "$image" -f "$repo_root/containers/dev.Containerfile" "$repo_root"
  fi
  podman run --rm \
    -v "$repo_root:/src" -w "/src/out/mercurius/oracle/build" \
    "$image" \
    bash -lc './configure --prefix=/src/out/mercurius/oracle/install --with-tclconfig=/usr/lib --with-tkconfig=/usr/lib >/dev/null && make -C kernel -j"${JOBS:-2}" skelconq >/dev/null'
}

if command -v clang >/dev/null 2>&1 && command -v make >/dev/null 2>&1 \
   && [ -f /usr/lib/tclConfig.sh ] && [ -f /usr/lib/tkConfig.sh ]; then
  (cd "$src_copy" && run_native)
elif command -v podman >/dev/null 2>&1; then
  export JOBS
  run_container
else
  echo "building the historical oracle requires a native toolchain or podman" >&2
  exit 1
fi

test -x "$skel"
echo "built historical oracle: $skel"
