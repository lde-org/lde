const test = require("lde-test")

const features = require("lde-core.package.features")
const sea = require("sea")

test.it("web: the target turns on the web flag and no other platform", function()
	features.setTarget(assert(sea.getTarget("web")))
	const flags = features.platformFlags({ linux = {}, unix = {}, web = {} })
	features.setTarget(nil)
	test.equal(#flags, 1)
	test.equal(flags[1], "web")
end)
