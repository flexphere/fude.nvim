# PRD: comment browser で見ていたスレッドを選んだままにする

- 状態: 承認
- 承認日: 2026-12-05
- ブランチ: exp/cmp-c-v2-verify
- PR:
- 元の依頼: Issue #337「comment browserのカーソル位置を保存する」

## 目的
comment browser（`:FudeReviewListComments`）でスレッドを 1 つずつ見ていくとき、返信・編集・新規 PR コメントの送信・`R`（リフレッシュ）・削除のあとの一覧の作り直しで、カーソルが別のスレッドに移ってしまう。今は作り直しの前の **行番号** をそのまま使うため、返信したスレッドが「新しい順」の先頭に移ると、同じ行番号にある別のスレッドが選ばれる。また、閉じて開き直すと必ず 1 行目に戻る。

うまくいったと言える状態:
- 一覧を作り直しても、見ていたスレッド（左の一覧で選んでいた行）が選ばれたままになる（並びが変わったら、カーソルはそのスレッドの新しい行に移る）。
- 閉じて開き直すと、前に選んでいたスレッドが選ばれる（レビューのセッションのあいだ）。
- 見ていたスレッドが無くなったときは、元の行番号に最も近い行が選ばれる（今の挙動）。
- 作り直しの結果が遅れて届いても（R の連打、閉じた後、別のセッション）、今開いているブラウザの選択と保存した位置が壊れない。
- 作り直しの依頼が重なったとき（`R` の連打、返信の成功と `R` が重なるなど）は、最後に頼んだ依頼の結果だけが表示され、それより前の依頼の結果は捨てられる。

## 利用者
GitHub の PR レビュー・ローカルレビューで、comment browser を開いてスレッドを順に読み、返信・編集・削除をする人。

## 設計
- **行のキー** `M.build_entry_key(entry)`（`lua/fude/ui/comment_browser.lua`、純粋関数）: レビューのスレッド → `"review:" .. tostring(entry.thread_key)`、PR 全体のコメントの行（`type = "issue"`）→ `"issue"`、下書きの行（`type = "draft"`）→ `"draft:" .. entry.draft_key`。
  - `thread_key` は `comments/data.build_comment_browser_entries` がグループ分けに使うキー（`resolve_thread_key`: 根の ID。根が消えたときはその ID）を行に足したもの。
  - `draft_key` は `comments/data.merge_draft_entries` が `drafts.list_drafts()` の各要素の `key` を行に足したもの。
- **行の引き当て** `M.find_entry_index(entries, key, fallback_index)`（純粋関数）: キーが同じ行の番号。無ければ `fallback_index` を `[1, #entries]` に収めた値。
- **保存する位置** `positions[st] = { key, index }`（`positions` は `lua/fude/ui/comment_browser.lua` のモジュールの中の弱い参照の表、`st` はブラウザを開いたときの `config.state`（捕まえた表））。選択が変わるたび（開いたとき、左ペインの CursorMoved、作り直し）に書く。テストからは `M._saved_position(st)` で読む。
- **開くとき**: 保存した位置のキーで引き当て、無ければ保存した `index` を収めた行、保存が無ければ 1 行目。
- **作り直し（`refresh()`）のコールバック**: `config.state.comment_browser ~= browser`（閉じた・別のブラウザが開いた）なら何もしない（空の一覧で `close_browser()` を呼ぶことも含めて）。戻すキーと行番号は、R を押した時点ではなく **コールバックの時点** の選択から読む。
- **最後の依頼だけを表示**: ブラウザごとに依頼の番号（`browser.refresh_seq`）を持ち、`refresh()` を呼ぶたびに 1 つ進めてコールバックに渡す。コールバックの時点で番号が `browser.refresh_seq` と違う（後に新しい依頼がある）結果は、一覧も選択も保存した位置も変えずに捨てる（空の一覧で閉じることもしない）。`refresh()` は `R`、返信・編集・新規 PR コメントの成功、削除の成功から呼ばれる。

## 受け入れ基準
ここでいう「選ばれている」は、左の一覧のカーソル行がそのスレッドの行で、右上のペインにそのスレッドのコメントが表示されていること。

| # | 基準 | 種類 | 確かめる方法 | 結果 | 根拠 |
|---|---|---|---|---|---|
| AC1 | スレッド B を選んで `R` を押し、作り直した一覧で B の行番号が変わったとき、B が選ばれている | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor keeps the selected thread when R reorders the list」 | | |
| AC2 | スレッド B を選んで返信し、返信の成功で B が一覧の先頭に移ったとき、B（1 行目）が選ばれている | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor keeps the replied thread selected after it moves to the top」 | | |
| AC3 | スレッド B を選んで閉じ、同じレビューのセッションで開き直したとき、B が選ばれている | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor reopens on the thread selected when it was closed」 | | |
| AC4 | スレッド B を選んで閉じ、`:FudeReviewStop` の後（`config.reset_state()` の後）に開いたとき、1 行目が選ばれている | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor starts on the first row after the review session is reset」 | | |
| AC5 | 行が 3 つの一覧で n 行目のスレッドを選んで `R` を押し、そのスレッドが作り直した一覧に無いとき、min(n, 新しい一覧の行数) 行目が選ばれている。確かめる入力は 2 つ: (i) 2 行目を選び、作り直した一覧も 3 行（2 行目のスレッドが消え、別のスレッドが 1 つ増えた）→ 2 行目、(ii) 3 行目を選び、作り直した一覧が 2 行（3 行目のスレッドが消えた）→ 2 行目（既存の挙動） | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor falls back to the nearest row when the selected thread is gone after R」 | | |
| AC6 | 行が 3 つの一覧で n 行目のスレッドを選んで閉じ、開き直したときにそのスレッドが一覧に無いとき、min(n, 一覧の行数) 行目が選ばれている。確かめる入力は 2 つ: (i) 2 行目を選んで閉じ、開き直した一覧が 3 行（そのスレッドが消え、別のスレッドが 1 つ増えた）→ 2 行目、(ii) 3 行目を選んで閉じ、開き直した一覧が 2 行（そのスレッドが消えた）→ 2 行目 | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor reopens on the nearest row when the saved thread is gone」 | | |
| AC7 | スレッド k1 だけの一覧で k1 を選んで `R` を 2 回押し、2 回目の結果（一覧 [k2]）が先に届いて k2 が選ばれ、続いて 1 回目の結果（一覧 [k1, k2]）が届いたとき、一覧は [k2] のままで k2 が選ばれている（古い依頼の結果は捨てる。性質 `ShowsLatest`） | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor discards an older refresh result that lands after a newer one」 | | |
| AC14 | 一覧 [k1] で `R` を 2 回押し、1 回目の結果（一覧 [k2, k1]）が 2 回目の結果より先に届いたとき、1 回目の結果が届いた直後（2 回目の結果が届く前）の一覧は [k1] のままである（性質 `ShowsLatest`） | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor discards an older refresh result that lands before a newer one」 | | |
| AC15 | 行が 2 つの一覧 [k1, k2] で k1 を選んで `R` を押し、取得中に k2 へカーソルを動かした後に結果（一覧 [k2, k1]）が届いたとき、k2（1 行目）が選ばれている（届く直前の選択を追う。性質 `KeepSelection`） | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor follows the selection at callback time when the cursor moves during a refresh」 | | |
| AC16 | スレッド B を選んで自分のコメントを編集し、編集の成功のあとの作り直しで B の行番号が変わったとき、B が選ばれている | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor keeps the edited thread selected after the list is rebuilt」 | | |
| AC17 | PR 全体のコメントの行を選んで新規 PR コメントを送信し、送信の成功のあとの作り直しでその行が一覧の先頭に移ったとき、PR 全体のコメントの行（1 行目）が選ばれている | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor keeps the PR-level row selected after posting a PR comment」 | | |
| AC8 | ブラウザ B1 を開いたまま `config.reset_state()` の後に B2 を開き、B1 の作り直しの結果が空の一覧で届いたとき、B2 は開いたままである（性質 `NoForeignChange`） | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor ignores an empty refresh result of a browser that is no longer current」 | | |
| AC9 | 一覧 [k2] で B1 を開いて `R` を押し、取得中に B1 を閉じて、一覧 [k1] で B2 を開いた（k1 が選ばれる）後に、B1 の結果（B1 が作り直せば k2 を選ぶ一覧）が届いたとき、保存した位置のキーは k1（B2 で選ばれている行のキー）である（性質 `SavedIsShown`） | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor keeps the saved position when a closed browser's refresh lands」 | | |
| AC10 | 作り直しの結果が届く前に `config.reset_state()` が起き、その後に結果が届いたとき、新しいセッションの保存した位置（`M._saved_position(config.state)`）は nil のままである（性質 `SavedWhenClosed`） | 自動 | `tests/fude/comment_browser_spec.lua`「comment browser cursor does not save a position into a new session from an old refresh」 | | |
| AC11 | 同じ path・同じ開始行で終了行の違う line の下書き 2 つ（`a.lua` の 10-10 行と 10-12 行）から作った 2 つの下書きの行に、`build_entry_key` が違うキーを返す（性質 `KeyUnique`） | 自動 | `tests/fude/comment_browser_spec.lua`「build_entry_key gives different keys to draft rows sharing a path and start line」 | | |
| AC12 | 根（id 1）が消えたスレッドで、作り直しの前は返信 id 2 だけ、後は返信 id 3 だけ（どちらも `in_reply_to_id = 1`）のとき、前後の行に `build_entry_key` が同じキーを返す（性質 `KeyStable`） | 自動 | `tests/fude/comment_browser_spec.lua`「build_entry_key gives a deleted-root thread the same key before and after its replies change」 | | |
| AC13 | `draft_key = "issue"` の下書きの行と PR 全体のコメントの行に、`build_entry_key` が違うキーを返す（性質 `KeyUnique`） | 自動 | `tests/fude/comment_browser_spec.lua`「build_entry_key gives different keys to an issue row and a draft row whose draft key is issue」 | | |

## 設計の検証
仕様と出力は `docs/dev/2026-12-05-comment-browser-cursor/tla/`（TLA+、`BrowserCursor.tla`）・`docs/dev/2026-12-05-comment-browser-cursor/alloy/`（Alloy、`RowKey.als`）にある。TLA+ の定数は `Keys: 3, MaxSessions: 2, MaxBrowsers: 2, MaxReq: 2`（`BrowserCursor_large.cfg` の `Keys: 2, MaxBrowsers: 3, MaxReq: 3` でも成立。3・3・3 は最初の検査で 600 秒の時間切れ）。Alloy は `for 4 but exactly 2 Snap, 8 Str, 8 Row`。PRD の承認時の直し（最後の依頼だけを表示）を受けて TLA+ を検査し直した。下の表は直した設計の結果。

守り（TLA+）: G1b = コールバックで `config.state.comment_browser ~= browser` なら何もしない、G2 = コールバックの時点の選択を使う、G4 = 依頼の番号が `browser.refresh_seq` と違う結果を捨てる。位置はいつもブラウザを開いたときの `config.state`（捕まえた表）をキーにして書く。守り（Alloy）: g1 = 下書きのキーに drafts のキーを使う、g2 = スレッドのキーに解決した根を使う、g3 = 種類ごとの接頭辞。

| 性質 | 道具 | 説明 | 結果 | 守りを外した版の結果 | 基準 |
|---|---|---|---|---|---|
| `SelInRange` | TLA+ | ブラウザの選択は、いつも一覧の中の行を指す | 成り立つ | 守りを外した版なし | AC5, AC6 |
| `KeepSelection` | TLA+ | 開いたままのブラウザで結果が使われたとき、届く直前に選んでいた行のキーが新しい一覧にあればその行が、無ければ min(元の行番号, 行数) が選ばれる | 成り立つ | 破れる（`BrowserCursor_g2_unguarded.cfg`、5 手） | AC15（AC1, AC2, AC5, AC16, AC17 も） |
| `ShowsLatest` | TLA+ | 届いた結果のうち、そのブラウザで最後に頼んだもの以外は、一覧・選択・保存した位置を変えない | 成り立つ | 破れる（`BrowserCursor_g4_unguarded.cfg`、6 手） | AC7, AC14 |
| `DroppedChangesNothing` | TLA+ | 捨てた結果は一覧・選択・位置・ブラウザの開閉を何も変えない | 成り立つ | 守りを外した版なし | AC7, AC14 |
| `ReopenRestores` | TLA+ | 開くと、同じセッションで前に選んでいた行、無ければ近い行、セッションが新しければ 1 行目が選ばれる | 成り立つ | 守りを外した版なし | AC3, AC4, AC6 |
| `NoForeignChange` | TLA+ | 作り直しの結果は、それを呼んだブラウザ以外のブラウザを閉じないし作り直さない | 成り立つ | 破れる（`BrowserCursor_g1b_unguarded.cfg`、5 手） | AC8 |
| `SavedIsShown` | TLA+ | 今のセッションのブラウザが開いているあいだ、保存した位置はそのブラウザの今の選択と同じ | 成り立つ | 破れる（`BrowserCursor_g1b_unguarded_pos.cfg`、5 手） | AC9 |
| `SavedWhenClosed` | TLA+ | 今のセッションのブラウザが閉じているあいだ、保存した位置は閉じたときの選択のまま（リセット直後は無い） | 成り立つ | 破れる（`BrowserCursor_g1b_unguarded_writecurrent.cfg`、6 手） | AC10 |
| `KeyUnique` | Alloy | ある時点の一覧の中で、違う行は違うキーを持つ | 成り立つ | 反例が出る（`KeyUnique_g1_unguarded`・`KeyUnique_g3_unguarded`、`for 4`） | AC11, AC13 |
| `KeyStable` | Alloy | 作り直しの前後で、同じスレッド（根が消えたスレッドも）・同じ下書き・issue の行は同じキーを持つ | 成り立つ | 反例が出る（`KeyStable_g2_unguarded`、`for 4`） | AC12 |
| `KeyFaithful` | Alloy | 作り直しの前後で、キーが同じ行は同じスレッド・同じ下書き | 成り立つ | 守りを外した版なし | AC12 |

- G4 を外してもほかの性質は成り立つ（`BrowserCursor_g4_unguarded_all.cfg`）。G4 が支えるのは `ShowsLatest` だけ。
- `SavedWhenClosed` は、G1b と「捕まえた表に書く」の両方が守る。G1b だけを外しても、捕まえた表に書く限り破れない。今の `config.state` に書く実装でも、G1b があれば破れない（`BrowserCursor_writecurrent.cfg`）。そのため AC10 の基準のパッチは、G1b を外し、かつ今の `config.state` に書くものにする。

### 違反の手順・反例と扱い
- **KeepSelection（`BrowserCursor_g2_unguarded.cfg`、5 手）**
  1. B1 が開く。一覧 [k2, k1]、1 行目 k2 を選ぶ。
  2. R を押す（依頼 1。押した時点の選択は k2・1 行目）。
  3. 取得中にカーソルを 2 行目 k1 へ動かす（位置 k1・2 行目）。
  4. 依頼 1 の結果 [k1, k2] が届く（最新なので使われる）。守りが無いと押した時点の k2 を戻して 2 行目を選ぶ。届く直前の k1（1 行目）が選ばれるべきだった。
  - 扱い: 状態機械テストの列にする（AC15。キーの名前を入れ替えた同じ形）。
- **ShowsLatest（`BrowserCursor_g4_unguarded.cfg`、6 手）**
  1. B1 が開き、もう一度開いて B2 が開く。一覧 [k1]。
  2. B2 で R を押す（依頼 1）。
  3. もう一度 R を押す（依頼 2）。
  4. 依頼 1 の結果が先に、空の一覧で届く。守りが無いと使われ、「No comments found」で B2 が閉じる。依頼 2 が取得中なのに古い結果が効いた。空でない結果なら、一覧が古い結果で作り直される（AC14 の形）。
  - 扱い: 状態機械テストの列にする（AC14、AC7）。
- **NoForeignChange（`BrowserCursor_g1b_unguarded.cfg`、5 手）**
  1. B1 が開く。一覧 [k2]。
  2. もう一度開く。B1 は閉じ、B2 が開く。
  3. 閉じた B1 で refresh が起きる（閉じる前に送った返信の成功が `vim.schedule` で来た場合など。依頼の番号は B1 の最新）。
  4. B1 の結果が空の一覧で届く。守りが無いと `close_browser()` が今の B2 を閉じる。`config.reset_state()` を挟んで B2 を開いた形（AC8）でも同じく破れる（G4 の番号はブラウザごとなので止めない）。
  - 扱い: 状態機械テストの列にする（AC8）。
- **SavedIsShown（`BrowserCursor_g1b_unguarded_pos.cfg`、5 手）**
  1. B1 が開く。一覧 [k1]。
  2. もう一度開く。B1 は閉じ、B2 が開く。一覧 [k1]、位置 k1。
  3. 閉じた B1 で refresh が起きる。
  4. B1 の結果 [k2] が届く。守りが無いと B1 を作り直して k2 を選び、同じセッションの表に位置 k2 を書く。開いている B2 の選択は k1 のまま。
  - 扱い: 状態機械テストの列にする（AC9）。
- **SavedWhenClosed（`BrowserCursor_g1b_unguarded_writecurrent.cfg`、6 手。G1b を外し、作り直しが今の `config.state` に書く版）**
  1. B1 が開く。一覧 [k2]。
  2. もう一度開く。B1 は閉じ、B2 が開く。一覧 [k1]、位置 k1。
  3. 閉じた B1 で refresh が起きる。
  4. B2 を閉じる（閉じたときの選択は k1）。
  5. B1 の結果 [k2] が届き、位置 k2 を書く。次に開くと k1 でなく k2 に行く。
  - 扱い: AC10 の状態機械テストは、R → `config.reset_state()` → 結果が届く、の列にする（同じ守りの組み合わせで破れる）。
- **KeyUnique（`KeyUnique_g1_unguarded`、`for 4`）**
  - 形: 一覧に下書きの行が 2 つ。どちらも path P0・開始行 L1 で、終了行が違う（drafts のキーは別）。`path:開始行` をキーにすると 2 行が同じキーになる。
  - 扱い: この形をテストの入力にする（AC11）。
- **KeyUnique（`KeyUnique_g3_unguarded`、`for 4`）**
  - 形: issue の行と、drafts のキーが文字列 "issue" の下書きの行がある。接頭辞が無いと両方 "issue" になる（実際の drafts のキーは `:` を含むのでこの値は出ないが、接頭辞は書式に頼らない守り）。
  - 扱い: この形をテストの入力にする（AC13）。
- **KeyStable（`KeyStable_g2_unguarded`、`for 4`）**
  - 形: 根 C3 は前後とも消えている。前の一覧には C3 への返信 C1 だけ、後の一覧には C3 への返信 C2 だけ。スレッドのキーは前後とも C3 だが、`comments[1].id` は C1 から C2 に変わる。
  - 扱い: この形をテストの入力にする（AC12）。

## スコープ外
- 右上（スレッドのペイン）のスクロール・カーソル位置の保存（左の一覧で選んでいる行だけを覚える）。
- ブラウザを開いているあいだ並びを固定すること（並びは今までどおり新しい順。カーソルが見ていたスレッドを追う）。
- レビューのセッションをまたぐ保存（`:FudeReviewStop` で忘れる）、ディスクへの保存、Neovim の再起動をまたぐ保存。
- 下書きの行が送信されてスレッドになったとき、そのスレッドを追うこと（無くなった行として扱い、AC5 の行に置く）。
- 既存の挙動: `:FudeReviewStop` は開いている comment browser を閉じない。古いセッションのブラウザで `q` を押すと、`close_browser()` は今の `config.state.comment_browser` を閉じる。今回は変えない。

## 制約
- 保存する位置は `lua/fude/ui/comment_browser.lua` のモジュールの中の表（キーはブラウザを開いたときの `config.state` の表、弱い参照）に持つ。`config.reset_state()` で `config.state` が作り直されると、新しいセッションからは見えない（`:FudeReviewStop` で忘れる）。`config.state` にフィールドを足さないので、CLAUDE.md の State Dependencies の表は変えない。
- 行の同一性の判定（キーの組み立て・行の引き当て）は純粋関数にし（`build_*` / `find_*` の命名）、テストを書く。
- 一覧の並び（`last_ts` の新しい順）、表示の文言、キーマップは変えない。
- CLAUDE.md の Quality Rules（`make all`、テスト、`stylua`、README・`doc/fude.txt`・CLAUDE.md の Architecture の更新）に従う。

## 確認方法
- 固定のテスト: `make all`
- 受け入れ基準の「確かめる方法」のほかに、この開発で足すテスト・手で確かめること: `find_entry_index` の単体テスト（キーがある・無い・範囲外の fallback）。

## 未決事項
なし

## 変更履歴
承認後に変わった点。日付・何を・なぜ（判断の記録の番号）。

| 日付 | 変更 | 理由 |
|---|---|---|
| 2026-12-05 | AC5 の基準の文の末尾に「（既存の挙動）」を足した | D-008 |
| 2026-12-05 | 保存する位置を `config.state.comment_browser_position` からモジュールの中の弱い参照の表（キーは開いたときの `config.state`）に移した（制約・設計・AC10） | D-010 |
