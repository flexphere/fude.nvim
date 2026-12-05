local M = {}
local config = require("fude.config")
local gh = require("fude.gh")
local data = require("fude.comments.data")
local is_null = require("fude.util").is_null

--- Apply per-thread info (outdated/resolved) from thread_info_map to comments.
--- Note: We intentionally do NOT set original_line here to prevent outdated comments
--- from appearing in comment_map (and thus being displayed at wrong positions in the editor).
--- Outdated comments are displayed only in FudeReviewListComments.
--- thread_info_map is keyed by the thread's root comment ID (the GraphQL query fetches
--- only the top-level comment per thread), so is_outdated is applied to root comments
--- only (matching the previous behavior), while is_resolved — a per-thread state — is
--- also propagated to replies via in_reply_to_id.
--- @param comments table[] array of comment objects
--- @param thread_info_map table<number, table> { [root_comment_id] = { is_outdated, is_resolved, original_line } }
--- @param opts table { apply_outdated = boolean, apply_resolved = boolean, pending_review_id = number|nil }
local function apply_thread_info(comments, thread_info_map, opts)
	-- Fallback index for threads whose root comment was deleted on GitHub: the
	-- GraphQL "root" is then the earliest surviving reply, whose in_reply_to_id
	-- still points at the deleted root — the same id its sibling replies carry.
	local info_by_parent = {}
	for _, c in ipairs(comments) do
		local info = thread_info_map[c.id]
		if info and not is_null(c.in_reply_to_id) then
			info_by_parent[c.in_reply_to_id] = info
		end
	end
	for _, c in ipairs(comments) do
		local info = thread_info_map[c.id]
		if opts.apply_outdated and info and info.is_outdated then
			c.is_outdated = true
		end
		-- Never mark unsubmitted pending comments as resolved: the user's own
		-- pending reply on a resolved thread still needs attention, so the line
		-- must not render as fully resolved (nor be hidden by the visibility toggle).
		local is_pending = opts.pending_review_id ~= nil and c.pull_request_review_id == opts.pending_review_id
		if opts.apply_resolved and not is_pending then
			local thread_info = info
			if not thread_info and not is_null(c.in_reply_to_id) then
				thread_info = thread_info_map[c.in_reply_to_id] or info_by_parent[c.in_reply_to_id]
			end
			if thread_info and thread_info.is_resolved then
				c.is_resolved = true
			end
		end
	end
end

--- Record the viewer's pending review (or its absence) from a reviews listing.
--- @param state table
--- @param reviews table[]|nil
local function apply_pending_review(state, reviews)
	local pending_review = nil
	for _, review in ipairs(reviews or {}) do
		if review.state == "PENDING" then
			pending_review = review
			break
		end
	end
	if pending_review then
		state.pending_review_id = pending_review.id
		state.pending_review_node_id = pending_review.node_id
	else
		state.pending_review_id = nil
		state.pending_review_node_id = nil
		state.pending_comments = {}
	end
end

--- Fetch all PR review comments and build the lookup map.
--- GET /pulls/{pr}/comments does not include pending review comments,
--- so when a pending review exists, also fetches from the review-specific endpoint
--- and builds pending_comments from the same data.
--- Also fetches outdated info via GraphQL and merges it into comments.
--- The requests run in parallel and the result is assembled once all are in.
--- With `opts.detect_pending`, the reviews listing (which tells whether the
--- viewer has a pending review) runs alongside them too, and the pending
--- review's comments are requested as soon as it reports one.
--- @param callback fun()|nil optional callback invoked after comments are applied
--- @param opts table|nil { silent = boolean, detect_pending = boolean }
local function fetch_comments(callback, opts)
	local state = config.state
	if not state.pr_number then
		if callback then
			callback()
		end
		return
	end
	local silent = opts and opts.silent
	local repo = require("fude.drafts").repo_slug(state.pr_url)

	-- Review threads are fetched only when needed:
	--   - outdated info is enabled (thread_info_map needed for display)
	--   - or resolved info is enabled (thread_info_map needed for display)
	--   - or pending review exists (thread_map needed for GraphQL reply mutation)
	-- When none applies, the GraphQL call is skipped entirely. If a reply is later
	-- attempted, reply_to_comment lazily refreshes thread_map on cache miss.
	local need_outdated = not (config.opts.outdated and config.opts.outdated.show == false)
	local need_resolved = not (config.opts.resolved and config.opts.resolved.show == false)

	local results = {}
	-- One count per request in flight, plus one held while requests are being
	-- started, so a callback that answers at once cannot finish the barrier early.
	local remaining = 1
	local finish

	local function settle()
		remaining = remaining - 1
		if remaining == 0 then
			finish()
		end
	end

	local threads_started = false
	local function start_threads()
		if threads_started then
			return
		end
		threads_started = true
		remaining = remaining + 1
		gh.get_review_threads(state.pr_number, function(err, thread_info_map, thread_map)
			results.threads = { err = err, info = thread_info_map, map = thread_map }
			settle()
		end, repo)
	end

	local review_comments_started = false
	local function start_review_comments()
		if review_comments_started or not state.pending_review_id then
			return
		end
		review_comments_started = true
		remaining = remaining + 1
		gh.get_review_comments(state.pr_number, state.pending_review_id, function(err, rev_comments)
			results.review_comments = { err = err, comments = rev_comments }
			settle()
		end)
	end

	--- Start the requests that depend on whether a pending review exists.
	local function start_pending_dependent()
		start_review_comments()
		if state.pending_review_id ~= nil then
			start_threads()
		end
	end

	function finish()
		if results.comments_err then
			vim.notify("fude.nvim: Failed to fetch comments: " .. results.comments_err, vim.log.levels.WARN)
			if callback then
				callback()
			end
			return
		end
		local comments = results.comments or {}

		if state.pending_review_id then
			local rev = results.review_comments
			if rev and not rev.err and rev.comments then
				-- Review-specific endpoint returns `position` instead of `line`.
				-- Convert to `line` using diff_hunk so build_comment_map can index them.
				for _, c in ipairs(rev.comments) do
					if is_null(c.line) and is_null(c.original_line) then
						c.line = data.line_from_diff_hunk(c.diff_hunk, c.position)
					end
				end
				vim.list_extend(comments, rev.comments)
				-- Also build pending_comments from the same data
				state.pending_comments = data.build_pending_comments_from_review(rev.comments)
			else
				-- On error, preserve existing state.pending_comments
				-- (they were synced to GitHub; we just can't fetch them back yet).
				-- Merge local pending data into comments for display.
				comments =
					data.merge_pending_into_comments(comments, state.pending_comments, state.pending_review_id, state.github_user)
			end
		else
			state.pending_comments = {}
		end

		local need_thread_map = state.pending_review_id ~= nil
		-- Clear stale thread_map when no longer needed (e.g. after pending review is submitted).
		if not need_thread_map then
			state.thread_map = {}
		end
		local threads = results.threads
		if threads then
			if threads.err then
				vim.notify("fude.nvim: Failed to fetch review threads: " .. threads.err, vim.log.levels.DEBUG)
			else
				if need_thread_map then
					state.thread_map = threads.map or {}
				end
				if (need_outdated or need_resolved) and threads.info then
					apply_thread_info(comments, threads.info, {
						apply_outdated = need_outdated,
						apply_resolved = need_resolved,
						pending_review_id = state.pending_review_id,
					})
				end
			end
		end

		state.comments = comments
		state.comment_map = data.build_comment_map(comments)
		require("fude.ui").refresh_extmarks()
		-- Per-file comment counts in the side panel (a no-op when it is closed)
		require("fude.ui.sidepanel").refresh()
		if not silent then
			vim.notify(string.format("fude.nvim: Loaded %d comments", #comments), vim.log.levels.INFO)
		end
		if callback then
			callback()
		end
	end

	remaining = remaining + 1
	gh.get_pr_comments(state.pr_number, function(err, comments)
		results.comments_err = err
		results.comments = comments
		settle()
	end)
	if need_outdated or need_resolved then
		start_threads()
	end
	if opts and opts.detect_pending then
		remaining = remaining + 1
		gh.get_reviews(state.pr_number, function(err, reviews)
			if err then
				-- Still assemble the comments with the pending state already known
				vim.notify("fude.nvim: Failed to fetch reviews: " .. err, vim.log.levels.DEBUG)
			else
				apply_pending_review(state, reviews)
			end
			start_pending_dependent()
			settle()
		end)
	else
		start_pending_dependent()
	end
	settle()
end

--- Fetch the PR-level conversation (issue comments plus submitted review
--- bodies, see `data.build_pr_level_comments`) with the two listings requested
--- in parallel. Each listing that fails is treated as empty so the other is
--- still shown; the failure is logged at DEBUG. The callback always receives
--- an array.
--- @param pr_number number|nil
--- @param callback fun(pr_comments: table[])
function M.fetch_pr_level_comments(pr_number, callback)
	if not pr_number then
		callback({})
		return
	end
	local results = {}
	local ops = {
		{
			key = "issue_comments",
			run = function(cb)
				gh.get_issue_comments(pr_number, cb)
			end,
		},
		{
			key = "reviews",
			run = function(cb)
				gh.get_reviews(pr_number, cb)
			end,
		},
	}
	local remaining = #ops
	for _, op in ipairs(ops) do
		op.run(function(err, items)
			if err then
				vim.notify("fude.nvim: Failed to fetch " .. op.key .. ": " .. err, vim.log.levels.DEBUG)
			else
				results[op.key] = items
			end
			remaining = remaining - 1
			if remaining == 0 then
				callback(data.build_pr_level_comments(results.issue_comments, results.reviews))
			end
		end)
	end
end

--- Error returned by `submit_as_review` while an earlier submit is in flight.
M.SUBMIT_IN_PROGRESS_ERROR = "A review is already being submitted"

-- PRs with a review submit request in flight, keyed by `submit_key`. Module-
-- local rather than on `config.state`: a stop -> start during the request
-- replaces the state table, and the new session must still not send the same
-- review again. Every request reports back (`gh.run` calls its callback even
-- when the process cannot start), so an entry never outlives its request.
local submitting = {}

--- The key a PR's in-flight submit is tracked under: the PR URL (owner/repo
--- and number), else the number alone.
--- @param state table
--- @return string|nil
local function submit_key(state)
	if state.pr_url then
		return state.pr_url
	end
	if state.pr_number then
		return "#" .. tostring(state.pr_number)
	end
	return nil
end

--- Whether a review submit request is in flight for the current PR.
--- @return boolean
function M.is_submitting_review()
	local key = submit_key(config.state)
	return key ~= nil and submitting[key] == true
end

--- Forget every in-flight submit (tests only).
function M._reset_submitting()
	submitting = {}
end

--- Submit pending review or create a new review with event and body.
--- If a pending review exists on GitHub, submits it (with or without comments).
--- Otherwise, creates a new review. APPROVE works without body; COMMENT and
--- REQUEST_CHANGES require a body (GitHub API constraint).
--- Only one submit per PR runs at a time: the input closes before the request
--- is sent, so a second `:FudeReviewSubmit` during a slow request would post
--- the same review again (a second APPROVE). The second call fails with
--- `SUBMIT_IN_PROGRESS_ERROR` until the first one's response arrives, also
--- across a stop -> start of the review.
--- A response that arrives after the session was reset still reports its
--- outcome through `callback` (the review was or was not posted on GitHub,
--- and the caller's draft is not session state), but changes no state.
--- @param event string "COMMENT", "APPROVE", or "REQUEST_CHANGES"
--- @param body string|nil review body (optional for APPROVE, required for others)
--- @param callback fun(err: string|nil)
function M.submit_as_review(event, body, callback)
	local state = config.state
	if not state.active or not state.pr_number then
		callback("Not active")
		return
	end
	local key = submit_key(state)
	if submitting[key] then
		callback(M.SUBMIT_IN_PROGRESS_ERROR)
		return
	end

	local captured_state = state

	-- If we have a pending review on GitHub, submit it
	if state.pending_review_id then
		submitting[key] = true
		gh.submit_review(state.pr_number, state.pending_review_id, event, body, function(err, _)
			submitting[key] = nil
			if err then
				callback(err)
				return
			end

			if config.state == captured_state then
				-- Clear pending state
				state.pending_review_id = nil
				state.pending_review_node_id = nil
				state.pending_comments = {}

				require("fude.ui").refresh_extmarks()
				fetch_comments()
			end

			callback(nil)
		end)
		return
	end

	-- No pending review on GitHub — create a new review.
	-- APPROVE works without body; COMMENT/REQUEST_CHANGES require body.
	local has_body = body and body ~= ""
	if not has_body and event ~= "APPROVE" then
		callback("Review body is required for " .. event)
		return
	end

	local sha, sha_err = gh.get_head_sha()
	if not sha then
		callback(sha_err or "Failed to get HEAD SHA")
		return
	end

	submitting[key] = true
	gh.create_review(state.pr_number, sha, body, event, {}, function(err, _)
		submitting[key] = nil
		if err then
			callback(err)
			return
		end

		if config.state == captured_state then
			fetch_comments()
		end

		callback(nil)
	end)
end

--- Load all comment data: detect the pending review and fetch the comments,
--- in parallel (see fetch_comments' `detect_pending`).
--- This is the main entry point for initializing comment state on start.
--- For refreshing after mutations (submit, reply, sync), use fetch_comments directly.
--- @param callback fun()|nil optional callback invoked after comments are loaded
--- @param opts table|nil { silent = boolean } suppress notifications when true
function M.load_comments(callback, opts)
	fetch_comments(callback, { silent = opts and opts.silent, detect_pending = true })
end

--- Sync pending comments to GitHub as a pending review.
--- This will delete any existing pending review and create a new one with all comments.
--- @param callback fun(err: string|nil)
function M.sync_pending_review(callback)
	local state = config.state
	if not state.active or not state.pr_number then
		callback("Not active")
		return
	end

	local sha, sha_err = gh.get_head_sha()
	if not sha then
		callback(sha_err or "Failed to get HEAD SHA")
		return
	end

	local comments_array = data.pending_comments_to_array(state.pending_comments)

	-- If no pending comments, just delete any existing pending review
	if #comments_array == 0 then
		if state.pending_review_id then
			gh.delete_review(state.pr_number, state.pending_review_id, function(err)
				if not err then
					state.pending_review_id = nil
					state.pending_review_node_id = nil
				end
				callback(err)
			end)
		else
			callback(nil)
		end
		return
	end

	local function create_new_review()
		gh.create_pending_review(state.pr_number, sha, comments_array, function(err, review_data)
			if err then
				callback(err)
				return
			end
			state.pending_review_id = review_data and review_data.id
			state.pending_review_node_id = review_data and review_data.node_id

			if not state.pending_review_id then
				-- Review was created but ID is missing; skip comment fetch and let
				-- fetch_comments handle it later.
				callback(nil)
				fetch_comments()
				return
			end

			-- Fetch actual comment IDs from GitHub before merging into comment_map.
			-- This ensures synthetic comments have real IDs for edit/delete operations.
			gh.get_review_comments(state.pr_number, state.pending_review_id, function(rev_err, rev_comments)
				if not rev_err and rev_comments then
					for _, c in ipairs(rev_comments) do
						if is_null(c.line) and is_null(c.original_line) then
							c.line = data.line_from_diff_hunk(c.diff_hunk, c.position)
						end
					end
					state.pending_comments = data.build_pending_comments_from_review(rev_comments)

					-- Merge pending comments into comment_map for immediate display
					local merged, merged_map = data.merge_pending_into_comments(
						state.comments,
						state.pending_comments,
						state.pending_review_id,
						state.github_user
					)
					state.comments = merged
					state.comment_map = merged_map
					require("fude.ui.sidepanel").refresh()
				end
				-- On rev_err: skip merge (pending_comments may lack real IDs),
				-- let fetch_comments handle display later.

				callback(nil)

				-- fetch_comments also fetches pending review comments when pending_review_id is set
				fetch_comments()
			end)
		end)
	end

	-- If there's an existing pending review, delete it first
	if state.pending_review_id then
		gh.delete_review(state.pr_number, state.pending_review_id, function(err)
			if err then
				-- Ignore delete error (review might already be gone)
				vim.notify("fude.nvim: Note: " .. err, vim.log.levels.DEBUG)
			end
			state.pending_review_id = nil
			state.pending_review_node_id = nil
			create_new_review()
		end)
	else
		create_new_review()
	end
end

--- Whether the user has (or is creating) a pending review.
--- pending_comments is filled before the first sync_pending_review round-trip
--- sets pending_review_id, so both are checked to cover that window.
--- @return boolean
function M.has_pending_review()
	local state = config.state
	return state.pending_review_id ~= nil or next(state.pending_comments or {}) ~= nil
end

--- Post a single (non-review) line comment that is published immediately.
--- GitHub rejects this while the user has a pending review, so it fails
--- early instead of waiting for the 422.
--- @param path string repo-relative file path
--- @param start_line number
--- @param end_line number
--- @param body string comment body
--- @param callback fun(err: string|nil)
function M.create_single_comment(path, start_line, end_line, body, callback)
	local state = config.state
	if not state.active or not state.pr_number then
		callback("Not active")
		return
	end
	if M.has_pending_review() then
		callback("Cannot post a single comment while a pending review exists")
		return
	end

	local sha, sha_err = gh.get_head_sha()
	if not sha then
		callback(sha_err or "Failed to get HEAD SHA")
		return
	end

	local captured_state = state
	local function on_done(err, _)
		if err then
			callback(err)
			return
		end
		-- The comment is on GitHub either way, so the caller still hears about
		-- it; only the refresh is skipped when the session changed meanwhile.
		callback(nil)
		if config.state == captured_state then
			fetch_comments()
		end
	end

	if start_line == end_line then
		gh.create_comment(state.pr_number, sha, path, end_line, body, on_done)
	else
		gh.create_comment_range(state.pr_number, sha, path, start_line, end_line, body, on_done)
	end
end

--- Reply to a review comment on GitHub.
--- When a pending review exists, the REST `pulls/{pr}/comments/{id}/replies`
--- endpoint fails with 422, so we use the GraphQL `addPullRequestReviewThreadReply`
--- mutation instead, which attaches the reply to the pending review (also pending).
--- @param comment_id number target comment ID (must be top-level)
--- @param body string reply body
--- @param callback fun(err: string|nil)
function M.reply_to_comment(comment_id, body, callback)
	local state = config.state
	if not state.active or not state.pr_number then
		callback("Not active")
		return
	end

	if state.pending_review_id and state.pending_review_node_id then
		local function reply_via_graphql(thread_id)
			gh.add_review_thread_reply(thread_id, state.pending_review_node_id, body, function(err, _)
				if err then
					callback(err)
					return
				end
				callback(nil)
				fetch_comments()
			end)
		end

		local cached_thread_id = state.thread_map and state.thread_map[comment_id]
		if cached_thread_id then
			reply_via_graphql(cached_thread_id)
			return
		end

		-- Cache miss (e.g. comment created since last fetch). Refresh and retry.
		gh.get_review_threads(state.pr_number, function(err, _, thread_map)
			if err then
				callback("Failed to resolve review thread: " .. err)
				return
			end
			state.thread_map = thread_map or {}
			local resolved = state.thread_map[comment_id]
			if not resolved then
				callback("Could not resolve review thread for comment " .. tostring(comment_id))
				return
			end
			reply_via_graphql(resolved)
		end, require("fude.drafts").repo_slug(state.pr_url))
		return
	end

	gh.reply_to_comment(state.pr_number, comment_id, body, function(err, _)
		if err then
			callback(err)
			return
		end
		callback(nil)
		fetch_comments()
	end)
end

--- Toggle the resolved state of the review thread a comment belongs to.
--- The thread node ID and current state are fetched fresh: `state.thread_map` is
--- only kept while a pending review exists, and `is_resolved` is not set on
--- comments when `resolved.show` is false, so neither can tell the direction.
--- Only one toggle runs at a time: the direction is read from GitHub, so a
--- second toggle sent before the first lands would repeat it instead of undoing it.
--- @param comment_id number any comment of the thread
--- @param callback fun(err: string|nil, resolved: boolean|nil) resolved = new state
function M.toggle_resolved(comment_id, callback)
	local state = config.state
	if not state.active or not state.pr_number then
		callback("Not active")
		return
	end
	if state.resolving_thread then
		callback("Another resolve is still in progress")
		return
	end

	-- Kept on the session's state table, so a reset drops it with the session
	-- and a late callback only clears the old table's copy.
	state.resolving_thread = true
	local captured_state = state
	gh.get_review_threads(state.pr_number, function(err, thread_info_map, thread_map)
		if config.state ~= captured_state then
			captured_state.resolving_thread = false
			return
		end
		if err then
			captured_state.resolving_thread = false
			callback("Failed to fetch review threads: " .. err)
			return
		end
		thread_map = thread_map or {}
		local key = data.find_thread_key(comment_id, state.comments or {}, thread_map)
		if not key then
			captured_state.resolving_thread = false
			callback("Could not find the review thread for comment " .. tostring(comment_id))
			return
		end
		local info = (thread_info_map or {})[key]
		local new_resolved = not (info and info.is_resolved)
		gh.set_review_thread_resolved(thread_map[key], new_resolved, function(set_err, _)
			if config.state ~= captured_state then
				captured_state.resolving_thread = false
				return
			end
			if set_err then
				captured_state.resolving_thread = false
				callback(set_err)
				return
			end
			callback(nil, new_resolved)
			-- The lock is held until the refresh lands: a refresh started by a
			-- later toggle could otherwise finish first and be overwritten by this
			-- one's older state. Silent so "Loaded N comments" does not replace
			-- the result message.
			fetch_comments(function()
				captured_state.resolving_thread = false
			end, { silent = true })
		end)
	end, require("fude.drafts").repo_slug(state.pr_url))
end

--- Edit a submitted review comment on GitHub.
--- @param comment_id number target comment ID
--- @param body string new comment body
--- @param callback fun(err: string|nil)
function M.edit_comment(comment_id, body, callback)
	local state = config.state
	if not state.active or not state.pr_number then
		callback("Not active")
		return
	end

	gh.update_comment(comment_id, body, function(err, _)
		if err then
			callback(err)
			return
		end
		callback(nil)
		fetch_comments()
	end)
end

--- Delete a submitted review comment on GitHub.
--- @param comment_id number target comment ID
--- @param callback fun(err: string|nil)
function M.delete_comment(comment_id, callback)
	local state = config.state
	if not state.active or not state.pr_number then
		callback("Not active")
		return
	end

	gh.delete_comment(comment_id, function(err)
		if err then
			callback(err)
			return
		end
		callback(nil)
		fetch_comments()
	end)
end

return M
