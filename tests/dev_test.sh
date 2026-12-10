#!/usr/bin/env bash
# bin/dev（列構成の tmux）の振る舞いのテスト。
# 使い捨ての tmux サーバー（TMUX_TMPDIR）と、Claude Code の代わりに眠るだけの claude を使う
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

command -v tmux >/dev/null 2>&1 || { echo "tmux が無いため dev のテストを飛ばします"; exit 0; }

DEV="$REPO_DIR/bin/dev"
setup_sandbox
export TMUX_TMPDIR="$SANDBOX/tmux" DEV_NO_ATTACH=1
mkdir -p "$TMUX_TMPDIR" "$SANDBOX/bin"
printf '#!/bin/sh\nexec sleep 600\n' >"$SANDBOX/bin/claude"
chmod +x "$SANDBOX/bin/claude"
export PATH="$SANDBOX/bin:$PATH"
unset TMUX TMUX_PANE
trap 'tmux kill-server 2>/dev/null || true; teardown_sandbox' EXIT

# 素のシェルにする（利用者の zsh の初回設定などがキー入力を奪わないように）
export SHELL=/bin/sh
for name in a b c d e f; do make_project "$name" >/dev/null; done
mkdir -p "$SANDBOX/other"
dup="$SANDBOX/other/a"
mkdir -p "$dup" && git -C "$dup" init -q

panes_of() {
  tmux list-panes -t "=$1:" -F "#{@dev_role}	#{@dev_project}	#{pane_height}	#{pane_left}"
}

# 束の中のペインにいるつもりで dev を動かす
in_pane() {
  local pane="$1"
  shift
  TMUX="$(tmux display-message -p '#{socket_path}'),0,0" TMUX_PANE="$pane" "$DEV" "$@"
}

"$DEV" a b
session="$(tmux list-sessions -F '#{session_name}')"
assert_eq "束の名前はプロジェクト名をつないだもの" "$session" "a+b"
assert_eq "2 列 × 上下 2 段 = 4 ペイン" "$(panes_of "$session" | wc -l)" 4
assert_eq "各列の上が Claude Code" "$(panes_of "$session" | awk -F'\t' '$1 == "claude" { print $2 }' | sort | paste -sd' ')" "a b"
assert_eq "各列の下が shell" "$(panes_of "$session" | awk -F'\t' '$1 == "shell" { print $2 }' | sort | paste -sd' ')" "a b"
ratio="$(panes_of "$session" | awk -F'\t' '$2 == "a" { h[$1] = $3 } END { printf "%d", h["claude"] * 100 / (h["claude"] + h["shell"] + 1) }')"
if [ "$ratio" -ge 62 ] && [ "$ratio" -le 76 ]; then pass "上下の比率はおよそ 7:3（${ratio}%）"; else fail "上下の比率はおよそ 7:3" "${ratio}%"; fi

if out="$("$DEV" a b c d e 2>&1)"; then fail "5 列はエラー"; else assert_contains "5 列はエラーで新しいタブを案内" "$out" "新しいタブ"; fi

"$DEV" a >/dev/null
assert_eq "開いているプロジェクトを再指定しても束は増えない" "$(tmux list-sessions | wc -l)" 1
"$DEV" a c 2>/dev/null
assert_eq "一部が開いていれば、開いていないものだけで新しい束" "$(tmux list-sessions -F '#{session_name}' | sort | paste -sd' ')" "a+b c"

top="$(tmux list-panes -t "=a+b:" -F '#{pane_id} #{@dev_role}' | awk '$2 == "claude" { print $1; exit }')"
in_pane "$top" add d
assert_eq "dev add で列が増える" "$(panes_of a+b | awk -F'\t' '$1 == "claude"' | wc -l)" 3
in_pane "$top" add e
if out="$(in_pane "$top" add f 2>&1)"; then fail "4 列の束にはそれ以上足せない"; else assert_contains "4 列の束にはそれ以上足せない" "$out" "4 列"; fi

in_pane "$top" close d
assert_eq "dev close で列（上下 2 ペイン）が消える" "$(panes_of a+b | awk -F'\t' '$2 == "d"' | wc -l)" 0
widths="$(tmux list-panes -t "=a+b:" -F '#{@dev_role} #{pane_width}' | awk '$1 == "claude" { print $2 }' | sort -u | wc -l)"
if [ "$widths" -le 2 ]; then pass "閉じたあと列はほぼ等幅に戻る"; else fail "閉じたあと列はほぼ等幅に戻る" "幅の種類: $widths"; fi

if out="$("$DEV" "$dup" 2>&1)"; then fail "同じ名前の別プロジェクトは同時に開けない"; else assert_contains "同じ名前の別プロジェクトは同時に開けない" "$out" "別のプロジェクト"; fi
if out="$(DEV_ROOTS="$DEV_ROOTS:$SANDBOX/other" "$DEV" a 2>&1)"; then fail "名前が複数に当たればエラー"; else assert_contains "名前が複数に当たればエラーで候補を示す" "$out" "$dup"; fi

assert_contains "dev ls に束と列が出る" "$("$DEV" ls)" "a b e"

(cd "$DEV_ROOTS/b" && "$REPO_DIR/scripts/board.sh" relate a >/dev/null)
(cd "$DEV_ROOTS/c" && "$REPO_DIR/scripts/board.sh" relate a >/dev/null)
(cd "$DEV_ROOTS/d" && "$REPO_DIR/scripts/board.sh" relate a >/dev/null)
out="$(cd "$DEV_ROOTS/a" && echo '変更' | "$REPO_DIR/scripts/board.sh" post)"
assert_contains "合図先の候補に、宣言していて起動中の b が入る" "$out" "  b"
assert_contains "合図先の候補に、宣言していて起動中の c が入る" "$out" "  c"
if grep -qE '^  (d|e)$' <<<"$out"; then fail "起動していない d・宣言していない e は合図先の候補に入らない" "$out"; else pass "起動していない d・宣言していない e は合図先の候補に入らない"; fi

# デスクトップ通知: 呼ばれ方を記録し、-p には通知 ID を返す notify-send の代役
export NOTIFY_LOG="$SANDBOX/notify.log" NOTIFY_COUNTER="$SANDBOX/notify.counter" XDG_RUNTIME_DIR="$SANDBOX/run"
mkdir -p "$XDG_RUNTIME_DIR"
cat >"$SANDBOX/bin/notify-send" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"$NOTIFY_LOG"
[ -z "${NOTIFY_FAIL:-}" ] || exit 1
replace=0 print=0
while [ $# -gt 0 ]; do
  case "$1" in -r) replace="$2"; shift ;; -p) print=1 ;; esac
  shift
done
[ "$print" = 1 ] || exit 0
if [ "$replace" = 0 ]; then
  n=$(($(cat "$NOTIFY_COUNTER" 2>/dev/null || echo 0) + 1))
  echo "$n" >"$NOTIFY_COUNTER"
  echo "$n"
else
  echo "$replace"
fi
EOF
chmod +x "$SANDBOX/bin/notify-send"
top_b="$(tmux list-panes -t "=a+b:" -F '#{pane_id} #{@dev_role} #{@dev_project}' | awk '$2 == "claude" && $3 == "b" { print $1; exit }')"

in_pane "$top" hook idle --notify </dev/null
assert_contains "idle の通知はリストに残さない（transient）" "$(tail -1 "$NOTIFY_LOG")" "--hint int:transient:1"
assert_contains "idle の通知は数秒で消える" "$(tail -1 "$NOTIFY_LOG")" "-t 5000"
assert_contains "通知のアプリ名は dev" "$(tail -1 "$NOTIFY_LOG")" "-a dev"

in_pane "$top" hook waiting --notify </dev/null
assert_contains "最初の waiting は新しい通知（-r 0）" "$(tail -1 "$NOTIFY_LOG")" "-p -r 0"
in_pane "$top" hook waiting --notify </dev/null
in_pane "$top" hook ratelimit --notify </dev/null
assert_contains "続く waiting・ratelimit は前の通知を置き換える" "$(tail -2 "$NOTIFY_LOG" | paste -sd'|')" "-r 1 a 承認・回答を待っています|-a dev -u critical -p -r 1 a 利用上限に達して止まりました"
in_pane "$top_b" hook waiting --notify </dev/null
assert_contains "別のプロジェクトは別の通知（1 件ずつ）" "$(tail -1 "$NOTIFY_LOG")" "-p -r 0 b"
assert_eq "通知はプロジェクトの数だけ" "$(cat "$NOTIFY_COUNTER")" 2

out="$(NOTIFY_FAIL=1 in_pane "$top" hook waiting --notify </dev/null 2>&1)" && status=0 || status=$?
assert_eq "notify-send が失敗しても hook は黙って 0 で終わる" "$status:$out" "0:"
assert_eq "古い ID が拒まれたら新規で出し直し、それも駄目なら -p なしで出す" "$(tail -3 "$NOTIFY_LOG" | grep -oE '(-p -r [0-9]+|-u critical [a-z])' | paste -sd'|')" "-p -r 1|-p -r 0|-u critical a"
out="$(XDG_RUNTIME_DIR="$SANDBOX/missing" in_pane "$top" hook waiting --notify </dev/null 2>&1)" && status=0 || status=$?
assert_eq "ID の置き場所が無くても hook は黙って 0 で終わる" "$status:$out" "0:"
rm -f "$SANDBOX/bin/notify-send"

"$DEV" kill a+b >/dev/null
"$DEV" kill c >/dev/null
assert_eq "dev kill で束が消える" "$("$DEV" ls)" "dev の束はありません"

finish
