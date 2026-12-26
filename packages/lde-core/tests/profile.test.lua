const test = require("lde-test")

const fs   = require("fs")
const env  = require("env")
const path = require("path")

const lde = require("tests.lib.legacy")
const runtime = require("lde-core.run.runtime")

local tmpBase = path.join(env.tmpdir(), "lde-profile-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

test.it("a program that is not profiled loads none of it", function()
	test.truthy(runtime.executeString("return 1"))
	test.equal(package.loaded["lde-core.run.profiling"], nil)
	test.equal(package.loaded["luaprof"], nil)
end)

test.it("executeFile with profiling.cpu succeeds and returns ok", function()
	local scriptPath = path.join(tmpBase, "prof.lua")
	fs.write(scriptPath, [[
		local s = 0
		for i = 1, 500000 do s = s + i end
		return s
	]])
	local ok, _ = runtime.executeFile(scriptPath, { profiling = { cpu = true } })
	test.truthy(ok)
end)

test.it("executeString with profiling.cpu succeeds", function()
	local ok, _ = runtime.executeString([[
		local s = 0
		for i = 1, 300000 do s = s + i end
	]], { profiling = { cpu = true } })
	test.truthy(ok)
end)

test.it("executeFile with flamegraph path writes an HTML file", function()
	local scriptPath = path.join(tmpBase, "fg_script.lua")
	local outPath    = path.join(tmpBase, "fg_out.html")
	fs.write(scriptPath, [[
		local s = 0
		for i = 1, 1000000 do s = s + i end
		return s
	]])
	local ok, _ = runtime.executeFile(scriptPath, { profiling = { flamegraph = outPath } })
	test.truthy(ok)
	-- File may or may not exist if no samples were collected (fast machine / CI);
	-- if it does exist it must be valid HTML with no placeholders.
	if fs.exists(outPath) then
		local html = fs.read(outPath) ---@cast html -nil
		test.truthy(html:find("<!DOCTYPE html>", 1, true))
		test.falsy(html:find("__%u+__"))
	end
end)

test.it("executeFile with profiling.cpu and flamegraph path both work together", function()
	local scriptPath = path.join(tmpBase, "both_script.lua")
	local outPath    = path.join(tmpBase, "both_out.html")
	fs.write(scriptPath, [[
		local s = 0
		for i = 1, 1000000 do s = s + i end
		return s
	]])
	local ok = runtime.executeFile(scriptPath, { profiling = { cpu = true, flamegraph = outPath } })
	test.truthy(ok)
end)

test.it("executeFile with profiling.json writes decodable profile data", function()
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

	local ok = runtime.executeFile(scriptPath, { profiling = { json = outPath } })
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

test.it("executeFile with profiling.memory records retained memory and allocation sites", function()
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

	local ok = runtime.executeFile(scriptPath, { profiling = { memory = true, json = outPath } })
	test.truthy(ok)
	test.truthy(fs.exists(outPath), "profile JSON not written")

	const json = require("json")
	const raw = fs.read(outPath) ---@cast raw -nil
	local data = json.decode(raw) ---@cast data table<string, any>
	local mem = data.memory --[[@as luaprof.MemoryProfile]]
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

test.it("executeFile with flamegraph: no crash when script errors", function()
	local scriptPath = path.join(tmpBase, "fg_error.lua")
	local outPath    = path.join(tmpBase, "fg_error_out.html")
	fs.write(scriptPath, [[
		local s = 0
		for i = 1, 200000 do s = s + i end
		error("intentional error after work")
	]])
	local ok, err = runtime.executeFile(scriptPath, { profiling = { flamegraph = outPath } })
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

	-- Capture everything the profiling paths print (the report uses
	-- io.write, JIT diagnostics use print) while the call runs.
	local captured = {}
	local origPrint, origWrite = print, io.write
	print = function(...)
		captured[#captured + 1] = table.concat({ ... }, "\t")
	end
	io.write = function(...)
		captured[#captured + 1] = table.concat({ ... }, "")
	end

	local ok = runtime.executeFile(scriptPath, { profiling = { cpu = true, flamegraph = htmlPath, json = jsonPath } })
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

test.it("a program can take labeled snapshots", function()
	const out = path.join(tmpBase, "labeled.json")
	const ok, err = runtime.executeString([[
		local memprof = require("lde.memprof")
		memprof.snapshot("before")
		kept = string.rep("x", 100000)
		memprof.snapshot("after")
	]], { profiling = { memory = true, json = out } })
	test.truthy(ok, tostring(err))
	const data = require("json").decode(assert(fs.read(out))) ---@cast data table<string, any>
	test.equal(data.memory.snapshots[2].label, "after")
	test.equal(data.memory.leaks[1].path, "_G.kept")
end)

test.it("profiling does not count the program's own bytecode as retained", function()
	const out = path.join(tmpBase, "large.json")
	const functions = {}
	for i = 1, 2000 do
		functions[i] = ("do local function f() return { name = 'entry %d', index = %d } end end"):format(i, i)
	end
	test.truthy(runtime.executeString(table.concat(functions, "\n"), { profiling = { memory = true, json = out } }))
	const data = require("json").decode(assert(fs.read(out))) ---@cast data table<string, any>
	test.truthy(math.abs(data.memory.retained) < 20000, "keeps nothing, but got " .. data.memory.retained)
end)

test.it("a program with a syntax error fails the same way when it is profiled", function()
	const _, expected = runtime.executeString("local = 1")
	const ok, err = runtime.executeString("local = 1", { profiling = { cpu = true } })
	test.falsy(ok)
	test.equal(err, expected)
end)
