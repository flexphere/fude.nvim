-- 例のモデル: レビューのスレッドの根の決め方（/develop-v2 の Alloy の手順の見本）
--
-- 写したコード: lua/fude/comments/data.lua の resolve_thread_key
-- （build_comment_browser_entries が使う）。コメントから in_reply_to_id をたどって根を決め、
-- 親が見つからない（GitHub で消えた）ときは、その親の ID をスレッドのキーにする。
--
-- 写し方:
--   - コメントの ID はアトムそのもので表す（by_id の表引きは「消えていない」ことに当たる）。
--   - in_reply_to は、消えたコメントも含めた本来の返信の関係。Deleted は GitHub で消えたコメント。
--   - モデルの前提: 消えるのは根だけ（途中の返信が消えた形は扱わない）。返信の輪は無い
--     （コードは visited で止まるが、GitHub が作らない形なので外す）。
--
-- 性質（いずれもある時点のデータの形だけで決まる）:
--   - SameRootSameKey: 同じ根（消えた根を含む）から出た、消えていないコメントは同じキーになる。
--   - KeyIsRoot: 消えていないコメントのキーは、本来の根（消えていれば、消えた根の ID）になる。
-- 守りを外した版（<性質>_unguarded、expect 1）: 「親が見つからなければその親の ID をキーにする」を外し、
-- 見つかった一番上のコメント自身の ID をキーにする。
module ThreadRoot

sig Comment { in_reply_to: lone Comment }
sig Deleted in Comment {}

fact NoCycle { no c: Comment | c in c.^in_reply_to }
fact OnlyRootsDeleted { no Deleted.in_reply_to }

fun Visible: set Comment { Comment - Deleted }

-- 本来の根: 消えたコメントも含めて in_reply_to をたどった先の、親の無いコメント。
fun trueRoot[c: Comment]: set Comment { { r: c.*in_reply_to | no r.in_reply_to } }

-- 消えていない親だけをたどった、一番上のコメント（コードの while の止まる所）。
fun top[c: Comment]: set Comment { { t: c.*(in_reply_to :> Visible) | no (t.in_reply_to & Visible) } }

-- resolve_thread_key: 一番上のコメントに（消えた）親があればその親の ID、無ければ自身の ID。
fun key[c: Comment]: set Comment { let t = top[c] | (some t.in_reply_to => t.in_reply_to else t) }

-- 守りを外した版: 親が見つからなくても、一番上のコメント自身の ID をキーにする。
fun keyUnguarded[c: Comment]: set Comment { top[c] }

assert SameRootSameKey {
  all c1, c2: Visible | trueRoot[c1] = trueRoot[c2] implies key[c1] = key[c2]
}
assert SameRootSameKey_unguarded {
  all c1, c2: Visible | trueRoot[c1] = trueRoot[c2] implies keyUnguarded[c1] = keyUnguarded[c2]
}
assert KeyIsRoot { all c: Visible | key[c] = trueRoot[c] }
assert KeyIsRoot_unguarded { all c: Visible | keyUnguarded[c] = trueRoot[c] }

check SameRootSameKey for 4
check SameRootSameKey_unguarded for 4 expect 1
check KeyIsRoot for 4
check KeyIsRoot_unguarded for 4 expect 1

-- 前提が空でないこと: 根が消え、返信が 2 つ残った形がある。
run DeletedRootWithReplies { some r: Deleted | #(in_reply_to.r & Visible) >= 2 } for 4
