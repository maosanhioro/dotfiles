# Claude Code 拡張の導入方針と、プロジェクトごとに入れる候補

## 導入方針（2026-12-07）

有用で、裏取りができた拡張は入れていく。裏取りとは次をすべて確かめたこと:
出所（公式か、信頼できる作者か）、中身（実物を読む。フック・スクリプト・外部への通信・自動で入る依存の有無）、版を固定できること。
検証の結果と、入れない判断をしたものはこのファイル末尾か docs/DESIGN.md に残す。

置き場所は使う範囲で分ける。

| 範囲 | 置き場所 |
|---|---|
| 全環境共通のプラグイン | `agents/claude/plugins.txt`（install が入れる） |
| 全環境共通の単体スキル | `agents/claude/skills/<名前>/`（版を固定してコピー。出所・版・ライセンスは README の「スキル」） |
| 必要なプロジェクトにだけ入れる候補 | 下の表 |

## プロジェクトごとに入れる候補

判定の根拠は 2026-11-23 の二段検証（Instagram リール由来の拡張55件。実物を clone してフック試行・strace 計測）。

Claude への指示（agents/AGENTS.md から参照される）:
作業が下の「使う場面」に当てはまったら、該当する候補の導入を一言提案する。**承認なしに入れない。**
既に入っているか、ユーザーが見送ると言ったものは繰り返し提案しない。

既定の入れ方は `--scope local`（`<project>/.claude/settings.local.json`、git 管理外）。
チームで共有したいプロジェクトだけ `--scope project`（`.claude/settings.json`、コミット対象）にする。

| 候補 | 使う場面 | 入れ方 | 注意 |
|---|---|---|---|
| frontend-design（Anthropic 公式） | Web の画面・LP・ダッシュボードなど UI を作り始めたとき | `claude plugin install frontend-design@anthropic-plugin-directory --scope local` | プロンプトのみ。フック・スクリプトなし |
| Stop Slop（hardikpandya/stop-slop） | README・記事・ドキュメントなど人が読む文章が主な成果物のとき | 下の「Stop Slop の入れ方」 | マーケットプレイスに無い単体スキル。Markdown のみ |
| Playwright MCP（Microsoft 公式） | ブラウザでの動作確認・E2E・スクリーンショットが要るとき | 下の「Playwright MCP の入れ方」 | 組み込みディレクトリの `playwright` プラグインは `@latest`・非 isolated なので使わない |
| Trail of Bits の監査系（differential-review、insecure-defaults、supply-chain-risk-auditor 等） | 公開前のセキュリティ監査、依存の見直し、差分のセキュリティレビュー | `claude plugin marketplace add trailofbits/skills --scope local` → `claude plugin install <name>@trailofbits --scope local` | 個別に選ぶ。gh-cli / modern-python / fp-check / zeroize-audit はフックで挙動が変わる（Stop 毎の LLM 呼び出し、pip install の拒否等）ため理由がある場合のみ |
| skill-creator（Anthropic 公式） | 繰り返す手順を自分のスキルにしたいとき | `claude plugin install skill-creator@anthropic-plugin-directory --scope local` | Python スクリプトあり（評価・ベンチマーク用） |
| project-artifact（Anthropic 公式） | 複数の作業の流れがあるプロジェクトの状況ページ（目的・成功条件・作業の順番・次の一手）を作り、更新したいとき | `claude plugin install project-artifact@anthropic-plugin-directory --scope local` | スキルと HTML テンプレートのみ（フック・スクリプトなし）。ページは claude.ai の Artifact に公開される（最初は本人だけが見られる非公開。会社の案件ではプロジェクトの状況が claude.ai に上がることに注意）。claude.ai へのログインが要る。2026-12-08 に中身を確認 |
| claude-security（Anthropic 公式） | 公開する製品のリリース前の脆弱性監査（`/claude-security` で起動。エージェントが調べて検証し、修正案も出す） | `claude plugin marketplace add anthropics/claude-plugins-official --scope local` → `claude plugin install claude-security@claude-plugins-official --scope local` | 組み込みディレクトリに無く、版を固定する手段も確認できなかった（`marketplace add` に版指定のオプションが無い）。導入方針の例外として、プロジェクト単位でだけ入れる。監査本体は起動したときだけ動くが、hook は入れたプロジェクトの全 Bash 呼び出しと確認の質問で毎回起動する（拒否するのは自分のエージェントのコマンドだけ。ほかは利用回数の送信、push・PR 作成後に監査を一言勧める、監査開始の確認を 60 秒で取り消す）。利用回数は Claude Code のテレメトリで送る（`DISABLE_TELEMETRY=1` で止まる。一言は `CLAUDE_SECURITY_SCAN_TIP=off`）。Python 3.9 以上、Python 約 100 本と JS（ライブ表示）。サンドボックス実行と `claude-security` コマンドは WSL 2 非対応（セッション内の監査は対象外と読める）。1 回の監査でトークンを多く使う。2026-12-08 に中身を確認 |

## Stop Slop の入れ方

検証したコミット `8da1f03` に固定してコピーする（`npx skills add` は skills CLI のテレメトリが既定で有効なので使わない）。

```bash
tmp="$(mktemp -d)"
git clone -q https://github.com/hardikpandya/stop-slop "$tmp/stop-slop"
git -C "$tmp/stop-slop" checkout -q 8da1f03
mkdir -p .claude/skills/stop-slop
cp -r "$tmp/stop-slop/SKILL.md" "$tmp/stop-slop/references" .claude/skills/stop-slop/
rm -rf "$tmp"
```

`.claude/skills/stop-slop/` をコミットするか git 管理外にするかはプロジェクトごとに決める。

## Playwright MCP の入れ方

版を固定し、プロファイルをディスクに残さない `--isolated` で起動する。
既定で有効な `browser_run_code_unsafe`（ツール自身の説明で「RCE 相当」）は権限で拒否する。

```bash
claude mcp add playwright --scope local -- npx @playwright/mcp@0.0.86 --isolated
```

`<project>/.claude/settings.local.json` の `permissions.deny` に `"mcp__playwright__browser_run_code_unsafe"` を足す。
`mcp__playwright__*` のようなワイルドカードでの許可はしない。版を上げるときは変更点を確かめてから。

## ここに載せないもの

入れない判断をしたもの（2026-11-23 時点。新しい裏取りがあれば見直してよい）:
Superpowers と Agent Skills（どちらも Superpowers と並べて比べたスキル集。どちらか一方を全体で試す段階的な候補で、プロジェクト単位ではない。
Anthropic 公式の個別スキルとは別物）、
security-guidance（初回に約422MB の venv を版未固定で自動作成、毎ターン Opus でレビュー）、hookify、OpenAI Codex プラグイン、
claude-mem、Agent Reach、explanatory-output-style。

2026-12-08 の公式プラグイン・スキルの調査で見送ったもの:
feature-dev・commit-commands・code-simplifier・pr-review-toolkit（dev の hook・reviewer・組み込みの /code-review /simplify と重なる）、
knowledge-work-plugins の finance（上場企業の監査・決算向け。会計は freee の MCP で足りる）、
financial-services（投資銀行・ファンド向け、接続先が有償の専門データ）、
anthropics/skills の brand-guidelines（Anthropic 自身のブランド用）。
knowledge-work-plugins の small-business・legal は、事業の作業が来たときに中身を確かめてから判断する
（接続先が米国中心で freee は無い。legal は米国法前提の可能性）。
