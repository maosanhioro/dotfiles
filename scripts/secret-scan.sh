#!/usr/bin/env bash
# ステージされた変更の追加行から、秘密情報らしき文字列を探す。見つかれば一覧を出して 1 で終わる。
# 外部ツールを使わない粗い検査（取りこぼしはありうる）。誤検知の行は、行内に
# "secret-scan: allow" と書くか、git commit --no-verify で通す。
# --all を付けると、ステージ済みに加えて未ステージの変更も見る（git commit -a の実行前の検査用）
set -euo pipefail

range=(--cached)
[ "${1:-}" = "--all" ] && range=(HEAD)

PATTERNS=(
  '-----BEGIN [A-Z ]*PRIVATE KEY-----'
  'AKIA[0-9A-Z]{16}'
  'gh[pousr]_[A-Za-z0-9]{36,}'
  'github_pat_[A-Za-z0-9_]{22,}'
  'sk-ant-[A-Za-z0-9_-]{20,}'
  'sk-(proj-)?[A-Za-z0-9_-]{32,}'
  'xox[abprs]-[A-Za-z0-9-]{10,}'
  'AIza[0-9A-Za-z_-]{35}'
  '(password|passwd|secret|api[_-]?key|access[_-]?token)["'"'"']?[[:space:]]*[:=][[:space:]]*["'"'"'][^"'"'"'[:space:]]{12,}["'"'"']'
)

pattern="$(IFS='|'; echo "${PATTERNS[*]}")"
found="$(
  git diff "${range[@]}" --unified=0 --no-color --diff-filter=ACMR |
    awk '/^\+\+\+ b\// { file = substr($0, 7); next }
         /^@@/ { split($3, a, ","); line = a[1] + 0; sub(/^\+/, "", line); next }
         /^\+/ { print file ":" line ": " substr($0, 2); line++ }' |
    grep -iE -- "$pattern" | grep -v 'secret-scan: allow' || true
)"
[ -n "$found" ] || exit 0
echo "secret-scan: 秘密情報らしき文字列がコミットに含まれています:" >&2
cut -c1-160 <<<"$found" | sed 's/^/  /' >&2
echo "外すか、誤検知なら行に \"secret-scan: allow\" と書いてください（一時的に飛ばすなら git commit --no-verify）" >&2
exit 1
