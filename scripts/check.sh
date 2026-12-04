#!/usr/bin/env bash
# dev check: Claude Code の hooks から呼ぶ、LLM を使わない機械的な判定。
#   bash-guard     PreToolUse(Bash)  戻せない git 操作を拒否・確認に回し、宣言された検証コマンドは確認なしで通す
#   bash-done      PostToolUse(Bash) 宣言された検証コマンドが成功したら、その時点の差分を「検証済み」として記録する
#   stop           Stop              未コミットの差分について、検証・テスト・ドキュメントの漏れを 1 回だけ指摘する
#   edited         PostToolUse(Edit|Write) 宣言された編集直後の検査（format / lint）を走らせる
#   reviewer-bash  Reviewer サブエージェントの PreToolUse(Bash)  読み取り系のコマンドだけを通す
# 宣言はプロジェクトの AGENTS.md（dev init が置く）に "- <key>: `値`" の形で書く（project_decl）。
# 権限ルールはセキュリティ境界ではない（書き方を変えればすり抜けられる）。ここは事故を防ぐための網で、
# 最後の砦は承認と git の履歴である
set -euo pipefail

. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"

# 保護対象のブランチ。~/.zshrc.local の DEV_PROTECTED_BRANCHES（空白区切り）で足せる
PROTECTED_BRANCHES="main master ${DEV_PROTECTED_BRANCHES:-}"
# ソースとテストの見分け方（粗い既定値。プロジェクトの "- sources:" "- tests:" で上書きできる）
DEFAULT_SOURCES='\.(sh|bash|zsh|py|js|mjs|cjs|ts|tsx|jsx|go|rs|rb|php|java|kt|swift|c|h|cc|cpp|hpp|cs|lua|dart|vue|svelte)$'
DEFAULT_TESTS='(^|/)(tests?|spec|__tests__)/|[._-](test|spec)\.[^/]+$|(^|/)test_[^/]+$'

INPUT=""
read_input() {
  INPUT="$(cat)"
}

field() {
  jq -r "$1 // empty" <<<"$INPUT"
}

project_dir() {
  local dir
  dir="$(field .cwd)"
  dir="${CLAUDE_PROJECT_DIR:-${dir:-$PWD}}"
  git -C "$dir" rev-parse --show-toplevel 2>/dev/null || echo "$dir"
}

# PreToolUse の判定を返す（allow / ask / deny）
decide() {
  jq -n --arg d "$1" --arg r "$2" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}'
  exit 0
}

# 宣言どおりの形で実行された検証コマンドか（パイプを付けると失敗が隠れるため、末尾の 2>&1 だけ許す）
is_verify_command() {
  local root="$1" command="$2" declared
  command="$(sed -e 's/[[:space:]]*$//' -e 's/[[:space:]]*2>&1$//' <<<"$command")"
  while IFS= read -r declared; do
    [ -n "$declared" ] && [ "$command" = "$declared" ] && return 0
  done < <(project_decl "$root" verify)
  return 1
}

is_protected() {
  local branch="$1" protected
  for protected in $PROTECTED_BRANCHES; do
    [ "$branch" = "$protected" ] && return 0
  done
  return 1
}

cmd_bash_guard() {
  local command root branch
  read_input
  command="$(field .tool_input.command)"
  [ -n "$command" ] || exit 0
  root="$(project_dir)"

  # 判定は「データ」を除いたコマンドで行う（コミットメッセージや grep のパターン、別コマンドに渡す文章に
  # 「reset --hard」などが含まれても止めないため）。その分、引用符で包めばすり抜けられる
  command="$(without_data "$command")"

  if grep -qE '\bgit\b.*\bpush\b.*([[:space:]]-[a-zA-Z]*f\b|--force|[[:space:]]\+[^[:space:]]+)' <<<"$command"; then
    decide deny "force push は禁止しています（履歴を壊すため）。必要ならユーザーが手で実行します"
  fi
  if grep -qE '\bgit\b.*\breset\b.*--hard' <<<"$command"; then
    decide deny "git reset --hard は禁止しています（未コミットの作業が戻せなくなるため）。必要ならユーザーが手で実行します"
  fi
  if grep -qE '\bgit\b.*\b(filter-branch|filter-repo)\b' <<<"$command"; then
    decide deny "履歴の書き換えは禁止しています。必要ならユーザーが手で実行します"
  fi
  if grep -qE '\bgit\b.*\bpush\b' <<<"$command"; then
    decide ask "push は確認してから実行します"
  fi
  if grep -qE '\bgit\b.*\bbranch\b.*[[:space:]](-[dD]|--delete)\b' <<<"$command"; then
    decide ask "ブランチの削除は確認してから実行します"
  fi
  if grep -qE '\bgit\b.*\b(commit|merge|rebase|cherry-pick|revert|am)\b' <<<"$command"; then
    branch="$(git -C "$root" branch --show-current 2>/dev/null || true)"
    if [ -n "$branch" ] && is_protected "$branch"; then
      decide ask "保護対象のブランチ（${branch}）を変更する操作は確認してから実行します"
    fi
  fi
  if is_verify_command "$root" "$(field .tool_input.command)"; then
    decide allow "宣言された検証コマンド"
  fi
  exit 0
}

# コマンドから引用符の中身とヒアドキュメントの本文（どちらもデータ）を取り除く
without_data() {
  awk '
    heredoc != "" { if ($0 == heredoc) heredoc = ""; next }
    {
      line = $0
      if (match(line, /<<-?[[:space:]]*["\047]?[A-Za-z_]+/)) {
        tag = substr(line, RSTART, RLENGTH)
        sub(/^<<-?[[:space:]]*["\047]?/, "", tag)
        heredoc = tag
      }
      gsub(/\047[^\047]*\047/, "", line)
      gsub(/"[^"]*"/, "", line)
      print line
    }' <<<"$1"
}

state_dir_for() {
  local key
  key="$(printf '%s' "$1" | sha1sum | cut -c1-16)"
  echo "$DEV_STATE_DIR/check/$key"
}

# 未コミットの変更（追跡外のファイルを含む）の指紋。変更が無ければ空
diff_signature() {
  local root="$1"
  [ -n "$(git -C "$root" status --porcelain 2>/dev/null)" ] || return 0
  {
    git -C "$root" diff HEAD --binary 2>/dev/null || git -C "$root" diff --binary
    git -C "$root" ls-files -o --exclude-standard -z | (cd "$root" && xargs -0 -r sha1sum)
  } | sha1sum | cut -c1-40
}

command_key() {
  printf '%s' "$1" | sha1sum | cut -c1-16
}

cmd_bash_done() {
  local command root dir
  read_input
  command="$(field .tool_input.command)"
  root="$(project_dir)"
  is_verify_command "$root" "$command" || exit 0
  dir="$(state_dir_for "$root")/verified"
  mkdir -p "$dir"
  diff_signature "$root" >"$dir/$(command_key "$(sed -e 's/[[:space:]]*$//' -e 's/[[:space:]]*2>&1$//' <<<"$command")")"
  exit 0
}

# 変更ファイルのどれかが宣言のパターン（bash の glob。* は / も含めて当たる）に当たるか
any_file_matches() {
  local glob="$1" files="$2" file
  while IFS= read -r file; do
    # shellcheck disable=SC2053 # 右辺は宣言どおりのパターンとして照合する
    [ -n "$file" ] && [[ "$file" == $glob ]] && return 0
  done <<<"$files"
  return 1
}

changed_files() {
  git -C "$1" status --porcelain --untracked-files=all | cut -c4- | sed 's/.* -> //'
}

cmd_stop() {
  local root signature state verify_cmds=() missing=() files sources tests source_changed test_changed issues=() rule glob doc
  read_input
  [ "$(field .stop_hook_active)" = "true" ] && exit 0
  root="$(project_dir)"
  git -C "$root" rev-parse --git-dir >/dev/null 2>&1 || exit 0
  signature="$(diff_signature "$root")"
  [ -n "$signature" ] || exit 0
  state="$(state_dir_for "$root")"
  # 同じ変更のまとまりには 1 回だけ指摘する（不要と判断して止めれば、そのまま先へ進める）
  [ "$(cat "$state/last-blocked" 2>/dev/null || true)" != "$signature" ] || exit 0

  files="$(changed_files "$root")"
  mapfile -t verify_cmds < <(project_decl "$root" verify)
  if [ "${#verify_cmds[@]}" -gt 0 ]; then
    local cmd
    for cmd in "${verify_cmds[@]}"; do
      [ "$(cat "$state/verified/$(command_key "$cmd")" 2>/dev/null || true)" = "$signature" ] || missing+=("$cmd")
    done
    [ "${#missing[@]}" -eq 0 ] ||
      issues+=("最後の変更以降に成功していない検証コマンド: $(printf '`%s` ' "${missing[@]}")（宣言どおりの形で、パイプを付けずに実行する）")

    sources="$(project_decl "$root" sources | head -1)"
    tests="$(project_decl "$root" tests | head -1)"
    test_changed="$(grep -E -- "${tests:-$DEFAULT_TESTS}" <<<"$files" || true)"
    source_changed="$(grep -E -- "${sources:-$DEFAULT_SOURCES}" <<<"$files" | grep -vE -- "${tests:-$DEFAULT_TESTS}" || true)"
    [ -z "$source_changed" ] || [ -n "$test_changed" ] ||
      issues+=("ソースを変えたがテストが変わっていない: $(paste -sd' ' <<<"$source_changed")")
  fi

  while IFS= read -r rule; do
    glob="${rule%% -> *}"
    doc="${rule##* -> }"
    [ "$glob" != "$rule" ] || continue
    if any_file_matches "$glob" "$files"; then
      grep -qxF -- "$doc" <<<"$files" || issues+=("${glob} を変えたが ${doc} を更新していない")
    fi
  done < <(project_decl "$root" docs | sed 's/`[[:space:]]*->[[:space:]]*`/ -> /')

  [ "${#issues[@]}" -gt 0 ] || exit 0
  mkdir -p "$state"
  echo "$signature" >"$state/last-blocked"
  jq -n --arg r "$(printf '完了の定義（AGENTS.md）に照らした機械的な確認です。\n%s\n対応するか、不要と判断したら理由を一言述べてそのまま終えてください（同じ変更には再度指摘しません）。' "$(printf -- '- %s\n' "${issues[@]}")")" \
    '{decision: "block", reason: $r}'
}

cmd_edited() {
  local file root check quoted
  read_input
  file="$(field .tool_input.file_path)"
  [ -n "$file" ] && [ -f "$file" ] || exit 0
  root="$(project_dir)"
  case "$file" in "$root"/*) ;; *) exit 0 ;; esac
  quoted="$(printf '%q' "$file")"
  while IFS= read -r check; do
    [ -n "$check" ] || continue
    (cd "$root" && timeout 60 bash -c "${check//\{file\}/$quoted}") >&2 || exit 2
  done < <(project_decl "$root" edit-check)
  exit 0
}

# Reviewer は読むだけ。パイプでつないだ各段が読み取り系で、リダイレクトやコマンド置換が無いものだけ通す
cmd_reviewer_bash() {
  local command root segment
  read_input
  command="$(field .tool_input.command)"
  root="$(project_dir)"
  is_verify_command "$root" "$command" && decide allow "宣言された検証コマンド"
  if grep -qE '[;&<>`]|\$\(' <<<"$command"; then
    decide deny "Reviewer は読み取り専用です（; & リダイレクト コマンド置換は使えません）"
  fi
  while IFS= read -r segment; do
    segment="$(sed -e 's/^[[:space:]]*//' <<<"$segment")"
    grep -qE '^(git (diff|log|show|status|blame|ls-files|rev-parse|branch --show-current)|ls|cat|head|tail|wc|grep|rg|sort|uniq|cut)( |$)' <<<"$segment" ||
      decide deny "Reviewer が使えるのは git の読み取り系と ls/cat/head/tail/wc/grep/rg/sort/uniq/cut だけです: ${segment}"
  done < <(tr '|' '\n' <<<"$command")
  decide allow "読み取り系のコマンド"
}

case "${1:-}" in
  bash-guard) cmd_bash_guard ;;
  bash-done) cmd_bash_done ;;
  stop) cmd_stop ;;
  edited) cmd_edited ;;
  reviewer-bash) cmd_reviewer_bash ;;
  *)
    echo "使い方: dev check <bash-guard|bash-done|stop|edited|reviewer-bash>（Claude Code の hooks から呼ぶ）" >&2
    exit 1
    ;;
esac
