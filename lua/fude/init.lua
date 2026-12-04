local M = {}
local config = require("fude.config")

--- Setup the plugin with user options.
--- @param opts table|nil user configuration
function M.setup(opts)
	config.setup(opts)
end

-- Forward declaration for start_reload_timer (defined after M.reload)
local start_reload_timer

--- Stop the auto-reload timer if running.
local function stop_reload_timer()
	local timer = config.state.reload_timer
	if timer then
		timer:stop()
		timer:close()
		config.state.reload_timer = nil
	end
end

--- Apply gitsigns base for a specific buffer.
--- The full PR scope uses merge_base_sha for every file (base_ref without it).
--- @param bufnr number|nil buffer number (defaults to current buffer)
function M.apply_gitsigns_base_for_buffer(bufnr)
	local state = config.state
	if not state.active then
		return
	end

	-- Skip if gitsigns is temporarily reset to HEAD
	if state.gitsigns_reset then
		return
	end

	local has_gitsigns, gitsigns = pcall(require, "gitsigns")
	if not has_gitsigns then
		return
	end

	bufnr = bufnr or vim.api.nvim_get_current_buf()
	if not vim.api.nvim_buf_is_valid(bufnr) then
		return
	end

	-- Local review: relative to the session's worktree root, like extmarks and
	-- the tracker — a `:cd` out of the worktree must not leave gitsigns on its
	-- HEAD base for every buffer.
	local rel_path = require("fude.local.session").relative_path(vim.api.nvim_buf_get_name(bufnr))
	if not rel_path then
		return
	end

	-- Determine the base ref to use
	local base_ref
	if state.review_mode == "local" then
		-- Local review: every scope resolves to one SHA (merge-base, upstream,
		-- HEAD, <sha>^ or the empty tree) kept in merge_base_sha, and added files
		-- must diff against it too — `base_ref` is the base *branch*, which may
		-- hold a same-named file (or be nil), so it would show the wrong hunks.
		base_ref = state.merge_base_sha
	elseif state.scope == "commit" and state.scope_commit_sha then
		-- Commit scope: all files use commit^ as base
		base_ref = state.scope_commit_sha .. "^"
	else
		-- Full PR scope: the merge-base, also for files the PR adds. GitHub
		-- reports a file as added against the merge-base, so it is absent
		-- there, while the base branch tip may hold it (a merged PR, or the
		-- same path added on the base branch later).
		base_ref = state.merge_base_sha or state.base_ref
	end

	if not base_ref then
		return
	end

	-- gitsigns.change_base(base, false) only works on current buffer
	-- Use nvim_buf_call to run in the context of the target buffer
	vim.api.nvim_buf_call(bufnr, function()
		gitsigns.change_base(base_ref, false)
	end)
end

--- Pick the commit the PR branched off from two merge-base candidates.
--- `from_base_sha` (merge-base with GitHub's `base.sha`, frozen at merge time
--- once the PR is merged) survives a merged PR, while `from_base_ref`
--- (merge-base with the local/remote base branch) is fresher when GitHub's
--- `base.sha` lags behind a base branch merged into the PR. The later of
--- the two wins, except that `from_base_ref` equal to HEAD means the base
--- branch already contains the PR (merged with a merge commit), where it
--- would empty every diff.
--- @param from_base_sha string|nil merge-base of HEAD and base.sha
--- @param from_base_ref string|nil merge-base of HEAD and the base branch
--- @param head_sha string|nil HEAD commit
--- @param is_ancestor fun(ancestor: string, descendant: string): boolean
--- @return string|nil merge-base
function M.find_fork_point(from_base_sha, from_base_ref, head_sha, is_ancestor)
	if not from_base_sha then
		return from_base_ref
	end
	if not from_base_ref or from_base_ref == head_sha then
		return from_base_sha
	end
	if is_ancestor(from_base_sha, from_base_ref) then
		return from_base_ref
	end
	return from_base_sha
end

--- Compute and cache the merge-base of HEAD and the PR's base, from both
--- `state.base_sha` and the base branch (see `find_fork_point`). A base
--- commit that is not available locally (not fetched yet) leaves only the
--- base branch.
--- @param base_ref string base branch name
function M.compute_merge_base(base_ref)
	local state = config.state
	if state.merge_base_sha then
		return
	end

	local diff_mod = require("fude.diff")
	local from_base_sha = state.base_sha and diff_mod.get_merge_base(state.base_sha) or nil
	local from_base_ref = diff_mod.get_merge_base(base_ref)
	local head_sha = (from_base_sha and from_base_ref) and diff_mod.get_head_sha() or nil
	local merge_base = M.find_fork_point(from_base_sha, from_base_ref, head_sha, diff_mod.is_ancestor)
	if merge_base then
		state.merge_base_sha = merge_base
	end
end

--- Update gitsigns base to merge-base of the given ref.
--- Computes merge-base if not already cached in state.merge_base_sha.
--- Falls back to base_ref if merge-base computation fails.
--- @param base_ref string base branch name
function M.update_gitsigns_base(base_ref)
	local has_gitsigns, gitsigns = pcall(require, "gitsigns")
	if not has_gitsigns then
		return
	end

	local state = config.state
	M.compute_merge_base(base_ref)
	if state.merge_base_sha then
		gitsigns.change_base(state.merge_base_sha, true)
	else
		-- Fallback: if merge-base fails, use base_ref directly
		gitsigns.change_base(base_ref, true)
	end
end

--- Start review mode for the current branch's PR.
function M.start()
	local state = config.state
	if state.active then
		vim.notify("fude.nvim: Already active", vim.log.levels.WARN)
		return
	end
	if require("fude.stack").refuse_while_switching() then
		return
	end

	local diff_mod = require("fude.diff")
	local repo_root = diff_mod.get_repo_root()
	if not repo_root then
		vim.notify("fude.nvim: Not in a git repository", vim.log.levels.ERROR)
		return
	end

	local gh_mod = require("fude.gh")
	vim.notify("fude.nvim: Detecting PR...", vim.log.levels.INFO)

	-- The PR lookup also asks for the overview's body fields, so the overview
	-- data is complete at the same time the PR is known (no second gh pr view)
	gh_mod.get_pr_info(function(err, pr_info, has_overview)
		if err then
			vim.notify("fude.nvim: No PR found for current branch. " .. (err or ""), vim.log.levels.ERROR)
			return
		end

		state.active = true
		state.review_mode = "github"
		state.pr_number = pr_info.number
		state.base_ref = pr_info.baseRefName
		state.base_sha = type(pr_info.baseRefOid) == "string" and pr_info.baseRefOid ~= "" and pr_info.baseRefOid or nil
		state.head_ref = pr_info.headRefName
		state.pr_url = pr_info.url
		-- Captured before the PR lookup: a :cd during it must not move the review.
		state.repo_root = repo_root
		state.pr_title = type(pr_info.title) == "string" and pr_info.title or nil

		if pr_info.state and pr_info.state:upper() == "MERGED" then
			vim.notify("fude.nvim: This PR has already been merged", vim.log.levels.WARN)
		end

		vim.notify(
			string.format("fude.nvim: PR #%d (%s <- %s)", state.pr_number, state.base_ref, state.head_ref),
			vim.log.levels.INFO
		)

		-- Save original HEAD ref (branch name) and SHA for scope restoration
		-- Prefer restoring by branch name to avoid leaving the user in detached HEAD
		local head_sha, _ = gh_mod.get_head_sha()
		state.original_head_sha = head_sha

		local ref_result = vim.system({ "git", "symbolic-ref", "--quiet", "--short", "HEAD" }, { text = true }):wait()
		if ref_result.code == 0 and ref_result.stdout and vim.trim(ref_result.stdout) ~= "" then
			state.original_head_ref = vim.trim(ref_result.stdout)
		end

		-- Detect detached HEAD: start with commit scope automatically
		local started_detached = state.original_head_ref == nil

		-- Fetch the :FudeReviewOverview data in the background, alongside the
		-- review data below, so the overview opens at once (silent on failure).
		-- The body usually came with the PR lookup; on_overview_ready runs as
		-- soon as it is cached, after the rest of this setup (scheduled).
		require("fude.overview").prefetch({
			pr_info = has_overview and pr_info or nil,
			on_ready = function()
				vim.schedule(function()
					local hook = config.opts.on_overview_ready
					if not hook or not (config.state.active and config.state == state) then
						return
					end
					local ok, hook_err = pcall(hook, { pr_number = state.pr_number, pr_url = state.pr_url })
					if not ok then
						vim.notify("fude.nvim: on_overview_ready error: " .. tostring(hook_err), vim.log.levels.ERROR)
					end
				end)
			end,
		})

		-- Completion barrier: fire on_review_start after all async fetches complete
		-- 4 async fetches: files, get_pr_commits, get_pr_viewed_files, get_authenticated_user.
		-- The review comments load alongside but outside the barrier (below), so
		-- on_review_start — and an overview it opens — does not wait for them.
		local remaining = 4
		local function on_ready()
			remaining = remaining - 1
			if remaining > 0 then
				return
			end
			-- Guard: session may have been stopped or replaced while fetches were in flight
			-- NOTE: `state` is the table captured at M.start() time. If `config.reset_state()`
			-- has been called (e.g. via M.stop()), `config.state` will point to a different
			-- table, so we must ensure both "active" and "same state table" to treat this as
			-- the same session.
			if not (config.state.active and config.state == state) then
				return
			end
			-- Set commit scope if started in detached HEAD
			if started_detached and state.original_head_sha then
				state.scope = "commit"
				state.scope_commit_sha = state.original_head_sha
				state.scope_commit_index = require("fude.scope").find_commit_index(state.pr_commits, state.original_head_sha)
			end
			if config.opts.on_review_start then
				local ok, cb_err = pcall(config.opts.on_review_start, {
					pr_number = state.pr_number,
					base_ref = state.base_ref,
					head_ref = state.head_ref,
					pr_url = state.pr_url,
				})
				if not ok then
					vim.notify("fude.nvim: on_review_start error: " .. tostring(cb_err), vim.log.levels.ERROR)
				end
			end
			-- Start auto-reload timer after all initial data is loaded
			start_reload_timer()
		end

		-- Fetch changed files: commit-specific when detached, PR-wide otherwise
		if started_detached and state.original_head_sha then
			gh_mod.get_commit_files(state.original_head_sha, function(files_err, files)
				if not files_err and files then
					state.changed_files = gh_mod.build_changed_files(files)
				end
				on_ready()
			end)
		else
			gh_mod.get_pr_files(state.pr_number, function(files_err, files)
				if not files_err and files then
					state.changed_files = gh_mod.build_changed_files(files)
				end
				on_ready()
			end)
		end

		-- Fetch PR commits for scope selection
		gh_mod.get_pr_commits(state.pr_number, function(commits_err, commits)
			if not commits_err and commits then
				state.pr_commits = commits
			end
			on_ready()
		end)

		-- Fetch viewed file states
		gh_mod.get_pr_viewed_files(state.pr_number, function(viewed_err, viewed_map, pr_node_id)
			if not viewed_err and viewed_map then
				state.viewed_files = viewed_map
				state.pr_node_id = pr_node_id
			end
			on_ready()
		end, require("fude.drafts").repo_slug(state.pr_url))

		-- Apply diffopt settings
		if config.opts.diffopt then
			state.original_diffopt = vim.o.diffopt
			for _, opt in ipairs(config.opts.diffopt) do
				vim.opt.diffopt:append(opt)
			end
		end

		-- Switch gitsigns base: commit parent when detached
		-- For full PR scope, we DON'T set global base here.
		-- Instead, we compute merge_base_sha and apply it per-buffer via GitSignsUpdate.
		-- This allows new files (which don't exist at merge_base) to work with gitsigns.
		if started_detached and state.original_head_sha then
			local has_gitsigns, gitsigns = pcall(require, "gitsigns")
			if has_gitsigns then
				gitsigns.change_base(state.original_head_sha .. "^", true)
			end
		else
			-- Only compute merge_base_sha, don't set global base
			M.compute_merge_base(state.base_ref)
		end

		-- Fetch authenticated user for ownership checks
		gh_mod.get_authenticated_user(function(user_err, login)
			if not user_err and login then
				state.github_user = login
			end
			on_ready()
		end)

		-- Comments are drawn when they arrive (load_comments refreshes the
		-- extmarks); the side panel's per-file counts are re-rendered then.
		require("fude.comments").load_comments(function()
			if config.state.active and config.state == state then
				require("fude.ui.sidepanel").refresh()
			end
		end)

		M.setup_review_autocmds(state)
	end, { with_overview = true })
end

--- Create the review-mode augroup and shared autocmds (extmark refresh,
--- per-buffer gitsigns base, keymaps, inline hints). Shared by the GitHub
--- review flow (`M.start`) and the local review flow (`fude.local.session`).
--- @param state table the session's `config.state` table (stored for teardown)
function M.setup_review_autocmds(state)
	state.augroup = vim.api.nvim_create_augroup("Fude", { clear = true })

	vim.api.nvim_create_autocmd("BufLeave", {
		group = state.augroup,
		callback = function(ev)
			require("fude.files").save_view(ev.buf)
		end,
		desc = "fude.nvim: Remember source file position",
	})

	vim.api.nvim_create_autocmd("BufEnter", {
		group = state.augroup,
		callback = function(ev)
			local entered_buf = ev.buf
			vim.schedule(function()
				require("fude.ui").refresh_extmarks()
				M.setup_buf_keymaps()
				local panel = config.state.sidepanel
				if panel and panel.win and vim.api.nvim_win_is_valid(panel.win) then
					if entered_buf ~= panel.buf then
						require("fude.ui.sidepanel").follow_current_file()
					end
				end
			end)
		end,
		desc = "fude.nvim: Update extmarks, keymaps, and sidepanel marker",
	})

	-- Apply gitsigns base per-buffer after gitsigns attaches
	-- New files use base_ref, existing files use merge_base_sha
	vim.api.nvim_create_autocmd("User", {
		group = state.augroup,
		pattern = "GitSignsUpdate",
		callback = function(ev)
			local bufnr = ev.buf
			vim.schedule(function()
				M.apply_gitsigns_base_for_buffer(bufnr)
			end)
		end,
		desc = "fude.nvim: Apply gitsigns base per-buffer",
	})

	-- Apply gitsigns base to current buffer immediately (in case gitsigns already attached)
	vim.schedule(function()
		M.apply_gitsigns_base_for_buffer()
	end)

	vim.api.nvim_create_autocmd("WinResized", {
		group = state.augroup,
		callback = function()
			vim.schedule(function()
				require("fude.ui").refresh_extmarks()
			end)
		end,
		desc = "fude.nvim: Update extmarks on window resize",
	})

	-- Set keymaps on the current buffer immediately
	M.setup_buf_keymaps()

	-- Setup hint autocmd for comment lines (shows available actions)
	require("fude.ui").setup_inline_hint_autocmd()
end

--- Buffer-local mappings fude installs during review mode, keyed by their
--- `config.opts.keymaps` entry. Each `run` is a single function object reused for
--- every buffer, so teardown can recognize fude's own mappings by identity.
local BUF_KEYMAPS = {
	{
		opt = "next_comment",
		desc = "Review: Next comment",
		run = function()
			require("fude.comments").next_comment()
		end,
	},
	{
		opt = "prev_comment",
		desc = "Review: Prev comment",
		run = function()
			require("fude.comments").prev_comment()
		end,
	},
	{
		opt = "next_comment_across_files",
		desc = "Review: Next comment across files",
		run = function()
			require("fude.comments").next_comment_across_files()
		end,
	},
	{
		opt = "prev_comment_across_files",
		desc = "Review: Prev comment across files",
		run = function()
			require("fude.comments").prev_comment_across_files()
		end,
	},
	{
		opt = "next_unviewed_file",
		desc = "Review: Next unviewed file",
		run = function()
			require("fude.files").next_unviewed_file()
		end,
	},
	{
		opt = "prev_unviewed_file",
		desc = "Review: Prev unviewed file",
		run = function()
			require("fude.files").prev_unviewed_file()
		end,
	},
}

local FUDE_KEYMAP_CALLBACKS = {}
for _, spec in ipairs(BUF_KEYMAPS) do
	FUDE_KEYMAP_CALLBACKS[spec.run] = true
end

--- Set buffer-local keymaps for the current buffer during review mode.
function M.setup_buf_keymaps()
	local buf = vim.api.nvim_get_current_buf()
	if vim.bo[buf].buftype ~= "" then
		return
	end
	local km = config.opts.keymaps
	for _, spec in ipairs(BUF_KEYMAPS) do
		local lhs = km[spec.opt]
		if lhs then
			vim.keymap.set("n", lhs, spec.run, { buffer = buf, desc = spec.desc })
		end
	end
end

--- Remove buffer-local review keymaps from all loaded buffers. A mapping is deleted
--- only when its callback is one of the `BUF_KEYMAPS` functions, which identifies
--- fude's own mappings exactly: deleting by configured lhs would also drop a same-key
--- mapping owned by an ftplugin in a buffer review mode never entered (`]F`/`[F` sit
--- in a crowded bracket namespace), and matching on `desc` would still collide with
--- anyone using the same description text.
function M.clear_buf_keymaps()
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(buf) then
			for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
				if map.callback and FUDE_KEYMAP_CALLBACKS[map.callback] then
					pcall(vim.keymap.del, "n", map.lhs, { buffer = buf })
				end
			end
		end
	end
end

--- Toggle diff preview window.
function M.toggle_diff()
	if not config.state.active then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end
	local preview = require("fude.preview")
	if config.state.preview_win and vim.api.nvim_win_is_valid(config.state.preview_win) then
		preview.close_preview()
	else
		preview.open_preview(vim.api.nvim_get_current_win())
	end
end

--- Stop review mode and clean up.
function M.stop()
	local state = config.state
	if not state.active then
		vim.notify("fude.nvim: Not active", vim.log.levels.INFO)
		return
	end

	-- Local review sessions have their own teardown (no PR / checkout handling)
	if state.review_mode == "local" then
		require("fude.local.session").stop()
		return
	end

	-- Stop auto-reload timer
	stop_reload_timer()

	if state.augroup then
		vim.api.nvim_del_augroup_by_id(state.augroup)
	end

	require("fude.ui.sidepanel").close()
	require("fude.all_diffs").close()
	require("fude.preview").close_preview()
	require("fude.ui").clear_all_extmarks()
	require("fude.ui").teardown_inline_hint_autocmd()
	M.clear_buf_keymaps()

	-- Restore original HEAD if in commit scope. An in-flight commit switch has
	-- already checked out its commit while state.scope is still the previous
	-- value, so it needs the same restore; cancel it so its gh callback cannot
	-- act after the session ends.
	local scope_mod = require("fude.scope")
	local pending_commit_checkout = scope_mod.has_pending_commit_checkout()
	scope_mod.cancel_pending_switch()
	if (state.scope == "commit" or pending_commit_checkout) and (state.original_head_ref or state.original_head_sha) then
		local checkout_target = state.original_head_ref or state.original_head_sha
		local result = vim.system({ "git", "checkout", checkout_target }, { text = true }):wait()
		if result.code ~= 0 then
			vim.notify(
				"fude.nvim: Failed to restore HEAD: " .. (result.stderr or "") .. " — manual checkout may be needed",
				vim.log.levels.ERROR
			)
			return
		end
	end

	-- Only now is the stop certain: a failed HEAD restore above keeps the
	-- session, and its conversation (an answer in flight included) with it.
	require("fude.ui.chat_panel").teardown()

	-- Reset gitsigns back to default (HEAD)
	local has_gitsigns, gitsigns = pcall(require, "gitsigns")
	if has_gitsigns then
		gitsigns.reset_base(true)
	end

	-- Restore original diffopt
	if state.original_diffopt then
		vim.o.diffopt = state.original_diffopt
	end

	local pr_number = state.pr_number
	config.reset_state()

	vim.notify("fude.nvim: Stopped (PR #" .. (pr_number or "?") .. ")", vim.log.levels.INFO)
end

--- Toggle review mode.
function M.toggle()
	if config.state.active then
		M.stop()
	else
		M.start()
	end
end

--- Set the viewed state of the current buffer's file through
--- `files.apply_viewed_state`, which persists it (GitHub or the local store),
--- refreshes the sidepanel and reports backend errors itself; only the
--- success notification lives here. The buffer is mapped with
--- `local/session.relative_path` so a `:cd` out of a local worktree still
--- resolves the file (outside local mode it is `diff.to_repo_relative`).
--- @param viewed boolean true = VIEWED, false = UNVIEWED
local function set_current_file_viewed(viewed)
	if not config.state.active then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end
	local rel_path = require("fude.local.session").relative_path(vim.api.nvim_buf_get_name(0))
	if not rel_path then
		vim.notify("fude.nvim: Cannot determine file path", vim.log.levels.ERROR)
		return
	end

	require("fude.files").apply_viewed_state(rel_path, viewed and "VIEWED" or "UNVIEWED", function()
		local verb = viewed and "Marked" or "Unmarked"
		vim.notify("fude.nvim: " .. verb .. " as viewed: " .. rel_path, vim.log.levels.INFO)
	end)
end

--- Mark the current file as viewed (GitHub in PR review mode, the local store
--- in local mode). The sidepanel follows automatically.
function M.mark_viewed()
	set_current_file_viewed(true)
end

--- Unmark the current file as viewed (GitHub in PR review mode, the local
--- store in local mode). The sidepanel follows automatically.
function M.unmark_viewed()
	set_current_file_viewed(false)
end

--- Reload review data from GitHub (comments, files, viewed state, commits).
--- For local review sessions, delegates to the local reload (JSONL re-read).
--- @param silent boolean|nil suppress completion notification when true
function M.reload(silent)
	if not config.state.active then
		if not silent then
			vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		end
		return
	end

	if config.state.review_mode == "local" then
		require("fude.local.session").reload(silent)
		return
	end
	if config.state.reloading then
		return
	end
	config.state.reloading = true

	-- Capture state table identity to detect reset_state() across callbacks
	local captured_state = config.state
	local session_pr = captured_state.pr_number

	local gh_mod = require("fude.gh")

	-- 5 async fetches: comments, files, viewed, commits, pr_state
	local remaining = 5
	local function on_done()
		remaining = remaining - 1
		if remaining > 0 then
			return
		end
		-- State table replaced by reset_state(): do not touch new session
		if config.state ~= captured_state then
			return
		end
		-- Always clear reloading flag before any early return
		config.state.reloading = false
		-- Session boundary check: abort if session changed during reload
		if config.state.pr_number ~= session_pr then
			return
		end
		if not config.state.active then
			return
		end
		-- Recalculate scope_commit_index when in commit scope (commits list may have changed)
		if config.state.scope == "commit" and config.state.scope_commit_sha then
			config.state.scope_commit_index =
				require("fude.scope").find_commit_index(config.state.pr_commits, config.state.scope_commit_sha)
		end
		-- Refresh sidepanel if open
		require("fude.ui.sidepanel").refresh()
		if not silent then
			vim.notify("fude.nvim: Reloaded review data", vim.log.levels.INFO)
		end
	end

	-- Check if PR has been merged
	gh_mod.run_json({
		"pr",
		"view",
		tostring(config.state.pr_number),
		"--json",
		"state",
	}, function(err, data)
		if
			not silent
			and not err
			and data
			and data.state
			and data.state:upper() == "MERGED"
			and config.state == captured_state
			and config.state.active
		then
			vim.notify("fude.nvim: This PR has already been merged", vim.log.levels.WARN)
		end
		on_done()
	end)

	-- Refresh the cached :FudeReviewOverview data in the background; not part of
	-- the barrier, since its failure is silent and must not hold the reload
	require("fude.overview").prefetch()

	-- Reload comments (includes pending review detection)
	require("fude.comments").load_comments(on_done, { silent = true })

	-- Reload changed files
	if config.state.scope == "commit" and config.state.scope_commit_sha then
		gh_mod.get_commit_files(config.state.scope_commit_sha, function(err, files)
			if not err and files and config.state == captured_state and config.state.active then
				config.state.changed_files = gh_mod.build_changed_files(files)
			end
			on_done()
		end)
	else
		gh_mod.get_pr_files(config.state.pr_number, function(err, files)
			if not err and files and config.state == captured_state and config.state.active then
				config.state.changed_files = gh_mod.build_changed_files(files)
			end
			on_done()
		end)
	end

	-- Reload viewed file states
	gh_mod.get_pr_viewed_files(config.state.pr_number, function(err, viewed_map, pr_node_id)
		if not err and viewed_map and config.state == captured_state and config.state.active then
			config.state.viewed_files = viewed_map
			config.state.pr_node_id = pr_node_id
		end
		on_done()
	end, require("fude.drafts").repo_slug(config.state.pr_url))

	-- Reload PR commits
	gh_mod.get_pr_commits(config.state.pr_number, function(err, commits)
		if not err and commits and config.state == captured_state and config.state.active then
			config.state.pr_commits = commits
		end
		on_done()
	end)
end

--- Start the auto-reload timer if configured.
start_reload_timer = function()
	local auto_reload = config.opts.auto_reload
	if not auto_reload or not auto_reload.enabled then
		return
	end
	-- Stop any existing timer to prevent double-start leaks
	stop_reload_timer()
	local interval = math.max(10, tonumber(auto_reload.interval) or 30) * 1000
	local timer = vim.uv.new_timer()
	timer:start(
		interval,
		interval,
		vim.schedule_wrap(function()
			if config.state.active then
				M.reload(not auto_reload.notify)
			end
		end)
	)
	config.state.reload_timer = timer
end

--- Check if review mode is active.
--- @return boolean
function M.is_active()
	return config.state.active
end

--- Restore gitsigns base to the review base (undoing the reset to HEAD).
--- For commit scope: sets base to commit^.
--- For full PR scope and local review: resets global base and applies
--- per-buffer bases (the PR merge-base, or the local scope's base).
function M.restore_gitsigns_base()
	local state = config.state
	local has_gitsigns, gitsigns = pcall(require, "gitsigns")
	if not has_gitsigns then
		return
	end

	if state.scope == "commit" and state.scope_commit_sha then
		-- Commit scope: set global base to commit^
		gitsigns.change_base(state.scope_commit_sha .. "^", true)
	else
		-- Full PR scope: reset global base and apply per-buffer bases
		gitsigns.reset_base(true)
		for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
			if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].buftype == "" then
				M.apply_gitsigns_base_for_buffer(bufnr)
			end
		end
	end
end

--- Toggle gitsigns base between the review base and HEAD.
--- When toggled to HEAD, gitsigns uses HEAD as the base to show changes in the working tree.
--- When toggled back, gitsigns uses the review base (PR base, commit parent, or
--- the local scope's base) to show changes in the working tree.
function M.toggle_gitsigns()
	local state = config.state
	if not state.active then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end

	local has_gitsigns, gitsigns = pcall(require, "gitsigns")
	if not has_gitsigns then
		vim.notify("fude.nvim: gitsigns not found", vim.log.levels.ERROR)
		return
	end

	if state.gitsigns_reset then
		-- Restore the review base
		state.gitsigns_reset = false
		M.restore_gitsigns_base()
		vim.notify("fude.nvim: Gitsigns base → review base", vim.log.levels.INFO)
	else
		-- Reset to HEAD
		state.gitsigns_reset = true
		gitsigns.reset_base(true)
		vim.notify("fude.nvim: Gitsigns base → HEAD", vim.log.levels.INFO)
	end
end

return M
