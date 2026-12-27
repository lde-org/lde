--- Shows a line for each rock once it is done, and below them how far everything is.
const ansi = require("ansi")
const harness = require("harness")
const tui = require("tui")

const COLORS = { same = "green", better = "green", broken = "gray", worse = "red" } ---@type table<crater.Verdict, ansi.Style>
const DRAW_SECONDS, BAR_WIDTH = 0.1, 24

---@class crater.Display
---@field private live tui.Live
---@field private isUnicode boolean
---@field private total integer
---@field private done integer
---@field private counts table<crater.Verdict, integer>
---@field private running table<string, number> # When each was begun.
---@field private startedAt number
---@field private drawnAt number
const Display = {}
Display.__index = Display

---@param total integer
function Display.new(total)
	const terminal = tui.Terminal.new("stdout")
	return setmetatable({
		live = tui.Live.new(terminal), isUnicode = terminal:isUnicode(), total = total, done = 0,
		counts = { same = 0, better = 0, broken = 0, worse = 0 }, running = {}, startedAt = harness.now(), drawnAt = -math.huge,
	}, Display)
end

---@private
---@return string
function Display:describeCounts()
	const counts = self.counts
	return ("%s the same, %s better, %s work in neither way, %s worse"):format(ansi.colorize("green", tostring(counts.same)),
		ansi.colorize("green", tostring(counts.better)), ansi.colorize("gray", tostring(counts.broken)),
		ansi.colorize(counts.worse > 0 and "red" or "green", tostring(counts.worse)))
end

---@param seconds number
---@return string
const describeTime = seconds -> ("%d:%02d"):format(math.floor(seconds / 60), math.floor(seconds % 60))

--- Draws the lines at the bottom. Without a terminal there are none.
function Display:tick()
	const now = harness.now()
	if now - self.drawnAt < DRAW_SECONDS then return end
	self.drawnAt = now
	const names = {} ---@type string[]
	const running = self.running
	for name in pairs(running) do names[#names + 1] = name end
	-- What takes the longest comes first, as the line is cut at the edge.
	table.sort(names, function(left, right) return (running[left] or 0) < (running[right] or 0) end)
	for index, name in ipairs(names) do names[index] = ("%s %ds"):format(name, math.floor(now - (self.running[name] or now))) end
	self.live:draw({
		"",
		("%s %d/%d  %s  %s"):format(tui.Progress.bar(self.done / self.total, BAR_WIDTH, self.isUnicode), self.done, self.total,
			describeTime(now - self.startedAt), self:describeCounts()),
		ansi.colorize("gray", table.concat(names, ", ")),
	})
end

---@param name string
function Display:begin(name) self.running[name] = harness.now() end

---@param report crater.Report
function Display:finish(report)
	self.running[report.name] = nil
	self.done += 1
	self.counts[report.verdict] = (self.counts[report.verdict] or 0) + 1
	self.live:clear()
	const line = ("%4d/%d  %-7s %s %s  %d/%d modules  %.1f s"):format(self.done, self.total, report.verdict, report.name,
		report.version or "", report.modules, report.tested, report.seconds)
	print(ansi.colorize(COLORS[report.verdict] or "white", line))
	local count = 0
	for _, difference in ipairs(report.differences) do
		if difference.verdict ~= "worse" then continue end
		count += 1
		-- One reason breaks many modules.
		if count > 1 then continue end
		print("        " .. difference.what)
		print("          lde:      " .. difference.lde:gsub("%s+", " "):sub(-300))
		print("          luarocks: " .. (difference.luarocks == "" and "works" or difference.luarocks:gsub("%s+", " "):sub(-100)))
	end
	if count > 1 then print(("        and %d more"):format(count - 1)) end
	self.drawnAt = -math.huge
end

--- Takes the lines at the bottom away, and says how it went.
---@return boolean isFine
function Display:close()
	self.live:clear()
	print(("\n%s, in %s"):format(self:describeCounts(), describeTime(harness.now() - self.startedAt)))
	return self.counts.worse == 0
end

return Display
