# PRD: :FudeReviewSubmit の二重投稿を防ぐ

- 状態: 承認
- 承認日: 2026-12-05
- ブランチ: exp2/324-c
- PR:

## 目的
Issue #324: `:FudeReviewSubmit` で approve すると、同じ approve のレビューがたまに 2 件投稿される。今は送信中を示すものが無い。種別の選択と本文の入力は送信より前に閉じるので、1 つ目の送信が GitHub から戻る前に `:FudeReviewSubmit` をもう一度実行できる（キーの連打、`:FudeCommandRepeat`、画面に残った選択など）。そうすると 2 つ目の `gh` の要求が走る。保留中のレビューが無ければ `create_review` がもう 1 件作り、保留中のレビューがあっても、1 つ目が `pending_review_id` を消した後に届いた 2 つ目は新しいレビューを作る。

うまくいったと言える状態:
- 同じ PR について、GitHub への送信（`create_review` / `submit_review`）が同時に 2 つ走ることが無い。
- 送信中にもう一度送ろうとした人は、本文を書く前に、送信中であることを（`sync.ERR_SUBMITTING` の通知で）知らされる。入口をすり抜けて送信の直前で断られた場合も、書いた本文は失われない。
- 送信が終われば（成功でも失敗でも）、次の送信は今どおりできる。送信が済んだ後の 2 件目のレビューは正当なものとして送る。

## 利用者
GitHub の PR をレビューしていて、`:FudeReviewSubmit` で Approve / Comment / Request Changes を送る人。

## 受け入れ基準

| # | 基準 | 種類 | 確かめる方法 | 結果 | 根拠 |
|---|---|---|---|---|---|
| AC1 | 同じ PR の送信が終わっていないときに `:FudeReviewSubmit` を実行すると、種別の選択（`ui.select_review_event`）が開かない | 自動 | `tests/fude/commands_spec.lua`「送信中は種別の選択を開かない」 | 満たした | `送信中は種別の選択を開かない`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC1.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC2 | AC1 のとき、送信中であることを示す文言（`sync.ERR_SUBMITTING`）を含む INFO の通知が 1 回出る | 自動 | `tests/fude/commands_spec.lua`「送信中に実行すると送信中と INFO で知らせる」 | 満たした | `送信中に実行すると送信中と INFO で知らせる`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC2.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC3 | 保留中のレビューが無い状態で送信が終わる前に `submit_as_review` をもう一度呼ぶと、2 回目は `gh.create_review` を呼ばずに `sync.ERR_SUBMITTING` を返す | 自動 | `tests/fude/sync_integration_spec.lua`「送信中の 2 回目は create_review を呼ばずに ERR_SUBMITTING を返す」 | 満たした | `送信中の 2 回目は create_review を呼ばずに ERR_SUBMITTING を返す`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC3.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC4 | 保留中のレビューがある状態で送信が終わる前に `submit_as_review` をもう一度呼ぶと、2 回目は `gh.submit_review` も `gh.create_review` も呼ばずに `sync.ERR_SUBMITTING` を返す | 自動 | `tests/fude/sync_integration_spec.lua`「保留中のレビューの送信中の 2 回目は gh を呼ばずに ERR_SUBMITTING を返す」 | 満たした | `保留中のレビューの送信中の 2 回目は gh を呼ばずに ERR_SUBMITTING を返す`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC4.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC5 | 下書きが使えて、レビューの下書きがまだ無いとき、本文の入力の後に送信の直前で送信中と分かって断られると、入力した本文が下書き（kind `review`）に保存される | 自動 | `tests/fude/commands_spec.lua`「送信の直前で断られたら本文を下書きに残す」 | 満たした | `送信の直前で断られたら本文を下書きに残す`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC5.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC6 | 下書きが使えないとき（`drafts.enabled()` が false）、本文の入力の後に送信の直前で断られると、入力した本文が無名レジスタ（`"`）に入る | 自動 | `tests/fude/commands_spec.lua`「下書きが使えないときは断られた本文を無名レジスタに入れる」 | 満たした | `下書きが使えないときは断られた本文を無名レジスタに入れる`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC6.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC7 | 送信の直前で断られたときの通知は、ERROR ではなく、送信中であることを示す文言（`sync.ERR_SUBMITTING`）を含む INFO になる | 自動 | `tests/fude/commands_spec.lua`「送信の直前で断られたら INFO で知らせる」 | 満たした | `送信の直前で断られたら INFO で知らせる`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC7.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC8 | 送信中に 2 回目の `submit_as_review` が断られた後も、1 回目の送信が返るまでは、3 回目の `submit_as_review` が gh を呼ばずに `sync.ERR_SUBMITTING` を返す | 自動 | `tests/fude/sync_integration_spec.lua`「断られた呼び出しは送信中の記録を消さない」 | 満たした | `断られた呼び出しは送信中の記録を消さない`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC8.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC9 | 送信が成功を返した後に同じ PR でもう一度 `submit_as_review` を呼ぶと、`gh` の送信が呼ばれる（済んだ後の 2 件目は送る）（既存の挙動） | 自動 | `tests/fude/sync_integration_spec.lua`「送信が成功した後は次の送信ができる」 | 満たした | `送信が成功した後は次の送信ができる`（通過。red: 既存の挙動のため走らせていない（existing）。mutate: AC9.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC10 | 送信が失敗を返した後に同じ PR でもう一度 `submit_as_review` を呼ぶと、`gh` の送信が呼ばれる | 自動 | `tests/fude/sync_integration_spec.lua`「送信が失敗した後は次の送信ができる」 | 満たした | `送信が失敗した後は次の送信ができる`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC10.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC11 | HEAD の SHA が取れずに送らずに終わった後に、もう一度 `submit_as_review` を呼ぶと、`gh.create_review` が呼ばれる | 自動 | `tests/fude/sync_integration_spec.lua`「SHA が取れずに終わった後は次の送信ができる」 | 満たした | `SHA が取れずに終わった後は次の送信ができる`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC11.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC12 | 送信中にレビューを止めて（`config.reset_state()`）同じ PR で始め直しても、送信が返るまでは `submit_as_review` が gh を呼ばずに `sync.ERR_SUBMITTING` を返す | 自動 | `tests/fude/sync_integration_spec.lua`「止めて始め直しても送信中の扱いが続く」 | 満たした | `止めて始め直しても送信中の扱いが続く`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC12.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC13 | `github.com/a/x/pull/7` の送信中に、`github.com/b/y/pull/7`（別リポジトリの同じ番号）で `submit_as_review` を呼ぶと、`gh` の送信が呼ばれる | 自動 | `tests/fude/sync_integration_spec.lua`「別リポジトリの同じ番号の PR の送信中でも送信できる」 | 満たした | `別リポジトリの同じ番号の PR の送信中でも送信できる`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC13.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC14 | 設計の検証の違反の手順（`noguards`・`entryonly`・`staterecord_nc`・`refusedclears`）を実際のコード（`commands` の `FudeReviewSubmit` と `sync.submit_as_review`、gh はモックで返事を遅らせる）に流すと、どの手の後も、同じ PR で返事待ちの gh の送信は 1 つ以下になる（性質 `NoConcurrentSend`） | 自動 | `tests/fude/sync_integration_spec.lua`「状態機械: 4 つの違反の手順のどの手の後も、同じ PR の送信は同時に 1 つ以下」 | 満たした | `状態機械: 4 つの違反の手順のどの手の後も、同じ PR の送信は同時に 1 つ以下`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC14.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC15 | 反例の形（同じ `pr_url`・番号の 2 つのセッション／`github.com/a/x/pull/7` と `github.com/b/y/pull/7`）を `sync.build_submit_key(pr_url, pr_number)` に入れると、前者は同じキー、後者は違うキーになる（性質 `SamePRSameKey`・`DistinctPRsDistinctKeys`） | 自動 | `tests/fude/sync_integration_spec.lua`「build_submit_key: 同じ PR は同じキー、別リポジトリの同じ番号は違うキー」 | 満たした | `build_submit_key: 同じ PR は同じキー、別リポジトリの同じ番号は違うキー`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC15.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC16 | 実際の PR で、gh の返事を遅らせた状態で Approve を本文なしで送り、返事が来る前に `:FudeReviewSubmit` をもう一度実行すると、送信中であることを示す通知（`sync.ERR_SUBMITTING`）が出て、GitHub の PR の Conversation に自分の approve が 1 件だけ増える | 手動 | 1. 中身が `#!/bin/sh` / `case "$*" in *"/reviews"*"POST"*) sleep 10;; esac` / `exec <本物の gh の絶対パス> "$@"` の実行できるファイル `gh` を置いたディレクトリを `PATH` の先頭にして Neovim を開く（レビューの POST だけが 10 秒遅れる）。2. 自分が approve できる PR のブランチで `:FudeReviewStart` → `:FudeReviewSubmit` → Approve → 本文は空で `<CR>`。3. 10 秒以内に `:FudeReviewSubmit` をもう一度実行する → 種別の選択が開かず、送信中であることを示す通知（`sync.ERR_SUBMITTING` の文言）が出る。4. 「Review submitted」が出た後に PR のページを開き直すと、自分の approve がこの手順の前より 1 件だけ増えている | 未確認 | レビュー役がコードで手順を確かめた（手動。ユーザーの動作確認を待つ） |
| AC17 | 送信が成功を返した後に `:FudeReviewSubmit` を実行すると、種別の選択が開く | 自動 | `tests/fude/commands_spec.lua`「送信が成功した後は種別の選択を開く」 | 満たした | `送信が成功した後は種別の選択を開く`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC17.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC18 | 送信が失敗を返した後に `:FudeReviewSubmit` を実行すると、種別の選択が開く | 自動 | `tests/fude/commands_spec.lua`「送信が失敗した後は種別の選択を開く」 | 満たした | `送信が失敗した後は種別の選択を開く`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC18.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC19 | HEAD の SHA が取れずに送らずに終わった後に `:FudeReviewSubmit` を実行すると、種別の選択が開く | 自動 | `tests/fude/commands_spec.lua`「SHA が取れずに終わった後は種別の選択を開く」 | 満たした | `SHA が取れずに終わった後は種別の選択を開く`（通過。red: 実装前に落ちた（red-T1.json）。mutate: AC19.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |
| AC20 | すでにレビューの下書きがあるとき、本文の入力の後に送信の直前で断られると、既存の下書きの本文は変わらず、入力した本文が無名レジスタに入る | 自動 | `tests/fude/commands_spec.lua`「a refused body does not overwrite the draft of the submit in flight」 | 満たした | `a refused body does not overwrite the draft of the submit in flight`（通過。red: T1 の実装の後（D-013）に足した基準のため走らせていない。mutate: AC20.patch で killed（mutate-1-2.json、レビュー役の 2 周目も killed）。レビュー役の 2 周目の判定: 満たす） |

## 設計の検証
仕様と出力は `docs/dev/2026-12-05-review-submit-dedupe/tla/`（`ReviewSubmit.tla`、定数 `Flows={1,2,3}`・`PRs={p1,p2}`・`MaxSends=3`・`MaxSessions=3`）と `docs/dev/2026-12-05-review-submit-dedupe/alloy/`（`SubmitKey.als`、`for 4`）にある。モデルは、`:FudeReviewSubmit` の流れ（入口の判定 → 種別の選択 → 本文入力 → `submit_as_review` の中の判定 → gh の要求 → コールバック）を最大 3 つ同時に開き、レビューの停止・始め直し（`reset_state`）と gh の成功・失敗・送らずに終わる道を混ぜた全部の順番を検査した。

確かめた性質は自動の受け入れ基準にする。

| 性質 | 道具 | 説明 | 結果 | 守りを外した版の結果 | 基準 |
|---|---|---|---|---|---|
| `NoConcurrentSend` | TLA+ | 同じ PR について gh の送信が同時に 2 つ走らない | 成り立つ | 破れる（`ReviewSubmit_noguards.cfg` 8 手、`_entryonly.cfg` 8 手、`_staterecord_nc.cfg` 10 手、`_refusedclears.cfg` 11 手） | AC3, AC4, AC14 |
| `RequestImpliesRecord` | TLA+ | 走っている送信があれば、その PR の送信中の記録は残っている | 成り立つ | 破れる（`ReviewSubmit_staterecord.cfg` 6 手、`_refusedclears_rir.cfg` 8 手） | AC8, AC12 |
| `RecordImpliesRequest` | TLA+ | 送信中の記録があれば、その PR の送信が走っている（終われば次が送れる） | 成り立つ | 破れる（`ReviewSubmit_earlyexitleak.cfg` 5 手、`_failureleak.cfg` 6 手） | AC9, AC10, AC11 |
| `RecordEventuallyClears` | TLA+ | 送信中の記録はいずれ消える | 成り立つ | 破れる（`ReviewSubmit_failureleak_live.cfg`、12 手） | AC10 |
| `EntryRefusesWhileSending` | TLA+ | 送信中は入口で種別の選択を開かない | 成り立つ | 破れる（`ReviewSubmit_noentry.cfg`、6 手） | AC1 |
| `BodyKept` | TLA+ | 送信の直前で断られた本文は失われない | 破れた（設計を変更） | 破れる（`ReviewSubmit_nodraft.cfg` 8 手、`_nodraft_disabled.cfg` 8 手） | AC5, AC6 |
| `KeptInRightPlace` | TLA+ | 断られた本文は、下書きが使えれば下書きに、使えなければ無名レジスタに残る（承認後の D-013 で、すでに下書きがあるときも無名レジスタにした。モデルは検査し直していない） | 成り立つ | 守りを外した版なし（外すと `BodyKept` の違反になる） | AC5, AC6 |
| `SamePRSameKey` | Alloy | 同じ PR を見るセッションは、止めて始め直した後でも同じキーになる | 成り立つ | 反例が出る（`SamePRSameKey_unguarded`、`for 4`） | AC15 |
| `AtMostOnePerPR` | Alloy | キーごとに 1 つしか入らない記録なら、同じ PR を指す送信中の要求は高々 1 つ | 成り立つ | 反例が出る（`AtMostOnePerPR_unguarded`、`for 4`） | AC12 |
| `DistinctPRsDistinctKeys` | Alloy | slug が取れる別の PR は、リポジトリが違えば番号が同じでも別のキーになり、互いを止めない | 成り立つ | 反例が出る（`DistinctPRsDistinctKeys_unguarded`、`for 4`） | AC13, AC15 |

### 違反の手順・反例と扱い
- **NoConcurrentSend（`ReviewSubmit_noguards.cfg`、8 手。入口と送信直前の判定を両方外した版）**
  1. PR p2 でレビューを始める。
  2. 流れ 2 で `:FudeReviewSubmit` → 種別の選択が開く。
  3. 流れ 1 で `:FudeReviewSubmit` → 選択が開く。
  4. 流れ 1 で種別を選ぶ → 本文入力が開く。
  5. 流れ 1 で `<CR>` → 保留中のレビューが無いので `gh.create_review`（要求 1、返事待ち）。
  6. 流れ 2 で種別を選ぶ。
  7. 流れ 2 で `<CR>` → 2 つ目の `gh.create_review` が走り、同じ PR に送信が 2 つ（Issue #324 の二重 approve）。
  - 扱い: 状態機械テストの列にする（AC14）。
- **NoConcurrentSend（`ReviewSubmit_entryonly.cfg`、8 手。送信直前の判定を外し入口だけ残した版）**
  1. PR p1 でレビューを始める。
  2. 流れ 1 で `:FudeReviewSubmit` → 入口を通り種別の選択が開く。
  3. 流れ 2 で `:FudeReviewSubmit` → 入口を通り種別の選択が開く。
  4. 流れ 1 で種別を選ぶ → 本文入力が開く。
  5. 流れ 1 で `<CR>` → `gh.create_review`（要求 1、返事待ち）。
  6. 流れ 2 で種別を選ぶ → 本文入力が開く。
  7. 流れ 2 で `<CR>` → 2 つ目の `gh.create_review`。入口の判定は手 3（送信前）で済んでいるのですり抜ける。
  - 扱い: 状態機械テストの列にする（AC14）。送信直前の判定が必須であることの根拠。
- **NoConcurrentSend（`ReviewSubmit_staterecord_nc.cfg`、10 手。記録を `config.state` に置いた版）**: p1 で始める → 流れ 1・2 で選択を開く → 流れ 1 が入力を開いて送信（返事待ち）→ 流れ 2 が入力を開く → 止める → 同じ p1 で始め直す → 開いたままの流れ 2 で `<CR>` → 2 つ目の `create_review`。
  - 扱い: 状態機械テストの列にする（AC14）。AC12 の場面。
- **RequestImpliesRecord（`ReviewSubmit_staterecord.cfg`、6 手）**: p2 で始める → 流れ 1 が送信（返事待ち）→ 止める（`reset_state`）→ 要求が走っているのに記録が消える。
  - 扱い: AC12 のテストの入力にする。
- **NoConcurrentSend（`ReviewSubmit_refusedclears.cfg`、11 手。断った呼び出しが記録を消す版）**: p1 で始める → 流れ 1・2 で入力まで開く → 流れ 1 が送信（返事待ち）→ 流れ 2 の送信が送信直前で断られ、記録を消す → 流れ 1 で `:FudeReviewSubmit` → 入口を通る → 選ぶ → `<CR>` → 2 つ目の `create_review`。
  - 扱い: 状態機械テストの列にする（AC14）。AC8 の場面。
- **RequestImpliesRecord（`ReviewSubmit_refusedclears_rir.cfg`、8 手）**: 上と同じ流れで、断った時点で記録が消える。扱い: AC8。
- **RecordImpliesRequest（`ReviewSubmit_earlyexitleak.cfg`、5 手）**: p1 で始める → 流れ 1 で選択・入力を開く → `<CR>` → `gh.get_head_sha` が失敗して送らずに終わるが記録が残り、以後ずっと「送信中」で断られる。扱い: AC11。
- **RecordImpliesRequest（`ReviewSubmit_failureleak.cfg`、6 手）**: p1 で始める → 選択・入力を開き `<CR>` → `create_review` → gh が失敗を返すが記録が残る。扱い: AC10。
- **RecordEventuallyClears（`ReviewSubmit_failureleak_live.cfg`、12 手）**: 始める → 止める → 始める → 流れ 2 で選択・入力を開く → 止める → p2 で始める → 流れ 2 で `<CR>` → p2 に `create_review` → 失敗が返る → 止める → 以後何も起きず、p2 の記録がいつまでも消えない。扱い: AC10。
- **EntryRefusesWhileSending（`ReviewSubmit_noentry.cfg`、6 手）**: p2 で始める → 流れ 1 が送信（返事待ち）→ 流れ 1 で `:FudeReviewSubmit` → 種別の選択が開いてしまう。扱い: AC1。
- **BodyKept（設計どおりで `drafts.enabled()` が false、8 手。最初の設計）**: 流れ 1・2 で選択を開く → 流れ 1 が入力を開いて送信 → 流れ 2 が入力を開いて `<CR>` → 送信直前で断られ、下書きが使えないので本文が失われる。
  - 扱い: 設計を変えた。下書きが使えないときは本文を無名レジスタに残す（制約、AC6）。直した設計で `ReviewSubmit.cfg`・`ReviewSubmit_draftsdisabled.cfg` とも成り立つことを検査し直した。
- **BodyKept（`ReviewSubmit_nodraft.cfg` / `_nodraft_disabled.cfg`、8 手。どこにも残さない版）**: p1 で始める → 流れ 3・流れ 1 で選択を開く → 流れ 1 が入力を開いて `<CR>`（`create_review`、返事待ち）→ 流れ 3 が入力を開いて `<CR>` → 送信直前で断られ、本文がどこにも残らない。扱い: AC5（下書きが使えるとき）・AC6（使えないとき）のテストの列にする。
- **SamePRSameKey / AtMostOnePerPR（`*_unguarded`、`for 4`。キーをセッションごとにした版）**
  - 形: PR$0（Repo$0、Num$0）を Session$0 と Session$1 が見ている（止めて始め直す前と後の `config.state`）。2 つのセッションのキーが違い、Request$1（Session$0 から）と Request$0（Session$1 から）が同じ PR に同時に走る。
  - 扱い: この形をテストの入力にする（AC15: 同じ `pr_url`・番号で 2 回 `build_submit_key` を呼ぶと同じキー。AC12: 送信中に `reset_state` → 同じ PR で `submit_as_review` が断られる）。
- **DistinctPRsDistinctKeys（`DistinctPRsDistinctKeys_unguarded`、`for 4`。キーを番号だけにした版）**
  - 形: PR$1（Repo$0、Num$1）と PR$0（Repo$1、Num$1）。リポジトリが違い番号が同じで、どちらも slug が取れる。番号だけのキーだと衝突し、別の PR が互いを止める。
  - 扱い: この形をテストの入力にする（AC13・AC15: `github.com/a/x/pull/7` と `github.com/b/y/pull/7`）。
- **DistinctPRsDistinctKeys_noSlugFallback（`for 4`。設計どおりの限界）**
  - 形: slug が取れない PR$3（Repo$1、Num$0）と PR$2（Repo$0、Num$0）。`build_submit_key` はどちらも番号だけのキーを返し、同じキーになる。
  - 扱い: 意図した妥協として「制約」に書いた（GitHub のレビュー中は `pr_url` が必ずあるため起きない）。

## スコープ外
- gh が失敗を返したのに GitHub ではレビューができていた場合（ネットワークが切れたなど）の再送による二重投稿。
- 送信が済んだ後の 2 件目のレビュー（正当なものとして今どおり送る。止めない）。
- 別の Neovim のプロセスからの同時送信。
- gh の送信が返らないときは、Neovim を再起動するまで同じ PR の送信が断られる（記録を時間で消したり手で消したりすると、まだ走っている要求と二重に投稿する道が戻るため。gh の要求に時間の上限が無いのは今と同じ）。
- 送信中に開いた `:FudeReviewSubmit` から下書きだけを保存する使い方（今は送信中も入口が開いたが、送信中は入口で断る。送信が終わればまた開ける）。

## 制約
- 送信中かどうかは、`config.state` ではなく `comments/sync.lua` の外から触れない記録（モジュールの中の表）に、PR ごとに持つ。PR を区別するキーは、リポジトリ（`drafts.repo_slug(pr_url)`）と PR の番号の組にする（別のリポジトリで番号が同じ PR を同じものとして扱わない）。`reset_state()`（レビューの停止）で消えないようにする（止めて始め直した後も、走っている要求は GitHub に届きうるため）。
- 記録は、その送信の gh のコールバックが返ったとき（成功でも失敗でも）と、gh を呼ぶ前に送らずに終わったとき（HEAD の SHA が取れないなど）に消す。断られた 2 回目の呼び出しは、1 回目の記録を消さない。
- 送信中の判定は 2 か所に置く: `:FudeReviewSubmit` の入口（種別の選択を開く前）と、`submit_as_review` の中（gh を呼ぶ直前）。入口の判定を外から問える関数を `comments` の公開の面に出す。
- `submit_as_review` のコールバックの形（`fun(err)`）は変えない。送信中で断ったことは、呼び出し側が区別できるエラーの値（モジュールの定数）で返す。
- 送信が成功した後の今の処理（保留中の状態を消す、`refresh_extmarks`、`fetch_comments`、下書きの `remove_if_unchanged`）は変えない。
- 送信の直前で断られた本文は、下書きが使えて（`drafts.current_key("review")` が nil でなく、`drafts.enabled()`）、まだレビューの下書きが無いときは下書きに残す。それ以外（下書きが使えない、すでにレビューの下書きがある）は無名レジスタ（`"`）に残す。既存の下書きは走っている送信の本文かもしれないので、本文が同じでも上書きしない。どこに残したかを通知で伝える。
- キーは `comments/sync.lua` の純粋な関数 `build_submit_key(pr_url, pr_number)` で作る（`pr_url` が nil か slug が取れないときは番号だけのキー）。番号だけのキーに落ちた PR どうしは、別のリポジトリでも同じ番号なら互いを止める。`drafts.repo_slug` は `github.com` の URL にしか合わないので、GitHub Enterprise の PR は `pr_url` があっても常に番号だけのキーになり、同じホストの別リポジトリの同じ番号の PR と互いを止めうる。これを許容する（設計の検証 `DistinctPRsDistinctKeys_noSlugFallback`）。
- CLAUDE.md の規則: テスト、`make all`、README.md / doc/fude.txt / CLAUDE.md の Architecture と State Dependencies の更新。`commands.lua` の説明にある「送信中に開き直して下書きを保存できる」の記述は新しい挙動に合わせて直す。

## 確認方法
- 固定のテスト: `make all`
- 受け入れ基準の「確かめる方法」のほかに、この開発で足すテスト・手で確かめること: 既存の `tests/fude/commands_spec.lua`・`tests/fude/sync_integration_spec.lua` の submit のテストが通り続けること。

## 未決事項
なし

## 変更履歴

| 日付 | 変更 | 理由 |
|---|---|---|
| 2026-12-05 | AC2・AC7・AC16 の「送信中」を、通知の文言の定数 `sync.ERR_SUBMITTING`（英語の通知）に置き換えた | D-008 |
| 2026-12-05 | 「目的」の「『送信中』と知らされる」を `sync.ERR_SUBMITTING` の通知に揃えた | D-010 |
| 2026-12-05 | gh の送信が返らないときの扱いをスコープ外に書いた | D-011 |
| 2026-12-05 | 番号だけのキーになる場面に GitHub Enterprise を書き足した（記録の訂正） | D-012 |
| 2026-12-05 | 既存のレビューの下書きがあるときは上書きせず無名レジスタに残すようにした。制約と AC5 を直し、AC20 を足した（設計の検証のモデルは検査し直していない） | D-013 |
