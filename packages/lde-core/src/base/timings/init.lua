--- Measures how long each part of a command takes, for --timings. Without that option nothing is recorded.
const fs = require("fs")

const json = require("lde-core.base.json")
const progress = require("lde-core.base.progress")

---@alias timings.About { command: string?, package: string?, version: string? }

---@class timings.Unit
---@field name string
---@field kind string # "build", "download", "bundle" or "compile"
---@field start number # Seconds since `begin`.
---@field end number?

---@class timings.Handle
---@field unit timings.Unit

---@class timings.FinishedUnit
---@field name string
---@field kind string
---@field start number
---@field end number
---@field duration number

---@class timings.Report
---@field version integer # Of this format.
---@field ldeVersion string?
---@field command string?
---@field package string?
---@field startedAt string
---@field totalTime number
---@field maxParallelism integer
---@field units timings.FinishedUnit[]
---@field summary { units: integer, byKind: table<string, { count: integer, time: number }> }

local units ---@type timings.Unit[]? # nil if nothing is recorded.
local startedAt = 0
local about = {} ---@type timings.About

const timings = {}

---@param options timings.About?
function timings.begin(options)
	units, startedAt, about = {}, progress.now(), options or {}
end

---@return boolean
function timings.active()
	return units ~= nil
end

function timings.reset()
	units = nil
end

---@param name string
---@param kind string
---@return timings.Handle?
function timings.start(name, kind)
	if not units then return nil end
	const unit = { name = name, kind = kind, start = progress.now() - startedAt } ---@type timings.Unit
	units[#units + 1] = unit
	return { unit = unit }
end

---@param handle timings.Handle?
function timings.finish(handle)
	if handle and not handle.unit["end"] then handle.unit["end"] = progress.now() - startedAt end
end

--- How many of them ran at the same time, at most.
---@param finished timings.FinishedUnit[]
---@return integer
local function getMaxParallelism(finished)
	const events = {} ---@type { time: number, change: integer }[]
	for _, unit in ipairs(finished) do
		events[#events + 1] = { time = unit.start, change = 1 }
		events[#events + 1] = { time = unit["end"], change = -1 }
	end
	table.sort(events, function(a, b)
		if a.time ~= b.time then return a.time < b.time end
		return a.change > b.change
	end)
	local current, highest = 0, 0
	for _, event in ipairs(events) do
		current += event.change
		highest = math.max(highest, current)
	end
	return highest
end

---@return timings.Report
function timings.data()
	const finished = {} ---@type timings.FinishedUnit[]
	const byKind = {} ---@type table<string, { count: integer, time: number }>
	for _, unit in ipairs(units or {}) do
		const stop = unit["end"]
		if stop then
			const duration = stop - unit.start
			finished[#finished + 1] = {
				name = unit.name, kind = unit.kind, start = unit.start, ["end"] = stop, duration = duration,
			}
			const sum = byKind[unit.kind] or { count = 0, time = 0 }
			sum.count += 1
			sum.time += duration
			byKind[unit.kind] = sum
		end
	end
	table.sort(finished, |a, b| -> a.start < b.start)
	return {
		version = 1,
		ldeVersion = about.version,
		command = about.command,
		package = about.package,
		startedAt = os.date("!%Y-%m-%dT%H:%M:%SZ") --[[@as string]],
		totalTime = units and progress.now() - startedAt or 0,
		maxParallelism = getMaxParallelism(finished),
		units = finished,
		summary = { units = #finished, byKind = byKind },
	}
end

---@param file string
---@param render fun(report: timings.Report): string
---@return boolean? isWritten
---@return string? err
local function write(file, render)
	if not units then return nil, "no timings collected" end
	if not fs.write(file, render(timings.data())) then return nil, "failed to write " .. file end
	return true
end

---@param file string
---@return boolean? isWritten
---@return string? err
function timings.writeJSON(file)
	return write(file, json.encode)
end

---@param file string
---@return boolean? isWritten
---@return string? err
function timings.writeHTML(file)
	return write(file, require("lde-core.base.timings.report"))
end

return timings
