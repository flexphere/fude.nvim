--- Treesitter syntax highlighting of code shown outside its own buffer (the
--- `:FudeReviewAllDiffs` view, the code above a comment browser thread): the
--- given lines are parsed as one string and their captures are placed as
--- extmarks on the buffer rows they are shown on.
local M = {}

--- Priority Neovim gives a treesitter capture without `#set! priority`
--- (`vim.hl.priorities.treesitter`). A query's `priority` is an absolute value
--- on that scale, not an offset.
M.DEFAULT_CAPTURE_PRIORITY = 100

--- Extmark priority of a capture: `base` for a capture at Neovim's default
--- priority, moved by how far the query's `priority` is from that default, so
--- the captures keep their order relative to each other. Pure.
--- @param base number priority of a capture without `#set! priority`
--- @param query_priority any the capture's `priority` metadata (string/number/nil)
--- @return number
function M.calculate_capture_priority(base, query_priority)
	local priority = tonumber(query_priority) or M.DEFAULT_CAPTURE_PRIORITY
	return base + priority - M.DEFAULT_CAPTURE_PRIORITY
end

--- Treesitter language of a path, or nil when none is known or its parser is
--- not available.
--- @param path string|nil
--- @return string|nil
function M.resolve_lang(path)
	if type(path) ~= "string" or path == "" then
		return nil
	end
	local ft = vim.filetype.match({ filename = path })
	if not ft then
		return nil
	end
	local lang = vim.treesitter.language.get_lang(ft) or ft
	-- language.add reports a missing parser by error (0.10) or by its result
	-- (0.11+); inspect answers only for a loaded parser either way.
	pcall(vim.treesitter.language.add, lang)
	if not pcall(vim.treesitter.language.inspect, lang) then
		return nil
	end
	return lang
end

--- Highlight `rows` with the `highlights` query of `lang`. The rows are parsed
--- together, so only what they show is known: a fragment starting inside a
--- string may be coloured wrongly. Nothing happens when parsing fails.
--- @param buf number
--- @param ns number namespace of the extmarks
--- @param rows table[] { row (0-indexed buffer row), col (byte where the text starts), text }
--- @param lang string
--- @param base_priority number see calculate_capture_priority
function M.highlight_rows(buf, ns, rows, lang, base_priority)
	if #rows == 0 then
		return
	end
	local texts = {}
	for _, r in ipairs(rows) do
		table.insert(texts, r.text)
	end
	local source = table.concat(texts, "\n")
	if source == "" then
		return
	end
	local ok_parser, parser = pcall(vim.treesitter.get_string_parser, source, lang)
	if not ok_parser or not parser then
		return
	end
	local ok_query, query = pcall(vim.treesitter.query.get, lang, "highlights")
	if not ok_query or not query then
		return
	end
	local ok_tree, trees = pcall(parser.parse, parser)
	if not ok_tree or not trees or not trees[1] then
		return
	end
	for id, node, metadata in query:iter_captures(trees[1]:root(), source, 0, -1) do
		local name = query.captures[id]
		if name and name:sub(1, 1) ~= "_" and name ~= "spell" and name ~= "nospell" then
			local hl = "@" .. name .. "." .. lang
			metadata = metadata or {}
			local query_priority = metadata.priority or (metadata[id] and metadata[id].priority)
			local priority = M.calculate_capture_priority(base_priority, query_priority)
			local sr, sc, er, ec = node:range()
			for r = sr, er do
				local row = rows[r + 1]
				if row then
					local s = r == sr and sc or 0
					local e = r == er and math.min(ec, #row.text) or #row.text
					if e > s then
						pcall(vim.api.nvim_buf_set_extmark, buf, ns, row.row, row.col + s, {
							end_col = row.col + e,
							hl_group = hl,
							priority = priority,
						})
					end
				end
			end
		end
	end
end

return M
