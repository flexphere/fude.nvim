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
sig Snap { present: set Comment, drows: set Draft, hasIssue: lone Yes }

-- resolve_thread_key（深さ 1: 親があればその親、消えていても親の ID）
fun tkey[c: Comment]: one Comment { some c.in_reply_to => c.in_reply_to else c }

abstract sig Row { at: one Snap }
sig RRow extends Row { root: one Comment }   -- type = "review"、thread_key = root.id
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

check KeyUnique for 4 but exactly 2 Snap, 8 Str, 8 Row
check KeyStable for 4 but exactly 2 Snap, 8 Str, 8 Row
check KeyFaithful for 4 but exactly 2 Snap, 8 Str, 8 Row
check KeyUnique_g1_unguarded for 4 but exactly 2 Snap, 8 Str, 8 Row expect 1
check KeyStable_g2_unguarded for 4 but exactly 2 Snap, 8 Str, 8 Row expect 1
check KeyUnique_g3_unguarded for 4 but exactly 2 Snap, 8 Str, 8 Row expect 1

-- 前提が空でないこと: 根が両方のスナップショットで消え、comments[1] が前後で変わるスレッドと、
-- 同じ path・開始行で終了行の違う下書き 2 つが 1 つの一覧にあり、issue の行もある形。
run Rich {
  some r1, r2: RRow | r1.at != r2.at and r1.root = r2.root and r1.root not in (r1.at.present + r2.at.present)
                      and first[r1] != first[r2]
  some s: Snap | some disj x, y: s.drows | x.path = y.path and x.start = y.start
  some IRow
} for 4 but exactly 2 Snap, 8 Str, 8 Row
