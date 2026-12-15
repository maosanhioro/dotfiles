#!/usr/bin/env bash
# URL を既定のブラウザで開く。WSL では Windows の既定ブラウザを開く。
# shell/common.sh が WSL で BROWSER に指定する（gcloud auth login など、ブラウザで認証して戻るコマンドが使う）。
# tmux/pick.sh（prefix + u）も使う。
# WSL は rundll32.exe の url.dll,FileProtocolHandler（URL を既定のブラウザに渡す Windows 標準の入口）で開く。
# explorer.exe は短い URL なら開けるが、gcloud auth login の長い認証 URL ではエクスプローラーが開いてしまった。
# appendWindowsPath=false で PATH に無いことがあるため絶対パスで呼ぶ。
# wslu（wslview）は 2025 年にアーカイブされたので使わない
set -euo pipefail

url="${1:?open-url: 開く URL を引数に渡してください}"

# FileProtocolHandler は file: やローカルパスも関連付けで開く（実行ファイルを起動しうる）ため、http(s) だけに絞る
case "$url" in
  http://* | https://*) ;;
  *)
    echo "open-url: http(s) の URL だけを開きます: $url" >&2
    exit 1
    ;;
esac

rundll32=/mnt/c/Windows/System32/rundll32.exe
if [ -x "$rundll32" ]; then
  exec "$rundll32" url.dll,FileProtocolHandler "$url"
fi

command -v xdg-open >/dev/null 2>&1 || {
  echo "open-url: URL を開くコマンドがありません（xdg-open も rundll32.exe も見つからない）" >&2
  exit 1
}
# 呼び出し元（tmux のポップアップなど）が閉じても終わらないよう、setsid で切り離す。
# BROWSER を空にするのは、xdg-open が BROWSER（＝このスクリプト）を呼び返して繰り返すのを防ぐため
BROWSER='' setsid xdg-open "$url" >/dev/null 2>&1 </dev/null &
