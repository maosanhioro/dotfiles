#!/usr/bin/env bash
# scripts/wt-settings.py（Windows Terminal の settings.json に足す設定）の振る舞いのテスト
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

setup_sandbox
settings="$SANDBOX/settings.json"
run() { python3 "$REPO_DIR/scripts/wt-settings.py" "$settings"; }
# 指定したキーに割り当てられた sendInput の文字列（無ければ空）
sent_for() {
  python3 - "$settings" "$1" <<'PY'
import json, sys
s = json.load(open(sys.argv[1], encoding="utf-8"))
ids = [k["id"] for k in s["keybindings"] if k.get("keys") == sys.argv[2]]
for a in s["actions"]:
    if ids and a.get("id") == ids[0]:
        print(repr(a["command"]["input"]))
PY
}
# 指定したキーに割り当てられた id の一覧
ids_for() {
  python3 -c 'import json, sys; print([k["id"] for k in json.load(open(sys.argv[1]))["keybindings"] if k["keys"] == sys.argv[2]])' \
    "$settings" "$1"
}

echo '{"profiles": {"list": [{"name": "Ubuntu", "source": "Microsoft.WSL"}]}}' >"$settings"
run >/dev/null
assert_eq "Alt+Space は Alt+n（半画面下）を送る" "$(sent_for alt+space)" "'\\x1bn'"
assert_eq "Alt+Shift+Space は Alt+u（半画面上）を送る" "$(sent_for alt+shift+space)" "'\\x1bu'"
assert_eq "Shift+Enter は ESC + Enter を送る" "$(sent_for shift+enter)" "'\\x1b\\r'"
assert_contains "2 回目は何も変えない" "$(run)" "設定済み"

echo '{"keybindings": [{"id": "User.mine", "keys": "alt+space"}], "actions": [], "profiles": {"list": []}}' >"$settings"
run >/dev/null
assert_eq "利用者が Alt+Space に別の割り当てをしていれば触らない" "$(ids_for alt+space)" "['User.mine']"
teardown_sandbox

finish
