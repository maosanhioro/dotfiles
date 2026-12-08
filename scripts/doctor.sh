#!/usr/bin/env bash
set -euo pipefail

. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/lib.sh"

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
ok() { printf '  [OK] %s\n' "$*"; }
warn() { printf '  [WARN] %s\n' "$*"; }
info() { printf '  [INFO] %s\n' "$*"; }

check_cmd() {
  local name="$1"
  local pretty="${2:-$1}"
  if command -v "$name" >/dev/null 2>&1; then
    ok "$pretty $(command -v "$name")"
  else
    warn "$pretty が見つかりません"
  fi
}

bold "Dotfiles 診断"

bold "コマンド"
check_cmd tmux
if command -v tmux >/dev/null 2>&1; then
  tmux_ver="$(tmux -V | sed 's/^tmux //; s/[a-z]$//')"
  if version_at_least "$tmux_ver" "3.1"; then
    ok "tmux バージョン $tmux_ver (>= 3.1)"
  else
    warn "tmux $tmux_ver は古すぎます（dev コマンドは 3.1 以上が必要）"
  fi
fi
# dev wait はイベント待ちに timeout を使う。無くてもポーリングに縮退して動く
if command -v timeout >/dev/null 2>&1; then
  ok "timeout $(command -v timeout)"
else
  warn "timeout がありません（dev wait がポーリング動作に縮退します）"
fi
check_cmd nvim
if command -v nvim >/dev/null 2>&1; then
  nvim_ver="$(nvim --version | head -n1 | awk '{print $2}' | sed 's/^v//')"
  if version_at_least "$nvim_ver" "0.11.0"; then
    ok "nvim バージョン $nvim_ver (>= 0.11)"
  else
    warn "nvim $nvim_ver は古すぎます（LazyVim は 0.11 以上が必要。./scripts/install.sh --force で更新）"
  fi
fi
check_cmd zsh
if command -v zsh >/dev/null 2>&1; then
  login_shell="$(getent passwd "$USER" | cut -d: -f7)"
  if [ "$login_shell" = "$(command -v zsh)" ]; then
    ok "ログインシェル zsh"
  else
    warn "ログインシェルが zsh ではありません: $login_shell（chsh -s $(command -v zsh)）"
  fi
fi
check_cmd starship
if [ -f /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]; then
  ok "zsh-autosuggestions"
else
  warn "zsh-autosuggestions が見つかりません（apt install zsh-autosuggestions）"
fi
if [ -f /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]; then
  ok "zsh-syntax-highlighting"
else
  warn "zsh-syntax-highlighting が見つかりません（apt install zsh-syntax-highlighting）"
fi
if [ -e "$DOTBAR_DIR/dotbar.tmux" ]; then
  ok "tmux-dotbar $DOTBAR_DIR"
else
  warn "tmux-dotbar が見つかりません（./scripts/install.sh で clone されます）"
fi
check_cmd rg ripgrep
if command -v fd >/dev/null 2>&1 || command -v fdfind >/dev/null 2>&1; then
  ok "fd $(command -v fd || command -v fdfind)"
else
  warn "fd が見つかりません"
fi
check_cmd fzf
if command -v fzf >/dev/null 2>&1; then
  fzf_ver="$(fzf --version | awk '{print $1}')"
  if version_at_least "$fzf_ver" "0.45"; then
    ok "fzf バージョン $fzf_ver (>= 0.45)"
  else
    warn "fzf $fzf_ver は古すぎます（LazyVim ダッシュボードの Find File/Text が動きません。./scripts/install.sh --force で更新）"
  fi
fi
check_cmd bat
check_cmd eza
check_cmd pipx
check_cmd node "node (Mason の LSP サーバ実行に必要)"
check_cmd jq "jq (install の Claude Code hooks 設定に必要)"
check_cmd shellcheck "shellcheck (dotfiles の scripts/lint.sh が使う。無ければ構文チェックだけになる)"
check_cmd claude "Claude Code (claude)"

bold "リンク（対応表: scripts/lib.sh）"
for pair in "${LINKS[@]}"; do
  dest="${pair%%|*}"
  src="$REPO_DIR/${pair##*|}"
  if [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
    warn "$dest が見つかりません（./scripts/install.sh で作成されます）"
  elif [ ! -L "$dest" ]; then
    warn "$dest はシンボリックリンクではありません"
  elif [ "$(readlink -f "$dest" 2>/dev/null)" != "$(readlink -f "$src")" ]; then
    warn "$dest のリンク先が期待と異なります: $(readlink "$dest")（期待: $src）"
  else
    ok "$dest -> $src"
  fi
  # install が退避した元の実体。中身を確かめて不要なら消す
  for backup in "$dest".bak.*; do
    [ -e "$backup" ] || [ -L "$backup" ] || continue
    info "退避された元の実体があります: $backup（中身を確認し、不要なら削除）"
  done
done
while IFS= read -r dead_link; do
  [ -n "$dead_link" ] || continue
  warn "$dead_link は消えたスキルへの切れたリンクです（./scripts/install.sh で外れます）"
done < <(dead_skill_links)

if ! is_wsl; then
  bold "キーリマップ（xremap。導入手順は README）"
  # ユニットが %h/.cargo/bin/xremap を直接起動するため、PATH ではなくこの場所を見る
  if [ -x "$HOME/.cargo/bin/xremap" ]; then
    ok "xremap $HOME/.cargo/bin/xremap"
  else
    warn "xremap が見つかりません（cargo install xremap --features gnome）"
  fi
  if systemctl --user is-enabled xremap.service >/dev/null 2>&1; then
    ok "xremap.service 有効"
  else
    warn "xremap.service が有効になっていません（systemctl --user enable --now xremap）"
  fi
fi

if is_wsl; then
  bold "WSL interop（Windows の exe の起動。通知・スクショ貼り付けに必要）"
  if [ -e /proc/sys/fs/binfmt_misc/WSLInterop ]; then
    ok "WSLInterop 登録あり"
  else
    warn "WSLInterop が消えています（./scripts/install.sh で登録し直すか、PowerShell で wsl --shutdown）"
  fi
  if [ -f /etc/binfmt.d/WSLInterop.conf ]; then
    ok "/etc/binfmt.d/WSLInterop.conf"
  else
    warn "/etc/binfmt.d/WSLInterop.conf がありません（systemd のディストリが起動すると interop が消える。install で作成）"
  fi

  bold "キーリマップ（Windows: AutoHotkey）"
  user_profile="$(win_env USERPROFILE)"
  app_data="$(win_env APPDATA)"
  if [ -z "$user_profile" ] || [ -z "$app_data" ]; then
    warn "Windows の環境変数が取れないため確認できません（WSL interop を確認）"
  else
    ahk_dest="$(wslpath -u "$user_profile")/${AHK_DEST_SUBDIR}/$(basename "$AHK_SOURCE")"
    ahk_shortcut="$(wslpath -u "$app_data")/Microsoft/Windows/Start Menu/Programs/Startup/${AHK_SHORTCUT_NAME}"
    if [ ! -f "$ahk_dest" ]; then
      warn "$ahk_dest がありません（./scripts/install.sh でコピーされます）"
    elif ! cmp -s "$AHK_SOURCE" "$ahk_dest"; then
      warn "$ahk_dest が dotfiles の版と異なります（install で上書き。Windows 側で直した内容は先に dotfiles へ移す）"
    else
      ok "$ahk_dest"
    fi
    if [ -f "$ahk_shortcut" ]; then
      ok "スタートアップ: $AHK_SHORTCUT_NAME"
    else
      warn "スタートアップに $AHK_SHORTCUT_NAME がありません（install で作成。AutoHotkey v2 が未導入なら winget install AutoHotkey.AutoHotkey）"
    fi
  fi
fi

bold "dotfiles の git hooks"
if [ "$(git -C "$REPO_DIR" config --get core.hooksPath || true)" = ".githooks" ]; then
  ok "core.hooksPath = .githooks（コミット時に scripts/lint.sh で検査）"
else
  warn "core.hooksPath が .githooks ではありません（./scripts/install.sh で設定されます）"
fi

bold "Claude Code プラグイン（一覧: agents/claude/plugins.txt）"
if ! installed_plugins="$(claude_plugin_installed)"; then
  warn "claude / jq が無いか、プラグイン一覧の取得に失敗しました"
else
  wanted_plugins="$(claude_plugin_wanted)"
  while IFS= read -r plugin_id; do
    [ -n "$plugin_id" ] || continue
    if grep -qxF "$plugin_id" <<<"$installed_plugins"; then
      ok "$plugin_id"
    else
      warn "$plugin_id が未導入です（./scripts/install.sh で導入されます）"
    fi
  done <<<"$wanted_plugins"
  # 手で入れたもの・一覧から消したもの。同じプラグインを別の marketplace 名で二重に入れた場合もここに出る
  while IFS= read -r plugin_id; do
    [ -n "$plugin_id" ] || continue
    grep -qxF "$plugin_id" <<<"$wanted_plugins" ||
      warn "$plugin_id は一覧にありません（残すなら plugins.txt へ、不要なら claude plugin uninstall $plugin_id --scope user）"
  done <<<"$installed_plugins"
fi

bold "ローカル状態ファイル"
for f in "$HOME/.gitconfig.local" "$HOME/.bashrc.local" "$HOME/.zshrc.local"; do
  if [ -f "$f" ]; then
    ok "$f"
  else
    info "$f なし（install で雛形が作られます）"
  fi
done

bold "廃止した AGENT_HANDOFF_LOG.md の未完了項目（後継は dev board。移すかどうかは手で決める）"
found_handoff=0
while IFS= read -r project; do
  log="$project/AGENT_HANDOFF_LOG.md"
  [ -f "$log" ] || continue
  # 各項目は "## " の見出しで始まり、"**Status**: <状態>" を持つ（"pending | in_progress | done" は書式の見本なので除く）
  pending="$(awk '/^## /{title=$0} /\*\*Status\*\*:/ && /(pending|in_progress)/ && !/pending \| in_progress/ {print "    " title " → " substr($0, 1, 80)}' "$log")"
  if [ -n "$pending" ]; then
    warn "$log に未完了の項目があります:"
    echo "$pending"
    found_handoff=1
  else
    info "$log（未完了なし。不要なら手で削除してよい）"
  fi
done < <(list_projects)
[ "$found_handoff" -eq 0 ] && ok "未完了の項目なし"

bold "旧構成の残骸"
found_legacy=0
for legacy in "${LEGACY_PATHS[@]}"; do
  if [ -e "$legacy" ] || [ -L "$legacy" ]; then
    warn "$legacy が残っています（./scripts/install.sh で掃除されます）"
    found_legacy=1
  fi
done
[ "$found_legacy" -eq 0 ] && ok "残骸なし"

bold "メモ"
echo "  何か足りなければ: ./scripts/install.sh（または dev install）"
echo "  プロジェクトの AI 設定: dev init"
