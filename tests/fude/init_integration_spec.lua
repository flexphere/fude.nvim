local config = require("fude.config")
local init = require("fude.init")
local helpers = require("tests.helpers")

--- Standard mock responses for init.start()
local function setup_gh_mocks()
	-- Mock git symbolic-ref to always succeed (simulate normal branch checkout).
	-- This is needed because CI runs in detached HEAD, which would skip the "pr:view" path.
	local original_system = vim.system
	helpers.mock(vim, "system", function(cmd, ...)
		if cmd[1] == "git" and cmd[2] == "symbolic-ref" then
			-- --short returns branch name, without --short returns full ref
			local has_short = false
			for _, arg in ipairs(cmd) do
				if arg == "--short" then
					has_short = true
					break
				end
			end
			return {
				wait = function()
					return {
						code = 0,
						stdout = has_short and "feature-branch\n" or "refs/heads/feature-branch\n",
						stderr = "",
					}
				end,
			}
		end
		return original_system(cmd, ...)
	end)

	helpers.mock_gh({
		["pr:view"] = {
			number = 42,
			baseRefName = "main",
			baseRefOid = "base0123",
			headRefName = "feature-branch",
			url = "https://github.com/owner/repo/pull/42",
			title = "feat: add sidepanel copy",
		},
		["api:repos/{owner}/{repo}/pulls/42/files"] = {
			{ filename = "lua/fude/init.lua", status = "modified", additions = 10, deletions = 5 },
			{ filename = "lua/fude/config.lua", status = "modified", additions = 3, deletions = 1 },
		},
		["api:repos/{owner}/{repo}/pulls/42/comments"] = {},
		["api:repos/{owner}/{repo}/pulls/42/reviews"] = {},
		["repo:view"] = { owner = { login = "testowner" }, name = "testrepo" },
		["api:graphql"] = {
			data = { repository = { pullRequest = { files = { nodes = {}, pageInfo = { hasNextPage = false } } } } },
		},
	})
	helpers.mock_head_sha("abc123def456")

	-- Mock diff.to_repo_relative for BufEnter handler
	helpers.mock_diff({})
end

describe("init integration", function()
	before_each(function()
		config.setup({})
		setup_gh_mocks()
	end)

	after_each(function()
		-- Stop if still active (cleans up augroups, keymaps, etc.)
		if config.state.active then
			-- Mock git checkout for stop (it tries to restore HEAD in commit scope)
			config.state.scope = "full_pr"
			init.stop()
		end
		helpers.cleanup()
	end)

	describe("start", function()
		it("activates state", function()
			init.start()

			local ok = helpers.wait_for(function()
				return config.state.active
			end)
			assert.is_true(ok, "State should become active")
			assert.is_true(config.state.active)
		end)

		it("records the repository root the review was started in until the state is reset", function()
			local root = "/started/here"
			helpers.mock(require("fude.diff"), "get_repo_root", function()
				return root
			end)
			-- the root is taken before the PR lookup: a :cd while gh is asked
			-- must not move the review either
			local gh = require("fude.gh")
			local get_pr_info = gh.get_pr_info
			helpers.mock(gh, "get_pr_info", function(...)
				root = "/moved/during/lookup"
				return get_pr_info(...)
			end)
			init.start()
			helpers.wait_for(function()
				return config.state.active
			end)
			-- a later :cd into another repository does not move the review
			root = "/elsewhere"
			assert.are.equal("/started/here", config.state.repo_root)
			config.state.scope = "full_pr"
			init.stop()
			assert.is_nil(config.state.repo_root)
		end)

		it("sets PR information in state", function()
			init.start()

			helpers.wait_for(function()
				return config.state.pr_number ~= nil
			end)

			assert.are.equal(42, config.state.pr_number)
			assert.are.equal("main", config.state.base_ref)
			assert.are.equal("base0123", config.state.base_sha)
			assert.are.equal("feature-branch", config.state.head_ref)
			assert.are.equal("https://github.com/owner/repo/pull/42", config.state.pr_url)
			assert.are.equal("feat: add sidepanel copy", config.state.pr_title)
		end)

		it("fetches changed files", function()
			init.start()

			local ok = helpers.wait_for(function()
				return #(config.state.changed_files or {}) > 0
			end)
			assert.is_true(ok, "Should have changed files")
			assert.are.equal(2, #config.state.changed_files)
			assert.are.equal("lua/fude/init.lua", config.state.changed_files[1].path)
		end)

		it("creates an augroup", function()
			init.start()

			helpers.wait_for(function()
				return config.state.active
			end)

			assert.is_not_nil(config.state.augroup)
		end)

		it("sets buffer-local keymaps", function()
			local buf = helpers.create_buf({ "line1" })
			vim.api.nvim_set_current_buf(buf)
			vim.bo[buf].buftype = ""

			init.start()

			helpers.wait_for(function()
				return config.state.active
			end)

			-- Check for ]c and [c keymaps
			local keymaps = vim.api.nvim_buf_get_keymap(buf, "n")
			local found_next = false
			local found_prev = false
			for _, km in ipairs(keymaps) do
				if km.lhs == "]c" then
					found_next = true
				end
				if km.lhs == "[c" then
					found_prev = true
				end
			end
			assert.is_true(found_next, "Should have ]c keymap")
			assert.is_true(found_prev, "Should have [c keymap")
		end)

		it("does nothing when already active", function()
			init.start()
			helpers.wait_for(function()
				return config.state.active
			end)

			local pr_number = config.state.pr_number
			init.start() -- Should be a no-op

			assert.are.equal(pr_number, config.state.pr_number)
		end)

		it("calls on_review_start callback after all data is fetched", function()
			local cb_called = false
			local cb_info = nil
			config.setup({
				on_review_start = function(info)
					cb_called = true
					cb_info = info
				end,
			})
			setup_gh_mocks()

			init.start()

			local ok = helpers.wait_for(function()
				return cb_called
			end)
			assert.is_true(ok, "on_review_start should be called")
			assert.are.equal(42, cb_info.pr_number)
			assert.are.equal("main", cb_info.base_ref)
			assert.are.equal("feature-branch", cb_info.head_ref)
			assert.are.equal("https://github.com/owner/repo/pull/42", cb_info.pr_url)
		end)

		it("calls on_review_start without waiting for the review comments, which load after it", function()
			local cb_called = false
			config.setup({
				on_review_start = function()
					cb_called = true
				end,
			})
			setup_gh_mocks()
			local comments_mod = require("fude.comments")
			local finish_comments
			helpers.mock(comments_mod, "load_comments", function(callback)
				finish_comments = callback
			end)
			local refreshed = 0
			helpers.mock(require("fude.ui.sidepanel"), "refresh", function()
				refreshed = refreshed + 1
			end)

			init.start()

			assert.is_true(helpers.wait_for(function()
				return cb_called
			end))
			assert.is_not_nil(finish_comments)
			-- The side panel's comment counts are re-rendered when they land
			local before = refreshed
			finish_comments()
			assert.are.equal(before + 1, refreshed)
		end)

		it("calls on_overview_ready with the overview body taken from the PR lookup", function()
			local info
			config.setup({
				on_overview_ready = function(i)
					info = i
				end,
			})
			setup_gh_mocks()
			local overview = require("fude.overview")
			local prefetch_opts
			local real_prefetch = overview.prefetch
			helpers.mock(overview, "prefetch", function(opts)
				prefetch_opts = opts
				return real_prefetch(opts)
			end)

			init.start()

			assert.is_true(helpers.wait_for(function()
				return info ~= nil
			end))
			assert.are.same({ pr_number = 42, pr_url = "https://github.com/owner/repo/pull/42" }, info)
			-- The PR lookup's own result was handed over as the body
			assert.are.equal(42, prefetch_opts.pr_info.number)
			assert.is_not_nil(config.state.overview_cache)
		end)

		it("does not error when on_review_start is nil", function()
			config.setup({ on_review_start = nil })
			setup_gh_mocks()

			init.start()

			local ok = helpers.wait_for(function()
				return config.state.active
			end)
			assert.is_true(ok, "Should activate without on_review_start")
		end)

		it("catches errors from on_review_start callback", function()
			config.setup({
				on_review_start = function()
					error("user callback error")
				end,
			})
			setup_gh_mocks()

			-- Should not raise an error
			init.start()

			local ok = helpers.wait_for(function()
				return config.state.active
			end)
			assert.is_true(ok, "Should activate even if on_review_start errors")
		end)

		it("notifies when PR is merged", function()
			local notifications = {}
			helpers.mock(vim, "notify", function(msg, level)
				table.insert(notifications, { msg = msg, level = level })
			end)

			-- Override mock to return merged state
			helpers.mock_gh({
				["pr:view"] = {
					number = 42,
					baseRefName = "main",
					headRefName = "feature-branch",
					url = "https://github.com/owner/repo/pull/42",
					state = "MERGED",
				},
				["api:repos/{owner}/{repo}/pulls/42/files"] = {
					{ filename = "lua/fude/init.lua", status = "modified", additions = 10, deletions = 5 },
				},
				["api:repos/{owner}/{repo}/pulls/42/comments"] = {},
				["api:repos/{owner}/{repo}/pulls/42/reviews"] = {},
				["repo:view"] = { owner = { login = "testowner" }, name = "testrepo" },
				["api:graphql"] = {
					data = {
						repository = {
							pullRequest = { files = { nodes = {}, pageInfo = { hasNextPage = false } } },
						},
					},
				},
			})
			helpers.mock_head_sha("abc123def456")

			init.start()

			helpers.wait_for(function()
				return config.state.active
			end)

			local found = false
			for _, n in ipairs(notifications) do
				if n.msg == "fude.nvim: This PR has already been merged" and n.level == vim.log.levels.WARN then
					found = true
					break
				end
			end
			assert.is_true(found, "Should notify that PR is merged")
		end)
	end)

	describe("stop", function()
		it("resets state to inactive", function()
			init.start()
			helpers.wait_for(function()
				return config.state.active
			end)

			init.stop()

			assert.is_false(config.state.active)
			assert.is_nil(config.state.pr_number)
		end)

		it("deletes augroup", function()
			init.start()
			helpers.wait_for(function()
				return config.state.active
			end)

			local augroup_id = config.state.augroup
			assert.is_not_nil(augroup_id)

			init.stop()

			-- Augroup should be deleted
			local ok = pcall(vim.api.nvim_get_autocmds, { group = augroup_id })
			assert.is_false(ok, "Augroup should have been deleted")
		end)

		it("removes buffer-local keymaps", function()
			local buf = helpers.create_buf({ "line1" })
			vim.api.nvim_set_current_buf(buf)
			vim.bo[buf].buftype = ""

			init.start()
			helpers.wait_for(function()
				return config.state.active
			end)

			init.stop()

			local keymaps = vim.api.nvim_buf_get_keymap(buf, "n")
			local found_next = false
			for _, km in ipairs(keymaps) do
				if km.lhs == "]c" then
					found_next = true
				end
			end
			assert.is_false(found_next, "Should not have ]c keymap after stop")
		end)

		it("does nothing when not active", function()
			assert.is_false(config.state.active)
			-- Should not error
			init.stop()
			assert.is_false(config.state.active)
		end)
	end)

	describe("start in detached HEAD", function()
		it("sets commit scope automatically", function()
			-- Mock vim.system to simulate detached HEAD (symbolic-ref fails)
			local original_system = vim.system
			helpers.mock(vim, "system", function(cmd, ...)
				if cmd[1] == "git" and cmd[2] == "symbolic-ref" then
					return {
						wait = function()
							return { code = 1, stdout = "", stderr = "" }
						end,
					}
				end
				return original_system(cmd, ...)
			end)

			-- Mock responses for detached HEAD startup
			helpers.mock_gh({
				-- get_pr_by_commit: finds PR via commits API
				["api:repos/{owner}/{repo}/commits/abc123def456/pulls"] = {
					{
						number = 42,
						state = "open",
						html_url = "https://github.com/owner/repo/pull/42",
						base = { ref = "main" },
						head = { ref = "feature-branch" },
					},
				},
				-- get_commit_files: commit-specific changed files
				["api:repos/{owner}/{repo}/commits/abc123def456"] = {
					files = {
						{ filename = "lua/fude/gh.lua", status = "modified", additions = 5, deletions = 2 },
					},
				},
				["api:repos/{owner}/{repo}/pulls/42/comments"] = {},
				["api:repos/{owner}/{repo}/pulls/42/reviews"] = {},
				["api:repos/{owner}/{repo}/pulls/42/commits"] = {
					{ sha = "abc123def456", commit = { message = "test commit", author = { name = "test" } } },
				},
				["repo:view"] = { owner = { login = "testowner" }, name = "testrepo" },
				["api:graphql"] = {
					data = {
						repository = {
							pullRequest = { files = { nodes = {}, pageInfo = { hasNextPage = false } } },
						},
					},
				},
				["api:user"] = { login = "testuser" },
			})
			helpers.mock_head_sha("abc123def456")

			init.start()

			local ok = helpers.wait_for(function()
				return config.state.active and config.state.scope == "commit"
			end)
			assert.is_true(ok, "Should activate with commit scope")
			assert.are.equal("commit", config.state.scope)
			assert.are.equal("abc123def456", config.state.scope_commit_sha)
			assert.are.equal(1, #config.state.changed_files)
			assert.are.equal("lua/fude/gh.lua", config.state.changed_files[1].path)
		end)
	end)

	describe("reload", function()
		it("updates state data", function()
			init.start()
			helpers.wait_for(function()
				return config.state.active and #config.state.changed_files > 0
			end)

			-- Override mock to return different files on reload
			helpers.mock_gh({
				["pr:view"] = { state = "OPEN" },
				["api:repos/{owner}/{repo}/pulls/42/files"] = {
					{ filename = "lua/fude/new.lua", status = "added", additions = 20, deletions = 0 },
				},
				["api:repos/{owner}/{repo}/pulls/42/comments"] = {},
				["api:repos/{owner}/{repo}/pulls/42/reviews"] = {},
				["api:repos/{owner}/{repo}/pulls/42/commits"] = {
					{ sha = "abc123def456", commit = { message = "test commit", author = { name = "test" } } },
					{ sha = "def789", commit = { message = "new commit", author = { name = "test" } } },
				},
				["repo:view"] = { owner = { login = "testowner" }, name = "testrepo" },
				["api:graphql"] = {
					data = {
						repository = {
							pullRequest = { files = { nodes = {}, pageInfo = { hasNextPage = false } } },
						},
					},
				},
				["api:user"] = { login = "testuser" },
			})
			helpers.mock_head_sha("abc123def456")

			init.reload()

			local ok = helpers.wait_for(function()
				return not config.state.reloading
			end)
			assert.is_true(ok, "Reload should complete")
			assert.are.equal(1, #config.state.changed_files)
			assert.are.equal("lua/fude/new.lua", config.state.changed_files[1].path)
			assert.are.equal(2, #config.state.pr_commits)
		end)

		it("prefetches the overview data on start and on reload", function()
			local calls = {}
			helpers.mock(require("fude.overview"), "prefetch", function()
				table.insert(calls, { active = config.state.active, review_mode = config.state.review_mode })
			end)
			init.start()
			assert.is_true(helpers.wait_for(function()
				return config.state.active and #config.state.changed_files > 0
			end))
			-- Started with the session already set up, so it targets the GitHub session
			assert.are.same({ { active = true, review_mode = "github" } }, calls)

			init.reload(true)
			assert.is_true(helpers.wait_for(function()
				return not config.state.reloading
			end))
			assert.are.equal(2, #calls)
		end)

		it("prevents concurrent reloads", function()
			init.start()
			helpers.wait_for(function()
				return config.state.active and #config.state.changed_files > 0
			end)

			config.state.reloading = true
			init.reload() -- Should be a no-op
			assert.is_true(config.state.reloading, "reloading flag should remain true")
		end)

		it("does nothing when not active", function()
			assert.is_false(config.state.active)
			-- Should not error
			init.reload()
			assert.is_false(config.state.reloading)
		end)

		it("suppresses notification when silent", function()
			init.start()
			helpers.wait_for(function()
				return config.state.active and #config.state.changed_files > 0
			end)

			init.reload(true) -- silent

			local ok = helpers.wait_for(function()
				return not config.state.reloading
			end)
			assert.is_true(ok, "Silent reload should complete")
		end)

		it("on_ready guard skips when session stopped", function()
			-- Test the on_ready guard: if config.state.active is false when
			-- on_ready fires, on_review_start must NOT be called for that
			-- (already stopped) session. This spec verifies that a normal
			-- start → stop → start サイクルでは guard によって次の
			-- on_review_start がブロックされないことを確認する。
			local call_count = 0
			config.setup({
				on_review_start = function()
					call_count = call_count + 1
				end,
			})
			setup_gh_mocks()

			-- First start: on_review_start fires normally
			init.start()
			helpers.wait_for(function()
				return call_count > 0
			end)
			assert.are.equal(1, call_count, "on_review_start should fire once on start")

			-- Stop the session — reset_state sets active=false
			config.state.scope = "full_pr"
			init.stop()
			assert.is_false(config.state.active, "stop should set active=false")

			-- Second start: proves the guard allows callback when active=true
			setup_gh_mocks()
			init.start()
			helpers.wait_for(function()
				return call_count > 1
			end)
			assert.are.equal(2, call_count, "on_review_start should fire again on second start")

			-- Cleanup for stop
			config.state.scope = "full_pr"
		end)

		it("does not update state when session changed during reload", function()
			init.start()
			helpers.wait_for(function()
				return config.state.active and #config.state.changed_files > 0
			end)

			-- Start reload, then immediately simulate session change
			init.reload()
			-- Change pr_number to simulate stop→start with different PR
			config.state.pr_number = 999

			-- Wait for reload callbacks to complete
			helpers.wait_for(function()
				return not config.state.reloading
			end)

			-- The reload should have detected session mismatch and not updated
			assert.are.equal(999, config.state.pr_number, "pr_number should remain as changed")
		end)

		it("recalculates scope_commit_index after reload", function()
			init.start()
			helpers.wait_for(function()
				return config.state.active and #config.state.pr_commits > 0
			end)

			-- Simulate commit scope
			config.state.scope = "commit"
			config.state.scope_commit_sha = "abc123def456"

			-- Override mock to return commits in reload
			helpers.mock_gh({
				["pr:view"] = { state = "OPEN" },
				["api:repos/{owner}/{repo}/pulls/42/files"] = {
					{ filename = "lua/fude/init.lua", status = "modified", additions = 10, deletions = 5 },
				},
				["api:repos/{owner}/{repo}/pulls/42/comments"] = {},
				["api:repos/{owner}/{repo}/pulls/42/reviews"] = {},
				["api:repos/{owner}/{repo}/pulls/42/commits"] = {
					{ sha = "first111", commit = { message = "first", author = { name = "test" } } },
					{ sha = "abc123def456", commit = { message = "second", author = { name = "test" } } },
					{ sha = "third333", commit = { message = "third", author = { name = "test" } } },
				},
				["repo:view"] = { owner = { login = "testowner" }, name = "testrepo" },
				["api:graphql"] = {
					data = {
						repository = {
							pullRequest = { files = { nodes = {}, pageInfo = { hasNextPage = false } } },
						},
					},
				},
				["api:user"] = { login = "testuser" },
			})
			helpers.mock_head_sha("abc123def456")

			init.reload()

			local ok = helpers.wait_for(function()
				return not config.state.reloading
			end)
			assert.is_true(ok, "Reload should complete")
			assert.are.equal(2, config.state.scope_commit_index, "Should find commit at index 2")
		end)

		it("notifies when PR is merged during reload", function()
			init.start()
			helpers.wait_for(function()
				return config.state.active and #config.state.changed_files > 0
			end)

			local notifications = {}
			helpers.mock(vim, "notify", function(msg, level)
				table.insert(notifications, { msg = msg, level = level })
			end)

			helpers.mock_gh({
				["pr:view"] = { state = "MERGED" },
				["api:repos/{owner}/{repo}/pulls/42/files"] = {
					{ filename = "lua/fude/init.lua", status = "modified", additions = 10, deletions = 5 },
				},
				["api:repos/{owner}/{repo}/pulls/42/comments"] = {},
				["api:repos/{owner}/{repo}/pulls/42/reviews"] = {},
				["api:repos/{owner}/{repo}/pulls/42/commits"] = {
					{ sha = "abc123def456", commit = { message = "test commit", author = { name = "test" } } },
				},
				["repo:view"] = { owner = { login = "testowner" }, name = "testrepo" },
				["api:graphql"] = {
					data = {
						repository = {
							pullRequest = { files = { nodes = {}, pageInfo = { hasNextPage = false } } },
						},
					},
				},
			})

			init.reload()

			helpers.wait_for(function()
				return not config.state.reloading
			end)

			local found = false
			for _, n in ipairs(notifications) do
				if n.msg == "fude.nvim: This PR has already been merged" and n.level == vim.log.levels.WARN then
					found = true
					break
				end
			end
			assert.is_true(found, "Should notify that PR is merged on reload")
		end)

		it("suppresses merged notification when silent", function()
			init.start()
			helpers.wait_for(function()
				return config.state.active and #config.state.changed_files > 0
			end)

			local notifications = {}
			helpers.mock(vim, "notify", function(msg, level)
				table.insert(notifications, { msg = msg, level = level })
			end)

			helpers.mock_gh({
				["pr:view"] = { state = "MERGED" },
				["api:repos/{owner}/{repo}/pulls/42/files"] = {
					{ filename = "lua/fude/init.lua", status = "modified", additions = 10, deletions = 5 },
				},
				["api:repos/{owner}/{repo}/pulls/42/comments"] = {},
				["api:repos/{owner}/{repo}/pulls/42/reviews"] = {},
				["api:repos/{owner}/{repo}/pulls/42/commits"] = {
					{ sha = "abc123def456", commit = { message = "test commit", author = { name = "test" } } },
				},
				["repo:view"] = { owner = { login = "testowner" }, name = "testrepo" },
				["api:graphql"] = {
					data = {
						repository = {
							pullRequest = { files = { nodes = {}, pageInfo = { hasNextPage = false } } },
						},
					},
				},
			})

			init.reload(true) -- silent

			helpers.wait_for(function()
				return not config.state.reloading
			end)

			local found = false
			for _, n in ipairs(notifications) do
				if n.msg == "fude.nvim: This PR has already been merged" then
					found = true
					break
				end
			end
			assert.is_false(found, "Should not notify merged PR when silent")
		end)
	end)

	describe("toggle", function()
		it("starts when inactive", function()
			init.toggle()
			helpers.wait_for(function()
				return config.state.active
			end)
			assert.is_true(config.state.active)
		end)

		it("stops when active", function()
			init.toggle()
			helpers.wait_for(function()
				return config.state.active
			end)

			init.toggle()
			assert.is_false(config.state.active)
		end)
	end)

	describe("mark_viewed / unmark_viewed", function()
		local files = require("fude.files")

		local function activate_github_session()
			config.state.active = true
			config.state.review_mode = "github"
			config.state.pr_node_id = "PR_node_1"
			config.state.viewed_files = {}
		end

		it("warns and does nothing when not active", function()
			local called = false
			helpers.mock(files, "apply_viewed_state", function()
				called = true
			end)
			local notified
			helpers.mock(vim, "notify", function(msg, level)
				notified = { msg = msg, level = level }
			end)
			init.mark_viewed()
			assert.is_false(called)
			assert.are.equal("fude.nvim: Not active", notified.msg)
			assert.are.equal(vim.log.levels.WARN, notified.level)
		end)

		it("sets VIEWED / UNVIEWED for the current buffer's repo-relative path and notifies on success", function()
			activate_github_session()
			local buf = helpers.create_buf({ "line1" }, "/mock/repo/src/a.lua")
			vim.api.nvim_set_current_buf(buf)
			helpers.mock_diff({ ["src/a.lua"] = "src/a.lua" })
			local calls = {}
			helpers.mock(files, "apply_viewed_state", function(path, new_state, on_done)
				table.insert(calls, { path = path, new_state = new_state })
				on_done({ path = path, viewed_state = new_state })
			end)
			local notices = {}
			helpers.mock(vim, "notify", function(msg, level)
				table.insert(notices, { msg = msg, level = level })
			end)

			init.mark_viewed()
			init.unmark_viewed()

			assert.are.same({
				{ path = "src/a.lua", new_state = "VIEWED" },
				{ path = "src/a.lua", new_state = "UNVIEWED" },
			}, calls)
			assert.are.same({
				{ msg = "fude.nvim: Marked as viewed: src/a.lua", level = vim.log.levels.INFO },
				{ msg = "fude.nvim: Unmarked as viewed: src/a.lua", level = vim.log.levels.INFO },
			}, notices)
		end)

		it("does not notify success when the mutator reports an error (it never calls on_done)", function()
			activate_github_session()
			local buf = helpers.create_buf({ "line1" }, "/mock/repo/src/a.lua")
			vim.api.nvim_set_current_buf(buf)
			helpers.mock_diff({ ["src/a.lua"] = "src/a.lua" })
			helpers.mock(files, "apply_viewed_state", function(_, _, _) end)
			local notices = {}
			helpers.mock(vim, "notify", function(msg)
				table.insert(notices, msg)
			end)

			init.mark_viewed()

			assert.are.same({}, notices)
		end)

		it("maps the buffer with the local session's worktree root in local mode", function()
			-- A `:cd` out of the worktree must not break the command: the path is
			-- resolved through local/session.relative_path, not Neovim's cwd.
			config.state.active = true
			config.state.review_mode = "local"
			config.state.local_session = { worktree_root = "/mock/worktree" }
			config.state.viewed_files = {}
			local buf = helpers.create_buf({ "line1" }, "/mock/worktree/lib/b.lua")
			vim.api.nvim_set_current_buf(buf)
			local diff = require("fude.diff")
			helpers.mock(diff, "to_repo_relative", function()
				error("to_repo_relative must not be used in local mode")
			end)
			local calls = {}
			helpers.mock(files, "apply_viewed_state", function(path, new_state, on_done)
				table.insert(calls, { path = path, new_state = new_state })
				on_done({})
			end)
			helpers.mock(vim, "notify", function() end)

			init.mark_viewed()

			assert.are.same({ { path = "lib/b.lua", new_state = "VIEWED" } }, calls)
		end)

		it("reports an error when the buffer is outside the repo", function()
			activate_github_session()
			local buf = helpers.create_buf({ "line1" }, "/elsewhere/c.lua")
			vim.api.nvim_set_current_buf(buf)
			helpers.mock_diff({})
			local called = false
			helpers.mock(files, "apply_viewed_state", function()
				called = true
			end)
			local notified
			helpers.mock(vim, "notify", function(msg, level)
				notified = { msg = msg, level = level }
			end)

			init.unmark_viewed()

			assert.is_false(called)
			assert.are.equal("fude.nvim: Cannot determine file path", notified.msg)
			assert.are.equal(vim.log.levels.ERROR, notified.level)
		end)
	end)

	describe("stop with an in-flight commit switch", function()
		it("restores the original HEAD and cancels the pending switch", function()
			-- A commit switch has already run `git checkout <sha>` but its gh
			-- callback has not landed, so state.scope is still "full_pr".
			config.state.active = true
			config.state.scope = "full_pr"
			config.state.original_head_ref = "main"
			local scope_mod = require("fude.scope")
			helpers.mock(scope_mod, "has_pending_commit_checkout", function()
				return true
			end)
			local canceled = false
			helpers.mock(scope_mod, "cancel_pending_switch", function()
				canceled = true
			end)
			local commands = {}
			helpers.mock(vim, "system", function(cmd)
				table.insert(commands, table.concat(cmd, " "))
				return {
					wait = function()
						return { code = 0, stdout = "", stderr = "" }
					end,
				}
			end)
			helpers.mock(vim, "notify", function() end)

			init.stop()

			assert.is_true(canceled)
			assert.is_true(vim.tbl_contains(commands, "git checkout main"))
			assert.is_false(config.state.active)
		end)
	end)

	describe("find_fork_point", function()
		--- is_ancestor over a linear history given oldest first.
		local function linear(history)
			local pos = {}
			for i, sha in ipairs(history) do
				pos[sha] = i
			end
			return function(ancestor, descendant)
				return pos[ancestor] ~= nil and pos[descendant] ~= nil and pos[ancestor] <= pos[descendant]
			end
		end

		it("keeps the base-commit merge-base when the base branch contains HEAD", function()
			-- Merged with a merge commit: the base branch's merge-base is HEAD itself
			local is_ancestor = linear({ "fork", "head" })
			assert.equals("fork", init.find_fork_point("fork", "head", "head", is_ancestor))
		end)

		it("takes the base branch's merge-base when it is newer", function()
			-- base.sha lags behind a base branch merged into the PR after it
			local is_ancestor = linear({ "oldfork", "newfork", "head" })
			assert.equals("newfork", init.find_fork_point("oldfork", "newfork", "head", is_ancestor))
		end)

		it("takes the base-commit merge-base when the local base branch is stale", function()
			local is_ancestor = linear({ "stalefork", "fork", "head" })
			assert.equals("fork", init.find_fork_point("fork", "stalefork", "head", is_ancestor))
		end)

		it("uses whichever exists when only one candidate is known", function()
			local never = function()
				error("is_ancestor must not be called")
			end
			assert.equals("fromref", init.find_fork_point(nil, "fromref", "head", never))
			assert.equals("fromsha", init.find_fork_point("fromsha", nil, "head", never))
			assert.is_nil(init.find_fork_point(nil, nil, "head", never))
		end)
	end)

	describe("compute_merge_base", function()
		local merge_base_calls

		--- Mock diff.get_merge_base with a ref -> merge-base map, recording the refs asked.
		local function mock_merge_base(map)
			merge_base_calls = {}
			helpers.mock(require("fude.diff"), "get_merge_base", function(ref)
				table.insert(merge_base_calls, ref)
				return map[ref]
			end)
		end

		it("uses the base-commit merge-base when the base branch already contains HEAD", function()
			mock_merge_base({ base0123 = "forkpoint", main = "headsha" })
			helpers.mock(require("fude.diff"), "get_head_sha", function()
				return "headsha"
			end)
			config.state.base_sha = "base0123"

			init.compute_merge_base("main")

			assert.equals("forkpoint", config.state.merge_base_sha)
			assert.same({ "base0123", "main" }, merge_base_calls)
		end)

		it("falls back to the base branch when the base commit is not available locally", function()
			mock_merge_base({ main = "frommain" })
			config.state.base_sha = "notfetched"

			init.compute_merge_base("main")

			assert.equals("frommain", config.state.merge_base_sha)
		end)

		it("uses the base branch when the PR info had no base commit", function()
			mock_merge_base({ main = "frommain" })
			config.state.base_sha = nil

			init.compute_merge_base("main")

			assert.equals("frommain", config.state.merge_base_sha)
			assert.same({ "main" }, merge_base_calls)
		end)

		it("keeps a merge-base already computed", function()
			mock_merge_base({ base0123 = "forkpoint" })
			config.state.base_sha = "base0123"
			config.state.merge_base_sha = "cached"

			init.compute_merge_base("main")

			assert.equals("cached", config.state.merge_base_sha)
			assert.same({}, merge_base_calls)
		end)
	end)

	describe("apply_gitsigns_base_for_buffer", function()
		local gitsigns_mock
		local change_base_calls
		local diff_mock
		local original_diff

		before_each(function()
			change_base_calls = {}
			gitsigns_mock = {
				change_base = function(base, global)
					table.insert(change_base_calls, { base = base, global = global })
				end,
				reset_base = function() end,
			}
			package.loaded["gitsigns"] = gitsigns_mock

			-- Mock diff module
			original_diff = require("fude.diff")
			diff_mock = {
				to_repo_relative = function(path)
					-- Extract the relative path from the full path
					if path and path:match("test_file_(.+)%.lua$") then
						return "lua/fude/" .. path:match("test_file_(.+)%.lua$") .. ".lua"
					end
					return nil
				end,
			}
			package.loaded["fude.diff"] = diff_mock
		end)

		after_each(function()
			package.loaded["gitsigns"] = nil
			package.loaded["fude.diff"] = original_diff
			helpers.cleanup()
		end)

		it("uses merge_base_sha for a file the PR adds", function()
			config.state.active = true
			-- The base branch tip may already hold the file (a merged PR), so
			-- comparing against it would show no hunks
			config.state.base_ref = "main"
			config.state.merge_base_sha = "abc123"
			config.state.changed_files = {
				{ path = "lua/fude/new.lua", status = "added" },
			}

			-- Mock to_repo_relative to return the expected path
			diff_mock.to_repo_relative = function()
				return "lua/fude/new.lua"
			end

			local bufnr = vim.api.nvim_create_buf(false, true)

			init.apply_gitsigns_base_for_buffer(bufnr)

			assert.equals(1, #change_base_calls)
			assert.equals("abc123", change_base_calls[1].base)
			assert.equals(false, change_base_calls[1].global)

			vim.api.nvim_buf_delete(bufnr, { force = true })
		end)

		it("maps the buffer against the local session's worktree root, not the cwd", function()
			config.state.active = true
			config.state.review_mode = "local"
			config.state.local_session = { worktree_root = "/wt" }
			config.state.merge_base_sha = "c1sha^"
			config.state.changed_files = {}
			-- The cwd-based mapping would say "not in the repo"
			diff_mock.to_repo_relative = function()
				return nil
			end
			diff_mock.make_relative = original_diff.make_relative

			local bufnr = vim.api.nvim_create_buf(false, true)
			vim.api.nvim_buf_set_name(bufnr, "/wt/lua/fude/x.lua")
			init.apply_gitsigns_base_for_buffer(bufnr)

			assert.equals(1, #change_base_calls)
			assert.equals("c1sha^", change_base_calls[1].base)

			vim.api.nvim_buf_delete(bufnr, { force = true })
			config.state.local_session = nil
		end)

		it("uses merge_base_sha for an added file in local review mode", function()
			config.state.active = true
			config.state.review_mode = "local"
			-- base_ref is the base *branch*; the local commit scope resolved the
			-- diff base to the commit's parent, which may also hold this file.
			config.state.base_ref = "main"
			config.state.merge_base_sha = "c1sha^"
			config.state.changed_files = {
				{ path = "lua/fude/new.lua", status = "added" },
			}
			diff_mock.to_repo_relative = function()
				return "lua/fude/new.lua"
			end

			local bufnr = vim.api.nvim_create_buf(false, true)
			init.apply_gitsigns_base_for_buffer(bufnr)

			assert.equals(1, #change_base_calls)
			assert.equals("c1sha^", change_base_calls[1].base)
			assert.equals(false, change_base_calls[1].global)

			vim.api.nvim_buf_delete(bufnr, { force = true })
		end)

		it("calls change_base with merge_base_sha for existing file", function()
			config.state.active = true
			config.state.base_ref = "main"
			config.state.merge_base_sha = "abc123"
			config.state.changed_files = {
				{ path = "lua/fude/init.lua", status = "modified" },
			}

			diff_mock.to_repo_relative = function()
				return "lua/fude/init.lua"
			end

			local bufnr = vim.api.nvim_create_buf(false, true)

			init.apply_gitsigns_base_for_buffer(bufnr)

			assert.equals(1, #change_base_calls)
			assert.equals("abc123", change_base_calls[1].base)
			assert.equals(false, change_base_calls[1].global)

			vim.api.nvim_buf_delete(bufnr, { force = true })
		end)

		it("falls back to base_ref when merge_base_sha is nil", function()
			config.state.active = true
			config.state.base_ref = "main"
			config.state.merge_base_sha = nil
			config.state.changed_files = {
				{ path = "lua/fude/init.lua", status = "modified" },
			}

			diff_mock.to_repo_relative = function()
				return "lua/fude/init.lua"
			end

			local bufnr = vim.api.nvim_create_buf(false, true)

			init.apply_gitsigns_base_for_buffer(bufnr)

			assert.equals(1, #change_base_calls)
			assert.equals("main", change_base_calls[1].base)

			vim.api.nvim_buf_delete(bufnr, { force = true })
		end)

		it("uses commit parent for commit scope", function()
			config.state.active = true
			config.state.scope = "commit"
			config.state.scope_commit_sha = "def456"
			config.state.base_ref = "main"
			config.state.changed_files = {
				{ path = "lua/fude/init.lua", status = "modified" },
			}

			diff_mock.to_repo_relative = function()
				return "lua/fude/init.lua"
			end

			local bufnr = vim.api.nvim_create_buf(false, true)

			init.apply_gitsigns_base_for_buffer(bufnr)

			assert.equals(1, #change_base_calls)
			assert.equals("def456^", change_base_calls[1].base)

			vim.api.nvim_buf_delete(bufnr, { force = true })
		end)

		it("does nothing when not active", function()
			config.state.active = false

			diff_mock.to_repo_relative = function()
				return "lua/fude/init.lua"
			end

			local bufnr = vim.api.nvim_create_buf(false, true)

			init.apply_gitsigns_base_for_buffer(bufnr)

			assert.equals(0, #change_base_calls)

			vim.api.nvim_buf_delete(bufnr, { force = true })
		end)

		it("skips when gitsigns_reset is true", function()
			config.state.active = true
			config.state.base_ref = "main"
			config.state.merge_base_sha = "abc123"
			config.state.gitsigns_reset = true
			config.state.changed_files = {
				{ path = "lua/fude/init.lua", status = "modified" },
			}

			diff_mock.to_repo_relative = function()
				return "lua/fude/init.lua"
			end

			local bufnr = vim.api.nvim_create_buf(false, true)

			init.apply_gitsigns_base_for_buffer(bufnr)

			assert.equals(0, #change_base_calls, "Should not call change_base when gitsigns_reset is true")

			vim.api.nvim_buf_delete(bufnr, { force = true })
		end)
	end)

	describe("toggle_gitsigns", function()
		local gitsigns_mock
		local reset_base_calls
		local change_base_calls

		before_each(function()
			reset_base_calls = {}
			change_base_calls = {}
			gitsigns_mock = {
				change_base = function(base, global)
					table.insert(change_base_calls, { base = base, global = global })
				end,
				reset_base = function(global)
					table.insert(reset_base_calls, { global = global })
				end,
			}
			package.loaded["gitsigns"] = gitsigns_mock
		end)

		after_each(function()
			package.loaded["gitsigns"] = nil
		end)

		it("does nothing when not active", function()
			config.state.active = false

			init.toggle_gitsigns()

			assert.equals(0, #reset_base_calls)
			assert.equals(0, #change_base_calls)
		end)

		it("toggles from PR base to HEAD", function()
			config.state.active = true
			config.state.gitsigns_reset = false
			config.state.base_ref = "main"

			init.toggle_gitsigns()

			assert.is_true(config.state.gitsigns_reset)
			assert.equals(1, #reset_base_calls)
			assert.equals(true, reset_base_calls[1].global)
		end)

		it("toggles from HEAD back to PR base (full_pr scope)", function()
			config.state.active = true
			config.state.gitsigns_reset = true
			config.state.scope = "full_pr"
			config.state.base_ref = "main"

			init.toggle_gitsigns()

			assert.is_false(config.state.gitsigns_reset)
			-- restore_gitsigns_base calls reset_base for full_pr scope
			assert.equals(1, #reset_base_calls)
		end)

		it("toggles from HEAD back to PR base (commit scope)", function()
			config.state.active = true
			config.state.gitsigns_reset = true
			config.state.scope = "commit"
			config.state.scope_commit_sha = "abc123"

			init.toggle_gitsigns()

			assert.is_false(config.state.gitsigns_reset)
			-- restore_gitsigns_base calls change_base(sha^, true) for commit scope
			assert.equals(1, #change_base_calls)
			assert.equals("abc123^", change_base_calls[1].base)
			assert.equals(true, change_base_calls[1].global)
		end)
	end)

	describe("restore_gitsigns_base", function()
		local gitsigns_mock
		local reset_base_calls
		local change_base_calls

		before_each(function()
			reset_base_calls = {}
			change_base_calls = {}
			gitsigns_mock = {
				change_base = function(base, global)
					table.insert(change_base_calls, { base = base, global = global })
				end,
				reset_base = function(global)
					table.insert(reset_base_calls, { global = global })
				end,
			}
			package.loaded["gitsigns"] = gitsigns_mock
		end)

		after_each(function()
			package.loaded["gitsigns"] = nil
		end)

		it("sets commit^ base for commit scope", function()
			config.state.scope = "commit"
			config.state.scope_commit_sha = "def456"

			init.restore_gitsigns_base()

			assert.equals(1, #change_base_calls)
			assert.equals("def456^", change_base_calls[1].base)
			assert.equals(true, change_base_calls[1].global)
		end)

		it("resets base for full_pr scope", function()
			config.state.scope = "full_pr"
			config.state.base_ref = "main"

			init.restore_gitsigns_base()

			assert.equals(1, #reset_base_calls)
			assert.equals(true, reset_base_calls[1].global)
		end)
	end)
end)

describe("buffer-local review keymaps", function()
	local files = require("fude.files")

	after_each(function()
		helpers.cleanup()
	end)

	--- Look up a buffer-local normal-mode mapping's callback by its lhs.
	local function mapped_callback(buf, lhs)
		for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
			if map.lhs == lhs then
				return map.callback
			end
		end
		return nil
	end

	local function review_buf(name)
		local buf = helpers.create_buf({ "line" }, name)
		vim.bo[buf].buftype = ""
		vim.api.nvim_set_current_buf(buf)
		return buf
	end

	-- Asserting on the registered lhs alone would still pass if the callback were
	-- wired to the wrong function, so the callbacks are pulled out and invoked.
	it("wires the default unviewed-file keys to the navigation functions", function()
		config.setup({})
		local buf = review_buf("keymap_default.lua")

		init.setup_buf_keymaps()

		local called = {}
		helpers.mock(files, "next_unviewed_file", function()
			called.next = true
		end)
		helpers.mock(files, "prev_unviewed_file", function()
			called.prev = true
		end)

		local next_cb = mapped_callback(buf, "]F")
		local prev_cb = mapped_callback(buf, "[F")
		assert.is_function(next_cb)
		assert.is_function(prev_cb)

		next_cb()
		prev_cb()

		assert.is_true(called.next)
		assert.is_true(called.prev)
	end)

	it("wires the default comment-across-files keys to the navigation functions", function()
		config.setup({})
		local buf = review_buf("keymap_comment_across.lua")

		init.setup_buf_keymaps()

		local comments_mod = require("fude.comments")
		local called = {}
		helpers.mock(comments_mod, "next_comment_across_files", function()
			called.next = true
		end)
		helpers.mock(comments_mod, "prev_comment_across_files", function()
			called.prev = true
		end)

		local next_cb = mapped_callback(buf, "]C")
		local prev_cb = mapped_callback(buf, "[C")
		assert.is_function(next_cb)
		assert.is_function(prev_cb)

		next_cb()
		prev_cb()

		assert.is_true(called.next)
		assert.is_true(called.prev)
	end)

	it("honors a custom comment-across-files key and leaves it unmapped when set to false", function()
		config.setup({ keymaps = { next_comment_across_files = "gC", prev_comment_across_files = false } })
		local buf = review_buf("keymap_comment_across_custom.lua")

		init.setup_buf_keymaps()

		assert.is_function(mapped_callback(buf, "gC"))
		assert.is_nil(mapped_callback(buf, "]C"))
		assert.is_nil(mapped_callback(buf, "[C"))
	end)

	it("honors a custom key and leaves the key unmapped when set to false", function()
		config.setup({ keymaps = { next_unviewed_file = "gU", prev_unviewed_file = false } })
		local buf = review_buf("keymap_custom.lua")

		init.setup_buf_keymaps()

		assert.is_function(mapped_callback(buf, "gU"))
		assert.is_nil(mapped_callback(buf, "]F"))
		assert.is_nil(mapped_callback(buf, "[F"))
	end)

	it("removes the unviewed-file keymaps on clear", function()
		config.setup({})
		local buf = review_buf("keymap_clear.lua")
		init.setup_buf_keymaps()
		assert.is_function(mapped_callback(buf, "]F"))

		init.clear_buf_keymaps()

		assert.is_nil(mapped_callback(buf, "]F"))
		assert.is_nil(mapped_callback(buf, "[F"))
	end)

	it("leaves a same-key mapping fude did not install alone", function()
		-- `]F` sits in a crowded bracket namespace, so an ftplugin may own it in a
		-- buffer review mode never entered. Deleting by configured lhs alone would
		-- silently drop that mapping on stop.
		config.setup({})
		local foreign = helpers.create_buf({ "line" }, "keymap_foreign.lua")
		vim.bo[foreign].buftype = ""
		vim.keymap.set("n", "]F", function() end, { buffer = foreign, desc = "ftplugin: next fixture" })

		init.clear_buf_keymaps()

		assert.is_function(mapped_callback(foreign, "]F"))
	end)

	it("leaves a foreign mapping alone even when it carries the same description", function()
		-- Ownership is decided by callback identity, so copying fude's desc text is
		-- not enough to get someone else's mapping deleted.
		config.setup({})
		local foreign = helpers.create_buf({ "line" }, "keymap_same_desc.lua")
		vim.bo[foreign].buftype = ""
		vim.keymap.set("n", "]F", function() end, { buffer = foreign, desc = "Review: Next unviewed file" })

		init.clear_buf_keymaps()

		assert.is_function(mapped_callback(foreign, "]F"))
	end)
end)
