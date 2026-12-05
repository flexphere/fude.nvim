local config = require("fude.config")
local comments = require("fude.comments")
local data = require("fude.comments.data")

describe("comments data access", function()
	before_each(function()
		config.setup({})
		config.state.comment_map = {
			["lua/foo.lua"] = {
				[10] = { { id = 1, body = "fix this" } },
				[25] = { { id = 2, body = "nice" }, { id = 3, body = "agreed" } },
			},
		}
	end)

	describe("get_comments_at", function()
		it("returns comments for existing path and line", function()
			local result = comments.get_comments_at("lua/foo.lua", 10)
			assert.are.equal(1, #result)
			assert.are.equal("fix this", result[1].body)
		end)

		it("returns multiple comments on the same line", function()
			local result = comments.get_comments_at("lua/foo.lua", 25)
			assert.are.equal(2, #result)
		end)

		it("returns empty table for line with no comments", function()
			local result = comments.get_comments_at("lua/foo.lua", 99)
			assert.are.same({}, result)
		end)

		it("returns empty table for unknown file", function()
			local result = comments.get_comments_at("nope.lua", 10)
			assert.are.same({}, result)
		end)
	end)

	describe("get_comment_lines", function()
		it("returns sorted line numbers", function()
			local result = comments.get_comment_lines("lua/foo.lua")
			assert.are.same({ 10, 25 }, result)
		end)

		it("returns empty table for unknown file", function()
			local result = comments.get_comment_lines("nope.lua")
			assert.are.same({}, result)
		end)
	end)
end)

describe("build_comment_map", function()
	it("builds map from flat comments array", function()
		local input = {
			{ path = "a.lua", line = 10, body = "first" },
			{ path = "a.lua", line = 10, body = "second" },
			{ path = "b.lua", line = 5, body = "other" },
		}
		local map = comments.build_comment_map(input)
		assert.are.equal(2, #map["a.lua"][10])
		assert.are.equal("first", map["a.lua"][10][1].body)
		assert.are.equal(1, #map["b.lua"][5])
	end)

	it("uses original_line as fallback", function()
		local input = {
			{ path = "a.lua", original_line = 7, body = "fallback" },
		}
		local map = comments.build_comment_map(input)
		assert.are.equal(1, #map["a.lua"][7])
	end)

	it("skips comments with nil path", function()
		local input = {
			{ path = nil, line = 10, body = "no path" },
		}
		local map = comments.build_comment_map(input)
		assert.are.same({}, map)
	end)

	it("skips comments with nil line and nil original_line", function()
		local input = {
			{ path = "a.lua", line = nil, original_line = nil, body = "no line" },
		}
		local map = comments.build_comment_map(input)
		assert.are.same({}, map)
	end)

	it("falls back to original_line when line is vim.NIL", function()
		local input = {
			{ path = "a.lua", line = vim.NIL, original_line = 7, body = "vim.NIL line" },
		}
		local map = comments.build_comment_map(input)
		assert.are.equal(1, #map["a.lua"][7])
	end)

	it("skips comments with vim.NIL line and vim.NIL original_line", function()
		local input = {
			{ path = "a.lua", line = vim.NIL, original_line = vim.NIL, body = "no line" },
		}
		local map = comments.build_comment_map(input)
		assert.are.same({}, map)
	end)

	it("skips outdated comments even if they have original_line", function()
		local input = {
			{ path = "a.lua", line = nil, original_line = 10, body = "outdated", is_outdated = true },
			{ path = "a.lua", line = 20, body = "normal" },
		}
		local map = comments.build_comment_map(input)
		-- Only the normal comment should be in the map
		assert.is_nil(map["a.lua"][10])
		assert.are.equal(1, #map["a.lua"][20])
	end)

	it("returns empty table for empty input", function()
		local map = comments.build_comment_map({})
		assert.are.same({}, map)
	end)

	it("includes all comments regardless of review id", function()
		local input = {
			{ path = "a.lua", line = 10, body = "submitted", pull_request_review_id = 100 },
			{ path = "a.lua", line = 20, body = "pending", pull_request_review_id = 200 },
			{ path = "b.lua", line = 5, body = "also submitted", pull_request_review_id = 100 },
		}
		local map = comments.build_comment_map(input)
		assert.are.equal(1, #map["a.lua"][10])
		assert.are.equal(1, #map["a.lua"][20])
		assert.are.equal(1, #map["b.lua"][5])
	end)

	it("keeps resolved comments by default", function()
		local input = {
			{ path = "a.lua", line = 10, body = "resolved", is_resolved = true },
		}
		local map = comments.build_comment_map(input)
		assert.are.equal(1, #map["a.lua"][10])
	end)

	it("keeps resolved comments in the map (visibility is handled at render time)", function()
		local input = {
			{ path = "a.lua", line = 10, body = "resolved", is_resolved = true },
			{ path = "a.lua", line = 10, body = "resolved reply", is_resolved = true },
			{ path = "a.lua", line = 20, body = "local resolved", resolved = true },
		}
		local map = comments.build_comment_map(input)
		assert.are.equal(2, #map["a.lua"][10])
		assert.are.equal(1, #map["a.lua"][20])
	end)
end)

describe("toggle_resolved_visibility", function()
	before_each(function()
		config.setup({})
		config.state.show_resolved = nil
		config.state.comments = {
			{ id = 1, path = "a.lua", line = 10, body = "resolved", is_resolved = true },
			{ id = 2, path = "a.lua", line = 20, body = "open" },
		}
		config.state.comment_map = data.build_comment_map(config.state.comments)
	end)

	after_each(function()
		config.state.show_resolved = nil
		config.state.comments = {}
		config.state.comment_map = {}
	end)

	it("flips visibility without removing resolved comments from comment_map", function()
		-- The toggle only affects inline comment boxes (rendered in refresh_extmarks).
		-- comment_map keeps resolved comments so navigation, the viewer, and the
		-- comment browser stay unaffected.
		local visible = comments.toggle_resolved_visibility()
		assert.is_false(visible)
		assert.are.equal(1, #config.state.comment_map["a.lua"][10])
		assert.are.equal(1, #config.state.comment_map["a.lua"][20])

		visible = comments.toggle_resolved_visibility()
		assert.is_true(visible)
		assert.are.equal(1, #config.state.comment_map["a.lua"][10])
		assert.are.equal(1, #config.state.comment_map["a.lua"][20])
	end)
end)

describe("find_next_comment_line", function()
	it("returns next line after current", function()
		assert.are.equal(20, comments.find_next_comment_line(10, { 5, 10, 20, 30 }))
	end)

	it("wraps around to first line", function()
		assert.are.equal(5, comments.find_next_comment_line(30, { 5, 10, 20, 30 }))
	end)

	it("returns nil for empty list", function()
		assert.is_nil(comments.find_next_comment_line(10, {}))
	end)

	it("wraps around with single element", function()
		assert.are.equal(15, comments.find_next_comment_line(15, { 15 }))
	end)

	it("returns first line greater than current", function()
		assert.are.equal(10, comments.find_next_comment_line(1, { 10, 20, 30 }))
	end)
end)

describe("find_prev_comment_line", function()
	it("returns previous line before current", function()
		assert.are.equal(10, comments.find_prev_comment_line(20, { 5, 10, 20, 30 }))
	end)

	it("wraps around to last line", function()
		assert.are.equal(30, comments.find_prev_comment_line(5, { 5, 10, 20, 30 }))
	end)

	it("returns nil for empty list", function()
		assert.is_nil(comments.find_prev_comment_line(10, {}))
	end)

	it("wraps around with single element", function()
		assert.are.equal(15, comments.find_prev_comment_line(15, { 15 }))
	end)

	it("returns last line less than current", function()
		assert.are.equal(20, comments.find_prev_comment_line(30, { 10, 20, 30 }))
	end)
end)

describe("find_comment_by_id", function()
	it("finds comment by id", function()
		local map = {
			["a.lua"] = {
				[10] = { { id = 1, body = "hello" } },
				[20] = { { id = 2, body = "world" }, { id = 3, body = "!" } },
			},
		}
		local result = comments.find_comment_by_id(3, map)
		assert.is_not_nil(result)
		assert.are.equal("a.lua", result.path)
		assert.are.equal(20, result.line)
		assert.are.equal("!", result.comment.body)
	end)

	it("returns nil for non-existent id", function()
		local map = {
			["a.lua"] = { [10] = { { id = 1, body = "hello" } } },
		}
		assert.is_nil(comments.find_comment_by_id(999, map))
	end)

	it("returns nil for empty map", function()
		assert.is_nil(comments.find_comment_by_id(1, {}))
	end)
end)

describe("get_reply_target_id", function()
	it("returns original id for top-level comment", function()
		local map = {
			["a.lua"] = { [10] = { { id = 100, body = "top-level" } } },
		}
		assert.are.equal(100, comments.get_reply_target_id(100, map))
	end)

	it("returns in_reply_to_id for reply comment", function()
		local map = {
			["a.lua"] = { [10] = { { id = 200, body = "reply", in_reply_to_id = 100 } } },
		}
		assert.are.equal(100, comments.get_reply_target_id(200, map))
	end)

	it("returns own id when in_reply_to_id is vim.NIL", function()
		local map = {
			["a.lua"] = { [10] = { { id = 100, body = "root", in_reply_to_id = vim.NIL } } },
		}
		assert.are.equal(100, comments.get_reply_target_id(100, map))
	end)

	it("returns original id when comment not found in map", function()
		assert.are.equal(999, comments.get_reply_target_id(999, {}))
	end)
end)

describe("find_thread_key", function()
	local comments_list = {
		{ id = 1 },
		{ id = 2, in_reply_to_id = 1 },
		{ id = 3, in_reply_to_id = 1 },
		{ id = 10 },
	}

	it("returns the root id for the root comment", function()
		assert.are.equal(1, data.find_thread_key(1, comments_list, { [1] = "T1", [10] = "T10" }))
	end)

	it("returns the root id for a reply", function()
		assert.are.equal(1, data.find_thread_key(3, comments_list, { [1] = "T1" }))
	end)

	it("falls back to the earliest reply keyed in thread_map when the root was deleted", function()
		-- GitHub returns the earliest surviving reply as the thread's first comment.
		local survivors = { { id = 2, in_reply_to_id = 1 }, { id = 3, in_reply_to_id = 1 } }
		assert.are.equal(2, data.find_thread_key(3, survivors, { [2] = "T1" }))
	end)

	it("does not match a reply of another thread", function()
		assert.is_nil(data.find_thread_key(10, comments_list, { [1] = "T1" }))
	end)

	it("returns nil for an unknown comment that is not in thread_map", function()
		assert.is_nil(data.find_thread_key(99, comments_list, { [1] = "T1" }))
	end)

	it("ignores a JSON null in_reply_to_id", function()
		assert.are.equal(5, data.find_thread_key(5, { { id = 5, in_reply_to_id = vim.NIL } }, { [5] = "T5" }))
	end)
end)

describe("get_comment_thread", function()
	it("returns single comment when no replies", function()
		local all = {
			{ id = 1, body = "hello", created_at = "2024-01-01" },
			{ id = 2, body = "other", created_at = "2024-01-02" },
		}
		local thread = comments.get_comment_thread(1, all)
		assert.are.equal(1, #thread)
		assert.are.equal(1, thread[1].id)
	end)

	it("returns thread with replies sorted by time", function()
		local all = {
			{ id = 1, body = "root", created_at = "2024-01-01" },
			{ id = 2, body = "reply1", created_at = "2024-01-03", in_reply_to_id = 1 },
			{ id = 3, body = "reply2", created_at = "2024-01-02", in_reply_to_id = 1 },
		}
		local thread = comments.get_comment_thread(1, all)
		assert.are.equal(3, #thread)
		assert.are.equal(1, thread[1].id)
		assert.are.equal(3, thread[2].id) -- earlier reply
		assert.are.equal(2, thread[3].id) -- later reply
	end)

	it("finds thread when given reply id", function()
		local all = {
			{ id = 1, body = "root", created_at = "2024-01-01" },
			{ id = 2, body = "reply", created_at = "2024-01-02", in_reply_to_id = 1 },
		}
		local thread = comments.get_comment_thread(2, all)
		assert.are.equal(2, #thread)
		assert.are.equal(1, thread[1].id)
		assert.are.equal(2, thread[2].id)
	end)

	it("handles nested replies", function()
		local all = {
			{ id = 1, body = "root", created_at = "2024-01-01" },
			{ id = 2, body = "reply1", created_at = "2024-01-02", in_reply_to_id = 1 },
			{ id = 3, body = "nested", created_at = "2024-01-03", in_reply_to_id = 2 },
		}
		local thread = comments.get_comment_thread(3, all)
		assert.are.equal(3, #thread)
	end)

	it("returns empty for non-existent id", function()
		local all = {
			{ id = 1, body = "hello", created_at = "2024-01-01" },
		}
		local thread = comments.get_comment_thread(999, all)
		assert.are.same({}, thread)
	end)

	it("excludes comments from different threads", function()
		local all = {
			{ id = 1, body = "thread1", created_at = "2024-01-01" },
			{ id = 2, body = "reply1", created_at = "2024-01-02", in_reply_to_id = 1 },
			{ id = 10, body = "thread2", created_at = "2024-01-01" },
			{ id = 11, body = "reply2", created_at = "2024-01-02", in_reply_to_id = 10 },
		}
		local thread = comments.get_comment_thread(1, all)
		assert.are.equal(2, #thread)
		assert.are.equal(1, thread[1].id)
		assert.are.equal(2, thread[2].id)
	end)

	it("treats vim.NIL in_reply_to_id as root comment", function()
		local all = {
			{ id = 1, body = "root", created_at = "2024-01-01", in_reply_to_id = vim.NIL },
			{ id = 2, body = "reply", created_at = "2024-01-02", in_reply_to_id = 1 },
		}
		local thread = comments.get_comment_thread(2, all)
		assert.are.equal(2, #thread)
		assert.are.equal(1, thread[1].id)
		assert.are.equal(2, thread[2].id)
	end)
end)

describe("parse_draft_key", function()
	it("parses comment draft key", function()
		local result = comments.parse_draft_key("lua/foo.lua:10:20")
		assert.are.same({
			type = "comment",
			path = "lua/foo.lua",
			start_line = 10,
			end_line = 20,
		}, result)
	end)

	it("parses single-line comment key", function()
		local result = comments.parse_draft_key("lua/bar.lua:5:5")
		assert.are.equal("comment", result.type)
		assert.are.equal(5, result.start_line)
		assert.are.equal(5, result.end_line)
	end)

	it("parses reply draft key", function()
		local result = comments.parse_draft_key("reply:123")
		assert.are.same({
			type = "reply",
			comment_id = 123,
		}, result)
	end)

	it("parses issue_comment key", function()
		local result = comments.parse_draft_key("issue_comment")
		assert.are.same({ type = "issue_comment" }, result)
	end)

	it("returns nil for invalid key", function()
		assert.is_nil(comments.parse_draft_key("invalid"))
	end)

	it("returns nil for empty string", function()
		assert.is_nil(comments.parse_draft_key(""))
	end)

	it("handles path with colons", function()
		local result = comments.parse_draft_key("a:b/c.lua:1:5")
		assert.are.equal("comment", result.type)
		assert.are.equal("a:b/c.lua", result.path)
		assert.are.equal(1, result.start_line)
		assert.are.equal(5, result.end_line)
	end)
end)

describe("build_submit_choices", function()
	it("offers single first and review second without a pending review", function()
		local choices = comments.build_submit_choices(false)
		assert.are.equal(2, #choices)
		assert.are.equal("single", choices[1].kind)
		assert.are.equal("review", choices[2].kind)
	end)

	it("offers only the review while a pending review exists", function()
		local choices = comments.build_submit_choices(true)
		assert.are.equal(1, #choices)
		assert.are.equal("review", choices[1].kind)
	end)
end)

describe("build_review_comment_object", function()
	it("builds single-line comment object", function()
		local result = comments.build_review_comment_object("src/foo.lua", 10, 10, "fix this")
		assert.are.equal("src/foo.lua", result.path)
		assert.are.equal(10, result.line)
		assert.are.equal("fix this", result.body)
		assert.are.equal("RIGHT", result.side)
		assert.is_nil(result.start_line)
		assert.is_nil(result.start_side)
	end)

	it("builds multi-line comment object", function()
		local result = comments.build_review_comment_object("src/bar.lua", 5, 15, "refactor")
		assert.are.equal("src/bar.lua", result.path)
		assert.are.equal(15, result.line)
		assert.are.equal("refactor", result.body)
		assert.are.equal("RIGHT", result.side)
		assert.are.equal(5, result.start_line)
		assert.are.equal("RIGHT", result.start_side)
	end)
end)

describe("pending_comments_to_array", function()
	it("converts map to array", function()
		local pending = {
			["a.lua:1:1"] = { path = "a.lua", line = 1, body = "comment 1", side = "RIGHT" },
			["b.lua:10:20"] = {
				path = "b.lua",
				line = 20,
				start_line = 10,
				start_side = "RIGHT",
				body = "comment 2",
				side = "RIGHT",
			},
		}
		local result = comments.pending_comments_to_array(pending)
		assert.are.equal(2, #result)
		for _, entry in ipairs(result) do
			assert.is_not_nil(entry.path)
			assert.is_not_nil(entry.body)
			assert.is_not_nil(entry.line)
		end
	end)

	it("excludes id field from output", function()
		local pending = {
			["a.lua:1:1"] = { id = 999, path = "a.lua", line = 1, body = "comment", side = "RIGHT" },
		}
		local result = comments.pending_comments_to_array(pending)
		assert.are.equal(1, #result)
		assert.is_nil(result[1].id)
		assert.are.equal("a.lua", result[1].path)
	end)

	it("returns empty array for empty map", function()
		local result = comments.pending_comments_to_array({})
		assert.are.same({}, result)
	end)
end)

describe("build_pending_comments_from_review", function()
	it("builds map from single-line comments", function()
		local review_comments = {
			{ id = 101, path = "a.lua", line = 10, body = "fix this", side = "RIGHT" },
		}
		local result = comments.build_pending_comments_from_review(review_comments)
		local key = "a.lua:10:10"
		assert.is_not_nil(result[key])
		assert.are.equal(101, result[key].id)
		assert.are.equal("a.lua", result[key].path)
		assert.are.equal(10, result[key].line)
		assert.are.equal("fix this", result[key].body)
		assert.is_nil(result[key].start_line)
	end)

	it("builds map from multi-line comments", function()
		local review_comments = {
			{ path = "b.lua", line = 20, start_line = 10, body = "range comment", side = "RIGHT", start_side = "RIGHT" },
		}
		local result = comments.build_pending_comments_from_review(review_comments)
		local key = "b.lua:10:20"
		assert.is_not_nil(result[key])
		assert.are.equal("b.lua", result[key].path)
		assert.are.equal(20, result[key].line)
		assert.are.equal(10, result[key].start_line)
	end)

	it("uses original_line as fallback", function()
		local review_comments = {
			{ path = "c.lua", original_line = 5, body = "old line" },
		}
		local result = comments.build_pending_comments_from_review(review_comments)
		local key = "c.lua:5:5"
		assert.is_not_nil(result[key])
		assert.are.equal(5, result[key].line)
	end)

	it("skips comments without path or line", function()
		local review_comments = {
			{ path = nil, line = 10, body = "no path" },
			{ path = "a.lua", line = nil, original_line = nil, body = "no line" },
		}
		local result = comments.build_pending_comments_from_review(review_comments)
		assert.are.same({}, result)
	end)

	it("returns empty map for empty input", function()
		local result = comments.build_pending_comments_from_review({})
		assert.are.same({}, result)
	end)

	it("falls back to original_line when line is vim.NIL", function()
		local review_comments = {
			{ id = 1, path = "src/foo.lua", line = vim.NIL, original_line = 15, body = "review", side = "RIGHT" },
		}
		local result = comments.build_pending_comments_from_review(review_comments)
		local key = "src/foo.lua:15:15"
		assert.is_not_nil(result[key])
		assert.are.equal(15, result[key].line)
	end)

	it("skips comments with vim.NIL line and vim.NIL original_line", function()
		local review_comments = {
			{ id = 1, path = "src/foo.lua", line = vim.NIL, original_line = vim.NIL, body = "no line", side = "RIGHT" },
		}
		local result = comments.build_pending_comments_from_review(review_comments)
		assert.are.same({}, result)
	end)
end)

describe("get_comment_line_range", function()
	it("returns start_line and line for multi-line comment", function()
		local comment = { line = 20, start_line = 10, path = "a.lua" }
		local start_line, end_line = comments.get_comment_line_range(comment)
		assert.are.equal(10, start_line)
		assert.are.equal(20, end_line)
	end)

	it("returns same line for single-line comment without start_line", function()
		local comment = { line = 15, path = "a.lua" }
		local start_line, end_line = comments.get_comment_line_range(comment)
		assert.are.equal(15, start_line)
		assert.are.equal(15, end_line)
	end)

	it("uses original_line as fallback when line is nil", function()
		local comment = { original_line = 8, path = "a.lua" }
		local start_line, end_line = comments.get_comment_line_range(comment)
		assert.are.equal(8, start_line)
		assert.are.equal(8, end_line)
	end)

	it("defaults to 1 when both line and original_line are nil", function()
		local comment = { path = "a.lua" }
		local start_line, end_line = comments.get_comment_line_range(comment)
		assert.are.equal(1, start_line)
		assert.are.equal(1, end_line)
	end)
end)

describe("get_multiline_ranges", function()
	it("returns the range of a multi-line comment", function()
		local ranges = comments.get_multiline_ranges({ { start_line = 20, line = 29 } })
		assert.are.same({ { start_line = 20, end_line = 29 } }, ranges)
	end)

	it("skips single-line comments, including a JSON null start_line", function()
		local ranges = comments.get_multiline_ranges({
			{ line = 5 },
			{ start_line = vim.NIL, line = 6 },
			{ start_line = 7, line = 7 },
		})
		assert.are.same({}, ranges)
	end)

	it("deduplicates a thread's root and replies that share a range", function()
		local ranges = comments.get_multiline_ranges({
			{ id = 1, start_line = 3, line = 8 },
			{ id = 2, start_line = 3, line = 8, in_reply_to_id = 1 },
			{ id = 3, start_line = 5, line = 8 },
		})
		assert.are.same({ { start_line = 3, end_line = 8 }, { start_line = 5, end_line = 8 } }, ranges)
	end)

	it("returns an empty list for no comments", function()
		assert.are.same({}, comments.get_multiline_ranges({}))
	end)
end)

-- Tests for pure data functions added during refactoring

describe("data.line_from_diff_hunk", function()
	it("returns line for new file at position 1", function()
		local hunk = "@@ -0,0 +1,113 @@\n+package main"
		assert.are.equal(1, data.line_from_diff_hunk(hunk, 1))
	end)

	it("returns correct line for later position in new file", function()
		local hunk = "@@ -0,0 +1,5 @@\n+line1\n+line2\n+line3"
		assert.are.equal(1, data.line_from_diff_hunk(hunk, 1))
		assert.are.equal(2, data.line_from_diff_hunk(hunk, 2))
		assert.are.equal(3, data.line_from_diff_hunk(hunk, 3))
	end)

	it("handles modified file with context and additions", function()
		local hunk = "@@ -10,5 +20,8 @@\n context\n+added"
		assert.are.equal(20, data.line_from_diff_hunk(hunk, 1))
		assert.are.equal(21, data.line_from_diff_hunk(hunk, 2))
	end)

	it("skips deletion lines for new file line count", function()
		local hunk = "@@ -10,3 +20,3 @@\n context\n-deleted\n+added\n context2"
		assert.are.equal(20, data.line_from_diff_hunk(hunk, 1)) -- context
		-- pos 2 is deletion: skipped for RIGHT side
		assert.are.equal(21, data.line_from_diff_hunk(hunk, 3)) -- added
		assert.are.equal(22, data.line_from_diff_hunk(hunk, 4)) -- context2
	end)

	it("returns nil for nil inputs", function()
		assert.is_nil(data.line_from_diff_hunk(nil, 1))
		assert.is_nil(data.line_from_diff_hunk("@@ -0,0 +1 @@\n+x", nil))
	end)

	it("returns nil for vim.NIL inputs", function()
		assert.is_nil(data.line_from_diff_hunk(vim.NIL, 1))
		assert.is_nil(data.line_from_diff_hunk("@@ -0,0 +1 @@\n+x", vim.NIL))
	end)

	it("falls back to last new-side line when position exceeds hunk lines", function()
		-- position is relative to the entire file diff (across all hunks),
		-- but diff_hunk only contains the relevant hunk. GitHub truncates
		-- diff_hunk at the comment position, so the last new-side line is correct.
		local hunk = "@@ -0,0 +1,1 @@\n+only"
		assert.are.equal(1, data.line_from_diff_hunk(hunk, 99))
	end)

	it("falls back correctly for multi-hunk file diff", function()
		-- Simulates a comment in the 3rd hunk of a file with position=49.
		-- The diff_hunk only contains the 3rd hunk (truncated at comment position).
		local hunk = "@@ -59,17 +60,39 @@\n context\n-deleted\n+added\n context2\n+last_line"
		-- position 49 exceeds the 5 content lines in this hunk.
		-- Fallback should return the line of the last new-side line.
		-- new_start=60, non-deletion lines: context(60), added(61), context2(62), last_line(63)
		assert.are.equal(63, data.line_from_diff_hunk(hunk, 49))
	end)

	it("returns nil when position points to a deletion line within hunk", function()
		-- position 2 is the deletion line "-deleted"; no RIGHT-side line exists for it.
		local hunk = "@@ -10,3 +20,3 @@\n context\n-deleted\n+added\n context2"
		assert.is_nil(data.line_from_diff_hunk(hunk, 2))
	end)

	it("skips backslash no-newline marker in line count", function()
		local hunk = "@@ -1,1 +1,1 @@\n-old\n+new\n\\ No newline at end of file"
		-- position 2 = "+new", new_start=1 → line 1
		assert.are.equal(1, data.line_from_diff_hunk(hunk, 2))
	end)

	it("returns nil for invalid hunk header", function()
		assert.is_nil(data.line_from_diff_hunk("no header here", 1))
	end)
end)

describe("data.get_comments_at (pure)", function()
	it("returns comments for existing path and line", function()
		local map = { ["a.lua"] = { [10] = { { id = 1, body = "hello" } } } }
		local result = data.get_comments_at(map, "a.lua", 10)
		assert.are.equal(1, #result)
		assert.are.equal("hello", result[1].body)
	end)

	it("returns empty table for missing path", function()
		local result = data.get_comments_at({}, "nope.lua", 10)
		assert.are.same({}, result)
	end)

	it("returns empty table for missing line", function()
		local map = { ["a.lua"] = { [10] = { { id = 1 } } } }
		local result = data.get_comments_at(map, "a.lua", 99)
		assert.are.same({}, result)
	end)
end)

describe("data.get_comment_lines (pure)", function()
	it("returns sorted line numbers", function()
		local map = { ["a.lua"] = { [25] = { {} }, [10] = { {} }, [5] = { {} } } }
		local result = data.get_comment_lines(map, "a.lua")
		assert.are.same({ 5, 10, 25 }, result)
	end)

	it("returns empty table for missing path", function()
		local result = data.get_comment_lines({}, "nope.lua")
		assert.are.same({}, result)
	end)
end)

describe("is_own_comment", function()
	before_each(function()
		config.setup({})
	end)

	it("returns true when comment user matches github_user", function()
		config.state.github_user = "alice"
		local comment = { user = { login = "alice" }, body = "test" }
		assert.is_true(comments.is_own_comment(comment))
	end)

	it("returns false when comment user does not match", function()
		config.state.github_user = "alice"
		local comment = { user = { login = "bob" }, body = "test" }
		assert.is_false(comments.is_own_comment(comment))
	end)

	it("returns false when github_user is nil", function()
		config.state.github_user = nil
		local comment = { user = { login = "alice" }, body = "test" }
		assert.is_false(comments.is_own_comment(comment))
	end)

	it("returns false when comment has no user field", function()
		config.state.github_user = "alice"
		local comment = { body = "test" }
		assert.is_false(comments.is_own_comment(comment))
	end)

	it("returns false when comment user login is nil", function()
		config.state.github_user = "alice"
		local comment = { user = {}, body = "test" }
		assert.is_false(comments.is_own_comment(comment))
	end)
end)

describe("is_pending_comment", function()
	before_each(function()
		config.setup({})
	end)

	it("returns true when comment belongs to pending review", function()
		config.state.pending_review_id = 200
		local comment = { pull_request_review_id = 200, body = "test" }
		assert.is_true(comments.is_pending_comment(comment))
	end)

	it("returns false when comment belongs to different review", function()
		config.state.pending_review_id = 200
		local comment = { pull_request_review_id = 100, body = "test" }
		assert.is_false(comments.is_pending_comment(comment))
	end)

	it("returns false when no pending review exists", function()
		config.state.pending_review_id = nil
		local comment = { pull_request_review_id = 100, body = "test" }
		assert.is_false(comments.is_pending_comment(comment))
	end)
end)

describe("find_pending_key", function()
	before_each(function()
		config.setup({})
	end)

	it("returns key when matching comment id found", function()
		config.state.pending_comments = {
			["a.lua:5:5"] = { id = 10, path = "a.lua", body = "comment", line = 5 },
			["b.lua:10:20"] = { id = 20, path = "b.lua", body = "other", line = 20 },
		}
		assert.are.equal("a.lua:5:5", comments.find_pending_key(10))
		assert.are.equal("b.lua:10:20", comments.find_pending_key(20))
	end)

	it("returns nil when comment id not found", function()
		config.state.pending_comments = {
			["a.lua:5:5"] = { id = 10, path = "a.lua", body = "comment", line = 5 },
		}
		assert.is_nil(comments.find_pending_key(999))
	end)

	it("returns nil when pending_comments is empty", function()
		config.state.pending_comments = {}
		assert.is_nil(comments.find_pending_key(1))
	end)
end)

describe("data.build_comment_entries", function()
	local function id_fn(s)
		return s
	end

	it("builds entries from comment map", function()
		local map = {
			["a.lua"] = {
				[10] = {
					{ id = 1, body = "hello", user = { login = "alice" }, created_at = "2024-01-01T00:00:00Z" },
				},
			},
		}
		local entries = data.build_comment_entries(map, "/repo", id_fn)
		assert.are.equal(1, #entries)
		assert.are.equal("/repo/a.lua", entries[1].filename)
		assert.are.equal(10, entries[1].lnum)
		assert.are.equal("2024-01-01T00:00:00Z", entries[1].last_ts)
	end)

	it("sorts entries by last_ts descending", function()
		local map = {
			["a.lua"] = {
				[10] = { { id = 1, body = "old", user = { login = "a" }, created_at = "2024-01-01T00:00:00Z" } },
				[20] = { { id = 2, body = "new", user = { login = "b" }, created_at = "2024-02-01T00:00:00Z" } },
			},
		}
		local entries = data.build_comment_entries(map, "/repo", id_fn)
		assert.are.equal(2, #entries)
		assert.are.equal(20, entries[1].lnum) -- newer first
		assert.are.equal(10, entries[2].lnum)
	end)

	it("returns empty for empty map", function()
		local entries = data.build_comment_entries({}, "/repo", id_fn)
		assert.are.same({}, entries)
	end)

	it("uses last comment created_at for sorting", function()
		local map = {
			["a.lua"] = {
				[10] = {
					{ id = 1, body = "first", user = { login = "a" }, created_at = "2024-01-01T00:00:00Z" },
					{ id = 2, body = "reply", user = { login = "b" }, created_at = "2024-03-01T00:00:00Z" },
				},
			},
		}
		local entries = data.build_comment_entries(map, "/repo", id_fn)
		assert.are.equal("2024-03-01T00:00:00Z", entries[1].last_ts)
	end)

	it("labels pending review comments with [pending]", function()
		local map = {
			["a.lua"] = {
				[10] = {
					{
						id = 1,
						body = "submitted",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
						pull_request_review_id = 100,
					},
				},
				[20] = {
					{
						id = 2,
						body = "my pending",
						user = { login = "bob" },
						created_at = "2024-02-01T00:00:00Z",
						pull_request_review_id = 200,
					},
				},
			},
		}
		local entries = data.build_comment_entries(map, "/repo", id_fn, 200)
		assert.are.equal(2, #entries)
		-- Find the pending entry
		local pending_entry, submitted_entry
		for _, e in ipairs(entries) do
			if e.is_pending then
				pending_entry = e
			else
				submitted_entry = e
			end
		end
		assert.is_not_nil(pending_entry)
		assert.is_not_nil(submitted_entry)
		assert.is_truthy(pending_entry.detail:find("%[pending%]"))
		assert.is_truthy(submitted_entry.detail:find("@alice"))
		assert.is_false(submitted_entry.is_pending)
	end)

	it("does not label as pending when pending_review_id is nil", function()
		local map = {
			["a.lua"] = {
				[10] = {
					{
						id = 1,
						body = "comment",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
						pull_request_review_id = 100,
					},
				},
			},
		}
		local entries = data.build_comment_entries(map, "/repo", id_fn, nil)
		assert.are.equal(1, #entries)
		assert.is_false(entries[1].is_pending)
		assert.is_truthy(entries[1].detail:find("@alice"))
	end)

	it("applies format_path_fn to detail display", function()
		local map = {
			["lua/fude/init.lua"] = {
				[42] = {
					{ id = 1, body = "hello", user = { login = "alice" }, created_at = "2024-01-01T00:00:00Z" },
				},
			},
		}
		local tail_fn = function(p)
			return p:match("[^/]+$")
		end
		local entries = data.build_comment_entries(map, "/repo", id_fn, nil, tail_fn)
		assert.are.equal(1, #entries)
		assert.is_truthy(entries[1].detail:find("init.lua:42"))
		assert.is_falsy(entries[1].detail:find("lua/fude/init.lua"))
	end)

	it("keeps full path in ordinal when format_path_fn is set", function()
		local map = {
			["lua/fude/init.lua"] = {
				[42] = {
					{ id = 1, body = "hello", user = { login = "alice" }, created_at = "2024-01-01T00:00:00Z" },
				},
			},
		}
		local tail_fn = function(p)
			return p:match("[^/]+$")
		end
		local entries = data.build_comment_entries(map, "/repo", id_fn, nil, tail_fn)
		assert.is_truthy(entries[1].ordinal:find("lua/fude/init.lua"))
	end)

	it("uses identity when format_path_fn is nil", function()
		local map = {
			["lua/fude/init.lua"] = {
				[10] = {
					{ id = 1, body = "hello", user = { login = "alice" }, created_at = "2024-01-01T00:00:00Z" },
				},
			},
		}
		local entries = data.build_comment_entries(map, "/repo", id_fn, nil, nil)
		assert.is_truthy(entries[1].detail:find("lua/fude/init.lua:10"))
	end)

	it("falls back to original path when format_path_fn returns nil", function()
		local map = {
			["lua/fude/init.lua"] = {
				[10] = {
					{ id = 1, body = "hello", user = { login = "alice" }, created_at = "2024-01-01T00:00:00Z" },
				},
			},
		}
		local nil_fn = function()
			return nil
		end
		local entries = data.build_comment_entries(map, "/repo", id_fn, nil, nil_fn)
		assert.is_truthy(entries[1].detail:find("lua/fude/init.lua:10"))
	end)
end)

describe("build_comment_browser_entries", function()
	local id_fn = function(s)
		return s or ""
	end

	it("keeps independent threads ending on the same line visible", function()
		local input = {
			{ id = 1, path = "a.lua", line = 20, body = "single", created_at = "2026-01-01" },
			{ id = 2, path = "a.lua", start_line = 15, line = 20, body = "range", created_at = "2026-01-02" },
			{ id = 3, path = "a.lua", line = 20, in_reply_to_id = 2, body = "reply", created_at = "2026-01-03" },
		}
		local entries =
			data.build_comment_browser_entries(data.build_comment_map(input), {}, "/repo", id_fn, nil, nil, input)
		assert.are.equal(2, #entries)
		assert.are.same({ input[2], input[3] }, entries[1].comments)
		assert.are.equal(15, entries[1].start_line)
		local format = require("fude.ui.format")
		local rendered = format.format_comment_browser_thread(entries[1], input, {}, id_fn)
		local body = table.concat(rendered.lines, "\n")
		assert.is_truthy(body:find("range", 1, true))
		assert.is_truthy(body:find("reply", 1, true))
		assert.is_nil(body:find("single", 1, true))
		assert.are.equal(20, entries[1].lnum)
	end)

	it("returns empty for no comments and no issue comments", function()
		local entries = data.build_comment_browser_entries({}, {}, "/repo", id_fn, nil, nil)
		assert.are.equal(0, #entries)
	end)

	it("groups surviving replies and displays them even without their deleted root", function()
		local input = {
			{ id = 2, in_reply_to_id = 1, path = "a.lua", line = 20, body = "first reply", created_at = "2026-01-01" },
			{ id = 3, in_reply_to_id = 1, path = "a.lua", line = vim.NIL, body = "second reply", created_at = "2026-01-02" },
		}
		local entries =
			data.build_comment_browser_entries(data.build_comment_map(input), {}, "/repo", id_fn, nil, nil, input)
		assert.are.equal(1, #entries)
		assert.are.same(input, entries[1].comments)
		local result = require("fude.ui.format").format_comment_browser_thread(entries[1], input, {}, id_fn)
		assert.is_truthy(table.concat(result.lines, "\n"):find("second reply", 1, true))
		assert.are.equal(1, data.get_reply_target_id(entries[1].comments[1].id, data.build_comment_map(input)))
	end)

	it("keeps pending status and editable targets within the selected thread", function()
		local input = {
			{
				id = 9,
				path = "a.lua",
				line = 20,
				start_line = 15,
				body = "submitted",
				created_at = "2026-01-01",
				user = { login = "me" },
				is_resolved = true,
			},
			{
				id = 10,
				path = "a.lua",
				line = 20,
				start_line = 15,
				body = "pending",
				created_at = "2026-01-01",
				user = { login = "me" },
				pull_request_review_id = 42,
				in_reply_to_id = vim.NIL,
			},
		}
		local map = data.build_comment_map(input)
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, 42, "me", input)
		assert.are.equal(2, #entries)
		assert.are.equal(9, entries[1].comments[1].id)
		assert.is_false(entries[1].is_pending)
		assert.is_true(entries[1].is_resolved)
		assert.is_true(entries[2].is_pending)
		assert.is_false(entries[2].is_resolved)
		for i, entry in ipairs(entries) do
			assert.are.equal(input[i].id, data.find_editable_comment(entry.comments, "me").id)
			assert.are.equal(input[i].id, data.get_reply_target_id(entry.comments[1].id, map))
		end
	end)

	it("includes outdated roots and replies only once", function()
		local input = {
			{ id = 1, path = "a.lua", line = vim.NIL, original_line = 20, body = "root", is_outdated = true },
			{ id = 2, in_reply_to_id = 1, path = "a.lua", line = vim.NIL, original_line = 20, body = "reply" },
		}
		local entries =
			data.build_comment_browser_entries(data.build_comment_map(input), {}, "/repo", id_fn, nil, nil, input)
		assert.are.equal(1, #entries)
		assert.are.same(input, entries[1].comments)
		assert.is_true(entries[1].is_outdated)
		assert.are.equal(20, entries[1].line)
	end)

	it("builds review entries from comment_map", function()
		local map = {
			["src/foo.lua"] = {
				[10] = {
					{
						id = 1,
						body = "fix this",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
					},
				},
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, nil)
		assert.are.equal(1, #entries)
		assert.are.equal("review", entries[1].type)
		assert.are.equal("src/foo.lua", entries[1].path)
		assert.are.equal(10, entries[1].line)
		assert.are.equal("/repo/src/foo.lua", entries[1].filename)
		assert.are.equal("alice", entries[1].author)
		assert.is_false(entries[1].is_pending)
	end)

	it("builds single issue entry from issue_comments with latest timestamp", function()
		local issue_comments = {
			{ id = 100, body = "first", user = { login = "bob" }, created_at = "2024-01-01T00:00:00Z" },
			{ id = 101, body = "second", user = { login = "alice" }, created_at = "2024-01-03T00:00:00Z" },
		}
		local entries = data.build_comment_browser_entries({}, issue_comments, "/repo", id_fn, nil, nil)
		assert.are.equal(1, #entries)
		assert.are.equal("issue", entries[1].type)
		assert.is_nil(entries[1].path)
		assert.is_nil(entries[1].filename)
		assert.is_nil(entries[1].author)
		assert.are.equal("2024-01-03T00:00:00Z", entries[1].last_ts)
		assert.are.equal(2, #entries[1].comments)
	end)

	it("merges and sorts by timestamp descending", function()
		local map = {
			["src/a.lua"] = {
				[1] = {
					{
						id = 1,
						body = "old",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
					},
				},
			},
		}
		local issue_comments = {
			{ id = 2, body = "new", user = { login = "bob" }, created_at = "2024-01-03T00:00:00Z" },
		}
		local entries = data.build_comment_browser_entries(map, issue_comments, "/repo", id_fn, nil, nil)
		assert.are.equal(2, #entries)
		assert.are.equal("issue", entries[1].type) -- newer first
		assert.are.equal("review", entries[2].type)
	end)

	it("marks pending review comments", function()
		local map = {
			["src/a.lua"] = {
				[1] = {
					{
						id = 1,
						body = "pending",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
						pull_request_review_id = 42,
					},
				},
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, 42, nil)
		assert.are.equal(1, #entries)
		assert.is_true(entries[1].is_pending)
	end)

	it("marks is_own when github_user matches author", function()
		local map = {
			["src/a.lua"] = {
				[1] = {
					{
						id = 1,
						body = "mine",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
					},
				},
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, "alice")
		assert.is_true(entries[1].is_own)
	end)

	it("marks is_own false when github_user differs", function()
		local map = {
			["src/a.lua"] = {
				[1] = {
					{
						id = 1,
						body = "not mine",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
					},
				},
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, "bob")
		assert.is_false(entries[1].is_own)
	end)

	it("handles missing user gracefully", function()
		local map = {
			["src/a.lua"] = {
				[1] = {
					{ id = 1, body = "x", user = nil, created_at = "2024-01-01T00:00:00Z" },
				},
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, nil)
		assert.are.equal("unknown", entries[1].author)
	end)

	it("issue comments have is_pending false", function()
		local issue_comments = {
			{ id = 1, body = "x", user = { login = "a" }, created_at = "2024-01-01T00:00:00Z" },
		}
		local entries = data.build_comment_browser_entries({}, issue_comments, "/repo", id_fn, 42, nil)
		assert.is_false(entries[1].is_pending)
	end)

	it("marks is_outdated when any comment in thread is outdated", function()
		local map = {
			["src/a.lua"] = {
				[1] = {
					{
						id = 1,
						body = "outdated comment",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
						is_outdated = true,
					},
				},
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, nil)
		assert.are.equal(1, #entries)
		assert.is_true(entries[1].is_outdated)
	end)

	it("marks is_outdated false when no comment is outdated", function()
		local map = {
			["src/a.lua"] = {
				[1] = {
					{
						id = 1,
						body = "normal comment",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
						-- no is_outdated field
					},
				},
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, nil)
		assert.are.equal(1, #entries)
		assert.is_false(entries[1].is_outdated)
	end)

	it("marks is_outdated true if any comment in thread has is_outdated", function()
		local map = {
			["src/a.lua"] = {
				[1] = {
					{
						id = 1,
						body = "first",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
						is_outdated = false,
					},
					{
						id = 2,
						body = "second outdated",
						in_reply_to_id = 1,
						user = { login = "bob" },
						created_at = "2024-01-02T00:00:00Z",
						is_outdated = true,
					},
				},
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, nil)
		assert.are.equal(1, #entries)
		assert.is_true(entries[1].is_outdated)
	end)

	it("issue comments do not have is_outdated flag", function()
		local issue_comments = {
			{ id = 1, body = "issue comment", user = { login = "a" }, created_at = "2024-01-01T00:00:00Z" },
		}
		local entries = data.build_comment_browser_entries({}, issue_comments, "/repo", id_fn, nil, nil)
		assert.are.equal(1, #entries)
		-- issue comments don't have is_outdated, should be nil or false
		assert.is_falsy(entries[1].is_outdated)
	end)

	it("marks is_resolved when every comment in the entry is resolved", function()
		local map = {
			["src/a.lua"] = {
				[1] = {
					{
						id = 1,
						body = "root",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
						is_resolved = true,
					},
					{
						id = 2,
						body = "reply",
						user = { login = "bob" },
						created_at = "2024-01-02T00:00:00Z",
						is_resolved = true,
						in_reply_to_id = 1,
					},
				},
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, nil)
		assert.are.equal(1, #entries)
		assert.is_true(entries[1].is_resolved)
	end)

	it("keeps resolved state separate for independent threads on the same line", function()
		local map = {
			["src/a.lua"] = {
				[1] = {
					{
						id = 1,
						body = "resolved thread root",
						user = { login = "alice" },
						created_at = "2024-01-01T00:00:00Z",
						is_resolved = true,
					},
					{
						id = 2,
						body = "unresolved thread root on same line",
						user = { login = "bob" },
						created_at = "2024-01-02T00:00:00Z",
					},
				},
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, nil)
		assert.are.equal(2, #entries)
		assert.is_false(entries[1].is_resolved)
		assert.is_true(entries[2].is_resolved)
	end)

	it("marks is_resolved on outdated entries built from all_comments", function()
		local all_comments = {
			{
				id = 100,
				path = "src/old.lua",
				line = nil,
				body = "outdated and resolved",
				user = { login = "alice" },
				created_at = "2024-01-01T00:00:00Z",
				is_outdated = true,
				is_resolved = true,
			},
		}
		local entries = data.build_comment_browser_entries({}, {}, "/repo", id_fn, nil, nil, all_comments)
		assert.are.equal(1, #entries)
		assert.is_true(entries[1].is_outdated)
		assert.is_true(entries[1].is_resolved)
	end)

	it("includes outdated comments from all_comments that are not in comment_map", function()
		-- comment_map has no entries (outdated comments are excluded from comment_map)
		local map = {}
		-- all_comments has an outdated comment with no line/original_line
		local all_comments = {
			{
				id = 100,
				path = "src/old.lua",
				line = nil, -- outdated: no line (original_line is also nil/unset)
				body = "outdated comment",
				user = { login = "alice" },
				created_at = "2024-01-01T00:00:00Z",
				is_outdated = true,
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, nil, all_comments)
		assert.are.equal(1, #entries)
		assert.are.equal("review", entries[1].type)
		assert.are.equal("src/old.lua", entries[1].path)
		assert.is_nil(entries[1].line)
		assert.is_true(entries[1].is_outdated)
		assert.are.equal(100, entries[1].comments[1].id)
	end)

	it("uses original_line for outdated comments display", function()
		local map = {}
		local all_comments = {
			{
				id = 101,
				path = "src/old.lua",
				line = nil,
				original_line = 42, -- original line number for display
				body = "outdated with original_line",
				user = { login = "bob" },
				created_at = "2024-01-02T00:00:00Z",
				is_outdated = true,
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, nil, all_comments)
		assert.are.equal(1, #entries)
		assert.are.equal(42, entries[1].line) -- original_line used for display
		assert.are.equal(42, entries[1].lnum)
		assert.is_true(entries[1].is_outdated)
	end)

	it("does not duplicate outdated comments already in comment_map", function()
		-- An outdated comment that has a line (from comment_map)
		local map = {
			["src/a.lua"] = {
				[10] = {
					{
						id = 200,
						body = "outdated but has line",
						user = { login = "bob" },
						created_at = "2024-01-01T00:00:00Z",
						is_outdated = true,
					},
				},
			},
		}
		local all_comments = {
			{
				id = 200,
				path = "src/a.lua",
				line = 10,
				body = "outdated but has line",
				user = { login = "bob" },
				created_at = "2024-01-01T00:00:00Z",
				is_outdated = true,
			},
		}
		local entries = data.build_comment_browser_entries(map, {}, "/repo", id_fn, nil, nil, all_comments)
		-- Should have only 1 entry, not duplicated
		assert.are.equal(1, #entries)
		assert.is_true(entries[1].is_outdated)
	end)

	it("outdated comment entry has nil line and lnum", function()
		local all_comments = {
			{
				id = 300,
				path = "src/file.lua",
				line = nil,
				body = "no line",
				user = { login = "charlie" },
				created_at = "2024-01-01T00:00:00Z",
				is_outdated = true,
			},
		}
		local entries = data.build_comment_browser_entries({}, {}, "/repo", id_fn, nil, nil, all_comments)
		assert.are.equal(1, #entries)
		assert.is_nil(entries[1].line)
		assert.is_nil(entries[1].lnum)
		assert.are.equal("/repo/src/file.lua", entries[1].filename)
	end)
end)

describe("is_outdated_comment", function()
	it("returns true when line is nil and original_line exists", function()
		local comment = { path = "a.lua", line = nil, original_line = 10, body = "outdated" }
		assert.is_true(data.is_outdated_comment(comment))
	end)

	it("returns true when line is vim.NIL and original_line exists", function()
		local comment = { path = "a.lua", line = vim.NIL, original_line = 10, body = "outdated" }
		assert.is_true(data.is_outdated_comment(comment))
	end)

	it("returns false when line exists", function()
		local comment = { path = "a.lua", line = 10, original_line = 10, body = "current" }
		assert.is_false(data.is_outdated_comment(comment))
	end)

	it("returns false when both line and original_line are nil", function()
		local comment = { path = "a.lua", line = nil, original_line = nil, body = "no line" }
		assert.is_false(data.is_outdated_comment(comment))
	end)

	it("returns false when both line and original_line are vim.NIL", function()
		local comment = { path = "a.lua", line = vim.NIL, original_line = vim.NIL, body = "no line" }
		assert.is_false(data.is_outdated_comment(comment))
	end)

	it("returns false when line exists but original_line is nil", function()
		local comment = { path = "a.lua", line = 10, original_line = nil, body = "only line" }
		assert.is_false(data.is_outdated_comment(comment))
	end)
end)

describe("build_file_comment_counts", function()
	it("counts submitted comments from comments array", function()
		local cmt_list = {
			{ id = 1, path = "src/a.lua", line = 10 },
			{ id = 2, path = "src/a.lua", line = 10 },
			{ id = 3, path = "src/a.lua", line = 20 },
			{ id = 4, path = "src/b.lua", line = 5 },
		}
		local result = data.build_file_comment_counts(cmt_list, {})
		assert.are.equal(3, result["src/a.lua"].submitted)
		assert.are.equal(0, result["src/a.lua"].pending)
		assert.are.equal(0, result["src/a.lua"].outdated)
		assert.are.equal(1, result["src/b.lua"].submitted)
		assert.are.equal(0, result["src/b.lua"].pending)
	end)

	it("counts outdated comments", function()
		local cmt_list = {
			{ id = 1, path = "src/a.lua", line = 10 },
			{ id = 2, path = "src/a.lua", line = nil, original_line = 15 }, -- outdated
			{ id = 3, path = "src/a.lua", line = nil, original_line = 20 }, -- outdated
			{ id = 4, path = "src/b.lua", line = nil, original_line = 5 }, -- outdated
		}
		local result = data.build_file_comment_counts(cmt_list, {})
		assert.are.equal(3, result["src/a.lua"].submitted)
		assert.are.equal(2, result["src/a.lua"].outdated)
		assert.are.equal(1, result["src/b.lua"].submitted)
		assert.are.equal(1, result["src/b.lua"].outdated)
	end)

	it("counts pending comments from pending_comments", function()
		local pending = {
			["src/a.lua:10:10"] = { path = "src/a.lua", line = 10, body = "fix" },
			["src/a.lua:20:25"] = { path = "src/a.lua", line = 25, body = "another" },
			["src/b.lua:1:1"] = { path = "src/b.lua", line = 1, body = "comment" },
		}
		local result = data.build_file_comment_counts({}, pending)
		assert.are.equal(0, result["src/a.lua"].submitted)
		assert.are.equal(2, result["src/a.lua"].pending)
		assert.are.equal(0, result["src/b.lua"].submitted)
		assert.are.equal(1, result["src/b.lua"].pending)
	end)

	it("combines submitted, pending, and outdated counts", function()
		local cmt_list = {
			{ id = 1, path = "src/a.lua", line = 10 },
			{ id = 2, path = "src/a.lua", line = nil, original_line = 15 }, -- outdated
		}
		local pending = {
			["src/a.lua:20:20"] = { path = "src/a.lua", line = 20, body = "pending" },
		}
		local result = data.build_file_comment_counts(cmt_list, pending)
		assert.are.equal(2, result["src/a.lua"].submitted)
		assert.are.equal(1, result["src/a.lua"].pending)
		assert.are.equal(1, result["src/a.lua"].outdated)
	end)

	it("returns empty table for empty inputs", function()
		local result = data.build_file_comment_counts({}, {})
		assert.are.same({}, result)
	end)

	it("handles nil inputs", function()
		local result = data.build_file_comment_counts(nil, nil)
		assert.are.same({}, result)
	end)

	it("handles file with pending only (no submitted)", function()
		local pending = {
			["new/file.lua:1:5"] = { path = "new/file.lua", line = 5, body = "comment" },
		}
		local result = data.build_file_comment_counts({}, pending)
		assert.are.equal(0, result["new/file.lua"].submitted)
		assert.are.equal(1, result["new/file.lua"].pending)
		assert.are.equal(0, result["new/file.lua"].outdated)
	end)

	it("handles path with colons in pending_comments key", function()
		local pending = {
			["a:b/c.lua:1:5"] = { path = "a:b/c.lua", line = 5, body = "comment" },
		}
		local result = data.build_file_comment_counts({}, pending)
		assert.are.equal(0, result["a:b/c.lua"].submitted)
		assert.are.equal(1, result["a:b/c.lua"].pending)
	end)

	it("skips comments without path", function()
		local cmt_list = {
			{ id = 1, path = nil, line = 10 },
			{ id = 2, path = "src/a.lua", line = 10 },
		}
		local result = data.build_file_comment_counts(cmt_list, {})
		assert.are.equal(1, result["src/a.lua"].submitted)
		assert.is_nil(result[nil])
	end)

	it("excludes pending comments from submitted count to avoid double-counting", function()
		-- Simulate sync.lua behavior: pending review comments are in both
		-- state.comments and state.pending_comments
		local cmt_list = {
			{ id = 1, path = "src/a.lua", line = 10 }, -- submitted
			{ id = 2, path = "src/a.lua", line = 20 }, -- pending (also in pending_comments)
			{ id = 3, path = "src/a.lua", line = 30 }, -- pending (also in pending_comments)
		}
		local pending = {
			["src/a.lua:20:20"] = { id = 2, path = "src/a.lua", line = 20, body = "pending1" },
			["src/a.lua:30:30"] = { id = 3, path = "src/a.lua", line = 30, body = "pending2" },
		}
		local result = data.build_file_comment_counts(cmt_list, pending)
		-- Should count: 1 submitted (id=1), 2 pending (id=2,3)
		-- Without fix, would incorrectly count: 3 submitted, 2 pending = 5 total
		assert.are.equal(1, result["src/a.lua"].submitted)
		assert.are.equal(2, result["src/a.lua"].pending)
	end)

	it("counts a thread once whatever its number of replies", function()
		local cmt_list = {
			{ id = 1, path = "src/a.lua", line = 10 },
			{ id = 2, path = "src/a.lua", line = 10, in_reply_to_id = 1 },
			{ id = 3, path = "src/a.lua", line = 10, in_reply_to_id = 2 },
			{ id = 4, path = "src/a.lua", line = 10 }, -- another thread on the same line
		}
		local result = data.build_file_comment_counts(cmt_list, {})
		assert.are.equal(2, result["src/a.lua"].submitted)
	end)

	it("keeps the replies of a deleted root as one thread", function()
		local cmt_list = {
			{ id = 2, path = "src/a.lua", line = 10, in_reply_to_id = 1 },
			{ id = 3, path = "src/a.lua", line = 10, in_reply_to_id = 1 },
		}
		local result = data.build_file_comment_counts(cmt_list, {})
		assert.are.equal(1, result["src/a.lua"].submitted)
	end)

	it("counts an outdated thread once", function()
		local cmt_list = {
			{ id = 1, path = "src/a.lua", line = nil, original_line = 15 },
			{ id = 2, path = "src/a.lua", line = nil, original_line = 15, in_reply_to_id = 1 },
		}
		local result = data.build_file_comment_counts(cmt_list, {})
		assert.are.equal(1, result["src/a.lua"].submitted)
		assert.are.equal(1, result["src/a.lua"].outdated)
	end)
end)

describe("merge_pending_into_comments", function()
	it("returns existing comments unchanged when pending_comments is empty", function()
		local existing = {
			{ id = 1, path = "foo.lua", line = 10, body = "submitted" },
		}
		local merged, map = data.merge_pending_into_comments(existing, {}, 100, "user1")
		assert.are.equal(1, #merged)
		assert.are.equal("submitted", merged[1].body)
		assert.is_not_nil(map["foo.lua"])
		assert.is_not_nil(map["foo.lua"][10])
	end)

	it("returns existing comments unchanged when pending_review_id is nil", function()
		local existing = {
			{ id = 1, path = "foo.lua", line = 10, body = "submitted" },
		}
		local pending = {
			["bar.lua:5:5"] = { path = "bar.lua", body = "pending", line = 5, side = "RIGHT" },
		}
		local merged, map = data.merge_pending_into_comments(existing, pending, nil, "user1")
		assert.are.equal(1, #merged)
		assert.is_nil(map["bar.lua"])
	end)

	it("merges a single pending comment into existing comments", function()
		local existing = {
			{ id = 1, path = "foo.lua", line = 10, body = "submitted", pull_request_review_id = 50 },
		}
		local pending = {
			["bar.lua:5:5"] = { path = "bar.lua", body = "pending comment", line = 5, side = "RIGHT" },
		}
		local merged, map = data.merge_pending_into_comments(existing, pending, 100, "user1")
		assert.are.equal(2, #merged)
		assert.is_not_nil(map["foo.lua"])
		assert.is_not_nil(map["foo.lua"][10])
		assert.is_not_nil(map["bar.lua"])
		assert.is_not_nil(map["bar.lua"][5])
		-- Verify the synthetic comment has pull_request_review_id
		local pending_in_map = map["bar.lua"][5][1]
		assert.are.equal(100, pending_in_map.pull_request_review_id)
		assert.are.equal("pending comment", pending_in_map.body)
	end)

	it("merges multiple pending comments", function()
		local existing = {}
		local pending = {
			["a.lua:1:1"] = { path = "a.lua", body = "first", line = 1, side = "RIGHT" },
			["b.lua:2:2"] = { path = "b.lua", body = "second", line = 2, side = "RIGHT" },
		}
		local merged, map = data.merge_pending_into_comments(existing, pending, 100, "user1")
		assert.are.equal(2, #merged)
		assert.is_not_nil(map["a.lua"])
		assert.is_not_nil(map["a.lua"][1])
		assert.is_not_nil(map["b.lua"])
		assert.is_not_nil(map["b.lua"][2])
	end)

	it("keeps resolved comments in the merged comment_map", function()
		-- Resolved comments are never dropped from the map; the resolved-visibility
		-- toggle only hides their inline boxes at render time.
		local existing = {
			{ id = 1, path = "foo.lua", line = 10, body = "resolved", is_resolved = true },
		}
		local pending = {
			["bar.lua:5:5"] = { path = "bar.lua", body = "pending", line = 5, side = "RIGHT" },
		}
		local merged, map = data.merge_pending_into_comments(existing, pending, 100, "user1")
		assert.are.equal(2, #merged)
		assert.is_not_nil(map["foo.lua"][10])
		assert.is_not_nil(map["bar.lua"][5])
	end)

	it("deduplicates by removing existing comments with same pending_review_id", function()
		local existing = {
			{ id = 1, path = "foo.lua", line = 10, body = "submitted", pull_request_review_id = 50 },
			{ id = 2, path = "bar.lua", line = 5, body = "old pending", pull_request_review_id = 100 },
		}
		local pending = {
			["bar.lua:5:5"] = { path = "bar.lua", body = "new pending", line = 5, side = "RIGHT" },
		}
		local merged, map = data.merge_pending_into_comments(existing, pending, 100, "user1")
		-- Old pending (id=2) should be replaced by new synthetic
		assert.are.equal(2, #merged)
		assert.is_not_nil(map["foo.lua"])
		assert.is_not_nil(map["bar.lua"])
		assert.are.equal("new pending", map["bar.lua"][5][1].body)
		assert.are.equal(100, map["bar.lua"][5][1].pull_request_review_id)
	end)

	it("handles multi-line pending comments", function()
		local existing = {}
		local pending = {
			["foo.lua:10:15"] = {
				path = "foo.lua",
				body = "multi-line",
				line = 15,
				side = "RIGHT",
				start_line = 10,
				start_side = "RIGHT",
			},
		}
		local merged, map = data.merge_pending_into_comments(existing, pending, 100, "user1")
		assert.are.equal(1, #merged)
		local c = merged[1]
		assert.are.equal(15, c.line)
		assert.are.equal(10, c.start_line)
		assert.are.equal("RIGHT", c.start_side)
		assert.are.equal(100, c.pull_request_review_id)
		-- comment_map keys by end line
		assert.is_not_nil(map["foo.lua"][15])
	end)

	it("sets user info on synthetic comments", function()
		local pending = {
			["foo.lua:5:5"] = { path = "foo.lua", body = "test", line = 5, side = "RIGHT" },
		}
		local merged, _ = data.merge_pending_into_comments({}, pending, 100, "testuser")
		assert.is_not_nil(merged[1].user)
		assert.are.equal("testuser", merged[1].user.login)
	end)

	it("handles nil github_user", function()
		local pending = {
			["foo.lua:5:5"] = { path = "foo.lua", body = "test", line = 5, side = "RIGHT" },
		}
		local merged, _ = data.merge_pending_into_comments({}, pending, 100, nil)
		assert.is_nil(merged[1].user)
	end)

	it("preserves pending comment id when available", function()
		local pending = {
			["foo.lua:5:5"] = { id = 999, path = "foo.lua", body = "test", line = 5, side = "RIGHT" },
		}
		local merged, _ = data.merge_pending_into_comments({}, pending, 100, nil)
		assert.are.equal(999, merged[1].id)
	end)
end)

describe("merge_draft_entries", function()
	local function fmt(s)
		return s
	end

	it("matches range drafts exactly and keeps ambiguous ranges as separate drafts", function()
		local entries = {
			{ type = "review", path = "a.lua", start_line = 15, line = 20, comments = { { id = 1 } } },
			{ type = "review", path = "a.lua", line = 20, comments = { { id = 2 } } },
		}
		data.merge_draft_entries(entries, {
			{ kind = "line", path = "a.lua", start_line = 15, end_line = 20 },
		}, "/repo", fmt)
		local by_id = {}
		for _, e in ipairs(entries) do
			by_id[e.comments[1].id] = e
		end
		assert.is_true(by_id[1].has_draft)
		assert.is_nil(by_id[2].has_draft)
		local same_range = {
			{ type = "review", path = "a.lua", start_line = 15, line = 20, comments = { { id = 1 } } },
			{ type = "review", path = "a.lua", start_line = 15, line = 20, comments = { { id = 2 } } },
		}
		data.merge_draft_entries(same_range, {
			{ kind = "suggest", path = "a.lua", start_line = 15, end_line = 20, saved_at = "2099-01-01" },
			{ kind = "reply", comment_id = 2 },
		}, "/repo", fmt)
		assert.are.equal(3, #same_range)
		assert.are.equal("draft", same_range[1].type)
		for _, e in ipairs(same_range) do
			if e.comments then
				assert.are.equal(e.comments[1].id == 2, e.has_draft == true)
			end
		end
	end)

	it("marks an existing thread entry that has a reply draft (no new row)", function()
		local entries = {
			{ type = "review", path = "a.lua", line = 5, last_ts = "2026-01-02T00:00:00Z", comments = { { id = 10 } } },
		}
		local out = data.merge_draft_entries(entries, {
			{ kind = "reply", comment_id = 10, body = "wip", saved_at = "2026-01-01T00:00:00Z" },
		}, "/repo", fmt)
		assert.are.equal(1, #out)
		assert.is_true(out[1].has_draft)
	end)

	it("marks an existing entry that has an edit draft", function()
		local entries = {
			{ type = "review", path = "a.lua", line = 5, last_ts = "t", comments = { { id = 10 }, { id = 11 } } },
		}
		local out = data.merge_draft_entries(entries, {
			{ kind = "edit", comment_id = 11, body = "x", saved_at = "t" },
		}, "/repo", fmt)
		assert.are.equal(1, #out)
		assert.is_true(out[1].has_draft)
	end)

	it("marks the issue entry when an issue draft exists", function()
		local entries = { { type = "issue", last_ts = "t", comments = { { id = 1 } } } }
		local out = data.merge_draft_entries(entries, {
			{ kind = "issue", body = "x", saved_at = "t" },
		}, "/repo", fmt)
		assert.are.equal(1, #out)
		assert.is_true(out[1].has_draft)
	end)

	it("marks a review entry at the same path:line for a line draft", function()
		local entries = {
			{ type = "review", path = "a.lua", line = 5, last_ts = "t", comments = { { id = 10 } } },
		}
		local out = data.merge_draft_entries(entries, {
			{ kind = "line", path = "a.lua", start_line = 5, end_line = 5, body = "x", saved_at = "t" },
		}, "/repo", fmt)
		assert.are.equal(1, #out)
		assert.is_true(out[1].has_draft)
	end)

	it("synthesizes a draft row for a new line draft with no existing entry", function()
		local out = data.merge_draft_entries({}, {
			{ kind = "line", path = "b.lua", start_line = 7, end_line = 7, body = "new", saved_at = "2026-01-01T00:00:00Z" },
		}, "/repo", fmt)
		assert.are.equal(1, #out)
		assert.are.equal("draft", out[1].type)
		assert.are.equal("b.lua", out[1].path)
		assert.are.equal(7, out[1].line)
		assert.are.equal("/repo/b.lua", out[1].filename)
		assert.are.equal("new", out[1].body)
	end)

	it("synthesizes a draft row for a new issue draft", function()
		local out = data.merge_draft_entries({}, {
			{ kind = "issue", body = "prc", saved_at = "t" },
		}, "/repo", fmt)
		assert.are.equal(1, #out)
		assert.are.equal("draft", out[1].type)
		assert.are.equal("issue", out[1].kind)
	end)

	it("skips reply/edit drafts whose target is not in the list", function()
		local out = data.merge_draft_entries({}, {
			{ kind = "reply", comment_id = 999, body = "x", saved_at = "t" },
			{ kind = "edit", comment_id = 998, body = "y", saved_at = "t" },
		}, "/repo", fmt)
		assert.are.equal(0, #out)
	end)

	it("sorts merged entries by last_ts descending", function()
		local entries = {
			{ type = "review", path = "a.lua", line = 1, last_ts = "2026-01-02T00:00:00Z", comments = { { id = 1 } } },
		}
		local out = data.merge_draft_entries(entries, {
			{ kind = "line", path = "b.lua", start_line = 2, end_line = 2, body = "x", saved_at = "2026-01-03T00:00:00Z" },
		}, "/repo", fmt)
		assert.are.equal(2, #out)
		assert.are.equal("2026-01-03T00:00:00Z", out[1].last_ts)
	end)

	it("returns entries unchanged when drafts_list is empty", function()
		local entries = { { type = "review", last_ts = "t", comments = {} } }
		local out = data.merge_draft_entries(entries, {}, "/repo", fmt)
		assert.are.equal(1, #out)
		assert.is_nil(out[1].has_draft)
	end)
end)

describe("merge_draft_entries draft key", function()
	local drafts = require("fude.drafts")
	local REPO, PR = "owner/repo", 42
	local function fmt(s)
		return s
	end
	local function line_draft(path, first, last, body)
		return {
			key = drafts.make_draft_key(REPO, PR, "line", path, first, last),
			kind = "line",
			path = path,
			start_line = first,
			end_line = last,
			body = body,
			saved_at = "2026-01-01T00:00:00Z",
		}
	end
	local function draft_rows(entries)
		local rows = {}
		for _, e in ipairs(entries) do
			if e.type == "draft" then
				table.insert(rows, e)
			end
		end
		return rows
	end

	-- Alloy RowCarriesOwnKey_unguarded: a key rebuilt from the row's start line
	-- (line:P0:6:6) differs from the draft's own key (line:P0:6:7).
	it("carries the draft's own key for a ranged draft", function()
		local d = line_draft("P0", 6, 7, "ranged")
		local rows = draft_rows(data.merge_draft_entries({}, { d }, "/repo", fmt))
		assert.are.equal(1, #rows)
		assert.are.equal(drafts.make_draft_key(REPO, PR, "line", "P0", 6, 7), rows[1].draft_key)
		assert.are.equal(d.key, rows[1].draft_key)
	end)

	-- Alloy RowKeysDistinct_unguarded: L1-L7 and L1-L1 share a start line, so keys
	-- rebuilt from it would both be line:P0:1:1.
	it("gives drafts sharing a start line distinct keys", function()
		local wide = line_draft("P0", 1, 7, "wide")
		local single = line_draft("P0", 1, 1, "single")
		local rows = draft_rows(data.merge_draft_entries({}, { wide, single }, "/repo", fmt))
		assert.are.equal(2, #rows)
		assert.are_not.equal(rows[1].draft_key, rows[2].draft_key)
		local by_body = {}
		for _, r in ipairs(rows) do
			by_body[r.body] = r
		end
		assert.are.equal(wide.key, by_body.wide.draft_key)
		assert.are.equal(single.key, by_body.single.draft_key)
	end)

	-- Alloy MatchedKeyNotOnRow_unguarded: the L1-L1 and reply drafts attach to the
	-- thread; a key rebuilt from the L1-L7 row (line:P0:1:1) is the matched one.
	it("never puts a matched draft's key on a draft row", function()
		local entries = {
			{ type = "review", path = "P0", line = 1, last_ts = "t", comments = { { id = 100 } } },
		}
		local single = line_draft("P0", 1, 1, "single")
		local wide = line_draft("P0", 1, 7, "wide")
		local reply = {
			key = drafts.make_draft_key(REPO, PR, "reply", 100),
			kind = "reply",
			comment_id = 100,
			body = "reply",
			saved_at = "2026-01-01T00:00:00Z",
		}
		local out = data.merge_draft_entries(entries, { single, wide, reply }, "/repo", fmt)
		local rows = draft_rows(out)
		assert.are.equal(1, #rows)
		assert.are.equal(wide.key, rows[1].draft_key)
		for _, r in ipairs(rows) do
			assert.are_not.equal(single.key, r.draft_key)
			assert.are_not.equal(reply.key, r.draft_key)
		end
	end)
end)

describe("build_pr_level_comments", function()
	it("appends submitted review bodies as review-summary comments, oldest first", function()
		local issue_comments = {
			{ id = 10, body = "issue", user = { login = "bob" }, created_at = "2024-01-02T00:00:00Z" },
		}
		local reviews = {
			{
				id = 5,
				state = "APPROVED",
				body = "LGTM",
				user = { login = "alice" },
				submitted_at = "2024-01-03T00:00:00Z",
			},
			{
				id = 4,
				state = "CHANGES_REQUESTED",
				body = "please fix",
				user = { login = "carol" },
				submitted_at = "2024-01-01T00:00:00Z",
			},
		}
		local out = data.build_pr_level_comments(issue_comments, reviews)
		assert.are.same({ 4, 10, 5 }, { out[1].id, out[2].id, out[3].id })
		assert.is_true(out[1].is_review_summary)
		assert.are.equal("CHANGES_REQUESTED", out[1].review_state)
		assert.are.equal("2024-01-01T00:00:00Z", out[1].created_at)
		assert.is_nil(out[2].is_review_summary)
		assert.are.equal("alice", out[3].user.login)
	end)

	it("skips PENDING reviews and reviews with an empty or blank body", function()
		local reviews = {
			{ id = 1, state = "PENDING", body = "unsubmitted", submitted_at = "2024-01-01T00:00:00Z" },
			{ id = 2, state = "COMMENTED", body = "", submitted_at = "2024-01-01T00:00:00Z" },
			{ id = 3, state = "COMMENTED", body = " \n", submitted_at = "2024-01-01T00:00:00Z" },
			{ id = 4, state = "COMMENTED", body = "real", submitted_at = "2024-01-01T00:00:00Z" },
		}
		local out = data.build_pr_level_comments({}, reviews)
		assert.are.equal(1, #out)
		assert.are.equal(4, out[1].id)
	end)

	it("keeps APPROVED / CHANGES_REQUESTED / DISMISSED reviews without a body", function()
		local reviews = {
			{ id = 1, state = "APPROVED", body = "", submitted_at = "2024-01-01T00:00:00Z" },
			{ id = 2, state = "CHANGES_REQUESTED", body = " \n", submitted_at = "2024-01-02T00:00:00Z" },
			{ id = 3, state = "DISMISSED", body = vim.NIL, submitted_at = "2024-01-03T00:00:00Z" },
			{ id = 4, state = "COMMENTED", body = "", submitted_at = "2024-01-04T00:00:00Z" },
			{ id = 5, state = "PENDING", body = "", submitted_at = vim.NIL },
			{ id = 6, state = vim.NIL, body = "", submitted_at = "2024-01-05T00:00:00Z" },
		}
		local out = data.build_pr_level_comments({}, reviews)
		assert.are.same({ 1, 2, 3 }, { out[1] and out[1].id, out[2] and out[2].id, out[3] and out[3].id })
		assert.are.equal(3, #out)
		assert.are.equal("APPROVED", out[1].review_state)
		assert.are.equal("", out[1].body)
		assert.are.equal(" \n", out[2].body)
		-- JSON null body becomes "" so display code can split it
		assert.are.equal("", out[3].body)
		assert.is_true(out[3].is_review_summary)
	end)

	it("tolerates JSON null fields and nil inputs", function()
		local reviews = {
			{
				id = 1,
				state = "COMMENTED",
				body = "deleted user",
				user = vim.NIL,
				submitted_at = vim.NIL,
			},
			{ id = 2, state = "COMMENTED", body = vim.NIL, submitted_at = "2024-01-01T00:00:00Z" },
			vim.NIL,
		}
		local out = data.build_pr_level_comments(nil, reviews)
		assert.are.equal(1, #out)
		assert.is_nil(out[1].user)
		assert.are.equal("", out[1].created_at)
		assert.are.same({}, data.build_pr_level_comments(nil, nil))
	end)

	it("orders equal timestamps by id so the result is deterministic", function()
		local reviews = {
			{ id = 9, state = "COMMENTED", body = "b", submitted_at = "2024-01-01T00:00:00Z" },
			{ id = 8, state = "COMMENTED", body = "a", submitted_at = "2024-01-01T00:00:00Z" },
		}
		local out = data.build_pr_level_comments({}, reviews)
		assert.are.same({ 8, 9 }, { out[1].id, out[2].id })
	end)

	it("compares tie-breaking ids numerically across a digit boundary", function()
		local ts = "2024-01-01T00:00:00Z"
		local issue_comments = {
			{ id = 1000000000, body = "newer", user = { login = "me" }, created_at = ts },
			{ id = 999999999, body = "older", user = { login = "me" }, created_at = ts },
		}
		local out = data.build_pr_level_comments(issue_comments, {})
		-- a string comparison would put 1000000000 first
		assert.are.same({ 999999999, 1000000000 }, { out[1].id, out[2].id })
		-- so e/d would otherwise target the older comment
		assert.are.equal(1000000000, data.find_editable_comment(out, "me").id)
	end)
end)

describe("find_editable_comment", function()
	it("returns the user's most recent non-summary comment", function()
		local thread = {
			{ id = 1, user = { login = "me" } },
			{ id = 2, user = { login = "other" } },
			{ id = 3, user = { login = "me" } },
			{ id = 4, user = { login = "me" }, is_review_summary = true },
		}
		assert.are.equal(3, data.find_editable_comment(thread, "me").id)
	end)

	it("returns nil when only review summaries or others' comments remain", function()
		local thread = {
			{ id = 1, user = { login = "other" } },
			{ id = 2, user = { login = "me" }, is_review_summary = true },
			{ id = 3, user = vim.NIL },
		}
		assert.is_nil(data.find_editable_comment(thread, "me"))
		assert.is_nil(data.find_editable_comment(thread, nil))
		assert.is_nil(data.find_editable_comment({}, "me"))
	end)
end)

describe("build_pr_level_comments html_url", function()
	it("keeps the review's html_url on the review-summary comment", function()
		local reviews = {
			{
				id = 7,
				state = "APPROVED",
				body = "LGTM",
				html_url = "https://github.com/o/r/pull/1#pullrequestreview-7",
				submitted_at = "2024-01-01T00:00:00Z",
			},
			{ id = 8, state = "COMMENTED", body = "x", html_url = vim.NIL, submitted_at = "2024-01-02T00:00:00Z" },
		}
		local out = data.build_pr_level_comments({}, reviews)
		assert.are.equal("https://github.com/o/r/pull/1#pullrequestreview-7", out[1].html_url)
		assert.is_nil(out[2].html_url)
	end)
end)

describe("find_comment_url", function()
	local url = "https://github.com/o/r/pull/1#discussion_r10"

	it("returns the html_url of a published comment", function()
		assert.are.equal(url, data.find_comment_url({ id = 10, html_url = url, pull_request_review_id = 3 }, 9, false))
	end)

	it("returns the html_url when there is no pending review", function()
		assert.are.equal(url, data.find_comment_url({ id = 10, html_url = url, pull_request_review_id = 3 }, nil))
	end)

	it("refuses a comment of the pending review even when it has an html_url", function()
		local got, reason = data.find_comment_url({ html_url = url, pull_request_review_id = 9 }, 9, false)
		assert.is_nil(got)
		assert.are.equal("Pending comments are not published on GitHub until the review is submitted", reason)
	end)

	it("refuses a local review comment", function()
		local got, reason = data.find_comment_url({ id = "abc", body = "x" }, nil, true)
		assert.is_nil(got)
		assert.are.equal("Local review comments are not on GitHub", reason)
	end)

	it("explains a missing comment and a missing or non-string html_url", function()
		assert.are.same({ nil, "No comment under cursor" }, { data.find_comment_url(nil, nil, false) })
		assert.are.same({ nil, "This comment has no GitHub URL" }, { data.find_comment_url({ id = 1 }, nil, false) })
		assert.are.same(
			{ nil, "This comment has no GitHub URL" },
			{ data.find_comment_url({ id = 1, html_url = vim.NIL }, nil, false) }
		)
		assert.are.same(
			{ nil, "This comment has no GitHub URL" },
			{ data.find_comment_url({ id = 1, html_url = "" }, nil, false) }
		)
	end)
end)

describe("data.find_adjacent_comment_location", function()
	local files = {
		{ path = "a.lua", status = "modified" },
		{ path = "b.lua", status = "modified" },
		{ path = "c.lua", status = "modified" },
	}
	local comment_map = {
		["a.lua"] = { [5] = { { id = 1 } }, [20] = { { id = 2 } } },
		["c.lua"] = { [3] = { { id = 3 } }, [9] = { { id = 4 } } },
	}

	local function find(path, line, direction, map, list)
		local target = data.find_adjacent_comment_location(list or files, map or comment_map, path, line, direction)
		return target and { target.path, target.line } or nil
	end

	it("returns the next comment in the current file", function()
		assert.are.same({ "a.lua", 20 }, find("a.lua", 5, "next"))
	end)

	it("moves past the current file's last comment to the next file with comments", function()
		-- b.lua has no comments, so it is skipped
		assert.are.same({ "c.lua", 3 }, find("a.lua", 20, "next"))
	end)

	it("returns the previous comment in the current file", function()
		assert.are.same({ "c.lua", 3 }, find("c.lua", 9, "prev"))
	end)

	it("moves before the current file's first comment to the previous file's last comment", function()
		assert.are.same({ "a.lua", 20 }, find("c.lua", 3, "prev"))
	end)

	it("wraps from the last file to the first one", function()
		assert.are.same({ "a.lua", 5 }, find("c.lua", 9, "next"))
	end)

	it("wraps from the first file to the last one", function()
		assert.are.same({ "c.lua", 9 }, find("a.lua", 5, "prev"))
	end)

	it("leaves a file without comments for the next file with comments", function()
		assert.are.same({ "c.lua", 3 }, find("b.lua", 1, "next"))
		assert.are.same({ "a.lua", 20 }, find("b.lua", 1, "prev"))
	end)

	it("wraps within the current file when no other file has comments", function()
		local map = { ["a.lua"] = comment_map["a.lua"] }
		assert.are.same({ "a.lua", 5 }, find("a.lua", 20, "next", map))
		assert.are.same({ "a.lua", 20 }, find("a.lua", 5, "prev", map))
	end)

	it("starts from the first or last file when the current path is not a changed file", function()
		assert.are.same({ "a.lua", 5 }, find("other.lua", 50, "next"))
		assert.are.same({ "c.lua", 9 }, find(nil, 1, "prev"))
	end)

	it("skips files deleted by the PR", function()
		local list = {
			{ path = "a.lua", status = "modified" },
			{ path = "b.lua", status = "removed" },
			{ path = "c.lua", status = "modified" },
		}
		local map = { ["a.lua"] = comment_map["a.lua"], ["b.lua"] = { [1] = { { id = 9 } } } }
		assert.are.same({ "a.lua", 5 }, find("a.lua", 20, "next", map, list))
	end)

	it("ignores comments on paths outside the file list", function()
		local map = { ["outside.lua"] = { [1] = { { id = 9 } } } }
		assert.is_nil(find("a.lua", 1, "next", map))
	end)

	it("returns nil for an empty file list", function()
		assert.is_nil(find("a.lua", 1, "next", comment_map, {}))
	end)

	it("treats the current file's comments past its line count as being on its last line", function()
		local map = { ["a.lua"] = { [5] = { { id = 1 } }, [30] = { { id = 2 } } }, ["c.lua"] = comment_map["c.lua"] }
		local function find_clamped(line, direction)
			local target = data.find_adjacent_comment_location(files, map, "a.lua", line, direction, 10)
			return { target.path, target.line }
		end
		-- Returned as the comment's own line; the caller clamps the cursor.
		assert.are.same({ "a.lua", 30 }, find_clamped(5, "next"))
		-- On the last line the comment past the end is passed, not hit again.
		assert.are.same({ "c.lua", 3 }, find_clamped(10, "next"))
		assert.are.same({ "a.lua", 5 }, find_clamped(10, "prev"))
	end)

	it("returns the changed-file entry of the target", function()
		local target = data.find_adjacent_comment_location(files, comment_map, "a.lua", 20, "next")
		assert.are.equal(files[3], target.file)
	end)
end)

describe("next_comment_across_files / prev_comment_across_files", function()
	local diff = require("fude.diff")
	local files_mod = require("fude.files")
	local helpers = require("tests.helpers")

	local opened
	local bufs

	before_each(function()
		config.setup({ auto_view_comment = false })
		config.state.active = true
		config.state.changed_files = {
			{ path = "a.lua", status = "modified" },
			{ path = "b.lua", status = "modified" },
		}
		config.state.comment_map = {
			["a.lua"] = { [2] = { { id = 1 } } },
			["b.lua"] = { [3] = { { id = 2 } } },
		}
		bufs = {
			["a.lua"] = helpers.create_buf({ "1", "2", "3", "4" }, "/repo/a.lua"),
			["b.lua"] = helpers.create_buf({ "1", "2", "3", "4" }, "/repo/b.lua"),
		}
		-- create_buf makes scratch (nofile) buffers; source files are normal ones.
		for _, buf in pairs(bufs) do
			vim.bo[buf].buftype = ""
		end
		helpers.mock(diff, "get_repo_root", function()
			return "/repo"
		end)
		helpers.mock(diff, "make_relative", function(path, root)
			return path:sub(#root + 2)
		end)
		opened = nil
		helpers.mock(files_mod, "open_file", function(filename)
			opened = filename
			vim.api.nvim_set_current_buf(bufs[filename:sub(#"/repo/" + 1)])
		end)
		helpers.mock(require("fude.ui.sidepanel"), "reveal_file", function() end)
		helpers.mock(require("fude.ui"), "flash_line", function() end)
	end)

	after_each(function()
		helpers.cleanup()
	end)

	it("opens the next file with comments at its first comment", function()
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		vim.api.nvim_win_set_cursor(0, { 2, 0 })

		comments.next_comment_across_files()

		assert.are.equal("/repo/b.lua", opened)
		assert.are.equal(bufs["b.lua"], vim.api.nvim_get_current_buf())
		assert.are.same({ 3, 0 }, vim.api.nvim_win_get_cursor(0))
	end)

	it("moves within the current file without opening it again", function()
		vim.api.nvim_set_current_buf(bufs["b.lua"])
		vim.api.nvim_win_set_cursor(0, { 4, 0 })

		comments.prev_comment_across_files()

		assert.is_nil(opened)
		assert.are.same({ 3, 0 }, vim.api.nvim_win_get_cursor(0))
	end)

	it("notifies and stays put when no changed file has comments", function()
		config.state.comment_map = {}
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		local notification
		helpers.mock(vim, "notify", function(msg)
			notification = msg
		end)

		comments.next_comment_across_files()

		assert.is_nil(opened)
		assert.are.equal("fude.nvim: No comments in the changed files", notification)
	end)

	it("warns and does nothing outside a review", function()
		config.state.active = false
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		local notification
		helpers.mock(vim, "notify", function(msg)
			notification = msg
		end)

		comments.next_comment_across_files()

		assert.is_nil(opened)
		assert.are.equal("fude.nvim: Not active", notification)
	end)

	it("reports missing changed files rather than missing comments", function()
		config.state.changed_files = {}
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		local notification
		helpers.mock(vim, "notify", function(msg)
			notification = msg
		end)

		comments.next_comment_across_files()

		assert.is_nil(opened)
		assert.are.equal("fude.nvim: No changed files loaded", notification)
	end)

	it("opens the file in the source window, not in an editable float holding input", function()
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		-- On a.lua's only comment, so the target is b.lua and a file is opened.
		vim.api.nvim_win_set_cursor(0, { 2, 0 })
		local source_win = vim.api.nvim_get_current_win()
		local input_buf = helpers.create_buf({ "unsent text" })
		local float =
			vim.api.nvim_open_win(input_buf, true, { relative = "editor", row = 1, col = 1, width = 20, height = 2 })
		helpers.mock(require("fude.ui.sidepanel"), "find_target_window", function()
			return source_win
		end)
		local opened_in
		helpers.mock(files_mod, "open_file", function(filename)
			opened = filename
			opened_in = vim.api.nvim_get_current_win()
			vim.api.nvim_set_current_buf(bufs[filename:sub(#"/repo/" + 1)])
		end)

		comments.next_comment_across_files()

		assert.are.equal(source_win, opened_in)
		assert.is_true(vim.api.nvim_win_is_valid(float))
		assert.are.same({ "unsent text" }, vim.api.nvim_buf_get_lines(input_buf, 0, -1, false))
		pcall(vim.api.nvim_win_close, float, true)
	end)

	it("leaves the diff preview for the source window before opening the file", function()
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		-- On a.lua's only comment, so the target is b.lua and a file is opened.
		vim.api.nvim_win_set_cursor(0, { 2, 0 })
		local source_win = vim.api.nvim_get_current_win()
		vim.cmd("vsplit")
		local preview_win = vim.api.nvim_get_current_win()
		vim.api.nvim_win_set_buf(preview_win, helpers.create_buf({ "base" }, "[base] a.lua"))
		config.state.preview_win = preview_win
		helpers.mock(require("fude.ui.sidepanel"), "find_target_window", function()
			return source_win
		end)
		local opened_in
		helpers.mock(files_mod, "open_file", function(filename)
			opened = filename
			opened_in = vim.api.nvim_get_current_win()
		end)

		comments.next_comment_across_files()

		assert.are.equal(source_win, opened_in)
		pcall(vim.api.nvim_win_close, preview_win, true)
	end)

	it("moves on to the next file from the last line when a comment sits past the end", function()
		-- a.lua has 4 lines; its comment at line 9 is reached on line 4.
		config.state.comment_map["a.lua"] = { [9] = { { id = 1 } } }
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		vim.api.nvim_win_set_cursor(0, { 1, 0 })

		comments.next_comment_across_files()
		assert.is_nil(opened)
		assert.are.same({ 4, 0 }, vim.api.nvim_win_get_cursor(0))

		comments.next_comment_across_files()
		assert.are.equal("/repo/b.lua", opened)
	end)

	it("shows the comments of a line past the end while the cursor stops on the last line", function()
		config.setup({ auto_view_comment = true, comment_style = "virtualText" })
		config.state.active = true
		config.state.changed_files = { { path = "a.lua", status = "modified" } }
		config.state.comment_map = { ["a.lua"] = { [9] = { { id = 1, path = "a.lua", line = 9 } } } }
		helpers.mock(diff, "to_repo_relative", function()
			return "a.lua"
		end)
		local shown
		helpers.mock(require("fude.ui"), "show_comments_float", function(list)
			shown = list
		end)
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		vim.api.nvim_win_set_cursor(0, { 1, 0 })

		comments.next_comment_across_files()

		assert.are.same({ 4, 0 }, vim.api.nvim_win_get_cursor(0))
		assert.are.equal(1, shown and shown[1].id)
	end)

	it("opens files under the root the GitHub review started in after a :cd elsewhere", function()
		config.state.review_mode = "github"
		config.state.repo_root = "/repo"
		helpers.mock(diff, "get_repo_root", function()
			return "/other"
		end)
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		vim.api.nvim_win_set_cursor(0, { 2, 0 })

		comments.next_comment_across_files()

		assert.are.equal("/repo/b.lua", opened)
	end)

	it("warns instead of opening the file in a window holding another special buffer", function()
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		vim.api.nvim_win_set_cursor(0, { 2, 0 })
		vim.cmd("vsplit")
		local panel_win = vim.api.nvim_get_current_win()
		vim.api.nvim_win_set_buf(panel_win, helpers.create_buf({ "panel" }))
		vim.cmd("vsplit")
		local view_win = vim.api.nvim_get_current_win()
		vim.api.nvim_win_set_buf(view_win, helpers.create_buf({ "all diffs" }))
		vim.api.nvim_set_current_win(panel_win)
		helpers.mock(require("fude.ui.sidepanel"), "find_target_window", function()
			return view_win
		end)
		local notification
		helpers.mock(vim, "notify", function(msg)
			notification = msg
		end)

		comments.next_comment_across_files()

		assert.is_nil(opened)
		assert.are.equal("fude.nvim: No source window available", notification)
		pcall(vim.api.nvim_win_close, view_win, true)
		pcall(vim.api.nvim_win_close, panel_win, true)
	end)

	it("closes the comment viewer it was started from before opening the next file", function()
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		vim.api.nvim_win_set_cursor(0, { 2, 0 })
		local source_win = vim.api.nvim_get_current_win()
		require("fude.ui").show_comments_float({ { id = 1, user = { login = "a" }, created_at = "", body = "x" } })
		local viewer = vim.api.nvim_get_current_win()
		assert.are_not.equal(source_win, viewer)

		comments.next_comment_across_files()

		assert.is_false(vim.api.nvim_win_is_valid(viewer))
		assert.are.equal("/repo/b.lua", opened)
		assert.are.equal(source_win, vim.api.nvim_get_current_win())
	end)

	it("reports an :edit failure instead of raising it", function()
		vim.api.nvim_set_current_buf(bufs["a.lua"])
		vim.api.nvim_win_set_cursor(0, { 2, 0 })
		helpers.mock(files_mod, "open_file", function()
			error("E37: No write since last change")
		end)
		local notification
		helpers.mock(vim, "notify", function(msg)
			notification = msg
		end)

		comments.next_comment_across_files()

		assert.truthy(notification:find("Could not open b.lua", 1, true))
		assert.are.equal(bufs["a.lua"], vim.api.nvim_get_current_buf())
	end)
end)
