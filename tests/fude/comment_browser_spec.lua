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

describe("comment browser draft delete", function()
	local drafts = require("fude.drafts")
	local tmp, selects, notified, choice

	local function select_row(browser, idx)
		vim.api.nvim_set_current_win(browser.left_win)
		vim.api.nvim_win_set_cursor(browser.left_win, { idx, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = browser.left_buf })
	end

	--- Open the browser and select the first row matching `pred`.
	local function open_and_select(pred)
		browser_mod.open()
		local browser = config.state.comment_browser
		for i, e in ipairs(browser.entries) do
			if pred(e) then
				select_row(browser, i)
				return browser, e
			end
		end
		error("No matching row")
	end

	local function is_draft_row(e)
		return e.type == "draft"
	end

	local function draft_rows(browser)
		local rows = {}
		for _, e in ipairs(browser.entries) do
			if e.type == "draft" then
				table.insert(rows, e)
			end
		end
		return rows
	end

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
			{
				id = 1,
				path = "a.lua",
				line = 10,
				body = "root",
				user = { login = "other" },
				created_at = "2026-01-01T00:00:00Z",
			},
			{
				id = 2,
				in_reply_to_id = 1,
				path = "a.lua",
				line = 10,
				body = "my reply",
				user = { login = "me" },
				created_at = "2026-01-02T00:00:00Z",
			},
		}
		config.state.comment_map = data.build_comment_map(config.state.comments)
		helpers.mock(require("fude.diff"), "get_repo_root", function()
			return "/repo"
		end)
		helpers.mock(require("fude.comments.sync"), "fetch_pr_level_comments", function(_, cb)
			cb({})
		end)
		selects, notified, choice = {}, {}, "Yes"
		helpers.mock(vim.ui, "select", function(items, opts, cb)
			table.insert(selects, { items = items, prompt = opts.prompt })
			cb(choice)
		end)
		helpers.mock(vim, "notify", function(msg)
			table.insert(notified, msg)
		end)
	end)

	after_each(function()
		browser_mod.close()
		helpers.cleanup()
		drafts._dir = nil
		vim.fn.delete(tmp, "rf")
	end)

	it("removes a line draft from the list pane", function()
		local key = drafts.current_key("line", "b.lua", 1, 1)
		drafts.set(key, "line draft body")
		local browser = open_and_select(is_draft_row)
		press(browser.left_buf, "d")
		assert.is_nil(drafts.get(key))
	end)

	it("removes a line draft from the thread pane", function()
		local key = drafts.current_key("line", "b.lua", 1, 1)
		drafts.set(key, "line draft body")
		local browser = open_and_select(is_draft_row)
		vim.api.nvim_set_current_win(browser.upper_win)
		press(browser.upper_buf, "d")
		assert.is_nil(drafts.get(key))
	end)

	it("drops the draft row from the list after d in the list pane", function()
		drafts.set(drafts.current_key("line", "b.lua", 1, 1), "line draft body")
		local browser = open_and_select(is_draft_row)
		assert.are.equal(1, #draft_rows(browser))
		press(browser.left_buf, "d")
		browser = config.state.comment_browser
		assert.is_not_nil(browser)
		assert.are.same({}, draft_rows(browser))
		assert.are.equal(1, #browser.entries)
		assert.are.equal("review", browser.entries[1].type)
	end)

	it("drops the draft row from the list after d in the thread pane", function()
		drafts.set(drafts.current_key("line", "b.lua", 1, 1), "line draft body")
		local browser = open_and_select(is_draft_row)
		assert.are.equal(1, #draft_rows(browser))
		vim.api.nvim_set_current_win(browser.upper_win)
		press(browser.upper_buf, "d")
		browser = config.state.comment_browser
		assert.is_not_nil(browser)
		assert.are.same({}, draft_rows(browser))
		assert.are.equal(1, #browser.entries)
		assert.are.equal("review", browser.entries[1].type)
	end)

	it("asks Delete this draft? with Yes and No", function()
		drafts.set(drafts.current_key("line", "b.lua", 1, 1), "line draft body")
		local browser = open_and_select(is_draft_row)
		press(browser.left_buf, "d")
		assert.are.same({ { items = { "Yes", "No" }, prompt = "Delete this draft?" } }, selects)
	end)

	it("keeps the draft when No is chosen", function()
		local key = drafts.current_key("line", "b.lua", 1, 1)
		drafts.set(key, "line draft body")
		choice = "No"
		local browser = open_and_select(is_draft_row)
		press(browser.left_buf, "d")
		assert.are.equal(1, #selects)
		assert.are.equal("line draft body", drafts.get(key))
		assert.are.equal(1, #draft_rows(config.state.comment_browser))
	end)

	it("notifies Draft deleted", function()
		drafts.set(drafts.current_key("line", "b.lua", 1, 1), "line draft body")
		local browser = open_and_select(is_draft_row)
		press(browser.left_buf, "d")
		assert.is_truthy(vim.tbl_contains(notified, "fude.nvim: Draft deleted"))
	end)

	it("clears the input pane after deleting a PR-level draft", function()
		local key = drafts.current_key("issue")
		drafts.set(key, "pr level draft")
		local browser = open_and_select(function(e)
			return e.type == "draft" and e.kind == "issue"
		end)
		local function input_text()
			return table.concat(vim.api.nvim_buf_get_lines(browser.lower_buf, 0, -1, false), "\n")
		end
		assert.are.equal("pr level draft", input_text())
		press(browser.left_buf, "d")
		assert.is_nil(drafts.get(key))
		assert.are.equal("", input_text())
	end)

	it("removes the draft indicator from the file buffer", function()
		local buf = helpers.create_buf({ "l1", "l2", "l3", "l4", "l5" }, "/repo/a.lua")
		vim.bo[buf].buftype = ""
		vim.api.nvim_win_set_buf(0, buf)
		helpers.mock_diff({ ["/repo/a.lua"] = "a.lua" })
		local key = drafts.current_key("line", "a.lua", 3, 3)
		drafts.set(key, "line draft body")
		local ui = require("fude.ui")
		ui.refresh_extmarks()
		local function draft_marks()
			local marks = {}
			for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, config.state.ns_id, 0, -1, { details = true })) do
				for _, chunk in ipairs(m[4].virt_text or {}) do
					if chunk[1]:find(config.opts.signs.draft, 1, true) then
						table.insert(marks, m)
					end
				end
			end
			return marks
		end
		assert.are.equal(1, #draft_marks())
		local browser = open_and_select(is_draft_row)
		press(browser.left_buf, "d")
		assert.is_nil(drafts.get(key))
		assert.are.same({}, draft_marks())
	end)

	it("keeps unsent text in the input pane when deleting a PR-level draft", function()
		local key = drafts.current_key("issue")
		drafts.set(key, "pr level draft")
		local browser = open_and_select(function(e)
			return e.type == "review"
		end)
		vim.api.nvim_buf_set_lines(browser.lower_buf, 0, -1, false, { "unsent reply" })
		for i, e in ipairs(browser.entries) do
			if e.type == "draft" and e.kind == "issue" then
				select_row(browser, i)
			end
		end
		local function input_text()
			return table.concat(vim.api.nvim_buf_get_lines(browser.lower_buf, 0, -1, false), "\n")
		end
		-- moving to the draft row keeps what the user typed
		assert.are.equal("unsent reply", input_text())
		press(browser.left_buf, "d")
		assert.is_nil(drafts.get(key))
		assert.are.equal("unsent reply", input_text())
	end)

	it("updates the draft indicator when the browser is closed before Yes is chosen", function()
		local buf = helpers.create_buf({ "l1", "l2", "l3", "l4", "l5" }, "/repo/a.lua")
		vim.bo[buf].buftype = ""
		vim.api.nvim_win_set_buf(0, buf)
		helpers.mock_diff({ ["/repo/a.lua"] = "a.lua" })
		local key = drafts.current_key("line", "a.lua", 3, 3)
		drafts.set(key, "line draft body")
		require("fude.ui").refresh_extmarks()
		local function draft_mark_count()
			local n = 0
			for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, config.state.ns_id, 0, -1, { details = true })) do
				for _, chunk in ipairs(m[4].virt_text or {}) do
					if chunk[1]:find(config.opts.signs.draft, 1, true) then
						n = n + 1
					end
				end
			end
			return n
		end
		assert.are.equal(1, draft_mark_count())
		-- an asynchronous picker: the answer comes after the browser closed
		local answer
		helpers.mock(vim.ui, "select", function(_, _, cb)
			answer = cb
		end)
		local browser = open_and_select(is_draft_row)
		press(browser.left_buf, "d")
		browser_mod.close()
		assert.is_nil(config.state.comment_browser)
		answer("Yes")
		assert.is_nil(drafts.get(key))
		assert.are.equal(0, draft_mark_count())
	end)

	it("d in the list pane deletes own comment on a review thread", function()
		local deleted
		helpers.mock(require("fude.comments.sync"), "delete_comment", function(id)
			deleted = id
		end)
		local browser = open_and_select(function(e)
			return e.type == "review"
		end)
		press(browser.left_buf, "d")
		assert.are.same({ { items = { "Yes", "No" }, prompt = "Delete this comment?" } }, selects)
		assert.are.equal(2, deleted)
	end)

	it("d on a thread with a draft marker still deletes the comment", function()
		drafts.set(drafts.current_key("reply", 1), "reply draft body")
		local deleted
		helpers.mock(require("fude.comments.sync"), "delete_comment", function(id)
			deleted = id
		end)
		local browser, entry = open_and_select(function(e)
			return e.type == "review"
		end)
		assert.is_true(entry.has_draft)
		vim.api.nvim_set_current_win(browser.upper_win)
		press(browser.upper_buf, "d")
		assert.are.equal(2, deleted)
	end)

	it("d on a thread with a draft marker keeps the reply draft", function()
		local key = drafts.current_key("reply", 1)
		drafts.set(key, "reply draft body")
		helpers.mock(require("fude.comments.sync"), "delete_comment", function() end)
		local browser, entry = open_and_select(function(e)
			return e.type == "review"
		end)
		assert.is_true(entry.has_draft)
		vim.api.nvim_set_current_win(browser.upper_win)
		press(browser.upper_buf, "d")
		assert.are.equal("reply draft body", drafts.get(key))
	end)
end)
