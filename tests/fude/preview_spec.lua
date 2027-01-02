local preview = require("fude.preview")

describe("should_open_preview", function()
	it("returns true when all conditions met", function()
		assert.is_true(preview.should_open_preview(true, false, 1, 2, "", "/path/to/file.lua"))
	end)

	it("returns false when not active", function()
		assert.is_false(preview.should_open_preview(false, false, 1, 2, "", "/path/to/file.lua"))
	end)

	it("returns false when opening (re-entrancy guard)", function()
		assert.is_false(preview.should_open_preview(true, true, 1, 2, "", "/path/to/file.lua"))
	end)

	it("returns false when current window is preview window", function()
		assert.is_false(preview.should_open_preview(true, false, 5, 5, "", "/path/to/file.lua"))
	end)

	it("returns false for special buffer types", function()
		assert.is_false(preview.should_open_preview(true, false, 1, 2, "nofile", "/path/to/file.lua"))
	end)

	it("returns false for empty filepath", function()
		assert.is_false(preview.should_open_preview(true, false, 1, 2, "", ""))
	end)

	it("returns true when preview_win is nil", function()
		assert.is_true(preview.should_open_preview(true, false, 1, nil, "", "/path/to/file.lua"))
	end)

	it("returns false when both not active and opening", function()
		assert.is_false(preview.should_open_preview(false, true, 1, 2, "", "/path/to/file.lua"))
	end)
end)

describe("is_preview_current", function()
	it("returns true when preview is valid for the same window and buffer", function()
		assert.is_true(preview.is_preview_current(10, true, 1, 20, 1, 20))
	end)

	it("returns false when preview_win is nil", function()
		assert.is_false(preview.is_preview_current(nil, false, 1, 20, 1, 20))
	end)

	it("returns false when preview window is no longer valid", function()
		assert.is_false(preview.is_preview_current(10, false, 1, 20, 1, 20))
	end)

	it("returns false when entering a different window", function()
		assert.is_false(preview.is_preview_current(10, true, 1, 20, 2, 20))
	end)

	it("returns false when the source window shows a different buffer", function()
		assert.is_false(preview.is_preview_current(10, true, 1, 20, 1, 21))
	end)

	it("returns false when preview_source_buf is unknown", function()
		assert.is_false(preview.is_preview_current(10, true, 1, nil, 1, 20))
	end)
end)

describe("find_base_path", function()
	it("returns the old path for a renamed file", function()
		local files = { { path = "lua/new.lua", previous_path = "lua/old.lua", status = "renamed" } }
		assert.equals("lua/old.lua", preview.find_base_path("lua/new.lua", files))
	end)

	it("returns the path itself for a file without previous_path", function()
		local files = { { path = "lua/a.lua", status = "modified" } }
		assert.equals("lua/a.lua", preview.find_base_path("lua/a.lua", files))
	end)

	it("returns the path itself for a file outside changed_files", function()
		local files = { { path = "lua/new.lua", previous_path = "lua/old.lua", status = "renamed" } }
		assert.equals("lua/other.lua", preview.find_base_path("lua/other.lua", files))
	end)

	it("handles nil changed_files", function()
		assert.equals("lua/a.lua", preview.find_base_path("lua/a.lua", nil))
	end)
end)

describe("find_base_ref", function()
	local merge_base = "0123456789abcdef0123456789abcdef01234567"

	it("uses the merge-base in the full PR scope", function()
		local ref, label = preview.find_base_ref({ base_ref = "main", merge_base_sha = merge_base, scope = "full_pr" })
		assert.equals(merge_base, ref)
		assert.equals("main (merge-base 0123456)", label)
	end)

	it("falls back to the base branch when no merge-base is known", function()
		local ref, label = preview.find_base_ref({ base_ref = "main", scope = "full_pr" })
		assert.equals("main", ref)
		assert.equals("main", label)
	end)

	it("uses the commit's parent in the commit scope even with a merge-base", function()
		local ref, label = preview.find_base_ref({
			base_ref = "main",
			merge_base_sha = merge_base,
			scope = "commit",
			scope_commit_sha = "abc123",
		})
		assert.equals("abc123^", ref)
		assert.equals("abc123^", label)
	end)

	it("uses the local session's content ref over every GitHub field", function()
		local ref, label = preview.find_base_ref(
			{ base_ref = "main", merge_base_sha = merge_base, scope = "commit", scope_commit_sha = "abc123" },
			{ content_ref = "def456" }
		)
		assert.equals("def456", ref)
		assert.equals("def456", label)
	end)
end)

describe("find_diff_provider_error", function()
	it("accepts a table with open and close functions", function()
		assert.is_nil(preview.find_diff_provider_error({ open = function() end, close = function() end }))
	end)

	it("rejects a value that is not a table", function()
		assert.are.equal("diff_provider must be a table", preview.find_diff_provider_error("diffbandit"))
	end)

	it("rejects a table without close", function()
		assert.are.equal(
			"diff_provider needs open and close functions",
			preview.find_diff_provider_error({ open = function() end })
		)
	end)
end)

describe("find_provider_view_error", function()
	local function valid_except(invalid)
		return function(win)
			return win ~= invalid
		end
	end

	it("accepts two different valid windows", function()
		assert.is_nil(preview.find_provider_view_error({ preview_win = 1, source_win = 2 }, valid_except(nil)))
	end)

	it("rejects a value that is not a table", function()
		assert.are.equal("open() did not return a table", preview.find_provider_view_error(nil, valid_except(nil)))
	end)

	it("rejects a missing preview_win", function()
		assert.are.equal(
			"open() returned no valid preview_win",
			preview.find_provider_view_error({ source_win = 2 }, valid_except(nil))
		)
	end)

	it("rejects an invalid source_win", function()
		assert.are.equal(
			"open() returned no valid source_win",
			preview.find_provider_view_error({ preview_win = 1, source_win = 2 }, valid_except(2))
		)
	end)

	it("rejects the same window for both sides", function()
		assert.are.equal(
			"open() returned the same window as preview_win and source_win",
			preview.find_provider_view_error({ preview_win = 3, source_win = 3 }, valid_except(nil))
		)
	end)
end)
