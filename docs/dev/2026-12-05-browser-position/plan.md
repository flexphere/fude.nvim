# comment browser の見ていたスレッドを保つ (Issue #337)

## 目的

`:FudeReviewListComments` の comment browser でスレッドを 1 つずつ見ていくとき、
返信・編集・削除・`R` のリフレッシュのあとも、閉じて開き直したあとも、
見ていたスレッドの位置から続けられるようにする。

今は、左のリストのカーソルを「行番号（index）」で覚えている。リストは最終更新時刻の
新しい順なので、返信したスレッドは先頭へ移り、リフレッシュ後の同じ行には別のスレッドが来る。
開き直すと常に 1 行目から始まる。

## 振る舞い

1. エントリには、リフレッシュをまたいで変わらない識別子（キー）を持たせる。
   - review スレッド: `review:<スレッドのキー>`。スレッドのキーは `build_comment_browser_entries` が
     グループ分けに使う root の ID（root が消えていれば、返信が指す消えた親の ID）。
     返信が増えても root が消えても変わらない。ID が無いコメントのスレッドはキーなし。
   - PR レベルのエントリ: `issue`（1 つしかない）。
   - draft の行: `draft:<drafts.json のキー>`。
2. リフレッシュの応答が届いたら、その時点（応答の callback の中、描き直す直前）で選ばれている
   エントリのキーを読み、新しいリストで同じキーのエントリを選ぶ。送信した時点の選択は使わない
   （通信中にユーザーがカーソルを動かしたら、動かした先を保つ）。
3. 同じキーが新しいリストに無いとき（スレッドが消えた、pending コメントの編集で ID が変わった、
   draft が投稿されて review スレッドになった）:
   - review スレッドだったなら、同じ `path` と行範囲（`start_line`〜`line`）の review エントリが
     新しいリストにちょうど 1 つあればそれを選ぶ（pending review の同期はコメントを作り直すので ID が変わる）。
   - それも無ければ、これまでどおり前の index を新しいリストの範囲に丸めた行を選ぶ。
4. browser を閉じたとき（`q`、`<CR>` でファイルへ移る、ウィンドウを閉じる、commit scope に入って
   閉じられる、のどれでも）、そのとき選んでいたエントリの位置（キー、場所、index）を
   `config.state.comment_browser_position` に保存する。
5. browser を開くとき、保存した位置があれば 2・3 と同じ探し方でエントリを選び、そのスレッドを
   右のペインに表示してカーソルをその行に置く。無ければ 1 行目。
6. 保存はレビューのセッション内だけ。`:FudeReviewStop` の `reset_state()` で消える
   （別の PR・別のセッションのスレッドを指さない）。ディスクには保存しない。
7. 閉じたあとに届いた古いリフレッシュの応答、別のセッションの browser は、保存した位置を変えない。

## 非同期の入口の一覧

| 入口 | 起きること | 応答前に閉じた | stop | stop → start | 同じ要求が重なった | 取得中にユーザーが動かした |
|---|---|---|---|---|---|---|
| `open()` の `fetch_issue_comments` の応答 | browser を作り、保存した位置を選ぶ | （まだ開いていない） | 応答を捨てる（開かない。G5） | 応答を捨てる（開かない。G5） | 既存の動き（2 つ開く→後の方が前を閉じる。前の方の close で位置を保存） | 該当なし |
| `refresh()` の `fetch_issue_comments` の応答（`R`、返信・編集・削除・PR コメント投稿の成功後） | 新しいエントリで描き直し、選択をキーで引き継ぐ | 何もしない（閉じた browser を描き直さない・保存した位置を変えない） | 古い browser は state から外れており、保存した位置に触れない | 新しいセッションの位置に触れない | 後に届いた方が描き直す。どちらも描き直す直前の選択を引き継ぐ | 動かした先のスレッドを保つ |
| 左ペインの `CursorMoved` | 選択（index）を変える | ― | ― | ― | ― | ― |
| browser を閉じる（`q`、`<CR>`、WinClosed、`M.close()`） | 選んでいたエントリの位置を保存する | ― | 古いセッションの browser の close は新しい state に書かない | 同左 | 2 回目の close は何もしない | ― |
| `:FudeReviewStop`（`reset_state()`） | 保存した位置を消す | ― | ― | ― | ― | ― |

## 設計の検証

TLA+ で、refresh の応答・カーソル移動・close・reopen・stop/start の順番の組み合わせを検査する。
（Alloy は使わない: キーは `build_comment_browser_entries` がグループ分けに使う表のキーそのもので、
1 つのリストの中で重ならない。root が消えたときに割れないことは `resolve_thread_key` の既存の性質。）

### 結果（TLA+、`tla/BrowserPosition.tla`、所要 約 16 分）

| 性質 | 種類 | 内容 | 守りを残した設計 |
|---|---|---|---|
| KeepSelectionOnRefresh | invariant | refresh の応答のあと、描き直す直前に選んでいたスレッドがまだあればそれが選ばれている | holds |
| SavedIsSelectionAtClose | invariant | 閉じたときに保存した位置は、そのとき選んでいたスレッド | holds |
| ReopenRestores | invariant | 開き直したら、保存したスレッドがまだあればそれが選ばれている | holds |
| NoStaleSaved | invariant | 保存した位置は前のセッションのスレッドを指さない | **violated（6 手）→ 設計を直した（守り 5）。直した版で holds** |
| StaleResponseHarmless | action | 閉じた browser への古い応答は、開いている browser と保存した位置を変えない | holds |

最初の設計で破れた道筋: Start → `:FudeReviewListComments`（応答待ち）→ `:FudeReviewStop` →
open の応答が届き、新しい state に前のセッションのスレッドを持つ browser ができる → `q` で閉じると
新しい state に前のセッションのキーが保存される。

### 守り（それぞれ外した版で反例が出ることを確かめた）

| 守り | 外した版の反例 | テストにする場面 |
|---|---|---|
| G1 選択をキーで引き継ぐ（index を丸めない） | 開いて A を選ぶ → B に返信が付き [B, A] に → R → B が選ばれる（7 手）／開き直しで index 1 の B が選ばれる（8 手） | 返信で並びが替わったあと refresh しても A のまま／閉じて開き直すと A |
| G2 引き継ぐ選択は応答の callback で読む | R → 通信中に B へ動かす → 応答で A に戻る（7 手） | refresh の応答を止めておき、カーソルを動かしてから応答を流すと動かした先のまま |
| G3 閉じた browser への refresh の応答は何もしない（空の結果でも別の browser を閉じない） | browser 1 で R（空の結果）→ 開き直して browser 2 → 古い応答が browser 2 を閉じる（10 手） | 応答を止めて閉じ・開き直し、古い応答を流しても新しい browser は開いたまま・保存した位置は変わらない |
| G4 保存は閉じた browser がその時点の `config.state.comment_browser` のときだけ。`close_browser` は自分の browser を閉じる | Start → 開く → Stop → 残った browser を閉じると新しい state に保存（7 手） | stop のあとに残った browser を閉じても `comment_browser_position` は nil |
| G5（追加）`open()` の応答が届いたとき `config.state` が要求時と違えば何もしない | 上の NoStaleSaved の 6 手 | open の応答を止めて stop（→ start）してから流すと browser は開かない |

## 実装方針

- `comments/data.lua`
  - `build_comment_browser_entries`: review エントリに `thread_key`（グループのキー。数値か文字列のときだけ）を足す。
  - `merge_draft_entries`: draft の行に `draft_key = d.key` を足す。
- `ui/comment_browser.lua`（pure を export）
  - `find_entry_key(entry)` → `review:<thread_key>` / `issue` / `draft:<draft_key>` / nil
  - `build_entry_position(entries, idx)` → `{ key, kind, path, start_line, line, index }` / nil
  - `find_position_index(entries, position)` → キー一致 → （review）同じ path・行範囲の review エントリがちょうど 1 つ →
    （issue の draft 行）`issue` エントリ → 前の index を丸めた行。空のリストでは nil。
  - `close_browser(browser?)`: 渡された browser（省略時 `config.state.comment_browser`）を閉じる。その browser が
    `config.state.comment_browser` のときだけ位置を `config.state.comment_browser_position` に保存して nil にする（G4）。
  - `create_browser`: 保存した位置を `find_position_index` で引いて選び、カーソルを置く（G1）。
  - `refresh` の callback: 先頭で `browser.closing` なら何もしない（G3）。描き直す直前の選択から position を作り（G2）、
    新しいリストで `find_position_index`（G1）。空なら自分の browser を閉じる。
  - `M.open`: `local captured = config.state`、callback の先頭で `config.state ~= captured` なら何もしない（G5）。
- `config.lua`: `comment_browser_position = nil` を state と `reset_state()` に足す。

## 影響分析

- 呼び出し元: `close_browser` は comment_browser.lua の中だけ（`M.close` は `ui.close_comment_ui` から）。
  `build_comment_browser_entries` / `merge_draft_entries` は comment_browser.lua だけ。フィールドを足すだけで既存の形は変えない。
- 影響を受ける機能: comment browser の選択（open・refresh・返信・編集・削除・PR コメント投稿の後）、閉じる経路すべて、
  commit scope 入りの `M.close()`。
- エッジケース: 空のリスト、保存した位置のスレッドが消えた、ID の無いコメント、pending の再作成で ID が変わる、
  draft の行が投稿されて消える、stop をまたぐ応答・閉じたあとの応答。
- 過去レビュー知見: PR #282（復元先は完了 callback の中で読む → G2）、PR #290（モジュール内ガードと stop/start → 位置は
  `config.state` に置き reset_state で消える）、PR #281（開いたままの UI と state）、PR #348（新フィールドは作る関数の返り値で検証）。

## テスト方針

- pure: `find_entry_key`、`build_entry_position`、`find_position_index`（キー一致、場所の一意一致、場所が 2 つで丸め、
  issue draft → issue、空リスト、nil の position）、`build_comment_browser_entries` の `thread_key`（root 削除後も同じ）、
  `merge_draft_entries` の `draft_key`。
- 結合（`tests/fude/comment_browser_spec.lua`）: G1〜G5 の表の場面。それぞれ守りを外したパッチで落ちることを確かめる。

## ドキュメント

- `doc/fude.txt` の `:FudeReviewListComments`、`README.md` のコマンド表、`CLAUDE.md` の `ui/comment_browser.lua` と
  `comments/data.lua` の説明、State Dependencies 表に `comment_browser_position`（W/R: ui/comment_browser）。
