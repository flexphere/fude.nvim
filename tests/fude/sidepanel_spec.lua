local sidepanel = require("fude.ui.sidepanel")
local config = require("fude.config")

describe("file row layout", function()
	local tree = require("fude.ui.sidepanel.tree")
	local function render(mode, entries, width, current, opts)
		if mode == "flat" then
			return sidepanel.format_files_section(entries, width, nil, 0, current, opts)
		end
		local viewed = {}
		for _, entry in ipairs(entries) do
			if entry.viewed_icon and entry.viewed_icon ~= " " then
				viewed[entry.path] = "VIEWED"
			end
		end
		return sidepanel.format_files_section_tree(
			tree.flatten_tree(tree.build_tree(entries), viewed),
			#entries,
			width,
			0,
			current,
			opts
		)
	end
	local function find_line(lines, name)
		for index, line in ipairs(lines) do
			if line:find(name, 1, true) then
				return line, index
			end
		end
		error("Missing row: " .. name)
	end
	local function column(line, value)
		return vim.fn.strdisplaywidth(line:sub(1, assert(line:find(value, 1, true)) - 1))
	end

	for _, mode in ipairs({ "flat", "tree" }) do
		describe(mode, function()
			it("right-aligns diff counts after the name, including zeros and large counts", function()
				local entries = {
					{ path = "src/one.lua", additions = 12345, deletions = 678, status_icon = "~", viewed_icon = "✓" },
					{ path = "two.lua", additions = 1, deletions = 0, status_icon = "+" },
				}
				local lines = render(mode, entries, 48, "src/one.lua")
				local one = find_line(lines, "one.lua")
				local two = find_line(lines, "two.lua")
				assert.are.equal(48, vim.fn.strdisplaywidth(one))
				assert.are.equal(48, vim.fn.strdisplaywidth(two))
				assert.truthy(one:match("one%.lua%s+%+12345%s+%-678$"))
				assert.truthy(two:match("two%.lua%s+%+1%s+%-0$"))
				-- The ends of the additions columns agree despite different digit counts.
				assert.are.equal(column(one, "+12345") + 6, column(two, "+1") + 2)
			end)

			it("keeps current, viewed and status columns fixed across depths and wide signs", function()
				local entries = {
					{ path = "root.lua", status_icon = "~", viewed_icon = "完" },
					{ path = "deep/nested/leaf.lua", status_icon = "~", viewed_icon = "完" },
					{ path = "deep/other.lua", status_icon = "~", viewed_icon = " " },
				}
				local lines = render(mode, entries, 70, "deep/nested/leaf.lua", { viewed_icon = "完" })
				local root = find_line(lines, "root.lua")
				local leaf = find_line(lines, "leaf.lua")
				local other = find_line(lines, "other.lua")
				assert.are.equal(2, column(root, "完"))
				assert.are.equal(2, column(leaf, "完"))
				assert.are.equal(0, column(leaf, "▶"))
				assert.are.equal(5, column(root, "~"))
				assert.are.equal(5, column(leaf, "~"))
				assert.are.equal(5, column(other, "~"))
				if mode == "tree" then
					local directory = find_line(lines, "nested")
					assert.is_falsy(directory:find("完", 1, true))
					assert.is_falsy(find_line(lines, "deep"):find("完", 1, true))
				end
			end)

			it("aligns names with different icon widths and highlights the actual UTF-8 bytes", function()
				local entries = {
					{ path = "日本語.lua", file_icon = "界", file_icon_hl = "TestIcon", additions = 7, deletions = 2 },
					{ path = "other.lua", file_icon = "L", file_icon_hl = "TestIcon", additions = 0, deletions = 0 },
				}
				local lines, hls = render(mode, entries, 40, "日本語.lua")
				local japanese, line_index = find_line(lines, "日本語.lua")
				local other = find_line(lines, "other.lua")
				assert.are.equal(column(japanese, "日本語.lua"), column(other, "other.lua"))
				assert.are.equal(40, vim.fn.strdisplaywidth(japanese))
				local selected = {}
				for _, hl in ipairs(hls) do
					if hl[1] == line_index - 1 then
						selected[hl[4]] = japanese:sub(hl[2] + 1, hl[3])
					end
				end
				assert.are.equal("▶", selected.DiagnosticInfo)
				assert.are.equal("界", selected.TestIcon)
				assert.are.equal("+7", selected.DiffAdd)
				assert.are.equal("-2", selected.DiffDelete)
			end)

			it("truncates Japanese names without breaking UTF-8 or overwriting stats", function()
				local lines = render(mode, {
					{ path = "日本語のとても長い名前.lua", additions = 5, deletions = 0 },
				}, 20)
				local line = lines[3]
				assert.are.equal(20, vim.fn.strdisplaywidth(line))
				assert.truthy(line:find(mode == "tree" and "日本…" or "日本語…", 1, true))
				assert.truthy(line:match("%+5 %-0$"))
			end)

			it("keeps combining characters with their base when truncating", function()
				local lines = render(mode, { { path = "ééééééééé.lua" } }, 20)
				assert.truthy(lines[3]:find(mode == "tree" and "ééééé…" or "ééééééé…", 1, true))
				assert.are.equal(20, vim.fn.strdisplaywidth(lines[3]))
			end)

			it("keeps deep rows within very narrow widths and never emits partial counts", function()
				local entries = {
					{
						path = "a/b/c/d/e/f/leaf.lua",
						viewed_icon = "✓",
						file_icon = "界",
						additions = 123456,
						deletions = 987654,
					},
				}
				for _, width in ipairs({ 0, 1, 7, 20, 40 }) do
					local lines, hls = render(mode, entries, width, entries[1].path)
					for i = 3, #lines do
						assert.is_true(vim.fn.strdisplaywidth(lines[i]) <= width)
						assert.is_falsy(lines[i]:match("%+[0-9]+…"))
					end
					for _, hl in ipairs(hls) do
						if hl[1] >= 2 then
							assert.is_true(hl[2] >= 0 and hl[3] > hl[2] and hl[3] <= #lines[hl[1] + 1])
						end
					end
					if width == 20 then
						local row = lines[#lines]
						assert.truthy(row:find(mode == "tree" and "lea…" or "a/b/", 1, true))
						assert.is_falsy(row:find("+123456", 1, true))
					end
				end
			end)

			it("does not mutate file entries while formatting", function()
				local entries = { { path = "folder/file.lua", viewed_icon = "✓", additions = 1 } }
				local original = vim.deepcopy(entries)
				render(mode, entries, 20, entries[1].path)
				assert.are.same(original, entries)
			end)
		end)
	end

	it("renders a directory icon without a current-file marker or diff counts", function()
		local lines, hls = render("tree", {
			{ path = "src/one.lua", viewed_icon = "✓", additions = 1 },
		}, 40, "src/one.lua", { directory_icon = "D" })
		assert.are.equal("      ▾ D src (1)", lines[3])
		local directory_hls = {}
		for _, hl in ipairs(hls) do
			if hl[1] == 2 and hl[4] == "Directory" then
				table.insert(directory_hls, lines[3]:sub(hl[2] + 1, hl[3]))
			end
		end
		assert.are.same({ "▾", "D", "src" }, directory_hls)
	end)
end)

describe("build_help_lines", function()
	it("centers keys and aligns descriptions including the help close action", function()
		local lines = sidepanel.build_help_lines({
			{ action = "select", lhs = "<CR>", desc = "Select scope, toggle directory, or open file" },
			{ action = "toggle_reviewed", lhs = "<Tab>", desc = "Toggle reviewed/viewed" },
			{ action = "toggle_file_tree", lhs = "t", desc = "Toggle tree/flat file list" },
			{ action = "help", lhs = "?", desc = "Show panel keymaps" },
		}, "local")
		assert.are.same({
			"Side panel keymaps",
			"",
			"<CR>   Select scope, toggle directory, or open file",
			"<Tab>  Toggle commit reviewed / switch other scopes / toggle file viewed",
			"  t    Toggle tree/flat file list",
			"  ?    Show panel keymaps",
			"",
			"  q    Close this help",
			":help :FudeReviewPanel",
		}, lines)
	end)

	it("sizes the key column for long overrides and measures display cells", function()
		local lines = sidepanel.build_help_lines({
			{ action = "help", lhs = "<leader>?", desc = "Show panel keymaps" },
			{ action = "reload", lhs = "界", desc = "Reload review data" },
		}, "github")
		assert.are.equal("<leader>?  Show panel keymaps", lines[3])
		assert.are.equal("   界      Reload review data", lines[4])
		assert.are.equal("    q      Close this help", lines[6])
	end)
end)

describe("build_copy_choices", function()
	local function texts(choices)
		return vim.tbl_map(function(choice)
			return choice.text
		end, choices)
	end

	it("returns the file name, relative path, and absolute path of a nested file", function()
		local choices = sidepanel.build_copy_choices("lua/fude/ui/sidepanel.lua", "/repo")
		assert.are.same({ "sidepanel.lua", "lua/fude/ui/sidepanel.lua", "/repo/lua/fude/ui/sidepanel.lua" }, texts(choices))
	end)

	it("labels choices with snake_case keys and starts every value in the same column", function()
		local labels = vim.tbl_map(function(choice)
			return choice.label
		end, sidepanel.build_copy_choices("a.lua", "/repo"))
		assert.are.same({
			"filename:      a.lua",
			"relative_path: a.lua",
			"absolute_path: /repo/a.lua",
		}, labels)
	end)

	it("returns the path itself as the name of a top-level file", function()
		assert.are.same(
			{ "README.md", "README.md", "/repo/README.md" },
			texts(sidepanel.build_copy_choices("README.md", "/repo"))
		)
	end)

	it("uses the last component of a collapsed directory chain and drops a trailing slash of the root", function()
		assert.are.same({ "fude", "lua/fude", "/repo/lua/fude" }, texts(sidepanel.build_copy_choices("lua/fude", "/repo/")))
	end)
end)

describe("build_commit_copy_choices", function()
	it("returns the full hash, short hash, and title with values starting in one column", function()
		local choices = sidepanel.build_commit_copy_choices("abc1234def", "abc1234", "feat: add copy")
		assert.are.same(
			{ "abc1234def", "abc1234", "feat: add copy" },
			vim.tbl_map(function(choice)
				return choice.text
			end, choices)
		)
		assert.are.same(
			{
				"hash:           abc1234def",
				"short_hash:     abc1234",
				"commit_subject: feat: add copy",
			},
			vim.tbl_map(function(choice)
				return choice.label
			end, choices)
		)
	end)

	it("adds the full message, shown as its first line and line count when it spans several lines", function()
		local message = "feat: add copy\n\nbody line"
		local choices = sidepanel.build_commit_copy_choices("abc1234def", "abc1234", "feat: add copy", message)
		assert.are.equal(4, #choices)
		assert.are.equal(message, choices[4].text)
		assert.are.equal("commit_message: feat: add copy … (3 lines)", choices[4].label)
		assert.are.equal("hash:           abc1234def", choices[1].label)
	end)

	it("shows a single-line full message as is and omits a blank one", function()
		local choices = sidepanel.build_commit_copy_choices("abc1234def", "abc1234", "fix: one", "fix: one")
		assert.are.equal("commit_message: fix: one", choices[4].label)
		assert.are.equal(3, #sidepanel.build_commit_copy_choices("abc1234def", "abc1234", "fix: one", " \n"))
	end)

	it("derives the short hash from the SHA and omits the title when they are missing or empty", function()
		local choices = sidepanel.build_commit_copy_choices("0123456789abcdef", nil, "")
		assert.are.same(
			{ "0123456789abcdef", "0123456" },
			vim.tbl_map(function(choice)
				return choice.text
			end, choices)
		)
	end)
end)

describe("build_pr_copy_choices", function()
	it("lists the head branch, PR number, URL and title in that order", function()
		local choices = sidepanel.build_pr_copy_choices({
			head_branch = "feat/x",
			pr_number = 321,
			pr_url = "https://github.com/o/r/pull/321",
			pr_title = "feat: copy",
		})
		assert.are.same({
			{ kind = "head_branch", text = "feat/x" },
			{ kind = "pr_number", text = "321" },
			{ kind = "pr_url", text = "https://github.com/o/r/pull/321" },
			{ kind = "pr_title", text = "feat: copy" },
		}, choices)
	end)

	it("leaves out missing, empty and detached HEAD values", function()
		assert.are.same({}, sidepanel.build_pr_copy_choices({}))
		assert.are.same(
			{ { kind = "pr_number", text = "7" } },
			sidepanel.build_pr_copy_choices({ head_branch = "HEAD", pr_number = 7, pr_url = "", pr_title = vim.NIL })
		)
	end)

	it("offers only the branch for a local review", function()
		assert.are.same(
			{ { kind = "head_branch", text = "feat/x" } },
			sidepanel.build_pr_copy_choices({ head_branch = "feat/x" })
		)
	end)
end)

describe("merge_copy_choices", function()
	it("puts the entry's choices first and aligns every key", function()
		local choices = sidepanel.merge_copy_choices(
			sidepanel.build_copy_choices("a.lua", "/repo"),
			{ { kind = "pr_number", text = "1" } }
		)
		assert.are.same(
			{
				"filename:      a.lua",
				"relative_path: a.lua",
				"absolute_path: /repo/a.lua",
				"pr_number:     1",
			},
			vim.tbl_map(function(choice)
				return choice.label
			end, choices)
		)
	end)

	it("drops the head branch when the entry's branch has the same name", function()
		local choices = sidepanel.merge_copy_choices(
			{ { kind = "branch", text = "feat/x" } },
			{ { kind = "head_branch", text = "feat/x" }, { kind = "pr_number", text = "1" } }
		)
		assert.are.same(
			{ "branch", "pr_number" },
			vim.tbl_map(function(choice)
				return choice.kind
			end, choices)
		)
	end)

	it("keeps an equal text under a different key, such as a commit subject equal to the PR title", function()
		local choices = sidepanel.merge_copy_choices(
			{ { kind = "commit_subject", text = "feat: x" } },
			{ { kind = "pr_title", text = "feat: x" } }
		)
		assert.are.same(
			{ "commit_subject", "pr_title" },
			vim.tbl_map(function(choice)
				return choice.kind
			end, choices)
		)
	end)

	it("returns the PR choices alone when the entry has none, and nothing when both are empty", function()
		local choices = sidepanel.merge_copy_choices({}, { { kind = "pr_url", text = "u" } })
		assert.are.equal("pr_url: u", choices[1].label)
		assert.are.same({}, sidepanel.merge_copy_choices({}, {}))
	end)
end)

describe("format_scope_section", function()
	local scope_entries = {
		{
			is_current = true,
			is_full_pr = true,
			reviewed_icon = " ",
			reviewed_hl = "Comment",
			display_text = "Entire PR (main...feat/x)",
		},
		{
			is_current = false,
			is_full_pr = false,
			reviewed_icon = "✓",
			reviewed_hl = "DiagnosticOk",
			display_text = "[1/2] abc1234 feat: add feature (Alice)",
			sha = "abc1234567890",
		},
		{
			is_current = false,
			is_full_pr = false,
			reviewed_icon = " ",
			reviewed_hl = "Comment",
			display_text = "[2/2] def5678 fix: typo (Bob)",
			sha = "def5678901234",
		},
	}

	it("creates header and separator as first two lines", function()
		local lines = sidepanel.format_scope_section(scope_entries, 40)
		assert.are.equal(" Review Scope", lines[1])
		assert.truthy(lines[2]:find("─"))
	end)

	it("creates one line per scope entry after header", function()
		local lines, _, count = sidepanel.format_scope_section(scope_entries, 60)
		assert.are.equal(3, count)
		assert.are.equal(5, #lines) -- header + separator + 3 entries
	end)

	it("shows current scope marker for active entry", function()
		local lines = sidepanel.format_scope_section(scope_entries, 60)
		assert.truthy(lines[3]:find("▶"))
	end)

	it("shows space for non-current entries", function()
		local lines = sidepanel.format_scope_section(scope_entries, 60)
		-- Lines 4 and 5 should not have ▶
		assert.is_falsy(lines[4]:find("▶"))
		assert.is_falsy(lines[5]:find("▶"))
	end)

	it("includes reviewed icon in entry lines", function()
		local lines = sidepanel.format_scope_section(scope_entries, 60)
		-- Second scope entry (line 4) has ✓
		assert.truthy(lines[4]:find("✓"))
	end)

	it("includes display text in entry lines", function()
		local lines = sidepanel.format_scope_section(scope_entries, 80)
		assert.truthy(lines[3]:find("Entire PR"))
		assert.truthy(lines[4]:find("abc1234"))
		assert.truthy(lines[5]:find("def5678"))
	end)

	it("returns highlights for header", function()
		local _, hls = sidepanel.format_scope_section(scope_entries, 40)
		-- First highlight is the header Title
		assert.are.equal(0, hls[1][1])
		assert.are.equal("Title", hls[1][4])
	end)

	it("returns DiagnosticInfo highlight for current scope", function()
		local _, hls = sidepanel.format_scope_section(scope_entries, 60)
		local found = false
		for _, hl in ipairs(hls) do
			if hl[4] == "DiagnosticInfo" then
				found = true
				break
			end
		end
		assert.is_true(found)
	end)

	it("handles empty entries", function()
		local lines, hls, count = sidepanel.format_scope_section({}, 40)
		assert.are.equal(2, #lines) -- header + separator only
		assert.are.equal(0, count)
		assert.are.equal(1, #hls) -- just header highlight
	end)
end)

describe("format_files_section", function()
	local file_entries = {
		{
			path = "lua/fude/scope.lua",
			viewed_icon = "✓",
			viewed_hl = "DiagnosticOk",
			status_icon = "~",
			status_hl = "DiffChange",
			additions = 10,
			deletions = 5,
		},
		{
			path = "lua/fude/new.lua",
			viewed_icon = " ",
			viewed_hl = "Comment",
			status_icon = "+",
			status_hl = "DiffAdd",
			additions = 50,
			deletions = 0,
		},
	}

	it("creates header with viewed and total file count", function()
		local lines = sidepanel.format_files_section(file_entries, 40, nil, 1)
		assert.truthy(lines[1]:find("Files %(Reviewed: 1/2%)"))
	end)

	it("creates separator as second line", function()
		local lines = sidepanel.format_files_section(file_entries, 40, nil, 1)
		assert.truthy(lines[2]:find("─"))
	end)

	it("creates one line per file entry after header", function()
		local lines, _, count = sidepanel.format_files_section(file_entries, 60, nil, 1)
		assert.are.equal(2, count)
		assert.are.equal(4, #lines) -- header + separator + 2 entries
	end)

	it("shows viewed icon", function()
		local lines = sidepanel.format_files_section(file_entries, 60, nil, 1)
		assert.truthy(lines[3]:find("✓"))
	end)

	it("shows status icon", function()
		local lines = sidepanel.format_files_section(file_entries, 60, nil, 1)
		assert.truthy(lines[3]:find("~"))
		assert.truthy(lines[4]:find("%+"))
	end)

	it("shows additions and deletions", function()
		local lines = sidepanel.format_files_section(file_entries, 60, nil, 1)
		assert.truthy(lines[3]:find("+10"))
		assert.truthy(lines[3]:find("-5"))
	end)

	it("shows file path", function()
		local lines = sidepanel.format_files_section(file_entries, 80, nil, 1)
		assert.truthy(lines[3]:find("lua/fude/scope.lua"))
	end)

	it("applies format_path_fn", function()
		local fn = function(p)
			return p:match("[^/]+$")
		end
		local lines = sidepanel.format_files_section(file_entries, 80, fn, 1)
		assert.truthy(lines[3]:find("scope.lua"))
		assert.is_falsy(lines[3]:find("lua/fude/scope.lua"))
	end)

	it("uses identity when format_path_fn is nil", function()
		local lines = sidepanel.format_files_section(file_entries, 80, nil, 1)
		assert.truthy(lines[3]:find("lua/fude/scope.lua"))
	end)

	it("falls back to original path when format_path_fn returns nil", function()
		local fn = function()
			return nil
		end
		local lines = sidepanel.format_files_section(file_entries, 80, fn, 1)
		assert.truthy(lines[3]:find("lua/fude/scope.lua"))
	end)

	it("returns highlights for each file entry", function()
		local _, file_hls = sidepanel.format_files_section(file_entries, 60, nil, 1)
		-- header (1) + 4 highlights per file (viewed, status, adds, dels) × 2 files = 9
		assert.are.equal(9, #file_hls)
	end)

	it("handles empty entries", function()
		local lines, _, count = sidepanel.format_files_section({}, 40, nil, 0)
		assert.are.equal(2, #lines) -- header + separator
		assert.are.equal(0, count)
		assert.truthy(lines[1]:find("Files %(Reviewed: 0/0%)"))
	end)

	it("shows all-viewed count in header", function()
		local lines = sidepanel.format_files_section(file_entries, 40, nil, 2)
		assert.truthy(lines[1]:find("Files %(Reviewed: 2/2%)"))
	end)

	it("shows current file marker for matching path", function()
		local lines = sidepanel.format_files_section(file_entries, 80, nil, 1, "lua/fude/scope.lua")
		assert.truthy(lines[3]:find("▶"))
	end)

	it("does not show marker for non-current files", function()
		local lines = sidepanel.format_files_section(file_entries, 80, nil, 1, "lua/fude/scope.lua")
		assert.is_falsy(lines[4]:find("▶"))
	end)

	it("returns DiagnosticInfo highlight for current file", function()
		local _, hls = sidepanel.format_files_section(file_entries, 60, nil, 1, "lua/fude/scope.lua")
		local found = false
		for _, hl in ipairs(hls) do
			if hl[4] == "DiagnosticInfo" then
				found = true
				break
			end
		end
		assert.is_true(found)
	end)

	it("no marker when current_path is nil", function()
		local lines = sidepanel.format_files_section(file_entries, 80, nil, 1, nil)
		assert.is_falsy(lines[3]:find("▶"))
		assert.is_falsy(lines[4]:find("▶"))
	end)

	it("no marker when current_path does not match any file", function()
		local lines = sidepanel.format_files_section(file_entries, 80, nil, 1, "lua/fude/nonexistent.lua")
		assert.is_falsy(lines[3]:find("▶"))
		assert.is_falsy(lines[4]:find("▶"))
	end)

	it("does not render a file count", function()
		local lines = sidepanel.format_files_section({
			{ path = "a/b.md", additions = 1, deletions = 0, status_icon = "M", viewed_icon = " " },
		}, 40, nil, 0)
		assert.are.equal("    M a/b.md                       +1 -0", lines[3])
	end)
end)

describe("format_files_section_tree", function()
	it("does not mark an empty collapsed directory as done or undone", function()
		local lines = sidepanel.format_files_section_tree({
			{ type = "directory", name = "empty", depth = 0, collapsed = true, total_files = 0, viewed_files = 0 },
		}, 0, 40, 0)
		assert.are.equal("      ▸ empty", lines[3])
	end)

	local tree = require("fude.ui.sidepanel.tree")

	after_each(function()
		config.setup({})
	end)

	local function make_file_entry(path, opts)
		opts = opts or {}
		return {
			path = path,
			additions = opts.additions or 0,
			deletions = opts.deletions or 0,
			status_icon = opts.status_icon or "~",
			status_hl = "DiffChange",
			viewed_icon = opts.viewed_icon or " ",
			viewed_hl = "Comment",
		}
	end

	it("renders header with viewed and total file count", function()
		local file_entries = {
			make_file_entry("a/b.md"),
			make_file_entry("a/c.md"),
			make_file_entry("d.md"),
		}
		local root = tree.build_tree(file_entries)
		local entries = tree.flatten_tree(root, {})
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 40, 0)
		assert.are.equal(" Files (Reviewed: 0/3)", lines[1])
	end)

	it("renders directories as indented labels", function()
		local file_entries = { make_file_entry("a/b/c.md") }
		local root = tree.build_tree(file_entries)
		local entries = tree.flatten_tree(root, {})
		local lines = sidepanel.format_files_section_tree(entries, 1, 40, 0)
		assert.are.equal("      ▾ a (1)", lines[3])
		assert.are.equal("        ▾ b (1)", lines[4])
		assert.is_truthy(lines[5]:find("    "))
		assert.truthy(lines[5]:find("c.md"))
	end)

	it("does not render directory aggregate totals", function()
		local file_entries = {
			make_file_entry("a/b.md", { additions = 7, deletions = 2 }),
			make_file_entry("a/c.md", { additions = 3, deletions = 1 }),
		}
		local root = tree.build_tree(file_entries)
		local entries = tree.flatten_tree(root, {})
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 40, 0)

		-- Neither the summed +10 -3 nor a per-file +/- appears on the directory row.
		assert.is_falsy(lines[3]:find("+", 1, true))
		assert.is_falsy(lines[3]:find("-", 1, true))
		assert.is_falsy(lines[3]:find("10", 1, true))
	end)

	it("omits even a configured viewed sign for fully viewed directories", function()
		config.setup({ signs = { viewed = "●" } })
		local file_entries = {
			make_file_entry("a/b.md"),
			make_file_entry("a/c.md"),
		}
		local root = tree.build_tree(file_entries)
		local entries = tree.flatten_tree(root, { ["a/b.md"] = "VIEWED", ["a/c.md"] = "VIEWED" })
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 40, 2, nil, {
			viewed_icon = config.opts.signs.viewed,
		})

		assert.are.equal("      ▾ a (2)", lines[3])
	end)

	it("keeps flat row diff columns on file entries", function()
		local file_entries = { make_file_entry("a/foo.md", { additions = 7, deletions = 2 }) }
		local root = tree.build_tree(file_entries)
		local entries = tree.flatten_tree(root, {})
		local lines = sidepanel.format_files_section_tree(entries, 1, 40, 0)
		assert.truthy(lines[4]:find("~"))
		assert.truthy(lines[4]:find("%+7"))
		assert.truthy(lines[4]:find("%-2"))
		assert.truthy(lines[4]:find("foo.md"))
	end)

	it("returns rendered tree-entry count", function()
		local file_entries = {
			make_file_entry("a/b.md"),
			make_file_entry("c.md"),
		}
		local root = tree.build_tree(file_entries)
		local entries = tree.flatten_tree(root, {})
		local _, _, count = sidepanel.format_files_section_tree(entries, #file_entries, 40, 0)
		assert.are.equal(3, count)
	end)

	it("shows viewed count in header", function()
		local file_entries = {
			make_file_entry("a/b.md"),
			make_file_entry("a/c.md"),
		}
		local root = tree.build_tree(file_entries)
		local entries = tree.flatten_tree(root, {})
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 40, 1)
		assert.are.equal(" Files (Reviewed: 1/2)", lines[1])
	end)

	it("shows current file marker for matching file in tree", function()
		local file_entries = {
			make_file_entry("a/b.md"),
			make_file_entry("a/c.md"),
		}
		local root = tree.build_tree(file_entries)
		local entries = tree.flatten_tree(root, {})
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 40, 0, "a/b.md")
		local found_marker = false
		local found_no_marker = false
		for i = 3, #lines do
			if lines[i]:find("b.md") and lines[i]:find("▶") then
				found_marker = true
			end
			if lines[i]:find("c.md") and not lines[i]:find("▶") then
				found_no_marker = true
			end
		end
		assert.is_true(found_marker)
		assert.is_true(found_no_marker)
	end)

	it("does not show marker on directory entries", function()
		local file_entries = {
			make_file_entry("a/b.md"),
		}
		local root = tree.build_tree(file_entries)
		local entries = tree.flatten_tree(root, {})
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 40, 0, "a/b.md")
		-- Line 3 is the directory "a", should not have ▶
		assert.is_falsy(lines[3]:find("▶"))
	end)

	it("no marker when current_path is nil", function()
		local file_entries = {
			make_file_entry("a/b.md"),
		}
		local root = tree.build_tree(file_entries)
		local entries = tree.flatten_tree(root, {})
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 40, 0, nil)
		for i = 3, #lines do
			assert.is_falsy(lines[i]:find("▶"))
		end
	end)

	it("renders the file count after an expanded directory name", function()
		local file_entries = { make_file_entry("a/b.md"), make_file_entry("a/c.md") }
		local entries = tree.flatten_tree(tree.build_tree(file_entries), {})
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 40, 0)
		assert.are.equal("      ▾ a (2)", lines[3])
	end)

	it("renders the file count after a collapsed directory name", function()
		local file_entries = { make_file_entry("a/b.md"), make_file_entry("a/c.md") }
		local entries = tree.flatten_tree(tree.build_tree(file_entries), {}, { a = true })
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 40, 0)
		assert.are.equal(3, #lines)
		assert.truthy(lines[3]:find("▸", 1, true))
		assert.are.equal(" a (2)", lines[3]:sub(-#" a (2)"))
	end)

	it("counts files in nested directories", function()
		local file_entries = { make_file_entry("a/x.md"), make_file_entry("a/b/c.md"), make_file_entry("a/b/d.md") }
		local entries = tree.flatten_tree(tree.build_tree(file_entries), {})
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 40, 0)
		local a_line, b_line
		for i, entry in ipairs(entries) do
			if entry.type == "directory" and entry.path == "a" then
				a_line = lines[i + 2]
			elseif entry.type == "directory" and entry.path == "a/b" then
				b_line = lines[i + 2]
			end
		end
		assert.are.equal(" a (3)", a_line:sub(-#" a (3)"))
		assert.are.equal(" b (2)", b_line:sub(-#" b (2)"))
	end)

	it("renders one count after a collapsed singleton chain", function()
		local file_entries = { make_file_entry("lua/fude/a.lua"), make_file_entry("lua/fude/b.lua") }
		local root = tree.collapse_singleton_chains(tree.build_tree(file_entries))
		local entries = tree.flatten_tree(root, {})
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 40, 0)
		assert.are.equal("      ▾ lua/fude (2)", lines[3])
	end)

	it("highlights the directory file count with Comment", function()
		local file_entries = { make_file_entry("a/b.md"), make_file_entry("a/c.md") }
		local entries = tree.flatten_tree(tree.build_tree(file_entries), {})
		local lines, hls = sidepanel.format_files_section_tree(entries, #file_entries, 40, 0)
		assert.are.equal("      ▾ a (2)", lines[3])
		local function has(expected)
			for _, hl in ipairs(hls) do
				if vim.deep_equal(hl, expected) then
					return true
				end
			end
			return false
		end
		assert.is_true(has({ 2, 12, 15, "Comment" }))
		assert.is_true(has({ 2, 10, 11, "Directory" }))
	end)

	it("keeps the file count when a long directory name is truncated", function()
		local dir = string.rep("d", 40)
		local file_entries = { make_file_entry(dir .. "/x.md") }
		local entries = tree.flatten_tree(tree.build_tree(file_entries), {})
		local lines = sidepanel.format_files_section_tree(entries, #file_entries, 30, 0)
		local line = lines[3]
		assert.are.equal("(1)", line:sub(-3))
		assert.truthy(line:find("…", 1, true))
		assert.is_true(vim.fn.strdisplaywidth(line) <= 30)
	end)

	it("drops the whole file count instead of the directory name on narrow rows", function()
		for _, case in ipairs({
			{ path = "a/b/c/directory", width = 20, depth = 3 },
			{ path = "directory", width = 14, depth = 0 },
		}) do
			local file_entries = {}
			for i = 1, 12 do
				table.insert(file_entries, make_file_entry(case.path .. "/f" .. i .. ".md"))
			end
			local entries = tree.flatten_tree(tree.build_tree(file_entries), {})
			local lines = sidepanel.format_files_section_tree(entries, #file_entries, case.width, 0, nil, {
				directory_icon = "D",
			})
			local line
			for i, entry in ipairs(entries) do
				if entry.type == "directory" and entry.path == case.path then
					assert.are.equal(case.depth, entry.depth)
					line = lines[i + 2]
				end
			end
			-- The icon is followed by the start of the name (or its truncated form).
			assert.truthy(line:find("D d", 1, true))
			assert.is_falsy(line:find("(", 1, true))
			assert.is_true(vim.fn.strdisplaywidth(line) <= case.width)
		end
	end)
end)

describe("sidepanel tree mode", function()
	local helpers = require("tests.helpers")

	before_each(function()
		config.setup({ sidepanel = { file_tree = "tree" } })
		config.state.active = true
		config.state.pr_number = 1
		config.state.base_ref = "main"
		config.state.head_ref = "feat/test"
		config.state.changed_files = {
			{ path = "a/b.md", status = "modified", additions = 1, deletions = 0 },
			{ path = "a/c.md", status = "modified", additions = 2, deletions = 0 },
		}
		config.state.pr_commits = {}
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
		config.setup({})
	end)

	it("keeps the directory file count after collapsing", function()
		sidepanel.open()
		local panel = config.state.sidepanel
		assert.are.equal("tree", panel.file_tree_mode)

		local function find_dir_row()
			for i, line in ipairs(vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)) do
				if line:sub(-#" a (2)") == " a (2)" then
					return i, line
				end
			end
		end
		local row, line = find_dir_row()
		assert.is_not_nil(row)
		assert.truthy(line:find("▾", 1, true))

		local select
		for _, map in ipairs(vim.api.nvim_buf_get_keymap(panel.buf, "n")) do
			if map.lhs == vim.api.nvim_replace_termcodes("<CR>", true, true, true) or map.lhs == "<CR>" then
				select = map.callback
			end
		end
		assert.is_not_nil(select)
		vim.api.nvim_set_current_win(panel.win)
		vim.api.nvim_win_set_cursor(panel.win, { row, 0 })
		select()

		local lines = vim.api.nvim_buf_get_lines(panel.buf, 0, -1, false)
		assert.truthy(lines[row]:find("▸", 1, true))
		assert.are.equal(" a (2)", lines[row]:sub(-#" a (2)"))
	end)
end)

describe("build_sidepanel_content", function()
	it("combines scope and file sections with blank separator", function()
		local scope_lines = { "Header S", "---", "Entry S1" }
		local scope_hls = { { 0, 0, -1, "Title" } }
		local file_lines = { "Header F", "---", "Entry F1" }
		local file_hls = { { 0, 0, -1, "Title" } }

		local lines, hls, section_map =
			sidepanel.build_sidepanel_content(scope_lines, scope_hls, 1, file_lines, file_hls, 1)

		-- 3 scope + 1 blank + 3 files = 7 lines
		assert.are.equal(7, #lines)
		assert.are.equal("", lines[4]) -- blank separator
		assert.are.equal("Header F", lines[5])

		-- scope_hls line 0 stays at 0, file_hls line 0 is offset to 4
		assert.are.equal(0, hls[1][1])
		assert.are.equal(4, hls[2][1])

		-- Section map
		assert.are.equal(2, section_map.scope_start) -- 0-indexed
		assert.are.equal(2, section_map.scope_end)
		assert.are.equal(6, section_map.files_start) -- 4 (blank+header offset) + 2
		assert.are.equal(6, section_map.files_end)
	end)

	it("handles multiple entries in each section", function()
		local scope_lines = { "H", "---", "S1", "S2", "S3" }
		local scope_hls = {}
		local file_lines = { "H", "---", "F1", "F2" }
		local file_hls = {}

		local lines, _, section_map = sidepanel.build_sidepanel_content(scope_lines, scope_hls, 3, file_lines, file_hls, 2)

		-- 5 scope + 1 blank + 4 files = 10 lines
		assert.are.equal(10, #lines)
		assert.are.equal(2, section_map.scope_start)
		assert.are.equal(4, section_map.scope_end)
		assert.are.equal(8, section_map.files_start)
		assert.are.equal(9, section_map.files_end)
	end)

	it("handles empty scope section", function()
		local scope_lines = { "H", "---" }
		local file_lines = { "H", "---", "F1" }

		local lines, _, section_map = sidepanel.build_sidepanel_content(scope_lines, {}, 0, file_lines, {}, 1)

		assert.are.equal(6, #lines)
		-- scope_end < scope_start means no entries
		assert.are.equal(2, section_map.scope_start)
		assert.are.equal(1, section_map.scope_end)
	end)

	it("handles empty files section", function()
		local scope_lines = { "H", "---", "S1" }
		local file_lines = { "H", "---" }

		local lines, _, section_map = sidepanel.build_sidepanel_content(scope_lines, {}, 1, file_lines, {}, 0)

		assert.are.equal(6, #lines)
		assert.are.equal(2, section_map.scope_start)
		assert.are.equal(2, section_map.scope_end)
		-- files_end < files_start means no entries
		assert.are.equal(6, section_map.files_start)
		assert.are.equal(5, section_map.files_end)
	end)
end)

describe("resolve_entry_at_cursor", function()
	-- Scenario: scope has 3 entries, files has 2 entries
	-- Lines (0-indexed):
	-- 0: scope header
	-- 1: scope separator
	-- 2: scope entry 1
	-- 3: scope entry 2
	-- 4: scope entry 3
	-- 5: blank
	-- 6: files header
	-- 7: files separator
	-- 8: file entry 1
	-- 9: file entry 2
	local section_map = {
		scope_start = 2,
		scope_end = 4,
		files_start = 8,
		files_end = 9,
	}

	it("returns scope entry for cursor on scope lines", function()
		local result = sidepanel.resolve_entry_at_cursor(3, section_map) -- 1-based line 3 = 0-indexed 2
		assert.are.same({ type = "scope", index = 1 }, result)

		result = sidepanel.resolve_entry_at_cursor(4, section_map) -- 0-indexed 3
		assert.are.same({ type = "scope", index = 2 }, result)

		result = sidepanel.resolve_entry_at_cursor(5, section_map) -- 0-indexed 4
		assert.are.same({ type = "scope", index = 3 }, result)
	end)

	it("returns file entry for cursor on file lines", function()
		local result = sidepanel.resolve_entry_at_cursor(9, section_map) -- 0-indexed 8
		assert.are.same({ type = "file", index = 1 }, result)

		result = sidepanel.resolve_entry_at_cursor(10, section_map) -- 0-indexed 9
		assert.are.same({ type = "file", index = 2 }, result)
	end)

	it("returns nil for header lines", function()
		assert.is_nil(sidepanel.resolve_entry_at_cursor(1, section_map)) -- scope header
		assert.is_nil(sidepanel.resolve_entry_at_cursor(2, section_map)) -- scope separator
		assert.is_nil(sidepanel.resolve_entry_at_cursor(7, section_map)) -- files header
		assert.is_nil(sidepanel.resolve_entry_at_cursor(8, section_map)) -- files separator
	end)

	it("returns nil for blank separator line", function()
		assert.is_nil(sidepanel.resolve_entry_at_cursor(6, section_map)) -- blank line
	end)

	it("returns nil for line beyond content", function()
		assert.is_nil(sidepanel.resolve_entry_at_cursor(11, section_map))
		assert.is_nil(sidepanel.resolve_entry_at_cursor(100, section_map))
	end)

	it("returns nil for line 0 (out of range)", function()
		assert.is_nil(sidepanel.resolve_entry_at_cursor(0, section_map))
	end)
end)

describe("find_first_file_entry", function()
	it("returns the first flat entry", function()
		local file_entries = {
			{ path = "a.lua", filename = "/repo/a.lua" },
			{ path = "b.lua", filename = "/repo/b.lua" },
		}
		local entry = sidepanel.find_first_file_entry(file_entries, nil)
		assert.are.equal("/repo/a.lua", entry.filename)
	end)

	it("returns nil for empty flat entries", function()
		assert.is_nil(sidepanel.find_first_file_entry({}, nil))
	end)

	it("returns nil when flat entries are nil", function()
		assert.is_nil(sidepanel.find_first_file_entry(nil, nil))
	end)

	it("skips a removed file at the top of the flat list", function()
		local file_entries = {
			{ path = "gone.lua", filename = "/repo/gone.lua", status = "removed" },
			{ path = "b.lua", filename = "/repo/b.lua", status = "modified" },
		}
		local entry = sidepanel.find_first_file_entry(file_entries, nil)
		assert.are.equal("/repo/b.lua", entry.filename)
	end)

	it("returns nil when every flat entry is removed", function()
		local file_entries = {
			{ path = "gone.lua", filename = "/repo/gone.lua", status = "removed" },
		}
		assert.is_nil(sidepanel.find_first_file_entry(file_entries, nil))
	end)

	it("skips leading directory rows in tree mode", function()
		local tree_entries = {
			{ type = "directory", path = "lua" },
			{ type = "directory", path = "lua/fude" },
			{ type = "file", path = "lua/fude/a.lua", file = { path = "lua/fude/a.lua", filename = "/repo/lua/fude/a.lua" } },
			{ type = "file", path = "lua/fude/b.lua", file = { path = "lua/fude/b.lua", filename = "/repo/lua/fude/b.lua" } },
		}
		local entry = sidepanel.find_first_file_entry({}, tree_entries)
		assert.are.equal("/repo/lua/fude/a.lua", entry.filename)
	end)

	it("skips a removed file at the top of the tree", function()
		local tree_entries = {
			{
				type = "file",
				path = "gone.lua",
				file = { path = "gone.lua", filename = "/repo/gone.lua", status = "removed" },
			},
			{ type = "file", path = "b.lua", file = { path = "b.lua", filename = "/repo/b.lua", status = "modified" } },
		}
		local entry = sidepanel.find_first_file_entry({}, tree_entries)
		assert.are.equal("/repo/b.lua", entry.filename)
	end)

	it("returns nil when tree mode has only directory rows", function()
		local tree_entries = {
			{ type = "directory", path = "lua" },
		}
		assert.is_nil(sidepanel.find_first_file_entry({}, tree_entries))
	end)

	it("prefers tree entries over flat entries when both are given", function()
		local file_entries = { { path = "flat.lua", filename = "/repo/flat.lua" } }
		local tree_entries = {
			{ type = "file", path = "tree.lua", file = { path = "tree.lua", filename = "/repo/tree.lua" } },
		}
		local entry = sidepanel.find_first_file_entry(file_entries, tree_entries)
		assert.are.equal("/repo/tree.lua", entry.filename)
	end)
end)

describe("selectable line navigation", function()
	-- Same layout as the resolve_entry_at_cursor scenario:
	-- 3 scope entries (1-based lines 3-5), 2 file entries (lines 9-10),
	-- everything else is header/separator/blank.
	local section_map = {
		scope_start = 2,
		scope_end = 4,
		files_start = 8,
		files_end = 9,
	}

	describe("build_selectable_lines", function()
		it("lists scope and file entry lines only (flat mode)", function()
			assert.are.same({ 3, 4, 5, 9, 10 }, sidepanel.build_selectable_lines(section_map))
		end)

		it("includes the commit message rows between scope and files", function()
			local map =
				{ scope_start = 2, scope_end = 3, message_start = 7, message_end = 8, files_start = 12, files_end = 12 }
			assert.are.same({ 3, 4, 8, 9, 13 }, sidepanel.build_selectable_lines(map))
		end)

		it("handles empty sections", function()
			local empty_map = { scope_start = 2, scope_end = 1, files_start = 5, files_end = 4 }
			assert.are.same({}, sidepanel.build_selectable_lines(empty_map))
		end)
	end)

	describe("find_adjacent_selectable_line", function()
		local lines = { 3, 4, 5, 9, 10 }

		it("jumps from a header line to the first entry below", function()
			assert.are.equal(3, sidepanel.find_adjacent_selectable_line(1, lines, 1))
		end)

		it("moves to the next entry within a section", function()
			assert.are.equal(4, sidepanel.find_adjacent_selectable_line(3, lines, 1))
		end)

		it("skips the section boundary going down", function()
			assert.are.equal(9, sidepanel.find_adjacent_selectable_line(5, lines, 1))
		end)

		it("skips the section boundary going up", function()
			assert.are.equal(5, sidepanel.find_adjacent_selectable_line(9, lines, -1))
		end)

		it("returns nil at the bottom edge", function()
			assert.is_nil(sidepanel.find_adjacent_selectable_line(10, lines, 1))
		end)

		it("returns nil at the top edge", function()
			assert.is_nil(sidepanel.find_adjacent_selectable_line(3, lines, -1))
		end)

		it("returns nil when there are no selectable lines", function()
			assert.is_nil(sidepanel.find_adjacent_selectable_line(1, {}, 1))
		end)

		it("moves count entries in one call", function()
			assert.are.equal(4, sidepanel.find_adjacent_selectable_line(1, lines, 1, 2))
			assert.are.equal(5, sidepanel.find_adjacent_selectable_line(10, lines, -1, 2))
		end)

		it("clamps a count past the edge to the last entry that way", function()
			assert.are.equal(10, sidepanel.find_adjacent_selectable_line(1, lines, 1, 9999))
			assert.are.equal(3, sidepanel.find_adjacent_selectable_line(10, lines, -1, 9999))
		end)
	end)
end)

describe("find_pr_commit_message", function()
	local commits = {
		{ sha = "aaa", commit = { message = "first\n\nbody" } },
		{ sha = "bbb", commit = { message = vim.NIL } },
		{ sha = "ccc", commit = vim.NIL },
	}

	it("returns the full message of the matching commit", function()
		assert.are.equal("first\n\nbody", sidepanel.find_pr_commit_message(commits, "aaa"))
	end)

	it("returns nil for an unknown sha, JSON null fields, or missing input", function()
		assert.is_nil(sidepanel.find_pr_commit_message(commits, "zzz"))
		assert.is_nil(sidepanel.find_pr_commit_message(commits, "bbb"))
		assert.is_nil(sidepanel.find_pr_commit_message(commits, "ccc"))
		assert.is_nil(sidepanel.find_pr_commit_message(nil, "aaa"))
		assert.is_nil(sidepanel.find_pr_commit_message(commits, nil))
	end)
end)

describe("format_commit_message_section", function()
	local function message_of(count)
		local rows = { "subject", "" }
		for i = 1, count - 2 do
			table.insert(rows, "body " .. i)
		end
		return table.concat(rows, "\n")
	end

	it("shows a short message whole, without a hint", function()
		local lines, hls, foldable = sidepanel.format_commit_message_section("subject\r\n\r\nbody", 20, 8, false, "m")
		assert.same({ " Commit Message", string.rep("─", 20), " subject", " ", " body" }, lines)
		assert.same({ { 0, 0, -1, "Title" } }, hls)
		assert.is_false(foldable)
	end)

	it("folds rows past max_lines into a hint naming the toggle key", function()
		local lines, hls, foldable = sidepanel.format_commit_message_section(message_of(5), 30, 3, false, "m")
		assert.same({ " subject", " ", " body 1" }, { lines[3], lines[4], lines[5] })
		assert.are.equal(" … 2 more lines (m: expand)", lines[6])
		assert.are.equal(6, #lines)
		assert.same({ 5, 0, -1, "Comment" }, hls[2])
		assert.is_true(foldable)
		assert.are.equal(
			" … 1 more line",
			select(1, sidepanel.format_commit_message_section(message_of(4), 20, 3, false, nil))[6]
		)
	end)

	it("shows every row when expanded, with a collapse hint only when a key is mapped", function()
		local lines, _, foldable = sidepanel.format_commit_message_section(message_of(5), 20, 3, true, "m")
		assert.are.equal(" body 3", lines[7])
		assert.are.equal(" (m: collapse)", lines[8])
		assert.is_true(foldable)
		local unmapped = sidepanel.format_commit_message_section(message_of(5), 20, 3, true, nil)
		assert.are.equal(7, #unmapped)
	end)

	it("wraps long lines at spaces and counts wrapped rows against max_lines", function()
		local lines, _, foldable =
			sidepanel.format_commit_message_section("aaa bbb ccc ddd\nxxxxxxxxxxxx", 9, 8, false, "m")
		assert.same({ " aaa bbb", " ccc ddd", " xxxxxxxx", " xxxx" }, { lines[3], lines[4], lines[5], lines[6] })
		for i = 3, #lines do
			assert.is_true(vim.fn.strdisplaywidth(lines[i]) <= 9)
		end
		assert.is_false(foldable)
		local _, _, folded = sidepanel.format_commit_message_section("aaa bbb ccc ddd", 9, 1, false, "m")
		assert.is_true(folded)
	end)

	it("does not start a row with the space a full row broke at", function()
		local lines = sidepanel.format_commit_message_section("abcdefgh klm", 9, 8, false, "m")
		assert.same({ " abcdefgh", " klm" }, { lines[3], lines[4] })
	end)

	it("keeps a row that ends exactly at a word boundary whole", function()
		local lines = sidepanel.format_commit_message_section("aa bb cc", 6, 8, false, "m")
		assert.same({ " aa bb", " cc" }, { lines[3], lines[4] })
	end)

	it("wraps the hint in a narrow panel so the toggle key stays visible", function()
		local lines, hls = sidepanel.format_commit_message_section(message_of(5), 20, 3, false, "m")
		assert.same({ " … 2 more lines (m:", " expand)" }, { lines[6], lines[7] })
		assert.same({ { 5, 0, -1, "Comment" }, { 6, 0, -1, "Comment" } }, { hls[2], hls[3] })
	end)

	it("falls back to 8 rows for an invalid max_lines", function()
		local lines = sidepanel.format_commit_message_section(message_of(10), 30, "x", false, "m")
		assert.are.equal(" … 2 more lines (m: expand)", lines[11])
		local one = sidepanel.format_commit_message_section(message_of(3), 20, 0, false, nil)
		assert.are.equal(" … 2 more lines", one[4])
	end)
end)

describe("calculate_restored_cursor_row", function()
	local old_map = { files_entry_offset = 6 }
	local new_map = { files_entry_offset = 18 }

	it("moves a cursor in the Files section by the height change above it", function()
		assert.are.equal(21, sidepanel.calculate_restored_cursor_row(9, old_map, new_map, 30))
		assert.are.equal(9, sidepanel.calculate_restored_cursor_row(21, new_map, old_map, 30))
	end)

	it("keeps a cursor inside a collapsing message on the message's last row", function()
		local expanded = { message_start = 6, message_end = 20, files_entry_offset = 24 }
		local collapsed = { message_start = 6, message_end = 9, files_entry_offset = 13 }
		assert.are.equal(10, sidepanel.calculate_restored_cursor_row(21, expanded, collapsed, 30))
		assert.are.equal(8, sidepanel.calculate_restored_cursor_row(8, expanded, collapsed, 30))
	end)

	it("keeps a cursor above the Files section on its row", function()
		assert.are.equal(3, sidepanel.calculate_restored_cursor_row(3, old_map, new_map, 30))
	end)

	it("clamps to the buffer and keeps the row without both section maps", function()
		assert.are.equal(30, sidepanel.calculate_restored_cursor_row(40, nil, new_map, 30))
		assert.are.equal(5, sidepanel.calculate_restored_cursor_row(5, old_map, nil, 30))
	end)
end)

describe("build_sidepanel_content with a commit message section", function()
	it("places the message between scope and files and shifts the files section", function()
		local lines, hls, section_map = sidepanel.build_sidepanel_content(
			{ "Header S", "---", "Entry S1" },
			{ { 0, 0, -1, "Title" } },
			1,
			{ "Header F", "---", "Entry F1" },
			{ { 0, 0, -1, "Title" } },
			1,
			{ lines = { "Header M", "---", "message" }, highlights = { { 0, 0, -1, "Title" } } }
		)
		assert.same(
			{ "Header S", "---", "Entry S1", "", "Header M", "---", "message", "", "Header F", "---", "Entry F1" },
			lines
		)
		assert.same({ 0, 4, 8 }, { hls[1][1], hls[2][1], hls[3][1] })
		assert.are.equal(2, section_map.scope_start)
		assert.same({ 6, 6 }, { section_map.message_start, section_map.message_end })
		assert.are.equal(10, section_map.files_start)
		assert.are.equal(10, section_map.files_end)
	end)
end)

describe("build_split_config", function()
	it("sizes left/right panels by width and fixes the width", function()
		for position, split in pairs({ left = "left", right = "right" }) do
			local result = sidepanel.build_split_config(position, 50, 30)
			assert.same({ split = split, win = -1, width = 50 }, result.win_config)
			assert.are.equal("winfixwidth", result.fix_option)
		end
	end)

	it("sizes top/bottom panels by height and fixes the height", function()
		for position, split in pairs({ top = "above", bottom = "below" }) do
			local result = sidepanel.build_split_config(position, 50, 30)
			assert.same({ split = split, win = -1, height = 30 }, result.win_config)
			assert.are.equal("winfixheight", result.fix_option)
		end
	end)

	it("falls back to a left panel for nil or unknown positions", function()
		assert.same({ split = "left", win = -1, width = 40 }, sidepanel.build_split_config(nil).win_config)
		assert.same({ split = "left", win = -1, width = 40 }, sidepanel.build_split_config("center").win_config)
	end)

	it("applies defaults and minimum sizes", function()
		assert.are.equal(15, sidepanel.build_split_config("bottom").win_config.height)
		assert.are.equal(5, sidepanel.build_split_config("bottom", nil, 1).win_config.height)
		assert.are.equal(20, sidepanel.build_split_config("left", 5).win_config.width)
	end)

	it("caps top/bottom heights at max_height, below the minimum too", function()
		assert.are.equal(20, sidepanel.build_split_config("bottom", nil, 20, 24).win_config.height)
		assert.are.equal(6, sidepanel.build_split_config("top", nil, 20, 6).win_config.height)
		assert.are.equal(3, sidepanel.build_split_config("bottom", nil, 15, 3).win_config.height)
		assert.are.equal(1, sidepanel.build_split_config("bottom", nil, 15, 0).win_config.height)
		assert.are.equal(50, sidepanel.build_split_config("left", 50, 20, 3).win_config.width)
	end)
end)

describe("build_scope_url", function()
	local pr_url = "https://github.com/o/r/pull/1"
	local function scope(entry)
		return { type = "scope", entry = entry }
	end

	it("opens the PR on the Entire PR row", function()
		assert.are.equal(pr_url, sidepanel.build_scope_url(scope({ is_full_pr = true }), pr_url, "github"))
	end)

	it("opens the commit inside the PR on a commit row, without a doubled slash", function()
		local entry = scope({ is_full_pr = false, sha = "abc123" })
		assert.are.equal(pr_url .. "/commits/abc123", sidepanel.build_scope_url(entry, pr_url, "github"))
		assert.are.equal(pr_url .. "/commits/abc123", sidepanel.build_scope_url(entry, pr_url .. "/", "github"))
	end)

	it("refuses local review scopes", function()
		local got, reason = sidepanel.build_scope_url(scope({ sha = "abc123", local_scope = "commit" }), pr_url, "local")
		assert.is_nil(got)
		assert.are.equal("Local review scopes are not on GitHub", reason)
	end)

	it("refuses without a PR URL", function()
		assert.are.same(
			{ nil, "No PR URL to open" },
			{ sidepanel.build_scope_url(scope({ is_full_pr = true }), nil, "github") }
		)
	end)

	it("refuses file rows, no entry, and a scope row without a sha", function()
		local reason = "No commit under cursor"
		assert.are.same({ nil, reason }, { sidepanel.build_scope_url({ type = "file", entry = {} }, pr_url, "github") })
		assert.are.same({ nil, reason }, { sidepanel.build_scope_url(nil, pr_url, "github") })
		assert.are.same({ nil, reason }, { sidepanel.build_scope_url(scope({ is_full_pr = false }), pr_url, "github") })
	end)
end)

describe("format_comment_count", function()
	it("joins the icon and the count", function()
		assert.are.equal("C 3", sidepanel.format_comment_count(3, "C"))
	end)

	it("shows the bare number with an empty icon", function()
		assert.are.equal("3", sidepanel.format_comment_count(3, ""))
	end)

	it("returns nil without comments or with the counts turned off", function()
		assert.is_nil(sidepanel.format_comment_count(0, "C"))
		assert.is_nil(sidepanel.format_comment_count(nil, "C"))
		assert.is_nil(sidepanel.format_comment_count(3, false))
		assert.is_nil(sidepanel.format_comment_count(3, nil))
	end)
end)

describe("file row comment counts", function()
	local tree = require("fude.ui.sidepanel.tree")
	local OPTS = { comment_icon = "C" }

	local function entry(path, count, extra)
		local e = { path = path, additions = 1, deletions = 2, status_icon = "~", viewed_icon = " " }
		e.comment_count = count
		for k, v in pairs(extra or {}) do
			e[k] = v
		end
		return e
	end
	local function find_line(lines, name)
		for _, line in ipairs(lines) do
			if line:find(name, 1, true) then
				return line
			end
		end
		error("Missing row: " .. name)
	end

	it("puts the count before the diff counts, right-aligned in one column", function()
		local entries = { entry("one.lua", 3), entry("two.lua", 12), entry("three.lua", 0) }
		local lines = sidepanel.format_files_section(entries, 48, nil, 0, nil, OPTS)

		local one, two, three = find_line(lines, "one.lua"), find_line(lines, "two.lua"), find_line(lines, "three.lua")
		assert.truthy(one:match("one%.lua%s+C 3 %+1 %-2$"))
		assert.truthy(two:match("two%.lua%s+C 12 %+1 %-2$"))
		assert.truthy(three:match("three%.lua%s+%+1 %-2$"))
		-- Every row keeps the same width, so the diff counts stay aligned.
		for _, line in ipairs({ one, two, three }) do
			assert.are.equal(48, vim.fn.strdisplaywidth(line))
		end
	end)

	it("highlights the count with the entry's comment highlight", function()
		local entries = { entry("one.lua", 1, { comment_hl = "DiagnosticHint" }) }
		local lines, hls = sidepanel.format_files_section(entries, 48, nil, 0, nil, OPTS)
		local line = find_line(lines, "one.lua")
		local start = line:find("C 1", 1, true) - 1

		local found = false
		for _, hl in ipairs(hls) do
			if hl[2] == start and hl[3] == start + 3 and hl[4] == "DiagnosticHint" then
				found = true
			end
		end
		assert.is_true(found)
	end)

	it("leaves the rows unchanged when no file has a comment", function()
		local entries = { entry("one.lua", 0) }
		local with = sidepanel.format_files_section(entries, 48, nil, 0, nil, OPTS)
		local without = sidepanel.format_files_section(entries, 48, nil, 0, nil, {})
		assert.are.same(without, with)
	end)

	it("hides the counts when comment_icon is false", function()
		local lines = sidepanel.format_files_section({ entry("one.lua", 3) }, 48, nil, 0, nil, { comment_icon = false })
		assert.is_nil(find_line(lines, "one.lua"):find("3 +", 1, true))
	end)

	it("drops the count before the name runs out of cells on a narrow panel", function()
		local lines = sidepanel.format_files_section({ entry("one.lua", 3) }, 18, nil, 0, nil, OPTS)
		local line = find_line(lines, "one")
		assert.is_nil(line:find("C 3", 1, true))
		assert.truthy(line:match("%+1 %-2$"))
	end)

	it("drops the count together with the diff counts when those no longer fit", function()
		-- 16 cells fit "C 3" beside 4 name cells but not "+1000 -20": the count goes first.
		local lines = sidepanel.format_files_section(
			{ entry("one.lua", 3, { additions = 1000, deletions = 20 }) },
			16,
			nil,
			0,
			nil,
			OPTS
		)
		local line = find_line(lines, "one")
		assert.is_nil(line:find("C 3", 1, true))
		assert.is_nil(line:find("+1000", 1, true))
	end)

	it("shows a collapsed directory's total and none on an expanded one", function()
		local entries = { entry("dir/a.lua", 2), entry("dir/b.lua", 1, { pending_comment_count = 1 }) }
		local root = tree.build_tree(entries)

		local collapsed = sidepanel.format_files_section_tree(
			tree.flatten_tree(root, {}, { dir = true }),
			#entries,
			48,
			0,
			nil,
			vim.tbl_extend("force", OPTS, { all_file_entries = entries })
		)
		local dir_line = find_line(collapsed, "dir")
		assert.truthy(dir_line:match("C 3%s+$") or dir_line:match("C 3$"))

		local expanded = sidepanel.format_files_section_tree(
			tree.flatten_tree(root, {}),
			#entries,
			48,
			0,
			nil,
			vim.tbl_extend("force", OPTS, { all_file_entries = entries })
		)
		assert.is_nil(find_line(expanded, "▾"):find("C ", 1, true))
		assert.truthy(find_line(expanded, "a.lua"):match("C 2 %+1 %-2$"))
	end)

	it("lines the collapsed directory's count up with the files' counts", function()
		local entries = { entry("dir/a.lua", 2), entry("z.lua", 1) }
		local lines = sidepanel.format_files_section_tree(
			tree.flatten_tree(tree.build_tree(entries), {}, { dir = true }),
			#entries,
			48,
			0,
			nil,
			vim.tbl_extend("force", OPTS, { all_file_entries = entries })
		)
		local dir_line, file_line = find_line(lines, "dir"), find_line(lines, "z.lua")
		local function end_of(line, text)
			local s = line:find(text, 1, true)
			return vim.fn.strdisplaywidth(line:sub(1, s - 1)) + #text
		end
		assert.are.equal(end_of(file_line, "C 1"), end_of(dir_line, "C 2"))
	end)
end)
