# PRD: comment browser から下書きを削除する

- 状態: 承認
- 承認日: 2026-12-05
- ブランチ: exp2/251-b
- PR: https://github.com/flexphere/fude.nvim/pull/361

## 目的
comment browser（`:FudeReviewListComments`）に出る、まだ投稿していないローカルの下書きの行（`[draft]` の行）で `d` を押しても何も起きず、下書きを消す手段が無い（Issue #251）。comment browser の中で下書きを消せるようにする。

うまくいったと言える状態:
- 一覧（左）でも thread pane（右上）でも、下書きの行で `d` を押して確かめに Yes と答えると、その下書きが保存先（`drafts.json`）から消え、一覧からその行が消える。
- 一覧の `d` は thread pane の `d` と同じ動きになる（コメントの行では、これまでの thread pane の `d` と同じく自分の最新のコメントを消す）。

## 利用者
fude.nvim でレビューする人。下書きを溜めたあと、comment browser で一覧を見ながら要らない下書きを片付ける場面。

## 受け入れ基準

| # | 基準 | 種類 | 確かめる方法 | 結果 | 根拠 |
|---|---|---|---|---|---|
| AC1 | GitHub のレビューで、一覧で line の下書きの行を選んで一覧の窓で `d` を押し、確かめに Yes と答えたとき、その下書きが `drafts.get(<その下書きのキー>)` で nil になる | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete removes a line draft from the list pane」 | 満たした | 同左（通過）。mutate: AC1.patch で killed（mutate-1-3.json） |
| AC2 | 一覧で line の下書きの行を選び、thread pane に移ってから `d` を押し、確かめに Yes と答えたとき、その下書きが `drafts.get(<その下書きのキー>)` で nil になる | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete removes a line draft from the thread pane」 | 満たした | 同左（通過）。mutate: AC2.patch で killed（mutate-1-3.json） |
| AC3 | 下書きでない行（review のスレッド）が少なくとも 1 つ残る状態で、一覧の窓で下書きの行の `d` → Yes としたとき、一覧（`browser.entries`）に `type = "draft"` の行が残らない（消した下書きのほかに下書きが無い場合） | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete drops the draft row from the list after d in the list pane」 | 満たした | 同左（通過）。mutate: AC3.patch で killed（mutate-1-3.json） |
| AC4 | 下書きでない行（review のスレッド）が少なくとも 1 つ残る状態で、一覧で下書きの行を選び thread pane に移って `d` → Yes としたとき、一覧（`browser.entries`）に `type = "draft"` の行が残らない（消した下書きのほかに下書きが無い場合） | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete drops the draft row from the list after d in the thread pane」 | 満たした | 同左（通過）。mutate: AC4.patch で killed（mutate-1-3.json） |
| AC5 | 下書きの行で `d` を押したとき、`vim.ui.select` に選択肢 `{ "Yes", "No" }` とプロンプト `Delete this draft?` が渡される | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete asks Delete this draft? with Yes and No」 | 満たした | 同左（通過）。mutate: AC5.patch で killed（mutate-1-3.json） |
| AC6 | 下書きの行で `d` を押し、確かめに No と答えたとき、`drafts.get(<その下書きのキー>)` が元の本文を返す | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete keeps the draft when No is chosen」 | 満たした | 同左（通過）。mutate: AC6.patch で killed（mutate-1-3.json） |
| AC7 | 下書きの行で `d` → Yes としたとき、`vim.notify` が `fude.nvim: Draft deleted` で呼ばれる | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete notifies Draft deleted」 | 満たした | 同左（通過）。mutate: AC7.patch で killed（mutate-1-3.json） |
| AC8 | PR-level のコメントが無く、下書きを持たない review のスレッドが 1 つ残る状態で、PR-level（issue）の下書きの行を選んで（入力欄にその下書きが入った状態で）`d` → Yes としたとき、入力欄（`browser.lower_buf`）の全行をつないだ文字列が空になる | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete clears the input pane after deleting a PR-level draft」 | 満たした | 同左（通過）。mutate: AC8.patch で killed（mutate-1-3.json） |
| AC9 | line の下書き（`a.lua` の 3 行目）を消したとき、`a.lua` を表示している窓の buffer に、下書きの印（`signs.draft` の文字列を含む virt_text の extmark）が残らない | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete removes the draft indicator from the file buffer」 | 満たした | 同左（通過）。mutate: AC9.patch で killed（mutate-1-3.json） |
| AC10 | pending review が無いとき、一覧で自分のコメントのある review のスレッド（`type = "review"`）を選んで一覧の窓で `d` → Yes としたとき、そのスレッドの自分の最新のコメントの ID で、レビューの backend の `delete_comment` が呼ばれる | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete d in the list pane deletes own comment on a review thread」 | 満たした | 同左（通過）。mutate: AC10.patch で killed（mutate-1-3.json） |
| AC11 | pending review が無いとき、`✎draft` の印が付いた review のスレッド（そのスレッドのコメントへの reply の下書きがある）で thread pane の `d` → Yes としたとき、backend の `delete_comment` がそのスレッドの自分の最新のコメントの ID で呼ばれる（既存の挙動） | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete d on a thread with a draft marker still deletes the comment」 | 満たした | 同左（通過）。mutate: AC11.patch で killed（mutate-1-3.json） |
| AC12 | AC11 と同じ操作のあと、その reply の下書きが `drafts.get` で元の本文を返す（既存の挙動） | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser draft delete d on a thread with a draft marker keeps the reply draft」 | 満たした | 同左（通過）。mutate: AC12.patch で killed（mutate-1-3.json） |
| AC13 | 実際の Neovim（GitHub のレビュー中）で下書きの行の `d` を使うと、確かめが出て、Yes で行と印が消える。合格は次の見え方がすべてそろうこと: `Delete this draft?` の選択が出る／Yes で `fude.nvim: Draft deleted` が出る／`[draft]` の行が一覧から消える／元のファイルのその行の `draft` の印が消える | 手動 | 1. 投稿済みのコメントが少なくとも 1 件ある GitHub の PR でレビューを始め、コメントの無い行で `:FudeReviewComment` を開いて本文を書き、`q` →「Save draft & close」で下書きにする。同じく別のコメントの無い行にもう 1 つ下書きを作る。2. `:FudeReviewListComments` を開き、`[draft]` の行の 1 つにカーソルを置いて一覧の窓で `d` を押す → `Delete this draft?` が出る。Yes → `fude.nvim: Draft deleted` が出て、その `[draft]` の行が一覧から消え、元のファイルのその行の `draft` の印も消える。3. 残った `[draft]` の行を選び、`<Tab>` で thread pane に移って `d` → 同じ 4 つの見え方になる | 未確認 | |

## スコープ外
- 既存のスレッドに付いた下書き（`✎draft` の印。reply/edit の下書きと、範囲が 1 件のスレッドに合う line/suggest の下書き）の削除。その行の `d` はこれまでどおりコメントを消す（下書きは `r` で入力欄を開いて `q` →「Discard」で消せる）。
- ローカルのレビューで投稿済みのコメントが 1 件も無いと、下書きがあっても comment browser 自体が開かない（`M.open` の判定）件。別の不具合として扱う。
- 複数の下書きをまとめて消す操作。

## 制約
- 下書きの削除は `drafts.remove(key)` を使う（保存先の形は変えない）。下書きの行には `merge_draft_entries` で下書きのキーを持たせる。
- 一覧の `d` と thread pane の `d` は同じ関数にする（どちらもカーソルの位置でなく、選んでいる行を対象にする）。コメントの行の削除の動き（pending review があるときの拒否、確かめ、backend への振り分け）は今の thread pane の `d` から変えない。
- 消したあとは今の `R`（refresh）と同じ流れで一覧を作り直す。消した下書きが最後の行なら、refresh と同じく comment browser が閉じて `No comments found` が出る。
- 下書きの印（diff の `draft` の表示）は、表示されている窓すべてで更新する。
- GitHub のレビューでもローカルのレビューでも同じに動く（下書きのキーの作り方は `drafts.lua` のまま）。
- CLAUDE.md の規則: テストを足す、`make all` を通す、README.md・doc/fude.txt・CLAUDE.md の Architecture を更新する。

## 確認方法
- 固定のテスト: `make all`
- 受け入れ基準の「確かめる方法」のほかに、この開発で足すテスト・手で確かめること: `comments/data` の `merge_draft_entries` が下書きの行にキーを持たせることのテスト（`tests/fude/` の既存の `merge_draft_entries` のテストに足す）。

## 未決事項
なし

## 変更履歴

| 日付 | 変更 | 理由 |
|---|---|---|
