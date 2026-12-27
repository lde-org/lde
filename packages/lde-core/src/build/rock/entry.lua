--- What a rock leaves in the tree of LuaRocks.
const fs = require("fs")
const path = require("path")

const backend = require("lde-core.package.rock.backend")
const bounds = require("lde-core.build.rock.bounds")

---@param dir string
---@param indent string
---@return string
local function listAsLua(dir, indent)
	const lines = {} ---@type string[]
	for entry in fs.isdir(dir) and fs.readdir(dir) or || -> nil do
		const value = entry.type == "dir" and listAsLua(path.join(dir, entry.name), indent .. "\t") or '""'
		lines[#lines + 1] = ("%s\t[%q] = %s,\n"):format(indent, entry.name, value)
	end
	table.sort(lines)
	return "{\n" .. table.concat(lines) .. indent .. "}"
end

--- A backend may link the headers of its rock to where all are, by the same names. Windows follows no link which was made
--- in the sandbox, so the next rock would not find them.
---@param configuration string
---@param includeDir string
local function replaceLinks(configuration, includeDir)
	for entry in fs.isdir(configuration) and fs.readdir(configuration) or || -> nil do
		const source, place = path.join(configuration, entry.name), path.join(includeDir, entry.name)
		if fs.islink(place) then
			fs.delete(place)
			fs.copy(source, place)
		elseif entry.type == "dir" then
			replaceLinks(source, place)
		end
	end
end

--- Other backends look in the tree of LuaRocks for the headers of a rock, which are in `build.install.conf`, and for what
--- it depends on. Of all that LuaRocks keeps there, this is what somebody reads.
---@param context lde.build.RockContext
---@return string? err
return function(context)
	const rock, stage = context.rock, context.stageDir
	const configuration = path.join(stage, "conf")
	for key, source in pairs(context.build?.install?.conf or {}) do
		const from = path.join(context.dir, source)
		const place = type(key) == "string" and path.normalize(key) or path.basename(source)
		if not bounds.isBelow(place) or not bounds.isInside(context.dir, from) then return "'" .. source .. "' or where it goes to is outside of the rock" end
		const to = path.join(configuration, place)
		fs.mkdirAll(path.dirname(to))
		if not (fs.copy(from, to) and fs.isfile(to)) then return "Failed to install '" .. source .. "'" end
	end
	if backend.isOwn(rock.buildType) and not fs.isdir(configuration) then return nil end
	fs.mkdirAll(stage)
	fs.write(path.join(stage, "rock_manifest"), "rock_manifest = {\n\tconf = " .. listAsLua(configuration, "\t") .. ",\n}\n")
	fs.write(path.join(stage, path.basename(path.dirname(stage)) .. "-" .. path.basename(stage) .. ".rockspec"), rock.text)
	if jit.os == "Windows" then replaceLinks(configuration, context.includeDir) end
	return nil
end
