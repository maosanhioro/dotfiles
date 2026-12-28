#!/usr/bin/env bash
# dev check: Claude Code の hooks から呼ぶ、LLM を使わない機械的な判定。
#   bash-guard     PreToolUse(Bash)  戻せない git 操作を拒否・確認に回し、宣言された検証コマンドは確認なしで通す
#   bash-done      PostToolUse(Bash) 宣言された検証コマンドが成功したら、その時点の差分を「検証済み」として記録する
#   stop           Stop              返事が英語なら日本語で書き直させ、未コミットの差分について、検証・テスト・ドキュメントの漏れを 1 回だけ指摘する
#   edited         PostToolUse(Edit|Write) 宣言された編集直後の検査（format / lint）を走らせる
#   reviewer-bash  Reviewer サブエージェントの PreToolUse(Bash)  読み取り系のコマンドだけを通す
#   session-start  SessionStart      宣言が未承認・承認後に変更されていれば知らせる
# 宣言はプロジェクトの AGENTS.md（dev init が置く）に "- <key>: `値`" の形で書く（project_decl）。
# ユーザーが dev trust で承認した宣言だけが有効（scripts/lib.sh の project_trust_state）。
# 権限ルールはセキュリティ境界ではない（書き方を変えればすり抜けられる）。ここは事故を防ぐための網で、
# 最後の砦は承認と git の履歴である
set -euo pipefail

. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"

# 保護対象のブランチ。~/.zshrc.local の DEV_PROTECTED_BRANCHES（空白区切り）で足せる
PROTECTED_BRANCHES="main master ${DEV_PROTECTED_BRANCHES:-}"
# 1 なら保護対象のブランチへの push を拒否する（既定は確認のみ）。auto モードでは確認が人に届かないため、
# 共有リポジトリを扱う環境（会社の WSL など）でだけ ~/.zshrc.local で有効にする
DENY_PROTECTED_PUSH="${DEV_DENY_PROTECTED_PUSH:-0}"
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

# git のサブコマンドとしての push（`git -C x push` は含め、`git stash push` は含めない）
GIT_PUSH_RE='\bgit\b([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+push\b'

# コマンド中の push の宛先に保護対象のブランチがあれば、その名前を出して 0 を返す。
# 改行と ; & | で区切った各部分の push をそれぞれ判定する（どれか 1 つでも当たれば拒否）
protected_push_target() {
  local root="$1" command="$2" part
  while IFS= read -r part; do
    grep -qE "$GIT_PUSH_RE" <<<"$part" || continue
    push_part_target "$root" "$(sed -E "s/.*${GIT_PUSH_RE}//" <<<"$part")" && return 0
  # 行末の \ で続けた行はつなげ、括弧（サブシェル）も区切りとして扱う
  done < <(sed -z 's/\\\n/ /g' <<<"$command" | tr ';&|()' '\n\n\n\n\n')
  return 1
}

# push の引数（push より後ろ）から宛先を判定する。宛先を書かない push は、今のブランチの上流（無ければ今の
# ブランチ名）に送るものとみなす（push.default の既定に合わせた近似。上流はプロジェクト直下のリポジトリで見る）
push_part_target() {
  local root="$1" args=() positional=() arg ref upstream skip_next=0 tags=0
  read -ra args <<<"$2"
  for arg in "${args[@]}"; do
    if [ "$skip_next" = 1 ]; then skip_next=0; continue; fi
    case "$arg" in
      --all | --mirror | --branches) echo "全ブランチ"; return 0 ;;
      --tags) tags=1 ;;
      # 値を次の引数に取るオプション（値を位置引数と数えないため）
      -o | --push-option | --repo | --receive-pack | --exec) skip_next=1 ;;
      -*) ;;
      *) positional+=("$arg") ;;
    esac
  done
  if [ "${#positional[@]}" -ge 2 ]; then
    for ref in "${positional[@]:1}"; do
      ref="${ref#+}"
      ref="${ref##*:}"
      [ "$ref" = HEAD ] && ref="$(git -C "$root" branch --show-current 2>/dev/null || true)"
      ref="${ref#refs/heads/}"
      is_protected "$ref" && { echo "$ref"; return 0; }
    done
    return 1
  fi
  # 宛先なしの --tags はタグだけを送る
  [ "$tags" = 1 ] && return 1
  upstream="$(git -C "$root" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)"
  ref="${upstream#*/}"
  [ -n "$ref" ] || ref="$(git -C "$root" branch --show-current 2>/dev/null || true)"
  [ -n "$ref" ] && is_protected "$ref" && { echo "$ref"; return 0; }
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
  # 承認は人がするもの。Claude が自分で承認すると、他人の宣言を有効にできてしまう
  if grep -qE '((^|[;&|(])[[:space:]]*|/)dev[[:space:]]+trust\b|\btrust_project\b|share/dev/trust' <<<"$command"; then
    decide deny "宣言の承認（dev trust）はユーザーが端末（列の下の shell ペイン）で実行します。Claude は実行・変更しません"
  fi
  if [ "$DENY_PROTECTED_PUSH" = 1 ] && grep -qE '\bgit\b.*\bpush\b' <<<"$command"; then
    local target
    if target="$(protected_push_target "$root" "$command")"; then
      decide deny "保護対象のブランチ（${target}）への push はこの環境では禁止しています（DEV_DENY_PROTECTED_PUSH=1）。作業ブランチに push して PR を作るか、ユーザーが手で実行します"
    fi
  fi
  if grep -qE '\bgit\b.*\bpush\b' <<<"$command"; then
    decide ask "push は確認してから実行します"
  fi
  if grep -qE '\bgit\b.*\bbranch\b.*[[:space:]](-[dD]|--delete)\b' <<<"$command"; then
    decide ask "ブランチの削除は確認してから実行します"
  fi
  # リポジトリが独自の core.hooksPath を持つと全体の pre-commit が動かないため、Claude のコミットはここでも検査する。
  # 実行前の時点なので、同じコマンドの中で git add したものは見えない。commit -a は未ステージの変更も含めて見る
  if grep -qE '\bgit\b.*\bcommit\b' <<<"$command"; then
    local found scope=()
    grep -qE '\bcommit\b.*([[:space:]]-[a-zA-Z]*a|[[:space:]]--all\b)' <<<"$command" && scope=(--all)
    if ! found="$(cd "$root" && "$REPO_DIR/scripts/secret-scan.sh" "${scope[@]}" 2>&1)"; then
      # secret-scan.sh の「--no-verify で飛ばす」の案内は、この検査には効かないので差し替える
      decide deny "$(grep -v -- '--no-verify' <<<"$found")
外すか、誤検知ならその行に \"secret-scan: allow\" と書く。判断に迷えばユーザーに伝える"
    fi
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
  # hook が時間切れで止められても index.lock を残さないよう、ロックを取らせない
  [ -n "$(git --no-optional-locks -C "$root" status --porcelain 2>/dev/null)" ] || return 0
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
  git --no-optional-locks -C "$1" status --porcelain --untracked-files=all | cut -c4- | sed 's/.* -> //'
}

# 最後の返事の本文（Stop の入力の last_assistant_message。無ければ transcript の末尾から、このターンの最後の assistant の文）。
# transcript は末尾 200 行だけ読み、利用者の発言（tool_result でない user 行）に当たったら前のターンなので打ち切る。
# サブエージェントの行（isSidechain）と、利用者の発言でない差し込み（isMeta）は飛ばす。
# transcript を読むのは last_assistant_message を渡さない古い版の Claude Code のため。読めなければ空を返し、言語の確認を飛ばす
last_reply() {
  local text transcript
  text="$(field .last_assistant_message)"
  if [ -z "$text" ]; then
    transcript="$(field .transcript_path)"
    [ -n "$transcript" ] && [ -f "$transcript" ] || return 0
    text="$(tac "$transcript" | head -n 200 | jq -rs '
      reduce .[] as $l ({done: false, text: ""};
        if .done or ($l.isSidechain == true) or ($l.isMeta == true) then .
        elif $l.type == "assistant" then
          ([$l.message.content[]? | select(.type == "text") | .text] | join("\n")) as $t
          | if $t != "" then {done: true, text: $t} else . end
        elif $l.type == "user" and ([[$l.message.content] | flatten[] | select(type == "object" and .type == "tool_result")] | length) == 0 then
          {done: true, text: ""}
        else . end)
      | .text' 2>/dev/null || true)"
  fi
  printf '%s' "$text"
}

# 返事が英語で書かれているか。コードブロック・インラインコード・URL・パスやファイル名の形・識別子（_ や数字を含む語、
# 大文字だけの語、camelCase）を除き、英字が 60 字以上で、かなと漢字が英字の 1 割より少なければ英語とみなす
# （日本語の文は、識別子が混ざってもかなか漢字を必ず含む。表に識別子を並べた日本語の返事を英語と取らないよう、識別子は数えない）。
# python3 が無い・失敗したときは英語とみなさない（確認を飛ばし、毎回差し戻すことはしない）
reply_is_english() {
  python3 -I -c '
import re, sys
text = sys.stdin.read()
text = re.sub(r"```.*?```", " ", text, flags=re.S)
text = re.sub(r"`[^`\n]*`", " ", text)
text = re.sub(r"https?://[!-~]+", " ", text)
text = re.sub(r"[\w.~-]*[/.][\w./~-]+", " ", text, flags=re.A)
text = re.sub(r"\b\w*[_\d]\w*\b|\b[A-Z]{2,}\b|\b[A-Za-z]*[a-z][A-Z]\w*\b", " ", text, flags=re.A)
latin = len(re.findall(r"[A-Za-z]", text))
japanese = len(re.findall(r"[\u3040-\u30ff\u4e00-\u9fff]", text))
sys.exit(0 if latin >= 60 and japanese * 10 < latin else 1)
'
}

# 未コミットの差分について、検証・テスト・ドキュメントの漏れを issues に足す。
# 同じ変更のまとまりには 1 回だけ指摘する（不要と判断して止めれば、そのまま先へ進める）
collect_diff_issues() {
  local root signature state verify_cmds=() missing=() files sources tests source_changed test_changed rule glob doc
  root="$(project_dir)"
  git -C "$root" rev-parse --git-dir >/dev/null 2>&1 || return 0
  signature="$(diff_signature "$root")"
  [ -n "$signature" ] || return 0
  state="$(state_dir_for "$root")"
  [ "$(cat "$state/last-blocked" 2>/dev/null || true)" != "$signature" ] || return 0

  local before="${#issues[@]}"
  files="$(changed_files "$root")"
  case "$(project_trust_state "$root")" in
    untrusted | changed)
      issues+=("AGENTS.md の宣言が未承認（または承認後に変わった）ため、検証・テスト・ドキュメントの確認をしていない。ユーザーに、列の下の shell ペインで dev trust を実行して承認するよう頼む") ;;
  esac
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

  if [ "${#issues[@]}" -gt "$before" ]; then
    mkdir -p "$state"
    echo "$signature" >"$state/last-blocked"
  fi
}

cmd_stop() {
  issues=()
  read_input
  [ "$(field .stop_hook_active)" = "true" ] && exit 0
  # 返事の言語（既定は日本語。~/.zshrc.local の DEV_REPLY_LANG で変えられ、ja 以外なら確かめない）。
  # 長い作業や英語の道具の出力のあとに英語へ流れることがあり、利用者が読めない。差分の指摘と同じ 1 回の差し戻しで伝える
  if [ "${DEV_REPLY_LANG:-ja}" = "ja" ] && last_reply | reply_is_english; then
    issues+=("返事の本文が英語だった。利用者とは日本語で話す決まり（~/.claude/CLAUDE.md）。同じ内容を日本語で書き直して送る（コード・コマンド・識別子はそのままでよい）")
  fi
  collect_diff_issues

  [ "${#issues[@]}" -gt 0 ] || exit 0
  jq -n --arg r "$(printf '完了の定義（AGENTS.md）と返事の決まりに照らした機械的な確認です。\n%s\n対応するか、不要と判断したら理由を一言述べてそのまま終えてください（同じ変更には再度指摘しません）。' "$(printf -- '- %s\n' "${issues[@]}")")" \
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
    # 読み取り系でも、ファイルに書き出す・別のコマンドを実行するオプションがある
    # uniq は 2 つ目のファイル引数に書き出す
    if grep -qE -- '(^|[[:space:]])(--output|--pre|--ext-diff|--compress-program|--hostname-bin)([=[:space:]]|$)' <<<"$segment" ||
      grep -qE -- '^sort\b.*[[:space:]]-[a-zA-Z]*o' <<<"$segment" ||
      awk '$1 == "uniq" { n = 0; for (i = 2; i <= NF; i++) if ($i !~ /^-/) n++; exit !(n >= 2) } { exit 1 }' <<<"$segment"; then
      decide deny "Reviewer は読み取り専用です（書き出し・外部コマンド実行のオプションは使えません）: ${segment}"
    fi
  done < <(tr '|' '\n' <<<"$command")
  decide allow "読み取り系のコマンド"
}

cmd_session_start() {
  local root state
  read_input
  root="$(project_dir)"
  state="$(project_trust_state "$root")"
  case "$state" in
    untrusted) printf '%s\n' "このプロジェクトの AGENTS.md の宣言（verify / edit-check など）は未承認のため無効です（他人のリポジトリのコマンドを勝手に実行しないため）。" ;;
    changed) printf '%s\n' "このプロジェクトの AGENTS.md の宣言が承認後に変わったため無効にしています。" ;;
    *) exit 0 ;;
  esac
  printf '%s\n' "ユーザーに伝えてください: 宣言の行を確かめ、問題なければ列の下の shell ペイン（普通の端末）で dev trust を実行して承認する（プロンプトの ! では承認できない）。Claude は dev trust を実行しない。宣言の行:"
  project_decl_lines "$root" | sed 's/^/  /'
}

case "${1:-}" in
  bash-guard) cmd_bash_guard ;;
  bash-done) cmd_bash_done ;;
  stop) cmd_stop ;;
  edited) cmd_edited ;;
  reviewer-bash) cmd_reviewer_bash ;;
  session-start) cmd_session_start ;;
  *)
    echo "使い方: dev check <bash-guard|bash-done|stop|edited|reviewer-bash|session-start>（Claude Code の hooks から呼ぶ）" >&2
    exit 1
    ;;
esac
