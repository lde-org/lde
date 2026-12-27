const process = require("process")

const errors = require("lde-core.base.error")
const mingw = require("lde-core.native.mingw")
const toolchain = require("lde-core.native.toolchain")

--- The program `make`. On Windows, it comes with the compiler of lde, which may have to be downloaded.
---@return string
return function()
	mingw.ensureMingw()
	const program = toolchain.getMakeBin()
	if process.exec(program, { "--version" }) == 0 then return program end
	errors.raise("'make' was not found. Install it, for example with build-essential on Debian and Ubuntu, or with the Xcode "
		.. "Command Line Tools on macOS.")
end
