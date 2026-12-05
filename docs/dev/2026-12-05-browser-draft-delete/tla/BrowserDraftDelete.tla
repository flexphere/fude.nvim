------------------------- MODULE BrowserDraftDelete -------------------------
(***************************************************************************)
(* Model of the comment browser's `d` on a draft row (Issue #251, PRD      *)
(* docs/dev/2026-12-05-browser-draft-delete/prd.md) over the existing code *)
(* of lua/fude/ui/comment_browser.lua:                                     *)
(*   - current_entry()             (browser.current_entry_idx -> entries)  *)
(*   - refresh()                   (async fetch_issue_comments callback:   *)
(*       rebuilds entries from the fetched PR comments and                 *)
(*       drafts.list_drafts(), clamps the index, update_right_panes)       *)
(*   - update_right_panes          (lower pane restore / restored_draft)   *)
(*   - submit / restore_lower_after_submit (remove_if_unchanged, refresh)  *)
(*   - close_with_confirm / cancel_lower_with_confirm (Save draft/Discard) *)
(* and comments/data.merge_draft_entries (rows sorted by last_ts, an issue *)
(* draft matched to the PR-level row when one exists).                     *)
(*                                                                         *)
(* One review target, GitHub mode (refresh is asynchronous). Each Neovim   *)
(* callback is one atomic step. Draft keys: one issue draft (I) and two    *)
(* line drafts (L1, L2); one review thread row (T) that always exists; the *)
(* PR-level row (P) exists once a PR comment is on GitHub (remotePr) AND   *)
(* the browser has fetched it (knownPr: browser.issue_comments).           *)
(*                                                                         *)
(* Guards (PRD 制約), each switchable by one constant:                     *)
(*   GuardCapture : the key is captured when `d` is pressed (FALSE: the    *)
(*                  Yes callback re-reads current_entry()).                *)
(*   GuardConfirm : delete only on Yes (FALSE: any answer deletes).        *)
(*   GuardLower   : Yes clears the lower pane when it holds the deleted    *)
(*                  draft restored and unedited (FALSE: left as is).       *)
(*   GuardSync    : Yes rebuilds the list at once from local data (the     *)
(*                  current PR comments + list_drafts()), like refresh's   *)
(*                  callback body, and may also start refresh()            *)
(*                  (FALSE: Yes only starts refresh()).                    *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS I, L1, L2,     \* draft keys (issue, line, line)
          T, P,          \* review thread row, PR-level row
          None,
          MaxClock,      \* bound on last_ts updates (state space)
          GuardCapture, GuardConfirm, GuardLower, GuardSync

DraftKeys == {I, L1, L2}
RowIds    == DraftKeys \cup {T, P}
\* Draft bodies: value k is "the original body of k"; "typed" is any text the
\* user typed into the lower pane.
Vals      == DraftKeys \cup {"typed"}

VARIABLES
    store,     \* [DraftKeys -> Vals \cup {"none"}]   drafts.json
    ts,        \* [RowIds -> Nat]                     last_ts (saved_at / created_at)
    clock,
    remotePr,  \* a PR-level comment exists on GitHub
    knownPr,   \* the browser's issue_comments include it (last fetch)
    open,      \* browser open
    entries,   \* Seq(RowIds)   browser.entries / local `entries`
    idx,       \* browser.current_entry_idx
    dialog,    \* None, or the row key `d` was pressed on (vim.ui.select open)
    refreshPending, \* a refresh() whose gh callback has not run yet
    lowerKey,  \* lower_key_for_entry(current entry, browser.mode): I or None
    lowerVal,  \* lower pane text: "none" (empty) | Vals | "busy" (Submitting...)
    restored,  \* lower text equals browser.restored_draft (unedited restore)
    submitting,\* a lower-pane PR comment submit in flight
    submitSnap,\* drafts.revision snapshot at submit (approximated by the value)
    deleted,   \* ghost: keys deleted by d -> Yes
    awaiting,  \* ghost: keys deleted by Yes and not saved again since
    wrong,     \* ghost: a Yes deleted another draft / kept the pressed one
    other      \* ghost: a Yes deleted a draft other than the pressed one

vars == <<store, ts, clock, remotePr, knownPr, open, entries, idx, dialog,
          refreshPending, lowerKey, lowerVal, restored, submitting, submitSnap,
          deleted, awaiting, wrong, other>>

-----------------------------------------------------------------------------
(* merge_draft_entries: rows present for a store and the known PR comments. *)
Rows(st, pr) ==
    {k \in DraftKeys : st[k] # "none" /\ ~(k = I /\ pr)}
    \cup {T} \cup (IF pr THEN {P} ELSE {})

\* table.sort by last_ts descending (ts values are distinct).
RECURSIVE SortRows(_, _)
SortRows(S, t) ==
    IF S = {} THEN <<>>
    ELSE LET m == CHOOSE x \in S : \A y \in S : t[x] >= t[y]
         IN <<m>> \o SortRows(S \ {m}, t)

Range(s) == {s[i] : i \in 1..Len(s)}

Clamp(i, n) == IF i > n THEN n ELSE IF i < 1 THEN 1 ELSE i

\* lower_key_for_entry: issue draft row / PR-level row -> new_pr_comment (I);
\* a line draft row -> no key; the thread row -> its reply key (reply drafts
\* are out of this model: None).
KeyOf(row) == IF row \in {I, P} THEN I ELSE None

\* update_right_panes(entry) from lower text lv / restored flag rs: replace
\* the lower text when it is empty or an unedited restore; keep user-typed
\* (and "Submitting...") text.
UpdateRightFrom(row, st, lv, rs) ==
    LET k == KeyOf(row) IN
    /\ lowerKey' = k
    /\ IF lv = "none" \/ rs
       THEN LET v == IF k # None /\ st[k] # "none" THEN st[k] ELSE "none" IN
            /\ lowerVal' = v
            /\ restored' = (v # "none")
       ELSE /\ lowerVal' = lv /\ restored' = rs
UpdateRight(row, st) == UpdateRightFrom(row, st, lowerVal, restored)

\* Keys whose store becomes non-empty leave `awaiting` (saved again on purpose).
Await(aw, st) == {k \in aw : st[k] = "none"}

-----------------------------------------------------------------------------
Init ==
    /\ store = [k \in DraftKeys |-> k]
    /\ ts \in {f \in [RowIds -> 0..4] :
                 f[P] = 0 /\ \A x, y \in RowIds \ {P} : x # y => f[x] # f[y]
                 /\ \A z \in RowIds \ {P} : f[z] >= 1}
    /\ clock = 4
    /\ remotePr = FALSE
    /\ knownPr = FALSE
    /\ open = TRUE
    /\ entries = SortRows(Rows(store, FALSE), ts)
    /\ idx = 1
    /\ dialog = None
    /\ refreshPending = FALSE
    \* create_browser: update_right_panes(entries[1]) on an empty lower pane
    /\ lowerKey = KeyOf(entries[1])
    /\ lowerVal = IF KeyOf(entries[1]) # None THEN store[I] ELSE "none"
    /\ restored = (KeyOf(entries[1]) # None)
    /\ submitting = FALSE
    /\ submitSnap = "none"
    /\ deleted = {}
    /\ awaiting = {}
    /\ wrong = FALSE
    /\ other = FALSE

(* CursorMoved in the list pane (the user is not in the select). *)
Move(i) ==
    /\ open /\ dialog = None
    /\ i \in 1..Len(entries) /\ i # idx
    /\ idx' = i
    /\ UpdateRight(entries[i], store)
    /\ UNCHANGED <<store, ts, clock, remotePr, knownPr, open, entries, dialog,
                   refreshPending, submitting, submitSnap, deleted, awaiting, wrong, other>>

(* `d` on a draft row (list or thread pane): vim.ui.select opens. *)
PressD ==
    /\ open /\ dialog = None
    /\ idx \in 1..Len(entries) /\ entries[idx] \in DraftKeys
    /\ dialog' = entries[idx]
    /\ UNCHANGED <<store, ts, clock, remotePr, knownPr, open, entries, idx,
                   refreshPending, lowerKey, lowerVal, restored, submitting,
                   submitSnap, deleted, awaiting, wrong, other>>

\* The key the Yes callback deletes.
Target == IF GuardCapture THEN dialog
          ELSE IF idx \in 1..Len(entries) /\ entries[idx] \in DraftKeys
               THEN entries[idx] ELSE None

(* drafts.remove(target), the lower pane clear, then the list update. *)
DeleteTarget(tg) ==
    LET st == IF tg # None THEN [store EXCEPT ![tg] = "none"] ELSE store
        clr == GuardLower /\ tg # None /\ lowerKey = tg /\ restored
        lv == IF clr THEN "none" ELSE lowerVal
        rs == IF clr THEN FALSE ELSE restored
    IN
    /\ store' = st
    /\ deleted' = IF tg # None THEN deleted \cup {tg} ELSE deleted
    /\ awaiting' = IF tg # None THEN awaiting \cup {tg} ELSE awaiting
    \* wrong: another draft was deleted, or the pressed draft is still there
    \* (one already gone, e.g. removed by a submit meanwhile, needs nothing).
    /\ wrong' = (wrong \/ (tg # None /\ tg # dialog)
                       \/ (tg = None /\ store[dialog] # "none"))
    /\ other' = (other \/ (tg # None /\ tg # dialog))
    /\ IF GuardSync /\ open
       THEN \* synchronous rebuild from local data, as refresh's callback body
            LET new == SortRows(Rows(st, knownPr), ts)
                ni  == Clamp(idx, Len(new))
            IN /\ entries' = new
               /\ idx' = ni
               /\ UpdateRightFrom(new[ni], st, lv, rs)
               \* the GitHub refetch is optional
               /\ \E b \in BOOLEAN : refreshPending' = (refreshPending \/ b)
       ELSE /\ UNCHANGED <<entries, idx, lowerKey>>
            /\ lowerVal' = lv /\ restored' = rs
            /\ refreshPending' = (refreshPending \/ open)

(* The select's callback with Yes. *)
AnswerYes ==
    /\ dialog # None
    /\ DeleteTarget(Target)
    /\ dialog' = None
    /\ UNCHANGED <<ts, clock, remotePr, knownPr, open, submitting, submitSnap>>

(* The select's callback with No, or nil (dismissed). *)
AnswerNo ==
    /\ dialog # None
    /\ IF GuardConfirm
       THEN UNCHANGED <<store, deleted, awaiting, wrong, other, entries, idx, lowerKey,
                        lowerVal, restored, refreshPending>>
       ELSE DeleteTarget(Target)
    /\ dialog' = None
    /\ UNCHANGED <<ts, clock, remotePr, knownPr, open, submitting, submitSnap>>

(* `R` in the browser: refresh() starts (its gh callback comes later). *)
PressR ==
    /\ open /\ dialog = None /\ ~refreshPending
    /\ refreshPending' = TRUE
    /\ UNCHANGED <<store, ts, clock, remotePr, knownPr, open, entries, idx,
                   dialog, lowerKey, lowerVal, restored, submitting, submitSnap,
                   deleted, awaiting, wrong, other>>

(* Someone posts a PR-level comment on GitHub (newest last_ts). *)
RemoteComment ==
    /\ clock < MaxClock
    /\ remotePr' = TRUE
    /\ clock' = clock + 1
    /\ ts' = [ts EXCEPT ![P] = clock + 1]
    /\ UNCHANGED <<store, knownPr, open, entries, idx, dialog, refreshPending,
                   lowerKey, lowerVal, restored, submitting, submitSnap,
                   deleted, awaiting, wrong, other>>

(* refresh()'s fetch_issue_comments callback: the response may or may not   *)
(* include the PR comments posted so far (served before / after them);      *)
(* rebuild from it and list_drafts() at callback time, clamp the index,     *)
(* update_right_panes(new_entries[new_idx]).                                 *)
FinishRefresh ==
    /\ refreshPending
    /\ refreshPending' = FALSE
    /\ \E b \in BOOLEAN :
         LET kp == knownPr \/ (b /\ remotePr) IN
         /\ knownPr' = kp
         /\ IF open
            THEN LET new == SortRows(Rows(store, kp), ts)
                     ni  == Clamp(idx, Len(new))
                 IN /\ entries' = new
                    /\ idx' = ni
                    /\ UpdateRight(new[ni], store)
            ELSE UNCHANGED <<entries, idx, lowerKey, lowerVal, restored>>
    /\ UNCHANGED <<store, ts, clock, remotePr, open, dialog, submitting,
                   submitSnap, deleted, awaiting, wrong, other>>

(* The user types in the lower pane / empties it. *)
Type ==
    /\ open /\ dialog = None /\ ~submitting
    /\ lowerVal # "typed"
    /\ lowerVal' = "typed" /\ restored' = FALSE
    /\ UNCHANGED <<store, ts, clock, remotePr, knownPr, open, entries, idx,
                   dialog, refreshPending, lowerKey, submitting, submitSnap,
                   deleted, awaiting, wrong, other>>
ClearText ==
    /\ open /\ dialog = None /\ ~submitting
    /\ lowerVal \in Vals
    /\ lowerVal' = "none" /\ restored' = FALSE
    /\ UNCHANGED <<store, ts, clock, remotePr, knownPr, open, entries, idx,
                   dialog, refreshPending, lowerKey, submitting, submitSnap,
                   deleted, awaiting, wrong, other>>

(* <CR> in the lower pane in new_pr_comment mode: the PR comment request. *)
SubmitStart ==
    /\ open /\ dialog = None /\ ~submitting /\ clock < MaxClock
    /\ lowerKey = I /\ lowerVal \in Vals
    /\ submitting' = TRUE
    /\ submitSnap' = store[I]
    /\ lowerVal' = "busy" /\ restored' = FALSE
    /\ UNCHANGED <<store, ts, clock, remotePr, knownPr, open, entries, idx,
                   dialog, refreshPending, lowerKey, deleted, awaiting, wrong, other>>

(* restore_lower_after_submit (success): the comment is on GitHub;          *)
(* remove_if_unchanged(I), lower cleared, mode from current_entry(),         *)
(* refresh(). The browser learns the comment only from that refresh.         *)
SubmitDone ==
    /\ submitting
    /\ submitting' = FALSE
    /\ store' = IF store[I] = submitSnap THEN [store EXCEPT ![I] = "none"] ELSE store
    /\ remotePr' = TRUE
    /\ clock' = clock + 1
    /\ ts' = [ts EXCEPT ![P] = clock + 1]
    /\ lowerVal' = "none" /\ restored' = FALSE
    /\ lowerKey' = IF open /\ idx \in 1..Len(entries) /\ entries[idx] = P
                   THEN I ELSE None
    /\ refreshPending' = (refreshPending \/ open)
    /\ awaiting' = Await(awaiting, store')
    /\ UNCHANGED <<knownPr, open, entries, idx, dialog, submitSnap, deleted, wrong, other>>

\* on_close: close_browser, or cancel_lower (clear, mode from current_entry()).
CloseEffect(closeBrowser) ==
    IF closeBrowser
    THEN /\ open' = FALSE
         /\ UNCHANGED <<lowerKey, lowerVal, restored>>
    ELSE /\ open' = open
         /\ lowerVal' = "none" /\ restored' = FALSE
         /\ lowerKey' = IF idx \in 1..Len(entries) /\ entries[idx] = P THEN I ELSE None

(* close_with_confirm (closeBrowser = TRUE) / cancel_lower_with_confirm.    *)
(* key = lower_key_for_entry(current_entry(), mode); dirty = text differs    *)
(* from drafts.get(key). choice: "save" / "discard" / "plain".               *)
Close(closeBrowser, choice) ==
    /\ open /\ dialog = None /\ ~submitting
    /\ LET k == lowerKey
           orig == IF k # None THEN store[k] ELSE "none"
           dirty == lowerVal # orig
       IN
       \/ /\ (~dirty \/ k = None) /\ choice = "plain"
          /\ UNCHANGED <<store, ts, clock, awaiting>>
          /\ CloseEffect(closeBrowser)
       \/ /\ dirty /\ k # None /\ choice = "save" /\ clock < MaxClock
          /\ store' = [store EXCEPT ![k] = lowerVal]   \* set("") removes
          /\ clock' = clock + 1
          /\ ts' = [ts EXCEPT ![k] = clock + 1]
          /\ awaiting' = Await(awaiting, store')
          /\ CloseEffect(closeBrowser)
       \/ /\ dirty /\ k # None /\ choice = "discard"
          /\ store' = [store EXCEPT ![k] = "none"]
          /\ UNCHANGED <<ts, clock, awaiting>>
          /\ CloseEffect(closeBrowser)
    /\ UNCHANGED <<remotePr, knownPr, entries, idx, dialog, refreshPending,
                   submitting, submitSnap, deleted, wrong, other>>

Next ==
    \/ \E i \in 1..5 : Move(i)
    \/ PressD \/ AnswerYes \/ AnswerNo
    \/ PressR \/ FinishRefresh \/ RemoteComment
    \/ Type \/ ClearText
    \/ SubmitStart \/ SubmitDone
    \/ \E b \in BOOLEAN, c \in {"plain", "save", "discard"} : Close(b, c)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Properties *)

TypeOK ==
    /\ store \in [DraftKeys -> Vals \cup {"none"}]
    /\ dialog \in DraftKeys \cup {None}
    /\ lowerKey \in {I, None}
    /\ lowerVal \in Vals \cup {"none", "busy"}

\* AC12/AC13: a Yes deletes exactly the draft of the row `d` was pressed on.
OnlyPressedDeleted == ~wrong

\* AC12/AC13 (the stricter half): a Yes never deletes a draft other than the
\* pressed one.
NoOtherDraftDeleted == ~other

\* AC8: the body of a draft deleted by d -> Yes never comes back under any key
\* (e.g. through the lower pane's "Save draft").
NoResurrection == \A k \in deleted : \A j \in DraftKeys : store[j] # k

\* AC4/AC5: answering No (or dismissing) changes no draft.
NoDeleteOnNo == [][AnswerNo => store' = store]_vars

\* AC6/AC18: once Yes has deleted a draft, its row is not in the list (unless
\* the browser closed or the draft was saved again), whatever refresh arrives.
RowGoneOnYes == open => \A k \in awaiting : k \notin Range(entries)
=============================================================================
