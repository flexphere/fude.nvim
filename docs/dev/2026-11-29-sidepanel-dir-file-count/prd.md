# PRD: side panelのtree表示でdir名のうしろにfile件数を出す

- 状態: 承認
- 承認日: 2026-11-29
- ブランチ: feat/sidepanel-dir-file-count
- PR: https://github.com/flexphere/fude.nvim/pull/346
- Issue: https://github.com/flexphere/fude.nvim/issues/327

## 目的
side panelのFiles sectionをtree表示（`sidepanel.file_tree = "tree"`、または`t`で切り替えたとき）にしたとき、directoryの行には名前しか出ない。そのため、各directoryに変更fileがいくつあるかは、展開して行を数えないと分からない。折りたたんだdirectoryでは中身が見えないので数えることもできない。

directory名のうしろに配下の変更file数を`lua/fude (3)`の形で出し、展開しなくても規模が分かる状態にする。

## 利用者
fude.nvimでPRやローカルの変更をレビューする人。side panelをtree表示にして、どのdirectoryから読むかを決めるときに見る。

## 受け入れ基準

| # | 基準 | 種類 | 確かめる方法 | 結果 | 根拠 |
|---|---|---|---|---|---|
| AC1 | tree表示で、展開しているdirectoryの行は、名前のうしろに半角スペースと括弧つきの配下の変更file数（`a (2)`）を出す | 自動 | `tests/fude/sidepanel_spec.lua`「format_files_section_tree renders the file count after an expanded directory name」: `a/b.md`・`a/c.md`の2つを渡し、directory行が`"      ▾ a (2)"`と一致する | 満たした | `tests/fude/sidepanel_spec.lua`「format_files_section_tree renders the file count after an expanded directory name」（通過。機能を壊すと落ちることをレビュー役が確認） |
| AC2 | tree表示で、折りたたんだdirectoryの行も、名前のうしろに配下の変更file数を出す | 自動 | `tests/fude/sidepanel_spec.lua`「format_files_section_tree renders the file count after a collapsed directory name」: `a/b.md`・`a/c.md`を渡し`collapsed_dirs = { a = true }`でflattenしたとき、directory行の末尾が` a (2)`で終わる | 満たした | `tests/fude/sidepanel_spec.lua`「format_files_section_tree renders the file count after a collapsed directory name」（通過。機能を壊すと落ちることをレビュー役が確認） |
| AC3 | 件数は、そのdirectoryの下のすべての階層にある変更fileの数で、子directoryの中のfileも数える | 自動 | `tests/fude/sidepanel_spec.lua`「format_files_section_tree counts files in nested directories」: `a/x.md`・`a/b/c.md`・`a/b/d.md`を渡し、`a`の行が` a (3)`、`b`の行が` b (2)`で終わる | 満たした | `tests/fude/sidepanel_spec.lua`「format_files_section_tree counts files in nested directories」（通過。機能を壊すと落ちることをレビュー役が確認） |
| AC4 | 1つしか子を持たないdirectoryの連なりをまとめた行（`lua/fude`）では、まとめた行の名前のうしろに件数を1つだけ出す | 自動 | `tests/fude/sidepanel_spec.lua`「format_files_section_tree renders one count after a collapsed singleton chain」: `lua/fude/a.lua`・`lua/fude/b.lua`を`build_tree`→`collapse_singleton_chains`→`flatten_tree`に通し、directory行が`"      ▾ lua/fude (2)"`と一致する | 満たした | `tests/fude/sidepanel_spec.lua`「format_files_section_tree renders one count after a collapsed singleton chain」（通過。機能を壊すと落ちることをレビュー役が確認） |
| AC5 | 件数の部分（括弧と数字）だけを`Comment`のhighlightで描き、名前は`Directory`のままにする | 自動 | `tests/fude/sidepanel_spec.lua`「format_files_section_tree highlights the directory file count with Comment」: `a/b.md`・`a/c.md`をopts無しで描いたとき（行は`"      ▾ a (2)"`）、返ったhighlightsに`{ 2, 12, 15, "Comment" }`（`(`から`)`の直後まで）と`{ 2, 10, 11, "Directory" }`（`a`だけ）が一致する要素として含まれる | 満たした | `tests/fude/sidepanel_spec.lua`「format_files_section_tree highlights the directory file count with Comment」（通過。機能を壊すと落ちることをレビュー役が確認） |
| AC6 | 名前と件数がpanelの幅に収まらないときは、名前を`…`で切り詰め、件数`(N)`は幅の中に残す。ただし名前を4セル残すと件数が入らない幅では、件数を丸ごと省いて名前を残す（AC10） | 自動 | `tests/fude/sidepanel_spec.lua`「format_files_section_tree keeps the file count when a long directory name is truncated」: 名前が40文字のdirectoryの下にfileを1つ置いて幅30で描いたとき、directory行が`(1)`で終わり、名前の部分に`…`が含まれ、`vim.fn.strdisplaywidth(line) <= 30`が成り立つ | 満たした | `tests/fude/sidepanel_spec.lua`「format_files_section_tree keeps the file count when a long directory name is truncated」（通過。機能を壊すと落ちることをレビュー役が確認） |
| AC7 | flat表示（`sidepanel.file_tree = "flat"`）のfile行は、件数を足す前と同じ文字列になる | 自動 | `tests/fude/sidepanel_spec.lua`「format_files_section does not render a file count」: `{ path = "a/b.md", additions = 1, deletions = 0, status_icon = "M", viewed_icon = " " }`を幅40で描いたfile行が`"    M a/b.md                       +1 -0"`（件数を足す前のコードで出る値）と完全に一致する | 満たした | `tests/fude/sidepanel_spec.lua`「format_files_section does not render a file count」（通過。機能を壊すと落ちることをレビュー役が確認） |
| AC8 | side panelを開いてtree表示にすると、directory行に件数が出て、`<CR>`で折りたたんだあとも件数が残る | 自動 | `tests/fude/sidepanel_spec.lua`「sidepanel tree mode keeps the directory file count after collapsing」: `config.setup({ sidepanel = { file_tree = "tree" } })`のうえで`state.changed_files`に`a/b.md`・`a/c.md`を入れて`sidepanel.open()`し、tree表示にしたpanelのbufferで`a`の行が` a (2)`で終わり、その行で`<CR>`（folding）を実行して再描画したあとも同じ行が` a (2)`で終わる | 満たした | `tests/fude/sidepanel_spec.lua`「sidepanel tree mode keeps the directory file count after collapsing」（通過。機能を壊すと落ちることをレビュー役が確認） |
| AC10 | 名前4セルと件数の両方が入らない幅や深さでは、directory行に名前の一部が残り、件数は丸ごと省かれる（途中で切れた件数は出ない） | 自動 | `tests/fude/sidepanel_spec.lua`「format_files_section_tree drops the whole file count instead of the directory name on narrow rows」: `directory_icon = "D"`で、(a) 幅20・深さ3、(b) 幅14・深さ0のdirectory行を描いたとき、どちらでも名前の先頭1文字以上（または`…`付きの名前）が行に含まれ、行に`(`が含まれず、`vim.fn.strdisplaywidth(line) <= width`が成り立つ。既存の「keeps deep rows within very narrow widths and never emits partial counts」も通る | 満たした | `tests/fude/sidepanel_spec.lua`「format_files_section_tree drops the whole file count instead of the directory name on narrow rows」（通過。機能を壊すと落ちることをレビュー役が確認） |
| AC9 | 実際のNeovimで、件数が名前と違う色で見える | 手動 | ファイルが2つ以上のdirectoryにまたがるPRかローカルの変更で`:FudeReviewStart`（または`:FudeReviewLocal`）→ side panelを開き`t`でtree表示にする → directory名（`Directory`の色）のうしろの`(3)`が、`Comment`の色（多くのcolorschemeで灰色）で見える | 満たした | ユーザーが動作確認（2026-11-30） |

## スコープ外
- 件数の表示を切る設定（常に表示する）
- viewed済みの件数（`1/3`の形）を出すこと
- directory行に追加・削除行数（`+12 -3`）を出すこと
- Files sectionの見出し（`Files (Reviewed: n/m)`）の変更
- 配下に変更fileが1つも無いdirectory（`total_files`が0）の行。通常の使い方では作られないので、件数は出さない

## 制約
- 件数は`ui/sidepanel/tree.lua`の`flatten_tree`がdirectory entryに入れている`total_files`を使い、数え直さない
- `format_files_section_tree`は`vim.fn`で表示幅を測る既存の作りのまま（`check-purity`の対象外のまま）にする。幅は表示セル、highlightの列はbyte offsetで扱う（`format_file_row`の既存の規則）
- directory行のカーソル移動、`<CR>`での折りたたみ、`<Tab>`、`y`（`copy_path`）がentryのpathで動く挙動は変えない（件数は表示の文字列だけに足し、entryの`name`・`path`は変えない）
- CLAUDE.mdのQuality Rules: `make all`が通ること、テストの追加、`README.md`・`doc/fude.txt`・`CLAUDE.md`のArchitecture節の更新。利用者向けの文書は英語

## 確認方法
- 固定のテスト: `make all`
- 受け入れ基準の「確かめる方法」のほかに、この開発で足すテスト・手で確かめること: 既存の`format_files_section_tree`のテストのうち、directory行を`"      ▾ a"`のように件数なしで照らしているものは、件数つきの期待値に直す

## 未決事項
なし

## 変更履歴

| 日付 | 変更 | 理由 |
|---|---|---|
| 2026-11-29 | AC6に「名前を4セル残すと件数が入らない幅では件数を丸ごと省く」を足し、AC10を追加 | D-007。狭い幅で名前が消えて件数だけの行になり、どのdirectoryか読めなくなるため（レビュー R1-1・R1-2） |
