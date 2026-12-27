--- The backend `cmake`.
const env = require("env")
const fs = require("fs")
const path = require("path")

const context = require("lde-core.build.rock.context")
const execute = require("lde-core.build.rock.execute")

---@type lde.build.RockBackend
return {
	---@param rockContext lde.build.RockContext
	run = function(rockContext)
		-- Rockspecs name files in a directory of this name (yuescript).
		const buildDir = path.join(rockContext.dir, "build.luarocks")
		const installDir, build = rockContext.stageDir, rockContext.build
		fs.mkdirAll(buildDir)
		if type(build.cmake) == "string" then fs.write(path.join(rockContext.dir, "CMakeLists.txt"), build.cmake) end

		const include, library = path.join(rockContext.luajitDir, "include"), path.join(rockContext.luajitDir, "lib", "liblde_stub.a")
		const configure = {
			"-H.", "-B" .. buildDir,
			"-DLUA_BUILD_TYPE=System",
			"-DWITH_LUA_ENGINE=LuaJIT",
			"-DLUAJIT_INCLUDE_DIR=" .. include,
			"-DLUAJIT_LIBRARIES=" .. library,
			-- Otherwise FindLua takes the Lua of the system, and there are two of them in one process.
			"-DLUA_INCLUDE_DIR=" .. include,
			"-DLUA_LIBRARY=" .. library,
			"-DCMAKE_INSTALL_PREFIX=" .. installDir,
		}
		const variables = build.variables or build.build_variables or {}
		for name, value in pairs(variables) do
			configure[#configure + 1] = "-D" .. name .. "=" .. context.expand(value, rockContext.variables)
		end

		const environment = context.getEnvironment(rockContext)
		-- CMake 4 refuses what was written for CMake 3.4 and before, unless it is told not to.
		environment.CMAKE_POLICY_VERSION_MINIMUM = "3.5"
		-- Ninja does not work in the sandbox of Windows.
		if jit.os == "Windows" then environment.CMAKE_GENERATOR = env.var("CMAKE_GENERATOR") or "MinGW Makefiles" end
		if rockContext.shims then environment.CC = rockContext.shims.compiler end
		const steps = { { name = "configure", args = configure } } ---@type { name: string, args: string[] }[]
		if build.build_pass ~= false then
			steps[#steps + 1] = { name = "build", args = { "--build", buildDir, "--config", "Release" } }
		end
		if build.install_pass ~= false then
			steps[#steps + 1] = { name = "install", args = { "--build", buildDir, "--target", "install", "--config", "Release" } }
		end
		for _, step in ipairs(steps) do
			const err = execute(rockContext, "cmake", step.args, environment)
			if err then return nil, "cmake " .. step.name .. " failed: " .. err end
		end

		return true
	end,
}
