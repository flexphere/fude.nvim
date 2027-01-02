local config = require("fude.config")
local preview = require("fude.preview")
local helpers = require("tests.helpers")

describe("preview integration", function()
	local original_diffopt

	before_each(function()
		config.setup({})
		helpers.mock_diff({ ["source.lua"] = "source.lua", ["other.lua"] = "other.lua" })
		helpers.mock_base_content("base line 1\nbase line 2\nbase line 3\n")
	end)

	after_each(function()
		helpers.cleanup()
		if original_diffopt then
			vim.o.diffopt = original_diffopt
			original_diffopt = nil
		end
	end)

	--- Overwrite 'diffopt', remembering the value the test started with so after_each
	--- can restore it even when a test sets it several times.
	local function set_diffopt(value)
		original_diffopt = original_diffopt or vim.o.diffopt
		vim.o.diffopt = value
	end

	--- Apply config.opts.diffopt globally the same way init.lua does on start.
	--- `initial` is the user 'diffopt' to start from (defaults to the current value).
	local function apply_default_diffopt(initial)
		set_diffopt(initial or vim.o.diffopt)
		for _, opt in ipairs(config.opts.diffopt) do
			vim.opt.diffopt:append(opt)
		end
	end

	--- Create a test buffer that looks like a regular file buffer (buftype "") so that
	--- `should_open_preview` treats it as a review target in `on_buf_enter`.
	local function create_file_buf(lines, name)
		local buf = helpers.create_buf(lines, name)
		vim.bo[buf].buftype = ""
		return buf
	end

	--- Open a preview for a fresh test buffer and return { buf, source_win }.
	local function open_for_buffer(lines, name)
		local buf = create_file_buf(lines, name)
		local source_win = vim.api.nvim_get_current_win()
		vim.api.nvim_win_set_buf(source_win, buf)

		config.state.active = true
		config.state.base_ref = "main"
		config.state.scope = "full_pr"

		preview.open_preview(source_win)
		return buf, source_win
	end

	describe("open_preview", function()
		it("creates a preview window", function()
			local buf = create_file_buf({ "current line 1", "current line 2" }, "source.lua")
			local source_win = vim.api.nvim_get_current_win()
			vim.api.nvim_win_set_buf(source_win, buf)

			config.state.active = true
			config.state.base_ref = "main"
			config.state.scope = "full_pr"

			preview.open_preview(source_win)

			assert.is_not_nil(config.state.preview_win)
			assert.is_true(vim.api.nvim_win_is_valid(config.state.preview_win))
		end)

		it("displays base content in preview buffer", function()
			local buf = create_file_buf({ "current line 1", "current line 2" }, "source.lua")
			local source_win = vim.api.nvim_get_current_win()
			vim.api.nvim_win_set_buf(source_win, buf)

			config.state.active = true
			config.state.base_ref = "main"
			config.state.scope = "full_pr"

			preview.open_preview(source_win)

			assert.is_not_nil(config.state.preview_buf)
			local lines = vim.api.nvim_buf_get_lines(config.state.preview_buf, 0, -1, false)
			assert.are.equal(3, #lines)
			assert.are.equal("base line 1", lines[1])
			assert.are.equal("base line 2", lines[2])
			assert.are.equal("base line 3", lines[3])
		end)

		it("handles base content without trailing newline", function()
			helpers.mock_base_content("no trailing newline")

			local buf = create_file_buf({ "current line 1" }, "source.lua")
			local source_win = vim.api.nvim_get_current_win()
			vim.api.nvim_win_set_buf(source_win, buf)

			config.state.active = true
			config.state.base_ref = "main"
			config.state.scope = "full_pr"

			preview.open_preview(source_win)

			local lines = vim.api.nvim_buf_get_lines(config.state.preview_buf, 0, -1, false)
			assert.are.equal(1, #lines)
			assert.are.equal("no trailing newline", lines[1])
		end)

		it("preserves trailing blank lines in base content", function()
			helpers.mock_base_content("line 1\n\n")

			local buf = create_file_buf({ "current line 1" }, "source.lua")
			local source_win = vim.api.nvim_get_current_win()
			vim.api.nvim_win_set_buf(source_win, buf)

			config.state.active = true
			config.state.base_ref = "main"
			config.state.scope = "full_pr"

			preview.open_preview(source_win)

			local lines = vim.api.nvim_buf_get_lines(config.state.preview_buf, 0, -1, false)
			assert.are.equal(2, #lines)
			assert.are.equal("line 1", lines[1])
			assert.are.equal("", lines[2])
		end)

		it("enables diff mode on both windows", function()
			local buf = create_file_buf({ "line 1", "line 2" }, "source.lua")
			local source_win = vim.api.nvim_get_current_win()
			vim.api.nvim_win_set_buf(source_win, buf)

			config.state.active = true
			config.state.base_ref = "main"
			config.state.scope = "full_pr"

			preview.open_preview(source_win)

			assert.is_true(vim.wo[config.state.preview_win].diff, "Preview window should be in diff mode")
			assert.is_true(vim.wo[source_win].diff, "Source window should be in diff mode")
		end)

		it("shows placeholder for new file when base content is nil", function()
			helpers.mock_base_content(nil)

			local buf = create_file_buf({ "new file content" }, "source.lua")
			local source_win = vim.api.nvim_get_current_win()
			vim.api.nvim_win_set_buf(source_win, buf)

			config.state.active = true
			config.state.base_ref = "main"
			config.state.scope = "full_pr"

			preview.open_preview(source_win)

			local lines = vim.api.nvim_buf_get_lines(config.state.preview_buf, 0, -1, false)
			-- Should contain placeholder text about new file
			local content = table.concat(lines, "\n")
			assert.is_truthy(content:find("New file", 1, true) or content:find("does not exist", 1, true))
		end)

		it("reads the base content at the merge-base, not the base branch tip", function()
			local requested_refs = {}
			helpers.mock(require("fude.diff"), "get_base_content", function(ref)
				table.insert(requested_refs, ref)
				return "merge-base content\n", nil
			end)
			config.state.merge_base_sha = "0123456789abcdef0123456789abcdef01234567"

			open_for_buffer({ "new content" }, "source.lua")

			assert.same({ "0123456789abcdef0123456789abcdef01234567" }, requested_refs)
			local lines = vim.api.nvim_buf_get_lines(config.state.preview_buf, 0, -1, false)
			assert.same({ "merge-base content" }, lines)
		end)

		it("names the base branch and the short merge-base for a new file", function()
			helpers.mock_base_content(nil)
			config.state.merge_base_sha = "0123456789abcdef0123456789abcdef01234567"

			open_for_buffer({ "new file content" }, "source.lua")

			local lines = vim.api.nvim_buf_get_lines(config.state.preview_buf, 0, -1, false)
			assert.same({ "-- [fude.nvim] New file: does not exist in main (merge-base 0123456)" }, lines)
		end)

		it("reads the base content of a renamed file from its old path", function()
			local requested = {}
			helpers.mock(require("fude.diff"), "get_base_content", function(_, path)
				table.insert(requested, path)
				if path == "old.lua" then
					return "old content\n", nil
				end
				return nil, "File not found"
			end)
			config.state.changed_files = { { path = "source.lua", previous_path = "old.lua", status = "renamed" } }

			open_for_buffer({ "new content" }, "source.lua")

			assert.same({ "old.lua" }, requested)
			local lines = vim.api.nvim_buf_get_lines(config.state.preview_buf, 0, -1, false)
			assert.same({ "old content" }, lines)
			assert.truthy(vim.api.nvim_buf_get_name(config.state.preview_buf):find("[base] old.lua", 1, true))
		end)

		it("falls back to the new path when the old path is missing at the base", function()
			local requested = {}
			helpers.mock(require("fude.diff"), "get_base_content", function(_, path)
				table.insert(requested, path)
				if path == "source.lua" then
					return "same name content\n", nil
				end
				return nil, "File not found"
			end)
			config.state.changed_files = { { path = "source.lua", previous_path = "old.lua", status = "renamed" } }

			open_for_buffer({ "new content" }, "source.lua")

			assert.same({ "old.lua", "source.lua" }, requested)
			local lines = vim.api.nvim_buf_get_lines(config.state.preview_buf, 0, -1, false)
			assert.same({ "same name content" }, lines)
		end)

		it("records the source buffer the preview was built for", function()
			local buf = open_for_buffer({ "line 1" }, "source.lua")
			assert.are.equal(buf, config.state.preview_source_buf)
		end)

		it("keeps the user's wrap setting when diffopt includes followwrap", function()
			apply_default_diffopt()
			local source_win = vim.api.nvim_get_current_win()
			vim.wo[source_win].wrap = true

			open_for_buffer({ "line 1", "line 2" }, "source.lua")

			assert.is_true(vim.wo[source_win].wrap, "Source window wrap should follow the user's setting")
			assert.is_true(vim.wo[config.state.preview_win].wrap, "Preview window wrap should follow the user's setting")
		end)

		local PLAIN_DIFFOPT = "internal,filler,closeoff,indent-heuristic"

		--- Open the preview for `current_lines` against `base_lines` and return the source
		--- window's diff state row by row: "-" per filler row, "." for an unchanged row,
		--- otherwise the DiffXxx highlight suffix (Add/Change/Text).
		local function source_diff_signature(name, base_lines, current_lines)
			helpers.mock_diff({ [name] = name })
			helpers.mock_base_content(table.concat(base_lines, "\n") .. "\n")
			local _, source_win = open_for_buffer(current_lines, name)
			vim.api.nvim_set_current_win(source_win)

			local parts = {}
			for lnum = 1, #current_lines do
				for _ = 1, vim.fn.diff_filler(lnum) do
					parts[#parts + 1] = "-"
				end
				local id = vim.fn.diff_hlID(lnum, 1)
				parts[#parts + 1] = id == 0 and "." or vim.fn.synIDattr(id, "name"):sub(5)
			end

			preview.close_preview()
			return table.concat(parts, " ")
		end

		it("overrides the user's linematch so a rewritten block stays in one piece", function()
			-- "beta" survives the rewrite but moves. With linematch on, Neovim pulls the two
			-- "beta" rows onto the same screen row and breaks the changed block apart around
			-- them; with it off the block stays in one piece, which is what the GitHub web
			-- view shows. This is the smallest fixture where the two differ.
			local base_lines = { "keep", "alpha", "beta", "gamma", "keep2" }
			local current_lines = { "keep", "NEW1", "NEW2", "beta", "keep2" }

			set_diffopt(PLAIN_DIFFOPT)
			local without_linematch = source_diff_signature("lm_off.lua", base_lines, current_lines)

			set_diffopt(PLAIN_DIFFOPT .. ",linematch:60")
			local with_linematch = source_diff_signature("lm_on.lua", base_lines, current_lines)

			-- what init.lua does on start, on top of a user diffopt that enables linematch
			apply_default_diffopt(PLAIN_DIFFOPT .. ",linematch:60")
			local with_fude_defaults = source_diff_signature("lm_defaults.lua", base_lines, current_lines)

			assert.are_not.equal(
				without_linematch,
				with_linematch,
				"fixture no longer reacts to linematch, so the next assertion would pass for the wrong reason"
			)
			assert.are.equal(without_linematch, with_fude_defaults)
		end)

		it("leaves the diff algorithm alone so hunks split the way the GitHub web view does", function()
			-- A repeated line gives histogram a different anchor than myers, so the two
			-- split this input into different hunks. Only which lines are equal matters;
			-- the contents themselves are arbitrary.
			local base_lines = { "}", "}", "alpha", "beta", "gamma", "}", "}" }
			local current_lines = { "alpha", "}", "beta", "}" }

			set_diffopt(PLAIN_DIFFOPT)
			local myers = source_diff_signature("algo_myers.lua", base_lines, current_lines)

			set_diffopt(PLAIN_DIFFOPT .. ",algorithm:histogram")
			local histogram = source_diff_signature("algo_histogram.lua", base_lines, current_lines)

			-- what init.lua does on start, on top of a user diffopt that picks no algorithm:
			-- the default must not drag the user onto a different one
			apply_default_diffopt(PLAIN_DIFFOPT)
			local with_fude_defaults = source_diff_signature("algo_defaults.lua", base_lines, current_lines)

			assert.are_not.equal(
				myers,
				histogram,
				"fixture no longer distinguishes the algorithms, so the next assertion would pass for the wrong reason"
			)
			assert.are.equal(myers, with_fude_defaults)
		end)

		it("does nothing when not active", function()
			local buf = create_file_buf({ "line 1" }, "source.lua")
			local source_win = vim.api.nvim_get_current_win()
			vim.api.nvim_win_set_buf(source_win, buf)

			config.state.active = false

			preview.open_preview(source_win)

			assert.is_nil(config.state.preview_win)
		end)

		it("does nothing when the source window holds a nofile buffer", function()
			-- e.g. :FudeReviewDiff while the side panel is focused must not
			-- vsplit the panel or wedge state.source_win to it
			local buf = helpers.create_buf({ "panel content" }, "[fude] Panel")
			local source_win = vim.api.nvim_get_current_win()
			vim.api.nvim_win_set_buf(source_win, buf)

			config.state.active = true
			config.state.base_ref = "main"
			config.state.scope = "full_pr"

			preview.open_preview(source_win)

			assert.is_nil(config.state.preview_win)
			assert.is_nil(config.state.source_win)
			assert.are.equal(1, #vim.api.nvim_tabpage_list_wins(0))
		end)
	end)

	describe("on_buf_enter", function()
		it("does not rebuild the preview when re-entering the same buffer", function()
			local _, source_win = open_for_buffer({ "line 1", "line 2" }, "source.lua")
			local preview_win = config.state.preview_win
			assert.is_not_nil(preview_win)

			-- Simulate the user opening folds (zR) in diff mode
			vim.wo[source_win].foldlevel = 1

			vim.api.nvim_set_current_win(source_win)
			preview.on_buf_enter()

			assert.are.equal(preview_win, config.state.preview_win, "Preview window should be reused")
			assert.is_true(vim.api.nvim_win_is_valid(preview_win))
			assert.are.equal(1, vim.wo[source_win].foldlevel, "User fold state should be preserved")
		end)

		it("rebuilds the preview when the source window switches to another buffer", function()
			local _, source_win = open_for_buffer({ "line 1", "line 2" }, "source.lua")
			local first_preview_win = config.state.preview_win

			local other_buf = create_file_buf({ "other 1" }, "other.lua")
			vim.api.nvim_win_set_buf(source_win, other_buf)
			vim.api.nvim_set_current_win(source_win)
			preview.on_buf_enter()

			assert.are.equal(other_buf, config.state.preview_source_buf)
			assert.are_not.equal(first_preview_win, config.state.preview_win, "Preview should be rebuilt")
			assert.is_false(vim.api.nvim_win_is_valid(first_preview_win))
			assert.is_true(vim.api.nvim_win_is_valid(config.state.preview_win))
		end)

		it("reopens the preview when the preview window was closed", function()
			local _, source_win = open_for_buffer({ "line 1", "line 2" }, "source.lua")
			local first_preview_win = config.state.preview_win
			vim.api.nvim_win_close(first_preview_win, true)

			vim.api.nvim_set_current_win(source_win)
			preview.on_buf_enter()

			assert.is_not_nil(config.state.preview_win)
			assert.is_true(vim.api.nvim_win_is_valid(config.state.preview_win))
		end)
	end)

	describe("close_preview", function()
		it("clears preview_source_buf", function()
			open_for_buffer({ "line 1" }, "source.lua")
			assert.is_not_nil(config.state.preview_source_buf)

			preview.close_preview()

			assert.is_nil(config.state.preview_source_buf)
		end)

		it("closes preview window and clears state", function()
			local buf = create_file_buf({ "line 1", "line 2" }, "source.lua")
			local source_win = vim.api.nvim_get_current_win()
			vim.api.nvim_win_set_buf(source_win, buf)

			config.state.active = true
			config.state.base_ref = "main"
			config.state.scope = "full_pr"

			preview.open_preview(source_win)
			local preview_win = config.state.preview_win
			assert.is_not_nil(preview_win)

			preview.close_preview()

			assert.is_nil(config.state.preview_win)
			assert.is_nil(config.state.preview_buf)
			assert.is_false(vim.api.nvim_win_is_valid(preview_win))
		end)

		it("disables diff mode on source window", function()
			local buf = create_file_buf({ "line 1", "line 2" }, "source.lua")
			local source_win = vim.api.nvim_get_current_win()
			vim.api.nvim_win_set_buf(source_win, buf)

			config.state.active = true
			config.state.base_ref = "main"
			config.state.scope = "full_pr"

			preview.open_preview(source_win)
			assert.is_true(vim.wo[source_win].diff)

			preview.close_preview()

			assert.is_false(vim.wo[source_win].diff)
		end)

		describe("diff_provider", function()
			local calls, notified

			--- A provider that opens the base buffer in a split, as a diff viewer
			--- plugin would, and records every call. It leaves focus in its own
			--- window so the tests can check that fude moves it back.
			local function make_provider(overrides)
				local provider = {
					open = function(ctx)
						table.insert(calls, { kind = "open", ctx = ctx })
						vim.api.nvim_set_current_win(ctx.source_win)
						vim.cmd("noautocmd vsplit")
						local win = vim.api.nvim_get_current_win()
						vim.api.nvim_win_set_buf(win, ctx.base_buf)
						return { preview_win = win, source_win = ctx.source_win, tag = "view" }
					end,
					close = function(view)
						table.insert(calls, { kind = "close", view = view })
						if type(view) == "table" and view.preview_win and vim.api.nvim_win_is_valid(view.preview_win) then
							vim.api.nvim_win_close(view.preview_win, true)
						end
					end,
				}
				return vim.tbl_extend("force", provider, overrides or {})
			end

			local function setup_provider(provider)
				config.setup({ diff_provider = provider })
			end

			before_each(function()
				calls = {}
				notified = {}
				helpers.mock(vim, "notify", function(msg, level)
					table.insert(notified, { msg = msg, level = level })
				end)
			end)

			it("passes the source window and the base buffer to open()", function()
				setup_provider(make_provider())
				local buf, source_win = open_for_buffer({ "current line 1" }, "source.lua")

				assert.are.equal(1, #calls)
				local ctx = calls[1].ctx
				assert.are.equal(source_win, ctx.source_win)
				assert.are.equal(buf, ctx.source_buf)
				assert.are.equal("source.lua", ctx.rel_path)
				assert.are.equal("source.lua", ctx.base_path)
				assert.are.same(
					{ "base line 1", "base line 2", "base line 3" },
					vim.api.nvim_buf_get_lines(ctx.base_buf, 0, -1, false)
				)
				assert.are.equal("nofile", vim.bo[ctx.base_buf].buftype)
				assert.is_false(vim.bo[ctx.base_buf].modifiable)
			end)

			it("stores the provider's windows, returns focus to the source window and skips :diffthis", function()
				setup_provider(make_provider())
				local buf, source_win = open_for_buffer({ "current line 1" }, "source.lua")
				local view = calls[1].ctx and config.state.preview_view.view

				assert.are.equal("view", view.tag)
				assert.are.equal(view.preview_win, config.state.preview_win)
				assert.are.equal(source_win, config.state.source_win)
				assert.are.equal(calls[1].ctx.base_buf, config.state.preview_buf)
				assert.are.equal(buf, config.state.preview_source_buf)
				assert.are.equal(source_win, vim.api.nvim_get_current_win())
				assert.is_false(vim.wo[source_win].diff)
				assert.is_false(vim.wo[config.state.preview_win].diff)
				assert.are.equal(0, #notified)
			end)

			it("closes the view through the provider and clears the state", function()
				setup_provider(make_provider())
				open_for_buffer({ "current line 1" }, "source.lua")
				local preview_win = config.state.preview_win

				preview.close_preview()

				assert.are.equal("close", calls[2].kind)
				assert.are.equal("view", calls[2].view.tag)
				assert.is_false(vim.api.nvim_win_is_valid(preview_win))
				assert.is_nil(config.state.preview_win)
				assert.is_nil(config.state.preview_buf)
				assert.is_nil(config.state.preview_view)
			end)

			it("closes through the provider that opened the view even after the option changed", function()
				local opened_with = make_provider()
				setup_provider(opened_with)
				open_for_buffer({ "current line 1" }, "source.lua")
				config.opts.diff_provider = nil

				preview.close_preview()

				assert.are.equal("close", calls[2].kind)
				assert.is_nil(config.state.preview_view)
			end)

			it("rebuilds through the provider when the source window switches to another buffer", function()
				setup_provider(make_provider())
				local _, source_win = open_for_buffer({ "line 1" }, "source.lua")
				local other = create_file_buf({ "other line" }, "other.lua")

				vim.api.nvim_win_set_buf(source_win, other)
				preview.on_buf_enter()

				assert.are.same({ "open", "close", "open" }, {
					calls[1].kind,
					calls[2].kind,
					calls[3].kind,
				})
				assert.are.equal(other, calls[3].ctx.source_buf)
				assert.are.equal(other, config.state.preview_source_buf)
			end)

			it("falls back to :diffthis with a WARN when open() throws", function()
				setup_provider(make_provider({
					open = function()
						error("viewer not installed")
					end,
				}))
				local _, source_win = open_for_buffer({ "current line 1" }, "source.lua")

				assert.is_nil(config.state.preview_view)
				assert.is_true(vim.api.nvim_win_is_valid(config.state.preview_win))
				assert.is_true(vim.wo[source_win].diff)
				assert.are.equal(1, #notified)
				assert.are.equal(vim.log.levels.WARN, notified[1].level)
				assert.is_truthy(notified[1].msg:find("viewer not installed", 1, true))
			end)

			it("lets the provider clean up and falls back when open() returns no usable window", function()
				setup_provider(make_provider({
					open = function(ctx)
						table.insert(calls, { kind = "open", ctx = ctx })
						return { preview_win = ctx.source_win, source_win = ctx.source_win }
					end,
				}))
				local _, source_win = open_for_buffer({ "current line 1" }, "source.lua")

				assert.are.equal("close", calls[2].kind)
				assert.is_nil(config.state.preview_view)
				assert.is_true(vim.wo[source_win].diff)
				-- The fallback still shows the base content in its own window.
				assert.are_not.equal(source_win, config.state.preview_win)
				assert.are.same(
					{ "base line 1", "base line 2", "base line 3" },
					vim.api.nvim_buf_get_lines(config.state.preview_buf, 0, -1, false)
				)
				assert.are.equal(vim.log.levels.WARN, notified[1].level)
			end)

			it("falls back with a WARN when the provider has no close function", function()
				setup_provider({ open = make_provider().open })
				local _, source_win = open_for_buffer({ "current line 1" }, "source.lua")

				assert.are.equal(0, #calls)
				assert.is_true(vim.wo[source_win].diff)
				assert.are.equal(vim.log.levels.WARN, notified[1].level)
			end)

			it("warns and still clears the state when close() throws", function()
				setup_provider(make_provider({
					close = function()
						error("boom")
					end,
				}))
				open_for_buffer({ "current line 1" }, "source.lua")

				preview.close_preview()

				assert.is_nil(config.state.preview_view)
				assert.is_nil(config.state.preview_win)
				assert.are.equal(vim.log.levels.WARN, notified[1].level)
				assert.is_truthy(notified[1].msg:find("boom", 1, true))
			end)
		end)
	end)
end)
