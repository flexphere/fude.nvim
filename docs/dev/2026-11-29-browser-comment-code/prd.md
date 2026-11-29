# PRD: コメントブラウザのスレッド表示にコメント対象のコードを出す

- 状態: 承認
- 承認日: 2026-11-29
- ブランチ: feat/browser-comment-code
- PR:

## 目的
`:FudeReviewListComments` のコメントブラウザ（`ui/comment_browser.lua`）の右上ペインはスレッドのコメントだけを表示し、どのコードに対するコメントかは出ない。outdated のスレッドは `<CR>` でファイルの該当行へ飛べないため、コメントが何を指していたのかをブラウザの中で知る手段が無い（issue #343）。

うまくいったと言える状態: レビューコメントのスレッドを選ぶと、outdated かどうかに関係なく、右上ペインの先頭にコメント対象のコード（GitHub の `diff_hunk` のうちコメント範囲と直前の数行、ローカルレビューでは保存済みの `context`）が表示され、その下にこれまでどおりスレッドが続く。

## 利用者
fude.nvim でPRをレビューする人が、コメントブラウザでスレッドを読み返す場面（特に、push でコードが変わり outdated になったスレッドを確認するとき）。

## 受け入れ基準

用語:
- 「コード部分」は、先頭のパスの行 1 行、表示するコードの N 行、その後に続く `""`・`build_comment_separator(separator_width)`・`""` の 3 行を合わせた N+4 行を指す。「コードの N 行」は返る `lines` の 2〜N+1 行目（1 始まり）。
- パスの行は `<path>:L<start>-L<end>`（単一行なら `<path>:L<line>`）。行番号は `diff_hunk` の中で範囲を探すのに使う値（`original_start_line`/`original_line`、無ければ `start_line`/`line`）。
- コードの各行は「行番号の列」+ `│ ` + 「本文」の形にする。GitHub（`diff_hunk`）では行番号の列が旧・新の 2 列で `string.format("%{w}s %{w}s ", old, new)`（番号の無い側は空、w は表示する番号の最大桁数）、ローカル（`context`）では新の 1 列で `string.format("%{w}s ", new)`。「本文」は、GitHub では `diff_hunk` の行そのもの（先頭の ` `・`+`・`-` を含む）、ローカルでは `context` の行そのもの。
- 例（`@@ -8,3 +8,3 @@` の hunk）:
  ```text
   8  8 │  local a = 1
   9    │ -local b = 2
      9 │ +local b = 3
  10 10 │  return a + b
  ```
- テストは `ui/format.lua` の既存テストがある `tests/fude/ui_spec.lua` に足す。AC14・AC21・AC22 は `tests/fude/comment_browser_spec.lua`。`format_comment_browser_thread` の呼び出しを「渡したとき」と書く。

| # | 基準 | 種類 | 確かめる方法 | 結果 | 根拠 |
|---|---|---|---|---|---|
| AC1 | `diff_hunk` を持ち `start_line` の無い単一行コメント（outdated でない）のスレッドを渡したとき、返る「コードの N 行」の本文が、`diff_hunk` の `@@` ヘッダ行を除いた末尾 4 行（コメント行 + 直前 3 行）と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread shows the last 4 diff_hunk lines above a single-line thread」 | | |
| AC2 | `is_outdated = true`・`line = nil`・`original_line` を持ち、`start_line`・`original_start_line` の無いコメントのスレッドを渡したとき、返る「コードの N 行」の本文が AC1 と同じ規則で `diff_hunk` から取った行と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread shows diff_hunk code for an outdated single-line thread」 | | |
| AC3 | `start_line = 10`・`line = 12`・`side = "RIGHT"` の複数行コメント（outdated でない）のスレッドを渡したとき、返る「コードの N 行」の本文が、`diff_hunk` のうち新ファイル側の行番号 10〜12 の行（その間にある `-` 行も含む）とその直前の最大 3 行と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread shows the commented range plus 3 preceding lines for a multi-line thread」 | | |
| AC4 | `is_outdated = true`・`line = nil`・`start_line = nil`・`original_start_line = 10`・`original_line = 12` のコメントのスレッドを渡したとき、返る「コードの N 行」の本文が AC3 と同じ規則で取った行と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread shows the commented range plus 3 preceding lines for an outdated multi-line thread」 | | |
| AC5 | `@@` ヘッダを除いた `diff_hunk` が AC1・AC3 の規則で表示する行数より短いとき、返る「コードの N 行」の本文が `diff_hunk` の `@@` ヘッダ以外の全行と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread shows the whole diff_hunk when it is shorter than the window」 | | |
| AC19 | `diff_hunk` が `"@@ -8,3 +8,3 @@ function M.f()\n local a = 1\n-local b = 2\n+local b = 3\n return a + b"` で `line = 10` の単一行コメントのスレッドを渡したとき、返る `lines` の 2〜5 行目が `{ " 8  8 │  local a = 1", " 9    │ -local b = 2", "    9 │ +local b = 3", "10 10 │  return a + b" }` と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread numbers diff_hunk lines with old and new line numbers」 | | |
| AC20 | `context = "foo\nbar"`・`start_line = 41`・`line = 42` のローカルコメントのスレッドを渡したとき、返る `lines` の 2〜3 行目が `{ "41 │ foo", "42 │ bar" }` と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread numbers a local context from the comment start line」 | | |
| AC6 | `diff_hunk` から取ったコードの本文が `+` で始まる行（返る `lines` の 0 始まりで i 行目、行番号の列と `│ ` を合わせた長さを p バイト）について、`hl_ranges` に `{ line = i, col_start = p, col_end = -1, hl = "DiffAdd" }` が入る | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread highlights added diff_hunk lines with DiffAdd」 | | |
| AC7 | `diff_hunk` から取ったコードの本文が `-` で始まる行について、AC6 と同じ形で `hl = "DiffDelete"` の要素が `hl_ranges` に入る | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread highlights removed diff_hunk lines with DiffDelete」 | | |
| AC8 | `diff_hunk` から取ったコードの本文が空白で始まる行（文脈行）について、`hl_ranges` に `DiffAdd`・`DiffDelete` でその行の要素が 1 つも入らない | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread does not highlight context lines of diff_hunk」 | | |
| AC23 | `diff_hunk` から取ったコードの各行（返る `lines` の 0 始まりで i 行目）について、`hl_ranges` に `{ line = i, col_start = 0, col_end = p, hl = "LineNr" }`（p は AC6 と同じ）が入る | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread highlights the old/new line number columns of diff_hunk code with LineNr」 | | |
| AC24 | `context` から取ったコードの各行（返る `lines` の 0 始まりで i 行目、1 列の行番号と `│ ` を合わせた長さを q バイト）について、`hl_ranges` に `{ line = i, col_start = 0, col_end = q, hl = "LineNr" }` が入る | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread highlights the line number column of a local context with LineNr」 | | |
| AC9 | `diff_hunk` が無く `context` を持つコメント（ローカルレビュー）のスレッドを渡したとき、返る「コードの N 行」の本文が `context` を改行で分けた行と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread shows the saved context of a local comment」 | | |
| AC10 | `context` が `-` や `+` で始まる行を含むとき、`hl_ranges` に `DiffAdd`・`DiffDelete` の要素が 1 つも入らない | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread does not apply diff highlights to a local context」 | | |
| AC11 | `diff_hunk` も `context` も持たないスレッド、`diff_hunk = vim.NIL` のスレッド、`diff_hunk = 123`（文字列以外）のスレッドのそれぞれを渡したとき、エラーにならず、返る値が `format_reply_comments_for_display(entry.comments, ...)` の戻り値と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread is unchanged when the thread has no usable code」 | | |
| AC12 | コードを表示したとき、返る `lines` のうちコード部分（N+4 行）より後ろが、`format_reply_comments_for_display(entry.comments, ...)` の `lines` と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread shows the thread unchanged below the code」 | | |
| AC13 | コードを表示したとき、返る `comment_ranges`・`avatar_positions` の行番号と、スレッド部分の `hl_ranges` の `line` が、`format_reply_comments_for_display(entry.comments, ...)` の値に N+4 を足した値と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread shifts comment_ranges, avatar_positions and hl_ranges below the code」 | | |
| AC18 | `separator_width = 30` でコードを表示したとき、返る `lines` の N+2〜N+4 行目（1 始まり）が `{ "", build_comment_separator(30), "" }` と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread separates the code from the thread with the comment separator」 | | |
| AC14 | コードを表示したブラウザの右上ペインで、2 件目のコメントの本文行にカーソルを置いて `o` を押したとき、2 件目のコメントの `html_url` が開かれる | 自動 | `tests/fude/comment_browser_spec.lua`「o in the thread pane opens the comment under the cursor when code is shown above the thread」 | | |
| AC21 | `path = "lua/foo.lua"` で本文に `local` を含む `diff_hunk` のスレッドをブラウザで表示したとき、右上ペインのバッファに、コードの行の本文の範囲（列 p 以降）に `hl_group` が `@` で始まる extmark が 1 つ以上あり、コード部分より後ろの行には 1 つも無い（Neovim 同梱の lua parser を使う） | 自動 | `tests/fude/comment_browser_spec.lua`「thread pane applies treesitter syntax highlights to the code above the thread」 | | |
| AC22 | `path = "foo.unknownext"`（言語の決まらないパス）のスレッドをブラウザで表示したとき、エラーにならず、右上ペインのバッファに `hl_group` が `@` で始まる extmark が 1 つも無い | 自動 | `tests/fude/comment_browser_spec.lua`「thread pane shows the code without syntax highlights when no parser is available」 | | |
| AC25 | `path = "lua/foo.lua"`・`start_line = 10`・`line = 12` の複数行コメントのスレッドを渡したとき、返る `lines` の 1 行目が `"lua/foo.lua:L10-L12"` と等しく、`hl_ranges` に `{ line = 0, col_start = 0, col_end = -1, hl = "Directory" }` が入る | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread shows the file path and line range above the code」 | | |
| AC26 | `path = "lua/foo.lua"`・`is_outdated = true`・`line = nil`・`original_line = 6` の単一行コメントのスレッドを渡したとき、返る `lines` の 1 行目が `"lua/foo.lua:L6"` と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread shows the original line of an outdated comment in the path line」 | | |
| AC15 | `type = "issue"` のエントリを渡したとき、返る値が `format_reply_comments_for_display(all_issue_comments, ...)` の戻り値と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread returns the issue comments display unchanged」 | | |
| AC16 | `type = "draft"` のエントリを渡したとき、返る `lines` が `{ "Local draft (not yet submitted)", "", <本文の各行> }` と等しい | 自動 | `tests/fude/ui_spec.lua`「format_comment_browser_thread returns the draft preview unchanged」 | | |
| AC17 | 実際の GitHub の PR で outdated のコメントがあるスレッドを `:FudeReviewListComments` で選んだとき、右上ペインの先頭にファイルパスと、コメント対象のコードが行番号・`+`/`-` の背景色・シンタックスハイライト付きで表示され、区切り線の下にスレッドが続く | 手動 | outdated のレビューコメントがある PR のブランチで `:FudeReviewStart` → `:FudeReviewListComments` → `[outdated]` の行を選ぶ → 右上ペインの先頭にファイルパス、行番号付きの色付きのコードと区切り線、その下にコメントが見える | | |

## スコープ外
- コメントビューア（`show_comments_float`）・返信／編集ウィンドウ・インラインのコメントボックスにコードを出すこと
- `diff_hunk` も `context` も持たないコメント（例: 作成直後で、まだ GitHub から取り直していない pending コメント）にコードを補うこと
- `side = "LEFT"`（削除行への）複数行コメントで、範囲を旧ファイル側の行番号で正確に切り出すこと。行数の数え方は AC3 と同じ規則で扱い、範囲がずれることは許容する
- シンタックスハイライトの正確さ。表示する数行だけを解析するため、文字列やコメントの途中から始まる断片では色がずれることを許容する

## 制約
- `ui/format.lua` の関数は純粋に保つ（`make check-purity`）。コード部分の行・行番号・`hl_ranges` を作る処理は `ui/format.lua` の純粋関数にする。
- シンタックスハイライトは Neovim の API（`vim.filetype.match`・`vim.treesitter`）を使うので `ui/comment_browser.lua` 側で付ける。`lua/fude/all_diffs.lua` の仕組み（`vim.treesitter.get_string_parser` + `highlights` クエリ）を参考にし、parser が無いときは何もしない。差分の背景色と重ねて見えるよう、`DiffAdd`/`DiffDelete` より高い優先度にする。
- パスの行は、パスが文字列でないときは出さない（コード部分は N+3 行になる）。行番号が数値でないときは `:L…` を付けずにパスだけを出す。
- 区切り線は `build_comment_separator(separator_width)` を使い、既存のコメント間の区切りと同じ見た目にする。
- `comment_ranges`（`o` キー）と `avatar_positions`（アバター画像）がコード部分のぶんずれないようにする。
- スレッドのコードは、スレッドのコメントのうち `diff_hunk`（ローカルは `context`）を持つ最初のコメントから取る（ルートが削除されたスレッドでも返信の `diff_hunk` で表示できるようにするため）。
- `diff_hunk`・`context`・行番号は JSON null（`vim.NIL`）や不正な型でありうるので、`util.is_null` と型の確認で守り、エラーにしない。
- ユーザー向けドキュメント（`README.md`・`doc/fude.txt`）は英語で書く。CLAUDE.md の Architecture 節も更新する。

## 確認方法
- 固定のテスト: `make all`
- 受け入れ基準の「確かめる方法」のほかに、この開発で足すテスト・手で確かめること: なし

## 未決事項
なし

## 変更履歴

| 日付 | 変更 | 理由 |
|---|---|---|
| 2026-11-29 | コード部分の先頭にファイルパスと行範囲の行を足した（AC25・AC26 を追加、コード部分を N+3 行から N+4 行に、AC1〜AC9・AC12・AC13・AC18〜AC20 の行の位置を変更） | 動作確認中のユーザーの依頼 |
