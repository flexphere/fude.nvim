local syntax = require("fude.ui.syntax")

describe("calculate_capture_priority", function()
	it("gives a capture without a query priority the base priority", function()
		assert.are.equal(4106, syntax.calculate_capture_priority(4106, nil))
	end)

	it("moves the base by the query priority's distance from Neovim's default", function()
		assert.are.equal(4101, syntax.calculate_capture_priority(4106, 95))
		assert.are.equal(4116, syntax.calculate_capture_priority(4106, "110"))
		assert.are.equal(100, syntax.calculate_capture_priority(100, "x"))
	end)
end)

describe("resolve_lang", function()
	it("finds the language of a path with a parser", function()
		assert.are.equal("lua", syntax.resolve_lang("lua/foo.lua"))
	end)

	it("returns nil for an unknown path, an empty path or a non-string", function()
		assert.is_nil(syntax.resolve_lang("foo.unknownext"))
		assert.is_nil(syntax.resolve_lang(""))
		assert.is_nil(syntax.resolve_lang(vim.NIL))
	end)
end)

describe("highlight_rows", function()
	local buf, ns
	before_each(function()
		buf = vim.api.nvim_create_buf(false, true)
		ns = vim.api.nvim_create_namespace("fude_syntax_spec")
	end)
	after_each(function()
		vim.api.nvim_buf_delete(buf, { force = true })
	end)

	local function marks()
		local out = {}
		for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
			table.insert(out, { row = m[2], col = m[3], hl = m[4].hl_group, priority = m[4].priority })
		end
		return out
	end

	it("places the captures at each row's column", function()
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "xx local a = 1", "yyy return a" })
		syntax.highlight_rows(buf, ns, {
			{ row = 0, col = 3, text = "local a = 1" },
			{ row = 1, col = 4, text = "return a" },
		}, "lua", 200)
		-- `local` and `return` start each row's text
		local starts = {}
		for _, m in ipairs(marks()) do
			if m.hl:find("^@keyword") then
				starts[m.row .. ":" .. m.col] = true
			end
			assert.is_true((m.row == 0 and m.col >= 3) or (m.row == 1 and m.col >= 4))
		end
		assert.is_true(starts["0:3"])
		assert.is_true(starts["1:4"])
	end)

	it("keeps a query's lowered priority below the default captures (C @variable under @function)", function()
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "int f(int x) { return x; }" })
		syntax.highlight_rows(buf, ns, { { row = 0, col = 0, text = "int f(int x) { return x; }" } }, "c", 4106)
		local fn_priority, var_priority
		for _, m in ipairs(marks()) do
			if m.row == 0 and m.col == 4 then
				if m.hl == "@function.c" then
					fn_priority = m.priority
				elseif m.hl == "@variable.c" then
					var_priority = m.priority
				end
			end
		end
		assert.are.equal(4106, fn_priority)
		assert.are.equal(4101, var_priority)
	end)

	it("does nothing for no rows", function()
		syntax.highlight_rows(buf, ns, {}, "lua", 200)
		assert.are.same({}, marks())
	end)
end)
