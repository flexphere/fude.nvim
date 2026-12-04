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

-- Acceptance tests of docs/dev/2026-12-05-comment-browser-cursor/prd.md.
-- PR-level comment fetches are captured so a test decides when (and in which
-- order) each open / refresh result lands.
describe("comment browser cursor", function()
	local sync = require("fude.comments.sync")
	local requests, issues

	--- Review threads whose root ids are `ids`, listed in that order (the
	--- browser sorts newest first, so the first id gets the newest timestamp).
	local function set_threads(st, ids)
		local comments = {}
		for i, id in ipairs(ids) do
			table.insert(comments, {
				id = id,
				path = "a.lua",
				line = id * 10,
				body = "thread-" .. id,
				user = { login = "me" },
				created_at = string.format("2026-01-%02dT00:00:00Z", 20 - i),
			})
		end
		st.comments = comments
		st.comment_map = data.build_comment_map(comments)
	end

	local function start_session(ids)
		config.state.active = true
		config.state.review_mode = "github"
		config.state.pr_number = 42
		config.state.github_user = "me"
		set_threads(config.state, ids)
	end

	before_each(function()
		config.setup({ drafts = { enabled = false } })
		requests, issues = {}, {}
		helpers.mock(require("fude.diff"), "get_repo_root", function()
			return "/repo"
		end)
		helpers.mock(sync, "fetch_pr_level_comments", function(_, cb)
			table.insert(requests, cb)
		end)
		helpers.mock(vim, "notify", function() end)
	end)

	after_each(function()
		browser_mod.close()
		helpers.cleanup()
	end)

	--- Let a captured fetch land with the given PR-level comments.
	local function deliver(cb, issue_comments)
		cb(issue_comments or issues)
	end

	local function open_browser()
		local n = #requests
		browser_mod.open()
		assert.are.equal(n + 1, #requests)
		deliver(requests[n + 1])
		return config.state.comment_browser
	end

	local function refresh(browser)
		local n = #requests
		press(browser.left_buf, "R")
		assert.are.equal(n + 1, #requests)
		return requests[n + 1]
	end

	local function wait_request(n)
		assert.is_true(helpers.wait_for(function()
			return #requests >= n
		end))
		return requests[n]
	end

	local function select_row(browser, row)
		vim.api.nvim_set_current_win(browser.left_win)
		vim.api.nvim_win_set_cursor(browser.left_win, { row, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = browser.left_buf })
	end

	--- Row ids of the list: the root id of a thread, "issue" for the PR-level
	--- row, "draft" for a draft row.
	local function list_ids(browser)
		local ids = {}
		for _, e in ipairs(browser.entries) do
			table.insert(ids, (e.type == "issue" or e.type == "draft") and e.type or e.comments[1].id)
		end
		return ids
	end

	local function upper_text(browser)
		return table.concat(vim.api.nvim_buf_get_lines(browser.upper_buf, 0, -1, false), "\n")
	end

	--- The thread `id` is selected: the list cursor is on its row `row` and the
	--- thread pane shows its comments and no other thread's.
	local function assert_selected(browser, id, row)
		assert.are.equal(row, vim.api.nvim_win_get_cursor(browser.left_win)[1])
		local entry = browser.entries[row]
		assert.are.equal("review", entry.type)
		assert.are.equal(id, entry.comments[1].id)
		local text = upper_text(browser)
		assert.is_truthy(text:find("thread-" .. id, 1, true))
		for _, other in ipairs(list_ids(browser)) do
			if type(other) == "number" and other ~= id then
				assert.is_nil(text:find("thread-" .. other, 1, true))
			end
		end
	end

	--- SavedIsShown: while the browser of the current session is open, the saved
	--- position is the key of its selected row.
	local function assert_saved_is_shown(browser, id)
		assert.are.equal(browser, config.state.comment_browser)
		local pos = browser_mod._saved_position(config.state)
		assert.is_not_nil(pos)
		assert.are.equal("review:" .. id, pos.key)
		assert.are.equal(vim.api.nvim_win_get_cursor(browser.left_win)[1], pos.index)
	end

	--- What a dropped result must leave untouched (ShowsLatest / DroppedChangesNothing).
	local function snapshot(browser)
		return {
			current = config.state.comment_browser == browser,
			open = vim.api.nvim_win_is_valid(browser.left_win),
			ids = list_ids(browser),
			row = vim.api.nvim_win_get_cursor(browser.left_win)[1],
			upper = upper_text(browser),
			position = vim.deepcopy(browser_mod._saved_position(config.state)),
		}
	end

	it("keeps the selected thread when R reorders the list", function()
		start_session({ 1, 2, 3 })
		local browser = open_browser()
		select_row(browser, 2)
		assert_selected(browser, 2, 2)
		local req = refresh(browser)
		set_threads(config.state, { 1, 3, 2 })
		deliver(req)
		assert.are.same({ 1, 3, 2 }, list_ids(browser))
		assert_selected(browser, 2, 3)
	end)

	it("keeps the replied thread selected after it moves to the top", function()
		start_session({ 1, 2 })
		local browser = open_browser()
		select_row(browser, 2)
		assert_selected(browser, 2, 2)
		helpers.mock(sync, "reply_to_comment", function(id, _, cb)
			assert.are.equal(2, id)
			table.insert(config.state.comments, {
				id = 10,
				in_reply_to_id = 2,
				path = "a.lua",
				line = 20,
				body = "reply-body",
				user = { login = "me" },
				created_at = "2026-03-01T00:00:00Z",
			})
			config.state.comment_map = data.build_comment_map(config.state.comments)
			cb(nil)
		end)
		local n = #requests
		vim.api.nvim_buf_set_lines(browser.lower_buf, 0, -1, false, { "reply-body" })
		press(browser.lower_buf, "<CR>")
		deliver(wait_request(n + 1))
		assert.are.same({ 2, 1 }, list_ids(browser))
		assert_selected(browser, 2, 1)
		assert.is_truthy(upper_text(browser):find("reply-body", 1, true))
	end)

	it("reopens on the thread selected when it was closed", function()
		start_session({ 1, 2 })
		local browser = open_browser()
		select_row(browser, 2)
		press(browser.left_buf, "q")
		assert.is_nil(config.state.comment_browser)
		browser = open_browser()
		assert_selected(browser, 2, 2)
	end)

	it("starts on the first row after the review session is reset", function()
		start_session({ 1, 2 })
		local browser = open_browser()
		select_row(browser, 2)
		press(browser.left_buf, "q")
		assert.is_nil(config.state.comment_browser)
		-- the closed browser left its selection saved in the session
		assert.are.equal("review:2", browser_mod._saved_position(config.state).key)
		config.reset_state()
		start_session({ 1, 2 })
		browser = open_browser()
		assert_selected(browser, 1, 1)
	end)

	it("falls back to the nearest row when the selected thread is gone after R", function()
		-- (i) row 2 of 3 is gone, another thread came: row 2 of the new 3
		start_session({ 1, 2, 3 })
		local browser = open_browser()
		select_row(browser, 2)
		local req = refresh(browser)
		set_threads(config.state, { 1, 3, 4 })
		deliver(req)
		assert.are.same({ 1, 3, 4 }, list_ids(browser))
		assert_selected(browser, 3, 2)
		-- (ii) row 3 of 3 is gone: row 2 of the new 2
		set_threads(config.state, { 1, 2, 3 })
		deliver(refresh(browser))
		select_row(browser, 3)
		assert_selected(browser, 3, 3)
		req = refresh(browser)
		set_threads(config.state, { 1, 2 })
		deliver(req)
		assert.are.same({ 1, 2 }, list_ids(browser))
		assert_selected(browser, 2, 2)
	end)

	it("reopens on the nearest row when the saved thread is gone", function()
		-- (i) row 2 of 3 is gone, another thread came: row 2 of the new 3
		start_session({ 1, 2, 3 })
		local browser = open_browser()
		select_row(browser, 2)
		press(browser.left_buf, "q")
		set_threads(config.state, { 1, 3, 4 })
		browser = open_browser()
		assert.are.same({ 1, 3, 4 }, list_ids(browser))
		assert_selected(browser, 3, 2)
		-- (ii) row 3 of 3 is gone: row 2 of the new 2
		press(browser.left_buf, "q")
		set_threads(config.state, { 1, 2, 3 })
		browser = open_browser()
		select_row(browser, 3)
		press(browser.left_buf, "q")
		set_threads(config.state, { 1, 2 })
		browser = open_browser()
		assert.are.same({ 1, 2 }, list_ids(browser))
		assert_selected(browser, 2, 2)
	end)

	it("keeps the edited thread selected after the list is rebuilt", function()
		start_session({ 1, 2 })
		local browser = open_browser()
		select_row(browser, 2)
		assert_selected(browser, 2, 2)
		helpers.mock(sync, "edit_comment", function(id, _, cb)
			assert.are.equal(2, id)
			-- another thread arrives meanwhile, so the edited one moves down
			set_threads(config.state, { 3, 1, 2 })
			cb(nil)
		end)
		local n = #requests
		press(browser.upper_buf, "e")
		assert.are.equal("edit", browser.mode)
		vim.api.nvim_buf_set_lines(browser.lower_buf, 0, -1, false, { "edited" })
		press(browser.lower_buf, "<CR>")
		deliver(wait_request(n + 1))
		assert.are.same({ 3, 1, 2 }, list_ids(browser))
		assert_selected(browser, 2, 3)
	end)

	--- A review comment on a.lua for the AC18 / AC19 lists.
	local function comment(id, line, ts, extra)
		return vim.tbl_extend("force", {
			id = id,
			path = "a.lua",
			line = line,
			body = "thread-" .. id,
			user = { login = "me" },
			created_at = ts,
		}, extra or {})
	end

	local function set_comments(st, comments)
		st.comments = comments
		st.comment_map = data.build_comment_map(comments)
	end

	it("keeps a pending thread selected after the pending review is recreated", function()
		start_session({})
		config.state.pending_review_id = 7
		-- A (submitted) is newer than the pending P, so the list is [A, P]
		set_comments(config.state, {
			comment(1, 10, "2026-01-05T00:00:00Z"),
			comment(2, 20, "2026-01-04T00:00:00Z", { pull_request_review_id = 7 }),
		})
		config.state.pending_comments = {
			["a.lua:20:20"] = { id = 2, path = "a.lua", start_line = 20, line = 20, body = "thread-2" },
		}
		local browser = open_browser()
		assert.are.same({ 1, 2 }, list_ids(browser))
		select_row(browser, 2)
		assert_selected(browser, 2, 2)
		helpers.mock(sync, "sync_pending_review", function(cb)
			-- GitHub recreates the pending review: P comes back as P' with a new
			-- id and timestamp, so the list becomes [P', A]
			config.state.pending_review_id = 8
			set_comments(config.state, {
				comment(1, 10, "2026-01-05T00:00:00Z"),
				comment(5, 20, "2026-02-01T00:00:00Z", { pull_request_review_id = 8 }),
			})
			config.state.pending_comments = {
				["a.lua:20:20"] = { id = 5, path = "a.lua", start_line = 20, line = 20, body = "thread-5" },
			}
			cb(nil)
		end)
		local n = #requests
		press(browser.upper_buf, "e")
		assert.are.equal("edit", browser.mode)
		vim.api.nvim_buf_set_lines(browser.lower_buf, 0, -1, false, { "edited" })
		press(browser.lower_buf, "<CR>")
		deliver(wait_request(n + 1))
		assert.are.same({ 5, 1 }, list_ids(browser))
		assert_selected(browser, 5, 1)
	end)

	it("does not jump to an existing thread at the same place when the selected thread is gone", function()
		start_session({})
		-- B and X are separate threads on the same line; the list is [A, B, X]
		set_comments(config.state, {
			comment(1, 10, "2026-01-05T00:00:00Z"),
			comment(2, 20, "2026-01-04T00:00:00Z"),
			comment(3, 20, "2026-01-03T00:00:00Z"),
		})
		local browser = open_browser()
		assert.are.same({ 1, 2, 3 }, list_ids(browser))
		select_row(browser, 2)
		assert_selected(browser, 2, 2)
		local req = refresh(browser)
		-- B is gone and X got a newer reply: [X, A]
		set_comments(config.state, {
			comment(1, 10, "2026-01-05T00:00:00Z"),
			comment(3, 20, "2026-01-03T00:00:00Z"),
			comment(4, 20, "2026-02-01T00:00:00Z", { in_reply_to_id = 3, body = "x-reply" }),
		})
		deliver(req)
		assert.are.same({ 3, 1 }, list_ids(browser))
		assert_selected(browser, 1, 2)
	end)

	it("does not pick a new draft row at the same place when the selected thread is gone", function()
		start_session({})
		set_comments(config.state, {
			comment(1, 10, "2026-01-05T00:00:00Z"),
			comment(2, 20, "2026-01-04T00:00:00Z"),
		})
		local draft_rows = {}
		helpers.mock(require("fude.drafts"), "list_drafts", function()
			return draft_rows
		end)
		local browser = open_browser()
		assert.are.same({ 1, 2 }, list_ids(browser))
		select_row(browser, 2)
		assert_selected(browser, 2, 2)
		local req = refresh(browser)
		-- B is gone and a new line draft D sits on its line: [D, A]
		set_comments(config.state, { comment(1, 10, "2026-01-05T00:00:00Z") })
		draft_rows = {
			{
				key = "o/r:#42:line:a.lua:20:20",
				kind = "line",
				body = "draft-body",
				saved_at = "2026-02-01T00:00:00Z",
				path = "a.lua",
				start_line = 20,
				end_line = 20,
			},
		}
		deliver(req)
		assert.are.same({ "draft", 1 }, list_ids(browser))
		assert_selected(browser, 1, 2)
	end)

	it("reopens on a pending thread recreated while the browser was closed", function()
		start_session({})
		config.state.pending_review_id = 7
		-- A (submitted) is newer than the pending P: [A, P]
		set_comments(config.state, {
			comment(1, 10, "2026-01-05T00:00:00Z"),
			comment(2, 20, "2026-01-04T00:00:00Z", { pull_request_review_id = 7 }),
		})
		local browser = open_browser()
		assert.are.same({ 1, 2 }, list_ids(browser))
		select_row(browser, 2)
		assert_selected(browser, 2, 2)
		press(browser.left_buf, "q")
		assert.is_nil(config.state.comment_browser)
		-- While closed, a new comment is added to the pending review, which
		-- recreates it: P comes back as P' (new id) and N is a new thread
		-- elsewhere. The saved row 2 now holds A, not P'.
		config.state.pending_review_id = 8
		set_comments(config.state, {
			comment(1, 10, "2026-01-05T00:00:00Z"),
			comment(6, 20, "2026-01-03T00:00:00Z", { pull_request_review_id = 8 }),
			comment(7, 30, "2026-02-01T00:00:00Z", { pull_request_review_id = 8 }),
		})
		browser = open_browser()
		assert.are.same({ 7, 1, 6 }, list_ids(browser))
		assert_selected(browser, 6, 3)
	end)

	it("keeps the PR-level row selected after posting a PR comment", function()
		start_session({ 1, 2 })
		issues = { { id = 90, body = "pr-level", user = { login = "me" }, created_at = "2025-12-01T00:00:00Z" } }
		local browser = open_browser()
		assert.are.same({ 1, 2, "issue" }, list_ids(browser))
		select_row(browser, 3)
		assert.are.equal("new_pr_comment", browser.mode)
		helpers.mock(require("fude.gh"), "create_issue_comment", function(_, body, cb)
			issues = vim.list_extend(vim.deepcopy(issues), {
				{ id = 91, body = body, user = { login = "me" }, created_at = "2026-02-01T00:00:00Z" },
			})
			cb(nil, {})
		end)
		local n = #requests
		vim.api.nvim_buf_set_lines(browser.lower_buf, 0, -1, false, { "new-pr-comment" })
		press(browser.lower_buf, "<CR>")
		deliver(wait_request(n + 1))
		assert.are.same({ "issue", 1, 2 }, list_ids(browser))
		assert.are.equal(1, vim.api.nvim_win_get_cursor(browser.left_win)[1])
		assert.are.equal("issue", browser.entries[1].type)
		assert.is_truthy(upper_text(browser):find("new-pr-comment", 1, true))
		assert.is_nil(upper_text(browser):find("thread-", 1, true))
	end)

	-- ShowsLatest (BrowserCursor_g4_unguarded.cfg)
	it("discards an older refresh result that lands after a newer one", function()
		start_session({ 1 })
		local browser = open_browser()
		assert_selected(browser, 1, 1)
		assert_saved_is_shown(browser, 1)
		local req1 = refresh(browser)
		local req2 = refresh(browser)
		set_threads(config.state, { 2 })
		deliver(req2)
		assert.are.same({ 2 }, list_ids(browser))
		assert_selected(browser, 2, 1)
		assert_saved_is_shown(browser, 2)
		local before = snapshot(browser)
		set_threads(config.state, { 1, 2 })
		deliver(req1)
		assert.are.same(before, snapshot(browser))
		assert.are.same({ 2 }, list_ids(browser))
		assert_selected(browser, 2, 1)
		assert_saved_is_shown(browser, 2)
	end)

	-- ShowsLatest (BrowserCursor_g4_unguarded.cfg)
	it("discards an older refresh result that lands before a newer one", function()
		start_session({ 1 })
		local browser = open_browser()
		local req1 = refresh(browser)
		local req2 = refresh(browser)
		local before = snapshot(browser)
		set_threads(config.state, { 2, 1 })
		deliver(req1)
		assert.are.same(before, snapshot(browser))
		assert.are.same({ 1 }, list_ids(browser))
		assert_selected(browser, 1, 1)
		assert_saved_is_shown(browser, 1)
		deliver(req2)
		assert.are.same({ 2, 1 }, list_ids(browser))
		assert_selected(browser, 1, 2)
		assert_saved_is_shown(browser, 1)
		browser_mod.close()

		-- The trace of the model: B1 opens, opening again replaces it with B2;
		-- R twice in B2, and the first result lands first with an empty list.
		config.reset_state()
		start_session({ 1 })
		open_browser()
		local b2 = open_browser()
		assert.are.same({ 1 }, list_ids(b2))
		req1 = refresh(b2)
		req2 = refresh(b2)
		before = snapshot(b2)
		set_threads(config.state, {})
		deliver(req1, {})
		assert.are.same(before, snapshot(b2))
		assert.are.equal(b2, config.state.comment_browser)
		assert_saved_is_shown(b2, 1)
		set_threads(config.state, { 1 })
		deliver(req2)
		assert.are.equal(b2, config.state.comment_browser)
		assert_selected(b2, 1, 1)
		assert_saved_is_shown(b2, 1)
	end)

	-- KeepSelection (BrowserCursor_g2_unguarded.cfg)
	it("follows the selection at callback time when the cursor moves during a refresh", function()
		start_session({ 1, 2 })
		local browser = open_browser()
		assert_selected(browser, 1, 1)
		assert_saved_is_shown(browser, 1)
		local req = refresh(browser)
		select_row(browser, 2)
		assert_selected(browser, 2, 2)
		assert_saved_is_shown(browser, 2)
		set_threads(config.state, { 2, 1 })
		deliver(req)
		assert.are.same({ 2, 1 }, list_ids(browser))
		assert_selected(browser, 2, 1)
		assert_saved_is_shown(browser, 2)
	end)

	-- NoForeignChange (BrowserCursor_g1b_unguarded.cfg)
	it("ignores an empty refresh result of a browser that is no longer current", function()
		-- B1 stays open across config.reset_state(), then B2 opens
		start_session({ 2 })
		local b1 = open_browser()
		local old_state = config.state
		local req = refresh(b1)
		config.reset_state()
		start_session({ 1 })
		local b2 = open_browser()
		assert.are_not.equal(b1, b2)
		assert_saved_is_shown(b2, 1)
		set_threads(old_state, {})
		deliver(req, {})
		assert.are.equal(b2, config.state.comment_browser)
		assert.is_true(vim.api.nvim_win_is_valid(b2.left_win))
		assert_selected(b2, 1, 1)
		assert_saved_is_shown(b2, 1)
		browser_mod.close()
		config.state = old_state
		browser_mod.close()

		-- The trace of the model: opening again closes B1 and opens B2, then a
		-- reply sent from B1 succeeds and refreshes the closed B1 with an empty list.
		config.reset_state()
		start_session({ 2 })
		b1 = open_browser()
		local reply_cb
		helpers.mock(sync, "reply_to_comment", function(_, _, cb)
			reply_cb = cb
		end)
		vim.api.nvim_buf_set_lines(b1.lower_buf, 0, -1, false, { "reply" })
		press(b1.lower_buf, "<CR>")
		assert.is_not_nil(reply_cb)
		b2 = open_browser()
		assert.is_false(vim.api.nvim_win_is_valid(b1.left_win))
		assert_saved_is_shown(b2, 2)
		local n = #requests
		reply_cb(nil)
		req = wait_request(n + 1)
		set_threads(config.state, {})
		deliver(req, {})
		assert.are.equal(b2, config.state.comment_browser)
		assert.is_true(vim.api.nvim_win_is_valid(b2.left_win))
		assert_selected(b2, 2, 1)
		assert_saved_is_shown(b2, 2)
	end)

	-- SavedIsShown (BrowserCursor_g1b_unguarded_pos.cfg)
	it("keeps the saved position when a closed browser's refresh lands", function()
		start_session({ 2 })
		local b1 = open_browser()
		assert_saved_is_shown(b1, 2)
		local req = refresh(b1)
		press(b1.left_buf, "q")
		assert.is_nil(config.state.comment_browser)
		set_threads(config.state, { 1 })
		local b2 = open_browser()
		assert_selected(b2, 1, 1)
		assert_saved_is_shown(b2, 1)
		-- B1 would select k2 if it rebuilt from this list
		set_threads(config.state, { 2 })
		deliver(req)
		assert.are.equal("review:1", browser_mod._saved_position(config.state).key)
		assert_selected(b2, 1, 1)
		assert_saved_is_shown(b2, 1)
		browser_mod.close()

		-- The trace of the model: opening again replaces B1 with B2 (no close in between)
		config.reset_state()
		start_session({ 1 })
		b1 = open_browser()
		req = refresh(b1)
		b2 = open_browser()
		assert_saved_is_shown(b2, 1)
		set_threads(config.state, { 2 })
		deliver(req)
		assert.are.equal("review:1", browser_mod._saved_position(config.state).key)
		assert_selected(b2, 1, 1)
		assert_saved_is_shown(b2, 1)
	end)

	-- SavedWhenClosed (BrowserCursor_g1b_unguarded_writecurrent.cfg)
	it("does not save a position into a new session from an old refresh", function()
		start_session({ 1, 2 })
		local browser = open_browser()
		select_row(browser, 2)
		assert_saved_is_shown(browser, 2)
		local old_state = config.state
		local req = refresh(browser)
		config.reset_state()
		start_session({ 1, 2 })
		assert.is_nil(browser_mod._saved_position(config.state))
		set_threads(old_state, { 2, 1 })
		deliver(req)
		assert.is_nil(browser_mod._saved_position(config.state))
		config.state = old_state
	end)
end)

-- Row keys (Alloy RowKey.als: KeyUnique / KeyStable counterexamples)
describe("build_entry_key", function()
	local function fmt(s)
		return s
	end

	it("gives different keys to draft rows sharing a path and start line", function()
		local rows = data.merge_draft_entries({}, {
			{
				key = "o/r:#42:line:a.lua:10:10",
				kind = "line",
				body = "short",
				saved_at = "2026-01-02T00:00:00Z",
				path = "a.lua",
				start_line = 10,
				end_line = 10,
			},
			{
				key = "o/r:#42:line:a.lua:10:12",
				kind = "line",
				body = "range",
				saved_at = "2026-01-01T00:00:00Z",
				path = "a.lua",
				start_line = 10,
				end_line = 12,
			},
		}, "/repo", fmt)
		assert.are.equal(2, #rows)
		local k1, k2 = browser_mod.build_entry_key(rows[1]), browser_mod.build_entry_key(rows[2])
		assert.is_string(k1)
		assert.is_string(k2)
		assert.are_not.equal(k1, k2)
	end)

	it("gives a deleted-root thread the same key before and after its replies change", function()
		local function rows_of(comments)
			return data.build_comment_browser_entries(data.build_comment_map(comments), {}, "/repo", fmt, nil, nil, comments)
		end
		local before = rows_of({
			{ id = 2, in_reply_to_id = 1, path = "a.lua", line = 5, body = "c2", created_at = "2026-01-01T00:00:00Z" },
		})
		local after = rows_of({
			{ id = 3, in_reply_to_id = 1, path = "a.lua", line = 5, body = "c3", created_at = "2026-01-02T00:00:00Z" },
		})
		assert.are.equal(1, #before)
		assert.are.equal(1, #after)
		assert.are.equal(2, before[1].comments[1].id)
		assert.are.equal(3, after[1].comments[1].id)
		local key = browser_mod.build_entry_key(before[1])
		assert.is_string(key)
		assert.are.equal(key, browser_mod.build_entry_key(after[1]))
		assert.are.equal("review:1", key)
	end)

	it("gives different keys to an issue row and a draft row whose draft key is issue", function()
		local issue_row = data.build_comment_browser_entries(
			{},
			{ { id = 9, body = "pr-level", created_at = "2026-01-01T00:00:00Z" } },
			"/repo",
			fmt
		)[1]
		assert.are.equal("issue", issue_row.type)
		local draft_row = data.merge_draft_entries({}, {
			{ key = "issue", kind = "issue", body = "draft", saved_at = "2026-01-02T00:00:00Z" },
		}, "/repo", fmt)[1]
		assert.are.equal("draft", draft_row.type)
		local ki, kd = browser_mod.build_entry_key(issue_row), browser_mod.build_entry_key(draft_row)
		assert.is_string(ki)
		assert.is_string(kd)
		assert.are_not.equal(ki, kd)
	end)
end)

describe("find_entry_index", function()
	local entries = {
		{ type = "review", thread_key = 1 },
		{ type = "issue" },
		{ type = "draft", draft_key = "k" },
	}

	it("returns the row whose key matches", function()
		assert.are.equal(1, browser_mod.find_entry_index(entries, "review:1", 3))
		assert.are.equal(2, browser_mod.find_entry_index(entries, "issue", 1))
		assert.are.equal(3, browser_mod.find_entry_index(entries, "draft:k", 1))
	end)

	it("falls back to the given row when no row has the key", function()
		assert.are.equal(2, browser_mod.find_entry_index(entries, "review:9", 2))
		assert.are.equal(2, browser_mod.find_entry_index(entries, nil, 2))
	end)

	it("clamps an out-of-range fallback to the list", function()
		assert.are.equal(3, browser_mod.find_entry_index(entries, "review:9", 7))
		assert.are.equal(1, browser_mod.find_entry_index(entries, "review:9", 0))
		assert.are.equal(1, browser_mod.find_entry_index(entries, "review:9", nil))
	end)
end)

describe("find_recreated_entry_index", function()
	local function row(key, line, start_line, path)
		return { type = "review", thread_key = key, path = path or "a.lua", line = line, start_line = start_line }
	end

	it("picks the only new row at the selected thread's path and line range", function()
		local old = { row(1, 10), row(2, 20) }
		local new = { row(5, 20), row(1, 10) }
		assert.are.equal(1, browser_mod.find_recreated_entry_index(old, new, old[2]))
	end)

	it("matches the whole line range of a multi-line thread", function()
		local old = { row(2, 20, 15) }
		assert.are.equal(2, browser_mod.find_recreated_entry_index(old, { row(5, 20), row(6, 20, 15) }, old[1]))
		assert.is_nil(browser_mod.find_recreated_entry_index(old, { row(5, 20, 18) }, old[1]))
		assert.is_nil(browser_mod.find_recreated_entry_index(old, { row(5, 20, 15, "b.lua") }, old[1]))
	end)

	it("skips rows whose key was already in the list before the rebuild", function()
		local old = { row(1, 10), row(2, 20), row(3, 20) }
		assert.is_nil(browser_mod.find_recreated_entry_index(old, { row(3, 20), row(1, 10) }, old[2]))
	end)

	it("returns nil when several new rows could be the recreated thread", function()
		local old = { row(2, 20) }
		assert.is_nil(browser_mod.find_recreated_entry_index(old, { row(5, 20), row(6, 20) }, old[1]))
	end)

	it("returns nil for a selected row that is not a review thread", function()
		local new = { row(5, 20) }
		assert.is_nil(browser_mod.find_recreated_entry_index({}, new, { type = "issue" }))
		assert.is_nil(
			browser_mod.find_recreated_entry_index({}, new, { type = "draft", draft_key = "k", path = "a.lua", line = 20 })
		)
		assert.is_nil(browser_mod.find_recreated_entry_index({}, new, nil))
		-- a draft row in the new list is never taken for the thread
		local old = { row(2, 20) }
		assert.is_nil(
			browser_mod.find_recreated_entry_index(
				old,
				{ { type = "draft", draft_key = "k", path = "a.lua", line = 20 } },
				old[1]
			)
		)
	end)
end)

describe("build_entry_hint / build_entry_keys / find_recreated_index", function()
	it("build_entry_hint records the place of a review thread only", function()
		assert.are.same(
			{ path = "a.lua", start_line = 15, line = 20 },
			browser_mod.build_entry_hint({ type = "review", thread_key = 1, path = "a.lua", line = 20, start_line = 15 })
		)
		assert.are.same(
			{ path = "a.lua", start_line = 20, line = 20 },
			browser_mod.build_entry_hint({ type = "review", thread_key = 1, path = "a.lua", line = 20 })
		)
		assert.is_nil(browser_mod.build_entry_hint({ type = "review", thread_key = 1 }))
		assert.is_nil(browser_mod.build_entry_hint({ type = "issue" }))
		assert.is_nil(browser_mod.build_entry_hint({ type = "draft", draft_key = "k", path = "a.lua", line = 20 }))
		assert.is_nil(browser_mod.build_entry_hint(nil))
	end)

	it("build_entry_keys collects the keys of every row", function()
		assert.are.same(
			{ ["review:1"] = true, issue = true, ["draft:k"] = true },
			browser_mod.build_entry_keys({
				{ type = "review", thread_key = 1 },
				{ type = "issue" },
				{ type = "draft", draft_key = "k" },
			})
		)
		assert.are.same({}, browser_mod.build_entry_keys(nil))
	end)

	it("find_recreated_index picks the only new review row at the saved place", function()
		local hint = { path = "a.lua", start_line = 20, line = 20 }
		local new = {
			{ type = "review", thread_key = 7, path = "a.lua", line = 30 },
			{ type = "review", thread_key = 1, path = "a.lua", line = 10 },
			{ type = "review", thread_key = 6, path = "a.lua", line = 20 },
		}
		assert.are.equal(3, browser_mod.find_recreated_index({ ["review:1"] = true, ["review:2"] = true }, new, hint))
		-- the row was already there: not a recreated thread
		assert.is_nil(browser_mod.find_recreated_index({ ["review:6"] = true }, new, hint))
		assert.is_nil(browser_mod.find_recreated_index({}, new, nil))
	end)
end)
