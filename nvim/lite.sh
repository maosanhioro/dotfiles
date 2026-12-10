#!/usr/bin/env bash
# Claude Code の Ctrl+G で開くエディタ（install が ~/.claude/settings.json の env.EDITOR / VISUAL に入れる）
# 文章用の軽い設定 nvim/lite.lua で nvim を開く。普段の nvim（LazyVim）には影響しない
set -euo pipefail
exec nvim -u "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lite.lua" "$@"
