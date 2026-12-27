--- Runs the tests of LuaRocks against the commands of lde. See README.md.
---
--- It is two programs in one: the one you start, and what the tests start instead of `luarocks`.
const env = require("env")

const isStandIn = env.var("LDE_SUITE_LOG") ~= nil
const main = require(isStandIn and "luarocks-suite.command" or "luarocks-suite.runner") --[[@as fun(words: string[]): integer]]
os.exit(main({ ... }))
