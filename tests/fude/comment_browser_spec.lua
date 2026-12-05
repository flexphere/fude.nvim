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

--- Shared setup for the draft deletion specs: GitHub review mode, drafts
--- stored under a temporary directory, gh replaced by a fake whose responses
--- can be held and released from the test (PR-level comments come from
--- `server.issue_comments`, read when the response is released).
local function setup_draft_delete_env()
	local env = {}
	local drafts = require("fude.drafts")
	env.drafts = drafts
	env.tmp = vim.fn.tempname()
	vim.fn.mkdir(env.tmp, "p")
	drafts._dir = env.tmp
	config.setup({})
	config.state.active = true
	config.state.review_mode = "github"
	config.state.pr_number = 42
	config.state.pr_url = "https://github.com/o/r/pull/42"
	config.state.github_user = "me"
	config.state.comments = {}
	config.state.comment_map = {}
	helpers.mock(require("fude.diff"), "get_repo_root", function()
		return "/repo"
	end)
	helpers.mock(vim, "notify", function() end)

	env.server = { issue_comments = {}, hold = false, next_id = 100 }
	env.queue = {}
	local function respond(args, cb)
		local path = args[2] or ""
		if path:match("/issues/%d+/comments$") then
			if vim.tbl_contains(args, "POST") then
				local body = ""
				for _, a in ipairs(args) do
					local b = a:match("^body=(.*)$")
					if b then
						body = b
					end
				end
				env.server.next_id = env.server.next_id + 1
				local c = { id = env.server.next_id, body = body, created_at = env.iso(60), user = { login = "me" } }
				table.insert(env.server.issue_comments, c)
				cb(nil, c)
			else
				cb(nil, vim.deepcopy(env.server.issue_comments))
			end
		else
			cb(nil, {})
		end
	end
	local function handler(args, cb)
		if env.server.hold then
			table.insert(env.queue, function()
				respond(args, cb)
			end)
		else
			vim.schedule(function()
				respond(args, cb)
			end)
		end
	end
	helpers.mock_gh({
		["api:repos/{owner}/{repo}/issues/42/comments"] = handler,
		["api:repos/{owner}/{repo}/pulls/42/reviews"] = handler,
	})
	--- Answer every held gh request, in the order they were made.
	function env.release()
		local q = env.queue
		env.queue = {}
		for _, f in ipairs(q) do
			f()
		end
	end

	-- Spies on the comment deletion paths (a draft deletion sends nothing)
	env.deleted_comments = {}
	env.deleted_issue_comments = {}
	helpers.mock(require("fude.comments.sync"), "delete_comment", function(id)
		table.insert(env.deleted_comments, id)
	end)
	helpers.mock(require("fude.gh"), "delete_issue_comment", function(id)
		table.insert(env.deleted_issue_comments, id)
	end)

	-- Confirmation prompts, answered by the test through `env.answer`
	env.selects = {}
	helpers.mock(vim.ui, "select", function(items, opts, cb)
		table.insert(env.selects, { items = items, prompt = opts and opts.prompt, cb = cb })
	end)
	function env.answer(choice)
		local last = env.selects[#env.selects]
		assert.is_not_nil(last, "no confirmation was asked")
		last.cb(choice)
	end

	--- UTC ISO-8601 time `offset` seconds from now (within the drafts' retention).
	function env.iso(offset)
		return os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() + offset)
	end
	function env.key(kind, ...)
		return drafts.make_draft_key("o/r", 42, kind, ...)
	end
	--- Store drafts with explicit timestamps (drafts.set stamps "now", which
	--- would leave the list order to chance).
	--- @param list table[] { key, body, offset }
	function env.store(list)
		local all = {}
		env.stored = {}
		for _, d in ipairs(list) do
			all[d.key] = { body = d.body, saved_at = env.iso(d.offset) }
			env.stored[d.key] = d.body
		end
		drafts.save(all)
	end
	--- The property checked after every step: only the `allowed` drafts may
	--- be gone, every other stored draft keeps its body, and no comment
	--- deletion was sent.
	function env.check_invariant(allowed)
		allowed = allowed or {}
		for key, body in pairs(env.stored) do
			if not allowed[key] then
				assert.are.equal(body, drafts.get(key), "draft " .. key .. " was removed or changed")
			end
		end
		assert.are.same({}, env.deleted_comments)
		assert.are.same({}, env.deleted_issue_comments)
	end
	function env.open()
		browser_mod.open()
		helpers.wait_for(function()
			return config.state.comment_browser ~= nil
		end)
		local browser = config.state.comment_browser
		assert.is_not_nil(browser)
		return browser
	end
	function env.select_row(browser, idx)
		vim.api.nvim_set_current_win(browser.left_win)
		vim.api.nvim_win_set_cursor(browser.left_win, { idx, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", { buffer = browser.left_buf })
	end
	function env.row_of(browser, pred)
		for i, e in ipairs(browser.entries) do
			if pred(e) then
				return i
			end
		end
	end
	function env.teardown()
		-- Answer what is still held and let the scheduled follow-ups (a submit's
		-- refresh) run while this test's mocks and state are still in place.
		env.server.hold = false
		env.release()
		vim.wait(50)
		browser_mod.close()
		helpers.cleanup()
		drafts._dir = nil
		vim.fn.delete(env.tmp, "rf")
	end
	return env
end

--- Run a buffer-local normal mapping when one exists; without one the key does
--- nothing in these unmodifiable panes, which is what the caller checks.
local function press_if_mapped(buf, key)
	for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
		if map.lhs == key then
			map.callback()
			return
		end
	end
end

--- Text of a window title (nvim_win_get_config returns it as chunks).
local function win_title(win)
	local title = vim.api.nvim_win_get_config(win).title
	if type(title) == "table" then
		local parts = {}
		for _, chunk in ipairs(title) do
			table.insert(parts, type(chunk) == "table" and chunk[1] or chunk)
		end
		return table.concat(parts)
	end
	return title
end

describe("comment browser d on a draft row", function()
	local env

	before_each(function()
		env = setup_draft_delete_env()
	end)

	after_each(function()
		env.teardown()
	end)

	-- Two line drafts on different files: A (newer, row 1) and B (row 2)
	local function store_two_line_drafts()
		local a = env.key("line", "a.lua", 1, 1)
		local b = env.key("line", "b.lua", 2, 2)
		env.store({
			{ key = a, body = "draft body A", offset = -10 },
			{ key = b, body = "draft body B", offset = -20 },
		})
		return a, b
	end

	it("deletes a line draft from the list pane after Yes", function()
		local _, b = store_two_line_drafts()
		local browser = env.open()
		local idx = env.row_of(browser, function(e)
			return e.type == "draft" and e.path == "b.lua"
		end)
		env.select_row(browser, idx)
		press(browser.left_buf, "d")
		env.answer("Yes")
		assert.is_nil(env.drafts.get(b))
		env.check_invariant({ [b] = true })
	end)

	it("deletes a PR comment draft from the thread pane after Yes", function()
		local issue = env.key("issue")
		local line = env.key("line", "a.lua", 1, 1)
		env.store({
			{ key = issue, body = "issue draft body", offset = -10 },
			{ key = line, body = "line draft body", offset = -20 },
		})
		local browser = env.open()
		local idx = env.row_of(browser, function(e)
			return e.type == "draft" and e.kind == "issue"
		end)
		env.select_row(browser, idx)
		vim.api.nvim_set_current_win(browser.upper_win)
		press(browser.upper_buf, "d")
		env.answer("Yes")
		assert.is_nil(env.drafts.get(issue))
		env.check_invariant({ [issue] = true })
	end)

	it("asks Delete this draft? with Yes and No", function()
		store_two_line_drafts()
		local browser = env.open()
		env.select_row(browser, 1)
		press(browser.left_buf, "d")
		assert.are.equal(1, #env.selects)
		assert.are.same({ "Yes", "No" }, env.selects[1].items)
		assert.are.equal("Delete this draft?", env.selects[1].prompt)
	end)

	it("keeps the draft when No is chosen", function()
		local a = store_two_line_drafts()
		local browser = env.open()
		env.select_row(browser, 1)
		press(browser.left_buf, "d")
		env.answer("No")
		assert.are.equal("draft body A", env.drafts.get(a))
		env.check_invariant()
	end)

	it("keeps the draft when the confirmation is dismissed", function()
		local a = store_two_line_drafts()
		local browser = env.open()
		env.select_row(browser, 1)
		press(browser.left_buf, "d")
		env.answer(nil)
		assert.are.equal("draft body A", env.drafts.get(a))
		env.check_invariant()
	end)

	it("removes the deleted draft row from the list at once", function()
		local _, b = store_two_line_drafts()
		local browser = env.open()
		local before = vim.api.nvim_buf_line_count(browser.left_buf)
		local idx = env.row_of(browser, function(e)
			return e.type == "draft" and e.path == "b.lua"
		end)
		env.select_row(browser, idx)
		-- any re-fetch the deletion starts stays unanswered
		env.server.hold = true
		press(browser.left_buf, "d")
		env.answer("Yes")
		assert.is_nil(env.drafts.get(b))
		local lines = vim.api.nvim_buf_get_lines(browser.left_buf, 0, -1, false)
		assert.are.equal(before - 1, #lines)
		for _, l in ipairs(lines) do
			assert.is_nil(l:find("b.lua", 1, true))
			assert.is_nil(l:find("draft body B", 1, true))
		end
	end)

	it("updates the Threads count in the title at once", function()
		store_two_line_drafts()
		local browser = env.open()
		local count = #browser.entries
		assert.are.equal(string.format(" Threads (%d) ", count), win_title(browser.left_win))
		env.select_row(browser, 2)
		env.server.hold = true
		press(browser.left_buf, "d")
		env.answer("Yes")
		assert.are.equal(string.format(" Threads (%d) ", count - 1), win_title(browser.left_win))
	end)

	it("clears the draft marker in the diff buffer", function()
		local a = env.key("line", "a.lua", 1, 1)
		local b = env.key("line", "b.lua", 2, 2)
		env.store({
			{ key = a, body = "draft body A", offset = -10 },
			{ key = b, body = "draft body B", offset = -20 },
		})
		helpers.mock_diff({ ["a.lua"] = "a.lua" })
		local buf = helpers.create_buf({ "line 1", "line 2" }, "/repo/a.lua")
		vim.bo[buf].buftype = ""
		vim.api.nvim_win_set_buf(0, buf)
		require("fude.ui").refresh_extmarks()
		local function draft_marks()
			local found = 0
			for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, config.state.ns_id, 0, -1, { details = true })) do
				for _, chunk in ipairs(m[4].virt_text or {}) do
					if type(chunk[1]) == "string" and chunk[1]:find("draft", 1, true) then
						found = found + 1
						break
					end
				end
			end
			return found
		end
		assert.are.equal(1, draft_marks())
		local browser = env.open()
		local idx = env.row_of(browser, function(e)
			return e.type == "draft" and e.path == "a.lua"
		end)
		env.select_row(browser, idx)
		press(browser.left_buf, "d")
		env.answer("Yes")
		assert.are.equal(0, draft_marks())
	end)

	it("clears the diff marker when the browser was closed before Yes", function()
		local a = env.key("line", "a.lua", 1, 1)
		local b = env.key("line", "b.lua", 2, 2)
		env.store({
			{ key = a, body = "draft body A", offset = -10 },
			{ key = b, body = "draft body B", offset = -20 },
		})
		helpers.mock_diff({ ["a.lua"] = "a.lua" })
		local buf = helpers.create_buf({ "line 1", "line 2" }, "/repo/a.lua")
		vim.bo[buf].buftype = ""
		vim.api.nvim_win_set_buf(0, buf)
		require("fude.ui").refresh_extmarks()
		local function draft_marks()
			local found = 0
			for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, config.state.ns_id, 0, -1, { details = true })) do
				for _, chunk in ipairs(m[4].virt_text or {}) do
					if type(chunk[1]) == "string" and chunk[1]:find("draft", 1, true) then
						found = found + 1
						break
					end
				end
			end
			return found
		end
		assert.are.equal(1, draft_marks())
		local browser = env.open()
		local idx = env.row_of(browser, function(e)
			return e.type == "draft" and e.path == "a.lua"
		end)
		env.select_row(browser, idx)
		press(browser.left_buf, "d")
		-- the confirmation is still open when the browser goes away
		browser_mod.close()
		assert.is_nil(config.state.comment_browser)
		env.answer("Yes")
		assert.is_nil(env.drafts.get(a))
		assert.are.equal(0, draft_marks())
	end)

	it("reports an error and keeps the row when the draft cannot be removed", function()
		local a, b = env.key("line", "a.lua", 1, 1), env.key("line", "b.lua", 2, 2)
		env.store({
			{ key = a, body = "draft body A", offset = -10 },
			{ key = b, body = "draft body B", offset = -20 },
		})
		local notified = {}
		helpers.mock(vim, "notify", function(msg, level)
			table.insert(notified, { msg = msg, level = level })
		end)
		-- drafts.json cannot be written: saving silently does nothing
		helpers.mock(env.drafts, "save", function() end)
		local browser = env.open()
		local count = #browser.entries
		env.select_row(browser, 2)
		press(browser.left_buf, "d")
		env.answer("Yes")
		assert.are.equal("draft body B", env.drafts.get(b))
		assert.are.equal(count, #browser.entries)
		local errors, deleted = 0, 0
		for _, n in ipairs(notified) do
			if n.level == vim.log.levels.ERROR then
				errors = errors + 1
			end
			if n.msg:find("Draft deleted", 1, true) then
				deleted = deleted + 1
			end
		end
		assert.are.equal(1, errors)
		assert.are.equal(0, deleted)
	end)

	it("refuses to delete a draft whose restored text was edited in the input pane", function()
		local issue = env.key("issue")
		local line = env.key("line", "a.lua", 1, 1)
		env.store({
			{ key = issue, body = "issue draft body", offset = -10 },
			{ key = line, body = "line draft body", offset = -20 },
		})
		local browser = env.open()
		local idx = env.row_of(browser, function(e)
			return e.type == "draft" and e.kind == "issue"
		end)
		env.select_row(browser, idx)
		assert.are.same({ "issue draft body" }, vim.api.nvim_buf_get_lines(browser.lower_buf, 0, -1, false))
		vim.api.nvim_buf_set_lines(browser.lower_buf, 0, -1, false, { "issue draft body, edited" })
		press(browser.left_buf, "d")
		assert.are.same({}, env.selects)
		assert.are.equal("issue draft body", env.drafts.get(issue))
		assert.are.same({ "issue draft body, edited" }, vim.api.nvim_buf_get_lines(browser.lower_buf, 0, -1, false))
		env.check_invariant()
	end)

	it("still asks to delete a draft whose PR comment is being submitted", function()
		local issue = env.key("issue")
		local line = env.key("line", "a.lua", 1, 1)
		env.store({
			{ key = issue, body = "issue draft body", offset = -10 },
			{ key = line, body = "line draft body", offset = -20 },
		})
		local browser = env.open()
		local idx = env.row_of(browser, function(e)
			return e.type == "draft" and e.kind == "issue"
		end)
		env.select_row(browser, idx)
		env.server.hold = true
		press(browser.lower_buf, "<CR>")
		assert.are.same({ "Submitting..." }, vim.api.nvim_buf_get_lines(browser.lower_buf, 0, -1, false))
		press(browser.left_buf, "d")
		assert.are.equal(1, #env.selects)
		env.answer("Yes")
		assert.is_nil(env.drafts.get(issue))
	end)

	it("clears the restored draft from the input pane", function()
		local issue = env.key("issue")
		local line = env.key("line", "a.lua", 1, 1)
		env.store({
			{ key = issue, body = "issue draft body", offset = -10 },
			{ key = line, body = "line draft body", offset = -20 },
		})
		local browser = env.open()
		local idx = env.row_of(browser, function(e)
			return e.type == "draft" and e.kind == "issue"
		end)
		env.select_row(browser, idx)
		assert.are.same({ "issue draft body" }, vim.api.nvim_buf_get_lines(browser.lower_buf, 0, -1, false))
		press(browser.left_buf, "d")
		env.answer("Yes")
		assert.are.same({ "" }, vim.api.nvim_buf_get_lines(browser.lower_buf, 0, -1, false))
	end)

	it("deletes only the pressed draft when the list is rebuilt by R before Yes", function()
		-- L1 newer than L2, so the list is [L1, L2]
		local l1 = env.key("line", "a.lua", 1, 1)
		local l2 = env.key("line", "b.lua", 2, 2)
		env.store({
			{ key = l1, body = "draft body L1", offset = -10 },
			{ key = l2, body = "draft body L2", offset = -20 },
		})
		local browser = env.open()
		assert.are.equal("a.lua", browser.entries[1].path)
		assert.are.equal("b.lua", browser.entries[2].path)
		env.check_invariant()

		-- cursor on row 2 (L2)
		env.select_row(browser, 2)
		env.check_invariant()

		-- R, with gh's answer held
		env.server.hold = true
		press(browser.left_buf, "R")
		assert.is_true(#env.queue > 0)
		env.check_invariant()

		-- d on L2; the confirmation stays open
		press(browser.left_buf, "d")
		assert.are.equal(1, #env.selects)
		env.check_invariant()

		-- R's answer arrives with a PR comment newer than L1 and L2: the PR-level
		-- row goes on top and row 2 (under the cursor) becomes L1
		env.server.issue_comments = {
			{ id = 9, body = "new PR comment", created_at = env.iso(30), user = { login = "other" } },
		}
		env.release()
		assert.are.equal("issue", browser.entries[1].type)
		assert.are.equal(2, browser.current_entry_idx)
		assert.are.equal("a.lua", browser.entries[2].path)
		env.check_invariant()

		-- Yes
		env.answer("Yes")
		env.check_invariant({ [l2] = true })
		assert.is_nil(env.drafts.get(l2))
		assert.are.equal("draft body L1", env.drafts.get(l1))

		-- whatever re-fetch the deletion started, answering it changes nothing
		env.release()
		env.server.hold = false
		env.check_invariant({ [l2] = true })
		assert.is_nil(env.drafts.get(l2))
	end)

	it("deletes only the pressed draft when the list is rebuilt after a submit before Yes", function()
		-- newest first: L1, L2, then the PR comment draft I
		local l1 = env.key("line", "a.lua", 1, 1)
		local l2 = env.key("line", "b.lua", 2, 2)
		local issue = env.key("issue")
		env.store({
			{ key = l1, body = "draft body L1", offset = -10 },
			{ key = l2, body = "draft body L2", offset = -20 },
			{ key = issue, body = "draft body I", offset = -30 },
		})
		local browser = env.open()
		assert.are.equal("a.lua", browser.entries[1].path)
		assert.are.equal("b.lua", browser.entries[2].path)
		assert.are.equal("issue", browser.entries[3].kind)
		env.check_invariant()

		-- submit the PR comment from I's row, with gh's answer held
		env.select_row(browser, 3)
		assert.are.same({ "draft body I" }, vim.api.nvim_buf_get_lines(browser.lower_buf, 0, -1, false))
		env.server.hold = true
		press(browser.lower_buf, "<CR>")
		assert.are.equal(1, #env.queue)
		env.check_invariant()

		-- d on row 2 (L2); the confirmation stays open
		env.select_row(browser, 2)
		press(browser.left_buf, "d")
		assert.are.equal(1, #env.selects)
		env.check_invariant()

		-- the submit succeeds (I is removed by it) and its rebuild is answered:
		-- the posted comment goes on top and row 2 becomes L1
		env.release()
		helpers.wait_for(function()
			return #env.queue > 0
		end)
		env.check_invariant({ [issue] = true })
		env.release()
		assert.are.equal("issue", browser.entries[1].type)
		assert.are.equal(2, browser.current_entry_idx)
		assert.are.equal("a.lua", browser.entries[2].path)
		env.check_invariant({ [issue] = true })

		-- Yes
		env.answer("Yes")
		env.check_invariant({ [issue] = true, [l2] = true })
		assert.is_nil(env.drafts.get(l2))
		assert.are.equal("draft body L1", env.drafts.get(l1))

		env.release()
		env.server.hold = false
		env.check_invariant({ [issue] = true, [l2] = true })
	end)
end)

describe("comment browser d on a thread row", function()
	local env, reply_key

	before_each(function()
		env = setup_draft_delete_env()
		config.state.comments = {
			{ id = 1, path = "a.lua", line = 3, body = "my comment", user = { login = "me" }, created_at = env.iso(-100) },
		}
		config.state.comment_map = data.build_comment_map(config.state.comments)
		reply_key = env.key("reply", 1)
		env.store({ { key = reply_key, body = "reply draft body", offset = -10 } })
		helpers.mock(vim.ui, "select", function(items, opts, cb)
			table.insert(env.selects, { items = items, prompt = opts and opts.prompt, cb = cb })
			cb("Yes")
		end)
	end)

	after_each(function()
		env.teardown()
	end)

	local function open_on_thread()
		local browser = env.open()
		local idx = env.row_of(browser, function(e)
			return e.type == "review"
		end)
		assert.is_true(browser.entries[idx].has_draft)
		env.select_row(browser, idx)
		return browser
	end

	it("deletes the comment on a thread row with a reply draft", function()
		local browser = open_on_thread()
		vim.api.nvim_set_current_win(browser.upper_win)
		press(browser.upper_buf, "d")
		assert.are.same({ 1 }, env.deleted_comments)
	end)

	it("keeps the reply draft when deleting the comment on a thread row", function()
		local browser = open_on_thread()
		vim.api.nvim_set_current_win(browser.upper_win)
		press(browser.upper_buf, "d")
		assert.are.same({ 1 }, env.deleted_comments)
		assert.are.equal("reply draft body", env.drafts.get(reply_key))
	end)

	it("does nothing on a thread row in the list pane", function()
		local browser = open_on_thread()
		local before = env.drafts.list_drafts()
		press_if_mapped(browser.left_buf, "d")
		assert.are.same({}, env.selects)
		assert.are.same({}, env.deleted_comments)
		assert.are.same({}, env.deleted_issue_comments)
		assert.are.same(before, env.drafts.list_drafts())
	end)
end)
