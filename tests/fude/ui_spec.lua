local ui = require("fude.ui")
local format = require("fude.ui.format")

describe("normalize_newlines", function()
	it("converts CRLF to LF", function()
		assert.are.equal("a\nb", format.normalize_newlines("a\r\nb"))
	end)

	it("converts standalone CR to LF", function()
		assert.are.equal("a\nb", format.normalize_newlines("a\rb"))
	end)

	it("leaves LF-only strings unchanged", function()
		assert.are.equal("a\nb\nc", format.normalize_newlines("a\nb\nc"))
	end)

	it("handles nil input", function()
		assert.are.equal("", format.normalize_newlines(nil))
	end)

	it("handles empty string", function()
		assert.are.equal("", format.normalize_newlines(""))
	end)

	it("handles mixed line endings", function()
		assert.are.equal("a\nb\nc\nd", format.normalize_newlines("a\r\nb\rc\nd"))
	end)
end)

describe("calculate_float_dimensions", function()
	it("calculates centered dimensions at 50%", function()
		local dim = ui.calculate_float_dimensions(200, 50, 50, 50)
		assert.are.equal(100, dim.width)
		assert.are.equal(25, dim.height)
		assert.are.equal(12, dim.row)
		assert.are.equal(50, dim.col)
	end)

	it("calculates full screen at 100%", function()
		local dim = ui.calculate_float_dimensions(200, 50, 100, 100)
		assert.are.equal(200, dim.width)
		assert.are.equal(50, dim.height)
		assert.are.equal(0, dim.row)
		assert.are.equal(0, dim.col)
	end)

	it("floors fractional values", function()
		local dim = ui.calculate_float_dimensions(101, 51, 50, 50)
		assert.are.equal(50, dim.width)
		assert.are.equal(25, dim.height)
		assert.are.equal(13, dim.row)
		assert.are.equal(25, dim.col)
	end)

	it("handles small percentages", function()
		local dim = ui.calculate_float_dimensions(200, 50, 10, 10)
		assert.are.equal(20, dim.width)
		assert.are.equal(5, dim.height)
		assert.are.equal(22, dim.row)
		assert.are.equal(90, dim.col)
	end)
end)

describe("build_comments_float_title", function()
	it("returns plain title when no comment is resolved", function()
		local comments = { { id = 1 }, { id = 2 } }
		assert.are.equal(" Comments (2) ", ui.build_comments_float_title(comments, nil))
	end)

	it("returns plain title when only some comments are resolved", function()
		local comments = { { id = 1, is_resolved = true }, { id = 2 } }
		assert.are.equal(" Comments (2) ", ui.build_comments_float_title(comments, nil))
	end)

	it("appends resolved label when every comment is resolved", function()
		local comments = { { id = 1, is_resolved = true }, { id = 2, is_resolved = true } }
		assert.are.equal(" Comments (2) [resolved] ", ui.build_comments_float_title(comments, nil))
	end)

	it("uses custom label from resolved_opts", function()
		local comments = { { id = 1, is_resolved = true } }
		assert.are.equal(" Comments (1) [DONE] ", ui.build_comments_float_title(comments, { label = "[DONE]" }))
	end)

	it("returns plain title for empty comments", function()
		assert.are.equal(" Comments (0) ", ui.build_comments_float_title({}, nil))
	end)
end)

describe("format_comments_for_display", function()
	local identity = function(s)
		return s or ""
	end

	it("formats a single comment", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "looks good" },
		}
		local result = ui.format_comments_for_display(comments, identity)
		assert.are.equal("@alice  2024-01-01", result.lines[1])
		assert.are.equal("looks good", result.lines[2])
		assert.are.equal(1, #result.hl_ranges)
		assert.are.equal(0, result.hl_ranges[1].line)
	end)

	it("extends the separator to the given width", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "first" },
			{ user = { login = "bob" }, created_at = "2024-01-02", body = "second" },
		}
		local result = ui.format_comments_for_display(comments, identity, 95)
		assert.are.equal(string.rep("-", 95), result.lines[4])
	end)

	it("adds separator between multiple comments", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "first" },
			{ user = { login = "bob" }, created_at = "2024-01-02", body = "second" },
		}
		local result = ui.format_comments_for_display(comments, identity)
		-- alice header, body, empty, separator, empty, bob header, body
		assert.are.equal(7, #result.lines)
		assert.are.equal(string.rep("-", 40), result.lines[4])
		assert.are.equal(2, #result.hl_ranges)
	end)

	it("uses 'unknown' for missing user", function()
		local comments = {
			{ user = nil, created_at = "2024-01-01", body = "test" },
		}
		local result = ui.format_comments_for_display(comments, identity)
		assert.truthy(result.lines[1]:find("unknown"))
	end)

	it("handles nil body", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = nil },
		}
		local result = ui.format_comments_for_display(comments, identity)
		assert.are.equal(2, #result.lines) -- header + empty body line
	end)

	it("splits multiline body", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "line1\nline2\nline3" },
		}
		local result = ui.format_comments_for_display(comments, identity)
		assert.are.equal("line1", result.lines[2])
		assert.are.equal("line2", result.lines[3])
		assert.are.equal("line3", result.lines[4])
	end)

	it("strips CRLF from body", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "line1\r\nline2\r\nline3" },
		}
		local result = ui.format_comments_for_display(comments, identity)
		assert.are.equal("line1", result.lines[2])
		assert.are.equal("line2", result.lines[3])
		assert.are.equal("line3", result.lines[4])
		for _, line in ipairs(result.lines) do
			assert.is_nil(line:find("\r"), "Line should not contain CR")
		end
	end)

	it("applies format_date_fn", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01T00:00:00Z", body = "test" },
		}
		local result = ui.format_comments_for_display(comments, function()
			return "FORMATTED"
		end)
		assert.truthy(result.lines[1]:find("FORMATTED"))
	end)

	it("returns comment_ranges for single comment", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "hello" },
		}
		local result = ui.format_comments_for_display(comments, identity)
		assert.are.equal(1, #result.comment_ranges)
		assert.are.equal(0, result.comment_ranges[1].start_line)
		assert.are.equal(1, result.comment_ranges[1].end_line)
		assert.are.equal(1, result.comment_ranges[1].index)
	end)

	it("returns comment_ranges for multiple comments", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "first" },
			{ user = { login = "bob" }, created_at = "2024-01-02", body = "second" },
		}
		local result = ui.format_comments_for_display(comments, identity)
		assert.are.equal(2, #result.comment_ranges)
		-- First comment: header (0) + body (1)
		assert.are.equal(0, result.comment_ranges[1].start_line)
		assert.are.equal(1, result.comment_ranges[1].end_line)
		assert.are.equal(1, result.comment_ranges[1].index)
		-- Second comment: after separator (empty + --- + empty = lines 2,3,4), header (5) + body (6)
		assert.are.equal(5, result.comment_ranges[2].start_line)
		assert.are.equal(6, result.comment_ranges[2].end_line)
		assert.are.equal(2, result.comment_ranges[2].index)
	end)

	it("returns comment_ranges for multiline body", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "line1\nline2\nline3" },
		}
		local result = ui.format_comments_for_display(comments, identity)
		assert.are.equal(1, #result.comment_ranges)
		assert.are.equal(0, result.comment_ranges[1].start_line)
		assert.are.equal(3, result.comment_ranges[1].end_line) -- header + 3 body lines
	end)
end)

describe("format_check_status", function()
	it("returns check mark for SUCCESS", function()
		local symbol, hl = ui.format_check_status({ status = "COMPLETED", conclusion = "SUCCESS" })
		assert.are.equal("✓", symbol)
		assert.are.equal("DiagnosticOk", hl)
	end)

	it("returns x for FAILURE", function()
		local symbol, hl = ui.format_check_status({ status = "COMPLETED", conclusion = "FAILURE" })
		assert.are.equal("✗", symbol)
		assert.are.equal("DiagnosticError", hl)
	end)

	it("returns x for TIMED_OUT", function()
		local symbol, hl = ui.format_check_status({ status = "COMPLETED", conclusion = "TIMED_OUT" })
		assert.are.equal("✗", symbol)
		assert.are.equal("DiagnosticError", hl)
	end)

	it("returns x for STARTUP_FAILURE", function()
		local symbol, hl = ui.format_check_status({ status = "COMPLETED", conclusion = "STARTUP_FAILURE" })
		assert.are.equal("✗", symbol)
		assert.are.equal("DiagnosticError", hl)
	end)

	it("returns dash for NEUTRAL", function()
		local symbol, hl = ui.format_check_status({ status = "COMPLETED", conclusion = "NEUTRAL" })
		assert.are.equal("-", symbol)
		assert.are.equal("Comment", hl)
	end)

	it("returns dash for SKIPPED", function()
		local symbol, hl = ui.format_check_status({ status = "COMPLETED", conclusion = "SKIPPED" })
		assert.are.equal("-", symbol)
		assert.are.equal("Comment", hl)
	end)

	it("returns bang for CANCELLED", function()
		local symbol, hl = ui.format_check_status({ status = "COMPLETED", conclusion = "CANCELLED" })
		assert.are.equal("!", symbol)
		assert.are.equal("DiagnosticWarn", hl)
	end)

	it("returns bang for ACTION_REQUIRED", function()
		local symbol, hl = ui.format_check_status({ status = "COMPLETED", conclusion = "ACTION_REQUIRED" })
		assert.are.equal("!", symbol)
		assert.are.equal("DiagnosticWarn", hl)
	end)

	it("returns circle for IN_PROGRESS", function()
		local symbol, hl = ui.format_check_status({ status = "IN_PROGRESS" })
		assert.are.equal("●", symbol)
		assert.are.equal("DiagnosticWarn", hl)
	end)

	it("returns circle for QUEUED", function()
		local symbol, hl = ui.format_check_status({ status = "QUEUED" })
		assert.are.equal("●", symbol)
		assert.are.equal("DiagnosticWarn", hl)
	end)

	it("returns circle for PENDING", function()
		local symbol, hl = ui.format_check_status({ status = "PENDING" })
		assert.are.equal("●", symbol)
		assert.are.equal("DiagnosticWarn", hl)
	end)

	it("returns question mark for unknown conclusion", function()
		local symbol, hl = ui.format_check_status({ status = "COMPLETED", conclusion = "SOMETHING_NEW" })
		assert.are.equal("?", symbol)
		assert.are.equal("Comment", hl)
	end)

	-- StatusContext (commit status API) tests
	it("returns check mark for StatusContext SUCCESS", function()
		local symbol, hl = ui.format_check_status({ context = "ci/check", state = "SUCCESS" })
		assert.are.equal("✓", symbol)
		assert.are.equal("DiagnosticOk", hl)
	end)

	it("returns x for StatusContext FAILURE", function()
		local symbol, hl = ui.format_check_status({ context = "ci/check", state = "FAILURE" })
		assert.are.equal("✗", symbol)
		assert.are.equal("DiagnosticError", hl)
	end)

	it("returns x for StatusContext ERROR", function()
		local symbol, hl = ui.format_check_status({ context = "ci/check", state = "ERROR" })
		assert.are.equal("✗", symbol)
		assert.are.equal("DiagnosticError", hl)
	end)

	it("returns circle for StatusContext PENDING", function()
		local symbol, hl = ui.format_check_status({ context = "ci/check", state = "PENDING" })
		assert.are.equal("●", symbol)
		assert.are.equal("DiagnosticWarn", hl)
	end)
end)

describe("normalize_check", function()
	it("passes through CheckRun status and conclusion", function()
		local status, conclusion = ui.normalize_check({ status = "COMPLETED", conclusion = "SUCCESS" })
		assert.are.equal("COMPLETED", status)
		assert.are.equal("SUCCESS", conclusion)
	end)

	it("normalizes StatusContext SUCCESS", function()
		local status, conclusion = ui.normalize_check({ context = "ci/check", state = "SUCCESS" })
		assert.are.equal("COMPLETED", status)
		assert.are.equal("SUCCESS", conclusion)
	end)

	it("normalizes StatusContext FAILURE", function()
		local status, conclusion = ui.normalize_check({ context = "ci/check", state = "FAILURE" })
		assert.are.equal("COMPLETED", status)
		assert.are.equal("FAILURE", conclusion)
	end)

	it("normalizes StatusContext ERROR to FAILURE", function()
		local status, conclusion = ui.normalize_check({ context = "ci/check", state = "ERROR" })
		assert.are.equal("COMPLETED", status)
		assert.are.equal("FAILURE", conclusion)
	end)

	it("normalizes StatusContext PENDING", function()
		local status, conclusion = ui.normalize_check({ context = "ci/check", state = "PENDING" })
		assert.are.equal("PENDING", status)
		assert.are.equal("", conclusion)
	end)

	it("normalizes StatusContext EXPECTED to PENDING", function()
		local status, conclusion = ui.normalize_check({ context = "ci/check", state = "EXPECTED" })
		assert.are.equal("PENDING", status)
		assert.are.equal("", conclusion)
	end)

	it("returns empty strings for unknown object", function()
		local status, conclusion = ui.normalize_check({})
		assert.are.equal("", status)
		assert.are.equal("", conclusion)
	end)

	it("prefers status/conclusion over state when both present", function()
		local status, conclusion = ui.normalize_check({ status = "COMPLETED", conclusion = "SUCCESS", state = "FAILURE" })
		assert.are.equal("COMPLETED", status)
		assert.are.equal("SUCCESS", conclusion)
	end)
end)

describe("deduplicate_checks", function()
	it("keeps latest entry for duplicate names", function()
		local checks = {
			{ name = "lint", status = "COMPLETED", conclusion = "FAILURE" },
			{ name = "test", status = "COMPLETED", conclusion = "SUCCESS" },
			{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS" },
		}
		local result = ui.deduplicate_checks(checks)
		assert.are.equal(2, #result)
		-- lint should be the latest (SUCCESS), test stays
		local lint_found = false
		for _, check in ipairs(result) do
			if check.name == "lint" then
				assert.are.equal("SUCCESS", check.conclusion)
				lint_found = true
			end
		end
		assert.is_true(lint_found)
	end)

	it("preserves order of first appearance", function()
		local checks = {
			{ name = "build", status = "COMPLETED", conclusion = "SUCCESS" },
			{ name = "lint", status = "COMPLETED", conclusion = "FAILURE" },
			{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS" },
		}
		local result = ui.deduplicate_checks(checks)
		assert.are.equal("build", result[1].name)
		assert.are.equal("lint", result[2].name)
	end)

	it("returns empty table for empty input", function()
		assert.are.equal(0, #ui.deduplicate_checks({}))
	end)

	it("handles checks with no duplicates", function()
		local checks = {
			{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS" },
			{ name = "test", status = "COMPLETED", conclusion = "SUCCESS" },
		}
		local result = ui.deduplicate_checks(checks)
		assert.are.equal(2, #result)
	end)

	it("uses context field for StatusContext type", function()
		local checks = {
			{ context = "ci/check", status = "COMPLETED", conclusion = "FAILURE" },
			{ context = "ci/check", status = "COMPLETED", conclusion = "SUCCESS" },
		}
		local result = ui.deduplicate_checks(checks)
		assert.are.equal(1, #result)
		assert.are.equal("SUCCESS", result[1].conclusion)
	end)
end)

describe("build_checks_summary", function()
	it("returns correct count for all success", function()
		local checks = {
			{ status = "COMPLETED", conclusion = "SUCCESS", name = "lint" },
			{ status = "COMPLETED", conclusion = "SUCCESS", name = "test" },
		}
		assert.are.equal("2/2 passed", ui.build_checks_summary(checks))
	end)

	it("returns correct count for mixed results", function()
		local checks = {
			{ status = "COMPLETED", conclusion = "SUCCESS", name = "lint" },
			{ status = "COMPLETED", conclusion = "FAILURE", name = "test" },
			{ status = "COMPLETED", conclusion = "SUCCESS", name = "build" },
		}
		assert.are.equal("2/3 passed", ui.build_checks_summary(checks))
	end)

	it("returns correct count for all failures", function()
		local checks = {
			{ status = "COMPLETED", conclusion = "FAILURE", name = "lint" },
		}
		assert.are.equal("0/1 passed", ui.build_checks_summary(checks))
	end)

	it("counts NEUTRAL and SKIPPED as passed", function()
		local checks = {
			{ status = "COMPLETED", conclusion = "SUCCESS", name = "lint" },
			{ status = "COMPLETED", conclusion = "SKIPPED", name = "optional" },
			{ status = "COMPLETED", conclusion = "NEUTRAL", name = "info" },
		}
		assert.are.equal("3/3 passed", ui.build_checks_summary(checks))
	end)

	it("handles in-progress checks", function()
		local checks = {
			{ status = "COMPLETED", conclusion = "SUCCESS", name = "lint" },
			{ status = "IN_PROGRESS", name = "test" },
		}
		assert.are.equal("1/2 passed", ui.build_checks_summary(checks))
	end)

	it("returns empty string for empty list", function()
		assert.are.equal("", ui.build_checks_summary({}))
	end)

	it("counts StatusContext SUCCESS as passed", function()
		local checks = {
			{ context = "ci/check", state = "SUCCESS" },
			{ context = "ci/build", state = "FAILURE" },
		}
		assert.are.equal("1/2 passed", ui.build_checks_summary(checks))
	end)
end)

describe("sort_checks", function()
	it("sorts failures before successes", function()
		local checks = {
			{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS" },
			{ name = "test", status = "COMPLETED", conclusion = "FAILURE" },
		}
		local result = ui.sort_checks(checks)
		assert.are.equal("test", result[1].name)
		assert.are.equal("lint", result[2].name)
	end)

	it("sorts by priority: failure > cancelled > skipped > in_progress > success", function()
		local checks = {
			{ name = "e-success", status = "COMPLETED", conclusion = "SUCCESS" },
			{ name = "d-pending", status = "IN_PROGRESS" },
			{ name = "c-skipped", status = "COMPLETED", conclusion = "SKIPPED" },
			{ name = "b-cancelled", status = "COMPLETED", conclusion = "CANCELLED" },
			{ name = "a-failure", status = "COMPLETED", conclusion = "FAILURE" },
		}
		local result = ui.sort_checks(checks)
		assert.are.equal("a-failure", result[1].name)
		assert.are.equal("b-cancelled", result[2].name)
		assert.are.equal("c-skipped", result[3].name)
		assert.are.equal("d-pending", result[4].name)
		assert.are.equal("e-success", result[5].name)
	end)

	it("sorts alphabetically within the same priority", function()
		local checks = {
			{ name = "zebra", status = "COMPLETED", conclusion = "FAILURE" },
			{ name = "alpha", status = "COMPLETED", conclusion = "FAILURE" },
			{ name = "middle", status = "COMPLETED", conclusion = "FAILURE" },
		}
		local result = ui.sort_checks(checks)
		assert.are.equal("alpha", result[1].name)
		assert.are.equal("middle", result[2].name)
		assert.are.equal("zebra", result[3].name)
	end)

	it("does not modify the original table", function()
		local checks = {
			{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS" },
			{ name = "test", status = "COMPLETED", conclusion = "FAILURE" },
		}
		ui.sort_checks(checks)
		assert.are.equal("lint", checks[1].name)
		assert.are.equal("test", checks[2].name)
	end)

	it("returns empty table for empty input", function()
		assert.are.equal(0, #ui.sort_checks({}))
	end)

	it("groups TIMED_OUT and STARTUP_FAILURE with failures", function()
		local checks = {
			{ name = "success", status = "COMPLETED", conclusion = "SUCCESS" },
			{ name = "startup", status = "COMPLETED", conclusion = "STARTUP_FAILURE" },
			{ name = "timeout", status = "COMPLETED", conclusion = "TIMED_OUT" },
		}
		local result = ui.sort_checks(checks)
		assert.are.equal("startup", result[1].name)
		assert.are.equal("timeout", result[2].name)
		assert.are.equal("success", result[3].name)
	end)

	it("groups NEUTRAL with SKIPPED", function()
		local checks = {
			{ name = "success", status = "COMPLETED", conclusion = "SUCCESS" },
			{ name = "neutral", status = "COMPLETED", conclusion = "NEUTRAL" },
			{ name = "skipped", status = "COMPLETED", conclusion = "SKIPPED" },
		}
		local result = ui.sort_checks(checks)
		assert.are.equal("neutral", result[1].name)
		assert.are.equal("skipped", result[2].name)
		assert.are.equal("success", result[3].name)
	end)

	it("groups QUEUED and PENDING with IN_PROGRESS", function()
		local checks = {
			{ name = "success", status = "COMPLETED", conclusion = "SUCCESS" },
			{ name = "queued", status = "QUEUED" },
			{ name = "pending", status = "PENDING" },
			{ name = "progress", status = "IN_PROGRESS" },
		}
		local result = ui.sort_checks(checks)
		assert.are.equal("pending", result[1].name)
		assert.are.equal("progress", result[2].name)
		assert.are.equal("queued", result[3].name)
		assert.are.equal("success", result[4].name)
	end)

	it("places unknown conclusions last", function()
		local checks = {
			{ name = "unknown", status = "COMPLETED", conclusion = "SOMETHING_NEW" },
			{ name = "success", status = "COMPLETED", conclusion = "SUCCESS" },
			{ name = "failure", status = "COMPLETED", conclusion = "FAILURE" },
		}
		local result = ui.sort_checks(checks)
		assert.are.equal("failure", result[1].name)
		assert.are.equal("success", result[2].name)
		assert.are.equal("unknown", result[3].name)
	end)

	it("sorts StatusContext checks alongside CheckRun checks", function()
		local checks = {
			{ name = "action-success", status = "COMPLETED", conclusion = "SUCCESS" },
			{ context = "status-failure", state = "FAILURE" },
			{ context = "status-success", state = "SUCCESS" },
			{ name = "action-failure", status = "COMPLETED", conclusion = "FAILURE" },
		}
		local result = ui.sort_checks(checks)
		assert.are.equal("action-failure", result[1].name or result[1].context)
		assert.are.equal("status-failure", result[2].name or result[2].context)
		assert.are.equal("action-success", result[3].name or result[3].context)
		assert.are.equal("status-success", result[4].name or result[4].context)
	end)
end)

describe("calculate_overview_layout", function()
	it("calculates correct split dimensions", function()
		local layout = ui.calculate_overview_layout(200, 50, 80, 80, 30)
		-- total_width = 160, inner = 156, right = 46, left = 110
		assert.are.equal(110, layout.left.width)
		assert.are.equal(46, layout.right.width)
		assert.are.equal(layout.left.height, layout.right.height)
		assert.are.equal(layout.left.row, layout.right.row)
	end)

	it("positions right pane after left pane", function()
		local layout = ui.calculate_overview_layout(200, 50, 80, 80, 30)
		-- right col = left col + left width + 2 (for left window borders)
		assert.are.equal(layout.left.col + layout.left.width + 2, layout.right.col)
	end)

	it("enforces minimum right width of 15", function()
		-- Very small right_pct that would result in < 15
		local layout = ui.calculate_overview_layout(100, 50, 50, 50, 1)
		assert.are.equal(15, layout.right.width)
	end)

	it("enforces minimum left width of 20 when right_pct is very large", function()
		local layout = ui.calculate_overview_layout(100, 50, 50, 50, 99)
		assert.is_true(layout.left.width >= 20)
		assert.is_true(layout.right.width >= 15)
	end)

	it("clamps total_width to ensure minimum inner space", function()
		-- Very small screen or pct_w that would make inner < 35
		local layout = ui.calculate_overview_layout(40, 50, 10, 50, 30)
		assert.is_true(layout.left.width >= 20)
		assert.is_true(layout.right.width >= 15)
	end)

	it("clamps right_pct to valid range", function()
		-- right_pct > 100 should be clamped
		local layout = ui.calculate_overview_layout(200, 50, 80, 80, 150)
		assert.is_true(layout.left.width >= 20)
		assert.is_true(layout.right.width >= 15)
		-- right_pct < 0 should be clamped
		local layout2 = ui.calculate_overview_layout(200, 50, 80, 80, -10)
		assert.is_true(layout2.left.width >= 20)
		assert.is_true(layout2.right.width >= 15)
	end)

	it("centers the layout horizontally", function()
		local layout = ui.calculate_overview_layout(200, 50, 50, 50, 30)
		-- total_width = 100, start_col = 50
		assert.are.equal(50, layout.left.col)
	end)

	it("centers the layout vertically", function()
		local layout = ui.calculate_overview_layout(200, 50, 50, 80, 30)
		-- height = 40, row = 5
		assert.are.equal(5, layout.left.row)
		assert.are.equal(5, layout.right.row)
	end)
end)

describe("open_overview_loading", function()
	local helpers = require("tests.helpers")
	local config = require("fude.config")

	before_each(function()
		config.setup({})
	end)

	after_each(function()
		helpers.cleanup()
	end)

	--- The two placeholder floats: the focused left one and the other one.
	local function placeholder_wins()
		local left = vim.api.nvim_get_current_win()
		local right
		for _, win in ipairs(vim.api.nvim_list_wins()) do
			if win ~= left and vim.api.nvim_win_get_config(win).relative == "editor" then
				right = win
			end
		end
		return left, right
	end

	it("opens the overview's two panes at the layout size, with the loading text on the left", function()
		local handle = ui.open_overview_loading()
		local left, right = placeholder_wins()
		assert.is_true(handle.is_open())
		assert.is_not_nil(right)
		local ov = config.opts.overview
		local layout = ui.calculate_overview_layout(vim.o.columns, vim.o.lines, ov.width, ov.height, ov.right_width)
		local lc = vim.api.nvim_win_get_config(left)
		local rc = vim.api.nvim_win_get_config(right)
		assert.are.same(
			{ layout.left.width, layout.left.height, layout.left.row, layout.left.col },
			{ lc.width, lc.height, lc.row, lc.col }
		)
		assert.are.same(
			{ layout.right.width, layout.right.height, layout.right.row, layout.right.col },
			{ rc.width, rc.height, rc.row, rc.col }
		)
		-- The spinner and the text sit in the middle of the left pane
		local text = "⣾ " .. ui.OVERVIEW_LOADING_TEXT
		local expected = ui.build_centered_lines(text, vim.fn.strdisplaywidth(text), lc.width, lc.height)
		assert.are.same(expected, vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(left), 0, -1, false))
		-- The right pane spins too, its loading text on its middle row
		local right_lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(right), 0, -1, false)
		local text_rows = {}
		for i, line in ipairs(right_lines) do
			if vim.trim(line) ~= "" then
				table.insert(text_rows, i)
			end
		end
		assert.are.equal(1, #text_rows)
		assert.is_truthy(right_lines[text_rows[1]]:find(ui.OVERVIEW_LOADING_RIGHT_TEXT, 1, true))
		assert.are.equal(math.max(0, math.floor((layout.right.height - 1) / 2)) + 1, text_rows[1])
		handle.close()
	end)

	it("advances the spinner over the mark until closed, without changing the text", function()
		local handle = ui.open_overview_loading()
		local buf = vim.api.nvim_win_get_buf((placeholder_wins()))
		local ns = vim.api.nvim_create_namespace("fude_spinner")
		local function frame()
			local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
			return #marks == 1 and marks[1][4].virt_text[1][1] or nil
		end
		local text = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
		local tick = vim.api.nvim_buf_get_changedtick(buf)
		assert.is_true(handle.is_spinning())
		assert.are.equal("⣾", frame())
		assert.is_true(vim.wait(1000, function()
			return frame() == "⣽"
		end))
		-- The buffer itself never changed
		assert.are.same(text, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
		assert.are.equal(tick, vim.api.nvim_buf_get_changedtick(buf))
		handle.close()
		assert.is_false(handle.is_spinning())
	end)

	it("the overview opens at the same position and size as the placeholder, whatever its content", function()
		local handle = ui.open_overview_loading()
		local pl, pr = placeholder_wins()
		local placeholder = { vim.api.nvim_win_get_config(pl), vim.api.nvim_win_get_config(pr) }
		handle.close()

		ui.show_overview_float({ number = 1, title = "T", state = "OPEN", body = "short" }, {}, {})
		local left, right = placeholder_wins()
		local lc, rc = vim.api.nvim_win_get_config(left), vim.api.nvim_win_get_config(right)
		assert.are.same(
			{ placeholder[1].width, placeholder[1].height, placeholder[1].row, placeholder[1].col },
			{ lc.width, lc.height, lc.row, lc.col }
		)
		assert.are.same(
			{ placeholder[2].width, placeholder[2].height, placeholder[2].row, placeholder[2].col },
			{ rc.width, rc.height, rc.row, rc.col }
		)
		-- The content is far shorter than the window
		assert.is_true(vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(left)) < lc.height)
	end)

	it("q closes both panes, and closing again is a no-op", function()
		local handle = ui.open_overview_loading()
		local left, right = placeholder_wins()
		vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("q", true, false, true), "x", false)
		assert.is_false(handle.is_open())
		assert.is_false(vim.api.nvim_win_is_valid(left))
		assert.is_false(vim.api.nvim_win_is_valid(right))
		handle.close()
	end)

	it("closing the right pane by other means closes the left one too", function()
		local handle = ui.open_overview_loading()
		local left, right = placeholder_wins()
		vim.api.nvim_win_close(right, true)
		assert.is_false(vim.api.nvim_win_is_valid(left))
		assert.is_false(handle.is_open())
	end)

	it("close() closes both panes from outside", function()
		local handle = ui.open_overview_loading()
		local left, right = placeholder_wins()
		handle.close()
		assert.is_false(vim.api.nvim_win_is_valid(left))
		assert.is_false(vim.api.nvim_win_is_valid(right))
		assert.is_false(handle.is_open())
	end)
end)

describe("calculate_overview_full_width", function()
	it("spans the right pane and the two border columns between the panes", function()
		local layout = ui.calculate_overview_layout(200, 50, 80, 80, 30)
		local width = ui.calculate_overview_full_width(layout)
		assert.are.equal(110 + 46 + 2, width)
		-- The widened left pane ends where the right pane ended
		assert.are.equal(layout.right.col + layout.right.width, layout.left.col + width)
	end)
end)

describe("overview right pane toggle", function()
	local helpers = require("tests.helpers")
	local config = require("fude.config")

	after_each(function()
		helpers.cleanup()
	end)

	local function press(keys)
		vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false)
	end

	--- Open the overview; returns the focused left window and the right one.
	local function open_overview()
		ui.show_overview_float({ number = 1, title = "T", state = "OPEN", body = "body" }, {}, {})
		local left = vim.api.nvim_get_current_win()
		local right
		for _, win in ipairs(vim.api.nvim_list_wins()) do
			if win ~= left and vim.api.nvim_win_get_config(win).relative == "editor" then
				right = win
			end
		end
		return left, right
	end

	local function layout()
		local ov = config.opts.overview
		return ui.calculate_overview_layout(vim.o.columns, vim.o.lines, ov.width, ov.height, ov.right_width)
	end

	it("S hides the right pane and widens the left one, and S again restores both", function()
		config.setup({})
		local left, right = open_overview()
		local expected = layout()

		press("S")
		assert.is_true(vim.api.nvim_win_get_config(right).hide)
		assert.are.equal(ui.calculate_overview_full_width(expected), vim.api.nvim_win_get_width(left))
		assert.are.equal(expected.left.col, vim.api.nvim_win_get_config(left).col)
		-- Hidden, not closed: closing a pane would close the whole overview
		assert.is_true(vim.api.nvim_win_is_valid(left))
		assert.is_true(vim.api.nvim_win_is_valid(right))
		-- <Tab> has nothing to switch to
		press("<Tab>")
		assert.are.equal(left, vim.api.nvim_get_current_win())

		press("S")
		assert.is_false(vim.api.nvim_win_get_config(right).hide)
		assert.are.equal(expected.left.width, vim.api.nvim_win_get_width(left))
		press("<Tab>")
		assert.are.equal(right, vim.api.nvim_get_current_win())
	end)

	it("S in the right pane hides it and moves the cursor to the left pane", function()
		config.setup({})
		local left, right = open_overview()
		press("<Tab>")
		press("S")
		assert.are.equal(left, vim.api.nvim_get_current_win())
		assert.is_true(vim.api.nvim_win_get_config(right).hide)
	end)

	it("uses the configured key and lists it in the footer, and maps and lists nothing when it is false", function()
		local function has_map(buf, lhs)
			for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
				if map.lhs == lhs then
					return true
				end
			end
			return false
		end

		local function footer(win)
			local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
			return lines[#lines]
		end

		config.setup({})
		local left = open_overview()
		assert.is_truthy(footer(left):find("  S: hide/show right pane  q: close", 1, true))
		press("q")

		config.setup({ overview = { keymaps = { toggle_right_pane = "gh" } } })
		local right
		left, right = open_overview()
		assert.is_false(has_map(vim.api.nvim_win_get_buf(left), "S"))
		assert.is_truthy(footer(left):find("gh: hide/show right pane", 1, true))
		press("gh")
		assert.is_true(vim.api.nvim_win_get_config(right).hide)
		press("q")

		config.setup({ overview = { keymaps = { toggle_right_pane = false } } })
		left = open_overview()
		assert.is_false(has_map(vim.api.nvim_win_get_buf(left), "S"))
		assert.is_nil(footer(left):find("hide/show right pane", 1, true))
		assert.is_truthy(footer(left):find("<Tab>: switch  q: close", 1, true))
	end)
end)

describe("build_centered_lines", function()
	it("centres one line of text left / right and top / bottom", function()
		local lines, row, col = ui.build_centered_lines("abcd", 4, 10, 5)
		assert.are.same({ "", "", "   abcd" }, lines)
		assert.are.equal(2, row)
		assert.are.equal(3, col)
	end)

	it("puts the text on the first line and column when the window is too small", function()
		local lines, row, col = ui.build_centered_lines("abcdef", 6, 4, 1)
		assert.are.same({ "abcdef" }, lines)
		assert.are.same({ 0, 0 }, { row, col })
	end)

	it("measures the text by the given display width, not its bytes", function()
		local lines, _, col = ui.build_centered_lines("⣾ x", 3, 7, 1)
		assert.are.equal(2, col)
		assert.are.same({ "  ⣾ x" }, lines)
	end)
end)

describe("build_overview_left_lines", function()
	local identity = function(s)
		return s or ""
	end

	it("includes PR title and number", function()
		local pr = { number = 42, title = "Fix bug", state = "OPEN", url = "https://example.com" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		assert.are.equal("# #42 Fix bug", result.lines[result.sections.description - 2])
	end)

	it("marks a draft PR in the state line", function()
		local pr = { number = 1, title = "T", state = "OPEN", isDraft = true, url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		assert.are.equal('state: "OPEN (draft)"', result.lines[2])
	end)

	it("marks only an open PR as draft, like :FudeChangePRState", function()
		local pr = { number = 1, title = "T", state = "CLOSED", isDraft = true, url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		assert.are.equal('state: "CLOSED"', result.lines[2])
	end)

	it("falls back to UNKNOWN for a JSON null state on a draft", function()
		local pr = { number = 1, title = "T", state = vim.NIL, isDraft = true, url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		assert.are.equal('state: "UNKNOWN"', result.lines[2])
	end)

	it("does not mark a ready PR, nor treat a JSON null isDraft as draft", function()
		for _, is_draft in ipairs({ false, vim.NIL }) do
			local pr = { number = 1, title = "T", state = "OPEN", isDraft = is_draft, url = "" }
			local result = ui.build_overview_left_lines(pr, {}, identity)
			assert.are.equal('state: "OPEN"', result.lines[2])
		end
	end)

	it("includes author", function()
		local pr = { number = 1, title = "T", state = "OPEN", author = { login = "alice" }, url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		assert.are.equal('author: "@alice"', result.lines[3])
	end)

	it("uses 'unknown' for missing author", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		assert.are.equal('author: "@unknown"', result.lines[3])
	end)

	it("does not include labels (moved to right pane)", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			labels = { { name = "bug" }, { name = "urgent" } },
		}
		local result = ui.build_overview_left_lines(pr, {}, identity)
		for _, line in ipairs(result.lines) do
			assert.is_falsy(line:find("^Labels:"))
		end
	end)

	it("shows no description placeholder", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "", body = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		local found = false
		for _, line in ipairs(result.lines) do
			if line:find("%(no description%)") then
				found = true
				break
			end
		end
		assert.is_true(found)
	end)

	it("shows description body", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "", body = "Hello world" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		local found = false
		for _, line in ipairs(result.lines) do
			if line == "Hello world" then
				found = true
				break
			end
		end
		assert.is_true(found)
	end)

	it("strips CRLF from description body", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "", body = "Line1\r\nLine2\r\nLine3" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		for _, line in ipairs(result.lines) do
			assert.is_nil(line:find("\r"), "Line should not contain CR: " .. vim.inspect(line))
		end
		local found_line1 = false
		local found_line2 = false
		for _, line in ipairs(result.lines) do
			if line == "Line1" then
				found_line1 = true
			end
			if line == "Line2" then
				found_line2 = true
			end
		end
		assert.is_true(found_line1)
		assert.is_true(found_line2)
	end)

	it("shows no comments placeholder", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		local found = false
		for _, line in ipairs(result.lines) do
			if line:find("%(no comments%)") then
				found = true
				break
			end
		end
		assert.is_true(found)
	end)

	it("includes issue comments", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local issue_comments = {
			{ user = { login = "bob" }, created_at = "2024-01-01", body = "looks good" },
		}
		local result = ui.build_overview_left_lines(pr, issue_comments, identity)
		local found_author = false
		local found_body = false
		for _, line in ipairs(result.lines) do
			if line:find("@bob") then
				found_author = true
			end
			if line == "looks good" then
				found_body = true
			end
		end
		assert.is_true(found_author)
		assert.is_true(found_body)
	end)

	it("strips CRLF from issue comment body", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local issue_comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "First\r\nSecond" },
		}
		local result = ui.build_overview_left_lines(pr, issue_comments, identity)
		for _, line in ipairs(result.lines) do
			assert.is_nil(line:find("\r"), "Line should not contain CR: " .. vim.inspect(line))
		end
		local found_first = false
		local found_second = false
		for _, line in ipairs(result.lines) do
			if line == "First" then
				found_first = true
			end
			if line == "Second" then
				found_second = true
			end
		end
		assert.is_true(found_first)
		assert.is_true(found_second)
	end)

	it("includes footer with keybind hints", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		local last_content = result.lines[#result.lines]
		assert.truthy(last_content:find("sections"))
		assert.truthy(last_content:find("comment"))
		assert.truthy(last_content:find("refresh"))
		assert.truthy(last_content:find("close"))
		assert.truthy(last_content:find("switch"))
	end)

	it("produces correct highlight ranges", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		-- At minimum: footer (section headers use markdown syntax highlighting via treesitter)
		assert.is_true(#result.hl_ranges >= 1)
	end)

	it("does not include CI STATUS (moved to right pane)", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			statusCheckRollup = {
				{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS" },
			},
		}
		local result = ui.build_overview_left_lines(pr, {}, identity)
		for _, line in ipairs(result.lines) do
			assert.is_falsy(line:find("^CI STATUS"))
		end
		assert.is_nil(result.sections.ci_status)
	end)

	it("returns sections with 1-indexed line numbers", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		assert.is_table(result.sections)
		assert.is_number(result.sections.description)
		assert.is_number(result.sections.comments)
		assert.are.equal("(no description)", result.lines[result.sections.description])
		assert.truthy(result.lines[result.sections.comments]:find("COMMENTS"))
	end)

	it("returns sections in correct order", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "", body = "text" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		assert.is_true(result.sections.description < result.sections.comments)
	end)

	it("does not include reviewers (moved to right pane)", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			reviewRequests = { { login = "alice" } },
		}
		local result = ui.build_overview_left_lines(pr, {}, identity)
		for _, line in ipairs(result.lines) do
			assert.is_falsy(line:find("^REVIEWERS"))
		end
		assert.is_nil(result.sections.reviewers)
	end)

	it("returns empty comment_positions when no issue comments", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		assert.is_table(result.comment_positions)
		assert.are.equal(0, #result.comment_positions)
	end)

	it("returns comment_positions pointing to comment header lines", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local issue_comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "first" },
			{ user = { login = "bob" }, created_at = "2024-01-02", body = "second" },
		}
		local result = ui.build_overview_left_lines(pr, issue_comments, identity)
		assert.are.equal(2, #result.comment_positions)
		-- Each position should point to a line containing the comment author
		assert.truthy(result.lines[result.comment_positions[1]]:find("@alice"))
		assert.truthy(result.lines[result.comment_positions[2]]:find("@bob"))
	end)

	it("returns comment_positions in ascending order", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local issue_comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "first" },
			{ user = { login = "bob" }, created_at = "2024-01-02", body = "second" },
			{ user = { login = "carol" }, created_at = "2024-01-03", body = "third" },
		}
		local result = ui.build_overview_left_lines(pr, issue_comments, identity)
		assert.are.equal(3, #result.comment_positions)
		assert.is_true(result.comment_positions[1] < result.comment_positions[2])
		assert.is_true(result.comment_positions[2] < result.comment_positions[3])
	end)

	it("uses markdown # heading for PR title", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		assert.are.equal("# #1 T", result.lines[result.sections.description - 2])
	end)

	it("uses markdown ## headings for sections", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "", body = "text" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		local heading_count = 0
		for _, line in ipairs(result.lines) do
			if line:match("^## ") then
				heading_count = heading_count + 1
			end
		end
		assert.are.equal(1, heading_count) -- COMMENTS; body has no synthetic heading
	end)

	it("uses markdown ### headings for individual comments", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "first" },
			{ user = { login = "bob" }, created_at = "2024-01-02", body = "second" },
		}
		local result = ui.build_overview_left_lines(pr, comments, identity)
		local h3_count = 0
		for _, line in ipairs(result.lines) do
			if line:match("^### ") then
				h3_count = h3_count + 1
			end
		end
		assert.are.equal(2, h3_count)
	end)

	it("does not contain separator lines", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "", body = "text" }
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "first" },
		}
		local result = ui.build_overview_left_lines(pr, comments, identity)
		for _, line in ipairs(result.lines) do
			assert.is_falsy(line:match("^%-%-%-%-%-%-%-%-%-%-"), "Should not contain separator: " .. line)
		end
	end)

	it("includes fold hint in footer", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_left_lines(pr, {}, identity)
		local last = result.lines[#result.lines]
		assert.truthy(last:find("fold"))
	end)
end)

describe("comment thread avatar positions", function()
	local identity = function(s)
		return s
	end
	local comments = {
		{ user = { login = "alice" }, body = "a\nb", created_at = "t1" },
		{ body = "no user", created_at = "t2" },
		{ user = { login = "bot[bot]" }, body = "c", created_at = "t3" },
	}

	it("build_comment_avatar_position: start of the header line, kind comment_threads", function()
		assert.are.same(
			{ line = 3, col = 0, login = "alice", kind = "comment_threads" },
			ui.build_comment_avatar_position(3, "alice")
		)
		assert.is_nil(ui.build_comment_avatar_position(0, "unknown"))
		assert.is_nil(ui.build_comment_avatar_position(0, ""))
		assert.is_nil(ui.build_comment_avatar_position(0, vim.NIL))
		assert.is_nil(ui.build_comment_avatar_position(0, nil))
	end)

	for _, name in ipairs({ "format_comments_for_display", "format_reply_comments_for_display" }) do
		it(name .. " puts each known author's avatar before `@login` on the header", function()
			local result = ui[name](comments, identity)
			local logins = {}
			for _, p in ipairs(result.avatar_positions) do
				table.insert(logins, p.login)
				assert.are.equal(0, p.col)
				assert.are.equal("comment_threads", p.kind)
				assert.are.equal("@" .. p.login, result.lines[p.line + 1]:sub(1, #p.login + 1))
			end
			assert.are.same({ "alice", "bot[bot]" }, logins)
		end)
	end
end)

describe("overview avatar positions", function()
	local identity = function(s)
		return s
	end

	it("left pane: the author line, after `author: `; none for an unknown author", function()
		local result = ui.build_overview_left_lines({ number = 1, title = "T", author = { login = "kyu08" } }, {}, identity)
		assert.are.same({ { line = 2, col = 8, login = "kyu08", kind = "author" } }, result.avatar_positions)
		assert.are.equal('author: "@kyu08"', result.lines[3])
		assert.are.same({}, ui.build_overview_left_lines({ number = 1, title = "T" }, {}, identity).avatar_positions)
	end)

	it("right pane: each reviewer line, after its status symbol", function()
		local result = ui.build_overview_right_lines({
			reviewRequests = { { login = "carol" } },
			latestReviews = { { author = { login = "alice" }, state = "APPROVED" } },
		})
		local lines = {}
		for _, p in ipairs(result.avatar_positions) do
			table.insert(lines, result.lines[p.line + 1])
			-- The column sits right after the symbol and its space
			assert.are.equal("@" .. p.login, result.lines[p.line + 1]:sub(p.col + 1, p.col + #p.login + 1))
		end
		assert.are.same({ "✓ @alice  approved", "● @carol  pending" }, lines)
	end)

	it("left pane: each comment header, after `### `, with kind comments", function()
		local result = ui.build_overview_left_lines({ number = 1, title = "T", author = { login = "kyu08" } }, {
			{ user = { login = "alice" }, body = "hi", created_at = "2026-01-01T00:00:00Z" },
			{ user = { login = "bot[bot]" }, body = "x", created_at = "2026-01-02T00:00:00Z" },
			{ body = "no user", created_at = "2026-01-03T00:00:00Z" },
		}, identity)
		local comment_positions = {}
		for _, p in ipairs(result.avatar_positions) do
			if p.kind == "comments" then
				table.insert(comment_positions, p)
				assert.are.equal(4, p.col)
				assert.are.equal("### @" .. p.login, result.lines[p.line + 1]:sub(1, 5 + #p.login))
			end
		end
		assert.are.same(
			{ "alice", "bot[bot]" },
			vim.tbl_map(function(p)
				return p.login
			end, comment_positions)
		)
		-- Still loading: no comment positions, only the author's
		local loading =
			ui.build_overview_left_lines({ number = 1, title = "T", author = { login = "kyu08" } }, nil, identity)
		assert.are.same(
			{ "author" },
			vim.tbl_map(function(p)
				return p.kind
			end, loading.avatar_positions)
		)
	end)

	it("right pane: each assignee line, at its start, with kind assignees", function()
		local result = ui.build_overview_right_lines({
			reviewRequests = { { login = "carol" } },
			assignees = { { login = "dave" }, "erin" },
		})
		local kinds = {}
		for _, p in ipairs(result.avatar_positions) do
			kinds[p.login] = p.kind
			if p.kind == "assignees" then
				assert.are.equal(0, p.col)
				assert.are.equal("@" .. p.login, result.lines[p.line + 1])
			end
		end
		assert.are.same({ carol = "reviewers", dave = "assignees", erin = "assignees" }, kinds)
	end)
end)

describe("build_overview_ci_lines", function()
	it("builds the heading and a row per check with absolute line numbers", function()
		local ci = ui.build_overview_ci_lines({
			{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS", detailsUrl = "https://ci/lint" },
		}, 10)
		assert.are.same({ "", "## CI STATUS (1/1 passed)", "✓ lint  success" }, ci.lines)
		assert.are.same({ [12] = "https://ci/lint" }, ci.check_urls)
		assert.are.equal(12, ci.hl_ranges[1].line)
		assert.is_nil(ci.loading_row)
		assert.are.same({ "", "## CI STATUS", "(no checks)" }, ui.build_overview_ci_lines({}, 0).lines)
	end)

	it("shows the spinner row while loading and the failure row after a failed fetch", function()
		local loading = ui.build_overview_ci_lines(nil, 4, { loading_mark = "⣾", loading_hl = "DiagnosticInfo" })
		assert.are.same({ "", "## CI STATUS", "⣾ Loading checks…" }, loading.lines)
		assert.are.equal(6, loading.loading_row)
		assert.are.same({ line = 6, col_start = 0, col_end = #"⣾", hl = "DiagnosticInfo" }, loading.hl_ranges[1])
		assert.are.same({ line = 6, col_start = #"⣾", hl = "Comment" }, loading.hl_ranges[2])

		local failed = ui.build_overview_ci_lines(nil, 4, { loading_mark = "⣾", checks_failed = true })
		assert.are.same({ "", "## CI STATUS", "(could not load checks)" }, failed.lines)
		assert.is_nil(failed.loading_row)
	end)
end)

describe("show_overview_float CI STATUS", function()
	local helpers = require("tests.helpers")

	before_each(function()
		require("fude.config").setup({})
	end)

	after_each(function()
		helpers.cleanup()
	end)

	--- The right pane's buffer: the float window that is not the focused left one.
	local function right_buf()
		local left = vim.api.nvim_get_current_win()
		for _, win in ipairs(vim.api.nvim_list_wins()) do
			if win ~= left and vim.api.nvim_win_get_config(win).relative == "editor" then
				return vim.api.nvim_win_get_buf(win)
			end
		end
	end

	local function tail(buf, n)
		local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
		return vim.list_slice(lines, #lines - n + 1, #lines)
	end

	it("spins in CI STATUS until set_checks rewrites the section in place", function()
		local handle = ui.show_overview_float({ number = 1, title = "T", labels = { { name = "bug" } } }, {}, {})
		local buf = right_buf()
		assert.are.same({ "## CI STATUS", "⣾ Loading checks…" }, tail(buf, 2))
		-- The frames are drawn over the row; the text is not rewritten
		local tick = vim.api.nvim_buf_get_changedtick(buf)
		local ns = vim.api.nvim_create_namespace("fude_spinner")
		assert.is_true(vim.wait(1000, function()
			local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
			return #marks == 1 and marks[1][4].virt_text[1][1] ~= "⣾"
		end))
		assert.are.equal(tick, vim.api.nvim_buf_get_changedtick(buf))
		local before = vim.api.nvim_buf_get_lines(buf, 0, -3, false)

		handle.set_checks({ { name = "lint", status = "COMPLETED", conclusion = "FAILURE" } }, false)
		assert.are.same({ "## CI STATUS (0/1 passed)", "✗ lint  failure" }, tail(buf, 2))
		-- Everything above the section is left as it was
		assert.are.same(before, vim.api.nvim_buf_get_lines(buf, 0, -3, false))
		-- The spinner stopped: the row stays as set, and no frame is drawn over it
		vim.wait(3 * require("fude.ui.toggle_picker").LOADING_INTERVAL_MS)
		assert.are.same({ "## CI STATUS (0/1 passed)", "✗ lint  failure" }, tail(buf, 2))
		assert.are.same({}, vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
	end)

	it("shows the failure row via set_checks, and at once for a pr_info already marked failed", function()
		local handle = ui.show_overview_float({ number = 1, title = "T" }, {}, {})
		handle.set_checks(nil, true)
		assert.are.same({ "## CI STATUS", "(could not load checks)" }, tail(right_buf(), 2))
		helpers.cleanup()

		require("fude.config").setup({})
		ui.show_overview_float({ number = 1, title = "T", checks_failed = true }, {}, {})
		assert.are.same({ "## CI STATUS", "(could not load checks)" }, tail(right_buf(), 2))
	end)

	it("does not spin when the checks are already known", function()
		ui.show_overview_float({ number = 1, title = "T", statusCheckRollup = {} }, {}, {})
		assert.are.same({ "## CI STATUS", "(no checks)" }, tail(right_buf(), 2))
		vim.wait(3 * require("fude.ui.toggle_picker").LOADING_INTERVAL_MS)
		assert.are.same({ "## CI STATUS", "(no checks)" }, tail(right_buf(), 2))
	end)

	it("spins in COMMENTS until set_comments fills them in below the unchanged body", function()
		local handle = ui.show_overview_float({ number = 1, title = "T", body = "hello", statusCheckRollup = {} }, nil, {})
		local left = vim.api.nvim_get_current_buf()
		local lines = vim.api.nvim_buf_get_lines(left, 0, -1, false)
		local heading
		for i, line in ipairs(lines) do
			if line == "## COMMENTS" then
				heading = i
			end
		end
		assert.is_not_nil(heading)
		assert.are.equal("⣾ Loading comments…", lines[heading + 1])
		local body_part = vim.list_slice(lines, 1, heading - 1)

		handle.set_comments({ { user = { login = "alice" }, created_at = "2024-01-01T00:00:00Z", body = "nice" } })
		lines = vim.api.nvim_buf_get_lines(left, 0, -1, false)
		assert.are.same(body_part, vim.list_slice(lines, 1, heading - 1))
		assert.are.equal("## COMMENTS (1)", lines[heading])
		assert.truthy(lines[heading + 2]:find("@alice", 1, true))
		assert.are.equal("nice", lines[heading + 3])
		-- The 'c mark follows the section
		assert.are.equal(heading, vim.api.nvim_buf_get_mark(left, "c")[1])
	end)

	it("spins in REVIEWERS until set_reviewers rebuilds the pane, keeping CI STATUS", function()
		local pr_info = { number = 1, title = "T", reviewers_loading = true, statusCheckRollup = {} }
		local handle = ui.show_overview_float(pr_info, {}, {})
		local buf = right_buf()
		assert.are.same({ "## REVIEWERS", "⣾ Loading reviewers…" }, vim.api.nvim_buf_get_lines(buf, 0, 2, false))

		pr_info.reviewers_loading = nil
		pr_info.latestReviews = { { author = { login = "alice" }, state = "APPROVED" } }
		pr_info.reviewRequests = {}
		handle.set_reviewers()
		local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
		assert.are.equal("## REVIEWERS (1/1 approved)", lines[1])
		assert.truthy(lines[2]:find("@alice", 1, true))
		assert.are.same({ "## CI STATUS", "(no checks)" }, tail(buf, 2))
	end)

	it("shows the reviewers failure row for a pr_info marked failed", function()
		ui.show_overview_float({ number = 1, title = "T", reviewers_failed = true, statusCheckRollup = {} }, {}, {})
		assert.are.same(
			{ "## REVIEWERS", "(could not load reviewers)" },
			vim.api.nvim_buf_get_lines(right_buf(), 0, 2, false)
		)
	end)
end)

describe("parse_hex_color", function()
	it("parses a colour with or without #", function()
		assert.are.same({ 215, 58, 74 }, { format.parse_hex_color("d73a4a") })
		assert.are.same({ 215, 58, 74 }, { format.parse_hex_color("#D73A4A") })
	end)

	it("returns nil for anything but a 6-digit hex colour", function()
		assert.is_nil(format.parse_hex_color(nil))
		assert.is_nil(format.parse_hex_color(""))
		assert.is_nil(format.parse_hex_color("fff"))
		assert.is_nil(format.parse_hex_color("gggggg"))
		assert.is_nil(format.parse_hex_color(vim.NIL))
	end)
end)

describe("blend_colors", function()
	it("mixes the colour over the background by alpha", function()
		assert.are.equal("#ffffff", format.blend_colors("#ffffff", "#000000", 1))
		assert.are.equal("#000000", format.blend_colors("#ffffff", "#000000", 0))
		assert.are.equal("#808080", format.blend_colors("#ffffff", "#000000", 0.5))
	end)

	it("returns nil when a colour is invalid", function()
		assert.is_nil(format.blend_colors("nope", "#000000", 0.5))
		assert.is_nil(format.blend_colors("#ffffff", nil, 0.5))
	end)
end)

describe("calculate_label_colors", function()
	it("dark: fills with the label colour at LABEL_FILL_ALPHA and whitens GitHub's text colour", function()
		-- perceived lightness 0.363: HSL lightness 0.535 is raised by 0.237, then mixed toward white
		assert.are.same({ fg = "#f5cfd3", bg = "#81232c" }, format.calculate_label_colors("d73a4a", "#000000", "dark"))
	end)

	it("dark: keeps the lightness of a label already lighter than the threshold", function()
		-- perceived lightness 0.78: only the mix toward white applies
		assert.are.same({ fg = "#fde582", bg = "#977902" }, format.calculate_label_colors("fbca04", "#000000", "dark"))
	end)

	it("dark: blends the fill over the given base colour", function()
		local colors = format.calculate_label_colors("ffffff", "#0d1117", "dark")
		assert.are.equal(format.blend_colors("#ffffff", "#0d1117", format.LABEL_FILL_ALPHA), colors.bg)
	end)

	it("light: fills with the label colour and picks black or white text", function()
		assert.are.same({ fg = "#ffffff", bg = "#d73a4a" }, format.calculate_label_colors("d73a4a", "#ffffff", "light"))
		assert.are.same({ fg = "#000000", bg = "#fbca04" }, format.calculate_label_colors("fbca04", "#ffffff", "light"))
	end)

	it("returns nil for an invalid colour", function()
		assert.is_nil(format.calculate_label_colors(nil, "#000000", "dark"))
		assert.is_nil(format.calculate_label_colors("xyz", "#000000", "light"))
	end)
end)

describe("build_label_hl_names", function()
	it("names the groups by the normalized colour", function()
		assert.are.same({ "ReviewLabel_d73a4a", "ReviewLabelCap_d73a4a" }, { format.build_label_hl_names("#D73A4A") })
	end)

	it("returns nil for an invalid colour", function()
		assert.is_nil(format.build_label_hl_names("red"))
	end)
end)

describe("build_label_pill", function()
	local left, right = format.LABEL_PILL_LEFT, format.LABEL_PILL_RIGHT

	it("pads the name between the rounded ends and highlights each part", function()
		local pill = format.build_label_pill("bug", "N", "C", vim.fn.strdisplaywidth)
		assert.are.equal(left .. " bug " .. right, pill.text)
		assert.are.equal(7, pill.width)
		local body_end = #left + 5
		assert.are.same({
			{ col_start = 0, col_end = #left, hl = "C" },
			{ col_start = body_end, col_end = body_end + #right, hl = "C" },
			{ col_start = #left, col_end = body_end, hl = "N" },
		}, pill.ranges)
	end)

	it("measures the width in display cells", function()
		-- "é" is 2 bytes but 1 cell
		assert.are.equal(5, format.build_label_pill("é", nil, nil, vim.fn.strdisplaywidth).width)
	end)

	it("has no highlights without groups (a label without a colour)", function()
		assert.are.same({}, format.build_label_pill("bug", nil, nil).ranges)
	end)

	describe("pack_label_pills", function()
		local function pill(name)
			return format.build_label_pill(name, "N", "C", vim.fn.strdisplaywidth)
		end
		local function texts(lines)
			return vim.tbl_map(function(l)
				return l.text
			end, lines)
		end

		it("puts every pill on one row without a width", function()
			local lines = format.pack_label_pills({ pill("a"), pill("b") })
			assert.are.same({ pill("a").text .. " " .. pill("b").text }, texts(lines))
			-- the second pill's ranges are shifted past the first pill and the gap
			local offset = #pill("a").text + 1
			assert.are.same({ col_start = offset, col_end = offset + #left, hl = "C" }, lines[1].ranges[4])
		end)

		it("starts a new row when the next pill would exceed the width", function()
			local lines = format.pack_label_pills({ pill("a"), pill("b"), pill("c") }, 11)
			assert.are.same({ pill("a").text .. " " .. pill("b").text, pill("c").text }, texts(lines))
		end)

		it("gives a pill wider than the width a row of its own", function()
			local lines = format.pack_label_pills({ pill("abcdef"), pill("g") }, 3)
			assert.are.same({ pill("abcdef").text, pill("g").text }, texts(lines))
		end)

		it("returns no lines for no pills", function()
			assert.are.same({}, format.pack_label_pills({}, 10))
		end)
	end)
end)

describe("define_label_hls", function()
	it("defines a bold filled name group and a cap group in the fill colour", function()
		ui._define_label_hls({ "d73a4a" })
		local name = vim.api.nvim_get_hl(0, { name = "ReviewLabel_d73a4a" })
		local cap = vim.api.nvim_get_hl(0, { name = "ReviewLabelCap_d73a4a" })
		assert.is_not_nil(name.fg)
		assert.is_not_nil(name.bg)
		assert.is_true(name.bold)
		assert.are.equal(name.bg, cap.fg)
		assert.is_nil(cap.bg)
	end)
end)

describe("build_overview_right_lines", function()
	it("shows REVIEWERS section with reviewers", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			reviewRequests = { { login = "bob" } },
			latestReviews = { { author = { login = "alice" }, state = "APPROVED" } },
		}
		local result = ui.build_overview_right_lines(pr)
		local found_header = false
		local found_alice = false
		local found_bob = false
		for _, line in ipairs(result.lines) do
			if line:find("REVIEWERS") and line:find("1/2 approved") then
				found_header = true
			end
			if line:find("✓") and line:find("@alice") and line:find("approved") then
				found_alice = true
			end
			if line:find("●") and line:find("@bob") and line:find("pending") then
				found_bob = true
			end
		end
		assert.is_true(found_header)
		assert.is_true(found_alice)
		assert.is_true(found_bob)
	end)

	it("shows no reviewers placeholder when no reviewers", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_right_lines(pr)
		local found = false
		for _, line in ipairs(result.lines) do
			if line:find("%(no reviewers%)") then
				found = true
				break
			end
		end
		assert.is_true(found)
	end)

	it("shows ASSIGNEES section", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			assignees = { { login = "alice" }, { login = "bob" } },
		}
		local result = ui.build_overview_right_lines(pr)
		local found_header = false
		local found_alice = false
		local found_bob = false
		for _, line in ipairs(result.lines) do
			if line == "## ASSIGNEES" then
				found_header = true
			end
			if line == "@alice" then
				found_alice = true
			end
			if line == "@bob" then
				found_bob = true
			end
		end
		assert.is_true(found_header)
		assert.is_true(found_alice)
		assert.is_true(found_bob)
	end)

	it("shows no assignees placeholder when empty", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_right_lines(pr)
		local found = false
		for _, line in ipairs(result.lines) do
			if line:find("%(no assignees%)") then
				found = true
				break
			end
		end
		assert.is_true(found)
	end)

	it("shows LABELS section", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			-- gh lists labels in the reverse of the PR page order
			labels = { { name = "urgent" }, { name = "bug" } },
		}
		local result = ui.build_overview_right_lines(pr, { display_width = vim.fn.strdisplaywidth })
		assert.is_true(vim.tbl_contains(result.lines, "## LABELS"))
		-- labels without a colour are pills too, side by side
		local bug = format.build_label_pill("bug").text
		local urgent = format.build_label_pill("urgent").text
		assert.is_true(vim.tbl_contains(result.lines, bug .. format.LABEL_PILL_GAP .. urgent))
	end)

	it("draws labels in the PR page order as pills highlighted with their colour's groups", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			labels = {
				{ name = "docs", color = "not-a-colour" },
				{ name = "urgent", color = "d73a4a" },
				{ name = "bug", color = "D73A4A" },
			},
		}
		local result = ui.build_overview_right_lines(pr, { display_width = vim.fn.strdisplaywidth })
		-- side by side; an invalid colour gives a pill without highlights
		local gap = format.LABEL_PILL_GAP
		local expected = format.build_label_pill("bug").text
			.. gap
			.. format.build_label_pill("urgent").text
			.. gap
			.. format.build_label_pill("docs").text
		local row
		for i, line in ipairs(result.lines) do
			if line == expected then
				row = i - 1
			end
		end
		assert.is_not_nil(row)
		assert.are.equal("## LABELS", result.lines[row])
		local groups = {}
		for _, hl in ipairs(result.hl_ranges) do
			if hl.line == row then
				groups[hl.hl] = (groups[hl.hl] or 0) + 1
			end
		end
		-- two coloured pills: both ends and the padded name each
		assert.are.same({ ReviewLabelCap_d73a4a = 4, ReviewLabel_d73a4a = 2 }, groups)
		-- one entry per colour, however it is spelled
		assert.are.same({ "d73a4a" }, result.label_colors)
	end)

	it("wraps the pills at labels_width", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			labels = { { name = "cc" }, { name = "bb" }, { name = "aa" } },
		}
		local result = ui.build_overview_right_lines(pr, { labels_width = 13, display_width = vim.fn.strdisplaywidth })
		local function pill(name)
			return format.build_label_pill(name).text
		end
		local first
		for i, line in ipairs(result.lines) do
			if line == pill("aa") .. format.LABEL_PILL_GAP .. pill("bb") then
				first = i
			end
		end
		assert.is_not_nil(first)
		assert.are.equal(pill("cc"), result.lines[first + 1])
	end)

	it("returns no label colours when no label has one", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "", labels = { { name = "bug" } } }
		assert.are.same({}, ui.build_overview_right_lines(pr).label_colors)
	end)

	it("shows no labels placeholder when empty", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_right_lines(pr)
		local found = false
		for _, line in ipairs(result.lines) do
			if line:find("%(no labels%)") then
				found = true
				break
			end
		end
		assert.is_true(found)
	end)

	it("shows CI STATUS section with checks", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			statusCheckRollup = {
				{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS" },
				{ name = "test", status = "COMPLETED", conclusion = "FAILURE" },
			},
		}
		local result = ui.build_overview_right_lines(pr)
		local found_header = false
		local found_lint = false
		local found_test = false
		for _, line in ipairs(result.lines) do
			if line:find("CI STATUS") and line:find("1/2 passed") then
				found_header = true
			end
			if line:find("✓") and line:find("lint") then
				found_lint = true
			end
			if line:find("✗") and line:find("test") then
				found_test = true
			end
		end
		assert.is_true(found_header)
		assert.is_true(found_lint)
		assert.is_true(found_test)
	end)

	it("shows no checks placeholder when statusCheckRollup is empty", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "", statusCheckRollup = {} }
		local result = ui.build_overview_right_lines(pr)
		local found = false
		for _, line in ipairs(result.lines) do
			if line:find("%(no checks%)") then
				found = true
				break
			end
		end
		assert.is_true(found)
	end)

	it("shows a loading row in CI STATUS while statusCheckRollup is nil (checks still being fetched)", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_right_lines(pr, { loading_mark = "⣾", loading_hl = "DiagnosticInfo" })
		assert.are.equal("", result.lines[result.ci_start + 1])
		assert.are.equal("## CI STATUS", result.lines[result.ci_start + 2])
		assert.are.equal("⣾ Loading checks…", result.lines[result.ci_start + 3])
		assert.are.equal(result.ci_start + 3, #result.lines)
		assert.are.equal(result.ci_start + 2, result.loading_row)
	end)

	it("highlights check lines with correct groups", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			statusCheckRollup = {
				{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS" },
				{ name = "test", status = "IN_PROGRESS" },
			},
		}
		local result = ui.build_overview_right_lines(pr)
		local ok_found = false
		local warn_found = false
		for _, hl in ipairs(result.hl_ranges) do
			if hl.hl == "DiagnosticOk" then
				ok_found = true
			end
			if hl.hl == "DiagnosticWarn" then
				warn_found = true
			end
		end
		assert.is_true(ok_found)
		assert.is_true(warn_found)
	end)

	it("deduplicates checks keeping latest", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			statusCheckRollup = {
				{ name = "lint", status = "COMPLETED", conclusion = "FAILURE" },
				{ name = "test", status = "COMPLETED", conclusion = "SUCCESS" },
				{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS" },
			},
		}
		local result = ui.build_overview_right_lines(pr)
		local found_header = false
		for _, line in ipairs(result.lines) do
			if line:find("CI STATUS") and line:find("2/2 passed") then
				found_header = true
			end
		end
		assert.is_true(found_header)
	end)

	it("returns check_urls mapping for detailsUrl", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			statusCheckRollup = {
				{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS", detailsUrl = "https://example.com/lint" },
				{ name = "test", status = "COMPLETED", conclusion = "FAILURE" },
			},
		}
		local result = ui.build_overview_right_lines(pr)
		assert.is_table(result.check_urls)
		local has_url = false
		for _, url in pairs(result.check_urls) do
			if url == "https://example.com/lint" then
				has_url = true
			end
		end
		assert.is_true(has_url)
	end)

	it("uses markdown headings for sections", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local result = ui.build_overview_right_lines(pr)
		-- Section headers use markdown ## syntax (highlighted by treesitter, not manual hl_ranges)
		local heading_count = 0
		for _, line in ipairs(result.lines) do
			if line:match("^## ") then
				heading_count = heading_count + 1
			end
		end
		assert.are.equal(4, heading_count)
	end)

	it("highlights reviewer lines with correct groups", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			latestReviews = { { author = { login = "alice" }, state = "APPROVED" } },
		}
		local result = ui.build_overview_right_lines(pr)
		local ok_found = false
		for _, hl in ipairs(result.hl_ranges) do
			if hl.hl == "DiagnosticOk" then
				ok_found = true
			end
		end
		assert.is_true(ok_found)
	end)

	it("does not contain separator lines", function()
		local pr = {
			number = 1,
			title = "T",
			state = "OPEN",
			url = "",
			assignees = { { login = "alice" } },
			labels = { { name = "bug" } },
			statusCheckRollup = {
				{ name = "lint", status = "COMPLETED", conclusion = "SUCCESS" },
			},
		}
		local result = ui.build_overview_right_lines(pr)
		for _, line in ipairs(result.lines) do
			assert.is_falsy(line:match("^%-%-%-%-%-%-%-%-%-%-"), "Should not contain separator: " .. line)
		end
	end)
end)

describe("format_review_status", function()
	it("returns check mark for APPROVED", function()
		local symbol, hl = ui.format_review_status("APPROVED")
		assert.are.equal("✓", symbol)
		assert.are.equal("DiagnosticOk", hl)
	end)

	it("returns x for CHANGES_REQUESTED", function()
		local symbol, hl = ui.format_review_status("CHANGES_REQUESTED")
		assert.are.equal("✗", symbol)
		assert.are.equal("DiagnosticError", hl)
	end)

	it("returns comment icon for COMMENTED", function()
		local symbol, hl = ui.format_review_status("COMMENTED")
		assert.are.equal(ui.COMMENTED_MARK, symbol)
		assert.are.equal("DiagnosticInfo", hl)
	end)

	it("returns dash for DISMISSED", function()
		local symbol, hl = ui.format_review_status("DISMISSED")
		assert.are.equal("-", symbol)
		assert.are.equal("Comment", hl)
	end)

	it("returns circle for PENDING", function()
		local symbol, hl = ui.format_review_status("PENDING")
		assert.are.equal("●", symbol)
		assert.are.equal("DiagnosticWarn", hl)
	end)

	it("returns question mark for unknown state", function()
		local symbol, hl = ui.format_review_status("SOMETHING_NEW")
		assert.are.equal("?", symbol)
		assert.are.equal("Comment", hl)
	end)
end)

describe("build_reviewers_list", function()
	it("combines review requests and latest reviews", function()
		local requests = { { login = "bob" } }
		local reviews = { { author = { login = "alice" }, state = "APPROVED" } }
		local result = ui.build_reviewers_list(requests, reviews)
		assert.are.equal(2, #result)
		-- Sorted by login
		assert.are.equal("alice", result[1].login)
		assert.are.equal("APPROVED", result[1].state)
		assert.are.equal("bob", result[2].login)
		assert.are.equal("PENDING", result[2].state)
	end)

	it("uses latestReviews state over reviewRequests", function()
		local requests = { { login = "alice" } }
		local reviews = { { author = { login = "alice" }, state = "APPROVED" } }
		local result = ui.build_reviewers_list(requests, reviews)
		assert.are.equal(1, #result)
		assert.are.equal("APPROVED", result[1].state)
	end)

	it("returns empty list when no reviewers", function()
		assert.are.equal(0, #ui.build_reviewers_list({}, {}))
	end)

	it("handles reviewers only in reviewRequests", function()
		local requests = { { login = "alice" }, { login = "bob" } }
		local result = ui.build_reviewers_list(requests, {})
		assert.are.equal(2, #result)
		assert.are.equal("PENDING", result[1].state)
		assert.are.equal("PENDING", result[2].state)
	end)

	it("handles reviewers only in latestReviews", function()
		local reviews = { { author = { login = "alice" }, state = "CHANGES_REQUESTED" } }
		local result = ui.build_reviewers_list({}, reviews)
		assert.are.equal(1, #result)
		assert.are.equal("CHANGES_REQUESTED", result[1].state)
	end)

	it("skips reviews with nil author", function()
		local reviews = { { author = nil, state = "COMMENTED" } }
		local result = ui.build_reviewers_list({}, reviews)
		assert.are.equal(0, #result)
	end)

	it("skips reviews whose author is vim.NIL (JSON null)", function()
		local reviews = { { author = vim.NIL, state = "COMMENTED" } }
		local result = ui.build_reviewers_list({}, reviews)
		assert.are.equal(0, #result)
	end)

	it("sorts reviewers alphabetically by login", function()
		local requests = { { login = "charlie" }, { login = "alice" } }
		local reviews = { { author = { login = "bob" }, state = "APPROVED" } }
		local result = ui.build_reviewers_list(requests, reviews)
		assert.are.equal("alice", result[1].login)
		assert.are.equal("bob", result[2].login)
		assert.are.equal("charlie", result[3].login)
	end)
end)

describe("build_re_request_candidates", function()
	it("returns users who already submitted a review with their state", function()
		local reviews = {
			{ author = { login = "alice" }, state = "APPROVED" },
			{ author = { login = "bob" }, state = "CHANGES_REQUESTED" },
		}
		local result = ui.build_re_request_candidates({}, reviews, "author")
		assert.are.equal(2, #result)
		assert.are.equal("alice", result[1].login)
		assert.are.equal("APPROVED", result[1].state)
		assert.are.equal("bob", result[2].login)
		assert.are.equal("CHANGES_REQUESTED", result[2].state)
	end)

	it("excludes users already in reviewRequests", function()
		local requests = { { login = "alice" } }
		local reviews = {
			{ author = { login = "alice" }, state = "APPROVED" },
			{ author = { login = "bob" }, state = "COMMENTED" },
		}
		local result = ui.build_re_request_candidates(requests, reviews, nil)
		assert.are.equal(1, #result)
		assert.are.equal("bob", result[1].login)
	end)

	it("excludes the PR author", function()
		local reviews = {
			{ author = { login = "author" }, state = "COMMENTED" },
			{ author = { login = "alice" }, state = "APPROVED" },
		}
		local result = ui.build_re_request_candidates({}, reviews, "author")
		assert.are.equal(1, #result)
		assert.are.equal("alice", result[1].login)
	end)

	it("skips reviews with nil author", function()
		local reviews = { { author = nil, state = "COMMENTED" } }
		local result = ui.build_re_request_candidates({}, reviews, nil)
		assert.are.equal(0, #result)
	end)

	it("skips reviews whose author is vim.NIL (JSON null)", function()
		local reviews = { { author = vim.NIL, state = "COMMENTED" } }
		local result = ui.build_re_request_candidates({}, reviews, nil)
		assert.are.equal(0, #result)
	end)

	it("excludes unsubmitted (PENDING) reviews", function()
		local reviews = {
			{ author = { login = "alice" }, state = "PENDING" },
			{ author = { login = "bob" }, state = "APPROVED" },
		}
		local result = ui.build_re_request_candidates({}, reviews, nil)
		assert.are.equal(1, #result)
		assert.are.equal("bob", result[1].login)
	end)

	it("excludes bot reviewers", function()
		local reviews = {
			{ author = { login = "copilot", is_bot = true }, state = "COMMENTED" },
			{ author = { login = "alice", is_bot = false }, state = "APPROVED" },
		}
		local result = ui.build_re_request_candidates({}, reviews, nil)
		assert.are.equal(1, #result)
		assert.are.equal("alice", result[1].login)
	end)

	it("excludes non-collaborator reviewers by authorAssociation", function()
		-- The API rejects re-requests for non-collaborators (HTTP 422).
		local reviews = {
			{ author = { login = "outsider" }, authorAssociation = "CONTRIBUTOR", state = "COMMENTED" },
			{ author = { login = "alice" }, authorAssociation = "COLLABORATOR", state = "APPROVED" },
		}
		local result = ui.build_re_request_candidates({}, reviews, nil)
		assert.are.equal(1, #result)
		assert.are.equal("alice", result[1].login)
	end)

	it("includes Copilot under its REST login although its review is a bot's CONTRIBUTOR one", function()
		local reviews = {
			{
				author = { login = "copilot-pull-request-reviewer", is_bot = true },
				authorAssociation = "CONTRIBUTOR",
				state = "COMMENTED",
			},
			{ author = { login = "alice" }, authorAssociation = "COLLABORATOR", state = "APPROVED" },
		}
		local result = ui.build_re_request_candidates({}, reviews, nil)
		assert.are.same({ "alice", "copilot-pull-request-reviewer[bot]" }, { result[1].login, result[2].login })
		assert.are.equal("COMMENTED", result[2].state)
		-- A pending Copilot request (either login form) excludes it like a user's
		assert.are.equal(1, #ui.build_re_request_candidates({ { login = "copilot-pull-request-reviewer" } }, reviews, nil))
		assert.are.equal(
			1,
			#ui.build_re_request_candidates({ { login = "copilot-pull-request-reviewer[bot]" } }, reviews, nil)
		)
	end)

	it("includes OWNER and MEMBER associations", function()
		local reviews = {
			{ author = { login = "owner" }, authorAssociation = "OWNER", state = "APPROVED" },
			{ author = { login = "member" }, authorAssociation = "MEMBER", state = "COMMENTED" },
		}
		local result = ui.build_re_request_candidates({}, reviews, nil)
		assert.are.equal(2, #result)
		-- Sorted by login: member < owner
		assert.are.equal("member", result[1].login)
		assert.are.equal("COMMENTED", result[1].state)
		assert.are.equal("owner", result[2].login)
		assert.are.equal("APPROVED", result[2].state)
	end)

	it("keeps reviewers when authorAssociation is missing (degrade to API 422)", function()
		-- If gh stops exporting authorAssociation, fall back to showing the
		-- candidate rather than silently emptying the list.
		local reviews = { { author = { login = "alice" }, state = "APPROVED" } }
		local result = ui.build_re_request_candidates({}, reviews, nil)
		assert.are.equal(1, #result)
		assert.are.equal("alice", result[1].login)
	end)

	it("ignores team review requests without login", function()
		local requests = { { slug = "some-team", name = "Some Team" } }
		local reviews = { { author = { login = "alice" }, state = "APPROVED" } }
		local result = ui.build_re_request_candidates(requests, reviews, nil)
		assert.are.equal(1, #result)
		assert.are.equal("alice", result[1].login)
	end)

	it("returns empty list for empty inputs", function()
		assert.are.equal(0, #ui.build_re_request_candidates({}, {}, nil))
	end)

	it("sorts candidates alphabetically by login", function()
		local reviews = {
			{ author = { login = "charlie" }, state = "APPROVED" },
			{ author = { login = "alice" }, state = "COMMENTED" },
			{ author = { login = "bob" }, state = "DISMISSED" },
		}
		local result = ui.build_re_request_candidates({}, reviews, nil)
		assert.are.equal("alice", result[1].login)
		assert.are.equal("bob", result[2].login)
		assert.are.equal("charlie", result[3].login)
	end)

	it("dedupes duplicate logins in latestReviews", function()
		local reviews = {
			{ author = { login = "alice" }, state = "CHANGES_REQUESTED" },
			{ author = { login = "alice" }, state = "APPROVED" },
		}
		local result = ui.build_re_request_candidates({}, reviews, nil)
		assert.are.equal(1, #result)
		assert.are.equal("CHANGES_REQUESTED", result[1].state)
	end)

	it("defaults state to COMMENTED when review state is nil", function()
		local reviews = { { author = { login = "alice" } } }
		local result = ui.build_re_request_candidates({}, reviews, nil)
		assert.are.equal("COMMENTED", result[1].state)
	end)
end)

describe("build_reviewer_entries", function()
	local function logins(entries)
		local result = {}
		for _, e in ipairs(entries) do
			table.insert(result, e.login)
		end
		return result
	end

	it("puts reviewers before requested users and other collaborators last, each by login", function()
		local collaborators = { { login = "zed" }, { login = "bob" }, { login = "carol" }, { login = "alice" } }
		local requests = { { login = "carol" } }
		local reviews = { { author = { login = "bob" }, state = "APPROVED", authorAssociation = "MEMBER" } }
		local result = ui.build_reviewer_entries(collaborators, requests, reviews, nil)
		assert.are.same({ "bob", "carol", "alice", "copilot-pull-request-reviewer[bot]", "zed" }, logins(result))
		assert.is_false(result[1].requested)
		assert.are.equal("APPROVED", result[1].review_state)
		assert.is_true(result[2].requested)
		assert.is_nil(result[3].review_state)
	end)

	it("lists a user once with both the request and the review state", function()
		local requests = { { login = "alice" } }
		local reviews = { { author = { login = "alice" }, state = "CHANGES_REQUESTED" } }
		local result = ui.build_reviewer_entries({ { login = "alice" } }, requests, reviews, nil)
		assert.are.equal(2, #result)
		assert.is_true(result[1].requested)
		assert.are.equal("CHANGES_REQUESTED", result[1].review_state)
	end)

	it("excludes the PR author, bots, teams, and non-collaborator reviewers", function()
		local collaborators = { { login = "author" }, { login = "ci", type = "Bot" }, { login = "alice" } }
		local requests = { { name = "core", slug = "core" } }
		local reviews = {
			{ author = { login = "outsider" }, state = "COMMENTED", authorAssociation = "CONTRIBUTOR" },
			{ author = { login = "copilot", is_bot = true }, state = "COMMENTED" },
		}
		local result = ui.build_reviewer_entries(collaborators, requests, reviews, "author")
		assert.are.same({ "alice", "copilot-pull-request-reviewer[bot]" }, logins(result))
	end)

	it("always lists Copilot, under its REST login, with its request and review state", function()
		-- gh pr view names Copilot by its bare login in both lists
		local requests = { { login = "copilot-pull-request-reviewer", __typename = "Bot" } }
		local reviews = {
			{
				author = { login = "copilot-pull-request-reviewer", is_bot = true },
				authorAssociation = "CONTRIBUTOR",
				state = "COMMENTED",
			},
		}
		local result = ui.build_reviewer_entries({ { login = "alice" } }, requests, reviews, nil)
		assert.are.same({ "copilot-pull-request-reviewer[bot]", "alice" }, logins(result))
		assert.is_true(result[1].requested)
		assert.are.equal("COMMENTED", result[1].review_state)
		-- Without any involvement it sits among the rest, by its shown name
		assert.are.same(
			{ "alice", "copilot-pull-request-reviewer[bot]", "zed" },
			logins(ui.build_reviewer_entries({ { login = "zed" }, { login = "alice" } }, {}, {}, nil))
		)
		-- A REST-form request (e.g. from another source) maps to the same row
		assert.are.same(
			{ "copilot-pull-request-reviewer[bot]" },
			logins(ui.build_reviewer_entries({}, { { login = "copilot-pull-request-reviewer[bot]" } }, {}, nil))
		)
	end)

	it("excludes collaborators without write access", function()
		local collaborators = {
			{ login = "reader", permissions = { pull = true, push = false } },
			{ login = "writer", permissions = { pull = true, push = true } },
			{ login = "unknown" },
		}
		assert.are.same(
			{ "copilot-pull-request-reviewer[bot]", "unknown", "writer" },
			logins(ui.build_reviewer_entries(collaborators, {}, {}, nil))
		)
	end)

	it("orders rows approved, changes requested, commented, dismissed, requested, then the rest", function()
		local collaborators = { { login = "zoe" } }
		local requests = { { login = "yuki" } }
		local reviews = {
			{ author = { login = "dan" }, state = "DISMISSED" },
			{ author = { login = "cat" }, state = "COMMENTED" },
			{ author = { login = "bea" }, state = "CHANGES_REQUESTED" },
			{ author = { login = "amy" }, state = "APPROVED" },
		}
		assert.are.same(
			{ "amy", "bea", "cat", "dan", "yuki", "copilot-pull-request-reviewer[bot]", "zoe" },
			logins(ui.build_reviewer_entries(collaborators, requests, reviews, nil))
		)
	end)

	it("excludes a read-only collaborator who reviewed, but keeps one with a pending request", function()
		local collaborators = {
			{ login = "reader", permissions = { push = false } },
			{ login = "asked", permissions = { push = false } },
		}
		local requests = { { login = "asked" } }
		local reviews = { { author = { login = "reader" }, state = "APPROVED", authorAssociation = "MEMBER" } }
		assert.are.same(
			{ "asked", "copilot-pull-request-reviewer[bot]" },
			logins(ui.build_reviewer_entries(collaborators, requests, reviews, nil))
		)
	end)

	it("ignores an unsubmitted (PENDING) review", function()
		local reviews = { { author = { login = "alice" }, state = "PENDING" } }
		assert.are.same({ "copilot-pull-request-reviewer[bot]" }, logins(ui.build_reviewer_entries({}, {}, reviews, nil)))
	end)

	it("keeps requested and reviewed users when the collaborator list is empty", function()
		local requests = { { login = "carol" } }
		local reviews = { { author = { login = "bob" }, state = "APPROVED" } }
		assert.are.same(
			{ "bob", "carol", "copilot-pull-request-reviewer[bot]" },
			logins(ui.build_reviewer_entries({}, requests, reviews, nil))
		)
	end)

	it("skips JSON null entries and authors", function()
		local reviews = { vim.NIL, { author = vim.NIL, state = "APPROVED" } }
		local result = ui.build_reviewer_entries({ vim.NIL, { login = vim.NIL } }, { vim.NIL }, reviews, nil)
		assert.are.same({ "copilot-pull-request-reviewer[bot]" }, logins(result))
	end)
end)

describe("build_label_entries", function()
	it("puts applied labels first and sorts each group by name case-insensitively", function()
		local repo_labels = {
			{ name = "enhancement" },
			{ name = "Bug", description = "Something is broken" },
			{ name = "docs" },
			{ name = "area/ui" },
		}
		local result = ui.build_label_entries(repo_labels, { { name = "enhancement" }, { name = "Bug" } })
		local names = {}
		for _, e in ipairs(result) do
			table.insert(names, e.name .. (e.applied and "*" or ""))
		end
		assert.are.same({ "Bug*", "enhancement*", "area/ui", "docs" }, names)
		assert.are.equal("Something is broken", result[1].description)
	end)

	it("keeps a PR label missing from the repository listing so it can be removed", function()
		local result = ui.build_label_entries({}, { { name = "legacy" } })
		assert.are.same({ { name = "legacy", applied = true } }, result)
	end)

	it("drops empty or null descriptions and entries without a name", function()
		local result = ui.build_label_entries(
			{ { name = "a", description = "" }, { name = "b", description = vim.NIL }, {} },
			{}
		)
		assert.are.same({ { name = "a", applied = false }, { name = "b", applied = false } }, result)
	end)
end)

describe("format_review_state_label", function()
	it("lowercases the state and replaces underscores with spaces", function()
		assert.are.equal("changes requested", format.format_review_state_label("CHANGES_REQUESTED"))
		assert.are.equal("approved", format.format_review_state_label("APPROVED"))
	end)
end)

describe("format_reviewer_detail", function()
	it("states the request and the latest review separately", function()
		assert.are.equal("review requested, last review: dismissed", format.format_reviewer_detail(true, "DISMISSED"))
		assert.are.equal("last review: changes requested", format.format_reviewer_detail(false, "CHANGES_REQUESTED"))
		assert.are.equal("review requested", format.format_reviewer_detail(true, nil))
	end)

	it("returns nil for a user neither requested nor reviewed", function()
		assert.is_nil(format.format_reviewer_detail(false, nil))
	end)
end)

describe("format_toggle_entry", function()
	it("puts the mark before the name", function()
		assert.are.equal("● bug", ui.format_toggle_entry("bug", "●"))
		assert.are.equal("○ bug", ui.format_toggle_entry("bug", "○"))
	end)

	it("appends the detail in parentheses when present", function()
		assert.are.equal(
			"✓ @alice  (last review: approved)",
			ui.format_toggle_entry("@alice", "✓", "last review: approved")
		)
		assert.are.equal("○ docs", ui.format_toggle_entry("docs", "○", ""))
	end)
end)

describe("reviewer status marks", function()
	it("are all one cell wide, so the names after them line up", function()
		for _, state in ipairs({ "APPROVED", "CHANGES_REQUESTED", "COMMENTED", "DISMISSED", "PENDING", "X" }) do
			assert.are.equal(1, vim.fn.strdisplaywidth((ui.format_review_status(state))), state)
			assert.are.equal(1, vim.fn.strdisplaywidth((ui.format_reviewer_mark(false, state))), state)
		end
		assert.are.equal(1, vim.fn.strdisplaywidth((ui.format_reviewer_mark(true, nil))))
	end)
end)

describe("format_reviewer_mark", function()
	it("shows a pending request as a yellow dot with a normal name regardless of the previous review", function()
		assert.are.same({ "●", "DiagnosticWarn" }, { format.format_reviewer_mark(true, "APPROVED") })
		assert.are.same({ "●", "DiagnosticWarn" }, { format.format_reviewer_mark(true, nil) })
	end)

	it("shows an approval as a green check with a green name", function()
		assert.are.same({ "✓", "DiagnosticOk", "DiagnosticOk" }, { format.format_reviewer_mark(false, "APPROVED") })
	end)

	it("shows the other review states with their own marks and, except dismissed, a grey name", function()
		-- A dismissed review keeps the normal name colour
		assert.are.same({ "↻", "Comment" }, { format.format_reviewer_mark(false, "DISMISSED") })
		assert.are.same(
			{ "✗", "DiagnosticError", "Comment" },
			{ format.format_reviewer_mark(false, "CHANGES_REQUESTED") }
		)
		assert.are.same(
			{ format.COMMENTED_MARK, "DiagnosticInfo", "Comment" },
			{ format.format_reviewer_mark(false, "COMMENTED") }
		)
	end)

	it("shows a grey open circle and name for a user neither requested nor reviewed", function()
		assert.are.same({ "○", "Comment", "Comment" }, { format.format_reviewer_mark(false, nil) })
	end)
end)

describe("build_overview_left_lines footer", function()
	it("names what the C menu offers", function()
		local result = ui.build_overview_left_lines({ number = 1, title = "T", body = "B" }, {}, function(s)
			return s
		end)
		local footer = result.lines[#result.lines]
		assert.is_truthy(footer:find("C: comment/reviewer/label", 1, true))
		assert.is_truthy(footer:find("q: close", 1, true))
	end)
end)

describe("build_reviewers_summary", function()
	it("returns correct count for all approved", function()
		local reviewers = {
			{ login = "alice", state = "APPROVED" },
			{ login = "bob", state = "APPROVED" },
		}
		assert.are.equal("2/2 approved", ui.build_reviewers_summary(reviewers))
	end)

	it("returns correct count for mixed states", function()
		local reviewers = {
			{ login = "alice", state = "APPROVED" },
			{ login = "bob", state = "PENDING" },
			{ login = "charlie", state = "CHANGES_REQUESTED" },
		}
		assert.are.equal("1/3 approved", ui.build_reviewers_summary(reviewers))
	end)

	it("returns correct count for none approved", function()
		local reviewers = {
			{ login = "alice", state = "PENDING" },
		}
		assert.are.equal("0/1 approved", ui.build_reviewers_summary(reviewers))
	end)

	it("returns empty string for empty list", function()
		assert.are.equal("", ui.build_reviewers_summary({}))
	end)
end)

describe("calculate_comments_height", function()
	it("returns min_height when line_count is smaller", function()
		assert.are.equal(5, ui.calculate_comments_height(2, 5, 20))
	end)

	it("returns line_count when within range", function()
		assert.are.equal(10, ui.calculate_comments_height(10, 5, 20))
	end)

	it("returns max_height when line_count exceeds it", function()
		assert.are.equal(20, ui.calculate_comments_height(30, 5, 20))
	end)
end)

describe("calculate_reply_window_dimensions", function()
	it("calculates dimensions with defaults", function()
		local dim = ui.calculate_reply_window_dimensions(100, 50, 10)
		assert.are.equal(60, dim.width) -- 100 * 0.6
		assert.are.equal(10, dim.upper_height)
		assert.are.equal(5, dim.lower_height)
	end)

	it("clamps upper_height to max_upper_pct", function()
		local dim = ui.calculate_reply_window_dimensions(100, 50, 100)
		assert.are.equal(25, dim.upper_height) -- 50 * 0.5
	end)

	it("respects custom options", function()
		local dim = ui.calculate_reply_window_dimensions(100, 50, 10, {
			width_pct = 0.8,
			lower_height = 10,
		})
		assert.are.equal(80, dim.width)
		assert.are.equal(10, dim.lower_height)
	end)
end)

describe("format_reply_comments_for_display", function()
	local identity = function(s)
		return s or ""
	end

	it("formats single comment with header", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "test" },
		}
		local result = ui.format_reply_comments_for_display(comments, identity)
		assert.are.equal("@alice (2024-01-01):", result.lines[1])
		assert.are.equal("test", result.lines[2])
	end)

	it("includes author highlight range", function()
		local comments = {
			{ user = { login = "bob" }, created_at = "2024-01-01", body = "x" },
		}
		local result = ui.format_reply_comments_for_display(comments, identity)
		local author_hl = result.hl_ranges[1]
		assert.are.equal(0, author_hl.line)
		assert.are.equal(0, author_hl.col_start)
		assert.are.equal(4, author_hl.col_end) -- "@bob"
		assert.are.equal("ReviewCommentAuthor", author_hl.hl)
	end)

	it("includes timestamp highlight range", function()
		local comments = {
			{ user = { login = "bob" }, created_at = "2024-01-01", body = "x" },
		}
		local result = ui.format_reply_comments_for_display(comments, identity)
		local ts_hl = result.hl_ranges[2]
		assert.are.equal("ReviewCommentTimestamp", ts_hl.hl)
	end)

	it("adds separator between multiple comments", function()
		local comments = {
			{ user = { login = "a" }, created_at = "d1", body = "x" },
			{ user = { login = "b" }, created_at = "d2", body = "y" },
		}
		local result = ui.format_reply_comments_for_display(comments, identity)
		assert.are.equal(string.rep("-", 40), result.lines[4])
	end)

	it("extends the separator to the given width", function()
		local comments = {
			{ user = { login = "a" }, created_at = "d1", body = "x" },
			{ user = { login = "b" }, created_at = "d2", body = "y" },
		}
		local result = ui.format_reply_comments_for_display(comments, identity, 87)
		assert.are.equal(string.rep("-", 87), result.lines[4])
	end)

	it("strips CRLF from body", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "line1\r\nline2" },
		}
		local result = ui.format_reply_comments_for_display(comments, identity)
		assert.are.equal("line1", result.lines[2])
		assert.are.equal("line2", result.lines[3])
		for _, line in ipairs(result.lines) do
			assert.is_nil(line:find("\r"), "Line should not contain CR")
		end
	end)
end)

describe("calculate_comment_browser_layout", function()
	it("returns 3-pane layout with correct structure", function()
		local layout = ui.calculate_comment_browser_layout(200, 50, 80, 80)
		assert.is_table(layout.left)
		assert.is_table(layout.right_upper)
		assert.is_table(layout.right_lower)
		assert.is_number(layout.left.width)
		assert.is_number(layout.right_upper.width)
		assert.is_number(layout.right_lower.width)
	end)

	it("right panes share same width", function()
		local layout = ui.calculate_comment_browser_layout(200, 50, 80, 80)
		assert.are.equal(layout.right_upper.width, layout.right_lower.width)
	end)

	it("right panes share same col", function()
		local layout = ui.calculate_comment_browser_layout(200, 50, 80, 80)
		assert.are.equal(layout.right_upper.col, layout.right_lower.col)
	end)

	it("right_lower.row = right_upper.row + right_upper.height + 2 (borders only, no blank gap)", function()
		local layout = ui.calculate_comment_browser_layout(200, 50, 80, 80)
		assert.are.equal(layout.right_upper.row + layout.right_upper.height + 2, layout.right_lower.row)
	end)

	it("upper + lower height + 2 border rows equals total height", function()
		local layout = ui.calculate_comment_browser_layout(200, 50, 80, 80)
		assert.are.equal(layout.left.height, layout.right_upper.height + layout.right_lower.height + 2)
	end)

	it("left + right widths + 4 border chars fits in total", function()
		local layout = ui.calculate_comment_browser_layout(200, 50, 80, 80)
		-- Total width = left_width + 2 (left border) + right_width + 2 (right border)
		local total = layout.left.width + layout.right_upper.width + 4
		assert.is_true(total <= math.floor(200 * 80 / 100) + 4) -- within expected range
	end)

	it("enforces minimum dimensions for small terminal", function()
		local layout = ui.calculate_comment_browser_layout(60, 15, 100, 100)
		assert.is_true(layout.left.width >= 20)
		assert.is_true(layout.right_upper.width >= 25)
		assert.is_true(layout.right_upper.height >= 5)
		assert.is_true(layout.right_lower.height >= 5)
	end)

	it("right pane starts after left pane with 2 border chars", function()
		local layout = ui.calculate_comment_browser_layout(200, 50, 80, 80)
		assert.are.equal(layout.left.col + layout.left.width + 2, layout.right_upper.col)
	end)
end)

describe("format_comment_browser_list", function()
	it("shows ranges for normal, pending and outdated review threads", function()
		for _, flags in ipairs({ {}, { is_pending = true }, { is_outdated = true } }) do
			local entry = vim.tbl_extend("force", {
				type = "review",
				path = "a.lua",
				start_line = 15,
				line = 20,
				author = "me",
				last_ts = "2026-01-01",
			}, flags)
			for _, show in ipairs({ true, false }) do
				local result = format.format_comment_browser_list({ entry }, function(s)
					return s
				end, { show = show })
				assert.is_truthy(result.lines[1]:find("a.lua:L15-L20", 1, true))
			end
		end
	end)
	local id_fn = function(s)
		return s or ""
	end

	it("returns one line per entry", function()
		local entries = {
			{
				type = "review",
				last_ts = "2024-01-01T00:00:00Z",
				author = "alice",
				path = "src/a.lua",
				line = 10,
				is_pending = false,
			},
			{ type = "issue", last_ts = "2024-01-02T00:00:00Z", author = "bob", is_pending = false },
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.are.equal(2, #result.lines)
	end)

	it("formats review entry with author and path", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "alice", path = "src/a.lua", line = 10, is_pending = false },
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_truthy(result.lines[1]:find("@alice"))
		assert.is_truthy(result.lines[1]:find("src/a.lua:10"))
	end)

	it("formats issue entry with PR Comment label and no author", function()
		local entries = {
			{ type = "issue", last_ts = "2024-01-01", author = nil, is_pending = false },
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_truthy(result.lines[1]:find("PR Comment"))
		assert.is_falsy(result.lines[1]:find("@"))
	end)

	it("formats pending entry with [pending] label", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "alice", path = "src/a.lua", line = 5, is_pending = true },
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_truthy(result.lines[1]:find("%[pending%]"))
	end)

	it("preserves full text without truncation for long paths", function()
		local long_path = "very/long/path/that/is/really/long/file.lua"
		local entries = {
			{
				type = "review",
				last_ts = "2024-01-01",
				author = "alice",
				path = long_path,
				line = 10,
				is_pending = false,
			},
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_truthy(result.lines[1]:find(long_path, 1, true))
		assert.is_falsy(result.lines[1]:find("%.%.%."))
	end)

	it("includes highlight ranges for PR Comment", function()
		local entries = {
			{ type = "issue", last_ts = "2024-01-01", author = nil, is_pending = false },
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_true(#result.hl_ranges > 0)
		assert.are.equal("DiagnosticInfo", result.hl_ranges[1].hl)
	end)

	it("includes highlight ranges for pending", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "a", path = "f.lua", line = 1, is_pending = true },
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_true(#result.hl_ranges > 0)
		assert.are.equal("DiagnosticHint", result.hl_ranges[1].hl)
	end)

	it("formats outdated entry with [outdated] label", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "a", path = "f.lua", line = 1, is_outdated = true },
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_true(result.lines[1]:find("%[outdated%]") ~= nil)
		assert.is_true(#result.hl_ranges > 0)
		assert.are.equal("Comment", result.hl_ranges[1].hl)
	end)

	it("shows pending over outdated when both are true", function()
		local entries = {
			{
				type = "review",
				last_ts = "2024-01-01",
				author = "a",
				path = "f.lua",
				line = 1,
				is_pending = true,
				is_outdated = true,
			},
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		-- Pending takes precedence
		assert.is_true(result.lines[1]:find("%[pending%]") ~= nil)
		assert.is_falsy(result.lines[1]:find("%[outdated%]"))
	end)

	it("does not show [outdated] for normal entries", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "alice", path = "f.lua", line = 1 },
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_falsy(result.lines[1]:find("%[outdated%]"))
		assert.is_true(result.lines[1]:find("@alice") ~= nil)
	end)

	it("returns empty lines for empty entries", function()
		local result = ui.format_comment_browser_list({}, id_fn)
		assert.are.equal(0, #result.lines)
	end)

	it("hides [outdated] label when outdated_opts.show = false", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "alice", path = "f.lua", line = 1, is_outdated = true },
		}
		local result = ui.format_comment_browser_list(entries, id_fn, { show = false })
		assert.is_falsy(result.lines[1]:find("%[outdated%]"))
		-- Should show as normal entry with author
		assert.is_true(result.lines[1]:find("@alice") ~= nil)
	end)

	it("uses custom label from outdated_opts.label", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "alice", path = "f.lua", line = 1, is_outdated = true },
		}
		local result = ui.format_comment_browser_list(entries, id_fn, { label = "[OLD]" })
		assert.is_true(result.lines[1]:find("%[OLD%]") ~= nil)
		assert.is_falsy(result.lines[1]:find("%[outdated%]"))
	end)

	it("uses custom hl_group from outdated_opts.hl_group", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "alice", path = "f.lua", line = 1, is_outdated = true },
		}
		local result = ui.format_comment_browser_list(entries, id_fn, { hl_group = "Error" })
		assert.are.equal("Error", result.hl_ranges[1].hl)
	end)

	it("appends [resolved] label to resolved review entries", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "alice", path = "f.lua", line = 1, is_resolved = true },
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_truthy(result.lines[1]:find("@alice"))
		assert.is_truthy(result.lines[1]:find("%[resolved%]$"))
		local last_hl = result.hl_ranges[#result.hl_ranges]
		assert.are.equal("DiagnosticOk", last_hl.hl)
	end)

	it("shows both [outdated] and [resolved] when a thread is outdated and resolved", function()
		local entries = {
			{
				type = "review",
				last_ts = "2024-01-01",
				author = "a",
				path = "f.lua",
				line = 1,
				is_outdated = true,
				is_resolved = true,
			},
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_truthy(result.lines[1]:find("%[outdated%]"))
		assert.is_truthy(result.lines[1]:find("%[resolved%]"))
	end)

	it("shows [resolved] alongside [pending] for pending replies to resolved threads", function()
		local entries = {
			{
				type = "review",
				last_ts = "2024-01-01",
				author = "a",
				path = "f.lua",
				line = 1,
				is_pending = true,
				is_resolved = true,
			},
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_truthy(result.lines[1]:find("%[pending%]"))
		assert.is_truthy(result.lines[1]:find("%[resolved%]"))
	end)

	it("places [resolved] before the draft marker", function()
		local entries = {
			{
				type = "review",
				last_ts = "2024-01-01",
				author = "a",
				path = "f.lua",
				line = 1,
				is_resolved = true,
				has_draft = true,
			},
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_truthy(result.lines[1]:find("%[resolved%]  ✎draft$"))
	end)

	it("uses custom label and hl_group from resolved_opts", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "a", path = "f.lua", line = 1, is_resolved = true },
		}
		local result = ui.format_comment_browser_list(entries, id_fn, nil, nil, { label = "[DONE]", hl_group = "Title" })
		assert.is_truthy(result.lines[1]:find("%[DONE%]"))
		assert.is_falsy(result.lines[1]:find("%[resolved%]"))
		local last_hl = result.hl_ranges[#result.hl_ranges]
		assert.are.equal("Title", last_hl.hl)
	end)

	it("does not append [resolved] to unresolved or issue entries", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-02", author = "a", path = "f.lua", line = 1 },
			{ type = "issue", last_ts = "2024-01-01", author = nil, is_pending = false },
		}
		local result = ui.format_comment_browser_list(entries, id_fn)
		assert.is_falsy(result.lines[1]:find("%[resolved%]"))
		assert.is_falsy(result.lines[2]:find("%[resolved%]"))
	end)

	it("applies format_path_fn to review entry path", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "alice", path = "lua/fude/init.lua", line = 42 },
		}
		local tail_fn = function(p)
			return p:match("[^/]+$")
		end
		local result = ui.format_comment_browser_list(entries, id_fn, nil, tail_fn)
		assert.is_truthy(result.lines[1]:find("init.lua:42"))
		assert.is_falsy(result.lines[1]:find("lua/fude/init.lua"))
	end)

	it("applies format_path_fn to pending entry path", function()
		local entries = {
			{
				type = "review",
				last_ts = "2024-01-01",
				author = "a",
				path = "lua/fude/config.lua",
				line = 5,
				is_pending = true,
			},
		}
		local tail_fn = function(p)
			return p:match("[^/]+$")
		end
		local result = ui.format_comment_browser_list(entries, id_fn, nil, tail_fn)
		assert.is_truthy(result.lines[1]:find("config.lua:5"))
		assert.is_falsy(result.lines[1]:find("lua/fude/config.lua"))
	end)

	it("applies format_path_fn to outdated entry path", function()
		local entries = {
			{
				type = "review",
				last_ts = "2024-01-01",
				author = "a",
				path = "lua/fude/ui.lua",
				line = 10,
				is_outdated = true,
			},
		}
		local tail_fn = function(p)
			return p:match("[^/]+$")
		end
		local result = ui.format_comment_browser_list(entries, id_fn, nil, tail_fn)
		assert.is_truthy(result.lines[1]:find("ui.lua:10"))
		assert.is_falsy(result.lines[1]:find("lua/fude/ui.lua"))
	end)

	it("uses identity when format_path_fn is nil", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "alice", path = "lua/fude/init.lua", line = 42 },
		}
		local result = ui.format_comment_browser_list(entries, id_fn, nil, nil)
		assert.is_truthy(result.lines[1]:find("lua/fude/init.lua:42"))
	end)

	it("falls back to original path when format_path_fn returns nil", function()
		local entries = {
			{ type = "review", last_ts = "2024-01-01", author = "alice", path = "lua/fude/init.lua", line = 42 },
		}
		local nil_fn = function()
			return nil
		end
		local result = ui.format_comment_browser_list(entries, id_fn, nil, nil_fn)
		assert.is_truthy(result.lines[1]:find("lua/fude/init.lua:42"))
	end)
end)

describe("format_comment_browser_thread", function()
	local id_fn = function(s)
		return s or ""
	end

	it("formats review comment thread", function()
		local entry = {
			type = "review",
			comments = {
				{ id = 1, user = { login = "alice" }, created_at = "2024-01-01", body = "fix this" },
			},
		}
		local all_comments = {
			{ id = 1, user = { login = "alice" }, created_at = "2024-01-01", body = "fix this", in_reply_to_id = nil },
		}
		local result = ui.format_comment_browser_thread(entry, all_comments, {}, id_fn)
		assert.is_true(#result.lines > 0)
		assert.is_truthy(result.lines[1]:find("@alice"))
	end)

	it("formats issue comments showing all issue comments", function()
		local entry = {
			type = "issue",
			comments = {
				{ id = 10, user = { login = "bob" }, created_at = "2024-01-01", body = "great work" },
			},
		}
		local all_issue_comments = {
			{ id = 10, user = { login = "bob" }, created_at = "2024-01-01", body = "great work" },
			{ id = 11, user = { login = "carol" }, created_at = "2024-01-02", body = "thanks" },
		}
		local result = ui.format_comment_browser_thread(entry, {}, all_issue_comments, id_fn)
		assert.is_true(#result.lines > 0)
		-- Both issue comments should be shown
		local has_bob = false
		local has_carol = false
		for _, line in ipairs(result.lines) do
			if line:find("@bob") then
				has_bob = true
			end
			if line:find("@carol") then
				has_carol = true
			end
		end
		assert.is_true(has_bob)
		assert.is_true(has_carol)
	end)

	it("returns placeholder for empty comment", function()
		local entry = { type = "review", comments = {} }
		local result = ui.format_comment_browser_thread(entry, {}, {}, id_fn)
		assert.is_true(#result.lines > 0)
	end)

	it("passes the separator width to the thread display", function()
		local entry = { type = "issue", comments = {} }
		local all_issue_comments = {
			{ id = 10, user = { login = "bob" }, created_at = "2024-01-01", body = "a" },
			{ id = 11, user = { login = "carol" }, created_at = "2024-01-02", body = "b" },
		}
		local result = ui.format_comment_browser_thread(entry, {}, all_issue_comments, id_fn, 64)
		assert.are.equal(string.rep("-", 64), result.lines[4])
	end)
end)

describe("build_comment_separator", function()
	it("spans the given width", function()
		assert.are.equal(string.rep("-", 72), format.build_comment_separator(72))
	end)

	it("falls back to the default width without a number", function()
		assert.are.equal(string.rep("-", format.DEFAULT_SEPARATOR_WIDTH), format.build_comment_separator(nil))
	end)

	it("keeps at least one character for a non-positive width", function()
		assert.are.equal("-", format.build_comment_separator(0))
		assert.are.equal("-", format.build_comment_separator(-5))
	end)
end)

describe("parse_markdown_line", function()
	-- Note: These tests require markdown_inline parser to be available
	-- If parser is not available, parse_markdown_line returns nil

	it("returns nil for empty string", function()
		local result = ui.parse_markdown_line("")
		assert.is_nil(result)
	end)

	it("returns nil for nil input", function()
		local result = ui.parse_markdown_line(nil)
		assert.is_nil(result)
	end)

	it("returns nil for plain text without markdown", function()
		local result = ui.parse_markdown_line("just plain text")
		-- With parser: returns nil (no segments)
		-- Without parser: returns nil
		-- Either way, nil is expected
		assert.is_nil(result)
	end)

	-- The following tests are conditional on parser availability
	it("parses bold text when parser available", function()
		local result = ui.parse_markdown_line("**bold** text")
		if result then
			assert.is_true(#result >= 1)
			local found_bold = false
			for _, seg in ipairs(result) do
				if seg.hl_type == "bold" then
					found_bold = true
				end
			end
			assert.is_true(found_bold)
		end
	end)

	it("parses italic text when parser available", function()
		local result = ui.parse_markdown_line("*italic* text")
		if result then
			assert.is_true(#result >= 1)
			local found_italic = false
			for _, seg in ipairs(result) do
				if seg.hl_type == "italic" then
					found_italic = true
				end
			end
			assert.is_true(found_italic)
		end
	end)

	it("parses code span when parser available", function()
		local result = ui.parse_markdown_line("`code` text")
		if result then
			assert.is_true(#result >= 1)
			local found_code = false
			for _, seg in ipairs(result) do
				if seg.hl_type == "code" then
					found_code = true
				end
			end
			assert.is_true(found_code)
		end
	end)

	it("parses inline link when parser available", function()
		local result = ui.parse_markdown_line("[text](url)")
		if result then
			assert.is_true(#result >= 1)
			local found_link = false
			for _, seg in ipairs(result) do
				if seg.hl_type == "link" or seg.hl_type == "link_url" then
					found_link = true
				end
			end
			assert.is_true(found_link)
		end
	end)
end)

describe("build_highlighted_chunks", function()
	it("returns single chunk with base_hl when no segments", function()
		local chunks = ui.build_highlighted_chunks("plain text", nil, "Comment", {})
		assert.are.equal(1, #chunks)
		assert.are.equal("plain text", chunks[1][1])
		assert.are.equal("Comment", chunks[1][2])
	end)

	it("returns single chunk for empty segments", function()
		local chunks = ui.build_highlighted_chunks("plain text", {}, "Comment", {})
		assert.are.equal(1, #chunks)
		assert.are.equal("plain text", chunks[1][1])
	end)

	it("splits line at segment boundaries", function()
		local segments = {
			{ start_col = 0, end_col = 4, hl_type = "bold" },
		}
		local md_hl = { bold = "@markup.strong" }
		local chunks = ui.build_highlighted_chunks("**ab** cd", segments, "Comment", md_hl)
		-- First chunk should be the bold segment
		assert.are.equal("**ab", chunks[1][1])
		assert.are.equal("@markup.strong", chunks[1][2])
	end)

	it("handles multiple segments", function()
		local segments = {
			{ start_col = 0, end_col = 4, hl_type = "bold" },
			{ start_col = 5, end_col = 11, hl_type = "italic" },
		}
		local md_hl = { bold = "@markup.strong", italic = "@markup.italic" }
		local chunks = ui.build_highlighted_chunks("bold *text*", segments, "Comment", md_hl)
		assert.is_true(#chunks >= 2)
	end)

	it("handles segment in middle of line", function()
		local segments = {
			{ start_col = 5, end_col = 9, hl_type = "code" },
		}
		local md_hl = { code = "@markup.raw" }
		local chunks = ui.build_highlighted_chunks("text `cd` end", segments, "Comment", md_hl)
		-- Should have: "text " (base), "`cd`" (code), " end" (base)
		assert.are.equal(3, #chunks)
		assert.are.equal("text ", chunks[1][1])
		assert.are.equal("Comment", chunks[1][2])
		assert.are.equal("`cd`", chunks[2][1])
		assert.are.equal("@markup.raw", chunks[2][2])
		assert.are.equal(" end", chunks[3][1])
		assert.are.equal("Comment", chunks[3][2])
	end)

	it("uses base_hl when hl_type not in md_hl", function()
		local segments = {
			{ start_col = 0, end_col = 4, hl_type = "unknown" },
		}
		local md_hl = {}
		local chunks = ui.build_highlighted_chunks("text", segments, "Comment", md_hl)
		assert.are.equal("Comment", chunks[1][2])
	end)
end)

describe("apply_markdown_highlight_to_line", function()
	it("returns single chunk when md_enabled is false", function()
		local chunks, in_block = ui.apply_markdown_highlight_to_line("**bold**", false, "Comment", {}, false)
		assert.are.equal(1, #chunks)
		assert.are.equal("**bold**", chunks[1][1])
		assert.are.equal("Comment", chunks[1][2])
		assert.is_false(in_block)
	end)

	it("returns single chunk when in_code_block is true", function()
		local chunks, in_block = ui.apply_markdown_highlight_to_line("**bold**", true, "Comment", {}, true)
		assert.are.equal(1, #chunks)
		assert.are.equal("**bold**", chunks[1][1])
		assert.is_true(in_block)
	end)

	it("toggles code block state on fence", function()
		local _, in_block = ui.apply_markdown_highlight_to_line("```", false, "Comment", {}, true)
		assert.is_true(in_block)

		_, in_block = ui.apply_markdown_highlight_to_line("```", true, "Comment", {}, true)
		assert.is_false(in_block)
	end)

	it("returns fence line with base_hl", function()
		local chunks, _ = ui.apply_markdown_highlight_to_line("```python", false, "Comment", {}, true)
		assert.are.equal("```python", chunks[1][1])
		assert.are.equal("Comment", chunks[1][2])
	end)

	it("processes markdown when enabled and not in code block", function()
		local md_hl = { bold = "@markup.strong" }
		-- Without parser, returns single chunk
		-- With parser, may return multiple chunks
		local chunks, in_block = ui.apply_markdown_highlight_to_line("**bold** text", false, "Comment", md_hl, true)
		assert.is_table(chunks)
		assert.is_true(#chunks >= 1)
		assert.is_false(in_block)
	end)
end)

describe("build_range_start_marker", function()
	it("points down to the comment drawn on the last line", function()
		assert.are.equal("↓ comment L20-L29", ui.build_range_start_marker(20, 29))
	end)

	it("returns an empty string for a single line", function()
		assert.are.equal("", ui.build_range_start_marker(29, 29))
	end)
end)

describe("format_line_range", function()
	it("formats a multi-line range", function()
		assert.are.equal("L20-L29", ui.format_line_range(20, 29))
	end)

	it("returns nil for a single line", function()
		assert.is_nil(ui.format_line_range(29, 29))
	end)

	it("returns nil for a reversed or non-numeric range", function()
		assert.is_nil(ui.format_line_range(29, 20))
		assert.is_nil(ui.format_line_range(nil, 20))
		assert.is_nil(ui.format_line_range(vim.NIL, 20))
	end)
end)

describe("format_comments_for_inline", function()
	local identity = function(s)
		return s or ""
	end

	it("returns virt_lines for a single comment", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "looks good" },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		assert.is_table(result.virt_lines)
		-- top border + header + body + bottom border
		assert.is_true(#result.virt_lines >= 4)
	end)

	it("includes author in header line", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "test" },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		-- Header is 2nd line (after top border)
		local header = result.virt_lines[2]
		local found_author = false
		for _, chunk in ipairs(header) do
			if chunk[1]:find("@alice") then
				found_author = true
				break
			end
		end
		assert.is_true(found_author)
	end)

	it("includes timestamp in header line", function()
		local comments = {
			{ user = { login = "bob" }, created_at = "2024-01-01", body = "x" },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		-- Header is 2nd line (after top border)
		local header = result.virt_lines[2]
		local found_ts = false
		for _, chunk in ipairs(header) do
			if chunk[1]:find("2024%-01%-01") then
				found_ts = true
				break
			end
		end
		assert.is_true(found_ts)
	end)

	it("includes pending label in top border for pending comments", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "pending", is_pending = true },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		-- Top border is 1st line and should contain [pending]
		local top_border = result.virt_lines[1]
		local found_pending = false
		for _, chunk in ipairs(top_border) do
			if chunk[1]:find("%[pending%]") then
				found_pending = true
				break
			end
		end
		assert.is_true(found_pending)
	end)

	local function find_in_top_border(result, pattern)
		for _, chunk in ipairs(result.virt_lines[1]) do
			if chunk[1]:find(pattern) then
				return true
			end
		end
		return false
	end

	local function find_in_border_at(result, box_index, pattern)
		-- Each comment box's top border is the line following the previous box.
		-- Scan all virt_lines chunks belonging to the given box's top border by
		-- matching the "╭─ Comment" prefix occurrence order.
		local seen = 0
		for _, vline in ipairs(result.virt_lines) do
			local text = ""
			for _, chunk in ipairs(vline) do
				text = text .. chunk[1]
			end
			if text:find("╭") then
				seen = seen + 1
				if seen == box_index then
					return text:find(pattern) ~= nil
				end
			end
		end
		return false
	end

	it("shows [resolved thread] on a resolved thread head (no in_reply_to_id)", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "done", is_resolved = true },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		assert.is_true(find_in_top_border(result, "%[resolved thread%]"))
	end)

	it("shows [resolved thread] only on the head, not on resolved replies", function()
		-- A resolved thread: root (oldest, no in_reply_to_id) + reply. is_resolved
		-- is propagated to both, but only the head box should carry the label.
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "root", is_resolved = true },
			{
				user = { login = "bob" },
				created_at = "2024-01-02",
				body = "reply",
				is_resolved = true,
				in_reply_to_id = 1,
			},
		}
		local result = ui.format_comments_for_inline(comments, identity)
		assert.is_true(find_in_border_at(result, 1, "%[resolved thread%]"), "head box should show the label")
		assert.is_false(find_in_border_at(result, 2, "%[resolved thread%]"), "reply box should not show the label")
	end)

	it("shows the line range of a multi-line comment in the top border", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "x", start_line = 20, line = 29 },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		assert.is_true(find_in_top_border(result, "Comment L20%-L29 ─"))
	end)

	it("puts the line range before the pending label", function()
		local comments = {
			{
				user = { login = "alice" },
				created_at = "2024-01-01",
				body = "x",
				start_line = 20,
				line = 29,
				is_pending = true,
			},
		}
		local result = ui.format_comments_for_inline(comments, identity)
		assert.is_true(find_in_top_border(result, "Comment L20%-L29 %[pending%]"))
	end)

	it("does not show a line range for a single-line comment", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "x", line = 29 },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		assert.is_false(find_in_top_border(result, "L29"))
	end)

	it("shows the line range only on the thread head, not on replies", function()
		local comments = {
			{ id = 1, user = { login = "alice" }, created_at = "2024-01-01", body = "root", start_line = 3, line = 8 },
			{
				id = 2,
				user = { login = "bob" },
				created_at = "2024-01-02",
				body = "reply",
				start_line = 3,
				line = 8,
				in_reply_to_id = 1,
			},
		}
		local result = ui.format_comments_for_inline(comments, identity)
		assert.is_true(find_in_border_at(result, 1, "L3%-L8"), "head box should show the range")
		assert.is_false(find_in_border_at(result, 2, "L3%-L8"), "reply box should not show the range")
	end)

	it("prefers pending label over resolved label in top border", function()
		local comments = {
			{
				user = { login = "alice" },
				created_at = "2024-01-01",
				body = "x",
				is_pending = true,
				is_resolved = true,
			},
		}
		local result = ui.format_comments_for_inline(comments, identity)
		assert.is_true(find_in_top_border(result, "%[pending%]"))
		assert.is_false(find_in_top_border(result, "%[resolved thread%]"))
	end)

	it("splits multiline body", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "line1\nline2\nline3" },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		-- top border + header + 3 body lines + bottom border
		assert.are.equal(6, #result.virt_lines)
	end)

	it("displays all body lines without truncation", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "1\n2\n3\n4\n5\n6\n7" },
		}
		local result = ui.format_comments_for_inline(comments, identity, {})
		-- top border + header + 7 body lines + bottom border = 10 lines
		assert.are.equal(10, #result.virt_lines)
	end)

	it("has horizontal border lines", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "first" },
			{ user = { login = "bob" }, created_at = "2024-01-02", body = "second" },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		-- Check for border lines (─)
		local border_count = 0
		for _, vline in ipairs(result.virt_lines) do
			if vline[1] and vline[1][1]:find("─") then
				border_count = border_count + 1
			end
		end
		-- Each comment has top and bottom border, so at least 4 for 2 comments
		assert.is_true(border_count >= 4)
	end)

	it("uses custom highlight groups", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "test" },
		}
		local result = ui.format_comments_for_inline(comments, identity, {
			hl_group = "CustomBody",
			author_hl = "CustomAuthor",
			timestamp_hl = "CustomTimestamp",
		})
		-- Header is 2nd line (after top border)
		local header = result.virt_lines[2]
		local found_custom_author = false
		local found_custom_ts = false
		for _, chunk in ipairs(header) do
			if chunk[2] == "CustomAuthor" then
				found_custom_author = true
			end
			if chunk[2] == "CustomTimestamp" then
				found_custom_ts = true
			end
		end
		assert.is_true(found_custom_author)
		assert.is_true(found_custom_ts)
	end)

	it("hides author when show_author is false", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "test" },
		}
		local result = ui.format_comments_for_inline(comments, identity, { show_author = false })
		-- Check all lines for author
		local found_author = false
		for _, vline in ipairs(result.virt_lines) do
			for _, chunk in ipairs(vline) do
				if chunk[1]:find("@alice") then
					found_author = true
					break
				end
			end
		end
		assert.is_false(found_author)
	end)

	it("hides timestamp when show_timestamp is false", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "test" },
		}
		local result = ui.format_comments_for_inline(comments, identity, { show_timestamp = false })
		-- Check all lines for timestamp
		local found_ts = false
		for _, vline in ipairs(result.virt_lines) do
			for _, chunk in ipairs(vline) do
				if chunk[1]:find("2024%-01%-01") then
					found_ts = true
					break
				end
			end
		end
		assert.is_false(found_ts)
	end)

	it("handles nil body", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = nil },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		assert.is_table(result.virt_lines)
		-- top border + header + bottom border
		assert.is_true(#result.virt_lines >= 3)
	end)

	it("handles CRLF in body", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "line1\r\nline2" },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		-- top border + header + 2 body lines + bottom border
		assert.are.equal(5, #result.virt_lines)
		-- No CR should remain
		for _, vline in ipairs(result.virt_lines) do
			for _, chunk in ipairs(vline) do
				assert.is_nil(chunk[1]:find("\r"))
			end
		end
	end)

	it("uses 'unknown' for missing user", function()
		local comments = {
			{ user = nil, created_at = "2024-01-01", body = "test" },
		}
		local result = ui.format_comments_for_inline(comments, identity)
		-- Header is 2nd line (after top border)
		local header = result.virt_lines[2]
		local found_unknown = false
		for _, chunk in ipairs(header) do
			if chunk[1]:find("@unknown") then
				found_unknown = true
				break
			end
		end
		assert.is_true(found_unknown)
	end)

	it("returns empty virt_lines for empty comments", function()
		local result = ui.format_comments_for_inline({}, identity)
		assert.are.equal(0, #result.virt_lines)
	end)

	it("accepts markdown_highlight option", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "**bold** text" },
		}
		-- Should not error with markdown_highlight = true
		local result = ui.format_comments_for_inline(comments, identity, { markdown_highlight = true })
		assert.is_table(result.virt_lines)
	end)

	it("accepts markdown_highlight = false option", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "**bold** text" },
		}
		local result = ui.format_comments_for_inline(comments, identity, { markdown_highlight = false })
		assert.is_table(result.virt_lines)
		-- Body line should have single chunk (no markdown highlighting)
		-- Body is 3rd line: top border (1), header (2), body (3)
		local body_vline = result.virt_lines[3]
		-- body_vline has: { indent, "" }, { body_text, hl }
		assert.are.equal(2, #body_vline)
	end)

	it("accepts custom markdown_hl options", function()
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "**bold**" },
		}
		local md_hl = {
			bold = "CustomBold",
			italic = "CustomItalic",
			code = "CustomCode",
		}
		local result = ui.format_comments_for_inline(comments, identity, {
			markdown_highlight = true,
			markdown_hl = md_hl,
		})
		assert.is_table(result.virt_lines)
	end)

	it("does not highlight inside code block", function()
		local comments = {
			{
				user = { login = "alice" },
				created_at = "2024-01-01",
				body = "```\n**bold**\n```",
			},
		}
		local md_hl = { bold = "CustomBold" }
		local result = ui.format_comments_for_inline(comments, identity, {
			markdown_highlight = true,
			markdown_hl = md_hl,
		})
		assert.is_table(result.virt_lines)
		-- Inside code block, **bold** should not get CustomBold highlight
		-- The middle line (```\n**bold**\n```) should be: fence, body, fence
		-- Verify no CustomBold in the body line
		local found_custom_bold = false
		for _, vline in ipairs(result.virt_lines) do
			for _, chunk in ipairs(vline) do
				if chunk[2] == "CustomBold" then
					found_custom_bold = true
				end
			end
		end
		assert.is_false(found_custom_bold)
	end)
end)

describe("should_confirm_discard", function()
	it("returns false when both empty", function()
		assert.is_false(ui.should_confirm_discard({ "" }, { "" }))
	end)

	it("returns false when current is empty and original is nil", function()
		assert.is_false(ui.should_confirm_discard({ "" }, nil))
	end)

	it("returns false when current is empty and original is empty array", function()
		assert.is_false(ui.should_confirm_discard({ "" }, {}))
	end)

	it("returns true when current is non-empty and original is nil", function()
		assert.is_true(ui.should_confirm_discard({ "hello" }, nil))
	end)

	it("returns true when current is non-empty and original is empty", function()
		assert.is_true(ui.should_confirm_discard({ "hello" }, { "" }))
	end)

	it("returns false when current equals original (unchanged)", function()
		assert.is_false(ui.should_confirm_discard({ "hello" }, { "hello" }))
	end)

	it("returns true when current differs from original", function()
		assert.is_true(ui.should_confirm_discard({ "hello" }, { "world" }))
	end)

	it("returns false when only trailing empty line differs", function()
		assert.is_false(ui.should_confirm_discard({ "hello", "" }, { "hello" }))
	end)

	it("returns false when surrounded by whitespace only", function()
		assert.is_false(ui.should_confirm_discard({ "  hello  " }, { "hello" }))
	end)

	it("returns true for multiline edits", function()
		assert.is_true(ui.should_confirm_discard({ "line1", "line2" }, { "line1" }))
	end)

	it("returns false when multiline content matches", function()
		assert.is_false(ui.should_confirm_discard({ "line1", "line2" }, { "line1", "line2" }))
	end)
end)

describe("confirm_close_with_draft", function()
	local orig_select
	local select_choice

	local function make_buf(lines)
		local buf = vim.api.nvim_create_buf(false, true)
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
		return buf
	end

	before_each(function()
		orig_select = vim.ui.select
		-- vim.ui.select stub returns the configured choice.
		vim.ui.select = function(_items, _opts, on_choice)
			on_choice(select_choice, nil)
		end
	end)

	after_each(function()
		vim.ui.select = orig_select
		select_choice = nil
	end)

	it("closes immediately without prompting when not dirty", function()
		local buf = make_buf({ "same" })
		local calls = { save = false, discard = false, close = false }
		select_choice = "should-not-be-used"
		ui.confirm_close_with_draft(buf, { "same" }, {
			allow_draft = true,
			on_save_draft = function()
				calls.save = true
			end,
			on_discard = function()
				calls.discard = true
			end,
			on_close = function()
				calls.close = true
			end,
		})
		assert.is_true(calls.close)
		assert.is_false(calls.save)
		assert.is_false(calls.discard)
		vim.api.nvim_buf_delete(buf, { force = true })
	end)

	it("saves the current text as a draft and closes when 'Save draft & close' chosen", function()
		local buf = make_buf({ "draft body", "line2" })
		local saved_text
		local closed = false
		select_choice = "Save draft & close"
		ui.confirm_close_with_draft(buf, { "" }, {
			allow_draft = true,
			on_save_draft = function(text)
				saved_text = text
			end,
			on_discard = function() end,
			on_close = function()
				closed = true
			end,
		})
		assert.equals("draft body\nline2", saved_text)
		assert.is_true(closed)
		vim.api.nvim_buf_delete(buf, { force = true })
	end)

	it("discards and closes when 'Discard & close' chosen", function()
		local buf = make_buf({ "unsaved" })
		local discarded, closed = false, false
		select_choice = "Discard & close"
		ui.confirm_close_with_draft(buf, { "" }, {
			allow_draft = true,
			on_save_draft = function() end,
			on_discard = function()
				discarded = true
			end,
			on_close = function()
				closed = true
			end,
		})
		assert.is_true(discarded)
		assert.is_true(closed)
		vim.api.nvim_buf_delete(buf, { force = true })
	end)

	it("does nothing when 'Keep editing' (nil) chosen", function()
		local buf = make_buf({ "unsaved" })
		local closed = false
		select_choice = nil
		ui.confirm_close_with_draft(buf, { "" }, {
			allow_draft = true,
			on_save_draft = function() end,
			on_discard = function() end,
			on_close = function()
				closed = true
			end,
		})
		assert.is_false(closed)
		vim.api.nvim_buf_delete(buf, { force = true })
	end)

	it("falls back to Yes/No discard when allow_draft is false", function()
		local buf = make_buf({ "unsaved" })
		local discarded, closed = false, false
		select_choice = "Yes"
		ui.confirm_close_with_draft(buf, { "" }, {
			allow_draft = false,
			on_discard = function()
				discarded = true
			end,
			on_close = function()
				closed = true
			end,
		})
		assert.is_true(discarded)
		assert.is_true(closed)
		vim.api.nvim_buf_delete(buf, { force = true })
	end)
end)

describe("prompt_close_decision", function()
	local orig_select
	local captured

	before_each(function()
		orig_select = vim.ui.select
		vim.ui.select = function(items, sopts, on_choice)
			captured = { items = items, prompt = sopts and sopts.prompt, on_choice = on_choice }
		end
	end)

	after_each(function()
		vim.ui.select = orig_select
		captured = nil
	end)

	it("uses the comment prompts by default", function()
		ui.prompt_close_decision(true, function() end, function() end)
		assert.are.equal("Unsaved comment:", captured.prompt)
		ui.prompt_close_decision(false, function() end, function() end)
		assert.are.equal("Discard comment?", captured.prompt)
	end)

	it("uses a custom unsaved prompt for the 3-way choice", function()
		ui.prompt_close_decision(true, function() end, function() end, { unsaved = "Unsaved PR:" })
		assert.are.equal("Unsaved PR:", captured.prompt)
		assert.are.same({ "Save draft & close", "Discard & close", "Keep editing" }, captured.items)
	end)

	it("uses a custom discard prompt for the Yes/No fallback", function()
		ui.prompt_close_decision(false, function() end, function() end, { discard = "Discard changes?" })
		assert.are.equal("Discard changes?", captured.prompt)
		assert.are.same({ "Yes", "No" }, captured.items)
	end)

	it("routes the chosen action to the matching handler", function()
		local saved, discarded = false, false
		ui.prompt_close_decision(true, function()
			saved = true
		end, function()
			discarded = true
		end)
		captured.on_choice("Save draft & close")
		assert.is_true(saved)
		captured.on_choice("Discard & close")
		assert.is_true(discarded)
	end)
end)

describe("open_comment_input keymaps", function()
	local config = require("fude.config")

	before_each(function()
		config.setup({})
	end)

	it("binds both q and <Esc> to cancel", function()
		ui.open_comment_input(function() end, {})
		local win = vim.api.nvim_get_current_win()
		local buf = vim.api.nvim_win_get_buf(win)
		local lhs = {}
		for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
			lhs[m.lhs] = true
		end
		vim.cmd("stopinsert")
		pcall(vim.api.nvim_win_close, win, true)
		pcall(vim.api.nvim_buf_delete, buf, { force = true })
		assert.is_true(lhs["q"], "q should be bound")
		assert.is_true(lhs["<Esc>"], "<Esc> should be bound")
	end)

	local function open_with(lines, opts)
		local calls = {}
		ui.open_comment_input(function(body, action)
			table.insert(calls, { body = body, action = action })
		end, vim.tbl_extend("force", { initial_lines = lines }, opts or {}))
		vim.cmd("stopinsert")
		local win = vim.api.nvim_get_current_win()
		return win, calls
	end

	local function press_cr(win)
		local buf = vim.api.nvim_win_get_buf(win)
		for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
			if m.lhs == "<CR>" then
				m.callback()
				return
			end
		end
		error("<CR> is not mapped")
	end

	it("<CR> submits as 'submit' when pick_submit_kind is not given", function()
		local win, calls = open_with({ "hello" })
		press_cr(win)
		assert.is_false(vim.api.nvim_win_is_valid(win))
		assert.same({ { body = "hello", action = "submit" } }, calls)
	end)

	it("<CR> passes the picked kind as the action", function()
		local win, calls = open_with({ "hello" }, {
			pick_submit_kind = function(cb)
				cb("single")
			end,
		})
		press_cr(win)
		assert.is_false(vim.api.nvim_win_is_valid(win))
		assert.same({ { body = "hello", action = "single" } }, calls)
	end)

	it("<CR> keeps the input open when the choice is cancelled", function()
		local win, calls = open_with({ "hello" }, {
			pick_submit_kind = function(cb)
				cb(nil)
			end,
		})
		press_cr(win)
		local still_open = vim.api.nvim_win_is_valid(win)
		local is_current = vim.api.nvim_get_current_win() == win
		pcall(vim.api.nvim_win_close, win, true)
		assert.is_true(still_open)
		assert.is_true(is_current)
		assert.same({}, calls)
	end)

	it("<CR> with an empty body skips the choice", function()
		local picked = false
		local win, calls = open_with({ "  " }, {
			pick_submit_kind = function(cb)
				picked = true
				cb("single")
			end,
		})
		press_cr(win)
		assert.is_false(picked)
		assert.is_false(vim.api.nvim_win_is_valid(win))
		assert.same({ { body = nil, action = "submit" } }, calls)
	end)

	it("open_comment_input calls the callback once when the discard choice is delivered twice", function()
		local orig_select = vim.ui.select
		local on_choice
		vim.ui.select = function(_, _, cb)
			on_choice = cb
		end
		local win, calls = open_with({ "" }, { allow_draft = true })
		local buf = vim.api.nvim_win_get_buf(win)
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "edited body" })
		local q_cb
		for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
			if m.lhs == "q" then
				q_cb = m.callback
			end
		end
		local ok_q = pcall(q_cb)
		local select_opened = on_choice ~= nil
		local ok1, ok2 = false, false
		if select_opened then
			ok1 = pcall(on_choice, "Discard & close")
			ok2 = pcall(on_choice, "Discard & close")
		end
		vim.ui.select = orig_select
		pcall(vim.api.nvim_win_close, win, true)
		assert.is_true(ok_q)
		assert.is_true(select_opened, "the close confirmation should be asked")
		assert.is_true(ok1)
		assert.is_true(ok2, "a second delivery of the choice should be ignored without an error")
		assert.same({ { body = nil, action = "discard" } }, calls)
	end)
end)

describe("format_comment_browser_list draft rendering", function()
	local function fmt(s)
		return s
	end

	it("renders a synthesized issue draft row", function()
		local entries = { { type = "draft", kind = "issue", last_ts = "2026-01-01T00:00:00Z", body = "x" } }
		local r = format.format_comment_browser_list(entries, fmt, nil, nil)
		assert.is_not_nil(r.lines[1]:find("[draft]", 1, true))
		assert.is_not_nil(r.lines[1]:find("PR Comment", 1, true))
	end)

	it("renders a synthesized line draft row with path:line", function()
		local entries = { { type = "draft", kind = "line", path = "a.lua", line = 5, last_ts = "t", body = "x" } }
		local r = format.format_comment_browser_list(entries, fmt, nil, nil)
		assert.is_not_nil(r.lines[1]:find("[draft]", 1, true))
		assert.is_not_nil(r.lines[1]:find("a.lua:5", 1, true))
	end)

	it("appends a draft marker to an existing entry with has_draft", function()
		local entries = { { type = "review", path = "a.lua", line = 5, last_ts = "t", author = "me", has_draft = true } }
		local r = format.format_comment_browser_list(entries, fmt, nil, nil)
		assert.is_not_nil(r.lines[1]:find("✎draft", 1, true))
	end)

	it("does not append a marker when has_draft is absent", function()
		local entries = { { type = "review", path = "a.lua", line = 5, last_ts = "t", author = "me" } }
		local r = format.format_comment_browser_list(entries, fmt, nil, nil)
		assert.is_nil(r.lines[1]:find("✎draft", 1, true))
	end)
end)

describe("format_comment_browser_thread code above the thread", function()
	local id_fn = function(s)
		return s or ""
	end
	local SEP = format.THREAD_CODE_SEPARATOR

	-- new 1..6 / old 1..5; the comment is on new line 6 (" f")
	local SINGLE_HUNK = "@@ -1,5 +1,6 @@\n a\n b\n c\n-d\n+D\n+E\n f"
	-- new 5..13; the range 10..12 holds a removed line
	local MULTI_HUNK = "@@ -5,9 +5,9 @@\n l5\n l6\n l7\n l8\n l9\n l10\n-gone\n+l11\n l12\n l13"
	local MULTI_EXPECTED = { " l7", " l8", " l9", " l10", "-gone", "+l11", " l12" }
	local AC19_HUNK = "@@ -8,3 +8,3 @@ function M.f()\n local a = 1\n-local b = 2\n+local b = 3\n return a + b"

	local function comment(fields)
		return vim.tbl_extend("force", {
			id = 1,
			path = "lua/foo.lua",
			user = { login = "alice" },
			created_at = "2024-01-01",
			body = "fix this",
		}, fields)
	end

	local function thread(comments, width)
		return format.format_comment_browser_thread({ type = "review", comments = comments }, comments, {}, id_fn, width)
	end

	--- The text after the line number column(s) of the n code lines, which
	--- follow the path line.
	local function bodies(lines, n)
		local out = {}
		for i = 2, n + 1 do
			local s = lines[i]:find(SEP, 1, true)
			table.insert(out, lines[i]:sub(s + #SEP))
		end
		return out
	end

	local function has_hl(hl_ranges, expected)
		for _, hl in ipairs(hl_ranges) do
			if vim.deep_equal(hl, expected) then
				return true
			end
		end
		return false
	end

	local function diff_hls_on(hl_ranges, line)
		local found = {}
		for _, hl in ipairs(hl_ranges) do
			if hl.line == line and (hl.hl == "DiffAdd" or hl.hl == "DiffDelete") then
				table.insert(found, hl)
			end
		end
		return found
	end

	it("format_comment_browser_thread shows the last 4 diff_hunk lines above a single-line thread", function()
		local r = thread({ comment({ line = 6, diff_hunk = SINGLE_HUNK }) })
		assert.are.equal(4, r.code.line_count)
		assert.are.same({ "-d", "+D", "+E", " f" }, bodies(r.lines, 4))
	end)

	it("format_comment_browser_thread shows diff_hunk code for an outdated single-line thread", function()
		local r = thread({ comment({ is_outdated = true, line = vim.NIL, original_line = 6, diff_hunk = SINGLE_HUNK }) })
		assert.are.equal(4, r.code.line_count)
		assert.are.same({ "-d", "+D", "+E", " f" }, bodies(r.lines, 4))
	end)

	it(
		"format_comment_browser_thread shows the commented range plus 3 preceding lines for a multi-line thread",
		function()
			local r = thread({ comment({ start_line = 10, line = 12, side = "RIGHT", diff_hunk = MULTI_HUNK }) })
			assert.are.equal(#MULTI_EXPECTED, r.code.line_count)
			assert.are.same(MULTI_EXPECTED, bodies(r.lines, #MULTI_EXPECTED))
		end
	)

	it(
		"format_comment_browser_thread shows the commented range plus 3 preceding lines for an outdated multi-line thread",
		function()
			local r = thread({
				comment({
					is_outdated = true,
					line = vim.NIL,
					start_line = vim.NIL,
					original_start_line = 10,
					original_line = 12,
					diff_hunk = MULTI_HUNK,
				}),
			})
			assert.are.equal(#MULTI_EXPECTED, r.code.line_count)
			assert.are.same(MULTI_EXPECTED, bodies(r.lines, #MULTI_EXPECTED))
		end
	)

	it("format_comment_browser_thread shows the whole diff_hunk when it is shorter than the window", function()
		local r = thread({ comment({ line = 2, diff_hunk = "@@ -1,2 +1,2 @@\n a\n b" }) })
		assert.are.equal(2, r.code.line_count)
		assert.are.same({ " a", " b" }, bodies(r.lines, 2))
		local multi = thread({ comment({ start_line = 1, line = 2, diff_hunk = "@@ -1,2 +1,2 @@\n a\n b" }) })
		assert.are.same({ " a", " b" }, bodies(multi.lines, multi.code.line_count))
	end)

	it("format_comment_browser_thread numbers diff_hunk lines with old and new line numbers", function()
		local r = thread({ comment({ line = 10, diff_hunk = AC19_HUNK }) })
		assert.are.same({
			" 8  8 │  local a = 1",
			" 9    │ -local b = 2",
			"    9 │ +local b = 3",
			"10 10 │  return a + b",
		}, vim.list_slice(r.lines, 2, 5))
	end)

	it("format_comment_browser_thread numbers a local context from the comment start line", function()
		local r = thread({ comment({ context = "foo\nbar", start_line = 41, line = 42 }) })
		assert.are.same({ "41 │ foo", "42 │ bar" }, vim.list_slice(r.lines, 2, 3))
	end)

	it("format_comment_browser_thread highlights added diff_hunk lines with DiffAdd", function()
		local r = thread({ comment({ line = 10, diff_hunk = AC19_HUNK }) })
		local p = #(" 8  8 " .. SEP)
		assert.is_true(has_hl(r.hl_ranges, { line = 3, col_start = p, col_end = -1, hl = "DiffAdd" }))
	end)

	it("format_comment_browser_thread highlights removed diff_hunk lines with DiffDelete", function()
		local r = thread({ comment({ line = 10, diff_hunk = AC19_HUNK }) })
		local p = #(" 8  8 " .. SEP)
		assert.is_true(has_hl(r.hl_ranges, { line = 2, col_start = p, col_end = -1, hl = "DiffDelete" }))
	end)

	it("format_comment_browser_thread does not highlight context lines of diff_hunk", function()
		local r = thread({ comment({ line = 10, diff_hunk = AC19_HUNK }) })
		assert.are.same({}, diff_hls_on(r.hl_ranges, 1))
		assert.are.same({}, diff_hls_on(r.hl_ranges, 4))
	end)

	it(
		"format_comment_browser_thread highlights the old/new line number columns of diff_hunk code with LineNr",
		function()
			local r = thread({ comment({ line = 10, diff_hunk = AC19_HUNK }) })
			local p = #(" 8  8 " .. SEP)
			for i = 1, 4 do
				assert.is_true(has_hl(r.hl_ranges, { line = i, col_start = 0, col_end = p, hl = "LineNr" }))
			end
		end
	)

	it("format_comment_browser_thread highlights the line number column of a local context with LineNr", function()
		local r = thread({ comment({ context = "foo\nbar", start_line = 41, line = 42 }) })
		local q = #("41 " .. SEP)
		for i = 1, 2 do
			assert.is_true(has_hl(r.hl_ranges, { line = i, col_start = 0, col_end = q, hl = "LineNr" }))
		end
	end)

	it("format_comment_browser_thread shows the saved context of a local comment", function()
		local r = thread({ comment({ context = "x = 1\ny = 2\nz = 3", start_line = 3, line = 5 }) })
		assert.are.equal(3, r.code.line_count)
		assert.are.same({ "x = 1", "y = 2", "z = 3" }, bodies(r.lines, 3))
	end)

	it("format_comment_browser_thread does not apply diff highlights to a local context", function()
		local r = thread({ comment({ context = "-a\n+b\n c", start_line = 1, line = 3 }) })
		for _, hl in ipairs(r.hl_ranges) do
			assert.is_true(hl.hl ~= "DiffAdd" and hl.hl ~= "DiffDelete")
		end
	end)

	it("format_comment_browser_thread is unchanged when the thread has no usable code", function()
		for _, fields in ipairs({ { line = 3 }, { line = 3, diff_hunk = vim.NIL }, { line = 3, diff_hunk = 123 } }) do
			local comments = { comment(fields) }
			local r = thread(comments)
			assert.are.same(format.format_reply_comments_for_display(comments, id_fn), r)
		end
	end)

	local function two_comment_thread()
		return {
			comment({ line = 10, diff_hunk = AC19_HUNK }),
			comment({ id = 2, in_reply_to_id = 1, user = { login = "bob" }, body = "done\nsecond line" }),
		}
	end

	it("format_comment_browser_thread shows the thread unchanged below the code", function()
		local comments = two_comment_thread()
		local r = thread(comments)
		local expected = format.format_reply_comments_for_display(comments, id_fn)
		local offset = r.code.line_count + 4
		assert.are.same(expected.lines, vim.list_slice(r.lines, offset + 1, #r.lines))
	end)

	it("format_comment_browser_thread shifts comment_ranges, avatar_positions and hl_ranges below the code", function()
		local comments = two_comment_thread()
		local r = thread(comments)
		local expected = format.format_reply_comments_for_display(comments, id_fn)
		local offset = r.code.line_count + 4
		assert.are.equal(2, #expected.comment_ranges)
		assert.is_true(#expected.avatar_positions > 0)
		for i, range in ipairs(expected.comment_ranges) do
			assert.are.same({
				start_line = range.start_line + offset,
				end_line = range.end_line + offset,
				index = range.index,
			}, r.comment_ranges[i])
		end
		assert.are.equal(#expected.avatar_positions, #r.avatar_positions)
		for i, pos in ipairs(expected.avatar_positions) do
			assert.are.same(vim.tbl_extend("force", pos, { line = pos.line + offset }), r.avatar_positions[i])
		end
		local thread_hls = vim.list_slice(r.hl_ranges, #r.hl_ranges - #expected.hl_ranges + 1, #r.hl_ranges)
		for i, hl in ipairs(expected.hl_ranges) do
			assert.are.same(vim.tbl_extend("force", hl, { line = hl.line + offset }), thread_hls[i])
		end
	end)

	it("format_comment_browser_thread separates the code from the thread with the comment separator", function()
		local r = thread(two_comment_thread(), 30)
		local n = r.code.line_count
		assert.are.same({ "", format.build_comment_separator(30), "" }, vim.list_slice(r.lines, n + 2, n + 4))
	end)

	it("format_comment_browser_thread takes the code from the first comment that has a diff_hunk", function()
		local r = thread({
			comment({ id = 2, in_reply_to_id = 1, line = vim.NIL, diff_hunk = vim.NIL }),
			comment({ id = 3, in_reply_to_id = 1, line = 10, diff_hunk = AC19_HUNK }),
		})
		assert.are.equal(4, r.code.line_count)
		assert.are.equal("lua/foo.lua", r.code.path)
	end)

	it("format_comment_browser_thread returns the code text without diff markers for syntax highlighting", function()
		local r = thread({ comment({ line = 10, diff_hunk = AC19_HUNK }) })
		local p = #(" 8  8 " .. SEP)
		assert.are.same({ row = 2, col = p + 1, text = "local b = 2" }, r.code.rows[2])
		local l = thread({ comment({ context = "foo", line = 7 }) })
		assert.are.same({ row = 1, col = #("7 " .. SEP), text = "foo" }, l.code.rows[1])
	end)

	it("format_comment_browser_thread shows the file path and line range above the code", function()
		local r = thread({ comment({ start_line = 10, line = 12, diff_hunk = MULTI_HUNK }) })
		assert.are.equal("lua/foo.lua:L10-L12", r.lines[1])
		assert.is_true(has_hl(r.hl_ranges, { line = 0, col_start = 0, col_end = -1, hl = "Directory" }))
	end)

	it("format_comment_browser_thread shows the original line of an outdated comment in the path line", function()
		local r = thread({ comment({ is_outdated = true, line = vim.NIL, original_line = 6, diff_hunk = SINGLE_HUNK }) })
		assert.are.equal("lua/foo.lua:L6", r.lines[1])
	end)

	it("format_comment_browser_thread shows a local comment's path line from start_line and line", function()
		local r = thread({ comment({ context = "foo\nbar", start_line = 41, line = 42 }) })
		assert.are.equal("lua/foo.lua:L41-L42", r.lines[1])
	end)

	it("format_comment_browser_thread shows the bare path when the comment has no line number", function()
		local r = thread({ comment({ line = vim.NIL, original_line = vim.NIL, diff_hunk = SINGLE_HUNK }) })
		assert.are.equal("lua/foo.lua", r.lines[1])
	end)

	it("format_comment_browser_thread leaves the path line out when the path is not a string", function()
		local r = thread({ comment({ path = vim.NIL, line = 10, diff_hunk = AC19_HUNK }) })
		assert.are.equal(" 8  8 │  local a = 1", r.lines[1])
		assert.are.equal(r.code.line_count + 3, r.code.thread_start)
		assert.are.same({ row = 0, col = #(" 8  8 " .. SEP) + 1, text = "local a = 1" }, r.code.rows[1])
		for _, hl in ipairs(r.hl_ranges) do
			assert.is_true(hl.hl ~= "Directory")
		end
	end)

	it("format_comment_browser_thread returns the issue comments display unchanged", function()
		local issue_comments = {
			{ id = 10, user = { login = "bob" }, created_at = "2024-01-01", body = "a", diff_hunk = AC19_HUNK },
			{ id = 11, user = { login = "carol" }, created_at = "2024-01-02", body = "b" },
		}
		local r = format.format_comment_browser_thread({ type = "issue", comments = {} }, {}, issue_comments, id_fn)
		assert.are.same(format.format_reply_comments_for_display(issue_comments, id_fn), r)
	end)

	it("format_comment_browser_thread returns the draft preview unchanged", function()
		local entry = { type = "draft", kind = "line", body = "line one\nline two", diff_hunk = AC19_HUNK }
		local r = format.format_comment_browser_thread(entry, {}, {}, id_fn)
		assert.are.same({ "Local draft (not yet submitted)", "", "line one", "line two" }, r.lines)
	end)
end)

describe("parse_diff_hunk_rows", function()
	it("numbers rows from a header without counts", function()
		assert.are.same(
			{ { text = "-a", old = 1 }, { text = "+b", new = 1 } },
			format.parse_diff_hunk_rows("@@ -1 +1 @@\n-a\n+b")
		)
	end)

	it("skips the no-newline marker and drops a trailing empty line", function()
		assert.are.same({
			{ text = "-a", old = 3 },
			{ text = "+b", new = 3 },
		}, format.parse_diff_hunk_rows("@@ -3,1 +3,1 @@\n-a\n\\ No newline at end of file\n+b\n"))
	end)

	it("returns nil for a hunk without a header, without rows, or that is not a string", function()
		assert.is_nil(format.parse_diff_hunk_rows(" a\n b"))
		assert.is_nil(format.parse_diff_hunk_rows("@@ -1,0 +1,0 @@\n"))
		assert.is_nil(format.parse_diff_hunk_rows(vim.NIL))
		assert.is_nil(format.parse_diff_hunk_rows(42))
	end)
end)

describe("find_diff_hunk_window", function()
	--- The texts of the shown rows.
	local function texts(rows)
		return vim.tbl_map(function(r)
			return r.text
		end, rows)
	end

	-- old 20..27 / new 10..17: old-side numbers sit 10 above the new-side ones
	local SHIFTED = format.parse_diff_hunk_rows("@@ -20,8 +10,8 @@\n c1\n c2\n c3\n-o23\n+n13\n c4\n c5\n c6\n c7")

	it("finds a LEFT comment by its old-side line number", function()
		-- new 23 does not exist, old 23 is "-o23"
		assert.are.same(
			{ " c1", " c2", " c3", "-o23" },
			texts(format.find_diff_hunk_window(SHIFTED, {
				side = "LEFT",
				line = 23,
			}))
		)
	end)

	it("looks a start_side = LEFT start up on the old side, even when its number is larger than the end", function()
		-- start: old 21 ("c2"), end: new 16 ("c6")
		assert.are.same(
			{ " c1", " c2", " c3", "-o23", "+n13", " c4", " c5", " c6" },
			texts(format.find_diff_hunk_window(SHIFTED, {
				start_side = "LEFT",
				side = "RIGHT",
				original_start_line = 21,
				original_line = 16,
			}))
		)
	end)

	it("looks a start_side = RIGHT start up on the new side for a LEFT end", function()
		-- start: new 14 ("c4"), end: old 27 ("c7")
		assert.are.same(
			{ " c3", "-o23", "+n13", " c4", " c5", " c6", " c7" },
			texts(format.find_diff_hunk_window(SHIFTED, {
				start_side = "RIGHT",
				side = "LEFT",
				start_line = 14,
				line = 27,
			}))
		)
	end)

	it("falls back to the last row when the end line is not in the hunk", function()
		assert.are.same({ " c4", " c5", " c6", " c7" }, texts(format.find_diff_hunk_window(SHIFTED, { line = 99 })))
	end)

	it("starts at the first row when the start line is not in the hunk", function()
		assert.are.same(
			{ " c1", " c2", " c3", "-o23", "+n13" },
			texts(format.find_diff_hunk_window(SHIFTED, { start_line = 5, line = 13 }))
		)
	end)
end)

describe("format_comment_browser_thread draft", function()
	local function fmt(s)
		return s
	end

	it("shows the draft body as a preview", function()
		local entry = { type = "draft", kind = "line", body = "line one\nline two" }
		local r = format.format_comment_browser_thread(entry, {}, {}, fmt)
		local joined = table.concat(r.lines, "\n")
		assert.is_not_nil(joined:find("line one", 1, true))
		assert.is_not_nil(joined:find("line two", 1, true))
	end)
end)

describe("comment_badges review_state", function()
	it("badges a submitted review body with its lower-cased state", function()
		assert.are.equal(" [approved]", format.comment_badges({ review_state = "APPROVED" }))
		assert.are.equal(" [changes requested]", format.comment_badges({ review_state = "CHANGES_REQUESTED" }))
		assert.are.equal(
			" [agent] [commented]",
			format.comment_badges({ author_type = "agent", review_state = "COMMENTED" })
		)
	end)

	it("adds nothing for plain comments or a null state", function()
		assert.are.equal("", format.comment_badges({}))
		assert.are.equal("", format.comment_badges({ review_state = vim.NIL }))
		assert.are.equal("", format.comment_badges({ review_state = "" }))
	end)

	it("shows the badge in the overview comment header", function()
		local identity = function(s)
			return s or ""
		end
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local comments = {
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "LGTM", review_state = "APPROVED" },
			{ user = { login = "bob" }, created_at = "2024-01-02", body = "thanks" },
		}
		local result = ui.build_overview_left_lines(pr, comments, identity)
		local headers = {}
		for _, pos in ipairs(result.comment_positions) do
			table.insert(headers, result.lines[pos])
		end
		assert.are.same({ "### @alice  2024-01-01 [approved]", "### @bob  2024-01-02" }, headers)
	end)

	it("shows an approval without a body in the overview comments", function()
		local identity = function(s)
			return s or ""
		end
		local pr = { number = 1, title = "T", state = "OPEN", url = "" }
		local comments = require("fude.comments.data").build_pr_level_comments({}, {
			{ id = 1, state = "APPROVED", body = "", user = { login = "alice" }, submitted_at = "2024-01-01" },
		})
		local result = ui.build_overview_left_lines(pr, comments, identity)
		assert.are.equal(1, #result.comment_positions)
		assert.are.equal("### @alice  2024-01-01 [approved]", result.lines[result.comment_positions[1]])
		assert.is_truthy(vim.tbl_contains(result.lines, "## COMMENTS (1)"))
	end)
end)

describe("build_review_state_image_position", function()
	it("points right before the [approved] badge ending the header", function()
		local header = "### @alice  2024-01-01 [approved]"
		assert.are.same(
			{ line = 3, col = #"### @alice  2024-01-01 ", image = "approved", kind = "comments" },
			format.build_review_state_image_position(3, header, "APPROVED", "comments")
		)
	end)

	it("returns nil for states without an image, missing states, or a header without the badge", function()
		local header = "### @alice  2024-01-01 [changes requested]"
		assert.is_nil(format.build_review_state_image_position(0, header, "CHANGES_REQUESTED", "comments"))
		assert.is_nil(format.build_review_state_image_position(0, "### @a  d", nil, "comments"))
		assert.is_nil(format.build_review_state_image_position(0, "### @a  d", vim.NIL, "comments"))
		assert.is_nil(format.build_review_state_image_position(0, "### @a  d", "APPROVED", "comments"))
	end)

	it("is added to the avatar positions of every comment header formatter", function()
		local identity = function(s)
			return s or ""
		end
		local comments = { { user = { login = "alice" }, created_at = "d", body = "", review_state = "APPROVED" } }
		local function images(positions)
			return vim.tbl_filter(function(p)
				return p.image ~= nil
			end, positions)
		end

		local overview =
			ui.build_overview_left_lines({ number = 1, title = "T", state = "OPEN", url = "" }, comments, identity)
		local header_line = overview.comment_positions[1] - 1
		assert.are.same(
			{ { line = header_line, col = #"### @alice  d ", image = "approved", kind = "comments" } },
			images(overview.avatar_positions)
		)

		local reply = format.format_reply_comments_for_display(comments, identity)
		assert.are.same(
			{ { line = 0, col = #"@alice (d): ", image = "approved", kind = "comment_threads" } },
			images(reply.avatar_positions)
		)

		local viewer = format.format_comments_for_display(comments, identity)
		assert.are.same(
			{ { line = 0, col = #"@alice  d ", image = "approved", kind = "comment_threads" } },
			images(viewer.avatar_positions)
		)
	end)

	it("shows the badge in the thread display header", function()
		local result = format.format_reply_comments_for_display({
			{ user = { login = "alice" }, created_at = "2024-01-01", body = "LGTM", review_state = "APPROVED" },
		}, function(s)
			return s
		end)
		assert.are.equal("@alice (2024-01-01): [approved]", result.lines[1])
	end)
end)

describe("comment_ranges for the o key", function()
	local identity = function(s)
		return s or ""
	end

	it("format_reply_comments_for_display covers each header and body, not the separator", function()
		local comments = {
			{ user = { login = "a" }, created_at = "t", body = "one\ntwo" },
			{ user = { login = "b" }, created_at = "t", body = "three" },
		}
		local result = format.format_reply_comments_for_display(comments, identity)
		-- lines: 0 header a, 1 one, 2 two, 3 "", 4 separator, 5 "", 6 header b, 7 three
		assert.are.same({
			{ start_line = 0, end_line = 2, index = 1 },
			{ start_line = 6, end_line = 7, index = 2 },
		}, result.comment_ranges)
	end)

	it("build_overview_left_lines covers each comment block and nothing in the body or footer", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "u", body = "body" }
		local issue_comments = {
			{ user = { login = "a" }, created_at = "t", body = "c1\nc1b" },
			{ user = { login = "b" }, created_at = "t", body = "c2" },
		}
		local result = format.build_overview_left_lines(pr, issue_comments, identity)
		assert.are.equal(2, #result.comment_ranges)
		for i, range in ipairs(result.comment_ranges) do
			assert.are.equal(i, range.index)
			-- start_line is the header, which comment_positions reports 1-indexed
			assert.are.equal(result.comment_positions[i] - 1, range.start_line)
		end
		assert.are.equal("c1b", result.lines[result.comment_ranges[1].end_line + 1])
		assert.are.equal("c2", result.lines[result.comment_ranges[2].end_line + 1])
		local body_line = result.sections.description - 1
		assert.is_nil(format.find_comment_index_at_line(result.comment_ranges, body_line))
		assert.is_nil(format.find_comment_index_at_line(result.comment_ranges, #result.lines - 1))
	end)

	it("build_overview_left_lines returns no ranges without comments", function()
		local pr = { number = 1, title = "T", state = "OPEN", url = "u" }
		assert.are.same({}, format.build_overview_left_lines(pr, {}, identity).comment_ranges)
	end)

	it("find_comment_index_at_line maps lines inside a range and nil elsewhere", function()
		local ranges = { { start_line = 0, end_line = 2, index = 1 }, { start_line = 6, end_line = 7, index = 2 } }
		assert.are.equal(1, format.find_comment_index_at_line(ranges, 0))
		assert.are.equal(1, format.find_comment_index_at_line(ranges, 2))
		assert.is_nil(format.find_comment_index_at_line(ranges, 4))
		assert.are.equal(2, format.find_comment_index_at_line(ranges, 7))
		assert.is_nil(format.find_comment_index_at_line(ranges, 8))
		assert.is_nil(format.find_comment_index_at_line(nil, 0))
	end)
end)

describe("o key in the comment viewer and PR overview", function()
	local helpers = require("tests.helpers")
	local config = require("fude.config")
	local opened, notified

	local function press(buf, key)
		for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
			if map.lhs == key then
				map.callback()
				return
			end
		end
		error("Missing mapping: " .. key)
	end

	before_each(function()
		config.setup({})
		opened, notified = {}, {}
		helpers.mock(vim.ui, "open", function(url)
			table.insert(opened, url)
			return {}, nil
		end)
		helpers.mock(vim, "notify", function(msg)
			table.insert(notified, msg)
		end)
	end)

	after_each(function()
		for _, win in ipairs(vim.api.nvim_list_wins()) do
			-- Closing one overview pane closes its partner through WinClosed
			if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative ~= "" then
				pcall(vim.api.nvim_win_close, win, true)
			end
		end
		helpers.cleanup()
	end)

	it("viewer opens the comment under the cursor and keeps the float open", function()
		local comments = {
			{ id = 1, user = { login = "a" }, created_at = "", body = "first", html_url = "https://gh/1" },
			{ id = 2, user = { login = "b" }, created_at = "", body = "second", html_url = "https://gh/2" },
		}
		ui.show_comments_float(comments)
		local win = vim.api.nvim_get_current_win()
		local buf = vim.api.nvim_win_get_buf(win)
		vim.api.nvim_win_set_cursor(win, { 1, 0 })
		press(buf, "o")
		local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
		vim.api.nvim_win_set_cursor(win, { #lines, 0 })
		press(buf, "o")
		assert.are.same({ "https://gh/1", "https://gh/2" }, opened)
		assert.is_true(vim.api.nvim_win_is_valid(win))
		-- the separator between the comments belongs to neither (e/d/R would
		-- fall back to the last comment; o must not open its page)
		local sep
		for i, l in ipairs(lines) do
			if l:match("^%-%-%-") then
				sep = i
			end
		end
		vim.api.nvim_win_set_cursor(win, { sep, 0 })
		press(buf, "o")
		assert.are.same({ "https://gh/1", "https://gh/2" }, opened)
		assert.are.same({ "fude.nvim: No comment under cursor" }, notified)
	end)

	it("viewer refuses a pending comment and a local review comment", function()
		config.state.pending_review_id = 9
		ui.show_comments_float({
			{
				id = 1,
				user = { login = "a" },
				created_at = "",
				body = "p",
				html_url = "https://gh/1",
				pull_request_review_id = 9,
			},
		})
		press(vim.api.nvim_get_current_buf(), "o")
		config.state.pending_review_id = nil
		config.state.review_mode = "local"
		ui.show_comments_float({ { id = "x", user = { login = "a" }, created_at = "", body = "l" } })
		press(vim.api.nvim_get_current_buf(), "o")
		assert.are.same({}, opened)
		assert.are.same({
			"fude.nvim: Pending comments are not published on GitHub until the review is submitted",
			"fude.nvim: Local review comments are not on GitHub",
		}, notified)
	end)

	it("viewer keeps refusing a pending comment after :FudeReviewStop resets the state", function()
		config.state.pending_review_id = 9
		ui.show_comments_float({
			{
				id = 1,
				user = { login = "a" },
				created_at = "",
				body = "p",
				html_url = "https://gh/1",
				pull_request_review_id = 9,
			},
		})
		local buf = vim.api.nvim_get_current_buf()
		config.reset_state()
		press(buf, "o")
		assert.are.same({}, opened)
		assert.are.same(
			{ "fude.nvim: Pending comments are not published on GitHub until the review is submitted" },
			notified
		)
	end)

	it("overview opens a comment on its lines, the PR elsewhere, and the PR from the right pane", function()
		local pr_info = { number = 1, title = "T", state = "OPEN", url = "https://gh/pull/1", body = "body text" }
		local issue_comments = {
			{ id = 5, user = { login = "a" }, created_at = "", body = "conv", html_url = "https://gh/pull/1#c5" },
		}
		ui.show_overview_float(pr_info, issue_comments, {})
		local left_win = vim.api.nvim_get_current_win()
		local left_buf = vim.api.nvim_win_get_buf(left_win)
		local lines = vim.api.nvim_buf_get_lines(left_buf, 0, -1, false)
		local function line_of(text)
			for i, l in ipairs(lines) do
				if l == text then
					return i
				end
			end
			error("no line " .. text)
		end
		vim.api.nvim_win_set_cursor(left_win, { line_of("body text"), 0 })
		press(left_buf, "o")
		vim.api.nvim_win_set_cursor(left_win, { line_of("conv"), 0 })
		press(left_buf, "o")
		press(left_buf, "<Tab>")
		press(vim.api.nvim_get_current_buf(), "o")
		assert.are.same({ "https://gh/pull/1", "https://gh/pull/1#c5", "https://gh/pull/1" }, opened)
	end)
end)

describe("comment thread avatars in the comment viewer", function()
	local helpers = require("tests.helpers")

	after_each(function()
		for _, win in ipairs(vim.api.nvim_list_wins()) do
			if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative ~= "" then
				pcall(vim.api.nvim_win_close, win, true)
			end
		end
		helpers.cleanup()
	end)

	it("hands the authors' header positions to ui/avatars.place for the viewer buffer", function()
		local avatars = require("fude.ui.avatars")
		local calls = {}
		helpers.mock(avatars, "place", function(buf, positions)
			table.insert(calls, { buf = buf, positions = positions })
		end)
		ui.show_comments_float({
			{ id = 1, user = { login = "a" }, created_at = "", body = "first" },
			{ id = 2, user = { login = "b" }, created_at = "", body = "second" },
		})
		local buf = vim.api.nvim_get_current_buf()
		assert.are.equal(1, #calls)
		assert.are.equal(buf, calls[1].buf)
		assert.are.same(
			{ "a", "b" },
			vim.tbl_map(function(p)
				return p.login
			end, calls[1].positions)
		)
	end)
end)

describe("comment viewer comment-across-files keys", function()
	local config = require("fude.config")
	local helpers = require("tests.helpers")

	before_each(function()
		config.setup({})
	end)

	after_each(function()
		helpers.cleanup()
	end)

	-- Calls the mapping's callback, so this fails if the key is not wired.
	local function press(buf, key)
		for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
			if map.lhs == key then
				map.callback()
				return
			end
		end
		error("no mapping for " .. key)
	end

	it("runs the next/previous comment across files with ]C / [C", function()
		local comments_mod = require("fude.comments")
		local called = {}
		helpers.mock(comments_mod, "next_comment_across_files", function()
			table.insert(called, "next")
		end)
		helpers.mock(comments_mod, "prev_comment_across_files", function()
			table.insert(called, "prev")
		end)
		local comment = { id = 1, user = { login = "a" }, created_at = "", body = "first" }

		ui.show_comments_float({ comment })
		local buf = vim.api.nvim_get_current_buf()
		press(buf, "]C")
		press(buf, "[C")

		assert.are.same({ "next", "prev" }, called)
		pcall(vim.api.nvim_win_close, vim.fn.bufwinid(buf), true)
	end)

	it("keeps the viewer open when ]C / [C have no comment to go to", function()
		config.state.active = true
		config.state.changed_files = { { path = "a.lua", status = "modified" } }
		config.state.comment_map = {}
		helpers.mock(vim, "notify", function() end)
		local comment = { id = 1, user = { login = "a" }, created_at = "", body = "first" }

		ui.show_comments_float({ comment })
		local win = vim.api.nvim_get_current_win()
		press(vim.api.nvim_win_get_buf(win), "]C")
		assert.is_true(vim.api.nvim_win_is_valid(win))
		press(vim.api.nvim_win_get_buf(win), "[C")
		assert.is_true(vim.api.nvim_win_is_valid(win))

		pcall(vim.api.nvim_win_close, win, true)
	end)
end)
