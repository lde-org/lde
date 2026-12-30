--- The programs that builds need, for the target that is being built.
const fs = require("fs")
const path = require("path")

const target = require("lde-core.base.target")
const dirs = require("lde-core.home.dirs")
const compiler = require("lde-core.native.compiler")
const shell = require("lde-core.native.shell")

const toolchain = {
	setTarget = target.set,
	getTarget = target.get,
	getTargetKey = target.getKey,
	getScriptShell = shell.getScriptShell,
	getShellExec = shell.getShellExec,
	getShellPath = shell.getShellPath,
}

--- The C compiler. Clang is preferred, as it builds for other machines, too.
---@return string
function toolchain.getCCBin()
	return compiler.find(target.get())
end

--- What tells the compiler the target. nil if it needs nothing.
---@return string?
function toolchain.getTargetFlag()
	return compiler.getFlag(target.get())
end

--- What clang calls the target, or this machine.
---@return string
function toolchain.getTargetTriple()
	const current = target.get()
	return current and current.triple
		or require("lde-core.native.builder").get():getTriple(nil, toolchain.getCCBin())
end

--- The compiler with its flag, for CC and LD of make and CMake.
---@return string
function toolchain.getCCCommand()
	const flag = toolchain.getTargetFlag()
	return toolchain.getCCBin() .. (flag and " " .. flag or "")
end

--- The resource compiler which belongs to the C compiler, on Windows. CMake only looks for one in PATH, and what it finds
--- there may be for another architecture.
---@return string?
function toolchain.getResourceCompiler()
	if jit.os ~= "Windows" then return nil end
	const file = path.join(path.dirname(toolchain.getCCBin()), "windres.exe")
	-- A backslash is the start of an escape sequence for CMake.
	return fs.exists(file) and (file:gsub("\\", "/")) or nil
end

---@return string
function toolchain.getMakeBin()
	if jit.os ~= "Windows" then return "make" end
	for _, name in ipairs({ "mingw32-make.exe", "make.exe" }) do
		const file = path.join(dirs.getMingwDir(), "bin", name)
		if fs.exists(file) then return file end
	end
	return "mingw32-make"
end

return toolchain
