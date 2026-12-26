--- `lde -e` and `lde --lua`.
const env = require("env")

const errors = require("lde-core.base.error")
const Package = require("lde-core.package")
const runtime = require("lde-core.run.runtime")

const evaluate = {}

--- Runs code with the dependencies of the package here, if there is one, and prints what it returns.
---@param code string
function evaluate.code(code)
	const pkg = Package.open()
	local isDone, result
	if pkg then
		require("lde.util.project").prepare(pkg)
		isDone, result = require("lde-core.run.package").string(pkg, code)
	else
		isDone, result = runtime.executeString(code)
	end
	if not isDone then errors.raise(tostring(result)) end
	if result ~= nil then print(tostring(result)) end
end

--- Does what the program `lua` does.
---@param args string[]
function evaluate.interpreter(args)
	const isDone, err = runtime.executeLuaCLI(args, { cwd = env.cwd() })
	if not isDone then errors.raise(tostring(err)) end
end

return evaluate
