--- The page which `--timings` writes: when each part of a command ran, and how long.

const KIND_COLORS = { build = "#4c9be8", download = "#e8764c", bundle = "#b44ce8", compile = "#e84c6b" } ---@type table<string, string>
const OTHER_COLOR = "#8b94a3"

--- Seconds between two marks of the axis.
const STEPS = { 0.05, 0.1, 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1200, 1800, 3600 }

const PAGE = [==[<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{{title}}</title>
<style>
*{box-sizing:border-box;margin:0;padding:0}
body{background:#0f1115;color:#d5dae3;font:13px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Helvetica,Arial,sans-serif;padding:28px 36px 64px}
h1{font-size:19px;font-weight:600;color:#f2f5fa}
.sub{color:#7d8590;font-size:12px;margin-top:5px}
.cards{display:flex;gap:12px;flex-wrap:wrap;margin:22px 0 8px}
.card{background:#161a22;border:1px solid #242b38;border-radius:8px;padding:12px 18px;min-width:120px}
.card .v{font-size:20px;font-weight:600;color:#f2f5fa;font-variant-numeric:tabular-nums}
.card .k{font-size:11px;color:#8b94a3;text-transform:uppercase;letter-spacing:.07em;margin-top:3px}
h2{font-size:12px;font-weight:600;color:#aeb6c2;text-transform:uppercase;letter-spacing:.09em;margin:30px 0 10px}
table{border-collapse:collapse;width:100%;max-width:860px}
th,td{text-align:left;padding:7px 10px;border-bottom:1px solid #1d2430;font-variant-numeric:tabular-nums}
th{color:#8b94a3;font-size:11px;text-transform:uppercase;letter-spacing:.06em;font-weight:600}
td.num,th.num{text-align:right}
.badge{display:inline-block;padding:1px 8px;border-radius:10px;font-size:11px;color:#0f1115;font-weight:600}
.chart{background:#101319;border:1px solid #1d2430;border-radius:8px;padding:16px 18px;overflow-x:auto}
.axis{display:flex;margin-bottom:6px}
.axis .gutter{flex:none;width:230px}
.axis .track{position:relative;flex:1;height:18px;border-bottom:1px solid #242b38}
.axis .track span{position:absolute;font-size:10px;color:#6b7484;transform:translateX(-50%);top:2px}
.row{display:flex;align-items:center;margin:3px 0}
.row .rname{flex:none;width:220px;padding-right:10px;font-size:11px;color:#aeb6c2;text-align:right;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.row .track{position:relative;flex:1;height:22px}
.bar{position:absolute;top:0;height:22px;border-radius:3px;min-width:2px;cursor:default;box-shadow:inset 0 0 0 1px #0006}
.bar:hover{filter:brightness(1.3)}
.bar span{position:absolute;left:6px;top:4px;font-size:11px;color:#fff;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:calc(100% - 12px);text-shadow:0 1px 2px #000a}
.legend{display:flex;gap:18px;flex-wrap:wrap;margin-top:12px;font-size:11px;color:#8b94a3}
.legend i{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:5px;vertical-align:-1px}
</style>
</head>
<body>
<h1>{{title}}</h1>
<div class="sub">{{subtitle}}</div>
<div class="cards">{{cards}}</div>
<h2>Longest tasks</h2>
<table><tr><th>#</th><th>Name</th><th>Kind</th><th class="num">Start</th><th class="num">Duration</th></tr>{{table}}</table>
<h2>Timeline ({{lanes}} parallel lane(s))</h2>
<div class="chart"><div class="axis"><div class="gutter"></div><div class="track">{{axis}}</div></div>{{chart}}</div>
<div class="legend">{{legend}}</div>
</body>
</html>]==]

const CARD = '<div class="card"><div class="v">{{value}}</div><div class="k">{{label}}</div></div>'
const TABLE_ROW = '<tr><td>{{rank}}</td><td>{{name}}</td><td><span class="badge" style="background:{{color}}">{{kind}}</span></td>'
	.. '<td class="num">{{start}}</td><td class="num">{{duration}}</td></tr>'
const TICK = '<span style="left:{{left}}%">{{label}}</span>'
const BAR = '<div class="row"><div class="rname" title="{{name}} · {{duration}}">{{name}}</div><div class="track">'
	.. '<div class="bar" style="left:{{left}}%;width:{{width}}%;background:{{color}}" title="{{name}} · {{duration}}">'
	.. "<span>{{name}}</span></div></div></div>"
const LEGEND = '<span><i style="background:{{color}}"></i>{{kind}} × {{count}} ({{time}})</span>'

---@param text string
---@return string
local function escape(text)
	return (text:gsub("[&<>\"]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }))
end

---@param template string
---@param values table<string, string | number>
---@return string
local function fill(template, values)
	return (template:gsub("{{(%w+)}}", |name| -> tostring(values[name])))
end

---@param seconds number
---@return string
local function formatDuration(seconds)
	if seconds < 0.001 then return "<1ms" end
	if seconds < 1 then return ("%.0fms"):format(seconds * 1000) end
	if seconds < 60 then return ("%.2fs"):format(seconds) end
	return ("%dm%04.1fs"):format(math.floor(seconds / 60), seconds % 60)
end

---@param kind string
---@return string
local function getColor(kind)
	return KIND_COLORS[kind] or OTHER_COLOR
end

---@param report timings.Report
---@param longest timings.FinishedUnit?
---@return string
local function renderCards(report, longest)
	const cards = {
		fill(CARD, { value = escape(formatDuration(report.totalTime)), label = "Total time" }),
		fill(CARD, { value = report.maxParallelism, label = "Max parallelism" }),
		fill(CARD, { value = report.summary.units, label = "Units" }),
	}
	if longest then
		cards[#cards + 1] = fill(CARD, { value = escape(formatDuration(longest.duration)), label = "Longest task" })
	end
	return table.concat(cards)
end

---@param byDuration timings.FinishedUnit[]
---@return string
local function renderTable(byDuration)
	const rows = {} ---@type string[]
	for rank, unit in ipairs(byDuration) do
		rows[rank] = fill(TABLE_ROW, {
			rank = rank, name = escape(unit.name), color = getColor(unit.kind), kind = escape(unit.kind),
			start = escape(formatDuration(unit.start)), duration = escape(formatDuration(unit.duration)),
		})
	end
	return table.concat(rows)
end

---@param total number
---@return string
local function renderAxis(total)
	local step = math.ceil(total / 36000) * 3600
	for index = #STEPS, 1, -1 do
		if STEPS[index] >= total / 10 then step = STEPS[index] end
	end
	const ticks = {} ---@type string[]
	for time = 0, total, step do
		ticks[#ticks + 1] = fill(TICK, { left = time / total * 100, label = escape(formatDuration(time)) })
	end
	ticks[#ticks + 1] = fill(TICK, { left = 100, label = escape(formatDuration(total)) })
	return table.concat(ticks)
end

---@param units timings.FinishedUnit[]
---@param total number
---@return string
local function renderChart(units, total)
	const bars = {} ---@type string[]
	for index, unit in ipairs(units) do
		bars[index] = fill(BAR, {
			name = escape(unit.name), duration = escape(formatDuration(unit.duration)), color = getColor(unit.kind),
			left = unit.start / total * 100, width = unit.duration / total * 100,
		})
	end
	return table.concat(bars)
end

---@param report timings.Report
---@return string
local function renderLegend(report)
	const entries = {} ---@type string[]
	for kind, sum in pairs(report.summary.byKind) do
		entries[#entries + 1] = fill(LEGEND, {
			color = getColor(kind), kind = escape(kind), count = sum.count, time = escape(formatDuration(sum.time)),
		})
	end
	table.sort(entries)
	return table.concat(entries)
end

---@param report timings.Report
---@return string html
local function renderReport(report)
	const byDuration = {} ---@type timings.FinishedUnit[]
	for index, unit in ipairs(report.units) do byDuration[index] = unit end
	table.sort(byDuration, |a, b| -> a.duration > b.duration)
	const total = math.max(report.totalTime, 0.001)

	const about = { "Generated " .. report.startedAt }
	if report.command then about[#about + 1] = "command: lde " .. report.command end
	if report.ldeVersion then about[#about + 1] = "lde " .. report.ldeVersion end

	return fill(PAGE, {
		title = escape("lde timings · " .. (report.package or "")),
		subtitle = escape(table.concat(about, " · ")),
		cards = renderCards(report, byDuration[1]),
		table = renderTable(byDuration),
		lanes = report.maxParallelism,
		axis = renderAxis(total),
		chart = renderChart(report.units, total),
		legend = renderLegend(report),
	})
end

return renderReport
