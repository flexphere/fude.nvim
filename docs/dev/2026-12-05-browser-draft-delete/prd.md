# PRD: comment browser から下書きを削除する

- 状態: 承認
- 承認日: 2026-12-05
- ブランチ: exp2/251-c
- PR:

## 目的
comment browser（`:FudeReviewListComments`）に並ぶ、まだ投稿していないローカルの下書きの行（一覧で `[draft]` と出る行。新しい行コメント・提案・PR コメントの下書き）は、今は `d` を押しても何も起きず、comment browser から消せない（Issue #251）。下書きを消すには、ファイルの該当行で入力を開き直して破棄するしかない。

うまくいったと言える状態:
- 下書きの行で `d` を押し、確認で Yes を選ぶと、その下書きが消え、一覧からその行がすぐに無くなり（件数の表示も合う。GitHub からの再取得を待たない）、diff の `draft` の印も消える。
- 確認で Yes 以外を選べば、何も消えない。
- 確認を待つあいだに一覧が作り直されても、消えるのは `d` を押した行の下書きだけで、別の下書きやコメントは消えない。
- 既存のスレッドの行の `d`（コメントの削除）は今までどおり。

## 利用者
fude.nvim でレビューする人（GitHub の PR レビュー・ローカルレビューの両方）。comment browser で書きかけの下書きを見返し、要らなくなったものを片付ける場面。

## 受け入れ基準
用語: 「下書きの行」= `comments/data.merge_draft_entries` が作る `type = "draft"` の行（kind が `line` / `suggest` / `issue`）。行はその下書きのキーを `draft_key` の欄に持つ。テストは AC1〜AC13・AC18・AC19 が `tests/fude/comment_browser_spec.lua`、AC14〜AC16 が `tests/fude/comments_spec.lua`。comment browser のテストは、断りがなければ GitHub のモード（`helpers.mock_gh` で gh を差し替え）で、下書きはそれぞれ別の本文にする。確認の選択は `vim.ui.select` をテストで差し替えて選ぶ。

| # | 基準 | 種類 | 確かめる方法 | 結果 | 根拠 |
|---|---|---|---|---|---|
| AC1 | リストのペイン（左）で `line` の下書きの行にカーソルを置いて `d` を押し、確認で `Yes` を選んだとき、その下書きが `drafts.get(<その下書きのキー>)` で nil になる | 自動 | `comment browser d on a draft row`「deletes a line draft from the list pane after Yes」 | 満たした | 同左（通過。mutate killed） |
| AC2 | スレッドのペイン（右上）で `issue` の下書きの行を選んだ状態で `d` を押し、確認で `Yes` を選んだとき、その下書きが `drafts.get(<その下書きのキー>)` で nil になる | 自動 | `comment browser d on a draft row`「deletes a PR comment draft from the thread pane after Yes」 | 満たした | 同左（通過。mutate killed） |
| AC3 | 下書きの行で `d` を押したとき、`vim.ui.select` が選択肢 `{ "Yes", "No" }`・prompt `Delete this draft?` で 1 回呼ばれる | 自動 | `comment browser d on a draft row`「asks Delete this draft? with Yes and No」 | 満たした | 同左（通過。mutate killed） |
| AC4 | 下書きの行で `d` を押し、確認で `No` を選んだとき、その下書きは `drafts.get` で元の本文のまま残る（設計の検証の `NoDeleteOnNo`） | 自動 | `comment browser d on a draft row`「keeps the draft when No is chosen」 | 満たした | 同左（通過。mutate killed） |
| AC5 | 下書きの行で `d` を押し、確認を選ばずに閉じた（`vim.ui.select` のコールバックが nil を受けた）とき、その下書きは `drafts.get` で元の本文のまま残る | 自動 | `comment browser d on a draft row`「keeps the draft when the confirmation is dismissed」 | 満たした | 同左（通過。mutate killed） |
| AC6 | 下書きが 2 件あり一覧に下書きの行が 2 行ある状態で、片方の行を `d` → `Yes` で消したとき、gh の応答を返す前に（`Yes` のコールバックが戻った時点で）、リストのペインのバッファの行数が 1 減り、どの行にも消した下書きの本文が出ない（設計の検証の `RowGoneOnYes`） | 自動 | `comment browser d on a draft row`「removes the deleted draft row from the list at once」（gh の応答は保留したまま確かめる） | 満たした | 同左（通過。mutate killed） |
| AC7 | `line` の下書きを持つファイルのバッファを開き、そのバッファに `ns_id` の extmark で virt_text に `draft` を含むものが 1 件ある状態で、その下書きの行を `d` → `Yes` で消したとき、そのバッファのその extmark が 0 件になる | 自動 | `comment browser d on a draft row`「clears the draft marker in the diff buffer」 | 満たした | 同左（通過。mutate killed） |
| AC8 | 下の入力欄に `issue` の下書きの本文が復元され、手を加えていない状態でその下書きの行を `d` → `Yes` で消したとき、下の入力欄が `{ "" }` になる（設計の検証の `NoResurrection`） | 自動 | `comment browser d on a draft row`「clears the restored draft from the input pane」 | 満たした | 同左（通過。mutate killed） |
| AC9 | 自分（`state.github_user`）の提出済みコメントのスレッドに `reply` の下書き（一覧で `✎draft`）が付いた行を選び、保留中のレビューが無い状態でスレッドのペインの `d` → `Yes` を選んだとき、`comments/sync.delete_comment` がそのコメントの ID で呼ばれる（既存の挙動） | 自動 | `comment browser d on a thread row`「deletes the comment on a thread row with a reply draft」 | 満たした | 同左（通過。mutate killed） |
| AC10 | AC9 と同じ場面で `d` → `Yes` を選んだとき、`reply` の下書きは `drafts.get` で元の本文のまま残る（既存の挙動） | 自動 | `comment browser d on a thread row`「keeps the reply draft when deleting the comment on a thread row」 | 満たした | 同左（通過。mutate killed） |
| AC11 | リストのペインでスレッドの行（下書きでない行）を選んで `d` を押したとき、`vim.ui.select`・`comments/sync.delete_comment`・`gh.delete_issue_comment` のどれも呼ばれず、`drafts.list_drafts()` の結果が押す前と同じになる（既存の挙動） | 自動 | `comment browser d on a thread row`「does nothing on a thread row in the list pane」 | 満たした | 同左（通過。mutate killed） |
| AC12 | （設計の検証から。順番の性質 `OnlyPressedDeleted`、`R` の手順）一覧が新しい順に line の下書き L1・L2 の行を持ち、カーソルが 2 行目（L2）にある状態で、`R` を押し（gh の応答は保留）→ L2 で `d` → 保留していた `R` の応答を、L1・L2 より新しい PR コメントを含めて返す（一覧の先頭に PR 全体の行が入り、カーソルの 2 行目が L1 になる）→ `Yes` の順に進めたとき、L1 は `drafts.get` で元の本文のまま残る（L2 は nil） | 自動 | `comment browser d on a draft row`「deletes only the pressed draft when the list is rebuilt by R before Yes」（状態機械テスト。各手のあとに「消えた下書きは d を押した行のものだけ」と「`sync.delete_comment`・`gh.delete_issue_comment` が呼ばれていない」を照らす） | 満たした | 同左（通過。mutate killed） |
| AC13 | （設計の検証から。順番の性質 `OnlyPressedDeleted`、送信の手順）一覧が新しい順に L1・L2・PR コメントの下書き I の行を持つ状態で、I の行から下の入力欄で PR コメントを送信し（gh の応答は保留）→ 2 行目（L2）で `d` → 送信と作り直しの応答を返す（一覧の 2 行目が L1 になる）→ `Yes` の順に進めたとき、L1 は `drafts.get` で元の本文のまま残る（L2 は nil） | 自動 | `comment browser d on a draft row`「deletes only the pressed draft when the list is rebuilt after a submit before Yes」（状態機械テスト。各手のあとに AC12 と同じことを照らす） | 満たした | 同左（通過。mutate killed） |
| AC14 | （設計の検証から。形の性質 `RowCarriesOwnKey`）既存の行が無く、下書きが `line`・path `P0`・L6-L7 の 1 件のとき、`merge_draft_entries` が作る下書きの行の `draft_key` が、その下書きの `key`（`...:line:P0:6:7`）と等しい | 自動 | `tests/fude/comments_spec.lua` `merge_draft_entries draft key`「carries the draft's own key for a ranged draft」 | 満たした | 同左（通過。mutate killed） |
| AC15 | （設計の検証から。形の性質 `RowKeysDistinct`）既存の行が無く、下書きが `line`・`P0`・L1-L7 と `line`・`P0`・L1-L1 の 2 件のとき、`merge_draft_entries` が作る 2 つの下書きの行の `draft_key` が異なり、それぞれの下書きの `key` と等しい | 自動 | `tests/fude/comments_spec.lua` `merge_draft_entries draft key`「gives drafts sharing a start line distinct keys」 | 満たした | 同左（通過。mutate killed） |
| AC16 | （設計の検証から。形の性質 `MatchedKeyNotOnRow`）既存のスレッドの行（path `P0`、`line = 1`、`start_line` なし、コメント `c0`）があり、下書きが `line`・`P0`・L1-L1、`line`・`P0`・L1-L7、`reply`・`comment_id = c0` の 3 件のとき、どの下書きの行の `draft_key` も、L1-L1 の下書きと `reply` の下書きの `key` にならない | 自動 | `tests/fude/comments_spec.lua` `merge_draft_entries draft key`「never puts a matched draft's key on a draft row」 | 満たした | 同左（通過。mutate killed） |
| AC17 | 実際の Neovim で、下書きの行で `d` を押すと確認が出て、`Yes` で行が一覧から消える | 手動 | GitHub の PR かローカルレビューで `:FudeReviewStart`（ローカルなら `:FudeReviewLocal`）→ ある行で `:FudeReviewComment` に本文を書き「Save draft & close」→ `:FudeReviewListComments` → リストで `[draft]` の行にカーソルを置き `d` → `Delete this draft?` が出る → `Yes` → 行が一覧から消え、ファイルのその行の `draft` の印も消えている | 未確認 | |
| AC18 | AC6 と同じ場面で `d` → `Yes` を選んだとき、gh の応答を返す前に、リストのペインの窓のタイトルが ` Threads (<残りの行数>) `（消す前より 1 少ない数）になる | 自動 | `comment browser d on a draft row`「updates the Threads count in the title at once」 | 満たした | 同左（通過。mutate killed） |
| AC19 | 下の入力欄に `issue` の下書きが復元され、その本文を書き換えた状態でその下書きの行で `d` を押したとき、`vim.ui.select` が呼ばれず、`drafts.get` で下書きが元の本文のまま残り、入力欄の本文も書き換えたまま残る | 自動 | `tests/fude/comment_browser_spec.lua` `comment browser d on a draft row`「refuses to delete a draft whose restored text was edited in the input pane」 | 満たした | 同左（通過。mutate killed） |

## 設計の検証
TLA+ と Alloy で検証した。仕様と出力は `docs/dev/2026-12-05-browser-draft-delete/tla/`（`BrowserDraftDelete.tla`、守りは定数 `GuardCapture`・`GuardConfirm`・`GuardLower`・`GuardSync`）と `docs/dev/2026-12-05-browser-draft-delete/alloy/`（`DraftRowKey.als`）にある。TLA+ の大きさ: 下書きのキー 3 つ（PR コメントの I、行の L1・L2）、スレッドの行 T、PR 全体のコメントの行 P（送信か他人の書き込みでできる）、`MaxClock = 8`（守りあり）/ `7`（守りを外した版）。Alloy の大きさ: `for 4`。

| 性質 | 道具 | 説明 | 結果 | 守りを外した版の結果 | 基準 |
|---|---|---|---|---|---|
| `OnlyPressedDeleted` | TLA+ | `Yes` は `d` を押した行の下書きだけを消し、その下書きがまだあれば必ず消す | 成り立つ | 破れる（`BrowserDraftDelete_unguarded_capture.cfg`、6 手） | AC12, AC13 |
| `NoOtherDraftDeleted` | TLA+ | `Yes` は、押した行と別の下書きを決して消さない | 成り立つ | 破れる（`BrowserDraftDelete_unguarded_capture_other.cfg`、6 手） | AC12, AC13 |
| `NoResurrection` | TLA+ | `d` → `Yes` で消した下書きの本文が、閉じるときの「Save draft」で下書きとして戻らない | 成り立つ | 破れる（`BrowserDraftDelete_unguarded_lower_sync.cfg`、4 手。入力欄を空にする守りだけを外した `_unguarded_lower.cfg` は破れない） | AC8 |
| `RowGoneOnYes` | TLA+ | `Yes` で消した下書きの行は、そのあとどの作り直しが届いても一覧に無い（閉じた・保存し直した場合を除く） | 成り立つ | 破れる（`BrowserDraftDelete_unguarded_sync.cfg`、3 手） | AC6, AC18 |
| `NoDeleteOnNo` | TLA+ | `No`（または閉じて nil）では、どの下書きも変わらない | 成り立つ | 破れる（`BrowserDraftDelete_unguarded_confirm.cfg`、3 手） | AC4, AC5 |
| `RowCarriesOwnKey` | Alloy | どの下書きの行も、それを作った下書きのキーを持つ | 成り立つ | 反例が出る（`RowCarriesOwnKey_unguarded`、`for 4`） | AC14 |
| `RowKeysDistinct` | Alloy | 下書きの行どうしでキーが重ならない | 成り立つ | 反例が出る（`RowKeysDistinct_unguarded`、`for 4`） | AC15 |
| `MatchedKeyNotOnRow` | Alloy | 既存の行に付いた下書きのキーは、どの下書きの行にも載らない | 成り立つ | 反例が出る（`MatchedKeyNotOnRow_unguarded`、`for 4`） | AC16 |

モデルの仮定: 確認が開いているあいだ利用者はカーソルを動かさず打たない（動くのは gh の応答・送信の完了・他人の PR コメントだけ）。送信は成功だけを扱う。`Yes` のその場の作り直しは、`refresh` のコールバックと同じ処理（`entries` の置き換え、行数での丸め、`update_right_panes`）をする。reply / edit の下書きは TLA+ には入れていない（Alloy には入れた）。

### 違反の手順・反例と扱い
- **NoOtherDraftDeleted / OnlyPressedDeleted（`R` の手順、7 手）**（TLA+。守り: `d` を押した時点でキーを捕まえる。外した版: `Yes` のコールバックで `current_entry()` を読み直す。モデル役が送信を外した写しで確かめた形）
  1. 一覧は `[T, L2, L1, I]`。 2. カーソルを 3 行目（L1）へ。 3. `R`（gh の応答は保留）。 4. 3 行目（L1）で `d`。 5. 誰かが PR コメントを書く（一番新しい）。 6. `R` の応答がそのコメントを含めて届く → 一覧は `[P, T, L2, L1]`、3 行目は L2 になる。 7. `Yes` → 外した版は L2 を消す（違反）。守りありの版は L1 を消し、L2 は残る。
  - 扱い: 状態機械テストの列にする（AC12。テストでは `[L1, L2]` の 2 行目で同じ形にする）。
- **NoOtherDraftDeleted（`BrowserDraftDelete_unguarded_capture_other.cfg`、6 手。送信の手順）**
  1. 一覧は `[I, L2, T, L1]`、カーソルは 1 行目（I）、下の入力欄に I の本文。 2. 下の入力欄から PR コメントを送信（gh の応答は保留）。 3. 1 行目（I）で `d`。 4. 送信が成功 → I が消え、作り直しが始まる。 5. 作り直しの応答 → 一覧は `[L2, T, L1]`、1 行目は L2 になる。 6. `Yes` → 外した版は L2 を消す（違反）。守りありの版は I を消そうとするだけで、L2 は残る。
  - 扱い: 状態機械テストの列にする（AC13 と同じ形の別の列。AC13 は 2 行目の L2 で `d` を押す形）。
- **OnlyPressedDeleted（`BrowserDraftDelete_unguarded_capture.cfg`、6 手）**
  1. 一覧は `[L2, T, L1, I]`、カーソルは 1 行目。 2. 誰かが PR コメントを書く。 3. `R`。 4. 1 行目（L2）で `d`。 5. `R` の応答 → 一覧は `[P, L2, T, L1]`、1 行目は P。 6. `Yes` → 外した版は P の行を読み、何も消さず、押した L2 が残る（違反）。
  - 扱い: AC12 の列で、押した下書きが消えることも照らす。
- **NoResurrection（`BrowserDraftDelete_unguarded_lower_sync.cfg`、4 手）**（守り: `Yes` で入力欄の手を加えていない消した下書きを空にする、と、その場の作り直し（`update_right_panes` が入力欄を今の行の下書き（消したので無い）で置き換える）。片方だけ外しても破れない）
  1. 一覧は `[I, T, L1, L2]`、カーソルは I、下の入力欄に I の本文（手を加えていない）。 2. I で `d`。 3. `Yes` → I が消える。外した版は一覧も入力欄もそのまま。 4. 下の入力欄で `q` →「Save draft」→ I が元の本文で戻る（違反）。
  - 扱い: AC8 のテストの場面にする。
- **RowGoneOnYes（`BrowserDraftDelete_unguarded_sync.cfg`、3 手）**（守り: `Yes` でその場で作り直す）
  1. 一覧は `[L2, T, L1, I]`。 2. 1 行目（L2）で `d`。 3. `Yes` → L2 は消えたが、外した版は作り直しの応答が届くまで L2 の行が残る（違反）。
  - 扱い: AC6・AC18 のテストの場面にする（gh の応答を保留したまま確かめる）。
- **NoDeleteOnNo（`BrowserDraftDelete_unguarded_confirm.cfg`、3 手）**（守り: `Yes` のときだけ消す）
  1. 一覧は `[L2, T, L1, I]`。 2. 1 行目（L2）で `d`。 3. `No` → 外した版は L2 を消す（違反）。
  - 扱い: AC4・AC5 のテストの場面にする。
- **RowCarriesOwnKey（`RowCarriesOwnKey_unguarded`、`for 4`）**（Alloy。守り: 行に `list_drafts()` の `key` をそのまま載せる。外した版: 行の kind・path・line（範囲の始まり）からキーを作り直す）
  - 形: 既存の行なし。下書きは `line`、path `P0`、L6-L7 の 1 件。作り直したキー `line:P0:6:6` は元のキー `line:P0:6:7` と違い、どの下書きにも当たらない。
  - 扱い: この形を AC14 のテストの入力にする。
- **RowKeysDistinct（`RowKeysDistinct_unguarded`、`for 4`）**（Alloy）
  - 形: 既存の行なし。下書きは `line`・`P0`・L1-L7 と `line`・`P0`・L1-L1。どちらも下書きの行になり、作り直したキーは両方 `line:P0:1:1` で重なる。
  - 扱い: この形を AC15 のテストの入力にする。
- **MatchedKeyNotOnRow（`MatchedKeyNotOnRow_unguarded`、`for 4`）**（Alloy）
  - 形: 既存のスレッドの行 1 つ（path `P0`、`line = 1`、`start_line` なし、コメント `c0`）。下書きは `line`・`P0`・L1-L1（スレッドに付く）、`line`・`P0`・L1-L7（下書きの行になる）、`reply`・`comment_id = c0`（スレッドに付く）。L1-L7 の行の作り直したキー `line:P0:1:1` が、スレッドに付いた下書きのキーになる。
  - 扱い: この形を AC16 のテストの入力にする。

## スコープ外
- 既存のスレッドの行・PR 全体の行に付いた下書き（`✎draft` の印。`reply` / `edit` / PR コメントの下書き）の削除。それらの行の `d` は今どおりコメントを削除する。
- リストのペインの下書きでない行での `d`（コメントの削除をリストから行うこと）。
- 複数の下書きをまとめて消すこと、消した下書きを元に戻すこと。
- 編集中（`e`）に一覧が作り直されたとき（`R`・送信後・下書きの削除）に編集の状態（mode と `edit_target`）が失われ、`<CR>` で新しい返信として投稿されうる問題（以前からある。別 Issue で扱う）。
- `:FudeReviewSubmit` の本文（`review`）・PR 作成 / 編集（`pr_create` / `pr_edit`）の下書き（comment browser に出ない）。

## 制約
- 消す前に必ず `Delete this draft?`（`Yes` / `No`）で確かめ、`Yes` のときだけ消す。
- 下書きの保存先は `drafts.lua`（`drafts.json`）のまま。消すのは `drafts.remove(key)` を通す。
- 消す下書きは、`d` を押した時点の行が持つ下書きのキーで決める（確認に答えるまでに一覧が作り直されても変わらない）。キーは `drafts.list_drafts()` の `key` をそのまま行の `draft_key` に載せ、`path` / `line` から作り直さない（行は範囲の始まりの行しか持たない）。
- 既存のスレッドの行の `d`（コメント削除の流れ、保留中のレビューがあるときの止め方）を変えない。
- GitHub に何も送らない（下書きはローカルだけのもの）。
- `Yes` で下の入力欄を空にするのは、入力欄の対象が消した下書きで、復元したまま手を加えていないときだけ。打ち直した本文は残す（閉じるときに新しい本文として保存できる）。その場の作り直しが `update_right_panes` で入力欄を置き換えることで満たしてもよい。
- 下の入力欄の対象が `d` を押した行の下書きで、入力欄の本文に手が加わっているときは、`d` は確認を出さずに WARN（入力欄に未送信の本文があるので、送信するか閉じてから消す、の趣旨）で拒み、何も消さない。
- `Yes` で消したら、GitHub からの再取得（`fetch_issue_comments`）を待たずに、手元のデータ（今のコメント・PR 全体のコメントと `drafts.list_drafts()`）で一覧をその場で作り直し、行と件数（窓のタイトル ` Threads (<n>) `）をすぐに合わせる。GitHub からの再取得は、してもしなくてもよい（するなら、その結果でもう一度作り直す）。
- CLAUDE.md の規則: 純粋な関数はテストを足す、`make all` が通る、`README.md`・`doc/fude.txt`・`CLAUDE.md` の Architecture（`ui/comment_browser.lua`、`drafts.lua`、`comments/data.lua` の記述）を更新する。
- 関係するモジュール: `lua/fude/ui/comment_browser.lua`（`d` の割り当て、`refresh`、下の入力欄）、`lua/fude/comments/data.lua`（`merge_draft_entries`）、`lua/fude/drafts.lua`（`remove`・`list_drafts`）、`lua/fude/ui/extmarks.lua`（`draft` の印）。

## 確認方法
- 固定のテスト: `make all`
- 受け入れ基準の「確かめる方法」のほかに、この開発で足すテスト・手で確かめること: なし

## 未決事項
なし

## 変更履歴
承認後に変わった点。日付・何を・なぜ（判断の記録の番号）。

| 日付 | 変更 | 理由 |
|---|---|---|
| 2026-12-05 | 制約に「入力欄の対象が押した行の下書きで本文に手が加わっているときは d を WARN で拒む」を足し、AC19 を追加 | D-010（レビュー 1 周目の MUST R1-1） |
| 2026-12-05 | スコープ外に「編集中に一覧が作り直されると編集の状態が失われる問題（以前から）」を追加 | D-011（レビュー 1 周目の SHOULD R1-4） |
