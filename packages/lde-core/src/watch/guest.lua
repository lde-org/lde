--- What `lde run --hot` and `--watch` do inside of the Lua state of the program: follow which file a module is from
--- and which modules need it, so that a change can drop exactly those.
---
--- It is handed to that state as bytecode: it may only use globals and what is inside the function.

---@class lde.watch.Host # What it gets from the outside.
---@field isHot boolean
---@field entryKey string
---@field exitMarker string
---@field toKey fun(file: string): string # The same for the file of a package and its built copy.
---@field poll fun(): boolean

---@class lde.watch.Guest
---@field knows fun(key: string): boolean
---@field reload fun(key: string): string? # Drops the modules of a file. Returns their names.
---@field notify fun() # Tells the program what was reloaded since the last time.
---@field beginEntry fun() # The program is about to run again, and will register its callbacks again.

---@param host lde.watch.Host
---@return lde.watch.Guest
return function(host)
	const ENTRY = "@entry"
	const loaded = package.loaded --[[@as table<string, unknown>]]
	const modulesOf = {} ---@type table<string, table<string, true>> # By key of the file.
	const keyOf = {} ---@type table<string, string> # By module.
	const dependents = {} ---@type table<string, table<string, true>> # By module.
	const callbacks = {} ---@type table<string, (fun(name: string))[]?> # By the module that registered them.
	local waiting, reloaded = {}, {} ---@type (fun(name: string))[], string[]

	---@param source function | integer
	---@return string?
	local function getKey(source)
		const file = (debug.getinfo(source, "S")?.source or ""):match("^@(.*)")
		return file and host.toKey(file)
	end

	const searchers = package.loaders --[[@as (fun(name: string): unknown, unknown)[] ]]
	const search = assert(searchers[2])
	---@param name string
	---@return unknown loader
	---@return unknown file
	searchers[2] = function(name)
		const loader, file = search(name)
		const key = type(loader) == "function" and getKey(loader)
		if key then
			keyOf[name] = key
			modulesOf[key] = modulesOf[key] or {}
			modulesOf[key][name] = true
		end
		return loader, file
	end

	const load = require ---@type fun(name: string): unknown
	const stack = {} ---@type string[]
	---@param name string
	---@return unknown
	function require(name)
		const parent = stack[#stack]
		stack[#stack + 1] = name
		const isDone, result = pcall(load, name)
		stack[#stack] = nil
		if not isDone then error(result, 0) end
		if parent and parent ~= name then
			dependents[name] = dependents[name] or {}
			dependents[name][parent] = true
		end
		return result
	end

	--- Ends only the program, not lde.
	---@param code integer | boolean | nil
	function os.exit(code)
		error(host.exitMarker .. (code == false and 1 or tonumber(code) or 0), 0)
	end

	---@param callback fun(name: string)
	local function accept(callback)
		if type(callback) ~= "function" then
			error("package.hot.accept expects a function, got " .. type(callback), 2)
		end
		const key = getKey(3)
		const owner = key and key ~= host.entryKey and next(modulesOf[key] or {}) or ENTRY
		const list = callbacks[owner] or {}
		list[#list + 1] = callback
		callbacks[owner] = list
	end
	if host.isHot then package.hot = { accept = accept, poll = host.poll } end

	---@param name string
	---@param into string[]
	local function drop(name, into)
		if not keyOf[name] and loaded[name] == nil then return end
		into[#into + 1] = name
		const key, parents = keyOf[name], dependents[name] or {}
		if key and modulesOf[key] then
			modulesOf[key][name] = nil
			if next(modulesOf[key]) == nil then modulesOf[key] = nil end
		end
		loaded[name], keyOf[name], dependents[name], callbacks[name] = nil, nil, nil, nil
		for parent in pairs(parents) do drop(parent, into) end
	end

	return {
		knows = key -> key == host.entryKey or modulesOf[key] ~= nil,
		reload = function(key)
			-- Before they are dropped: a module hears about its own change as well.
			for _, list in pairs(callbacks) do
				for _, callback in ipairs(list or {}) do waiting[#waiting + 1] = callback end
			end
			const names = {} ---@type string[]
			for name in pairs(modulesOf[key] or {}) do drop(name, names) end
			table.sort(names)
			for _, name in ipairs(names) do reloaded[#reloaded + 1] = name end
			return names[1] and table.concat(names, ", ") or nil
		end,
		notify = function()
			const names, functions, isCalled = reloaded, waiting, {} ---@type string[], (fun(name: string))[], table<function, true>
			waiting, reloaded = {}, {}
			for _, callback in ipairs(functions) do
				if not isCalled[callback] then
					isCalled[callback] = true
					for _, name in ipairs(names) do
						const isDone, err = pcall(callback, name)
						if not isDone then
							io.stderr:write("package.hot.accept callback failed for '", name, "': ", tostring(err), "\n")
						end
					end
				end
			end
		end,
		beginEntry = function() callbacks[ENTRY] = nil end,
	}
end
