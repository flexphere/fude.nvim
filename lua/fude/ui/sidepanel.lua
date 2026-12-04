local M = {}
local config = require("fude.config")

local util = require("fude.util")

-- Lazy requires
local function get_scope()
	return require("fude.scope")
end
local function get_files()
	return require("fude.files")
end
local function get_gh()
	return require("fude.gh")
end
local function get_diff()
	return require("fude.diff")
end

-- Dedicated namespace for sidepanel highlights (avoids collision with refresh_extmarks)
local sidepanel_ns = vim.api.nvim_create_namespace("fude_sidepanel")
local status_labels = { added = "A", modified = "M", removed = "D", renamed = "R", copied = "C" }
-- Diff* groups often only set a background; status letters need foreground colors.
local status_highlights = {
	added = "DiagnosticOk",
	modified = "DiagnosticWarn",
	removed = "DiagnosticError",
	renamed = "DiagnosticInfo",
	copied = "DiagnosticInfo",
}

--- Format the scope section lines for the sidepanel.
--- @param scope_entries table[] entries from scope.build_scope_entries
--- @param width number available width in columns
--- @return string[] lines
--- @return table[] highlights { { line_0idx, col_start, col_end, hl_group } }
--- @return number entry_count number of scope entries
function M.format_scope_section(scope_entries, width)
	local lines = { " Review Scope", string.rep("─", width) }
	local highlights = {
		{ 0, 0, -1, "Title" },
	}

	for _, entry in ipairs(scope_entries) do
		local current_icon = entry.is_current and "▶" or " "
		local reviewed_icon = entry.reviewed_icon or " "
		local text = current_icon .. " " .. reviewed_icon .. " " .. entry.display_text
		local line_idx = #lines
		table.insert(lines, text)

		-- Current scope highlight
		if entry.is_current then
			table.insert(highlights, { line_idx, 0, #current_icon, "DiagnosticInfo" })
		end
		-- Reviewed icon highlight
		local reviewed_start = #current_icon + 1
		local reviewed_end = reviewed_start + #reviewed_icon
		if entry.reviewed_hl then
			table.insert(highlights, { line_idx, reviewed_start, reviewed_end, entry.reviewed_hl })
		end
	end

	return lines, highlights, #scope_entries
end

--- Find a commit's full message in the raw `pulls/{pr}/commits` listing.
--- @param pr_commits table[]|nil raw commit objects (`state.pr_commits`)
--- @param sha string|nil commit SHA
--- @return string|nil message
function M.find_pr_commit_message(pr_commits, sha)
	if type(pr_commits) ~= "table" or not sha then
		return nil
	end
	for _, c in ipairs(pr_commits) do
		if type(c) == "table" and c.sha == sha and type(c.commit) == "table" then
			local message = c.commit.message
			return type(message) == "string" and message or nil
		end
	end
	return nil
end

-- Split text into rows of at most `width` display cells, breaking after the
-- last space of a row when there is one so words stay whole.
local function wrap_display(text, width)
	if width < 1 or vim.fn.strdisplaywidth(text) <= width then
		return { text }
	end
	local rows, row, row_width = {}, "", 0
	for _, char in ipairs(vim.fn.split(text, "\\zs")) do
		local char_width = vim.fn.strdisplaywidth(char)
		if row_width + char_width > width and row ~= "" then
			local cut = row:match(".*() ")
			if char == " " then
				-- The row ends exactly at a word boundary: keep it whole
				table.insert(rows, row)
				row = ""
			elseif cut and row:sub(1, cut - 1):find("%S") then
				table.insert(rows, row:sub(1, cut - 1))
				row = row:sub(cut + 1)
			else
				table.insert(rows, row)
				row = ""
			end
			row_width = vim.fn.strdisplaywidth(row)
		end
		-- The space a row broke at must not indent the next row
		if not (row == "" and char == " " and #rows > 0) then
			row = row .. char
			row_width = row_width + char_width
		end
	end
	table.insert(rows, row)
	return rows
end

--- Format the Commit Message section shown while one commit is the scope.
--- Rows past `max_lines` (counted after wrapping) are folded into a hint
--- line unless `expanded`.
--- @param message string full commit message
--- @param width number available width in display cells
--- @param max_lines number|nil rows shown while collapsed (min 1, default 8)
--- @param expanded boolean|nil show every row
--- @param toggle_lhs string|nil effective toggle key, named in the hint line
--- @return string[] lines
--- @return table[] highlights { { line_0idx, col_start, col_end, hl_group } }
--- @return boolean foldable whether the message exceeds max_lines
function M.format_commit_message_section(message, width, max_lines, expanded, toggle_lhs)
	max_lines = math.max(1, math.floor(tonumber(max_lines) or 8))
	local lines = { " Commit Message", string.rep("─", math.max(0, width)) }
	local highlights = { { 0, 0, -1, "Title" } }

	local text = message:gsub("\r\n", "\n"):gsub("\t", "    ")
	local rows = {}
	for _, raw in ipairs(vim.split(text, "\n", { plain = true })) do
		for _, row in ipairs(wrap_display(raw, width - 1)) do
			table.insert(rows, " " .. row)
		end
	end

	local hidden = #rows - max_lines
	local shown = (expanded or hidden <= 0) and #rows or max_lines
	for i = 1, shown do
		table.insert(lines, rows[i])
	end
	if hidden > 0 then
		local hint
		if not expanded then
			hint = string.format("… %d more line%s", hidden, hidden == 1 and "" or "s")
			if toggle_lhs then
				hint = hint .. " (" .. toggle_lhs .. ": expand)"
			end
		elseif toggle_lhs then
			hint = "(" .. toggle_lhs .. ": collapse)"
		end
		if hint then
			-- Wrapped rather than truncated, so a narrow panel still shows the key
			for _, row in ipairs(wrap_display(hint, width - 1)) do
				table.insert(highlights, { #lines, 0, -1, "Comment" })
				table.insert(lines, " " .. row)
			end
		end
	end
	return lines, highlights, hidden > 0
end

-- Widths use display cells; highlight columns use byte offsets.
local function truncate_display(text, width)
	if width <= 0 then
		return ""
	end
	if vim.fn.strdisplaywidth(text) <= width then
		return text
	end
	local budget = width - vim.fn.strdisplaywidth("…")
	if budget < 0 then
		return ""
	end
	local lo, hi = 0, vim.fn.strchars(text, true)
	while lo < hi do
		local mid = math.ceil((lo + hi) / 2)
		if vim.fn.strdisplaywidth(vim.fn.strcharpart(text, 0, mid, true)) <= budget then
			lo = mid
		else
			hi = mid - 1
		end
	end
	return vim.fn.strcharpart(text, 0, lo, true) .. "…"
end

local function file_columns(file_entries, opts)
	local columns = {
		current = vim.fn.strdisplaywidth("▶"),
		viewed = math.max(
			1,
			vim.fn.strdisplaywidth(opts.viewed_icon or "✓"),
			vim.fn.strdisplaywidth(opts.unviewed_icon or "○")
		),
		icon = math.max(
			vim.fn.strdisplaywidth(opts.directory_icon or ""),
			vim.fn.strdisplaywidth(opts.directory_closed_icon or "")
		),
		adds = 2,
		dels = 2,
		comments = 0,
	}
	local total_comments = 0
	for _, entry in ipairs(file_entries) do
		total_comments = total_comments + (tonumber(entry.comment_count) or 0)
		columns.viewed = math.max(columns.viewed, vim.fn.strdisplaywidth(entry.viewed_icon or " "))
		columns.icon = math.max(columns.icon, vim.fn.strdisplaywidth(entry.file_icon or ""))
		columns.adds = math.max(columns.adds, #string.format("+%d", entry.additions or 0))
		columns.dels = math.max(columns.dels, #string.format("-%d", entry.deletions or 0))
	end
	-- Sized for the total, which bounds every file's count and every collapsed
	-- directory's sum, so folding never shifts the column.
	local widest = M.format_comment_count(total_comments, opts.comment_icon)
	columns.comments = widest and vim.fn.strdisplaywidth(widest) or 0
	return columns
end

--- Text of a row's comment count: `<icon> <count>`, nil when there is no comment
--- or the count is turned off (`icon` false or nil).
--- @param count number|nil
--- @param icon string|false|nil
--- @return string|nil
function M.format_comment_count(count, icon)
	count = tonumber(count) or 0
	if count <= 0 or type(icon) ~= "string" then
		return nil
	end
	if icon == "" then
		return tostring(count)
	end
	return icon .. " " .. count
end

-- Flat and tree rows share the same fixed columns and right-aligned stats.
local function format_file_row(row, width, columns)
	width = math.max(0, width)
	local prefix_width = columns.current + columns.viewed + 4
	local disclosure_width = row.tree and 2 or 0
	local stats_width = columns.adds + 1 + columns.dels
	-- Do not show partial numbers when even one name cell cannot fit.
	local stats_fit = width >= prefix_width + disclosure_width + stats_width + 2
	local show_stats = row.additions ~= nil and stats_fit
	-- Every row reserves the stats cells while they fit, directories included, so
	-- the comment column lines up; it is dropped first when 4 name cells would not
	-- fit beside it, and never shown once the stats themselves no longer fit.
	local stats_reserved = stats_fit and stats_width + 1 or 0
	local comments_width = columns.comments or 0
	local show_comments = comments_width > 0
		and stats_fit
		and width >= prefix_width + disclosure_width + stats_reserved + comments_width + 1 + 4
	local right_edge = width - (show_comments and stats_reserved or (show_stats and stats_width + 1 or 0))
	local limit = right_edge - (show_comments and comments_width + 1 or 0)
	local text, highlights = "", {}
	local function append(value, hl)
		value = truncate_display(value, limit - vim.fn.strdisplaywidth(text))
		local start_col = #text
		text = text .. value
		if hl and #value > 0 then
			table.insert(highlights, { start_col, #text, hl })
		end
	end
	local function field(value, cells, hl)
		append(value, hl)
		append(string.rep(" ", math.max(0, cells - vim.fn.strdisplaywidth(value))) .. " ")
	end

	field(row.is_current and "▶" or " ", columns.current, row.is_current and "DiagnosticInfo" or nil)
	field(row.viewed or " ", columns.viewed, row.viewed_hl or "Comment")
	field(row.status or " ", 1, row.status_hl)

	local available = math.max(0, limit - vim.fn.strdisplaywidth(text) - disclosure_width)
	-- Reserve name cells before spending the remaining space on icons and indentation.
	local show_icon = columns.icon > 0 and available >= columns.icon + 5
	local icon_width = show_icon and columns.icon + 1 or 0
	local indent = math.min((row.depth or 0) * 2, math.max(0, available - icon_width - 4))
	-- The suffix (a directory's file count) is the first thing dropped: it is shown whole, only
	-- when the name still keeps its 4 cells beside it, never cut like "(1…".
	local suffix_width = row.suffix and vim.fn.strdisplaywidth(row.suffix) + 1 or 0
	local show_suffix = row.suffix ~= nil and available - icon_width - indent >= suffix_width + 4
	append(string.rep(" ", indent))
	if row.tree then
		field(row.disclosure or " ", 1, row.disclosure and "Directory" or nil)
	end
	if show_icon then
		field(row.icon or "", columns.icon, row.icon_hl)
	end
	if show_suffix then
		-- Reserve the suffix cells first so a long name is truncated instead of the suffix.
		append(truncate_display(row.name, limit - vim.fn.strdisplaywidth(text) - suffix_width), row.name_hl)
		append(" ")
		append(row.suffix, row.suffix_hl)
	else
		append(row.name, row.name_hl)
	end

	if show_comments and row.comments then
		limit = right_edge
		local cells = vim.fn.strdisplaywidth(row.comments)
		append(string.rep(" ", math.max(0, right_edge - cells - vim.fn.strdisplaywidth(text))))
		append(row.comments, row.comments_hl)
	end

	if show_stats then
		limit = width
		append(string.rep(" ", width - stats_width - vim.fn.strdisplaywidth(text)))
		local adds = string.format("+%d", row.additions)
		local dels = string.format("-%d", row.deletions or 0)
		append(string.rep(" ", columns.adds - #adds))
		append(adds, "DiffAdd")
		append(" " .. string.rep(" ", columns.dels - #dels))
		append(dels, "DiffDelete")
	end
	return text, highlights
end

local function append_file_row(lines, highlights, row, width, columns)
	local text, row_hls = format_file_row(row, width, columns)
	local line_idx = #lines
	table.insert(lines, text)
	for _, hl in ipairs(row_hls) do
		table.insert(highlights, { line_idx, hl[1], hl[2], hl[3] })
	end
end

--- Format the files section lines for the sidepanel.
--- @param file_entries table[] entries from files.build_file_entries; optional file_icon/file_icon_hl
--- @param width number available width in display cells
--- @param format_path_fn (fun(s: string): string|nil)|nil formats file path for display (nil = identity)
--- @param viewed_count number count of files with VIEWED state
--- @param current_path string|nil repo-relative path of the currently open file
--- @param opts table|nil { viewed_icon?: string, unviewed_icon?: string, unviewed_hl?: string }
--- @return string[] lines
--- @return table[] highlights { { line_0idx, col_start, col_end, hl_group } }
--- @return number entry_count number of file entries
function M.format_files_section(file_entries, width, format_path_fn, viewed_count, current_path, opts)
	format_path_fn = format_path_fn or function(p)
		return p
	end
	viewed_count = viewed_count or 0
	local lines =
		{ string.format(" Files (Reviewed: %d/%d)", viewed_count, #file_entries), string.rep("─", math.max(0, width)) }
	local highlights = { { 0, 0, -1, "Title" } }
	opts = opts or {}
	local columns = file_columns(file_entries, opts)

	for _, entry in ipairs(file_entries) do
		local raw = format_path_fn(entry.path)
		append_file_row(lines, highlights, {
			is_current = current_path ~= nil and entry.path == current_path,
			viewed = entry.viewed_icon or opts.unviewed_icon or "○",
			viewed_hl = entry.viewed_hl or opts.unviewed_hl,
			status = entry.status_icon or "?",
			status_hl = entry.status_hl or "DiffChange",
			icon = entry.file_icon,
			icon_hl = entry.file_icon_hl,
			name = type(raw) == "string" and raw or entry.path,
			additions = entry.additions or 0,
			deletions = entry.deletions or 0,
			comments = M.format_comment_count(entry.comment_count, opts.comment_icon),
			comments_hl = entry.comment_hl or "DiagnosticInfo",
		}, width, columns)
	end

	return lines, highlights, #file_entries
end

--- Format the files section lines as a directory tree.
--- @param tree_entries table[] entries from ui.sidepanel.tree.flatten_tree
--- @param total_file_count number total number of changed files
--- @param width number available width in display cells
--- @param viewed_count number count of files with VIEWED state
--- @param current_path string|nil repo-relative path of the currently open file
--- @param opts table|nil review signs/highlights, directory icons, and all_file_entries (including hidden files)
--- @return string[] lines
--- @return table[] highlights { { line_0idx, col_start, col_end, hl_group } }
--- @return number entry_count number of rendered tree entries
function M.format_files_section_tree(tree_entries, total_file_count, width, viewed_count, current_path, opts)
	opts = opts or {}
	viewed_count = viewed_count or 0
	local lines =
		{ string.format(" Files (Reviewed: %d/%d)", viewed_count, total_file_count), string.rep("─", math.max(0, width)) }
	local highlights = { { 0, 0, -1, "Title" } }
	local file_entries = opts.all_file_entries
	if not file_entries then
		file_entries = {}
		for _, entry in ipairs(tree_entries) do
			if entry.type ~= "directory" then
				table.insert(file_entries, entry.file or {})
			end
		end
	end
	local columns = file_columns(file_entries, opts)

	for _, entry in ipairs(tree_entries) do
		local row = { name = entry.name, depth = entry.depth, tree = true }
		if entry.type == "directory" then
			row.disclosure = entry.collapsed and "▸" or "▾"
			if entry.collapsed and (entry.total_files or 0) > 0 then
				local viewed_all = entry.viewed_files == entry.total_files
				if viewed_all then
					row.viewed = opts.viewed_icon or "✓"
					row.viewed_hl = opts.viewed_hl or "DiagnosticOk"
				else
					row.viewed = opts.unviewed_icon or "○"
					row.viewed_hl = opts.unviewed_hl or "Comment"
				end
			end
			row.icon = entry.collapsed and (opts.directory_closed_icon or opts.directory_icon) or opts.directory_icon
			row.icon_hl = "Directory"
			row.name_hl = "Directory"
			if (entry.total_files or 0) > 0 then
				row.suffix = string.format("(%d)", entry.total_files)
				row.suffix_hl = "Comment"
			end
			-- Like the review mark, only a collapsed directory sums its files, since
			-- an expanded one shows them on its own rows.
			if entry.collapsed then
				row.comments = M.format_comment_count(entry.comment_count, opts.comment_icon)
				row.comments_hl = (entry.pending_comment_count or 0) > 0 and "DiagnosticHint" or "DiagnosticInfo"
			end
		else
			local f = entry.file or {}
			row.is_current = current_path ~= nil and entry.path == current_path
			row.viewed = f.viewed_icon or opts.unviewed_icon or "○"
			row.viewed_hl = f.viewed_hl or opts.unviewed_hl
			row.status = f.status_icon or "?"
			row.status_hl = f.status_hl or "DiffChange"
			row.icon = f.file_icon
			row.icon_hl = f.file_icon_hl
			row.additions = f.additions or 0
			row.deletions = f.deletions or 0
			row.comments = M.format_comment_count(f.comment_count, opts.comment_icon)
			row.comments_hl = f.comment_hl or "DiagnosticInfo"
		end
		append_file_row(lines, highlights, row, width, columns)
	end

	return lines, highlights, #tree_entries
end

--- Build the full sidepanel buffer content from scope and files sections.
--- @param scope_lines string[]
--- @param scope_hls table[]
--- @param scope_count number
--- @param file_lines string[]
--- @param file_hls table[]
--- @param file_count number
--- @param message_section table|nil { lines, highlights } placed between scope and files
--- @return string[] lines combined lines
--- @return table[] highlights combined highlights (line indices adjusted)
--- @return table section_map { scope_start, scope_end, files_start, files_end, message_start?, message_end?,
---   scope_entry_offset, files_entry_offset }
function M.build_sidepanel_content(
	scope_lines,
	scope_hls,
	scope_count,
	file_lines,
	file_hls,
	file_count,
	message_section
)
	local lines = {}
	local highlights = {}

	-- Scope section
	local scope_offset = 0
	for _, l in ipairs(scope_lines) do
		table.insert(lines, l)
	end
	for _, hl in ipairs(scope_hls) do
		table.insert(highlights, { hl[1] + scope_offset, hl[2], hl[3], hl[4] })
	end

	-- Blank line separator
	table.insert(lines, "")

	-- Commit message section (j/k stop on its rows; <CR>/<Tab> do nothing there)
	local message_start, message_end
	if message_section then
		local message_offset = #lines
		-- header (1 line) + separator (1 line) before the message rows
		message_start = message_offset + 2
		message_end = message_offset + #message_section.lines - 1
		for _, l in ipairs(message_section.lines) do
			table.insert(lines, l)
		end
		for _, hl in ipairs(message_section.highlights) do
			table.insert(highlights, { hl[1] + message_offset, hl[2], hl[3], hl[4] })
		end
		table.insert(lines, "")
	end

	-- Files section
	local files_offset = #lines
	for _, l in ipairs(file_lines) do
		table.insert(lines, l)
	end
	for _, hl in ipairs(file_hls) do
		table.insert(highlights, { hl[1] + files_offset, hl[2], hl[3], hl[4] })
	end

	-- Section map: header (1 line) + separator (1 line) = 2 lines before entries
	local scope_entry_offset = 2 -- 0-indexed: entries start at line 2
	local files_entry_offset = files_offset + 2 -- entries start 2 lines after files_offset

	local section_map = {
		scope_start = scope_entry_offset, -- 0-indexed first scope entry line
		scope_end = scope_entry_offset + scope_count - 1, -- 0-indexed last scope entry line
		files_start = files_entry_offset, -- 0-indexed first file entry line
		files_end = files_entry_offset + file_count - 1, -- 0-indexed last file entry line
		message_start = message_start, -- 0-indexed first commit message row (nil without the section)
		message_end = message_end, -- 0-indexed last commit message row, hint line included
		scope_entry_offset = scope_entry_offset,
		files_entry_offset = files_entry_offset,
	}

	return lines, highlights, section_map
end

--- Cursor row to restore after a re-render. Rows from the Files section down
--- follow the section when the rows above it (the Commit Message section)
--- change height, so the cursor stays on the same entry; a row inside the
--- message is kept within the message's new last row.
--- @param row number 1-based cursor row before the render
--- @param old_map table|nil section_map before the render
--- @param new_map table|nil section_map after the render
--- @param line_count number line count after the render
--- @return number row 1-based, clamped to the buffer
function M.calculate_restored_cursor_row(row, old_map, new_map, line_count)
	if old_map and new_map then
		-- files_entry_offset - 2 is the 0-indexed Files header line
		local old_files_header = old_map.files_entry_offset - 2
		if row - 1 >= old_files_header then
			row = row + new_map.files_entry_offset - old_map.files_entry_offset
		elseif old_map.message_start and new_map.message_end and row - 1 >= old_map.message_start then
			-- A cursor in a collapsing message stays on its last row instead of falling into Files
			row = math.min(row, new_map.message_end + 1)
		end
	end
	return math.max(1, math.min(row, line_count))
end

--- Resolve which entry the cursor is on.
--- @param cursor_line number 1-based cursor line
--- @param section_map table from build_sidepanel_content
--- @return table|nil { type = "scope"|"file", index = N (1-based) } or nil if on header/separator/blank
function M.resolve_entry_at_cursor(cursor_line, section_map)
	local line_0 = cursor_line - 1 -- Convert to 0-indexed

	if line_0 >= section_map.scope_start and line_0 <= section_map.scope_end then
		return { type = "scope", index = line_0 - section_map.scope_start + 1 }
	end

	if line_0 >= section_map.files_start and line_0 <= section_map.files_end then
		return { type = "file", index = line_0 - section_map.files_start + 1 }
	end

	return nil
end

--- Close only the panel's quick help, without triggering file-following autocmds.
--- @param panel table sidepanel state
function M.close_help(panel)
	local win = panel.help_win
	panel.help_win = nil
	if win and vim.api.nvim_win_is_valid(win) then
		local focused = vim.api.nvim_get_current_win() == win
		vim.cmd("noautocmd call nvim_win_close(" .. win .. ", v:true)")
		if focused and vim.api.nvim_win_is_valid(panel.win) then
			vim.cmd("noautocmd call win_gotoid(" .. panel.win .. ")")
		end
	end
end

--- Format only successfully registered panel mappings, in registration order.
--- @param mappings table[] { action, lhs, desc }
--- @param review_mode string|nil
--- @return string[]
function M.build_help_lines(mappings, review_mode)
	local lines = { "Side panel keymaps", "" }
	local key_width = 1
	for _, mapping in ipairs(mappings) do
		key_width = math.max(key_width, vim.fn.strdisplaywidth(mapping.lhs))
	end
	local function help_row(lhs, desc)
		local padding = key_width - vim.fn.strdisplaywidth(lhs)
		local left = math.floor(padding / 2)
		return string.rep(" ", left) .. lhs .. string.rep(" ", padding - left + 2) .. desc
	end
	for _, mapping in ipairs(mappings) do
		local desc = mapping.desc
		if mapping.action == "toggle_reviewed" and review_mode == "local" then
			desc = "Toggle commit reviewed / switch other scopes / toggle file viewed"
		end
		table.insert(lines, help_row(mapping.lhs, desc))
	end
	table.insert(lines, "")
	table.insert(lines, help_row("q", "Close this help"))
	table.insert(lines, ":help :FudeReviewPanel")
	return lines
end

--- Toggle a read-only floating help view for the active panel.
--- @param panel table sidepanel state
function M.toggle_help(panel)
	if config.state.sidepanel ~= panel or not vim.api.nvim_win_is_valid(panel.win) then
		return
	end
	if panel.help_win and vim.api.nvim_win_is_valid(panel.help_win) then
		M.close_help(panel)
		return
	end
	local lines = M.build_help_lines(panel.help_mappings or {}, config.state.review_mode)
	local max_width = 1
	for _, line in ipairs(lines) do
		max_width = math.max(max_width, vim.fn.strdisplaywidth(line))
	end
	local width = math.max(1, math.min(max_width * 2, vim.o.columns - 4))
	local rows = 0
	for _, line in ipairs(lines) do
		rows = rows + math.max(1, math.ceil(vim.fn.strdisplaywidth(line) / width))
	end
	local available_height = math.max(1, vim.o.lines - vim.o.cmdheight - 4)
	local height = math.min(rows * 2, available_height)
	local buf = vim.api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	local ok, win = pcall(vim.api.nvim_open_win, buf, true, {
		relative = "editor",
		style = "minimal",
		border = config.opts.float.border,
		width = width,
		height = height,
		row = math.max(0, math.floor((vim.o.lines - vim.o.cmdheight - height - 2) / 2)),
		col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
		-- Entering help is not file navigation: preserve the panel's view.
		noautocmd = true,
	})
	if not ok then
		vim.api.nvim_buf_delete(buf, { force = true })
		vim.notify("fude.nvim: Could not open panel help: " .. tostring(win), vim.log.levels.WARN)
		return
	end
	panel.help_win = win
	vim.wo[win].wrap = true
	vim.wo[win].linebreak = true
	vim.api.nvim_buf_add_highlight(buf, sidepanel_ns, "Title", 0, 0, -1)
	vim.keymap.set("n", "q", function()
		M.close_help(panel)
	end, { buffer = buf, nowait = true, desc = "Close panel help" })
end

--- Close the sidepanel and clean up state. When the panel is the current
--- window, focus returns to the window it was opened/focused from
--- (`panel.prev_win`); when the panel is closed from elsewhere (teardown,
--- reload), focus is left untouched.
function M.close()
	local state = config.state
	local panel = state.sidepanel
	if not panel then
		return
	end

	if panel.augroup then
		pcall(vim.api.nvim_del_augroup_by_id, panel.augroup)
	end
	M.close_help(panel)

	local was_focused = panel.win ~= nil and vim.api.nvim_get_current_win() == panel.win

	if panel.win and vim.api.nvim_win_is_valid(panel.win) then
		local ok, err = pcall(vim.cmd, "noautocmd call nvim_win_close(" .. panel.win .. ", v:true)")
		if not ok and type(err) == "string" and err:find("Cannot close last window") then
			pcall(vim.cmd, "enew")
		end
	end

	state.sidepanel = nil

	-- Restore focus without noautocmd so BufEnter fires and the plugin's
	-- extmark/keymap/preview state follows the newly-focused window.
	if was_focused and panel.prev_win and vim.api.nvim_win_is_valid(panel.prev_win) then
		pcall(vim.api.nvim_set_current_win, panel.prev_win)
	end
end

-- Resolve optional icons outside the row formatters. Entries are local to render.
local function add_file_icons(file_entries)
	local ok, devicons = pcall(require, "nvim-web-devicons")
	if not ok then
		return nil
	end
	for _, entry in ipairs(file_entries) do
		local name = entry.path:match("[^/]+$") or entry.path
		local success, icon, hl = pcall(devicons.get_icon, name, name:match("%.([^%.]+)$"), { default = true })
		if success and type(icon) == "string" then
			entry.file_icon = icon
			entry.file_icon_hl = type(hl) == "string" and hl or "Normal"
		end
	end
	return "", ""
end

-- Full message of a commit of the reviewed branch or PR, or nil when unknown.
-- Local messages come from git and are cached per panel, since render runs
-- on every BufEnter; GitHub messages are already in `state.pr_commits`.
local function commit_message_for(panel, sha)
	local state = config.state
	if state.review_mode == "local" then
		local session = state.local_session
		if not session then
			return nil
		end
		panel.commit_messages = panel.commit_messages or {}
		-- Only successes are cached, so a transient git failure is retried on the next render
		if panel.commit_messages[sha] == nil then
			panel.commit_messages[sha] = get_diff().get_commit_message(sha, session.worktree_root)
		end
		return panel.commit_messages[sha]
	end
	return M.find_pr_commit_message(state.pr_commits, sha)
end

-- Full message of the commit under review, or nil outside a commit scope.
local function current_commit_message(panel)
	local state = config.state
	if state.review_mode == "local" then
		local session = state.local_session
		if not require("fude.local.session").in_commit_scope() or not session.scope_commit_sha then
			return nil
		end
		return commit_message_for(panel, session.scope_commit_sha)
	end
	if state.scope == "commit" then
		return commit_message_for(panel, state.scope_commit_sha)
	end
	return nil
end

-- Effective lhs of a registered panel action (nil when disabled or shadowed).
local function effective_lhs(panel, action)
	for _, mapping in ipairs(panel.help_mappings or {}) do
		if mapping.action == action then
			return mapping.lhs
		end
	end
	return nil
end

--- Render the sidepanel content into the buffer.
--- @param panel table sidepanel state
local function render(panel)
	local state = config.state
	local scope_mod = get_scope()
	local files_mod = get_files()
	local diff_mod = get_diff()
	local comments_data = require("fude.comments.data")

	local sp_opts = config.opts.sidepanel or {}
	local width = vim.api.nvim_win_get_width(panel.win)
	panel.rendered_width = width
	local row_opts = {
		viewed_icon = (config.opts.signs and config.opts.signs.viewed) or "✓",
		viewed_hl = (config.opts.signs and config.opts.signs.viewed_hl) or "DiagnosticOk",
		unviewed_icon = (config.opts.signs and config.opts.signs.unviewed) or "○",
		unviewed_hl = (config.opts.signs and config.opts.signs.unviewed_hl) or "Comment",
		comment_icon = sp_opts.comment_icon,
	}

	-- Build scope entries: local review shows the available local diff scopes,
	-- GitHub review shows Full PR + commits.
	local scope_entries
	if state.review_mode == "local" then
		local specs = state.local_session and require("fude.local.session").scope_specs(state.local_session) or {}
		scope_entries = scope_mod.build_local_scope_entries(specs, state.reviewed_commits)
	else
		local commit_entries = {}
		if #state.pr_commits > 0 then
			commit_entries = get_gh().parse_commit_entries(state.pr_commits)
		end
		scope_entries = scope_mod.build_scope_entries(
			commit_entries,
			state.base_ref or "",
			state.head_ref or "",
			state.reviewed_commits,
			state.scope,
			state.scope_commit_sha
		)
	end

	-- Build file entries (skip if repo root unavailable)
	local repo_root = panel.repo_root
	local file_entries = {}
	local viewed_count = 0
	if repo_root then
		local comment_counts = comments_data.build_file_comment_counts(state.comments, state.pending_comments)
		file_entries = files_mod.build_file_entries(
			state.changed_files or {},
			repo_root,
			status_labels,
			state.viewed_files,
			row_opts.viewed_icon,
			comment_counts
		)
		viewed_count = files_mod.count_viewed(state.viewed_files, state.changed_files or {})
	end

	for _, entry in ipairs(file_entries) do
		entry.status_hl = status_highlights[entry.status] or "Comment"
		if (state.viewed_files or {})[entry.path] ~= "VIEWED" then
			entry.viewed_icon = row_opts.unviewed_icon
			entry.viewed_hl = row_opts.unviewed_hl
		end
	end
	if sp_opts.icons ~= false then
		row_opts.directory_icon, row_opts.directory_closed_icon = add_file_icons(file_entries)
	end

	-- Determine current file path for marker
	local current_path = nil
	if repo_root then
		local current_win = vim.api.nvim_get_current_win()
		local target_win = nil
		if current_win ~= panel.win and current_win ~= state.preview_win then
			local buf = vim.api.nvim_win_get_buf(current_win)
			if vim.bo[buf].buftype == "" then
				target_win = current_win
			end
		end
		target_win = target_win or M.find_target_window(panel.win)
		if target_win then
			local target_buf = vim.api.nvim_win_get_buf(target_win)
			local buf_name = vim.api.nvim_buf_get_name(target_buf)
			if buf_name and buf_name ~= "" then
				local abs_path = vim.fn.fnamemodify(buf_name, ":p")
				current_path = diff_mod.make_relative(abs_path, repo_root)
			end
		end
	end

	-- Format sections
	local scope_lines, scope_hls, scope_count = M.format_scope_section(scope_entries, width)
	local file_lines, file_hls, file_count
	local tree_entries
	if (panel.file_tree_mode or sp_opts.file_tree) == "tree" then
		local tree_mod = require("fude.ui.sidepanel.tree")
		local tree = tree_mod.build_tree(file_entries)
		tree_mod.collapse_singleton_chains(tree)
		tree_entries = tree_mod.flatten_tree(tree, state.viewed_files, panel.collapsed_dirs)
		-- Hidden descendants still determine column widths, so folding does not shift other rows.
		row_opts.all_file_entries = file_entries
		file_lines, file_hls, file_count =
			M.format_files_section_tree(tree_entries, #file_entries, width, viewed_count, current_path, row_opts)
	else
		file_lines, file_hls, file_count =
			M.format_files_section(file_entries, width, config.format_path, viewed_count, current_path, row_opts)
	end

	local message_section
	panel.commit_message_foldable = false
	local message = current_commit_message(panel)
	if message and message ~= "" then
		local message_opts = type(sp_opts.commit_message) == "table" and sp_opts.commit_message or {}
		local message_lines, message_hls, foldable = M.format_commit_message_section(
			message,
			width,
			message_opts.max_lines,
			panel.commit_message_expanded,
			effective_lhs(panel, "toggle_commit_message")
		)
		message_section = { lines = message_lines, highlights = message_hls }
		panel.commit_message_foldable = foldable
	end

	local lines, highlights, section_map =
		M.build_sidepanel_content(scope_lines, scope_hls, scope_count, file_lines, file_hls, file_count, message_section)
	local help_lhs = effective_lhs(panel, "help")
	if help_lhs then
		table.insert(lines, "")
		table.insert(highlights, { #lines, 0, -1, "Comment" })
		table.insert(lines, " " .. help_lhs .. " Help")
	end

	-- Update buffer
	local buf = panel.buf
	if not vim.api.nvim_buf_is_valid(buf) then
		return
	end
	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false

	-- Apply highlights (using dedicated namespace to avoid refresh_extmarks clearing them)
	vim.api.nvim_buf_clear_namespace(buf, sidepanel_ns, 0, -1)
	for _, hl in ipairs(highlights) do
		pcall(vim.api.nvim_buf_add_highlight, buf, sidepanel_ns, hl[4], hl[1], hl[2], hl[3])
	end

	-- Store entries and map for keymap handlers
	panel.scope_entries = scope_entries
	panel.file_entries = file_entries
	panel.tree_entries = tree_entries
	panel.section_map = section_map

	-- Compute target cursor line for current file (1-based)
	panel.current_file_line = nil
	if current_path and section_map then
		local entries = tree_entries or file_entries
		for i, ent in ipairs(entries) do
			local contains_current = ent.type == "directory"
				and ent.collapsed
				and current_path:sub(1, #ent.path + 1) == ent.path .. "/"
			if (ent.type ~= "directory" and ent.path == current_path) or contains_current then
				panel.current_file_line = section_map.files_entry_offset + i
				break
			end
		end
	end
end

--- Refresh the sidepanel content (re-render with current state).
function M.refresh()
	local panel = config.state.sidepanel
	if not panel then
		return
	end
	if not panel.win or not vim.api.nvim_win_is_valid(panel.win) then
		config.state.sidepanel = nil
		return
	end

	-- Save cursor position
	local cursor = vim.api.nvim_win_get_cursor(panel.win)
	local old_map = panel.section_map

	render(panel)

	-- Restore cursor position, shifted with the Files section and clamped to the new line count
	if vim.api.nvim_win_is_valid(panel.win) and vim.api.nvim_buf_is_valid(panel.buf) then
		local line_count = vim.api.nvim_buf_line_count(panel.buf)
		local new_row = M.calculate_restored_cursor_row(cursor[1], old_map, panel.section_map, line_count)
		pcall(vim.api.nvim_win_set_cursor, panel.win, { new_row, cursor[2] })
	end
end

--- Re-render the sidepanel and move cursor to the currently open file.
--- Used by BufEnter to keep the sidepanel cursor in sync with the active buffer.
function M.follow_current_file()
	local panel = config.state.sidepanel
	if not panel then
		return
	end
	if not panel.win or not vim.api.nvim_win_is_valid(panel.win) then
		config.state.sidepanel = nil
		return
	end

	local cursor = vim.api.nvim_win_get_cursor(panel.win)
	local old_map = panel.section_map

	render(panel)

	if vim.api.nvim_win_is_valid(panel.win) and vim.api.nvim_buf_is_valid(panel.buf) then
		local line_count = vim.api.nvim_buf_line_count(panel.buf)
		if panel.current_file_line then
			pcall(vim.api.nvim_win_set_cursor, panel.win, { math.min(panel.current_file_line, line_count), 0 })
		else
			-- No current file to follow: keep the cursor on its entry as refresh() does
			local row = M.calculate_restored_cursor_row(cursor[1], old_map, panel.section_map, line_count)
			pcall(vim.api.nvim_win_set_cursor, panel.win, { row, cursor[2] })
		end
	end
end

--- Expand a file's ancestors after explicit next/previous-file navigation.
--- Other directory folds and the focused window are left unchanged.
--- @param path string repo-relative file path
function M.reveal_file(path)
	local panel = config.state.sidepanel
	if
		not panel
		or panel.file_tree_mode ~= "tree"
		or not panel.collapsed_dirs
		or not panel.win
		or not vim.api.nvim_win_is_valid(panel.win)
	then
		return
	end
	local changed = false
	for directory in pairs(panel.collapsed_dirs) do
		if path:sub(1, #directory + 1) == directory .. "/" then
			panel.collapsed_dirs[directory] = nil
			changed = true
		end
	end
	if changed then
		M.follow_current_file()
	end
end

local SPLIT_DIRECTIONS = { left = "left", right = "right", top = "above", bottom = "below" }
local OPPOSITE_SPLIT = { left = "right", right = "left", above = "below", below = "above" }

-- Window-local options of the panel window. The winfix option is set separately
-- because it depends on the panel position.
local PANEL_WIN_OPTIONS = {
	number = false,
	relativenumber = false,
	signcolumn = "no",
	cursorline = true,
	wrap = false,
	foldcolumn = "0",
	spell = false,
	list = false,
}

--- Whether `win` is the only non-floating window in its tabpage, not counting
--- the chat panel's windows: like the side panel they are no place to open a
--- file in.
--- @param win number
--- @return boolean
function M.is_last_normal_window(win)
	local chat_panel = require("fude.ui.chat_panel")
	for _, w in ipairs(vim.api.nvim_tabpage_list_wins(vim.api.nvim_win_get_tabpage(win))) do
		if w ~= win and vim.api.nvim_win_get_config(w).relative == "" and not chat_panel.is_panel_window(w) then
			return false
		end
	end
	return true
end

--- Return the most recently used listed normal buffer (`buftype == ""`), or nil
--- when there is none. Special buffers such as terminals are skipped: pickers
--- like snacks.picker open files only in a window showing a normal buffer, so a
--- window holding a terminal would leave the panel as their fallback target.
--- @return number|nil
local function last_used_listed_buf()
	local infos = vim.tbl_filter(function(info)
		return vim.bo[info.bufnr].buftype == ""
	end, vim.fn.getbufinfo({ buflisted = 1 }))
	table.sort(infos, function(a, b)
		return a.lastused > b.lastused
	end)
	return infos[1] and infos[1].bufnr or nil
end

--- Open a normal window next to the panel when the panel is the only one left in its tabpage.
--- Without it, the next buffer opened (e.g. from a picker) lands in the panel window and
--- inherits the panel's window-local options, so it has no number or sign column.
--- @param panel table state.sidepanel
function M.ensure_editor_window(panel)
	if not (panel.win and vim.api.nvim_win_is_valid(panel.win)) or not M.is_last_normal_window(panel.win) then
		return
	end
	-- A chat pane is no place to stay either: the user closed an editor window.
	local chat_panel = require("fude.ui.chat_panel")
	local current = vim.api.nvim_get_current_win()
	-- (only when that pane is in this tabpage: focus never moves across tabpages)
	local enter = current == panel.win
		or (
			chat_panel.is_panel_window(current)
			and vim.api.nvim_win_get_tabpage(current) == vim.api.nvim_win_get_tabpage(panel.win)
		)
	panel.prev_win = M.open_editor_window({ split = OPPOSITE_SPLIT[panel.split] or "right", win = panel.win }, enter)
	-- The split halves the panel, which had grown since the editor window
	-- closed: give it its configured size back (winfix* only protects a size
	-- from later changes). A chat panel in the tabpage grew too; with both
	-- back at their widths the editor window gets the rest.
	local size = panel.size or {}
	if size.width then
		pcall(vim.api.nvim_win_set_width, panel.win, size.width)
	end
	if size.height then
		pcall(vim.api.nvim_win_set_height, panel.win, size.height)
	end
	if chat_panel.tabpage() == vim.api.nvim_win_get_tabpage(panel.win) then
		chat_panel.restore_width()
	end
end

--- Give a window the options of an ordinary editor window: the options a
--- panel sets (the side panel's and the chat panel's) go back to their global
--- values and the size / buffer pins are released. Used for a window split
--- from a panel, which copies the panel's options, and for a pane that has to
--- stay open as an editor window.
--- @param win number
function M.reset_window_options(win)
	local names = vim.tbl_keys(PANEL_WIN_OPTIONS)
	-- Set by the chat panel only.
	table.insert(names, "linebreak")
	for _, name in ipairs(names) do
		vim.api.nvim_set_option_value(name, vim.api.nvim_get_option_value(name, { scope = "global" }), {
			scope = "local",
			win = win,
		})
	end
	for _, name in ipairs({ "winfixwidth", "winfixheight", "winfixbuf" }) do
		if vim.fn.exists("+" .. name) == 1 then
			vim.api.nvim_set_option_value(name, false, { scope = "local", win = win })
		end
	end
end

--- Open a window showing the most recently used listed buffer (or a new empty
--- one) that looks like any other editor window. A split copies the window
--- options of the window it is opened from — a panel here — so they are reset
--- (`reset_window_options`). Shared with the chat panel.
--- @param win_config table nvim_open_win config of the split
--- @param enter boolean whether to focus the new window
--- @return number win
function M.open_editor_window(win_config, enter)
	local buf = last_used_listed_buf() or vim.api.nvim_create_buf(true, false)
	local new_win = vim.api.nvim_open_win(buf, enter, win_config)
	M.reset_window_options(new_win)
	return new_win
end

--- Quit the panel window when a :quit left it alone in its tabpage, so the quit
--- reaches Neovim (or closes the tab) as it would without the panel. When the
--- quit is refused (e.g. hidden modified buffers), reopen an editor window instead.
--- @param panel table state.sidepanel
function M.quit_if_alone(panel)
	if not (panel.win and vim.api.nvim_win_is_valid(panel.win)) or not M.is_last_normal_window(panel.win) then
		return
	end
	-- The chat panel's windows would keep the tabpage (and Neovim) open. A chat
	-- panel in another tabpage is not in the way and stays.
	local chat_panel = require("fude.ui.chat_panel")
	if chat_panel.tabpage() == vim.api.nvim_win_get_tabpage(panel.win) then
		chat_panel.close()
	end
	local ok, err = pcall(function()
		vim.api.nvim_set_current_win(panel.win)
		vim.cmd("quit")
	end)
	if not ok then
		vim.notify("fude.nvim: " .. tostring(err), vim.log.levels.ERROR)
		M.ensure_editor_window(panel)
	end
end

--- Build the nvim_open_win config for the panel split.
--- Left/right panels are sized by width, top/bottom panels by height; the
--- matching winfix option keeps that size when other windows are opened.
--- @param position string|nil "left" | "right" | "top" | "bottom" (unknown → "left")
--- @param width number|nil panel width for left/right (min 20, default 40)
--- @param height number|nil panel height for top/bottom (min 5, default 15)
--- @param max_height number|nil upper bound for top/bottom; wins over the minimum (nil = no bound)
--- @return table { win_config: table, fix_option: string }
function M.build_split_config(position, width, height, max_height)
	local split = SPLIT_DIRECTIONS[position] or "left"
	-- Top-level split: keep the panel at the tabpage edge regardless of
	-- which window is focused (e.g. the right pane of a diff layout).
	local win_config = { split = split, win = -1 }
	if split == "above" or split == "below" then
		local panel_height = math.max(5, height or 15)
		if max_height then
			panel_height = math.max(1, math.min(panel_height, max_height))
		end
		win_config.height = panel_height
		return { win_config = win_config, fix_option = "winfixheight" }
	end
	win_config.width = math.max(20, width or 40)
	return { win_config = win_config, fix_option = "winfixwidth" }
end

--- Open the sidepanel.
function M.open()
	local state = config.state
	if not state.active then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end

	-- Close existing panel
	M.close()

	local prev_win = vim.api.nvim_get_current_win()
	local sp_opts = config.opts.sidepanel or {}
	-- A top/bottom panel takes at most half the editor rows: winfixheight keeps
	-- equalalways from giving the source/preview windows their space back.
	local max_height = math.floor((vim.o.lines - vim.o.cmdheight) / 2)
	local split = M.build_split_config(sp_opts.position, sp_opts.width, sp_opts.height, max_height)

	-- Create buffer
	local buf = vim.api.nvim_create_buf(false, true)
	vim.bo[buf].buftype = "nofile"
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].modifiable = false

	local win = vim.api.nvim_open_win(buf, true, split.win_config)

	-- scope = "local": the panel window is current here, and vim.wo[win] would also
	-- change the global values (like :set), leaking `nonumber` into later windows.
	for name, value in pairs(PANEL_WIN_OPTIONS) do
		vim.api.nvim_set_option_value(name, value, { scope = "local", win = win })
	end
	vim.api.nvim_set_option_value(split.fix_option, true, { scope = "local", win = win })

	pcall(vim.api.nvim_buf_set_name, buf, "[fude] Panel")

	-- Save state
	local panel = {
		win = win,
		buf = buf,
		size = { width = split.win_config.width, height = split.win_config.height },
		scope_entries = {},
		file_entries = {},
		tree_entries = nil,
		collapsed_dirs = {},
		section_map = nil,
		augroup = nil,
		file_tree_mode = sp_opts.file_tree or "flat",
		repo_root = get_diff().get_repo_root(),
		prev_win = prev_win,
		split = split.win_config.split,
	}
	state.sidepanel = panel

	-- WinClosed autocmd
	local augroup = vim.api.nvim_create_augroup("fude_sidepanel_" .. win, { clear = true })
	panel.augroup = augroup
	vim.api.nvim_create_autocmd("WinClosed", {
		group = augroup,
		callback = function(ev)
			local closed_win = tonumber(ev.match)
			if closed_win == win then
				M.close()
			elseif closed_win == panel.help_win then
				panel.help_win = nil
			else
				-- Read the flag now: the reset QuitPre scheduled runs before the callback below.
				local quitting = closed_win == panel.quitting_win
				-- WinClosed fires before the window is removed, so check after it is gone.
				-- e.g. :bdelete closes every window showing the buffer and can leave only the panel.
				vim.schedule(function()
					if config.state.sidepanel ~= panel then
						return
					end
					if quitting then
						M.quit_if_alone(panel)
					else
						M.ensure_editor_window(panel)
					end
				end)
			end
		end,
	})

	-- :quit/:wq/:x/ZZ fire QuitPre; :bdelete and :close do not. When the quit closes the
	-- last editor window, the panel follows it instead of reopening one, so Neovim can exit.
	vim.api.nvim_create_autocmd("QuitPre", {
		group = augroup,
		callback = function()
			local cur = vim.api.nvim_get_current_win()
			if cur == win then
				return
			end
			panel.quitting_win = cur
			-- A refused quit (e.g. unsaved changes) closes nothing, so drop the flag
			-- before a later :bdelete could be mistaken for it.
			vim.schedule(function()
				if panel.quitting_win == cur then
					panel.quitting_win = nil
				end
			end)
		end,
	})

	vim.api.nvim_create_autocmd("WinResized", {
		group = augroup,
		callback = function()
			-- The event pattern names only the first resized window, not necessarily the panel.
			if
				config.state.sidepanel == panel
				and vim.api.nvim_win_is_valid(win)
				and vim.api.nvim_win_get_width(win) ~= panel.rendered_width
			then
				M.refresh()
			end
		end,
		desc = "fude.nvim: Realign file rows after panel resize",
	})

	-- Register first so the footer describes only an effective help mapping.
	M.setup_keymaps(panel)

	-- Render content
	render(panel)

	-- Place cursor on first scope entry
	if panel.section_map then
		pcall(vim.api.nvim_win_set_cursor, win, { panel.section_map.scope_start + 1, 0 })
	end
end

--- Toggle the sidepanel: open it when closed, focus it when open but
--- unfocused, and close it when it is the current window. A panel living
--- in another tabpage is reopened in the current one instead of focused
--- (nvim_set_current_win would otherwise switch tabs).
function M.toggle()
	local panel = config.state.sidepanel
	if panel and panel.win and vim.api.nvim_win_is_valid(panel.win) then
		if vim.api.nvim_win_get_tabpage(panel.win) ~= vim.api.nvim_get_current_tabpage() then
			M.open() -- closes the panel in the other tab, then opens one here
		elseif vim.api.nvim_get_current_win() == panel.win then
			M.close()
		else
			panel.prev_win = vim.api.nvim_get_current_win()
			vim.api.nvim_set_current_win(panel.win)
		end
	else
		M.open()
	end
end

--- Setup keymaps for the sidepanel buffer.
--- @param panel table sidepanel state
function M.setup_keymaps(panel)
	local buf = panel.buf
	local keymaps = config.opts.sidepanel and config.opts.sidepanel.keymaps
	if type(keymaps) ~= "table" then
		keymaps = {}
	end

	-- First registration of a key wins: when a user maps an action to a key
	-- that is also another action's default (e.g. select = "j" vs the
	-- next_entry default "j"), the action registered first keeps the key
	-- instead of being silently overwritten. The registration order below is
	-- the priority order documented in doc/fude.txt (`sidepanel.keymaps`), so
	-- keep the two in sync.
	local used_lhs = {}
	local nowait = not (config.opts.sidepanel and config.opts.sidepanel.nowait == false)
	panel.help_mappings = {}
	local function map(action, callback, desc)
		local lhs = keymaps[action]
		if type(lhs) ~= "string" or lhs == "" then
			return
		end
		local key = vim.api.nvim_replace_termcodes(lhs, true, true, true)
		if used_lhs[key] then
			return
		end
		used_lhs[key] = true
		vim.keymap.set("n", lhs, callback, { buffer = buf, desc = desc, nowait = nowait })
		table.insert(panel.help_mappings, { action = action, lhs = lhs, desc = desc })
	end

	-- Select / Open
	map("select", function()
		local entry_info = M.get_current_entry(panel)
		if not entry_info then
			return
		end

		if entry_info.type == "scope" then
			if config.state.review_mode == "local" then
				local opts = { commit_sha = entry_info.entry.sha }
				if require("fude.local.session").set_scope(entry_info.entry.local_scope, opts) then
					M.open_first_file()
				end
			else
				get_scope().apply_scope(entry_info.entry, M.open_first_file)
			end
		elseif entry_info.type == "directory" then
			panel.collapsed_dirs[entry_info.entry.path] = not entry_info.entry.collapsed or nil
			M.refresh()
		elseif entry_info.type == "file" then
			local filename = entry_info.entry.filename
			if filename then
				M.open_file(panel, filename, entry_info.entry)
			end
		end
	end, "Select scope, toggle directory, or open file")

	-- Toggle reviewed/viewed
	map("toggle_reviewed", function()
		local entry_info = M.get_current_entry(panel)
		if not entry_info then
			return
		end

		if entry_info.type == "scope" then
			-- Non-commit local scopes have no reviewed state; keep switching them.
			if config.state.review_mode == "local" and not entry_info.entry.sha then
				require("fude.local.session").set_scope(entry_info.entry.local_scope, { commit_sha = entry_info.entry.sha })
			else
				M.toggle_scope_reviewed(panel, entry_info)
			end
		elseif entry_info.type == "file" then
			M.toggle_file_viewed(panel, entry_info)
		end
	end, "Toggle reviewed/viewed")

	map("toggle_file_tree", function()
		M.toggle_file_tree_mode(panel)
	end, "Toggle tree/flat file list")

	-- Refresh (reload from GitHub)
	map("reload", function()
		local init_mod = require("fude.init")
		init_mod.reload()
	end, "Reload review data")

	-- Close
	map("close", function()
		M.close()
	end, "Close side panel")

	-- Entry-wise cursor movement includes directories, which accept `select`.
	-- Headers, separators, and blank lines are skipped.
	map("next_entry", function()
		M.move_to_adjacent_entry(panel, 1, vim.v.count1)
	end, "Move to next selectable entry")
	map("prev_entry", function()
		M.move_to_adjacent_entry(panel, -1, vim.v.count1)
	end, "Move to previous selectable entry")

	-- A PR's base belongs to the PR on GitHub, so only the local review offers it.
	if config.state.review_mode == "local" then
		map("change_base", function()
			require("fude.local.session").select_base()
		end, "Change base branch")
	end

	map("toggle_commit_message", function()
		if not panel.commit_message_foldable then
			vim.notify("fude.nvim: No folded commit message to expand", vim.log.levels.INFO)
			return
		end
		panel.commit_message_expanded = not panel.commit_message_expanded
		M.refresh()
	end, "Expand/collapse commit message")

	map("copy_path", function()
		M.pick_path_to_copy(panel)
	end, "Copy file path, commit hash/title/message, branch, or PR number/URL/title")

	-- Local review scopes are not on GitHub, so only the GitHub review maps it
	-- (the reverse of `change_base`), leaving `o` free in a local panel.
	if config.state.review_mode ~= "local" then
		map("open_in_browser", function()
			local state = config.state
			util.open_url(M.build_scope_url(M.get_current_entry(panel), state.pr_url, state.review_mode))
		end, "Open commit or PR on GitHub")
	end

	map("help", function()
		M.toggle_help(panel)
	end, "Show panel keymaps")
end

--- Build the sorted 1-based list of panel lines `next_entry`/`prev_entry` stop on:
--- scope and file entries (directory rows included) plus the commit message
--- rows; excludes headers, separators, and blank lines.
--- @param section_map table from build_sidepanel_content
--- @return number[] lines ascending 1-based line numbers
function M.build_selectable_lines(section_map)
	local lines = {}
	for line_0 = section_map.scope_start, section_map.scope_end do
		table.insert(lines, line_0 + 1)
	end
	if section_map.message_start then
		for line_0 = section_map.message_start, section_map.message_end do
			table.insert(lines, line_0 + 1)
		end
	end
	for line_0 = section_map.files_start, section_map.files_end do
		table.insert(lines, line_0 + 1)
	end
	return lines
end

--- Find the selectable line `count` steps from cursor_line in the given
--- direction. Does not wrap: a count past the edge clamps to the last
--- selectable line that way; returns nil when there is nothing further.
--- Index-based (one scan), so a huge count (`9999j`) costs the same as 1.
--- @param cursor_line number 1-based current line
--- @param selectable_lines number[] ascending 1-based lines from build_selectable_lines
--- @param direction number 1 (down) or -1 (up)
--- @param count number|nil steps to move (defaults to 1)
--- @return number|nil line
function M.find_adjacent_selectable_line(cursor_line, selectable_lines, direction, count)
	count = count or 1
	if direction > 0 then
		for i, line in ipairs(selectable_lines) do
			if line > cursor_line then
				return selectable_lines[math.min(i + count - 1, #selectable_lines)]
			end
		end
	else
		for i = #selectable_lines, 1, -1 do
			if selectable_lines[i] < cursor_line then
				return selectable_lines[math.max(i - count + 1, 1)]
			end
		end
	end
	return nil
end

--- Move the panel cursor `count` selectable entries in `direction`.
--- Stops at the edges (no wrap).
--- @param panel table sidepanel state
--- @param direction number 1 (down) or -1 (up)
--- @param count number|nil repeat count (defaults to 1)
function M.move_to_adjacent_entry(panel, direction, count)
	if not panel.section_map or not panel.win or not vim.api.nvim_win_is_valid(panel.win) then
		return
	end
	local selectable = M.build_selectable_lines(panel.section_map)
	local cursor_line = vim.api.nvim_win_get_cursor(panel.win)[1]
	local target = M.find_adjacent_selectable_line(cursor_line, selectable, direction, count)
	if target then
		pcall(vim.api.nvim_win_set_cursor, panel.win, { target, 0 })
	end
end

--- Open a file in a non-panel, non-preview window.
--- @param panel table sidepanel state
--- @param filename string absolute file path
--- @param entry table|nil changed-file entry
function M.open_file(panel, filename, entry)
	local target_win = M.find_target_window(panel.win)
	if not target_win then
		vim.notify("fude.nvim: No source window available", vim.log.levels.WARN)
		return
	end
	vim.api.nvim_set_current_win(target_win)
	get_files().open_file(filename, entry)
end

--- Find the first openable file entry in the Files section (display order).
--- In tree mode the leading entries can be directory rows, so the first
--- non-directory entry's file is returned. Files with status "removed" are
--- skipped — they no longer exist on disk, so opening one would create a
--- phantom empty buffer.
--- @param file_entries table[]|nil flat file entries
--- @param tree_entries table[]|nil tree entries (takes precedence when non-nil)
--- @return table|nil file entry
function M.find_first_file_entry(file_entries, tree_entries)
	if tree_entries then
		for _, entry in ipairs(tree_entries) do
			if entry.type ~= "directory" and entry.file and entry.file.status ~= "removed" then
				return entry.file
			end
		end
		return nil
	end
	for _, entry in ipairs(file_entries or {}) do
		if entry.status ~= "removed" then
			return entry
		end
	end
	return nil
end

--- Open the first file of the Files section (used after a scope switch).
--- Reads the panel from config.state at call time (not a captured table) so a
--- panel closed and reopened while an async scope switch was in flight is
--- still found. Safe to call from async callbacks: no-ops when the session
--- has ended, the panel is gone, the user has moved focus away from the panel
--- while the switch was in flight, or no window is available to open into
--- (the scope switch itself succeeded, so no warning is shown).
function M.open_first_file()
	if not config.state.active then
		return
	end
	local panel = config.state.sidepanel
	if not panel or not panel.win or not vim.api.nvim_win_is_valid(panel.win) then
		return
	end
	-- Staleness guard: auto-open only while the user is still in the panel.
	if vim.api.nvim_get_current_win() ~= panel.win then
		return
	end
	if not M.find_target_window(panel.win) then
		return
	end
	local entry
	if panel.file_tree_mode == "tree" and panel.collapsed_dirs and next(panel.collapsed_dirs) then
		-- Scope selection must still open the first file when every directory is folded.
		entry = M.find_first_file_entry(get_files().build_navigation_order(panel.file_entries, true))
	else
		entry = M.find_first_file_entry(panel.file_entries, panel.tree_entries)
	end
	if entry and entry.filename then
		-- pcall: :edit can fail (e.g. E37 with 'nohidden' + modified buffer);
		-- on the GitHub path this runs inside a gh callback, where an
		-- uncaught error would surface as a bare stack trace.
		local ok, err = pcall(M.open_file, panel, entry.filename, entry)
		if not ok then
			vim.notify("fude.nvim: Could not open " .. entry.filename .. ": " .. tostring(err), vim.log.levels.WARN)
			return
		end
	end
end

--- Get the entry under the cursor.
--- @param panel table sidepanel state
--- @return table|nil { type, index, entry }
function M.get_current_entry(panel)
	if not panel.section_map then
		return nil
	end
	if not panel.win or not vim.api.nvim_win_is_valid(panel.win) then
		return nil
	end

	local cursor_line = vim.api.nvim_win_get_cursor(panel.win)[1]
	local result = M.resolve_entry_at_cursor(cursor_line, panel.section_map)
	if not result then
		return nil
	end

	if result.type == "scope" then
		local entry = panel.scope_entries[result.index]
		if entry then
			return { type = "scope", index = result.index, entry = entry }
		end
	elseif result.type == "file" then
		if panel.tree_entries then
			local tree_entry = panel.tree_entries[result.index]
			if tree_entry then
				if tree_entry.type == "directory" then
					return { type = "directory", index = result.index, entry = tree_entry }
				end
				return { type = "file", index = result.index, entry = tree_entry.file, tree_entry = tree_entry }
			end
		else
			local entry = panel.file_entries[result.index]
			if entry then
				return { type = "file", index = result.index, entry = entry }
			end
		end
	end

	return nil
end

--- Find a suitable window to open files in (not the sidepanel or preview).
--- @param panel_win number sidepanel window handle
--- @return number|nil target window handle
function M.find_target_window(panel_win)
	local state = config.state
	local tab_wins = vim.api.nvim_tabpage_list_wins(0)
	local source_win = state.source_win
	if
		source_win
		and source_win ~= panel_win
		and source_win ~= state.preview_win
		and vim.api.nvim_win_is_valid(source_win)
		and vim.tbl_contains(tab_wins, source_win)
	then
		return source_win
	end

	for _, win in ipairs(tab_wins) do
		if win ~= panel_win and win ~= state.preview_win then
			local buf = vim.api.nvim_win_get_buf(win)
			if vim.bo[buf].buftype == "" then
				return win
			end
		end
	end
	-- Fallback: any window that isn't the panel, the preview or the chat panel
	local chat_panel = require("fude.ui.chat_panel")
	for _, win in ipairs(tab_wins) do
		if win ~= panel_win and win ~= state.preview_win and not chat_panel.is_panel_window(win) then
			return win
		end
	end
	return nil
end

--- Pad each choice's `kind:` key so the values start in the same column,
--- storing the result in `choice.label`.
--- The value shown is `choice.summary` when set (a multi-line text), else `choice.text`.
--- @param choices table[] { kind, text, summary? }
--- @return table[] the same choices
local function label_copy_choices(choices)
	local key_width = 0
	for _, choice in ipairs(choices) do
		key_width = math.max(key_width, #choice.kind + 1)
	end
	for _, choice in ipairs(choices) do
		local key = choice.kind .. ":"
		choice.label = key .. string.rep(" ", key_width - #key + 1) .. (choice.summary or choice.text)
	end
	return choices
end

--- Build the choices of the `copy_path` picker for a Files section entry.
--- @param rel_path string repo-relative path (a file, or a directory in tree mode)
--- @param root string repository root directory
--- @return table[] { kind, text, label } for the file name, relative path, and absolute path
function M.build_copy_choices(rel_path, root)
	local name = rel_path:match("([^/]+)/*$") or rel_path
	return label_copy_choices({
		{ kind = "filename", text = name },
		{ kind = "relative_path", text = rel_path },
		{ kind = "absolute_path", text = (root:gsub("/+$", "")) .. "/" .. rel_path },
	})
end

--- Find the GitHub page the `open_in_browser` key opens for the entry under
--- the cursor: the PR for the Entire PR row, the commit inside the PR
--- (`<pr_url>/commits/<sha>`, the PR's Commits tab view) for a commit row.
--- Returns nil and the message explaining why for anything else: local review
--- scopes (not on GitHub), file rows, or no PR URL. Pure.
--- @param entry_info table|nil from get_current_entry ({ type, entry })
--- @param pr_url string|nil
--- @param review_mode string|nil "github" | "local"
--- @return string|nil url
--- @return string|nil reason message when url is nil
function M.build_scope_url(entry_info, pr_url, review_mode)
	if not entry_info or entry_info.type ~= "scope" then
		return nil, "No commit under cursor"
	end
	if review_mode == "local" then
		return nil, "Local review scopes are not on GitHub"
	end
	if type(pr_url) ~= "string" or pr_url == "" then
		return nil, "No PR URL to open"
	end
	local entry = entry_info.entry
	if entry.is_full_pr then
		return pr_url
	end
	if type(entry.sha) == "string" and entry.sha ~= "" then
		return (pr_url:gsub("/+$", "")) .. "/commits/" .. entry.sha
	end
	return nil, "No commit under cursor"
end

--- Build the choices of the `copy_path` picker for a Review Scope commit entry.
--- `short_hash` falls back to the first 7 characters of `sha`, and
--- `commit_subject` / `commit_message` are left out when unknown, so a choice never copies an empty
--- string. A multi-line message is shown as its first line plus the line count,
--- since a picker row holds one line; `summary` is that row text, also used by
--- the copy notification.
--- @param sha string full commit SHA
--- @param short_sha string|nil abbreviated SHA
--- @param subject string|nil first line of the commit message
--- @param message string|nil full commit message
--- @return table[] { kind, text, summary?, label } for the full hash, short hash, subject, and full message
function M.build_commit_copy_choices(sha, short_sha, subject, message)
	local choices = {
		{ kind = "hash", text = sha },
		{ kind = "short_hash", text = (short_sha and short_sha ~= "") and short_sha or sha:sub(1, 7) },
	}
	if subject and subject ~= "" then
		table.insert(choices, { kind = "commit_subject", text = subject })
	end
	if type(message) == "string" and message:match("%S") then
		local line_count = select(2, message:gsub("\n", "\n")) + 1
		local summary = message:match("^[^\n]*")
		if line_count > 1 then
			summary = string.format("%s … (%d lines)", summary, line_count)
		end
		table.insert(choices, { kind = "commit_message", text = message, summary = summary })
	end
	return label_copy_choices(choices)
end

--- Build the PR-wide choices of the `copy_path` picker, offered whatever is
--- under the cursor: the head branch, PR number, PR URL and PR title. A value
--- that is missing (local review has only the branch) or the detached `HEAD`
--- placeholder is left out, so a choice never copies an empty string.
--- @param info table { head_branch?, pr_number?, pr_url?, pr_title? }
--- @return table[] { kind, text } without labels (see merge_copy_choices)
function M.build_pr_copy_choices(info)
	local function present(v)
		return type(v) == "string" and v ~= ""
	end
	local choices = {}
	if present(info.head_branch) and info.head_branch ~= "HEAD" then
		table.insert(choices, { kind = "head_branch", text = info.head_branch })
	end
	if type(info.pr_number) == "number" then
		table.insert(choices, { kind = "pr_number", text = tostring(info.pr_number) })
	end
	if present(info.pr_url) then
		table.insert(choices, { kind = "pr_url", text = info.pr_url })
	end
	if present(info.pr_title) then
		table.insert(choices, { kind = "pr_title", text = info.pr_title })
	end
	return choices
end

--- Put the entry's choices first and the PR-wide ones after them, dropping the
--- head branch when the entry's branch is the same name (an Unpushed row whose
--- upstream is the branch itself), and pad every key to one column. Other
--- equal texts are kept, since their keys mean different things (a commit
--- subject equal to the PR title).
--- @param entry_choices table[] { kind, text, summary? }
--- @param pr_choices table[] { kind, text }
--- @return table[] { kind, text, summary?, label }
function M.merge_copy_choices(entry_choices, pr_choices)
	local merged = {}
	local entry_branches = {}
	for _, choice in ipairs(entry_choices) do
		table.insert(merged, choice)
		if choice.kind == "branch" then
			entry_branches[choice.text] = true
		end
	end
	for _, choice in ipairs(pr_choices) do
		if not (choice.kind == "head_branch" and entry_branches[choice.text]) then
			table.insert(merged, choice)
		end
	end
	return label_copy_choices(merged)
end

-- PR-wide values for the copy picker. Local review has no PR, so only the
-- reviewed branch (nil on a detached HEAD); `state.head_ref` is not used there
-- since it reads "HEAD" when detached.
local function collect_pr_copy_info()
	local state = config.state
	if state.review_mode == "local" then
		local session = state.local_session
		return { head_branch = session and session.branch or nil }
	end
	return {
		head_branch = state.head_ref,
		pr_number = state.pr_number,
		pr_url = state.pr_url,
		pr_title = state.pr_title,
	}
end

--- Copy `text` and report it; `shown` replaces the text in the message (e.g. a long message's summary).
--- @param text string
--- @param shown string|nil
local function copy_text(text, shown)
	shown = shown or text
	if util.copy_to_clipboard(text) then
		vim.notify("fude.nvim: Copied " .. shown, vim.log.levels.INFO)
	else
		vim.notify("fude.nvim: Copied " .. shown .. " to the unnamed register (clipboard unavailable)", vim.log.levels.WARN)
	end
end

--- Show the copy picker and copy the picked choice's text.
--- @param choices table[] { text, label }
--- @param prompt string
--- @param kind string `vim.ui.select` kind
local function select_and_copy(choices, prompt, kind)
	vim.ui.select(choices, {
		prompt = prompt,
		-- Lets vim.ui.select providers (dressing.nvim, snacks.nvim) configure this picker, e.g. open it in normal mode
		kind = kind,
		format_item = function(choice)
			return choice.label
		end,
	}, function(choice)
		if not choice then
			return
		end
		copy_text(choice.text, choice.summary)
	end)
end

--- Pick what to copy: the choices of the entry under the cursor — the file
--- name, relative path, or absolute path of a Files section entry (file or
--- tree-mode directory), the hash, short hash, title, or full message of a
--- Review Scope commit, or the branch of a local base/unpushed scope row —
--- followed by the PR-wide choices (head branch, PR number, URL, title), which
--- are offered on every row, alone where the entry has nothing to copy.
--- @param panel table sidepanel state
function M.pick_path_to_copy(panel)
	-- Local review has no PR: its fallback offers only the reviewed branch
	local entry_choices, prompt, kind = {}, "Copy PR info", "fude_copy_pr"
	if config.state.review_mode == "local" then
		prompt, kind = "Copy branch", "fude_copy_branch"
	end
	local entry_info = M.get_current_entry(panel)
	if entry_info and entry_info.type == "scope" then
		local entry = entry_info.entry
		if entry.branch then
			entry_choices = { { kind = "branch", text = entry.branch } }
			prompt, kind = "Copy branch", "fude_copy_branch"
		elseif entry.sha then
			local message = commit_message_for(panel, entry.sha)
			entry_choices = M.build_commit_copy_choices(entry.sha, entry.short_sha, entry.subject, message)
			prompt, kind = "Copy commit", "fude_copy_commit"
		end
	elseif entry_info and (entry_info.type == "file" or entry_info.type == "directory") then
		-- The root the panel rendered and opens files with, so a `:cd` elsewhere
		-- after opening the panel does not change the copied absolute path
		local root = panel.repo_root or get_diff().get_repo_root()
		if not root then
			vim.notify("fude.nvim: Could not resolve the repository root", vim.log.levels.WARN)
			return
		end
		entry_choices = M.build_copy_choices(entry_info.entry.path, root)
		prompt, kind = "Copy path", "fude_copy_path"
	end
	local choices = M.merge_copy_choices(entry_choices, M.build_pr_copy_choices(collect_pr_copy_info()))
	if #choices == 0 then
		vim.notify("fude.nvim: Nothing to copy under cursor", vim.log.levels.INFO)
		return
	end
	select_and_copy(choices, prompt, kind)
end

--- Toggle reviewed state for a scope entry.
--- @param panel table sidepanel state
--- @param entry_info table { type, index, entry }
function M.toggle_scope_reviewed(_panel, entry_info)
	local entry = entry_info.entry
	if entry.is_full_pr then
		return
	end
	local sha = entry.sha
	if not sha then
		return
	end

	get_scope().apply_reviewed_toggle(sha)
	M.refresh()
end

--- Toggle the panel's file display mode for the current panel session.
--- @param panel table|nil sidepanel state (defaults to active panel)
function M.toggle_file_tree_mode(panel)
	panel = panel or config.state.sidepanel
	if not panel then
		vim.notify("fude.nvim: Side panel is not open", vim.log.levels.WARN)
		return
	end
	panel.file_tree_mode = panel.file_tree_mode == "tree" and "flat" or "tree"
	vim.notify("fude.nvim: File list mode: " .. panel.file_tree_mode, vim.log.levels.INFO)
	M.refresh()
end

--- Toggle viewed state for a file entry. Delegates to the picker-agnostic
--- `files.apply_viewed_toggle`, which routes to the GitHub GraphQL API or the
--- local review JSONL store by review mode (so `<Tab>` works in local mode,
--- not just GitHub); the mutator refreshes the panel itself on success.
--- @param _panel table|nil sidepanel state (unused; kept for call-site symmetry)
--- @param entry_info table { type, index, entry }
function M.toggle_file_viewed(_panel, entry_info)
	local path = entry_info.entry.path
	-- apply_viewed_state refreshes the panel itself on success.
	get_files().apply_viewed_toggle(path, function() end)
end

return M
