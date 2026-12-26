--- What a build prints is kept in memory. It is only shown if the build fails, and written to a file then. The name
--- of the file depends on nothing but the output directory, so that a worker and whoever started it agree on it.
const env = require("env")
const fs = require("fs")
const path = require("path")
const util = require("util")

const log = {}

--- A script which prints without an end shall not fill the memory.
const MAX_BYTES = 16 * 1024 * 1024

---@class lde.buildLog.Capture: lde.build.Capture
---@field private parts string[]
---@field private size integer
const Capture = {}
Capture.__index = Capture

---@param ... string?
function Capture:append(...)
	for index = 1, select("#", ...) do
		const text = (select(index, ...)) ---@type string?
		if text and text ~= "" and self.size < MAX_BYTES then
			self.parts[#self.parts + 1] = text
			self.size += #text
		end
	end
end

---@return string
function Capture:getText()
	return table.concat(self.parts)
end

---@param outputDir string
---@return string file
function Capture:write(outputDir)
	const file = log.pathFor(outputDir)
	fs.mkdirAll(path.dirname(file))
	fs.write(file, self:getText())
	return file
end

---@return lde.buildLog.Capture
function log.newCapture()
	return setmetatable({ parts = {}, size = 0 }, Capture)
end

---@param outputDir string
---@return string
function log.pathFor(outputDir)
	const name = "lde-build-" .. path.basename(outputDir) .. "-" .. util.hash(outputDir):sub(1, 8) .. ".log"
	return path.join(env.tmpdir(), name)
end

--- What to tell about a build that failed.
---@param reason string
---@param file string # The log.
---@param text string # What is in it.
---@return string
function log.describe(reason, file, text)
	return reason .. "\n  Full build output at " .. file .. (text ~= "" and "\n\n" .. text or "")
end

return log
