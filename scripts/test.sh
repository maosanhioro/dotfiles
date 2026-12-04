#!/usr/bin/env bash
# tests/*_test.sh をすべて実行する（CI と手元の両方で使う）
set -uo pipefail
repo_dir="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
failed=0
for test in "$repo_dir"/tests/*_test.sh; do
  echo "== $(basename "$test")"
  bash "$test" || failed=1
done
exit "$failed"
