local M = {}
local config = require("fude.config")
local diff = require("fude.diff")

local opening = false

--- Create the read-only scratch buffer holding the base version of a file.
--- @param lines string[] base content
--- @param filetype string|nil filetype of the source buffer
--- @param base_path string repo-relative path the content was read from
--- @return number buf
local function create_base_buffer(lines, filetype, base_path)
	local buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	vim.bo[buf].readonly = true
	vim.bo[buf].buftype = "nofile"
	vim.bo[buf].bufhidden = "wipe"
	if filetype and filetype ~= "" then
		vim.bo[buf].filetype = filetype
	end
	pcall(vim.api.nvim_buf_set_name, buf, "[base] " .. base_path)
	return buf
end

--- Register the autocmds that keep the preview following the source window.
--- @param state table config.state the preview was opened for
local function setup_preview_autocmds(state)
	local preview_augroup = vim.api.nvim_create_augroup("FudePreview", { clear = true })

	vim.api.nvim_create_autocmd("BufEnter", {
		group = preview_augroup,
		callback = function()
			vim.schedule(function()
				M.on_buf_enter()
			end)
		end,
		desc = "fude.nvim: Update diff preview",
	})

	vim.api.nvim_create_autocmd("WinClosed", {
		group = preview_augroup,
		callback = function(args)
			local closed_win = tonumber(args.match)
			if closed_win == state.source_win then
				M.close_preview()
			end
		end,
		desc = "fude.nvim: Clean up preview on source close",
	})
end

--- Find why a `diff_provider` option cannot be used.
--- @param provider any value of config.opts.diff_provider
--- @return string|nil err nil when it has the open and close functions fude calls
function M.find_diff_provider_error(provider)
	if type(provider) ~= "table" then
		return "diff_provider must be a table"
	end
	if type(provider.open) ~= "function" or type(provider.close) ~= "function" then
		return "diff_provider needs open and close functions"
	end
	return nil
end

--- Find why the view a provider's open() returned cannot be used.
--- The preview_win and source_win fields must be two different valid windows:
--- fude stores them as state.preview_win / state.source_win, which the rest of
--- the plugin uses to tell the preview from the file being reviewed.
--- @param view any value returned by diff_provider.open
--- @param is_valid_win fun(win: any): boolean window validity check
--- @return string|nil err nil when the view is usable
function M.find_provider_view_error(view, is_valid_win)
	if type(view) ~= "table" then
		return "open() did not return a table"
	end
	for _, key in ipairs({ "preview_win", "source_win" }) do
		if type(view[key]) ~= "number" or not is_valid_win(view[key]) then
			return "open() returned no valid " .. key
		end
	end
	if view.preview_win == view.source_win then
		return "open() returned the same window as preview_win and source_win"
	end
	return nil
end

--- Open the diff view through config.opts.diff_provider.
--- @param provider any config.opts.diff_provider
--- @param ctx table { source_win, source_buf, base_buf, base_path, rel_path, base_label, filetype }
--- @return table|nil view when the provider opened a usable view; nil after a WARN
local function open_with_provider(provider, ctx)
	local provider_err = M.find_diff_provider_error(provider)
	if provider_err then
		vim.notify("fude.nvim: " .. provider_err .. "; using the built-in diff", vim.log.levels.WARN)
		return nil
	end
	local called, result = pcall(provider.open, ctx)
	local view_err
	if called then
		view_err = M.find_provider_view_error(result, vim.api.nvim_win_is_valid)
	else
		view_err = tostring(result)
	end
	if view_err then
		-- Let the provider clean up whatever it opened before the fallback.
		if called and type(result) == "table" then
			pcall(provider.close, result)
		end
		vim.notify(
			"fude.nvim: diff_provider.open failed (" .. view_err .. "); using the built-in diff",
			vim.log.levels.WARN
		)
		return nil
	end
	return result
end

--- Open a preview window showing the base branch version of the current file.
--- @param source_win number window handle of the file being viewed
function M.open_preview(source_win)
	local state = config.state
	if not state.active or opening then
		return
	end

	opening = true

	local source_buf = vim.api.nvim_win_get_buf(source_win)

	-- Only regular file buffers can be diffed against the base. Without this
	-- guard, running :FudeReviewDiff from a nofile window (e.g. the side
	-- panel) would vsplit that window and wedge state.source_win to it —
	-- to_repo_relative can't reject its name ("[fude] Panel" resolves to a
	-- repo-relative path when cwd is inside the repo).
	if vim.bo[source_buf].buftype ~= "" then
		opening = false
		return
	end

	local filepath = vim.api.nvim_buf_get_name(source_buf)
	-- Local review: path and `git show` are relative to the session's worktree
	-- root, like extmarks, tracker and gitsigns — a `:cd` out of the worktree
	-- must not leave the preview closed after a scope switch.
	local local_session = state.review_mode == "local" and state.local_session or nil
	local rel_path = require("fude.local.session").relative_path(filepath)

	if not rel_path then
		M.close_preview()
		opening = false
		return
	end

	local base_ref, base_label = M.find_base_ref(state, local_session)

	-- Renamed files: the base content lives under the old path. Fall
	-- back to the new path when the old one is missing at base_ref (only the
	-- fallback to the base branch tip, used without a merge-base, can have
	-- dropped the old file).
	local cwd = local_session and local_session.worktree_root or nil
	local base_path = M.find_base_path(rel_path, state.changed_files)
	local content, _ = diff.get_base_content(base_ref, base_path, cwd)
	if not content and base_path ~= rel_path then
		base_path = rel_path
		content, _ = diff.get_base_content(base_ref, base_path, cwd)
	end
	local source_view = vim.api.nvim_win_call(source_win, vim.fn.winsaveview)
	local source_foldenable = vim.wo[source_win].foldenable
	local source_foldlevel = vim.wo[source_win].foldlevel

	M.close_preview()

	if not content then
		content = "-- [fude.nvim] New file: does not exist in " .. (base_label or "?")
	end

	if content:sub(-1) == "\n" then
		content = content:sub(1, -2)
	end
	local lines = vim.split(content, "\n", { trimempty = false })
	local ft = vim.bo[source_buf].filetype
	local preview_buf = create_base_buffer(lines, ft, base_path)

	local provider = config.opts.diff_provider
	if provider ~= nil then
		local view = open_with_provider(provider, {
			source_win = source_win,
			source_buf = source_buf,
			base_buf = preview_buf,
			base_path = base_path,
			rel_path = rel_path,
			base_label = base_label,
			filetype = ft,
		})
		if view then
			state.preview_win = view.preview_win
			state.preview_buf = preview_buf
			state.preview_source_buf = source_buf
			state.source_win = view.source_win
			state.preview_view = { provider = provider, view = view }
			-- Same contract as the built-in view: focus ends on the source window
			-- (refresh_preview and files.open_file rely on it).
			vim.cmd("noautocmd call nvim_set_current_win(" .. view.source_win .. ")")
			setup_preview_autocmds(state)
			opening = false
			return
		end
		-- The provider failed: fall back to the built-in view below. It may have
		-- wiped or shown the base buffer, so build a fresh one.
		-- win_findbuf, not bufwinid: the provider may have shown it in another tabpage.
		if not vim.api.nvim_buf_is_valid(preview_buf) or #vim.fn.win_findbuf(preview_buf) > 0 then
			preview_buf = create_base_buffer(lines, ft, base_path)
		end
	end

	-- Use noautocmd to prevent BufEnter cascades
	vim.cmd("noautocmd call nvim_set_current_win(" .. source_win .. ")")
	vim.cmd("noautocmd vsplit")
	local preview_win = vim.api.nvim_get_current_win()
	vim.api.nvim_win_set_buf(preview_win, preview_buf)

	vim.wo[preview_win].number = true
	vim.wo[preview_win].relativenumber = false
	vim.wo[preview_win].signcolumn = "no"
	vim.wo[preview_win].winfixwidth = true

	state.preview_win = preview_win
	state.preview_buf = preview_buf
	state.preview_source_buf = source_buf
	state.source_win = source_win

	-- Enable diff mode on both windows
	vim.cmd("noautocmd call nvim_set_current_win(" .. preview_win .. ")")
	vim.cmd("diffthis")
	if config.opts.diff_filler_char then
		vim.wo[preview_win].fillchars = "diff:" .. config.opts.diff_filler_char
	end
	vim.cmd("noautocmd call nvim_set_current_win(" .. source_win .. ")")
	vim.cmd("diffthis")
	if config.opts.diff_filler_char then
		vim.wo[source_win].fillchars = "diff:" .. config.opts.diff_filler_char
	end
	-- Split changes and diff setup can move the source view. Calculate
	-- folds/filler before restoring it, including for queued BufEnter.
	vim.cmd("diffupdate")
	vim.wo[source_win].foldenable = source_foldenable
	vim.wo[source_win].foldlevel = source_foldlevel
	vim.fn.winrestview(source_view)

	setup_preview_autocmds(state)

	opening = false
end

--- Resolve the ref the base pane reads, and how to name it to the user.
--- No scope reads the base branch tip while a merge-base is known, so commits
--- that land on the base branch after the PR branched off never show up as
--- changes:
--- - local review: the scope's content ref (merge-base, upstream, HEAD, ...)
--- - commit scope: the commit's parent
--- - full PR scope: the merge-base with the base branch, as GitHub's PR diff
---   and gitsigns do; the base branch tip only when no merge-base is known
--- @param state table review state (base_ref, merge_base_sha, scope, scope_commit_sha)
--- @param local_session table|nil active local review session
--- @return string|nil ref ref for `git show`
--- @return string|nil label ref description for messages
function M.find_base_ref(state, local_session)
	if local_session and local_session.content_ref then
		return local_session.content_ref, local_session.content_ref
	end
	if state.scope == "commit" and state.scope_commit_sha then
		local ref = state.scope_commit_sha .. "^"
		return ref, ref
	end
	if state.merge_base_sha then
		return state.merge_base_sha,
			string.format("%s (merge-base %s)", state.base_ref or "?", state.merge_base_sha:sub(1, 7))
	end
	return state.base_ref, state.base_ref
end

--- Resolve the path to read the base content from: the old path for a
--- renamed/copied file, the given path otherwise.
--- @param rel_path string repo-relative path of the file being viewed
--- @param changed_files table[]|nil changed files list
--- @return string
function M.find_base_path(rel_path, changed_files)
	for _, f in ipairs(changed_files or {}) do
		if f.path == rel_path and type(f.previous_path) == "string" and f.previous_path ~= "" then
			return f.previous_path
		end
	end
	return rel_path
end

--- Close the preview window and clean up diff mode.
function M.close_preview()
	local state = config.state

	pcall(vim.api.nvim_del_augroup_by_name, "FudePreview")

	local provided = state.preview_view
	if provided then
		-- Close through the provider that opened the view, even if the option has
		-- changed since, so a view is never left open.
		state.preview_view = nil
		local ok, err = pcall(provided.provider.close, provided.view)
		if not ok then
			vim.notify("fude.nvim: diff_provider.close failed: " .. tostring(err), vim.log.levels.WARN)
		end
	else
		-- diffoff! resets diff mode for all windows in the current tab
		vim.cmd("diffoff!")

		if state.preview_win and vim.api.nvim_win_is_valid(state.preview_win) then
			vim.cmd("noautocmd call nvim_win_close(" .. state.preview_win .. ", v:true)")
		end
	end

	state.preview_win = nil
	state.preview_buf = nil
	state.preview_source_buf = nil
end

--- Determine whether the preview should be opened for the given context.
--- @param active boolean whether review mode is active
--- @param is_opening boolean whether a preview is currently being opened
--- @param win number current window handle
--- @param preview_win number|nil handle of the existing preview window
--- @param buftype string buffer type of the current buffer
--- @param filepath string file path of the current buffer
--- @return boolean
function M.should_open_preview(active, is_opening, win, preview_win, buftype, filepath)
	if not active or is_opening then
		return false
	end
	if win == preview_win then
		return false
	end
	if buftype ~= "" then
		return false
	end
	if filepath == "" then
		return false
	end
	return true
end

--- Determine whether the existing preview already shows the given source window/buffer.
--- Used to skip rebuilding the preview on BufEnter for the same file: rebuilding runs
--- `diffoff!`/`diffthis`, which resets fold state (`foldenable`/`foldlevel`) and the
--- preview window's options, discarding the user's changes.
--- @param preview_win number|nil handle of the existing preview window
--- @param preview_win_valid boolean whether preview_win is a valid window
--- @param source_win number|nil window the preview was opened for
--- @param preview_source_buf number|nil buffer the preview was opened for
--- @param win number current window handle
--- @param buf number current buffer handle
--- @return boolean
function M.is_preview_current(preview_win, preview_win_valid, source_win, preview_source_buf, win, buf)
	if not preview_win or not preview_win_valid then
		return false
	end
	if source_win ~= win then
		return false
	end
	if preview_source_buf == nil or preview_source_buf ~= buf then
		return false
	end
	return true
end

--- BufEnter handler: update the preview for the newly entered buffer.
function M.on_buf_enter()
	local state = config.state
	local win = vim.api.nvim_get_current_win()
	local buf = vim.api.nvim_get_current_buf()
	if
		not M.should_open_preview(
			state.active,
			opening,
			win,
			state.preview_win,
			vim.bo[buf].buftype,
			vim.api.nvim_buf_get_name(buf)
		)
	then
		return
	end
	local preview_valid = state.preview_win ~= nil and vim.api.nvim_win_is_valid(state.preview_win)
	if M.is_preview_current(state.preview_win, preview_valid, state.source_win, state.preview_source_buf, win, buf) then
		return
	end
	M.open_preview(win)
end

return M
