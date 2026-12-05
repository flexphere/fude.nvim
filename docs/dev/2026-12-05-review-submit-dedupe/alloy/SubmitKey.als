-- 送信中の記録のキーの形（PRD 2026-12-05-review-submit-dedupe の「制約」）
--
-- 写したもの:
--   - 送信中の記録: comments/sync.lua のモジュールの表（設計）。キーは
--     drafts.repo_slug(state.pr_url)（lua/fude/drafts.lua:43）と state.pr_number の組。
--   - Session は config.state の表（config.reset_state で作り直される。止めて始め直すと別の表）。
--     止めた後の表も、そのとき走っている要求のコールバックが捕まえているので残る。
--   - Request は走っている gh の送信（gh.create_review / gh.submit_review、lua/fude/gh.lua:856-901）。
--     要求を出したセッションの PR に向かう。
--   - 記録の表は「キー -> 送信中」の表なので、1 つのキーには高々 1 つの要求しか入らない
--     （submit_as_review の中の判定で、記録があれば gh を呼ばない）。これを性質の前提に置く。
--
--   - キーの関数: sync.build_submit_key(pr_url, pr_number)（PRD の制約）。pr_url が nil か slug が
--     取れないときは番号だけのキー。番号だけのキーは、リポジトリの欄を NoRepo（どの PR のリポジトリ
--     でもない印）にした組で表す。
--
-- 仮定:
--   - PR はリポジトリと番号の組で決まる（GitHub）。
--   - slug が取れるかどうかは PR の pr_url で決まる（同じ PR なら、どのセッションでも同じ pr_url）。
--     取れない PR を NoSlug で表す。GitHub のレビュー中は state.pr_url を init.start が PR の
--     情報から入れるので NoSlug は実際には無いと考えるが、モデルでは残し、性質の前提で分ける。
--
-- 性質:
--   - SamePRSameKey: 同じ PR を見ているセッションは（止めて始め直した後でも）同じキーになる。
--   - AtMostOnePerPR: キーごとに 1 つしか入らない表なら、同じ PR を指す送信中の要求は高々 1 つ。
--   - DistinctPRsDistinctKeys: 別の PR（リポジトリが違えば番号が同じでも）は別のキーになり、互いを止めない。
-- 守りを外した版（<性質>_unguarded、expect 1）:
--   - キーをセッション（config.state の表）ごとにした版: SamePRSameKey / AtMostOnePerPR。
--   - キーを番号だけにした版: DistinctPRsDistinctKeys。
module SubmitKey

sig Repo {}
one sig NoRepo extends Repo {}   -- build_submit_key が slug を取れなかったときの印
sig Num {}
sig PR { repo: one Repo, num: one Num }
sig NoSlug in PR {}              -- pr_url が nil か slug が取れない PR

fact RealRepo { no PR.repo & NoRepo }
sig Session { pr: one PR }
sig Request { session: one Session }

-- GitHub: リポジトリと番号の組が同じなら同じ PR。
fact PRIdentity { all disj p1, p2: PR | p1.repo != p2.repo or p1.num != p2.num }

fun prOf[r: Request]: one PR { r.session.pr }

-- 設計のキー: build_submit_key(pr_url, pr_number) = (repo_slug(pr_url), pr_number)、
-- slug が取れなければ番号だけ（NoRepo, pr_number）。
fun pKey[p: PR]: Repo -> Num { (p in NoSlug => NoRepo else p.repo) -> p.num }
fun sKey[s: Session]: Repo -> Num { pKey[s.pr] }
fun rKey[r: Request]: Repo -> Num { sKey[r.session] }

-- 守りを外した版のキー
fun sKeySession[s: Session]: Session { s }
fun rKeySession[r: Request]: Session { r.session }
fun pKeyNum[p: PR]: Num { p.num }

assert SamePRSameKey {
  all s1, s2: Session | s1.pr = s2.pr implies sKey[s1] = sKey[s2]
}
assert SamePRSameKey_unguarded {
  all s1, s2: Session | s1.pr = s2.pr implies sKeySession[s1] = sKeySession[s2]
}

assert AtMostOnePerPR {
  (all disj r1, r2: Request | rKey[r1] != rKey[r2])
    implies (all disj r1, r2: Request | prOf[r1] != prOf[r2])
}
assert AtMostOnePerPR_unguarded {
  (all disj r1, r2: Request | rKeySession[r1] != rKeySession[r2])
    implies (all disj r1, r2: Request | prOf[r1] != prOf[r2])
}

assert DistinctPRsDistinctKeys {
  all disj p1, p2: PR | (p1 + p2) not in NoSlug implies pKey[p1] != pKey[p2]
}
-- 番号だけのキーに落ちる場合（設計どおりの限界の確認）: slug が取れない 2 つの PR は、
-- リポジトリが違っても番号が同じなら同じキーになる。
assert DistinctPRsDistinctKeys_noSlugFallback {
  all disj p1, p2: PR | pKey[p1] != pKey[p2]
}
assert DistinctPRsDistinctKeys_unguarded {
  all disj p1, p2: PR | (p1 + p2) not in NoSlug implies pKeyNum[p1] != pKeyNum[p2]
}

check SamePRSameKey for 4
check SamePRSameKey_unguarded for 4 expect 1
check AtMostOnePerPR for 4
check AtMostOnePerPR_unguarded for 4 expect 1
check DistinctPRsDistinctKeys for 4
check DistinctPRsDistinctKeys_unguarded for 4 expect 1
check DistinctPRsDistinctKeys_noSlugFallback for 4 expect 1

-- 前提が空でないこと: 同じ PR に 2 つのセッション（止めて始め直した）と、
-- リポジトリが違い番号が同じ 2 つの PR が同時にある形。
run SharedPRAndSameNumber {
  (some disj s1, s2: Session | s1.pr = s2.pr)
  and (some disj p1, p2: PR | p1.num = p2.num and p1.repo != p2.repo and (p1 + p2) not in NoSlug)
} for 4
-- slug が取れない PR を 2 つのセッションが見ている形もある。
run SharedPRWithNoSlug {
  some p: NoSlug | some disj s1, s2: Session | s1.pr = p and s2.pr = p
} for 4
