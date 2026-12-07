#!/usr/bin/env bash
# scripts/lint.sh（コミット時・編集直後・CI の検査）の振る舞いのテスト
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

LINT="$REPO_DIR/scripts/lint.sh"
setup_sandbox
trap teardown_sandbox EXIT

# フォントのようなバイナリ（NUL を含む）は、警告を出さずに対象外にする
printf '\x00\x01\x00\x00font' >"$SANDBOX/font.ttf"
out="$(bash "$LINT" "$SANDBOX/font.ttf" 2>&1)" && status=0 || status=$?
assert_eq "バイナリは警告も失敗もなく飛ばす" "$status:$out" "0:"

# 拡張子が無くても、先頭行が bash の shebang なら構文を検査する
printf '#!/usr/bin/env bash\nif then\n' >"$SANDBOX/script"
if bash "$LINT" "$SANDBOX/script" >/dev/null 2>&1; then
  fail "shebang が bash のファイルは構文エラーで失敗する"
else
  pass "shebang が bash のファイルは構文エラーで失敗する"
fi

# 対象外のテキスト（Markdown など）は何もしない
printf '# title\n' >"$SANDBOX/note.md"
out="$(bash "$LINT" "$SANDBOX/note.md" 2>&1)" && status=0 || status=$?
assert_eq "対象外のテキストは何もしない" "$status:$out" "0:"

finish
