-- Registry unit tests. Every dependency is injected through the constructor,
-- so these tests run with in-memory fakes: no network, no real ~/.lde writes.
const test = require("lde-test")

const Registry = require("lde-registry")

local path = require("path")
local semver = require("semver")

--- Builds a fake fs table backed by an in-memory table of path -> content.
--- Keys are written in POSIX form; lookups are normalized to the same form so
--- the fake works on Windows too, where path.join mixes separators
--- (e.g. "/fake/registry\packages\foo.json").
---@param files table<string, string>?
---@return lde.RegistryFs
local function fakeFs(files)
	files = files or {}
	---@param p string
	local function norm(p)
		return (p:gsub("[\\/]", "/"))
	end
	return {
		read = function(p)
			return files[norm(p)] or nil
		end,
		exists = function(p)
			return files[norm(p)] ~= nil
		end,
		move = || -> true,
		rmdir = || -> true,
	}
end

---@param files table<string, string>?
---@return lde.Registry
local function newRegistry(files)
	return Registry.new({
		dirFn = function() return "/fake/registry" end,
		url = "https://example.com/registry.git",
		fs = fakeFs(files),
		path = path,
		semver = semver,
		git = function()
			return {
				clone = function() return { updateSubmodules = function() end }, nil end,
				open = function() return { pull = function() end } end,
			}
		end,
	})
end

--
-- validateName
--

test.it("validateName accepts flat and namespaced names", function()
	local registry = newRegistry()
	test.falsy(registry:validateName("foo"))
	test.falsy(registry:validateName("nsp/foo"))
	test.falsy(registry:validateName("foo-bar_1"))
end)

test.it("validateName rejects empty, invalid, and over-long names", function()
	local registry = newRegistry()
	test.truthy(registry:validateName(""))
	test.truthy(registry:validateName("Foo"))
	test.truthy(registry:validateName("foo..bar"))
	test.truthy(registry:validateName("/foo"))
	test.truthy(registry:validateName("foo/"))
	test.truthy(registry:validateName("a/b/c"))
	test.truthy(registry:validateName("ab/foo"))  -- namespace too short
	test.truthy(registry:validateName(string.rep("a", 129)))
end)

--
-- lookup
--

test.it("lookup reads a flat portfile", function()
	local registry = newRegistry({
		["/fake/registry/packages/foo.json"] = '{"name":"foo","git":"https://x/y.git","versions":{"1.0.0":"abc"}}',
	})
	local portfile, err = registry:lookup("foo")
	test.falsy(err)
	test.truthy(portfile, "portfile must be returned") ---@cast portfile lde.Portfile
	test.equal(portfile.name, "foo")
	test.truthy(portfile.versions, "versions must be present")
	test.equal(portfile.versions["1.0.0"], "abc")
end)

test.it("lookup reads a namespaced portfile", function()
	local registry = newRegistry({
		["/fake/registry/packages/nsp/foo.json"] = '{"name":"nsp/foo","git":"https://x/y.git","versions":{"1.0.0":"abc"}}',
	})
	local portfile, err = registry:lookup("nsp/foo")
	test.falsy(err)
	test.truthy(portfile, "portfile must be returned") ---@cast portfile lde.Portfile
	test.equal(portfile.name, "nsp/foo")
end)

test.it("lookup returns an error for missing packages", function()
	local registry = newRegistry()
	local portfile, err = registry:lookup("missing")
	test.falsy(portfile)
	test.truthy(err and err:find("not found", 1, true))
end)

test.it("lookup rejects invalid names before touching the fs", function()
	local registry = newRegistry()
	local portfile, err = registry:lookup("Bad.Name")
	test.falsy(portfile)
	test.truthy(err and err:find("Invalid package name", 1, true))
end)

test.it("lookup returns an error for malformed portfile JSON", function()
	local registry = newRegistry({
		["/fake/registry/packages/broken.json"] = "{not json",
	})
	local portfile, err = registry:lookup("broken")
	test.falsy(portfile)
	test.truthy(err and err:find("Invalid portfile", 1, true))
end)

--
-- resolveVersion
--

test.it("resolveVersion returns the exact requested version", function()
	local registry = newRegistry()
	local version, commit = registry:resolveVersion({ name = "foo", git = "https://x/y.git", versions = { ["1.0.0"] = "abc" } }, "1.0.0")
	test.equal(version, "1.0.0")
	test.equal(commit, "abc")
end)

test.it("resolveVersion picks the highest semver when version is nil", function()
	local registry = newRegistry()
	local portfile = { name = "foo", git = "https://x/y.git", versions = { ["1.0.0"] = "abc", ["2.1.0"] = "def", ["1.9.9"] = "ghi" } }
	local version, commit = registry:resolveVersion(portfile, nil)
	test.equal(version, "2.1.0")
	test.equal(commit, "def")
end)

test.it("resolveVersion raises for an unknown version", function()
	local registry = newRegistry()
	test.errors(function()
		registry:resolveVersion({ name = "foo", git = "https://x/y.git", versions = { ["1.0.0"] = "abc" } }, "9.9.9")
	end, "Version '9.9.9' of 'foo' not found in lde registry")
end)

test.it("resolveVersion resolves a partial version to the newest match", function()
	local registry = newRegistry()
	local portfile = {
		name = "foo",
		git = "https://x/y.git",
		versions = { ["0.1.0"] = "a", ["0.1.3"] = "b", ["0.2.0"] = "c" },
	}
	local version, commit = registry:resolveVersion(portfile, "0.1")
	test.equal(version, "0.1.3", "0.1 must not float into 0.2")
	test.equal(commit, "b")
end)

test.it("resolveVersion resolves ranges", function()
	local registry = newRegistry()
	local portfile = {
		name = "foo",
		git = "https://x/y.git",
		versions = { ["0.1.0"] = "a", ["0.1.3"] = "b", ["0.2.0"] = "c", ["1.0.0"] = "d" },
	}
	test.equal(registry:resolveVersion(portfile, "^0.1.0"), "0.1.3")
	test.equal(registry:resolveVersion(portfile, ">=0.1 <0.2"), "0.1.3")
	test.equal(registry:resolveVersion(portfile, "^0.1 || ^0.2"), "0.2.0")
end)

test.it("resolveVersion keeps a pinned version exact", function()
	local registry = newRegistry()
	local portfile = { name = "foo", git = "https://x/y.git", versions = { ["0.1.0"] = "a" } }
	test.errors(function()
		registry:resolveVersion(portfile, "0.1.1")
	end, "Version '0.1.1' of 'foo' not found in lde registry")
end)

test.it("resolveVersion raises when no version satisfies a range", function()
	local registry = newRegistry()
	test.errors(function()
		registry:resolveVersion({ name = "foo", git = "https://x/y.git", versions = { ["0.1.0"] = "a" } }, "0.5")
	end, "No version of 'foo' satisfies: 0.5")
end)

test.it("resolveVersion raises when a portfile has no versions", function()
	local registry = newRegistry()
	test.errors(function()
		registry:resolveVersion({ name = "foo", git = "https://x/y.git" }, nil)
	end, "Package 'foo' has no versions in registry")
end)

--
-- sync
--

test.it("sync clones beside the registry dir and moves the whole clone in", function()
	local clones, opens = 0, 0
	local clonedInto, movedFrom, movedTo
	local registry = Registry.new({
		dirFn = function() return "/fake/registry" end,
		fs = {
			read = || -> nil,
			exists = || -> false,
			move = function(from, to) movedFrom, movedTo = from, to; return true end,
			rmdir = || -> true,
		},
		path = path,
		semver = semver,
		git = function()
			return {
				clone = function(_, dir)
					clones += 1
					clonedInto = dir
					return { updateSubmodules = function() end }, nil
				end,
				open = function()
					opens += 1
					return { pull = function() end }
				end,
			}
		end,
	})
	registry:sync()
	registry:sync() -- second call must not clone again
	test.equal(clones, 1)
	test.equal(opens, 0)
	-- A process reading the registry dir never sees a clone in progress.
	test.notEqual(clonedInto, "/fake/registry")
	test.equal(movedFrom, clonedInto)
	test.equal(movedTo, "/fake/registry")
end)

test.it("sync keeps the clone another process moved in first", function()
	local removed
	local exists = false
	local registry = Registry.new({
		dirFn = function() return "/fake/registry" end,
		fs = {
			read = || -> nil,
			exists = function() return exists end,
			-- The other process's clone lands between this one's check and its move.
			move = function() exists = true; return false end,
			rmdir = function(p) removed = p; return true end,
		},
		path = path,
		semver = semver,
		raise = function(msg) error(msg, 0) end,
		git = function()
			return { clone = function(_, dir) return { updateSubmodules = function() end }, nil end }
		end,
	})
	local ok, err = pcall(registry.sync, registry)
	test.truthy(ok, tostring(err))
	test.truthy(removed and removed ~= "/fake/registry", "the losing clone is removed: " .. tostring(removed))
end)

test.it("sync pulls when the registry dir exists", function()
	local clones, opens = 0, 0
	local registry = Registry.new({
		dirFn = function() return "/fake/registry" end,
		fs = { read = || -> nil, exists = || -> true, move = || -> true, rmdir = || -> true },
		path = path,
		semver = semver,
		git = function()
			return {
				clone = function()
					clones += 1
					return { updateSubmodules = function() end }, nil
				end,
				open = function()
					opens += 1
					return { pull = function() end }
				end,
			}
		end,
	})
	registry:sync()
	test.equal(clones, 0)
	test.equal(opens, 1)
end)

test.it("sync raises when the clone fails", function()
	local raised
	local registry = Registry.new({
		dirFn = function() return "/fake/registry" end,
		fs = { read = || -> nil, exists = || -> false, move = || -> true, rmdir = || -> true },
		path = path,
		semver = semver,
		raise = function(msg) raised = msg; error(msg, 0) end,
		git = function()
			return { clone = function() return nil, "network down" end }
		end,
	})
	local ok, _ = pcall(function() registry:sync() end)
	test.falsy(ok)
	test.truthy(raised and raised:find("Failed to clone lde registry", 1, true))
end)

test.it("sync is a no-op without a git provider", function()
	local registry = Registry.new({
		dirFn = function() return "/fake/registry" end,
		fs = { read = || -> nil, exists = || -> false, move = || -> true, rmdir = || -> true },
		path = path,
		semver = semver,
	})
	registry:sync() -- must not raise
	test.truthy(true)
end)

test.it("resolveVersion treats 'latest' as the highest version", function()
	local registry = newRegistry()
	local portfile = { name = "foo", git = "https://x/y.git", versions = { ["1.0.0"] = "abc", ["2.1.0"] = "def" } }
	local version, commit = registry:resolveVersion(portfile, "latest")
	test.equal(version, "2.1.0")
	test.equal(commit, "def")
end)

--
-- Version source resolution (portfile v2)
--

test.it("versionSource inherits the portfile source for a bare commit string", function()
	local registry = newRegistry()
	local portfile = { name = "foo", git = "https://top/repo", branch = "stable", versions = {} }
	test.deepEqual(registry:versionSource(portfile, "abc"), {
		kind = "git",
		commit = "abc",
		git = "https://top/repo",
		branch = "stable",
	})
end)

test.it("versionSource falls back field by field for an object entry", function()
	local registry = newRegistry()
	local portfile = { name = "foo", git = "https://top/repo", branch = "stable", versions = {} }
	-- No overrides: both inherited.
	test.deepEqual(registry:versionSource(portfile, { commit = "def" }), {
		kind = "git",
		commit = "def",
		git = "https://top/repo",
		branch = "stable",
	})
	-- git override only: the branch still comes from the portfile.
	test.deepEqual(registry:versionSource(portfile, { commit = "ghi", git = "https://new/repo" }), {
		kind = "git",
		commit = "ghi",
		git = "https://new/repo",
		branch = "stable",
	})
	-- branch override only: the git URL still comes from the portfile.
	test.deepEqual(registry:versionSource(portfile, { commit = "jkl", branch = "next" }), {
		kind = "git",
		commit = "jkl",
		git = "https://top/repo",
		branch = "next",
	})
end)

test.it("resolveVersion returns the portfile git/branch for a legacy string entry", function()
	local registry = newRegistry()
	local portfile = {
		name = "foo",
		git = "https://top/repo",
		branch = "stable",
		versions = { ["1.0.0"] = "abc" },
	}
	local version, commit, git, branch = registry:resolveVersion(portfile, "1.0.0")
	test.equal(version, "1.0.0")
	test.equal(commit, "abc")
	test.equal(git, "https://top/repo")
	test.equal(branch, "stable")
end)

test.it("resolveVersion returns an object entry's git/branch override", function()
	local registry = newRegistry()
	local portfile = {
		name = "foo",
		git = "https://top/repo",
		branch = "stable",
		versions = {
			["1.0.0"] = "abc",
			["2.0.0"] = { commit = "def", git = "https://new/repo", branch = "main" },
		},
	}
	local version, commit, git, branch = registry:resolveVersion(portfile, "2.0.0")
	test.equal(version, "2.0.0")
	test.equal(commit, "def")
	test.equal(git, "https://new/repo")
	test.equal(branch, "main")
end)

test.it("resolveVersion resolves a range across mixed entries and returns that source", function()
	local registry = newRegistry()
	local portfile = {
		name = "foo",
		git = "https://top/repo",
		branch = "stable",
		versions = {
			["1.0.0"] = "abc",
			["1.5.0"] = { commit = "def" },
			["2.0.0"] = { commit = "ghi", git = "https://new/repo", branch = "main" },
		},
	}
	local version, commit, git, branch = registry:resolveVersion(portfile, "^1.0.0")
	test.equal(version, "1.5.0")
	test.equal(commit, "def")
	test.equal(git, "https://top/repo", "a partial object inherits the portfile git")
	test.equal(branch, "stable")
end)

test.it("resolveVersion picks the latest across mixed string and object entries", function()
	local registry = newRegistry()
	local portfile = {
		name = "foo",
		git = "https://top/repo",
		versions = {
			["1.0.0"] = "abc",
			["1.5.0"] = { commit = "def" },
			["2.0.0"] = { commit = "ghi", git = "https://new/repo" },
		},
	}
	local version, commit, git = registry:resolveVersion(portfile, nil)
	test.equal(version, "2.0.0")
	test.equal(commit, "ghi")
	test.equal(git, "https://new/repo")
end)

test.it("lookup keeps object version entries intact", function()
	local registry = newRegistry({
		["/fake/registry/packages/foo.json"] = '{"name":"foo","git":"https://top/repo","tags":["parser"],'
			.. '"versions":{"2.0.0":{"commit":"def","git":"https://new/repo","branch":"main"}}}',
	})
	local portfile, err = registry:lookup("foo")
	test.falsy(err)
	test.truthy(portfile, "portfile must be returned") ---@cast portfile lde.Portfile
	const tags = assert(portfile.tags)
	test.equal(tags[1], "parser")
	const versions = assert(portfile.versions)
	local entry = versions["2.0.0"] ---@cast entry lde.Portfile.VersionEntry
	test.equal(entry.commit, "def")
	test.equal(entry.git, "https://new/repo")
	test.equal(entry.branch, "main")
end)

test.it("skips revoked versions for latest and ranges", function()
	local registry = newRegistry()
	local portfile = {
		name = "foo",
		git = "https://x/y.git",
		versions = { ["1.0.0"] = "a", ["1.1.0"] = "b", ["2.0.0"] = "c" },
		revoked = { "1.1.0", "2.0.0" },
	}
	test.equal(registry:resolveVersion(portfile, nil), "1.0.0")
	test.equal(registry:resolveVersion(portfile, "1"), "1.0.0")
	test.equal(registry:resolveVersion(portfile, "^1.0.0"), "1.0.0")
end)

test.it("refuses an exact revoked version", function()
	local registry = newRegistry()
	local portfile = {
		name = "foo",
		git = "https://x/y.git",
		versions = { ["1.0.0"] = "a" },
		revoked = { "1.0.0" },
	}
	test.errors(function()
		registry:resolveVersion(portfile, "1.0.0")
	end, "Version '1.0.0' of 'foo' has been revoked")
end)

test.it("reports when every version is revoked", function()
	local registry = newRegistry()
	local portfile = {
		name = "foo",
		git = "https://x/y.git",
		versions = { ["1.0.0"] = "a" },
		revoked = { "1.0.0" },
	}
	test.errors(function()
		registry:resolveVersion(portfile, nil)
	end, "All versions of 'foo' have been revoked")
end)
