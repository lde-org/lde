--- Tries out one rock in both ways.
const install = require("crater.install")

--- "worse" is a mistake of lde. "broken" works in neither way, so that is up to the rock, or to what is missing here.
---@alias crater.Verdict "same" | "worse" | "better" | "broken"

---@class crater.Difference
---@field what string # "install", "version", "program <name>", or the name of a module.
---@field verdict crater.Verdict
---@field lde string
---@field luarocks string

---@class crater.Report
---@field name string
---@field verdict crater.Verdict
---@field version string?
---@field modules integer # How many load with lde.
---@field tested integer
---@field differences crater.Difference[]
---@field seconds number # Of the installation with lde.
---@field luarocksSeconds number

const rock = {}

--- The part of an output that says what went wrong.
---@param result harness.Result
---@return string
local function describe(result)
	if result.isTimeout then return "took too long" end
	const text = (result.errors ~= "" and result.errors or result.output):gsub("%s+$", "")
	-- Some write bytes which are no text, and the report could not have them.
	return "exit code " .. tostring(result.code) .. ": " .. (text:sub(-1500):gsub("[\128-\255]", "?"))
end

---@param result harness.Result
---@return boolean isLoaded
---@return string answer
local function readProbe(result)
	const state, rest = result.output:match("CRATER (%u+) ([^\n]*)")
	if state then return state == "OK", ((rest or ""):gsub("[\128-\255]", "?")) end
	return false, describe(result)
end

--- Paths and addresses are different each time.
---@param text string
---@return string
local function normalize(text)
	return (text:gsub("0x%x+", "0x"):gsub("[%w%._%-/]*/crater/[%w%._%-/]*/", ""):gsub("no f[%w]+ '[^']*'", ""):gsub("no field package%.preload%['[^']*'%]", "")
		:gsub("%[string \"[^\"]*\"%]", ""):gsub("%s+", " "))
end

---@param isLde boolean
---@param isLuarocks boolean
---@return crater.Verdict
local function judge(isLde, isLuarocks)
	if isLde and isLuarocks then return "same" end
	if isLde then return "better" end
	return isLuarocks and "worse" or "broken"
end

--- Whether a module has all fields it should have. It may have more: some look which functions of a newer Lua are there.
---@param lde string
---@param luarocks string
---@return boolean
local function hasAll(lde, luarocks)
	const fields = " " .. lde .. " "
	for field in luarocks:gmatch("%S+") do
		if not fields:find(" " .. field .. " ", 1, true) then return false end
	end
	return true
end

---@param place crater.Place
---@param module string
---@return crater.Difference
local function compareModule(place, module)
	const isLde, lde = readProbe(install.lde.load(place, module))
	const isLuarocks, luarocks = readProbe(install.luarocks.load(place, module))
	local verdict = judge(isLde, isLuarocks) ---@type crater.Verdict
	-- The same module has to have the same fields, and to fail for the same reason.
	if verdict == "same" and not hasAll(lde, luarocks) then verdict = "worse" end
	const isSameReason = verdict == "broken" and normalize(lde) == normalize(luarocks)
	return { what = module, verdict = verdict, lde = isSameReason and "as with luarocks" or lde, luarocks = luarocks }
end

---@param place crater.Place
---@param name string
---@param program string
---@return crater.Difference
local function compareProgram(place, name, program)
	const lde, luarocks = install.lde.help(place, name, program), install.luarocks.help(place, name, program)
	const isLde, isLuarocks = lde.code == 0, luarocks.code == 0
	local verdict = judge(isLde, isLuarocks) ---@type crater.Verdict
	-- The texts themselves have paths, times and tables in no order.
	if verdict == "same" and lde.output == "" and luarocks.output ~= "" then verdict = "worse" end
	return { what = "program " .. program, verdict = verdict, lde = describe(lde), luarocks = describe(luarocks) }
end

---@param differences crater.Difference[]
---@return crater.Verdict
local function summarize(differences)
	const has = {} ---@type table<string, true>
	for _, difference in ipairs(differences) do has[difference.verdict] = true end
	return has.worse and "worse" or has.better and "better" or has.broken and "broken" or "same"
end

---@param place crater.Place
---@param name string
---@return crater.Report
function rock.try(place, name)
	install.create(place)
	const lde, luarocks = install.lde.install(place, name), install.luarocks.install(place, name)
	const isLde, isLuarocks = lde.code == 0, luarocks.code == 0
	const differences = {} ---@type crater.Difference[]
	const report = {
		name = name, verdict = judge(isLde, isLuarocks), modules = 0, tested = 0, differences = differences,
		seconds = lde.seconds, luarocksSeconds = luarocks.seconds,
	} ---@type crater.Report
	if not (isLde and isLuarocks) then
		differences[1] = { what = "install", verdict = report.verdict, lde = isLde and "" or describe(lde), luarocks = isLuarocks and "" or describe(luarocks) }
		return report
	end

	const described = install.describe(place, name)
	if not described then return report end
	report.version = described.version
	const version = install.getLdeVersion(place, name)
	if version and version ~= described.version then
		differences[1] = { what = "version", verdict = "worse", lde = version, luarocks = described.version }
	end
	for _, module in ipairs(described.modules) do
		const difference = compareModule(place, module)
		report.tested += 1
		if difference.verdict ~= "broken" and difference.verdict ~= "worse" then report.modules += 1 end
		if difference.verdict ~= "same" then differences[#differences + 1] = difference end
	end
	-- `lde x` runs the one which has the name of the rock, or the only one.
	for _, program in ipairs(described.programs) do
		if #described.programs == 1 or program == name then
			const difference = compareProgram(place, name, program)
			if difference.verdict ~= "same" then differences[#differences + 1] = difference end
		end
	end
	report.verdict = summarize(differences)
	return report
end

---@param report crater.Report
---@return boolean
function rock.isMistake(report) return report.verdict == "worse" end

return rock
