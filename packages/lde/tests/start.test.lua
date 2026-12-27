--- What `lde` alone loads, as it has to start within a millisecond.
const test = require("lde-test")
const clap = require("clap")

test.it("the overview needs neither the other commands nor what installs packages", function()
	const realPrint = print
	local lines = 0
	_G.print = function() lines += 1 end
	const isDone, err = pcall(function() require("lde.cli.list").get("help").run(clap.parse({})) end)
	_G.print = realPrint
	test.truthy(isDone, tostring(err))
	test.greater(lines, 20)

	for name in pairs(package.loaded) do
		test.falsy(name:find("^lde%.commands%.") and name ~= "lde.commands.help", name)
		test.falsy(name:find("^lde%-core%.") and not name:find("^lde%-core%.base%."), name)
		test.falsy(name == "json" or name == "fs" or name == "sea", name)
	end
end)
