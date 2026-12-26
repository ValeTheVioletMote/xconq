#!/bin/bash
# M16 full corpus playthrough parity lane.
set -euo pipefail
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/../.." && pwd)
cd "$repo_root"
exec python3 mercurius/scripts/m16_corpus.py \
  --bin out/mercurius/bin/xconq \
  --out out/mercurius/tmp/m16_corpus \
  --jobs "${M16_JOBS:-4}" "$@"
