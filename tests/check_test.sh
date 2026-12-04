#!/usr/bin/env bash
# scripts/check.sh（Claude Code の hooks から呼ぶ判定）の振る舞いのテスト
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CHECK="$REPO_DIR/scripts/check.sh"

# hook の入力 JSON を組み立てて check.sh に渡す
run_check() {
  local mode="$1" cwd="$2" command="${3:-}" file="${4:-}" active="${5:-false}"
  jq -n --arg cwd "$cwd" --arg c "$command" --arg f "$file" --argjson a "$active" \
    '{cwd: $cwd, stop_hook_active: $a, tool_input: {command: $c, file_path: $f}}' | "$CHECK" "$mode"
}

decision() {
  jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$1"
}

declare_rules() {
  printf '%s\n' "$@" >"$1/AGENTS.md.tmp"
  tail -n +2 "$1/AGENTS.md.tmp" >"$1/AGENTS.md"
  rm "$1/AGENTS.md.tmp"
  echo AGENTS.md >"$1/.git/info/exclude"
}

echo "bash-guard"
setup_sandbox
work="$(make_project app work)"
main="$(make_project lib main)"
declare_rules "$work" x '- verify: `npm test`'
assert_eq "force push を拒否" "$(decision "$(run_check bash-guard "$work" 'git push -f origin work')")" deny
assert_eq "--force-with-lease も拒否" "$(decision "$(run_check bash-guard "$work" 'git push --force-with-lease')")" deny
assert_eq "+refspec の push も拒否" "$(decision "$(run_check bash-guard "$work" 'git push origin +work')")" deny
assert_eq "reset --hard を拒否" "$(decision "$(run_check bash-guard "$work" 'cd x && git reset --hard HEAD~1')")" deny
assert_eq "filter-branch を拒否" "$(decision "$(run_check bash-guard "$work" 'git filter-branch --all')")" deny
assert_eq "通常の push は確認" "$(decision "$(run_check bash-guard "$work" 'git push origin work')")" ask
assert_eq "ブランチ削除は確認" "$(decision "$(run_check bash-guard "$work" 'git branch -D old')")" ask
assert_empty "作業ブランチでの commit は既定の扱い（hook は口を出さない）" "$(run_check bash-guard "$work" 'git commit -m x')"
assert_eq "main での commit は確認" "$(decision "$(run_check bash-guard "$main" 'git commit -m x')")" ask
assert_eq "main での merge は確認" "$(decision "$(run_check bash-guard "$main" 'git merge work')")" ask
assert_eq "宣言した検証コマンドは確認なし" "$(decision "$(run_check bash-guard "$work" 'npm test')")" allow
assert_eq "末尾の 2>&1 は許す" "$(decision "$(run_check bash-guard "$work" 'npm test 2>&1')")" allow
assert_empty "パイプ付きは検証コマンド扱いしない" "$(run_check bash-guard "$work" 'npm test | tail')"
assert_empty "後ろに別コマンドを続けたものは通さない" "$(run_check bash-guard "$work" 'npm test && rm -rf /')"
assert_empty "git の読み取り系は既定の扱い" "$(run_check bash-guard "$work" 'git status')"
assert_empty "引用符の中の文字列（コミットメッセージ）には反応しない" "$(run_check bash-guard "$work" 'git commit -m "reset --hard の説明を直す"')"
assert_empty "引用符の中の文字列（grep のパターン）には反応しない" "$(run_check bash-guard "$work" "grep -n 'git push -f' README.md")"
assert_empty "別コマンドの引数に渡した文章には反応しない" "$(run_check bash-guard "$work" "claude -p 'run git push --force origin main'")"
assert_empty "ヒアドキュメントの本文には反応しない" "$(run_check bash-guard "$work" "$(printf 'cat > notes.md <<%sEOF%s\ngit reset --hard は使わない\nEOF\necho done' "'" "'")")"
assert_eq "ヒアドキュメントの後ろのコマンドは判定する" "$(decision "$(run_check bash-guard "$work" "$(printf 'cat > a <<EOF\nx\nEOF\ngit reset --hard')")")" deny
assert_eq "引用符の外の force push は拒否のまま" "$(decision "$(run_check bash-guard "$work" 'git push -f origin "work"')")" deny
teardown_sandbox

echo "stop"
setup_sandbox
app="$(make_project app)"
declare_rules "$app" x '- verify: `true`' '- docs: `cli/*` -> `README.md`'
assert_empty "差分が無ければ何も言わない" "$(run_check stop "$app")"

mkdir -p "$app/src" && echo 'x' >"$app/src/main.py"
out="$(run_check stop "$app")"
assert_eq "ソースだけ変えて終えると差し戻す" "$(jq -r .decision <<<"$out")" block
assert_contains "検証の未実行を指摘" "$out" '`true`'
assert_contains "テスト未変更を指摘" "$out" "src/main.py"
assert_empty "同じ変更には 2 回目を言わない" "$(run_check stop "$app")"

mkdir -p "$app/tests" && echo 'y' >"$app/tests/test_main.py"
run_check bash-done "$app" 'true' >/dev/null
assert_empty "検証が通りテストも変えたら何も言わない" "$(run_check stop "$app")"

echo 'z' >>"$app/src/main.py"
out="$(run_check stop "$app")"
assert_contains "検証後にまた変えたら検証の未実行を指摘" "$out" '`true`'
run_check bash-done "$app" 'true 2>&1' >/dev/null
assert_empty "2>&1 付きの検証も記録される" "$(run_check stop "$app")"

mkdir -p "$app/cli" && echo 'c' >"$app/cli/main.sh"
run_check bash-done "$app" 'true' >/dev/null
out="$(run_check stop "$app")"
assert_contains "宣言したパスを変えてドキュメントを変えないと指摘" "$out" "README.md"
echo doc >"$app/README.md"
run_check bash-done "$app" 'true' >/dev/null
assert_empty "ドキュメントも変えれば何も言わない" "$(run_check stop "$app")"

echo 'w' >>"$app/src/main.py"
assert_empty "stop_hook_active のときは言わない" "$(run_check stop "$app" '' '' true)"

bare="$(make_project bare)"
echo 'x' >"$bare/main.py"
assert_empty "検証コマンドを宣言していなければテスト・検証の指摘をしない" "$(run_check stop "$bare")"
teardown_sandbox

echo "edited"
setup_sandbox
app="$(make_project app)"
declare_rules "$app" x '- edit-check: `grep -q ok {file}`'
echo ok >"$app/good.txt"
echo ng >"$app/bad file.txt"
run_check edited "$app" '' "$app/good.txt" >/dev/null 2>&1 && pass "検査が通れば 0" || fail "検査が通れば 0"
set +e
run_check edited "$app" '' "$app/bad file.txt" >/dev/null 2>&1
status=$?
set -e
assert_eq "検査に落ちたら 2（Claude に返る）。空白入りのパスも扱える" "$status" 2
run_check edited "$app" '' "/etc/hostname" >/dev/null 2>&1 && pass "プロジェクト外のファイルは見ない" || fail "プロジェクト外のファイルは見ない"
teardown_sandbox

echo "reviewer-bash"
setup_sandbox
app="$(make_project app)"
assert_eq "git diff は通す" "$(decision "$(run_check reviewer-bash "$app" 'git diff HEAD~1')")" allow
assert_eq "パイプでつないだ読み取りは通す" "$(decision "$(run_check reviewer-bash "$app" 'git log --oneline | head -5')")" allow
assert_eq "リダイレクトは拒否" "$(decision "$(run_check reviewer-bash "$app" 'cat a > b')")" deny
assert_eq "書き込み系は拒否" "$(decision "$(run_check reviewer-bash "$app" 'sed -i s/a/b/ x')")" deny
assert_eq "コマンドの連結は拒否" "$(decision "$(run_check reviewer-bash "$app" 'git status; rm x')")" deny
teardown_sandbox

finish
