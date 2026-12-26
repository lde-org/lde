-- Tests for CLI commands that had no coverage: `lde tree`, `lde x`, `lde
-- update`, `lde outdated`, `lde repl`, `lde completion`, `lde bundle`, and the
-- `--profile` / `--flamegraph` run flags. Also covers `lde -e` in project
-- context, `lde run <script>` (lde.json scripts), the legacy `lpm.json`
-- manifest, and running a loose file through `lde run`.
local test = require("lde-test")

const fs = require("fs")
const env = require("env")
local path = require("path")
const json = require("json")
const process = require("process")

const cli = require("tests.lib.ldecli")

local tmpBase = path.join(env.tmpdir(), "lde-commands-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

---Strip ANSI escape sequences so output matches work with or without colors.
---@param s string
local function plain(s)
	return ((s or ""):gsub("\27%[[0-9;]*m", ""))
end

---@param name string
---@param deps table?
---@param extra table?
local function makeProject(name, deps, extra)
	local dir = path.join(tmpBase, name)
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'return "' .. name .. '"')
	local config = {
		name = name,
		version = "0.1.0",
		dependencies = deps or {}
	}
	if extra then
		for k, v in pairs(extra) do config[k] = v end
	end
	fs.write(path.join(dir, "lde.json"), json.encode(config))
	return dir
end

--- A local git repo usable as an offline git dependency (libgit2's lsRemote
--- and clone accept plain local paths). Returns the repo dir.
---@param name string
local function makeLocalGitRepo(name)
	local repoDir = path.join(tmpBase, name .. "-repo")
	fs.rmdir(repoDir)
	fs.mkdir(repoDir)
	fs.mkdir(path.join(repoDir, "src"))
	fs.write(path.join(repoDir, "src", "init.lua"), 'return "' .. name .. '"')
	fs.write(path.join(repoDir, "lde.json"), json.encode({
		name = name,
		version = "0.1.0",
		dependencies = {}
	}))

	assert(process.exec("git", { "init", "-q" }, { cwd = repoDir }), "git init failed")
	process.exec("git", { "add", "-A" }, { cwd = repoDir })
	local code = process.exec(
		"git", { "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "init" },
		{ cwd = repoDir })
	assert(code == 0, "git commit failed: " .. tostring(code))
	return repoDir
end

--- Append a file + commit to a local repo (moving its HEAD forward).
---@param repoDir string
---@param file string
---@param content string
local function commitMore(repoDir, file, content)
	fs.write(path.join(repoDir, file), content)
	process.exec("git", { "add", "-A" }, { cwd = repoDir })
	local code = process.exec(
		"git", { "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "more" },
		{ cwd = repoDir })
	assert(code == 0, "second commit failed: " .. tostring(code))
end

--- The commit a local repo's HEAD points at (rev-parse, with its trailing
--- newline trimmed).
---@param repoDir string
local function gitHead(repoDir)
	local _, stdout = process.exec("git", { "rev-parse", "HEAD" }, { cwd = repoDir })
	return ((stdout or ""):gsub("%s+$", ""))
end

--- Builds a registry checkout whose `<name>` package maps versions to real
--- commits of a local repo, so a ranged registry dependency is fully offline.
--- The name is a parameter because two tests share this fixture: reusing one
--- repo/tree path would make commit shas and the git cache collide across them.
---@param name string
local function makeRangedRegistry(name)
	local repoDir = makeLocalGitRepo(name)

	local treeDir = path.join(tmpBase, name .. "-tree")
	fs.rmdir(treeDir)
	fs.mkdir(treeDir)
	fs.mkdirAll(path.join(treeDir, "registry", "packages"))
	fs.write(path.join(treeDir, "registry", "packages", name .. ".json"), json.encode({
		name = name,
		description = "offline test package",
		git = repoDir,
		branch = "master",
		versions = { ["0.1.0"] = gitHead(repoDir) }
	}))
	return treeDir, repoDir
end

--
-- lde tree
--

test.it("lde tree prints the dependency tree with source kinds", function()
	makeProject("tree-dep", nil, { name = "tree-dep" })
	local dir = makeProject("tree-app", {
		["tree-dep"] = { path = "../tree-dep" }
	})

	local ok, out = cli({ "tree" }, dir)
	test.truthy(ok, "lde tree failed: " .. tostring(out))
	local text = plain(out or "")
	test.includes(text, "tree-app")
	test.includes(text, "tree-dep")
	test.includes(text, "tree-dep  ../tree-dep")
end)

test.it("lde tree marks skipped optional dependencies", function()
	makeProject("tree-opt")
	local dir = makeProject("tree-opt-app", {
		["tree-opt"] = { path = "../tree-opt", optional = true }
	})

	local ok, out = cli({ "tree" }, dir)
	test.truthy(ok, "lde tree failed: " .. tostring(out))
	local text = plain(out or "")
	test.includes(text, "tree-opt")
	test.includes(text, "optional, not used on ")
end)

test.it("lde tree --why renders the chain to a transitive dependency", function()
	makeProject("why-leaf", nil, { name = "why-leaf" })
	makeProject("why-mid", { ["why-leaf"] = { path = "../why-leaf" } }, { name = "why-mid" })
	makeProject("why-other", nil, { name = "why-other" })
	local dir = makeProject("why-app", {
		["why-mid"] = { path = "../why-mid" },
		["why-other"] = { path = "../why-other" }
	})

	-- With colors disabled (CI/pipes) everything renders plain, so assert the
	-- structure: both branches present, no errors.
	local ok, out = cli({ "tree", "--why", "why-leaf" }, dir)
	test.truthy(ok, "lde tree --why failed: " .. tostring(out))
	local text = plain(out or "")
	test.includes(text, "why-app")
	test.includes(text, "why-mid")
	test.includes(text, "why-leaf")
	test.includes(text, "why-other")
end)

test.it("lde tree --why reports an unknown dependency", function()
	local dir = makeProject("why-unknown")
	local ok, out = cli({ "tree", "--why", "nope" }, dir)
	test.falsy(ok, "unknown --why target must fail")
	test.includes(plain(out or ""), "'nope' is not a dependency of why-unknown")
end)

--
-- lde x
--

test.it("lde x --path runs a local package entry with args", function()
	local toolDir = makeProject("xtool", nil, {
		-- entry prints arg[1]
		bin = "main.lua"
	})
	fs.write(path.join(toolDir, "src", "main.lua"), 'io.write("x-tool:" .. (arg[1] or "?"))')

	local ok, out = cli({ "x", "--path", toolDir, "xtool", "--", "hello" })
	test.truthy(ok, "lde x --path failed: " .. tostring(out))
	test.includes(out or "", "x-tool:hello")
end)

test.it("lde x --path finds a named subpackage inside a monorepo dir", function()
	local mono = path.join(tmpBase, "x-mono")
	fs.rmdir(mono)
	fs.mkdir(mono)
	makeProject(path.join("x-mono", "alpha"), nil, { name = "alpha" })
	makeProject(path.join("x-mono", "beta"), nil, { name = "beta" })

	local ok, out = cli({ "x", "--path", mono, "beta", "--", "b" }, tmpBase)
	test.truthy(ok, "lde x subpackage lookup failed: " .. tostring(out))
end)

test.it("lde x runs a registry package that lives in a monorepo subdirectory", function()
	-- Offline fake tree: <tree>/registry holds the portfile and <tree>/git the
	-- cached checkout. The package is nested, so opening the repo root would
	-- find no lde.json — the resolver must look it up by name.
	local treeDir = path.join(tmpBase, "x-nested-tree")
	local name = "x-nested"
	local commit = "abc123"
	local pkgDir = path.join(treeDir, "git", name .. "-" .. commit, "packages", name)
	fs.mkdirAll(path.join(pkgDir, "src"))
	fs.write(path.join(pkgDir, "lde.json"), json.encode({ name = name, version = "0.1.0" }))
	fs.write(path.join(pkgDir, "src", "init.lua"), 'print("nested-ran")')
	fs.mkdirAll(path.join(treeDir, "registry", "packages"))
	fs.write(path.join(treeDir, "registry", "packages", name .. ".json"), json.encode({
		name = name,
		git = "https://example.com/monorepo.git",
		versions = { ["0.1.0"] = commit }
	}))

	local ok, out = cli({ "--tree", treeDir, "x", name, "--offline" }, tmpBase)
	test.truthy(ok, "lde x on a nested registry package failed: " .. tostring(out))
	test.includes(out or "", "nested-ran")
end)

test.it("lde x runs a package lde keeps as a cached executable, and a local one from source", function()
	-- A package inside lde's own tree is fetched and never edited, so it is compiled once and
	-- the executable runs from then on; the same package anywhere else runs from source.
	local treeDir = path.join(tmpBase, "x-compiled-tree")
	fs.rmdir(treeDir)
	local name = "x-compiled"
	local kept = path.join(treeDir, "git", name)
	fs.mkdirAll(path.join(kept, "src"))
	fs.write(path.join(kept, "lde.json"), json.encode({ name = name, version = "0.1.0" }))
	fs.write(path.join(kept, "src", "init.lua"), 'print("ran:" .. table.concat(arg, ",")) os.exit(3)')

	for _ = 1, 2 do
		local code, stdout = process.exec(env.execPath(), { "--tree", treeDir, "x", "--path", kept, name, "--", "a", "b" }, { cwd = tmpBase })
		test.equal(code, 3, "the program's exit status is lde x's")
		test.includes(stdout or "", "ran:a,b")
	end
	local executables = fs.scan(path.join(treeDir, "cache", "x"), "**" .. path.separator .. name .. "*")
	test.truthy(executables() ~= nil, "the compiled executable is kept in the cache")

	local own = makeProject(name)
	fs.write(path.join(own, "src", "init.lua"), 'print("source:" .. debug.getinfo(1, "S").source)')
	local ok, out = cli({ "--tree", treeDir, "x", "--path", own, name }, tmpBase)
	test.truthy(ok, "lde x on a local package failed: " .. tostring(out))
	test.includes(out or "", "source:@")
end)

test.it("lde x without a name prints usage", function()
	local ok, out = cli({ "x" })
	test.truthy(ok)
	test.includes(plain(out or ""), "Usage: lde x")
end)

--
-- lde update (git deps, offline via local repos)
--

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde update <name> pins a newer git commit into the lockfile", function()
	local repoDir = makeLocalGitRepo("upd-dep")
	local dir = makeProject("upd-app", { ["upd-dep"] = { git = repoDir } })

	local ok, out = cli({ "sync" }, dir)
	test.truthy(ok, "initial sync failed: " .. tostring(out))
	local lock1Raw = fs.read(path.join(dir, "lde.lock")) ---@cast lock1Raw -nil
	local lock1 = json.decode(lock1Raw) ---@cast lock1 table<string, any>
	local commit1 = lock1.dependencies["upd-dep"].commit
	test.truthy(commit1)

	-- The upstream repo moves forward; `lde update upd-dep` must re-resolve.
	commitMore(repoDir, "src/v2.lua", 'return "v2"')

	local ok2, out2 = cli({ "update", "upd-dep" }, dir)
	test.truthy(ok2, "lde update failed: " .. tostring(out2))
	test.includes(plain(out2 or ""), "upd-dep")
	test.includes(plain(out2 or ""), "→")
	local lock2Raw = fs.read(path.join(dir, "lde.lock")) ---@cast lock2Raw -nil
	local lock2 = json.decode(lock2Raw) ---@cast lock2 table<string, any>
	const commit2 = lock2.dependencies["upd-dep"].commit
	test.truthy(commit2 and commit2 ~= commit1, "lockfile commit must move to the new HEAD")

	-- The updated pin must be installable.
	local ok3, out3 = cli({ "sync" }, dir)
	test.truthy(ok3, "sync after update failed: " .. tostring(out3))
	test.truthy(fs.exists(path.join(dir, "target", "upd-dep", "v2.lua")),
		"updated commit must be materialized")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde update reports no changes when git deps are already at HEAD", function()
	local repoDir = makeLocalGitRepo("uptodate-dep")
	local dir = makeProject("uptodate-app", { ["uptodate-dep"] = { git = repoDir } })

	cli({ "sync" }, dir)
	local ok, out = cli({ "update" }, dir)
	test.truthy(ok, "lde update failed: " .. tostring(out))
	test.includes(plain(out or ""), "Nothing to update")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde update leaves a git dep pinned by commit in lde.json alone", function()
	local repoDir = makeLocalGitRepo("pinned-dep")
	local pinned = gitHead(repoDir)
	local dir = makeProject("pinned-app", { ["pinned-dep"] = { git = repoDir, commit = pinned } })

	local ok, out = cli({ "sync" }, dir)
	test.truthy(ok, "initial sync failed: " .. tostring(out))

	-- Even though the upstream moved, an explicit commit in lde.json is a pin:
	-- update must not bump the lockfile past it.
	commitMore(repoDir, "src/v2.lua", 'return "v2"')

	ok, out = cli({ "update" }, dir)
	test.truthy(ok, "lde update failed: " .. tostring(out))
	test.includes(plain(out or ""), "Nothing to update")

	const lockRaw = fs.read(path.join(dir, "lde.lock")) ---@cast lockRaw -nil
	const lock = json.decode(lockRaw) ---@cast lock table<string, any>
	test.equal(lock.dependencies["pinned-dep"].commit, pinned, "a lde.json commit pin must not move")

	ok, out = cli({ "sync" }, dir)
	test.truthy(ok, "sync after update failed: " .. tostring(out))
	test.falsy(fs.exists(path.join(dir, "target", "pinned-dep", "v2.lua")),
		"the pinned commit must stay installed")
end)

test.it("lde update errors for an unknown dependency name", function()
	local dir = makeProject("update-unknown")
	local ok, out = cli({ "update", "nope" }, dir)
	test.falsy(ok)
	test.includes(plain(out or ""), "Unknown dependency")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde update floats a caret dep to the newest patch, never past a minor", function()
	local treeDir, repoDir = makeRangedRegistry("caret-dep")
	-- ^0.1.0 is the 0.1 line: patch releases float, 0.x minors are breaking.
	local dir = makeProject("caret-app", { ["caret-dep"] = { version = "^0.1.0" } })

	local ok, out = cli({ "--tree", treeDir, "sync" }, dir)
	test.truthy(ok, "sync failed: " .. tostring(out))
	local lock1Raw = fs.read(path.join(dir, "lde.lock")) ---@cast lock1Raw -nil
	local lock1 = json.decode(lock1Raw) ---@cast lock1 table<string, any>
	local commit1 = lock1.dependencies["caret-dep"].commit
	test.truthy(commit1)

	-- A patch and a minor are published; only the patch is in range.
	commitMore(repoDir, "src/v2.lua", 'return "v2"')
	local sha2 = gitHead(repoDir)
	commitMore(repoDir, "src/v3.lua", 'return "v3"')
	const sha3 = gitHead(repoDir)
	fs.write(path.join(treeDir, "registry", "packages", "caret-dep.json"), json.encode({
		name = "caret-dep",
		description = "offline test package",
		git = repoDir,
		branch = "master",
		versions = { ["0.1.0"] = commit1, ["0.1.1"] = sha2, ["0.2.0"] = sha3 }
	}))

	ok, out = cli({ "--tree", treeDir, "update", "caret-dep" }, dir)
	test.truthy(ok, "update failed: " .. tostring(out))
	test.includes(plain(out or ""), "^0.1.0 → 0.1.1")

	ok, out = cli({ "--tree", treeDir, "sync" }, dir)
	test.truthy(ok, "sync after update failed: " .. tostring(out))

	local lock2Raw = fs.read(path.join(dir, "lde.lock")) ---@cast lock2Raw -nil
	local lock2 = json.decode(lock2Raw) ---@cast lock2 table<string, any>
	test.equal(lock2.dependencies["caret-dep"].commit, sha2, "the patch release must be pinned")

	-- The install fetched the 0.1.1 commit, never the 0.2.0 one.
	local cache = path.join(treeDir, "git")
	test.truthy(fs.exists(path.join(cache, "caret-dep-" .. sha2)), "0.1.1 must be materialized")
	test.falsy(fs.exists(path.join(cache, "caret-dep-" .. sha3)),
		"a caret range on a 0.x package must not cross the minor")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde update re-resolves a ranged registry dep to the newest match", function()
	local treeDir, repoDir = makeRangedRegistry("ranged-dep")
	local dir = makeProject("ranged-app", { ["ranged-dep"] = { version = "0.1" } })

	-- Only 0.1.0 is published: "0.1" resolves to it.
	local ok, out = cli({ "--tree", treeDir, "sync" }, dir)
	test.truthy(ok, "sync failed: " .. tostring(out))
	local lock1Raw = fs.read(path.join(dir, "lde.lock")) ---@cast lock1Raw -nil
	local lock1 = json.decode(lock1Raw) ---@cast lock1 table<string, any>
	local commit1 = lock1.dependencies["ranged-dep"].commit
	test.truthy(commit1)

	-- A newer 0.1.x is published. The installed pin is frozen by the lockfile,
	-- so the range only moves once update re-resolves it.
	commitMore(repoDir, "src/v2.lua", 'return "v2"')
	local sha2 = gitHead(repoDir)
	fs.write(path.join(treeDir, "registry", "packages", "ranged-dep.json"), json.encode({
		name = "ranged-dep",
		description = "offline test package",
		git = repoDir,
		branch = "master",
		versions = { ["0.1.0"] = commit1, ["0.1.1"] = sha2 }
	}))

	ok, out = cli({ "--tree", treeDir, "update", "ranged-dep" }, dir)
	test.truthy(ok, "update failed: " .. tostring(out))
	local text = plain(out or "")
	test.includes(text, "ranged-dep")
	test.includes(text, "0.1 → 0.1.1")

	-- The range itself is not rewritten, and the next install materializes the
	-- newly resolved version.
	const raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.equal(config.dependencies["ranged-dep"].version, "0.1")

	ok, out = cli({ "--tree", treeDir, "sync" }, dir)
	test.truthy(ok, "sync after update failed: " .. tostring(out))
	test.truthy(fs.exists(path.join(dir, "target", "ranged-dep", "v2.lua")),
		"the newest matching version must be installed")
end)

--
-- lde outdated
--

test.it("lde outdated reports all up to date for path deps", function()
	makeProject("outdated-dep")
	local dir = makeProject("outdated-app", { ["outdated-dep"] = { path = "../outdated-dep" } })

	local ok, out = cli({ "outdated" }, dir)
	test.truthy(ok, "lde outdated failed: " .. tostring(out))
	test.includes(plain(out or ""), "✓ Up to date")
end)

--
-- lde repl
--

test.it("lde repl evaluates piped stdin as a script (no banner, no prompts)", function()
	-- Piped stdin is script mode: input is evaluated line by line (locals
	-- persist across lines), and the banner + prompts are suppressed so the
	-- output stays clean for piping.
	local ok, out = cli({ "repl" }, nil, { stdin = "print(1 + 1)\nlocal x = 40\nprint(x + 2)\n" })
	test.truthy(ok, "lde repl failed: " .. tostring(out))
	test.includes(plain(out or ""), "2")
	test.includes(plain(out or ""), "42")
	test.falsy(plain(out or ""):find("lde repl", 1, true), "banner must not print when stdin is piped")
	test.falsy(plain(out or ""):find(">", 1, true), "prompts must not print when stdin is piped")
end)

test.it("lde repl exits cleanly on empty piped stdin", function()
	local ok, out = cli({ "repl" }, nil, { stdin = "" })
	test.truthy(ok, "lde repl failed: " .. tostring(out))
	test.falsy(plain(out or ""):find(">", 1, true), "no prompts on empty piped stdin")
end)

--
-- lde completion
--

test.it("lde completion bash emits a completion script", function()
	local ok, out = cli({ "completion", "bash" })
	test.truthy(ok, "lde completion bash failed: " .. tostring(out))
	test.includes(out or "", "_lde()")
	test.includes(out or "", "complete -F _lde lde")
end)

test.it("lde __complete offers files where a file can be passed", function()
	local dir = makeProject("completion-files", nil, { name = "completion-files" })
	fs.write(path.join(dir, "main.lua"), "return true")
	fs.mkdir(path.join(dir, "sub"))
	fs.write(path.join(dir, "sub", "inner.lua"), "return true")

	-- `lde <file>`: loose-file position completes files when no command matches.
	local ok, out = cli({ "__complete", "./ma" }, dir)
	test.truthy(ok)
	test.includes(out or "", "./main.lua")

	-- `lde run <file>`: the run positional completes files, including
	-- directories with a trailing slash and traversal into them.
	local ok2, out2 = cli({ "__complete", "run", "sub/i" }, dir)
	test.truthy(ok2)
	test.includes(out2 or "", "sub/inner.lua")

	-- A command prefix still completes commands, not files.
	local ok3, out3 = cli({ "__complete", "ru" }, dir)
	test.truthy(ok3) ---@cast out3 -nil
	test.includes(out3 or "", "run")
	test.falsy(out3:find("main%.lua"))

	-- An empty first word offers commands only, without file noise.
	local ok4, out4 = cli({ "__complete", "" }, dir)
	test.truthy(ok4) ---@cast out4 -nil
	test.includes(out4 or "", "run")
	test.falsy(out4:find("main%.lua"))
end)

test.it("lde __complete run suggests files after a boolean flag", function()
	local dir = makeProject("completion-run-flags", nil, { name = "completion-run-flags" })
	fs.write(path.join(dir, "app.lua"), "return true")

	local ok, out = cli({ "__complete", "run", "--hot", "./ap" }, dir)
	test.truthy(ok)
	test.includes(out or "", "./app.lua")

	-- A value-taking flag still suppresses suggestions for its value position.
	local ok2, out2 = cli({ "__complete", "run", "--flamegraph", "./ap" }, dir)
	test.truthy(ok2)
	test.falsy(out2 and out2:find("app%.lua"))
end)

test.it("lde __complete suggests lde.json script names", function()
	local dir = makeProject("completion-scripts", nil, {
		name = "completion-scripts",
		scripts = { dev = "echo dev", build = "echo build" }
	})
	fs.write(path.join(dir, "main.lua"), "return true")

	-- Script names join commands at the first word.
	local ok, out = cli({ "__complete", "" }, dir)
	test.truthy(ok)
	test.includes(out or "", "dev")
	test.includes(out or "", "build")
	test.includes(out or "", "run")

	-- Typing a script prefix completes the script.
	local ok2, out2 = cli({ "__complete", "de" }, dir)
	test.truthy(ok2) ---@cast out2 -nil
	test.includes(out2 or "", "dev")
	test.falsy(out2:find("main%.lua"))

	-- `lde run` offers scripts and files together.
	local ok3, out3 = cli({ "__complete", "run", "" }, dir)
	test.truthy(ok3)
	test.includes(out3 or "", "dev")
	test.includes(out3 or "", "main.lua")

	-- Boolean flags do not stop script completion.
	local ok4, out4 = cli({ "__complete", "run", "--watch", "de" }, dir)
	test.truthy(ok4)
	test.includes(out4 or "", "dev")
end)

test.it("lde __complete dedupes scripts that share a command name", function()
	local dir = makeProject("completion-script-dup", nil, {
		name = "completion-script-dup",
		scripts = { run = "echo run", test = "echo test" }
	})

	local ok, out = cli({ "__complete", "run" }, dir)
	test.truthy(ok)
	local count = 0
	-- Split on either line ending: the child's captured stdout uses \r\n on
	-- Windows, and the exact match must not see the trailing \r.
	for line in (out or ""):gmatch("[^\r\n]+") do
		if line == "run" then count = count + 1 end
	end
	test.equal(count, 1, "command and script with the same name must dedupe")
end)

test.it("lde __complete reads scripts from a legacy lpm.json", function()
	local dir = path.join(tmpBase, "completion-lpm")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), "return true")
	fs.write(path.join(dir, "lpm.json"), json.encode({
		name = "completion-lpm",
		version = "0.1.0",
		scripts = { dev = "echo dev" }
	}))

	local ok, out = cli({ "__complete", "de" }, dir)
	test.truthy(ok)
	test.includes(out or "", "dev")
end)

test.it("lde completion rejects unknown shells", function()
	local ok, out = cli({ "completion", "tcsh" })
	test.falsy(ok)
	test.includes(plain(out or ""), "Unknown shell")
end)

--
-- lde bundle
--

test.it("lde bundle writes a self-contained module file", function()
	local dir = makeProject("bundle-cli", nil, { name = "bundle-cli" })
	fs.write(path.join(dir, "src", "helper.lua"), 'return { n = 7 }')

	local ok, out = cli({ "bundle" }, dir)
	test.truthy(ok, "lde bundle failed: " .. tostring(out))
	local bundlePath = path.join(dir, "bundle-cli.lua")
	test.truthy(fs.exists(bundlePath), "bundle file not written")

	local content = fs.read(bundlePath) or ""
	test.includes(content, '"bundle-cli"')
	test.includes(content, '"bundle-cli.helper"')

	-- The bundle is executable Lua: run it and the entry point's side effects
	-- (print) must appear.
	local execPath = env.execPath() ---@cast execPath -nil
	local code, runOut = process.exec(execPath, { "--lua", bundlePath })
	test.truthy(code == 0, "bundle did not run: " .. tostring(runOut))
end)

test.it("lde bundle --bytecode writes a LuaJIT bytecode bundle", function()
	local dir = makeProject("bundle-bc", nil, { name = "bundle-bc" })

	local ok, out = cli({ "bundle", "--bytecode" }, dir)
	test.truthy(ok, "lde bundle --bytecode failed: " .. tostring(out))
	local bundlePath = path.join(dir, "bundle-bc.lua")
	test.truthy(fs.exists(bundlePath))
	local content = fs.read(bundlePath) or ""
	-- LuaJIT bytecode files start with the \27LJ signature.
	test.truthy(content:sub(1, 3) == "\27LJ", "expected bytecode bundle, got source")
end)

test.it("lde bundle uses the manifest bin as the entry point", function()
	local dir = makeProject("bundle-bin", nil, { name = "bundle-bin", bin = "main.lua" })
	fs.write(path.join(dir, "src", "init.lua"), 'print("WRONG-ENTRY")')
	fs.write(path.join(dir, "src", "main.lua"), [[
print("bin-bundle:" .. (({ ... })[1] or "noargs"))
]])

	local ok, out = cli({ "bundle" }, dir)
	test.truthy(ok, "lde bundle failed: " .. tostring(out))
	local bundlePath = path.join(dir, "bundle-bin.lua")
	test.truthy(fs.exists(bundlePath), "bundle file not written")

	-- The bundle forwards its own arguments to the entry module.
	local execPath = env.execPath() ---@cast execPath -nil
	local code, runOut = process.exec(execPath, { "--lua", bundlePath, "hi" })
	test.truthy(code == 0, "bundle did not run: " .. tostring(runOut))
	test.includes(runOut or "", "bin-bundle:hi")
	test.falsy((runOut or ""):find("WRONG-ENTRY", 1, true), "the bundle ran src/init.lua, not the bin entry")
end)

--
-- lde compile (full sea pipeline)
--

test.it("lde compile produces a runnable binary that receives argv", function()
	local dir = makeProject("compile-cli", nil, { name = "compile-cli" })
	-- The compiled main module receives argv as its varargs (same convention as
	-- the lde binary itself, which reads ... at the top level) and through the
	-- stock global arg table (arg[0] = the executable, arg[1..] = the args).
	-- A program that reads arg[] must behave the same compiled and interpreted.
	fs.write(path.join(dir, "src", "init.lua"), [[
local args = { ... }
print("compiled-ok:" .. (args[1] or "noargs"))
print("compiled-arg:" .. tostring(arg and arg[0]) .. "|" .. tostring(arg and arg[1]))
]])

	local ok, out = cli({ "compile" }, dir)
	test.truthy(ok, "lde compile failed: " .. tostring(out))
	local binPath = path.join(dir, "compile-cli")
	if jit.os == "Windows" then binPath = binPath .. ".exe" end
	test.truthy(fs.exists(binPath), "compiled binary missing")

	local code, runOut = process.exec(binPath, { "hi" })
	test.truthy(code == 0, "compiled binary failed: " .. tostring(runOut))
	test.includes(runOut or "", "compiled-ok:hi")
	test.includes(runOut or "", "compiled-arg:" .. binPath .. "|hi")
end)

test.it("lde compile uses the manifest bin as the entry point", function()
	local dir = makeProject("compile-bin", nil, { name = "compile-bin", bin = "main.lua" })
	-- src/init.lua is a library here: the binary must run src/main.lua, the same
	-- file `lde run` executes.
	fs.write(path.join(dir, "src", "init.lua"), 'print("WRONG-ENTRY")')
	fs.write(path.join(dir, "src", "main.lua"), [[
print("bin-entry:" .. (({ ... })[1] or "noargs"))
print("bin-arg:" .. tostring(arg and arg[1]))
]])

	local ok, out = cli({ "compile" }, dir)
	test.truthy(ok, "lde compile failed: " .. tostring(out))
	local binPath = path.join(dir, "compile-bin")
	if jit.os == "Windows" then binPath = binPath .. ".exe" end
	test.truthy(fs.exists(binPath), "compiled binary missing")

	local code, runOut = process.exec(binPath, { "hi" })
	test.truthy(code == 0, "compiled binary failed: " .. tostring(runOut))
	test.includes(runOut or "", "bin-entry:hi")
	test.includes(runOut or "", "bin-arg:hi")
	test.falsy((runOut or ""):find("WRONG-ENTRY", 1, true), "the binary ran src/init.lua, not the bin entry")
end)

test.it("lde compile names the missing bin entry in its error", function()
	local dir = makeProject("compile-bin-missing", nil, { name = "compile-bin-missing", bin = "cli.lua" })

	local ok, out = cli({ "compile" }, dir)
	test.falsy(ok, "compile must fail when the bin entry is missing")
	local msg = plain(out or "")
	test.includes(msg, "no entry module 'compile-bin-missing.cli'")
	test.includes(msg, "src/cli.lua")
end)

-- The release target that is a native build here (nil when none is, e.g. musl hosts). `pairs`
-- order is unspecified and an APK target shares an Android host's platform/arch/libc, so match
-- through isHostTarget, which never treats an APK target as native.
const sea = require("sea")
const builder = require("lde-core.native.builder")
const hostTargetName = (function()
	for name, target in pairs(sea.targets) do
		if builder.get():isHostTarget(target) then return name end
	end
	return nil
end)()

const targetName = hostTargetName or ""
test.skipIf(hostTargetName == nil)("lde compile --target=<host> is a native build", function()
	local dir = makeProject("compile-host-target", nil, { name = "compile-host-target" })
	fs.write(path.join(dir, "src", "init.lua"), 'print("host-target-ok")')

	local ok, out = cli({ "compile", "--target", targetName }, dir)
	test.truthy(ok, "lde compile --target failed: " .. tostring(out))
	local binPath = path.join(dir, "compile-host-target")
	if jit.os == "Windows" then binPath = binPath .. ".exe" end
	test.truthy(fs.exists(binPath), "compiled binary missing")

	local code, runOut = process.exec(binPath, {})
	test.truthy(code == 0, "compiled binary failed: " .. tostring(runOut))
	test.includes(runOut or "", "host-target-ok")
end)

test.it("lde compile --target=bogus is a clean error", function()
	local dir = makeProject("compile-bogus-target", nil, { name = "compile-bogus-target" })

	local ok, out = cli({ "compile", "--target", "bogus" }, dir)
	test.falsy(ok, "unknown target must fail")
	local msg = plain(out or "")
	test.includes(msg, "Unknown compile target 'bogus'")
	test.includes(msg, "expected one of")
	test.includes(msg, "windows-x86-64")
end)

--
-- lde run --profile / --flamegraph
--

test.it("lde run --profile prints a profile report", function()
	local dir = makeProject("prof-cli", nil, {
		name = "prof-cli",
		bin = "main.lua"
	})
	fs.write(path.join(dir, "src", "main.lua"), [[
		local s = 0
		-- Outlasts the sampling timer's first tick even under the parallel test run.
		for i = 1, 200000000 do s = s + i end
		print("prof-done")
	]])

	local ok, out = cli({ "run", "--profile" }, dir)
	test.truthy(ok, "lde run --profile failed: " .. tostring(out))
	test.includes(plain(out or ""), "Profile")
	test.includes(out or "", "prof-done")
end)

test.it("lde run --flamegraph writes an HTML flamegraph", function()
	local dir = makeProject("fg-cli", nil, {
		name = "fg-cli",
		bin = "main.lua"
	})
	fs.write(path.join(dir, "src", "main.lua"), [[
		local function work(n)
			local s = 0
			for i = 1, n do s = s + i end
			return s
		end
		for i = 1, 200 do work(2000000) end
	]])
	const fgPath = path.join(tmpBase, "fg-cli.html")
	fs.delete(fgPath)

	local ok, out = cli({ "run", "--flamegraph", fgPath }, dir)
	test.truthy(ok, "lde run --flamegraph failed: " .. tostring(out))
	test.truthy(fs.exists(fgPath), "flamegraph HTML not written: " .. tostring(out))
	local html = fs.read(fgPath) or ""
	test.includes(html, "<!DOCTYPE html>")
	test.falsy(html:find("__DATA__", 1, true))
end)

test.it("lde run --json writes programmatically checkable profile data", function()
	local dir = makeProject("json-cli", nil, {
		name = "json-cli",
		bin = "main.lua"
	})
	-- A named hotspot so the JSON can be asserted against real content.
	fs.write(path.join(dir, "src", "main.lua"), [[
		local function hotspot(n)
			local s = 0
			for i = 1, n do s = s + i end
			return s
		end
		for i = 1, 300 do hotspot(2000000) end
		print("json-done")
	]])
	const jsonPath = path.join(tmpBase, "json-cli.json")
	fs.delete(jsonPath)

	local ok, out = cli({ "run", "--json", jsonPath }, dir)
	test.truthy(ok, "lde run --json failed: " .. tostring(out))
	test.includes(out or "", "json-done")
	test.truthy(fs.exists(jsonPath), "profile JSON not written: " .. tostring(out))

	const dataRaw = fs.read(jsonPath) ---@cast dataRaw -nil
	local data = json.decode(dataRaw) ---@cast data table<string, any>
	test.truthy(data, "profile JSON must decode")
	test.truthy(data.total > 0, "expected sampled data, got total=" .. tostring(data.total))
	test.equal(data.version, 1)
	test.equal(data.intervalMs, 1)
	test.equal(data.totalMs, data.total)
	test.truthy(type(data.vmstates) == "table" and next(data.vmstates) ~= nil,
		"expected vmstate samples")
	-- The named hotspot must appear with a positive sample count. Hotspots are keyed by
	-- module:line; the function name is the label.
	local hotspot
	for _, h in ipairs(data.hotspots) do
		if h.label == "hotspot" then hotspot = h end
	end
	test.truthy(hotspot, "expected a 'hotspot' entry in the profile data")
	test.truthy(hotspot.count > 0)
	-- Folded stacks must also be present (flamegraph input).
	test.truthy(type(data.stacks) == "table" and next(data.stacks) ~= nil,
		"expected folded stack data")
end)

test.it("lde run --memprof prints a memory report", function()
	local dir = makeProject("memprof-cli", nil, {
		name = "memprof-cli",
		bin = "main.lua"
	})
	fs.write(path.join(dir, "src", "main.lua"), [[
		-- Keep unique strings alive so the retained figure is unambiguous.
		local keep = {}
		for i = 1, 2000 do keep[i] = string.rep("x", 1024) .. i end
		_G.keep = keep

		local function work(n)
			local s = 0
			for i = 1, n do s = s + i end
			return s
		end
		for i = 1, 200 do work(500000) end
		print("memprof-done")
	]])

	local ok, out = cli({ "run", "--memprof" }, dir)
	test.truthy(ok, "lde run --memprof failed: " .. tostring(out))
	test.includes(plain(out or ""), "Memory")
	test.includes(plain(out or ""), "retained")
	test.includes(out or "", "memprof-done")
end)

test.it("lde run --memgraph writes the HTML memory graph", function()
	local dir = makeProject("memgraph-cli", nil, {
		name = "memgraph-cli",
		bin = "main.lua"
	})
	fs.write(path.join(dir, "src", "main.lua"), [[
		local keep = {}
		local function grow(n)
			for i = 1, n do keep[#keep + 1] = { i } end
		end
		-- A fixed CPU time rather than a fixed count, so a fast runner still takes enough
		-- 1ms samples inside grow for it to appear in the graph.
		local stopAt = os.clock() + 0.2
		while os.clock() < stopAt do grow(2000) end
	]])

	local ok, out = cli({ "run", "--memgraph", "mem.html" }, dir)
	test.truthy(ok, "lde run --memgraph failed: " .. tostring(out))
	const html = fs.read(path.join(dir, "mem.html"))
	test.truthy(html, "mem.html was not written") ---@cast html -nil
	test.includes(html, "grow main.lua:", "the allocating function and its line must be in the graph data")
	test.includes(plain(out or ""), "Allocation sites", "--memgraph also prints the memory report")
end)

--
-- lde -e in project context
--

test.it("lde -e evaluates with the project's dependencies available", function()
	makeProject("eval-dep", nil, { name = "eval-dep" })
	local dir = makeProject("eval-app", { ["eval-dep"] = { path = "../eval-dep" } })

	local ok, out = cli({ "-e", 'io.write(require("eval-dep"))' }, dir)
	test.truthy(ok, "lde -e with deps failed: " .. tostring(out))
	test.includes(out or "", "eval-dep")
end)

test.it("lde -e prints non-nil results like a REPL", function()
	-- Run from a non-package dir so no project context is opened.
	local ok, out = cli({ "-e", "return 40 + 2" }, tmpBase)
	test.truthy(ok)
	test.includes(out or "", "42")
end)

--
-- lde run <script> (lde.json scripts) and loose files
--

test.it("lde run <script> executes an lde.json shell script", function()
	local dir = makeProject("script-app", nil, {
		scripts = { greet = "echo hello-from-script" }
	})

	local ok, out = cli({ "run", "greet" }, dir)
	test.truthy(ok, "lde run <script> failed: " .. tostring(out))
	test.includes(out or "", "hello-from-script")
end)

test.it("lde run <script> reports a non-zero script exit", function()
	local dir = makeProject("script-fail", nil, {
		scripts = { boom = "exit 3" }
	})

	local ok, out = cli({ "run", "boom" }, dir)
	test.falsy(ok, "failing script must exit non-zero")
	test.includes(plain(out or ""), "exit code 3")
end)

test.it("lde <script> -- <args> passes args after -- to the script", function()
	local dir = makeProject("script-direct-args", nil, {
		scripts = { greet = "echo direct-script" }
	})

	local ok, out = cli({ "greet", "--", "a b", "c", "it's" }, dir)
	test.truthy(ok, "lde <script> -- args failed: " .. tostring(out))
	-- cmd.exe echo prints its quoted args verbatim; POSIX sh joins with spaces.
	local _, _, isCmd = require("lde-core.native.toolchain").getScriptShell()
	if isCmd then
		test.includes(out or "", "a b")
		test.includes(out or "", "it's")
	else
		test.includes(out or "", "direct-script a b c it's")
	end
end)

test.it("lde run <script> -- <args> passes args after -- to the script", function()
	local dir = makeProject("run-script-args", nil, {
		scripts = { greet = "echo run-script" }
	})

	local ok, out = cli({ "run", "greet", "--", "hello", "world" }, dir)
	test.truthy(ok, "lde run <script> -- args failed: " .. tostring(out))
	local _, _, isCmd = require("lde-core.native.toolchain").getScriptShell()
	if isCmd then
		test.includes(out or "", "hello")
		test.includes(out or "", "world")
	else
		test.includes(out or "", "run-script hello world")
	end
end)

test.it("lde run <file.lua> runs a loose file inside the package context", function()
	makeProject("runfile-dep", nil, { name = "runfile-dep" })
	local dir = makeProject("runfile-app", { ["runfile-dep"] = { path = "../runfile-dep" } })
	local scriptPath = path.join(dir, "check.lua")
	fs.write(scriptPath, 'print("loose:" .. require("runfile-dep"))')

	local ok, out = cli({ "run", "check.lua" }, dir)
	test.truthy(ok, "lde run <file> failed: " .. tostring(out))
	test.includes(out or "", "loose:runfile-dep")
end)

--
-- Legacy lpm.json manifest
--

test.it("lpm.json manifests work with sync and run", function()
	makeProject("lpm-dep", nil, { name = "lpm-dep" })
	local dir = path.join(tmpBase, "lpm-app")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'print(require("lpm-dep"))')
	fs.write(path.join(dir, "lpm.json"), json.encode({
		name = "lpm-app",
		version = "0.1.0",
		dependencies = {
			["lpm-dep"] = { path = "../lpm-dep" }
		}
	}))
	-- No lde.json: the legacy manifest must be picked up.

	local ok, out = cli({ "sync" }, dir)
	test.truthy(ok, "sync with lpm.json failed: " .. tostring(out))
	test.truthy(fs.exists(path.join(dir, "target", "lpm-dep", "init.lua")))

	local ok2, out2 = cli({ "run" }, dir)
	test.truthy(ok2, "run with lpm.json failed: " .. tostring(out2))
	test.includes(out2 or "", "lpm-dep")
end)

test.it("lde tree stops at packages which depend on each other", function()
	const first = makeProject("circle-first", { ["circle-second"] = { path = "../circle-second" } })
	makeProject("circle-second", { ["circle-first"] = { path = "../circle-first" } })
	local ok, out = cli({ "tree" }, first)
	test.truthy(ok, out)
	test.includes(plain(out), "depends on itself")
	test.falsy(plain(out):find("circle-second.*circle-second.*circle-second"), out)
end)

test.it("lde repl prints percent signs", function()
	const dir = makeProject("percent-repl")
	local ok, out = cli({ "repl" }, dir, { stdin = 'return "100% d", { ["50%s"] = "%" }\nreturn { ["50%s"] = "%" }\n' })
	test.truthy(ok, out)
	test.includes(plain(out), '"100% d"')
	test.includes(plain(out), '50%s = "%"')
end)

test.it("lde run fails when there is nothing it could run", function()
	const dir = makeProject("only-scripts", nil, { scripts = { hello = "echo hello" } })
	fs.delete(path.join(dir, "src", "init.lua"))
	local ok, out = cli({ "run", "--watch" }, dir)
	test.falsy(ok, out)
	test.includes(plain(out), "no runnable entry point")
	ok, out = cli({ "run", "--hot", "hello" }, dir)
	test.falsy(ok, out)
	test.includes(plain(out), "--hot only applies")
end)

test.it("lde test says why a file could not be loaded, also with one job in a monorepo", function()
	const root = path.join(tmpBase, "broken-tests")
	for _, name in ipairs({ "one", "two" }) do
		const dir = path.join(root, name)
		fs.mkdirAll(path.join(dir, "tests"))
		fs.mkdirAll(path.join(dir, "src"))
		fs.write(path.join(dir, "src", "init.lua"), "return 1")
		fs.write(path.join(dir, "lde.json"), json.encode({ name = name, version = "0.1.0" }))
		fs.write(path.join(dir, "tests", "a.test.lua"), 'error("cannot load " .. "' .. name .. '")')
	end
	local ok, out = cli({ "test", "--jobs", "1" }, root)
	test.falsy(ok)
	test.includes(plain(out), "cannot load one")
	test.includes(plain(out), "cannot load two")
end)
