--- What the compiler for Windows brings for C++ and threads. It takes the DLLs, which are not there when the program runs, if
--- both are beside each other. So there is a directory with only the others.
const fs = require("fs")
const path = require("path")

const cache = require("lde-core.fetch.cache")
const dirs = require("lde-core.home.dirs")
const ownCompiler = require("lde-core.native.own-compiler")
const uniqueSuffix = require("util.system").uniqueSuffix

const NAMES = { "libc++.a", "libunwind.a", "libpthread.a", "libwinpthread.a" }

---@return string? dir # nil if the compiler is not the one of lde.
return function()
	const libraries = path.join(dirs.getMingwDir(), jit.arch == "arm64" and "aarch64-w64-mingw32" or "x86_64-w64-mingw32", "lib")
	if jit.os ~= "Windows" or ownCompiler.find() or not fs.isdir(libraries) then return nil end
	const dir = path.join(dirs.getMingwDir(), "static")
	if cache.isComplete(dir) then return dir end
	const staged = dir .. ".tmp" .. uniqueSuffix()
	fs.mkdirAll(staged)
	for _, name in ipairs(NAMES) do
		const from = path.join(libraries, name)
		if fs.exists(from) then fs.copy(from, path.join(staged, name)) end
	end
	return cache.publish(staged, dir) and dir or nil
end
