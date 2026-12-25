local helpers = require("tests.helpers")
local avatars = require("fude.ui.avatars")

describe("avatars.build_avatar_url", function()
	it("points at github.com/<login>.png for a user", function()
		assert.are.equal("https://github.com/kyu08.png?size=" .. avatars.SIZE, avatars.build_avatar_url("kyu08"))
		assert.are.equal("https://github.com/octo-cat.png?size=" .. avatars.SIZE, avatars.build_avatar_url("octo-cat"))
	end)

	it("uses the App icon for Copilot, cached under one name for both login forms", function()
		assert.are.equal(avatars.COPILOT_AVATAR_URL, avatars.build_avatar_url("copilot-pull-request-reviewer"))
		assert.are.equal(avatars.COPILOT_AVATAR_URL, avatars.build_avatar_url("copilot-pull-request-reviewer[bot]"))
		assert.truthy(avatars.COPILOT_AVATAR_URL:find("^https://avatars%.githubusercontent%.com/in/946600"))
		assert.are.equal("copilot", avatars.cache_name("copilot-pull-request-reviewer[bot]"))
		assert.are.equal("copilot", avatars.cache_name("copilot-pull-request-reviewer"))
		assert.are.equal("kyu08", avatars.cache_name("kyu08"))
		assert.are.equal(
			avatars.cache_path("copilot-pull-request-reviewer", true),
			avatars.cache_path("copilot-pull-request-reviewer[bot]", true)
		)
	end)

	it("parses every spelling of a bot login to its name", function()
		assert.are.same({ "devin-ai-integration", true }, { avatars.parse_login("devin-ai-integration[bot]") })
		assert.are.same({ "devin-ai-integration", true }, { avatars.parse_login("app/devin-ai-integration") })
		-- GraphQL's bare bot name cannot be told from a user's login
		assert.are.same({ "devin-ai-integration", false }, { avatars.parse_login("devin-ai-integration") })
		assert.are.same({ nil, false }, { avatars.parse_login("a b") })
		assert.are.equal("devin-ai-integration", avatars.cache_name("app/devin-ai-integration"))
		assert.are.equal("devin-ai-integration", avatars.cache_name("devin-ai-integration[bot]"))
		assert.are.equal("users/devin-ai-integration%5Bbot%5D", avatars.bot_api_path("devin-ai-integration"))
		assert.are.equal("users/devin-ai-integration%5Bbot%5D", avatars.bot_api_path("app/devin-ai-integration"))
		assert.are.equal(
			"https://avatars.githubusercontent.com/in/1?v=4&s=" .. avatars.SIZE,
			avatars.sized_avatar_url("https://avatars.githubusercontent.com/in/1?v=4")
		)
		assert.are.equal("https://x/a?s=" .. avatars.SIZE, avatars.sized_avatar_url("https://x/a"))
	end)

	it("leaves a bot's URL to the API lookup, and has none for anything but a login", function()
		assert.is_nil(avatars.build_avatar_url("dependabot[bot]"))
		assert.is_nil(avatars.build_avatar_url("app/dependabot"))
		assert.is_nil(avatars.build_avatar_url("a b"))
		assert.is_nil(avatars.build_avatar_url("../etc"))
		assert.is_nil(avatars.build_avatar_url(""))
		assert.is_nil(avatars.build_avatar_url(nil))
		assert.is_nil(avatars.build_avatar_url(vim.NIL))
	end)
end)

describe("avatars.build_round_cmd", function()
	it("resizes to the size, centers it on the canvas, and keeps the centered circle", function()
		local cmd = avatars.build_round_cmd("magick", "/c/a.png", "/c/a.round80.png", 64, 80)
		assert.are.equal("magick", cmd[1])
		assert.are.equal("/c/a.png", cmd[2])
		assert.are.equal("64x64!", cmd[4])
		assert.are.same({ "-gravity", "center", "-background", "none", "-extent", "80x80" }, { unpack(cmd, 5, 10) })
		-- Radius 32 around the canvas center 40: from (40,40) to (40,8)
		assert.are.equal("circle 40,40 40,8", cmd[18])
		assert.are.equal("/c/a.round80.png", cmd[#cmd])
		assert.are.equal("convert", avatars.build_round_cmd("convert", "a", "b", 64, 80)[1])
	end)
end)

describe("avatars.cache_path", function()
	local tmp

	before_each(function()
		tmp = vim.fn.tempname()
		avatars._dir = tmp
	end)

	after_each(function()
		avatars._dir = nil
	end)

	it("names the square download and the round cut after the login", function()
		assert.are.equal(tmp .. "/kyu08.png", avatars.cache_path("kyu08", false))
		assert.are.equal(tmp .. "/kyu08.round80.png", avatars.cache_path("kyu08", true))
	end)
end)

describe("avatars.should_draw", function()
	it("true turns on every kind; false and nil none", function()
		for _, kind in ipairs(avatars.KINDS) do
			assert.is_true(avatars.should_draw(true, kind))
			assert.is_false(avatars.should_draw(false, kind))
			assert.is_false(avatars.should_draw(nil, kind))
		end
		assert.is_true(avatars.should_draw(true))
		assert.is_false(avatars.should_draw(false))
	end)

	it("a table turns on the kinds of each group whose key is true", function()
		local overview_only = { overview = true, comment = false }
		for _, kind in ipairs({ "author", "reviewers", "assignees", "comments" }) do
			assert.is_true(avatars.should_draw(overview_only, kind))
		end
		assert.is_false(avatars.should_draw(overview_only, "comment_threads"))
		local comment_only = { comment = true }
		assert.is_true(avatars.should_draw(comment_only, "comment_threads"))
		assert.is_false(avatars.should_draw(comment_only, "author"))
		assert.is_false(avatars.should_draw({ overview = "yes" }, "author"))
		assert.is_false(avatars.should_draw(overview_only, "unknown"))
		-- Without a kind: whether any group is on
		assert.is_true(avatars.should_draw(comment_only))
		assert.is_false(avatars.should_draw({ overview = false, comment = false }))
		assert.is_false(avatars.should_draw({}))
	end)
end)

describe("avatars.resolve_setting", function()
	it("returns images as given, with the earlier overview.avatars = true turning on the overview", function()
		assert.is_true(avatars.resolve_setting({ images = true }))
		assert.is_false(avatars.resolve_setting({ images = false }))
		assert.are.same({ comment = true }, avatars.resolve_setting({ images = { comment = true } }))
		assert.are.same(
			{ overview = true, comment = true },
			avatars.resolve_setting({ images = { overview = false, comment = true }, overview = { avatars = true } })
		)
		assert.are.same({ overview = true }, avatars.resolve_setting({ images = false, overview = { avatars = true } }))
		assert.is_true(avatars.resolve_setting({ images = true, overview = { avatars = true } }))
		assert.are.same({ comment = false }, avatars.resolve_setting({ images = { comment = false }, overview = {} }))
	end)
end)

describe("avatars.is_enabled", function()
	local config = require("fude.config")
	local saved_snacks

	before_each(function()
		config.setup({ images = true })
		saved_snacks = package.loaded["snacks"]
	end)

	after_each(function()
		package.loaded["snacks"] = saved_snacks
		helpers.cleanup()
	end)

	it("needs images turned on and snacks.nvim with image support", function()
		package.loaded["snacks"] = nil
		local real_require = _G.require
		-- Without snacks on the runtime path, require fails
		assert.is_false(avatars.is_enabled())
		package.loaded["snacks"] = {
			image = {
				supports_terminal = function()
					return true
				end,
			},
		}
		assert.is_true(avatars.is_enabled())
		package.loaded["snacks"].image.supports_terminal = function()
			return false
		end
		assert.is_false(avatars.is_enabled())
		package.loaded["snacks"].image.supports_terminal = function()
			return true
		end
		config.setup({ images = false })
		assert.is_false(avatars.is_enabled())
		-- Off by default
		config.setup({})
		assert.is_false(avatars.is_enabled())
		for _, kind in ipairs(avatars.KINDS) do
			assert.is_false(avatars.is_enabled(kind))
		end
		-- Per group: the other group stays off
		config.setup({ images = { comment = true } })
		assert.is_true(avatars.is_enabled("comment_threads"))
		assert.is_true(avatars.is_enabled())
		assert.is_false(avatars.is_enabled("author"))
		assert.is_false(avatars.is_enabled("reviewers"))
		config.setup({ images = { overview = true } })
		assert.is_true(avatars.is_enabled("reviewers"))
		assert.is_false(avatars.is_enabled("comment_threads"))
		-- The earlier overview.avatars = true still turns on the overview
		config.setup({ overview = { avatars = true } })
		assert.is_true(avatars.is_enabled("author"))
		assert.is_false(avatars.is_enabled("comment_threads"))
		assert.are.equal(real_require, _G.require)
	end)
end)

describe("avatars.fetch", function()
	local tmp
	local runs

	--- Mock avatars.run: each entry of `plan` is called with the command and
	--- returns ok (a step creates the command's output file itself when needed).
	local function mock_run(plan)
		runs = {}
		helpers.mock(avatars, "run", function(cmd, cb)
			table.insert(runs, cmd)
			local step = plan[#runs] or function()
				return false
			end
			local ok = step(cmd)
			vim.schedule(function()
				cb(ok)
			end)
		end)
	end

	local function output_of(cmd)
		-- curl: `-o <file>`; magick: the last argument
		for i, arg in ipairs(cmd) do
			if arg == "-o" then
				return cmd[i + 1]
			end
		end
		return cmd[#cmd]
	end

	before_each(function()
		tmp = vim.fn.tempname()
		vim.fn.mkdir(tmp, "p")
		avatars._dir = tmp
		avatars._reset_missing()
		helpers.mock(avatars, "find_magick", function()
			return "magick"
		end)
	end)

	after_each(function()
		avatars._dir = nil
		vim.fn.delete(tmp, "rf")
		helpers.cleanup()
	end)

	it("downloads a bot's image from the URL the API gives", function()
		local looked_up = {}
		helpers.mock(avatars, "lookup_bot_avatar", function(login, cb)
			table.insert(looked_up, login)
			cb("https://avatars.githubusercontent.com/in/1?v=4&s=64")
		end)
		local write = function(cmd)
			vim.fn.writefile({ "png" }, output_of(cmd))
			return true
		end
		mock_run({ write, write })
		local got
		avatars.fetch("devin-ai-integration[bot]", function(path)
			got = path
		end)
		assert.is_true(helpers.wait_for(function()
			return got ~= nil
		end))
		assert.are.same({ "devin-ai-integration[bot]" }, looked_up)
		assert.are.equal("https://avatars.githubusercontent.com/in/1?v=4&s=64", runs[1][#runs[1]])
		assert.are.equal(avatars.cache_path("devin-ai-integration", true), got)
	end)

	it("falls back to the bot lookup when a bare name has no user image, once per session", function()
		local looked_up = 0
		helpers.mock(avatars, "lookup_bot_avatar", function(_, cb)
			looked_up = looked_up + 1
			cb("https://avatars.githubusercontent.com/in/2?v=4&s=64")
		end)
		local write = function(cmd)
			vim.fn.writefile({ "png" }, output_of(cmd))
			return true
		end
		-- github.com/<name>.png fails, the App image succeeds
		mock_run({
			function()
				return false
			end,
			write,
			write,
		})
		local got
		avatars.fetch("devin-ai-integration", function(path)
			got = path
		end)
		assert.is_true(helpers.wait_for(function()
			return got ~= nil
		end))
		assert.are.equal(1, looked_up)
		assert.truthy(runs[1][#runs[1]]:find("github.com/devin-ai-integration.png", 1, true))
		assert.are.equal("https://avatars.githubusercontent.com/in/2?v=4&s=64", runs[2][#runs[2]])

		-- An account with no image at all is not looked up again
		helpers.mock(avatars, "lookup_bot_avatar", function(_, cb)
			looked_up = looked_up + 1
			cb(nil)
		end)
		mock_run({})
		local done = 0
		for _ = 1, 2 do
			avatars.fetch("ghost-account", function(path)
				assert.is_nil(path)
				done = done + 1
			end)
			assert.is_true(helpers.wait_for(function()
				return done > 0
			end))
		end
		assert.are.equal(2, looked_up)
		assert.are.equal(1, #runs)
	end)

	it("looks a GitHub Enterprise user up through the API and caches it per host", function()
		helpers.mock(require("fude.gh"), "current_host", function()
			return "ghe.example.com"
		end)
		local paths = {}
		helpers.mock(require("fude.gh"), "run", function(args, cb)
			table.insert(paths, args[2])
			cb(nil, "https://ghe.example.com/avatars/u/1?token=t\n")
		end)
		local write = function(cmd)
			vim.fn.writefile({ "png" }, output_of(cmd))
			return true
		end
		mock_run({ write, write })
		local got
		avatars.fetch("kyu08", function(path)
			got = path
		end)
		assert.is_true(helpers.wait_for(function()
			return got ~= nil
		end))
		assert.are.same({ "users/kyu08" }, paths)
		assert.are.equal("https://ghe.example.com/avatars/u/1?token=t&s=64", runs[1][#runs[1]])
		assert.are.equal(tmp .. "/ghe.example.com_kyu08.round80.png", got)
	end)

	it("does not take a login page for an avatar", function()
		helpers.mock(avatars, "lookup_bot_avatar", function(_, cb)
			cb(nil)
		end)
		mock_run({
			function(cmd)
				vim.fn.writefile({ "", "<!DOCTYPE html>" }, output_of(cmd))
				return true
			end,
		})
		local done, got
		avatars.fetch("kyu08", function(path)
			done, got = true, path
		end)
		assert.is_true(helpers.wait_for(function()
			return done
		end))
		assert.is_nil(got)
		assert.is_nil(vim.uv.fs_stat(tmp .. "/kyu08.png"))
	end)

	it("downloads with curl, rounds with ImageMagick, and caches the round file", function()
		mock_run({
			function(cmd)
				vim.fn.writefile({ "png" }, output_of(cmd))
				return true
			end,
			function(cmd)
				vim.fn.writefile({ "png" }, output_of(cmd))
				return true
			end,
		})
		local got
		avatars.fetch("kyu08", function(path)
			got = path
		end)
		assert.is_true(helpers.wait_for(function()
			return got ~= nil
		end))
		assert.are.equal(tmp .. "/kyu08.round80.png", got)
		assert.are.equal("curl", runs[1][1])
		assert.are.equal("https://github.com/kyu08.png?size=" .. avatars.SIZE, runs[1][#runs[1]])
		assert.are.equal(tmp .. "/kyu08.png.part", output_of(runs[1]))
		assert.are.equal("magick", runs[2][1])
		assert.are.equal(tmp .. "/kyu08.png", runs[2][2])
		-- The partial download was renamed into place
		assert.is_not_nil(vim.uv.fs_stat(tmp .. "/kyu08.png"))
		assert.is_nil(vim.uv.fs_stat(tmp .. "/kyu08.png.part"))

		-- Cached: answered without running anything
		local again
		avatars.fetch("kyu08", function(path)
			again = path
		end)
		assert.are.equal(tmp .. "/kyu08.round80.png", again)
		assert.are.equal(2, #runs)
	end)

	it("falls back to the square image when the round cut fails, and without ImageMagick", function()
		mock_run({
			function(cmd)
				vim.fn.writefile({ "png" }, output_of(cmd))
				return true
			end,
			function()
				return false
			end,
		})
		local got
		avatars.fetch("alice", function(path)
			got = path
		end)
		assert.is_true(helpers.wait_for(function()
			return got ~= nil
		end))
		assert.are.equal(tmp .. "/alice.png", got)

		helpers.mock(avatars, "find_magick", function()
			return nil
		end)
		mock_run({
			function(cmd)
				vim.fn.writefile({ "png" }, output_of(cmd))
				return true
			end,
		})
		local square
		avatars.fetch("bob", function(path)
			square = path
		end)
		assert.is_true(helpers.wait_for(function()
			return square ~= nil
		end))
		assert.are.equal(tmp .. "/bob.png", square)
		assert.are.equal(1, #runs)
	end)

	it("answers nil for a failed download, a bot without an image, and never leaves a partial file", function()
		local looked_up = {}
		helpers.mock(avatars, "lookup_bot_avatar", function(login, cb)
			table.insert(looked_up, login)
			cb(nil)
		end)
		mock_run({
			function()
				return false
			end,
		})
		local done, got = false, "unset"
		avatars.fetch("alice", function(path)
			done, got = true, path
		end)
		assert.is_true(helpers.wait_for(function()
			return done
		end))
		assert.is_nil(got)
		assert.is_nil(vim.uv.fs_stat(tmp .. "/alice.png"))
		assert.is_nil(vim.uv.fs_stat(tmp .. "/alice.png.part"))

		local bot_done, bot_got = false, "unset"
		avatars.fetch("dependabot[bot]", function(path)
			bot_done, bot_got = true, path
		end)
		assert.is_true(bot_done)
		assert.is_nil(bot_got)
		-- Nothing downloaded for either once the lookups found no image
		assert.are.same({ "alice", "dependabot[bot]" }, looked_up)
		assert.are.equal(1, #runs)
	end)

	it("fetches a login once while its download is in flight", function()
		local finish
		helpers.mock(avatars, "run", function(cmd, cb)
			runs = runs or {}
			table.insert(runs, cmd)
			finish = function()
				vim.fn.writefile({ "png" }, output_of(cmd))
				cb(true)
			end
		end)
		runs = {}
		local paths = {}
		avatars.fetch("carol", function(path)
			table.insert(paths, path)
		end)
		avatars.fetch("carol", function(path)
			table.insert(paths, path)
		end)
		assert.are.equal(1, #runs)
		finish() -- curl
		finish() -- magick
		assert.are.same({ tmp .. "/carol.round80.png", tmp .. "/carol.round80.png" }, paths)
		assert.are.equal(2, #runs)
	end)
end)

describe("avatars.place", function()
	local config = require("fude.config")
	local saved_snacks
	local placed

	before_each(function()
		config.setup({ images = true })
		saved_snacks = package.loaded["snacks"]
		placed = {}
		package.loaded["snacks"] = {
			image = {
				supports_terminal = function()
					return true
				end,
				placement = {
					new = function(buf, file, opts)
						table.insert(placed, { buf = buf, file = file, opts = opts })
					end,
				},
			},
		}
		helpers.mock(avatars, "fetch", function(login, cb)
			if login == "ghost" then
				cb(nil)
			else
				cb("/cache/" .. login .. ".round80.png")
			end
		end)
	end)

	after_each(function()
		package.loaded["snacks"] = saved_snacks
		helpers.cleanup()
	end)

	it("places one inline image per position once its file is available", function()
		local buf = helpers.create_buf({ 'author: "@kyu08"', "x", "✓ @alice  approved" })
		avatars.place(buf, {
			{ line = 0, col = 8, login = "kyu08" },
			{ line = 2, col = 4, login = "alice" },
			{ line = 2, col = 4, login = "ghost" },
		})
		assert.are.equal(2, #placed)
		assert.are.same({ buf = buf, file = "/cache/kyu08.round80.png" }, { buf = placed[1].buf, file = placed[1].file })
		assert.are.same(
			{ pos = { 1, 8 }, inline = true, height = avatars.CELL_HEIGHT, width = avatars.CELL_WIDTH },
			placed[1].opts
		)
		assert.are.same({ 3, 4 }, placed[2].opts.pos)
	end)

	it("places only the positions whose kind is turned on", function()
		config.setup({ images = { comment = true } })
		local buf = helpers.create_buf({ "a", "b", "c", "d" })
		avatars.place(buf, {
			{ line = 0, col = 0, login = "author1", kind = "author" },
			{ line = 1, col = 0, login = "rev", kind = "reviewers" },
			{ line = 2, col = 0, login = "thr", kind = "comment_threads" },
			{ line = 3, col = 4, login = "com", kind = "comments" },
		})
		assert.are.same(
			{ "/cache/thr.round80.png" },
			vim.tbl_map(function(p)
				return p.file
			end, placed)
		)
	end)

	it("places a shipped image for an `image` position without fetching", function()
		local fetched = false
		helpers.mock(avatars, "fetch", function(_, cb)
			fetched = true
			cb(nil)
		end)
		local buf = helpers.create_buf({ "### @alice  d [approved]" })
		avatars.place(buf, {
			{ line = 0, col = 14, image = "approved", kind = "comments" },
			{ line = 0, col = 0, image = "no-such-image", kind = "comments" },
		})
		assert.is_false(fetched)
		assert.are.equal(1, #placed)
		assert.are.equal(avatars.asset_path("approved"), placed[1].file)
		assert.are.same(
			{ pos = { 1, 14 }, inline = true, height = avatars.CELL_HEIGHT, width = avatars.CELL_WIDTH },
			placed[1].opts
		)
	end)

	it("skips a shipped image whose kind is turned off", function()
		config.setup({ images = { comment = true } })
		local buf = helpers.create_buf({ "x" })
		avatars.place(buf, { { line = 0, col = 0, image = "approved", kind = "comments" } })
		assert.are.equal(0, #placed)
	end)

	it("does nothing when disabled, and skips a buffer gone before the file arrived", function()
		config.setup({ images = false })
		local buf = helpers.create_buf({ "a" })
		avatars.place(buf, { { line = 0, col = 0, login = "kyu08" } })
		assert.are.equal(0, #placed)

		config.setup({ images = true })
		local pending
		helpers.mock(avatars, "fetch", function(_, cb)
			pending = cb
		end)
		avatars.place(buf, { { line = 0, col = 0, login = "kyu08" } })
		vim.api.nvim_buf_delete(buf, { force = true })
		pending("/cache/kyu08.round80.png")
		assert.are.equal(0, #placed)
	end)
end)

describe("avatars.asset_path", function()
	it("resolves every shipped image to an existing file under assets/", function()
		for name in pairs(avatars.ASSET_FILES) do
			local path = avatars.asset_path(name)
			assert.is_truthy(path:match("/assets/[^/]+%.png$"))
			assert.is_not_nil(vim.uv.fs_stat(path), path)
		end
		assert.is_nil(avatars.asset_path("no-such-image"))
	end)
end)
