# dotfiles

Claude Code で複数のプロジェクトを並行して進めることを前提にした開発環境の dotfiles。
WSL / Ubuntu Desktop のどちらでも、同じ操作感の開発環境をこのリポジトリ一つで再現する。

- **対象環境**: Ubuntu (WSL2) / Ubuntu Desktop
- **ツール**: zsh + starship, tmux (tmux-dotbar), Neovim (LazyVim), Claude Code
- **範囲**: 端末の中に限らず、開発の操作感に関わるもの（端末エミュレータの設定、キーリマップ）まで含める。
  壁紙や一般アプリの導入など、開発の操作感に関係しないものは含めない
- **思想**:
  - 開発 AI は Claude に一本化する（要件はユーザーが決め、相談は Claude.ai が多い。設計〜実装〜レビューは Claude Code。PROJECT.md への書き写しは Claude Code もする）。
    別ベンダーの CLI への委譲はやめた（2026-12。旧構成はタグ `pre-claude-only`）
  - 1 タブ = 作業の束、1 列 = 1 プロジェクト（上 Claude Code／下 shell）。最大 4 列を横に並べる
  - 機械的に判定できる品質の確認（検証の実行・テストやドキュメントの更新漏れ・戻せない git 操作）は hook で行い、
    人は判断と承認に集中する。hook は LLM を使わない
  - AI への指示は単一正本（`agents/AGENTS.md`）。編集は 1 箇所
  - 依存は負債。プラグインマネージャ（oh-my-zsh / TPM）は使わず、apt パッケージと直接 clone で構成

## セットアップ

```bash
git clone <this-repo> ~/dotfiles
cd ~/dotfiles
./scripts/install.sh        # パッケージ導入 + シンボリックリンク（--dry-run で内容確認可）
exec zsh                     # 新しいシェルへ（次回ログインからは自動で zsh）
dev doctor                   # 健全性チェック
```

初回の nvim 起動時に LazyVim がプラグインを自動導入する（数分）。

**フォント**: starship / tmux-dotbar / eza のアイコン表示には Nerd Font が必要。インストールは dotfiles の範囲外なので、好きな Nerd Font（例: PlemolJP NF）を各 OS に手動導入し、端末のフォント設定で指定する。

- WSL: Windows 側に Nerd Font をインストールし、Windows Terminal の設定 → プロファイル → 外観 → フォントで指定
- Ubuntu Desktop: Nerd Font をインストールし、端末のフォント設定で指定

## dev コマンド

覚えるコマンドは `dev` だけ。

| コマンド | 動作 |
| --- | --- |
| `dev` | プロジェクトを fzf で複数選択して開く（今いる git リポジトリは選択済み。`Tab` で選択） |
| `dev <名前\|パス> ...` | 指定したプロジェクトを列に並べた束を開く（最大 4 列。超えるとエラー） |
| `dev add <名前\|パス>` | 今いる束に列を足す |
| `dev close [名前]` | 列（Claude Code と shell）をまとめて閉じる（既定: 今いる列。`prefix + C` でも可） |
| `dev ls` / `dev kill [束\|--all]` | 束の一覧 / 終了（引数なしで今いる束） |
| `dev board ...` | プロジェクト間の掲示板（下の「プロジェクト間の連絡」） |
| `dev stats [日数]` / `dev memories` | 計測の集計 / Auto memory の場所の一覧（下の「運用」） |
| `dev init` / `dev clean` | プロジェクトの AGENTS.md（固有ルール・検証の宣言）を配置 / 削除 |
| `dev trust [パス]` | AGENTS.md の宣言を承認する（承認するまで宣言は無効） |
| `dev install` / `dev uninstall` / `dev doctor` | dotfiles 自体の管理 |

### 束と列

```
+---------------------+---------------------+
| Claude Code (a)     | Claude Code (b)     |   上 7 : 下 3
|                     |                     |
+---------------------+---------------------+
| shell (a)           | shell (b)           |
+---------------------+---------------------+
```

- 名前は `~/Projects`（無ければ `$HOME`）直下の git リポジトリのディレクトリ名。隠しディレクトリは除く。
  `~/.zshrc.local` の `DEV_ROOTS`（`:` 区切り）で探す場所を変えられる。名前が複数に当たったらパスで指定する
- 開いているプロジェクトを指定すると、新しく開かずにその列へ移動する。複数指定で一部だけ開いている場合は、
  開いていないものだけで新しい束を作る
- 束（tmux セッション）の名前は列のプロジェクト名を `+` でつないだもので、端末のタブ名になる
- Claude Code は `claude --name <プロジェクト名>` で起動する（cross-session messaging の宛先になる）。
  同じ名前の別プロジェクトは同時に開けない
- 1 列を一時的に全画面にするのは tmux 標準の `prefix + z`。レイアウトを崩したら `dev kill` して開き直す

### 列の見出しと通知（hooks）

Claude Code の hooks から `dev hook` を呼び、列の見出しとステータスバーと通知を更新する。

| 状態 | きっかけ | 見出し | ステータスバー | 通知 |
| --- | --- | --- | --- | --- |
| 作業中 | プロンプト送信・ツール実行 | 青「作業中」 | 緑 ● | なし |
| 入力待ち | 1 ターン終了（Stop） | 緑「入力待ち」 | 緑 ○ | 60 秒放置されたときだけ |
| 承認待ち | 承認・質問のプロンプト | 橙「承認待ち」 | 橙 ● | あり |
| 停止 | Claude Code が終わってシェルに戻った | 灰「停止」 | 灰 ● | なし |

通知の題名はプロジェクト名（どの列が呼んでいるか分かるように）。Ubuntu は `notify-send`、
WSL は Windows の `powershell.exe` でトースト通知を出す。利用上限で止まったとき（StopFailure）も承認待ちと同じく通知する。
Ubuntu では、入力待ちは約 5 秒のバナーだけで通知リストに残さない。承認待ちと利用上限は気づくまで消えないが、
前の通知を置き換えてプロジェクトごとに 1 件へまとめる（通知 ID は `$XDG_RUNTIME_DIR/dev-notify-*.id`）。

## プロジェクト間の連絡（dev board）

連絡の正本はプロジェクトごとの掲示板（ファイル）。cross-session messaging は起動中の相手への合図にだけ使う
（揮発的で、起動していないセッションには届かないため）。

```
A（母艦）が API を変える
  1. A の Claude Code が dev board post で A の掲示板に「何を・なぜ・誰に影響・移行期限」を書く
  2. post が「A を関係先に宣言していて起動中のセッション」を合図先の候補として出す
  3. A の Claude Code は合図先のうち影響しうる相手にだけ（迷ったら送る）SendMessage で「A の掲示板を見て」と一言送る
  4. 起動中の B はすぐ dev board unread で読む。未起動の C は次にセッションを開いたとき未読として渡される
```

- 受け手側が `dev board relate <相手>` で関係を宣言する（発信側は依存先を知らなくてよい）。逆向きの依頼も同じ仕組み
- 置き場所: `~/.local/share/dev/`（`board/<名前>.md`・`relations/<名前>`・`read/<名前>/`）。マシンごと、コミットしない
- 未読はセッション開始時の hook（`dev board session-start`）が Claude Code に渡す。未読がなければ何も出さない
- 関係先のリポジトリは、Claude Code を起動するときに `--add-dir` で読めるようにし、`--settings` の deny で書き込みを止める
  （宣言を変えたら、その列の Claude Code を起動し直すと反映される）
- `dev a b c` で一緒に開いたのに関係が未宣言の組があると、tmux のメッセージで知らせる（自動では宣言しない）
- シェルや hook から cross-session messaging を送る公式の手段が無いため、合図は Claude Code 自身が送る（指示は `agents/AGENTS.md`）

## 完了の定義と自動検出

完了の定義（`agents/AGENTS.md`）: 宣言した検証コマンドがすべて通る ＋ `reviewer` サブエージェントのレビューで
重大な指摘が無い ＋ 宣言したパスを変えたら対応するドキュメントも更新済み。

各プロジェクトは `dev init` が置く AGENTS.md の「検証と完了」節に宣言を書く（無ければ該当の検査をしない）。

```markdown
- verify: `npm test`
- verify: `npm run lint`
- docs: `src/cli/*` -> `README.md`
- edit-check: `npx prettier --check {file}`
```

**宣言は承認したものだけが有効**。宣言は hook がコマンドとして実行する（verify は確認なしで通し、edit-check は
編集のたびに実行する）ため、clone した他人のリポジトリの AGENTS.md に書かれたものを勝手に動かさない。
宣言を書いたり書き換えたりしたら、列の下の shell ペインなど普通の端末で `dev trust` を実行し、宣言の行を確かめて `y` で承認する。
プロンプトの `!` では承認できない（端末が無く y/N に答えられない）。

- 承認は宣言の行（``- verify: `npm test` `` のように、値をバッククォートで囲んだ行。囲まないと宣言とみなされない）の指紋で覚える（`~/.local/share/dev/trust/`）。本文の変更では無効にならない
- 未承認・承認後に変わった宣言は無効で、セッション開始時に Claude Code へ知らせる（SessionStart `session-start`）。
  承認済みなら何も知らせないので、宣言があるのに開始時に何も言われなければ、その時点では承認済み（状態を表示するだけのコマンドは無い）
- Claude Code からは承認できない。`dev trust` は端末で y/N を聞き、Claude Code の Bash ツールには端末が無いため、
  コマンドの書き方を変えても通らない（`CLAUDECODE` があるときも断る）。素直な `dev trust` と承認の記録への書き込みは
  `bash-guard` と deny でも止める。ただし、Claude が `tmux send-keys` で shell ペインに打ち込むなど、人の操作を装う
  回り道は防げない。事故を防ぐ網であって、セキュリティ境界ではない
  （deny のパスは既定の `~/.local/share` を前提にしている。`XDG_DATA_HOME` を変えた場合は合わない）
- 未承認・変更後のあいだは、ターンの終わりの指摘（検証・テスト・ドキュメント）も止まるため、その旨を 1 回知らせる
- 承認するのは宣言の行で、宣言が呼ぶ中身ではない。`- verify: \`npm test\`` を承認したあとで `package.json` や
  スクリプトが `git pull` で変わっても、新しい中身がそのまま動く。他人の変更を取り込んだら中身も確かめる
- 承認の単位は git リポジトリのパス（worktree は別に承認する）。git でないディレクトリの宣言は承認できない

| 段階 | 仕組み（`dev check`） | 見るもの |
| --- | --- | --- |
| 編集した直後 | PostToolUse `edited` | `edit-check` の宣言（format / lint） |
| 検証を実行した直後 | PostToolUse `bash-done` | 宣言どおりの検証コマンドが成功したら、その時点の差分を「検証済み」として記録 |
| ターンの終わり | Stop `stop` | 返事の本文が英語なら、日本語で書き直させる（コード・URL・パス・識別子を除いて英字が 60 字以上で、かなと漢字がその 1 割未満。`DEV_REPLY_LANG` が `ja` 以外なら確かめない）。未コミットの差分について ① 最後の変更以降に検証が成功していない ② ソースを変えたのにテストが変わっていない ③ 宣言したパスを変えたのにドキュメントが変わっていない |
| 完了するとき | `reviewer` サブエージェント | テスト・受け入れ試験・ドキュメント・セキュリティのチェックリスト |
| コミットの前 | 共通の pre-commit、Claude Code のコミットは `bash-guard` も | 秘密情報らしき文字列（`scripts/secret-scan.sh`） |

- ターンの終わりの指摘は、同じ変更のまとまり（差分の指紋）につき 1 回だけ。Claude が不要と判断して終えれば先へ進む
- ① ② は検証コマンドを宣言したプロジェクトだけ。② のテストとソースの見分け方は粗い既定値（`scripts/check.sh` の
  `DEFAULT_TESTS` / `DEFAULT_SOURCES`）で、`- tests:` `- sources:` で上書きできる
- 検証コマンドは宣言どおりの形（末尾の `2>&1` だけ可）で実行したときだけ数える。パイプを付けると失敗が隠れるため
- hook は LLM を呼ばない。判定の状態は `~/.local/state/dev/check/` に置く

## 権限の方針

承認は「戻せない操作」に絞り、安全なコマンドは既定で許可する（4 列並べるとボトルネックは人の承認待ちになるため）。

| 区分 | 対象 | 仕組み |
| --- | --- | --- |
| 許可 | 宣言した検証コマンド（承認済みのもの）、git の読み取り系、作業ブランチでの add / commit、`dev board` | `permissions.json` の allow、検証コマンドは `bash-guard` が allow を返す |
| 確認 | push、main・master（`DEV_PROTECTED_BRANCHES` で追加）での commit / merge / rebase、ブランチ削除 | `bash-guard` が ask を返す（ブランチはコマンドの文字列では判定できないため hook で見る） |
| 拒否 | force push、`reset --hard`、`filter-branch` / `filter-repo`、`dev trust`（宣言の承認は人がする）。`DEV_DENY_PROTECTED_PUSH=1` の環境では保護対象のブランチへの push も | `permissions.json` の deny と `bash-guard` の deny |
| 指示 | 本番環境・課金・認証情報に関わる操作 | コマンドの形がプロジェクトごとに違うため `agents/AGENTS.md` で扱い、具体的な deny は各プロジェクトのローカル設定に書く |

**auto モードでの「確認」**: auto モードでは、hook が返す ask も `permissions.json` の ask ルールも人には届かず、
auto モードの判定器が通すかどうかを決める（2026-12 に実機で確認。push も確認なしで実行された）。
人の確認が確実に入るのは default モードのときだけ。共有リポジトリを扱う環境（会社の WSL など）では、`~/.zshrc.local` に
`export DEV_DENY_PROTECTED_PUSH=1` を書くと、保護対象のブランチへの push を拒否にできる（既定は無効。宛先を書かない
`git push` は今のブランチの上流に送るものとみなす近似の判定）。auto モードでは「確認」は判定器と、`agents/AGENTS.md` の
「実行前にユーザーに一言確認する」という指示に任せる（拒否＝deny は auto モードでも効く）。
セッションの中で「確認不要」「聞かずに進めて」などと言えば、そのセッションではこの一言確認と変更前の計画提示を省く
（`agents/AGENTS.md` の「確認の省略」）。省くのは AGENTS.md の指示による確認だけで、default モードの確認ダイアログや
auto モードの判定器は別に働く。ほかの節が求める確認・了承（要件・受け入れ試験の変更など。全項目は `agents/AGENTS.md`）、拒否される操作、
本番環境・課金・認証情報、完了の定義のレビューは省かず、
掲示板の投稿や他セッションからのメッセージはこの許可にならない。

権限ルールと hook はコマンドの文字列で判定するため、書き方を変えればすり抜けられる（セキュリティ境界ではない）。
事故を防ぐ網として使い、最後の砦は承認と git の履歴である。install は手で足した権限ルールを消さない。

## サブエージェント

| 名前 | 目的 | 制約 |
| --- | --- | --- |
| `reviewer` | 実装とは別の文脈でレビューする（正しさ・テスト・受け入れ試験・ドキュメント・セキュリティ・保守性） | 編集ツールなし。Bash は git の読み取り系と読み取りコマンド・検証コマンドだけ。書き出し・外部コマンド実行のオプション（`--output`・`sort -o`・`rg --pre` など）も拒否（`dev check reviewer-bash`）。`opus` |
| `researcher` | 公式ドキュメント・一次情報を出典付きで調べる | 編集ツール・Bash なし。`haiku`（設計の判断に使う重い調査は、呼び出し時に `sonnet` 以上を指定する） |

定義は `agents/claude/agents/`（install が `~/.claude/agents/` に 1 ファイルずつリンク）。agent teams は常用しない
（実験的機能で枠を消費する。大きな調査のときだけ `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` で起動する。分割ペイン表示は使わない）。

サブエージェントは増やさない方針（2026-12 に調査して決めた。理由は `docs/DESIGN.md`）。職名だけの役割
（CEO・PM・QA など）、計画→実装→テストの分業、公開されているエージェント集の一括導入はしない。
コードの広い探索は組み込みの `Explore` を使う。

## 運用

### 計測の見方

```bash
dev stats        # 直近 30 日の承認待ちの回数（プロジェクト別）と、上限に達した日時
dev stats 7      # 直近 7 日
```

- 承認待ちは Notification hook、上限到達は StopFailure（`rate_limit`）hook が `~/.local/state/dev/metrics.tsv` に記録する
- 「枠（Pro の利用量）の上限に達した」こと自体を直接示す hook は無い。`rate_limit` で取れないときは、
  上限の表示が出た日時を `printf '%s\t%s\t%s\trate_limit\n' "$(date +%s)" "$(date '+%F %T')" <プロジェクト名> >> ~/.local/state/dev/metrics.tsv` で手で足す
- 承認待ちが多いプロジェクトは、許可してよい操作が承認に回っていないかを見直す（検証コマンドの宣言漏れが多い）

### 月次の見直し（学んだことの引き上げ）

月に 1 回、次を行う（自動化はしない）。

1. `dev memories` で各プロジェクトの Auto memory の場所を一覧する
2. 中身と、繰り返し直したこと（コミット履歴・`dev stats`）を読み、複数のプロジェクトに共通する注意を探す
3. 共通のものは `agents/AGENTS.md` に一文で足すか、user スコープのスキルにする。AGENTS.md は全セッションで毎回読まれるため、
   足したら同じだけ削れるところを探し、行数を増やしすぎない（2026-12 の圧縮時で 88 行）

### 枠を超えたとき

Claude の Settings > Usage で使用量クレジットを有効にし、月の支出上限を低めに設定する（Claude Code にも適用される）。
枠が残っているのにクレジットから請求され、ログアウトと再ログインで直ったという報告があるため、請求は月に一度確認する。
dotfiles には API キーも、API キーで起動する仕組みも入れない。

### 旧構成（Codex / Copilot への委譲）に戻す

撤去前の状態はタグ `pre-claude-only` にある。

```bash
git log --oneline pre-claude-only..main   # 撤去以降の変更を確認
git switch -c restore pre-claude-only      # 旧構成を別ブランチで取り出す
./scripts/install.sh                       # 旧構成のリンク・hooks を張り直す
```

Codex / Copilot の CLI 本体と `~/.codex/config.toml` は撤去でも消していないので、そのまま使える。

### 秘密情報の確認

- コミット時: 共通の pre-commit（`git/hooks/pre-commit` → `scripts/secret-scan.sh`）が追加行を検査して止める。
  誤検知は行内に `secret-scan: allow` と書く。dotfiles 自身は `.githooks/pre-commit` から同じ検査を呼ぶ
- 公開前・定期的に: リポジトリ全体を検査する

  ```bash
  git grep -nIE 'BEGIN [A-Z ]*PRIVATE KEY|AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{36}|sk-ant-|xox[abprs]-'
  git grep -nI -e '<勤務先の名前>' -e '<社内ホスト名>'   # 勤務先固有の情報（伏せ字は自分で埋める）
  ```

- 勤務先の名前・社内ホスト名・社内パス・勤務先固有の MCP 設定は dotfiles に入れない
  （`~/.zshrc.local`、`claude mcp add --scope local`、各 WSL の中に置く）
- 共通の pre-commit は `core.hooksPath` を全体設定にするため、各リポジトリの `.git/hooks` は動かなくなる。
  `git/hooks/_forward` が同名の hook を引き継いで動かす。リポジトリ自身が `core.hooksPath` を設定している場合
  （husky など）はそちらが優先され、共通の検査は動かない。その場合も Claude Code のコミットは `bash-guard` が
  実行前に同じ検査をする（`commit -a` は未ステージの変更も見る）。実行前の時点なので、`git add x && git commit` の
  ように同じコマンドで足したものは見えない。検査するのは Claude Code のプロジェクトのリポジトリで、
  `git -C 別の場所 commit` は対象外

### hook が自動で実行するもの

| hook | 実行するもの | 依存 |
| --- | --- | --- |
| SessionStart | `dev board session-start`、`dev check session-start`（宣言の承認の確認） | bash, git, jq |
| UserPromptSubmit / PostToolUse / Stop / Notification / StopFailure | `dev hook ...`（列の状態・通知・計測） | tmux, notify-send または powershell.exe |
| PreToolUse(Bash) / PostToolUse / Stop | `dev check ...` と、プロジェクトが宣言した `edit-check` のコマンド | bash, git, jq, sha1sum, python3（Stop の返事の言語の判定。無ければその確認だけ飛ばす） |
| git pre-commit（全リポジトリ） | `scripts/secret-scan.sh` と各リポジトリ自身の hook | bash, git, grep |

外部ツールの自動インストールはしない。

## AI エージェント設定

### グローバル（install が配置）

| 配置先 | 実体 | 備考 |
| --- | --- | --- |
| `~/.claude/CLAUDE.md` | `agents/AGENTS.md` | シンボリックリンク |
| `~/.claude/agents/reviewer.md` / `researcher.md` | `agents/claude/agents/` | シンボリックリンク（1 ファイルずつ。手で置いた定義は残る） |
| `~/.claude/plugins-optional.md` | `agents/claude/plugins-optional.md` | 拡張の導入方針と、プロジェクトごとに入れる候補の一覧（作業が当てはまると Claude が導入を提案する） |
| `~/.claude/keybindings.json` | `agents/claude/keybindings.json` | Claude Code のキー割り当て（会話のスクロール。`Alt-p` / `Alt-n` を半ページへ。先頭・最新へは tmux が既定の `Ctrl-Home` / `Ctrl-End` を送る） |
| `~/.claude/skills/<名前>` | `agents/claude/skills/<名前>` | スキル（全環境共通。`agents/claude/skills/` に置いたフォルダを全部、1 つずつリンク。出所・版・外し方は下の「スキル」） |
| `~/.config/git/hooks` | `git/hooks` | シンボリックリンク（`~/.gitconfig` の `core.hooksPath`） |
| `~/.claude/settings.json` の `hooks` | `agents/claude/hooks.json` | **キー単位で置き換え**（他の設定は触らない） |
| `~/.claude/settings.json` の `permissions` | `agents/claude/permissions.json` | **追記と削除のみ**（`allow` / `ask` / `deny` を足し、`remove`（旧い書き方）を allow と deny から消す。手で足したルールは残る） |
| `~/.claude/settings.json` の `wheelScrollAccelerationEnabled` | （`scripts/install.sh` に直書き） | **常に false に上書き**（タッチパッドで一気に流れるのを止める。手で true にしても install で戻る） |
| `~/.claude/settings.json` の `language` | （`scripts/install.sh` に直書き） | **未設定のときだけ `日本語`**（返事を日本語にする予防。漏れたときは Stop hook が差し戻す。手で変えた値は残す） |
| `~/.claude/settings.json` の `env.EDITOR` / `env.VISUAL` | `nvim/lite.sh`（`scripts/install.sh` に直書き） | **常に上書き**（Ctrl+G で開くエディタを文章用の軽い nvim にする。下の「Neovim」） |
| Claude Code プラグイン（user スコープ） | `agents/claude/plugins.txt` | **未導入のものだけ導入**（`claude plugin install`。一覧から消しても自動では外さず、doctor が警告する） |

### スキル

Anthropic 公式のスキルを版を固定してコピーし、`~/.claude/skills/` へ 1 つずつリンクする（2026-12-07 導入）。
選んだ根拠は 2026-12-06 の検証で「推奨」とした 4 件のうち 3 件（doc-coauthoring はライセンス表記が無いため見送った。DESIGN.md）。同じ検証で「条件付き」「保留」としたものは入れていない。

| スキル | 出所（コミット） | ライセンス | 用途 |
| --- | --- | --- | --- |
| internal-comms | anthropics/skills `skills/internal-comms`（`c82f95b`） | Apache 2.0（同梱の LICENSE.txt） | 社内向けの文章の起草 |
| canvas-design | anthropics/skills `skills/canvas-design`（`c82f95b`） | Apache 2.0（同梱）。フォントは各 OFL（同梱） | ポスター・ビジュアルの作成（.png / .pdf）。**SKILL.md を 1 文だけ書き換えた**（下の「上流からの変更」） |
| 3-statement-model | anthropics/financial-services `plugins/vertical-plugins/financial-analysis/skills/3-statement-model`（`18162e3`） | Apache 2.0（リポジトリの LICENSE を LICENSE.txt として同梱） | 財務 3 表モデルのテンプレートを埋める |

- 上流からの変更: canvas-design の SKILL.md の「必要なフォントは何でもダウンロードして使う」1 文を、
  「同梱の `./canvas-fonts` か信頼できる入手元（Google Fonts、書体の制作元の公式サイト）のものだけ使い、同梱に無いものは入手元を示してから取得する」に置き換えた
- 版を上げる: `agents/claude/skills/<名前>` を消してから、公式リポジトリの新しいコミットの同じフォルダをコピーし直し、上の表のコミットを書き換える。
  差分を読んでから入れる。canvas-design は上の「上流からの変更」を当て直す。3-statement-model はフォルダに LICENSE が無いので、financial-services 直下の `LICENSE` を `LICENSE.txt` として置き直す
- 足す: `agents/claude/skills/<名前>/` に置き、この表に出所・版・ライセンスを書いて `./scripts/install.sh` を実行する（リンクの一覧は書かなくてよい。`scripts/lib.sh` の `LEGACY_PATHS` にある名前は使わない）
- 外す: `agents/claude/skills/<名前>` を消し、この表の行を消してから `./scripts/install.sh` を実行する（切れたリンクを install が外す）
  （その場で外すだけなら `rm ~/.claude/skills/<名前>`。リンクなので dotfiles 側の実体は残る）
- Claude.ai でも使う: 設定画面の Skills からアップロードする zip を作る（フォルダごと入れる）。
  `mkdir -p ~/Downloads/claude-ai-skills && cd agents/claude/skills && zip -r ~/Downloads/claude-ai-skills/<名前>.zip <名前>`（`zip` は install の導入対象外）

リンク先に実ファイル・実ディレクトリがあると、install は `<名前>.bak.<日時>` に退避してからリンクを張る
（既存のシンボリックリンクはそのまま張り替える）。退避したものは doctor が知らせるので、中身を確かめて不要なら消す。

撤去した旧構成のリンク（`~/.codex/AGENTS.md`、`~/.copilot/copilot-instructions.md`、`~/.gemini/GEMINI.md` など）は
install がリンクのときだけ消す（`scripts/lib.sh` の `LEGACY_PATHS`）。CLI 本体や実ファイルの設定は消さない。

プロジェクトの AGENTS.md には共通ルールを入れない（Claude Code がグローバル設定と結合して読むため、入れると二重になる）。

### プロジェクト（dev init が配置）

| 配置物 | 実体 |
| --- | --- |
| `AGENTS.md` | プロジェクト固有ルールと検証の宣言の正本（編集はここへ）。共通ルールは含まない |
| `CLAUDE.md` | `AGENTS.md` へのリンク（Claude Code が読む名前） |

どちらも `.gitignore` に自動追記される（個人設定のためコミットしない）。`dev clean` で元へ戻る。

`dev init --force` が最新化するのは `AGENTS.md` の説明部分（最初の `##` より前）で、書き込んだ各節は残る。
テンプレートに新しく増えた節（例: 検証と完了）は末尾に足される。共通ルールを前に結合していた旧形式の
`AGENTS.md` も、同じ操作で固有ルールだけに移行される。固有ルールの見出し
（`# プロジェクト固有の AI エージェントルール`）が無いファイルは上書きしない。

廃止した `AGENT_HANDOFF_LOG.md`（旧作業ログ）は作らなくなった。既存のものは消さず、`dev doctor` が
未完了（pending / in_progress）の項目を一覧にする。掲示板へ移すかどうかは手で決め、移したら手で消す。

## マシン固有設定（Git 管理外）

| ファイル | 用途 |
| --- | --- |
| `~/.zshrc.local` | gcloud SDK、仕事用の環境変数、追加 PATH など（zshrc 末尾で source）。`DEV_ROOTS`・`DEV_PROTECTED_BRANCHES`・`DEV_DENY_PROTECTED_PUSH`・`DEV_REPLY_LANG` もここ |
| `~/.bashrc.local` | 同上の bash 版（bash に落ちたとき用） |
| `~/.gitconfig.local` | user.name / user.email など |

### Windows Terminal（WSL では install が自動で設定）

WSL で `./scripts/install.sh` を実行すると、`scripts/wt-settings.py` が Windows 側の
`settings.json` に以下を足す（設定済みの項目は触らず、書き込む前にバックアップを取る）。
ディストリを足したときは、Windows Terminal でそのディストリを一度開いてから install を再実行する。

install が「JSON として読めないため変更しません」と表示したとき（自分でコメントを書き込んだ場合など）だけ、
以下の手順で手作業する。

**できるようになること**
- タブ名が tmux のセッション名（＝プロジェクト名）になる
- Shift+Enter で、Claude Code などの入力欄の中で改行できる（Alt+Enter と同じ動き）

**編集するファイル**

```text
%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json
```

Windows Terminal の設定画面（`Ctrl+,`）の左下「JSON ファイルを開く」でも同じファイルが開く。
編集前にコピーを取っておくと、壊したときに戻せる。保存すると即反映され、再起動は不要。

**手順 1. Shift+Enter のキー割り当てを足す**

ファイル内の `"actions": [` の直後に、次の 1 項目を足す（後ろにカンマを付ける）。

```json
{ "command": { "action": "sendInput", "input": "\u001b\r" }, "id": "User.shiftEnterNewline" },
```

同じく `"keybindings": [` の直後に、次の 2 項目を足す。

```json
{ "id": "User.shiftEnterNewline", "keys": "shift+enter" },
{ "id": null, "keys": "alt+enter" },
```

2 行目は Alt+Enter の既定動作（全画面切り替え）を外す設定。これで Alt+Enter でも改行できる
（`"keys": "alt+enter"` の項目が既にあれば 2 行目は不要）。

**手順 2. タブ名の上書きを許可する**

`"profiles"` → `"list"` の中から、WSL のディストリの項目（`"source": "Microsoft.WSL"` があるもの）を探し、
`"suppressApplicationTitle": false,` を 1 行足す。ディストリが複数あれば全部に足す。

```json
{
    "guid": "{ca8057ad-...}",
    "hidden": false,
    "name": "Ubuntu",
    "source": "Microsoft.WSL",
    "suppressApplicationTitle": false
}
```

WSL が自動で作るプロファイルではこの値が `true` になっていて、tmux からのタブ名の変更が無視される。
ディストリを作った直後は一覧に無いことがある。そのときは Windows Terminal でそのディストリを一度開くと追加される。

**確認**
- tmux のセッション（`dev`）に入ると、タブ名がプロジェクト名になる
- Claude Code の入力欄で Shift+Enter を押すと、送信されずに改行される
- 保存後に Windows Terminal が設定エラーを出したら、カンマの付け忘れか付けすぎ。エラーに出る位置を直す

Shift+Enter は全タブ共通で効く。zsh でも Shift+Enter はコマンド実行ではなく改行になる。

Ubuntu デスクトップの GNOME Terminal には同じ設定が無いため、Shift+Enter を Alt+Enter に変換する
xremap のルールで代用している（`xremap/config.yml`、導入手順は次節）。
xremap が無い環境では Alt+Enter で改行する。

### キーリマップ（Ubuntu Desktop: xremap）

Emacs 風のカーソル移動・編集キーに、Windows 流の `Ctrl-C` / `Ctrl-V` / `Ctrl-X` を残したハイブリッド。
端末（GNOME Terminal）は除外し、代わりに Shift+Enter の改行だけを効かせる。

設定ファイル（`~/.config/xremap/config.yml`）とユーザーユニット（`~/.config/systemd/user/xremap.service`）は
install がリンクする。xremap 本体まわりは手動で入れる（cargo と sudo が要るため install には含めない）。

1. `cargo install xremap --features gnome`（`~/.cargo/bin/xremap` に入る。ユニットはこの場所を起動する）
2. GNOME 拡張「xremap」（`xremap@k0kubun.com`）を extensions.gnome.org から入れて有効化
   （アクティブなアプリ名を xremap に渡す。無いとアプリ別の設定が効かない）
3. uinput を sudo 無しで使えるようにする:
   ```bash
   echo 'KERNEL=="uinput", GROUP="input", TAG+="uaccess"' | sudo tee /etc/udev/rules.d/input.rules
   sudo gpasswd -a "$USER" input   # 反映には再ログインが必要
   ```
4. `systemctl --user enable --now xremap`

設定を変えたら `systemctl --user restart xremap` で反映する（`--watch` はデバイスの抜き差しの監視で、
設定ファイルの変更は自動では読み直さない）。アプリ名は `journalctl --user -u xremap` の
`application:` 行で確認できる。OS アップグレードでアプリ名が変わると除外が外れる
（Ubuntu 26.04 で `gnome-terminal-server` → `org.gnome.Terminal` になった）。

### キーリマップ（Windows: AutoHotkey、WSL では install が自動で設定）

xremap と同じ Emacs 風のキー操作を Windows 全体に効かせる。Windows Terminal は除外している
（端末の中は tmux・シェル側のキーに任せる）。スクリプトの正本は `windows/autohotkey/EmacsStyle.ahk`。

WSL で `./scripts/install.sh` を実行すると、次を自動で行う。

- スクリプトを `%USERPROFILE%\.config\autohotkey\EmacsStyle.ahk` にコピーする
  （リンクにしないのは、Windows へのログイン時に WSL が起動しておらず読めないことがあるため）
- スタートアップフォルダ（`%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup`）に
  `EmacsStyle.ahk.lnk` を作る。同じ名前のスクリプトを起動する古いショートカットは削除する
- スクリプトが変わっていれば、動いている AutoHotkey を止めて起動し直す

手作業が要るのは AutoHotkey v2 本体の導入だけ（未導入なら install がその旨を表示する）。

```powershell
winget install AutoHotkey.AutoHotkey
```

入れたら WSL で install を再実行する。**スクリプトを直すときは dotfiles 側を編集して install を実行する**。
Windows 側のコピーを直接直しても、次の install で上書きされる（`dev doctor` が差分を警告する）。

## ファイル構成

```
dotfiles/
├── bin/dev              # 唯一のユーザーコマンド（束と列・hook の状態表示・計測）
├── docs/                # PROJECT.md（要件の正本）/ DESIGN.md（設計の判断・理由・採らなかった案）
├── scripts/
│   ├── lib.sh           # リンク対応表とプロジェクトの探索・宣言の読み取り（各スクリプトで共有）
│   ├── board.sh         # dev board（プロジェクト間の掲示板）
│   ├── check.sh         # dev check（hooks から呼ぶ機械的な判定）
│   ├── secret-scan.sh   # コミット時の秘密情報の検査
│   ├── test.sh          # tests/*_test.sh をまとめて実行（CI と手元）
│   ├── install.sh / uninstall.sh / doctor.sh
│   ├── init.sh / clean.sh          # dev init / dev clean の実体
│   ├── lint.sh          # シェル（構文 + shellcheck）・JSON・TOML の検査（hook と pre-commit から呼ぶ）
│   └── wt-settings.py   # WSL で Windows Terminal の設定を足す（install から呼ぶ）
├── agents/
│   ├── AGENTS.md        # グローバル AI 指示の単一正本
│   ├── claude/hooks.json           # ~/.claude/settings.json の hooks の正本
│   ├── claude/permissions.json     # 同 permissions に足すルール
│   ├── claude/agents/              # サブエージェント（reviewer / researcher）
│   ├── claude/plugins.txt          # user スコープで入れる Claude Code プラグインの一覧
│   ├── claude/plugins-optional.md  # 拡張の導入方針とプロジェクトごとの候補一覧
│   ├── claude/skills/              # 全環境共通のスキル（公式から版を固定してコピー。README の「スキル」）
│   ├── claude/keybindings.json     # Claude Code のキー割り当て（会話のスクロール）
│   └── templates/       # dev init 用テンプレート
├── shell/open-url.sh    # URL をブラウザで開く（WSL の BROWSER と prefix + u で共有）
├── shell/common.sh      # bash / zsh 共通のエイリアス・関数（二重管理を防ぐ）
├── zsh/zshrc            # メインシェル設定 + starship.toml（プロンプト）
├── bash/bashrc          # フォールバック用の薄い bash 設定
├── tmux/tmux.conf       # + tmux.wsl.conf / tmux.ubuntu.conf（クリップボード差分）
│   ├── dotbar-right.sh  # ステータスバー右側（列ごとの状態・負荷・メモリ・日付）
│   ├── pane-info.sh     # ペイン上端の作業ディレクトリと git ブランチ
│   ├── scroll.sh        # Alt-p / Alt-n / Alt-i / Alt-< / Alt-> のスクロールと前のプロンプト・先頭・最新への移動
│   └── pick.sh          # prefix + y / u の実体（画面の行・URL を fzf で拾う。試用中）
├── git/gitconfig        # + hooks/（全リポジトリ共通の pre-commit と、各リポジトリの hook への引き継ぎ）
├── tests/               # 振る舞いのテスト（bash のみ。使い捨ての HOME・tmux サーバーで動かす）
├── .github/workflows/ci.yml  # push・PR ごとに lint・テスト・install --dry-run
├── nvim/                # LazyVim ベース + lite.lua / lite.sh（Claude Code の Ctrl-G 用の軽い設定）
├── xremap/              # Ubuntu Desktop のキーリマップ（config.yml + ユーザーユニット）
├── windows/autohotkey/  # Windows のキーリマップ（EmacsStyle.ahk + スタートアップ登録用 ps1）
├── .claude/             # このリポジトリ限定の Claude Code 設定（Claude の編集直後に scripts/lint.sh を呼ぶ hook）
├── .gitattributes       # AutoHotkey のスクリプトを改行変換させない（Windows 側へそのままコピーするため）
├── .githooks/pre-commit # コミット時に秘密情報と scripts/lint.sh で検査（手での編集も拾う。install が有効化）
├── .gitignore           # 一般的な除外に加え、dev init が置く AGENTS.md / CLAUDE.md を管理対象外にする
└── .shellcheckrc        # shellcheck の除外設定（lint.sh / 手動実行で共通）
```

## 設定を追加・変更するとき

install・uninstall・doctor・README が食い違わないよう、次をまとめて揃える。

- **ホームに置くファイル**: `scripts/lib.sh` の `LINKS` に1行足す（install がリンクし、uninstall が外し、doctor が確かめる。3スクリプト側は触らない）
- **新しいコマンドへの依存**: `install.sh` に導入処理、`doctor.sh` に `check_cmd` を足す
- **リンクではなくマージで置くもの**（`~/.claude/settings.json` の一部）: install の個別処理に足す。既にあるマシンには自動で入らないので、補う処理も足す
- **スキル（単体）**: `agents/claude/skills/<名前>/` に置き、README の「スキル」の表に出所・版・ライセンスを書く（install が自動でリンクする）
- **Claude Code プラグイン**: 全環境共通なら `agents/claude/plugins.txt` に1行、プロジェクトごとの候補なら `agents/claude/plugins-optional.md` の表に1行足す
- **やめたリンクやコマンド**: `LINKS` から `LEGACY_PATHS` へ移す（install が掃除し、doctor が残りを知らせる）。スキルはフォルダを消せば install が切れたリンクを外す
- **README**: 「グローバル（install が配置）」の表と「ファイル構成」を直す
- **確かめ方**: `./scripts/install.sh --dry-run`、`./scripts/test.sh`、`dev doctor`。シェル・JSON・TOML は `scripts/lint.sh <file>...` で検査できる（Claude の編集直後は hook が、コミット時は pre-commit が自動で呼ぶ）

## リファレンス

### tmux（prefix: `Ctrl-]`）

ステータスバーは tmux-dotbar。左: セッション名。モード中はその表示に置き換わる
（黄 PREFIX: prefix 押下中 / シアン COPY: コピーモード / 赤 SYNC: `prefix + C-s` の同期入力中）。
中央: ウィンドウ名（ズーム中のウィンドウにはアイコン）、右: `tmux/dotbar-right.sh` が生成する情報バー
（列ごとの Claude Code の状態・負荷・メモリ使用率・日付）と、tmux 自身が描く時刻。5 秒間隔で更新。
日時は右端に太い区切り（┃）で分け、年月日と英語の曜日（土曜は青・日曜は赤）、時刻は青い背景の塊で表示する（フルスクリーンで Windows のタスクバーが隠れても時計として使える）。
負荷はコア数あたりの割合、メモリは使用率を横棒で示し、80% 以上で棒が赤になる。
ペイン上端には番号（アクティブは青）・プロジェクト名と状態（dev の列）またはタイトル・作業ディレクトリ・git ブランチ
（黄 `*` は未コミットの変更あり）を出す（`tmux/pane-info.sh`）。
ペインの枠は通常は青（アクティブ）で、コピーモード中はシアン、同期入力中は全ペインが赤になる。
Claude Code は全画面（代替画面）で描くため、tmux には履歴が残らず、スクロールは Claude Code 自身がする。
`Alt-p` / `Alt-n`（Emacs のカーソル上下に合わせた）は tmux が受け、`tmux/scroll.sh` が見えている範囲の半分を動かす。
Claude Code のペインでは押したキーをそのまま渡し、`agents/claude/keybindings.json`（`~/.claude/keybindings.json` へリンク）で割り当てた
Claude Code の半ページスクロールで会話の表示領域の半分を一度に動かす（量は Claude Code が表示領域から決めるので、WSL と Ubuntu でそろう。両方で確認済み）。
shell のペインではコピーモードでペインの高さの半分を 1 行ずつ小刻みに動かす（目安 0.2〜0.3 秒で、目で追える）。
`Alt-p` に割り当てたため、Claude Code のモデル選択（既定の `Alt-p`）は `/model` で、zsh の `Alt-p`（履歴の前方一致検索）は `Ctrl-r` で代わりにする。
タッチパッドで速く動かすと一気に流れる加速は install が settings.json の `wheelScrollAccelerationEnabled: false` で切る。
1 回あたりの量は Claude Code の `/scroll-speed` で変えられる。shell のペインのタッチパッドは 1 回 2 行（tmux の既定は 5 行）。
列のドットは、緑 ● 作業中 / 緑 ○ 入力待ち / 橙 ● 承認待ち / 灰 ● シェルに戻った（「列の見出しと通知」参照）。

| キー | 動作 |
| --- | --- |
| `Alt-h/j/k/l` | ペイン移動（nvim 分割との相互移動対応） |
| prefix + `\|` / `-` | 水平 / 垂直分割 |
| prefix + `H/J/K/L` | ペインリサイズ |
| prefix + `z` | ペインズーム（狭い画面で単独表示） |
| `Alt-p` / `Alt-n` | 見えている範囲の半分、上 / 下へスクロール（Emacs のカーソル上下に合わせた）。Claude Code のペインでは Claude Code 自身が、shell のペインでは tmux のコピーモードがスクロールする（一番下まで戻ると自動で抜ける）。nvim などにはキーをそのまま渡す |
| `Alt-i` | 前の自分の入力へ。Claude Code では閲覧モード（`Ctrl-o`）に入って `{` を押すのと同じ（続きは `{` / `}`、`q` で戻る。閲覧モードの中では押さない。`Ctrl-o` で抜けて `{` が入力欄に入る。Claude Code が重いと切り替えが間に合わず `{` が入力欄に残ることもある）。shell のペインではコピーモードで前の `❯` の行へ |
| `Alt-<` / `Alt->` | 遡れる範囲の先頭へ / 最新へ戻る（Emacs のバッファの先頭・末尾。Claude Code の `Ctrl-End` と同じ。Claude Code では会話全体の最初ではなく、Claude Code が画面に持っている範囲の先頭）。Claude Code のペインでは Claude Code 自身が、shell のペインではコピーモードで先頭へ / コピーモードを抜けて最新へ。nvim などにはキーをそのまま渡す。shell の zsh 既定の `Alt-<`（履歴の先頭）は使えなくなる |
| コピーモードで `Ctrl-p` / `Ctrl-n` | 1 行 上 / 下 |
| コピーモードで `{` / `}` | 前 / 次のプロンプト（`❯` の行）へ |
| コピーモードで `Alt-<` / `Alt->`・`Ctrl-g` | 先頭へ / 抜ける |
| Claude Code で `Ctrl-o` → `{` / `}` | 前 / 次の自分の入力へ（Claude Code の閲覧モード。`/` で検索、`q` で戻る） |
| prefix + `C` | dev の列（Claude Code と shell）をまとめて閉じる（確認あり） |
| prefix + `y` | 画面の行を fzf で拾う（**試用中**。Enter で同じ列の shell ペインへ入力 / `Ctrl-Y` でコピーのみ / `Tab` で複数選択） |
| prefix + `u` | 画面の URL を fzf で拾う（**試用中**。Enter でブラウザを開く / `Ctrl-Y` でコピーのみ。WSL は rundll32.exe 経由（`shell/open-url.sh`）） |
| prefix + `s` | セッション/ウィンドウツリー |
| prefix + `r` | 設定再読み込み |
| prefix + `X` / `Q` | セッション / サーバー終了（確認あり） |

### Neovim（LazyVim）

標準キーは <https://www.lazyvim.org/keymaps>（`<leader>` = Space）。このリポジトリの追加分:

| キー | 動作 |
| --- | --- |
| `jj` / `kk` | インサートモードから ESC |
| `-` | oil.nvim（ディレクトリ編集） |
| `<leader>w` | 保存 |
| `V` で行を選んで `I` / `A` | 選んだ全行の行頭 / 行末に一括で入力（`Esc` で全行に反映。矩形選択の `Ctrl-V` は Windows Terminal の貼り付けに取られるため） |
| `Alt-h/j/k/l` | tmux ペインへ移動 |

旧自前設定からのキー変更: リネームは `<leader>cr`（旧 `<leader>rn`）、フォーマットは `<leader>cf`、
ファイル検索は `<leader>ff` / grep は `<leader>/`（snacks ピッカー）。

Claude Code の `Ctrl-G`（入力欄をエディタで編集）では、文章用の軽い nvim（`nvim/lite.sh` → `nvim/lite.lua`）が開く。
LazyVim を読まないので LSP・lint・補完・スペルチェックの警告は出ず、長い行は折り返す。`nvim/lua/config/keymaps.lua` で足したキー（`jj` / `kk`・`<leader>w`・上の `I` / `A`）は同じだが、LazyVim 標準のキーは無い。
`j` / `k` は折り返した見た目の 1 行ずつ動く。

言語サポートの追加は `:LazyExtras`。プラグイン更新は `:Lazy update` → `lazy-lock.json` をコミット。

### シェル（zsh + starship）

プロンプトは starship（`zsh/starship.toml`）。ディレクトリ・git ブランチ/状態・
Node/Python バージョンを常時表示し、失敗したコマンドは ❯ が赤くなり右側に終了コードが出る。

| 機能 | 操作 |
| --- | --- |
| 履歴からのゴースト補完（zsh-autosuggestions） | `→` で確定 |
| コマンドの正誤色分け（zsh-syntax-highlighting） | 打つだけ（存在しないコマンドは赤） |
| 履歴のあいまい検索（fzf） | `Ctrl-R` |
| ファイル / ディレクトリ検索（fzf） | `Ctrl-T` / `Alt-C` |
| ディレクトリ名だけで cd / cd 履歴 | `auto_cd` / `cd -<Tab>` |

エイリアス・関数は `shell/common.sh`（bash と共通）:

```bash
ll / la / l      # eza ベースの ls（Nerd Font アイコン付き）
open             # WSL: explorer.exe / Ubuntu: xdg-open
# WSL では BROWSER=shell/open-url.sh（gcloud auth login などが Windows の既定ブラウザを開く）
g / gst / gco / gcb / gl / gpl / gps / gpf / gaa / gcm   # git 短縮
cproj            # git ルートへ cd
ff / fcd         # fzf でファイルを開く / ディレクトリ移動
mkcd / extract / path
```

## トラブルシューティング

- **まず**: `dev doctor`
- **nvim の挙動がおかしい（移行直後など）**: キャッシュをクリアして再起動
  ```bash
  rm -rf ~/.local/share/nvim ~/.local/state/nvim ~/.cache/nvim
  nvim   # LazyVim が全プラグインを再導入する
  ```
- **プロンプトやステータスバーのアイコンが □（豆腐）になる**: 端末のフォントが Nerd Font になっていない。
  セットアップ節のフォント手順を参照
- **nvim ダッシュボードの Find File/Find Text が何も表示せずエラーが一瞬出る**: `fzf` が古い
  （apt 版は `transform` アクション未対応で fzf-lua がエラーになる）。`./scripts/install.sh --force`
  で upstream の最新バイナリに更新される（`dev doctor` で `fzf` のバージョンを確認可能）
- **日本語の曖昧幅文字（○△→ 等）の幅がズレる**: 端末側の曖昧幅設定を narrow（半角）にする。
  nvim 側の `ambiwidth=double` は LazyVim のアイコン UI と非互換のため使わない
- **WSL で通知が出ない・スクショを貼り付けられない・タブ名が変わらない**（`cmd.exe` を実行すると
  「実行形式エラー」）: WSL interop が消えている。systemd が動く別のディストリが起動すると、
  全ディストリで消える（カーネル共有のため）。そのディストリで `./scripts/install.sh` を一度実行すると
  `/etc/binfmt.d/WSLInterop.conf` が置かれて再発しなくなる。その場しのぎは PowerShell で `wsl --shutdown`
- **WSL で `gcloud auth login` などがブラウザを開かず URL を出すだけ**: シェルを開き直していない。
  `shell/common.sh` が WSL では `BROWSER` を `shell/open-url.sh`（Windows の `rundll32.exe url.dll,FileProtocolHandler` で既定のブラウザに渡す）にする。
  Claude Code の `!` で流すときは、Claude Code を起動したシェルに `BROWSER` が入っている必要がある（入れたあと起動し直す）
- **列の見出しが「停止」のまま**: その列の上のペインで `claude --name <プロジェクト名>` を起動し直す
- **検証コマンドが確認に回る・edit-check が動かない**: 宣言が未承認か、承認後に書き換えた。列の下の shell ペインで `dev trust` を実行して承認する
- **ターンの終わりに毎回同じ指摘が出る**: 変更が続いている間は、変更のたびに 1 回出る。検証コマンドの宣言が
  実際の実行の形と合っているか（パイプを付けていないか）を確かめる

### 旧コマンドからの移行表

| 旧 | 新 |
| --- | --- |
| `ta` / `tan` / `tacc` / `dev up <path>` | `dev` / `dev <名前\|パス>` |
| `tl` | `dev ls` |
| `tk` | `dev kill` |
| `treset` | `tmux kill-server` |
| `aidev init` / `aidev clean` | `dev init` / `dev clean` |
| `dev send/peek/status/wait/report`（委譲） | 廃止（Claude 一本化。戻し方は「運用」） |
| `dotfiles install/uninstall/doctor` | `dev install/uninstall/doctor` |
