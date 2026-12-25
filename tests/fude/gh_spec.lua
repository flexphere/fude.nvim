local gh = require("fude.gh")

describe("completion request working directory", function()
	local helpers = require("tests.helpers")
	before_each(gh._reset_hosts)
	after_each(function()
		gh._reset_hosts()
		helpers.cleanup()
	end)

	it("reports a process spawn error through the callback", function()
		helpers.mock(vim, "system", function()
			error("ENOENT: working directory unavailable")
		end)
		local response, calls = nil, 0
		gh.get_pr_commits(253, function(err, data)
			response = err
			calls = calls + 1
			assert.is_nil(data)
		end, "/removed/repo")
		assert.is_true(helpers.wait_for(function()
			return response ~= nil
		end))
		assert.truthy(response:find("ENOENT", 1, true))
		assert.are.equal(1, calls)
	end)

	for _, name in ipairs({ "get_collaborators", "get_repo_issues", "get_pr_commits" }) do
		it("propagates cwd through run_json and run for " .. name, function()
			local args, options, response
			helpers.mock(vim, "system", function(cmd, opts, cb)
				if cmd[2] == "browse" then
					-- The host lookup of the same directory
					assert.are.equal("/target/repo", opts.cwd)
					return cb({ code = 0, stdout = "https://github.com/o/r\n" })
				end
				args, options = cmd, opts
				cb({ code = 0, stdout = "[]" })
			end)
			local function receive(err, data)
				assert.is_nil(err)
				response = data
			end
			if name == "get_pr_commits" then
				gh[name](253, receive, "/target/repo")
			else
				gh[name](receive, "/target/repo")
			end
			assert.is_true(helpers.wait_for(function()
				return response ~= nil
			end))
			assert.are.equal("gh", args[1])
			assert.are.equal("/target/repo", options.cwd)
			if name == "get_pr_commits" then
				assert.are.equal("repos/{owner}/{repo}/pulls/253/commits", args[5])
			end
			assert.are.same({}, response)
		end)
	end
end)

describe("build_viewed_files_query", function()
	it("builds query without cursor", function()
		local query = gh.build_viewed_files_query("owner", "repo", 42, nil)
		assert.truthy(query:find('"owner"'))
		assert.truthy(query:find('"repo"'))
		assert.truthy(query:find("number: 42"))
		assert.truthy(query:find("after: null"))
		assert.truthy(query:find("viewerViewedState"))
	end)

	it("builds query with cursor", function()
		local query = gh.build_viewed_files_query("owner", "repo", 10, "abc123")
		assert.truthy(query:find('"abc123"'))
		assert.falsy(query:find("after: null"))
	end)
end)

describe("parse_viewed_files_response", function()
	it("parses valid response with files", function()
		local data = {
			data = {
				repository = {
					pullRequest = {
						id = "PR_kwDOtest",
						files = {
							pageInfo = { hasNextPage = false, endCursor = nil },
							nodes = {
								{ path = "a.lua", viewerViewedState = "VIEWED" },
								{ path = "b.lua", viewerViewedState = "UNVIEWED" },
							},
						},
					},
				},
			},
		}
		local viewed_map, pr_node_id, has_next, end_cursor = gh.parse_viewed_files_response(data)
		assert.are.equal("VIEWED", viewed_map["a.lua"])
		assert.are.equal("UNVIEWED", viewed_map["b.lua"])
		assert.are.equal("PR_kwDOtest", pr_node_id)
		assert.is_false(has_next)
		assert.is_nil(end_cursor)
	end)

	it("parses response with pagination", function()
		local data = {
			data = {
				repository = {
					pullRequest = {
						id = "PR_abc",
						files = {
							pageInfo = { hasNextPage = true, endCursor = "cursor123" },
							nodes = {
								{ path = "c.lua", viewerViewedState = "DISMISSED" },
							},
						},
					},
				},
			},
		}
		local viewed_map, _, has_next, end_cursor = gh.parse_viewed_files_response(data)
		assert.are.equal("DISMISSED", viewed_map["c.lua"])
		assert.is_true(has_next)
		assert.are.equal("cursor123", end_cursor)
	end)

	it("returns empty map for missing pullRequest", function()
		local data = { data = { repository = {} } }
		local viewed_map, pr_node_id, has_next, _ = gh.parse_viewed_files_response(data)
		assert.are.same({}, viewed_map)
		assert.is_nil(pr_node_id)
		assert.is_false(has_next)
	end)

	it("returns empty map for nil data", function()
		local viewed_map, pr_node_id, has_next, _ = gh.parse_viewed_files_response({})
		assert.are.same({}, viewed_map)
		assert.is_nil(pr_node_id)
		assert.is_false(has_next)
	end)

	it("handles empty nodes list", function()
		local data = {
			data = {
				repository = {
					pullRequest = {
						id = "PR_empty",
						files = {
							pageInfo = { hasNextPage = false },
							nodes = {},
						},
					},
				},
			},
		}
		local viewed_map, pr_node_id, _, _ = gh.parse_viewed_files_response(data)
		assert.are.same({}, viewed_map)
		assert.are.equal("PR_empty", pr_node_id)
	end)
end)

describe("build_changed_files", function()
	it("converts API file objects to changed_files entries", function()
		local files = gh.build_changed_files({
			{ filename = "lua/a.lua", status = "modified", additions = 3, deletions = 1, patch = "@@ -1 +1 @@" },
		})
		assert.same({
			{ path = "lua/a.lua", status = "modified", additions = 3, deletions = 1, patch = "@@ -1 +1 @@" },
		}, files)
	end)

	it("keeps previous_filename of a renamed file as previous_path", function()
		local files = gh.build_changed_files({
			{ filename = "lua/new.lua", previous_filename = "lua/old.lua", status = "renamed", additions = 2, deletions = 2 },
		})
		assert.equals("lua/new.lua", files[1].path)
		assert.equals("lua/old.lua", files[1].previous_path)
		assert.equals("renamed", files[1].status)
	end)

	it("ignores a JSON null previous_filename", function()
		local files = gh.build_changed_files({ { filename = "a.lua", previous_filename = vim.NIL, status = "modified" } })
		assert.is_nil(files[1].previous_path)
	end)

	it("returns an empty list for no files", function()
		assert.same({}, gh.build_changed_files({}))
	end)
end)

describe("parse_commit_entries", function()
	it("parses commits with full data", function()
		local raw = {
			{
				sha = "abc1234567890abcdef",
				commit = {
					message = "feat: add login page\n\nDetailed description",
					author = { name = "Alice", date = "2026-03-01T10:00:00Z" },
				},
			},
			{
				sha = "def5678901234abcdef",
				commit = {
					message = "fix: typo in header",
					author = { name = "Bob", date = "2026-03-02T12:00:00Z" },
				},
			},
		}
		local entries = gh.parse_commit_entries(raw)
		assert.are.equal(2, #entries)
		assert.are.equal("abc1234567890abcdef", entries[1].sha)
		assert.are.equal("abc1234", entries[1].short_sha)
		assert.are.equal("feat: add login page", entries[1].message)
		assert.are.equal("Alice", entries[1].author_name)
		assert.are.equal("2026-03-01T10:00:00Z", entries[1].date)
		assert.are.equal("def5678", entries[2].short_sha)
		assert.are.equal("fix: typo in header", entries[2].message)
	end)

	it("uses first line of multiline commit message", function()
		local raw = {
			{
				sha = "abc1234567890",
				commit = {
					message = "First line\nSecond line\nThird line",
					author = { name = "Alice", date = "" },
				},
			},
		}
		local entries = gh.parse_commit_entries(raw)
		assert.are.equal("First line", entries[1].message)
	end)

	it("handles missing commit fields gracefully", function()
		local raw = {
			{ sha = "abc1234567890", commit = {} },
		}
		local entries = gh.parse_commit_entries(raw)
		assert.are.equal("abc1234", entries[1].short_sha)
		assert.are.equal("", entries[1].message)
		assert.are.equal("", entries[1].author_name)
		assert.are.equal("", entries[1].date)
	end)

	it("handles missing commit object", function()
		local raw = {
			{ sha = "abc1234567890" },
		}
		local entries = gh.parse_commit_entries(raw)
		assert.are.equal("abc1234", entries[1].short_sha)
		assert.are.equal("", entries[1].message)
	end)

	it("returns empty for empty input", function()
		local entries = gh.parse_commit_entries({})
		assert.are.same({}, entries)
	end)
end)

describe("parse_pr_from_commit_api", function()
	it("parses single PR with full data", function()
		local data = {
			{
				number = 42,
				state = "open",
				html_url = "https://github.com/owner/repo/pull/42",
				title = "feat: add copy",
				base = { ref = "main", sha = "base0123" },
				head = { ref = "feature-branch" },
			},
		}
		local result = gh.parse_pr_from_commit_api(data)
		assert.are.equal(42, result.number)
		assert.are.equal("main", result.baseRefName)
		assert.are.equal("base0123", result.baseRefOid)
		assert.are.equal("feature-branch", result.headRefName)
		assert.are.equal("https://github.com/owner/repo/pull/42", result.url)
		assert.are.equal("open", result.state)
		assert.are.equal("feat: add copy", result.title)
	end)

	it("leaves the title nil when it is missing or not a string", function()
		for _, title in ipairs({ vim.NIL, 42 }) do
			local result = gh.parse_pr_from_commit_api({
				{ number = 1, state = "open", title = title, base = { ref = "main" }, head = { ref = "x" } },
			})
			assert.is_nil(result.title)
		end
		assert.is_nil(gh.parse_pr_from_commit_api({ { number = 1, state = "open" } }).title)
	end)

	it("includes merged state", function()
		local data = {
			{
				number = 50,
				state = "merged",
				html_url = "https://github.com/owner/repo/pull/50",
				base = { ref = "main" },
				head = { ref = "merged-branch" },
			},
		}
		local result = gh.parse_pr_from_commit_api(data)
		assert.are.equal(50, result.number)
		assert.are.equal("merged", result.state)
	end)

	it("prefers open PR over closed", function()
		local data = {
			{
				number = 10,
				state = "closed",
				html_url = "https://github.com/owner/repo/pull/10",
				base = { ref = "main" },
				head = { ref = "old-branch" },
			},
			{
				number = 20,
				state = "open",
				html_url = "https://github.com/owner/repo/pull/20",
				base = { ref = "main" },
				head = { ref = "current-branch" },
			},
		}
		local result = gh.parse_pr_from_commit_api(data)
		assert.are.equal(20, result.number)
		assert.are.equal("current-branch", result.headRefName)
	end)

	it("uses first PR when all are closed", function()
		local data = {
			{
				number = 5,
				state = "closed",
				html_url = "https://github.com/owner/repo/pull/5",
				base = { ref = "main" },
				head = { ref = "branch-a" },
			},
			{
				number = 6,
				state = "closed",
				html_url = "https://github.com/owner/repo/pull/6",
				base = { ref = "main" },
				head = { ref = "branch-b" },
			},
		}
		local result = gh.parse_pr_from_commit_api(data)
		assert.are.equal(5, result.number)
	end)

	it("returns nil for empty array", function()
		local result = gh.parse_pr_from_commit_api({})
		assert.is_nil(result)
	end)

	it("returns nil for nil input", function()
		local result = gh.parse_pr_from_commit_api(nil)
		assert.is_nil(result)
	end)

	it("defaults to empty string for missing base and head fields", function()
		local data = {
			{
				number = 99,
				state = "open",
				html_url = "https://github.com/owner/repo/pull/99",
			},
		}
		local result = gh.parse_pr_from_commit_api(data)
		assert.are.equal(99, result.number)
		assert.are.equal("", result.baseRefName)
		assert.are.equal("", result.headRefName)
		assert.is_nil(result.baseRefOid)
	end)

	it("leaves baseRefOid nil when base.sha is JSON null", function()
		local data = {
			{
				number = 7,
				state = "open",
				html_url = "https://github.com/owner/repo/pull/7",
				base = { ref = "main", sha = vim.NIL },
				head = { ref = "branch" },
			},
		}
		local result = gh.parse_pr_from_commit_api(data)
		assert.is_nil(result.baseRefOid)
	end)
end)

describe("build_review_threads_query", function()
	it("builds query without cursor", function()
		local query = gh.build_review_threads_query("owner", "repo", 42, nil)
		assert.truthy(query:find('"owner"'))
		assert.truthy(query:find('"repo"'))
		assert.truthy(query:find("number: 42"))
		assert.truthy(query:find("after: null"))
		assert.truthy(query:find("isOutdated"))
		assert.truthy(query:find("isResolved"))
		assert.truthy(query:find("databaseId"))
		assert.truthy(query:find("originalLine"))
		-- Thread node ID is required for addPullRequestReviewThreadReply mutation
		assert.truthy(query:find("nodes {%s+id"))
		-- Only fetch top-level comment per thread: thread_map keys reply targets by root id,
		-- and outdated info is per-thread (no need to enumerate replies).
		assert.truthy(query:find("comments%(first: 1%)"))
	end)

	it("builds query with cursor", function()
		local query = gh.build_review_threads_query("owner", "repo", 10, "cursor123")
		assert.truthy(query:find('"cursor123"'))
		assert.falsy(query:find("after: null"))
	end)
end)

describe("repo owner lookup", function()
	local helpers = require("tests.helpers")
	after_each(function()
		helpers.cleanup()
	end)

	it("parse_repo_slug splits owner/repo and rejects anything else", function()
		assert.are.same({ "owner", "repo" }, { gh.parse_repo_slug("owner/repo") })
		assert.are.same({}, { gh.parse_repo_slug("owner") })
		assert.are.same({ "owner", "repo", "ghe.example.com" }, { gh.parse_repo_slug("ghe.example.com/owner/repo") })
		assert.are.same({}, { gh.parse_repo_slug("a/b/c/d") })
		assert.are.same({}, { gh.parse_repo_slug(nil) })
	end)

	it("get_repo_owner answers from the slug without gh, else asks gh repo view", function()
		local calls = {}
		helpers.mock(gh, "run_json", function(args, cb)
			table.insert(calls, args)
			cb(nil, { owner = { login = "cwd-owner" }, name = "cwd-repo" })
		end)
		local got
		gh.get_repo_owner(function(err, owner, repo)
			got = { err, owner, repo }
		end, "owner/repo")
		assert.are.same({ nil, "owner", "repo" }, got)
		assert.are.equal(0, #calls)
		gh.get_repo_owner(function(err, owner, repo)
			got = { err, owner, repo }
		end)
		assert.are.same({ nil, "cwd-owner", "cwd-repo" }, got)
		assert.are.same({ "repo", "view", "--json", "owner,name" }, calls[1])
	end)

	it("get_review_threads and get_pr_viewed_files query the given repository", function()
		local queries = {}
		helpers.mock(gh, "run_json", function(args, cb)
			assert.are_not.equal("repo", args[1])
			table.insert(queries, args[#args])
			cb(nil, {})
		end)
		gh.get_review_threads(42, function() end, "owner/repo")
		gh.get_pr_viewed_files(42, function() end, "owner/repo")
		assert.are.equal(2, #queries)
		for _, q in ipairs(queries) do
			assert.truthy(q:find('owner: "owner"', 1, true))
			assert.truthy(q:find('name: "repo"', 1, true))
		end
	end)
end)

describe("get_pr_reviewers / get_reviews", function()
	local helpers = require("tests.helpers")
	after_each(function()
		helpers.cleanup()
	end)

	it("get_pr_reviewers asks only for the reviewer fields and normalizes nulls", function()
		local got_args, result
		helpers.mock(gh, "run_json", function(args, cb)
			got_args = args
			cb(nil, { reviewRequests = vim.NIL, latestReviews = { { state = "APPROVED" } } })
		end)
		gh.get_pr_reviewers(7, function(err, reviewers)
			result = { err, reviewers }
		end)
		assert.are.same({ "pr", "view", "7", "--json", "reviewRequests,latestReviews" }, got_args)
		assert.are.same({ nil, { reviewRequests = {}, latestReviews = { { state = "APPROVED" } } } }, result)
	end)

	it("get_reviews joins a listing of the same PR in flight instead of requesting it again", function()
		local requests = {}
		helpers.mock(gh, "run_json", function(args, cb)
			table.insert(requests, { args = args, cb = cb })
		end)
		local answers = {}
		gh.get_reviews(7, function(err, reviews)
			table.insert(answers, { "first", err, reviews })
		end)
		gh.get_reviews(7, function(err, reviews)
			table.insert(answers, { "second", err, reviews })
		end)
		gh.get_reviews(8, function() end)
		assert.are.equal(2, #requests)
		requests[1].cb(nil, { { id = 1 } })
		assert.are.same({ { "first", nil, { { id = 1 } } }, { "second", nil, { { id = 1 } } } }, answers)
		-- Once answered, the next call requests again
		gh.get_reviews(7, function() end)
		assert.are.equal(3, #requests)
	end)
end)

describe("build_resolve_thread_mutation", function()
	it("builds resolveReviewThread when resolving", function()
		local query = gh.build_resolve_thread_mutation(true)
		assert.truthy(query:find("resolveReviewThread%(input: { threadId: %$threadId }%)"))
		assert.falsy(query:find("unresolveReviewThread"))
		assert.truthy(query:find("%$threadId: ID!"))
	end)

	it("builds unresolveReviewThread when unresolving", function()
		local query = gh.build_resolve_thread_mutation(false)
		assert.truthy(query:find("unresolveReviewThread%(input: { threadId: %$threadId }%)"))
	end)
end)

describe("set_review_thread_resolved", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	it("passes the mutation and thread id as GraphQL variables", function()
		local seen
		helpers.mock(gh, "run_json", function(args, callback)
			seen = args
			callback(nil, {})
		end)

		gh.set_review_thread_resolved("THREAD_1", false, function() end)

		assert.are.equal("api", seen[1])
		assert.are.equal("graphql", seen[2])
		assert.are.equal("query=" .. gh.build_resolve_thread_mutation(false), seen[4])
		assert.are.equal("threadId=THREAD_1", seen[6])
	end)
end)

describe("get_pr_info", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	it("requests the base commit from gh pr view on a branch", function()
		local original_system = vim.system
		helpers.mock(vim, "system", function(cmd, ...)
			if cmd[1] == "git" and cmd[2] == "symbolic-ref" then
				return {
					wait = function()
						return { code = 0, stdout = "refs/heads/feature\n", stderr = "" }
					end,
				}
			end
			return original_system(cmd, ...)
		end)
		local seen
		helpers.mock(gh, "run_json", function(args, callback)
			seen = args
			callback(nil, {})
		end)

		gh.get_pr_info(function() end)

		assert.same({ "pr", "view", "--json" }, { seen[1], seen[2], seen[3] })
		assert.is_true(vim.tbl_contains(vim.split(seen[4], ","), "baseRefOid"))
	end)
end)

describe("get_pr_info with the overview fields", function()
	local helpers = require("tests.helpers")
	after_each(function()
		helpers.cleanup()
	end)

	local function on_branch(code)
		local original_system = vim.system
		helpers.mock(vim, "system", function(cmd, ...)
			if cmd[1] == "git" and cmd[2] == "symbolic-ref" then
				return {
					wait = function()
						return { code = code, stdout = code == 0 and "refs/heads/feature\n" or "", stderr = "" }
					end,
				}
			end
			return original_system(cmd, ...)
		end)
	end

	it("merge_json_fields joins two field lists without duplicates, in order", function()
		assert.are.equal("a,b,c,d", gh.merge_json_fields("a,b,c", "b,d,a"))
		assert.are.equal("a", gh.merge_json_fields("a", ""))
	end)

	it("asks for the PR info and the overview body in one gh pr view on a branch", function()
		on_branch(0)
		local seen
		helpers.mock(gh, "run_json", function(args, callback)
			seen = args
			callback(nil, { number = 7, title = "T" })
		end)
		local got
		gh.get_pr_info(function(err, data, has_overview)
			got = { err, data, has_overview }
		end, { with_overview = true })
		local fields = vim.split(seen[4], ",")
		for _, field in ipairs(vim.split(gh.PR_INFO_FIELDS .. "," .. gh.PR_OVERVIEW_FIELDS, ",")) do
			assert.is_true(vim.tbl_contains(fields, field), field)
		end
		assert.are.same({ nil, { number = 7, title = "T" }, true }, got)

		-- Without the option: only the PR info fields, no overview body
		gh.get_pr_info(function(err, data, has_overview)
			got = { err, data, has_overview }
		end)
		assert.are.equal(gh.PR_INFO_FIELDS, seen[4])
		assert.is_false(got[3])
	end)

	it("never claims the overview body on a detached HEAD", function()
		on_branch(1)
		helpers.mock(gh, "get_head_sha", function()
			return "abc"
		end)
		helpers.mock(gh, "get_pr_by_commit", function(_, callback)
			callback(nil, { number = 7 })
		end)
		local got
		gh.get_pr_info(function(err, data, has_overview)
			got = { err, data, has_overview }
		end, { with_overview = true })
		assert.are.same({ nil, { number = 7 }, false }, got)
	end)
end)

describe("parse_review_threads_response", function()
	it("parses valid response with outdated and resolved threads", function()
		local data = {
			data = {
				repository = {
					pullRequest = {
						reviewThreads = {
							pageInfo = { hasNextPage = false, endCursor = nil },
							nodes = {
								{
									id = "THREAD_A",
									isOutdated = true,
									isResolved = false,
									comments = {
										nodes = {
											{ databaseId = 100, path = "a.lua", originalLine = 10 },
											{ databaseId = 101, path = "a.lua", originalLine = 10 },
										},
									},
								},
								{
									id = "THREAD_B",
									isOutdated = false,
									isResolved = true,
									comments = {
										nodes = {
											{ databaseId = 200, path = "b.lua", originalLine = 20 },
										},
									},
								},
							},
						},
					},
				},
			},
		}
		local thread_info_map, thread_map, has_next, end_cursor = gh.parse_review_threads_response(data)
		assert.is_true(thread_info_map[100].is_outdated)
		assert.are.equal(10, thread_info_map[100].original_line)
		assert.is_true(thread_info_map[101].is_outdated)
		assert.is_false(thread_info_map[200].is_outdated)
		assert.are.equal(20, thread_info_map[200].original_line)
		assert.is_false(thread_info_map[100].is_resolved)
		assert.is_false(thread_info_map[101].is_resolved)
		assert.is_true(thread_info_map[200].is_resolved)
		assert.are.equal("THREAD_A", thread_map[100])
		assert.are.equal("THREAD_A", thread_map[101])
		assert.are.equal("THREAD_B", thread_map[200])
		assert.is_false(has_next)
		assert.is_nil(end_cursor)
	end)

	it("parses response with pagination", function()
		local data = {
			data = {
				repository = {
					pullRequest = {
						reviewThreads = {
							pageInfo = { hasNextPage = true, endCursor = "cursor456" },
							nodes = {
								{
									id = "THREAD_C",
									isOutdated = true,
									comments = {
										nodes = {
											{ databaseId = 300, path = "c.lua", originalLine = 5 },
										},
									},
								},
							},
						},
					},
				},
			},
		}
		local thread_info_map, thread_map, has_next, end_cursor = gh.parse_review_threads_response(data)
		assert.is_true(thread_info_map[300].is_outdated)
		assert.are.equal("THREAD_C", thread_map[300])
		assert.is_true(has_next)
		assert.are.equal("cursor456", end_cursor)
	end)

	it("returns empty maps for missing pullRequest", function()
		local data = { data = { repository = {} } }
		local thread_info_map, thread_map, has_next, _ = gh.parse_review_threads_response(data)
		assert.are.same({}, thread_info_map)
		assert.are.same({}, thread_map)
		assert.is_false(has_next)
	end)

	it("returns empty maps for nil data", function()
		local thread_info_map, thread_map, has_next, _ = gh.parse_review_threads_response({})
		assert.are.same({}, thread_info_map)
		assert.are.same({}, thread_map)
		assert.is_false(has_next)
	end)

	it("handles empty nodes list", function()
		local data = {
			data = {
				repository = {
					pullRequest = {
						reviewThreads = {
							pageInfo = { hasNextPage = false },
							nodes = {},
						},
					},
				},
			},
		}
		local thread_info_map, thread_map, _, _ = gh.parse_review_threads_response(data)
		assert.are.same({}, thread_info_map)
		assert.are.same({}, thread_map)
	end)

	it("handles thread with no comments", function()
		local data = {
			data = {
				repository = {
					pullRequest = {
						reviewThreads = {
							pageInfo = { hasNextPage = false },
							nodes = {
								{
									id = "THREAD_EMPTY",
									isOutdated = true,
									comments = { nodes = {} },
								},
							},
						},
					},
				},
			},
		}
		local thread_info_map, thread_map, _, _ = gh.parse_review_threads_response(data)
		assert.are.same({}, thread_info_map)
		assert.are.same({}, thread_map)
	end)

	it("handles nil isOutdated and isResolved as false", function()
		local data = {
			data = {
				repository = {
					pullRequest = {
						reviewThreads = {
							pageInfo = { hasNextPage = false },
							nodes = {
								{
									id = "THREAD_D",
									-- isOutdated is nil
									comments = {
										nodes = {
											{ databaseId = 400, path = "d.lua", originalLine = 1 },
										},
									},
								},
							},
						},
					},
				},
			},
		}
		local thread_info_map, thread_map, _, _ = gh.parse_review_threads_response(data)
		assert.is_false(thread_info_map[400].is_outdated)
		assert.is_false(thread_info_map[400].is_resolved)
		assert.are.equal("THREAD_D", thread_map[400])
	end)
end)

describe("create_draft_pr / edit_pr --attach args", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	it("create_draft_pr appends one --attach pair per attachment", function()
		local captured_args
		helpers.mock(gh, "run", function(args, callback)
			captured_args = args
			callback(nil, "https://github.com/o/r/pull/1\n")
		end)
		gh.create_draft_pr("t", "b", { "./a.png", "./b.mp4" }, nil, function() end)
		assert.are.same({
			"pr",
			"create",
			"--draft",
			"--title",
			"t",
			"--body",
			"b",
			"--attach",
			"./a.png",
			"--attach",
			"./b.mp4",
		}, captured_args)
	end)

	it("create_draft_pr omits --attach when attachments is nil or empty", function()
		local captured_args
		helpers.mock(gh, "run", function(args, callback)
			captured_args = args
			callback(nil, "")
		end)
		gh.create_draft_pr("t", "b", nil, nil, function() end)
		assert.are.same({ "pr", "create", "--draft", "--title", "t", "--body", "b" }, captured_args)
		gh.create_draft_pr("t", "b", {}, nil, function() end)
		assert.are.same({ "pr", "create", "--draft", "--title", "t", "--body", "b" }, captured_args)
	end)

	it("create_draft_pr passes --base before --attach when a base branch is given", function()
		local captured_args
		helpers.mock(gh, "run", function(args, callback)
			captured_args = args
			callback(nil, "https://github.com/o/r/pull/1\n")
		end)
		gh.create_draft_pr("t", "b", { "./a.png" }, "develop", function() end)
		assert.are.same(
			{ "pr", "create", "--draft", "--title", "t", "--body", "b", "--base", "develop", "--attach", "./a.png" },
			captured_args
		)
	end)

	it("create_draft_pr omits --base when base is nil or empty", function()
		local captured_args
		helpers.mock(gh, "run", function(args, callback)
			captured_args = args
			callback(nil, "")
		end)
		gh.create_draft_pr("t", "b", nil, "", function() end)
		assert.are.same({ "pr", "create", "--draft", "--title", "t", "--body", "b" }, captured_args)
	end)

	--- Wrap PR nodes in the `ref.associatedPullRequests` response shape.
	local function pr_response(nodes)
		return { data = { repository = { ref = { associatedPullRequests = { nodes = nodes } } } } }
	end

	it("get_open_pr_stack queries the open PRs of the branch ref via GraphQL", function()
		local captured_args
		helpers.mock(gh, "run_json", function(args, callback)
			captured_args = args
			callback(
				nil,
				pr_response({
					{
						url = "https://github.com/o/r/pull/1",
						stack = { number = 3, size = 2 },
						stackEntry = { position = 2 },
					},
				})
			)
		end)
		local got_err, got = "unset", "unset"
		gh.get_open_pr_stack("feat/a", function(err, info)
			got_err, got = err, info
		end)
		-- the ref of this repository excludes fork PRs with the same branch name
		assert.are.same(
			{ "api", "graphql", "-F", "owner={owner}", "-F", "name={repo}", "-f", "ref=refs/heads/feat/a" },
			{ unpack(captured_args, 1, 8) }
		)
		assert.is_not_nil(captured_args[10]:find("associatedPullRequests", 1, true))
		assert.is_nil(got_err)
		assert.are.same(
			{ url = "https://github.com/o/r/pull/1", stack_number = 3, stack_size = 2, stack_position = 2 },
			got
		)
	end)

	it("get_open_pr_stack reports a failed lookup as an error, not as no PR", function()
		helpers.mock(gh, "run_json", function(_, callback)
			callback("HTTP 401: Bad credentials", nil)
		end)
		local got_err, got = "unset", "unset"
		gh.get_open_pr_stack("feat/a", function(err, info)
			got_err, got = err, info
		end)
		assert.are.equal("HTTP 401: Bad credentials", got_err)
		assert.is_nil(got)
	end)

	for _, case in ipairs({
		{ name = "accepts explicit null stack membership", fields = ',"stack":null,"stackEntry":null' },
		{ name = "rejects missing stack membership", fields = "", fails = true },
	}) do
		it("get_open_pr_stack decodes raw JSON and " .. case.name, function()
			-- Keep run_json real so the supported Neovim versions exercise their decoder.
			helpers.mock(gh, "run", function(_, callback)
				callback(
					nil,
					'{"data":{"repository":{"ref":{"associatedPullRequests":{"nodes":[{"url":"u",'
						.. '"baseRefName":"main"'
						.. case.fields
						.. "}]}}}}}"
				)
			end)
			local got_err, got = "unset", "unset"
			gh.get_open_pr_stack("parent", function(err, info)
				got_err, got = err, info
			end)
			if case.fails then
				assert.are.equal("Incomplete stack information for the parent PR", got_err)
				assert.is_nil(got)
			else
				assert.is_nil(got_err)
				assert.are.same({ url = "u", base_ref = "main" }, got)
			end
		end)
	end

	it("reports incomplete stack membership as an error rather than an unstacked parent", function()
		for _, node in ipairs({
			{ url = "u" },
			{ url = "u", stack = {} },
			{ url = "u", stack = { size = 2 }, stackEntry = { position = 2 } },
			{ url = "u", stack = { number = 3, size = 2 }, stackEntry = vim.NIL },
		}) do
			helpers.mock(gh, "run_json", function(_, callback)
				callback(nil, pr_response({ node }))
			end)
			local result, result_err
			gh.get_open_pr_stack("parent", function(err, info)
				result, result_err = info, err
			end)
			assert.is_nil(result)
			assert.are.equal("Incomplete stack information for the parent PR", result_err)
		end
	end)

	it("parse_open_pr_stack returns the PR with its stack", function()
		assert.are.same(
			{
				url = "u",
				base_ref = "dev",
				stack_number = 3,
				stack_size = 4,
				stack_position = 2,
				stack_top = { url = "t", branch = "feat/top" },
			},
			gh.parse_open_pr_stack(pr_response({
				{
					url = "u",
					baseRefName = "dev",
					stack = {
						number = 3,
						size = 4,
						entries = { nodes = { { pullRequest = { url = "t", headRefName = "feat/top" } } } },
					},
					stackEntry = { position = 2 },
				},
			}))
		)
		-- stack is JSON null (vim.NIL) for a PR in no stack
		assert.are.same({ url = "u" }, gh.parse_open_pr_stack(pr_response({ { url = "u", stack = vim.NIL } })))
	end)

	it("parse_stack_top returns the last entry's PR, nil when missing or malformed", function()
		local function stack(nodes)
			return { entries = { nodes = nodes } }
		end
		assert.are.same(
			{ url = "b", branch = "top" },
			gh.parse_stack_top(stack({ { pullRequest = { url = "b", headRefName = "top" } } }))
		)
		assert.is_nil(gh.parse_stack_top(nil))
		assert.is_nil(gh.parse_stack_top(vim.NIL))
		assert.is_nil(gh.parse_stack_top(stack({})))
		assert.is_nil(gh.parse_stack_top(stack({ { pullRequest = { url = "b" } } })))
	end)

	it("parse_open_pr_stack returns nil when there is no open PR or the response is unexpected", function()
		assert.is_nil(gh.parse_open_pr_stack(pr_response({})))
		-- ref is null when the branch does not exist on GitHub
		assert.is_nil(gh.parse_open_pr_stack({ data = { repository = { ref = vim.NIL } } }))
		assert.is_nil(gh.parse_open_pr_stack({ data = { repository = vim.NIL } }))
		assert.is_nil(gh.parse_open_pr_stack(nil))
		assert.is_nil(gh.parse_open_pr_stack(pr_response({ { url = 1 } })))
	end)

	it("checks the stack command and repository capability without mutations", function()
		local calls = {}
		helpers.mock(gh, "run", function(args, callback)
			table.insert(calls, args)
			callback(nil, "")
		end)
		local result = "unset"
		gh.check_stack_available(function(err)
			result = err
		end)
		assert.is_nil(result)
		assert.are.same({
			{ "stack", "link", "--help" },
			{ "api", "repos/{owner}/{repo}/stacks?per_page=1" },
		}, calls)
	end)

	for _, fail_at in ipairs({ 1, 2 }) do
		it("stops the capability check at failed command " .. fail_at, function()
			local calls = 0
			helpers.mock(gh, "run", function(_, callback)
				calls = calls + 1
				callback(calls == fail_at and "failure detail" or nil)
			end)
			local result
			gh.check_stack_available(function(err)
				result = err
			end)
			assert.are.equal(fail_at, calls)
			assert.is_not_nil(result:find("failure detail", 1, true))
		end)
	end

	it("link_stack runs gh stack link with the refs bottom to top", function()
		local calls = {}
		helpers.mock(gh, "run", function(args, callback)
			table.insert(calls, args)
			callback(nil, "")
		end)
		local done_err = "unset"
		gh.link_stack({ "7", "https://github.com/o/r/pull/2" }, nil, function(err)
			done_err = err
		end)
		gh.link_stack({ "https://github.com/o/r/pull/1", "https://github.com/o/r/pull/2" }, "dev", function() end)
		assert.are.same({
			{ "stack", "link", "7", "https://github.com/o/r/pull/2" },
			{ "stack", "link", "--base", "dev", "https://github.com/o/r/pull/1", "https://github.com/o/r/pull/2" },
		}, calls)
		assert.is_nil(done_err)
	end)

	it("edit_pr inserts the PR number before flags and appends --attach pairs", function()
		local captured_args
		helpers.mock(gh, "run", function(args, callback)
			captured_args = args
			callback(nil, "")
		end)
		gh.edit_pr(42, "t", "b", { "./a.png" }, function() end)
		assert.are.same({ "pr", "edit", "42", "--title", "t", "--body", "b", "--attach", "./a.png" }, captured_args)
	end)
end)

describe("get_pr_title_body", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	it("normalizes JSON null title/body/url (vim.NIL) to safe values", function()
		helpers.mock(gh, "run_json", function(_, callback)
			callback(nil, { title = vim.NIL, body = vim.NIL, url = vim.NIL })
		end)
		local result
		gh.get_pr_title_body(50, function(err, data)
			result = { err = err, data = data }
		end)
		assert.is_nil(result.err)
		assert.are.equal("", result.data.title)
		assert.are.equal("", result.data.body)
		assert.is_nil(result.data.url)
	end)

	it("normalizes absent fields the same way", function()
		helpers.mock(gh, "run_json", function(_, callback)
			callback(nil, {})
		end)
		local result
		gh.get_pr_title_body(50, function(_, data)
			result = data
		end)
		assert.are.equal("", result.title)
		assert.are.equal("", result.body)
		assert.is_nil(result.url)
	end)

	it("passes through regular values and requests the url field", function()
		local captured_args
		helpers.mock(gh, "run_json", function(args, callback)
			captured_args = args
			callback(nil, { title = "T", body = "B", url = "https://github.com/o/r/pull/50" })
		end)
		local result
		gh.get_pr_title_body(50, function(_, data)
			result = data
		end)
		assert.are.same({ "pr", "view", "50", "--json", "title,body,url" }, captured_args)
		assert.are.equal("T", result.title)
		assert.are.equal("B", result.body)
		assert.are.equal("https://github.com/o/r/pull/50", result.url)
	end)
end)

describe("get_pr_state", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	it("requests state and isDraft for an explicit PR number and normalizes the result", function()
		local captured_args
		helpers.mock(gh, "run_json", function(args, callback)
			captured_args = args
			callback(nil, { number = 7, state = "OPEN", isDraft = true, url = "https://github.com/o/r/pull/7" })
		end)
		local result
		gh.get_pr_state(7, function(err, data)
			result = { err = err, data = data }
		end)
		assert.are.same({ "pr", "view", "7", "--json", "number,state,isDraft,url" }, captured_args)
		assert.is_nil(result.err)
		assert.are.same({ number = 7, state = "OPEN", is_draft = true, url = "https://github.com/o/r/pull/7" }, result.data)
	end)

	it("treats JSON null fields as absent", function()
		helpers.mock(gh, "run_json", function(_, callback)
			callback(nil, { number = vim.NIL, state = vim.NIL, isDraft = vim.NIL, url = vim.NIL })
		end)
		local result
		gh.get_pr_state(7, function(_, data)
			result = data
		end)
		assert.are.same({ state = "", is_draft = false }, result)
	end)

	it("resolves the PR from the commit on a detached HEAD instead of running gh pr view bare", function()
		helpers.mock(vim, "system", function()
			return {
				wait = function()
					return { code = 1, stdout = "", stderr = "" }
				end,
			}
		end)
		helpers.mock(gh, "get_head_sha", function()
			return "abc123"
		end)
		helpers.mock(gh, "get_pr_by_commit", function(sha, callback)
			assert.are.equal("abc123", sha)
			callback(nil, { number = 12 })
		end)
		local captured_args
		helpers.mock(gh, "run_json", function(args, callback)
			captured_args = args
			callback(nil, { number = 12, state = "CLOSED", isDraft = false })
		end)
		gh.get_pr_state(nil, function() end)
		assert.are.same({ "pr", "view", "12", "--json", "number,state,isDraft,url" }, captured_args)
	end)

	it("passes a commit lookup failure through", function()
		helpers.mock(vim, "system", function()
			return {
				wait = function()
					return { code = 1, stdout = "", stderr = "" }
				end,
			}
		end)
		helpers.mock(gh, "get_head_sha", function()
			return "abc123"
		end)
		helpers.mock(gh, "get_pr_by_commit", function(_, callback)
			callback("no PR for commit", nil)
		end)
		local called_run = false
		helpers.mock(gh, "run_json", function()
			called_run = true
		end)
		local result_err
		gh.get_pr_state(nil, function(err)
			result_err = err
		end)
		assert.are.equal("no PR for commit", result_err)
		assert.is_false(called_run)
	end)
end)

describe("get_pr_overview / get_pr_checks", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	it("leaves the slow statusCheckRollup out of the overview request", function()
		local captured
		helpers.mock(gh, "run_json", function(args, callback)
			captured = args
			callback(nil, {})
		end)
		gh.get_pr_overview(function() end, 7)
		assert.are.same({ "pr", "view", "7", "--json" }, vim.list_slice(captured, 1, 4))
		assert.is_false(vim.tbl_contains(vim.split(captured[5], ","), "statusCheckRollup"))
	end)

	it("requests only statusCheckRollup and hands over the list, JSON null as empty", function()
		local captured
		local answer = { statusCheckRollup = { { name = "ci" } } }
		helpers.mock(gh, "run_json", function(args, callback)
			captured = args
			callback(nil, answer)
		end)
		local got
		gh.get_pr_checks(7, function(err, checks)
			got = { err = err, checks = checks }
		end)
		assert.are.same({ "pr", "view", "7", "--json", "statusCheckRollup" }, captured)
		assert.are.same({ err = nil, checks = { { name = "ci" } } }, got)

		answer = { statusCheckRollup = vim.NIL }
		gh.get_pr_checks(nil, function(_, checks)
			got = checks
		end)
		assert.are.same({ "pr", "view", "--json", "statusCheckRollup" }, captured)
		assert.are.same({}, got)
	end)

	it("passes an error through", function()
		helpers.mock(gh, "run_json", function(_, callback)
			callback("HTTP 502", nil)
		end)
		local got
		gh.get_pr_checks(7, function(err, checks)
			got = { err = err, checks = checks }
		end)
		assert.are.same({ err = "HTTP 502" }, got)
	end)
end)

describe("get_pr_edit_info", function()
	local helpers = require("tests.helpers")
	local FIELDS = "number,url,author,reviewRequests,latestReviews,labels"

	after_each(function()
		helpers.cleanup()
	end)

	it("requests the editor fields for an explicit PR number and passes them through", function()
		local captured_args
		local raw = {
			number = 7,
			url = "https://github.com/o/r/pull/7",
			author = { login = "me" },
			reviewRequests = { { login = "alice" } },
			latestReviews = { { author = { login = "bob" }, state = "APPROVED" } },
			labels = { { name = "bug" } },
		}
		helpers.mock(gh, "run_json", function(args, callback)
			captured_args = args
			callback(nil, raw)
		end)
		local result
		gh.get_pr_edit_info(7, function(err, data)
			result = { err = err, data = data }
		end)
		assert.are.same({ "pr", "view", "7", "--json", FIELDS }, captured_args)
		assert.is_nil(result.err)
		assert.are.same(raw, result.data)
	end)

	it("passes a PR URL to gh pr view as is, so the repository is pinned", function()
		local captured_args
		helpers.mock(gh, "run_json", function(args, callback)
			captured_args = args
			callback(nil, { number = 7 })
		end)
		gh.get_pr_edit_info("https://github.com/o/r/pull/7", function() end)
		assert.are.same({ "pr", "view", "https://github.com/o/r/pull/7", "--json", FIELDS }, captured_args)
	end)

	it("normalizes JSON nulls: lists become empty, scalars absent", function()
		helpers.mock(gh, "run_json", function(_, callback)
			callback(nil, {
				number = vim.NIL,
				url = vim.NIL,
				author = vim.NIL,
				reviewRequests = vim.NIL,
				latestReviews = vim.NIL,
				labels = vim.NIL,
			})
		end)
		local result
		gh.get_pr_edit_info(7, function(_, data)
			result = data
		end)
		assert.are.same({ reviewRequests = {}, latestReviews = {}, labels = {} }, result)
	end)

	it("resolves the PR from the commit on a detached HEAD instead of running gh pr view bare", function()
		helpers.mock(vim, "system", function()
			return {
				wait = function()
					return { code = 1, stdout = "", stderr = "" }
				end,
			}
		end)
		helpers.mock(gh, "get_head_sha", function()
			return "abc123"
		end)
		helpers.mock(gh, "get_pr_by_commit", function(_, callback)
			callback(nil, { number = 12 })
		end)
		local captured_args
		helpers.mock(gh, "run_json", function(args, callback)
			captured_args = args
			callback(nil, { number = 12 })
		end)
		gh.get_pr_edit_info(nil, function() end)
		assert.are.same({ "pr", "view", "12", "--json", FIELDS }, captured_args)
	end)

	it("passes a gh pr view failure through as the error", function()
		local called_run = false
		helpers.mock(gh, "run_json", function(_, callback)
			called_run = true
			callback("HTTP 401: Bad credentials", nil)
		end)
		local result, result_err
		gh.get_pr_edit_info(3, function(err, data)
			result_err, result = err, data
		end)
		assert.is_true(called_run)
		assert.are.equal("HTTP 401: Bad credentials", result_err)
		assert.is_nil(result)
	end)
end)

describe("is_no_pr_error", function()
	local helpers_for_no_pr = require("tests.helpers")

	it("matches gh's no-PR message", function()
		assert.is_true(gh.is_no_pr_error('no pull requests found for branch "feat/x"\n'))
	end)

	it("matches the commit lookup's no-PR message used on a detached HEAD", function()
		local msg
		helpers_for_no_pr.mock(gh, "run_json", function(_, callback)
			callback(nil, {})
		end)
		gh.get_pr_by_commit("abcdef1234567", function(err)
			msg = err
		end)
		helpers_for_no_pr.cleanup()
		assert.is_true(gh.is_no_pr_error(msg))
	end)

	it("does not match other failures or nil", function()
		assert.is_false(gh.is_no_pr_error("HTTP 401: Bad credentials"))
		assert.is_false(gh.is_no_pr_error("fetching commit: No PR found for commit"))
		assert.is_false(gh.is_no_pr_error(nil))
	end)
end)

describe("build_pr_state_args", function()
	it("maps each action to its gh command", function()
		assert.are.same({ "pr", "ready", "5" }, gh.build_pr_state_args("ready", 5))
		assert.are.same({ "pr", "ready", "5", "--undo" }, gh.build_pr_state_args("draft", 5))
		assert.are.same({ "pr", "close", "5" }, gh.build_pr_state_args("close", 5))
		assert.are.same({ "pr", "reopen", "5" }, gh.build_pr_state_args("reopen", 5))
	end)

	it("returns nil for an unknown action", function()
		assert.is_nil(gh.build_pr_state_args("merge", 5))
	end)
end)

describe("set_pr_state", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	it("runs the gh command for the action", function()
		local captured_args
		helpers.mock(gh, "run", function(args, callback)
			captured_args = args
			callback(nil, "")
		end)
		local result = "unset"
		gh.set_pr_state("draft", 9, function(err)
			result = err
		end)
		assert.are.same({ "pr", "ready", "9", "--undo" }, captured_args)
		assert.is_nil(result)
	end)

	it("fails without running gh for an unknown action", function()
		local called = false
		helpers.mock(gh, "run", function()
			called = true
		end)
		local result
		gh.set_pr_state("merge", 9, function(err)
			result = err
		end)
		assert.truthy(result:find("Unknown PR state action", 1, true))
		assert.is_false(called)
	end)
end)

describe("review listings pagination", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	local function capture_args(invoke)
		local captured
		helpers.mock(gh, "run_json", function(args, callback)
			captured = args
			callback(nil, {})
		end)
		invoke()
		return captured
	end

	-- The reviews endpoint returns 30 per page oldest first, so without
	-- --paginate the viewer's pending review (the newest) is never found on a
	-- PR with more than 30 reviews.
	it("get_reviews requests every page", function()
		local args = capture_args(function()
			gh.get_reviews(42, function() end)
		end)
		assert.are.equal("repos/{owner}/{repo}/pulls/42/reviews", args[2])
		assert.truthy(vim.tbl_contains(args, "--paginate"))
	end)

	it("get_review_comments requests every page", function()
		local args = capture_args(function()
			gh.get_review_comments(42, 99, function() end)
		end)
		assert.are.equal("repos/{owner}/{repo}/pulls/42/reviews/99/comments", args[2])
		assert.truthy(vim.tbl_contains(args, "--paginate"))
	end)
end)

describe("re_request_review", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	it("errors without calling the API when reviewers is empty", function()
		local run_json_called = false
		helpers.mock(gh, "run_json", function()
			run_json_called = true
		end)
		local got_err
		gh.re_request_review(42, {}, function(err, _)
			got_err = err
		end)
		assert.is_false(run_json_called)
		assert.truthy(got_err)
	end)
end)

describe("build_path_segment", function()
	it("keeps RFC 3986 unreserved characters as they are", function()
		assert.are.equal("bug-fix_1.2~x", gh.build_path_segment("bug-fix_1.2~x"))
	end)

	it("percent-encodes spaces, slashes, colons and percent signs", function()
		assert.are.equal("good%20first%20issue", gh.build_path_segment("good first issue"))
		assert.are.equal("area%2Fui", gh.build_path_segment("area/ui"))
		assert.are.equal("type%3Abug", gh.build_path_segment("type:bug"))
		assert.are.equal("100%25", gh.build_path_segment("100%"))
	end)

	it("percent-encodes each byte of a multibyte character", function()
		assert.are.equal("%E3%83%90%E3%82%B0", gh.build_path_segment("バグ"))
	end)
end)

describe("reviewer and label requests", function()
	local helpers = require("tests.helpers")
	local captured

	before_each(function()
		captured = nil
		helpers.mock(gh, "run_json", function(args, callback, stdin)
			captured = { args = args, stdin = stdin }
			callback(nil, {})
		end)
	end)

	after_each(function()
		helpers.cleanup()
	end)

	it("remove_review_request sends DELETE with the logins as JSON", function()
		gh.remove_review_request(42, { "alice" }, function() end)
		assert.are.equal("repos/{owner}/{repo}/pulls/42/requested_reviewers", captured.args[2])
		assert.is_truthy(table.concat(captured.args, " "):find("--method DELETE --input -", 1, true))
		assert.are.same({ reviewers = { "alice" } }, vim.json.decode(captured.stdin))
	end)

	it("remove_review_request errors without calling the API when reviewers is empty", function()
		local got_err
		gh.remove_review_request(42, {}, function(err)
			got_err = err
		end)
		assert.is_nil(captured)
		assert.truthy(got_err)
	end)

	it("get_repo_labels lists every page of the repository labels", function()
		gh.get_repo_labels(function() end)
		assert.are.same({ "api", "repos/{owner}/{repo}/labels", "--paginate" }, captured.args)
	end)

	it("add_labels sends POST with the label names as JSON", function()
		gh.add_labels(42, { "bug" }, function() end)
		assert.are.equal("repos/{owner}/{repo}/issues/42/labels", captured.args[2])
		assert.is_truthy(table.concat(captured.args, " "):find("--method POST --input -", 1, true))
		assert.are.same({ labels = { "bug" } }, vim.json.decode(captured.stdin))
	end)

	it("add_labels errors without calling the API when names is empty", function()
		local got_err
		gh.add_labels(42, {}, function(err)
			got_err = err
		end)
		assert.is_nil(captured)
		assert.truthy(got_err)
	end)

	it("build_repo_api_path uses the given repository or gh's template", function()
		assert.are.equal("repos/octo/fude", gh.build_repo_api_path("octo/fude"))
		assert.are.equal("repos/{owner}/{repo}", gh.build_repo_api_path(nil))
		assert.are.equal("//ghe.example.com/repos/octo/fude", gh.build_repo_api_path("ghe.example.com/octo/fude"))
	end)

	it("sends every editor request to the given repository", function()
		local paths = {}
		local function record()
			table.insert(paths, captured.args[2])
		end
		gh.get_collaborators(record, nil, "octo/fude")
		gh.get_repo_labels(record, "octo/fude")
		gh.re_request_review(42, { "alice" }, record, "octo/fude")
		gh.remove_review_request(42, { "alice" }, record, "octo/fude")
		gh.add_labels(42, { "bug" }, record, "octo/fude")
		gh.remove_label(42, "bug", record, "octo/fude")
		assert.are.same({
			"repos/octo/fude/collaborators",
			"repos/octo/fude/labels",
			"repos/octo/fude/pulls/42/requested_reviewers",
			"repos/octo/fude/pulls/42/requested_reviewers",
			"repos/octo/fude/issues/42/labels",
			"repos/octo/fude/issues/42/labels/bug",
		}, paths)
	end)

	it("remove_label sends DELETE to the encoded label path", function()
		gh.remove_label(42, "good first issue", function() end)
		assert.are.same({
			"api",
			"repos/{owner}/{repo}/issues/42/labels/good%20first%20issue",
			"--method",
			"DELETE",
		}, captured.args)
	end)
end)

describe("parse_subject_reactions", function()
	local map = { THUMBS_UP = "+1", HEART = "heart" }

	it("converts a GraphQL reactions page to the REST listing shape", function()
		local data = {
			data = {
				node = {
					reactions = {
						pageInfo = { hasNextPage = true, endCursor = "C1" },
						nodes = {
							{ databaseId = 7, content = "THUMBS_UP", user = { login = "alice" } },
							{ databaseId = vim.NIL, content = "HEART", user = vim.NIL },
							{ databaseId = 9, content = "UNKNOWN", user = { login = "bob" } },
							vim.NIL,
						},
					},
				},
			},
		}
		local list, has_next, cursor, err = gh.parse_subject_reactions(data, map)
		assert.is_nil(err)
		assert.are.same({
			{ id = 7, content = "+1", user = { login = "alice" } },
			{ id = 0, content = "heart", user = nil },
		}, list)
		assert.is_true(has_next)
		assert.are.equal("C1", cursor)
	end)

	it("reports the last page without a cursor", function()
		local data = { data = { node = { reactions = { pageInfo = { hasNextPage = false, endCursor = vim.NIL } } } } }
		local list, has_next, cursor = gh.parse_subject_reactions(data, map)
		assert.are.same({}, list)
		assert.is_false(has_next)
		assert.is_nil(cursor)
	end)

	it("is an error when the node is missing or not a Reactable", function()
		for _, data in ipairs({ nil, {}, { data = { node = vim.NIL } }, { data = { node = {} } } }) do
			local list, _, _, err = gh.parse_subject_reactions(data, map)
			assert.is_nil(list)
			assert.is_not_nil(err)
		end
	end)
end)

describe("parse_review_reaction_groups", function()
	it("maps node id to reactionGroups, skipping null nodes and missing lists", function()
		local groups = { { content = "THUMBS_UP", users = { totalCount = 1 } } }
		local data = {
			data = {
				nodes = {
					{ id = "PRR_1", reactionGroups = groups },
					vim.NIL,
					{ id = "PRR_2", reactionGroups = vim.NIL },
				},
			},
		}
		assert.are.same({ PRR_1 = groups }, gh.parse_review_reaction_groups(data))
	end)

	it("returns an empty map for a malformed answer", function()
		assert.are.same({}, gh.parse_review_reaction_groups({ data = vim.NIL }))
	end)
end)

describe("get_review_reaction_groups", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	local function count_ids(args)
		local n = 0
		for _, a in ipairs(args) do
			if a:match("^ids%[%]=") then
				n = n + 1
			end
		end
		return n
	end

	it("queries REVIEW_REACTIONS_BATCH ids at a time and merges the answers", function()
		local ids = {}
		for i = 1, gh.REVIEW_REACTIONS_BATCH + 1 do
			ids[i] = "PRR_" .. i
		end
		local seen = {}
		helpers.mock(gh, "run_json", function(args, cb)
			table.insert(seen, args)
			local first = args[6]:match("^ids%[%]=(.*)$")
			cb(nil, { data = { nodes = { { id = first, reactionGroups = {} } } } })
		end)
		local result
		gh.get_review_reaction_groups(ids, function(err, map)
			assert.is_nil(err)
			result = map
		end)
		assert.are.equal(2, #seen)
		assert.are.equal(gh.REVIEW_REACTIONS_BATCH, count_ids(seen[1]))
		assert.are.equal(1, count_ids(seen[2]))
		assert.are.same({ PRR_1 = {}, ["PRR_" .. (gh.REVIEW_REACTIONS_BATCH + 1)] = {} }, result)
	end)

	it("runs no query for an empty list", function()
		local called = false
		helpers.mock(gh, "run_json", function()
			called = true
		end)
		local result
		gh.get_review_reaction_groups({}, function(err, map)
			assert.is_nil(err)
			result = map
		end)
		assert.is_false(called)
		assert.are.same({}, result)
	end)

	it("reports a failed query", function()
		helpers.mock(gh, "run_json", function(_, cb)
			cb("boom", nil)
		end)
		local got_err
		gh.get_review_reaction_groups({ "PRR_1" }, function(err)
			got_err = err
		end)
		assert.are.equal("boom", got_err)
	end)
end)

describe("get_subject_reactions", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	it("follows the pages and passes the node id and cursor as variables", function()
		local seen = {}
		helpers.mock(gh, "run_json", function(args, cb)
			table.insert(seen, args)
			local last = #seen == 1
			cb(nil, {
				data = {
					node = {
						reactions = {
							pageInfo = { hasNextPage = last, endCursor = last and "C1" or vim.NIL },
							nodes = { { databaseId = #seen, content = "HEART", user = { login = "u" .. #seen } } },
						},
					},
				},
			})
		end)
		local result
		gh.get_subject_reactions("PRR_1", { HEART = "heart" }, function(err, list)
			assert.is_nil(err)
			result = list
		end)
		assert.are.equal(2, #seen)
		assert.are.equal("id=PRR_1", seen[1][6])
		assert.is_nil(seen[1][8])
		assert.are.equal("cursor=C1", seen[2][8])
		assert.are.same(
			{ "u1", "u2" },
			vim.tbl_map(function(r)
				return r.user.login
			end, result)
		)
	end)
end)

describe("build_reaction_mutation / set_subject_reaction", function()
	local helpers = require("tests.helpers")

	after_each(function()
		helpers.cleanup()
	end)

	it("builds addReaction or removeReaction on the subject", function()
		assert.truthy(gh.build_reaction_mutation(true):find("addReaction%(input: {subjectId: %$id, content: %$content}%)"))
		assert.truthy(
			gh.build_reaction_mutation(false):find("removeReaction%(input: {subjectId: %$id, content: %$content}%)")
		)
	end)

	it("passes the node id and the enum as variables", function()
		local seen
		helpers.mock(gh, "run_json", function(args, cb)
			seen = args
			cb(nil, {})
		end)
		local done_err = "unset"
		gh.set_subject_reaction("PRR_1", "THUMBS_UP", false, function(err)
			done_err = err
		end)
		assert.is_nil(done_err)
		assert.are.equal("query=" .. gh.build_reaction_mutation(false), seen[4])
		assert.are.equal("id=PRR_1", seen[6])
		assert.are.equal("content=THUMBS_UP", seen[8])
	end)
end)

describe("gh api host", function()
	local helpers = require("tests.helpers")
	local config = require("fude.config")
	local commands, browse

	-- Record every gh process; `gh browse -n` answers with `browse`.
	before_each(function()
		gh._reset_hosts()
		config.state.pr_url = nil
		commands = {}
		browse = { code = 0, stdout = "https://ghe.example.com/o/r\n", stderr = "" }
		helpers.mock(vim, "system", function(cmd, opts, on_exit)
			table.insert(commands, { cmd = cmd, cwd = opts.cwd })
			on_exit(cmd[2] == "browse" and browse or { code = 0, stdout = "{}", stderr = "" })
		end)
	end)

	after_each(function()
		config.state.pr_url = nil
		gh._reset_hosts()
		helpers.cleanup()
	end)

	local function run(args, cwd)
		local result
		gh.run(args, function(err, out)
			result = { err = err, out = out }
		end, nil, cwd)
		assert.is_true(helpers.wait_for(function()
			return result ~= nil
		end))
		return result
	end

	it("sends a comment to the GitHub Enterprise host of the working directory's repository", function()
		local done
		gh.create_comment(1, "sha", "a.lua", 3, "hi", function()
			done = true
		end)
		assert.is_true(helpers.wait_for(function()
			return done
		end))
		assert.are.same({ "gh", "browse", "-n" }, commands[1].cmd)
		assert.are.same(
			{ "gh", "api", "--hostname", "ghe.example.com", "repos/{owner}/{repo}/pulls/1/comments" },
			vim.list_slice(commands[2].cmd, 1, 5)
		)
		assert.are.equal(vim.uv.cwd(), commands[2].cwd)
	end)

	it("asks gh for the host once per directory, also for requests made meanwhile", function()
		local done = 0
		for _ = 1, 3 do
			gh.run({ "api", "user" }, function()
				done = done + 1
			end)
		end
		assert.is_true(helpers.wait_for(function()
			return done == 3
		end))
		run({ "api", "user" })
		local asked = vim.tbl_filter(function(c)
			return c.cmd[2] == "browse"
		end, commands)
		assert.are.equal(1, #asked)
		assert.are.equal(5, #commands)
	end)

	it("uses the reviewed PR's host for requests that do not name a repository", function()
		config.state.pr_url = "https://review.example.com/o/r/pull/7"
		run({ "api", "graphql", "-f", "query=q" })
		assert.are.equal(1, #commands)
		assert.are.same({ "--hostname", "review.example.com" }, vim.list_slice(commands[1].cmd, 3, 4))
	end)

	it("follows the working directory when gh fills in {owner}/{repo} or a cwd is given", function()
		config.state.pr_url = "https://review.example.com/o/r/pull/7"
		run({ "api", "repos/{owner}/{repo}/labels" })
		assert.are.equal("ghe.example.com", commands[2].cmd[4])
		run({ "api", "user" }, "/some/dir")
		assert.are.equal("/some/dir", commands[3].cwd)
		assert.are.equal("ghe.example.com", commands[4].cmd[4])
	end)

	it("uses the host of an explicit repository", function()
		config.state.pr_url = "https://github.com/o/r/pull/7"
		run({ "api", gh.build_repo_api_path("ghe.example.com/o/r") .. "/labels", "--paginate" })
		assert.are.same({ "gh", "api", "--hostname", "ghe.example.com", "repos/o/r/labels", "--paginate" }, commands[1].cmd)
	end)

	it("keeps field values that look like an endpoint or a template", function()
		local args = { "api", "repos/o/r/x", "-f", "//h/repos/a/b", "-f", "body={owner}" }
		assert.are.equal(args, (gh.split_api_host(args)))
		assert.is_false(gh.has_repo_template(args))
		assert.is_true(gh.has_repo_template({ "api", "graphql", "-F", "owner={owner}" }))
	end)

	it("reports an unknown host instead of running the request, and asks again next time", function()
		browse = { code = 1, stdout = "", stderr = "no remotes" }
		local result = run({ "api", "user" })
		assert.truthy(result.err:find("no remotes", 1, true))
		assert.are.equal(1, #commands)
		browse = { code = 0, stdout = "https://github.com/o/r\n", stderr = "" }
		assert.is_nil(run({ "api", "user" }).err)
		assert.are.equal("github.com", commands[3].cmd[4])
	end)

	it("leaves other gh commands alone", function()
		run({ "pr", "view", "1" })
		assert.are.same({ "gh", "pr", "view", "1" }, commands[1].cmd)
		assert.are.equal(1, #commands)
	end)

	it("learns the host from the PR lookup", function()
		helpers.mock(vim, "system", function(cmd, _, on_exit)
			table.insert(commands, { cmd = cmd })
			if cmd[1] == "git" then
				return {
					wait = function()
						return { code = 0 }
					end,
				}
			end
			on_exit({ code = 0, stdout = '{"url":"https://ghe.example.com/o/r/pull/1"}' })
		end)
		local done
		gh.get_pr_info(function()
			done = true
		end)
		assert.is_true(helpers.wait_for(function()
			return done
		end))
		assert.are.equal("ghe.example.com", gh.current_host())
		run({ "api", "repos/{owner}/{repo}/pulls" })
		assert.are.equal("ghe.example.com", commands[#commands].cmd[4])
		assert.are.equal(3, #commands)
	end)
end)
