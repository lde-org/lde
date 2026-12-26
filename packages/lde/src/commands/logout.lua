const console = require("lde-core.base.console")

const auth = require("lde.github.auth")

local function logout()
	const session = auth.load()
	auth.clear()

	if session then
		console.success("Logged out of GitHub")
	else
		console.info("Not logged in to GitHub")
	end
end

return logout
