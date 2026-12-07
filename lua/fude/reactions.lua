--- Comment reactions (👍, ❤️, …): the summary line shown under a comment and
--- the `+` picker that adds or removes the viewer's own reactions through the
--- REST reactions endpoints of review comments (`pulls/comments/<id>`) and
--- PR-level comments (`issues/comments/<id>`), and through GraphQL for
--- submitted review bodies (review summaries), which have no REST reactions
--- endpoint. Local review comments and the viewer's pending review comments
--- have none at all and are refused.
local M = {}
local config = require("fude.config")

local format = require("fude.ui.format")

--- The reactions GitHub offers, in the order its web UI lists them
--- (format.REACTIONS).
M.CONTENTS = format.REACTIONS
M.format_reactions = format.format_reactions

--- The REST path of a comment's reactions, or why it has none. A review
--- comment (it has a `path`) uses `pulls/comments/<id>/reactions`, any other
--- comment `issues/comments/<id>/reactions`. Pure.
--- @param comment any
--- @param ctx table { pending_review_id, is_local } (ui.capture_open_context)
--- @param repo_api_path string `repos/<owner>/<repo>` (gh.build_repo_api_path)
--- @return string|nil path
--- @return string|nil reason when nil
function M.find_reaction_target(comment, ctx, repo_api_path)
	ctx = ctx or {}
	if type(comment) ~= "table" then
		return nil, "No comment under cursor"
	end
	if ctx.is_local then
		return nil, "Local review comments have no reactions"
	end
	if ctx.pending_review_id ~= nil and comment.pull_request_review_id == ctx.pending_review_id then
		return nil, "Pending comments cannot be reacted to until the review is submitted"
	end
	if comment.is_review_summary then
		-- Reacted to through GraphQL instead (find_review_reaction_target)
		return nil, "Review summaries have no REST reactions endpoint"
	end
	if type(comment.id) ~= "number" then
		return nil, "This comment has no GitHub ID"
	end
	local kind = type(comment.path) == "string" and "pulls" or "issues"
	return string.format("%s/%s/comments/%d/reactions", repo_api_path, kind, comment.id)
end

--- The GraphQL node ID of a review summary (a submitted review body), whose
--- reactions exist only in GraphQL, or why it cannot be reacted to. Pure.
--- @param comment any a review-summary comment (data.build_pr_level_comments)
--- @param ctx table|nil { is_local } (ui.capture_open_context)
--- @return string|nil node_id
--- @return string|nil reason when nil
function M.find_review_reaction_target(comment, ctx)
	if type(comment) ~= "table" then
		return nil, "No comment under cursor"
	end
	if ctx and ctx.is_local then
		return nil, "Local review comments have no reactions"
	end
	if type(comment.node_id) ~= "string" or comment.node_id == "" then
		return nil, "This review has no GitHub node ID"
	end
	return comment.node_id
end

--- GraphQL ReactionContent enum → REST content (`THUMBS_UP` → `+1`).
M.ENUM_TO_CONTENT = format.REACTION_GROUP_CONTENTS

--- The GraphQL ReactionContent enum of a REST content (`+1` → `THUMBS_UP`),
--- nil for an unknown one. Pure.
--- @param content string
--- @return string|nil
function M.find_reaction_enum(content)
	for enum, c in pairs(M.ENUM_TO_CONTENT) do
		if c == content then
			return enum
		end
	end
	return nil
end

--- The logins that reacted with `content` in a reactions listing, in the
--- listing's order (oldest first), each once. Pure.
--- @param list any
--- @param content string
--- @return string[]
function M.find_reaction_users(list, content)
	local logins, seen = {}, {}
	for _, reaction in ipairs(type(list) == "table" and list or {}) do
		local user = type(reaction) == "table" and reaction.content == content and reaction.user or nil
		local login = type(user) == "table" and user.login or nil
		if type(login) == "string" and not seen[login] then
			seen[login] = true
			table.insert(logins, login)
		end
	end
	return logins
end

--- The prompt of the people picker: what it lists and what its keys do,
--- since `<CR>` copying and `<Esc>` going back are not otherwise visible. Pure.
--- @param text string the reaction row (`👍 +1`)
--- @param count number
--- @return string
function M.build_people_prompt(text, count)
	return string.format("%s reacted by %d (<CR> copy username, <Esc> back to reactions):", text, count)
end

--- Show the people picker (who reacted with one reaction), routed by
--- `file_list_mode` like the reaction picker: Telescope / snacks.picker, else
--- vim.ui.select (also when the plugin is missing). It always waits for a
--- choice, even with one user — snacks' `auto_confirm` is turned off.
--- `on_pick(login)` runs for `<CR>`; `on_cancel()` once for any other close
--- (`<Esc>`, `q`).
--- @param logins string[]
--- @param title string (build_people_prompt)
--- @param on_pick fun(login: string)
--- @param on_cancel fun()
function M.show_people(logins, title, on_pick, on_cancel)
	local mode = config.opts.file_list_mode
	local picked = false
	local function cancelled()
		if not picked then
			picked = true
			vim.schedule(on_cancel)
		end
	end
	local function pick(login)
		if picked then
			return
		end
		picked = true
		vim.schedule(function()
			on_pick(login)
		end)
	end

	if mode == "telescope" then
		local ok, pickers = pcall(require, "telescope.pickers")
		if ok then
			local finders = require("telescope.finders")
			local conf = require("telescope.config").values
			local actions = require("telescope.actions")
			local action_state = require("telescope.actions.state")
			local themes = require("telescope.themes")
			pickers
				.new(themes.get_dropdown({}), {
					prompt_title = title,
					finder = finders.new_table({
						results = logins,
						entry_maker = function(login)
							return { value = login, display = "@" .. login, ordinal = login }
						end,
					}),
					sorter = conf.generic_sorter({}),
					attach_mappings = function(prompt_bufnr)
						vim.api.nvim_create_autocmd("BufWipeout", {
							buffer = prompt_bufnr,
							once = true,
							callback = cancelled,
						})
						actions.select_default:replace(function()
							local selection = action_state.get_selected_entry()
							if selection then
								pick(selection.value)
							end
							actions.close(prompt_bufnr)
						end)
						return true
					end,
				})
				:find()
			return
		end
	elseif mode == "snacks" then
		local ok, snacks_picker = pcall(require, "snacks.picker")
		if ok then
			local items = {}
			for _, login in ipairs(logins) do
				table.insert(items, { text = login })
			end
			snacks_picker.pick({
				source = "fude_reaction_people",
				title = title,
				items = items,
				layout = { preset = "select" },
				auto_confirm = false,
				format = function(item)
					return { { "@" .. item.text } }
				end,
				confirm = function(picker, item)
					if item then
						pick(item.text)
					end
					picker:close()
				end,
				on_close = cancelled,
			})
			return
		end
	end

	vim.ui.select(logins, {
		prompt = title,
		kind = "fude_reaction_people",
		format_item = function(login)
			return "@" .. login
		end,
	}, function(login)
		if login then
			pick(login)
		else
			cancelled()
		end
	end)
end

--- The REST path of the PR's own reactions (its body: `issues/<n>/reactions`),
--- or why it has none. Pure.
--- @param pr_info any
--- @param ctx table|nil { is_local } (ui.capture_open_context)
--- @param repo_api_path string `repos/<owner>/<repo>` (gh.build_repo_api_path)
--- @return string|nil path
--- @return string|nil reason when nil
function M.find_pr_reaction_target(pr_info, ctx, repo_api_path)
	if ctx and ctx.is_local then
		return nil, "Local review has no PR to react to"
	end
	if type(pr_info) ~= "table" or type(pr_info.number) ~= "number" then
		return nil, "No PR to react to"
	end
	return string.format("%s/issues/%d/reactions", repo_api_path, pr_info.number)
end

--- The rollup of a reactions listing (`GET …/reactions`): a count per
--- content plus `total_count`, the shape of a comment's `reactions`. Pure.
--- @param list any
--- @return table
function M.build_rollup(list)
	local rollup = { total_count = 0 }
	for _, c in ipairs(M.CONTENTS) do
		rollup[c.content] = 0
	end
	for _, reaction in ipairs(type(list) == "table" and list or {}) do
		if type(reaction) == "table" and rollup[reaction.content] ~= nil and reaction.content ~= "total_count" then
			rollup[reaction.content] = rollup[reaction.content] + 1
			rollup.total_count = rollup.total_count + 1
		end
	end
	return rollup
end

--- The viewer's own reactions in a listing: content → reaction id. Pure.
--- @param list any
--- @param login string|nil the viewer's login
--- @return table<string, number>
function M.find_user_reactions(list, login)
	local mine = {}
	if type(login) ~= "string" then
		return mine
	end
	for _, reaction in ipairs(type(list) == "table" and list or {}) do
		if
			type(reaction) == "table"
			and type(reaction.user) == "table"
			and reaction.user.login == login
			and type(reaction.content) == "string"
			and type(reaction.id) == "number"
		then
			mine[reaction.content] = reaction.id
		end
	end
	return mine
end

--- How many of the users who reacted a picker row names before `+N`.
M.DETAIL_USERS = 3

--- Who reacted, as a picker row shows it: the first `limit` logins, then
--- `+N` for the rest (`@a, @b, @c +2`), so a popular reaction does not
--- stretch the row. nil for nobody. Pure.
--- @param logins string[]|nil
--- @param limit number|nil default M.DETAIL_USERS
--- @return string|nil
function M.format_reaction_users(logins, limit)
	if type(logins) ~= "table" or #logins == 0 then
		return nil
	end
	limit = limit or M.DETAIL_USERS
	local shown = {}
	for i = 1, math.min(limit, #logins) do
		table.insert(shown, "@" .. logins[i])
	end
	local text = table.concat(shown, ", ")
	if #logins > limit then
		text = string.format("%s +%d", text, #logins - limit)
	end
	return text
end

--- The detail of a reaction row in the picker: its count, who reacted and
--- what `<Tab>` does on it (`2 · @me, @alice · <Tab>: remove`, `<Tab>: add`),
--- so the key is visible on every row. Pure.
--- @param count number|nil
--- @param on boolean whether the viewer gave this reaction
--- @param logins string[]|nil who reacted (find_reaction_users)
--- @return string
function M.format_reaction_detail(count, on, logins)
	local parts = {}
	if type(count) == "number" and count > 0 then
		table.insert(parts, tostring(count))
	end
	local users = M.format_reaction_users(logins)
	if users then
		table.insert(parts, users)
	end
	table.insert(parts, "<Tab>: " .. (on and "remove" or "add"))
	return table.concat(parts, " · ")
end

--- Who reacted with each content in a listing: content → logins
--- (find_reaction_users), for every content in M.CONTENTS. Pure.
--- @param list any
--- @return table<string, string[]>
function M.build_reaction_users(list)
	local users = {}
	for _, c in ipairs(M.CONTENTS) do
		users[c.content] = M.find_reaction_users(list, c.content)
	end
	return users
end

--- The picker rows (ui/toggle_picker items): every reaction in M.CONTENTS
--- order, `on` when the viewer gave it, its detail re-read from `counts` and
--- `users` (tables the caller keeps current) on every render. Pure.
--- @param counts table<string, number> the rollup's counts
--- @param mine table<string, number> from find_user_reactions
--- @param users table<string, string[]>|nil from build_reaction_users
--- @return table[] items { text, on, value = content, detail }
function M.build_reaction_items(counts, mine, users)
	local items = {}
	for _, c in ipairs(M.CONTENTS) do
		table.insert(items, {
			text = c.emoji .. " " .. c.content,
			on = mine[c.content] ~= nil,
			value = c.content,
			detail = function(item)
				return M.format_reaction_detail(counts[c.content], item.on, users and users[c.content])
			end,
		})
	end
	return items
end

--- The repository endpoint prefix for the PR of `ctx` (its URL's
--- `owner/repo`, else gh's cwd-based template).
--- @param ctx table
--- @return string
local function repo_api_path(ctx)
	local repo = ctx and ctx.pr_url and require("fude.drafts").repo_slug(ctx.pr_url) or nil
	return require("fude.gh").build_repo_api_path(repo)
end

--- How the picker reads and changes reactions: `list(cb(err, list))` in the
--- REST listing shape, `add(content, cb(err))`, `remove(content, id, cb(err))`.

--- The REST backend over the reactions endpoint `path`.
--- @param path string
--- @return table
local function rest_backend(path)
	local gh = require("fude.gh")
	return {
		list = function(cb)
			gh.get_reactions(path, cb)
		end,
		add = function(content, cb)
			gh.add_reaction(path, content, function(err)
				cb(err)
			end)
		end,
		remove = function(_, id, cb)
			gh.remove_reaction(path, id, cb)
		end,
	}
end

--- The GraphQL backend over the Reactable `node_id` (a submitted review).
--- Removal goes by content: GraphQL's removeReaction takes no reaction id.
--- @param node_id string
--- @return table
local function graphql_backend(node_id)
	local gh = require("fude.gh")
	local function set(content, add, cb)
		local enum = M.find_reaction_enum(content)
		if not enum then
			cb("Unknown reaction: " .. tostring(content))
			return
		end
		gh.set_subject_reaction(node_id, enum, add, cb)
	end
	return {
		list = function(cb)
			gh.get_subject_reactions(node_id, M.ENUM_TO_CONTENT, cb)
		end,
		add = function(content, cb)
			set(content, true, cb)
		end,
		remove = function(content, _, cb)
			set(content, false, cb)
		end,
	}
end

--- Open the reaction picker (ui/toggle_picker) over the reactions of `backend`:
--- every reaction with the viewer's own marked and the counts; `<Tab>` adds
--- the one under the cursor, or removes it when it is the viewer's, the row
--- showing a spinner while GitHub is being updated, and the picker stays
--- open. After each change the reactions are listed again: `target.reactions`
--- (a comment, or the PR) is replaced with their rollup in place and
--- `on_done(target)` runs, so the caller can redraw it.
--- @param backend table rest_backend / graphql_backend
--- @param target table
--- @param on_done fun(target: table)|nil
local function open_picker(backend, target, on_done)
	local login = config.state.github_user
	backend.list(function(err, list)
		if err then
			vim.notify("fude.nvim: Failed to load reactions: " .. err, vim.log.levels.ERROR)
			return
		end
		local mine = M.find_user_reactions(list, login)
		local counts = M.build_rollup(list)
		local users = M.build_reaction_users(list)
		local items = M.build_reaction_items(counts, mine, users)
		-- The latest listing, for the people picker
		local current_list = list

		-- After a change: list again so ids, counts and the comment follow
		-- GitHub (another user may have reacted meanwhile)
		local function reload(item, done)
			backend.list(function(list_err, new_list)
				if list_err then
					vim.notify("fude.nvim: Failed to reload reactions: " .. list_err, vim.log.levels.ERROR)
					-- The change itself went through
					done(true)
					return
				end
				current_list = new_list
				for k, v in pairs(M.build_reaction_users(new_list)) do
					users[k] = v
				end
				local rollup = M.build_rollup(new_list)
				for k, v in pairs(rollup) do
					counts[k] = v
				end
				local new_mine = M.find_user_reactions(new_list, login)
				for k in pairs(mine) do
					mine[k] = nil
				end
				for k, v in pairs(new_mine) do
					mine[k] = v
				end
				target.reactions = rollup
				vim.notify(
					string.format("fude.nvim: Reaction %s %s", item.text, item.on and "removed" or "added"),
					vim.log.levels.INFO
				)
				done(true)
				if on_done then
					on_done(target)
				end
			end)
		end

		local show_reactions
		-- <CR> on a row: who reacted with it. Choosing a user copies the
		-- login; cancelling (<Esc>) comes back to the reaction picker.
		local function show_people(item)
			local logins = M.find_reaction_users(current_list, item.value)
			if #logins == 0 then
				vim.notify("fude.nvim: Nobody has reacted with " .. item.text .. " yet", vim.log.levels.INFO)
				show_reactions()
				return
			end
			M.show_people(logins, M.build_people_prompt(item.text, #logins), function(user)
				local to_clipboard = require("fude.util").copy_to_clipboard(user)
				vim.notify(
					string.format("fude.nvim: Copied %s%s", user, to_clipboard and "" or " (unnamed register only)"),
					vim.log.levels.INFO
				)
			end, show_reactions)
		end

		show_reactions = function()
			require("fude.ui.toggle_picker").open({
				title = "Reactions",
				confirm_label = "who reacted",
				on_confirm = show_people,
				items = items,
				on_toggle = function(item, done)
					local content = item.value
					local function after(action_err)
						if action_err then
							vim.notify("fude.nvim: Failed to update reaction: " .. action_err, vim.log.levels.ERROR)
							done(false)
							return
						end
						reload(item, done)
					end
					if item.on and mine[content] then
						backend.remove(content, mine[content], after)
					else
						backend.add(content, after)
					end
				end,
			})
		end
		show_reactions()
	end)
end

--- Open the reaction picker for `comment` (see open_picker).
--- @param comment table|nil
--- @param ctx table ui.capture_open_context(), taken when the comment was shown
--- @param on_done fun(comment: table)|nil
function M.pick(comment, ctx, on_done)
	if type(comment) == "table" and comment.is_review_summary then
		local node_id, reason = M.find_review_reaction_target(comment, ctx)
		if not node_id then
			vim.notify("fude.nvim: " .. reason, vim.log.levels.INFO)
			return
		end
		open_picker(graphql_backend(node_id), comment, on_done)
		return
	end
	local path, reason = M.find_reaction_target(comment, ctx, repo_api_path(ctx))
	if not path then
		vim.notify("fude.nvim: " .. reason, vim.log.levels.INFO)
		return
	end
	open_picker(rest_backend(path), comment, on_done)
end

--- The same picker for the PR itself (its body): `pr_info.reactions` is
--- replaced with the fresh rollup, which ui/format.find_pr_reactions prefers
--- over the `reactionGroups` the overview was fetched with.
--- @param pr_info table|nil the overview's PR data (number, url, reactionGroups)
--- @param ctx table ui.capture_open_context()
--- @param on_done fun(pr_info: table)|nil
function M.pick_pr(pr_info, ctx, on_done)
	local url = type(pr_info) == "table" and pr_info.url or (ctx and ctx.pr_url)
	local path, reason = M.find_pr_reaction_target(pr_info, ctx, repo_api_path({ pr_url = url }))
	if not path then
		vim.notify("fude.nvim: " .. reason, vim.log.levels.INFO)
		return
	end
	open_picker(rest_backend(path), pr_info, on_done)
end

--- The comments of a source line that can be reacted to (find_reaction_target
--- accepts them), in the line's order. With none, nil and why: no comment on
--- the line, or the first comment's reason (local review, pending, …). Pure.
--- @param comments table[]|nil the line's comments (comments.get_comments_at)
--- @param ctx table { pending_review_id, is_local } (ui.capture_open_context)
--- @return table[]|nil comments
--- @return string|nil reason when nil
function M.find_line_targets(comments, ctx)
	if type(comments) ~= "table" or #comments == 0 then
		return nil, "No comments on this line"
	end
	local targets, first_reason = {}, nil
	for _, comment in ipairs(comments) do
		-- The repo path only shapes the returned path, which is not used here
		local path, reason = M.find_reaction_target(comment, ctx, "")
		if path then
			table.insert(targets, comment)
		elseif not first_reason then
			first_reason = reason
		end
	end
	if #targets == 0 then
		return nil, first_reason
	end
	return targets
end

--- How many characters of a comment's first line the target choice shows.
M.CHOICE_BODY_WIDTH = 60

--- A comment as the choice of `:FudeReviewReact` shows it: `@login: ` and the
--- first non-blank line of its body, cut at M.CHOICE_BODY_WIDTH characters. Pure.
--- @param comment table
--- @return string
function M.format_comment_choice(comment)
	local user = type(comment) == "table" and comment.user or nil
	local login = type(user) == "table" and type(user.login) == "string" and user.login or "unknown"
	local body = type(comment) == "table" and type(comment.body) == "string" and comment.body or ""
	local first = ""
	for _, line in ipairs(vim.split(format.normalize_newlines(body), "\n", { plain = true })) do
		local trimmed = vim.trim(line)
		if trimmed ~= "" then
			first = trimmed
			break
		end
	end
	if vim.fn.strchars(first) > M.CHOICE_BODY_WIDTH then
		first = vim.fn.strcharpart(first, 0, M.CHOICE_BODY_WIDTH) .. "…"
	end
	return string.format("@%s: %s", login, first)
end

--- Buffers whose own reaction target `:FudeReviewReact` asks for: the comment
--- viewer, the comment browser's thread pane and the overview panes register
--- the function their `+` runs, so the command reacts to what `+` would, with
--- the context those UIs captured when they were drawn.
local buffer_handlers = {}

--- Register `fn` as what `:FudeReviewReact` runs in `buf`; dropped when the
--- buffer is wiped out.
--- @param buf number
--- @param fn fun()
function M.set_buffer_handler(buf, fn)
	if not vim.api.nvim_buf_is_valid(buf) then
		return
	end
	buffer_handlers[buf] = fn
	vim.api.nvim_create_autocmd("BufWipeout", {
		buffer = buf,
		once = true,
		callback = function()
			buffer_handlers[buf] = nil
		end,
	})
end

--- `:FudeReviewReact`: open the reaction picker for what is under the cursor.
--- In a buffer with a registered handler (set_buffer_handler) that handler
--- runs; in a source buffer it is the cursor line's comments — one opens the
--- picker at once, several are offered through vim.ui.select first.
function M.react_at_cursor()
	local buf = vim.api.nvim_get_current_buf()
	local handler = buffer_handlers[buf]
	if handler then
		handler()
		return
	end

	if not config.state.active then
		vim.notify("fude.nvim: Not active", vim.log.levels.WARN)
		return
	end
	local rel_path = require("fude.diff").to_repo_relative(vim.api.nvim_buf_get_name(buf))
	local comments = rel_path and require("fude.comments").get_comments_at(rel_path, vim.fn.line(".")) or {}
	local ctx = require("fude.ui").capture_open_context()
	local targets, reason = M.find_line_targets(comments, ctx)
	if not targets then
		vim.notify("fude.nvim: " .. reason, vim.log.levels.INFO)
		return
	end
	if #targets == 1 then
		M.pick(targets[1], ctx)
		return
	end
	vim.ui.select(targets, {
		prompt = "React to:",
		kind = "fude_reaction_target",
		format_item = M.format_comment_choice,
	}, function(comment)
		if comment then
			M.pick(comment, ctx)
		end
	end)
end

return M
