---------------------------- MODULE ReviewSubmit ----------------------------
(***************************************************************************)
(* :FudeReviewSubmit の二重投稿を防ぐ設計（PRD 2026-12-05-review-submit-   *)
(* dedupe の「制約」）のモデル。                                           *)
(*                                                                         *)
(* 写したもの:                                                             *)
(*  - lua/fude/commands.lua submit_review: 入口 -> 種別の選択               *)
(*    (ui.select_review_event) -> 本文入力 (ui.open_comment_input) ->       *)
(*    comments.submit_as_review。選択・入力は開いたまま残せるので、流れ    *)
(*    (Flows) が複数同時に開く。                                           *)
(*  - lua/fude/comments/sync.lua submit_as_review: active/pr_number の判定、*)
(*    送信中の判定 (設計)、pending_review_id があれば gh.submit_review、   *)
(*    無ければ gh.get_head_sha (失敗しうる) -> gh.create_review。          *)
(*  - gh のコールバックは非同期: 要求 (reqs) が残り、後で Response が来る。*)
(*  - config.reset_state (レビューの停止): Stop。始め直し: Start(p)。      *)
(*  - 送信中の記録 inflight: sync.lua のモジュールの表、PR ごと (設計)。   *)
(* Neovim の main loop の 1 回の処理を 1 手 (原子的) とする。              *)
(*                                                                         *)
(* 守りの定数 (TRUE が設計どおり、外した版は別の .cfg で選ぶ):             *)
(*  GuardEntry      入口の判定 (種別の選択を開く前)                        *)
(*  GuardSubmit     submit_as_review の中の判定 (gh を呼ぶ直前)             *)
(*  RecordInModule  記録をモジュールの表に置く (FALSE: config.state に置き *)
(*                  reset_state で消える)                                  *)
(*  RefusedKeeps    断った 2 回目は記録を消さない (FALSE: 消す)             *)
(*  ClearOnEarlyExit gh を呼ばずに終わったら記録を消す (SHA が取れない等)   *)
(*  ClearOnFailure  gh が失敗を返したときも記録を消す                       *)
(*  DraftOnRefuse   送信直前で断られたら本文を残す（下書きが使えれば下書き、 *)
(*                  使えなければ無名レジスタ。FALSE: どこにも残さない）     *)
(* 環境の定数: DraftsEnabled (drafts.enabled())。                          *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS Flows, PRs, MaxSends, MaxSessions,
          GuardEntry, GuardSubmit, RecordInModule, RefusedKeeps,
          ClearOnEarlyExit, ClearOnFailure, DraftOnRefuse, DraftsEnabled

ReqIds == 1..MaxSends

VARIABLES
    active,      \* config.state.active
    sessPr,      \* config.state.pr_number の PR（停止中は前の値のまま、使わない）
    sessId,      \* config.state の表の同一性（Start ごとに +1）
    sessPending, \* config.state.pending_review_id ~= nil
    ghPending,   \* GitHub 上に自分の保留中のレビューがある [PRs -> BOOLEAN]
    reviews,     \* GitHub 上の送信済みのレビューの数 [PRs -> Nat]
    fstate,      \* [Flows -> {"idle","select","input"}]
    inflight,    \* 送信中の記録 [PRs -> BOOLEAN]（設計: sync.lua のモジュールの表）
    reqs,        \* 走っている gh の要求: 集合 of [id, pr, kind, sess]
    sends,       \* これまでに出した要求の数（状態空間の上限）
    refused,     \* 送信直前で断られた本文を最後に残した先
                 \* {"none","draft","register","lost"}（"lost": どこにも残らない）
    notified     \* 入口で「送信中」と知らせたことがある（参考）

vars == <<active, sessPr, sessId, sessPending, ghPending, reviews, fstate,
          inflight, reqs, sends, refused, notified>>

Init ==
    /\ active = FALSE
    /\ sessPr \in PRs
    /\ sessId = 0
    /\ sessPending = FALSE
    /\ ghPending \in [PRs -> BOOLEAN]
    /\ reviews = [p \in PRs |-> 0]
    /\ fstate = [f \in Flows |-> "idle"]
    /\ inflight = [p \in PRs |-> FALSE]
    /\ reqs = {}
    /\ sends = 0
    /\ refused = "none"
    /\ notified = FALSE

(* init.start: 新しい config.state。pending_review_id は後で読み込まれる。 *)
Start(p) ==
    /\ ~active
    /\ sessId < MaxSessions
    /\ active' = TRUE
    /\ sessPr' = p
    /\ sessId' = sessId + 1
    /\ sessPending' = FALSE
    /\ UNCHANGED <<ghPending, reviews, fstate, inflight, reqs, sends, refused, notified>>

(* comments/sync.load_comments の detect_pending: GitHub の保留中のレビューを読む。 *)
LoadPending ==
    /\ active
    /\ sessPending' = ghPending[sessPr]
    /\ UNCHANGED <<active, sessPr, sessId, ghPending, reviews, fstate, inflight,
                   reqs, sends, refused, notified>>

(* コメントを保留中のレビューに足す（GitHub に保留中のレビューができる）。 *)
AddPendingComment ==
    /\ active
    /\ ghPending' = [ghPending EXCEPT ![sessPr] = TRUE]
    /\ sessPending' = TRUE
    /\ UNCHANGED <<active, sessPr, sessId, reviews, fstate, inflight, reqs,
                   sends, refused, notified>>

(* init.stop -> config.reset_state。記録が config.state にあれば一緒に消える。 *)
Stop ==
    /\ active
    /\ active' = FALSE
    /\ sessPending' = FALSE
    /\ inflight' = IF RecordInModule THEN inflight ELSE [p \in PRs |-> FALSE]
    /\ UNCHANGED <<sessPr, sessId, ghPending, reviews, fstate, reqs, sends,
                   refused, notified>>

(* :FudeReviewSubmit の入口（active / GitHub モードの判定の後、種別の選択の前）。 *)
Entry(f) ==
    /\ active
    /\ fstate[f] = "idle"
    /\ IF GuardEntry /\ inflight[sessPr]
       THEN /\ notified' = TRUE                  \* INFO「送信中」
            /\ UNCHANGED fstate
       ELSE /\ fstate' = [fstate EXCEPT ![f] = "select"]
            /\ UNCHANGED notified
    /\ UNCHANGED <<active, sessPr, sessId, sessPending, ghPending, reviews,
                   inflight, reqs, sends, refused>>

(* 種別を選ぶ -> 本文入力が開く（コールバックはセッションを確かめない）。 *)
Select(f) ==
    /\ fstate[f] = "select"
    /\ fstate' = [fstate EXCEPT ![f] = "input"]
    /\ UNCHANGED <<active, sessPr, sessId, sessPending, ghPending, reviews,
                   inflight, reqs, sends, refused, notified>>

(* 選択を閉じる / 入力で下書きを保存して閉じる（送らない）。 *)
Abandon(f) ==
    /\ fstate[f] \in {"select", "input"}
    /\ fstate' = [fstate EXCEPT ![f] = "idle"]
    /\ UNCHANGED <<active, sessPr, sessId, sessPending, ghPending, reviews,
                   inflight, reqs, sends, refused, notified>>

NewReq(p, kind) == [id |-> sends + 1, pr |-> p, kind |-> kind, sess |-> sessId]

(* 本文入力の <CR> -> comments.submit_as_review（同期の部分は 1 手）。 *)
Submit(f) ==
    /\ fstate[f] = "input"
    /\ fstate' = [fstate EXCEPT ![f] = "idle"]
    /\ UNCHANGED <<active, sessPr, sessId, ghPending, reviews, notified>>
    /\ IF ~active
       THEN \* "Not active"（ERROR。今の挙動のまま）
            UNCHANGED <<sessPending, inflight, reqs, sends, refused>>
       ELSE LET p == sessPr IN
            IF GuardSubmit /\ inflight[p]
            THEN \* 送信中で断る（BUSY の定数）。commands が本文を、下書きが使えれば
                 \* 下書きに、使えなければ（DraftsEnabled = FALSE）無名レジスタに残す。
                 /\ inflight' = IF RefusedKeeps THEN inflight
                                ELSE [inflight EXCEPT ![p] = FALSE]
                 /\ refused' = IF ~DraftOnRefuse THEN "lost"
                               ELSE IF DraftsEnabled THEN "draft" ELSE "register"
                 /\ UNCHANGED <<sessPending, reqs, sends>>
            ELSE IF sessPending
            THEN \* gh.submit_review
                 /\ sends < MaxSends
                 /\ reqs' = reqs \cup {NewReq(p, "submit")}
                 /\ sends' = sends + 1
                 /\ inflight' = [inflight EXCEPT ![p] = TRUE]
                 /\ UNCHANGED <<sessPending, refused>>
            ELSE \/ \* gh.get_head_sha が失敗 / 本文が要る: gh を呼ばずに終わる。
                    \* 記録は判定の後に付け、ここで消す（設計）。
                    /\ inflight' = IF ClearOnEarlyExit THEN inflight
                                   ELSE [inflight EXCEPT ![p] = TRUE]
                    /\ UNCHANGED <<sessPending, reqs, sends, refused>>
                 \/ \* gh.create_review
                    /\ sends < MaxSends
                    /\ reqs' = reqs \cup {NewReq(p, "create")}
                    /\ sends' = sends + 1
                    /\ inflight' = [inflight EXCEPT ![p] = TRUE]
                    /\ UNCHANGED <<sessPending, refused>>

(* gh のコールバック（成功でも失敗でも）。記録は要求のキーで消す。 *)
Response(r) ==
    /\ r \in reqs
    /\ reqs' = reqs \ {r}
    /\ \/ \* 成功
          /\ IF r.kind = "submit" THEN ghPending[r.pr] ELSE TRUE
          /\ reviews' = [reviews EXCEPT ![r.pr] = @ + 1]
          /\ ghPending' = IF r.kind = "submit"
                          THEN [ghPending EXCEPT ![r.pr] = FALSE] ELSE ghPending
          \* 捕まえた state の pending を消す（別の表なら今のセッションに効かない）
          /\ sessPending' = IF r.kind = "submit" /\ active /\ sessId = r.sess
                            THEN FALSE ELSE sessPending
          /\ inflight' = [inflight EXCEPT ![r.pr] = FALSE]
       \/ \* 失敗（GitHub は変わらない。範囲外: 失敗なのに作られた場合）
          /\ UNCHANGED <<reviews, ghPending, sessPending>>
          /\ inflight' = IF ClearOnFailure THEN [inflight EXCEPT ![r.pr] = FALSE]
                         ELSE inflight
    /\ UNCHANGED <<active, sessPr, sessId, fstate, sends, refused, notified>>

Next ==
    \/ \E p \in PRs : Start(p)
    \/ LoadPending \/ AddPendingComment \/ Stop
    \/ \E f \in Flows : Entry(f) \/ Select(f) \/ Abandon(f) \/ Submit(f)
    \/ \E r \in reqs : Response(r)

\* gh の要求はいずれ返る。
Fairness == \A i \in ReqIds : WF_vars(\E r \in reqs : r.id = i /\ Response(r))

Spec == Init /\ [][Next]_vars /\ Fairness

-----------------------------------------------------------------------------
(* 性質 *)

TypeOK ==
    /\ fstate \in [Flows -> {"idle", "select", "input"}]
    /\ inflight \in [PRs -> BOOLEAN]
    /\ refused \in {"none", "draft", "register", "lost"}
    /\ sends <= MaxSends

\* 同じ PR について gh の送信が同時に 2 つ走らない。
NoConcurrentSend ==
    \A r1, r2 \in reqs : r1.pr = r2.pr => r1 = r2

\* 走っている送信があれば、その PR の記録は残っている（記録が早く消えない）。
RequestImpliesRecord == \A r \in reqs : inflight[r.pr]

\* 記録があれば、その PR の送信が走っている（記録が残り続けない＝終われば次が送れる）。
RecordImpliesRequest == \A p \in PRs : inflight[p] => \E r \in reqs : r.pr = p

\* 送信直前で断られた本文は失われない（下書きが使えても使えなくても）。
BodyKept == refused # "lost"

\* 断られた本文は、下書きが使えれば下書きに、使えなければ無名レジスタに残る。
KeptInRightPlace ==
    refused \in {"none", IF DraftsEnabled THEN "draft" ELSE "register"}

\* 送信中は入口で種別の選択を開かない。
EntryRefusesWhileSending ==
    [][\A f \in Flows : (fstate[f] = "idle" /\ fstate'[f] = "select")
                         => ~inflight[sessPr]]_vars

\* 送信中の記録はいずれ消える（終われば次の送信ができる）。
RecordEventuallyClears == \A p \in PRs : inflight[p] ~> ~inflight[p]
=============================================================================
