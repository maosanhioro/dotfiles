#!/usr/bin/env bash
# 全リポジトリ共通の pre-commit（git/hooks）の振る舞いのテスト
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

setup_sandbox
repo="$(make_project app)"
git -C "$repo" config core.hooksPath "$REPO_DIR/git/hooks"

commit() {
  git -C "$repo" add -A
  git -C "$repo" commit -q -m "$1" 2>&1
}

# テスト用の偽の鍵。このファイル自体が検査に引っかからないよう、実行時に組み立てる
fake_key="AKIA""ABCDEFGHIJKLMNOP"

echo "ok" >"$repo/clean.txt"
commit clean >/dev/null && pass "秘密情報が無ければコミットできる" || fail "秘密情報が無ければコミットできる"

echo "aws_key = $fake_key" >"$repo/config.txt"
if out="$(commit secret)"; then fail "鍵らしき文字列を含むコミットは止まる"; else assert_contains "鍵らしき文字列を含むコミットは止まり、場所を示す" "$out" "config.txt:1"; fi

echo "aws_key = $fake_key # secret-scan: allow" >"$repo/config.txt"
commit allowed >/dev/null && pass "明示的に許した行は通る" || fail "明示的に許した行は通る"

printf '#!/bin/sh\necho own-hook-ran >"%s/own.log"\n' "$SANDBOX" >"$repo/.git/hooks/pre-commit"
chmod +x "$repo/.git/hooks/pre-commit"
echo "more" >>"$repo/clean.txt"
commit own >/dev/null
assert_eq "リポジトリ自身の pre-commit も動く" "$(cat "$SANDBOX/own.log" 2>/dev/null)" "own-hook-ran"

printf '#!/bin/sh\necho msg-hook-ran >"%s/msg.log"\n' "$SANDBOX" >"$repo/.git/hooks/commit-msg"
chmod +x "$repo/.git/hooks/commit-msg"
echo "again" >>"$repo/clean.txt"
commit msg >/dev/null
assert_eq "pre-commit 以外のリポジトリ自身の hook も引き継ぐ" "$(cat "$SANDBOX/msg.log" 2>/dev/null)" "msg-hook-ran"
teardown_sandbox

finish
