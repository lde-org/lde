--- Says which package a file in target/ belongs to. Most are in the directory of their package. Rocks put theirs where
--- the rockspec wants them, also beside or into those of others, and have a list of them.
const fs = require("fs")
const path = require("path")

const rocks = require("lde-core.build.rock")
const target = require("lde-core.install.target")

const owners = {}

---@param name string
---@return string
const normalize = name -> (name:gsub("\\", "/"))

--- Which files a program needs, and not only its tests and its developers: those are in target/ as well, once `lde test`
--- has installed them.
---@param package lde.Package
---@return fun(file: string): boolean # Relative to the directory of the modules.
function owners.shippedOf(package)
	const wanted = target.getInstalled(package)
	if not wanted then return || -> true end
	wanted[package:getName()] = true

	const listed = {} ---@type table<string, boolean> # Whether a file or directory of a rock is wanted.
	const modulesDir = package:getModulesDir()
	for entry in fs.readdir(modulesDir) or || -> nil do
		const dir = path.join(modulesDir, entry.name)
		if entry.name:sub(1, 1) ~= "." and rocks.isRock(dir) then
			for _, file in ipairs(rocks.getFiles(dir)) do
				const name = normalize(path.normalize(file))
				listed[name] = listed[name] or wanted[entry.name] == true
			end
		end
	end

	return function(file)
		local place = normalize(file)
		while place ~= "" do
			const isListed = listed[place]
			if isListed ~= nil then return isListed end
			place = place:match("^(.*)/[^/]*$") or ""
		end
		return wanted[normalize(file):match("^[^/]+") or ""] == true
	end
end

return owners
