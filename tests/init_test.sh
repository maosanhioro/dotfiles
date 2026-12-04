#!/usr/bin/env bash
# scripts/init.sh（dev init）の振る舞いのテスト
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

INIT="$REPO_DIR/scripts/init.sh"
setup_sandbox
app="$(make_project app)"

(cd "$app" && "$INIT" >/dev/null)
[ -f "$app/AGENTS.md" ] && pass "AGENTS.md を置く" || fail "AGENTS.md を置く"
assert_eq "CLAUDE.md は AGENTS.md へのリンク" "$(readlink "$app/CLAUDE.md")" "AGENTS.md"
[ ! -e "$app/AGENT_HANDOFF_LOG.md" ] && pass "AGENT_HANDOFF_LOG.md は作らない" || fail "AGENT_HANDOFF_LOG.md は作らない"
assert_contains "検証の宣言欄がある" "$(cat "$app/AGENTS.md")" "## 検証と完了"
assert_empty "置かれたファイルは git status に出ない" "$(git -C "$app" status --porcelain -- AGENTS.md CLAUDE.md)"

# 検証の節が無かった頃の形式で、利用者が節を書き込んだファイル
old="$(make_project old)"
cat >"$old/AGENTS.md" <<'EOF'
# プロジェクト固有の AI エージェントルール

旧い説明

## プロジェクト概要

自分で書いた概要
EOF
echo "keep" >"$old/AGENT_HANDOFF_LOG.md"
(cd "$old" && "$INIT" --force >/dev/null)
content="$(cat "$old/AGENTS.md")"
assert_contains "--force でも書き込んだ節は残る" "$content" "自分で書いた概要"
assert_contains "--force でテンプレートに増えた節が足される" "$content" "## 検証と完了"
assert_eq "既存の節は二重にならない" "$(grep -c '^## プロジェクト概要' "$old/AGENTS.md")" 1
assert_eq "既存の AGENT_HANDOFF_LOG.md は消さない" "$(cat "$old/AGENT_HANDOFF_LOG.md")" "keep"
teardown_sandbox

finish
