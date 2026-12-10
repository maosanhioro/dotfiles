#!/usr/bin/env bash
# dev board: プロジェクト間の掲示板。
#   - 掲示板は発信元のプロジェクトごとに 1 ファイル（$DEV_DATA_DIR/board/<名前>.md）。リポジトリの外に置く
#   - 受け手が「関係するプロジェクト」を宣言し（relations/<自分>）、関係先の掲示板を pull して読む。
#     発信側は依存先を知らなくてよい
#   - 既読は read/<自分>/<発信元> に最後に読んだ投稿の番号を持つ
# 掲示板が正本。cross-session messaging は起動中の相手への合図にだけ使う（Claude が SendMessage で送る。
# シェルから送る公式の手段が無いため、post は合図先の候補を出すところまでを受け持つ）
set -euo pipefail

. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"

BOARD_DIR="$DEV_DATA_DIR/board"
RELATIONS_DIR="$DEV_DATA_DIR/relations"
READ_DIR="$DEV_DATA_DIR/read"
TAB=$'\t'

usage() {
  cat <<'USAGE'
使い方: dev board <subcommand>

  post                    標準入力の本文を自分の掲示板に書き、合図先の候補（起動中のセッション）を表示する
  unread [--peek]         関係先の掲示板の未読を表示して既読にする（--peek は既読にしない）
  show [名前]             掲示板を表示（既定: 自分）
  relate <名前>...        関係するプロジェクトを宣言する（その掲示板を読むようになる）
  unrelate <名前>...      宣言を外す
  relations               自分の宣言と、自分を宣言しているプロジェクトを表示

「自分」は今いる git リポジトリ（Claude Code の hook からは CLAUDE_PROJECT_DIR）。
本文には意図と影響だけを書く（何を変えたか・なぜ・誰に影響しうるか・移行期限）。正確な仕様は相手のリポジトリを読む。
USAGE
}

die() {
  echo "dev board: $*" >&2
  exit 1
}

# 名前はファイル名に使うため、project_name が作る文字だけを受け付ける
check_name() {
  [[ "$1" =~ ^[A-Za-z0-9_-]+$ ]] || die "名前に使えない文字があります: $1"
}

self_name() {
  local dir="${CLAUDE_PROJECT_DIR:-$PWD}"
  project_name "$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || echo "$dir")"
}

related_of() {
  local file="$RELATIONS_DIR/$1"
  [ -f "$file" ] || return 0
  grep -v '^$' "$file" || true
}

# 自分を関係先に宣言しているプロジェクト（合図の宛先の候補）
subscribers_of() {
  [ -d "$RELATIONS_DIR" ] || return 0
  # grep -r の順序はファイルシステム次第なので並べ替えて固定する
  grep -rlxF -- "$1" "$RELATIONS_DIR" 2>/dev/null | xargs -r -n1 basename | sort
}

# dev の列で Claude Code が動いているプロジェクト
running_projects() {
  command -v tmux >/dev/null 2>&1 || return 0
  tmux list-panes -a -F "#{@dev_role}${TAB}#{@dev_project}${TAB}#{pane_current_command}" 2>/dev/null |
    awk -F'\t' '$1 == "claude" && $3 !~ /^(bash|zsh|sh|dash|fish)$/ { print $2 }' | sort -u
}

cmd_post() {
  local me body id board targets
  me="$(self_name)"
  body="$(cat)"
  [ -n "${body//[[:space:]]/}" ] || die "本文が空です（標準入力で渡してください）"
  id="$(date +%s%N)"
  board="$BOARD_DIR/$me.md"
  mkdir -p "$BOARD_DIR"
  printf '## %s #%s\n\n%s\n\n' "$(date '+%F %T')" "$id" "$body" >>"$board"
  echo "掲示板に書きました: $board"

  targets="$(comm -12 <(subscribers_of "$me" | sort -u) <(running_projects))"
  if [ -z "$targets" ]; then
    echo "合図先の候補: なし（${me} を関係先に宣言している起動中のセッションはありません）"
    return 0
  fi
  echo "合図先の候補（${me} を関係先に宣言している起動中のセッション）:"
  sed 's/^/  /' <<<"$targets"
  echo "このうち投稿の「誰に影響しうるか」に当たる宛先へ（迷ったら送る）、SendMessage で「${me} の掲示板に影響のある変更を書きました。dev board unread で確認してください」とだけ送ってください（本文は送らない）"
}

# 関係先の掲示板の未読を出す。mark=1 なら既読にする
show_unread() {
  local me="$1" mark="$2" source board last newest
  while IFS= read -r source; do
    board="$BOARD_DIR/$source.md"
    [ -f "$board" ] || continue
    last="$(cat "$READ_DIR/$me/$source" 2>/dev/null || echo 0)"
    # 見出し "## 日時 #番号" で投稿を区切り、番号が既読より新しいものだけ出す（番号は桁数がそろった時刻）
    awk -v last="$last" -v src="$source" '
      /^## .* #[0-9]+$/ { id = $NF; sub(/^#/, "", id); show = (length(id) > length(last) || (length(id) == length(last) && id > last)) }
      show { if (!printed) { printf "### %s の掲示板\n\n", src; printed = 1 } print }
    ' "$board"
    newest="$(sed -n 's/^## .* #\([0-9][0-9]*\)$/\1/p' "$board" | tail -1)"
    if [ "$mark" -eq 1 ] && [ -n "$newest" ]; then
      mkdir -p "$READ_DIR/$me"
      echo "$newest" >"$READ_DIR/$me/$source"
    fi
  done < <(related_of "$me")
}

cmd_unread() {
  local mark=1
  [ "${1:-}" = "--peek" ] && mark=0
  show_unread "$(self_name)" "$mark"
}

# SessionStart hook 用。未読があるときだけ、Claude への前置きを付けて出す（無ければ何も出さない＝枠を使わない）
cmd_session_start() {
  local unread
  unread="$(show_unread "$(self_name)" 1)"
  [ -n "$unread" ] || return 0
  printf '%s\n\n%s\n' "関係先プロジェクトの掲示板に未読の投稿があります（dev board。正確な仕様は相手のリポジトリを読んで確かめる）:" "$unread"
}

cmd_show() {
  local name="${1:-$(self_name)}"
  check_name "$name"
  [ -f "$BOARD_DIR/$name.md" ] || { echo "${name} の掲示板はまだありません"; return 0; }
  cat "$BOARD_DIR/$name.md"
}

cmd_relate() {
  local me name file
  [ $# -gt 0 ] || die "使い方: dev board relate <名前>..."
  me="$(self_name)"
  file="$RELATIONS_DIR/$me"
  mkdir -p "$RELATIONS_DIR"
  touch "$file"
  for name in "$@"; do
    check_name "$name"
    [ "$name" != "$me" ] || die "自分自身は宣言できません"
    grep -qxF -- "$name" "$file" || echo "$name" >>"$file"
  done
  echo "${me} の関係先: $(related_of "$me" | paste -sd' ')"
}

cmd_unrelate() {
  local me file name tmp
  [ $# -gt 0 ] || die "使い方: dev board unrelate <名前>..."
  me="$(self_name)"
  file="$RELATIONS_DIR/$me"
  [ -f "$file" ] || { echo "${me} の関係先はありません"; return 0; }
  tmp="$(mktemp)"
  cp "$file" "$tmp"
  for name in "$@"; do
    grep -vxF -- "$name" "$tmp" >"$tmp.next" || true
    mv "$tmp.next" "$tmp"
  done
  mv "$tmp" "$file"
  echo "${me} の関係先: $(related_of "$me" | paste -sd' ')"
}

cmd_relations() {
  local me
  me="$(self_name)"
  echo "${me} が読む関係先: $(related_of "$me" | paste -sd' ')"
  echo "${me} を読んでいるプロジェクト: $(subscribers_of "$me" | paste -sd' ')"
}

# dev が一緒に開いたプロジェクトどうしで、どちら向きにも宣言が無い組を "a↔b" で出す
cmd_missing_relations() {
  local names=() root i j a b out=""
  for root in "$@"; do names+=("$(project_name "$root")"); done
  for ((i = 0; i < ${#names[@]}; i++)); do
    for ((j = i + 1; j < ${#names[@]}; j++)); do
      a="${names[$i]}" b="${names[$j]}"
      related_of "$a" | grep -qxF -- "$b" && continue
      related_of "$b" | grep -qxF -- "$a" && continue
      out="${out:+$out }${a}↔${b}"
    done
  done
  echo "$out"
}

subcommand="${1:-help}"
[ $# -eq 0 ] || shift
case "$subcommand" in
  post) cmd_post ;;
  unread) cmd_unread "$@" ;;
  session-start) cmd_session_start ;;
  show) cmd_show "$@" ;;
  relate) cmd_relate "$@" ;;
  unrelate) cmd_unrelate "$@" ;;
  relations) cmd_relations ;;
  related-of) check_name "${1:-}"; related_of "$1" ;;
  missing-relations) cmd_missing_relations "$@" ;;
  help | -h | --help) usage ;;
  *) die "不明なサブコマンド: $subcommand（dev board help）" ;;
esac
