local M = {}
local config = require("fude.config")
local format = require("fude.ui.format")
local data = require("fude.comments.data")
local drafts = require("fude.drafts")
local util = require("fude.util")

-- Lazy requires (circular dependency prevention)
local function get_ui()
	return require("fude.ui")
end
local function get_comments()
	return require("fude.comments")
end
local function get_sync()
	-- Local review sessions use the JSONL backend (same external shape)
	if config.state.review_mode == "local" then
		return require("fude.comments.local_sync")
	end
	return require("fude.comments.sync")
end
local function get_gh()
	return require("fude.gh")
end

--- Fetch PR-level comments (issue comments plus submitted review bodies), or
--- immediately yield none in local review mode (PR-level comments have no
--- local backend).
--- @param callback fun(issue_comments: table[])
local function fetch_issue_comments(callback)
	if config.state.review_mode == "local" then
		callback({})
		return
	end
	require("fude.comments.sync").fetch_pr_level_comments(config.state.pr_number, callback)
end

--- Compute the local-draft key for the lower input pane given the current mode
--- and selected entry. Returns nil when no key applies (e.g. no active PR).
--- @param entry table|nil current browser entry
--- @param mode string "reply"|"edit"|"new_pr_comment"
--- @param edit_target table|nil comment being edited (edit mode)
--- @return string|nil
local function lower_key_for_entry(entry, mode, edit_target)
	if mode == "edit" and edit_target then
		return drafts.current_key("edit", edit_target.id)
	end
	if mode == "new_pr_comment" then
		return drafts.current_key("issue")
	end
	if entry and entry.comments and entry.comments[1] then
		return drafts.current_key("reply", entry.comments[1].id)
	end
	return nil
end

--- The comments the upper pane lists for an entry, in display order (the
--- list `format_comment_browser_thread` formats): the thread of a review
--- entry, every PR-level comment for the PR-level entry, none for a draft. Pure.
--- @param entry table|nil browser entry
--- @param all_issue_comments table[]|nil PR-level comments
--- @return table[]
function M.find_thread_comments(entry, all_issue_comments)
	if type(entry) ~= "table" or entry.type == "draft" then
		return {}
	end
	if entry.type == "issue" then
		return all_issue_comments or {}
	end
	return entry.comments or {}
end

--- What `o` in the list pane opens for an entry: the thread's first comment
--- for a review thread, the PR for the PR-level entry. Returns the comment or
--- URL, or nil and the reason for a draft row. Pure.
--- @param entry table|nil browser entry
--- @param pr_url string|nil
--- @return table|nil comment
--- @return string|nil url
--- @return string|nil reason
function M.find_entry_open_target(entry, pr_url)
	if type(entry) ~= "table" then
		return nil, nil, "No thread under cursor"
	end
	if entry.type == "draft" then
		return nil, nil, "Drafts are not on GitHub until they are submitted"
	end
	if entry.type == "issue" then
		return nil, pr_url, pr_url == nil and "No PR URL to open" or nil
	end
	local first = (entry.comments or {})[1]
	return first, nil, first == nil and "No comment under cursor" or nil
end

--- The identity of a list row, kept across rebuilds of the list: a review
--- thread by its root comment id (the first comment's `in_reply_to_id`, else
--- its `id` — the id a reply is sent to), the PR-level row by its type (there
--- is only one), a draft row by its draft key. A thread whose root is a
--- comment of the viewer's pending review is keyed by its path and line range
--- instead (`pending:<path>:<start_line>:<line>`): editing or deleting a
--- pending comment re-creates the pending review, which gives every pending
--- comment a new id. nil when the row has none. Pure.
--- @param entry table|nil browser entry
--- @param pending_review_id number|nil the pending review the entry was built with
--- @return string|nil
function M.build_entry_key(entry, pending_review_id)
	if type(entry) ~= "table" then
		return nil
	end
	if entry.type == "issue" then
		return "issue"
	end
	if entry.type == "draft" then
		return type(entry.draft_key) == "string" and ("draft:" .. entry.draft_key) or nil
	end
	local first = type(entry.comments) == "table" and entry.comments[1] or nil
	if type(first) ~= "table" then
		return nil
	end
	local is_root = first.in_reply_to_id == nil or first.in_reply_to_id == vim.NIL
	if
		is_root
		and pending_review_id ~= nil
		and first.pull_request_review_id == pending_review_id
		and type(entry.path) == "string"
		and type(entry.line) == "number"
	then
		local start_line = type(entry.start_line) == "number" and entry.start_line or entry.line
		return string.format("pending:%s:%d:%d", entry.path, start_line, entry.line)
	end
	local root = util.null_to(first.in_reply_to_id, first.id)
	if root == nil or root == vim.NIL then
		return nil
	end
	return "review:" .. tostring(root)
end

--- The row to select in a (re)built list: the one row whose key is `key`,
--- else (no row or several rows have it) `row` kept within the list (the
--- last row when the list is shorter), else the first row. 0 for an empty
--- list. Pure.
--- @param entries table[] browser entries
--- @param key string|nil key of the row selected before (build_entry_key)
--- @param row number|nil row selected before
--- @param pending_review_id number|nil the pending review `entries` were built with
--- @return number index
--- @return boolean matched whether the row was found by its key
function M.find_entry_index(entries, key, row, pending_review_id)
	local count = #(entries or {})
	if count == 0 then
		return 0, false
	end
	if key ~= nil then
		local found
		for i, entry in ipairs(entries) do
			if M.build_entry_key(entry, pending_review_id) == key then
				if found then
					found = nil
					break
				end
				found = i
			end
		end
		if found then
			return found, true
		end
	end
	if type(row) ~= "number" or row < 1 then
		return 1, false
	end
	return math.min(math.floor(row), count), false
end

--- Remember the selected row (key and row number) in the review session the
--- browser was opened in, so a reopened browser starts there. Called when the
--- selection changes (the user moves, a refresh rebuilds the list, or opening
--- found the remembered row), which covers every way the browser closes.
--- @param browser table
local function remember_position(browser)
	if config.state ~= browser.session_state then
		return
	end
	local idx = browser.current_entry_idx
	local entry = (browser.entries or {})[idx]
	if not entry then
		return
	end
	config.state.comment_browser_position = {
		key = M.build_entry_key(entry, browser.entries_pending_review_id),
		row = idx,
	}
end

--- Close the comment browser and clean up all windows.
local function close_browser()
	local state = config.state
	local browser = state.comment_browser
	if not browser or browser.closing then
		return
	end
	browser.closing = true

	pcall(vim.api.nvim_win_close, browser.left_win, true)
	pcall(vim.api.nvim_win_close, browser.upper_win, true)
	pcall(vim.api.nvim_win_close, browser.lower_win, true)

	if browser.augroup then
		pcall(vim.api.nvim_del_augroup_by_id, browser.augroup)
	end

	state.comment_browser = nil
end

--- Close the browser from outside (no-op when it is not open). Used when the
--- local review enters the commit scope, where the cached comments it shows
--- no longer apply.
function M.close()
	close_browser()
end

--- Get text from lower buffer.
--- @param buf number buffer handle
--- @return string
local function get_lower_text(buf)
	local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	return vim.trim(table.concat(lines, "\n"))
end

--- Namespace of the syntax highlights on the code above a thread. Its own, so
--- clearing the thread highlights and the code highlights stay independent.
local code_syntax_ns = vim.api.nvim_create_namespace("fude_browser_code_syntax")

--- Above `nvim_buf_add_highlight`'s priority (4096), which the DiffAdd/
--- DiffDelete backgrounds of the code lines use, so the syntax colours show
--- on them.
local CODE_SYNTAX_PRIORITY = 4096 + 10

--- Syntax-highlight the code shown above a thread (`code` from
--- format.build_thread_code) with the treesitter parser of its path. Nothing
--- happens without a parser.
--- @param buf number
--- @param code table|nil
local function highlight_thread_code(buf, code)
	vim.api.nvim_buf_clear_namespace(buf, code_syntax_ns, 0, -1)
	if type(code) ~= "table" or type(code.rows) ~= "table" then
		return
	end
	local syntax = require("fude.ui.syntax")
	local lang = syntax.resolve_lang(code.path)
	if lang then
		syntax.highlight_rows(buf, code_syntax_ns, code.rows, lang, CODE_SYNTAX_PRIORITY)
	end
end

--- The buffer range the upper pane's Markdown parser may read: everything
--- below the code above a thread (and its separator), or the whole buffer when
--- no code is shown. Pure.
--- @param code_lines number lines before the thread (0 without code)
--- @param line_count number lines in the buffer
--- @param offset_of fun(row: number): number byte offset of the start of a 0-indexed row
--- @return table[] one region holding one Range6 { start_row, start_col, start_byte, end_row, end_col, end_byte }
function M.build_markdown_region(code_lines, line_count, offset_of)
	local start_row = math.min(code_lines, line_count)
	return { { { start_row, 0, offset_of(start_row), line_count, 0, offset_of(line_count) } } }
end

--- Keep the code above a thread out of the upper pane's Markdown parse. The
--- pane is a `markdown` buffer so comment bodies render as Markdown, but code
--- is not Markdown: Markdown highlighting with 'conceallevel' or plugins that
--- render the parse tree (render-markdown.nvim) would hide backticks, `*` or
--- link syntax, and a line indented 4+ columns would read as a code block.
--- Restricting the parser's included regions keeps every consumer of the
--- buffer's parser (the highlighter, such plugins) to the thread. Re-set on
--- every redraw, since replacing the lines moves the previous region.
--- @param buf number
--- @param code_lines number lines before the thread (0 without code)
local function restrict_markdown_to_thread(buf, code_lines)
	local ok, parser = pcall(vim.treesitter.get_parser, buf, "markdown", { error = false })
	if not ok or not parser then
		return
	end
	local region = M.build_markdown_region(code_lines, vim.api.nvim_buf_line_count(buf), function(row)
		return vim.api.nvim_buf_get_offset(buf, row)
	end)
	pcall(parser.set_included_regions, parser, region)
end

--- Update the right panes for the given entry.
--- @param browser table comment_browser state
--- @param entry table entry from build_comment_browser_entries
--- @param all_comments table[] flat array of all review comments
--- @param all_issue_comments table[] all PR-level issue comments
local function update_right_panes(browser, entry, all_comments, all_issue_comments)
	if not browser or browser.closing then
		return
	end

	-- Format thread for upper pane. The separator between comments spans the
	-- pane; the width is re-read on every entry change, so it follows resizes.
	local separator_width = browser.upper_win
			and vim.api.nvim_win_is_valid(browser.upper_win)
			and vim.api.nvim_win_get_width(browser.upper_win)
		or nil
	local result =
		format.format_comment_browser_thread(entry, all_comments, all_issue_comments, config.format_date, separator_width)
	-- What the upper pane shows, for `o` to map the cursor line back to a comment
	browser.thread_comment_ranges = result.comment_ranges
	browser.thread_comments = M.find_thread_comments(entry, all_issue_comments)

	-- Update upper buffer
	if vim.api.nvim_buf_is_valid(browser.upper_buf) then
		vim.bo[browser.upper_buf].modifiable = true
		vim.api.nvim_buf_set_lines(browser.upper_buf, 0, -1, false, result.lines)
		vim.bo[browser.upper_buf].modifiable = false

		-- Apply highlights
		local ns = config.state.ns_id or vim.api.nvim_create_namespace("fude")
		vim.api.nvim_buf_clear_namespace(browser.upper_buf, ns, 0, -1)
		for _, hl in ipairs(result.hl_ranges) do
			if hl.col_start and hl.col_end then
				pcall(vim.api.nvim_buf_add_highlight, browser.upper_buf, ns, hl.hl, hl.line, hl.col_start, hl.col_end)
			else
				pcall(vim.api.nvim_buf_add_highlight, browser.upper_buf, ns, hl.hl, hl.line, 0, -1)
			end
		end
		-- Syntax colours of the code the thread comments on (cleared for an entry without code)
		highlight_thread_code(browser.upper_buf, result.code)
		restrict_markdown_to_thread(browser.upper_buf, type(result.code) == "table" and result.code.thread_start or 0)
		-- Comment authors' avatars of the shown thread (images.comment)
		local avatars = require("fude.ui.avatars")
		avatars.clear(browser.upper_buf)
		avatars.place(browser.upper_buf, result.avatar_positions)
	end

	-- Set lower pane mode and title based on entry type
	if entry.type == "draft" then
		-- Synthesized draft row (no GitHub counterpart). issue drafts are editable
		-- in the lower pane (new_pr_comment); line/suggest drafts are edited by
		-- jumping to the file (<CR>), so the lower pane stays inert.
		if entry.kind == "issue" then
			browser.mode = "new_pr_comment"
			if vim.api.nvim_win_is_valid(browser.lower_win) then
				pcall(vim.api.nvim_win_set_config, browser.lower_win, { title = " New PR Comment ", title_pos = "center" })
			end
		else
			browser.mode = "reply"
			if vim.api.nvim_win_is_valid(browser.lower_win) then
				pcall(
					vim.api.nvim_win_set_config,
					browser.lower_win,
					{ title = " Draft (<CR> to edit in file) ", title_pos = "center" }
				)
			end
		end
	elseif entry.type == "issue" then
		browser.mode = "new_pr_comment"
		if vim.api.nvim_win_is_valid(browser.lower_win) then
			pcall(vim.api.nvim_win_set_config, browser.lower_win, { title = " New PR Comment ", title_pos = "center" })
		end
	else
		browser.mode = "reply"
		if vim.api.nvim_win_is_valid(browser.lower_win) then
			pcall(vim.api.nvim_win_set_config, browser.lower_win, { title = " Reply ", title_pos = "center" })
		end
	end

	-- Reset edit target and refresh the lower buffer for the newly selected
	-- entry. Replace the lower buffer when it is empty or still holds an
	-- *unedited* auto-restored draft (so the previous entry's draft never leaks
	-- into another entry's input), but preserve genuinely user-typed content.
	local current_text = ""
	if vim.api.nvim_buf_is_valid(browser.lower_buf) then
		current_text = get_lower_text(browser.lower_buf)
	end
	local unedited_restored = browser.restored_draft ~= nil and current_text == vim.trim(browser.restored_draft)
	if not browser.edit_target and (current_text == "" or unedited_restored) then
		if vim.api.nvim_buf_is_valid(browser.lower_buf) then
			local draft = drafts.get(lower_key_for_entry(entry, browser.mode, nil))
			vim.api.nvim_buf_set_lines(browser.lower_buf, 0, -1, false, draft and vim.split(draft, "\n") or { "" })
			browser.restored_draft = draft
		end
	end
	browser.edit_target = nil
end

--- Create the 3-pane browser windows.
--- @param entries table[] from build_comment_browser_entries
--- @param issue_comments table[] PR-level issue comments
local function create_browser(entries, issue_comments)
	local state = config.state

	-- Close existing browser/reply windows
	close_browser()
	if state.reply_window and state.reply_window.upper_win then
		pcall(vim.api.nvim_win_close, state.reply_window.upper_win, true)
		pcall(vim.api.nvim_win_close, state.reply_window.lower_win, true)
		state.reply_window = nil
	end

	get_ui().setup_reply_highlights()

	-- Calculate layout
	local ov = config.opts.overview or {}
	local layout = format.calculate_comment_browser_layout(vim.o.columns, vim.o.lines, ov.width or 80, ov.height or 80)

	-- Format left pane
	local list_result = format.format_comment_browser_list(
		entries,
		config.format_date,
		config.opts.outdated,
		config.format_path,
		config.opts.resolved
	)

	-- Create left buffer (readonly list)
	local left_buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_lines(left_buf, 0, -1, false, list_result.lines)
	vim.bo[left_buf].modifiable = false
	vim.bo[left_buf].buftype = "nofile"
	vim.bo[left_buf].bufhidden = "wipe"

	-- Create upper buffer (readonly thread)
	local upper_buf = vim.api.nvim_create_buf(false, true)
	vim.bo[upper_buf].modifiable = false
	vim.bo[upper_buf].buftype = "nofile"
	vim.bo[upper_buf].bufhidden = "wipe"
	vim.bo[upper_buf].filetype = "markdown"

	-- Create lower buffer (editable input)
	local lower_buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_lines(lower_buf, 0, -1, false, { "" })
	vim.bo[lower_buf].buftype = "nofile"
	vim.bo[lower_buf].bufhidden = "wipe"
	vim.bo[lower_buf].filetype = "markdown"
	vim.b[lower_buf].fude_comment = true

	-- Border definitions
	local border = config.opts.float.border or "single"

	-- Open left window (focused)
	local left_win = vim.api.nvim_open_win(left_buf, true, {
		relative = "editor",
		row = layout.left.row,
		col = layout.left.col,
		width = layout.left.width,
		height = layout.left.height,
		style = "minimal",
		border = border,
		title = string.format(" Threads (%d) ", #entries),
		title_pos = "center",
		footer = " <CR> jump | r reply | o open | R refresh | <Tab> switch | q close ",
		footer_pos = "center",
	})
	vim.wo[left_win].cursorline = true
	vim.wo[left_win].wrap = false

	-- Open upper window (thread, not focused)
	local upper_win = vim.api.nvim_open_win(upper_buf, false, {
		relative = "editor",
		row = layout.right_upper.row,
		col = layout.right_upper.col,
		width = layout.right_upper.width,
		height = layout.right_upper.height,
		style = "minimal",
		border = border,
		title = " Comments ",
		title_pos = "center",
		footer = " r reply | e edit | d delete | + react | o open | <Tab> switch | q close ",
		footer_pos = "center",
	})
	vim.wo[upper_win].wrap = true
	vim.wo[upper_win].cursorline = false

	-- Open lower window (input, not focused)
	local lower_win = vim.api.nvim_open_win(lower_buf, false, {
		relative = "editor",
		row = layout.right_lower.row,
		col = layout.right_lower.col,
		width = layout.right_lower.width,
		height = layout.right_lower.height,
		style = "minimal",
		border = border,
		title = " Reply ",
		title_pos = "center",
		footer = " <CR> submit | q cancel | <Tab> switch | <C-u/d> scroll ",
		footer_pos = "center",
	})

	-- Apply left pane highlights
	local ns = state.ns_id or vim.api.nvim_create_namespace("fude")
	for _, hl in ipairs(list_result.hl_ranges) do
		if hl.col_start and hl.col_end then
			pcall(vim.api.nvim_buf_add_highlight, left_buf, ns, hl.hl, hl.line, hl.col_start, hl.col_end)
		else
			pcall(vim.api.nvim_buf_add_highlight, left_buf, ns, hl.hl, hl.line, 0, -1)
		end
	end

	-- Save browser state
	local browser = {
		left_win = left_win,
		left_buf = left_buf,
		upper_win = upper_win,
		upper_buf = upper_buf,
		lower_win = lower_win,
		lower_buf = lower_buf,
		entries = entries,
		issue_comments = issue_comments,
		current_entry_idx = 0,
		-- The review session this browser belongs to; its selection is
		-- remembered there (comment_browser_position) and nowhere else
		session_state = state,
		-- The pending review the entries were built with: a pending thread's key
		-- (build_entry_key) is read against it, not the live state, which a
		-- re-created pending review has already changed
		entries_pending_review_id = state.pending_review_id,
		closing = false,
		mode = "reply", -- "reply" | "edit" | "new_pr_comment"
		augroup = nil,
		-- Review state the shown comments came from, for `o` (see
		-- ui.capture_open_context); retaken by refresh with the new data
		open_ctx = get_ui().capture_open_context(),
	}
	state.comment_browser = browser

	-- WinClosed autocmd
	local augroup = vim.api.nvim_create_augroup("fude_comment_browser_" .. left_win, { clear = true })
	browser.augroup = augroup
	vim.api.nvim_create_autocmd("WinClosed", {
		group = augroup,
		callback = function(ev)
			local closed_win = tonumber(ev.match)
			if closed_win == left_win or closed_win == upper_win or closed_win == lower_win then
				close_browser()
			end
		end,
	})

	-- Show the entry selected when the browser was closed last in this
	-- session (by key, else the same row number), else the first one
	local position = state.comment_browser_position or {}
	local first_idx, matched = M.find_entry_index(entries, position.key, position.row, browser.entries_pending_review_id)
	if first_idx > 0 then
		browser.current_entry_idx = first_idx
		pcall(vim.api.nvim_win_set_cursor, left_win, { first_idx, 0 })
		update_right_panes(browser, entries[first_idx], state.comments or {}, issue_comments)
		-- A row found only by its row number does not replace the remembered
		-- key: the next open still looks for the row the user selected
		if matched then
			remember_position(browser)
		end
	end

	-- CursorMoved handler on left pane
	vim.api.nvim_create_autocmd("CursorMoved", {
		group = augroup,
		buffer = left_buf,
		callback = function()
			if not vim.api.nvim_win_is_valid(left_win) then
				return
			end
			local cursor_line = vim.api.nvim_win_get_cursor(left_win)[1]
			if cursor_line < 1 or cursor_line > #entries then
				return
			end
			if cursor_line == browser.current_entry_idx then
				return
			end
			browser.current_entry_idx = cursor_line
			update_right_panes(browser, entries[cursor_line], state.comments or {}, issue_comments)
			remember_position(browser)
		end,
	})

	-- Helper to scroll upper window
	local function scroll_upper(keys)
		local termcodes = vim.api.nvim_replace_termcodes(keys, true, false, true)
		return function()
			if vim.api.nvim_win_is_valid(upper_win) then
				vim.api.nvim_win_call(upper_win, function()
					vim.cmd("normal! " .. termcodes)
				end)
			end
		end
	end

	-- Helper: get current entry
	local function current_entry()
		local idx = browser.current_entry_idx
		if idx >= 1 and idx <= #entries then
			return entries[idx]
		end
		return nil
	end

	-- Refresh the browser (re-fetch and rebuild)
	local function refresh()
		fetch_issue_comments(function(new_issue_comments)
			-- A result arriving after the browser closed neither reopens it nor
			-- moves the remembered position (the row selected when it closed)
			if browser.closing then
				return
			end
			local diff = require("fude.diff")
			local repo_root = diff.get_repo_root()
			if not repo_root then
				return
			end
			local new_entries = data.build_comment_browser_entries(
				state.comment_map,
				new_issue_comments,
				repo_root,
				config.format_date,
				state.pending_review_id,
				state.github_user,
				state.comments
			)
			new_entries = data.merge_draft_entries(new_entries, drafts.list_drafts(), repo_root, config.format_date)
			if #new_entries == 0 then
				close_browser()
				vim.notify("fude.nvim: No comments found", vim.log.levels.INFO)
				return
			end

			-- The row to keep selected: the same row by key, else the old row number
			local selected_key = M.build_entry_key(current_entry(), browser.entries_pending_review_id)
			local new_idx = M.find_entry_index(new_entries, selected_key, browser.current_entry_idx, state.pending_review_id)

			-- Rebuild left pane
			browser.entries = new_entries
			browser.entries_pending_review_id = state.pending_review_id
			browser.open_ctx = get_ui().capture_open_context()
			browser.issue_comments = new_issue_comments
			entries = new_entries
			issue_comments = new_issue_comments

			local new_list = format.format_comment_browser_list(
				new_entries,
				config.format_date,
				config.opts.outdated,
				config.format_path,
				config.opts.resolved
			)
			if vim.api.nvim_buf_is_valid(left_buf) then
				vim.bo[left_buf].modifiable = true
				vim.api.nvim_buf_set_lines(left_buf, 0, -1, false, new_list.lines)
				vim.bo[left_buf].modifiable = false

				vim.api.nvim_buf_clear_namespace(left_buf, ns, 0, -1)
				for _, hl in ipairs(new_list.hl_ranges) do
					if hl.col_start and hl.col_end then
						pcall(vim.api.nvim_buf_add_highlight, left_buf, ns, hl.hl, hl.line, hl.col_start, hl.col_end)
					else
						pcall(vim.api.nvim_buf_add_highlight, left_buf, ns, hl.hl, hl.line, 0, -1)
					end
				end
			end

			-- Update title
			if vim.api.nvim_win_is_valid(left_win) then
				pcall(vim.api.nvim_win_set_config, left_win, {
					title = string.format(" Threads (%d) ", #new_entries),
					title_pos = "center",
				})
			end

			browser.current_entry_idx = new_idx
			remember_position(browser)
			if vim.api.nvim_win_is_valid(left_win) then
				pcall(vim.api.nvim_win_set_cursor, left_win, { new_idx, 0 })
			end
			update_right_panes(browser, new_entries[new_idx], state.comments or {}, new_issue_comments)
		end)
	end

	-- Local draft key + stored body captured when submit starts; the pane stays
	-- editable while the request runs, so on success the draft is removed only
	-- if it wasn't re-saved in the meantime (a mid-flight save is newer intent).
	local pending_submit_key
	local pending_submit_snapshot

	-- Re-render after a review comment mutation once both the lower pane is
	-- restored (and the draft removed) and the backend has fetched the comments
	-- again: the GitHub backend calls back before its fetch, so a refresh at
	-- callback time would rebuild the list from the comments as they were. The
	-- local backend has updated them before calling back, so it starts ready.
	-- @return table join { restored, refreshed, on_refreshed() }
	local function new_refresh_join()
		local join = { restored = false, refreshed = config.state.review_mode == "local" }
		function join.try()
			if join.restored and join.refreshed and not join.done then
				join.done = true
				refresh()
				get_ui().refresh_visible_extmarks()
			end
		end
		function join.on_refreshed()
			join.refreshed = true
			join.try()
		end
		return join
	end

	-- Restore lower pane to default state after successful submit. With a
	-- refresh join (review comment mutations) the re-render waits for the
	-- backend's fetch; without one (PR-level comments, which the browser fetches
	-- itself) it re-renders right away.
	local function restore_lower_after_submit(join)
		vim.schedule(function()
			if pending_submit_key then
				drafts.remove_if_unchanged(pending_submit_key, pending_submit_snapshot)
				pending_submit_key = nil
				pending_submit_snapshot = nil
			end
			if vim.api.nvim_buf_is_valid(lower_buf) then
				vim.api.nvim_buf_set_lines(lower_buf, 0, -1, false, { "" })
			end
			browser.restored_draft = nil
			browser.edit_target = nil
			local entry = current_entry()
			if entry and entry.type == "issue" then
				browser.mode = "new_pr_comment"
				if vim.api.nvim_win_is_valid(lower_win) then
					pcall(vim.api.nvim_win_set_config, lower_win, { title = " New PR Comment ", title_pos = "center" })
				end
			else
				browser.mode = "reply"
				if vim.api.nvim_win_is_valid(lower_win) then
					pcall(vim.api.nvim_win_set_config, lower_win, { title = " Reply ", title_pos = "center" })
				end
			end
			if vim.api.nvim_win_is_valid(left_win) then
				vim.api.nvim_set_current_win(left_win)
			end
			-- Re-render only after the draft is gone: the local backend calls back
			-- synchronously, so a refresh run by the caller would still see it and
			-- keep the `✎draft` marker in the list and the diff.
			if join then
				join.restored = true
				join.try()
			else
				refresh()
				get_ui().refresh_visible_extmarks()
			end
		end)
	end

	-- Restore text to lower buffer on error
	local function restore_lower_text(saved_lines)
		vim.schedule(function()
			if vim.api.nvim_buf_is_valid(lower_buf) then
				vim.api.nvim_buf_set_lines(lower_buf, 0, -1, false, saved_lines)
			end
		end)
	end

	-- A line/suggest draft row is not editable inline (mode "reply" but no
	-- thread to reply to); it is edited by jumping to the file with <CR>.
	-- issue drafts use new_pr_comment mode and are written in the input pane.
	local function is_file_draft_row(entry)
		return entry ~= nil and entry.type == "draft" and browser.mode ~= "new_pr_comment"
	end
	local function notify_file_draft()
		vim.notify("fude.nvim: Press <CR> to edit this draft in the file", vim.log.levels.INFO)
	end

	-- Submit handler for lower pane
	local function submit()
		local body = get_lower_text(lower_buf)
		if body == "" then
			return
		end

		local entry = current_entry()
		if not entry then
			return
		end

		if is_file_draft_row(entry) then
			notify_file_draft()
			return
		end

		-- Capture the draft key now (mode/edit_target are reset after success)
		pending_submit_key = lower_key_for_entry(entry, browser.mode, browser.edit_target)
		pending_submit_snapshot = drafts.revision(pending_submit_key)

		-- Save text for error recovery
		local saved_lines = vim.api.nvim_buf_get_lines(lower_buf, 0, -1, false)

		if browser.mode == "reply" then
			if entry.type == "review" then
				-- The first surviving reply may have no line and thus no entry in
				-- comment_map. Resolve from the selected thread, not the inline map.
				local first = entry.comments[1]
				local reply_target_id = util.null_to(first.in_reply_to_id, first.id)
				local join = new_refresh_join()
				get_sync().reply_to_comment(reply_target_id, body, function(err)
					if err then
						vim.notify("fude.nvim: Reply failed: " .. err, vim.log.levels.ERROR)
						restore_lower_text(saved_lines)
						return
					end
					vim.notify("fude.nvim: Reply posted", vim.log.levels.INFO)
					restore_lower_after_submit(join)
				end, join.on_refreshed)
			end
		elseif browser.mode == "edit" then
			local target_comment = browser.edit_target
			if not target_comment then
				return
			end
			if entry.type == "review" then
				local comments_mod = get_comments()
				if comments_mod.is_pending_comment(target_comment) then
					local pending_key = comments_mod.find_pending_key(target_comment.id)
					if pending_key and state.pending_comments[pending_key] then
						state.pending_comments[pending_key].body = body
						local join = new_refresh_join()
						get_sync().sync_pending_review(function(err)
							vim.schedule(function()
								if err then
									vim.notify("fude.nvim: Edit failed: " .. err, vim.log.levels.ERROR)
									restore_lower_text(saved_lines)
									get_ui().refresh_extmarks()
									refresh()
								else
									vim.notify("fude.nvim: Pending comment updated", vim.log.levels.INFO)
									restore_lower_after_submit(join)
								end
							end)
						end, join.on_refreshed)
					else
						local join = new_refresh_join()
						get_sync().edit_comment(target_comment.id, body, function(err)
							if err then
								vim.notify("fude.nvim: Edit failed: " .. err, vim.log.levels.ERROR)
								restore_lower_text(saved_lines)
								return
							end
							vim.notify("fude.nvim: Comment updated", vim.log.levels.INFO)
							restore_lower_after_submit(join)
						end, join.on_refreshed)
					end
				else
					local join = new_refresh_join()
					get_sync().edit_comment(target_comment.id, body, function(err)
						if err then
							vim.notify("fude.nvim: Edit failed: " .. err, vim.log.levels.ERROR)
							restore_lower_text(saved_lines)
							return
						end
						vim.notify("fude.nvim: Comment updated", vim.log.levels.INFO)
						restore_lower_after_submit(join)
					end, join.on_refreshed)
				end
			elseif entry.type == "issue" then
				get_gh().update_issue_comment(target_comment.id, body, function(err, _)
					if err then
						vim.notify("fude.nvim: Edit failed: " .. err, vim.log.levels.ERROR)
						restore_lower_text(saved_lines)
						return
					end
					vim.notify("fude.nvim: Comment updated", vim.log.levels.INFO)
					restore_lower_after_submit()
				end)
			end
		elseif browser.mode == "new_pr_comment" then
			if config.state.review_mode == "local" then
				vim.notify("fude.nvim: PR-level comments are not available in local review mode", vim.log.levels.WARN)
				return
			end
			get_gh().create_issue_comment(state.pr_number, body, function(err, _)
				if err then
					vim.notify("fude.nvim: Failed to post comment: " .. err, vim.log.levels.ERROR)
					restore_lower_text(saved_lines)
					return
				end
				vim.notify("fude.nvim: Comment posted", vim.log.levels.INFO)
				restore_lower_after_submit()
			end)
		end

		-- Show submitting state
		if vim.api.nvim_buf_is_valid(lower_buf) then
			vim.api.nvim_buf_set_lines(lower_buf, 0, -1, false, { "Submitting..." })
		end
		if vim.api.nvim_win_is_valid(left_win) then
			vim.api.nvim_set_current_win(left_win)
		end
	end

	-- Determine the "original" lines for the lower pane based on current mode.
	-- Used by the close/discard confirmation helper. For reply / new-comment
	-- modes a restored local draft is the baseline, so closing an unchanged
	-- restored draft does not prompt and the draft is preserved.
	local function current_lower_original()
		if browser.mode == "edit" and browser.edit_target then
			-- A restored edit draft is the baseline (matches what was prefilled),
			-- so closing it unchanged does not prompt; otherwise the comment body.
			local edit_draft = drafts.get(drafts.current_key("edit", browser.edit_target.id))
			if edit_draft then
				return vim.split(edit_draft, "\n")
			end
			return vim.split(format.normalize_newlines(browser.edit_target.body), "\n")
		end
		local draft = drafts.get(lower_key_for_entry(current_entry(), browser.mode, browser.edit_target))
		if draft then
			return vim.split(draft, "\n")
		end
		return { "" }
	end

	-- Cancel: clear lower buf, restore default mode, and return to left pane
	local function cancel_lower()
		if vim.api.nvim_buf_is_valid(lower_buf) then
			vim.api.nvim_buf_set_lines(lower_buf, 0, -1, false, { "" })
		end
		browser.restored_draft = nil
		browser.edit_target = nil
		-- Restore default mode based on current entry
		local entry = current_entry()
		if entry and entry.type == "issue" then
			browser.mode = "new_pr_comment"
			if vim.api.nvim_win_is_valid(lower_win) then
				pcall(vim.api.nvim_win_set_config, lower_win, { title = " New PR Comment ", title_pos = "center" })
			end
		else
			browser.mode = "reply"
			if vim.api.nvim_win_is_valid(lower_win) then
				pcall(vim.api.nvim_win_set_config, lower_win, { title = " Reply ", title_pos = "center" })
			end
		end
		if vim.api.nvim_win_is_valid(left_win) then
			vim.api.nvim_set_current_win(left_win)
		end
	end

	-- Close the browser, but confirm first if the lower pane has unsaved content
	-- (offering to save it as a local draft).
	local function close_with_confirm()
		local key = lower_key_for_entry(current_entry(), browser.mode, browser.edit_target)
		get_ui().confirm_close_with_draft(lower_buf, current_lower_original(), {
			-- key is nil when there is no draft target (e.g. a PR-level comment in
			-- local review mode); disable the save-draft option so we don't offer a
			-- no-op drafts.set(nil, …).
			allow_draft = key ~= nil and drafts.enabled(),
			on_save_draft = function(text)
				drafts.set(key, text)
				-- Refresh after the browser closes so the diff buffer (not the
				-- browser float) gets the draft indicator update.
				vim.schedule(function()
					get_ui().refresh_extmarks()
				end)
				vim.notify("fude.nvim: Draft saved", vim.log.levels.INFO)
			end,
			on_discard = function()
				drafts.remove(key)
				vim.schedule(function()
					get_ui().refresh_extmarks()
				end)
			end,
			on_close = close_browser,
		})
	end

	-- Focus the input pane, which update_right_panes has already put in the
	-- mode for the selected entry (Reply, New PR Comment, or an Edit in
	-- progress); not for a line/suggest draft row, whose input pane cannot submit.
	local function focus_reply()
		if is_file_draft_row(current_entry()) then
			notify_file_draft()
			return
		end
		if vim.api.nvim_win_is_valid(lower_win) then
			vim.api.nvim_set_current_win(lower_win)
		end
	end

	-- === LEFT PANE KEYMAPS ===

	vim.keymap.set("n", "q", close_with_confirm, { buffer = left_buf, desc = "Close comment browser" })

	vim.keymap.set("n", "r", focus_reply, { buffer = left_buf, desc = "Go to input pane (reply)" })

	vim.keymap.set("n", "<CR>", function()
		local entry = current_entry()
		if entry and (entry.type == "review" or entry.type == "draft") and entry.filename then
			close_browser()
			-- Focus may come back to the side panel or a chat pane.
			if not require("fude.files").leave_panel_window() then
				return
			end
			vim.cmd("edit " .. vim.fn.fnameescape(entry.filename))
			local lnum = math.max(1, entry.lnum or 1)
			pcall(vim.api.nvim_win_set_cursor, 0, { lnum, 0 })
			-- A draft has no submitted comment to view; just flash the line so the
			-- user can re-open input there (which restores the draft).
			if entry.type == "review" and config.opts.auto_view_comment then
				get_comments().view_comments()
			else
				get_ui().flash_line(lnum)
			end
		elseif entry and entry.type == "draft" and entry.kind == "issue" then
			-- PR-level draft: focus the lower input (prefilled with the draft).
			if vim.api.nvim_win_is_valid(lower_win) then
				vim.api.nvim_set_current_win(lower_win)
			end
		end
	end, { buffer = left_buf, desc = "Jump to file / edit draft" })

	vim.keymap.set("n", "R", function()
		refresh()
	end, { buffer = left_buf, desc = "Refresh" })

	vim.keymap.set("n", "o", function()
		local comment, url, reason = M.find_entry_open_target(current_entry(), browser.open_ctx.pr_url)
		if comment then
			get_ui().open_comment_in_browser(comment, browser.open_ctx)
		else
			util.open_url(url, reason)
		end
	end, { buffer = left_buf, desc = "Open thread on GitHub" })

	vim.keymap.set("n", "<Tab>", function()
		if vim.api.nvim_win_is_valid(upper_win) then
			vim.api.nvim_set_current_win(upper_win)
		end
	end, { buffer = left_buf, desc = "Go to thread pane" })

	-- === UPPER PANE KEYMAPS ===

	vim.keymap.set("n", "q", close_with_confirm, { buffer = upper_buf, desc = "Close" })

	vim.keymap.set("n", "r", focus_reply, { buffer = upper_buf, desc = "Go to input pane (reply)" })

	vim.keymap.set("n", "<Tab>", function()
		if vim.api.nvim_win_is_valid(lower_win) then
			vim.api.nvim_set_current_win(lower_win)
		end
	end, { buffer = upper_buf, desc = "Go to input pane" })

	vim.keymap.set("n", "<S-Tab>", function()
		if vim.api.nvim_win_is_valid(left_win) then
			vim.api.nvim_set_current_win(left_win)
		end
	end, { buffer = upper_buf, desc = "Go to list pane" })

	vim.keymap.set("n", "o", function()
		local entry = current_entry()
		if entry and entry.type == "draft" then
			-- The pane previews the draft body, which has no GitHub page
			local _, _, reason = M.find_entry_open_target(entry, browser.open_ctx.pr_url)
			util.open_url(nil, reason)
			return
		end
		local line = vim.api.nvim_win_get_cursor(upper_win)[1] - 1
		local index = format.find_comment_index_at_line(browser.thread_comment_ranges, line)
		get_ui().open_comment_in_browser(index and (browser.thread_comments or {})[index] or nil, browser.open_ctx)
	end, { buffer = upper_buf, desc = "Open comment on GitHub" })

	-- React to the comment under the cursor; the thread pane is redrawn with
	-- the new reactions (the comment objects are updated in place).
	-- :FudeReviewReact in the thread pane does the same.
	local function react()
		local entry = current_entry()
		if entry and entry.type == "draft" then
			vim.notify("fude.nvim: Drafts are not on GitHub yet", vim.log.levels.INFO)
			return
		end
		local line = vim.api.nvim_win_get_cursor(upper_win)[1] - 1
		local index = format.find_comment_index_at_line(browser.thread_comment_ranges, line)
		local comment = index and (browser.thread_comments or {})[index] or nil
		require("fude.reactions").pick(comment, browser.open_ctx, function()
			if not browser.closing and current_entry() == entry then
				update_right_panes(browser, entry, state.comments or {}, issue_comments)
			end
		end)
	end
	vim.keymap.set("n", "+", react, { buffer = upper_buf, desc = "Add/remove a reaction" })
	require("fude.reactions").set_buffer_handler(upper_buf, react)

	vim.keymap.set("n", "e", function()
		local entry = current_entry()
		if not entry or not entry.comments then
			return
		end

		-- Last own comment in the thread; review summary bodies are skipped
		-- since the comment endpoints cannot edit them.
		local target_comment = data.find_editable_comment(entry.comments, state.github_user)
		if not target_comment then
			vim.notify("fude.nvim: No editable comment found", vim.log.levels.WARN)
			return
		end

		-- For review comments, block edit of submitted if pending review exists
		if entry.type == "review" then
			local comments_mod = get_comments()
			if not comments_mod.is_pending_comment(target_comment) and state.pending_review_id then
				vim.notify(
					"fude.nvim: Cannot edit submitted comment while pending review exists. Run :FudeReviewSubmit first.",
					vim.log.levels.WARN
				)
				return
			end
		end

		browser.mode = "edit"
		browser.edit_target = target_comment
		-- Prefer a saved local draft over the current comment body.
		local draft = drafts.get(drafts.current_key("edit", target_comment.id))
		local body_lines = draft and vim.split(draft, "\n")
			or vim.split(format.normalize_newlines(target_comment.body), "\n")
		if vim.api.nvim_buf_is_valid(lower_buf) then
			vim.api.nvim_buf_set_lines(lower_buf, 0, -1, false, body_lines)
		end
		if vim.api.nvim_win_is_valid(lower_win) then
			pcall(vim.api.nvim_win_set_config, lower_win, { title = " Edit Comment ", title_pos = "center" })
			vim.api.nvim_set_current_win(lower_win)
		end
	end, { buffer = upper_buf, desc = "Edit comment" })

	vim.keymap.set("n", "d", function()
		local entry = current_entry()
		if not entry or not entry.comments then
			return
		end
		-- Last own comment in the thread; review summary bodies are skipped
		-- since a submitted review cannot be deleted.
		local target_comment = data.find_editable_comment(entry.comments, state.github_user)
		if not target_comment then
			vim.notify("fude.nvim: No deletable comment found", vim.log.levels.WARN)
			return
		end

		-- Block delete of submitted review comment if pending review exists
		if entry.type == "review" then
			local comments_mod = get_comments()
			if not comments_mod.is_pending_comment(target_comment) and state.pending_review_id then
				vim.notify(
					"fude.nvim: Cannot delete submitted comment while pending review exists. Run :FudeReviewSubmit first.",
					vim.log.levels.WARN
				)
				return
			end
		end

		vim.ui.select({ "Yes", "No" }, { prompt = "Delete this comment?" }, function(choice)
			if choice ~= "Yes" then
				return
			end

			if entry.type == "issue" then
				get_gh().delete_issue_comment(target_comment.id, function(err)
					if err then
						vim.notify("fude.nvim: Delete failed: " .. err, vim.log.levels.ERROR)
						return
					end
					vim.notify("fude.nvim: Comment deleted", vim.log.levels.INFO)
					refresh()
				end)
			else
				local comments_mod = get_comments()
				if comments_mod.is_pending_comment(target_comment) then
					local pending_key = comments_mod.find_pending_key(target_comment.id)
					if pending_key then
						state.pending_comments[pending_key] = nil
					end
					-- The list is rebuilt once the comments were fetched again (or
					-- right after a failure, since the comment is gone locally)
					get_sync().sync_pending_review(function(err)
						vim.schedule(function()
							if err then
								vim.notify("fude.nvim: Delete failed: " .. err, vim.log.levels.ERROR)
							else
								vim.notify("fude.nvim: Pending comment deleted", vim.log.levels.INFO)
							end
							get_ui().refresh_extmarks()
						end)
					end, function()
						vim.schedule(refresh)
					end)
				else
					local deleted = false
					local refreshed = config.state.review_mode == "local"
					-- Rebuilt once the comment is deleted and the comments were fetched
					-- again (the GitHub backend calls back before its fetch)
					get_sync().delete_comment(target_comment.id, function(err)
						if err then
							vim.notify("fude.nvim: Delete failed: " .. err, vim.log.levels.ERROR)
							return
						end
						vim.notify("fude.nvim: Comment deleted", vim.log.levels.INFO)
						deleted = true
						if refreshed then
							refresh()
						end
					end, function()
						refreshed = true
						if deleted then
							refresh()
						end
					end)
				end
			end
		end)
	end, { buffer = upper_buf, desc = "Delete comment" })

	-- === LOWER PANE KEYMAPS ===

	vim.keymap.set("n", "<CR>", submit, { buffer = lower_buf, desc = "Submit" })

	local function cancel_lower_with_confirm()
		local key = lower_key_for_entry(current_entry(), browser.mode, browser.edit_target)
		get_ui().confirm_close_with_draft(lower_buf, current_lower_original(), {
			-- key is nil when there is no draft target (e.g. a PR-level comment in
			-- local review mode); disable the no-op save-draft option.
			allow_draft = key ~= nil and drafts.enabled(),
			on_save_draft = function(text)
				drafts.set(key, text)
				vim.notify("fude.nvim: Draft saved", vim.log.levels.INFO)
			end,
			on_discard = function()
				drafts.remove(key)
			end,
			on_close = cancel_lower,
		})
	end

	vim.keymap.set("n", "q", cancel_lower_with_confirm, { buffer = lower_buf, desc = "Cancel" })

	vim.keymap.set("n", "<Esc>", cancel_lower_with_confirm, { buffer = lower_buf, desc = "Cancel" })

	vim.keymap.set("n", "<Tab>", function()
		if vim.api.nvim_win_is_valid(left_win) then
			vim.api.nvim_set_current_win(left_win)
		end
	end, { buffer = lower_buf, desc = "Go to list pane" })

	vim.keymap.set(
		{ "n", "i" },
		"<C-u>",
		scroll_upper("<C-u>"),
		{ buffer = lower_buf, nowait = true, desc = "Scroll thread up" }
	)
	vim.keymap.set(
		{ "n", "i" },
		"<C-d>",
		scroll_upper("<C-d>"),
		{ buffer = lower_buf, nowait = true, desc = "Scroll thread down" }
	)
end

--- Open the 3-pane comment browser.
function M.open()
	local state = config.state
	if not state.active then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end

	if (not state.comment_map or vim.tbl_isempty(state.comment_map)) and not state.pr_number then
		vim.notify("fude.nvim: No comments found", vim.log.levels.INFO)
		return
	end

	local diff = require("fude.diff")
	local repo_root = diff.get_repo_root()
	if not repo_root then
		return
	end

	-- Fetch issue comments, then build entries
	fetch_issue_comments(function(issue_comments)
		local entries = data.build_comment_browser_entries(
			state.comment_map,
			issue_comments,
			repo_root,
			config.format_date,
			state.pending_review_id,
			state.github_user,
			state.comments
		)
		entries = data.merge_draft_entries(entries, drafts.list_drafts(), repo_root, config.format_date)

		if #entries == 0 then
			vim.notify("fude.nvim: No comments found", vim.log.levels.INFO)
			return
		end

		create_browser(entries, issue_comments)
	end)
end

return M
