--- Runs the tests with a backend for LuaRocks, `luarocks.test.<type>`.
const env = require("env")
const rocked = require("rocked")

---@type lde.testing.Backend
const custom = {
	dependencies = {},
	run = function(run)
		const testType = assert(run.spec.test?.type)
		const dir, workingDir = run.package:getDir(), env.cwd()
		const arguments = { unpack(run.flags) } ---@type string[]
		for _, filter in ipairs(run.filters) do arguments[#arguments + 1] = filter end

		env.chdir(dir)
		const isDone, err = rocked.runTestBackend(testType, run.spec, arguments, {
			cwd = dir,
			libDir = run.package:getModulesDir(),
			packagePath = run.modules.LUA_PATH,
			cpath = run.modules.LUA_CPATH,
			luaBin = run.interpreter:expand("$(LUA)"),
			luaDir = run.interpreter.directory,
		})
		env.chdir(workingDir)
		if not isDone then return nil, "test backend 'luarocks.test." .. testType .. "' failed: " .. tostring(err) end
		return { exitCode = 0 }
	end,
}

return custom
