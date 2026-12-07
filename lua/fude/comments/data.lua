local M = {}
local util = require("fude.util")
local is_null = util.is_null

--- Compute the file line number (RIGHT side) from a diff_hunk and position.
--- The review-specific endpoint (GET /reviews/{id}/comments) returns `position`
--- instead of `line` for pending review comments. This converts position to line.
--- @param diff_hunk string the diff hunk text from the API
--- @param position number 1-indexed position within the file diff (may span multiple hunks)
--- @return number|nil line number in the new file
function M.line_from_diff_hunk(diff_hunk, position)
	if is_null(diff_hunk) or is_null(position) then
		return nil
	end
	local new_start = tonumber(diff_hunk:match("%+(%d+)"))
	if not new_start then
		return nil
	end
	local new_line = new_start
	local last_new_line = nil
	local pos = 0
	for hunk_line in diff_hunk:gmatch("[^\n]+") do
		if not hunk_line:match("^@@") then
			pos = pos + 1
			if hunk_line:sub(1, 1) ~= "-" and hunk_line:sub(1, 1) ~= "\\" then
				-- Context or addition: belongs to new file
				if pos == position then
					return new_line
				end
				last_new_line = new_line
				new_line = new_line + 1
			end
		end
	end
	-- position is relative to the entire file diff (across all hunks),
	-- but diff_hunk only contains the hunk where the comment is located.
	-- GitHub truncates diff_hunk at the comment position, so the last
	-- new-side line is the commented line.
	-- Only fall back when position exceeds the hunk (multi-hunk offset);
	-- if position is within the hunk but didn't match (e.g. deletion line),
	-- return nil to avoid mapping to the wrong line.
	if position > pos then
		return last_new_line
	end
	return nil
end

--- Build a nested lookup map from a flat array of comments.
--- Outdated comments are excluded since they cannot be displayed at correct positions.
--- @param comments table[] flat array of comment objects
--- @return table<string, table<number, table[]>> map[path][line] = {comments}
function M.build_comment_map(comments)
	local map = {}
	for _, c in ipairs(comments) do
		-- Skip outdated comments (they have no valid line position)
		if not c.is_outdated then
			local path = c.path
			local line = (not is_null(c.line)) and c.line or c.original_line
			if path and not is_null(line) then
				if not map[path] then
					map[path] = {}
				end
				if not map[path][line] then
					map[path][line] = {}
				end
				table.insert(map[path][line], c)
			end
		end
	end
	return map
end

--- Find the next comment line after current_line, with wrap-around.
--- @param current_line number
--- @param sorted_lines number[]
--- @return number|nil
function M.find_next_comment_line(current_line, sorted_lines)
	if #sorted_lines == 0 then
		return nil
	end
	for _, line in ipairs(sorted_lines) do
		if line > current_line then
			return line
		end
	end
	return sorted_lines[1]
end

--- Find the previous comment line before current_line, with wrap-around.
--- @param current_line number
--- @param sorted_lines number[]
--- @return number|nil
function M.find_prev_comment_line(current_line, sorted_lines)
	if #sorted_lines == 0 then
		return nil
	end
	for i = #sorted_lines, 1, -1 do
		if sorted_lines[i] < current_line then
			return sorted_lines[i]
		end
	end
	return sorted_lines[#sorted_lines]
end

--- Find the next/prev comment across the changed files, in their navigation order.
--- Within the current file the comment after (or before) `current_line` wins; past
--- the file's last (or first) comment the search moves on to the next (or previous)
--- file that has comments, landing on its first (or last) comment, and wraps around
--- the file list. The current file is reached last, so with no comment elsewhere the
--- search wraps within it like `find_next_comment_line`. Files deleted by the PR are
--- skipped, since they cannot be opened, and so are paths outside `files` (e.g. the
--- PR's other files while one commit is in scope). When `current_path` is not in
--- `files`, the first comment of the first file (or the last comment of the last
--- file) is returned.
--- @param files table[] navigation-ordered list of { path, status, ... }
--- @param comment_map table<string, table<number, table[]>> path -> line -> comments
--- @param current_path string|nil repo-relative path of the current buffer
--- @param current_line number cursor line in the current buffer
--- @param direction "next"|"prev"
--- @param current_line_count number|nil line count of the current buffer: comments
---   of the current file past it count as being on its last line when compared with
---   `current_line` (the returned `line` is still the comment's own line)
--- @return { path: string, line: number, file: table }|nil target, nil when no file has a comment
function M.find_adjacent_comment_location(files, comment_map, current_path, current_line, direction, current_line_count)
	local total = #files
	if total == 0 then
		return nil
	end
	comment_map = comment_map or {}
	local is_next = direction ~= "prev"

	local function lines_of(file)
		if file.status == "removed" then
			return {}
		end
		return M.get_comment_lines(comment_map, file.path)
	end

	local current_idx
	if current_path then
		for i, file in ipairs(files) do
			if file.path == current_path then
				current_idx = i
				break
			end
		end
	end

	if current_idx then
		local lines = lines_of(files[current_idx])
		-- A comment past the end of the buffer (an outdated position) is reached
		-- on the last line; without the clamp, a cursor already there would be
		-- sent to that comment again and never leave the file.
		local function clamp(line)
			return current_line_count and math.min(line, current_line_count) or line
		end
		if is_next then
			for _, line in ipairs(lines) do
				if clamp(line) > current_line then
					return { path = current_path, line = line, file = files[current_idx] }
				end
			end
		else
			for i = #lines, 1, -1 do
				if clamp(lines[i]) < current_line then
					return { path = current_path, line = lines[i], file = files[current_idx] }
				end
			end
		end
	end

	-- With no current file, start just outside the list so the first step lands on
	-- the first entry for "next" and the last one for "prev". With a current file
	-- the walk reaches it again last (i == total), wrapping within it.
	local start = current_idx or (is_next and 0 or total + 1)
	local step = is_next and 1 or -1
	for i = 1, total do
		local idx = ((start - 1 + step * i) % total) + 1
		local lines = lines_of(files[idx])
		if #lines > 0 then
			local file = files[idx]
			return { path = file.path, line = is_next and lines[1] or lines[#lines], file = file }
		end
	end
	return nil
end

--- Find a comment by its ID in the comment map.
--- @param comment_id number
--- @param comment_map table<string, table<number, table[]>>
--- @return table|nil { path: string, line: number, comment: table }
function M.find_comment_by_id(comment_id, comment_map)
	for path, file_lines in pairs(comment_map) do
		for line, cmts in pairs(file_lines) do
			for _, c in ipairs(cmts) do
				if c.id == comment_id then
					return { path = path, line = tonumber(line), comment = c }
				end
			end
		end
	end
	return nil
end

--- Get all comments in a thread given any comment in the thread.
--- @param comment_id number
--- @param all_comments table[] flat array of all comments
--- @return table[] thread comments sorted by created_at
function M.get_comment_thread(comment_id, all_comments)
	-- Build lookup by id
	local by_id = {}
	for _, c in ipairs(all_comments) do
		by_id[c.id] = c
	end

	-- Find root by following in_reply_to_id chain
	local current = by_id[comment_id]
	if not current then
		return {}
	end

	while not is_null(current.in_reply_to_id) and by_id[current.in_reply_to_id] do
		current = by_id[current.in_reply_to_id]
	end
	local root_id = current.id

	-- Collect all comments in thread (root + replies)
	local thread = { current }
	for _, c in ipairs(all_comments) do
		if c.id ~= root_id then
			-- Check if this comment's chain leads to root
			local node = c
			while not is_null(node.in_reply_to_id) and by_id[node.in_reply_to_id] do
				node = by_id[node.in_reply_to_id]
			end
			if node.id == root_id then
				table.insert(thread, c)
			end
		end
	end

	-- Sort by created_at
	table.sort(thread, function(a, b)
		return (a.created_at or "") < (b.created_at or "")
	end)

	return thread
end

--- Parse a draft key string into its components.
--- @param key string "path:start:end" or "reply:comment_id"
--- @return table|nil parsed key components
function M.parse_draft_key(key)
	if key == "issue_comment" then
		return { type = "issue_comment" }
	end
	local reply_id = key:match("^reply:(%d+)$")
	if reply_id then
		return { type = "reply", comment_id = tonumber(reply_id) }
	end
	local path, sl, el = key:match("^(.+):(%d+):(%d+)$")
	if path then
		return { type = "comment", path = path, start_line = tonumber(sl), end_line = tonumber(el) }
	end
	return nil
end

--- Build pending_comments from review comments array.
--- @param comments table[] array of review comment objects from GitHub
--- @return table<string, table> map of key -> comment data
function M.build_pending_comments_from_review(comments)
	local result = {}
	for _, c in ipairs(comments) do
		local path = c.path
		local line = (not is_null(c.line)) and c.line or c.original_line
		local start_line = (not is_null(c.start_line)) and c.start_line or line
		if path and not is_null(line) then
			local key = path .. ":" .. start_line .. ":" .. line
			result[key] = {
				id = c.id,
				path = path,
				body = c.body,
				line = line,
				side = c.side or "RIGHT",
			}
			if start_line ~= line then
				result[key].start_line = start_line
				result[key].start_side = c.start_side or "RIGHT"
			end
		end
	end
	return result
end

--- Build a review comment object from parsed draft key components.
--- @param path string repo-relative file path
--- @param start_line number start line number
--- @param end_line number end line number
--- @param body string comment body
--- @return table review comment object for GitHub API
function M.build_review_comment_object(path, start_line, end_line, body)
	local comment = {
		path = path,
		body = body,
		line = end_line,
		side = "RIGHT",
	}
	if start_line ~= end_line then
		comment.start_line = start_line
		comment.start_side = "RIGHT"
	end
	return comment
end

--- Build the submit choices offered when saving a new line comment.
--- GitHub rejects single (non-review) comments while the user has a pending
--- review, so only the review choice is returned in that case.
--- @param has_pending_review boolean whether a pending review exists
--- @return table[] choices { label = string, kind = "review"|"single" }
function M.build_submit_choices(has_pending_review)
	local review = { label = "Start a review (pending)", kind = "review" }
	if has_pending_review then
		return { review }
	end
	return { { label = "Add single comment (post now)", kind = "single" }, review }
end

--- Merge pending comments into existing comments for immediate display.
--- Creates synthetic comment objects from pending_comments and combines with existing ones.
--- Used to bridge the gap between sync_pending_review success and fetch_comments completion.
--- @param existing_comments table[] current state.comments array
--- @param pending_comments table<string, table> state.pending_comments map
--- @param pending_review_id number|nil the current pending review ID
--- @param github_user string|nil authenticated GitHub username
--- @return table[] merged_comments
--- @return table<string, table<number, table[]>> merged_comment_map
function M.merge_pending_into_comments(existing_comments, pending_comments, pending_review_id, github_user)
	existing_comments = existing_comments or {}
	if not pending_review_id or not pending_comments or vim.tbl_isempty(pending_comments) then
		return existing_comments, M.build_comment_map(existing_comments)
	end

	-- Filter out existing comments from the same pending review (avoid duplicates)
	local filtered = {}
	for _, c in ipairs(existing_comments) do
		if c.pull_request_review_id ~= pending_review_id then
			table.insert(filtered, c)
		end
	end

	-- Build synthetic comment objects from pending_comments (sorted by key for stable ordering)
	local user_obj = github_user and { login = github_user } or nil
	local now = os.date("!%Y-%m-%dT%H:%M:%SZ")
	local keys = vim.tbl_keys(pending_comments)
	table.sort(keys)
	for _, key in ipairs(keys) do
		local pc = pending_comments[key]
		if pc.path and pc.line then
			local synthetic = {
				path = pc.path,
				body = pc.body,
				line = pc.line,
				side = pc.side or "RIGHT",
				pull_request_review_id = pending_review_id,
				id = pc.id,
				user = user_obj,
				created_at = now,
				updated_at = now,
			}
			if pc.start_line and pc.start_line ~= pc.line then
				synthetic.start_line = pc.start_line
				synthetic.start_side = pc.start_side or "RIGHT"
			end
			table.insert(filtered, synthetic)
		end
	end

	return filtered, M.build_comment_map(filtered)
end

--- Convert pending_comments table to array of review comment objects.
--- @param pending_comments table<string, table> map of key -> comment data
--- @return table[] array of review comment objects
function M.pending_comments_to_array(pending_comments)
	local result = {}
	for _, comment_data in pairs(pending_comments) do
		local entry = {
			path = comment_data.path,
			body = comment_data.body,
			line = comment_data.line,
			side = comment_data.side,
		}
		if comment_data.start_line then
			entry.start_line = comment_data.start_line
			entry.start_side = comment_data.start_side
		end
		table.insert(result, entry)
	end
	return result
end

--- Get the line range for a comment (start_line to line).
--- @param comment table comment object from GitHub API
--- @return number start_line, number end_line
function M.get_comment_line_range(comment)
	local end_line = tonumber(comment.line) or tonumber(comment.original_line) or 1
	local start_line = tonumber(comment.start_line) or end_line
	return start_line, end_line
end

--- Collect the distinct line ranges of the multi-line comments in a list.
--- Single-line comments are skipped: their range is the line the comment is
--- shown on, so marking it adds nothing.
--- @param comments table[] comment objects
--- @return table[] ranges { start_line, end_line } in first-seen order
function M.get_multiline_ranges(comments)
	local ranges = {}
	local seen = {}
	for _, comment in ipairs(comments) do
		local start_line, end_line = M.get_comment_line_range(comment)
		local key = start_line .. ":" .. end_line
		if start_line < end_line and not seen[key] then
			seen[key] = true
			table.insert(ranges, { start_line = start_line, end_line = end_line })
		end
	end
	return ranges
end

--- Get the reply target ID for a comment.
--- GitHub API doesn't allow replying to replies, so we need to find the top-level comment.
--- @param comment_id number the comment ID
--- @param comment_map table the comment map
--- @return number the ID to use for reply (either original or in_reply_to_id)
function M.get_reply_target_id(comment_id, comment_map)
	local found = M.find_comment_by_id(comment_id, comment_map)
	if found and not is_null(found.comment.in_reply_to_id) then
		return found.comment.in_reply_to_id
	end
	return comment_id
end

--- Find the key under which `gh.get_review_threads` indexes the thread of a comment.
--- The threads query returns only each thread's first comment, keyed by its
--- databaseId: normally the root, but the earliest surviving reply when the root
--- was deleted on GitHub. The thread's root (the comment's `in_reply_to_id`, or the
--- comment itself) is tried first, then its replies in `comments` order.
--- @param comment_id number
--- @param comments table[] all review comments
--- @param thread_map table<number, string> { [comment_id] = thread_node_id }
--- @return number|nil key comment id present in thread_map
function M.find_thread_key(comment_id, comments, thread_map)
	local root_id = comment_id
	for _, c in ipairs(comments) do
		if c.id == comment_id then
			if type(c.in_reply_to_id) == "number" then
				root_id = c.in_reply_to_id
			end
			break
		end
	end
	if thread_map[root_id] then
		return root_id
	end
	for _, c in ipairs(comments) do
		if c.in_reply_to_id == root_id and thread_map[c.id] then
			return c.id
		end
	end
	return nil
end

--- Get comments at a specific file and line from a comment map.
--- @param comment_map table<string, table<number, table[]>>
--- @param rel_path string repo-relative file path
--- @param line number line number
--- @return table[] comments
function M.get_comments_at(comment_map, rel_path, line)
	if not comment_map[rel_path] then
		return {}
	end
	return comment_map[rel_path][line] or {}
end

--- Get all line numbers with comments for a file from a comment map.
--- @param comment_map table<string, table<number, table[]>>
--- @param rel_path string repo-relative file path
--- @return number[] sorted line numbers
function M.get_comment_lines(comment_map, rel_path)
	if not comment_map[rel_path] then
		return {}
	end
	local lines = {}
	for line, _ in pairs(comment_map[rel_path]) do
		table.insert(lines, tonumber(line))
	end
	table.sort(lines)
	return lines
end

--- Build sorted Telescope entries from a comment map.
--- @param comment_map table<string, table<number, table[]>>
--- @param repo_root string
--- @param format_date_fn fun(s: string): string
--- @param pending_review_id number|nil pending review ID for labeling
--- @param format_path_fn fun(s: string): string|nil formats repo-relative path for display (nil = identity)
--- @return table[] entries sorted by last_ts descending
function M.build_comment_entries(comment_map, repo_root, format_date_fn, pending_review_id, format_path_fn)
	format_path_fn = format_path_fn or function(p)
		return p
	end
	local entries = {}
	for path, file_lines in pairs(comment_map) do
		for line_key, comments in pairs(file_lines) do
			local line = math.floor(tonumber(line_key) or 1)
			local first = comments[1]
			local last = comments[#comments]
			local is_pending = false
			if pending_review_id then
				for _, c in ipairs(comments) do
					if c.pull_request_review_id == pending_review_id then
						is_pending = true
						break
					end
				end
			end
			local author = first.user and first.user.login or "unknown"
			local last_ts = last.created_at or ""
			local last_date = format_date_fn(last_ts)
			local body_preview = (first.body or ""):gsub("\r?\n", " ")
			local raw = format_path_fn(path)
			local display_path = type(raw) == "string" and raw or path
			local label = is_pending and "[pending]" or ("@" .. author)
			local detail = string.format("%s:%d  %s  %s", display_path, line, label, body_preview)
			table.insert(entries, {
				value = detail,
				ordinal = string.format("%s:%d %s", path, line, first.body or ""),
				filename = repo_root .. "/" .. path,
				lnum = line,
				last_ts = last_ts,
				last_date = last_date,
				detail = detail,
				comments = comments,
				is_pending = is_pending or false,
			})
		end
	end
	table.sort(entries, function(a, b)
		return a.last_ts > b.last_ts
	end)
	return entries
end

--- The key of the review thread a comment belongs to: its root comment's ID,
--- following `in_reply_to_id`. When the root was deleted, the missing parent's ID,
--- so surviving sibling replies stay one thread. Malformed reply cycles stop at
--- the first comment seen twice.
--- @param c table comment
--- @param by_id table<any, table> comment ID -> comment
--- @return any key
local function resolve_thread_key(c, by_id)
	local visited = {}
	while not is_null(c.in_reply_to_id) and not visited[c] do
		visited[c] = true
		local parent = by_id[c.in_reply_to_id]
		if not parent then
			return c.in_reply_to_id
		end
		c = parent
	end
	return not is_null(c.id) and c.id or c
end

--- Build unified entries for comment browser (one per review thread + issue comments).
--- @param comment_map table<string, table<number, table[]>> review comment map
--- @param issue_comments table[] PR-level issue comments
--- @param repo_root string
--- @param format_date_fn fun(s: string): string
--- @param pending_review_id number|nil pending review ID for labeling
--- @param github_user string|nil authenticated user for ownership marking
--- @param all_comments table[]|nil all review comments (outdated roots and unpositioned replies included)
--- @return table[] entries sorted by last_ts descending (newest first)
function M.build_comment_browser_entries(
	comment_map,
	issue_comments,
	repo_root,
	format_date_fn,
	pending_review_id,
	github_user,
	all_comments
)
	local entries = {}

	-- Keep the positional map for inline rendering, but index browser entries by
	-- thread: independent roots may share both their path and ending line.
	local candidates, by_id, locations, included = {}, {}, {}, {}
	local function add(c, path, line)
		local key = not is_null(c.id) and c.id or c
		if not included[key] then
			included[key] = true
			table.insert(candidates, c)
			locations[c] = { path = path, line = line }
		end
		by_id[key] = by_id[key] or c
	end
	for path, file_lines in pairs(comment_map or {}) do
		for line_key, comments in pairs(file_lines) do
			local line = math.floor(tonumber(line_key) or 1)
			for _, c in ipairs(comments) do
				add(c, path, line)
			end
		end
	end
	for _, c in ipairs(all_comments or {}) do
		if not is_null(c.id) then
			by_id[c.id] = by_id[c.id] or c
		end
		if c.is_outdated and not is_null(c.id) then
			local line = type(c.line) == "number" and c.line or nil
			local original_line = type(c.original_line) == "number" and c.original_line or nil
			add(c, type(c.path) == "string" and c.path or nil, line or original_line)
		end
	end

	local groups = {}
	for _, c in ipairs(candidates) do
		local key = resolve_thread_key(c, by_id)
		groups[key] = groups[key] or {}
		table.insert(groups[key], c)
	end
	-- Include replies without a usable position when their thread is visible.
	for _, c in ipairs(all_comments or {}) do
		if not is_null(c.id) and not included[c.id] then
			local group = groups[resolve_thread_key(c, by_id)]
			if group then
				table.insert(group, c)
				included[c.id] = true
			end
		end
	end
	local function older(a, b)
		local at, bt = a.created_at or "", b.created_at or ""
		if at ~= bt then
			return at < bt
		end
		if type(a.id) == "number" and type(b.id) == "number" then
			return a.id < b.id
		end
		return tostring(a.id) < tostring(b.id)
	end
	for key, comments in pairs(groups) do
		table.sort(comments, function(a, b)
			if a.id == key then
				return b.id ~= key
			elseif b.id == key then
				return false
			end
			return older(a, b)
		end)
		local first = comments[1]
		local location = locations[first]
		if not location then
			for _, c in ipairs(comments) do
				if locations[c] then
					location = locations[c]
					break
				end
			end
		end
		location = location or {}
		local path, line = location.path, location.line
		local start_line = type(first.start_line) == "number" and M.get_comment_line_range(first) or nil
		local is_pending, is_outdated, last_ts = false, false, ""
		for _, c in ipairs(comments) do
			is_pending = is_pending or (pending_review_id ~= nil and c.pull_request_review_id == pending_review_id)
			is_outdated = is_outdated or c.is_outdated == true
			if (c.created_at or "") > last_ts then
				last_ts = c.created_at
			end
		end
		local author = type(first.user) == "table" and first.user.login or "unknown"
		table.insert(entries, {
			type = "review",
			path = path,
			line = line,
			start_line = start_line,
			filename = path and (repo_root .. "/" .. path) or nil,
			lnum = line,
			author = author,
			last_ts = last_ts,
			last_date = format_date_fn(last_ts),
			comments = comments,
			is_pending = is_pending,
			is_own = github_user ~= nil and author == github_user,
			is_outdated = is_outdated,
			is_resolved = util.all_comments_resolved(comments),
		})
	end

	-- Issue comment entry (PR-level comments as single entry)
	if issue_comments and #issue_comments > 0 then
		local latest_ts = ""
		for _, comment in ipairs(issue_comments) do
			local ts = comment.created_at or ""
			if ts > latest_ts then
				latest_ts = ts
			end
		end
		table.insert(entries, {
			type = "issue",
			path = nil,
			line = nil,
			filename = nil,
			lnum = nil,
			author = nil,
			last_ts = latest_ts,
			last_date = format_date_fn(latest_ts),
			comments = issue_comments,
			is_pending = false,
			is_own = false,
		})
	end

	table.sort(entries, function(a, b)
		if a.last_ts ~= b.last_ts then
			return a.last_ts > b.last_ts
		end
		return older(a.comments[1], b.comments[1])
	end)
	return entries
end

--- Review states shown in the PR-level conversation even without a body.
--- Only an approval or a change request can be dismissed, so a DISMISSED
--- review is one of those two. COMMENTED is absent: every standalone review
--- comment creates an empty COMMENTED review.
M.STATES_SHOWN_WITHOUT_BODY = { APPROVED = true, CHANGES_REQUESTED = true, DISMISSED = true }

--- Whether a submitted review appears in the PR-level conversation. Pure.
--- @param review table from `pulls/{pr}/reviews`
--- @return boolean
local function should_show_review(review)
	if review.state == "PENDING" then
		return false
	end
	if type(review.body) == "string" and review.body:match("%S") then
		return true
	end
	return M.STATES_SHOWN_WITHOUT_BODY[review.state] == true
end

--- The GraphQL node IDs of the reviews `build_pr_level_comments` shows, in
--- listing order, for looking up their reactions. Pure.
--- @param reviews table[]|nil from `pulls/{pr}/reviews`
--- @return string[]
function M.find_review_node_ids(reviews)
	local ids = {}
	for _, r in ipairs(reviews or {}) do
		if type(r) == "table" and should_show_review(r) and type(r.node_id) == "string" then
			table.insert(ids, r.node_id)
		end
	end
	return ids
end

--- Build the PR-level conversation: issue comments plus the body of every
--- submitted review (Approve / Request changes / Comment summaries, bot
--- "review overview" posts), which GitHub shows as comments in the
--- Conversation tab but serves from `pulls/{pr}/reviews`, not
--- `issues/{pr}/comments`. Pure.
--- Review bodies become issue-comment-shaped objects (`created_at` from
--- `submitted_at`) flagged `is_review_summary = true` with `review_state`, so
--- display code treats them uniformly while edit/delete can skip them (a
--- review body is edited through a different endpoint and cannot be deleted).
--- Reviews in PENDING state (the viewer's own unsubmitted review) are skipped.
--- A review with an empty body is kept only when its state is in
--- `STATES_SHOWN_WITHOUT_BODY` (an Approve without a comment, which GitHub
--- shows as "approved these changes"); an empty COMMENTED review is skipped,
--- since every standalone review comment creates one. Nested fields may be
--- JSON null, so they are type-checked.
--- `review_reactions` (review node ID → REST reactions rollup) gives each
--- review summary its `reactions`, which the reviews listing does not carry.
--- @param issue_comments table[]|nil from `issues/{pr}/comments`
--- @param reviews table[]|nil from `pulls/{pr}/reviews`
--- @param review_reactions table<string, table>|nil
--- @return table[] merged comments, oldest first
function M.build_pr_level_comments(issue_comments, reviews, review_reactions)
	local merged = {}
	for _, c in ipairs(issue_comments or {}) do
		table.insert(merged, c)
	end
	for _, r in ipairs(reviews or {}) do
		if type(r) == "table" and should_show_review(r) then
			table.insert(merged, {
				id = r.id,
				user = type(r.user) == "table" and r.user or nil,
				body = type(r.body) == "string" and r.body or "",
				created_at = type(r.submitted_at) == "string" and r.submitted_at or "",
				review_state = type(r.state) == "string" and r.state or nil,
				-- `#pullrequestreview-<id>` on the PR page, opened by the `o` key
				html_url = type(r.html_url) == "string" and r.html_url or nil,
				-- GraphQL node ID: reactions on a review exist only in GraphQL
				node_id = type(r.node_id) == "string" and r.node_id or nil,
				reactions = type(r.node_id) == "string" and review_reactions and review_reactions[r.node_id] or nil,
				is_review_summary = true,
			})
		end
	end
	-- table.sort is not stable; break timestamp ties by id so the order is
	-- deterministic. ids are numbers (and grow over time), so compare them
	-- numerically: a string comparison would put 1000000000 before 999999999.
	table.sort(merged, function(a, b)
		local ta = type(a.created_at) == "string" and a.created_at or ""
		local tb = type(b.created_at) == "string" and b.created_at or ""
		if ta ~= tb then
			return ta < tb
		end
		if type(a.id) == "number" and type(b.id) == "number" then
			return a.id < b.id
		end
		return tostring(a.id) < tostring(b.id)
	end)
	return merged
end

--- Find the comment the `e`/`d` keys act on: the user's most recent comment in
--- the thread, skipping review summary bodies (see `build_pr_level_comments`),
--- which the comment endpoints cannot edit or delete. Pure.
--- @param comments table[] thread comments, oldest first
--- @param github_user string|nil authenticated login
--- @return table|nil
function M.find_editable_comment(comments, github_user)
	if not github_user then
		return nil
	end
	for i = #(comments or {}), 1, -1 do
		local c = comments[i]
		if not c.is_review_summary and type(c.user) == "table" and c.user.login == github_user then
			return c
		end
	end
	return nil
end

--- Find the GitHub page of a comment (its `html_url`) for the `o` key, or nil
--- and the message explaining why it has none: comments of a local review
--- live only in the worktree, and a comment of the viewer's pending review is
--- not published until the review is submitted. Pure.
--- @param comment table|nil review comment, issue comment or review summary
--- @param pending_review_id number|nil the viewer's pending review
--- @param is_local boolean|nil whether the comment comes from a local review
--- @return string|nil url
--- @return string|nil reason message when url is nil
function M.find_comment_url(comment, pending_review_id, is_local)
	if type(comment) ~= "table" then
		return nil, "No comment under cursor"
	end
	if is_local then
		return nil, "Local review comments are not on GitHub"
	end
	if pending_review_id ~= nil and comment.pull_request_review_id == pending_review_id then
		return nil, "Pending comments are not published on GitHub until the review is submitted"
	end
	if type(comment.html_url) == "string" and comment.html_url ~= "" then
		return comment.html_url
	end
	return nil, "This comment has no GitHub URL"
end

--- Merge local draft descriptors into comment browser entries. Pure.
--- Drafts that target an existing entry (reply/edit by comment id; line/suggest
--- by path:line; issue when a PR-comment entry exists) flag that entry with
--- `has_draft`. Line/suggest drafts match the full range only when it identifies
--- one entry; ambiguous ranges keep their own row. Drafts with no corresponding entry are
--- appended as `type = "draft"` rows. reply/edit drafts whose target is not in
--- the list are skipped (no thread to show). Entries are re-sorted by `last_ts`.
--- @param entries table[] from build_comment_browser_entries
--- @param drafts_list table[] from drafts.list_drafts()
--- @param repo_root string
--- @param format_date_fn fun(s: string): string
--- @return table[] entries (mutated and re-sorted)
function M.merge_draft_entries(entries, drafts_list, repo_root, format_date_fn)
	entries = entries or {}
	if not drafts_list or #drafts_list == 0 then
		return entries
	end

	local by_comment_id = {}
	local by_path_range = {}
	local function range_key(path, first, last)
		return path .. ":" .. first .. ":" .. last
	end
	local issue_entry = nil
	for _, e in ipairs(entries) do
		if e.type == "issue" then
			issue_entry = e
		end
		if e.comments then
			for _, c in ipairs(e.comments) do
				if c.id then
					by_comment_id[c.id] = e
				end
			end
		end
		if e.path and type(e.line) == "number" then
			local key = range_key(e.path, e.start_line or e.line, e.line)
			-- A new-comment draft identifies a range, not a thread. Keep a separate
			-- draft row when several threads share that range instead of picking one.
			if by_path_range[key] == nil then
				by_path_range[key] = e
			else
				by_path_range[key] = false
			end
		end
	end

	for _, d in ipairs(drafts_list) do
		local matched
		if d.kind == "reply" or d.kind == "edit" then
			matched = d.comment_id and by_comment_id[d.comment_id]
		elseif d.kind == "issue" then
			matched = issue_entry
		elseif (d.kind == "line" or d.kind == "suggest") and d.path and d.start_line then
			matched = by_path_range[range_key(d.path, d.start_line, d.end_line or d.start_line)]
		end

		if matched then
			matched.has_draft = true
		elseif d.kind == "line" or d.kind == "suggest" or d.kind == "issue" then
			local entry = {
				type = "draft",
				kind = d.kind,
				last_ts = d.saved_at or "",
				last_date = format_date_fn(d.saved_at or ""),
				body = d.body,
				has_draft = true,
			}
			if d.kind == "line" or d.kind == "suggest" then
				entry.path = d.path
				entry.line = d.start_line
				entry.lnum = d.start_line
				entry.filename = d.path and (repo_root .. "/" .. d.path) or nil
			end
			table.insert(entries, entry)
		end
	end

	table.sort(entries, function(a, b)
		return (a.last_ts or "") > (b.last_ts or "")
	end)
	return entries
end

--- Check if a comment is outdated (line is nil/vim.NIL but original_line exists).
--- @param comment table comment object from GitHub API
--- @return boolean
function M.is_outdated_comment(comment)
	return is_null(comment.line) and not is_null(comment.original_line)
end

--- Build review thread counts per file from the comments array and pending_comments.
--- A thread (a root comment and its replies, grouped like the comment browser) counts
--- once whatever its number of replies. Pending comments are excluded from the
--- submitted count to avoid double-counting, since sync.lua merges pending review
--- comments into state.comments; each pending comment starts its own thread, since
--- replies are posted at once rather than added to the pending review.
--- @param comments table[]|nil flat array of comment objects
--- @param pending_comments table<string, table>|nil pending comments (key = "path:start:end")
--- @return table<string, { submitted: number, pending: number, outdated: number }> path -> thread counts
---   (`outdated`: submitted threads with an outdated comment)
function M.build_file_comment_counts(comments, pending_comments)
	local counts = {}
	local function counts_of(path)
		if not counts[path] then
			counts[path] = { submitted = 0, pending = 0, outdated = 0 }
		end
		return counts[path]
	end

	-- Build a set of pending comment IDs to exclude from submitted count
	local pending_ids = {}
	for _, v in pairs(pending_comments or {}) do
		if type(v) == "table" and v.id then
			pending_ids[v.id] = true
		end
	end

	local by_id = {}
	for _, c in ipairs(comments or {}) do
		if not is_null(c.id) then
			by_id[c.id] = by_id[c.id] or c
		end
	end

	-- Count each submitted thread once, under the path of its first comment seen.
	local threads = {}
	for _, c in ipairs(comments or {}) do
		local key = resolve_thread_key(c, by_id)
		if not pending_ids[key] and not (c.id and pending_ids[c.id]) then
			local thread = threads[key]
			if not thread and type(c.path) == "string" then
				thread = { path = c.path }
				threads[key] = thread
				counts_of(c.path).submitted = counts_of(c.path).submitted + 1
			end
			if thread and not thread.outdated and M.is_outdated_comment(c) then
				thread.outdated = true
				counts_of(thread.path).outdated = counts_of(thread.path).outdated + 1
			end
		end
	end

	-- Count pending comments (key format: "path:start_line:end_line")
	for key, _ in pairs(pending_comments or {}) do
		-- Parse path from key using pattern matching for last two :number:number
		local path = key:match("^(.+):%d+:%d+$")
		if path then
			counts_of(path).pending = counts_of(path).pending + 1
		end
	end

	return counts
end

return M
