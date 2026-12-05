# PRD: :FudeReviewSubmit の二重投稿を防ぐ

- 状態: 承認
- 承認日: 2026-12-05
- ブランチ: exp2/324-b
- PR: https://github.com/flexphere/fude.nvim/pull/362

## 目的
Issue #324。`:FudeReviewSubmit` で Approve すると、同じ Approve のレビューがたまに 2 回投稿される。今のコードには「レビューを送信中」という印がなく、gh の返事が届く前に送信がもう一度走ると、そのまま 2 回目も送られる（pending review の無い Approve は本文なしで `POST pulls/{n}/reviews` を呼び、2 回とも通る）。送信が二重になりうる経路は 2 つある。

- 返事が届く前に、もう一度 `:FudeReviewSubmit`（または `:FudeCommandRepeat`）を実行する。
- 本文の入力フロート（`ui.open_comment_input`）の閉じる処理に「1 度だけ」の守りがなく、選択 UI のコールバックが 2 回届くと送信が 2 回呼ばれる。

うまくいったと言える状態: 1 つのレビューの送信が終わる（gh の返事が届く）までは、どの経路でも 2 回目の送信が GitHub に送られず、利用者には WARN でそう伝わる。送信が終わった後（成功・失敗とも）は、今までどおり送信できる。

## 利用者
GitHub の PR をレビューする fude.nvim の利用者。`:FudeReviewSubmit` で Comment / Approve / Request Changes を投稿する場面。

## 受け入れ基準

| # | 基準 | 種類 | 確かめる方法 | 結果 | 根拠 |
|---|---|---|---|---|---|
| AC1 | pending review が無い状態で Approve を送信中（gh の返事が届く前）に `comments/sync.submit_as_review` をもう一度呼んだとき、`POST repos/{owner}/{repo}/pulls/<n>/reviews` の gh 呼び出しは 1 回だけになる | 自動 | `tests/fude/sync_integration_spec.lua`「submit_as_review refuses a second create while the first is in flight」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC2 | AC1 の 2 回目の呼び出しは、コールバックにエラー `Review submission already in progress` を受け取る | 自動 | `tests/fude/sync_integration_spec.lua`「submit_as_review reports in-progress to the refused second call」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC3 | pending review がある状態で送信中に `submit_as_review` をもう一度呼んだとき、`gh.submit_review`（`.../reviews/<id>/events`）の呼び出しは 1 回だけになる | 自動 | `tests/fude/sync_integration_spec.lua`「submit_as_review refuses a second pending review submit while the first is in flight」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC4 | `submit_as_review` の送信中（gh の返事が届く前）に `:FudeReviewSubmit` を実行したとき、WARN レベルの通知 `fude.nvim: Review submission already in progress` が出る | 自動 | `tests/fude/commands_spec.lua`「FudeReviewSubmit warns at start while a submit is in flight」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC5 | AC4 の場面で、レビューの種類の選択（`ui.select_review_event`）は呼ばれない | 自動 | `tests/fude/commands_spec.lua`「FudeReviewSubmit does not open the event select while a submit is in flight」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC6 | `:FudeReviewSubmit` の種類の選択と本文の入力のあいだに別の `submit_as_review` の送信が始まり、その返事がまだ届いていないまま本文の入力を `<CR>` で閉じたとき、WARN レベルの通知 `fude.nvim: Review submission already in progress` が出る | 自動 | `tests/fude/commands_spec.lua`「FudeReviewSubmit warns at send time when another submit started meanwhile」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC7 | AC6 の場面で、`:FudeReviewSubmit` の側からの `comments.submit_as_review` の呼び出しは起きない | 自動 | `tests/fude/commands_spec.lua`「FudeReviewSubmit does not send when another submit started meanwhile」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC8 | pending review が無い状態で、1 回目の Approve の `submit_as_review` が gh の成功で終わった後にもう一度 Approve の `submit_as_review` を呼んだとき、`POST .../pulls/<n>/reviews` の gh 呼び出しは合わせて 2 回になる（既存の挙動） | 自動 | `tests/fude/sync_integration_spec.lua`「submit_as_review sends again after the first submit succeeded」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC9 | pending review が無い状態で、1 回目の Approve の `submit_as_review` が gh のエラーで終わった後にもう一度 Approve の `submit_as_review` を呼んだとき、`POST .../pulls/<n>/reviews` の gh 呼び出しは合わせて 2 回になる（既存の挙動） | 自動 | `tests/fude/sync_integration_spec.lua`「submit_as_review sends again after the first submit failed」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC10 | pending review が無い状態で、本文なしの COMMENT の `submit_as_review` が gh を呼ぶ前にエラー（`Review body is required for COMMENT`）で終わった後に Approve の `submit_as_review` を呼んだとき、`POST .../pulls/<n>/reviews` の gh 呼び出しは 1 回になる（既存の挙動） | 自動 | `tests/fude/sync_integration_spec.lua`「submit_as_review sends after an early validation error」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC11 | pending review が無い状態で Approve を送信中に `require("fude.init").stop()` を走らせ（中で `config.reset_state()` が呼ばれる）、`config.state` の `active`・`pr_number` を設定し直して `submit_as_review` を呼んだとき、`POST .../pulls/<n>/reviews` の gh 呼び出しは 1 回のままになる | 自動 | `tests/fude/sync_integration_spec.lua`「submit_as_review does not send across a review stop and start while in flight」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC12 | AC11 の場面で、2 回目の呼び出しはコールバックにエラー `Review submission already in progress` を受け取る | 自動 | `tests/fude/sync_integration_spec.lua`「submit_as_review reports in-progress across a review stop and start」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC13 | AC11 の後で古い送信の gh の返事（成功）が届いてから `submit_as_review` を呼んだとき、`POST .../pulls/<n>/reviews` の gh 呼び出しは合わせて 2 回になる | 自動 | `tests/fude/sync_integration_spec.lua`「submit_as_review sends again once the old request answers after a stop and start」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC14 | `:FudeReviewSubmit` からの送信が gh の成功で終わった後にもう一度 `:FudeReviewSubmit` を実行したとき、レビューの種類の選択（`ui.select_review_event`）が呼ばれる（既存の挙動） | 自動 | `tests/fude/commands_spec.lua`「FudeReviewSubmit opens the event select again after the submit finished」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC15 | 本文の入力フロート（`ui.open_comment_input`、`allow_draft = true`、本文を編集済み）で `q` を押し、閉じる確認の `vim.ui.select` のコールバックが「Discard & close」の選択で 2 回届いたとき、`open_comment_input` の callback は 1 回だけ呼ばれる | 自動 | `tests/fude/ui_spec.lua`「open_comment_input calls the callback once when the discard choice is delivered twice」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC16 | 実際の PR で Approve を送信し、その返事が届く前にもう一度 `:FudeReviewSubmit` を実行したとき、この手順で PR に増える自分の Approve は 1 件になる | 手動 | 自分のレビューがまだ無い、approve できる PR でレビューを start → `:nmap <F5> <CR>:FudeReviewSubmit<CR>` を定義 → `:FudeReviewSubmit` → Approve → 本文を空のまま normal モードで `<F5>`（送信と 2 回目の実行が続けて走る）→ 出た種類の選択があれば Approve を選び本文を空で `<CR>` → 1 分待って PR の Conversation を開く → 自分の Approve が 1 件だけ表示される | 未確認 |  |
| AC17 | `:FudeReviewSubmit` からの送信が gh のエラーで終わった後にもう一度 `:FudeReviewSubmit` を実行したとき、レビューの種類の選択（`ui.select_review_event`）が呼ばれる（既存の挙動） | 自動 | `tests/fude/commands_spec.lua`「FudeReviewSubmit opens the event select again after the submit failed」 | 満たした | 同左（通過）。mutate-1-2.json で killed |
| AC18 | AC6 の場面で、本文を入力して `<CR>` で閉じたとき（下書きが有効で下書きのキーがある）、入力した本文が review の下書きとして保存され（`drafts.get(drafts.current_key("review"))` が入力した本文と等しい）、WARN `fude.nvim: Review submission already in progress (body saved as draft)` が出る | 自動 | `tests/fude/commands_spec.lua`「FudeReviewSubmit refused submit saves the typed body as a review draft」 | 満たした | 同左（通過）。mutate-1-2.json で killed |

## スコープ外
- 1 回目の送信が終わった後の再送信を止めること・確認すること（GitHub は同じ人の Approve を何度でも受け付け、新しいコミットを再び Approve する使い方もある。確認の問い合わせも足さない）。
- gh がエラーを返したのに GitHub 側では投稿できていた場合（タイムアウトなど）の再送信の重複の判定（投稿前にレビューの一覧を取ることはしない）。
- `:FudeReviewSubmit` 以外の投稿（単独コメント、返信、PR コメント）の二重送信。
- gh のプロセスが返事をしないまま終わらない場合に、送信中の印を外すこと（タイムアウトや強制送信は足さない。止まった gh のプロセスを終わらせるか Neovim を再起動すれば印は外れる）。（承認後に追加、D-008）

## 制約
- 送信中の印は `config.state` に置かない（`reset_state()` で消え、stop → start で守りが外れるため。AC11〜AC13）。送信中の印は gh の返事（成功・失敗）が届いたら必ず外す。
- `:FudeReviewSubmit` の既存の流れ（下書きの保存・破棄・復元、`drafts.remove_if_unchanged` による送信成功後の下書きの削除）は変えない。
- 送信が終わった後の 2 回目の送信（成功後・失敗後・gh を呼ぶ前の失敗後）は今までどおり送る（AC8〜AC10、AC14、AC17）。
- `ui.open_comment_input` の既存の動作（submit / draft / discard / cancel の action、`pick_submit_kind`）は変えず、1 回のフロートで callback が 2 回以上呼ばれないようにするだけ。
- CLAUDE.md の Quality Rules（`make all`、テスト、`README.md`・`doc/fude.txt`・CLAUDE.md の Architecture の更新）。

## 確認方法
- 固定のテスト: `make all`
- 受け入れ基準の「確かめる方法」のほかに、この開発で足すテスト・手で確かめること: なし

## 未決事項
なし

## 変更履歴
承認後に変わった点。日付・何を・なぜ（判断の記録の番号）。

| 日付 | 変更 | 理由 |
|---|---|---|
| 2026-12-05 | AC18 を追加（送る直前に断ったとき、入力した本文を review の下書きに保存する） | D-007（レビュー 1 周目の SHOULD R1-1） |
| 2026-12-05 | スコープ外に「gh が返事をしない場合の印の解除」を追加 | D-008（レビュー 1 周目の SHOULD R1-2） |
