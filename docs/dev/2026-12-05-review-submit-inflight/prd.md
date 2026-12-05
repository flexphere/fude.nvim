# PRD: :FudeReviewSubmit の送信中に重ねて送らない

- 状態: 承認
- 承認日: 2026-12-05
- ブランチ: fix/review-submit-inflight
- PR: https://github.com/flexphere/fude.nvim/pull/367

## 目的
issue #324「approve が二重に投稿されることがある」を直す。

`:FudeReviewSubmit` は、本文の入力を閉じてから GitHub に送る。応答を待つあいだも、もう一度 `:FudeReviewSubmit` を実行できる。pending review が無いときは、そのたびに `gh.create_review` が走るため、Approve が 2 件できてしまう。pending review があるときは、同じ review を 2 回 submit しようとして、2 回目がエラーになる。

うまくいったと言える状態: 送信の応答が返るまで、2 回目の送信は GitHub に届かない。ユーザーには「送信中」と分かる。

## 利用者
GitHub の PR をレビューする fude.nvim の利用者。`:FudeReviewSubmit` で Approve などを送ったあと、反応が遅いと感じてもう一度実行する人。

## 受け入れ基準

| # | 基準 | 種類 | 確かめる方法 | 結果 | 根拠 |
|---|---|---|---|---|---|
| AC1 | pending review が無い状態で、`submit_as_review` の応答が返る前にもう一度 `submit_as_review` を呼ぶと、2 回目の callback に `"A review submission is already in progress"` が渡り、`gh.create_review` は 1 回だけ呼ばれる | 自動 | `tests/fude/sync_integration_spec.lua`「refuses a second submit while creating a review is in flight」 | 満たした | refuses a second submit while creating a review is in flight（通過。拒否を外すと落ちる） |
| AC2 | pending review がある状態で、`submit_as_review` の応答が返る前にもう一度 `submit_as_review` を呼ぶと、2 回目の callback に同じエラーが渡り、`gh.submit_review` は 1 回だけ呼ばれる | 自動 | `tests/fude/sync_integration_spec.lua`「refuses a second submit while submitting the pending review is in flight」 | 満たした | refuses a second submit while submitting the pending review is in flight（通過） |
| AC3 | 送信が成功して応答が返ったあとに `submit_as_review` を呼ぶと、GitHub への送信がもう一度走る | 自動 | `tests/fude/sync_integration_spec.lua`「accepts a new submit after the previous one finished」 | 満たした | accepts a new submit after the previous one finished（通過。解除を外すと落ちる） |
| AC4 | 送信が失敗して応答が返ったあとに `submit_as_review` を呼ぶと、GitHub への送信がもう一度走る | 自動 | `tests/fude/sync_integration_spec.lua`「accepts a new submit after the previous one failed」 | 満たした | accepts a new submit after the previous one failed / accepts a new submit after submitting the pending review failed（通過） |
| AC5 | 本文が必要なのに無い、または HEAD の SHA が取れずに送信の前で断ったあと、`submit_as_review` を呼ぶと、GitHub への送信が走る | 自動 | `tests/fude/sync_integration_spec.lua`「a submit refused before sending does not block the next one」 | 満たした | a submit refused before sending does not block the next one（通過） |
| AC6 | 送信中に `:FudeReviewSubmit` を実行すると、WARN の通知「A review submission is already in progress」が出て、種類の選択（`ui.select_review_event`）は開かない | 自動 | `tests/fude/commands_spec.lua`「refuses :FudeReviewSubmit while a submit is in flight」 | 満たした | refuses :FudeReviewSubmit while a submit is in flight（通過） |
| AC7 | 送信中に `:FudeReviewStop` → `:FudeReviewStart` をしてから古い応答が届くと、新しいセッションの `pending_review_id`・`pending_comments`・送信中の印は変わらず、古い送信の callback は結果を受け取る | 自動 | `tests/fude/sync_integration_spec.lua`「a response arriving after stop and restart leaves the new session untouched」 | 満たした | a response arriving after stop and restart leaves the new session untouched / a created review answered after stop and restart does not refresh the new session（通過） |
| AC8 | 既存の `submit_as_review` と `:FudeReviewSubmit` のテストがすべて通る（既存の挙動） | 自動 | `make all` → 終了コード 0 | 満たした | make all 終了コード 0（レビュー役が確認） |
| AC9 | 実際の PR で、`:FudeReviewSubmit` → Approve → 本文を空のまま `q` の直後にもう一度 `:FudeReviewSubmit` を実行すると、WARN が出る。PR の Reviews に Approve は 1 件だけ増える | 手動 | 手順のとおり実行し、GitHub の PR の Conversation で増えた Approve を数える → 1 件 | 未確認 | レビュー役がコードを読み、手順どおりなら合格になると判定（実機は未確認） |

## 影響分析
- **変えるモジュールと関数**
  - `comments/sync.lua` の `submit_as_review`: 送信中の印を立て、応答で下ろす。印が立っているあいだは断る。
  - `commands.lua` の `submit_review`（ローカル関数）: 最初に印を見て、立っていれば WARN を出して終わる。
  - `config.lua`: `state.submitting_review` を既定値と `reset_state()` に足す。
- **呼び出し元**
  - `submit_as_review` を呼ぶのは、`commands.lua:213` の `submit_review` だけ。`comments.lua:28` は再エクスポートしている。
  - テスト: `sync_integration_spec.lua`、`commands_spec.lua`（モック）。
- **CLAUDE.md の設計制約**
  - 新しい state のフィールドなので、State Dependencies の表に `submitting_review` を足す（W: comments/sync、R: comments/sync, commands）。足さないと `make check-state-deps` が落ちる。
  - 印は、セッションの state テーブルに置く。`reset_state()` で丸ごと消え、遅れた応答は古いテーブルの印だけを下ろす。`resolving_thread` と同じ形で、pj-checklist の「後着した古い応答」の項目に沿う。
- **影響を受ける機能（既存の挙動）**
  - 送信の成功・失敗の通知
  - 下書きの削除（`remove_if_unchanged`）
  - pending の状態の消去と `fetch_comments` による再取得
  - 本文が必要なときのエラー
  - これらは既存のテストで守られているので、AC8 で確かめる。
- **過去の知見**
  - review-lessons の「Overview の読み込み中 float」の件。進行中の印をモジュール変数に置いたため、stop → start のあとも新しいセッションが断られ続けた。
  - 対策: 印はモジュール変数ではなく state テーブルに置く（AC7）。

## 非同期の入口

| 入口 | 応答が届く前に閉じた | 止めた（stop） | 止めて再開した | 同じ要求が重なった | 取得中にユーザーが動かした |
|---|---|---|---|---|---|
| `gh.create_review` / `gh.submit_review` の応答 | 本文の入力は送信の前に閉じているので、関係しない。応答で結果を通知する（今と同じ） | 古い state の印だけを下ろす。結果の callback は呼ぶ（GitHub には送られているため、通知と下書きの削除は今と同じ）。新しい state・extmark・再取得には触らない | 新しいセッションの印・`pending_review_id`・`pending_comments` は変えない。新しいセッションの再取得もしない | ― | 何もしない（今と同じ） |
| ユーザーの `:FudeReviewSubmit` | ― | 止めたあとは、今と同じ「Not active」 | 新しいセッションでは、古い送信に関係なく送れる | 送信中なら WARN を出し、選択を開かない。選択を開いたあとで送信中になっていたら、`submit_as_review` がエラーを返す（ERROR で通知。下書きは消えない） | ― |

この表の振る舞いを支える守りは 3 つある。実装の後で 1 つずつ外し、テストが落ちることを確かめる。
- 送信中の印による拒否
- 応答で印を下ろすこと
- 古い state への応答で新しい state に触らないこと

## スコープ外
- 成功した送信のあとに、ユーザーがもう一度 Approve を送ること。これは正当な 2 回目の送信なので断らない。
- `sync_pending_review`（pending コメントの同期）と送信が重なる場合。
- 選択を開いたあとで断られたときに、入力した本文を下書きとして残すこと。

## 制約
- 印は `config.state` に置き、`reset_state()` で消える（モジュール変数にしない）。
- 送信の前の検査（本文が必要、HEAD の SHA）で断るときは、印を立てない。
- 通知の文言は英語で `fude.nvim: ` から始める（既存に合わせる）。
- CLAUDE.md の State Dependencies と `comments/sync.lua` の説明を更新する。

## 確認方法
- 固定のテスト: `make all`
- 守りを外す確認: 上の 3 つの守りを 1 つずつ外し、テストが落ちることを確かめる。

## 未決事項
- なし

## 変更履歴

| 日付 | 変更 | 理由 |
|---|---|---|
