--- lde may run from the directory it installs to: then another one builds it from source.
const fs = require("fs")
const path = require("path")

--- What is only loaded when it is needed, and has a library which has to be built.
const LATE = { "fetch.backend.curl", "archive", "git2-sys" }

--- Loads them while they are there. Until a new one is built, there is none.
---@param modulesDir string
return function(modulesDir)
	const place = package.searchpath("curl-sys", package.path)
	const own = place and fs.realpath(path.dirname(path.dirname(place)))
	if not own or own ~= fs.realpath(modulesDir) then return end
	for _, name in ipairs(LATE) do require(name) end
end
