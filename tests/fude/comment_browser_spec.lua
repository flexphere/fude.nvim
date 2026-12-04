local config = require("fude.config")
local data = require("fude.comments.data")
local browser_mod = require("fude.ui.comment_browser")
local helpers = require("tests.helpers")

local function press(buf, key)
	for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
		if map.lhs == key then
			map.callback()
			return
		end
	end
	error("Missing mapping: " .. key)
end

describe("comment browser independent threads", function()
	after_each(function()
		browser_mod.close()
		helpers.cleanup()
	end)

	for _, mode in ipairs({ "github", "local" }) do
		it("routes selection, reply, edit and delete to one thread in " .. mode .. " mode", function()
			config.setup({ drafts = { enabled = false } })
			config.state.active = true
			config.state.review_mode = mode
			config.state.pr_number = 42
			config.state.github_user = "me"
			config.state.comments = {
				{ id = 1, path = "a.lua", line = 20, body = "single", user = { login = "me" }, created_at = "2026-01-01" },
				{
					id = 2,
					path = "a.lua",
					line = 20,
					start_line = 15,
					body = "range",
					user = { login = "me" },
					created_at = "2026-01-02",
				},
			}
			config.state.comment_map = data.build_comment_map(config.state.comments)
			helpers.mock(require("fude.diff"), "get_repo_root", function()
				return "/repo"
			end)
			helpers.mock(require("fude.comments.sync"), "fetch_pr_level_comments", function(_, cb)
				cb({})
			end)
			helpers.mock(vim, "notify", function() end)
			helpers.mock(vim.ui, "select", function(_, _, cb)
				cb("Yes")
			end)
			local backend = require(mode == "local" and "fude.comments.local_sync" or "fude.comments.sync")
			local replied, edited, deleted
			helpers.mock(backend, "reply_to_comment", function(id)
				replied = id
			end)
			helpers.mock(backend, "edit_comment", function(id)
				edited = id
			end)
			helpers.mock(backend, "delete_comment", function(id)
				deleted = id
			end)
			browser_mod.open()
			local browser = config.state.comment_browser
			assert.are.equal(2, #browser.entries)
			assert.are.equal(2, browser.entries[1].comments[1].id)
			local body = table.concat(vim.api.nvim_buf_get_lines(browser.upper_buf, 0, -1, false), "\n")
			assert.is_truthy(body:find("range", 1, true))
			assert.is_nil(body:find("single", 1, true))
			vim.api.nvim_buf_set_lines(browser.lower_buf, 0, -1, false, { "reply" })
			press(browser.lower_buf, "<CR>")
			assert.are.equal(2, replied)
			press(browser.upper_buf, "e")
			press(browser.lower_buf, "<CR>")
			assert.are.equal(2, edited)
			press(browser.upper_buf, "d")
			assert.are.equal(2, deleted)
			vim.api.nvim_set_current_win(browser.left_win)
			vim.api.nvim_win_set_cursor(browser.left_win, { 2, 0 })
			vim.api.nvim_exec_autocmds("CursorMoved", { buffer = browser.left_buf })
			body = table.concat(vim.api.nvim_buf_get_lines(browser.upper_buf, 0, -1, false), "\n")
			assert.is_truthy(body:find("single", 1, true))
			assert.is_nil(body:find("range", 1, true))
			press(browser.upper_buf, "d")
			assert.are.equal(1, deleted)
			-- The earliest surviving reply has no position and is absent from the
			-- inline map. Reply routing must use the selected thread's data.
			config.state.comments = {
				{ id = 3, in_reply_to_id = 2, path = "a.lua", line = vim.NIL, body = "first reply", created_at = "2026-01-03" },
				{ id = 4, in_reply_to_id = 2, path = "a.lua", line = 20, body = "second reply", created_at = "2026-01-04" },
			}
			config.state.comment_map = data.build_comment_map(config.state.comments)
			press(browser.left_buf, "R")
			assert.are.equal(1, #browser.entries)
			assert.are.equal(3, browser.entries[1].comments[1].id)
			replied = nil
			press(browser.lower_buf, "<CR>")
			assert.are.equal(2, replied)
			local opened, jumped
			helpers.mock(vim, "cmd", function(cmd)
				opened = cmd
			end)
			helpers.mock(vim.api, "nvim_win_set_cursor", function(_, pos)
				jumped = pos[1]
			end)
			helpers.mock(require("fude.comments"), "view_comments", function() end)
			helpers.mock(require("fude.ui"), "flash_line", function() end)
			press(browser.left_buf, "<CR>")
			assert.are.equal("edit /repo/a.lua", opened)
			assert.are.equal(20, jumped)
			assert.is_nil(config.state.comment_browser)
		end)
	end
end)

describe("comment browser o key", function()
	local opened, notified
	before_each(function()
		config.setup({ drafts = { enabled = false } })
		config.state.active = true
		config.state.review_mode = "github"
		config.state.pr_number = 42
		config.state.pr_url = "https://gh/pull/42"
		config.state.comments = {
			{ id = 1, path = "a.lua", line = 3, body = "root", created_at = "2026-01-01", html_url = "https://gh/r1" },
			{
				id = 2,
				in_reply_to_id = 1,
				path = "a.lua",
				line = 3,
				body = "reply",
				created_at = "2026-01-02",
				html_url = "https://gh/r2",
			},
		}
		config.state.comment_map = data.build_comment_map(config.state.comments)
		opened, notified = {}, {}
		helpers.mock(require("fude.diff"), "get_repo_root", function()
			return "/repo"
		end)
		helpers.mock(require("fude.comments.sync"), "fetch_pr_level_comments", function(_, cb)
			cb({ { id = 9, body = "issue", created_at = "2025-12-01", html_url = "https://gh/i9" } })
		end)
		helpers.mock(vim.ui, "open", function(url)
			table.insert(opened, url)
			return {}, nil
		end)
		helpers.mock(vim, "notify", function(msg)
			table.insert(notified, msg)
		end)
	end)

	after_each(function()
		browser_mod.close()
		helpers.cleanup()
	end)

	it("opens the thread root from the list and the comment under the cursor from the thread pane", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		assert.are.equal("review", browser.entries[1].type)
		press(browser.left_buf, "o")
		local lines = vim.api.nvim_buf_get_lines(browser.upper_buf, 0, -1, false)
		vim.api.nvim_win_set_cursor(browser.upper_win, { #lines, 0 })
		press(browser.upper_buf, "o")
		-- the separator between the two comments belongs to neither
		vim.api.nvim_win_set_cursor(browser.upper_win, { #lines - 2, 0 })
		press(browser.upper_buf, "o")
		assert.are.same({ "https://gh/r1", "https://gh/r2" }, opened)
		assert.are.same({ "fude.nvim: No comment under cursor" }, notified)
	end)

	it("opens the PR from the PR-level row and the PR-level comment from the thread pane", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		vim.api.nvim_set_current_win(browser.left_win)
		vim.api.nvim_win_set_cursor(browser.left_win, { 2, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = browser.left_buf })
		assert.are.equal("issue", browser.entries[2].type)
		press(browser.left_buf, "o")
		vim.api.nvim_win_set_cursor(browser.upper_win, { 1, 0 })
		press(browser.upper_buf, "o")
		assert.are.same({ "https://gh/pull/42", "https://gh/i9" }, opened)
	end)

	it("keeps the review state it was opened with after :FudeReviewStop resets the state", function()
		config.state.pending_review_id = 7
		config.state.comments[1].pull_request_review_id = 7
		config.state.comments[2].pull_request_review_id = 7
		config.state.comment_map = data.build_comment_map(config.state.comments)
		browser_mod.open()
		local browser = config.state.comment_browser
		local saved = config.state
		config.reset_state()
		press(browser.left_buf, "o")
		vim.api.nvim_win_set_cursor(browser.upper_win, { 1, 0 })
		press(browser.upper_buf, "o")
		assert.are.same({}, opened)
		local reason = "fude.nvim: Pending comments are not published on GitHub until the review is submitted"
		assert.are.same({ reason, reason }, notified)
		-- after_each closes the browser through the state it was registered in
		config.state = saved
	end)

	it("opens the PR from the PR-level row after :FudeReviewStop resets the state", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		vim.api.nvim_set_current_win(browser.left_win)
		vim.api.nvim_win_set_cursor(browser.left_win, { 2, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = browser.left_buf })
		local saved = config.state
		config.reset_state()
		press(browser.left_buf, "o")
		assert.are.same({ "https://gh/pull/42" }, opened)
		config.state = saved
	end)

	it(":FudeReviewReact in the thread pane reacts to the comment under the cursor, like +", function()
		local reactions = require("fude.reactions")
		local picked = {}
		helpers.mock(reactions, "pick", function(comment)
			table.insert(picked, comment.id)
		end)
		browser_mod.open()
		local browser = config.state.comment_browser
		local lines = vim.api.nvim_buf_get_lines(browser.upper_buf, 0, -1, false)
		vim.api.nvim_set_current_win(browser.upper_win)
		vim.api.nvim_win_set_cursor(browser.upper_win, { #lines, 0 })
		reactions.react_at_cursor()
		press(browser.upper_buf, "+")
		assert.are.same({ 2, 2 }, picked)
	end)

	it("opens nothing for a draft row from either pane and says why", function()
		helpers.mock(require("fude.drafts"), "list_drafts", function()
			return {
				{
					key = "k",
					kind = "line",
					body = "draft body",
					saved_at = "2027-01-01T00:00:00Z",
					path = "b.lua",
					end_line = 1,
				},
			}
		end)
		browser_mod.open()
		local browser = config.state.comment_browser
		local idx
		for i, e in ipairs(browser.entries) do
			if e.type == "draft" then
				idx = i
			end
		end
		vim.api.nvim_set_current_win(browser.left_win)
		vim.api.nvim_win_set_cursor(browser.left_win, { idx, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = browser.left_buf })
		press(browser.left_buf, "o")
		vim.api.nvim_win_set_cursor(browser.upper_win, { 3, 0 })
		press(browser.upper_buf, "o")
		assert.are.same({}, opened)
		local reason = "fude.nvim: Drafts are not on GitHub until they are submitted"
		assert.are.same({ reason, reason }, notified)
	end)
end)

describe("comment browser code above the thread", function()
	local HUNK = "@@ -8,3 +8,3 @@ function M.f()\n local a = 1\n-local b = 2\n+local b = 3\n return a + b"
	-- the path line, then 4 code lines (rows 1-4), each starting with the
	-- " 8  8 │ " number columns
	local CODE_LINES = 4
	local CODE_COL = #(" 8  8 " .. "│ ")
	local opened

	local function open_with(path)
		config.setup({ drafts = { enabled = false } })
		config.state.active = true
		config.state.review_mode = "github"
		config.state.pr_number = 42
		config.state.pr_url = "https://gh/pull/42"
		config.state.comments = {
			{
				id = 1,
				path = path,
				line = 10,
				diff_hunk = HUNK,
				body = "root",
				created_at = "2026-01-01",
				html_url = "https://gh/r1",
			},
			{
				id = 2,
				in_reply_to_id = 1,
				path = path,
				line = 10,
				diff_hunk = HUNK,
				body = "reply body",
				created_at = "2026-01-02",
				html_url = "https://gh/r2",
			},
		}
		config.state.comment_map = data.build_comment_map(config.state.comments)
		opened = {}
		helpers.mock(require("fude.diff"), "get_repo_root", function()
			return "/repo"
		end)
		helpers.mock(require("fude.comments.sync"), "fetch_pr_level_comments", function(_, cb)
			cb({})
		end)
		helpers.mock(vim.ui, "open", function(url)
			table.insert(opened, url)
			return {}, nil
		end)
		helpers.mock(vim, "notify", function() end)
		browser_mod.open()
		return config.state.comment_browser
	end

	--- Extmarks of the upper pane whose highlight group is a treesitter capture.
	local function syntax_marks(buf)
		local marks = {}
		for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
			local group = m[4].hl_group
			if type(group) == "string" and group:sub(1, 1) == "@" then
				table.insert(marks, m)
			end
		end
		return marks
	end

	after_each(function()
		browser_mod.close()
		helpers.cleanup()
	end)

	it("o in the thread pane opens the comment under the cursor when code is shown above the thread", function()
		local browser = open_with("lua/foo.lua")
		local lines = vim.api.nvim_buf_get_lines(browser.upper_buf, 0, -1, false)
		assert.is_truthy(lines[2]:find("local a = 1", 1, true))
		local reply_row
		for i, l in ipairs(lines) do
			if l == "reply body" then
				reply_row = i
			end
		end
		assert.is_not_nil(reply_row)
		vim.api.nvim_win_set_cursor(browser.upper_win, { reply_row, 0 })
		press(browser.upper_buf, "o")
		assert.are.same({ "https://gh/r2" }, opened)
		-- the path line and the code belong to no comment
		assert.are.equal("lua/foo.lua:L10", lines[1])
		vim.api.nvim_win_set_cursor(browser.upper_win, { 1, 0 })
		press(browser.upper_buf, "o")
		assert.are.same({ "https://gh/r2" }, opened)
	end)

	it("thread pane applies treesitter syntax highlights to the code above the thread", function()
		local browser = open_with("lua/foo.lua")
		local marks = syntax_marks(browser.upper_buf)
		assert.is_true(#marks > 0)
		for _, m in ipairs(marks) do
			assert.is_true(m[2] >= 1 and m[2] <= CODE_LINES)
			assert.is_true(m[3] >= CODE_COL)
		end
	end)

	it("thread pane shows the code without syntax highlights when no parser is available", function()
		local browser = open_with("foo.unknownext")
		local lines = vim.api.nvim_buf_get_lines(browser.upper_buf, 0, -1, false)
		assert.is_truthy(lines[2]:find("local a = 1", 1, true))
		assert.are.same({}, syntax_marks(browser.upper_buf))
	end)

	--- First row the upper pane's Markdown parser reads.
	local function markdown_start_row(buf)
		local parser = vim.treesitter.get_parser(buf, "markdown")
		parser:parse(true)
		return (parser:trees()[1]:root():range())
	end

	it("keeps the code above the thread out of the upper pane's Markdown parse", function()
		local browser = open_with("lua/foo.lua")
		-- the path line, 4 code lines, then "", the separator and ""
		assert.are.equal(CODE_LINES + 4, markdown_start_row(browser.upper_buf))
		-- an entry without code is parsed as Markdown from its first line again
		for _, c in ipairs(config.state.comments) do
			c.diff_hunk = nil
		end
		config.state.comment_map = data.build_comment_map(config.state.comments)
		press(browser.left_buf, "R")
		local lines = vim.api.nvim_buf_get_lines(browser.upper_buf, 0, -1, false)
		assert.is_nil(lines[2]:find("local a = 1", 1, true))
		assert.are.equal(0, markdown_start_row(browser.upper_buf))
	end)
end)

describe("build_markdown_region", function()
	it("covers the buffer from the first thread line to its end", function()
		local offsets = { [0] = 0, [7] = 70, [10] = 100 }
		assert.are.same(
			{ { { 7, 0, 70, 10, 0, 100 } } },
			browser_mod.build_markdown_region(7, 10, function(row)
				return offsets[row]
			end)
		)
		assert.are.same(
			{ { { 0, 0, 0, 10, 0, 100 } } },
			browser_mod.build_markdown_region(0, 10, function(row)
				return offsets[row]
			end)
		)
	end)
end)

describe("comment browser r key", function()
	local notified
	before_each(function()
		config.setup({ drafts = { enabled = false } })
		config.state.active = true
		config.state.review_mode = "github"
		config.state.pr_number = 42
		config.state.comments = {
			{ id = 1, path = "a.lua", line = 3, body = "root", created_at = "2026-01-01" },
		}
		config.state.comment_map = data.build_comment_map(config.state.comments)
		notified = {}
		helpers.mock(require("fude.diff"), "get_repo_root", function()
			return "/repo"
		end)
		helpers.mock(require("fude.comments.sync"), "fetch_pr_level_comments", function(_, cb)
			cb({ { id = 9, body = "issue", created_at = "2025-12-01" } })
		end)
		helpers.mock(vim, "notify", function(msg)
			table.insert(notified, msg)
		end)
	end)

	after_each(function()
		browser_mod.close()
		helpers.cleanup()
	end)

	local function select_row(browser, idx)
		vim.api.nvim_set_current_win(browser.left_win)
		vim.api.nvim_win_set_cursor(browser.left_win, { idx, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = browser.left_buf })
	end

	it("focuses the Reply input from the list pane and from the thread pane", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		assert.are.equal("review", browser.entries[1].type)
		vim.api.nvim_set_current_win(browser.left_win)
		press(browser.left_buf, "r")
		assert.are.equal(browser.lower_win, vim.api.nvim_get_current_win())
		assert.are.equal("reply", browser.mode)
		vim.api.nvim_set_current_win(browser.upper_win)
		press(browser.upper_buf, "r")
		assert.are.equal(browser.lower_win, vim.api.nvim_get_current_win())
		assert.are.same({}, notified)
	end)

	it("focuses the New PR Comment input on the PR-level row", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		assert.are.equal("issue", browser.entries[2].type)
		select_row(browser, 2)
		press(browser.left_buf, "r")
		assert.are.equal(browser.lower_win, vim.api.nvim_get_current_win())
		assert.are.equal("new_pr_comment", browser.mode)
	end)

	it("stays put on a line draft row and says to edit it in the file", function()
		helpers.mock(require("fude.drafts"), "list_drafts", function()
			return {
				{
					key = "k",
					kind = "line",
					body = "draft body",
					saved_at = "2027-01-01T00:00:00Z",
					path = "b.lua",
					end_line = 1,
				},
			}
		end)
		browser_mod.open()
		local browser = config.state.comment_browser
		local idx
		for i, e in ipairs(browser.entries) do
			if e.type == "draft" then
				idx = i
			end
		end
		select_row(browser, idx)
		press(browser.left_buf, "r")
		assert.are.equal(browser.left_win, vim.api.nvim_get_current_win())
		vim.api.nvim_set_current_win(browser.upper_win)
		press(browser.upper_buf, "r")
		assert.are.equal(browser.upper_win, vim.api.nvim_get_current_win())
		local reason = "fude.nvim: Press <CR> to edit this draft in the file"
		assert.are.same({ reason, reason }, notified)
	end)
end)

describe("comment browser open helpers", function()
	it("find_entry_open_target picks the thread root, the PR, or explains a draft", function()
		local root = { id = 1 }
		assert.are.equal(root, (browser_mod.find_entry_open_target({ type = "review", comments = { root, { id = 2 } } })))
		assert.are.same({ nil, "u", nil }, { browser_mod.find_entry_open_target({ type = "issue" }, "u") })
		assert.are.same({ nil, nil, "No PR URL to open" }, { browser_mod.find_entry_open_target({ type = "issue" }, nil) })
		assert.are.same(
			{ nil, nil, "Drafts are not on GitHub until they are submitted" },
			{ browser_mod.find_entry_open_target({ type = "draft", kind = "line" }, "u") }
		)
		assert.are.same({ nil, nil, "No thread under cursor" }, { browser_mod.find_entry_open_target(nil, "u") })
		assert.are.same(
			{ nil, nil, "No comment under cursor" },
			{ browser_mod.find_entry_open_target({ type = "review", comments = {} }, "u") }
		)
	end)

	it("find_thread_comments lists what the thread pane shows", function()
		local c = { { id = 1 } }
		local issues = { { id = 9 } }
		assert.are.equal(c, browser_mod.find_thread_comments({ type = "review", comments = c }, issues))
		assert.are.equal(issues, browser_mod.find_thread_comments({ type = "issue" }, issues))
		assert.are.same({}, browser_mod.find_thread_comments({ type = "draft" }, issues))
		assert.are.same({}, browser_mod.find_thread_comments(nil, issues))
	end)
end)

describe("comment browser cursor position", function()
	-- Issue comments the mocked PR-level fetch yields; `defer_fetch` parks the
	-- next fetch's callback in `parked` instead of answering at once.
	local issue_comments
	local defer_fetch
	local parked

	--- A review comment; each thread lives in its own file so their positions
	--- never collide. A reply shares its root's path and line.
	local function comment(id, ts, body, opts)
		opts = opts or {}
		local root = opts.reply_to or id
		return {
			id = id,
			in_reply_to_id = opts.reply_to,
			path = "f" .. root .. ".lua",
			line = 1,
			body = body,
			user = { login = opts.user or "other" },
			created_at = ts,
		}
	end

	local function set_comments(list)
		config.state.comments = list
		config.state.comment_map = data.build_comment_map(list)
	end

	--- The GitHub backend's order: the callback first, the comments fetched
	--- again later (`update`), and on_refreshed once they are in place.
	local function later(cb, update, on_refreshed)
		cb(nil)
		vim.defer_fn(function()
			update()
			if on_refreshed then
				on_refreshed()
			end
		end, 30)
	end

	local function setup_state()
		config.setup({ drafts = { enabled = false } })
		config.state.active = true
		config.state.review_mode = "github"
		config.state.pr_number = 42
		config.state.github_user = "me"
	end

	before_each(function()
		setup_state()
		issue_comments = {}
		defer_fetch = false
		parked = nil
		helpers.mock(require("fude.diff"), "get_repo_root", function()
			return "/repo"
		end)
		helpers.mock(require("fude.comments.sync"), "fetch_pr_level_comments", function(_, cb)
			if defer_fetch then
				defer_fetch = false
				parked = cb
				return
			end
			cb(vim.deepcopy(issue_comments))
		end)
		helpers.mock(vim, "notify", function() end)
		helpers.mock(vim.ui, "select", function(_, _, cb)
			cb("Yes")
		end)
	end)

	after_each(function()
		browser_mod.close()
		helpers.cleanup()
	end)

	local function browser()
		return config.state.comment_browser
	end

	--- Row of the entry `pred` accepts, or nil.
	local function row_of(pred)
		for i, e in ipairs(browser().entries) do
			if pred(e) then
				return i
			end
		end
		return nil
	end

	--- Predicate for the review thread rooted at `root_id`.
	local function thread(root_id)
		return function(e)
			if e.type ~= "review" then
				return false
			end
			local first = e.comments[1]
			local root = (first.in_reply_to_id ~= nil and first.in_reply_to_id ~= vim.NIL) and first.in_reply_to_id
				or first.id
			return root == root_id
		end
	end

	local function issue_row(e)
		return e.type == "issue"
	end

	local function select_row(idx)
		local b = browser()
		vim.api.nvim_set_current_win(b.left_win)
		vim.api.nvim_win_set_cursor(b.left_win, { idx, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b.left_buf })
	end

	--- "Selected": the list cursor is on the row, current_entry_idx is the row,
	--- and the upper pane shows the row's identifying body.
	local function assert_selected(idx, marker)
		local b = browser()
		assert.is_not_nil(b)
		assert.are.equal(idx, vim.api.nvim_win_get_cursor(b.left_win)[1])
		assert.are.equal(idx, b.current_entry_idx)
		local body = table.concat(vim.api.nvim_buf_get_lines(b.upper_buf, 0, -1, false), "\n")
		assert.is_truthy(body:find(marker, 1, true), "upper pane lacks " .. marker .. ":\n" .. body)
	end

	-- Threads 1 (newest), 2, 3 (oldest): rows 1, 2, 3
	local function three_threads()
		return {
			comment(1, "2026-01-03T00:00:00Z", "body-one"),
			comment(2, "2026-01-02T00:00:00Z", "body-two"),
			comment(3, "2026-01-01T00:00:00Z", "body-three"),
		}
	end

	it("R で並びが変わっても見ていたスレッドを選んだままにする", function()
		set_comments(three_threads())
		browser_mod.open()
		assert.are.equal(3, row_of(thread(3)))
		select_row(3)
		assert_selected(3, "body-three")
		-- A new reply lifts thread 3 to the top
		local list = three_threads()
		table.insert(list, comment(4, "2026-01-04T00:00:00Z", "reply-three", { reply_to = 3 }))
		set_comments(list)
		press(browser().left_buf, "R")
		local row = row_of(thread(3))
		assert.are_not.equal(3, row)
		assert_selected(row, "body-three")
	end)

	it("返信の送信後も返信したスレッドを選んだままにする", function()
		set_comments(three_threads())
		local replied
		helpers.mock(require("fude.comments.sync"), "reply_to_comment", function(id, body, cb, on_refreshed)
			replied = id
			later(cb, function()
				local list = vim.deepcopy(config.state.comments)
				table.insert(list, comment(4, "2026-01-04T00:00:00Z", body, { reply_to = id }))
				set_comments(list)
			end, on_refreshed)
		end)
		browser_mod.open()
		select_row(3)
		assert_selected(3, "body-three")
		vim.api.nvim_buf_set_lines(browser().lower_buf, 0, -1, false, { "my reply" })
		press(browser().lower_buf, "<CR>")
		assert.are.equal(3, replied)
		assert.is_true(helpers.wait_for(function()
			local b = browser()
			return b ~= nil and #b.entries == 3 and b.entries[1].comments[1].id == 3
		end, 2000))
		local row = row_of(thread(3))
		assert.are_not.equal(3, row)
		assert_selected(row, "body-three")
	end)

	it("keeps the replied thread in local mode, whose backend updates before calling back", function()
		config.state.review_mode = "local"
		set_comments(three_threads())
		-- Synchronous like local_sync: the comments are updated, then the
		-- callback runs; on_refreshed is never called
		helpers.mock(require("fude.comments.local_sync"), "reply_to_comment", function(id, body, cb)
			local list = vim.deepcopy(config.state.comments)
			table.insert(list, comment(4, "2026-01-04T00:00:00Z", body, { reply_to = id }))
			set_comments(list)
			cb(nil)
		end)
		browser_mod.open()
		select_row(3)
		vim.api.nvim_buf_set_lines(browser().lower_buf, 0, -1, false, { "my reply" })
		press(browser().lower_buf, "<CR>")
		assert.is_true(helpers.wait_for(function()
			local b = browser()
			return b ~= nil and b.entries[1].comments[1].id == 3
		end, 2000))
		assert_selected(1, "body-three")
	end)

	it("編集の送信後も編集したスレッドを選んだままにする", function()
		-- Thread 3 holds the user's own reply, the comment `e` edits
		local function base()
			return {
				comment(1, "2026-01-03T00:00:00Z", "body-one"),
				comment(2, "2026-01-02T00:00:00Z", "body-two"),
				comment(3, "2026-01-01T00:00:00Z", "body-three"),
				comment(5, "2026-01-01T01:00:00Z", "my-reply", { reply_to = 3, user = "me" }),
			}
		end
		set_comments(base())
		local edited
		helpers.mock(require("fude.comments.sync"), "edit_comment", function(id, body, cb, on_refreshed)
			edited = id
			later(cb, function()
				local list = vim.deepcopy(config.state.comments)
				for _, c in ipairs(list) do
					if c.id == id then
						c.body = body
					end
				end
				-- Meanwhile another thread got a new comment and entered at the top
				table.insert(list, comment(10, "2026-01-05T00:00:00Z", "body-ten"))
				set_comments(list)
			end, on_refreshed)
		end)
		browser_mod.open()
		assert.are.equal(3, row_of(thread(3)))
		select_row(3)
		assert_selected(3, "body-three")
		press(browser().upper_buf, "e")
		vim.api.nvim_buf_set_lines(browser().lower_buf, 0, -1, false, { "edited reply" })
		press(browser().lower_buf, "<CR>")
		assert.are.equal(5, edited)
		assert.is_true(helpers.wait_for(function()
			local b = browser()
			return b ~= nil and #b.entries == 4
		end, 2000))
		local row = row_of(thread(3))
		assert.are_not.equal(3, row)
		assert_selected(row, "body-three")
	end)

	it("pending のコメントを編集した後もスレッドを選んだままにする", function()
		-- Thread 50 is the user's own pending comment (pending review 500).
		-- Editing it re-creates the pending review, so the comment comes back
		-- under a new id (60) and review id (600): its root id no longer
		-- identifies the thread, its path and line range do.
		local function pending(id, review_id, body)
			local c = comment(id, "2026-01-01T00:00:00Z", body, { user = "me" })
			c.path = "fp.lua"
			c.line = 4
			c.pull_request_review_id = review_id
			return c
		end
		set_comments({
			comment(1, "2026-01-03T00:00:00Z", "body-one"),
			comment(2, "2026-01-02T00:00:00Z", "body-two"),
			pending(50, 500, "pending-body"),
		})
		config.state.pending_review_id = 500
		config.state.pending_comments = {
			["fp.lua:4:4"] = { id = 50, path = "fp.lua", start_line = 4, line = 4, body = "pending-body" },
		}
		local synced
		helpers.mock(require("fude.comments.sync"), "sync_pending_review", function(cb, on_refreshed)
			synced = config.state.pending_comments["fp.lua:4:4"].body
			later(cb, function()
				config.state.pending_review_id = 600
				config.state.pending_comments = {
					["fp.lua:4:4"] = { id = 60, path = "fp.lua", start_line = 4, line = 4, body = synced },
				}
				-- Meanwhile another thread got a new comment and entered at the top
				set_comments({
					comment(10, "2026-01-05T00:00:00Z", "body-ten"),
					comment(1, "2026-01-03T00:00:00Z", "body-one"),
					comment(2, "2026-01-02T00:00:00Z", "body-two"),
					pending(60, 600, synced),
				})
			end, on_refreshed)
		end)
		browser_mod.open()
		local function pending_thread(e)
			return e.type == "review" and e.comments[1].path == "fp.lua"
		end
		assert.are.equal(3, row_of(pending_thread))
		select_row(3)
		assert_selected(3, "pending-body")
		press(browser().upper_buf, "e")
		assert.are.equal("edit", browser().mode)
		vim.api.nvim_buf_set_lines(browser().lower_buf, 0, -1, false, { "edited-pending" })
		press(browser().lower_buf, "<CR>")
		assert.are.equal("edited-pending", synced)
		assert.is_true(helpers.wait_for(function()
			local b = browser()
			return b ~= nil and #b.entries == 4
		end, 2000))
		local row = row_of(pending_thread)
		assert.are_not.equal(3, row)
		assert.are.equal(60, browser().entries[row].comments[1].id)
		assert_selected(row, "edited-pending")
	end)

	it("返信を消した後もスレッドを選んだままにする", function()
		-- The user's reply makes thread 3 the second newest (row 2)
		set_comments({
			comment(1, "2026-01-03T00:00:00Z", "body-one"),
			comment(2, "2026-01-02T00:00:00Z", "body-two"),
			comment(3, "2026-01-01T00:00:00Z", "body-three"),
			comment(5, "2026-01-02T12:00:00Z", "my-reply", { reply_to = 3, user = "me" }),
		})
		local deleted
		helpers.mock(require("fude.comments.sync"), "delete_comment", function(id, cb, on_refreshed)
			deleted = id
			later(cb, function()
				local list = {}
				for _, c in ipairs(config.state.comments) do
					if c.id ~= id then
						table.insert(list, c)
					end
				end
				set_comments(list)
			end, on_refreshed)
		end)
		browser_mod.open()
		assert.are.equal(2, row_of(thread(3)))
		select_row(2)
		assert_selected(2, "body-three")
		press(browser().upper_buf, "d")
		assert.are.equal(5, deleted)
		assert.is_true(helpers.wait_for(function()
			local b = browser()
			return b ~= nil and #b.entries[row_of(thread(3))].comments == 1
		end, 2000))
		local row = row_of(thread(3))
		assert.are_not.equal(2, row)
		assert_selected(row, "body-three")
	end)

	it("R で並びが変わっても PR 全体のコメントの行を選んだままにする", function()
		set_comments(three_threads())
		issue_comments =
			{ { id = 100, body = "issue-old", user = { login = "other" }, created_at = "2026-01-01T12:00:00Z" } }
		browser_mod.open()
		assert.are.equal(3, row_of(issue_row))
		select_row(3)
		assert_selected(3, "issue-old")
		table.insert(
			issue_comments,
			{ id = 101, body = "issue-new", user = { login = "other" }, created_at = "2026-01-09T00:00:00Z" }
		)
		press(browser().left_buf, "R")
		local row = row_of(issue_row)
		assert.are_not.equal(3, row)
		assert_selected(row, "issue-old")
	end)

	it("新規 PR コメントの送信後も PR 全体のコメントの行を選んだままにする", function()
		set_comments(three_threads())
		issue_comments =
			{ { id = 100, body = "issue-old", user = { login = "other" }, created_at = "2026-01-01T12:00:00Z" } }
		local posted
		helpers.mock(require("fude.gh"), "create_issue_comment", function(pr_number, body, cb)
			posted = { pr_number, body }
			table.insert(
				issue_comments,
				{ id = 101, body = body, user = { login = "me" }, created_at = "2026-01-09T00:00:00Z" }
			)
			cb(nil, {})
		end)
		browser_mod.open()
		assert.are.equal(3, row_of(issue_row))
		select_row(3)
		assert_selected(3, "issue-old")
		assert.are.equal("new_pr_comment", browser().mode)
		vim.api.nvim_buf_set_lines(browser().lower_buf, 0, -1, false, { "hello" })
		press(browser().lower_buf, "<CR>")
		assert.are.same({ 42, "hello" }, posted)
		assert.is_true(helpers.wait_for(function()
			local b = browser()
			return b ~= nil and b.entries[1].type == "issue"
		end, 2000))
		local row = row_of(issue_row)
		assert.are_not.equal(3, row)
		assert_selected(row, "issue-old")
	end)

	it("R で並びが変わっても下書きの行を選んだままにする", function()
		set_comments(three_threads())
		helpers.mock(require("fude.drafts"), "list_drafts", function()
			return {
				{
					key = "draft-key",
					kind = "line",
					body = "draft-body",
					saved_at = "2026-01-01T12:00:00Z",
					path = "z.lua",
					start_line = 1,
					end_line = 1,
				},
			}
		end)
		local function draft_row(e)
			return e.type == "draft"
		end
		browser_mod.open()
		assert.are.equal(3, row_of(draft_row))
		select_row(3)
		assert_selected(3, "draft-body")
		local list = three_threads()
		table.insert(list, comment(4, "2026-01-04T00:00:00Z", "reply-three", { reply_to = 3 }))
		set_comments(list)
		press(browser().left_buf, "R")
		local row = row_of(draft_row)
		assert.are_not.equal(3, row)
		assert_selected(row, "draft-body")
	end)

	it("見ていたスレッドが消えたら元の行番号の行を選ぶ", function()
		set_comments(three_threads())
		browser_mod.open()
		select_row(2)
		assert_selected(2, "body-two")
		-- Thread 2 is gone; two rows remain
		set_comments({
			comment(1, "2026-01-03T00:00:00Z", "body-one"),
			comment(3, "2026-01-01T00:00:00Z", "body-three"),
		})
		press(browser().left_buf, "R")
		assert.is_nil(row_of(thread(2)))
		assert.are.equal(2, #browser().entries)
		assert_selected(2, "body-three")
	end)

	it("見ていたスレッドが消えて件数が減ったら最後の行を選ぶ", function()
		set_comments(three_threads())
		browser_mod.open()
		select_row(3)
		assert_selected(3, "body-three")
		set_comments({
			comment(1, "2026-01-03T00:00:00Z", "body-one"),
			comment(2, "2026-01-02T00:00:00Z", "body-two"),
		})
		press(browser().left_buf, "R")
		assert.is_nil(row_of(thread(3)))
		assert.are.equal(2, #browser().entries)
		assert_selected(2, "body-two")
	end)

	it("開き直すと閉じる前のスレッドを選んで開く", function()
		set_comments(three_threads())
		browser_mod.open()
		select_row(3)
		assert_selected(3, "body-three")
		press(browser().left_buf, "q")
		assert.is_nil(browser())
		-- A reply moves thread 3 to row 2
		local list = three_threads()
		table.insert(list, comment(4, "2026-01-02T12:00:00Z", "reply-three", { reply_to = 3 }))
		set_comments(list)
		browser_mod.open()
		local row = row_of(thread(3))
		assert.are.equal(2, row)
		assert_selected(row, "body-three")
	end)

	-- Threads 1..4, newest first
	local function four_threads()
		local list = three_threads()
		table.insert(list, comment(4, "2025-12-31T00:00:00Z", "body-four"))
		return list
	end

	it("閉じる前のスレッドが無ければ同じ行番号で開く", function()
		set_comments(four_threads())
		browser_mod.open()
		select_row(3)
		assert_selected(3, "body-three")
		press(browser().left_buf, "q")
		set_comments({
			comment(1, "2026-01-03T00:00:00Z", "body-one"),
			comment(2, "2026-01-02T00:00:00Z", "body-two"),
			comment(4, "2025-12-31T00:00:00Z", "body-four"),
		})
		browser_mod.open()
		assert.is_nil(row_of(thread(3)))
		assert_selected(3, "body-four")
	end)

	it("閉じる前のスレッドが無く件数が減っていれば最後の行で開く", function()
		set_comments(four_threads())
		browser_mod.open()
		select_row(4)
		assert_selected(4, "body-four")
		press(browser().left_buf, "q")
		set_comments({
			comment(1, "2026-01-03T00:00:00Z", "body-one"),
			comment(2, "2026-01-02T00:00:00Z", "body-two"),
		})
		browser_mod.open()
		assert.is_nil(row_of(thread(4)))
		assert.are.equal(2, #browser().entries)
		assert_selected(2, "body-two")
	end)

	it("a row found only by its row number on open does not replace the remembered row", function()
		set_comments(four_threads())
		browser_mod.open()
		select_row(3)
		press(browser().left_buf, "q")
		-- Thread 3 is gone: the browser opens on row 3 (thread 4) ...
		set_comments({
			comment(1, "2026-01-03T00:00:00Z", "body-one"),
			comment(2, "2026-01-02T00:00:00Z", "body-two"),
			comment(4, "2025-12-31T00:00:00Z", "body-four"),
		})
		browser_mod.open()
		assert_selected(3, "body-four")
		press(browser().left_buf, "q")
		-- ... and once thread 3 is back (now at the top), it is the one selected
		local list = four_threads()
		table.insert(list, comment(5, "2026-01-04T00:00:00Z", "reply-three", { reply_to = 3 }))
		set_comments(list)
		browser_mod.open()
		assert_selected(1, "body-three")
	end)

	it("レビューを止めた後は 1 行目で開く", function()
		set_comments(three_threads())
		browser_mod.open()
		select_row(3)
		press(browser().left_buf, "q")
		-- Within the session the position is remembered ...
		browser_mod.open()
		assert_selected(3, "body-three")
		press(browser().left_buf, "q")
		-- ... and :FudeReviewStop's reset_state forgets it
		config.reset_state()
		setup_state()
		set_comments(three_threads())
		browser_mod.open()
		assert_selected(1, "body-one")
	end)

	it("閉じた後に届いた refresh の結果は開き直す位置を変えない", function()
		-- X is the PR-level row. The late refresh result has no PR-level
		-- comments, so X is missing from the list it builds and X's old row
		-- holds thread 3 instead: applying that late result to the remembered
		-- position would fall back to the row number and remember thread 3.
		-- The reopened list has X again, and X must be the one selected.
		local issue = { id = 100, body = "issue-old", user = { login = "other" }, created_at = "2026-01-01T12:00:00Z" }
		set_comments(three_threads())
		issue_comments = { issue }
		browser_mod.open()
		-- Rows: thread 1, thread 2, PR-level (X), thread 3
		assert.are.equal(3, row_of(issue_row))
		select_row(3)
		assert_selected(3, "issue-old")
		defer_fetch = true
		press(browser().left_buf, "R")
		assert.is_not_nil(parked)
		press(browser().left_buf, "q")
		assert.is_nil(browser())
		-- Late result without PR-level comments: rows thread 1, 2, 3, so row 3
		-- (X's old row) is thread 3
		parked({})
		-- The late result does not reopen the browser
		assert.is_nil(browser())
		-- On reopen the PR-level comments are back
		issue_comments = { issue }
		browser_mod.open()
		local row = row_of(issue_row)
		assert.are.equal(3, row)
		assert_selected(row, "issue-old")
	end)
end)

describe("comment browser row identity", function()
	it("build_entry_key keys a thread by its root, the PR-level row by type, a draft by its key", function()
		assert.are.equal("review:7", browser_mod.build_entry_key({ type = "review", comments = { { id = 7 } } }))
		-- The root was deleted: the first surviving reply names it
		assert.are.equal(
			"review:7",
			browser_mod.build_entry_key({ type = "review", comments = { { id = 9, in_reply_to_id = 7 } } })
		)
		assert.are.equal(
			"review:7",
			browser_mod.build_entry_key({ type = "review", comments = { { id = 7, in_reply_to_id = vim.NIL } } })
		)
		assert.are.equal("issue", browser_mod.build_entry_key({ type = "issue", comments = { { id = 1 } } }))
		assert.are.equal("draft:k", browser_mod.build_entry_key({ type = "draft", draft_key = "k" }))
		assert.is_nil(browser_mod.build_entry_key({ type = "draft" }))
		assert.is_nil(browser_mod.build_entry_key({ type = "review", comments = {} }))
		assert.is_nil(browser_mod.build_entry_key(nil))
	end)

	it("build_entry_key keys a thread rooted in the pending review by path and range", function()
		local root = { id = 50, pull_request_review_id = 500 }
		local entry = { type = "review", path = "a.lua", start_line = 3, line = 5, comments = { root } }
		assert.are.equal("pending:a.lua:3:5", browser_mod.build_entry_key(entry, 500))
		-- Single line
		entry.start_line = nil
		assert.are.equal("pending:a.lua:5:5", browser_mod.build_entry_key(entry, 500))
		-- Another review, or no pending review: the root id
		assert.are.equal("review:50", browser_mod.build_entry_key(entry, 600))
		assert.are.equal("review:50", browser_mod.build_entry_key(entry, nil))
		-- A submitted root with a pending reply keeps its root id
		local thread = {
			type = "review",
			path = "a.lua",
			line = 5,
			comments = {
				{ id = 1, pull_request_review_id = 10 },
				{ id = 2, in_reply_to_id = 1, pull_request_review_id = 500 },
			},
		}
		assert.are.equal("review:1", browser_mod.build_entry_key(thread, 500))
		-- A pending reply heading a thread whose root is gone is not a pending root
		local orphan = {
			type = "review",
			path = "a.lua",
			line = 5,
			comments = { { id = 2, in_reply_to_id = 1, pull_request_review_id = 500 } },
		}
		assert.are.equal("review:1", browser_mod.build_entry_key(orphan, 500))
		-- Synthetic pending comments (merge_pending_into_comments) have no id
		local synthetic = { type = "review", path = "b.lua", line = 2, comments = { { pull_request_review_id = 500 } } }
		assert.are.equal("pending:b.lua:2:2", browser_mod.build_entry_key(synthetic, 500))
	end)

	it(
		"find_entry_index falls back to the row number when the key is not unique, and says how it found the row",
		function()
			local function pending(path, line)
				return { type = "review", path = path, line = line, comments = { { pull_request_review_id = 500 } } }
			end
			local entries = { pending("a.lua", 1), pending("a.lua", 1), pending("b.lua", 2) }
			local idx, matched = browser_mod.find_entry_index(entries, "pending:a.lua:1:1", 3, 500)
			assert.are.equal(3, idx)
			assert.is_false(matched)
			idx, matched = browser_mod.find_entry_index(entries, "pending:b.lua:2:2", 1, 500)
			assert.are.equal(3, idx)
			assert.is_true(matched)
			idx, matched = browser_mod.find_entry_index(entries, nil, nil, 500)
			assert.are.equal(1, idx)
			assert.is_false(matched)
		end
	)

	it("find_entry_index finds the row by key, else keeps the row number within the list", function()
		local entries = {
			{ type = "review", comments = { { id = 1 } } },
			{ type = "issue", comments = {} },
			{ type = "draft", draft_key = "d" },
		}
		assert.are.equal(2, browser_mod.find_entry_index(entries, "issue", 1))
		assert.are.equal(3, browser_mod.find_entry_index(entries, "draft:d", nil))
		assert.are.equal(1, browser_mod.find_entry_index(entries, "review:1", 3))
		-- Key gone: the old row number, the last row when the list is shorter
		assert.are.equal(2, browser_mod.find_entry_index(entries, "review:99", 2))
		assert.are.equal(3, browser_mod.find_entry_index(entries, "review:99", 8))
		-- Nothing remembered: the first row
		assert.are.equal(1, browser_mod.find_entry_index(entries, nil, nil))
		assert.are.equal(1, browser_mod.find_entry_index(entries, nil, 0))
		assert.are.equal(0, browser_mod.find_entry_index({}, "issue", 2))
	end)
end)

describe("comment browser position on every close path", function()
	before_each(function()
		config.setup({ drafts = { enabled = false } })
		config.state.active = true
		config.state.review_mode = "github"
		config.state.pr_number = 42
		config.state.comments = {
			{ id = 1, path = "f1.lua", line = 1, body = "body-one", created_at = "2026-01-03T00:00:00Z" },
			{ id = 2, path = "f2.lua", line = 1, body = "body-two", created_at = "2026-01-02T00:00:00Z" },
			{ id = 3, path = "f3.lua", line = 1, body = "body-three", created_at = "2026-01-01T00:00:00Z" },
		}
		config.state.comment_map = data.build_comment_map(config.state.comments)
		helpers.mock(require("fude.diff"), "get_repo_root", function()
			return "/repo"
		end)
		helpers.mock(require("fude.comments.sync"), "fetch_pr_level_comments", function(_, cb)
			cb({})
		end)
		helpers.mock(vim, "notify", function() end)
	end)

	after_each(function()
		browser_mod.close()
		helpers.cleanup()
	end)

	local paths = {
		["<CR> jump"] = function(b)
			helpers.mock(vim, "cmd", function() end)
			helpers.mock(require("fude.comments"), "view_comments", function() end)
			helpers.mock(require("fude.ui"), "flash_line", function() end)
			press(b.left_buf, "<CR>")
		end,
		["closing a pane window"] = function(b)
			vim.api.nvim_win_close(b.upper_win, true)
		end,
		["close from outside"] = function()
			browser_mod.close()
		end,
	}

	for name, close in pairs(paths) do
		it("reopens on the row selected before " .. name, function()
			browser_mod.open()
			local b = config.state.comment_browser
			vim.api.nvim_set_current_win(b.left_win)
			vim.api.nvim_win_set_cursor(b.left_win, { 3, 0 })
			vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b.left_buf })
			close(b)
			assert.is_nil(config.state.comment_browser)
			assert.are.same({ key = "review:3", row = 3 }, config.state.comment_browser_position)
			browser_mod.open()
			b = config.state.comment_browser
			assert.are.equal(3, vim.api.nvim_win_get_cursor(b.left_win)[1])
			assert.are.equal(3, b.current_entry_idx)
		end)
	end
end)
