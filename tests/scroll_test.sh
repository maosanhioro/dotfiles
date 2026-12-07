#!/usr/bin/env bash
# tmux/scroll.sh（Alt+p / Alt+n / Alt+i のスクロール）の振る舞いのテスト。
# 使い捨ての tmux サーバーで、受け取ったキーを記録するだけのペインを相手にする
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

command -v tmux >/dev/null 2>&1 || { echo "tmux が無いため scroll のテストを飛ばします"; exit 0; }

SCROLL="$REPO_DIR/tmux/scroll.sh"
setup_sandbox
export TMUX_TMPDIR="$SANDBOX/tmux" SHELL=/bin/sh
mkdir -p "$TMUX_TMPDIR" "$SANDBOX/bin"
unset TMUX TMUX_PANE
trap 'tmux kill-server 2>/dev/null || true; teardown_sandbox' EXIT

# 受け取ったキーを cat -v で記録するペインを作る。name はペインのコマンド名（claude なら Claude Code とみなされる）、
# screen が alt なら全画面（代替画面）に入る。ペイン ID を返す
recording_pane() {
  local name="$1" screen="$2" log="$SANDBOX/$3.log" enter=""
  cp "$(command -v cat)" "$SANDBOX/bin/$name"
  [ "$screen" = alt ] && enter='printf "\033[?1049h";'
  : >"$log"
  tmux new-session -d -P -F '#{pane_id}' -x 80 -y 40 \
    "seq 200; $enter stty raw -echo; exec '$SANDBOX/bin/$name' -v >'$log'"
}

# ペインがキーを読み始めるまで、または送ったキーが記録されるまで待つ
settle() { sleep 0.5; }
# 記録したキー。途中で記録を空にすると書き込み位置がずれて NUL が詰まるので除く
keys_of() { tr -d '\0' <"$SANDBOX/$1.log"; }

claude="$(recording_pane claude alt claude)"
settle
bash "$SCROLL" "$claude" up
settle
assert_eq "Claude Code には 1 行スクロールのキー（Alt+k、1 回 3 行）を半画面ぶん（20 行 → 6 回）送る" \
  "$(keys_of claude | grep -o '\^\[k' | wc -l)" 6
: >"$SANDBOX/claude.log"
bash "$SCROLL" "$claude" down
settle
assert_eq "下向きも同じ" "$(keys_of claude | grep -o '\^\[j' | wc -l)" 6
: >"$SANDBOX/claude.log"
bash "$SCROLL" "$claude" prompt
settle
assert_eq "前のプロンプトへは Ctrl+o（閲覧モード）のあと { を送る" "$(keys_of claude)" "^O{"
: >"$SANDBOX/claude.log"
tmux copy-mode -t "$claude"
bash "$SCROLL" "$claude" up
settle
assert_eq "Claude Code のペインでもコピーモード中はキーを送らず、コピーモードで動かす" \
  "$(keys_of claude)|$(tmux display-message -p -t "$claude" '#{pane_in_mode}')" "|1"

# 会話 29 行・入力欄（罫線で挟む）・ステータス行の画面。会話の表示領域の半分（14 行 → 4 回）だけ送る
: >"$SANDBOX/framed.log"
framed="$(tmux new-session -d -P -F '#{pane_id}' -x 80 -y 40 \
  "printf '\033[?1049h'; seq 29; printf '────\n❯\n────\nstatus\n'; stty raw -echo; exec '$SANDBOX/bin/claude' -v >'$SANDBOX/framed.log'")"
settle
bash "$SCROLL" "$framed" up
settle
assert_eq "Claude Code の会話の表示領域（入力欄の罫線より上）の半分を送る" "$(keys_of framed | grep -o '\^\[k' | wc -l)" 4

# 罫線が上の方にしか無い（表示領域がペインの 1/3 未満になる）ときはペインの高さの半分（20 行 → 6 回）
: >"$SANDBOX/top.log"
top="$(tmux new-session -d -P -F '#{pane_id}' -x 80 -y 40 \
  "printf '\033[?1049h'; seq 3; printf '────\nx\n────\n'; stty raw -echo; exec '$SANDBOX/bin/claude' -v >'$SANDBOX/top.log'")"
settle
bash "$SCROLL" "$top" up
settle
assert_eq "罫線が上の方にしか無ければペインの高さの半分を送る" "$(keys_of top | grep -o '\^\[k' | wc -l)" 6

other="$(recording_pane nvim alt nvim)"
settle
bash "$SCROLL" "$other" up
bash "$SCROLL" "$other" down
bash "$SCROLL" "$other" prompt
settle
assert_eq "他の全画面アプリには押したキーをそのまま渡す" "$(keys_of nvim)" "^[p^[n^[i"

shell="$(recording_pane zsh normal shell)"
settle
bash "$SCROLL" "$shell" down
settle
assert_eq "shell のペインの下向きはコピーモードに入らず、キーを渡す" \
  "$(tmux display-message -p -t "$shell" '#{pane_in_mode}') $(keys_of shell)" "0 ^[n"
bash "$SCROLL" "$shell" up
assert_eq "上向きはコピーモードに入って半画面ぶん上へ" \
  "$(tmux display-message -p -t "$shell" '#{pane_in_mode} #{scroll_position}')" "1 20"
bash "$SCROLL" "$shell" down
assert_eq "一番下まで戻るとコピーモードを抜ける" "$(tmux display-message -p -t "$shell" '#{pane_in_mode}')" 0

prompts="$(tmux new-session -d -P -F '#{pane_id}' -x 80 -y 40 "printf '❯ first\n1\n❯ second\n2\n❯ '; exec sleep 600")"
settle
# カーソルの行（右端に出る検索結果の件数表示は除く）
cursor_line() { tmux display-message -p -t "$1" '#{copy_cursor_line}' | sed 's/  .*//'; }
bash "$SCROLL" "$prompts" prompt
assert_eq "shell のペインでは今のプロンプトではなく 1 つ前の ❯ の行へ" "$(cursor_line "$prompts")" "❯ second"
bash "$SCROLL" "$prompts" prompt
assert_eq "続けて押すとさらに前へ" "$(cursor_line "$prompts")" "❯ first"

assert_contains "知らない操作は使い方を示して失敗する" "$(bash "$SCROLL" "$shell" sideways 2>&1 || true)" "使い方"

finish
