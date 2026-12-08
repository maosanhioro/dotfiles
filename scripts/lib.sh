# shellcheck disable=SC2034 # source される定義集なので、ここで使わない変数が大半
# install.sh / uninstall.sh / doctor.sh / init.sh / clean.sh の共有定義。
# リンク対応表をここに一元化することで、3スクリプト間の食い違い
# （installが張るのにuninstallが外さない等）を構造的に防ぐ。

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"

DRY_RUN="${DRY_RUN:-0}"

run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '[dry-run] %s\n' "$*"
    return 0
  fi
  "$@"
}

is_wsl() {
  grep -qi microsoft /proc/version 2>/dev/null
}

# Windows の環境変数（LOCALAPPDATA など）を Windows 形式のパスで返す。取れなければ空。
# cmd.exe は作業ディレクトリが Linux 側だと警告を出すため /mnt/c から呼ぶ
win_env() {
  local win_cmd="/mnt/c/Windows/System32/cmd.exe"
  [ -x "$win_cmd" ] || return 0
  (cd /mnt/c && "$win_cmd" /c "echo %$1%" 2>/dev/null | tr -d '\r')
}

version_at_least() {
  # $1=現在 $2=要求。sort -V の最小値が要求と一致すれば満たしている
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]
}

# リンク対応表: "リンク先(HOME側)|実体(リポジトリ相対)"
LINKS=(
  "$HOME/.bashrc|bash/bashrc"
  "$HOME/.zshrc|zsh/zshrc"
  "$HOME/.config/starship.toml|zsh/starship.toml"
  "$HOME/.gitconfig|git/gitconfig"
  "$HOME/.tmux.conf|tmux/tmux.conf"
  "$HOME/.tmux.wsl.conf|tmux/tmux.wsl.conf"
  "$HOME/.tmux.ubuntu.conf|tmux/tmux.ubuntu.conf"
  "$HOME/.config/nvim|nvim"
  "$HOME/.local/bin/dev|bin/dev"
  "$HOME/.local/bin/dotbar-right|tmux/dotbar-right.sh"
  "$HOME/.local/bin/dev-pick|tmux/pick.sh"
  "$HOME/.local/bin/tmux-pane-info|tmux/pane-info.sh"
  "$HOME/.local/bin/tmux-scroll|tmux/scroll.sh"
  "$HOME/.claude/CLAUDE.md|agents/AGENTS.md"
  "$HOME/.claude/plugins-optional.md|agents/claude/plugins-optional.md"
  "$HOME/.claude/keybindings.json|agents/claude/keybindings.json"
  # サブエージェントは 1 ファイルずつ張る（~/.claude/agents に手で置いた定義を残すため）
  "$HOME/.claude/agents/reviewer.md|agents/claude/agents/reviewer.md"
  "$HOME/.claude/agents/researcher.md|agents/claude/agents/researcher.md"
  # 全リポジトリ共通の git hooks（秘密情報の検査。各リポジトリ自身の hooks にも引き継ぐ）
  "$HOME/.config/git/hooks|git/hooks"
  # xremap は Ubuntu Desktop でだけ動く。WSL に張っても読まれないだけで害はないため分岐しない
  "$HOME/.config/xremap/config.yml|xremap/config.yml"
  "$HOME/.config/systemd/user/xremap.service|xremap/xremap.service"
)

# スキルは agents/claude/skills/ に置いたフォルダを全部、1 つずつ張る（置けば全環境に入る）。
# ディレクトリごと張らないのは、~/.claude/skills に手で置いたものや Claude.ai から同期されたものを残すため。出所と版は README
for skill_dir in "$REPO_DIR"/agents/claude/skills/*/; do
  [ -d "$skill_dir" ] || continue
  skill_name="${skill_dir%/}"
  skill_name="${skill_name##*/}"
  LINKS+=("$HOME/.claude/skills/$skill_name|agents/claude/skills/$skill_name")
done
unset skill_dir skill_name

# agents/claude/skills/ から消したスキルの、切れたリンクを 1 行ずつ出す（dotfiles のスキルを指すものだけ。
# 手で置いたスキルや Claude.ai から同期されたものは含めない）。install / uninstall が外し、doctor が知らせる
dead_skill_links() {
  local skill_link
  for skill_link in "$HOME"/.claude/skills/*; do
    [ -L "$skill_link" ] && [ ! -e "$skill_link" ] || continue
    case "$(readlink "$skill_link")" in
      "$REPO_DIR"/agents/claude/skills/*) printf '%s\n' "$skill_link" ;;
    esac
  done
}

remove_dead_skill_links() {
  local skill_link
  while IFS= read -r skill_link; do
    [ -n "$skill_link" ] || continue
    run rm "$skill_link"
    echo "  消えたスキルのリンクを削除: $skill_link"
  done < <(dead_skill_links)
}

# リンクではなくコピーで配置するもの（project trust 等のローカル状態を保持するため）

# Claude Code の hooks。settings.json は CLI が権限設定などを書き込むローカル状態の
# ため、リンクせず "hooks" キーだけを install がこのファイルの内容で置き換える
CLAUDE_SETTINGS="$HOME/.claude/settings.json"
CLAUDE_HOOKS_TEMPLATE="$REPO_DIR/agents/claude/hooks.json"
CLAUDE_PERMISSIONS_TEMPLATE="$REPO_DIR/agents/claude/permissions.json"
CLAUDE_PLUGINS_LIST="$REPO_DIR/agents/claude/plugins.txt"

# plugins.txt のプラグイン ID を1行ずつ出す（コメントと空行を除く）
claude_plugin_wanted() {
  [ -f "$CLAUDE_PLUGINS_LIST" ] || return 0
  sed -e 's/#.*//' -e 's/[[:space:]]//g' "$CLAUDE_PLUGINS_LIST" | grep -v '^$' || true
}

# user スコープで導入済みのプラグイン ID を1行ずつ出す。claude / jq が無ければ失敗を返す。
# @builtin は Claude Code 本体に同梱され、版ごとに増減するため管理の対象から外す
# （含めると doctor が「一覧に無い」と警告し、uninstall が外そうとする）
claude_plugin_installed() {
  command -v claude >/dev/null 2>&1 || return 1
  command -v jq >/dev/null 2>&1 || return 1
  claude plugin list --json |
    jq -r '.[] | select(.scope == "user") | .id | select(endswith("@builtin") | not)'
}

# AutoHotkey（WSL のみ）。Windows のログイン時に WSL が起動しているとは限らないため、
# リンクではなく Windows 側へコピーし、スタートアップのショートカットからそのコピーを起動する
AHK_SOURCE="$REPO_DIR/windows/autohotkey/EmacsStyle.ahk"
AHK_DEST_SUBDIR=".config/autohotkey"         # %USERPROFILE% からの相対
AHK_SHORTCUT_NAME="EmacsStyle.ahk.lnk"       # スタートアップフォルダ内の名前
AHK_SETUP_PS1="$REPO_DIR/windows/autohotkey/setup-startup.ps1"

# tmux-dotbar（install が clone し、doctor が検出し、uninstall が削除する。TPM は使わない）
DOTBAR_DIR="$HOME/.config/tmux/plugins/tmux-dotbar"
DOTBAR_REPO="https://github.com/vaaleyard/tmux-dotbar.git"

# 旧構成の残骸（install が掃除し、doctor が検出する）
LEGACY_PATHS=(
  "$HOME/.local/bin/dotfiles"
  "$HOME/.local/bin/aidev"
  "$HOME/.local/bin/dev-monitor" # 旧ポーリング監視（dev report へ移行済み）
  "$HOME/.agents/skills/dev"
  # Claude 一本化（2026-12）で廃止。install はリンクのときだけ消す（CLI 本体や実ファイルの設定は残す）
  "$HOME/.claude/skills/delegate"
  "$HOME/.codex/AGENTS.md"
  "$HOME/.codex/hooks.json"
  "$HOME/.copilot/copilot-instructions.md"
  "$HOME/.copilot/hooks/dev.json"
  "$HOME/.gemini/GEMINI.md"
  "$HOME/.vscode-server/data/User/instructions/personal-dev-rules.instructions.md"
)

# dev init がプロジェクトに配置するファイル（clean はこの集合+レガシーを除去する）
PROJECT_FILES_CORE=(
  "AGENTS.md"
  "CLAUDE.md"
)
PROJECT_FILES_LEGACY=(
  "CLAUDE.local.md"
  "SKILL.md"
  "CODEX.md"
  "GEMINI.md"
  ".github/copilot-instructions.md"
  ".antigravity.md"
)

# プロジェクト AGENTS.md の固有ルール部分の見出し（dev init --force が各節を残すときの目印。旧形式は末尾に「（骨子）」が付く）
PROJECT_RULES_MARKER="# プロジェクト固有の AI エージェントルール"

GITIGNORE_HEADER="# AI agent files (managed by dev)"
GITIGNORE_HEADER_LEGACY="# AI agent files (managed by aidev)"

############################################
# プロジェクトの探索と宣言（bin/dev・doctor・scripts/board.sh・scripts/check.sh が共有）
############################################
# 掲示板・関係の宣言・既読（マシンごと。リポジトリには置かない）
DEV_DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/dev"
# hook の判定状態と計測の記録（消えても困らないもの）
DEV_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dev"

# プロジェクトを探す場所を1行ずつ出す。~/.zshrc.local の DEV_ROOTS（: 区切り）で上書きできる
dev_roots() {
  local root
  if [ -n "${DEV_ROOTS:-}" ]; then
    tr ':' '\n' <<<"$DEV_ROOTS" | while IFS= read -r root; do
      [ -n "$root" ] && echo "${root/#\~/$HOME}"
    done
    return 0
  fi
  if [ -d "$HOME/Projects" ]; then
    echo "$HOME/Projects"
  else
    echo "$HOME"
  fi
}

# 探す場所の直下にある git リポジトリの絶対パスを1行ずつ出す（glob の * は隠しディレクトリを含まない）
list_projects() {
  local root dir
  while IFS= read -r root; do
    [ -d "$root" ] || continue
    for dir in "$root"/*/; do
      dir="${dir%/}"
      [ -e "$dir/.git" ] && echo "$dir"
    done
  done < <(dev_roots)
}

# プロジェクトの名前（tmux の列・Claude Code のセッション名・掲示板のファイル名に使う）。
# . や : は tmux のターゲット指定で特別扱いされるため - に寄せる
project_name() {
  local name
  name="$(basename "$1" | tr -c 'A-Za-z0-9_-' '-' | sed -e 's/--*/-/g' -e 's/^-//' -e 's/-$//')"
  echo "${name:-proj}"
}

# 名前からプロジェクトのパスを引く（見つからなければ空）
project_path_by_name() {
  local dir
  while IFS= read -r dir; do
    [ "$(project_name "$dir")" = "$1" ] && { echo "$dir"; return 0; }
  done < <(list_projects)
  return 0
}

# プロジェクトの指示ファイル（dev init が置く AGENTS.md。無ければ CLAUDE.md）
project_rules_file() {
  local file
  for file in "$1/AGENTS.md" "$1/CLAUDE.md"; do
    [ -f "$file" ] && { echo "$file"; return 0; }
  done
  return 0
}

# 宣言の承認（dev trust）。宣言は hook がコマンドとして実行する（verify は確認なしで通し、edit-check は
# 編集のたびに実行する）ので、clone した他人のリポジトリの AGENTS.md に書かれたものは使わない。
# ユーザーが承認した時点の宣言の行の指紋を覚え、一致するときだけ宣言を有効にする
TRUST_DIR="$DEV_DATA_DIR/trust"

# 宣言の行（行頭の "- <key>: `"）。承認の単位
project_decl_lines() {
  local file
  file="$(project_rules_file "$1")"
  [ -n "$file" ] || return 0
  grep -E '^- [A-Za-z-]+: `' "$file" || true
}

trust_record_file() {
  echo "$TRUST_DIR/$(printf '%s' "$1" | sha1sum | cut -c1-16)"
}

decl_fingerprint() {
  project_decl_lines "$1" | sha1sum | cut -c1-40
}

# none（宣言なし）/ trusted / changed（承認後に変わった）/ untrusted
project_trust_state() {
  local record
  [ -n "$(project_decl_lines "$1")" ] || { echo none; return 0; }
  record="$(trust_record_file "$1")"
  if [ ! -f "$record" ]; then
    echo untrusted
  elif [ "$(sed -n 2p "$record")" = "$(decl_fingerprint "$1")" ]; then
    echo trusted
  else
    echo changed
  fi
}

# 1 行目はパス（人が読むため）、2 行目が指紋
trust_project() {
  mkdir -p "$TRUST_DIR"
  printf '%s\n%s\n' "$1" "$(decl_fingerprint "$1")" >"$(trust_record_file "$1")"
}

# 指示ファイルの宣言 "- <key>: `値`" の値を1行ずつ出す（例: - verify: `npm test`）。承認済みのときだけ
project_decl() {
  [ "$(project_trust_state "$1")" = trusted ] || return 0
  project_decl_lines "$1" | sed -n "s/^- $2: \`\\(.*\\)\`[[:space:]]*\$/\\1/p"
}
