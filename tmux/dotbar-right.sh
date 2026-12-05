#!/usr/bin/env bash
# tmux-dotbar 右側: dev の列ごとの状態 / 負荷 / メモリ / 日付。
# 時刻は tmux.conf 側で tmux 自身の %H:%M として続けて描く（このスクリプトの出力は status-interval ごとに
# 作り直されるため、ここで時刻を出すと最大でその間隔ぶん遅れる。日付と曜日は 1 日 1 回しか変わらないのでここで出す）
# 背景色で塗ったカプセル記号（旧デザイン）は GNOME Terminal(VTE) で上端が欠けて
# 描画される既知の不具合があったため廃止し、前景色のテキスト＋アイコンと
# 通常の罫線文字（│）区切りだけで表現する（starship.toml と揃えた方針）。
# tmux.conf の @tmux-dotbar-status-right から #() で status-interval ごとに呼ばれる。
set -u

SESSION="${1:-}"
TAB=$'\t'

I_CPU=$''   # microchip
I_MEM=$''   # database
I_CLOCK=$'' # clock
DOT=$'●'
SEP='│'

C_BLUE="#61afef"
C_PURPLE="#c678dd"
C_CYAN="#56b6c2"
C_MUTED="#5c6370"
C_FG="#dcdfe4"
C_RED="#e06c75"
C_ON="#98c379"     # CLI 稼働中のドット色
C_OFF="#5c6370"    # シェルに戻った（停止）のドット色
C_ALERT="#e06c75"   # メーターの高負荷
C_WAITING="#d19a66" # hook: 承認・回答待ち（人が対応しないと進まない）
IDLE_DOT=$'○'       # hook: ターン終了・入力待ち（色は稼働中と同じで中抜き）

seg() {
  local color="$1" content="$2"
  printf '#[fg=%s,bold]%s#[default]' "$color" "$content"
}

sep() {
  printf ' #[fg=%s]%s#[default] ' "$C_MUTED" "$SEP"
}

out=""

# dev の束なら、列（プロジェクト）ごとに Claude Code の状態をドットで表示する。
# @dev_role / @dev_project は bin/dev が、@dev_attention は Claude Code の hooks が dev hook 経由で設定する。
# 優先順位: シェルに戻った（停止）> waiting（承認待ち）> idle（入力待ち）> 作業中
# タブは IFS の空白扱いで連続すると1つに詰められるため、空になりうる attention には a: を前置する
if [ -n "$SESSION" ]; then
  columns=""
  while IFS="$TAB" read -r project cmd attention; do
    attention="${attention#a:}"
    dot="$DOT"
    # このシェル名リストは scripts/board.sh の running_projects・tmux.conf の @dev_state と同じもの
    case "$cmd" in
      bash | zsh | sh | dash | fish) color="$C_OFF" ;;
      *)
        case "$attention" in
          waiting) color="$C_WAITING" ;;
          idle) color="$C_ON" dot="$IDLE_DOT" ;;
          *) color="$C_ON" ;;
        esac
        ;;
    esac
    columns="${columns}#[fg=${color}]${dot}#[fg=${C_FG}] ${project}  "
  done < <(tmux list-panes -s -t "=$SESSION" -f "#{==:#{@dev_role},claude}" -F "#{@dev_project}${TAB}#{pane_current_command}${TAB}a:#{@dev_attention}" 2>/dev/null)
  columns="${columns%  }"
  [ -n "$columns" ] && out="${columns}$(sep)"
fi

# 使用率（0〜100）を横棒にする。高負荷（METER_ALERT% 以上）は棒を赤にして目に留まるようにする
meter() {
  local percent="$1" color="$2" cells="$3" on="$4" off="$5"
  local filled=$(((percent * cells + 50) / 100))
  [ "$filled" -gt "$cells" ] && filled="$cells"
  [ "$percent" -ge "$METER_ALERT" ] && color="$C_ALERT"
  local bar_on="" bar_off="" i
  for ((i = 0; i < filled; i++)); do bar_on+="$on"; done
  for ((i = filled; i < cells; i++)); do bar_off+="$off"; done
  printf '#[fg=%s]%s#[fg=%s]%s#[default]' "$color" "$bar_on" "$C_MUTED" "$bar_off"
}

METER_ALERT=80
WEEKDAYS=(日 月 火 水 木 金 土)

load="$(cut -d' ' -f1 /proc/loadavg 2>/dev/null || echo '?')"
# 負荷はコア数で割って使用率に揃える（load 1.0 の重さはコア数で変わるため）
load_percent="$(awk -v l="$load" -v n="$(nproc 2>/dev/null || echo 1)" 'BEGIN {printf("%d", l*100/n)}')"
mem_percent="$(awk '/MemTotal/ {t=$2} /MemAvailable/ {a=$2} END {if (t>0) printf("%d",(t-a)*100/t); else print 0}' /proc/meminfo 2>/dev/null)"
read -r day weekday < <(date '+%m/%d %w')
# 曜日は土曜を青・日曜を赤にする（カレンダーの慣習）
case "$weekday" in
  6) weekday_color="$C_BLUE" ;;
  0) weekday_color="$C_RED" ;;
  *) weekday_color="$C_FG" ;;
esac

out="${out}$(seg "$C_BLUE" "${I_CPU} ")$(meter "$load_percent" "$C_BLUE" 4 '▮' '▯')$(seg "$C_BLUE" " ${load}")$(sep)"
out="${out}$(seg "$C_PURPLE" "${I_MEM} ")$(meter "$mem_percent" "$C_PURPLE" 5 '▰' '▱')$(seg "$C_PURPLE" " ${mem_percent}%")"
# 日時は太い区切り（┃）で他と分け、フルスクリーン時の時計としてひと目で読めるようにする
out="${out}  #[fg=${C_MUTED}]┃#[default] $(seg "$C_CYAN" "${I_CLOCK}") #[fg=${C_MUTED}]${day}#[default] $(seg "$weekday_color" "${WEEKDAYS[$weekday]}")  "

printf '%s' "${out}"
