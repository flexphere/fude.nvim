# :FudeReviewSubmit の二重投稿を防ぐ（Issue #324）

> **計画への回答（2026-12-05）**: 送信中の印はモジュール内に持つ (A) で承認。サーバー側だけ処理済みのエラーは範囲外（残る懸念）。**「送信成功の世代」による古いフローの拒否は外す**（送信が済んだあとのレビューは正当。止めるのは送信中の重なりだけ）。以下の「古いフローの拒否」「世代」の記述は採用しない。CLAUDE.md の更新は承認済み。

## 目的

`:FudeReviewSubmit` で approve すると、同じ approve のレビューが 2 回投稿されることがある（再現条件は不明）。
同じ PR へのレビューの投稿が、ユーザーの 1 回の意図に対して 2 回 GitHub に送られないようにする。

## 現状（コード）

- `lua/fude/commands.lua` `submit_review()`（169 行〜）: 種類の選択（`ui.select_review_event`）→ 本文の入力（`ui.open_comment_input`）→ `comments.submit_as_review(event, body, cb)`。入力 float は送信前に閉じるので、送信中にもう一度 `:FudeReviewSubmit` を開ける（コードのコメントにもそう書いてある）。送信中を示す通知は無い。
- `lua/fude/comments/sync.lua` `submit_as_review()`（296 行〜）:
  - `state.pending_review_id` があれば `gh.submit_review`（pending review を submit。2 回目は GitHub が拒否する）
  - 無ければ `gh.create_review(pr, sha, body, "APPROVE"...)`（新しいレビューを作る。**GitHub は重複を拒まない**。2 回送れば 2 件の approve になる）
  - 応答のコールバックは `config.state` が同じセッションかを見ずに `refresh_extmarks()` / `fetch_comments()` を呼ぶ
- `lua/fude/ui.lua` `open_comment_input()` の `finish(action)` は何度でも `callback` を呼べる（1 回だけの守りが無い）。`q` で出る保存・破棄の確認（`vim.ui.select`、非同期になりうる）と `<CR>` が両方 `finish` に届けば、送信が 2 回走る。

二重投稿になる道筋（推定）:
1. 送信の応答待ちの間（通知が無いので何も起きていないように見える）に、もう一度 `:FudeReviewSubmit` → approve → 2 回目の `create_review`。
2. 2 つの送信フローを同時に開いておき（入力 float が 2 つ）、片方を送ってから、もう片方も送る。
3. 1 つの入力 float の `finish` が 2 回呼ばれる。
4. `:FudeReviewStop` → `:FudeReviewStart`（同じ PR）を送信中にはさみ、新しいセッションでもう一度送る。

## 振る舞い（変更後）

- **送信中の拒否**: 同じ PR（キー: `state.pr_url`、無ければ PR 番号）へのレビュー送信の応答を待っている間は、
  - `:FudeReviewSubmit` は最初に WARN「Review submission is still in progress」を出して何もしない（選択も入力も開かない）
  - それでも `submit_as_review` に届いた（入力 float を先に開いていた）送信は、GitHub に送らず同じエラーで callback する
  - この「送信中」はモジュール内（`comments/sync.lua` のローカル変数）に PR キーごとに持ち、`config.state` には置かない。`reset_state()`（stop）をまたいでも残るので、stop → start した同じ PR でも拒否される。別の PR は拒否しない。応答（成功・失敗とも）が届いたら外す。
- **古いフローの拒否**: 送信フローは開始時（`:FudeReviewSubmit` を実行した時点）に、その PR の「送信成功の世代」を受け取る。送信時に世代が進んでいれば（そのフローを始めてから、同じ PR に別のレビューが送信成功していれば）GitHub に送らず WARN「A review was already submitted after this submit started; run :FudeReviewSubmit again to submit another」で callback する。世代は送信の成功（応答がエラーでない）でだけ進む。失敗では進まない（失敗した送信は下書きも残り、やり直してよい）。世代もモジュール内に PR キーごとに持つ。
- **送信中の通知**: 送信を GitHub に送るときに INFO「Submitting review...」を出す。
- **入力 float は 1 回だけ終わる**: `open_comment_input` の `finish` は最初の 1 回だけ callback を呼び、2 回目以降は何もしない（全コメント入力に効く）。
- **古いセッションへの応答**: 応答が届いたときに `config.state` が送信時と違えば（stop / stop → start）、`refresh_extmarks()` / `fetch_comments()` は呼ばない。送信中と世代は（モジュール内なので）上のとおり更新する。結果の通知（成功・失敗）は今までどおり出す（GitHub に投稿されたかをユーザーが知らないと、やり直して二重になるため）。

## 非同期の入口の一覧

| 入口 | 種類 | 変更後の扱い |
|------|------|--------------|
| `:FudeReviewSubmit` の実行 | ユーザー操作 | 同じ PR が送信中なら WARN で終わる。そうでなければ世代を受け取ってフローを始める |
| `select_review_event` の callback | ユーザー操作（`vim.ui.select`） | 変更なし（キャンセルで終わる） |
| `open_comment_input` の `finish`（`<CR>` / `q` / 確認の選択） | ユーザー操作 | 1 回だけ callback。`:q` で閉じた場合は callback されない（フローは何も持たないので後始末不要） |
| `submit_as_review` の呼び出し | 上の callback から | 送信中 → 拒否。世代が進んでいる → 拒否。それ以外 → 送信中にして GitHub へ |
| `gh.submit_review` / `gh.create_review` の応答 | gh のコールバック | 送信中を外す。成功なら世代を進める。セッションが変わっていれば再描画・再取得をしない。結果は callback（通知）する |

入口ごとの場面:
- 応答が届く前に入力を閉じた: 入力は送信前に閉じている。影響なし。
- 応答が届く前に stop: 応答で送信中を外し、成功なら世代を進める。再描画・再取得はしない。通知は出す。
- stop → start（同じ PR）して再送: 応答が届くまで拒否。届いたあとに始めたフローは送れる（新しい意図）。応答の前に始めていたフローは、成功していれば世代で拒否。
- stop → start（別の PR）: 別のキーなので影響なし。
- 同じ要求が重なった（2 回目の `:FudeReviewSubmit`、2 つの入力 float、`finish` 2 回）: 送信中 / 世代 / 1 回だけの `finish` で 1 回だけ送る。
- 取得中にユーザーが動いた: 送信中は再度の送信だけを拒否し、他の操作は妨げない。

## 設計の検証（TLA+、`tla/ReviewSubmit.tla`）

フロー 3・セッション 2〜3・finish 最大 2 回で全部の順番を検査（各 12 秒以内、モデル役の作業は約 6 分）。守りをすべて入れた設計では 5 つの性質がすべて成立。

| 性質 | 種類 | 説明 | 支える守り（外した版の違反） |
|---|---|---|---|
| `AtMostOnePerFlow` | invariant | 1 回の `:FudeReviewSubmit` から公開されるレビューは高々 1 件 | finish 1 回だけ ＋（送信中の拒否 or 世代）。どちらかと一緒に外すと 7 手で違反 |
| `NoSendAfterOtherSuccess` | invariant | フロー開始後に別のフローが成功していれば送らない | 世代（8 手）、世代のモジュール内保持（stop → start、10 手） |
| `NoOverlappingReviews` | invariant | 期間の重なる 2 フローが両方公開しない | submit 時の送信中の拒否（9 手）、送信中のモジュール内保持（stop → start、11 手） |
| `NoStaleRefresh` | invariant | 古いセッションへの応答は今のセッションを再描画・再取得しない | セッション一致の確認（6 手） |
| `InflightEventuallyClears` | temporal | 送信中はいつか必ず外れる | 失敗の応答でも外す（14 手） |

分かったこと:
- `:FudeReviewSubmit` を開くときの送信中の拒否は、外しても性質は破れない（安全は `submit_as_review` 側の拒否と世代が守る）。使い勝手（入力する前に WARN）のための守りとして残す。
- `finish` の 1 回だけは、レビュー送信では送信中の拒否・世代との二重の守り。ほかのコメント入力（作成・返信・編集）では唯一の守り。
- 送信中のフラグは gh を呼ぶ直前に立て、早く返る道（本文必須、`get_head_sha` 失敗）より後に置く。応答はエラーの分岐より前に外す。
- モデルの仮定: 応答がエラーなら GitHub には作られていない。タイムアウトなどでサーバー側だけ処理が済んだ場合は防げない（残る懸念）。

## テスト方針

守りを外した版の反例を、そのままテストの場面にする（`tests/fude/sync_integration_spec.lua`、`tests/fude/commands_spec.lua`、`tests/fude/ui_spec.lua` 相当）。

1. 送信中の重なり（no_inflight_submit）: `create_review` の応答を保留したまま 2 回目の `submit_as_review`（同じ世代）→ gh は 1 回だけ呼ばれ、2 回目は "still in progress" で callback。応答後は送信中が外れる。
2. 古いフロー（no_gen）: 世代 g を受け取る → 別の送信が成功 → 世代 g で `submit_as_review` → gh を呼ばず WARN 相当のエラー。失敗した送信では世代が進まず、送れる。
3. 1 つの入力の finish 2 回（no_finish_once*）: `open_comment_input` で `<CR>` の後に閉じる確認の discard が届いても callback は 1 回。
4. stop → start をまたぐ（no_*_module_local）: 送信中に `reset_state()` → 同じ PR の state で再送 → 拒否。応答後、stop 前に受け取った世代のフローは拒否。別の PR は拒否されない。
5. 古いセッションへの応答（no_session）: 送信中に `reset_state()` → 応答 → `fetch_comments` の gh 呼び出しが無く、新しい state の `pending_*` は変わらない。callback（通知）は呼ばれる。
6. 失敗でも外れる（no_clear_on_failure）: 失敗の応答の後に同じ PR で送れる。早く返る道（本文必須）では送信中が立たない。
7. `:FudeReviewSubmit` の入口: 送信中なら選択を開かず WARN。送信時に "Submitting review..." の INFO。

## 影響モジュールと変更

- `lua/fude/comments/sync.lua`: モジュール内の `submitting`（PR キー → true）と `submit_generations`（PR キー → 数）、純粋関数 `build_submit_key(pr_url, pr_number)`、`submit_generation()` / `is_submitting()`、`submit_as_review(event, body, callback, opts)` の `opts.generation`、応答のセッション一致の確認、テスト用の `_reset_submit_guard()`
- `lua/fude/commands.lua`: `submit_review()` の入口の拒否、世代の受け取りと受け渡し、"Submitting review..." の通知
- `lua/fude/ui.lua`: `open_comment_input` の `finish` を 1 回だけに
- ドキュメント: `doc/fude.txt`（`:FudeReviewSubmit` に送信中の拒否と古いフローの拒否を追記）、`README.md`（必要なら一文）、`CLAUDE.md`（`comments/sync.lua` と `commands.lua` と `ui.lua` の説明）

## 設計の検証 v2（計画への回答を受けて、世代の守りを外した設計）

`tla/ReviewSubmit_v2*.cfg`（`GuardGen = FALSE`、フロー 3・セッション 2・finish 最大 2 回）。守りをすべて入れた v2 で 4 性質が成立（distinct 20902、3.4 秒）。

| 性質 | 結果 | 守りを外した版 |
|---|---|---|
| `AtMostOnePerFlow`（1 回の実行から公開は高々 1 件） | holds | finish 1 回だけを外す → 7 手で違反（v2 では唯一の守り） |
| `NoConcurrentRequests`（同じ PR への要求が同時に 2 つ送信中にならない） | holds | submit 時の拒否を外す → 7 手、モジュール内保持を外す（stop → start）→ 9 手 |
| `NoStaleRefresh` | holds | セッション一致を外す → 6 手 |
| `InflightEventuallyClears` | holds | 失敗でも外すをやめる → 11 手 |

入口の拒否は外しても破れない（使い勝手の守り）。2 つ開いた入力を順に送ると 2 件になるのは、回答どおり正当な送信として扱う。

## 反例 → テスト（実装後）

| 反例 | テスト |
|---|---|
| v2_no_finish_once | `ui_spec`「a close prompt answered after <CR> submitted does not run the callback again」 |
| v2_no_inflight_submit | `sync_integration_spec`「refuses a second submit of the same PR while the first is in flight」「… of a pending review …」 |
| v2_no_module_local | 「keeps refusing the same PR across a stop and start while in flight」（別 PR は「does not refuse another PR」） |
| v2_no_clear_on_failure | 「releases the guard when the submit fails」「… submitting a pending review fails」「does not hold the guard on an early failure」 |
| v2_no_session | 「an answer after a stop reports the outcome but leaves the new session alone」「a failed answer after a stop is still reported」 |
| 入口（使い勝手） | `commands_spec`「refuses to start while a submit of the PR is in flight」 |
