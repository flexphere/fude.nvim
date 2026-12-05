local M = {}
local config = require("fude.config")
local diff = require("fude.diff")
local format = require("fude.ui.format")
local ui = require("fude.ui")
local data = require("fude.comments.data")
local sync = require("fude.comments.sync")
local pickers = require("fude.comments.pickers")
local drafts = require("fude.drafts")

-- Re-export data functions (facade)
M.build_comment_map = data.build_comment_map
M.find_next_comment_line = data.find_next_comment_line
M.find_prev_comment_line = data.find_prev_comment_line
M.find_comment_by_id = data.find_comment_by_id
M.get_comment_thread = data.get_comment_thread
M.parse_draft_key = data.parse_draft_key
M.build_pending_comments_from_review = data.build_pending_comments_from_review
M.build_review_comment_object = data.build_review_comment_object
M.merge_pending_into_comments = data.merge_pending_into_comments
M.pending_comments_to_array = data.pending_comments_to_array
M.get_comment_line_range = data.get_comment_line_range
M.get_multiline_ranges = data.get_multiline_ranges
M.get_reply_target_id = data.get_reply_target_id
M.build_submit_choices = data.build_submit_choices

-- Re-export sync functions (facade)
M.submit_as_review = sync.submit_as_review
M.is_submitting = sync.is_submitting
M.SUBMIT_IN_PROGRESS_ERROR = sync.SUBMIT_IN_PROGRESS_ERROR
M.load_comments = sync.load_comments
M.sync_pending_review = sync.sync_pending_review
M.reply_to_comment_sync = sync.reply_to_comment

--- Whether the active session is a local (pre-PR) review.
--- @return boolean
local function is_local_mode()
	return config.state.review_mode == "local"
end

--- Pick the comment backend for the active session (GitHub API or local JSONL).
--- Both expose load_comments / reply_to_comment / edit_comment / delete_comment
--- with identical callback signatures.
--- @return table backend module
local function get_backend()
	if is_local_mode() then
		return require("fude.comments.local_sync")
	end
	return sync
end

--- Whether an active session has a comment target (PR or local session).
--- @param state table config.state
--- @return boolean
local function has_review_target(state)
	return state.active and (state.pr_number ~= nil or state.local_session ~= nil)
end

--- Whether comment actions must be refused because the local review is in the
--- commit scope. That scope checks a past commit out, so the buffer is not the
--- working tree comments anchor to — creating or moving one there would record
--- a position that means nothing once the branch is restored, and showing or
--- jumping to one would point at unrelated lines. Notifies when it blocks, so
--- callers just `return`. The local backend refuses mutations on its own too
--- (`local_sync`), since the comment browser bypasses this facade.
--- @return boolean blocked
local function blocked_by_commit_scope()
	if not require("fude.local.session").in_commit_scope() then
		return false
	end
	vim.notify("fude.nvim: " .. require("fude.comments.local_sync").COMMIT_SCOPE_ERROR, vim.log.levels.WARN)
	return true
end

--- List all comments in the comment browser (facade over `pickers`).
function M.list_comments()
	if blocked_by_commit_scope() then
		return
	end
	pickers.list_comments()
end

--- Toggle editor visibility of resolved comments.
--- Only affects inline comment boxes (the virt_lines rendered in "inline"
--- comment style): refresh_extmarks skips resolved comments when hidden.
--- comment_map is left intact, so navigation, the comment viewer, virtualText
--- indicators, and the comment browser (FudeReviewListComments) always show
--- resolved threads regardless of this toggle.
--- @return boolean the new visibility
function M.toggle_resolved_visibility()
	local visible = config.toggle_show_resolved()
	ui.refresh_extmarks()
	return visible
end

--- Get comments at a specific file and line.
--- @param rel_path string repo-relative file path
--- @param line number line number
--- @return table[] comments
function M.get_comments_at(rel_path, line)
	return data.get_comments_at(config.state.comment_map, rel_path, line)
end

--- Get all line numbers with comments for a file.
--- @param rel_path string repo-relative file path
--- @return number[] sorted line numbers
function M.get_comment_lines(rel_path)
	return data.get_comment_lines(config.state.comment_map, rel_path)
end

--- Create a comment through the local backend (used by create/suggest flows).
--- @param buf number source buffer
--- @param rel_path string repo-relative path
--- @param start_line number
--- @param end_line number
--- @param kind string draft kind: "line" | "suggest"
--- @param initial_lines string[]|nil prefill for the input buffer (a saved draft takes precedence)
--- @param title string|nil input float title
--- @param cursor_pos table|nil input float initial cursor
local function create_local_comment(buf, rel_path, start_line, end_line, kind, initial_lines, title, cursor_pos)
	-- Best-effort re-anchor aid: the commented source lines at creation time.
	local context_lines = vim.api.nvim_buf_get_lines(buf, start_line - 1, end_line, false)
	local context = table.concat(context_lines, "\n")

	local draft_key = drafts.current_key(kind, rel_path, start_line, end_line)
	local draft_body = drafts.get(draft_key)
	if draft_body then
		initial_lines = vim.split(format.normalize_newlines(draft_body), "\n")
		if cursor_pos then
			-- Same clamp as suggest_change: a restored draft may be shorter than
			-- the ```suggestion template.
			cursor_pos = { math.min(cursor_pos[1], #initial_lines), cursor_pos[2] }
		end
	end

	ui.open_comment_input(function(comment_body, action)
		if action == "draft" then
			drafts.set(draft_key, comment_body)
			ui.refresh_extmarks()
			vim.notify("fude.nvim: Draft saved", vim.log.levels.INFO)
			return
		elseif action == "discard" then
			drafts.remove(draft_key)
			ui.refresh_extmarks()
			return
		end
		if comment_body then
			require("fude.comments.local_sync").create_comment(
				rel_path,
				start_line,
				end_line,
				comment_body,
				context,
				function(err)
					if err then
						vim.notify("fude.nvim: Failed to save comment: " .. err, vim.log.levels.ERROR)
						return
					end
					-- The local backend saves synchronously, so no newer draft can
					-- have been saved in between: drop it unconditionally.
					drafts.remove(draft_key)
					ui.refresh_extmarks()
					vim.notify("fude.nvim: Comment saved", vim.log.levels.INFO)
				end
			)
		end
		-- "cancel": leave any existing draft untouched
	end, {
		initial_lines = initial_lines,
		title = title,
		cursor_pos = cursor_pos,
		allow_draft = draft_key ~= nil and drafts.enabled(),
	})
end

--- Ask how a new GitHub line comment should be posted (pending review or single).
--- Evaluated on submit rather than on open so a pending review detected while
--- the input was open (e.g. by auto-reload) removes the single choice.
--- @param cb fun(kind: string|nil) "review" | "single", or nil when cancelled
local function pick_submit_kind(cb)
	local choices = data.build_submit_choices(sync.has_pending_review())
	if #choices == 1 then
		cb(choices[1].kind)
		return
	end
	vim.ui.select(choices, {
		prompt = "Post comment as:",
		format_item = function(item)
			return item.label
		end,
	}, function(choice)
		cb(choice and choice.kind or nil)
	end)
end

--- Post a single (non-review) comment and drop its draft on success.
--- @param rel_path string repo-relative path
--- @param start_line number
--- @param end_line number
--- @param body string comment body
--- @param draft_key string|nil local draft key to remove on success
--- @param label string notification noun ("Comment" / "Suggestion")
local function post_single_comment(rel_path, start_line, end_line, body, draft_key, label)
	-- The input is already closed, so the same location can be reopened and a
	-- new draft saved while the request is in flight; keep that newer draft.
	local draft_snapshot = drafts.revision(draft_key)
	sync.create_single_comment(rel_path, start_line, end_line, body, function(err)
		if err then
			vim.notify("fude.nvim: Failed to post " .. label:lower() .. ": " .. err, vim.log.levels.ERROR)
			return
		end
		drafts.remove_if_unchanged(draft_key, draft_snapshot)
		ui.refresh_extmarks()
		vim.notify("fude.nvim: " .. label .. " posted", vim.log.levels.INFO)
	end)
end

--- Create a new comment on the current line or visual selection.
--- @param is_visual boolean whether the comment is for a visual selection
function M.create_comment(is_visual)
	local state = config.state
	if not has_review_target(state) then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end
	if blocked_by_commit_scope() then
		return
	end

	local buf = vim.api.nvim_get_current_buf()
	local filepath = vim.api.nvim_buf_get_name(buf)
	local rel_path = diff.to_repo_relative(filepath)
	if not rel_path then
		vim.notify("fude.nvim: File not in repository", vim.log.levels.WARN)
		return
	end

	local start_line, end_line
	if is_visual then
		start_line = vim.fn.line("'<")
		end_line = vim.fn.line("'>")
	else
		start_line = vim.fn.line(".")
		end_line = start_line
	end

	if is_local_mode() then
		create_local_comment(buf, rel_path, start_line, end_line, "line", nil, nil, nil)
		return
	end

	local pending_key = rel_path .. ":" .. start_line .. ":" .. end_line
	local existing = state.pending_comments[pending_key]
	local draft_key = drafts.current_key("line", rel_path, start_line, end_line)
	local draft_body = drafts.get(draft_key)
	local initial_lines
	if draft_body then
		initial_lines = vim.split(format.normalize_newlines(draft_body), "\n")
	elseif existing then
		initial_lines = vim.split(format.normalize_newlines(existing.body), "\n")
	end

	ui.open_comment_input(function(comment_body, action)
		if action == "draft" then
			drafts.set(draft_key, comment_body)
			ui.refresh_extmarks()
			vim.notify("fude.nvim: Draft saved", vim.log.levels.INFO)
			return
		elseif action == "discard" then
			drafts.remove(draft_key)
			ui.refresh_extmarks()
			return
		end
		if comment_body and action == "single" then
			post_single_comment(rel_path, start_line, end_line, comment_body, draft_key, "Comment")
		elseif comment_body then
			-- Save as pending review on GitHub
			local comment_obj = data.build_review_comment_object(rel_path, start_line, end_line, comment_body)
			state.pending_comments[pending_key] = comment_obj
			local draft_snapshot = drafts.revision(draft_key)

			sync.sync_pending_review(function(err)
				vim.schedule(function()
					if err then
						vim.notify("fude.nvim: Failed to save pending: " .. err, vim.log.levels.ERROR)
						-- Remove from pending_comments on failure
						state.pending_comments[pending_key] = nil
					else
						-- Drop the local draft only after the pending save succeeds, and
						-- keep one re-saved while the request was in flight.
						drafts.remove_if_unchanged(draft_key, draft_snapshot)
						vim.notify("fude.nvim: Pending comment saved", vim.log.levels.INFO)
					end
					ui.refresh_extmarks()
				end)
			end)
		end
		-- "cancel": leave any existing draft untouched
	end, {
		initial_lines = initial_lines,
		allow_draft = drafts.enabled(),
		pick_submit_kind = pick_submit_kind,
	})
end

--- View comments on the current line.
--- @param comment_line number|nil line whose comments to show (default: the cursor line);
---   differs from the cursor line when the cursor was clamped to the buffer's end
function M.view_comments(comment_line)
	local state = config.state
	if not state.active then
		return
	end
	if blocked_by_commit_scope() then
		return
	end

	local buf = vim.api.nvim_get_current_buf()
	local filepath = vim.api.nvim_buf_get_name(buf)
	local rel_path = diff.to_repo_relative(filepath)
	if not rel_path then
		return
	end

	local line = type(comment_line) == "number" and comment_line or vim.fn.line(".")
	local comments = M.get_comments_at(rel_path, line)

	if #comments == 0 then
		vim.notify("fude.nvim: No comments on this line", vim.log.levels.INFO)
		return
	end

	-- Get the line range from the first comment (all comments at this line share the same range)
	local start_line, end_line = data.get_comment_line_range(comments[1])

	ui.show_comments_float(comments, { source_buf = buf, source_start_line = start_line, source_end_line = end_line })
end

--- Reply to the most recent comment on the current line.
--- @param comment_id number|nil specific comment id, or nil to use latest on current line
function M.reply_to_comment(comment_id)
	local state = config.state
	if not has_review_target(state) then
		return
	end
	if blocked_by_commit_scope() then
		return
	end

	if not comment_id then
		local buf = vim.api.nvim_get_current_buf()
		local filepath = vim.api.nvim_buf_get_name(buf)
		local rel_path = diff.to_repo_relative(filepath)
		if not rel_path then
			return
		end
		local line = vim.fn.line(".")
		local line_comments = M.get_comments_at(rel_path, line)
		if #line_comments == 0 then
			vim.notify("fude.nvim: No comments on this line to reply to", vim.log.levels.INFO)
			return
		end
		comment_id = line_comments[#line_comments].id
	end

	-- Get the full thread for this comment
	local thread = data.get_comment_thread(comment_id, state.comments or {})
	if #thread == 0 then
		vim.notify("fude.nvim: Comment not found", vim.log.levels.WARN)
		return
	end

	-- GitHub API doesn't allow replying to replies, find top-level comment
	local reply_target_id = data.get_reply_target_id(comment_id, state.comment_map or {})

	local draft_key = drafts.current_key("reply", reply_target_id)
	local draft_body = drafts.get(draft_key)

	ui.open_reply_window(thread, {
		initial_lines = draft_body and vim.split(format.normalize_newlines(draft_body), "\n") or nil,
		allow_draft = draft_key ~= nil and drafts.enabled(),
		on_save_draft = function(text)
			drafts.set(draft_key, text)
			-- Refresh after the reply windows close so the diff buffer (not the
			-- float) gets the draft indicator update.
			vim.schedule(function()
				ui.refresh_extmarks()
			end)
			vim.notify("fude.nvim: Draft saved", vim.log.levels.INFO)
		end,
		on_discard_draft = function()
			drafts.remove(draft_key)
			vim.schedule(function()
				ui.refresh_extmarks()
			end)
		end,
		on_submit = function(reply_body)
			get_backend().reply_to_comment(reply_target_id, reply_body, function(err)
				if err then
					vim.notify("fude.nvim: Reply failed: " .. err, vim.log.levels.ERROR)
					return
				end
				-- Drop the local draft only after the reply is posted.
				drafts.remove(draft_key)
				-- The local backend re-renders before calling back, while the draft
				-- still exists; refresh again so its marker disappears.
				vim.schedule(function()
					ui.refresh_extmarks()
				end)
				vim.notify("fude.nvim: Reply posted", vim.log.levels.INFO)
			end)
		end,
	})
end

--- Check if a comment is owned by the authenticated user.
--- @param comment table comment object from GitHub API
--- @return boolean
function M.is_own_comment(comment)
	local github_user = config.state.github_user
	if not github_user then
		return false
	end
	return (comment.user and comment.user.login == github_user) == true
end

--- Find the pending_comments key for a given comment ID.
--- @param comment_id number
--- @return string|nil key
function M.find_pending_key(comment_id)
	local state = config.state
	for key, pc in pairs(state.pending_comments) do
		if pc.id == comment_id then
			return key
		end
	end
	return nil
end

--- Check if a comment belongs to the current pending review.
--- @param comment table comment object
--- @return boolean
function M.is_pending_comment(comment)
	local state = config.state
	return state.pending_review_id ~= nil and comment.pull_request_review_id == state.pending_review_id
end

--- Edit a comment (pending or submitted).
--- @param comment_id number|string comment ID to edit
function M.edit_comment(comment_id)
	local state = config.state
	if not has_review_target(state) then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end
	if blocked_by_commit_scope() then
		return
	end

	if not state.github_user then
		vim.notify("fude.nvim: GitHub user not available yet", vim.log.levels.WARN)
		return
	end

	-- Find the comment
	local found = data.find_comment_by_id(comment_id, state.comment_map or {})
	if not found then
		vim.notify("fude.nvim: Comment not found", vim.log.levels.WARN)
		return
	end

	local comment = found.comment

	-- Ownership check
	if not M.is_own_comment(comment) then
		vim.notify("fude.nvim: Cannot edit another user's comment", vim.log.levels.WARN)
		return
	end

	local is_pending = M.is_pending_comment(comment)

	-- For submitted comments, block if pending review exists (GitHub API limitation)
	if not is_pending and state.pending_review_id then
		vim.notify(
			"fude.nvim: Cannot edit submitted comment while pending review exists. Run :FudeReviewSubmit first.",
			vim.log.levels.WARN
		)
		return
	end

	-- Get thread for display in upper pane
	local thread = data.get_comment_thread(comment_id, state.comments or {})

	local draft_key = drafts.current_key("edit", comment_id)
	local draft_body = drafts.get(draft_key)

	ui.open_edit_window(thread, comment, {
		initial_lines = draft_body and vim.split(format.normalize_newlines(draft_body), "\n") or nil,
		allow_draft = draft_key ~= nil and drafts.enabled(),
		on_save_draft = function(text)
			drafts.set(draft_key, text)
			-- Refresh after the edit windows close so the diff buffer (not the
			-- float) gets the draft indicator update.
			vim.schedule(function()
				ui.refresh_extmarks()
			end)
			vim.notify("fude.nvim: Draft saved", vim.log.levels.INFO)
		end,
		on_discard_draft = function()
			drafts.remove(draft_key)
			vim.schedule(function()
				ui.refresh_extmarks()
			end)
		end,
		on_submit = function(new_body)
			if is_pending then
				-- Pending comment: update in pending_comments and re-sync
				local pending_key = M.find_pending_key(comment_id)
				if pending_key and state.pending_comments[pending_key] then
					state.pending_comments[pending_key].body = new_body
					sync.sync_pending_review(function(err)
						vim.schedule(function()
							if err then
								vim.notify("fude.nvim: Edit failed: " .. err, vim.log.levels.ERROR)
							else
								-- Drop the local draft only after the update succeeds.
								drafts.remove(draft_key)
								vim.notify("fude.nvim: Pending comment updated", vim.log.levels.INFO)
							end
							ui.refresh_extmarks()
						end)
					end)
				else
					-- Pending key not found in local state, try API update
					sync.edit_comment(comment_id, new_body, function(err)
						if err then
							vim.notify("fude.nvim: Edit failed: " .. err, vim.log.levels.ERROR)
							return
						end
						drafts.remove(draft_key)
						vim.notify("fude.nvim: Comment updated", vim.log.levels.INFO)
					end)
				end
			else
				-- Submitted comment: direct backend update (GitHub API or local JSONL)
				get_backend().edit_comment(comment_id, new_body, function(err)
					if err then
						vim.notify("fude.nvim: Edit failed: " .. err, vim.log.levels.ERROR)
						return
					end
					drafts.remove(draft_key)
					-- See reply_to_comment: drop the marker the backend's refresh kept.
					vim.schedule(function()
						ui.refresh_extmarks()
					end)
					vim.notify("fude.nvim: Comment updated", vim.log.levels.INFO)
				end)
			end
		end,
	})
end

--- Delete a comment (pending or submitted).
--- @param comment_id number|string comment ID to delete
function M.delete_comment(comment_id)
	local state = config.state
	if not has_review_target(state) then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end
	if blocked_by_commit_scope() then
		return
	end

	if not state.github_user then
		vim.notify("fude.nvim: GitHub user not available yet", vim.log.levels.WARN)
		return
	end

	-- Find the comment
	local found = data.find_comment_by_id(comment_id, state.comment_map or {})
	if not found then
		vim.notify("fude.nvim: Comment not found", vim.log.levels.WARN)
		return
	end

	local comment = found.comment

	-- Ownership check
	if not M.is_own_comment(comment) then
		vim.notify("fude.nvim: Cannot delete another user's comment", vim.log.levels.WARN)
		return
	end

	local is_pending = M.is_pending_comment(comment)

	-- For submitted comments, block if pending review exists
	if not is_pending and state.pending_review_id then
		vim.notify(
			"fude.nvim: Cannot delete submitted comment while pending review exists. Run :FudeReviewSubmit first.",
			vim.log.levels.WARN
		)
		return
	end

	vim.ui.select({ "Yes", "No" }, { prompt = "Delete this comment?" }, function(choice)
		if choice ~= "Yes" then
			return
		end

		if is_pending then
			-- Pending comment: remove from pending_comments and re-sync
			local pending_key = M.find_pending_key(comment_id)
			if pending_key then
				state.pending_comments[pending_key] = nil
			end
			sync.sync_pending_review(function(err)
				vim.schedule(function()
					if err then
						vim.notify("fude.nvim: Delete failed: " .. err, vim.log.levels.ERROR)
					else
						vim.notify("fude.nvim: Pending comment deleted", vim.log.levels.INFO)
					end
					ui.refresh_extmarks()
				end)
			end)
		else
			-- Submitted comment: direct backend delete (GitHub API or local JSONL)
			get_backend().delete_comment(comment_id, function(err)
				if err then
					vim.notify("fude.nvim: Delete failed: " .. err, vim.log.levels.ERROR)
					return
				end
				vim.notify("fude.nvim: Comment deleted", vim.log.levels.INFO)
			end)
		end
	end)
end

--- Close the float the cursor is in, unless it takes input (e.g. a comment
--- input), so that comment navigation started from a viewer moves in the source.
local function close_readonly_float()
	local win_config = vim.api.nvim_win_get_config(0)
	if win_config.relative and win_config.relative ~= "" then
		local buf = vim.api.nvim_get_current_buf()
		if not vim.bo[buf].modifiable then
			vim.api.nvim_win_close(0, true)
		end
	end
end

--- Put the cursor on a comment line of the current window and show it: in inline
--- mode the comments are already visible below the line, so it only flashes; in
--- virtualText mode it opens the comment viewer when `auto_view_comment` is on.
--- @param line number
local function show_comment_line(line)
	-- The comment map can be ahead of the file on disk (outdated positions): the
	-- cursor stops on the last line, while the viewer still shows that line's comments.
	local cursor_line = math.min(line, vim.api.nvim_buf_line_count(0))
	vim.api.nvim_win_set_cursor(0, { cursor_line, 0 })
	local style = config.get_comment_style()
	if style ~= "inline" and config.opts.auto_view_comment then
		M.view_comments(line)
	else
		ui.flash_line(cursor_line)
	end
end

--- Move to the next/prev comment in the current file (wraps around).
--- @param direction "next"|"prev"
local function goto_comment_in_file(direction)
	local state = config.state
	if not state.active then
		return
	end
	if blocked_by_commit_scope() then
		return
	end

	close_readonly_float()

	local buf = vim.api.nvim_get_current_buf()
	local filepath = vim.api.nvim_buf_get_name(buf)
	local rel_path = diff.to_repo_relative(filepath)
	if not rel_path then
		return
	end

	local current_line = vim.fn.line(".")
	local comment_lines = M.get_comment_lines(rel_path)
	local target
	if direction == "next" then
		target = data.find_next_comment_line(current_line, comment_lines)
	else
		target = data.find_prev_comment_line(current_line, comment_lines)
	end
	if target then
		show_comment_line(target)
	end
end

--- Move to the next/prev comment across the changed files, in the side panel's
--- file order (`files.current_navigation_order`), wrapping around the list.
--- @param direction "next"|"prev"
local function goto_comment_across_files(direction)
	local state = config.state
	if not state.active then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end
	if blocked_by_commit_scope() then
		return
	end

	local files = require("fude.files")
	local nav_files = files.current_navigation_order()
	-- Checked before leaving the float or the side panel: bailing out afterwards
	-- would move the user away only to report that there is nowhere to go.
	if #nav_files == 0 then
		vim.notify("fude.nvim: No changed files loaded", vim.log.levels.INFO)
		return
	end
	if not data.find_adjacent_comment_location(nav_files, state.comment_map, nil, 0, direction) then
		vim.notify("fude.nvim: No comments in the changed files", vim.log.levels.INFO)
		return
	end

	close_readonly_float()
	-- :edit must not run in the side panel, a chat pane, the diff preview, a
	-- float left open (a comment input holding unsent text) or another special
	-- buffer: none of them is a changed file, so the target is always another
	-- file and would replace that UI. Leave it for a source window instead.
	local current_win = vim.api.nvim_get_current_win()
	if
		current_win == state.preview_win
		or vim.api.nvim_win_get_config(current_win).relative ~= ""
		or vim.bo[vim.api.nvim_win_get_buf(current_win)].buftype ~= ""
	then
		local panel = state.sidepanel
		local target_win = require("fude.ui.sidepanel").find_target_window(panel and panel.win)
		-- find_target_window's last fallback is any other window, which may hold
		-- another special buffer (an all-diffs view, the comment browser in a split).
		if
			not target_win
			or target_win == current_win
			or vim.api.nvim_win_get_config(target_win).relative ~= ""
			or vim.bo[vim.api.nvim_win_get_buf(target_win)].buftype ~= ""
		then
			vim.notify("fude.nvim: No source window available", vim.log.levels.WARN)
			return
		end
		vim.api.nvim_set_current_win(target_win)
	end

	-- A GitHub review keeps the root it started in: after a :cd into another
	-- repository, diff.get_repo_root() would open that repository's files at this
	-- PR's comment positions. Local review already answers its worktree root.
	local repo_root = (state.review_mode ~= "local" and state.repo_root) or diff.get_repo_root()
	if not repo_root then
		return
	end
	local name = vim.api.nvim_buf_get_name(0)
	local current_path = name ~= "" and diff.make_relative(vim.fn.fnamemodify(name, ":p"), repo_root) or nil
	local target = data.find_adjacent_comment_location(
		nav_files,
		state.comment_map,
		current_path,
		vim.fn.line("."),
		direction,
		vim.api.nvim_buf_line_count(0)
	)
	if not target then
		return
	end

	if target.path ~= current_path then
		-- :edit can fail (E37 on a modified buffer without 'hidden'); report it
		-- instead of a stack trace from the mapping.
		local ok, err = pcall(files.open_file, repo_root .. "/" .. target.path, target.file)
		if not ok then
			vim.notify("fude.nvim: Could not open " .. target.path .. ": " .. tostring(err), vim.log.levels.WARN)
			return
		end
		-- An autocmd of the :edit may have stopped or restarted the session.
		if config.state ~= state or not state.active then
			return
		end
		-- open_file returns without opening when the window or buffer changed under it.
		local opened = vim.api.nvim_buf_get_name(0)
		if opened == "" or diff.make_relative(vim.fn.fnamemodify(opened, ":p"), repo_root) ~= target.path then
			return
		end
		require("fude.ui.sidepanel").reveal_file(target.path)
	end
	show_comment_line(target.line)
end

--- Navigate to the next comment in the current file.
function M.next_comment()
	goto_comment_in_file("next")
end

--- Navigate to the next comment across the changed files: past the current file's
--- last comment, the first comment of the next file that has one.
function M.next_comment_across_files()
	goto_comment_across_files("next")
end

--- Suggest a change on the current line or visual selection.
--- @param is_visual boolean whether the suggestion is for a visual selection
function M.suggest_change(is_visual)
	local state = config.state
	if not has_review_target(state) then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end
	if blocked_by_commit_scope() then
		return
	end

	local buf = vim.api.nvim_get_current_buf()
	local filepath = vim.api.nvim_buf_get_name(buf)
	local rel_path = diff.to_repo_relative(filepath)
	if not rel_path then
		vim.notify("fude.nvim: File not in repository", vim.log.levels.WARN)
		return
	end

	local start_line, end_line
	if is_visual then
		start_line = vim.fn.line("'<")
		end_line = vim.fn.line("'>")
	else
		start_line = vim.fn.line(".")
		end_line = start_line
	end

	if is_local_mode() then
		local source_lines = vim.api.nvim_buf_get_lines(buf, start_line - 1, end_line, false)
		local suggestion_lines = { "```suggestion" }
		vim.list_extend(suggestion_lines, source_lines)
		table.insert(suggestion_lines, "```")
		create_local_comment(buf, rel_path, start_line, end_line, "suggest", suggestion_lines, " Suggest Change ", { 2, 0 })
		return
	end

	local pending_key = rel_path .. ":" .. start_line .. ":" .. end_line
	local existing = state.pending_comments[pending_key]
	local draft_key = drafts.current_key("suggest", rel_path, start_line, end_line)
	local draft_body = drafts.get(draft_key)

	local source_lines = vim.api.nvim_buf_get_lines(buf, start_line - 1, end_line, false)
	local suggestion_lines = { "```suggestion" }
	vim.list_extend(suggestion_lines, source_lines)
	table.insert(suggestion_lines, "```")

	local initial_lines = suggestion_lines
	if draft_body then
		initial_lines = vim.split(format.normalize_newlines(draft_body), "\n")
	elseif existing then
		initial_lines = vim.split(format.normalize_newlines(existing.body), "\n")
	end
	-- Open in normal mode with the cursor below the ```suggestion fence
	-- (clamped for a single-line restored draft). cursor_pos doubles as the
	-- stopinsert trigger in open_comment_input: without it the float starts
	-- in insert mode at {1,0}, where the first keystroke breaks the fence.
	local cursor_pos = { math.min(2, #initial_lines), 0 }

	ui.open_comment_input(function(comment_body, action)
		if action == "draft" then
			drafts.set(draft_key, comment_body)
			ui.refresh_extmarks()
			vim.notify("fude.nvim: Draft saved", vim.log.levels.INFO)
			return
		elseif action == "discard" then
			drafts.remove(draft_key)
			ui.refresh_extmarks()
			return
		end
		if comment_body and action == "single" then
			post_single_comment(rel_path, start_line, end_line, comment_body, draft_key, "Suggestion")
		elseif comment_body then
			-- Save as pending review on GitHub
			local comment_obj = data.build_review_comment_object(rel_path, start_line, end_line, comment_body)
			state.pending_comments[pending_key] = comment_obj
			local draft_snapshot = drafts.revision(draft_key)

			sync.sync_pending_review(function(err)
				vim.schedule(function()
					if err then
						vim.notify("fude.nvim: Failed to save pending: " .. err, vim.log.levels.ERROR)
						state.pending_comments[pending_key] = nil
					else
						-- Drop the local draft only after the pending save succeeds, and
						-- keep one re-saved while the request was in flight.
						drafts.remove_if_unchanged(draft_key, draft_snapshot)
						vim.notify("fude.nvim: Pending suggestion saved", vim.log.levels.INFO)
					end
					ui.refresh_extmarks()
				end)
			end)
		end
		-- "cancel": leave any existing draft untouched
	end, {
		initial_lines = initial_lines,
		title = " Suggest Change ",
		cursor_pos = cursor_pos,
		allow_draft = drafts.enabled(),
		pick_submit_kind = pick_submit_kind,
	})
end

--- Toggle resolved status of a comment thread.
--- @param comment_id number|string|nil any comment of the thread; nil targets the
---   first comment on the current line
function M.toggle_resolve(comment_id)
	local state = config.state
	if not has_review_target(state) then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end
	if blocked_by_commit_scope() then
		return
	end

	if comment_id == nil then
		local buf = vim.api.nvim_get_current_buf()
		local filepath = vim.api.nvim_buf_get_name(buf)
		local rel_path = diff.to_repo_relative(filepath)
		if not rel_path then
			return
		end

		local line = vim.fn.line(".")
		local line_comments = M.get_comments_at(rel_path, line)
		if #line_comments == 0 then
			vim.notify("fude.nvim: No comments on this line", vim.log.levels.INFO)
			return
		end
		comment_id = line_comments[1].id
	end

	local thread_id = data.get_reply_target_id(comment_id, state.comment_map or {})
	local root = data.find_comment_by_id(thread_id, state.comment_map or {})

	if is_local_mode() then
		local currently_resolved = (root and root.comment.resolved) or false
		require("fude.comments.local_sync").toggle_resolved(thread_id, currently_resolved, function(err, resolved)
			if err then
				vim.notify("fude.nvim: Resolve failed: " .. err, vim.log.levels.ERROR)
				return
			end
			vim.notify(resolved and "fude.nvim: Thread resolved" or "fude.nvim: Thread unresolved", vim.log.levels.INFO)
		end)
		return
	end

	-- A thread started in the pending review is not published yet, so GitHub
	-- has nothing to resolve. find_pending_key covers the first sync, before
	-- pending_review_id arrives.
	if root and (M.is_pending_comment(root.comment) or M.find_pending_key(root.comment.id)) then
		vim.notify("fude.nvim: Cannot resolve a thread in your pending review", vim.log.levels.WARN)
		return
	end

	sync.toggle_resolved(comment_id, function(err, resolved)
		if err then
			vim.notify("fude.nvim: Resolve failed: " .. err, vim.log.levels.ERROR)
			return
		end
		vim.notify(resolved and "fude.nvim: Thread resolved" or "fude.nvim: Thread unresolved", vim.log.levels.INFO)
	end)
end

--- Navigate to the previous comment in the current file.
function M.prev_comment()
	goto_comment_in_file("prev")
end

--- Navigate to the previous comment across the changed files: before the current
--- file's first comment, the last comment of the previous file that has one.
function M.prev_comment_across_files()
	goto_comment_across_files("prev")
end

return M
