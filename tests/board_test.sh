#!/usr/bin/env bash
# scripts/board.sh（プロジェクト間の掲示板）の振る舞いのテスト。
# 起動中のセッションへの合図先は tmux から引くため、ここでは「合図先の候補なし」の経路だけを見る
# （tmux を使う経路は tests/dev_test.sh で確かめる）
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BOARD="$REPO_DIR/scripts/board.sh"
in_project() {
  local dir="$1"
  shift
  (cd "$dir" && TMUX='' "$BOARD" "$@")
}

setup_sandbox
a="$(make_project a)"
b="$(make_project b)"
c="$(make_project c)"
d="$(make_project d)"

in_project "$b" relate a >/dev/null
in_project "$c" relate a >/dev/null

out="$(echo 'API の v1 を 1 月末で廃止' | in_project "$a" post)"
assert_contains "投稿できる" "$out" "掲示板に書きました"
assert_contains "起動中の相手がいなければ合図先の候補なし" "$out" "合図先の候補: なし"

out="$(in_project "$c" session-start)"
assert_contains "関係先の未読がセッション開始時に出る" "$out" "API の v1 を 1 月末で廃止"
assert_contains "どの掲示板の投稿か分かる" "$out" "a の掲示板"
assert_empty "一度出したら既読になり、二度目は何も出ない" "$(in_project "$c" session-start)"
assert_empty "関係を宣言していないプロジェクトには出ない" "$(in_project "$d" session-start)"
assert_empty "未読がなければ何も出ない" "$(in_project "$a" session-start)"

assert_contains "--peek は既読にしない（1 回目）" "$(in_project "$b" unread --peek)" "v1"
assert_contains "--peek は既読にしない（2 回目）" "$(in_project "$b" unread --peek)" "v1"
in_project "$b" unread >/dev/null
assert_empty "unread で既読になる" "$(in_project "$b" unread)"

echo '2 件目' | in_project "$a" post >/dev/null
out="$(in_project "$b" unread)"
assert_contains "新しい投稿だけが出る" "$out" "2 件目"
if grep -qF "v1" <<<"$out"; then fail "既読の投稿は出ない"; else pass "既読の投稿は出ない"; fi

echo 'B から A へのお願い' | in_project "$b" post >/dev/null
in_project "$a" relate b >/dev/null
assert_contains "逆向きの依頼も、宣言すれば届く" "$(in_project "$a" unread)" "B から A へのお願い"

assert_contains "自分を読んでいるプロジェクトが分かる" "$(in_project "$a" relations)" "b c"
assert_eq "一緒に開いた組のうち未宣言の組を挙げる" "$("$BOARD" missing-relations "$a" "$b" "$d")" "a↔d b↔d"

for dir in "$a" "$b" "$c" "$d"; do
  [ -z "$(git -C "$dir" status --porcelain)" ] || fail "掲示板がリポジトリの git status に出ない（$dir）"
done
pass "掲示板がどのリポジトリの git status にも出ない"

if (cd "$a" && "$BOARD" relate '../x' 2>/dev/null); then fail "パスになる名前は拒否"; else pass "パスになる名前は拒否"; fi
teardown_sandbox

finish
