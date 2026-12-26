const ansi = require("ansi")

const auth = require("lde.github.auth")
const console = require("lde-core.base.console")
const openBrowser = require("lde.util.browser")

--- The code is shown before the browser starts, as some browsers only return when they are closed.
---@param device lde.github.DeviceCode
local function showCode(device)
	console.info("Open " .. ansi.colorize("cyan", device.url) .. " and enter " .. ansi.colorize("bold", device.userCode))
	io.stdout:flush()
	openBrowser(device.url)
end

local function run()
	const session = auth.login(showCode)
	console.success("Logged in to GitHub", session.login)
end

---@type lde.Command
return {
	name = "login",
	usage = "lde login",
	summary = "Log in to GitHub",
	description = "Log in to GitHub with the device flow. Required to publish packages.",
	run = run,
}
