#!/usr/bin/env bash
# スキルの配置（agents/claude/skills/ に置いたフォルダを全部リンクし、消したものの切れたリンクを外す）のテスト
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

setup_sandbox
# lib.sh はリポジトリの位置を自分の場所から決めるので、使い捨てのリポジトリに置いて読む
fake_repo="$SANDBOX/repo"
mkdir -p "$fake_repo/scripts" "$fake_repo/agents/claude/skills/alpha" "$fake_repo/agents/claude/skills/beta"
cp "$REPO_DIR/scripts/lib.sh" "$fake_repo/scripts/lib.sh"
skill_links() {
  # shellcheck disable=SC1091
  (. "$fake_repo/scripts/lib.sh" && printf '%s\n' "${LINKS[@]}" | grep '/.claude/skills/' | sed 's/.*|//')
}

assert_eq "置いたフォルダを全部リンクの対象にする" "$(skill_links | sort | paste -sd' ')" \
  "agents/claude/skills/alpha agents/claude/skills/beta"

mkdir -p "$HOME/.claude/skills/mine" "$SANDBOX/elsewhere"
ln -s "$fake_repo/agents/claude/skills/alpha" "$HOME/.claude/skills/alpha"
ln -s "$fake_repo/agents/claude/skills/gone" "$HOME/.claude/skills/gone"
ln -s "$SANDBOX/elsewhere/missing" "$HOME/.claude/skills/other"
# shellcheck disable=SC1091
(. "$fake_repo/scripts/lib.sh" && remove_dead_skill_links) >/dev/null
assert_eq "dotfiles から消したスキルの切れたリンクを外す" "$([ -L "$HOME/.claude/skills/gone" ] && echo 残った || echo 外れた)" 外れた
assert_eq "生きているリンクは残す" "$([ -L "$HOME/.claude/skills/alpha" ] && echo 残った || echo 外れた)" 残った
assert_eq "手で置いたスキルは残す" "$([ -d "$HOME/.claude/skills/mine" ] && echo 残った || echo 外れた)" 残った
assert_eq "dotfiles 以外を指す切れたリンクには触らない" "$([ -L "$HOME/.claude/skills/other" ] && echo 残った || echo 外れた)" 残った

ln -s "$fake_repo/agents/claude/skills/gone2" "$HOME/.claude/skills/gone2"
# shellcheck disable=SC1091
(. "$fake_repo/scripts/lib.sh" && DRY_RUN=1 remove_dead_skill_links) >/dev/null
assert_eq "dry-run では外さない" "$([ -L "$HOME/.claude/skills/gone2" ] && echo 残った || echo 外れた)" 残った
# shellcheck disable=SC1091
assert_eq "切れたリンクを一覧で知らせる（doctor 用）" "$(. "$fake_repo/scripts/lib.sh" && dead_skill_links)" "$HOME/.claude/skills/gone2"

rm -rf "$fake_repo/agents/claude/skills/alpha" "$fake_repo/agents/claude/skills/beta"
assert_eq "スキルのフォルダが無くてもリンクの対象は空のまま" "$(skill_links)" ""
teardown_sandbox

finish
