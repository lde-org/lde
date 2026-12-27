--- Which files of a git repository say what its commit is.
const fs = require("fs")
const path = require("path")

const head = {}

---@param dir string # In the repository.
---@return string[]
function head.files(dir)
	local place = path.join(dir, ".git")
	while not fs.exists(place) do
		const parent = path.dirname(dir)
		if parent == dir then return {} end
		dir, place = parent, path.join(parent, ".git")
	end
	-- Of a worktree or a submodule, it is a file which says where the rest is.
	const linked = fs.isfile(place) and (fs.read(place) or ""):match("^gitdir: ([^\r\n]+)")
	const own = linked and path.resolve(dir, linked) or place
	const shared = (fs.read(path.join(own, "commondir")) or ""):match("^[^\r\n]+")
	const common = shared and path.resolve(own, shared) or own
	const files = { path.join(own, "HEAD"), path.join(common, "packed-refs") }
	const ref = (fs.read(files[1] or "") or ""):match("^ref: ([^\r\n]+)")
	if ref then files[#files + 1] = path.join(common, ref) end
	return files
end

return head
