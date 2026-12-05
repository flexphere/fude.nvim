local commands = require("fude.commands")

local function names_where(state)
	local names = {}
	for _, cmd in ipairs(commands.list) do
		if cmd.available(state) then
			table.insert(names, cmd.name)
		end
	end
	table.sort(names)
	return names
end

local function sorted(list)
	local copy = vim.deepcopy(list)
	table.sort(copy)
	return copy
end

local INACTIVE = { active = false, review_mode = nil }
local GITHUB = { active = true, review_mode = "github" }
local LOCAL = { active = true, review_mode = "local" }

-- Commands usable in every state (PR helpers do not need a review session).
local ALWAYS = {
	"FudeChangePRState",
	"FudeCommandRepeat",
	"FudeCopyPRURL",
	"FudeCreatePR",
	"FudeEditLabels",
	"FudeEditPR",
	"FudeEditReviewers",
	"FudeOpenPRURL",
	"FudeReviewLocalToggle",
	"FudeReviewToggle",
}

-- Commands usable in both review modes.
local ANY_REVIEW = {
	"FudeReviewAllDiffs",
	"FudeReviewChat",
	"FudeReviewChatAdd",
	"FudeReviewChatNew",
	"FudeReviewComment",
	"FudeReviewDiff",
	"FudeReviewFiles",
	"FudeReviewListComments",
	"FudeReviewNextComment",
	"FudeReviewNextFile",
	"FudeReviewNextUnviewedFile",
	"FudeReviewPanel",
	"FudeReviewPrevComment",
	"FudeReviewPrevFile",
	"FudeReviewPrevUnviewedFile",
	"FudeReviewReload",
	"FudeReviewResolve",
	"FudeReviewScope",
	"FudeReviewScopeNext",
	"FudeReviewScopePrev",
	"FudeReviewStop",
	"FudeReviewSuggest",
	"FudeReviewToggleCommentStyle",
	"FudeReviewToggleFileTree",
	"FudeReviewToggleGitsigns",
	"FudeReviewToggleResolved",
	"FudeReviewUnviewed",
	"FudeReviewViewComment",
	"FudeReviewViewed",
}

local function concat(...)
	local out = {}
	for _, list in ipairs({ ... }) do
		vim.list_extend(out, list)
	end
	return out
end

describe("commands.list", function()
	it("declares every field on every entry", function()
		local categories = {}
		for _, c in ipairs(commands.CATEGORIES) do
			categories[c] = true
		end
		for _, cmd in ipairs(commands.list) do
			assert.is_truthy(cmd.name:match("^Fude[%w_]+$"), cmd.name)
			assert.are.equal("string", type(cmd.desc), cmd.name .. " desc")
			assert.is_true(#cmd.desc > 0, cmd.name .. " desc empty")
			assert.is_true(categories[cmd.category] == true, cmd.name .. " category " .. tostring(cmd.category))
			assert.are.equal("function", type(cmd.run), cmd.name .. " run")
			assert.are.equal("function", type(cmd.available), cmd.name .. " available")
		end
	end)

	it("has unique command names", function()
		local seen = {}
		for _, cmd in ipairs(commands.list) do
			assert.is_nil(seen[cmd.name], "duplicate " .. cmd.name)
			seen[cmd.name] = true
		end
	end)

	it("keeps range/nargs/complete on the commands that had them", function()
		local by_name = {}
		for _, cmd in ipairs(commands.list) do
			by_name[cmd.name] = cmd
		end
		assert.is_true(by_name.FudeReviewComment.range)
		assert.is_true(by_name.FudeReviewSuggest.range)
		assert.is_true(by_name.FudeCommandRepeat.range)
		assert.is_true(by_name.FudeReviewChatAdd.range)
		assert.are.equal("?", by_name.FudeReviewLocal.nargs)
		assert.are.equal("?", by_name.FudeReviewLocalToggle.nargs)
		assert.are.equal("?", by_name.FudeReviewLocalScope.nargs)
		assert.are.same(require("fude.local.session").SCOPES, by_name.FudeReviewLocalScope.complete())
		assert.are.equal("?", by_name.FudeReviewLocalBase.nargs)
		local diff = require("fude.diff")
		local original = diff.get_remote_branches
		local asked_cwd
		diff.get_remote_branches = function(cwd)
			asked_cwd = cwd
			return { "main", "release/1" }
		end
		local state = require("fude.config").state
		local original_session = state.local_session
		state.local_session = { worktree_root = "/repo" }
		local ok, completed = pcall(by_name.FudeReviewLocalBase.complete)
		diff.get_remote_branches = original
		state.local_session = original_session
		assert.is_true(ok)
		assert.are.same({ "main", "release/1" }, completed)
		-- the reviewed worktree, not Neovim's cwd
		assert.are.equal("/repo", asked_cwd)
		-- No other entry carries these attributes
		local range_count, nargs_count = 0, 0
		for _, cmd in ipairs(commands.list) do
			if cmd.range then
				range_count = range_count + 1
			end
			if cmd.nargs then
				nargs_count = nargs_count + 1
			end
		end
		assert.are.equal(4, range_count)
		assert.are.equal(4, nargs_count)
	end)

	it("hides only the toggle commands from the palette", function()
		local hidden = {}
		for _, cmd in ipairs(commands.list) do
			if cmd.palette == false then
				table.insert(hidden, cmd.name)
			end
		end
		assert.are.same({ "FudeReviewLocalToggle", "FudeReviewToggle" }, sorted(hidden))
	end)
end)

describe("commands availability", function()
	-- The chat commands also need the claude command; pretend it is installed
	-- so the lists below do not depend on the machine running the tests.
	local chat = require("fude.chat")
	local original_is_available

	before_each(function()
		original_is_available = chat.is_available
		chat.is_available = function()
			return true
		end
	end)

	after_each(function()
		chat.is_available = original_is_available
	end)

	it("hides the chat commands when the claude command is not executable", function()
		chat.is_available = function()
			return false
		end
		for _, state in ipairs({ GITHUB, LOCAL }) do
			local names = names_where(state)
			assert.is_false(vim.tbl_contains(names, "FudeReviewChat"))
			assert.is_false(vim.tbl_contains(names, "FudeReviewChatAdd"))
			assert.is_false(vim.tbl_contains(names, "FudeReviewChatNew"))
			assert.is_true(vim.tbl_contains(names, "FudeReviewPanel"))
		end
	end)

	it("passes the command's line range to the chat input", function()
		local chat_panel = require("fude.ui.chat_panel")
		local original = chat_panel.add_selection
		local got, ranged
		chat_panel.add_selection = function(line1, line2)
			got = { line1, line2 }
		end
		-- restored even when a call below throws
		local ok, err = pcall(function()
			local entry = commands.find("FudeReviewChatAdd")
			entry.run({ range = 2, line1 = 3, line2 = 7 })
			ranged = got
			-- without a range both are the cursor line
			entry.run({ range = 0, line1 = 5, line2 = 5 })
		end)
		chat_panel.add_selection = original
		assert.is_true(ok, tostring(err))
		assert.are.same({ 3, 7 }, ranged)
		assert.are.same({ 5, 5 }, got)
	end)

	it("lists only session starters and PR helpers when inactive", function()
		assert.are.same(sorted(concat(ALWAYS, { "FudeReviewLocal", "FudeReviewStart" })), names_where(INACTIVE))
	end)

	it("lists GitHub-only commands in github mode", function()
		local expected = concat(ALWAYS, ANY_REVIEW, {
			"FudeReviewOverview",
			"FudeReviewReact",
			"FudeReviewStackSwitch",
			"FudeReviewSubmit",
		})
		assert.are.same(sorted(expected), names_where(GITHUB))
	end)

	it("lists local-only commands in local mode", function()
		local expected = concat(ALWAYS, ANY_REVIEW, {
			"FudeReviewLocalBase",
			"FudeReviewLocalScope",
		})
		assert.are.same(sorted(expected), names_where(LOCAL))
	end)

	it("covers every registry entry across the three states", function()
		local covered = {}
		for _, state in ipairs({ INACTIVE, GITHUB, LOCAL }) do
			for _, name in ipairs(names_where(state)) do
				covered[name] = true
			end
		end
		for _, cmd in ipairs(commands.list) do
			assert.is_true(covered[cmd.name] == true, cmd.name .. " is never available")
		end
	end)
end)

describe("plugin/fude.lua", function()
	before_each(function()
		-- plenary runs with --noplugin, so source the entry file explicitly
		vim.g.loaded_fude = nil
		vim.cmd("runtime! plugin/fude.lua")
	end)

	it("registers every registry entry as a user command with its attributes", function()
		local registered = vim.api.nvim_get_commands({})
		for _, cmd in ipairs(commands.list) do
			local info = registered[cmd.name]
			assert.is_not_nil(info, cmd.name .. " not registered")
			assert.are.equal(cmd.desc, info.definition)
			if cmd.range then
				assert.are.equal(".", info.range, cmd.name .. " range")
			else
				assert.is_nil(info.range, cmd.name .. " range")
			end
			assert.are.equal(cmd.nargs or "0", info.nargs, cmd.name .. " nargs")
		end
	end)

	it("registers the :FudeCommandPalette palette command with a range", function()
		local info = vim.api.nvim_get_commands({}).FudeCommandPalette
		assert.is_not_nil(info)
		assert.are.equal(".", info.range)
	end)
end)

describe("FudeReviewSubmit review body drafts", function()
	local config = require("fude.config")
	local drafts = require("fude.drafts")
	local ui = require("fude.ui")
	local comments = require("fude.comments")
	local helpers = require("tests.helpers")
	local tmp
	local submitted

	local function run_submit()
		for _, cmd in ipairs(commands.list) do
			if cmd.name == "FudeReviewSubmit" then
				cmd.run({})
				return
			end
		end
		error("FudeReviewSubmit not registered")
	end

	--- Run :FudeReviewSubmit with the input float answering `body, action`.
	--- @param submit_result string|nil error passed to the submit callback
	--- @return table opts given to open_comment_input
	local function submit_with(body, action, submit_result)
		local seen
		helpers.mock(ui, "select_review_event", function(cb)
			cb("COMMENT")
		end)
		helpers.mock(ui, "open_comment_input", function(cb, opts)
			seen = opts
			cb(body, action)
		end)
		helpers.mock(comments, "submit_as_review", function(event, b, cb)
			submitted = { event = event, body = b }
			cb(submit_result)
		end)
		run_submit()
		return seen
	end

	before_each(function()
		config.setup({})
		config.state.active = true
		config.state.review_mode = "github"
		config.state.pr_number = 132
		config.state.pr_url = "https://github.com/owner/repo/pull/132"
		tmp = vim.fn.tempname()
		vim.fn.mkdir(tmp, "p")
		drafts._dir = tmp
		submitted = nil
	end)

	after_each(function()
		drafts._dir = nil
		vim.fn.delete(tmp, "rf")
		helpers.cleanup()
		config.reset_state()
	end)

	it("offers the save-draft option and prefills a saved draft", function()
		drafts.set(drafts.current_key("review"), "saved body\nline 2")
		local opts = submit_with(nil, "cancel")
		assert.is_true(opts.allow_draft)
		assert.same({ "saved body", "line 2" }, opts.initial_lines)
	end)

	it("closing an unedited restored draft keeps it and does not submit", function()
		drafts.set(drafts.current_key("review"), "saved body")
		submit_with(nil, "cancel")
		assert.is_nil(submitted)
		assert.equals("saved body", drafts.get(drafts.current_key("review")))
	end)

	it("q without a draft still skips the body and submits", function()
		submit_with(nil, "cancel")
		assert.same({ event = "COMMENT" }, submitted)
	end)

	it("saves the body as a draft without submitting the review", function()
		submit_with("half written", "draft")
		assert.is_nil(submitted)
		assert.equals("half written", drafts.get(drafts.current_key("review")))
	end)

	it("removes the draft after the review is submitted", function()
		drafts.set(drafts.current_key("review"), "saved body")
		submit_with("final body", "submit")
		assert.same({ event = "COMMENT", body = "final body" }, submitted)
		assert.is_nil(drafts.get(drafts.current_key("review")))
	end)

	it("keeps the draft when the submit fails", function()
		drafts.set(drafts.current_key("review"), "saved body")
		submit_with("final body", "submit", "network error")
		assert.equals("saved body", drafts.get(drafts.current_key("review")))
	end)

	it("keeps a draft re-saved while the submit is in flight", function()
		local key = drafts.current_key("review")
		drafts.set(key, "old")
		helpers.mock(ui, "select_review_event", function(cb)
			cb("COMMENT")
		end)
		helpers.mock(ui, "open_comment_input", function(cb)
			cb("final body", "submit")
		end)
		helpers.mock(comments, "submit_as_review", function(_, _, cb)
			drafts.set(key, "newer")
			cb(nil)
		end)
		run_submit()
		assert.equals("newer", drafts.get(key))
	end)

	it("discard drops the draft and submits without a body", function()
		drafts.set(drafts.current_key("review"), "saved body")
		submit_with(nil, "discard")
		assert.same({ event = "COMMENT" }, submitted)
		assert.is_nil(drafts.get(drafts.current_key("review")))
	end)
end)

describe("FudeReviewSubmit in-flight guard", function()
	local config = require("fude.config")
	local drafts = require("fude.drafts")
	local ui = require("fude.ui")
	local comments = require("fude.comments")
	local sync = require("fude.comments.sync")
	local helpers = require("tests.helpers")
	local IN_PROGRESS = "fude.nvim: Review submission already in progress"
	local tmp
	local notified
	local held
	local selects
	local command_sends

	local function run_submit()
		commands.find("FudeReviewSubmit").run({})
	end

	--- Answer every held review POST with `err` (nil = success).
	local function release(err)
		while #held > 0 do
			local callback = table.remove(held, 1)
			if err then
				callback(err, nil)
			else
				callback(nil, { id = 900 })
			end
		end
	end

	--- Start a submit_as_review outside :FudeReviewSubmit; its POST stays held.
	local function start_other_submit()
		sync.submit_as_review("APPROVE", nil, function() end)
	end

	local function find_notification(msg, level)
		for _, n in ipairs(notified) do
			if n.msg == msg and n.level == level then
				return n
			end
		end
		return nil
	end

	--- The event select answers Approve; the body input runs `on_input` (if
	--- any) and then closes with <CR> and an empty body.
	local function mock_flow(on_input)
		helpers.mock(ui, "select_review_event", function(cb)
			selects = selects + 1
			cb("APPROVE")
		end)
		helpers.mock(ui, "open_comment_input", function(cb)
			if on_input then
				on_input()
			end
			cb(nil, "submit")
		end)
		helpers.mock(comments, "submit_as_review", function(event, body, cb)
			command_sends = command_sends + 1
			return sync.submit_as_review(event, body, cb)
		end)
	end

	before_each(function()
		config.setup({})
		config.state.active = true
		config.state.review_mode = "github"
		config.state.pr_number = 132
		config.state.pr_url = "https://github.com/owner/repo/pull/132"
		tmp = vim.fn.tempname()
		vim.fn.mkdir(tmp, "p")
		drafts._dir = tmp
		notified = {}
		held = {}
		selects = 0
		command_sends = 0
		helpers.mock_head_sha("abc123def456")
		helpers.mock_diff({})
		helpers.mock(require("fude.gh"), "get_review_threads", function(_, callback)
			vim.schedule(function()
				callback(nil, {}, {})
			end)
		end)
		helpers.mock_gh({
			["api:repos/{owner}/{repo}/pulls/132/reviews"] = function(args, callback)
				if vim.tbl_contains(args, "POST") then
					table.insert(held, callback)
					return
				end
				vim.schedule(function()
					callback(nil, {})
				end)
			end,
			["api:repos/{owner}/{repo}/pulls/132/comments"] = {},
		})
		helpers.mock(vim, "notify", function(msg, level)
			table.insert(notified, { msg = msg, level = level })
		end)
	end)

	after_each(function()
		release()
		drafts._dir = nil
		vim.fn.delete(tmp, "rf")
		helpers.cleanup()
		config.reset_state()
	end)

	it("FudeReviewSubmit warns at start while a submit is in flight", function()
		mock_flow()
		start_other_submit()
		run_submit()
		assert.is_not_nil(find_notification(IN_PROGRESS, vim.log.levels.WARN))
	end)

	it("FudeReviewSubmit does not open the event select while a submit is in flight", function()
		mock_flow()
		start_other_submit()
		run_submit()
		assert.are.equal(0, selects)
	end)

	it("FudeReviewSubmit warns at send time when another submit started meanwhile", function()
		mock_flow(start_other_submit)
		run_submit()
		assert.are.equal(1, selects)
		assert.is_not_nil(find_notification(IN_PROGRESS, vim.log.levels.WARN))
	end)

	it("FudeReviewSubmit does not send when another submit started meanwhile", function()
		mock_flow(start_other_submit)
		run_submit()
		assert.are.equal(1, selects)
		assert.are.equal(0, command_sends)
	end)

	it("FudeReviewSubmit opens the event select again after the submit finished", function()
		mock_flow()
		run_submit()
		release()
		assert.is_not_nil(find_notification("fude.nvim: Review submitted", vim.log.levels.INFO))

		run_submit()
		assert.are.equal(2, selects)
	end)

	it("FudeReviewSubmit opens the event select again after the submit failed", function()
		mock_flow()
		run_submit()
		release("network error")
		assert.is_not_nil(find_notification("fude.nvim: network error", vim.log.levels.ERROR))

		run_submit()
		assert.are.equal(2, selects)
	end)

	it("FudeReviewSubmit refused submit saves the typed body as a review draft", function()
		mock_flow()
		helpers.mock(ui, "open_comment_input", function(cb)
			start_other_submit()
			cb("typed body\nline 2", "submit")
		end)
		run_submit()
		assert.are.equal(0, command_sends)
		assert.are.equal("typed body\nline 2", drafts.get(drafts.current_key("review")))
		assert.is_not_nil(
			find_notification("fude.nvim: Review submission already in progress (body saved as draft)", vim.log.levels.WARN)
		)
	end)
end)

describe("commands.build_repeat_cmd", function()
	it("repeats the command with its arguments and bang", function()
		assert.are.same(
			{ cmd = "FudeReviewLocal", args = { "main" } },
			commands.build_repeat_cmd({ name = "FudeReviewLocal", fargs = { "main" } })
		)
		assert.are.same({ cmd = "FudeReviewFiles" }, commands.build_repeat_cmd({ name = "FudeReviewFiles", fargs = {} }))
		assert.are.same({ cmd = "X", bang = true }, commands.build_repeat_cmd({ name = "X", bang = true }))
	end)

	it("forwards a range only to a command that takes one", function()
		local last = { name = "FudeReviewComment", fargs = {} }
		assert.are.same({ cmd = "FudeReviewComment", range = { 3, 5 } }, commands.build_repeat_cmd(last, { 3, 5 }, true))
		assert.are.same({ cmd = "FudeReviewComment" }, commands.build_repeat_cmd(last, nil, true))
		assert.are.same(
			{ cmd = "FudeReviewFiles" },
			commands.build_repeat_cmd({ name = "FudeReviewFiles" }, { 3, 5 }, false)
		)
	end)

	it("returns nil without a last command", function()
		assert.is_nil(commands.build_repeat_cmd(nil))
		assert.is_nil(commands.build_repeat_cmd({}))
	end)
end)

describe(":FudeCommandRepeat", function()
	local helpers = require("tests.helpers")
	local runs
	local saved

	before_each(function()
		vim.g.loaded_fude = nil
		vim.cmd("runtime! plugin/fude.lua")
		commands._reset_last()
		runs = {}
		saved = {}
		for _, name in ipairs({ "FudeReviewFiles", "FudeReviewLocalScope", "FudeReviewComment" }) do
			local entry = commands.find(name)
			saved[entry] = entry.run
			entry.run = function(opts)
				table.insert(runs, { name = name, fargs = opts.fargs, range = opts.range, line1 = opts.line1 })
			end
		end
	end)

	after_each(function()
		for entry, run in pairs(saved) do
			entry.run = run
		end
		commands._reset_last()
		helpers.cleanup()
	end)

	it("notifies when nothing has run yet", function()
		local notified = {}
		helpers.mock(vim, "notify", function(msg, level)
			table.insert(notified, { msg = msg, level = level })
		end)
		vim.cmd("FudeCommandRepeat")
		assert.are.equal(0, #runs)
		assert.truthy(notified[1].msg:find("No command to repeat"))
		assert.are.equal(vim.log.levels.INFO, notified[1].level)
	end)

	it("runs the last command again with its arguments, and is not recorded itself", function()
		vim.cmd("FudeReviewLocalScope unpushed")
		vim.cmd("FudeCommandRepeat")
		vim.cmd("FudeCommandRepeat")
		assert.are.equal(3, #runs)
		for _, run in ipairs(runs) do
			assert.are.equal("FudeReviewLocalScope", run.name)
			assert.are.same({ "unpushed" }, run.fargs)
		end
		assert.are.equal("FudeReviewLocalScope", commands.get_last().name)

		vim.cmd("FudeReviewFiles")
		vim.cmd("FudeCommandRepeat")
		assert.are.equal("FudeReviewFiles", runs[5].name)
	end)

	it("repeats a range command on the cursor line, or on the range given to the repeat", function()
		local buf = vim.api.nvim_create_buf(false, true)
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "a", "b", "c", "d" })
		vim.api.nvim_set_current_buf(buf)
		vim.cmd("2,3FudeReviewComment")
		vim.cmd("FudeCommandRepeat")
		vim.cmd("3,4FudeCommandRepeat")
		assert.are.equal(2, runs[1].range)
		assert.are.equal(0, runs[2].range)
		assert.are.equal(2, runs[3].range)
		assert.are.equal(3, runs[3].line1)
		vim.api.nvim_buf_delete(buf, { force = true })
	end)
end)
