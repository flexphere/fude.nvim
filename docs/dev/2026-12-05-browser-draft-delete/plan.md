# comment browser から下書きを削除できるようにする（Issue #251）

## 目的

`:FudeReviewListComments` の comment browser で、まだ投稿していないローカルの下書き（`drafts.json` の
`line` / `suggest` / `issue` の下書きで、既存のスレッドに対応しないため `[draft]` 行として出るもの）の
行で `d` を押しても何も起きない（`d` は右上の pane にしかなく、下書きの行の entry には `comments` が無いので
黙って return する）。comment browser から下書きを削除できるようにする。

## 振る舞い

1. 下書きの行（`entry.type == "draft"`）を選んで `d` を押すと、確認（`vim.ui.select` の Yes / No、prompt は
   `Delete this draft?`）を出す。`d` は左の一覧の pane と右上の pane の両方で効く。
2. Yes を選ぶと、その行の下書き（`drafts.json` のその下書きのキー）だけを消す。ほかの下書き（同じ PR の別の
   下書き、既存スレッドに付いた reply / edit の下書き、別の PR の下書き）は消さない。
3. 消したら INFO で `Draft deleted` と知らせ、その時点で開いている comment browser（`config.state.comment_browser`
   が閉じかけでなければ。`d` を押した browser を確認中に閉じて開き直した場合は新しい方）の一覧を作り直し（下書きの行が
   消える。下書きが最後の 1 件なら既存の refresh と同じく browser を閉じて `No comments found`）、見えている
   バッファの extmark を描き直す（diff の `draft` 表示が消える）。
4. `d` を押してから Yes を選ぶまでのあいだにその下書きが保存し直された（別の内容・同じ内容とも）か、投稿されて
   消えたなら、消さずに INFO で知らせる（`d` を押した時点の `drafts.revision` と一致するときだけ消す。
   `drafts.remove_if_unchanged` を使う）。
5. No / 取り消しなら何もしない。
6. 下書きでない行の `d` は今と同じ（右上の pane: 自分の最後のコメントを消す）。左の pane の下書きでない行の `d`
   は <ユーザーに確認>。
7. 実装: `comments/data.merge_draft_entries` が作る下書きの行に、`drafts.list_drafts()` の `key` を
   `draft_key` として持たせる。削除はそのキーで行う（キーを組み立て直さない）。

## 非同期の入口の一覧

| 入口 | 応答前に browser を閉じた | review を stop した / stop して start した | 同じ要求が重なった | 取得中にユーザーが動かした |
|---|---|---|---|---|
| `d` → `vim.ui.select` のコールバック（UI によっては非同期: dressing / snacks / telescope-ui-select） | ユーザーが Yes を選んだので下書きは消す（キーで消す）。閉じた browser は作り直さない（gh の取得を走らせない）。確認中に開き直した browser があればそちらを作り直す（`browser.refresh` を持たせ、`config.state.comment_browser` から呼ぶ）。extmark は描き直す | 押した時点のキーで消す（下書きは stop を越えて残るもの）。作り直しは browser が開いているときだけ | `d` を 2 回押して確認が 2 つ出た: 先の Yes で消え、後の Yes は revision が合わないので何もしない | 確認中に R で一覧を作り直した: 押した時点の行のキーで消す。確認中に同じ下書きが保存し直された・投稿された: 消さない（振る舞い 4） |
| 削除後の refresh（`fetch_issue_comments` → gh の応答） | 既存の refresh の守り（`update_right_panes` は `closing` で何もしない、バッファの有効性確認）に従う | 既存のまま | 既存のまま | 既存のまま |

下段の入口は既存の refresh そのもので、今回変えない。

## 関係するコード

- `lua/fude/ui/comment_browser.lua`: `d` の keymap（968 行〜）、`refresh`（481 行〜）、`close_browser`（96 行〜）、
  `restore_lower_after_submit`（561 行〜、`remove_if_unchanged` の既存の使い方）
- `lua/fude/comments/data.lua`: `merge_draft_entries`（862 行〜）
- `lua/fude/drafts.lua`: `list_drafts`（213 行〜）、`revision`（365 行〜）、`remove_if_unchanged`（385 行〜）、
  `set`（337 行〜）、`remove`（396 行〜）

## 実装方針

- `comments/data.merge_draft_entries`: 作る下書きの行に `draft_key = d.key` を足す（純粋のまま）。
- `ui/comment_browser.lua`:
  - `browser.refresh = refresh` を持たせる。
  - module-local の `delete_draft_entry(entry)`: `draft_key` と `drafts.revision(draft_key)` を `d` の時点で取り、
    `vim.ui.select({ "Yes", "No" }, { prompt = "Delete this draft?" })`。Yes なら `remove_if_unchanged` → 消えたかを
    `drafts.revision(key) == nil` かつ消す前に一致していたかで判定し、`Draft deleted` か
    `Draft changed since d was pressed; not deleted` を INFO で出す。その後 `config.state.comment_browser` が
    あり `closing` でなければその `refresh()`、`get_ui().refresh_visible_extmarks()`。
  - 右上の pane の `d`: 下書きの行なら `delete_draft_entry`、それ以外は今のまま。
  - 左の pane に `d` を足す（下書きでない行は Q1 の答えに従う）。
  - フッターに `d delete` を足す（左の pane）。
- ドキュメント: `doc/fude.txt`（:FudeReviewListComments の keymap 表、DRAFTS 節）、`README.md`（Comment drafts 節）、
  `CLAUDE.md`（`merge_draft_entries` の説明に `draft_key`、comment browser の説明に下書きの削除）。

## 設計の検証（TLA+、`tla/BrowserDraftDelete.tla`）

性質（守りありで全部 holds）と、守りを外した版の反例 → テストの場面:
- `NoLostResave`: 確認中に保存し直された下書きは消されない。守り `remove_if_unchanged`。反例: d → 保存し直し → Yes で消える。
- `NoWrongKey` / `NoMissedDelete`: 消えるのは d を押した行の下書きだけで、変わっていなければ必ず消える。守り: キーを d の時点で捕まえる。反例: d → カーソルを別の行へ → Yes で別の行が消える／d → browser を閉じる → Yes で何も消えない。
- `NoFetchForClosed`: 閉じた browser に refresh を走らせない。反例: d → 閉じる → Yes で gh 取得が走る。
- `NoStaleDeletedRow` / `StaleRowLeaves`: Yes で消した下書きの行は開いている browser から消える。守り: Yes の後に「今の」browser を作り直す（最初の設計の「d を押した browser だけ」では、確認中に閉じて開き直すと新しい browser に行が残る反例が出たので設計を直した）。反例: d → 閉じる → 開き直す → Yes で新しい browser に行が残る／Yes の後に作り直さない。

## テスト方針

- `merge_draft_entries`: 下書きの行が `draft_key` を持つ（line / issue）。
- comment browser の統合テスト（`drafts._dir` を一時ディレクトリにした実物の drafts を使う）:
  1. 右上・左の pane の `d` で下書きの行の下書きが消え、ほかの下書き（別の line 下書き、reply 下書き）は残り、行が一覧から消え、`Draft deleted`。
  2. No なら残る。
  3. 確認を保留にして保存し直し → Yes で残る（`NoLostResave`）。
  4. 確認を保留にしてカーソルを別の行へ → Yes で押した行の下書きだけ消える（`NoWrongKey`）。
  5. 確認を保留にして browser を閉じる → Yes で下書きは消え、gh 取得（`fetch_pr_level_comments`）は呼ばれない（`NoMissedDelete`・`NoFetchForClosed`）。
  6. 確認を保留にして閉じて開き直す → Yes で新しい browser の一覧から行が消える（`NoStaleDeletedRow`）。
  7. 下書きでない行の `d` は今のまま（既存テスト）。左の pane の `d` は Q1 に従ったテスト。
- 守りを外して確かめる: revision の比較、キーの捕捉、closing の確認、今の browser の作り直し、の 4 つ。
