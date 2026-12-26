const test = require("lde-test")

const fs   = require("fs")
const env  = require("env")
const path = require("path")

const lde = require("lde-core")
const fg  = require("lde-core.flamegraph")

local tmpBase = path.join(env.tmpdir(), "lde-profile-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

-- ── flamegraph.buildTree ──────────────────────────────────────────────────────

test.it("buildTree: single stack produces root with one child", function()
	local root = fg.buildTree({ ["a"] = 5 }, "root")
	test.equal(root.n, "root")
	test.equal(root.v, 5)
	test.equal(#root.c, 1)
	test.equal(root.c[1].n, "a")
	test.equal(root.c[1].v, 5)
end)

test.it("buildTree: root value is the sum of all stack counts", function()
	local root = fg.buildTree({ ["a"] = 3, ["b"] = 7, ["a;b"] = 2 }, "root")
	test.equal(root.v, 12)
end)

test.it("buildTree: stacks with a shared prefix merge into the same parent", function()
	-- Both stacks go through "outer" before diverging
	local root = fg.buildTree({ ["outer;left"] = 4, ["outer;right"] = 6 }, "root")
	test.equal(#root.c, 1)
	local outer = root.c[1]
	test.equal(outer.n, "outer")
	test.equal(outer.v, 10)
	test.equal(#outer.c, 2)
	-- children may be in any order
	const names = {}
	for _, c in ipairs(outer.c) do names[c.n] = c.v end
	test.equal(names["left"],  4)
	test.equal(names["right"], 6)
end)

test.it("buildTree: deep stack produces correctly nested children", function()
	local root = fg.buildTree({ ["a;b;c;d"] = 1 }, "root")
	local node = root.c[1] -- a
	test.equal(node.n, "a")
	node = node.c[1] -- b
	test.equal(node.n, "b")
	node = node.c[1] -- c
	test.equal(node.n, "c")
	node = node.c[1] -- d
	test.equal(node.n, "d")
	test.equal(#node.c, 0)
end)

test.it("buildTree: same frame appearing in multiple stacks accumulates count", function()
	local root = fg.buildTree({ ["outer;inner"] = 3, ["outer"] = 2 }, "root")
	local outer = root.c[1]
	test.equal(outer.n, "outer")
	test.equal(outer.v, 5) -- 3 + 2
	test.equal(#outer.c, 1)
	test.equal(outer.c[1].v, 3) -- only the deeper stack contributed
end)

test.it("buildTree: uses 'root' as default root name", function()
	local root = fg.buildTree({ ["x"] = 1 })
	test.equal(root.n, "root")
end)

-- ── flamegraph.write ──────────────────────────────────────────────────────────

test.it("write: returns error for empty stacks", function()
	local ok, err = fg.write({}, 0, 10, path.join(tmpBase, "empty.html"))
	test.falsy(ok)
	test.truthy(err) ---@cast err -nil
	test.includes(err, "no stack data")
end)

test.it("write: creates an HTML file for non-empty stacks", function()
	local outPath = path.join(tmpBase, "basic.html")
	local ok, err = fg.write({ ["fn_a;fn_b"] = 5 }, 5, 10, outPath, "test")
	test.truthy(ok)
	test.falsy(err)
	test.truthy(fs.exists(outPath))
end)

test.it("write: output contains no unsubstituted template placeholders", function()
	local outPath = path.join(tmpBase, "placeholders.html")
	fg.write({ ["fn_a"] = 3 }, 3, 10, outPath, "my profile")
	local html = fs.read(outPath) ---@cast html -nil
	test.falsy(html:find("__DATA__",   1, true))
	test.falsy(html:find("__TITLE__",  1, true))
	test.falsy(html:find("__MS__",     1, true))
end)

test.it("write: output is valid HTML with embedded JSON data", function()
	local outPath = path.join(tmpBase, "valid.html")
	fg.write({ ["outer;inner"] = 7 }, 7, 10, outPath)
	local html = fs.read(outPath) ---@cast html -nil
	test.truthy(html:find("<!DOCTYPE html>", 1, true))
	test.truthy(html:find("var D={",         1, true))
	test.truthy(html:find("var D=.*MS=10",   1, false)) -- MS substituted
end)

test.it("write: title appears in the HTML output", function()
	local outPath = path.join(tmpBase, "titled.html")
	fg.write({ ["x"] = 1 }, 1, 10, outPath, "My Cool Script")
	local html = fs.read(outPath) ---@cast html -nil
	test.truthy(html:find("My Cool Script", 1, true))
end)

test.it("write: JSON data contains the expected root node name", function()
	local outPath = path.join(tmpBase, "rootname.html")
	fg.write({ ["bench;inner"] = 4 }, 4, 10, outPath, "myscript")
	local html = fs.read(outPath) ---@cast html -nil
	-- root is named after the title; "bench" and "inner" should be child nodes
	test.truthy(html:find('"n":"myscript"', 1, true))
	test.truthy(html:find('"n":"bench"',    1, true))
	test.truthy(html:find('"n":"inner"',    1, true))
end)

test.it("write: handles percent signs in node names without corrupting output", function()
	-- A % in a function name or path must not break Lua gsub replacement strings
	local outPath = path.join(tmpBase, "percent.html")
	local ok = fg.write({ ["fn_50%_done"] = 2 }, 2, 10, outPath)
	test.truthy(ok)
	local html = fs.read(outPath) ---@cast html -nil
	test.truthy(html:find("fn_50", 1, true))
	test.falsy(html:find("__DATA__", 1, true))
end)

-- ── runtime: profile option ───────────────────────────────────────────────────

test.it("executeFile with profile=true succeeds and returns ok", function()
	local scriptPath = path.join(tmpBase, "prof.lua")
	fs.write(scriptPath, [[
		local s = 0
		for i = 1, 500000 do s = s + i end
		return s
	]])
	local ok, _ = lde.runtime.executeFile(scriptPath, { profile = true })
	test.truthy(ok)
end)

test.it("executeString with profile=true succeeds", function()
	local ok, _ = lde.runtime.executeString([[
		local s = 0
		for i = 1, 300000 do s = s + i end
	]], { profile = true })
	test.truthy(ok)
end)

-- ── runtime: flamegraph option ────────────────────────────────────────────────

test.it("executeFile with flamegraph path writes an HTML file", function()
	local scriptPath = path.join(tmpBase, "fg_script.lua")
	local outPath    = path.join(tmpBase, "fg_out.html")
	fs.write(scriptPath, [[
		local s = 0
		for i = 1, 1000000 do s = s + i end
		return s
	]])
	local ok, _ = lde.runtime.executeFile(scriptPath, { flamegraph = outPath })
	test.truthy(ok)
	-- File may or may not exist if no samples were collected (fast machine / CI);
	-- if it does exist it must be valid HTML with no placeholders.
	if fs.exists(outPath) then
		local html = fs.read(outPath) ---@cast html -nil
		test.truthy(html:find("<!DOCTYPE html>", 1, true))
		test.falsy(html:find("__DATA__",  1, true))
		test.falsy(html:find("__MS__",    1, true))
		test.falsy(html:find("__TITLE__", 1, true))
	end
end)

test.it("executeFile with profile=true and flamegraph path both work together", function()
	local scriptPath = path.join(tmpBase, "both_script.lua")
	local outPath    = path.join(tmpBase, "both_out.html")
	fs.write(scriptPath, [[
		local s = 0
		for i = 1, 1000000 do s = s + i end
		return s
	]])
	local ok = lde.runtime.executeFile(scriptPath, {
		profile   = true,
		flamegraph = outPath,
	})
	test.truthy(ok)
end)

test.it("executeFile with profileJson writes decodable profile data", function()
	local scriptPath = path.join(tmpBase, "json_script.lua")
	local outPath    = path.join(tmpBase, "json_out.json")
	fs.write(scriptPath, [[
		local function work(n)
			local s = 0
			for i = 1, n do s = s + i end
			return s
		end
		-- Long enough that the 1 ms sampling timer is guaranteed to tick even while
		-- the suite runs test files in parallel: a script that finishes before the
		-- first tick collects no samples at all.
		for i = 1, 200 do work(1000000) end
	]])

	local ok = lde.runtime.executeFile(scriptPath, { profileJson = outPath })
	test.truthy(ok)
	test.truthy(fs.exists(outPath), "profile JSON not written")

	const json = require("json")
	const raw = fs.read(outPath) ---@cast raw -nil
	local data = json.decode(raw) ---@cast data table
	test.truthy(data, "profile JSON must decode")
	test.equal(data.version, 1)
	test.equal(data.intervalMs, 1)
	test.truthy(data.total > 0, "expected samples, got total=" .. tostring(data.total))
	test.equal(data.totalMs, data.total)
	test.truthy(type(data.vmstates) == "table" and next(data.vmstates) ~= nil)
	test.truthy(type(data.stacks) == "table" and next(data.stacks) ~= nil)
	local work
	for _, h in ipairs(data.hotspots) do
		if h.label == "work" then work = h end
	end
	test.truthy(work, "expected a 'work' hotspot")
	test.truthy(work.count > 0)
	test.truthy(work.loc:match(":%d+$"), "expected the hotspot keyed by module:line")
end)

test.it("executeFile with memprof records retained memory and allocation sites", function()
	local scriptPath = path.join(tmpBase, "mem_script.lua")
	local outPath    = path.join(tmpBase, "mem_out.json")
	fs.write(scriptPath, [[
		-- Unique strings so they cannot be interned into one shared object.
		local keep = {}
		for i = 1, 2000 do keep[i] = string.rep("x", 1024) .. i end
		_G.memprof_keep = keep

		-- ffi.new is GC memory too; it must be part of the retained figure.
		local ffi = require("ffi")
		_G.memprof_cdata = ffi.new("char[?]", 1024 * 1024)

		local function work(n)
			local s = 0
			for i = 1, n do s = s + i end
			return s
		end
		for i = 1, 200 do work(500000) end
	]])

	local ok = lde.runtime.executeFile(scriptPath, {
		memprof = true,
		profileJson = outPath,
	})
	test.truthy(ok)
	test.truthy(fs.exists(outPath), "profile JSON not written")

	const json = require("json")
	const raw = fs.read(outPath) ---@cast raw -nil
	local data = json.decode(raw) ---@cast data table<string, any>
	local mem = data.memory --[[@as lde.MemoryProfile]]
	test.truthy(mem, "memory section missing from profile JSON")
	test.equal(mem.intervalMs, 1)
	local retained = assert(mem.retained, "retained bytes missing from profile JSON")
	local final = assert(mem.final, "final bytes missing from profile JSON")
	test.truthy(retained > 2000000,
		"expected the retained strings + ffi.new cdata to survive, got " .. tostring(retained))
	test.truthy(mem.peak >= retained)
	test.truthy(final >= mem.baseline)
	test.truthy(type(mem.stacks) == "table")
end)

---@param name string
---@param source string
local function runMemprof(name, source)
	local scriptPath = path.join(tmpBase, name .. ".lua")
	local outPath    = path.join(tmpBase, name .. ".json")
	fs.write(scriptPath, source)
	local ok = lde.runtime.executeFile(scriptPath, { memprof = true, profileJson = outPath })
	test.truthy(ok)
	const content = fs.read(outPath) ---@cast content -nil
	const data = require("json").decode(content) ---@cast data table<string, any>
	const mem = data.memory --[[@as lde.MemoryProfile]]
	return assert(mem.snapshots, "memory.snapshots missing"), assert(mem.leaks, "memory.leaks missing")
end

test.it("memprof reports a growing main-chunk local as a leak suspect", function()
	-- The store is only reachable from a local of the entry chunk, so it is gone by exit:
	-- only snapshots taken while the chunk runs can see it.
	const snapshots, leaks = runMemprof("mem_leak", [[
		local store = {}
		local function work(n)
			local s = 0
			for i = 1, n do s = s + i end
			return s
		end
		-- Runs for a fixed CPU time, not a fixed count: snapshots are due at 10, 20, 40...
		-- profiled ms, and a fast runner finished a fixed count before the second one. A
		-- virtual machine's profiler timer can deliver samples late and coarsely, so the run
		-- spans enough due points (up to 640 ms) that two of them land whatever the timer does.
		local round, stopAt = 0, os.clock() + 1.0
		while os.clock() < stopAt do
			round = round + 1
			store[#store + 1] = string.rep("x", 1024) .. round
			work(1000000)
		end
	]])
	test.truthy(#snapshots >= 2, "expected automatic heap snapshots during the run")
	const leak = leaks[1]
	test.truthy(leak, "no leak suspect reported")
	test.equal(leak.path, "mem_leak.lua:local store")
	test.truthy(leak.items > 0, "expected the store's element count to grow")
end)

test.it("memprof compares labeled snapshots and names the upvalue that holds the leak", function()
	const snapshots, leaks = runMemprof("mem_labeled", [[
		local memprof = require("lde.memprof")
		local cache = (function()
			local entries = {}
			return { put = function(k, v) entries[k] = v end }
		end)()
		for round = 1, 4 do
			memprof.snapshot("round " .. round)
			for i = 1, 500 do cache.put(round * 1000 + i, string.rep("y", 256) .. round .. ":" .. i) end
		end
	]])
	test.equal(#snapshots, 4)
	test.equal(snapshots[1].label, "round 1")
	const leak = leaks[1]
	test.truthy(leak, "no leak suspect reported")
	test.equal(leak.path, "mem_labeled.lua:local cache.put<upvalue entries>")
	test.equal(leak.items, 1500)
end)

test.it("memprof does not report churn that is released between snapshots", function()
	const snapshots, leaks = runMemprof("mem_churn", [[
		local memprof = require("lde.memprof")
		local current = {}
		for round = 1, 4 do
			current = {}
			for i = 1, 2000 do current[i] = string.rep("z", 256) .. i end
			memprof.snapshot("round " .. round)
		end
	]])
	test.equal(#snapshots, 4)
	test.equal(#leaks, 0, "a replaced table must not look like a leak")
end)

---@param name string
---@param source string
local function memoryProfile(name, source)
	local scriptPath = path.join(tmpBase, name .. ".lua")
	local outPath    = path.join(tmpBase, name .. ".json")
	fs.write(scriptPath, source)
	test.truthy(lde.runtime.executeFile(scriptPath, { memprof = true, profileJson = outPath }))
	const content = fs.read(outPath) ---@cast content -nil
	const data = require("json").decode(content) ---@cast data table<string, any>
	return data.memory --[[@as lde.MemoryProfile]]
end

test.it("memprof charges allocations to the function and line that ran", function()
	local mem = memoryProfile("mem_sites", [[
		local keep = {}
		local function grow(n)
			for i = 1, n do keep[#keep + 1] = { i } end
		end
		-- Long enough that a timer delivering late and coarsely (Windows on ARM) still lands
		-- samples outside the GC: a run of a few of them can be all GC and name no stack.
		local stopAt = os.clock() + 0.6
		while os.clock() < stopAt do
			keep = {}
			for _ = 1, 100 do grow(2000) end
		end
	]])
	local growBytes = 0
	for stack, bytes in pairs(mem.stacks) do
		if stack:find("^grow@.-mem_sites%.lua:%d+") then growBytes += bytes end
	end
	test.truthy(growBytes > mem.allocated / 2,
		"expected most growth at grow@mem_sites.lua:<line>, got " .. growBytes .. " of " .. mem.allocated)
end)

test.it("memprof charges growth sampled before any stack to the first one seen", function()
	const Memory = require("lde-core.memprof")
	const state = require("lua-sys").new()
	const mem = Memory.new(state, 1)
	local bytes = 1000
	---@diagnostic disable-next-line: assign-type-mismatch
	mem.state = { memory = function() return bytes end } --[[@as lua.State]]
	-- The first samples land inside the GC, where there is no stack to read.
	bytes = 5000
	mem:account(1, nil)
	bytes = 8000
	mem:account(2, nil)
	bytes = 9000
	mem:account(3, "grow@a.lua:1")
	bytes = 9500
	mem:account(4, "other@a.lua:9")
	state:close()
	test.equal(mem.stacks["(no Lua frame)"], nil)
	test.equal(mem.stacks["grow@a.lua:1"], 9000)
	test.equal(mem.stacks["other@a.lua:9"], 500)
	test.equal(mem.allocated, 9500)
	local sites = 0
	for _, bucket in ipairs(mem.timeline) do
		test.equal(bucket.sites["(no Lua frame)"], nil)
		for _, grown in pairs(bucket.sites) do sites += grown end
	end
	test.equal(sites, 9500, "the timeline's sites keep the total")
end)

test.it("memprof shortens Windows and POSIX locations the same way", function()
	const report = require("lde-core.memprof.report")
	test.equal(report.relativize([[C:\work\app\target\app\main.lua:3]], [[C:\work\app]]), "main.lua:3")
	test.equal(report.relativize([[C:\work\app\target\app\main.lua:3]], "C:/work/app"), "main.lua:3",
		"the cwd can come with forward slashes while LuaJIT reports backslashes")
	test.equal(report.relativize("/work/app/target/app/main.lua:3", "/work/app"), "main.lua:3")
	test.equal(report.relativize("/work/application/main.lua:3", "/work/app"), "/work/application/main.lua:3",
		"a sibling directory that shares the cwd's prefix is not inside it")
end)

test.it("memprof timeline keeps its bucket count bounded and its totals exact", function()
	const Memory = require("lde-core.memprof")
	const state = require("lua-sys").new()
	const mem = Memory.new(state, 1)
	local allocated = 0
	for ms = 0, 2999 do
		allocated += ms % 7
		mem:record(ms, 1000 + ms, ms % 7, ms % 2 == 0 and "a" or "b")
	end
	state:close()
	test.truthy(#mem.timeline <= 400, "got " .. #mem.timeline .. " buckets")
	test.equal(mem.bucketMs, 8, "3000ms at 1ms needs three halvings to fit 400 buckets")
	local sum = 0
	for i, bucket in ipairs(mem.timeline) do
		sum += bucket.allocated
		test.equal(bucket.atMs, (i - 1) * mem.bucketMs)
	end
	test.equal(sum, allocated)
	test.equal(mem.timeline[#mem.timeline].bytes, 1000 + 2999, "a bucket keeps the heap size of its last sample")
end)

test.it("executeFile with flamegraph: no crash when script errors", function()
	local scriptPath = path.join(tmpBase, "fg_error.lua")
	local outPath    = path.join(tmpBase, "fg_error_out.html")
	fs.write(scriptPath, [[
		local s = 0
		for i = 1, 200000 do s = s + i end
		error("intentional error after work")
	]])
	local ok, err = lde.runtime.executeFile(scriptPath, { flamegraph = outPath })
	test.falsy(ok)      -- script errored
	test.truthy(err)    -- error message is propagated
	-- profiler must have been stopped cleanly (no crash, no hang)
end)

test.it("profiling stays silent while quiet, but still writes artifacts", function()
	-- The test runner sets lde.isQuiet, so executeFile's profile report and
	-- status lines must not leak into the suite's output ("Profile: no
	-- samples collected", "Flamegraph error: ...", ...). The requested
	-- artifacts must still be written.
	test.truthy(lde.isQuiet, "this suite must run with lde.isQuiet set")

	local scriptPath = path.join(tmpBase, "silent.lua")
	local htmlPath   = path.join(tmpBase, "silent_out.html")
	local jsonPath   = path.join(tmpBase, "silent_out.json")
	fs.write(scriptPath, [[
		local function work(n)
			local s = 0
			for i = 1, n do s = s + i end
			return s
		end
		for i = 1, 20 do work(1000000) end
	]])

	-- Capture everything the profiling paths print (printProfileReport uses
	-- io.write, ansi.printf uses print) while the call runs.
	local captured = {}
	local origPrint, origWrite = print, io.write
	print = function(...)
		captured[#captured + 1] = table.concat({ ... }, "\t")
	end
	io.write = function(...)
		captured[#captured + 1] = table.concat({ ... }, "")
	end

	local ok = lde.runtime.executeFile(scriptPath, {
		profile     = true,
		flamegraph  = htmlPath,
		profileJson = jsonPath,
	})
	test.truthy(ok, "executeFile with profiling must succeed")

	print, io.write = origPrint, origWrite

	const text = table.concat(captured, "\n")
	test.falsy(text:find("Profile", 1, true), "profile report must not print while quiet")
	test.falsy(text:find("Flamegraph", 1, true), "flamegraph status must not print while quiet")
	test.falsy(text:find("Profile JSON", 1, true), "profile JSON status must not print while quiet")
	-- Artifacts still written (may be absent on a machine too fast to sample,
	-- same tolerance as the dedicated flamegraph test).
	test.truthy(fs.exists(jsonPath), "profile JSON must still be written")
	if fs.exists(htmlPath) then
		local html = fs.read(htmlPath) ---@cast html -nil
		test.truthy(html:find("<!DOCTYPE html>", 1, true))
	end
end)

test.it("a profile lists the outermost function first", function()
	const file = path.join(env.tmpdir(), "lde-profile-order.lua")
	const out = path.join(env.tmpdir(), "lde-profile-order.json")
	fs.write(file, [[
local function innerLeaf(n) local s = 0 for i = 1, n do s = s + math.sin(i) end return s end
local function outerCaller() local s = 0 for _ = 1, 60 do s = s + innerLeaf(200000) end return s end
return outerCaller()
]])
	const wasQuiet = lde.isQuiet
	lde.isQuiet = true
	const ok, err = lde.runtime.executeFile(file, { profileJson = out })
	lde.isQuiet = wasQuiet
	test.truthy(ok, tostring(err))
	const profile = require("json").decode(assert(fs.read(out)))
	-- The main chunk ends in a call, so its place is taken by the function it calls, which goes by the file.
	test.truthy(profile.stacks["lde-profile-order.lua;innerLeaf"], "the caller comes before the callee")
	fs.delete(file)
	fs.delete(out)
end)

test.it("a flamegraph shows names with angle brackets as text", function()
	const out = path.join(env.tmpdir(), "lde-flame-escape.html")
	test.truthy(fg.write({ ["<b>evil</b>;leaf"] = 3 }, 3, 1, out, "<i>100%1</i>"))
	const html = assert(fs.read(out))
	test.includes(html, "<title>Flamegraph · &lt;i&gt;100%1&lt;/i&gt;</title>")
	test.includes(html, "escapeHTML(n.n)")
	fs.delete(out)
end)
