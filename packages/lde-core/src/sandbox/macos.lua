--- The sandbox of macOS, which takes its rules as a small program. The last rule that fits is the one that counts.
const ffi = require("ffi")

const posix = require("lde-core.sandbox.posix")

ffi.cdef([[int lde_sandbox_init(const char *profile, uint64_t flags, char **message) __asm__("sandbox_init");]])

const Message = ffi.typeof("char *[1]") --[[@as fun(): table<integer, ffi.ptr<ffi.char>?>]]

--- Services which tools need to run at all. Others start programs outside of the sandbox, like `open` does.
const SERVICES = {
	"com.apple.system.opendirectoryd.libinfo", "com.apple.system.notification_center", "com.apple.system.logger",
	"com.apple.logd", "com.apple.trustd.agent", "com.apple.SecurityServer", "com.apple.cfprefsd.daemon", "com.apple.cfprefsd.agent",
	"com.apple.xcrun.cache", "com.apple.system.DirectoryService.libinfo_v1",
	"com.apple.SystemConfiguration.configd", "com.apple.SystemConfiguration.DNSConfiguration",
}

--- Where secrets are, and what programs keep for a while. Everything else belongs to the system.
const PRIVATE = {
	"/Users", "/Volumes", "/private/var/root", "/Library/Keychains", "/private/tmp", "/private/var/tmp", "/private/var/folders",
}

---@param paths string[]
---@return string
local function toFilters(paths)
	const fs = require("fs")
	const filters = {} ---@type string[]
	for _, path in ipairs(paths) do
		-- The rules are about where a file really is: /tmp is a link.
		const real = fs.realpath(path)
		if real then
			const kind = fs.isdir(real) and "subpath" or "literal"
			filters[#filters + 1] = ('(%s "%s")'):format(kind, (real:gsub('[\\"]', "\\%0")))
		end
	end
	return table.concat(filters, " ")
end

---@param names string[]
---@param form string
---@return string
local function each(names, form)
	const parts = {} ---@type string[]
	for index, name in ipairs(names) do parts[index] = form:format(name) end
	return table.concat(parts, " ")
end

---@param policy lde.sandbox.Policy
---@return string
local function getProfile(policy)
	const write = toFilters(policy.write)
	const rules = {
		"(version 1)", "(allow default)",
		"(deny file-write*)",
		'(allow file-write* (literal "/dev/null") (literal "/dev/zero") (literal "/dev/dtracehelper") ' .. write .. ")",
		"(deny file-read* " .. each(PRIVATE, '(subpath "%s")') .. ")",
		-- To see that a directory on the way exists does not tell what is in it.
		"(allow file-read-metadata)",
		"(allow file-read* " .. write .. " " .. toFilters(policy.read) .. ")",
		"(deny mach-lookup)", "(allow mach-lookup " .. each(SERVICES, '(global-name "%s")') .. ")",
		"(deny appleevent-send)",
		-- Local services could start programs outside of the sandbox. This one only looks up names.
		"(deny network-outbound (remote unix-socket))",
		'(allow network-outbound (remote unix-socket (path-literal "/private/var/run/mDNSResponder")))',
		 "(deny signal)", "(allow signal (target same-sandbox))",
	}
	return table.concat(rules, "\n")
end

const macos = {}

function macos.isSupported() return pcall(|| -> ffi.C.lde_sandbox_init) end

-- A process can only enter one, and could not start its compilers in a stricter one then. So the worker stays outside, and
-- `run` locks each of those in.

---@param policy lde.sandbox.Policy
---@param program string
---@param args string[]
---@param variables string[]
---@return never
function macos.run(policy, program, args, variables)
	posix.limitTools()
	const message = Message()
	if ffi.C.lde_sandbox_init(getProfile(policy), 0, message --[[@as unknown]] --[[@as ffi.ptr<ffi.ptr<ffi.char>>]]) ~= 0 then
		error("cannot enter the sandbox: " .. (message[0] and ffi.string(message[0]) or "unknown error"), 0)
	end
	posix.become(program, args, variables)
end

return macos
