---------------------------- MODULE ReviewSubmit ----------------------------
(***************************************************************************)
(* Model of the planned :FudeReviewSubmit dedupe (issue #324), one PR.     *)
(*   lua/fude/commands.lua    submit_review()        (flow: select, input)  *)
(*   lua/fude/ui.lua          open_comment_input()   (finish)               *)
(*   lua/fude/comments/sync.lua submit_as_review()   (send, response)       *)
(*   lua/fude/config.lua      reset_state()          (stop)                 *)
(* Each Neovim callback is one atomic step (the main loop runs them one at *)
(* a time). GitHub processes a request when its response arrives.          *)
(*                                                                         *)
(* Guards (TRUE = the plan's design; each *_no_*.cfg sets one to FALSE):   *)
(*   GuardInflightStart  :FudeReviewSubmit refuses while in flight         *)
(*   GuardInflightSubmit submit_as_review refuses while in flight          *)
(*   GuardGen            submit_as_review refuses when the success         *)
(*                       generation moved since the flow started           *)
(*   GuardFinishOnce     finish calls the callback only once               *)
(*   GuardSession        the response refreshes only its own session       *)
(*   GuardModuleLocal    in-flight survives stop (module-local)            *)
(*   GuardGenModuleLocal generation survives stop (module-local)           *)
(*   ClearOnFailure      the response clears in-flight on failure too      *)
(*   python3 -I run-tlc.py ReviewSubmit.tla --allow-deadlock               *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS Flows,          \* :FudeReviewSubmit runs, e.g. {1,2,3}
          MaxSess,        \* bound on sessions (start after stop)
          MaxFinish,      \* bound on finish calls per flow (2: a double finish)
          GuardInflightStart,
          GuardInflightSubmit,
          GuardGen,
          GuardFinishOnce,
          GuardSession,
          GuardModuleLocal,
          GuardGenModuleLocal,
          ClearOnFailure

MaxReq == Cardinality(Flows) * MaxFinish
Reqs == 1..MaxReq

VARIABLES
    inflight,     \* sync.lua module-local: PR key -> in flight (one PR: BOOLEAN)
    gen,          \* sync.lua module-local: PR key -> success generation
    stage,        \* [Flows -> {"idle","selecting","input","closed","done"}]
    flowGen,      \* [Flows -> Nat] generation received at :FudeReviewSubmit
    finishes,     \* [Flows -> Nat] times finish ran the callback
    active,       \* config.state.active
    sess,         \* identity of config.state (reset_state makes a new table)
    pendId,       \* config.state.pending_review_id ~= nil
    ghPending,    \* GitHub: the viewer has a pending review on the PR
    reqState,     \* [Reqs -> {"none","pending","done"}]
    reqFlow,      \* [Reqs -> Flows]
    reqSess,      \* [Reqs -> Nat] config.state captured by submit_as_review
    reqKind,      \* [Reqs -> {"submit","create"}] gh.submit_review / gh.create_review
    nextReq,
    created,      \* [Flows -> Nat] reviews GitHub published for the flow
    succSeen,     \* [Flows -> SUBSET Flows] other flows that succeeded after this one started
    sentAfterSucc,\* history: a flow sent after another flow's success since its start
    overlapDup,   \* history: two flows with overlapping lifetimes both published
    staleTouch    \* history: a response refreshed a session other than its own

vars == <<inflight, gen, stage, flowGen, finishes, active, sess, pendId,
          ghPending, reqState, reqFlow, reqSess, reqKind, nextReq, created,
          succSeen, sentAfterSucc, overlapDup, staleTouch>>

Init ==
    /\ inflight = FALSE /\ gen = 0
    /\ stage = [f \in Flows |-> "idle"]
    /\ flowGen = [f \in Flows |-> 0]
    /\ finishes = [f \in Flows |-> 0]
    /\ active = TRUE /\ sess = 1
    /\ ghPending \in BOOLEAN
    /\ pendId = ghPending
    /\ reqState = [r \in Reqs |-> "none"]
    /\ reqFlow = [r \in Reqs |-> CHOOSE f \in Flows : TRUE]
    /\ reqSess = [r \in Reqs |-> 0]
    /\ reqKind = [r \in Reqs |-> "create"]
    /\ nextReq = 1
    /\ created = [f \in Flows |-> 0]
    /\ succSeen = [f \in Flows |-> {}]
    /\ sentAfterSucc = FALSE /\ overlapDup = FALSE /\ staleTouch = FALSE

Live(f) == stage[f] \in {"selecting", "input", "closed"}

(* commands.lua:170 submit_review(): plan adds the in-flight refusal and   *)
(* hands the flow the current success generation.                          *)
StartFlow(f) ==
    /\ stage[f] = "idle"
    /\ active
    /\ ~(GuardInflightStart /\ inflight)
    /\ stage' = [stage EXCEPT ![f] = "selecting"]
    /\ flowGen' = [flowGen EXCEPT ![f] = gen]
    /\ UNCHANGED <<inflight, gen, finishes, active, sess, pendId, ghPending,
                   reqState, reqFlow, reqSess, reqKind, nextReq, created,
                   succSeen, sentAfterSucc, overlapDup, staleTouch>>

(* commands.lua:185 select_review_event callback: pick an event (opens the *)
(* input, commands.lua:194) or cancel.                                      *)
Select(f, ok) ==
    /\ stage[f] = "selecting"
    /\ stage' = [stage EXCEPT ![f] = IF ok THEN "input" ELSE "done"]
    /\ UNCHANGED <<inflight, gen, flowGen, finishes, active, sess, pendId,
                   ghPending, reqState, reqFlow, reqSess, reqKind, nextReq,
                   created, succSeen, sentAfterSucc, overlapDup, staleTouch>>

(* :q on the input float: no callback (plan table).                        *)
Abandon(f) ==
    /\ stage[f] = "input"
    /\ stage' = [stage EXCEPT ![f] = "done"]
    /\ UNCHANGED <<inflight, gen, flowGen, finishes, active, sess, pendId,
                   ghPending, reqState, reqFlow, reqSess, reqKind, nextReq,
                   created, succSeen, sentAfterSucc, overlapDup, staleTouch>>

FinishOk(f) ==
    /\ stage[f] \in {"input", "closed"}
    /\ finishes[f] < MaxFinish
    /\ (GuardFinishOnce => finishes[f] = 0)

FinishCommon(f) ==
    /\ stage' = [stage EXCEPT ![f] = "closed"]
    /\ finishes' = [finishes EXCEPT ![f] = @ + 1]

(* ui.lua:330 finish with an action that does not submit: "draft"          *)
(* (commands.lua:195) or "cancel" of a restored draft (commands.lua:202).   *)
FinishNoSend(f) ==
    /\ FinishOk(f)
    /\ FinishCommon(f)
    /\ UNCHANGED <<inflight, gen, flowGen, active, sess, pendId, ghPending,
                   reqState, reqFlow, reqSess, reqKind, nextReq, created,
                   succSeen, sentAfterSucc, overlapDup, staleTouch>>

(* ui.lua:330 finish with "submit"/"discard"/"cancel" (no draft): the       *)
(* callback calls comments.submit_as_review (commands.lua:213), sync.lua:296.*)
Rejected(f) ==
    \/ ~active                                 \* sync.lua:298 "Not active"
    \/ GuardInflightSubmit /\ inflight         \* plan: still in progress
    \/ GuardGen /\ gen # flowGen[f]            \* plan: already submitted

FinishSend(f) ==
    /\ FinishOk(f)
    /\ FinishCommon(f)
    /\ IF Rejected(f)
       THEN UNCHANGED <<inflight, reqState, reqFlow, reqSess, reqKind, nextReq,
                        sentAfterSucc>>
       ELSE \* "Review body is required" / get_head_sha failure (sync.lua:328,
            \* 332) return before the gh call; the plan sets in-flight only
            \* when the request goes to GitHub, so they leave no state.
            \/ UNCHANGED <<inflight, reqState, reqFlow, reqSess, reqKind,
                           nextReq, sentAfterSucc>>
            \/ /\ nextReq <= MaxReq
               /\ inflight' = TRUE
               /\ reqState' = [reqState EXCEPT ![nextReq] = "pending"]
               /\ reqFlow' = [reqFlow EXCEPT ![nextReq] = f]
               /\ reqSess' = [reqSess EXCEPT ![nextReq] = sess]
               /\ reqKind' = [reqKind EXCEPT ![nextReq] =
                                 IF pendId THEN "submit" ELSE "create"]
               /\ nextReq' = nextReq + 1
               /\ sentAfterSucc' = (sentAfterSucc \/ succSeen[f] # {})
    /\ UNCHANGED <<gen, flowGen, active, sess, pendId, ghPending, created,
                   succSeen, overlapDup, staleTouch>>

(* gh response (sync.lua:305 / :338 callbacks). GitHub decides at this      *)
(* point: submitting a pending review that no longer exists fails; a new    *)
(* review (create) always succeeds or fails by the network.                 *)
Respond(r, netOk) ==
    /\ reqState[r] = "pending"
    /\ LET f == reqFlow[r]
           ok == netOk /\ (reqKind[r] = "submit" => ghPending)
           mine == active /\ sess = reqSess[r]
           refresh == ok /\ (GuardSession => mine)
       IN
       /\ reqState' = [reqState EXCEPT ![r] = "done"]
       /\ inflight' = IF ok \/ ClearOnFailure THEN FALSE ELSE inflight
       /\ gen' = IF ok THEN gen + 1 ELSE gen
       /\ ghPending' = IF ok /\ reqKind[r] = "submit" THEN FALSE ELSE ghPending
       /\ created' = IF ok THEN [created EXCEPT ![f] = @ + 1] ELSE created
       /\ overlapDup' = (overlapDup \/ (ok /\ succSeen[f] # {}))
       /\ succSeen' = IF ok
                      THEN [g \in Flows |->
                              IF g # f /\ Live(g) THEN succSeen[g] \cup {f}
                              ELSE succSeen[g]]
                      ELSE succSeen
       \* sync.lua:311-317 clears pending_review_id on the captured state and
       \* refreshes; fetch_comments re-reads the pending review (pendId).
       \* The captured state, when it is no longer config.state, is garbage.
       /\ pendId' = IF refresh /\ (mine \/ active) THEN ghPending' ELSE pendId
       /\ staleTouch' = (staleTouch \/ (refresh /\ ~mine))
    /\ UNCHANGED <<stage, flowGen, finishes, active, sess, reqFlow, reqSess,
                   reqKind, nextReq, sentAfterSucc>>

(* :FudeReviewStop: reset_state() (config.lua:283) replaces config.state.   *)
(* The plan keeps in-flight / generation module-local (GuardModuleLocal).   *)
Stop ==
    /\ active
    /\ active' = FALSE
    /\ pendId' = FALSE
    /\ inflight' = IF GuardModuleLocal THEN inflight ELSE FALSE
    /\ gen' = IF GuardGenModuleLocal THEN gen ELSE 0
    /\ UNCHANGED <<stage, flowGen, finishes, sess, ghPending, reqState, reqFlow,
                   reqSess, reqKind, nextReq, created, succSeen, sentAfterSucc,
                   overlapDup, staleTouch>>

(* :FudeReviewStart on the same PR: a new config.state; load_comments finds *)
(* the pending review (taken as already loaded).                            *)
Start ==
    /\ ~active
    /\ sess < MaxSess
    /\ active' = TRUE
    /\ sess' = sess + 1
    /\ pendId' = ghPending
    /\ UNCHANGED <<inflight, gen, stage, flowGen, finishes, ghPending, reqState,
                   reqFlow, reqSess, reqKind, nextReq, created, succSeen,
                   sentAfterSucc, overlapDup, staleTouch>>

Next ==
    \/ \E f \in Flows :
         \/ StartFlow(f) \/ Select(f, TRUE) \/ Select(f, FALSE) \/ Abandon(f)
         \/ FinishNoSend(f) \/ FinishSend(f)
    \/ \E r \in Reqs : Respond(r, TRUE) \/ Respond(r, FALSE)
    \/ Stop \/ Start

\* gh always answers (success or failure).
Fairness == \A r \in Reqs : WF_vars(Respond(r, TRUE) \/ Respond(r, FALSE))

Spec == Init /\ [][Next]_vars /\ Fairness

-----------------------------------------------------------------------------
(* Properties *)

TypeOK ==
    /\ inflight \in BOOLEAN
    /\ gen \in Nat
    /\ stage \in [Flows -> {"idle", "selecting", "input", "closed", "done"}]
    /\ sess \in 1..MaxSess

\* (1) One :FudeReviewSubmit run publishes at most one review on GitHub.
AtMostOnePerFlow == \A f \in Flows : created[f] <= 1

\* (2) A flow never sends once another flow's review succeeded after it started.
NoSendAfterOtherSuccess == ~sentAfterSucc

\* (2') Two flows whose lifetimes overlap never both publish a review.
NoOverlappingReviews == ~overlapDup

\* (2'') v2: two requests for the PR are never in flight at the same time
\* (the overlap the in-flight refusal stops; sequential submits are allowed).
NoConcurrentRequests == Cardinality({r \in Reqs : reqState[r] = "pending"}) <= 1

\* (4) A response for an old session never refreshes the current session.
NoStaleRefresh == ~staleTouch

\* (3) The in-flight flag always clears again (submits are not refused forever).
InflightEventuallyClears == inflight ~> ~inflight
=============================================================================
