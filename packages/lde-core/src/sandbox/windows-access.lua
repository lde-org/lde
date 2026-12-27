--- Who may open which directory on Windows.
const ffi = require("ffi")
const fs = require("fs")
const path = require("path")
const util = require("util")

ffi.cdef([[
	struct lde_access_list { unsigned char revision, a; unsigned short size, count, b; };
	struct lde_access_entry { unsigned char kind, flags; unsigned short size; unsigned long rights; unsigned long sid[1]; };
	struct lde_access_grant { unsigned long rights; int mode; unsigned long inherits; void *multiple; int operation, form, type; void *sid; };
	int lde_access_toSid(const char *text, void **sid) __asm__("ConvertStringSidToSidA");
	int lde_access_toText(void *sid, char **text) __asm__("ConvertSidToStringSidA");
	int lde_access_isSame(void *a, void *b) __asm__("EqualSid");
	int lde_access_parse(const char *text, unsigned long revision, void **descriptor, unsigned long *size) __asm__("ConvertStringSecurityDescriptorToSecurityDescriptorA");
	int lde_access_getList(void *descriptor, int *isThere, struct lde_access_list **list, int *isDefault) __asm__("GetSecurityDescriptorDacl");
	int lde_access_getEntry(struct lde_access_list *list, unsigned long index, void **entry) __asm__("GetAce");
	unsigned long lde_access_read(const char *name, int kind, unsigned long what, void **owner, void **group, struct lde_access_list **list, void **audit, void **descriptor) __asm__("GetNamedSecurityInfoA");
	unsigned long lde_access_write(char *name, int kind, unsigned long what, void *owner, void *group, struct lde_access_list *list, void *audit) __asm__("SetNamedSecurityInfoA");
	unsigned long lde_access_add(unsigned long count, struct lde_access_grant *grants, struct lde_access_list *old, struct lde_access_list **made) __asm__("SetEntriesInAclA");
	unsigned long lde_access_readHandle(void *handle, int kind, unsigned long what, void **owner, void **group, struct lde_access_list **list, void **audit, void **descriptor) __asm__("GetSecurityInfo");
	unsigned long lde_access_writeHandle(void *handle, int kind, unsigned long what, void *owner, void *group, struct lde_access_list *list, void *audit) __asm__("SetSecurityInfo");
	int lde_access_makeDescriptor(void *descriptor, unsigned long revision) __asm__("InitializeSecurityDescriptor");
	int lde_access_setList(void *descriptor, int isThere, struct lde_access_list *list, int isDefault) __asm__("SetSecurityDescriptorDacl");
	int lde_access_writeAlone(const char *name, unsigned long what, void *descriptor) __asm__("SetFileSecurityA");
	void *lde_access_station(void) __asm__("GetProcessWindowStation");
	void *lde_access_desktop(unsigned long thread) __asm__("GetThreadDesktop");
	unsigned long lde_access_thread(void) __asm__("GetCurrentThreadId");
	void *lde_access_free(void *memory) __asm__("LocalFree");
]])

const security = ffi.load("advapi32")

const FILE, WINDOW, LIST = 1, 7, 4
const GRANT, TO_ALL_BELOW = 1, 3
const READ, CHANGE = 0x1200A9, 0x1301BF
const READ_NAMES = 0x1200A9 - 0x20 -- As READ, but for a directory alone it is only about what is in there.
const SEE = 0x100080 -- To ask whether it exists, and what it is.
const READ_WINDOWS = 0x2037F -- All but to change its rights, for a station or a desktop.
const GENERIC_READ, GENERIC_ALL = 0xA0000000, 0x10000000

const Pointer = ffi.typeof("void *[1]") --[[@as fun(): ffi.ptr<ffi.ptr<unknown>>]]
const ListPointer = ffi.typeof("struct lde_access_list *[1]") --[[@as fun(): ffi.ptr<ffi.ptr<lde_access_list>>]]
const Integer = ffi.typeof("int[1]") --[[@as fun(): ffi.ptr<number>]]
const Descriptor = ffi.typeof("struct { uint64_t parts[5]; }") --[[@as fun(): ffi.ptr<unknown>]] -- SECURITY_DESCRIPTOR
const Grant = ffi.typeof("struct lde_access_grant") --[[@as fun(): lde_access_grant]]

const access = {}

--- A group that nobody is in. The same for the same text.
---@param text string
---@return string
function access.nameFor(text)
	const parts = { "S-1-5-21" } ---@type string[]
	for _, hash in ipairs({ util.hash(text), util.hash("lde\n" .. text) }) do
		parts[#parts + 1] = tostring(tonumber(hash:sub(1, 8), 16))
		parts[#parts + 1] = tostring(tonumber(hash:sub(9, 16), 16))
	end
	return table.concat(parts, "-")
end

---@param text string
---@return ffi.ptr<unknown>
function access.toSid(text)
	const sid = Pointer()
	if security.lde_access_toSid(text, sid) == 0 then error("cannot use the group " .. text, 0) end
	return sid[0] --[[@as ffi.ptr<unknown>]]
end

--- What is allowed on things without a directory: everything to the user, and to these groups.
---@param user ffi.ptr<unknown>
---@param names string[]
---@return ffi.ptr<ffi.ptr<lde_access_list>>
function access.toDefaults(user, names)
	const text = ffi.typeof("char *[1]")()
	security.lde_access_toText(user, text)
	const parts = { "D:(A;;GA;;;SY)(A;;GA;;;", ffi.string(text[0]), ")" }
	for _, name in ipairs(names) do parts[#parts + 1] = "(A;;GA;;;" .. name .. ")" end
	const descriptor, isThere, list, isDefault = Pointer(), Integer(), ListPointer(), Integer()
	if security.lde_access_parse(table.concat(parts), 1, descriptor, nil) == 0 then error("cannot make a list of rights", 0) end
	security.lde_access_getList(descriptor[0], isThere, list, isDefault)
	return list
end

--- Everyone, and Users. What they may read, each build may.
const PUBLIC = require("util").lazy(|| -> { access.toSid("S-1-1-0"), access.toSid("S-1-5-32-545") })

---@param list ffi.ptr<lde_access_list>
---@param groups ffi.ptr<unknown>[]
---@param rights integer
---@return boolean
local function hasRights(list, groups, rights)
	const entry = Pointer()
	for index = 0, (tonumber(list.count) or 0) - 1 do
		security.lde_access_getEntry(list, index, entry)
		const found = ffi.cast("struct lde_access_entry *", entry[0])
		const given = tonumber(found.rights) or 0
		-- An entry which only counts for what is below is no use here.
		if found.kind == 0 and bit.band(found.flags, 8) == 0 then
			const isEnough = bit.band(given, rights) == rights or bit.band(given, GENERIC_ALL) ~= 0
				or rights == READ and bit.band(given, GENERIC_READ) == bit.tobit(GENERIC_READ)
			for _, group in ipairs(isEnough and groups or {}) do
				if security.lde_access_isSame(found.sid, group) ~= 0 then return true end
			end
		end
	end
	return false
end

--- Lets a group into a place and everything below, unless it is in already. That stays, so the next build is faster.
---@param place string
---@param group ffi.ptr<unknown>
---@param canChange boolean
---@param ... ffi.ptr<unknown> # Other groups that would do.
function access.allow(place, group, canChange, ...)
	if not fs.exists(place) then return end
	const list, descriptor = ListPointer(), Pointer()
	if security.lde_access_read(place, FILE, LIST, nil, nil, list, nil, descriptor) ~= 0 then return end
	const known, rights = list[0], canChange and CHANGE or READ
	const groups = { group, ... } ---@type ffi.ptr<unknown>[]
	for _, public in ipairs(canChange and {} or PUBLIC()) do groups[#groups + 1] = public end
	if known ~= nil and not hasRights(known, groups, rights) then
		const grant, made = Grant(), ListPointer()
		grant.rights, grant.mode, grant.sid = rights, GRANT, group
		grant.inherits = fs.isdir(place) and TO_ALL_BELOW or 0
		if security.lde_access_add(1, grant, known, made) == 0 then
			const name = ffi.typeof("char[?]")(#place + 1)
			ffi.copy(name, place)
			const code = security.lde_access_write(name, FILE, LIST, nil, nil, made[0], nil)
			ffi.C.lde_access_free(made[0])
			if code ~= 0 and canChange then error("cannot open " .. place .. " for the build, error " .. tonumber(code), 0) end
		end
	end
	ffi.C.lde_access_free(descriptor[0])
end

--- Changes who may use a directory, and nothing below it. The other function would go through all of that.
---@param place string
---@param group ffi.ptr<unknown>
---@param rights integer
local function allowAlone(place, group, rights)
	const list, made, descriptor = ListPointer(), ListPointer(), Pointer()
	if security.lde_access_read(place, FILE, LIST, nil, nil, list, nil, descriptor) ~= 0 then return end
	if list[0] ~= nil and not hasRights(list[0], { group, unpack(PUBLIC()) }, rights) then
		const grant = Grant()
		grant.rights, grant.mode, grant.sid = rights, GRANT, group
		if security.lde_access_add(1, grant, list[0], made) == 0 then
			const changed = Descriptor()
			security.lde_access_makeDescriptor(changed, 1)
			security.lde_access_setList(changed, 1, made[0], 0)
			security.lde_access_writeAlone(place, LIST, changed)
			ffi.C.lde_access_free(made[0])
		end
	end
	ffi.C.lde_access_free(descriptor[0])
end

--- Lets a group see that the directories on the way exist. `mkdir -p` tries to make them otherwise, and fails.
---@param place string
---@param group ffi.ptr<unknown>
function access.allowWay(place, group)
	const above = path.dirname(place)
	if above == place or above == "" or above == "." then return end
	allowAlone(above, group, SEE)
	access.allowWay(above, group)
end

--- Tools of LLVM ask for their own path without short names, like PROGRA~1. For a directory which could have one, Windows
--- looks into the one above, and a compiler which is below the home of the user does not start. So the names in there can
--- be read, but nothing else, and only if it is needed.
---@param place string # Of a tool.
---@param group ffi.ptr<unknown>
function access.allowNames(place, group)
	const above = path.dirname(place)
	if above == place or above == "" or above == "." then return end
	const name = path.basename(place)
	const isLikeShort = name:find("^[^. ]+%.?[^. ]*$") ~= nil and #name:gsub("%..*$", "") <= 8 and #(name:match("%.(.*)$") or "") <= 3
	if isLikeShort then allowAlone(above, group, READ_NAMES) end
	access.allowNames(above, group)
end

--- Most programs load the library for windows, even if they show none, and that fails without the station they would be
--- in. The one of a desktop is open to all of its session, but others, like that of ssh, are not.
---@param group ffi.ptr<unknown>
function access.allowWindows(group)
	const user = ffi.load("user32")
	for _, handle in ipairs({ user.lde_access_station(), user.lde_access_desktop(ffi.C.lde_access_thread()) }) do
		const list, made, descriptor = ListPointer(), ListPointer(), Pointer()
		if security.lde_access_readHandle(handle, WINDOW, LIST, nil, nil, list, nil, descriptor) == 0 then
			if list[0] ~= nil and not hasRights(list[0], { group }, READ_WINDOWS) then
				const grant = Grant()
				grant.rights, grant.mode, grant.sid = READ_WINDOWS, GRANT, group
				if security.lde_access_add(1, grant, list[0], made) == 0 then
					security.lde_access_writeHandle(handle, WINDOW, LIST, nil, nil, made[0], nil)
					ffi.C.lde_access_free(made[0])
				end
			end
			ffi.C.lde_access_free(descriptor[0])
		end
	end
end

return access
