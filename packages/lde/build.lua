-- Makes version.lua of the version in lde.json, which is the only place to change it:
--
--   0.11.2                    if LDE_RELEASE is set
--   0.11.2-nightly+a1b2c3d    otherwise, with the commit
--   0.11.2-dev                without git, e.g. from an archive
const build = require("lde-build")

--- lde up to 0.11 and minilde.lua build this one, too, and do not tell anything about the package.
local function readVersion()
	const file = assert(io.open("lde.json"))
	const content = file:read("*a")
	file:close()
	return assert(content:match('"version"%s*:%s*"([^"]+)"'))
end

const manifest = (build --[[@as unknown]] --[[@as { manifest: { version: string }? }]]).manifest
const BASE_VERSION = manifest and manifest.version or readVersion()

const releaseEnv = os.getenv("LDE_RELEASE")
const release = releaseEnv ~= nil and releaseEnv ~= ""

-- Use io.popen so this works in both lde-build and minilde contexts without
-- needing the process package. Note popen shells out via cmd.exe on Windows,
-- so the stderr redirect must be platform-appropriate.
local hash
if not release then
	const null = jit.os == "Windows" ? "2>nul" : "2>/dev/null"
	const handle = io.popen("git rev-parse --short=7 HEAD " .. null)
	if handle then
		const out = handle:read("*l")
		handle:close()
		if out and out:match("^%x+$") then
			hash = out
		end
	end
end

local version
if release then
	version = BASE_VERSION
elseif hash then
	version = BASE_VERSION .. "-nightly+" .. hash
else
	version = BASE_VERSION .. "-dev"
end

build:write("version.lua", string.format("return %q\n", version))
