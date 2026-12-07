#!/usr/bin/env bash
# tmux/scroll.sh（Alt+p / Alt+n / Alt+i のスクロール）の振る舞いのテスト。
# 使い捨ての tmux サーバーで、受け取ったキーを記録するだけのペインを相手にする
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

command -v tmux >/dev/null 2>&1 || { echo "tmux が無いため scroll のテストを飛ばします"; exit 0; }
command -v perl >/dev/null 2>&1 || { echo "perl が無いため scroll のテストを飛ばします（キーの記録に使う）"; exit 0; }

SCROLL="$REPO_DIR/tmux/scroll.sh"
setup_sandbox
export TMUX_TMPDIR="$SANDBOX/tmux" SHELL=/bin/sh
mkdir -p "$TMUX_TMPDIR" "$SANDBOX/bin"
unset TMUX TMUX_PANE
trap 'tmux kill-server 2>/dev/null || true; teardown_sandbox' EXIT

# 受け取ったキーを cat -v の表記（ESC は ^[）で記録する。プロセス名（$0）を差し替えて、
# tmux の pane_current_command に任意の名前を出す。cat を別名で複製する方法は、
# マルチコール版の coreutils（Rust 版。Ubuntu 26.04 で確認）が実行ファイル名で動作を選ぶため使えない
cat >"$SANDBOX/bin/record-keys" <<'PERL'
$0 = shift;
$| = 1;
while (sysread(STDIN, my $c, 1)) {
  my $o = ord $c;
  print $o == 127 ? '^?' : ($o < 32 && $o != 9 && $o != 10) ? '^' . chr($o + 64) : $c;
}
PERL

# 受け取ったキーを記録するペインを作る。name はペインのコマンド名（claude なら Claude Code とみなされる）、
# screen が alt なら全画面（代替画面）に入る。ペイン ID を返す
recording_pane() {
  local name="$1" screen="$2" log="$SANDBOX/$3.log" enter=""
  [ "$screen" = alt ] && enter='printf "\033[?1049h";'
  : >"$log"
  tmux new-session -d -P -F '#{pane_id}' -x 80 -y 40 \
    "seq 200; $enter stty raw -echo; exec perl '$SANDBOX/bin/record-keys' '$name' >'$log'"
}

# ペインがキーを読み始めるまで、または送ったキーが記録されるまで待つ
settle() { sleep 0.5; }
# 記録したキー。途中で記録を空にすると書き込み位置がずれて NUL が詰まるので除く
keys_of() { tr -d '\0' <"$SANDBOX/$1.log"; }

claude="$(recording_pane claude alt claude)"
settle
bash "$SCROLL" "$claude" up
settle
assert_eq "Claude Code には押したキー（半ページスクロールに割り当てた Alt+p）を 1 回だけ渡す" "$(keys_of claude)" "^[p"
: >"$SANDBOX/claude.log"
bash "$SCROLL" "$claude" down
settle
assert_eq "下向きも同じ（Alt+n）" "$(keys_of claude)" "^[n"
: >"$SANDBOX/claude.log"
bash "$SCROLL" "$claude" top
bash "$SCROLL" "$claude" bottom
settle
assert_eq "先頭・最新へは Claude Code 既定の Ctrl+Home / Ctrl+End を送る" "$(keys_of claude)" "^[[1;5H^[[1;5F"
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

other="$(recording_pane nvim alt nvim)"
settle
bash "$SCROLL" "$other" up
bash "$SCROLL" "$other" down
bash "$SCROLL" "$other" prompt
settle
bash "$SCROLL" "$other" top
bash "$SCROLL" "$other" bottom
settle
assert_eq "他の全画面アプリには押したキーをそのまま渡す" "$(keys_of nvim)" "^[p^[n^[i^[<^[>"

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
bash "$SCROLL" "$shell" top
assert_eq "shell のペインの Alt+< はコピーモードで一番古い履歴へ" \
  "$(tmux display-message -p -t "$shell" '#{pane_in_mode} #{scroll_position}')" "1 $(tmux display-message -p -t "$shell" '#{history_size}')"
bash "$SCROLL" "$shell" bottom
assert_eq "Alt+> でコピーモードを抜けて最新へ" "$(tmux display-message -p -t "$shell" '#{pane_in_mode}')" 0
: >"$SANDBOX/shell.log"
bash "$SCROLL" "$shell" bottom
settle
assert_eq "コピーモードでなければ Alt+> はキーを shell に渡す" "$(keys_of shell)" "^[>"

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
