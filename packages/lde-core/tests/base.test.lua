const test = require("lde-test")
const env = require("env")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const timings = require("lde-core.base.timings")
const highlight = require("lde-core.base.highlight")
const ansi = require("ansi")

test.it("a path is shown the way one would type it", function()
	const here = assert(env.cwd())
	test.equal(console.path(here), ".")
	test.equal(console.path(here .. "/src/init.lua"), "src/init.lua")
	test.equal(console.path(here .. "-other/file"):sub(-11), "-other/file")
	test.equal(console.path("/somewhere/else"), "/somewhere/else")
end)

test.it("a raised error keeps its message and hint, also when raised again", function()
	const _, first = pcall(errors.raise, "gone", { hint = "look elsewhere" })
	const _again, second = pcall(errors.raise, first)
	test.truthy(errors.isKnown(second))
	test.equal(errors.message(second), "gone")
	test.falsy(errors.isKnown("gone"))
end)

test.it("broken JSON is a message, not an error", function()
	for _, text in ipairs({ "", "{", "[1", '{"a": "\\u12"}', "12" }) do
		const value, err = json.decode(text)
		test.equal(value, nil)
		test.truthy(err)
	end
end)

test.it("the same values are always the same text", function()
	test.equal(json.encode({ b = 1, a = { "x", true }, c = {}, d = { z = "\n\"", y = -0.5 } }),
		'{\n\t"a": [\n\t\t"x",\n\t\ttrue\n\t],\n\t"b": 1,\n\t"c": [],\n\t"d": {\n\t\t"y": -0.5,\n\t\t"z": "\\n\\""\n\t}\n}\n')
	const ordered = json.asOrdered({})
	test.equal(json.encode(ordered), "{}\n")
	for _, name in ipairs({ "z", "a", "m", "b" }) do json.setField(ordered, name, 1) end
	json.setField(ordered, "a", nil)
	json.setField(ordered, "a", 2)
	test.equal(json.encode(ordered):gsub("%s", ""), '{"z":1,"m":1,"b":1,"a":2}')
	test.deepEqual(json.decode(json.encode(ordered)), ordered)
end)

test.it("highlighting changes only colors", function()
	const wasColored = ansi.isColored
	ansi.isColored = true
	const line = [[local name = "a -- b" .. 0x1F -- why]]
	const colored = highlight(line)
	ansi.isColored = wasColored
	test.equal(ansi.strip(colored), line)
	test.includes(colored, '\27[32m"a -- b"')
end)

test.it("timings know what ran at the same time", function()
	timings.begin({ command = "sync" })
	const first, second = timings.start("a", "build"), timings.start("b", "build")
	timings.finish(first)
	timings.finish(second)
	const data = timings.data()
	timings.reset()
	test.equal(#data.units, 2)
	test.equal(data.maxParallelism, 2)
	test.equal(timings.start("c", "build"), nil, "nothing is recorded any more")
end)
