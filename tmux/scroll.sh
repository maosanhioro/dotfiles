#!/usr/bin/env bash
# tmux の Alt+p / Alt+n / Alt+i から呼ぶスクロール操作（tmux.conf の「スクロール」参照）。
#   tmux-scroll <pane_id> up|down   見えている範囲の半分を 1 行ずつ小刻みに動かす（一気に飛ばず、目で追える）
#   tmux-scroll <pane_id> prompt    前の自分の入力（プロンプト）へ飛ぶ
# Claude Code は全画面（代替画面）で tmux に履歴を残さず自分でスクロールするので、Claude Code のキーを送る。
# nvim など他の全画面アプリには押したキーをそのまま渡し、shell のペインとコピーモード中は tmux のコピーモードで動かす。
set -u

pane="$1"
action="$2"
case "$action" in
  up) pressed_key=M-p ;;
  down) pressed_key=M-n ;;
  prompt) pressed_key=M-i ;;
  *)
    echo "使い方: tmux-scroll <pane_id> up|down|prompt" >&2
    exit 1
    ;;
esac

# shell のペイン・コピーモードで 1 行ごとの間隔（秒）。半画面（20 行前後）がおよそ 0.2〜0.3 秒で流れる
STEP_DELAY=0.008
# Claude Code の 1 行スクロール（scroll:lineUp/lineDown）は 1 回で 3 行動く（既定の速さでの実測。/scroll-speed を変えると変わると推測）
CLAUDE_LINES_PER_KEY=3
# Claude Code に 1 回送るごとの間隔（秒）。1 回で 3 行動くので、shell より間を空けて同じくらいの時間で流す
CLAUDE_STEP_DELAY=0.025
# Claude Code が待つ時間（秒）。Ctrl+o で閲覧モードに切り替わるより先に { が届くと、入力欄に入ってしまう
TRANSCRIPT_DELAY=0.15

IFS=' ' read -r alternate height in_mode command < <(
  tmux display-message -p -t "$pane" '#{alternate_on} #{pane_height} #{pane_in_mode} #{pane_current_command}'
)
# shell のペイン・コピーモードで動かす行数（Claude Code は claude_viewport で測る）
lines=$((height / 2))

# Claude Code の会話の表示領域の高さ。入力欄は上下を ─ の罫線で挟まれているので、
# 画面の下から 2 本目の罫線より上を会話の表示領域とみなす。見つからない（確認ダイアログの表示中など）・
# ペインの 1/3 未満（会話の中の区切り線を拾った等）のときはペインの高さを使う
claude_viewport() {
  local rows
  rows="$(tmux capture-pane -p -t "$pane" | awk '/^─/ { n++; prev = last; last = NR } END { if (n >= 2) print prev - 1 }')"
  if [ -n "$rows" ] && [ "$rows" -ge $((height / 3)) ]; then
    echo "$rows"
  else
    echo "$height"
  fi
}

# Claude Code 側の 1 行スクロールのキー（agents/claude/keybindings.json）。
# Claude Code の既定のキーと重ならず、Ctrl を含まない（取りこぼしても入力欄の Ctrl+u 等にならない）ものを選んだ。
# tmux の Alt+j/k（ペイン移動）とは別物: send-keys は tmux のキー割り当てを通らずにペインへ届く
claude_scroll() {
  local key=M-j i presses
  [ "$1" = up ] && key=M-k
  presses=$(($(claude_viewport) / 2 / CLAUDE_LINES_PER_KEY))
  [ "$presses" -ge 1 ] || presses=1
  for ((i = 0; i < presses; i++)); do
    tmux send-keys -t "$pane" "$key" 2>/dev/null || return 0
    sleep "$CLAUDE_STEP_DELAY"
  done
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

case "$action" in
  up | down) "${target}_scroll" "$action" ;;
  prompt) "${target}_prompt" ;;
esac
