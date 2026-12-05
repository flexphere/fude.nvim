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

describe("comment browser d key on draft rows", function()
	local drafts = require("fude.drafts")
	local tmp, notified, pending_select, fetches, redraws
	local LINE_A = drafts.make_draft_key("o/r", 42, "line", "a.lua", 7, 7)
	local LINE_B = drafts.make_draft_key("o/r", 42, "line", "b.lua", 3, 3)
	local REPLY = drafts.make_draft_key("o/r", 42, "reply", 1)

	before_each(function()
		tmp = vim.fn.tempname()
		vim.fn.mkdir(tmp, "p")
		drafts._dir = tmp
		config.setup({})
		config.state.active = true
		config.state.review_mode = "github"
		config.state.pr_number = 42
		config.state.pr_url = "https://github.com/o/r/pull/42"
		config.state.github_user = "me"
		config.state.comments = {
			{ id = 1, path = "c.lua", line = 9, body = "root", user = { login = "me" }, created_at = "2026-01-01" },
		}
		config.state.comment_map = data.build_comment_map(config.state.comments)
		drafts.set(LINE_A, "draft a")
		drafts.set(LINE_B, "draft b")
		drafts.set(REPLY, "reply draft")
		notified, fetches, pending_select, redraws = {}, 0, nil, 0
		helpers.mock(require("fude.diff"), "get_repo_root", function()
			return "/repo"
		end)
		helpers.mock(require("fude.comments.sync"), "fetch_pr_level_comments", function(_, cb)
			fetches = fetches + 1
			cb({})
		end)
		helpers.mock(require("fude.ui"), "refresh_visible_extmarks", function()
			redraws = redraws + 1
		end)
		helpers.mock(vim, "notify", function(msg)
			table.insert(notified, msg)
		end)
		-- Hold the confirmation so tests can act before answering it
		helpers.mock(vim.ui, "select", function(_, opts, cb)
			pending_select = { prompt = opts.prompt, answer = cb }
		end)
	end)

	after_each(function()
		browser_mod.close()
		helpers.cleanup()
		drafts._dir = nil
		vim.fn.delete(tmp, "rf")
	end)

	local function row_of(browser, key)
		for i, e in ipairs(browser.entries) do
			if e.draft_key == key then
				return i
			end
		end
	end

	local function select_row(browser, idx)
		vim.api.nvim_set_current_win(browser.left_win)
		vim.api.nvim_win_set_cursor(browser.left_win, { idx, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = browser.left_buf })
	end

	it("deletes only the selected draft from the thread pane and from the list pane", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		select_row(browser, row_of(browser, LINE_A))
		press(browser.upper_buf, "d")
		assert.are.equal("Delete this draft?", pending_select.prompt)
		pending_select.answer("Yes")
		assert.is_nil(drafts.get(LINE_A))
		assert.are.equal("draft b", drafts.get(LINE_B))
		assert.are.equal("reply draft", drafts.get(REPLY))
		assert.is_nil(row_of(browser, LINE_A))
		assert.are.same({ "fude.nvim: Draft deleted" }, notified)
		-- The diff's `draft` indicator is redrawn
		assert.are.equal(1, redraws)

		select_row(browser, row_of(browser, LINE_B))
		press(browser.left_buf, "d")
		pending_select.answer("Yes")
		assert.is_nil(drafts.get(LINE_B))
		assert.are.equal("reply draft", drafts.get(REPLY))
		assert.is_nil(row_of(browser, LINE_B))
		-- The thread with a reply draft is untouched and still marked
		assert.are.equal(1, #browser.entries)
		assert.is_true(browser.entries[1].has_draft)
	end)

	it("keeps the draft when the confirmation is declined", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		select_row(browser, row_of(browser, LINE_A))
		press(browser.left_buf, "d")
		pending_select.answer("No")
		assert.are.equal("draft a", drafts.get(LINE_A))
		assert.is_truthy(row_of(browser, LINE_A))
	end)

	it("keeps a draft re-saved while the confirmation was shown, even with the same body", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		select_row(browser, row_of(browser, LINE_A))
		press(browser.left_buf, "d")
		drafts.set(LINE_A, "draft a")
		pending_select.answer("Yes")
		assert.are.equal("draft a", drafts.get(LINE_A))
		assert.are.same({ "fude.nvim: Draft changed after d was pressed; not deleted" }, notified)
	end)

	it("deletes the row d was pressed on even if the cursor moved before answering", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		select_row(browser, row_of(browser, LINE_A))
		press(browser.left_buf, "d")
		select_row(browser, row_of(browser, LINE_B))
		pending_select.answer("Yes")
		assert.is_nil(drafts.get(LINE_A))
		assert.are.equal("draft b", drafts.get(LINE_B))
	end)

	it("deletes after the browser closed without refreshing the closed browser", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		select_row(browser, row_of(browser, LINE_A))
		press(browser.left_buf, "d")
		browser_mod.close()
		local before = fetches
		pending_select.answer("Yes")
		assert.is_nil(drafts.get(LINE_A))
		assert.are.equal(before, fetches)
	end)

	it("rebuilds a browser reopened while the confirmation was shown", function()
		browser_mod.open()
		local first = config.state.comment_browser
		select_row(first, row_of(first, LINE_A))
		press(first.left_buf, "d")
		browser_mod.close()
		browser_mod.open()
		local second = config.state.comment_browser
		assert.is_truthy(row_of(second, LINE_A))
		pending_select.answer("Yes")
		assert.is_nil(row_of(second, LINE_A))
		local listed = table.concat(vim.api.nvim_buf_get_lines(second.left_buf, 0, -1, false), "\n")
		assert.is_nil(listed:find("a.lua", 1, true))
	end)

	it("says the draft is gone when it was submitted or deleted by another confirmation meanwhile", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		select_row(browser, row_of(browser, LINE_A))
		press(browser.left_buf, "d")
		local first = pending_select
		press(browser.left_buf, "d")
		local second = pending_select
		first.answer("Yes")
		second.answer("Yes")
		assert.is_nil(drafts.get(LINE_A))
		assert.are.same({ "fude.nvim: Draft deleted", "fude.nvim: Draft no longer exists" }, notified)
		-- Submitted (removed) while the confirmation was shown
		notified = {}
		select_row(browser, row_of(browser, LINE_B))
		press(browser.left_buf, "d")
		drafts.remove_if_unchanged(LINE_B, drafts.revision(LINE_B))
		pending_select.answer("Yes")
		assert.are.same({ "fude.nvim: Draft no longer exists" }, notified)
		assert.is_nil(row_of(browser, LINE_B))
	end)

	it("clears an unedited PR-level draft from the input pane so closing cannot save it again", function()
		local ISSUE = drafts.make_draft_key("o/r", 42, "issue")
		drafts.set(ISSUE, "pr level draft")
		-- Keep the refresh in flight, as a slow gh response would
		helpers.mock(require("fude.comments.sync"), "fetch_pr_level_comments", function(_, cb)
			fetches = fetches + 1
			if fetches == 1 then
				cb({})
			end
		end)
		browser_mod.open()
		local browser = config.state.comment_browser
		select_row(browser, row_of(browser, ISSUE))
		assert.are.same({ "pr level draft" }, vim.api.nvim_buf_get_lines(browser.lower_buf, 0, -1, false))
		press(browser.left_buf, "d")
		pending_select.answer("Yes")
		assert.is_nil(drafts.get(ISSUE))
		assert.are.same({ "" }, vim.api.nvim_buf_get_lines(browser.lower_buf, 0, -1, false))
		assert.is_nil(browser.restored_draft)
	end)

	it("still deletes after :FudeReviewStop without touching the old browser", function()
		browser_mod.open()
		local browser = config.state.comment_browser
		select_row(browser, row_of(browser, LINE_A))
		press(browser.left_buf, "d")
		config.reset_state()
		local before = fetches
		pending_select.answer("Yes")
		assert.is_nil(drafts.get(LINE_A))
		assert.are.equal(before, fetches)
		-- Let after_each close the windows left open
		config.state.comment_browser = browser
	end)

	it("d in the list pane on a thread row deletes your comment like the thread pane", function()
		local deleted
		helpers.mock(require("fude.comments.sync"), "delete_comment", function(id)
			deleted = id
		end)
		browser_mod.open()
		local browser = config.state.comment_browser
		local idx
		for i, e in ipairs(browser.entries) do
			if e.type == "review" then
				idx = i
			end
		end
		select_row(browser, idx)
		press(browser.left_buf, "d")
		assert.are.equal("Delete this comment?", pending_select.prompt)
		pending_select.answer("Yes")
		assert.are.equal(1, deleted)
		assert.are.equal("reply draft", drafts.get(REPLY))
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
