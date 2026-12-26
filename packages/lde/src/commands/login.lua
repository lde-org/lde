const ansi = require("ansi")
const console = require("lde-core.base.console")

const errors = require("lde-core.base.error")
const auth = require("lde.github.auth")
const browser = require("lde.util.browser")

local function login()
	const session, err = auth.login({
		onCode = function(device)
			---@cast device lde.github.AuthDeviceCode
			-- Show the code before launching the browser: an opener that waits
			-- for the browser to exit must not hide the code or block polling.
			console.info("Open " .. ansi.colorize("cyan", device.verificationUri) .. " and enter "
				.. ansi.colorize("bold", device.userCode))
			io.stdout:flush()
			browser.open(device.verificationUri)
		end,
	})

	if not session then
		errors.raise(err or "GitHub login failed")
	end ---@cast session -nil

	console.success("Logged in to GitHub", session.login)
end

return login
