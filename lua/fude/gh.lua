local M = {}
local util = require("fude.util")

-- Host of the repository in each directory, and the callbacks waiting for one
-- being resolved. A failure is not kept, so the next request tries again.
local host_by_cwd = {}
local host_waiters = {}

--- Forget the resolved hosts (tests).
function M._reset_hosts()
	host_by_cwd = {}
	host_waiters = {}
end

--- Host of the PR under review, nil outside a GitHub review.
--- @return string|nil
local function session_host()
	local config = require("fude.config")
	return (util.parse_repo_url(config.state.pr_url))
end

--- The GitHub host in use as far as it is known without asking gh: the
--- reviewed PR's, else the one already resolved for the working directory,
--- else github.com.
--- @return string
function M.current_host()
	return session_host() or host_by_cwd[vim.uv.cwd() or ""] or util.DEFAULT_GITHUB_HOST
end

--- Take the host off a `gh api` endpoint built by `build_repo_api_path` for
--- a GitHub Enterprise repository (`//<host>/repos/...`). Pure.
--- @param args string[] `gh` arguments
--- @return string[] args with the plain endpoint (`args` itself when it names no host)
--- @return string|nil host
function M.split_api_host(args)
	for i, arg in ipairs(args) do
		local host, path = arg:match("^//([^/]+)/(repos/.+)$")
		-- Only the endpoint: a field value (`-f body=...`) never starts with //
		if host and i == 2 then
			local plain = vim.list_extend({}, args)
			plain[i] = path
			return plain, host
		end
	end
	return args, nil
end

--- Whether gh fills `{owner}` / `{repo}` in from the working directory's
--- repository. Field values are user text and do not count, except the
--- `owner={owner}` of the GraphQL queries. Pure.
--- @param args string[] `gh api` arguments
--- @return boolean
function M.has_repo_template(args)
	return (args[2] or ""):find("{owner}", 1, true) ~= nil or vim.tbl_contains(args, "owner={owner}")
end

--- @param args string[]
--- @param callback fun(err: string|nil, stdout: string|nil)
--- @param stdin string|nil
--- @param cwd string|nil
local function spawn(args, callback, stdin, cwd)
	local opts = { text = true, cwd = cwd }
	if stdin then
		opts.stdin = stdin
	end
	local ok, err = pcall(vim.system, vim.list_extend({ "gh" }, args), opts, function(result)
		vim.schedule(function()
			if result.code ~= 0 then
				callback(result.stderr or "gh command failed", nil)
			else
				callback(nil, result.stdout)
			end
		end)
	end)
	-- A removed cwd or missing executable fails before an exit callback can
	-- run. Report it through the same channel so callers release pending state.
	if not ok then
		vim.schedule(function()
			callback(tostring(err), nil)
		end)
	end
end

--- Find the GitHub host of the repository in `cwd` with gh's own rules
--- (GH_REPO / GH_HOST, the logged-in hosts, the default remote, SSH host
--- aliases): `gh browse -n` prints the repository's URL. Asked once per
--- directory; `get_pr_info` stores the answer it gets anyway.
--- @param cwd string
--- @param callback fun(err: string|nil, host: string|nil)
local function resolve_host(cwd, callback)
	if host_by_cwd[cwd] then
		return callback(nil, host_by_cwd[cwd])
	end
	if host_waiters[cwd] then
		table.insert(host_waiters[cwd], callback)
		return
	end
	local waiters = { callback }
	host_waiters[cwd] = waiters
	spawn({ "browse", "-n" }, function(err, stdout)
		local host = not err and util.parse_repo_url(stdout) or nil
		host_by_cwd[cwd] = host or host_by_cwd[cwd]
		host_waiters[cwd] = nil
		if not host then
			err = "Cannot determine the GitHub host of the repository: " .. (err or "no repository URL from gh browse")
		end
		for _, waiter in ipairs(waiters) do
			waiter(err, host)
		end
	end, nil, cwd)
end

--- Run a gh command asynchronously.
--- `gh api`, unlike `gh pr`, ignores the repository's host and sends every
--- request to gh's default host (github.com when logged in to it), even with
--- `{owner}/{repo}` filled in from a GitHub Enterprise remote. So every `api`
--- call gets an explicit `--hostname`: the one named by the endpoint
--- (`build_repo_api_path`), else the reviewed PR's, else the working
--- directory's repository's. The latter also applies whenever gh fills in
--- `{owner}/{repo}` or a `cwd` is given, since the repository comes from there.
--- When the host cannot be determined the command does not run, rather than
--- possibly writing to another host.
--- @param args string[] arguments to pass to `gh`
--- @param callback fun(err: string|nil, stdout: string|nil)
--- @param stdin string|nil optional stdin data
--- @param cwd string|nil working directory for repository resolution
function M.run(args, callback, stdin, cwd)
	if args[1] ~= "api" then
		return spawn(args, callback, stdin, cwd)
	end
	local api_args, host = M.split_api_host(args)
	local function start(hostname, dir)
		local full = { "api", "--hostname", hostname }
		spawn(vim.list_extend(full, api_args, 2), callback, stdin, dir)
	end
	if not host and not cwd and not M.has_repo_template(api_args) then
		host = session_host()
	end
	if host then
		return start(host, cwd)
	end
	-- Fixed now: the cwd may change while the host is being resolved
	local dir = cwd or vim.uv.cwd() or "."
	resolve_host(dir, function(err, resolved)
		if not resolved then
			return callback(err, nil)
		end
		start(resolved, dir)
	end)
end

--- Run a gh command and parse the JSON output.
--- @param args string[] arguments to pass to `gh`
--- @param callback fun(err: string|nil, data: table|nil)
--- @param stdin string|nil optional stdin data
--- @param cwd string|nil working directory for repository resolution
function M.run_json(args, callback, stdin, cwd)
	M.run(args, function(err, stdout)
		if err then
			return callback(err, nil)
		end
		local ok, parsed = pcall(vim.json.decode, stdout)
		if not ok then
			return callback("JSON parse error: " .. tostring(parsed), nil)
		end
		callback(nil, parsed)
	end, stdin, cwd)
end

--- Parse commits API response into PR info format.
--- Prefers open PRs when multiple results exist.
--- @param data table[]|nil array of PR objects from commits/{sha}/pulls API
--- @return table|nil pr_info {number, baseRefName, baseRefOid?, headRefName, url, state, title?} or nil
function M.parse_pr_from_commit_api(data)
	if not data or #data == 0 then
		return nil
	end
	-- Prefer open PR
	local pr = data[1]
	for _, p in ipairs(data) do
		if p.state == "open" then
			pr = p
			break
		end
	end
	return {
		number = pr.number,
		baseRefName = (pr.base and pr.base.ref) or "",
		-- Same field name as `gh pr view --json baseRefOid`
		baseRefOid = type(pr.base) == "table" and type(pr.base.sha) == "string" and pr.base.sha or nil,
		headRefName = (pr.head and pr.head.ref) or "",
		url = pr.html_url,
		state = pr.state,
		title = type(pr.title) == "string" and pr.title or nil,
	}
end

-- Prefix of the get_pr_by_commit error for a commit with no PR (see is_no_pr_error).
local NO_PR_FOR_COMMIT = "No PR found for commit "

--- Find PR associated with a commit SHA (fallback for detached HEAD).
--- @param sha string commit SHA
--- @param callback fun(err: string|nil, data: table|nil)
function M.get_pr_by_commit(sha, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/commits/" .. sha .. "/pulls",
	}, function(err, data)
		if err then
			return callback(err, nil)
		end
		local pr_info = M.parse_pr_from_commit_api(data)
		if not pr_info then
			return callback(NO_PR_FOR_COMMIT .. sha:sub(1, 7), nil)
		end
		callback(nil, pr_info)
	end)
end

--- Fields of the PR lookup that starts a review (`get_pr_info`).
M.PR_INFO_FIELDS = "number,baseRefName,baseRefOid,headRefName,url,state,title"
--- Fields of the PR overview's body request (`get_pr_overview`). The
--- reviewers and the CI checks are fetched on their own (get_pr_reviewers,
--- get_pr_checks), so the body arrives as soon as possible. `commits` is
--- requested only for its length (the frontmatter's `commit_count`): gh has no
--- field for the count alone, and returns only the first 100 commits.
M.PR_OVERVIEW_FIELDS = "number,title,body,labels,assignees,state,isDraft,author,"
	.. "baseRefName,headRefName,url,additions,deletions,changedFiles,commits,reactionGroups"

--- Union of two comma-separated `--json` field lists, in order, without
--- duplicates. Pure.
--- @param a string
--- @param b string
--- @return string
function M.merge_json_fields(a, b)
	local seen, fields = {}, {}
	for _, list in ipairs({ a, b }) do
		for _, field in ipairs(vim.split(list, ",", { trimempty = true })) do
			if not seen[field] then
				seen[field] = true
				table.insert(fields, field)
			end
		end
	end
	return table.concat(fields, ",")
end

--- Get PR info for the current branch.
--- Detects detached HEAD synchronously and uses commit-based lookup directly,
--- avoiding `gh pr view` which may hang without a branch.
--- With `opts.with_overview` the `gh pr view` of a branch also asks for the
--- overview's body fields (`PR_OVERVIEW_FIELDS`), so a review start gets the
--- overview body from the same request; the third callback argument says
--- whether `data` carries them (never on a detached HEAD, whose commit-based
--- lookup returns only the PR info).
--- @param callback fun(err: string|nil, data: table|nil, has_overview: boolean)
--- @param opts { with_overview: boolean|nil }|nil
function M.get_pr_info(callback, opts)
	-- Detect detached HEAD: use commit-based lookup directly
	local ref_result = vim.system({ "git", "symbolic-ref", "--quiet", "HEAD" }, { text = true }):wait()
	if ref_result.code ~= 0 then
		local sha, sha_err = M.get_head_sha()
		if not sha then
			return callback(sha_err or "Not in a git repository", nil, false)
		end
		return M.get_pr_by_commit(sha, function(err, data)
			callback(err, data, false)
		end)
	end
	local with_overview = opts ~= nil and opts.with_overview == true
	local fields = with_overview and M.merge_json_fields(M.PR_INFO_FIELDS, M.PR_OVERVIEW_FIELDS) or M.PR_INFO_FIELDS
	local cwd = vim.uv.cwd()
	M.run_json({ "pr", "view", "--json", fields }, function(err, data)
		-- The PR's URL tells the host, which saves `run` from asking gh for it
		local host = not err and type(data) == "table" and util.parse_repo_url(data.url) or nil
		if cwd and host then
			host_by_cwd[cwd] = host
		end
		callback(err, data, with_overview and not err)
	end)
end

--- Get the list of files changed in a PR.
--- @param pr_number number
--- @param callback fun(err: string|nil, files: table|nil)
function M.get_pr_files(pr_number, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/files",
		"--paginate",
	}, callback)
end

--- Convert a files listing from the GitHub API (`pulls/{pr}/files` or
--- `commits/{sha}`.files) to the changed_files entries used across the plugin.
--- `previous_path` is set only for renamed/copied files, whose base content
--- lives under the old name.
--- @param files table[] API file objects
--- @return table[] changed files { path, previous_path?, status, additions, deletions, patch }
function M.build_changed_files(files)
	local changed = {}
	for _, f in ipairs(files) do
		table.insert(changed, {
			path = f.filename,
			-- JSON null decodes to vim.NIL, so check the type rather than truthiness
			previous_path = type(f.previous_filename) == "string" and f.previous_filename or nil,
			status = f.status,
			additions = f.additions,
			deletions = f.deletions,
			patch = f.patch,
		})
	end
	return changed
end

--- Get review comments on a PR.
--- @param pr_number number
--- @param callback fun(err: string|nil, comments: table|nil)
function M.get_pr_comments(pr_number, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/comments",
		"--paginate",
	}, callback)
end

--- Create a single-line review comment.
--- @param pr_number number
--- @param commit_id string
--- @param path string repo-relative file path
--- @param line number line number in the file
--- @param body string comment body
--- @param callback fun(err: string|nil, data: table|nil)
function M.create_comment(pr_number, commit_id, path, line, body, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/comments",
		"--method",
		"POST",
		"-f",
		"body=" .. body,
		"-f",
		"commit_id=" .. commit_id,
		"-f",
		"path=" .. path,
		"-F",
		"line=" .. line,
		"-f",
		"side=RIGHT",
	}, callback)
end

--- Create a multi-line review comment.
--- @param pr_number number
--- @param commit_id string
--- @param path string repo-relative file path
--- @param start_line number start line number
--- @param end_line number end line number
--- @param body string comment body
--- @param callback fun(err: string|nil, data: table|nil)
function M.create_comment_range(pr_number, commit_id, path, start_line, end_line, body, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/comments",
		"--method",
		"POST",
		"-f",
		"body=" .. body,
		"-f",
		"commit_id=" .. commit_id,
		"-f",
		"path=" .. path,
		"-F",
		"line=" .. end_line,
		"-F",
		"start_line=" .. start_line,
		"-f",
		"side=RIGHT",
		"-f",
		"start_side=RIGHT",
	}, callback)
end

--- Reply to an existing review comment.
--- @param pr_number number
--- @param comment_id number
--- @param body string reply body
--- @param callback fun(err: string|nil, data: table|nil)
function M.reply_to_comment(pr_number, comment_id, body, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/comments/" .. comment_id .. "/replies",
		"--method",
		"POST",
		"-f",
		"body=" .. body,
	}, callback)
end

--- Get extended PR info for overview display.
--- @param callback fun(err: string|nil, data: table|nil)
--- @param pr_number number|nil the PR to view; nil lets gh infer it from the current branch
---   (pass it whenever it is known: `gh pr view` without a number may hang on a detached HEAD)
function M.get_pr_overview(callback, pr_number)
	-- statusCheckRollup and the reviewers are left out, so the overview opens
	-- with the body as soon as possible: get_pr_checks and get_pr_reviewers
	-- fill CI STATUS and REVIEWERS in later.
	local fields = M.PR_OVERVIEW_FIELDS
	local args = { "pr", "view" }
	if pr_number then
		table.insert(args, tostring(pr_number))
	end
	vim.list_extend(args, { "--json", fields })
	M.run_json(args, callback)
end

--- Get the PR's reviewers (`reviewRequests`, `latestReviews`) on their own, so
--- the overview does not wait for them. JSON nulls are normalized to empty lists.
--- @param pr_number number|nil PR number (nil to use current branch's PR)
--- @param callback fun(err: string|nil, reviewers: { reviewRequests: table[], latestReviews: table[] }|nil)
function M.get_pr_reviewers(pr_number, callback)
	local args = { "pr", "view" }
	if pr_number then
		table.insert(args, tostring(pr_number))
	end
	vim.list_extend(args, { "--json", "reviewRequests,latestReviews" })
	M.run_json(args, function(err, data)
		if err then
			return callback(err, nil)
		end
		data = type(data) == "table" and data or {}
		local requests, reviews = data.reviewRequests, data.latestReviews
		callback(nil, {
			reviewRequests = type(requests) == "table" and requests or {},
			latestReviews = type(reviews) == "table" and reviews or {},
		})
	end)
end

--- Get the PR's CI checks (`statusCheckRollup`) on their own, so the overview
--- does not wait for them. JSON null is normalized to an empty list.
--- @param pr_number number|nil PR number (nil to use current branch's PR)
--- @param callback fun(err: string|nil, checks: table[]|nil)
function M.get_pr_checks(pr_number, callback)
	local args = { "pr", "view" }
	if pr_number then
		table.insert(args, tostring(pr_number))
	end
	vim.list_extend(args, { "--json", "statusCheckRollup" })
	M.run_json(args, function(err, data)
		if err then
			return callback(err, nil)
		end
		local checks = type(data) == "table" and data.statusCheckRollup or nil
		callback(nil, type(checks) == "table" and checks or {})
	end)
end

--- Get issue-level comments on a PR (non-code-bound comments).
--- @param pr_number number
--- @param callback fun(err: string|nil, comments: table|nil)
function M.get_issue_comments(pr_number, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/issues/" .. pr_number .. "/comments",
		"--paginate",
	}, callback)
end

--- Create an issue-level comment on a PR.
--- @param pr_number number
--- @param body string comment body
--- @param callback fun(err: string|nil, data: table|nil)
function M.create_issue_comment(pr_number, body, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/issues/" .. pr_number .. "/comments",
		"--method",
		"POST",
		"-f",
		"body=" .. body,
	}, callback)
end

--- Update an issue-level comment.
--- @param comment_id number
--- @param body string new comment body
--- @param callback fun(err: string|nil, data: table|nil)
function M.update_issue_comment(comment_id, body, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/issues/comments/" .. comment_id,
		"--method",
		"PATCH",
		"-f",
		"body=" .. body,
	}, callback)
end

--- Delete an issue-level comment.
--- @param comment_id number
--- @param callback fun(err: string|nil)
function M.delete_issue_comment(comment_id, callback)
	M.run({
		"api",
		"repos/{owner}/{repo}/issues/comments/" .. comment_id,
		"--method",
		"DELETE",
	}, function(err, _)
		callback(err)
	end)
end

--- Path prefix of a repository REST endpoint: the given `owner/repo`, or
--- gh's `{owner}/{repo}` template resolved from the working directory. The
--- overview editors pass the PR's own repository so a `:cd` into another
--- repository while a picker is open cannot retarget the request. A
--- `host/owner/repo` (GitHub Enterprise, see `drafts.repo_slug`) becomes
--- `//host/repos/owner/repo`, which `run` turns into `--hostname host`.
--- @param repo string|nil `owner/repo` or `host/owner/repo`
--- @return string
function M.build_repo_api_path(repo)
	local owner, name, host = M.parse_repo_slug(repo)
	if host then
		return "//" .. host .. "/repos/" .. owner .. "/" .. name
	end
	return "repos/" .. (repo or "{owner}/{repo}")
end

--- Get repository collaborators (for @mention completion and the overview's
--- reviewer picker).
--- @param callback fun(err: string|nil, data: table|nil)
--- @param cwd string|nil working directory for repository resolution
--- @param repo string|nil `owner/repo`; overrides the cwd-based resolution
function M.get_collaborators(callback, cwd, repo)
	M.run_json({
		"api",
		M.build_repo_api_path(repo) .. "/collaborators",
		"--paginate",
	}, callback, nil, cwd)
end

--- Build the GraphQL query string for fetching PR viewed files.
--- @param owner string
--- @param repo string
--- @param pr_number number
--- @param cursor string|nil pagination cursor
--- @return string query
function M.build_viewed_files_query(owner, repo, pr_number, cursor)
	local after = cursor and ('"' .. cursor .. '"') or "null"
	return string.format(
		[[
query {
  repository(owner: "%s", name: "%s") {
    pullRequest(number: %d) {
      id
      files(first: 100, after: %s) {
        pageInfo { hasNextPage endCursor }
        nodes { path viewerViewedState }
      }
    }
  }
}]],
		owner,
		repo,
		pr_number,
		after
	)
end

--- Parse viewed files from GraphQL response into a path->state map.
--- @param data table GraphQL response data
--- @return table<string, string> viewed_map, string|nil pr_node_id, boolean has_next, string|nil end_cursor
function M.parse_viewed_files_response(data)
	local pr = data.data and data.data.repository and data.data.repository.pullRequest
	if not pr then
		return {}, nil, false, nil
	end
	local viewed_map = {}
	local files = pr.files
	if files and files.nodes then
		for _, node in ipairs(files.nodes) do
			viewed_map[node.path] = node.viewerViewedState
		end
	end
	local page_info = files and files.pageInfo or {}
	return viewed_map, pr.id, page_info.hasNextPage or false, page_info.endCursor
end

--- Split an `owner/repo` or `host/owner/repo` slug.
--- @param repo string|nil
--- @return string|nil owner, string|nil name, string|nil host (all nil for anything else)
function M.parse_repo_slug(repo)
	if type(repo) ~= "string" then
		return nil, nil
	end
	local owner, name = repo:match("^([^/%s]+)/([^/%s]+)$")
	if owner then
		return owner, name, nil
	end
	local host
	host, owner, name = repo:match("^([^/%s]+)/([^/%s]+)/([^/%s]+)$")
	return owner, name, host
end

--- Get the owner and repo name: from `repo` (`owner/repo`, e.g. the review
--- session's PR URL slug) when given, which saves a `gh repo view` round trip,
--- else from gh CLI (the cwd's repository).
--- @param callback fun(err: string|nil, owner: string|nil, repo: string|nil)
--- @param repo string|nil `owner/repo`
function M.get_repo_owner(callback, repo)
	local owner, name = M.parse_repo_slug(repo)
	if owner then
		callback(nil, owner, name)
		return
	end
	M.run_json({ "repo", "view", "--json", "owner,name" }, function(err, data)
		if err then
			return callback(err)
		end
		callback(nil, data.owner.login, data.name)
	end)
end

--- Fetch viewed state for all changed files in a PR (with pagination).
--- @param pr_number number
--- @param callback fun(err: string|nil, viewed_map: table<string, string>|nil, pr_node_id: string|nil)
--- @param repo_slug string|nil `owner/repo` of the PR (skips the `gh repo view` lookup)
function M.get_pr_viewed_files(pr_number, callback, repo_slug)
	M.get_repo_owner(function(owner_err, owner, repo)
		if owner_err then
			return callback(owner_err)
		end

		local all_viewed = {}
		local node_id = nil

		local function fetch_page(cursor)
			local query = M.build_viewed_files_query(owner, repo, pr_number, cursor)
			M.run_json({ "api", "graphql", "-f", "query=" .. query }, function(err, data)
				if err then
					return callback(err)
				end
				local viewed_map, pr_id, has_next, end_cursor = M.parse_viewed_files_response(data)
				if pr_id then
					node_id = pr_id
				end
				for path, state in pairs(viewed_map) do
					all_viewed[path] = state
				end
				if has_next and end_cursor then
					fetch_page(end_cursor)
				else
					callback(nil, all_viewed, node_id)
				end
			end)
		end

		fetch_page(nil)
	end, repo_slug)
end

--- Mark a file as viewed in a PR.
--- @param pr_node_id string GraphQL node ID of the PR
--- @param path string repo-relative file path
--- @param callback fun(err: string|nil)
function M.mark_file_viewed(pr_node_id, path, callback)
	local query = [[
mutation($prId: ID!, $path: String!) {
  markFileAsViewed(input: {pullRequestId: $prId, path: $path}) {
    pullRequest { id }
  }
}]]
	M.run_json(
		{ "api", "graphql", "-f", "query=" .. query, "-f", "prId=" .. pr_node_id, "-f", "path=" .. path },
		function(err, _)
			callback(err)
		end
	)
end

--- Unmark a file as viewed in a PR.
--- @param pr_node_id string GraphQL node ID of the PR
--- @param path string repo-relative file path
--- @param callback fun(err: string|nil)
function M.unmark_file_viewed(pr_node_id, path, callback)
	local query = [[
mutation($prId: ID!, $path: String!) {
  unmarkFileAsViewed(input: {pullRequestId: $prId, path: $path}) {
    pullRequest { id }
  }
}]]
	M.run_json(
		{ "api", "graphql", "-f", "query=" .. query, "-f", "prId=" .. pr_node_id, "-f", "path=" .. path },
		function(err, _)
			callback(err)
		end
	)
end

--- Get repository issues and PRs (for #reference completion).
--- @param callback fun(err: string|nil, data: table|nil)
--- @param cwd string|nil working directory for repository resolution
function M.get_repo_issues(callback, cwd)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/issues?state=all&per_page=100&sort=updated&direction=desc",
	}, callback, nil, cwd)
end

--- Get the list of commits in a PR.
--- @param pr_number number
--- @param callback fun(err: string|nil, commits: table|nil)
--- @param cwd string|nil working directory for repository resolution
function M.get_pr_commits(pr_number, callback, cwd)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/commits",
		"--paginate",
	}, callback, nil, cwd)
end

--- Get the files changed in a specific commit.
--- @param commit_sha string
--- @param callback fun(err: string|nil, files: table|nil)
function M.get_commit_files(commit_sha, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/commits/" .. commit_sha,
	}, function(err, data)
		if err then
			return callback(err, nil)
		end
		callback(nil, data.files)
	end)
end

--- Parse raw commit API objects into normalized entries.
--- @param raw_commits table[] array of commit objects from GitHub API
--- @return table[] entries array of { sha, short_sha, message, author_name, date }
function M.parse_commit_entries(raw_commits)
	local entries = {}
	for _, c in ipairs(raw_commits) do
		local commit = c.commit or {}
		local author = commit.author or {}
		local message = commit.message or ""
		-- Use only the first line of the commit message
		local first_line = message:match("^([^\n]*)") or message
		table.insert(entries, {
			sha = c.sha,
			short_sha = (c.sha or ""):sub(1, 7),
			message = first_line,
			author_name = author.name or "",
			date = author.date or "",
		})
	end
	return entries
end

--- Get the HEAD commit SHA (synchronous, local git operation).
--- @return string|nil sha, string|nil err
function M.get_head_sha()
	local result = vim.system({ "git", "rev-parse", "HEAD" }, { text = true }):wait()
	if result.code == 0 then
		return vim.trim(result.stdout), nil
	end
	return nil, "Failed to get HEAD SHA"
end

--- Callbacks waiting for a reviews listing in flight, by PR number and cwd.
--- @type table<string, function[]>
local reviews_in_flight = {}

--- Get all reviews on a PR.
--- Paginated: the endpoint returns reviews oldest first, 30 per page, and
--- every standalone review comment creates one COMMENTED review, so on a
--- long-reviewed PR the viewer's pending review (the newest) sits past the
--- first page and would otherwise never be detected.
--- A call while the same listing (same PR, same cwd) is still in flight
--- joins it instead of sending a second request: a review start asks for it
--- twice at once (pending review detection and the overview's review bodies).
--- @param pr_number number
--- @param callback fun(err: string|nil, reviews: table|nil)
function M.get_reviews(pr_number, callback)
	local key = tostring(pr_number) .. "\0" .. vim.fn.getcwd()
	local waiting = reviews_in_flight[key]
	if waiting then
		table.insert(waiting, callback)
		return
	end
	waiting = { callback }
	reviews_in_flight[key] = waiting
	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/reviews",
		"--paginate",
	}, function(err, reviews)
		reviews_in_flight[key] = nil
		for _, cb in ipairs(waiting) do
			cb(err, reviews)
		end
	end)
end

--- Get comments for a specific review (paginated, 30 per page otherwise).
--- @param pr_number number
--- @param review_id number
--- @param callback fun(err: string|nil, comments: table|nil)
function M.get_review_comments(pr_number, review_id, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/reviews/" .. review_id .. "/comments",
		"--paginate",
	}, callback)
end

--- Delete a review (only pending reviews can be deleted).
--- @param pr_number number
--- @param review_id number
--- @param callback fun(err: string|nil)
function M.delete_review(pr_number, review_id, callback)
	M.run({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/reviews/" .. review_id,
		"--method",
		"DELETE",
	}, function(err, _)
		callback(err)
	end)
end

--- Create a pending review with comments (no event = PENDING state).
--- @param pr_number number
--- @param commit_id string HEAD commit SHA
--- @param review_comments table[] array of {path, line, start_line?, body, side?}
--- @param callback fun(err: string|nil, data: table|nil)
function M.create_pending_review(pr_number, commit_id, review_comments, callback)
	local payload = {
		commit_id = commit_id,
		comments = review_comments,
	}
	local json_payload = vim.json.encode(payload)

	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/reviews",
		"--method",
		"POST",
		"--input",
		"-",
	}, callback, json_payload)
end

--- Request a review from users. For a user who has already reviewed, this is
--- a re-request; the endpoint is the same.
--- @param pr_number number
--- @param reviewers string[] logins to re-request; an empty list yields an error callback
--- @param callback fun(err: string|nil, data: table|nil)
--- @param repo string|nil `owner/repo` (see build_repo_api_path)
function M.re_request_review(pr_number, reviewers, callback, repo)
	-- An empty Lua table encodes as a JSON object, not an array; reject it
	-- instead of sending a malformed payload.
	if #reviewers == 0 then
		callback("reviewers must be non-empty", nil)
		return
	end

	local json_payload = vim.json.encode({ reviewers = reviewers })

	M.run_json({
		"api",
		M.build_repo_api_path(repo) .. "/pulls/" .. pr_number .. "/requested_reviewers",
		"--method",
		"POST",
		"--input",
		"-",
	}, callback, json_payload)
end

--- Remove users from a PR's requested reviewers.
--- @param pr_number number
--- @param reviewers string[] logins to remove; an empty list yields an error callback
--- @param callback fun(err: string|nil, data: table|nil)
--- @param repo string|nil `owner/repo` (see build_repo_api_path)
function M.remove_review_request(pr_number, reviewers, callback, repo)
	-- Same guard as re_request_review: an empty table encodes as `{}`.
	if #reviewers == 0 then
		callback("reviewers must be non-empty", nil)
		return
	end

	M.run_json({
		"api",
		M.build_repo_api_path(repo) .. "/pulls/" .. pr_number .. "/requested_reviewers",
		"--method",
		"DELETE",
		"--input",
		"-",
	}, callback, vim.json.encode({ reviewers = reviewers }))
end

--- Percent-encode a string for use as one URL path segment (RFC 3986
--- unreserved characters are kept). Label names may contain spaces, `/`,
--- `:` or multibyte characters, which would otherwise break the path.
--- @param s string
--- @return string
function M.build_path_segment(s)
	-- Explicit ASCII class rather than %w, whose meaning follows the C locale.
	return (s:gsub("[^A-Za-z0-9%-%._~]", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

--- Get every label defined in the repository.
--- @param callback fun(err: string|nil, labels: table[]|nil)
--- @param repo string|nil `owner/repo` (see build_repo_api_path)
function M.get_repo_labels(callback, repo)
	M.run_json({
		"api",
		M.build_repo_api_path(repo) .. "/labels",
		"--paginate",
	}, callback)
end

--- Add labels to a PR (labels already on it are kept).
--- @param pr_number number
--- @param names string[] label names; an empty list yields an error callback
--- @param callback fun(err: string|nil, data: table|nil)
--- @param repo string|nil `owner/repo` (see build_repo_api_path)
function M.add_labels(pr_number, names, callback, repo)
	if #names == 0 then
		callback("labels must be non-empty", nil)
		return
	end

	M.run_json({
		"api",
		M.build_repo_api_path(repo) .. "/issues/" .. pr_number .. "/labels",
		"--method",
		"POST",
		"--input",
		"-",
	}, callback, vim.json.encode({ labels = names }))
end

--- Remove one label from a PR.
--- @param pr_number number
--- @param name string label name
--- @param callback fun(err: string|nil, data: table|nil)
--- @param repo string|nil `owner/repo` (see build_repo_api_path)
function M.remove_label(pr_number, name, callback, repo)
	M.run_json({
		"api",
		M.build_repo_api_path(repo) .. "/issues/" .. pr_number .. "/labels/" .. M.build_path_segment(name),
		"--method",
		"DELETE",
	}, callback)
end

--- List the reactions of a comment (`<comment path>/reactions`, from
--- `reactions.find_reaction_target`).
--- @param path string REST path of the comment's reactions
--- @param callback fun(err: string|nil, data: table|nil)
function M.get_reactions(path, callback)
	M.run_json({ "api", path, "--paginate" }, callback)
end

--- Add the viewer's reaction `content` (`+1`, `heart`, …) to a comment.
--- @param path string REST path of the comment's reactions
--- @param content string
--- @param callback fun(err: string|nil, data: table|nil)
function M.add_reaction(path, content, callback)
	M.run_json({ "api", path, "--method", "POST", "-f", "content=" .. content }, callback)
end

--- Remove one of the viewer's reactions (DELETE answers 204 without a body,
--- so the output is not parsed).
--- @param path string REST path of the comment's reactions
--- @param reaction_id number
--- @param callback fun(err: string|nil)
function M.remove_reaction(path, reaction_id, callback)
	M.run({ "api", path .. "/" .. string.format("%d", reaction_id), "--method", "DELETE" }, function(err)
		callback(err)
	end)
end

--- The reactions of a GraphQL `Reactable` (a submitted review, whose REST API
--- has no reactions endpoint), one page of 100 after `$cursor`.
M.SUBJECT_REACTIONS_QUERY = [[
query($id: ID!, $cursor: String) {
  node(id: $id) {
    ... on Reactable {
      reactions(first: 100, after: $cursor) {
        pageInfo { hasNextPage endCursor }
        nodes { databaseId content user { login } }
      }
    }
  }
}]]

--- One page of SUBJECT_REACTIONS_QUERY as a REST reactions listing
--- (`{ id, content, user = { login } }`, `content` mapped from the GraphQL
--- enum through `enum_to_content`, unknown ones skipped). `id` is the
--- reaction's `databaseId` (0 when GraphQL gives none; removal goes by
--- content, not id). A missing node, or one that is not a Reactable, is an
--- error. Nested fields may be JSON null, so they are type-checked. Pure.
--- @param data any
--- @param enum_to_content table<string, string> e.g. `THUMBS_UP` → `+1`
--- @return table[]|nil list
--- @return boolean has_next
--- @return string|nil end_cursor
--- @return string|nil err
function M.parse_subject_reactions(data, enum_to_content)
	local node = type(data) == "table" and type(data.data) == "table" and data.data.node or nil
	local reactions = type(node) == "table" and node.reactions or nil
	if type(reactions) ~= "table" then
		return nil, false, nil, "Reactions not found for this review"
	end
	local list = {}
	for _, r in ipairs(type(reactions.nodes) == "table" and reactions.nodes or {}) do
		local content = type(r) == "table" and enum_to_content[r.content] or nil
		if content then
			local user = type(r.user) == "table" and type(r.user.login) == "string" and { login = r.user.login } or nil
			table.insert(list, {
				id = type(r.databaseId) == "number" and r.databaseId or 0,
				content = content,
				user = user,
			})
		end
	end
	local page = type(reactions.pageInfo) == "table" and reactions.pageInfo or {}
	local cursor = type(page.endCursor) == "string" and page.endCursor or nil
	return list, page.hasNextPage == true and cursor ~= nil, cursor, nil
end

--- List every reaction of the GraphQL node `node_id` (a submitted review) as
--- a REST reactions listing (parse_subject_reactions), following the pages.
--- @param node_id string
--- @param enum_to_content table<string, string>
--- @param callback fun(err: string|nil, list: table[]|nil)
function M.get_subject_reactions(node_id, enum_to_content, callback)
	local all = {}
	local function fetch_page(cursor)
		local args = { "api", "graphql", "-f", "query=" .. M.SUBJECT_REACTIONS_QUERY, "-f", "id=" .. node_id }
		if cursor then
			vim.list_extend(args, { "-f", "cursor=" .. cursor })
		end
		M.run_json(args, function(err, data)
			if err then
				return callback(err, nil)
			end
			local list, has_next, end_cursor, parse_err = M.parse_subject_reactions(data, enum_to_content)
			if parse_err then
				return callback(parse_err, nil)
			end
			vim.list_extend(all, list)
			if has_next then
				fetch_page(end_cursor)
			else
				callback(nil, all)
			end
		end)
	end
	fetch_page(nil)
end

--- The reaction counts (`reactionGroups`) of submitted reviews, looked up by
--- their GraphQL node IDs: `pulls/{pr}/reviews` carries no reactions.
M.REVIEW_REACTIONS_QUERY = [[
query($ids: [ID!]!) {
  nodes(ids: $ids) {
    ... on PullRequestReview { id reactionGroups { content users { totalCount } } }
  }
}]]

--- The most node IDs one `nodes(ids:)` query takes (GitHub's limit).
M.REVIEW_REACTIONS_BATCH = 100

--- REVIEW_REACTIONS_QUERY's answer as node ID → `reactionGroups`. Nodes that
--- are null (deleted) or carry no list are skipped. Pure.
--- @param data any
--- @return table<string, table>
function M.parse_review_reaction_groups(data)
	local map = {}
	local nodes = type(data) == "table" and type(data.data) == "table" and data.data.nodes or nil
	for _, node in ipairs(type(nodes) == "table" and nodes or {}) do
		if type(node) == "table" and type(node.id) == "string" and type(node.reactionGroups) == "table" then
			map[node.id] = node.reactionGroups
		end
	end
	return map
end

--- The `reactionGroups` of every review in `node_ids` (node ID → groups),
--- REVIEW_REACTIONS_BATCH IDs per query, one query after another. No query
--- runs for an empty list.
--- @param node_ids string[]
--- @param callback fun(err: string|nil, map: table<string, table>|nil)
function M.get_review_reaction_groups(node_ids, callback)
	local map = {}
	local function fetch_batch(first)
		if first > #node_ids then
			return callback(nil, map)
		end
		local args = { "api", "graphql", "-f", "query=" .. M.REVIEW_REACTIONS_QUERY }
		for i = first, math.min(first + M.REVIEW_REACTIONS_BATCH - 1, #node_ids) do
			vim.list_extend(args, { "-f", "ids[]=" .. node_ids[i] })
		end
		M.run_json(args, function(err, data)
			if err then
				return callback(err, nil)
			end
			for id, groups in pairs(M.parse_review_reaction_groups(data)) do
				map[id] = groups
			end
			fetch_batch(first + M.REVIEW_REACTIONS_BATCH)
		end)
	end
	fetch_batch(1)
end

--- The `addReaction` / `removeReaction` mutation on a GraphQL `Reactable`.
--- @param add boolean
--- @return string
function M.build_reaction_mutation(add)
	local name = add and "addReaction" or "removeReaction"
	return string.format(
		[[
mutation($id: ID!, $content: ReactionContent!) {
  %s(input: {subjectId: $id, content: $content}) {
    reaction { content }
  }
}]],
		name
	)
end

--- Add (`add`) or remove the viewer's reaction `enum` (`THUMBS_UP`, …) on
--- the GraphQL node `node_id` (a submitted review).
--- @param node_id string
--- @param enum string GraphQL ReactionContent
--- @param add boolean
--- @param callback fun(err: string|nil)
function M.set_subject_reaction(node_id, enum, add, callback)
	M.run_json({
		"api",
		"graphql",
		"-f",
		"query=" .. M.build_reaction_mutation(add),
		"-f",
		"id=" .. node_id,
		"-f",
		"content=" .. enum,
	}, function(err)
		callback(err)
	end)
end

--- Submit an existing pending review.
--- @param pr_number number
--- @param review_id number
--- @param event string "COMMENT", "APPROVE", or "REQUEST_CHANGES"
--- @param body string|nil review body (optional)
--- @param callback fun(err: string|nil, data: table|nil)
function M.submit_review(pr_number, review_id, event, body, callback)
	local payload = {
		event = event,
	}
	if body and body ~= "" then
		payload.body = body
	end
	local json_payload = vim.json.encode(payload)

	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/reviews/" .. review_id .. "/events",
		"--method",
		"POST",
		"--input",
		"-",
	}, callback, json_payload)
end

--- Create a PR review with comments.
--- @param pr_number number
--- @param commit_id string HEAD commit SHA
--- @param body string|nil review body (optional)
--- @param event string "COMMENT", "APPROVE", or "REQUEST_CHANGES"
--- @param review_comments table[] array of {path, line, start_line?, body}
--- @param callback fun(err: string|nil, data: table|nil)
function M.create_review(pr_number, commit_id, body, event, review_comments, callback)
	local payload = {
		commit_id = commit_id,
		event = event,
		comments = review_comments,
	}
	if body and body ~= "" then
		payload.body = body
	end
	local json_payload = vim.json.encode(payload)

	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/" .. pr_number .. "/reviews",
		"--method",
		"POST",
		"--input",
		"-",
	}, callback, json_payload)
end

--- Create a draft PR on the current branch.
--- @param title string PR title
--- @param body string PR body
--- @param attachments string[]|nil local file paths to upload via --attach (requires gh >= 2.99.0)
--- @param base string|nil base branch name; nil lets gh pick the repository default
--- @param callback fun(err: string|nil, data: table|nil)
function M.create_draft_pr(title, body, attachments, base, callback)
	local args = { "pr", "create", "--draft", "--title", title, "--body", body }
	if base and base ~= "" then
		vim.list_extend(args, { "--base", base })
	end
	for _, path in ipairs(attachments or {}) do
		vim.list_extend(args, { "--attach", path })
	end
	M.run(args, function(err, stdout)
		if err then
			callback(err, nil)
			return
		end
		local url = stdout and vim.trim(stdout) or ""
		callback(nil, { url = url })
	end)
end

local OPEN_PR_STACK_QUERY = [[
query($owner: String!, $name: String!, $ref: String!) {
  repository(owner: $owner, name: $name) {
    ref(qualifiedName: $ref) {
      associatedPullRequests(states: OPEN, first: 1) {
        nodes {
          url baseRefName stackEntry { position }
          stack { number size entries(last: 1) { nodes { pullRequest { url headRefName } } } }
        }
      }
    }
  }
}]]

--- Parse the top PR of a GraphQL `PullRequestStack` fetched with `entries(last: 1)`.
--- @param stack table|nil `stack` object
--- @return table|nil { url: string, branch: string }, nil when missing or malformed
function M.parse_stack_top(stack)
	local entries = type(stack) == "table" and stack.entries
	local nodes = type(entries) == "table" and entries.nodes
	local node = type(nodes) == "table" and nodes[#nodes]
	local pr = type(node) == "table" and node.pullRequest
	if type(pr) ~= "table" or type(pr.url) ~= "string" or type(pr.headRefName) ~= "string" then
		return nil
	end
	return { url = pr.url, branch = pr.headRefName }
end

--- Parse the `get_open_pr_stack` GraphQL response.
--- The PRs come from the branch ref of this repository
--- (`ref.associatedPullRequests`), so PRs opened from forks with a branch of
--- the same name never appear and need no filtering.
--- @param data table|nil decoded response
--- @return table|nil info { url: string, base_ref: string|nil, stack_number: number|nil,
---   stack_size: number|nil, stack_position: number|nil (1-based, bottom first),
---   stack_top: { url: string, branch: string }|nil (the PR at the top of the stack) }, nil when there is no open PR
--- @return string|nil error when the PR exists but its stack membership is unknown
function M.parse_open_pr_stack(data)
	local repo = type(data) == "table" and type(data.data) == "table" and data.data.repository
	local ref = type(repo) == "table" and repo.ref
	local prs = type(ref) == "table" and ref.associatedPullRequests
	local nodes = type(prs) == "table" and prs.nodes
	local node = type(nodes) == "table" and nodes[1]
	if type(node) ~= "table" or type(node.url) ~= "string" then
		return nil
	end
	local function number_field(t, key)
		return type(t) == "table" and type(t[key]) == "number" and t[key] or nil
	end
	-- Only an explicit JSON null means no stack. Missing fields or a partial
	-- stack object cannot authorize creating a new stack for this parent.
	if
		node.stack == nil
		or (
			not util.is_null(node.stack)
			and (
				not number_field(node.stack, "number")
				or not number_field(node.stack, "size")
				or not number_field(node.stackEntry, "position")
			)
		)
	then
		return nil, "Incomplete stack information for the parent PR"
	end
	return {
		url = node.url,
		base_ref = type(node.baseRefName) == "string" and node.baseRefName or nil,
		stack_number = number_field(node.stack, "number"),
		stack_size = number_field(node.stack, "size"),
		stack_position = number_field(node.stackEntry, "position"),
		stack_top = M.parse_stack_top(node.stack),
	}
end

--- Get the open PR whose head is `branch`, with the GitHub stack it belongs to.
--- A missing PR is an empty result rather than an error, so "no PR" and a
--- failed lookup (auth, network, ...) reach the caller separately.
--- @param branch string head branch name
--- @param callback fun(err: string|nil, info: table|nil) err is set only when the lookup failed;
---   info is the `parse_open_pr_stack` result (stack fields nil when the PR is in no stack),
---   nil when there is no open PR
function M.get_open_pr_stack(branch, callback)
	M.run_json({
		"api",
		"graphql",
		"-F",
		"owner={owner}",
		"-F",
		"name={repo}",
		"-f",
		"ref=refs/heads/" .. branch,
		"-f",
		"query=" .. OPEN_PR_STACK_QUERY,
	}, function(err, data)
		if err then
			callback(err, nil)
			return
		end
		local info, parse_err = M.parse_open_pr_stack(data)
		callback(parse_err, info)
	end)
end

-- `first: 100`: a stack taller than that loses its top PRs in the picker
local PR_STACK_QUERY = [[
query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      stack {
        entries(first: 100) {
          nodes { pullRequest { number title state headRefName baseRefName } }
        }
      }
    }
  }
}]]

--- Parse the `get_pr_stack` GraphQL response.
--- Entries come bottom first (the order `entries(last: 1)` relies on for the top).
--- Malformed nodes are skipped.
--- @param data table|nil decoded response
--- @return table[]|nil prs { number, title, state, head_ref, base_ref }[] bottom first,
---   nil when the PR is in no stack
function M.parse_pr_stack(data)
	local repo = type(data) == "table" and type(data.data) == "table" and data.data.repository
	local pr = type(repo) == "table" and repo.pullRequest
	local stack = type(pr) == "table" and pr.stack
	local entries = type(stack) == "table" and stack.entries
	local nodes = type(entries) == "table" and entries.nodes
	if type(nodes) ~= "table" then
		return nil
	end
	local prs = {}
	for _, node in ipairs(nodes) do
		local p = type(node) == "table" and node.pullRequest
		if type(p) == "table" and type(p.number) == "number" and type(p.headRefName) == "string" then
			table.insert(prs, {
				number = p.number,
				title = type(p.title) == "string" and p.title or "",
				state = type(p.state) == "string" and p.state or "",
				head_ref = p.headRefName,
				base_ref = type(p.baseRefName) == "string" and p.baseRefName or "",
			})
		end
	end
	return prs
end

--- Get the GitHub stack the PR belongs to.
--- @param pr_number number
--- @param callback fun(err: string|nil, prs: table[]|nil) prs is the `parse_pr_stack` result
---   (nil when the PR is in no stack); err is set only when the lookup failed
function M.get_pr_stack(pr_number, callback)
	M.run_json({
		"api",
		"graphql",
		"-F",
		"owner={owner}",
		"-F",
		"name={repo}",
		"-F",
		"number=" .. pr_number,
		"-f",
		"query=" .. PR_STACK_QUERY,
	}, function(err, data)
		if err then
			callback(err, nil)
			return
		end
		callback(nil, M.parse_pr_stack(data))
	end)
end

--- Check out a PR's head branch in the current worktree (`gh pr checkout`).
--- @param pr_number number
--- @param callback fun(err: string|nil)
function M.checkout_pr(pr_number, callback)
	M.run({ "pr", "checkout", tostring(pr_number) }, function(err)
		callback(err)
	end)
end

--- Link PRs into a GitHub stacked PR chain via the gh-stack extension
--- (`gh stack link`, which does not depend on gh-stack's local tracking state).
--- `refs` are PR URLs in stack order (bottom → top); a first ref that is an
--- existing stack number appends the rest to the top of that stack. Without a
--- stack number, gh-stack creates a new stack, or updates the stack the PRs
--- belong to only when every PR already in it is listed.
--- @param refs string[] stack number and/or PR URLs
--- @param base string|nil base branch for the bottom of a new stack (`--base`; gh-stack
---   defaults to the default branch and retargets the bottom PR to it)
--- @param callback fun(err: string|nil)
function M.link_stack(refs, base, callback)
	local args = { "stack", "link" }
	if base then
		vim.list_extend(args, { "--base", base })
	end
	vim.list_extend(args, refs)
	M.run(args, function(err)
		callback(err)
	end)
end

--- Check the stack command and repository API without creating or changing PRs.
--- A successful read does not guarantee a later stack mutation will succeed.
--- @param callback fun(err: string|nil)
function M.check_stack_available(callback)
	M.run({ "stack", "link", "--help" }, function(err)
		if err then
			callback("gh stack link is unavailable: " .. err)
			return
		end
		-- This is a capability probe, not a listing: one result is sufficient.
		M.run({ "api", "repos/{owner}/{repo}/stacks?per_page=1" }, function(api_err)
			callback(api_err and ("Cannot access repository stacks: " .. api_err) or nil)
		end)
	end)
end

--- Get the authenticated GitHub username.
--- @param callback fun(err: string|nil, login: string|nil)
function M.get_authenticated_user(callback)
	M.run({ "api", "user", "--jq", ".login" }, function(err, stdout)
		if err then
			return callback(err, nil)
		end
		callback(nil, stdout and vim.trim(stdout) or nil)
	end)
end

--- Update a review comment body.
--- @param comment_id number
--- @param body string new comment body
--- @param callback fun(err: string|nil, data: table|nil)
function M.update_comment(comment_id, body, callback)
	M.run_json({
		"api",
		"repos/{owner}/{repo}/pulls/comments/" .. comment_id,
		"--method",
		"PATCH",
		"-f",
		"body=" .. body,
	}, callback)
end

--- Resolve which PR a `gh pr view`-style command should target.
--- An explicit number (or PR URL, which also pins the repository — `gh`
--- resolves a bare number against the cwd's repository, so a `:cd` elsewhere
--- would retarget it) is used as is. On a detached HEAD the number is looked up
--- from the commit, since `gh pr view` without a branch may hang. Otherwise nil
--- is passed on, letting gh pick the current branch's PR.
--- @param pr_number number|string|nil PR number or URL
--- @param callback fun(err: string|nil, pr_number: number|string|nil)
local function resolve_pr_number(pr_number, callback)
	if pr_number then
		return callback(nil, pr_number)
	end
	local ref_result = vim.system({ "git", "symbolic-ref", "--quiet", "HEAD" }, { text = true }):wait()
	if ref_result.code ~= 0 then
		local sha, sha_err = M.get_head_sha()
		if not sha then
			return callback(sha_err or "Not in a git repository", nil)
		end
		return M.get_pr_by_commit(sha, function(err, pr_data)
			if err then
				return callback(err, nil)
			end
			callback(nil, pr_data.number)
		end)
	end
	callback(nil, nil)
end

--- Run `gh pr view --json <fields>` on the PR `resolve_pr_number` picks (an
--- explicit number or URL, the current branch's PR, or the commit's on a
--- detached HEAD, so `gh pr view` never runs bare without a branch). The
--- callback gets the raw decoded JSON; callers normalize the nulls of their
--- own fields.
--- @param pr_number number|string|nil PR number or URL (nil to use current branch's PR)
--- @param fields string comma-separated `--json` fields
--- @param callback fun(err: string|nil, data: table|nil)
local function view_pr(pr_number, fields, callback)
	resolve_pr_number(pr_number, function(resolve_err, num)
		if resolve_err then
			return callback(resolve_err, nil)
		end
		local args = { "pr", "view", "--json", fields }
		if num then
			table.insert(args, 3, tostring(num))
		end
		M.run_json(args, callback)
	end)
end

--- Get PR title and body for editing.
--- When pr_number is nil, detects detached HEAD and resolves PR number first
--- to avoid `gh pr view` hanging without a branch.
--- Includes the PR url so callers can derive the repo slug without an active
--- review session (state.pr_url only exists while a review is active).
--- @param pr_number number|nil PR number (nil to use current branch's PR)
--- @param callback fun(err: string|nil, data: table|nil) data = { title, body, url }
function M.get_pr_title_body(pr_number, callback)
	view_pr(pr_number, "title,body,url", function(err, data)
		if err then
			return callback(err, nil)
		end
		-- JSON null decodes to vim.NIL (truthy userdata), which would slip
		-- through `or ""` and crash string consumers (repo_slug, vim.split)
		callback(nil, {
			title = util.null_to(data.title, ""),
			body = util.null_to(data.body, ""),
			url = util.null_to(data.url),
		})
	end)
end

--- Get the PR's open/closed/merged state and draft flag.
--- @param pr_number number|nil PR number (nil to use current branch's PR)
--- @param callback fun(err: string|nil, data: table|nil) data = { number, state, is_draft, url }
function M.get_pr_state(pr_number, callback)
	view_pr(pr_number, "number,state,isDraft,url", function(err, data)
		if err then
			return callback(err, nil)
		end
		callback(nil, {
			number = util.null_to(data.number),
			state = util.null_to(data.state, ""),
			is_draft = data.isDraft == true,
			url = util.null_to(data.url),
		})
	end)
end

--- Get the PR fields the reviewer / label editors act on, for the
--- `:FudeEditReviewers` / `:FudeEditLabels` commands, which run without an
--- overview (and without a review session). A review session passes its PR
--- URL, so a `:cd` into another repository cannot retarget the lookup to that
--- repository's PR of the same number.
--- @param pr_number number|string|nil PR number or URL (nil to use current branch's PR)
--- @param callback fun(err: string|nil, data: table|nil)
---   data = { number, url, author, reviewRequests, latestReviews, labels } (JSON nulls normalized)
function M.get_pr_edit_info(pr_number, callback)
	view_pr(pr_number, "number,url,author,reviewRequests,latestReviews,labels", function(err, data)
		if err then
			return callback(err, nil)
		end
		callback(nil, {
			number = util.null_to(data.number),
			url = util.null_to(data.url),
			author = util.null_to(data.author),
			reviewRequests = util.null_to(data.reviewRequests, {}),
			latestReviews = util.null_to(data.latestReviews, {}),
			labels = util.null_to(data.labels, {}),
		})
	end)
end

--- Whether a PR lookup error means there simply is no PR, as opposed to an
--- auth or network failure, which also exits non-zero. Covers both lookups
--- `resolve_pr_number` can make: `gh pr view` on a branch and, on a detached
--- HEAD, `get_pr_by_commit`.
--- @param err string|nil
--- @return boolean
function M.is_no_pr_error(err)
	if type(err) ~= "string" then
		return false
	end
	return err:find("no pull requests found", 1, true) ~= nil or err:find(NO_PR_FOR_COMMIT, 1, true) == 1
end

--- Build the gh arguments that move a PR to another state.
--- @param action string "ready" | "draft" | "close" | "reopen"
--- @param pr_number number
--- @return string[]|nil args nil for an unknown action
function M.build_pr_state_args(action, pr_number)
	local num = tostring(pr_number)
	if action == "ready" then
		return { "pr", "ready", num }
	elseif action == "draft" then
		return { "pr", "ready", num, "--undo" }
	elseif action == "close" then
		return { "pr", "close", num }
	elseif action == "reopen" then
		return { "pr", "reopen", num }
	end
	return nil
end

--- Move a PR to another state (ready for review, draft, closed, reopened).
--- @param action string "ready" | "draft" | "close" | "reopen"
--- @param pr_number number
--- @param callback fun(err: string|nil)
function M.set_pr_state(action, pr_number, callback)
	local args = M.build_pr_state_args(action, pr_number)
	if not args then
		return callback("Unknown PR state action: " .. tostring(action))
	end
	M.run(args, function(err, _)
		callback(err)
	end)
end

--- Edit PR title and body.
--- @param pr_number number|nil PR number (nil to use current branch's PR)
--- @param title string
--- @param body string
--- @param attachments string[]|nil local file paths to upload via --attach (requires gh >= 2.99.0)
--- @param callback fun(err: string|nil)
function M.edit_pr(pr_number, title, body, attachments, callback)
	local args = { "pr", "edit", "--title", title, "--body", body }
	if pr_number then
		table.insert(args, 3, tostring(pr_number))
	end
	for _, path in ipairs(attachments or {}) do
		vim.list_extend(args, { "--attach", path })
	end
	M.run(args, function(err, _)
		callback(err)
	end)
end

--- Delete a review comment.
--- @param comment_id number
--- @param callback fun(err: string|nil)
function M.delete_comment(comment_id, callback)
	M.run({
		"api",
		"repos/{owner}/{repo}/pulls/comments/" .. comment_id,
		"--method",
		"DELETE",
	}, function(err, _)
		callback(err)
	end)
end

--- Build the GraphQL query string for fetching PR review threads.
--- @param owner string
--- @param repo string
--- @param pr_number number
--- @param cursor string|nil pagination cursor
--- @return string query
function M.build_review_threads_query(owner, repo, pr_number, cursor)
	local after = cursor and ('"' .. cursor .. '"') or "null"
	-- comments(first: 1) intentionally fetches only the top-level comment per thread:
	-- thread_map keys reply targets by their root comment id (get_reply_target_id resolves
	-- replies to their top-level), and outdated info is per-thread so the root is sufficient.
	-- This avoids pagination issues for threads with many replies.
	return string.format(
		[[
query {
  repository(owner: "%s", name: "%s") {
    pullRequest(number: %d) {
      reviewThreads(first: 100, after: %s) {
        pageInfo { hasNextPage endCursor }
        nodes {
          id
          isOutdated
          isResolved
          comments(first: 1) {
            nodes { databaseId path originalLine }
          }
        }
      }
    }
  }
}]],
		owner,
		repo,
		pr_number,
		after
	)
end

--- Parse review threads from GraphQL response into thread_info_map and thread_map.
--- @param data table GraphQL response data
--- @return table<number, table> thread_info_map { [id] = { is_outdated, is_resolved, original_line } }
--- @return table<number, string> thread_map { [comment_id] = thread_node_id }
--- @return boolean has_next
--- @return string|nil end_cursor
function M.parse_review_threads_response(data)
	local pr = data.data and data.data.repository and data.data.repository.pullRequest
	if not pr then
		return {}, {}, false, nil
	end
	local thread_info_map = {}
	local thread_map = {}
	local threads = pr.reviewThreads
	if threads and threads.nodes then
		for _, thread in ipairs(threads.nodes) do
			local is_outdated = thread.isOutdated or false
			local is_resolved = thread.isResolved or false
			local thread_id = thread.id
			local comments = thread.comments and thread.comments.nodes
			if comments then
				for _, c in ipairs(comments) do
					if c.databaseId then
						thread_info_map[c.databaseId] = {
							is_outdated = is_outdated,
							is_resolved = is_resolved,
							original_line = c.originalLine,
						}
						if thread_id then
							thread_map[c.databaseId] = thread_id
						end
					end
				end
			end
		end
	end
	local page_info = threads and threads.pageInfo or {}
	return thread_info_map, thread_map, page_info.hasNextPage or false, page_info.endCursor
end

--- Fetch review threads for a PR (with pagination).
--- Returns per-thread info (outdated/resolved) and a comment_id → thread_node_id mapping.
--- @param pr_number number
--- @param callback fun(err: string|nil, thread_info_map: table|nil, thread_map: table<number, string>|nil)
--- @param repo_slug string|nil `owner/repo` of the PR (skips the `gh repo view` lookup)
function M.get_review_threads(pr_number, callback, repo_slug)
	M.get_repo_owner(function(owner_err, owner, repo)
		if owner_err then
			return callback(owner_err, nil, nil)
		end

		local all_infos = {}
		local all_threads = {}

		local function fetch_page(cursor)
			local query = M.build_review_threads_query(owner, repo, pr_number, cursor)
			M.run_json({ "api", "graphql", "-f", "query=" .. query }, function(err, response_data)
				if err then
					return callback(err, nil, nil)
				end
				local thread_info_map, thread_map, has_next, end_cursor = M.parse_review_threads_response(response_data)
				for id, info in pairs(thread_info_map) do
					all_infos[id] = info
				end
				for id, tid in pairs(thread_map) do
					all_threads[id] = tid
				end
				if has_next and end_cursor then
					fetch_page(end_cursor)
				else
					callback(nil, all_infos, all_threads)
				end
			end)
		end

		fetch_page(nil)
	end, repo_slug)
end

--- Reply to a review thread, attached to an existing pending review.
--- The REST `pulls/{pr}/comments/{id}/replies` endpoint fails with 422 when a
--- pending review exists, so this GraphQL mutation is used instead.
--- @param thread_id string GraphQL node ID of the review thread
--- @param review_id string GraphQL node ID of the pending review
--- @param body string reply body
--- @param callback fun(err: string|nil, data: table|nil)
function M.add_review_thread_reply(thread_id, review_id, body, callback)
	local query = [[
mutation($threadId: ID!, $reviewId: ID!, $body: String!) {
  addPullRequestReviewThreadReply(input: {
    pullRequestReviewThreadId: $threadId,
    pullRequestReviewId: $reviewId,
    body: $body
  }) {
    comment { id databaseId }
  }
}]]
	M.run_json({
		"api",
		"graphql",
		"-f",
		"query=" .. query,
		"-f",
		"threadId=" .. thread_id,
		"-f",
		"reviewId=" .. review_id,
		"-f",
		"body=" .. body,
	}, callback)
end

--- Build the GraphQL mutation that resolves or unresolves a review thread.
--- @param resolved boolean true for resolveReviewThread, false for unresolveReviewThread
--- @return string query
function M.build_resolve_thread_mutation(resolved)
	local name = resolved and "resolveReviewThread" or "unresolveReviewThread"
	return string.format(
		[[
mutation($threadId: ID!) {
  %s(input: { threadId: $threadId }) {
    thread { id isResolved }
  }
}]],
		name
	)
end

--- Resolve or unresolve a review thread.
--- @param thread_id string GraphQL node ID of the review thread
--- @param resolved boolean desired resolved state
--- @param callback fun(err: string|nil, data: table|nil)
function M.set_review_thread_resolved(thread_id, resolved, callback)
	M.run_json({
		"api",
		"graphql",
		"-f",
		"query=" .. M.build_resolve_thread_mutation(resolved),
		"-f",
		"threadId=" .. thread_id,
	}, callback)
end

return M
