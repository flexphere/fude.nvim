local helpers = require("tests.helpers")
local config = require("fude.config")
local sidepanel = require("fude.ui.sidepanel")

describe("sidepanel integration", function()
	before_each(function()
		config.setup({})
		-- Isolate nested options: setup can retain references to untouched defaults.
		config.opts = vim.deepcopy(config.opts)
		config.state.active = true
		config.state.pr_number = 1
		config.state.base_ref = "main"
		config.state.head_ref = "feat/test"
		config.state.changed_files = {
			{ path = "a.lua", status = "modified", additions = 5, deletions = 2 },
		}
		config.state.pr_commits = {}
		config.state.viewed_files = {}
		config.state.reviewed_commits = {}
		config.state.comments = {}
		config.state.pending_comments = {}

		local diff = require("fude.diff")
		helpers.mock(diff, "get_repo_root", function()
			return "/mock/repo"
		end)
	end)

	local saved_columns, saved_lines
	before_each(function()
		saved_columns, saved_lines = vim.o.columns, vim.o.lines
	end)

	after_each(function()
		-- Restore here so a failed assertion in a resize test does not leak the size.
		vim.o.columns, vim.o.lines = saved_columns, saved_lines
		helpers.cleanup()
	end)

	it("select switches local commits while Tab toggles their reviewed mark without switching", function()
		config.state.review_mode = "local"
		config.state.local_session = {
			scope = "base",
			base_ref = "main",
			branch = "feat/x",
			worktree_root = "/mock/repo",
			commits = {
				{ sha = "c1sha", short_sha = "c1", subject = "first" },
				{ sha = "c2sha", short_sha = "c2", subject = "second" },
			},
		}
		local diff = require("fude.diff")
		helpers.mock(diff, "get_upstream_ref", function()
			return nil
		end)
		local session = require("fude.local.session")
		local calls = {}
		helpers.mock(session, "set_scope", function(scope, opts)
			table.insert(calls, { scope = scope, sha = opts and opts.commit_sha })
			return false
		end)

		sidepanel.open()
		local panel = config.state.sidepanel
		-- Find the panel line that resolves to the second commit entry
		local target_line
		for line = 1, vim.api.nvim_buf_line_count(panel.buf) do
			vim.api.nvim_win_set_cursor(panel.win, { line, 0 })
			local info = sidepanel.get_current_entry(panel)
			if info and info.type == "scope" and info.entry.sha == "c2sha" then
				target_line = line
				break
			end
		end
		assert.is_not_nil(target_line)

		local function callback_for(lhs)
			for _, map in ipairs(vim.api.nvim_buf_get_keymap(panel.buf, "n")) do
				if map.lhs == lhs or map.lhs == vim.api.nvim_replace_termcodes(lhs, true, true, true) then
					return map.callback
				end
			end
		end
		local select_cb = callback_for(config.opts.sidepanel.keymaps.select)
		local toggle_cb = callback_for(config.opts.sidepanel.keymaps.toggle_reviewed)
		assert.is_function(select_cb)
		assert.is_function(toggle_cb)

		vim.api.nvim_win_set_cursor(panel.win, { target_line, 0 })
		select_cb()
		toggle_cb()
		assert.is_true(config.state.reviewed_commits.c2sha)
		assert.is_nil(config.state.reviewed_commits.c1sha)
		assert.is_true(sidepanel.get_current_entry(panel).entry.reviewed)
		assert.equals(config.opts.signs.viewed, sidepanel.get_current_entry(panel).entry.reviewed_icon)
		assert.is_truthy(
			vim.api
				.nvim_buf_get_lines(panel.buf, target_line - 1, target_line, false)[1]
				:find(config.opts.signs.viewed, 1, true)
		)
		sidepanel.refresh()
		assert.is_true(sidepanel.get_current_entry(panel).entry.reviewed)
		toggle_cb()
		assert.is_nil(config.state.reviewed_commits.c2sha)
		assert.is_false(sidepanel.get_current_entry(panel).entry.reviewed)
		assert.equals(" ", sidepanel.get_current_entry(panel).entry.reviewed_icon)
		-- Only Enter switches the scope; neither Tab press checks out a commit.
		assert.same({
			{ scope = "commit", sha = "c2sha" },
		}, calls)
		assert.equals("base", config.state.local_session.scope)

		vim.api.nvim_win_set_cursor(panel.win, { panel.section_map.scope_start + 1, 0 })
		toggle_cb()
		assert.same({ scope = "base" }, calls[2])
	end)

	it("Tab toggles a PR commit without switching and ignores the Entire PR row", function()
		config.state.review_mode = "github"
		config.state.scope = "full_pr"
		config.state.pr_commits = {
			{ sha = "c1sha", commit = { message = "first", author = { name = "a", date = "" } } },
		}
		helpers.mock(require("fude.scope"), "apply_scope", function()
			error("Tab must not switch scope")
		end)
		sidepanel.open()
		local panel = config.state.sidepanel
		local toggle_cb
		for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(panel.buf, "n")) do
			if mapping.desc == "Toggle reviewed/viewed" then
				toggle_cb = mapping.callback
			end
		end
		assert.is_function(toggle_cb)
		vim.api.nvim_win_set_cursor(panel.win, { panel.section_map.scope_start + 2, 0 })
		toggle_cb()
		assert.is_true(config.state.reviewed_commits.c1sha)
		assert.is_true(sidepanel.get_current_entry(panel).entry.reviewed)
		toggle_cb()
		assert.is_nil(config.state.reviewed_commits.c1sha)
		assert.is_false(sidepanel.get_current_entry(panel).entry.reviewed)
		vim.api.nvim_win_set_cursor(panel.win, { panel.section_map.scope_start + 1, 0 })
		toggle_cb()
		assert.same({}, config.state.reviewed_commits)
		assert.equals("full_pr", config.state.scope)
	end)

	it("open creates window and sets state.sidepanel", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		assert.is_not_nil(panel)
		assert.is_not_nil(panel.win)
		assert.is_not_nil(panel.buf)
		assert.is_true(vim.api.nvim_win_is_valid(panel.win))
		assert.is_true(vim.api.nvim_buf_is_valid(panel.buf))
	end)

	it("open sets window options", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		assert.is_false(vim.wo[panel.win].number)
		assert.is_true(vim.wo[panel.win].winfixwidth)
		assert.is_true(vim.wo[panel.win].cursorline)
		assert.is_false(vim.wo[panel.win].wrap)
	end)

	it("open places the panel at the far left even when a right window is focused", function()
		-- Simulate the diff layout [preview][source] with the right window focused
		vim.cmd("vsplit")
		vim.cmd("wincmd l")

		sidepanel.open()

		local panel = config.state.sidepanel
		local layout = vim.fn.winlayout()
		assert.are.equal("row", layout[1])
		-- 3 leaves: a 2-window row would also pass the leftmost check even
		-- without the top-level split, hiding a regression
		assert.are.equal(3, #layout[2])
		local leftmost = layout[2][1]
		assert.are.equal("leaf", leftmost[1])
		assert.are.equal(panel.win, leftmost[2])
	end)

	it("open places the panel at the far right when position is right", function()
		config.setup({ sidepanel = { position = "right" } })
		-- Simulate the diff layout [preview][source]; vsplit leaves the new
		-- left window focused (splitright is off by default)
		vim.cmd("vsplit")

		sidepanel.open()

		local panel = config.state.sidepanel
		local layout = vim.fn.winlayout()
		assert.are.equal("row", layout[1])
		assert.are.equal(3, #layout[2])
		local rightmost = layout[2][#layout[2]]
		assert.are.equal("leaf", rightmost[1])
		assert.are.equal(panel.win, rightmost[2])
	end)

	for position, index in pairs({ top = 1, bottom = -1 }) do
		it("open places a full-width panel at the " .. position .. " with the configured height", function()
			config.setup({ sidepanel = { position = position, height = 8 } })
			-- Diff layout [preview][source]: the panel must span both columns
			vim.cmd("vsplit")

			sidepanel.open()

			local panel = config.state.sidepanel
			local layout = vim.fn.winlayout()
			assert.are.equal("col", layout[1])
			assert.are.equal(2, #layout[2])
			local edge = layout[2][index == 1 and 1 or #layout[2]]
			assert.same({ "leaf", panel.win }, edge)
			assert.are.equal(vim.o.columns, vim.api.nvim_win_get_width(panel.win))
			assert.are.equal(8, vim.api.nvim_win_get_height(panel.win))
			assert.is_true(vim.wo[panel.win].winfixheight)
			assert.is_false(vim.wo[panel.win].winfixwidth)
		end)
	end

	it("open caps a bottom panel at half the editor rows on a short screen", function()
		vim.o.lines = 12
		config.setup({ sidepanel = { position = "bottom", height = 15 } })

		sidepanel.open()

		local expected = math.floor((vim.o.lines - vim.o.cmdheight) / 2)
		assert.are.equal(expected, vim.api.nvim_win_get_height(config.state.sidepanel.win))
	end)

	it("open uses the default sidepanel keymaps", function()
		sidepanel.open()
		local mappings = vim.api.nvim_buf_get_keymap(config.state.sidepanel.buf, "n")
		local lhs_by_desc = {}
		for _, mapping in ipairs(mappings) do
			lhs_by_desc[mapping.desc] = mapping.lhs
		end

		assert.are.equal("<CR>", lhs_by_desc["Select scope, toggle directory, or open file"])
		assert.are.equal("<Tab>", lhs_by_desc["Toggle reviewed/viewed"])
		assert.are.equal("t", lhs_by_desc["Toggle tree/flat file list"])
		assert.are.equal("R", lhs_by_desc["Reload review data"])
		assert.are.equal("q", lhs_by_desc["Close side panel"])
	end)

	it("open uses customized sidepanel keymaps and allows disabling mappings", function()
		config.setup({
			sidepanel = {
				keymaps = {
					toggle_reviewed = "v",
					reload = false,
				},
			},
		})
		config.state.active = true
		sidepanel.open()
		local mappings = vim.api.nvim_buf_get_keymap(config.state.sidepanel.buf, "n")
		local lhs_by_desc = {}
		for _, mapping in ipairs(mappings) do
			lhs_by_desc[mapping.desc] = mapping.lhs
		end

		assert.are.equal("v", lhs_by_desc["Toggle reviewed/viewed"])
		assert.is_nil(lhs_by_desc["Reload review data"])
	end)

	it("open ignores non-table sidepanel keymaps", function()
		for _, keymaps in ipairs({ false, "invalid", 42 }) do
			config.setup({ sidepanel = { keymaps = keymaps } })
			config.state.active = true

			assert.has_no.errors(sidepanel.open)
			local mappings = vim.api.nvim_buf_get_keymap(config.state.sidepanel.buf, "n")
			assert.are.equal(0, #mappings)
			sidepanel.close()
		end
	end)

	it("open renders scope and files sections", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
		-- Should have scope header, separator, at least full PR entry, blank, files header, separator, file entry
		assert.is_true(#lines >= 7)
		assert.truthy(lines[1]:find("Review Scope"))
		-- Find files section
		local found_files = false
		for _, line in ipairs(lines) do
			if line:find("Files") then
				found_files = true
				break
			end
		end
		assert.is_true(found_files)
	end)

	it("close removes window and clears state.sidepanel", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		local win = panel.win
		assert.is_true(vim.api.nvim_win_is_valid(win))

		sidepanel.close()
		assert.is_nil(config.state.sidepanel)
		assert.is_false(vim.api.nvim_win_is_valid(win))
	end)

	it("close is safe to call when no panel is open", function()
		assert.is_nil(config.state.sidepanel)
		sidepanel.close() -- should not error
		assert.is_nil(config.state.sidepanel)
	end)

	it("toggle opens when closed and closes when the panel is focused", function()
		assert.is_nil(config.state.sidepanel)

		sidepanel.toggle()
		assert.is_not_nil(config.state.sidepanel)
		local win = config.state.sidepanel.win
		assert.is_true(vim.api.nvim_win_is_valid(win))
		-- open() enters the panel window, so the next toggle closes it
		assert.are.equal(win, vim.api.nvim_get_current_win())

		sidepanel.toggle()
		assert.is_nil(config.state.sidepanel)
		assert.is_false(vim.api.nvim_win_is_valid(win))
	end)

	it("toggle focuses the panel when open but another window is focused", function()
		sidepanel.toggle()
		local panel_win = config.state.sidepanel.win
		vim.cmd("wincmd l")
		assert.are_not.equal(panel_win, vim.api.nvim_get_current_win())

		sidepanel.toggle()

		assert.are.equal(panel_win, vim.api.nvim_get_current_win())
		assert.is_not_nil(config.state.sidepanel)
		assert.is_true(vim.api.nvim_win_is_valid(panel_win))
	end)

	it("closing the focused panel returns focus to the window it was opened from", function()
		local original = vim.api.nvim_get_current_win()
		sidepanel.open()
		assert.are_not.equal(original, vim.api.nvim_get_current_win())

		sidepanel.close()

		assert.are.equal(original, vim.api.nvim_get_current_win())
	end)

	it("toggle-close returns focus to the window that last focused the panel", function()
		sidepanel.open()
		vim.cmd("wincmd l")
		local file_win = vim.api.nvim_get_current_win()

		sidepanel.toggle() -- focus the panel
		sidepanel.toggle() -- close it

		assert.are.equal(file_win, vim.api.nvim_get_current_win())
	end)

	it("close from another window leaves focus untouched", function()
		sidepanel.open()
		vim.cmd("wincmd l")
		local other = vim.api.nvim_get_current_win()

		sidepanel.close()

		assert.are.equal(other, vim.api.nvim_get_current_win())
	end)

	describe("when every window except the panel is closed", function()
		local saved_number, saved_signcolumn
		before_each(function()
			saved_number, saved_signcolumn = vim.go.number, vim.go.signcolumn
			vim.go.number = true
			vim.go.signcolumn = "yes"
		end)
		after_each(function()
			vim.go.number, vim.go.signcolumn = saved_number, saved_signcolumn
		end)

		local function normal_wins()
			return vim.tbl_filter(function(w)
				return vim.api.nvim_win_get_config(w).relative == ""
			end, vim.api.nvim_tabpage_list_wins(0))
		end

		it("open keeps the global number and signcolumn values", function()
			sidepanel.open()

			assert.is_true(vim.go.number)
			assert.are.equal("yes", vim.go.signcolumn)
		end)

		it("ensure_editor_window opens a window with the global number and signcolumn after :bdelete", function()
			local shown = helpers.create_buf({ "shown" }, "/mock/repo/shown.lua")
			local deleted = helpers.create_buf({ "deleted" }, "/mock/repo/deleted.lua")
			-- File buffers are normal (`buftype == ""`), unlike the scratch buffers create_buf makes
			for _, buf in ipairs({ shown, deleted }) do
				vim.bo[buf].buftype = ""
				vim.bo[buf].buflisted = true
				-- A normal buffer with lines set counts as modified, which :bdelete refuses
				vim.bo[buf].modified = false
			end
			vim.api.nvim_set_current_buf(shown)
			vim.api.nvim_set_current_buf(deleted)
			sidepanel.open()
			local panel = config.state.sidepanel
			vim.cmd("wincmd l")

			-- :bdelete closes the file window because the panel window still remains
			vim.cmd("bdelete " .. deleted)

			assert.is_true(helpers.wait_for(function()
				return #normal_wins() == 2
			end))
			local new_win = vim.api.nvim_get_current_win()
			assert.are_not.equal(panel.win, new_win)
			assert.are.equal(shown, vim.api.nvim_win_get_buf(new_win))
			assert.is_true(vim.wo[new_win].number)
			assert.are.equal("yes", vim.wo[new_win].signcolumn)
			assert.is_false(vim.wo[new_win].winfixwidth)
			assert.are.equal(new_win, panel.prev_win)
		end)

		it("ensure_editor_window opens an empty normal buffer when the only other listed buffer is a terminal", function()
			local term = vim.api.nvim_create_buf(true, false)
			vim.api.nvim_open_term(term, {})
			local deleted = helpers.create_buf({ "deleted" }, "/mock/repo/deleted.lua")
			vim.bo[deleted].buftype = ""
			vim.bo[deleted].buflisted = true
			vim.bo[deleted].modified = false
			vim.api.nvim_set_current_buf(term)
			vim.api.nvim_set_current_buf(deleted)
			sidepanel.open()
			local panel = config.state.sidepanel
			vim.cmd("wincmd l")

			vim.cmd("bdelete " .. deleted)

			assert.is_true(helpers.wait_for(function()
				return #normal_wins() == 2
			end))
			local new_win = vim.api.nvim_get_current_win()
			assert.are_not.equal(panel.win, new_win)
			local new_buf = vim.api.nvim_win_get_buf(new_win)
			assert.are_not.equal(term, new_buf)
			assert.are.equal("", vim.bo[new_buf].buftype)
			vim.api.nvim_buf_delete(term, { force = true })
		end)

		it("ensure_editor_window does nothing while another normal window remains", function()
			sidepanel.open()
			vim.cmd("wincmd l")
			vim.cmd("vsplit")

			vim.cmd("close")
			vim.wait(50)

			assert.are.equal(2, #normal_wins())
		end)

		it(":quit in the last editor window closes the panel instead of reopening a window", function()
			sidepanel.open()
			local panel_tab = vim.api.nvim_get_current_tabpage()
			-- A second tabpage keeps Neovim running when the panel's tabpage closes
			vim.cmd("tabnew")
			local other_tab = vim.api.nvim_get_current_tabpage()
			vim.api.nvim_set_current_tabpage(panel_tab)
			vim.cmd("wincmd l")

			vim.cmd("quit")

			assert.is_true(helpers.wait_for(function()
				return not vim.api.nvim_tabpage_is_valid(panel_tab)
			end))
			assert.is_nil(config.state.sidepanel)
			assert.are.equal(other_tab, vim.api.nvim_get_current_tabpage())
		end)

		it(":close of the last editor window still reopens a window", function()
			sidepanel.open()
			local panel = config.state.sidepanel
			vim.cmd("vsplit")
			vim.cmd("close")
			vim.cmd("wincmd l")
			local editor = vim.api.nvim_get_current_win()

			-- :close refuses the last window, so close the editor through the API like :bdelete does
			vim.api.nvim_win_close(editor, false)

			assert.is_true(helpers.wait_for(function()
				return #normal_wins() == 2
			end))
			assert.are.equal(panel, config.state.sidepanel)
		end)

		it("a refused :quit does not make a later window close quit the panel", function()
			sidepanel.open()
			local panel = config.state.sidepanel
			vim.cmd("wincmd l")
			local editor = vim.api.nvim_get_current_win()
			local buf = vim.api.nvim_create_buf(true, false)
			vim.api.nvim_win_set_buf(editor, buf)
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "unsaved" })
			local saved_hidden = vim.o.hidden
			vim.o.hidden = false

			local ok = pcall(vim.cmd, "quit")
			vim.o.hidden = saved_hidden
			assert.is_false(ok)
			vim.wait(50)
			assert.is_nil(panel.quitting_win)

			vim.api.nvim_win_close(editor, true)

			assert.is_true(helpers.wait_for(function()
				return #normal_wins() == 2
			end))
			assert.are.equal(panel, config.state.sidepanel)
			vim.api.nvim_buf_delete(buf, { force = true })
		end)

		it("a refused :quit in the panel notifies and reopens a window, keeping the panel", function()
			sidepanel.open()
			local panel = config.state.sidepanel
			vim.cmd("wincmd l")
			-- A real refusal (hidden modified buffers) would need the panel to be the last window
			-- of the last tabpage, where a quit that is not refused exits the test runner.
			-- So let the editor window's :quit through and refuse the panel's one.
			local original_cmd = vim.cmd
			local quit_calls = 0
			helpers.mock(
				vim,
				"cmd",
				setmetatable({}, {
					__call = function(_, arg)
						if arg == "quit" then
							quit_calls = quit_calls + 1
							if quit_calls > 1 then
								error("E37: No write since last change (add ! to override)")
							end
						end
						return original_cmd(arg)
					end,
					__index = original_cmd,
				})
			)
			local notified
			helpers.mock(vim, "notify", function(msg, level)
				notified = { msg = msg, level = level }
			end)

			vim.cmd("quit")

			assert.is_true(helpers.wait_for(function()
				return #normal_wins() == 2
			end))
			assert.are.equal(2, quit_calls)
			assert.are.equal(vim.log.levels.ERROR, notified.level)
			assert.truthy(notified.msg:find("E37", 1, true))
			assert.are.equal(panel, config.state.sidepanel)
			assert.is_true(vim.api.nvim_win_is_valid(panel.win))
			assert.are_not.equal(panel.win, panel.prev_win)
		end)
	end)

	it("toggle reopens the panel in the current tab when it lives in another tab", function()
		sidepanel.open()
		local first_panel_win = config.state.sidepanel.win
		vim.cmd("tabnew")

		sidepanel.toggle()

		local panel = config.state.sidepanel
		assert.is_not_nil(panel)
		assert.are_not.equal(first_panel_win, panel.win)
		assert.are.equal(vim.api.nvim_get_current_tabpage(), vim.api.nvim_win_get_tabpage(panel.win))
		assert.is_false(vim.api.nvim_win_is_valid(first_panel_win))
		vim.cmd("tabonly")
	end)

	it("open does nothing when not active", function()
		config.state.active = false
		sidepanel.open()
		assert.is_nil(config.state.sidepanel)
	end)

	it("refresh updates buffer content", function()
		sidepanel.open()
		local panel = config.state.sidepanel

		-- Add a file to changed_files
		table.insert(config.state.changed_files, {
			path = "b.lua",
			status = "added",
			additions = 10,
			deletions = 0,
		})

		sidepanel.refresh()

		local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
		local found_b = false
		for _, line in ipairs(lines) do
			if line:find("b.lua") then
				found_b = true
				break
			end
		end
		assert.is_true(found_b)
	end)

	it("refresh preserves cursor position", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		vim.api.nvim_set_current_win(panel.win)
		pcall(vim.api.nvim_win_set_cursor, panel.win, { 3, 0 })

		sidepanel.refresh()

		local cursor = vim.api.nvim_win_get_cursor(panel.win)
		assert.are.equal(3, cursor[1])
	end)

	it("refresh clamps cursor when content shrinks", function()
		-- Start with multiple files
		config.state.changed_files = {
			{ path = "a.lua", status = "modified", additions = 1, deletions = 0 },
			{ path = "b.lua", status = "modified", additions = 1, deletions = 0 },
			{ path = "c.lua", status = "modified", additions = 1, deletions = 0 },
		}
		sidepanel.open()
		local panel = config.state.sidepanel
		vim.api.nvim_set_current_win(panel.win)
		local line_count = vim.api.nvim_buf_line_count(panel.buf)
		pcall(vim.api.nvim_win_set_cursor, panel.win, { line_count, 0 })

		-- Remove files
		config.state.changed_files = {}
		sidepanel.refresh()

		local new_count = vim.api.nvim_buf_line_count(panel.buf)
		local cursor = vim.api.nvim_win_get_cursor(panel.win)
		assert.is_true(cursor[1] <= new_count)
	end)

	it("open closes existing panel before creating new one", function()
		sidepanel.open()
		local first_win = config.state.sidepanel.win

		sidepanel.open()
		local second_win = config.state.sidepanel.win

		assert.is_false(vim.api.nvim_win_is_valid(first_win))
		assert.is_true(vim.api.nvim_win_is_valid(second_win))
	end)

	it("section_map is populated after open", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		assert.is_not_nil(panel.section_map)
		assert.is_not_nil(panel.section_map.scope_start)
		assert.is_not_nil(panel.section_map.files_start)
	end)

	it("scope_entries and file_entries are populated after open", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		-- At minimum, full PR scope entry
		assert.is_true(#panel.scope_entries >= 1)
		-- One changed file
		assert.are.equal(1, #panel.file_entries)
	end)

	it("find_target_window prefers the source window over the preview", function()
		local source_win = vim.api.nvim_get_current_win()
		local preview_buf = helpers.create_buf()
		vim.cmd("vsplit")
		local preview_win = vim.api.nvim_get_current_win()
		vim.api.nvim_win_set_buf(preview_win, preview_buf)
		config.state.source_win = source_win
		config.state.preview_win = preview_win
		sidepanel.open()

		assert.are.equal(source_win, sidepanel.find_target_window(config.state.sidepanel.win))
	end)

	it("find_target_window never falls back to the preview window", function()
		local source_win = vim.api.nvim_get_current_win()
		local preview_buf = helpers.create_buf()
		vim.cmd("vsplit")
		local preview_win = vim.api.nvim_get_current_win()
		vim.api.nvim_win_set_buf(preview_win, preview_buf)
		config.state.source_win = source_win
		config.state.preview_win = preview_win
		sidepanel.open()
		local panel_win = config.state.sidepanel.win
		config.state.source_win = 999999
		helpers.mock(vim.api, "nvim_tabpage_list_wins", function()
			return { panel_win, preview_win }
		end)

		assert.is_nil(sidepanel.find_target_window(panel_win))
	end)

	it("find_target_window ignores a valid source window outside the current tab", function()
		local source_win = vim.api.nvim_get_current_win()
		local preview_buf = helpers.create_buf()
		vim.cmd("vsplit")
		local preview_win = vim.api.nvim_get_current_win()
		vim.api.nvim_win_set_buf(preview_win, preview_buf)
		config.state.source_win = source_win
		config.state.preview_win = preview_win
		sidepanel.open()
		local panel_win = config.state.sidepanel.win
		helpers.mock(vim.api, "nvim_tabpage_list_wins", function()
			return { panel_win, preview_win }
		end)

		assert.is_nil(sidepanel.find_target_window(panel_win))
	end)

	it("open_file keeps the panel when no target window is available", function()
		local panel = { win = 10 }
		helpers.mock(sidepanel, "find_target_window", function()
			return nil
		end)
		local command
		helpers.mock(vim, "cmd", function(cmd)
			command = cmd
		end)
		local notification
		helpers.mock(vim, "notify", function(msg)
			notification = msg
		end)

		sidepanel.open_file(panel, "/repo/a.lua")

		assert.is_nil(command)
		assert.are.equal("fude.nvim: No source window available", notification)
	end)

	-- Open the panel, focus it, and stub open_file; returns the panel and a
	-- getter for the captured filename.
	local function setup_open_first_file(file_entries)
		sidepanel.open()
		local panel = config.state.sidepanel
		panel.file_entries = file_entries
		panel.tree_entries = nil
		vim.api.nvim_set_current_win(panel.win)
		local captured = {}
		helpers.mock(sidepanel, "open_file", function(_, filename)
			captured.opened = filename
		end)
		return panel, captured
	end

	it("open_first_file opens the first flat entry", function()
		local _, captured = setup_open_first_file({
			{ path = "a.lua", filename = "/mock/repo/a.lua", status = "modified" },
			{ path = "b.lua", filename = "/mock/repo/b.lua", status = "modified" },
		})

		sidepanel.open_first_file()

		assert.are.equal("/mock/repo/a.lua", captured.opened)
	end)

	it("open_first_file skips a removed file at the top of the list", function()
		local _, captured = setup_open_first_file({
			{ path = "gone.lua", filename = "/mock/repo/gone.lua", status = "removed" },
			{ path = "b.lua", filename = "/mock/repo/b.lua", status = "modified" },
		})

		sidepanel.open_first_file()

		assert.are.equal("/mock/repo/b.lua", captured.opened)
	end)

	it("open_first_file does nothing when there are no file entries", function()
		local _, captured = setup_open_first_file({})

		sidepanel.open_first_file()

		assert.is_nil(captured.opened)
	end)

	it("open_first_file does nothing when focus has left the panel", function()
		local panel, captured = setup_open_first_file({
			{ path = "a.lua", filename = "/mock/repo/a.lua", status = "modified" },
		})
		-- Simulate the user moving away while an async scope switch is in flight
		local other_win = sidepanel.find_target_window(panel.win)
		vim.api.nvim_set_current_win(other_win)

		sidepanel.open_first_file()

		assert.is_nil(captured.opened)
	end)

	it("open_first_file does nothing when the panel is gone", function()
		local captured = {}
		helpers.mock(sidepanel, "open_file", function(_, filename)
			captured.opened = filename
		end)
		config.state.sidepanel = nil

		sidepanel.open_first_file()

		assert.is_nil(captured.opened)
	end)

	it("open_first_file does nothing when the session has ended", function()
		local _, captured = setup_open_first_file({
			{ path = "a.lua", filename = "/mock/repo/a.lua", status = "modified" },
		})
		config.state.active = false

		sidepanel.open_first_file()

		assert.is_nil(captured.opened)
	end)

	local function buf_keymap(buf, lhs)
		for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
			if m.lhs == lhs then
				return m
			end
		end
		return nil
	end

	local function buf_keymap_desc(buf, lhs)
		local m = buf_keymap(buf, lhs)
		return m and m.desc or nil
	end

	local function help_text(panel)
		local buf = vim.api.nvim_win_get_buf(panel.help_win)
		local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
		-- Normalize column padding here; exact alignment is tested in sidepanel_spec.
		for i, line in ipairs(lines) do
			local lhs, desc = line:match("^%s*(%S+)%s%s+(.*)$")
			if lhs then
				lines[i] = lhs .. "  " .. desc
			end
		end
		return table.concat(lines, "\n")
	end

	it("? opens configured keymaps and q closes only the help", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
		assert.are.equal(" ? Help", lines[#lines])
		vim.api.nvim_win_set_cursor(panel.win, { #lines, 0 })
		assert.is_nil(sidepanel.get_current_entry(panel))
		buf_keymap(panel.buf, "?").callback()
		local help_win = panel.help_win
		local help_buf = vim.api.nvim_win_get_buf(help_win)
		assert.are.equal(help_win, vim.api.nvim_get_current_win())
		assert.are.equal("editor", vim.api.nvim_win_get_config(help_win).relative)
		assert.is_false(vim.bo[help_buf].modifiable)
		local text = help_text(panel)
		for _, mapping in ipairs(panel.help_mappings) do
			assert.truthy(text:find(mapping.lhs .. "  " .. mapping.desc, 1, true))
		end
		assert.truthy(text:find("q  Close this help", 1, true))
		local close_map = buf_keymap(help_buf, "q")
		-- Without nowait, a global mapping such as `qa` delays the close by timeoutlen.
		assert.are.equal(1, close_map.nowait)
		close_map.callback()
		assert.is_nil(panel.help_win)
		assert.is_false(vim.api.nvim_win_is_valid(help_win))
		assert.is_false(vim.api.nvim_buf_is_valid(help_buf))
		assert.are.equal(panel.win, vim.api.nvim_get_current_win())
		assert.are.same({ #lines, 0 }, vim.api.nvim_win_get_cursor(panel.win))
		buf_keymap(panel.buf, "q").callback()
		assert.is_nil(config.state.sidepanel)
	end)

	it("panel mappings use nowait by default and sidepanel.nowait = false turns it off", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		for _, mapping in ipairs(panel.help_mappings) do
			assert.are.equal(1, buf_keymap(panel.buf, mapping.lhs).nowait, mapping.action)
		end
		sidepanel.close()

		config.opts.sidepanel.nowait = false
		sidepanel.open()
		panel = config.state.sidepanel
		for _, mapping in ipairs(panel.help_mappings) do
			assert.are.equal(0, buf_keymap(panel.buf, mapping.lhs).nowait, mapping.action)
		end
	end)

	describe("open_in_browser", function()
		local opened, notified
		before_each(function()
			opened, notified = {}, {}
			config.state.pr_url = "https://github.com/o/r/pull/1"
			config.state.pr_commits = {
				{ sha = "c1sha00000", commit = { message = "feat: first", author = { name = "a", date = "" } } },
			}
			helpers.mock(vim.ui, "open", function(url)
				table.insert(opened, url)
				return {}, nil
			end)
			helpers.mock(vim, "notify", function(msg)
				table.insert(notified, msg)
			end)
		end)

		local function press_on(panel, predicate)
			for line = 1, vim.api.nvim_buf_line_count(panel.buf) do
				vim.api.nvim_win_set_cursor(panel.win, { line, 0 })
				local info = sidepanel.get_current_entry(panel)
				if predicate(info) then
					buf_keymap(panel.buf, "o").callback()
					return
				end
			end
			error("no matching row")
		end

		it("o opens the commit inside the PR on a commit row and the PR on the Entire PR row", function()
			sidepanel.open()
			local panel = config.state.sidepanel
			press_on(panel, function(info)
				return info and info.type == "scope" and info.entry.sha == "c1sha00000"
			end)
			press_on(panel, function(info)
				return info and info.type == "scope" and info.entry.is_full_pr
			end)
			assert.are.same({ "https://github.com/o/r/pull/1/commits/c1sha00000", "https://github.com/o/r/pull/1" }, opened)
		end)

		it("o on a file row opens nothing and says why", function()
			sidepanel.open()
			press_on(config.state.sidepanel, function(info)
				return info and info.type == "file"
			end)
			assert.are.same({}, opened)
			assert.are.same({ "fude.nvim: No commit under cursor" }, notified)
		end)

		it("is not mapped in local review, whose scopes are not on GitHub", function()
			config.state.review_mode = "local"
			config.state.local_session =
				{ scope = "uncommitted", branch = "feat/x", worktree_root = "/mock/repo", commits = {} }
			helpers.mock(require("fude.diff"), "get_upstream_ref", function()
				return nil
			end)
			sidepanel.open()
			local panel = config.state.sidepanel
			assert.is_nil(buf_keymap(panel.buf, "o"))
			for _, mapping in ipairs(panel.help_mappings) do
				assert.are_not.equal("open_in_browser", mapping.action)
			end
		end)

		it("a user mapping of o to another action keeps o", function()
			config.opts.sidepanel.keymaps.copy_path = "o"
			sidepanel.open()
			local panel = config.state.sidepanel
			assert.are.equal(
				"Copy file path, commit hash/title/message, branch, or PR number/URL/title",
				buf_keymap_desc(panel.buf, "o")
			)
		end)
	end)

	describe("copy_path", function()
		local picked
		before_each(function()
			config.state.changed_files = {
				{ path = "lua/fude/a.lua", status = "modified", additions = 5, deletions = 2 },
			}
			config.state.pr_url = "https://github.com/o/r/pull/1"
			config.state.pr_title = "feat: add copy"
			vim.fn.setreg('"', "before")
			picked = nil
		end)

		local function move_to(panel, type)
			for line = 1, vim.api.nvim_buf_line_count(panel.buf) do
				vim.api.nvim_win_set_cursor(panel.win, { line, 0 })
				local info = sidepanel.get_current_entry(panel)
				if info and info.type == type then
					return
				end
			end
			error("no " .. type .. " row")
		end

		local function press_and_choose(panel, index)
			helpers.mock(vim.ui, "select", function(items, opts, on_choice)
				picked = { items = items, opts = opts }
				on_choice(index and items[index] or nil)
			end)
			buf_keymap(panel.buf, "y").callback()
		end

		it("y on a file copies the picked file name, path, or PR-wide value", function()
			sidepanel.open()
			local panel = config.state.sidepanel
			move_to(panel, "file")
			local expected = {
				"a.lua",
				"lua/fude/a.lua",
				"/mock/repo/lua/fude/a.lua",
				"feat/test",
				"1",
				"https://github.com/o/r/pull/1",
				"feat: add copy",
			}
			for index, text in ipairs(expected) do
				press_and_choose(panel, index)
				assert.are.equal(text, vim.fn.getreg('"'))
			end
			assert.are.equal("fude_copy_path", picked.opts.kind)
			local labels = vim.tbl_map(function(item)
				return picked.opts.format_item(item)
			end, picked.items)
			assert.are.same({
				"filename:      a.lua",
				"relative_path: lua/fude/a.lua",
				"absolute_path: /mock/repo/lua/fude/a.lua",
				"head_branch:   feat/test",
				"pr_number:     1",
				"pr_url:        https://github.com/o/r/pull/1",
				"pr_title:      feat: add copy",
			}, labels)
		end)

		it("y on a tree-mode directory copies the directory path", function()
			config.opts.sidepanel.file_tree = "tree"
			sidepanel.open()
			local panel = config.state.sidepanel
			move_to(panel, "directory")
			press_and_choose(panel, 1)
			assert.are.equal("fude", vim.fn.getreg('"'))
			press_and_choose(panel, 2)
			assert.are.equal("lua/fude", vim.fn.getreg('"'))
		end)

		it("y on a file whose repository root cannot be resolved warns and opens no picker", function()
			sidepanel.open()
			local panel = config.state.sidepanel
			move_to(panel, "file")
			panel.repo_root = nil
			helpers.mock(require("fude.diff"), "get_repo_root", function()
				return nil
			end)
			press_and_choose(panel, 1)
			assert.is_nil(picked)
			assert.are.equal("before", vim.fn.getreg('"'))
		end)

		it("y copies the absolute path under the root the panel opened with after a :cd elsewhere", function()
			sidepanel.open()
			local panel = config.state.sidepanel
			move_to(panel, "file")
			helpers.mock(require("fude.diff"), "get_repo_root", function()
				return nil
			end)
			press_and_choose(panel, 3)
			assert.are.equal("/mock/repo/lua/fude/a.lua", vim.fn.getreg('"'))
		end)

		it("cancelling the picker leaves the register unchanged", function()
			sidepanel.open()
			local panel = config.state.sidepanel
			move_to(panel, "file")
			press_and_choose(panel, nil)
			assert.is_not_nil(picked)
			assert.are.equal("before", vim.fn.getreg('"'))
		end)

		local function move_to_scope(panel, predicate)
			for line = 1, vim.api.nvim_buf_line_count(panel.buf) do
				vim.api.nvim_win_set_cursor(panel.win, { line, 0 })
				local info = sidepanel.get_current_entry(panel)
				if info and info.type == "scope" and predicate(info.entry) then
					return
				end
			end
			error("no matching scope row")
		end

		it("y on the Entire PR row offers only the PR-wide values", function()
			sidepanel.open()
			local panel = config.state.sidepanel
			move_to_scope(panel, function(entry)
				return entry.is_full_pr
			end)
			local expected = { "feat/test", "1", "https://github.com/o/r/pull/1", "feat: add copy" }
			for index, text in ipairs(expected) do
				press_and_choose(panel, index)
				assert.are.equal(text, vim.fn.getreg('"'))
			end
			assert.are.equal(#expected, #picked.items)
			assert.are.equal("fude_copy_pr", picked.opts.kind)
			assert.are.equal("Copy PR info", picked.opts.prompt)
		end)

		it("y on a header row offers the PR-wide values", function()
			sidepanel.open()
			local panel = config.state.sidepanel
			vim.api.nvim_win_set_cursor(panel.win, { 1, 0 })
			assert.is_nil(sidepanel.get_current_entry(panel))
			press_and_choose(panel, 3)
			assert.are.equal("https://github.com/o/r/pull/1", vim.fn.getreg('"'))
			assert.are.equal("fude_copy_pr", picked.opts.kind)
		end)

		it("y on a PR commit row copies the picked hash, short hash, title, or full message", function()
			config.state.pr_commits = {
				{
					sha = "c1sha00000",
					commit = { message = "feat: first\n\nbody line", author = { name = "a", date = "" } },
				},
			}
			sidepanel.open()
			local panel = config.state.sidepanel
			move_to_scope(panel, function(entry)
				return entry.sha == "c1sha00000"
			end)
			local expected = { "c1sha00000", "c1sha00", "feat: first", "feat: first\n\nbody line" }
			for index, text in ipairs(expected) do
				press_and_choose(panel, index)
				assert.are.equal(text, vim.fn.getreg('"'))
			end
			assert.are.equal("fude_copy_commit", picked.opts.kind)
			assert.are.equal("Copy commit", picked.opts.prompt)
		end)

		it("y on a local commit row copies its hash or full message, and on uncommitted offers only the branch", function()
			config.state.review_mode = "local"
			config.state.local_session = {
				scope = "base",
				base_ref = "main",
				branch = "feat/x",
				worktree_root = "/mock/repo",
				commits = { { sha = "l1sha00000", short_sha = "l1sha00", subject = "fix: local" } },
			}
			helpers.mock(require("fude.diff"), "get_upstream_ref", function()
				return nil
			end)
			local message_lookups = {}
			helpers.mock(require("fude.diff"), "get_commit_message", function(sha, cwd)
				table.insert(message_lookups, { sha, cwd })
				return "fix: local\n\nwhy"
			end)
			sidepanel.open()
			local panel = config.state.sidepanel
			move_to_scope(panel, function(entry)
				return entry.sha == "l1sha00000"
			end)
			local expected = { "l1sha00000", "l1sha00", "fix: local", "fix: local\n\nwhy" }
			for index, text in ipairs(expected) do
				press_and_choose(panel, index)
				assert.are.equal(text, vim.fn.getreg('"'))
			end
			-- Read from the session's worktree once, then from the panel's cache
			assert.are.same({ { "l1sha00000", "/mock/repo" } }, message_lookups)

			picked = nil
			move_to_scope(panel, function(entry)
				return entry.local_scope == "uncommitted"
			end)
			press_and_choose(panel, 1)
			assert.are.equal(1, #picked.items)
			assert.are.equal("feat/x", vim.fn.getreg('"'))
			assert.are.equal("Copy branch", picked.opts.prompt)
			assert.are.equal("fude_copy_branch", picked.opts.kind)
		end)

		it("y on a local session on a detached HEAD with nothing under the cursor opens no picker", function()
			config.state.review_mode = "local"
			config.state.local_session = {
				scope = "uncommitted",
				worktree_root = "/mock/repo",
				commits = {},
			}
			helpers.mock(require("fude.diff"), "get_upstream_ref", function()
				return nil
			end)
			sidepanel.open()
			local panel = config.state.sidepanel
			move_to_scope(panel, function(entry)
				return entry.local_scope == "uncommitted"
			end)
			press_and_choose(panel, 1)
			assert.is_nil(picked)
			assert.are.equal("before", vim.fn.getreg('"'))
		end)

		it("y on a local base or unpushed row offers its branch and the reviewed branch once", function()
			config.state.review_mode = "local"
			config.state.local_session = {
				scope = "base",
				base_ref = "master",
				branch = "feat/x",
				worktree_root = "/mock/repo",
				commits = {},
			}
			helpers.mock(require("fude.diff"), "get_upstream_ref", function()
				return "origin/feat/x"
			end)
			sidepanel.open()
			local panel = config.state.sidepanel
			local expected = { base = { "master", "feat/x" }, unpushed = { "feat/x" } }
			for scope_name, branches in pairs(expected) do
				move_to_scope(panel, function(entry)
					return entry.local_scope == scope_name
				end)
				for index, branch in ipairs(branches) do
					press_and_choose(panel, index)
					assert.are.equal(branch, vim.fn.getreg('"'))
				end
				assert.are.equal(#branches, #picked.items)
				assert.are.equal("Copy branch", picked.opts.prompt)
				assert.are.equal("fude_copy_branch", picked.opts.kind)
			end
		end)
	end)

	it("help uses overrides and omits disabled and shadowed mappings", function()
		config.setup({
			sidepanel = {
				keymaps = {
					help = "g?",
					select = "j",
					toggle_reviewed = "v",
					reload = false,
					toggle_file_tree = "",
				},
			},
		})
		sidepanel.open()
		local panel = config.state.sidepanel
		local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
		assert.are.equal(" g? Help", lines[#lines])
		assert.is_nil(buf_keymap(panel.buf, "?"))
		buf_keymap(panel.buf, "g?").callback()
		local text = help_text(panel)
		assert.truthy(text:find("j  Select scope", 1, true))
		assert.truthy(text:find("v  Toggle reviewed/viewed", 1, true))
		assert.truthy(text:find("g?  Show panel keymaps", 1, true))
		assert.is_falsy(text:find("Move to next", 1, true))
		assert.is_falsy(text:find("Reload", 1, true))
		assert.is_falsy(text:find("Toggle tree", 1, true))
	end)

	it("does not advertise a disabled or shadowed help mapping", function()
		for _, keymaps in ipairs({ { help = false }, { help = "" }, { select = "?" } }) do
			config.setup({ sidepanel = { keymaps = keymaps } })
			sidepanel.open()
			local panel = config.state.sidepanel
			local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
			assert.is_falsy(table.concat(lines, "\n"):find(" Help", 1, true))
			assert.are_not.equal("Show panel keymaps", buf_keymap_desc(panel.buf, "?"))
		end
	end)

	it("treats equivalent key spellings as collisions in registration and help", function()
		config.setup({ sidepanel = { keymaps = { select = "<C-i>" } } })
		sidepanel.open()
		local panel = config.state.sidepanel
		buf_keymap(panel.buf, "?").callback()
		local text = help_text(panel)
		assert.truthy(text:find("<C-i>  Select scope", 1, true))
		assert.is_falsy(text:find("Toggle reviewed/viewed", 1, true))
	end)

	it("explains the local scope action in local review help", function()
		config.state.review_mode = "local"
		sidepanel.open()
		local panel = config.state.sidepanel
		buf_keymap(panel.buf, "?").callback()
		assert.truthy(
			help_text(panel):find("<Tab>  Toggle commit reviewed / switch other scopes / toggle file viewed", 1, true)
		)
	end)

	it("maps b to the base branch picker only in local review", function()
		local session = require("fude.local.session")
		local picked = 0
		helpers.mock(session, "select_base", function()
			picked = picked + 1
		end)

		sidepanel.open()
		assert.is_nil(buf_keymap(config.state.sidepanel.buf, "b"))
		sidepanel.close()

		config.state.review_mode = "local"
		sidepanel.open()
		local panel = config.state.sidepanel
		buf_keymap(panel.buf, "b").callback()
		assert.are.equal(1, picked)
		buf_keymap(panel.buf, "?").callback()
		assert.truthy(help_text(panel):find("b  Change base branch", 1, true))
	end)

	it("q in help remains available when the panel close key is overridden", function()
		config.setup({ sidepanel = { keymaps = { close = "x", help = "q" } } })
		sidepanel.open()
		local panel = config.state.sidepanel
		buf_keymap(panel.buf, "q").callback()
		local win = panel.help_win
		assert.truthy(help_text(panel):find("x  Close side panel", 1, true))
		buf_keymap(vim.api.nvim_win_get_buf(win), "q").callback()
		assert.is_false(vim.api.nvim_win_is_valid(win))
		assert.are.equal(panel, config.state.sidepanel)
		buf_keymap(panel.buf, "x").callback()
		assert.is_nil(config.state.sidepanel)
	end)

	it("preserves panel view and folds with the real review autocmds enabled", function()
		config.opts.sidepanel.file_tree = "tree"
		config.state.changed_files = {}
		for i = 1, 40 do
			table.insert(config.state.changed_files, { path = string.format("dir%02d/a.lua", i), status = "added" })
		end
		sidepanel.open()
		local panel = config.state.sidepanel
		panel.collapsed_dirs.dir01 = true
		sidepanel.refresh()
		vim.api.nvim_win_set_cursor(panel.win, { 35, 2 })
		vim.cmd("normal! zt")
		local view = vim.fn.winsaveview()
		local folds = vim.deepcopy(panel.collapsed_dirs)
		local init = require("fude.init")
		init.setup_review_autocmds(config.state)
		local group = config.state.augroup
		local followed = false
		helpers.mock(sidepanel, "follow_current_file", function()
			followed = true
		end)
		buf_keymap(panel.buf, "?").callback()
		sidepanel.refresh()
		buf_keymap(vim.api.nvim_win_get_buf(panel.help_win), "q").callback()
		assert.is_false(vim.wait(50, function()
			return followed
		end))
		assert.are.same(view, vim.fn.winsaveview())
		assert.are.same(folds, panel.collapsed_dirs)
		vim.api.nvim_del_augroup_by_id(group)
	end)

	it("cleans up help on direct close, toggle, and panel close", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		local show = buf_keymap(panel.buf, "?").callback
		show()
		local win = panel.help_win
		vim.api.nvim_win_close(win, true)
		assert.is_nil(panel.help_win)
		show()
		win = panel.help_win
		show()
		assert.is_nil(panel.help_win)
		assert.is_false(vim.api.nvim_win_is_valid(win))
		show()
		win = panel.help_win
		local buf = vim.api.nvim_win_get_buf(win)
		vim.api.nvim_win_close(panel.win, true)
		assert.is_nil(config.state.sidepanel)
		assert.is_false(vim.api.nvim_win_is_valid(win))
		assert.is_false(vim.api.nvim_buf_is_valid(buf))
	end)

	it("stopping a review with help focused closes both windows", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		buf_keymap(panel.buf, "?").callback()
		local help_win = panel.help_win
		require("fude.init").stop()
		assert.is_false(vim.api.nvim_win_is_valid(help_win))
		assert.is_false(vim.api.nvim_win_is_valid(panel.win))
		assert.is_nil(config.state.sidepanel)
	end)

	it("fits a small screen and honors the configured border", function()
		config.opts.float.border = "double"
		sidepanel.open()
		local panel = config.state.sidepanel
		vim.o.columns = 24
		vim.o.lines = 10
		buf_keymap(panel.buf, "?").callback()
		local opts = vim.api.nvim_win_get_config(panel.help_win)
		assert.is_true(opts.width >= 1 and opts.width + 2 <= 24)
		assert.is_true(opts.height >= 1 and opts.height + 2 <= 10)
		assert.are.equal("╔", opts.border[1])
		sidepanel.close_help(panel)
	end)

	it("uses twice the content width and height when the screen has room", function()
		vim.o.columns, vim.o.lines = 180, 60
		sidepanel.open()
		local panel = config.state.sidepanel
		buf_keymap(panel.buf, "?").callback()
		local content = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(panel.help_win), 0, -1, false)
		local max_width = 0
		for _, line in ipairs(content) do
			max_width = math.max(max_width, vim.fn.strdisplaywidth(line))
		end
		local opts = vim.api.nvim_win_get_config(panel.help_win)
		assert.are.equal(max_width * 2, opts.width)
		assert.are.equal(#content * 2, opts.height)
		sidepanel.close_help(panel)
	end)

	it("does not leak a scratch buffer when opening help fails", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		local before = vim.api.nvim_list_bufs()
		helpers.mock(vim.api, "nvim_open_win", function()
			error("cannot open help")
		end)
		local notification
		helpers.mock(vim, "notify", function(message)
			notification = message
		end)
		buf_keymap(panel.buf, "?").callback()
		assert.is_nil(panel.help_win)
		assert.are.same(before, vim.api.nvim_list_bufs())
		assert.are.equal(panel.win, vim.api.nvim_get_current_win())
		assert.truthy(notification:find("Could not open panel help", 1, true))
	end)

	it("registers j/k entry-navigation keymaps by default", function()
		sidepanel.open()
		local buf = config.state.sidepanel.buf
		assert.are.equal("Move to next selectable entry", buf_keymap_desc(buf, "j"))
		assert.are.equal("Move to previous selectable entry", buf_keymap_desc(buf, "k"))
	end)

	it("the j/k keymap callbacks move the cursor between entries", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		local sm = panel.section_map
		-- Invoke the registered callbacks (not move_to_adjacent_entry directly)
		-- so a broken keymap wiring fails this test
		local next_cb = buf_keymap(panel.buf, "j").callback
		local prev_cb = buf_keymap(panel.buf, "k").callback
		assert.is_function(next_cb)
		assert.is_function(prev_cb)

		vim.api.nvim_win_set_cursor(panel.win, { 1, 0 })
		next_cb()
		assert.are.equal(sm.scope_start + 1, vim.api.nvim_win_get_cursor(panel.win)[1])

		next_cb()
		local after_two = vim.api.nvim_win_get_cursor(panel.win)[1]
		assert.is_true(after_two > sm.scope_start + 1)

		prev_cb()
		assert.are.equal(sm.scope_start + 1, vim.api.nvim_win_get_cursor(panel.win)[1])
	end)

	it("disabling next_entry/prev_entry leaves j/k unmapped", function()
		config.setup({ sidepanel = { keymaps = { next_entry = false, prev_entry = false } } })
		sidepanel.open()
		local buf = config.state.sidepanel.buf
		assert.is_nil(buf_keymap_desc(buf, "j"))
		assert.is_nil(buf_keymap_desc(buf, "k"))
	end)

	it("resolves a key collision in the documented action order", function()
		-- doc/fude.txt lists select before close, so select must win the key
		config.setup({ sidepanel = { keymaps = { select = "q", close = "q" } } })
		sidepanel.open()
		local buf = config.state.sidepanel.buf
		assert.are.equal("Select scope, toggle directory, or open file", buf_keymap_desc(buf, "q"))
	end)

	it("an explicitly remapped action keeps its key over a later default", function()
		-- A user who mapped select to "j" before next_entry existed must not
		-- have it silently overwritten by the new default
		config.setup({ sidepanel = { keymaps = { select = "j" } } })
		sidepanel.open()
		local buf = config.state.sidepanel.buf
		assert.are.equal("Select scope, toggle directory, or open file", buf_keymap_desc(buf, "j"))
		assert.are.equal("Move to previous selectable entry", buf_keymap_desc(buf, "k"))
	end)

	it("move_to_adjacent_entry skips headers and clamps at the edges", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		local sm = panel.section_map

		-- From the scope header, one step down lands on the first scope entry
		vim.api.nvim_win_set_cursor(panel.win, { 1, 0 })
		sidepanel.move_to_adjacent_entry(panel, 1, 1)
		assert.are.equal(sm.scope_start + 1, vim.api.nvim_win_get_cursor(panel.win)[1])

		-- A large count clamps at the last file entry instead of overshooting
		sidepanel.move_to_adjacent_entry(panel, 1, 99)
		assert.are.equal(sm.files_end + 1, vim.api.nvim_win_get_cursor(panel.win)[1])

		-- Down at the bottom edge stays put
		sidepanel.move_to_adjacent_entry(panel, 1, 1)
		assert.are.equal(sm.files_end + 1, vim.api.nvim_win_get_cursor(panel.win)[1])

		-- Up from the first file entry skips the files header/separator/blank
		-- back to the last scope entry
		vim.api.nvim_win_set_cursor(panel.win, { sm.files_start + 1, 0 })
		sidepanel.move_to_adjacent_entry(panel, -1, 1)
		assert.are.equal(sm.scope_end + 1, vim.api.nvim_win_get_cursor(panel.win)[1])
	end)

	it("open_first_file stays silent when no target window is available", function()
		local _, captured = setup_open_first_file({
			{ path = "a.lua", filename = "/mock/repo/a.lua", status = "modified" },
		})
		helpers.mock(sidepanel, "find_target_window", function()
			return nil
		end)
		local notification
		helpers.mock(vim, "notify", function(msg)
			notification = msg
		end)

		sidepanel.open_first_file()

		assert.is_nil(captured.opened)
		assert.is_nil(notification)
	end)

	it("uses flat files by default", function()
		config.state.changed_files = {
			{ path = "a/b.lua", status = "modified", additions = 1, deletions = 0 },
		}
		sidepanel.open()
		local panel = config.state.sidepanel
		local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)

		assert.is_nil(panel.tree_entries)
		assert.are.equal("flat", panel.file_tree_mode)
		assert.is_false(vim.tbl_contains(lines, "a"))
	end)

	it("uses tree files when configured", function()
		config.setup({ sidepanel = { file_tree = "tree" } })
		config.state.active = true
		config.state.pr_number = 1
		config.state.base_ref = "main"
		config.state.head_ref = "feat/test"
		config.state.changed_files = {
			{ path = "a/b.lua", status = "modified", additions = 1, deletions = 0 },
		}
		config.state.pr_commits = {}
		config.state.viewed_files = {}
		config.state.reviewed_commits = {}
		config.state.comments = {}
		config.state.pending_comments = {}

		sidepanel.open()
		local panel = config.state.sidepanel
		local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)

		assert.is_not_nil(panel.tree_entries)
		assert.are.equal("tree", panel.file_tree_mode)
		assert.is_true(vim.tbl_contains(lines, "      ▾ a (1)"))
	end)
	local function file_row(panel, name)
		for _, line in ipairs(vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)) do
			if line:find(name, 1, true) then
				return line
			end
		end
		error("Missing file row: " .. name)
	end

	for _, mode in ipairs({ "flat", "tree" }) do
		it(mode .. " resolves file icons using the original filename and supports disabling them", function()
			config.opts.sidepanel.file_tree = mode
			config.opts.format_path = function()
				return "display-name"
			end
			local calls = {}
			helpers.mock(package.loaded, "nvim-web-devicons", {
				get_icon = function(name, extension, opts)
					table.insert(calls, { name, extension, opts })
					return "L", "TestFileIcon"
				end,
			})
			vim.api.nvim_set_hl(0, "TestFileIcon", { link = "Special" })
			sidepanel.open()
			local panel = config.state.sidepanel
			local label = mode == "flat" and "display-name" or "a.lua"
			local line = file_row(panel, label)
			assert.truthy(line:find("L " .. label, 1, true))
			assert.are.same({ "a.lua", "lua", { default = true } }, calls[1])
			local ns = vim.api.nvim_get_namespaces().fude_sidepanel
			local marks = vim.api.nvim_buf_get_extmarks(panel.buf, ns, 0, -1, { details = true })
			local icon_highlight = false
			for _, mark in ipairs(marks) do
				if mark[4].hl_group == "TestFileIcon" then
					local marked_line = vim.api.nvim_buf_get_lines(panel.buf, mark[2], mark[2] + 1, false)[1]
					assert.are.equal("L", marked_line:sub(mark[3] + 1, mark[4].end_col))
					icon_highlight = true
				end
			end
			assert.is_true(icon_highlight)

			config.opts.sidepanel.icons = false
			local before = #calls
			sidepanel.refresh()
			assert.are.equal(before, #calls)
			assert.is_falsy(file_row(panel, label):find("L ", 1, true))
		end)

		it(mode .. " uses letter status labels with foreground colors and the default unviewed mark", function()
			config.opts.sidepanel.file_tree = mode
			config.state.changed_files = {}
			local statuses = {
				{ "modified", "M", "DiagnosticWarn" },
				{ "added", "A", "DiagnosticOk" },
				{ "removed", "D", "DiagnosticError" },
				{ "renamed", "R", "DiagnosticInfo" },
				{ "copied", "C", "DiagnosticInfo" },
				{ "unknown", "?", "Comment" },
			}
			for _, status in ipairs(statuses) do
				table.insert(config.state.changed_files, { path = status[1] .. ".lua", status = status[1] })
			end
			sidepanel.open()
			local panel = config.state.sidepanel
			local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
			local ns = vim.api.nvim_get_namespaces().fude_sidepanel
			local marks = vim.api.nvim_buf_get_extmarks(panel.buf, ns, 0, -1, { details = true })
			for _, status in ipairs(statuses) do
				local line = file_row(panel, status[1] .. ".lua")
				assert.truthy(line:find("  ○ " .. status[2] .. " ", 1, true))
				local status_highlight = false
				for _, mark in ipairs(marks) do
					if lines[mark[2] + 1] == line and line:sub(mark[3] + 1, mark[4].end_col) == status[2] then
						assert.are.equal(status[3], mark[4].hl_group)
						status_highlight = true
					end
				end
				assert.is_true(status_highlight)
			end
		end)

		it(mode .. " toggles configurable unviewed and viewed signs in the same column", function()
			config.opts.sidepanel.file_tree = mode
			config.opts.signs.viewed = "[x]"
			config.opts.signs.viewed_hl = "Special"
			config.opts.signs.unviewed = "[ ]"
			config.opts.signs.unviewed_hl = "WarningMsg"
			config.state.changed_files = {
				{ path = "src/a.lua", additions = 5, deletions = 2, status = "modified" },
			}
			sidepanel.open()
			local panel = config.state.sidepanel
			assert.truthy(file_row(panel, "a.lua"):find("  [ ] M", 1, true))
			if mode == "tree" then
				assert.is_falsy(file_row(panel, "src"):find("[ ]", 1, true))
			end
			local ns = vim.api.nvim_get_namespaces().fude_sidepanel
			local function sign_highlight(group, sign)
				for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(panel.buf, ns, 0, -1, { details = true })) do
					if mark[2] == panel.section_map.files_end and mark[4].hl_group == group then
						local row = file_row(panel, "a.lua")
						assert.are.equal(sign, row:sub(mark[3] + 1, mark[4].end_col))
						return true
					end
				end
				return false
			end
			assert.is_true(sign_highlight("WarningMsg", "[ ]"))
			-- Mock the gh layer (synchronous callback) so the real mutator runs:
			-- apply_viewed_state owns the panel refresh, and the panel's <Tab>
			-- must not need its own.
			config.state.pr_node_id = "PR_node_1"
			local gh = require("fude.gh")
			helpers.mock(gh, "mark_file_viewed", function(_, path, cb)
				assert.are.equal("src/a.lua", path)
				cb(nil)
			end)
			helpers.mock(gh, "unmark_file_viewed", function(_, path, cb)
				assert.are.equal("src/a.lua", path)
				cb(nil)
			end)
			vim.api.nvim_win_set_cursor(panel.win, { panel.section_map.files_end + 1, 0 })
			local toggle
			for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(panel.buf, "n")) do
				if mapping.desc == "Toggle reviewed/viewed" then
					toggle = mapping.callback
				end
			end
			assert.is_function(toggle)
			toggle()
			assert.truthy(file_row(panel, "a.lua"):find("  [x] M", 1, true))
			assert.is_true(sign_highlight("Special", "[x]"))
			if mode == "tree" then
				assert.is_falsy(file_row(panel, "src"):find("[x]", 1, true))
			end
			toggle()
			assert.truthy(file_row(panel, "a.lua"):find("  [ ] M", 1, true))
			assert.is_true(sign_highlight("WarningMsg", "[ ]"))
		end)

		it(mode .. " renders without nvim-web-devicons and tolerates an unknown icon", function()
			config.opts.sidepanel.file_tree = mode
			helpers.mock(package.loaded, "nvim-web-devicons", nil)
			helpers.mock(package.preload, "nvim-web-devicons", function()
				error("not installed")
			end)
			assert.has_no.errors(sidepanel.open)
			local panel = config.state.sidepanel
			assert.truthy(file_row(panel, "a.lua"):match("%+5 %-2$"))
			helpers.mock(package.loaded, "nvim-web-devicons", {
				get_icon = function()
					return nil
				end,
			})
			assert.has_no.errors(sidepanel.refresh)
			assert.truthy(file_row(panel, "a.lua"):match("%+5 %-2$"))
		end)

		it(mode .. " refreshes right alignment on resize without moving the cursor", function()
			config.opts.sidepanel.file_tree = mode
			sidepanel.open()
			local panel = config.state.sidepanel
			vim.api.nvim_win_set_cursor(panel.win, { panel.section_map.files_start + 1, 0 })
			local cursor = vim.api.nvim_win_get_cursor(panel.win)
			for _, width in ipairs({ 28, 50 }) do
				vim.api.nvim_win_set_width(panel.win, width)
				-- Another window can be the first in the event, so do not match the panel ID.
				vim.api.nvim_exec_autocmds("WinResized", { pattern = tostring(panel.prev_win) })
				assert.are.equal(width, vim.fn.strdisplaywidth(file_row(panel, "a.lua")))
				assert.are.same(cursor, vim.api.nvim_win_get_cursor(panel.win))
			end
			local augroup = panel.augroup
			sidepanel.close()
			assert.is_false(pcall(vim.api.nvim_get_autocmds, { group = augroup }))
		end)

		it(mode .. " keeps the original path selectable after truncating the name", function()
			config.opts.sidepanel.file_tree = mode
			config.opts.sidepanel.width = 20
			config.state.changed_files = {
				{ path = "folder/a-very-long-file-name.lua", status = "modified", additions = 5, deletions = 2 },
			}
			sidepanel.open()
			local panel = config.state.sidepanel
			vim.api.nvim_win_set_cursor(panel.win, { panel.section_map.files_end + 1, 0 })
			assert.are.equal("/mock/repo/folder/a-very-long-file-name.lua", sidepanel.get_current_entry(panel).entry.filename)
			local captured
			helpers.mock(sidepanel, "open_file", function(_, filename)
				captured = filename
			end)
			for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(panel.buf, "n")) do
				if mapping.desc == "Select scope, toggle directory, or open file" then
					mapping.callback()
				end
			end
			assert.are.equal("/mock/repo/folder/a-very-long-file-name.lua", captured)
		end)
	end

	it("Enter folds and unfolds directories with configurable aggregate review marks", function()
		config.opts.sidepanel.file_tree = "tree"
		config.opts.sidepanel.icons = false
		config.opts.signs.viewed = "[done]"
		config.opts.signs.viewed_hl = "Special"
		config.opts.signs.unviewed = "[todo]"
		config.opts.signs.unviewed_hl = "WarningMsg"
		config.state.changed_files = {
			{ path = "src/a.lua", status = "modified" },
			{ path = "src/nested/b.lua", status = "added" },
			{ path = "z.lua", status = "modified" },
		}
		sidepanel.open()
		local panel = config.state.sidepanel
		local select = buf_keymap(panel.buf, "<CR>").callback
		local down = buf_keymap(panel.buf, "j").callback
		local up = buf_keymap(panel.buf, "k").callback
		vim.api.nvim_win_set_cursor(panel.win, { panel.section_map.scope_end + 1, 0 })
		down()
		local dir_line = panel.section_map.files_start + 1
		assert.are.equal(dir_line, vim.api.nvim_win_get_cursor(panel.win)[1])
		assert.are.equal("directory", sidepanel.get_current_entry(panel).type)
		select()
		assert.are.equal(dir_line, vim.api.nvim_win_get_cursor(panel.win)[1])
		assert.are.equal(2, #panel.tree_entries)
		assert.are.equal("src", panel.tree_entries[1].path)
		assert.truthy(file_row(panel, "src"):find("[todo]   ▸ src", 1, true))

		local function assert_mark(sign, hl)
			local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
			local ns = vim.api.nvim_get_namespaces().fude_sidepanel
			local found = false
			for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(panel.buf, ns, 0, -1, { details = true })) do
				if mark[2] == dir_line - 1 and mark[4].hl_group == hl then
					assert.are.equal(sign, lines[dir_line]:sub(mark[3] + 1, mark[4].end_col))
					found = true
				end
			end
			assert.is_true(found)
		end
		assert_mark("[todo]", "WarningMsg")
		config.state.viewed_files = { ["src/a.lua"] = "VIEWED" }
		sidepanel.refresh()
		assert_mark("[todo]", "WarningMsg")
		config.state.viewed_files["src/nested/b.lua"] = "VIEWED"
		sidepanel.refresh()
		assert_mark("[done]", "Special")
		assert.truthy(file_row(panel, "Files"):find("2/3", 1, true))
		down()
		assert.are.equal("z.lua", sidepanel.get_current_entry(panel).entry.path)
		up()
		assert.are.equal(dir_line, vim.api.nvim_win_get_cursor(panel.win)[1])
		select()
		assert.are.equal(5, #panel.tree_entries)
		assert.is_falsy(file_row(panel, "src"):find("[done]", 1, true))
		assert.truthy(file_row(panel, "src"):find("▾ src", 1, true))
		assert.truthy(file_row(panel, "b.lua"))
	end)

	it("keeps visible row columns stable when folding files with wider icons and larger counts", function()
		config.opts.sidepanel.file_tree = "tree"
		config.opts.sidepanel.width = 45
		helpers.mock(package.loaded, "nvim-web-devicons", {
			get_icon = function(name)
				return name == "hidden.lua" and "界界" or "L", "Special"
			end,
		})
		config.state.changed_files = {
			{ path = "src/hidden.lua", status = "modified", additions = 12345, deletions = 67890 },
			{ path = "long-visible-file-name.lua", status = "added", additions = 1, deletions = 0 },
		}
		sidepanel.open()
		local panel = config.state.sidepanel
		local function visible_row()
			local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
			return lines[panel.section_map.files_end + 1]
		end
		local expanded = visible_row()
		assert.truthy(expanded:find("…", 1, true))
		assert.are.equal(45, vim.fn.strdisplaywidth(expanded))
		vim.api.nvim_win_set_cursor(panel.win, { panel.section_map.files_start + 1, 0 })
		local select = buf_keymap(panel.buf, "<CR>").callback
		select()
		assert.are.equal(2, #panel.tree_entries)
		assert.are.equal(expanded, visible_row())
		sidepanel.refresh()
		assert.are.equal(expanded, visible_row())
		select()
		assert.are.equal(expanded, visible_row())
	end)

	it("switches between open and closed folder icons with the Enter key", function()
		config.opts.sidepanel.file_tree = "tree"
		helpers.mock(package.loaded, "nvim-web-devicons", {
			get_icon = function()
				return "L", "Special"
			end,
		})
		config.state.changed_files = { { path = "src/a.lua", status = "modified" } }
		sidepanel.open()
		local panel = config.state.sidepanel
		local select = buf_keymap(panel.buf, "<CR>").callback
		vim.api.nvim_win_set_cursor(panel.win, { panel.section_map.files_start + 1, 0 })
		assert.truthy(file_row(panel, "src"):find("▾  src", 1, true))
		select()
		assert.truthy(file_row(panel, "src"):find("▸  src", 1, true))
		assert.is_falsy(file_row(panel, "src"):find("", 1, true))
		select()
		assert.truthy(file_row(panel, "src"):find("▾  src", 1, true))
	end)

	it("preserves nested folds through parent toggles, refresh and flat/tree switches", function()
		config.opts.sidepanel.file_tree = "tree"
		config.opts.sidepanel.icons = false
		config.state.changed_files = {
			{ path = "src/nested/b.lua", status = "added" },
			{ path = "src/z.lua", status = "modified" },
		}
		sidepanel.open()
		local panel = config.state.sidepanel
		local select = buf_keymap(panel.buf, "<CR>").callback
		local first = panel.section_map.files_start + 1
		vim.api.nvim_win_set_cursor(panel.win, { first + 1, 0 })
		select()
		assert.is_true(panel.collapsed_dirs["src/nested"])
		vim.api.nvim_win_set_cursor(panel.win, { first, 0 })
		select()
		select()
		assert.are.equal(3, #panel.tree_entries)
		assert.is_true(panel.tree_entries[2].collapsed)
		sidepanel.refresh()
		sidepanel.toggle_file_tree_mode(panel)
		assert.is_nil(panel.tree_entries)
		assert.truthy(file_row(panel, "src/nested/b.lua"))
		sidepanel.toggle_file_tree_mode(panel)
		assert.are.equal(3, #panel.tree_entries)
		assert.is_true(panel.tree_entries[2].collapsed)
	end)

	it("keeps file navigation and scope auto-open working inside collapsed directories", function()
		config.opts.sidepanel.file_tree = "tree"
		config.state.changed_files = {
			{ path = "src/nested/b.lua", status = "added" },
			{ path = "src/z.lua", status = "modified" },
		}
		sidepanel.open()
		local panel = config.state.sidepanel
		local dir_line = panel.section_map.files_start + 1
		vim.api.nvim_win_set_cursor(panel.win, { dir_line, 0 })
		buf_keymap(panel.buf, "<CR>").callback()
		local source = panel.prev_win
		helpers.mock(require("fude.diff"), "make_relative", function()
			return "src/nested/b.lua"
		end)
		vim.api.nvim_set_current_win(source)
		sidepanel.follow_current_file()
		assert.are.equal(dir_line, vim.api.nvim_win_get_cursor(panel.win)[1])
		assert.is_true(panel.collapsed_dirs.src)
		local opened
		helpers.mock(sidepanel, "open_file", function(_, filename)
			opened = filename
		end)
		vim.api.nvim_set_current_win(panel.win)
		sidepanel.open_first_file()
		assert.are.equal("/mock/repo/src/nested/b.lua", opened)
	end)

	for _, direction in ipairs({ "next", "prev" }) do
		it(direction .. "_file reveals all folded ancestors without unfolding sibling directories", function()
			local source_buf = helpers.create_buf({ "" }, "/mock/repo/navigation-source.lua")
			vim.bo[source_buf].buftype = ""
			vim.api.nvim_set_current_buf(source_buf)
			config.opts.sidepanel.file_tree = "tree"
			config.state.changed_files = {
				{ path = "src/nested/a.lua", status = "modified" },
				{ path = "src-other/b.lua", status = "modified" },
				{ path = "z.lua", status = "modified" },
			}
			sidepanel.open()
			local panel = config.state.sidepanel
			panel.collapsed_dirs = { src = true, ["src/nested"] = true, ["src-other"] = true }
			sidepanel.refresh()
			local current = direction == "next" and "z.lua" or "src-other/b.lua"
			helpers.mock(require("fude.diff"), "make_relative", function()
				return current
			end)
			helpers.mock(vim, "cmd", function(command)
				assert.are.equal("edit /mock/repo/src/nested/a.lua", command)
				current = "src/nested/a.lua"
			end)

			-- Invoke from the panel to verify that editing keeps focus in the source.
			require("fude.files")[direction .. "_file"]()
			assert.are.equal(panel.prev_win, vim.api.nvim_get_current_win())
			assert.is_nil(panel.collapsed_dirs.src)
			assert.is_nil(panel.collapsed_dirs["src/nested"])
			assert.is_true(panel.collapsed_dirs["src-other"])
			assert.are.equal("file", sidepanel.get_current_entry(panel).type)
			assert.are.equal(current, sidepanel.get_current_entry(panel).entry.path)
			assert.truthy(file_row(panel, "a.lua"))
		end)
	end

	it("does not unfold a target directory when opening its file fails", function()
		config.opts.sidepanel.file_tree = "tree"
		config.state.changed_files = {
			{ path = "src/a.lua", status = "modified" },
			{ path = "z.lua", status = "modified" },
		}
		sidepanel.open()
		local panel = config.state.sidepanel
		panel.collapsed_dirs.src = true
		sidepanel.refresh()
		helpers.mock(require("fude.diff"), "make_relative", function()
			return "z.lua"
		end)
		helpers.mock(vim, "cmd", function()
			error("edit failed")
		end)
		assert.has_error(require("fude.files").next_file)
		assert.is_true(panel.collapsed_dirs.src)
	end)

	it("omits review marks on expanded directories regardless of viewed state", function()
		config.opts.sidepanel.file_tree = "tree"
		config.opts.signs.viewed = "[done]"
		config.opts.signs.unviewed = "[todo]"
		config.state.changed_files = {
			{ path = "src/a.lua", additions = 1, deletions = 0, status = "modified" },
			{ path = "src/b.lua", additions = 1, deletions = 0, status = "modified" },
		}
		sidepanel.open()
		local panel = config.state.sidepanel
		for _, viewed in ipairs({
			{},
			{ ["src/a.lua"] = "VIEWED" },
			{ ["src/a.lua"] = "VIEWED", ["src/b.lua"] = "VIEWED" },
		}) do
			config.state.viewed_files = viewed
			sidepanel.refresh()
			local directory = file_row(panel, "src")
			assert.is_falsy(directory:find("[done]", 1, true))
			assert.is_falsy(directory:find("[todo]", 1, true))
			assert.truthy(directory:match("^%s+▾ src %(2%)$"))
		end
	end)

	it("enables icons by default and preserves an explicit false through setup", function()
		assert.is_true(config.opts.sidepanel.icons)
		config.setup({ sidepanel = { icons = false } })
		assert.is_false(config.opts.sidepanel.icons)
	end)
end)

describe("sidepanel commit message section", function()
	local function long_message(rows)
		local parts = { "subject", "" }
		for i = 1, rows - 2 do
			table.insert(parts, "body " .. i)
		end
		return table.concat(parts, "\n")
	end

	before_each(function()
		config.setup({ sidepanel = { commit_message = { max_lines = 3 } } })
		config.opts = vim.deepcopy(config.opts)
		config.state.active = true
		config.state.pr_number = 1
		config.state.base_ref = "main"
		config.state.head_ref = "feat/test"
		config.state.changed_files = {
			{ path = "a.lua", status = "modified", additions = 1, deletions = 0 },
		}
		config.state.pr_commits = {
			{ sha = "c1sha", commit = { message = long_message(6), author = { name = "a", date = "" } } },
		}
		config.state.viewed_files = {}
		config.state.reviewed_commits = {}
		config.state.comments = {}
		config.state.pending_comments = {}
		helpers.mock(require("fude.diff"), "get_repo_root", function()
			return "/mock/repo"
		end)
	end)

	after_each(function()
		helpers.cleanup()
	end)

	local function panel_lines()
		return vim.api.nvim_buf_get_lines(config.state.sidepanel.buf, 0, -1, false)
	end

	local function toggle_callback()
		for _, m in ipairs(vim.api.nvim_buf_get_keymap(config.state.sidepanel.buf, "n")) do
			if m.lhs == "m" then
				return m.callback
			end
		end
	end

	it("is absent outside a commit scope, and the toggle key says so", function()
		config.state.scope = "full_pr"
		local notified
		helpers.mock(vim, "notify", function(msg)
			notified = msg
		end)
		sidepanel.open()
		assert.is_falsy(table.concat(panel_lines(), "\n"):find("Commit Message", 1, true))
		toggle_callback()()
		assert.are.equal("fude.nvim: No folded commit message to expand", notified)
	end)

	it("shows the GitHub commit's message folded, and the toggle key expands and collapses it", function()
		config.state.scope = "commit"
		config.state.scope_commit_sha = "c1sha"
		sidepanel.open()
		local text = table.concat(panel_lines(), "\n")
		assert.is_truthy(text:find(" Commit Message", 1, true))
		assert.is_truthy(text:find(" … 3 more lines (m: expand)", 1, true))
		assert.is_falsy(text:find(" body 4", 1, true))

		toggle_callback()()
		text = table.concat(panel_lines(), "\n")
		assert.is_truthy(text:find(" body 4", 1, true))
		assert.is_truthy(text:find(" (m: collapse)", 1, true))

		toggle_callback()()
		assert.is_falsy(table.concat(panel_lines(), "\n"):find(" body 4", 1, true))
	end)

	it("keeps file rows selectable below the message section", function()
		config.state.scope = "commit"
		config.state.scope_commit_sha = "c1sha"
		sidepanel.open()
		local panel = config.state.sidepanel
		vim.api.nvim_win_set_cursor(panel.win, { panel.section_map.files_start + 1, 0 })
		local info = sidepanel.get_current_entry(panel)
		assert.are.equal("file", info.type)
		assert.are.equal("a.lua", info.entry.path)
	end)

	it("reads a local commit's message from git once per sha", function()
		config.state.review_mode = "local"
		config.state.local_session = {
			scope = "commit",
			scope_commit_sha = "l1sha",
			base_ref = "main",
			branch = "feat/x",
			worktree_root = "/mock/repo",
			commits = { { sha = "l1sha", short_sha = "l1", subject = "local subject" } },
		}
		local session = require("fude.local.session")
		helpers.mock(session, "in_commit_scope", function()
			return true
		end)
		helpers.mock(session, "scope_specs", function()
			return {}
		end)
		local calls = {}
		helpers.mock(require("fude.diff"), "get_commit_message", function(sha, cwd)
			table.insert(calls, { sha, cwd })
			return "local subject\n\nlocal body"
		end)

		sidepanel.open()
		sidepanel.refresh()

		assert.is_truthy(table.concat(panel_lines(), "\n"):find(" local body", 1, true))
		assert.same({ { "l1sha", "/mock/repo" } }, calls)
	end)
end)
