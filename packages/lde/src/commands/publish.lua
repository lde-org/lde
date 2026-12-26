const curl = require("curl-sys")
const env = require("env")
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const gitUrl = require("lde-core.fetch.git-url")
const gitRepository = require("lde-core.fetch.git-repository")
const packages = require("lde-core.package")
const publish = require("lde.github.publish")
const registry = require("lde-core.fetch.registry")
const sha256 = require("util.sha256")

const TIMEOUT_SECONDS = 120

---@param url string
---@return string sha256
---@return integer size
local function hashArchive(url)
	const file = path.join(env.tmpdir(), "lde-publish-" .. require("util.system").uniqueSuffix())
	const isDone, err = curl.download(url, file, { url = url, timeout = TIMEOUT_SECONDS })
	const content = isDone and fs.read(file) or nil
	fs.delete(file)
	if not content then errors.raise("Could not download " .. url .. ": " .. (err or "unknown error")) end
	return sha256.sumhexa(content), #content
end

---@param url string
---@param expected string? # What the user says its hash is.
---@return lde.github.Source
local function getArchive(url, expected)
	if not url:find("^https?://") then errors.raise("--archive must be an http(s) URL") end
	if expected and not (#expected == 64 and expected:find("^%x+$")) then
		errors.raise("--sha256 must be 64 hexadecimal digits")
	end
	const hash, size = hashArchive(url)
	if expected and expected:lower() ~= hash then
		errors.raise("SHA-256 mismatch: expected " .. expected .. ", got " .. hash)
	end
	return { archive = url, sha256 = hash, size = size }
end

--- The commit which is checked out, and the hash of what others will download for it.
---@param dir string
---@return lde.github.Source
local function getCommit(dir)
	const repository, err = gitRepository.openEnclosingRepo(dir)
	if not repository then
		errors.raise("Could not find a git repository for this package: " .. (err or "unknown error"),
			{ hint = "Pass --archive <url> to publish a tarball instead." })
	end
	const url, commit = repository:remoteUrl("origin"), repository:revparse("HEAD")
	if not url then errors.raise("This git repository has no remote 'origin'") end
	if not commit then errors.raise("This git repository has no commits") end
	-- Only some hosts make archives. From the others it is cloned, and git checks the commit itself.
	const tarball = gitUrl.tarballUrl(publish.toHttpsUrl(url), commit)
	return {
		commit = commit, git = url, branch = repository:currentBranch() or "master",
		sha256 = tarball and hashArchive(tarball) or nil,
	}
end

---@param args clap.Args
local function run(args)
	const package, err = packages.open()
	if not package then errors.raise(err) end
	const isDryRun, archive, expected = args:flag("dry-run"), args:option("archive"), args:option("sha256")
	if expected and not archive then errors.raise("--sha256 is only valid with --archive") end

	const config = package:readConfig()
	const nameError = registry.validatePackageName(config.name)
	if nameError then errors.raise("Cannot publish: " .. nameError) end
	publish.run(config, archive and getArchive(archive, expected) or getCommit(package:getDir()), isDryRun)
end

---@type lde.Command
return {
	name = "publish",
	usage = "lde publish [--dry-run] [--archive <url> [--sha256 <hash>]]",
	summary = "Publish this package to the registry",
	description = "Open a pull request to the lde registry for the current commit, or for an archive. Needs `lde login`.",
	options = {
		{ name = "--dry-run", text = "Show the pull request without opening it" },
		{ name = "--archive", value = "url", text = "Publish a tarball instead of a git commit" },
		{ name = "--sha256", value = "hash", text = "Expected hash of the archive; checked after the download" },
	},
	run = run,
}
