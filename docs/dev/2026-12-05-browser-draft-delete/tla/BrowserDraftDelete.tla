-------------------------- MODULE BrowserDraftDelete --------------------------
(***************************************************************************)
(* Model of deleting a local draft from the comment browser (issue #251,   *)
(* plan.md). Each Neovim callback is one atomic step.                      *)
(*   rev        drafts.json revision per draft key (drafts.lua set/revision)*)
(*   pending    open vim.ui.select confirmations, each with the key and the *)
(*              drafts.revision snapshot taken when `d` was pressed         *)
(*   open/gen   whether a comment browser is open; gen numbers browsers     *)
(*              (each M.open builds a new closure; close_browser ends it)   *)
(*   rows/sel   draft keys shown in the list of the current browser and the *)
(*              selected row (rebuilt by refresh from drafts.list_drafts)   *)
(*   inflight   refreshes whose gh fetch has not answered, per browser gen  *)
(* Guards (TRUE = design):                                                 *)
(*   GuardRevision    Yes uses remove_if_unchanged(key, snapshot)          *)
(*   GuardCaptureKey  Yes deletes the key captured at `d` (entry.draft_key)*)
(*                    instead of the row selected when Yes is chosen       *)
(*   GuardOpen        Yes refreshes only while its own browser is open     *)
(*   RefreshAfterYes  Yes rebuilds the list at all (plan behaviour 3)      *)
(*   RefreshCurrent   the rebuilt browser is the current one (not the one  *)
(*                    `d` was pressed in)                                  *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS Keys,   \* draft keys, numbered 1..n (each starts saved with revision k)
          MaxRev, MaxPresses, MaxOpens, MaxR,
          GuardRevision, GuardCaptureKey, GuardOpen, RefreshAfterYes,
          RefreshCurrent \* TRUE: Yes refreshes state.comment_browser (browser.refresh) when it
                         \* exists and is not closing; FALSE: only the browser `d` was pressed in

Gens == 0..MaxOpens
NoKey == 0

VARIABLES rev, nextRev, pending, presses, open, gen, rows, sel, inflight, rCount,
          goneByYes,   \* keys deleted by a Yes and not saved again since
          lostSave, wrongKey, missedDelete, fetchClosed  \* ghost flags

vars == <<rev, nextRev, pending, presses, open, gen, rows, sel, inflight, rCount,
          goneByYes, lostSave, wrongKey, missedDelete, fetchClosed>>

Existing == {k \in Keys : rev[k] # 0}

Init ==
    /\ rev = [k \in Keys |-> k]
    /\ nextRev = 1 + Cardinality(Keys)
    /\ pending = {} /\ presses = 0
    /\ open = FALSE /\ gen = 0 /\ rows = {} /\ sel = NoKey
    /\ inflight = [g \in Gens |-> 0] /\ rCount = 0
    /\ goneByYes = {}
    /\ lostSave = FALSE /\ wrongKey = FALSE /\ missedDelete = FALSE
    /\ fetchClosed = FALSE

(* :FudeReviewListComments: a new browser with the current drafts. *)
OpenBrowser ==
    /\ ~open /\ gen < MaxOpens /\ Existing # {}
    /\ open' = TRUE /\ gen' = gen + 1 /\ rows' = Existing
    /\ sel' = CHOOSE k \in Existing : TRUE
    /\ UNCHANGED <<rev, nextRev, pending, presses, inflight, rCount, goneByYes,
                   lostSave, wrongKey, missedDelete, fetchClosed>>

(* close_browser (q / <Esc> / WinClosed). Confirmations stay open. *)
CloseBrowser ==
    /\ open
    /\ open' = FALSE /\ rows' = {} /\ sel' = NoKey
    /\ UNCHANGED <<rev, nextRev, pending, presses, gen, inflight, rCount, goneByYes,
                   lostSave, wrongKey, missedDelete, fetchClosed>>

MoveCursor(k) ==
    /\ open /\ k \in rows /\ sel # k
    /\ sel' = k
    /\ UNCHANGED <<rev, nextRev, pending, presses, open, gen, rows, inflight, rCount,
                   goneByYes, lostSave, wrongKey, missedDelete, fetchClosed>>

(* `d` on the selected draft row: snapshot = drafts.revision(entry.draft_key). *)
PressD ==
    /\ open /\ sel \in rows /\ presses < MaxPresses
    /\ presses' = presses + 1
    /\ pending' = pending \cup
         {[id |-> presses + 1, key |-> sel, snap |-> rev[sel], gen |-> gen]}
    /\ UNCHANGED <<rev, nextRev, open, gen, rows, sel, inflight, rCount, goneByYes,
                   lostSave, wrongKey, missedDelete, fetchClosed>>

(* vim.ui.select callback with "Yes". *)
Yes(c) ==
    /\ c \in pending
    /\ LET target == IF GuardCaptureKey THEN c.key ELSE sel
           exists == target \in Keys /\ rev[target] # 0
           match  == target \in Keys /\ rev[target] = c.snap
           del    == exists /\ (match \/ ~GuardRevision)
           tg     == IF RefreshCurrent THEN gen ELSE c.gen   \* browser to refresh
           mine   == open /\ tg = gen
           doRef  == RefreshAfterYes /\ (mine \/ ~GuardOpen)
       IN
       /\ rev' = IF del THEN [rev EXCEPT ![target] = 0] ELSE rev
       /\ goneByYes' = IF del THEN goneByYes \cup {target} ELSE goneByYes
       /\ lostSave' = (lostSave \/ (del /\ ~match))
       /\ wrongKey' = (wrongKey \/ (del /\ target # c.key))
       /\ missedDelete' = (missedDelete \/
              (c.snap # 0 /\ rev[c.key] = c.snap /\ ~(del /\ target = c.key)))
       /\ inflight' = IF doRef THEN [inflight EXCEPT ![tg] = @ + 1] ELSE inflight
       /\ fetchClosed' = (fetchClosed \/ (doRef /\ ~mine))
    /\ pending' = pending \ {c}
    /\ UNCHANGED <<nextRev, presses, open, gen, rows, sel, rCount>>

(* "No" or cancel. *)
No(c) ==
    /\ c \in pending
    /\ pending' = pending \ {c}
    /\ UNCHANGED <<rev, nextRev, presses, open, gen, rows, sel, inflight, rCount,
                   goneByYes, lostSave, wrongKey, missedDelete, fetchClosed>>

(* The user saves the same draft again (file input / lower pane "Save draft"). *)
Save(k) ==
    /\ nextRev <= MaxRev
    /\ rev' = [rev EXCEPT ![k] = nextRev]
    /\ nextRev' = nextRev + 1
    /\ goneByYes' = goneByYes \ {k}
    /\ UNCHANGED <<pending, presses, open, gen, rows, sel, inflight, rCount,
                   lostSave, wrongKey, missedDelete, fetchClosed>>

(* The draft is posted and removed (remove_if_unchanged right after submit). *)
Submit(k) ==
    /\ rev[k] # 0
    /\ rev' = [rev EXCEPT ![k] = 0]
    /\ UNCHANGED <<nextRev, pending, presses, open, gen, rows, sel, inflight, rCount,
                   goneByYes, lostSave, wrongKey, missedDelete, fetchClosed>>

(* R in the browser: refresh(). *)
PressR ==
    /\ open /\ rCount < MaxR
    /\ rCount' = rCount + 1
    /\ inflight' = [inflight EXCEPT ![gen] = @ + 1]
    /\ UNCHANGED <<rev, nextRev, pending, presses, open, gen, rows, sel, goneByYes,
                   lostSave, wrongKey, missedDelete, fetchClosed>>

(* fetch_issue_comments answers: the closure of browser g rebuilds its list *)
(* from drafts.list_drafts(); an empty list closes the browser. A closure of *)
(* a closed browser changes nothing that is shown.                         *)
RefreshDone(g) ==
    /\ inflight[g] > 0
    /\ inflight' = [inflight EXCEPT ![g] = @ - 1]
    /\ IF g = gen /\ open
       THEN IF Existing = {}
            THEN open' = FALSE /\ rows' = {} /\ sel' = NoKey
            ELSE /\ rows' = Existing
                 /\ sel' = IF sel \in Existing THEN sel ELSE CHOOSE k \in Existing : TRUE
                 /\ UNCHANGED open
       ELSE UNCHANGED <<open, rows, sel>>
    /\ UNCHANGED <<rev, nextRev, pending, presses, gen, rCount, goneByYes,
                   lostSave, wrongKey, missedDelete, fetchClosed>>

Next ==
    \/ OpenBrowser \/ CloseBrowser \/ PressD \/ PressR
    \/ \E k \in Keys : MoveCursor(k) \/ Save(k) \/ Submit(k)
    \/ \E c \in pending : Yes(c) \/ No(c)
    \/ \E g \in Gens : RefreshDone(g)

Spec == Init /\ [][Next]_vars /\ \A g \in Gens : WF_vars(RefreshDone(g))

-----------------------------------------------------------------------------
TypeOK ==
    /\ rev \in [Keys -> 0..MaxRev]
    /\ open \in BOOLEAN /\ rows \subseteq Keys
    /\ inflight \in [Gens -> Nat]

\* A draft saved again (or posted) while its confirmation was open is not deleted.
NoLostResave == ~lostSave
\* Yes deletes only the draft whose row `d` was pressed on.
NoWrongKey == ~wrongKey
\* Yes on a draft unchanged since `d` deletes that draft.
NoMissedDelete == ~missedDelete
\* No refresh (gh fetch) runs for a browser that is closed.
NoFetchForClosed == ~fetchClosed
\* An open browser with no refresh in flight shows no row of a draft deleted by Yes.
NoStaleDeletedRow == (open /\ inflight[gen] = 0) => rows \cap goneByYes = {}
\* A row of a draft deleted by Yes eventually leaves the open browser.
StaleRowLeaves == (open /\ rows \cap goneByYes # {}) ~> (~open \/ rows \cap goneByYes = {})
=============================================================================
