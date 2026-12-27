--- Hidden commands, with which lde starts itself to run several build scripts at once. See `lde-core.build.worker`.
const worker = { ---@type table<string, fun(args: clap.Args)>
	--- So that a parent can tell whether this lde builds the way it expects.
	["__build-protocol"] = function() print(require("lde-core.build.worker").PROTOCOL) end,

	--- __build-pkg <package> <output> [<target>]
	---@param args clap.Args
	["__build-pkg"] = function(args)
		const dir, outDir, target = args:pop(), args:pop(), args:pop()
		require("lde-core.build.worker").main(dir, outDir, target)
	end,

	--- __rock-backend <request>
	---@param args clap.Args
	["__rock-backend"] = function(args)
		require("lde-core.build.rock.backend.custom").main(assert(args:pop(), "needs a request"))
	end,
}

return worker
