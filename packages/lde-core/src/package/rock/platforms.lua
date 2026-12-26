--- A rockspec may say something else for some platforms. As LuaRocks does it, that is laid over the rest: only the
--- fields which are named change.
---@class lde.RockPlatforms
---@field platforms table<string, table<string, unknown>>?

--- What this system is, in the words of LuaRocks. The special ones come later, and win.
const NAMES = ({
	Windows = { "windows", "win32", "mingw32", "mingw" },
	OSX = { "unix", "bsd", "macosx", "macos" },
	BSD = { "unix", "bsd", "freebsd" },
	Linux = { "unix", "linux" },
} --[[@as table<string, string[]>]])[jit.os] or { "unix" }

const SECTIONS = { "build", "dependencies", "build_dependencies", "test_dependencies", "external_dependencies", "source", "test" }

---@param into table<string, unknown>
---@param from table<string, unknown>
local function merge(into, from)
	for key, value in pairs(from) do
		const known = into[key]
		if type(value) == "table" and type(known) == "table" then
			merge(known --[[@as table<string, unknown>]], value --[[@as table<string, unknown>]])
		elseif type(value) == "table" then
			const copy = {} ---@type table<string, unknown>
			merge(copy, value --[[@as table<string, unknown>]])
			-- A module may be only a file name otherwise.
			into[key] = copy
		else
			into[key] = value
		end
	end
end

---@param spec rocked.raw.Output
return function(spec)
	const sections = spec --[[@as unknown]] --[[@as table<string, unknown>]]
	for _, name in ipairs(SECTIONS) do
		const section = sections[name]
		if type(section) == "table" then
			const own = section --[[@as lde.RockPlatforms]]
			const platforms = own.platforms
			own.platforms = nil
			for _, platform in ipairs(NAMES) do
				const changes = platforms?.[platform]
				if changes then merge(own --[[@as table<string, unknown>]], changes) end
			end
		end
	end
end
