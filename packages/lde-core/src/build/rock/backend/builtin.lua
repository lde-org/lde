--- The backends `builtin`, `module` and `none`: the rockspec lists the modules.
const mingw = require("lde-core.native.mingw")

const files = require("lde-core.build.rock.files")
const native = require("lde-core.build.rock.native")

---@type lde.build.RockBackend
return {
	---@param context lde.build.RockContext
	run = function(context)
		const err = files.installModules(context)
		if err then return nil, err end
		if context.rock.buildType ~= "none" then files.installLuaDirectory(context) end
		files.copyDirectories(context)
		if next(context.rock.files.nativeModules) == nil then return true end

		mingw.ensureMingw()
		const jobs = native.start(context)
		return nil, nil, {
			poll = function()
				local hasEnded = true
				for _, job in pairs(jobs) do hasEnded = job:poll() and hasEnded end
				return hasEnded or nil
			end,
			finalize = function()
				local failure ---@type string?
				for name, job in pairs(jobs) do
					-- All of them, so that no compiler is left running.
					if not job:finish() then failure = "Failed to compile native module '" .. name .. "': " .. job.stderr end
				end
				return failure == nil, failure
			end,
		}
	end,
}
