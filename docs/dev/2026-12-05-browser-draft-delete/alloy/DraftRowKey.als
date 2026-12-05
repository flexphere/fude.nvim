-- comment browser の下書きの行が持つキー（Issue #251、PRD 2026-12-05-browser-draft-delete の AC11）
--
-- 写したコード:
--   - lua/fude/drafts.lua の make_draft_key / list_drafts:
--       キーは "<repo>:#<id>:<kind>[:<path>:<start>:<end> | :<comment_id>]" の文字列。
--       list_drafts は drafts.json の表（キーで引く表なので、キーは重ならない）を回り、
--       kind・path・start_line・end_line・comment_id をキーから読み戻す。
--   - lua/fude/comments/data.lua の merge_draft_entries:
--       reply/edit → コメント ID を含む行があれば matched（行は作らない）
--       issue      → PR 全体の行（type = "issue"）があれば matched
--       line/suggest → (path, start_line, end_line) が既存の行の範囲
--                      (path, start_line or line, line) にちょうど 1 つ合えば matched
--       matched でない line/suggest/issue の下書きから type = "draft" の行を 1 つずつ作る。
--   - PRD の制約（これから作る設計）: 行に list_drafts() の key をそのまま載せる。
--
-- 写し方:
--   - キーはアトム。部品（kind・path・範囲・comment_id）が同じなら同じ文字列なので同じアトム（KeyIsString）。
--   - 1 つの review target（repo と PR / ブランチ）の中だけを見る（list_drafts が prefix で絞る）。
--   - Key のアトムには、下書きの無いキー（drafts.json に無いキー）もありうる。
--   - 下書きの行のソート（last_ts）は形の性質に関係しないので写さない。
--
-- 性質（いずれもある時点のデータの形だけで決まる）:
--   - RowCarriesOwnKey: どの下書きの行も、それを作った下書きのキーを持つ。
--   - RowKeysDistinct: 下書きの行どうしでキーが重ならない。
--   - MatchedKeyNotOnRow: 既存の行に付いた（matched）下書きのキーは、どの下書きの行にも載らない。
-- 守りを外した版（<性質>_unguarded、expect 1）: 行の kind・path・line（範囲の始まりの行だけ）から
-- キーを作り直す（make_draft_key(kind, path, line, line) に当たるキー）。
module DraftRowKey

abstract sig Kind {}
one sig LineK, SuggestK, IssueK, ReplyK, EditK extends Kind {}

sig Path {}
sig CommentId {}

-- make_draft_key が作る文字列
sig Key {
  kind: one Kind,
  path: lone Path,
  sl: lone Int,
  el: lone Int,
  cid: lone CommentId
}

fact KeyShape {
  all k: Key {
    k.kind in LineK + SuggestK implies
      (one k.path and one k.sl and one k.el and no k.cid and k.sl > 0 and k.el >= k.sl)
    k.kind = IssueK implies (no k.path and no k.sl and no k.el and no k.cid)
    k.kind in ReplyK + EditK implies (no k.path and no k.sl and no k.el and one k.cid)
  }
}

-- 部品が同じキーは同じ文字列
fact KeyIsString {
  all disj k1, k2: Key |
    not (k1.kind = k2.kind and k1.path = k2.path and k1.sl = k2.sl and k1.el = k2.el and k1.cid = k2.cid)
}

-- list_drafts() の 1 件（drafts.json の表の 1 項目なので、キーは重ならない）
sig Draft { key: one Key }
fact DraftsKeyedByKey { all disj d1, d2: Draft | d1.key != d2.key }

-- build_comment_browser_entries の行（スレッドの行と PR 全体の行）
abstract sig Entry { comments: set CommentId }
sig ReviewEntry extends Entry {
  epath: one Path,
  eline: lone Int,   -- outdated で line を持たない行もある
  estart: lone Int   -- 複数行のときだけ
}
lone sig IssueEntry extends Entry {}

fact EntryShape {
  all e: ReviewEntry {
    some e.eline implies e.eline > 0
    some e.estart implies (some e.eline and e.estart > 0 and e.estart <= e.eline)
    some e.comments
  }
  -- 1 つのコメントは 1 つのスレッドにだけ属する
  all disj e1, e2: Entry | no e1.comments & e2.comments
}

-- by_path_range のキー（path, start_line or line, line）
fun rangeStart[e: ReviewEntry]: set Int { some e.estart => e.estart else e.eline }

pred matched[d: Draft] {
  let k = d.key {
    k.kind in ReplyK + EditK implies (some e: Entry | k.cid in e.comments)
    k.kind = IssueK implies some IssueEntry
    -- 同じ範囲の行が 2 つ以上あれば false（matched しない）
    k.kind in LineK + SuggestK implies
      (one e: ReviewEntry | some e.eline and e.epath = k.path and rangeStart[e] = k.sl and e.eline = k.el)
  }
}

-- merge_draft_entries が作る type = "draft" の行
sig DraftRow { src: one Draft }

fact RowsFromUnmatchedDrafts {
  -- 行は、matched でない line/suggest/issue の下書きから 1 つずつ
  src in DraftRow lone -> one Draft
  DraftRow.src = { d: Draft | d.key.kind in LineK + SuggestK + IssueK and not matched[d] }
}

-- 設計（守り）: 行に list_drafts() の key をそのまま載せる
fun rowKey[r: DraftRow]: set Key { r.src.key }

-- 守りを外した版: 行の kind・path・line（= start_line）からキーを作り直す
fun rebuiltKey[r: DraftRow]: set Key {
  let k = r.src.key |
    { x: Key | x.kind = k.kind and x.path = k.path and x.sl = k.sl and x.el = k.sl and no x.cid }
}

assert RowCarriesOwnKey { all r: DraftRow | rowKey[r] = r.src.key }
assert RowCarriesOwnKey_unguarded { all r: DraftRow | rebuiltKey[r] = r.src.key }

assert RowKeysDistinct { all disj r1, r2: DraftRow | no rowKey[r1] & rowKey[r2] }
assert RowKeysDistinct_unguarded {
  all disj r1, r2: DraftRow | no rebuiltKey[r1] & rebuiltKey[r2]
}

assert MatchedKeyNotOnRow { all d: Draft | matched[d] implies no r: DraftRow | d.key in rowKey[r] }
assert MatchedKeyNotOnRow_unguarded {
  all d: Draft | matched[d] implies no r: DraftRow | d.key in rebuiltKey[r]
}

check RowCarriesOwnKey for 4
check RowCarriesOwnKey_unguarded for 4 expect 1
check RowKeysDistinct for 4
check RowKeysDistinct_unguarded for 4 expect 1
check MatchedKeyNotOnRow for 4
check MatchedKeyNotOnRow_unguarded for 4 expect 1

-- 前提が空でないこと: 複数行の下書きの行と、既存のスレッドに付いた下書きが同時にある形がある。
run RangedRowAndMatchedDraft {
  some r: DraftRow | r.src.key.sl != r.src.key.el
  some d: Draft | d.key.kind in LineK + SuggestK and matched[d]
} for 4
