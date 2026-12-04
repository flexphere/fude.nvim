-- comment browser の一覧の行のキー（Issue #337 の設計の build_entry_key）
--
-- 写したもの:
--   - lua/fude/comments/data.lua resolve_thread_key（561-573）と build_comment_browser_entries
--     （583-730）: レビューの行はスレッドごとに 1 行。スレッドのキー thread_key は根の ID
--     （根が消えていればその消えた親の ID）。行の comments は根が先頭、残りは古い順（724 行より前の sort）。
--   - merge_draft_entries（862-931）: どのスレッドにも当たらない line/suggest の下書きが draft の行になる。
--     行には line = start_line だけが入る。draft_key = drafts.list_drafts() の key
--     （drafts.make_draft_key: repo・PR・種類・path・開始行・終了行）。
--   - type = "issue" の行は一覧に高々 1 行。
--   - 設計のキー: review → "review:" .. thread_key、issue → "issue"、draft → "draft:" .. draft_key。
--     キーは (接頭辞, 値) の組で表す（文字列の連結は接頭辞がコロンで終わる限り組と同じに区別できる）。
--
-- 前提（コードと GitHub の形から）:
--   - GitHub のレビューの返信は根を in_reply_to にする（返信への返信は無い）ので、深さは 1。
--   - 一覧に入るコメントはスナップショットの present（位置の無い返信が入る・入らないの違いは扱わない）。
--   - 文字列の値（コメントの ID、下書きのキー、"issue"）は 1 つの Str の空間から取る。値の書式
--     （GitHub の ID は数、ローカルは UUID、下書きのキーはコロンを含む）による区別は仮定しない。
--   - 下書きはすべて line/suggest の同じ種類（issue の下書きは PR に高々 1 つでキーも 1 つ）。
--   - 2 つのスナップショットは作り直しの前と後。コメントの追加・削除（根を含む）、下書きの増減は自由。
--
-- 守り（外した版は <性質>_unguarded と expect 1）:
--   (g1) 下書きのキーに drafts のキーを使う（外すと (draft, path, 開始行)）
--   (g2) スレッドのキーに解決した根を使う（外すと comments[1].id）
--   (g3) 種類ごとの接頭辞（外すと値だけ。issue の行は "issue" という値）
module RowKey

open util/ordering[Comment] as Age   -- 作成の古い順（created_at、同じなら id。全順序）

sig Str {}
one sig IssueStr extends Str {}      -- 文字列 "issue"
sig Path {}
sig Line {}
sig Thread {}

sig Comment { id: one Str, in_reply_to: lone Comment }
sig Draft { dk: one Str, path: one Path, start: one Line, finish: one Line }

fact IdsUnique { all disj c1, c2: Comment | c1.id != c2.id }
fact Depth1 { no in_reply_to.in_reply_to }
fact DraftKeysUnique {
  all disj d1, d2: Draft | d1.dk != d2.dk
  -- drafts.json のキーは (path, 開始行, 終了行) で決まる: 同じ組の下書きは 1 つ
  all disj d1, d2: Draft | not (d1.path = d2.path and d1.start = d2.start and d1.finish = d2.finish)
}

one sig Yes {}
abstract sig Snap { present: set Comment, drows: set Draft, hasIssue: lone Yes }
one sig Old, New extends Snap {}   -- 作り直しの前（コールバックの時点の browser.entries）と後

-- resolve_thread_key（深さ 1: 親があればその親、消えていても親の ID）
fun tkey[c: Comment]: one Comment { some c.in_reply_to => c.in_reply_to else c }

abstract sig Row { at: one Snap }
sig RRow extends Row {               -- type = "review"、thread_key = root.id
  root: one Comment,
  thread: one Thread,                 -- 本当のスレッド（pending の作り直しで root が変わっても同じ）
  hpath: one Path, hstart: one Line, hline: one Line  -- 手がかり: path・start_line or line・line
}
sig DRow extends Row { d: one Draft }         -- type = "draft"
sig IRow extends Row {}                       -- type = "issue"

fact RowsAreBuilt {
  all r: RRow | some c: r.at.present | tkey[c] = r.root
  all s: Snap, c: s.present | one r: RRow | r.at = s and r.root = tkey[c]
  all r: DRow | r.d in r.at.drows
  all s: Snap, x: s.drows | one r: DRow | r.at = s and r.d = x
  all s: Snap | (some s.hasIssue) <=> (some r: IRow | r.at = s)
  all s: Snap | lone r: IRow | r.at = s
}

-- 行の comments[1]: 根が present なら根、無ければ present のうち一番古いもの
fun members[r: RRow]: set Comment { { c: r.at.present | tkey[c] = r.root } }
fun first[r: RRow]: one Comment { r.root in r.at.present => r.root else Age/min[members[r]] }

-- 同じ行（作り直しの前後で同じスレッド・同じ下書き・どちらも issue の行）
pred sameRow[r1, r2: Row] {
  (r1 in RRow and r2 in RRow and r1.root = r2.root) or
  (r1 in DRow and r2 in DRow and r1.d = r2.d) or
  (r1 in IRow and r2 in IRow)
}

-- 設計のキー: (接頭辞, 値)
pred sameKey[r1, r2: Row] {
  (r1 in RRow and r2 in RRow and r1.root.id = r2.root.id) or
  (r1 in DRow and r2 in DRow and r1.d.dk = r2.d.dk) or
  (r1 in IRow and r2 in IRow)
}
-- (g1) を外す: 下書きは (draft, path, 開始行)
pred sameKeyG1[r1, r2: Row] {
  (r1 in RRow and r2 in RRow and r1.root.id = r2.root.id) or
  (r1 in DRow and r2 in DRow and r1.d.path = r2.d.path and r1.d.start = r2.d.start) or
  (r1 in IRow and r2 in IRow)
}
-- (g2) を外す: スレッドは comments[1].id
pred sameKeyG2[r1, r2: Row] {
  (r1 in RRow and r2 in RRow and first[r1].id = first[r2].id) or
  (r1 in DRow and r2 in DRow and r1.d.dk = r2.d.dk) or
  (r1 in IRow and r2 in IRow)
}
-- (g3) を外す: 接頭辞なしの値だけ
fun val[r: Row]: one Str { r in RRow => r.root.id else (r in DRow => r.d.dk else IssueStr) }
pred sameKeyG3[r1, r2: Row] { val[r1] = val[r2] }

-- ある時点の一覧の中で、違う行は違うキーを持つ。
assert KeyUnique { all disj r1, r2: Row | r1.at = r2.at implies not sameKey[r1, r2] }
-- 作り直しの前後で、同じスレッド（根が消えたスレッドも）・同じ下書き・issue の行は同じキーを持つ。
assert KeyStable { all r1, r2: Row | sameRow[r1, r2] implies sameKey[r1, r2] }
-- 作り直しの前後で、キーが同じ行は同じスレッド・同じ下書き（別の行に移らない）。
assert KeyFaithful { all r1, r2: Row | sameKey[r1, r2] implies sameRow[r1, r2] }

assert KeyUnique_g1_unguarded { all disj r1, r2: Row | r1.at = r2.at implies not sameKeyG1[r1, r2] }
assert KeyStable_g2_unguarded { all r1, r2: Row | sameRow[r1, r2] implies sameKeyG2[r1, r2] }
assert KeyUnique_g3_unguarded { all disj r1, r2: Row | r1.at = r2.at implies not sameKeyG3[r1, r2] }

check KeyUnique for 4 but 8 Str, 8 Row
check KeyStable for 4 but 8 Str, 8 Row
check KeyFaithful for 4 but 8 Str, 8 Row
check KeyUnique_g1_unguarded for 4 but 8 Str, 8 Row expect 1
check KeyStable_g2_unguarded for 4 but 8 Str, 8 Row expect 1
check KeyUnique_g3_unguarded for 4 but 8 Str, 8 Row expect 1

-- 前提が空でないこと: 根が両方のスナップショットで消え、comments[1] が前後で変わるスレッドと、
-- 同じ path・開始行で終了行の違う下書き 2 つが 1 つの一覧にあり、issue の行もある形。
run Rich {
  some r1, r2: RRow | r1.at != r2.at and r1.root = r2.root and r1.root not in (r1.at.present + r2.at.present)
                      and first[r1] != first[r2]
  some s: Snap | some disj x, y: s.drows | x.path = y.path and x.start = y.start
  some IRow
} for 4 but 8 Str, 8 Row

-- ===== 作り直されたスレッドの引き当て（PRD 改訂 3、find_recreated_entry_index） =====
-- キーで見つからず、届く直前に選んでいた行（Sel.row、Old にあるレビューの行）がレビューの
-- スレッドのとき、手がかり（path・start_line or line・line）が同じで、キーが Old に無いレビューの
-- スレッドの行（type = "review"、PRD 改訂 4）が New にちょうど 1 つあれば、その行を選ぶ。それ以外は元の行番号に落ちる（pick は空）。
-- 前提: 1 つの一覧の中で 1 スレッド 1 行。同じ根の行は同じスレッド（根が同じなら作り直しではない）。
-- 下書きの行の手がかりは (path, 開始行, 開始行)（行には line = start_line だけが入る）、issue の行には無い。
fact Threads {
  all disj r1, r2: RRow | r1.at = r2.at implies r1.thread != r2.thread
  all r1, r2: RRow | r1.root = r2.root implies r1.thread = r2.thread
}

lone sig Sel { row: one RRow }
fact { Sel.row.at = Old }

fun hp[r: Row]: lone Path { r in RRow => r.hpath else (r in DRow => r.d.path else none) }
fun hs[r: Row]: lone Line { r in RRow => r.hstart else (r in DRow => r.d.start else none) }
fun hl[r: Row]: lone Line { r in RRow => r.hline else (r in DRow => r.d.start else none) }
pred sameHint[r1, r2: Row] { some hp[r1] and hp[r1] = hp[r2] and hs[r1] = hs[r2] and hl[r1] = hl[r2] }

pred keyIn[r: Row, s: Snap] { some r2: Row | r2.at = s and sameKey[r, r2] }
pred notFound { some Sel and not keyIn[Sel.row, New] }

fun cands: set Row { { r: RRow | r.at = New and sameHint[r, Sel.row] and not keyIn[r, Old] } }
fun pick: set Row { (notFound and one cands) => cands else none }

-- 守りを外した版: 「キーが Old に無い」を外す
fun candsAny: set Row { { r: RRow | r.at = New and sameHint[r, Sel.row] } }
fun pickAnyKey: set Row { (notFound and one candsAny) => candsAny else none }
-- 守りを外した版: 「ちょうど 1 つ」を外す
fun pickMany: set Row { notFound => cands else none }
-- 守りを外した版: 「type = "review"」を外す（手がかりのある下書きの行も候補）
fun candsAnyType: set Row { { r: Row | r.at = New and sameHint[r, Sel.row] and not keyIn[r, Old] } }
fun pickAnyType: set Row { (notFound and one candsAnyType) => candsAnyType else none }

-- 2 段目で選ぶ行は高々 1 つで、作り直しの前の一覧に無かったキーの行。さらに、選んでいたスレッドが本当に
-- 消え、同じ手がかりの別のスレッドが作り直しの前から一覧にあるとき、その別のスレッドは選ばれない（AC19）。
pred recreatedPicksNew[pk: set Row] {
  lone pk
  all r: pk | not keyIn[r, Old]
  all x: RRow | (x.at = New and x.thread != Sel.row.thread and sameHint[x, Sel.row] and keyIn[x, Old]
                 and no (RRow & at.New & thread.(Sel.row.thread))) implies x not in pk
}
assert RecreatedPicksNew { recreatedPicksNew[pick] }
assert RecreatedPicksNew_unguarded { recreatedPicksNew[pickAnyKey] }
assert RecreatedPicksNew_one_unguarded { recreatedPicksNew[pickMany] }

-- AC19 の部分だけ: 選んでいたスレッドが本当に消え、同じ手がかりのレビューのスレッド X が作り直しの前から
-- 一覧にあるとき、X は選ばれない（守りを外した版の反例がレビューのスレッドになるように分けたもの）。
pred existingThreadNotPicked[pk: set Row] {
  all x: RRow | (x.at = New and x.thread != Sel.row.thread and sameHint[x, Sel.row] and keyIn[x, Old]
                 and no (RRow & at.New & thread.(Sel.row.thread))) implies x not in pk
}
assert ExistingThreadNotPicked { existingThreadNotPicked[pick] }
assert ExistingThreadNotPicked_unguarded { existingThreadNotPicked[pickAnyKey] }

-- 作り直されたスレッド（同じスレッド・新しいキー・同じ手がかり）がほかの候補なしにあれば、それが選ばれる（AC18）。
assert RecreatedFound {
  all r: RRow | (notFound and r.at = New and r.thread = Sel.row.thread and r in cands and one cands)
                implies pick = r
}

-- 2 段目で選ばれる行はいつもレビューのスレッドの行（下書きの行・issue の行は選ばれない）。
assert PickedIsReview { all r: pick | r in RRow }
assert PickedIsReview_unguarded { all r: pickAnyType | r in RRow }

-- 参考（PRD の性質ではない。スコープ外の場合）: 選ばれる行はいつも選んでいたのと同じスレッドか。破れる。
assert PickedIsSameThread { all r: pick | r in RRow and r.thread = Sel.row.thread }
-- 「レビューのスレッドが消え、同じ場所に新しいスレッドが現れる」形だけか（破れる。反例: 選んでいた
-- スレッドは作り直されて手がかりが変わり、元の場所に別の新しいスレッドが現れる）。
assert OtherThreadOnlyWhenVanished {
  all r: pick | r.thread != Sel.row.thread implies
    (r in RRow and no (RRow & at.New & thread.(Sel.row.thread)) and not keyIn[r, Old] and sameHint[r, Sel.row])
}
-- 反例の形の正確な範囲: 別のスレッドが選ばれるのは、選んでいたスレッドが同じ手がかりで New に無い
-- （消えた、または作り直されて手がかりが変わった）とき、前の一覧に無いキーのレビューの行が同じ手がかりに
-- 1 つだけあるときに限る。
assert OtherThreadOnlyWhenNotAtSamePlace {
  all r: pick | r.thread != Sel.row.thread implies
    (r in RRow and not keyIn[r, Old] and sameHint[r, Sel.row]
     and no x: RRow & at.New & thread.(Sel.row.thread) | sameHint[x, Sel.row])
}

check RecreatedPicksNew for 4 but 8 Str, 8 Row
check RecreatedPicksNew_unguarded for 4 but 8 Str, 8 Row expect 1
check RecreatedPicksNew_one_unguarded for 4 but 8 Str, 8 Row expect 1
check ExistingThreadNotPicked for 4 but 8 Str, 8 Row
check ExistingThreadNotPicked_unguarded for 4 but 8 Str, 8 Row expect 1
check RecreatedFound for 4 but 8 Str, 8 Row
check PickedIsReview for 4 but 8 Str, 8 Row
check PickedIsReview_unguarded for 4 but 8 Str, 8 Row expect 1
check PickedIsSameThread for 4 but 8 Str, 8 Row
check OtherThreadOnlyWhenVanished for 4 but 8 Str, 8 Row
check OtherThreadOnlyWhenNotAtSamePlace for 4 but 8 Str, 8 Row

-- 前提が空でないこと: AC18 の形（pending の作り直しで根が変わったスレッドが選ばれる）。
run AC18Shape {
  some r: RRow | r.at = New and r.thread = Sel.row.thread and r.root != Sel.row.root and pick = r
  some x: RRow | x.at = Old and x != Sel.row
} for 4 but 8 Str, 8 Row
-- 前提が空でないこと: AC19 の形（選んでいたスレッドが消え、同じ手がかりの既存のスレッドが残る）。
run AC19Shape {
  notFound
  no (RRow & at.New & thread.(Sel.row.thread))
  some x: RRow | x.at = New and sameHint[x, Sel.row] and keyIn[x, Old]
} for 4 but 8 Str, 8 Row
