--- The backend `cmake`.
const fs = require("fs")
const path = require("path")

const context = require("lde-core.build.rock.context")
const execute = require("lde-core.build.rock.execute")
const files = require("lde-core.build.rock.files")

const LIBRARIES = jit.os == "Windows" and "**.dll" or jit.os == "OSX" and "**.dylib" or "**.so"

---@type lde.build.RockBackend
return {
	---@param rockContext lde.build.RockContext
	run = function(rockContext)
		-- Rockspecs name files in a directory of this name (yuescript).
		const buildDir = path.join(rockContext.dir, "build.luarocks")
		const installDir = path.join(rockContext.dir, "install.lde")
		fs.mkdirAll(buildDir)
		fs.mkdirAll(installDir)
		rockContext.variables.PREFIX = context.toPosix(installDir)

		const configure = {
			"-H.", "-B" .. buildDir,
			"-DLUA_BUILD_TYPE=System",
			"-DWITH_LUA_ENGINE=LuaJIT",
			"-DLUAJIT_INCLUDE_DIR=" .. path.join(rockContext.luajitDir, "include"),
			"-DLUAJIT_LIBRARIES=" .. path.join(rockContext.luajitDir, "lib", "liblde_stub.a"),
			"-DCMAKE_INSTALL_PREFIX=" .. installDir,
		}
		const variables = rockContext.build.variables or rockContext.build.build_variables or {}
		for name, value in pairs(variables) do
			configure[#configure + 1] = "-D" .. name .. "=" .. context.expand(value, rockContext.variables)
		end

		const steps = { ---@type { name: string, args: string[] }[]
			{ name = "configure", args = configure },
			{ name = "build", args = { "--build", buildDir, "--config", "Release" } },
			{ name = "install", args = { "--build", buildDir, "--target", "install", "--config", "Release" } },
		}
		for _, step in ipairs(steps) do
			const err = execute(rockContext.dir, "cmake", step.args)
			if err then return nil, "cmake " .. step.name .. " failed: " .. err end
		end

		for library in fs.scan(installDir, LIBRARIES) do
			fs.copy(path.join(installDir, library), path.join(rockContext.modulesDir, path.basename(library)))
		end
		files.copyPrograms(path.join(installDir, "bin"), rockContext.outputDir)
		return true
	end,
}
