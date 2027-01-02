local M = {}

M.defaults = {
	-- Picker mode for changed files and review scope: "telescope", "quickfix", or "snacks"
	file_list_mode = "telescope",
	-- Diff filler character (nil to keep user's default)
	diff_filler_char = nil,
	-- Additional diffopt values applied during review ({} to apply none and keep your own diffopt).
	-- "followwrap" keeps the user's 'wrap' setting: without it, :diffthis forces nowrap.
	-- "linematch:0" turns off the second-stage line alignment. On heavily rewritten files it
	-- splits one changed block into many and scatters filler lines on both sides, which makes
	-- the diff harder to read than the GitHub web view. A later duplicate key wins, so this
	-- also overrides Neovim's built-in linematch:40 (0.11+).
	-- No "algorithm:" entry on purpose: Neovim defaults to myers, which is what git and the
	-- GitHub web view use, so the hunk boundaries line up with the PR page.
	diffopt = { "linematch:0", "indent-heuristic", "followwrap" },
	-- Replaces the built-in :diffthis preview with another diff viewer (nil keeps the built-in one).
	-- A table { open = function(ctx) return view end, close = function(view) end }; see :h fude-diff-provider.
	diff_provider = nil,
	signs = {
		comment = "#",
		comment_hl = "DiagnosticInfo",
		pending = "⏳ pending",
		pending_hl = "DiagnosticHint",
		viewed = "✓",
		viewed_hl = "DiagnosticOk",
		unviewed = "○", -- Unreviewed side panel files
		unviewed_hl = "Comment",
		draft = "✎ draft",
		draft_hl = "DiagnosticWarn",
	},
	float = {
		border = "single",
		-- Width/height as percentage of screen (1-100)
		width = 50,
		height = 50,
	},
	overview = {
		-- Width/height as percentage of screen (1-100)
		width = 80,
		height = 80,
		-- Right pane width as percentage of total overview width (1-100)
		right_width = 30,
		keymaps = {
			-- Hide/show the right pane; the left pane takes the whole width
			-- while it is hidden. Set to false to leave the key unmapped.
			toggle_right_pane = "S",
		},
	},
	-- Avatar images (off by default; `images = true` / `false` sets every
	-- place at once). Needs snacks.nvim with image support, curl, and
	-- ImageMagick for the round cut.
	images = {
		-- PR overview: author, reviewers (also the reviewer picker),
		-- assignees and PR comment authors
		overview = false,
		-- Comment authors in the comment viewer, reply/edit window and
		-- comment browser thread pane
		comment = false,
	},
	-- Flash highlight when navigating to a comment line
	flash = {
		duration = 200, -- ms
		hl_group = "Visual",
	},
	-- Auto-open comment viewer when navigating to a comment line
	auto_view_comment = true,
	-- Comment display style: "virtualText" (eol indicators) or "inline" (full content below line)
	comment_style = "virtualText",
	-- Inline display options (used when comment_style = "inline")
	inline = {
		show_author = true,
		show_timestamp = true,
		hl_group = "Comment",
		author_hl = "Title",
		timestamp_hl = "NonText",
		border_hl = "DiagnosticInfo", -- Highlight for comment box border
		-- Markdown syntax highlighting in inline comments
		markdown_highlight = true,
		markdown_hl = {
			bold = "@markup.strong",
			italic = "@markup.italic",
			code = "@markup.raw",
			link = "@markup.link",
			link_url = "@markup.link.url",
		},
	},
	-- strftime format for timestamps (applied in system timezone)
	date_format = "%Y/%m/%d %H:%M",
	-- Outdated comment display options
	outdated = {
		show = true, -- Whether to show outdated comments
		label = "[outdated]", -- Label string for outdated comments
		hl_group = "Comment", -- Highlight group for virtualText indicator
	},
	-- Resolved comment display options
	resolved = {
		-- Whether to apply and label resolved state. The underlying review-threads
		-- fetch is shared with outdated detection, so it is skipped only when
		-- outdated.show is also false and no pending review exists.
		show = true,
		label = "[resolved]", -- Label string for resolved threads
		hl_group = "DiagnosticOk", -- Highlight group for resolved labels
	},
	-- Show which lines a multi-line comment covers. None of these use a background
	-- or the sign column, so diff colors and gitsigns stay visible. Set a field to
	-- false to disable it.
	comment_range = {
		-- Line number highlight on every line of the range (needs 'number' or 'relativenumber').
		number_hl = "DiagnosticInfo",
		-- While the cursor is on the comment's line (the range's last line):
		cursor_number_hl = "DiagnosticWarn", -- replaces number_hl on the range
		start_marker_hl = "DiagnosticHint", -- "↓ comment L20-L29" at the end of the first line
	},
	keymaps = {
		create_comment = "<leader>Rc",
		view_comments = "<leader>Rv",
		reply_comment = "<leader>Rr",
		next_comment = "]c",
		prev_comment = "[c",
		-- Jump to the next/previous comment across the changed files, moving on to
		-- the next file with comments past the current file's last one.
		-- Set to false to leave the key unmapped.
		next_comment_across_files = "]C",
		prev_comment_across_files = "[C",
		-- Jump between changed files that are not marked as viewed yet.
		-- Set to false to leave the key unmapped.
		next_unviewed_file = "]F",
		prev_unviewed_file = "[F",
	},
	-- Auto-reload review data from GitHub at regular intervals
	auto_reload = {
		enabled = false, -- Disabled by default
		interval = 30, -- Seconds (minimum 10)
		notify = false, -- Notify after auto-reload (true to show)
	},
	-- Format file paths for display in UI (comment browser, file list, scope preview).
	-- Function receives repo-relative path (e.g. "lua/fude/init.lua") and returns formatted string.
	-- nil = display repo-relative path as-is (default).
	format_path = nil,
	-- Side panel options
	sidepanel = {
		width = 40, -- Panel width in columns (position "left"/"right")
		height = 15, -- Panel height in lines (position "top"/"bottom")
		position = "left", -- "left", "right", "top", or "bottom"
		file_tree = "flat", -- "flat" or "tree"
		icons = true, -- Use nvim-web-devicons when available
		-- Icon in front of each file's review comment count (a collapsed directory
		-- shows its files' total). "" shows the bare number; false hides the counts.
		comment_icon = "\u{f41f}", -- Nerd Font nf-oct-comment
		-- Run panel mappings without waiting for longer mappings that start with the
		-- same key (e.g. a global `cs` delaying a panel `c` by timeoutlen). Set false to
		-- keep such mappings (e.g. <leader> ones when a panel key is your leader) usable in the panel
		nowait = true,
		-- Commit Message section, shown while a single commit is the review scope
		commit_message = {
			max_lines = 8, -- Lines shown before the rest is folded (toggle_commit_message expands)
		},
		keymaps = {
			select = "<CR>",
			toggle_reviewed = "<Tab>",
			toggle_file_tree = "t",
			reload = "R",
			close = "q",
			next_entry = "j", -- Jump to the next entry or commit message row
			prev_entry = "k", -- Jump to the previous entry or commit message row
			change_base = "b", -- Local review only: pick a new base branch
			toggle_commit_message = "m", -- Expand/collapse a commit message longer than max_lines
			copy_path = "y", -- Copy a file name/path, a commit hash/title/message, a branch, or the PR number/URL/title
			open_in_browser = "o", -- GitHub review only: open the commit (or the PR, on Entire PR) on GitHub
			help = "?", -- Show the side panel's configured keymaps
		},
	},
	-- Callback invoked after review start completes (all data fetched).
	-- Receives a table: { pr_number, base_ref, head_ref, pr_url }
	on_review_start = nil,
	-- Callback invoked once the :FudeReviewOverview data of a starting review
	-- is ready (usually with the PR lookup, before on_review_start), so
	-- require("fude.overview").show() opens at once. Receives { pr_number, pr_url }
	on_overview_ready = nil,
	-- Local on-disk drafts for in-progress (unsubmitted) comment input.
	-- Persisted under stdpath("state")/fude/drafts.json so input can be paused
	-- and resumed later, including across PR switches and Neovim restarts.
	drafts = {
		enabled = true, -- Set false to disable local draft save/restore entirely
		retention_days = 30, -- Drafts older than this are pruned on load (<=0 disables)
	},
	pr = {
		-- Push the current branch before :FudeCreatePR when the remote does not
		-- have HEAD yet. Off by default: pushing is left to you, and an unpushed
		-- branch fails in `gh pr create` with a float pointing to this option.
		push_before_create = false,
	},
	-- AI chat panel for review mode (:FudeReviewChat). Needs the claude CLI.
	chat = {
		cmd = "claude", -- Path or name of the claude command
		width = 60, -- Panel width in columns
		position = "right", -- "right" or "left"
		-- Tools claude may use: a tool that is not named here does not exist for
		-- the session, and Bash runs only in the listed forms. Not strictly
		-- read-only: the git commands write a file with --output=<path> (see
		-- "Tools and permissions" in the README / :help fude-chat-tools).
		allowed_tools = {
			"Read",
			"Grep",
			"Glob",
			"Bash(git diff:*)",
			"Bash(git log:*)",
			"Bash(git show:*)",
			"Bash(git status:*)",
			"Bash(git blame:*)",
			"Bash(gh pr view:*)",
			"Bash(gh pr diff:*)",
		},
		-- Extra arguments appended to the claude command line (e.g. { "--model", "sonnet" })
		args = {},
		keymaps = {
			submit = "<CR>", -- Send the input (normal mode, input pane)
			cancel = "<C-c>", -- Stop the answer in progress
			close = "q", -- Close the panel
		},
	},
}

M.state = {
	active = false,
	review_mode = nil, -- nil (inactive) | "github" | "local"
	-- Local review session: { id, file, base_ref, base_sha, head_sha, branch,
	-- worktree_root, created_at, scope, content_ref }
	local_session = nil,
	pr_number = nil,
	base_ref = nil,
	head_ref = nil,
	base_sha = nil, -- PR's base commit from GitHub (base.sha), where merge_base_sha starts from
	merge_base_sha = nil, -- Merge-base SHA for gitsigns (avoids merge commit noise)
	pr_url = nil,
	repo_root = nil, -- Repository root the GitHub review was started in (the chat's working directory)
	pr_title = nil, -- PR title from the PR lookup at review start (side panel copy)
	changed_files = {},
	file_views = {}, -- buffer -> last source view during this review session
	comments = {},
	comment_map = {},
	pending_comments = {}, -- Comments in GitHub pending review: { [path:start:end] = { path, line, start_line?, body } }
	pending_review_id = nil, -- Current pending review ID on GitHub
	pending_review_node_id = nil, -- GraphQL node ID of pending review (used by addPullRequestReviewThreadReply mutation)
	thread_map = {}, -- { [comment_id (numeric)] = thread_node_id (string) } — populated from get_review_threads
	pr_node_id = nil, -- GraphQL node ID for viewed file API
	viewed_files = {}, -- { [path] = "VIEWED" | "UNVIEWED" | "DISMISSED" }
	preview_win = nil,
	preview_buf = nil,
	preview_source_buf = nil, -- buffer the current preview was built for (skip rebuild on same-buffer BufEnter)
	preview_view = nil, -- { provider, view } while opts.diff_provider shows the preview (closed through that provider)
	source_win = nil,
	augroup = nil,
	ns_id = nil,
	original_diffopt = nil,
	scope = "full_pr", -- "full_pr" | "commit"
	scope_commit_sha = nil, -- Selected commit SHA when scope is "commit"
	scope_commit_index = nil, -- 1-based index of selected commit (nil when full_pr)
	pr_commits = {}, -- Cached list of PR commits
	original_head_sha = nil, -- HEAD SHA before scope checkout (for restoring)
	original_head_ref = nil, -- Branch name before scope checkout (nil if detached)
	reviewed_commits = {}, -- { [sha] = true } locally tracked reviewed commits
	reply_window = nil,
	github_user = nil, -- Authenticated GitHub username (for ownership check)
	comment_browser = nil, -- 3-pane comment browser window state
	current_comment_style = nil, -- Runtime override for comment_style (nil = use opts.comment_style)
	show_resolved = nil, -- Runtime override for resolved comment visibility in the editor (nil = visible)
	reload_timer = nil, -- vim.uv.new_timer() handle for auto-reload
	reloading = false, -- Guard flag to prevent concurrent reloads
	resolving_thread = false, -- Guard flag: a GitHub thread resolve toggle (mutation + refresh) is in flight
	overview_cache = nil, -- Overview data prefetched at review start / reload: { pr_info, pr_comments } (overview.lua)
	gitsigns_reset = false, -- true: HEAD表示(一時的に元のワークツリー状態)、false: PRベース表示
	sidepanel = nil, -- { win, buf, scope_entries, file_entries, section_map, augroup }
	chat_panel = nil, -- { log_win, log_buf, input_win, input_buf, augroup, prev_win, split } (ui/chat_panel.lua)
	chat_live = nil, -- Chat exchange being answered: { key, prompt, text, streamed, activity }
	chat_input = nil, -- Unsent chat input lines kept while the chat panel is closed
}

M.opts = {}

function M.setup(user_opts)
	M.opts = vim.tbl_deep_extend("force", M.defaults, user_opts or {})
	M.state.ns_id = vim.api.nvim_create_namespace("fude")
end

function M.reset_state()
	local ns = M.state.ns_id
	-- Stop reload timer to prevent leaks (e.g. when called directly from tests)
	local timer = M.state.reload_timer
	if timer then
		timer:stop()
		timer:close()
	end
	M.state = {
		active = false,
		review_mode = nil,
		local_session = nil,
		pr_number = nil,
		base_ref = nil,
		head_ref = nil,
		base_sha = nil,
		merge_base_sha = nil,
		pr_url = nil,
		repo_root = nil,
		pr_title = nil,
		changed_files = {},
		file_views = {},
		comments = {},
		comment_map = {},
		pending_comments = {},
		pending_review_id = nil,
		pending_review_node_id = nil,
		thread_map = {},
		pr_node_id = nil,
		viewed_files = {},
		preview_win = nil,
		preview_buf = nil,
		preview_source_buf = nil,
		preview_view = nil,
		source_win = nil,
		augroup = nil,
		ns_id = ns,
		original_diffopt = nil,
		scope = "full_pr",
		scope_commit_sha = nil,
		scope_commit_index = nil,
		pr_commits = {},
		original_head_sha = nil,
		original_head_ref = nil,
		reviewed_commits = {},
		reply_window = nil,
		github_user = nil,
		comment_browser = nil,
		current_comment_style = nil,
		show_resolved = nil,
		reload_timer = nil,
		reloading = false,
		resolving_thread = false,
		-- Overview data prefetched at review start / reload ({ pr_info, pr_comments })
		overview_cache = nil,
		gitsigns_reset = false,
		sidepanel = nil,
		chat_panel = nil,
		chat_live = nil,
		chat_input = nil,
	}
end

--- Format a repo-relative file path for display using format_path option.
--- @param path string repo-relative file path (e.g. "lua/fude/init.lua")
--- @return string formatted path
function M.format_path(path)
	if M.opts.format_path then
		local ok, result = pcall(M.opts.format_path, path)
		if ok and type(result) == "string" then
			return result
		end
		vim.notify("[fude] format_path returned invalid value, using original path", vim.log.levels.WARN)
	end
	return path
end

--- Format a UTC ISO 8601 timestamp to local timezone using date_format.
--- @param iso_str string|nil e.g. "2026-02-28T23:01:00Z"
--- @return string formatted date string
function M.format_date(iso_str)
	if not iso_str then
		return ""
	end
	local y, mo, d, h, mi, s = iso_str:match("(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
	if not y then
		return iso_str
	end
	local t = os.time({
		year = tonumber(y),
		month = tonumber(mo),
		day = tonumber(d),
		hour = tonumber(h),
		min = tonumber(mi),
		sec = tonumber(s),
		isdst = false,
	})
	local d1 = os.date("*t", t)
	local d2 = os.date("!*t", t)
	d1.isdst = false
	local offset = os.difftime(os.time(d1), os.time(d2))
	return os.date(M.opts.date_format, t + offset)
end

--- Get the current comment display style.
--- Returns state override if set, otherwise defaults to opts.comment_style.
--- @return string "virtualText" | "inline"
function M.get_comment_style()
	return M.state.current_comment_style or M.opts.comment_style or "virtualText"
end

--- Toggle comment display style between "virtualText" and "inline".
--- @return string the new style
function M.toggle_comment_style()
	local current = M.get_comment_style()
	local new_style = current == "virtualText" and "inline" or "virtualText"
	M.state.current_comment_style = new_style
	return new_style
end

--- Get whether resolved comments are currently visible in the editor.
--- Returns the runtime override if set, otherwise defaults to visible.
--- Editor-only: the comment browser always shows resolved threads.
--- @return boolean
function M.get_show_resolved()
	if M.state.show_resolved ~= nil then
		return M.state.show_resolved
	end
	return true
end

--- Toggle editor visibility of resolved comments.
--- @return boolean the new visibility
function M.toggle_show_resolved()
	M.state.show_resolved = not M.get_show_resolved()
	return M.state.show_resolved
end

return M
