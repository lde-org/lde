-- Makes version.lua of the version in lde.json, which is the only place to change it:
--
--   0.11.2                    if LDE_RELEASE is set
--   0.11.2-nightly+a1b2c3d    otherwise, with the commit
--   0.11.2-dev                without git, e.g. from an archive
const build = require("lde-build")

--- lde up to 0.11 and minilde.lua build this one, too. They have none of the newer functions, but all of Lua.
---@class lde.anyBuild
---@field manifest { version: string }?
---@field env (fun(self: unknown, name: string): string?)?
---@field commit (fun(self: unknown): string?)?
const known = build --[[@as unknown]] --[[@as lde.anyBuild]]

local function readVersion()
	const file = assert(io.open("lde.json"))
	const content = file:read("*a")
	file:close()
	return assert(content:match('"version"%s*:%s*"([^"]+)"'))
end

--- popen uses cmd.exe on Windows, which writes to nothing in another way.
---@return string?
local function askGit()
	const handle = io.popen("git rev-parse HEAD " .. (jit.os == "Windows" and "2>nul" or "2>/dev/null"))
	const out = handle and handle:read("*l")
	if handle then handle:close() end
	return out
end

---@return string?
local function getRelease()
	if known.env then return build:env("LDE_RELEASE") end
	return os.getenv("LDE_RELEASE")
end

local version = known.manifest and known.manifest.version or readVersion()
if (getRelease() or "") == "" then
	const commit = known.commit and known.commit(build) or not known.commit and askGit() or ""
	version ..= commit:find("^%x+$") and "-nightly+" .. commit:sub(1, 7) or "-dev"
end

build:write("version.lua", string.format("return %q\n", version))
