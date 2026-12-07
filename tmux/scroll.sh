#!/usr/bin/env bash
# tmux の Alt+p / Alt+n / Alt+i / Alt+< / Alt+> から呼ぶスクロール操作（tmux.conf の「スクロール」参照）。
#   tmux-scroll <pane_id> up|down   見えている範囲の半分を動かす（shell は 1 行ずつ小刻みに、Claude Code は Claude Code の半ページ）
#   tmux-scroll <pane_id> prompt    前の自分の入力（プロンプト）へ飛ぶ
#   tmux-scroll <pane_id> top|bottom  遡れる範囲の先頭へ / 最新（一番下）へ戻る
# Claude Code は全画面（代替画面）で tmux に履歴を残さず自分でスクロールするので、Claude Code のキーを送る
# （上下は押したキーを渡し、agents/claude/keybindings.json の半ページスクロールで動く。先頭・最新は Ctrl+Home / Ctrl+End）。
# nvim など他の全画面アプリには押したキーをそのまま渡し、shell のペインとコピーモード中は tmux のコピーモードで動かす。
set -u

pane="$1"
action="$2"
case "$action" in
  up) pressed_key=M-p ;;
  down) pressed_key=M-n ;;
  prompt) pressed_key=M-i ;;
  top) pressed_key='M-<' ;;
  bottom) pressed_key='M->' ;;
  *)
    echo "使い方: tmux-scroll <pane_id> up|down|prompt|top|bottom" >&2
    exit 1
    ;;
esac

# shell のペイン・コピーモードで 1 行ごとの間隔（秒）。半画面（20 行前後）がおよそ 0.2〜0.3 秒で流れる
STEP_DELAY=0.008
# Claude Code が待つ時間（秒）。Ctrl+o で閲覧モードに切り替わるより先に { が届くと、入力欄に入ってしまう
TRANSCRIPT_DELAY=0.15

IFS=' ' read -r alternate height in_mode command < <(
  tmux display-message -p -t "$pane" '#{alternate_on} #{pane_height} #{pane_in_mode} #{pane_current_command}'
)
# shell のペイン・コピーモードで動かす行数
lines=$((height / 2))

# 量は Claude Code の半ページ（会話の表示領域の半分）に任せる。1 行スクロールの行数は環境で違い
# （WSL の Windows Terminal では 3 行、Ubuntu では 1 行。実測）、回数で量をそろえられなかったため。
# 半ページは Claude Code が表示領域から計算するので環境によらずそろう（WSL と Ubuntu で同じ量になるのを確認）
claude_pass_key() {
  tmux send-keys -t "$pane" "$pressed_key" 2>/dev/null || true
}

# 先頭・最新は Claude Code 既定の Ctrl+Home / Ctrl+End を送る。keybindings.json の alt+< / alt+> は
# 送っても画面が動かなかった（実測。原因は未確認で、ESC < を alt+< として受け取っていないと推測）
claude_edge() {
  local key=C-End
  [ "$1" = top ] && key=C-Home
  tmux send-keys -t "$pane" "$key" 2>/dev/null || true
}

copy_mode_scroll() {
  local direction="$1" i
  if [ "$in_mode" != 1 ]; then
    # 一番下より下には行けないので、下向きはコピーモードに入らず、キーを shell（zsh）に渡す
    if [ "$direction" = down ]; then
      tmux send-keys -t "$pane" M-n
      return 0
    fi
    tmux copy-mode -e -t "$pane"
  fi
  for ((i = 0; i < lines; i++)); do
    # 一番下まで戻るとコピーモードが自動で抜け（-e）、以降は送れないので止める
    tmux send-keys -t "$pane" -X "scroll-$direction" 2>/dev/null || return 0
    sleep "$STEP_DELAY"
  done
}

copy_mode_edge() {
  if [ "$1" = top ]; then
    [ "$in_mode" = 1 ] || tmux copy-mode -e -t "$pane"
    tmux send-keys -t "$pane" -X history-top
    return 0
  fi
  # 最新へは、コピーモードを抜ければ戻る。コピーモードでなければもう一番下なので、キーを shell（zsh）に渡す
  if [ "$in_mode" = 1 ]; then
    tmux send-keys -t "$pane" -X cancel
  else
    tmux send-keys -t "$pane" "$pressed_key"
  fi
}

claude_prompt() {
  tmux send-keys -t "$pane" C-o
  sleep "$TRANSCRIPT_DELAY"
  tmux send-keys -t "$pane" '{'
}

copy_mode_prompt() {
  if [ "$in_mode" != 1 ]; then
    tmux copy-mode -t "$pane"
    # カーソルを行頭へ。今いるプロンプトの行に当たらず、1 つ前の ❯ の行へ飛ぶように
    tmux send-keys -t "$pane" -X start-of-line
  fi
  tmux send-keys -t "$pane" -X search-backward '^ *❯ '
}

if [ "$in_mode" = 1 ]; then
  target=copy_mode
elif [ "$command" = claude ]; then
  target=claude
elif [ "$alternate" = 1 ]; then
  tmux send-keys -t "$pane" "$pressed_key"
  exit 0
else
  target=copy_mode
fi

case "$target:$action" in
  claude:prompt) claude_prompt ;;
  claude:top | claude:bottom) claude_edge "$action" ;;
  claude:*) claude_pass_key ;;
  *:up | *:down) copy_mode_scroll "$action" ;;
  *:prompt) copy_mode_prompt ;;
  *:top | *:bottom) copy_mode_edge "$action" ;;
esac
