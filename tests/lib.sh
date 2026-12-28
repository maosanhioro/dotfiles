# shellcheck shell=bash
# shellcheck disable=SC2034 # source されて各テストが使う変数
# テストの共通部品（外部のテストフレームワークは使わない）。
# 各テストは使い捨ての HOME / XDG ディレクトリと git リポジトリの上で dev のスクリプトを動かす。

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILURES=0

setup_sandbox() {
  SANDBOX="$(mktemp -d)"
  export HOME="$SANDBOX/home"
  export XDG_DATA_HOME="$SANDBOX/data"
  export XDG_STATE_HOME="$SANDBOX/state"
  export DEV_ROOTS="$SANDBOX/projects"
  unset CLAUDE_PROJECT_DIR DEV_PROTECTED_BRANCHES DEV_DENY_PROTECTED_PUSH DEV_REPLY_LANG
  mkdir -p "$HOME" "$DEV_ROOTS"
  export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
  export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
}

teardown_sandbox() {
  rm -rf "$SANDBOX"
}

# DEV_ROOTS の下に git リポジトリを作り、パスを返す
make_project() {
  local dir="$DEV_ROOTS/$1"
  mkdir -p "$dir"
  git -C "$dir" init -q -b "${2:-work}"
  git -C "$dir" commit -q --allow-empty -m init
  echo "$dir"
}

pass() { printf '  ok   %s\n' "$1"; }
fail() {
  printf '  FAIL %s\n' "$1"
  [ -z "${2:-}" ] || printf '       %s\n' "$2"
  FAILURES=$((FAILURES + 1))
}

assert_eq() {
  if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "期待: [$3] 実際: [$2]"; fi
}

assert_contains() {
  if grep -qF -- "$3" <<<"$2"; then pass "$1"; else fail "$1" "[$3] を含まない: [$2]"; fi
}

assert_empty() {
  if [ -z "$2" ]; then pass "$1"; else fail "$1" "空のはずが: [$2]"; fi
}

finish() {
  if [ "$FAILURES" -gt 0 ]; then
    echo "$FAILURES 件失敗"
    exit 1
  fi
}
