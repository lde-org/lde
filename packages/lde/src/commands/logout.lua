const console = require("lde-core.base.console")
const sessions = require("lde.github.session")

local function run()
	const session = sessions.load()
	sessions.clear()
	if session then
		console.success("Logged out of GitHub")
	else
		console.info("Not logged in to GitHub")
	end
end

---@type lde.Command
return {
	name = "logout",
	usage = "lde logout",
	summary = "Log out of GitHub",
	description = "Remove the stored GitHub session.",
	run = run,
}
