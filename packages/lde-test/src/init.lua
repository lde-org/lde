---@meta

---@alias lde.test.Result
--- | { name: string, ok: true, ms?: integer }
--- | { name: string, ok: false, error: string, ms?: integer }
--- | { name: string, ok: true, skipped: true }

---@class lde.TestReporter
---@field onFileStart? fun(file: string)
---@field onFileDone?  fun(file: string)
---@field onStart?     fun(name: string): any
---@field onPass?      fun(name: string, handle: any)
---@field onFail?      fun(name: string, err: string, handle: any, file?: string)
---@field onSkip?      fun(name: string)

--- Optional trailing context message is appended to the failure output.
---@class lde.test
---@field it fun(name: string, fn: fun())
---@field skip fun(name: string, fn: fun()?)
---@field afterEach fun(fn: fun())
---@field afterAll fun(fn: fun())
---@field run fun(reporter?: lde.TestReporter): lde.test.Result[]
---@field includes fun(haystack: string, needle: string, msg?: string)
---@field greater fun(a: number, b: number, msg?: string)
---@field less fun(a: number, b: number, msg?: string)
---@field greaterEqual fun(a: number, b: number, msg?: string)
---@field lessEqual fun(a: number, b: number, msg?: string)
---@field count fun(tbl: table): number
---@field match fun(actual: table, expected: table, msg?: string)
---@field errors fun(fn: fun(), expected?: any, msg?: string) # fn must throw; with expected, the error must match it
local test = {}

--- Runs the test only when `condition` is false; the callback is skipped otherwise.
---@param condition boolean
---@return fun(name: string, fn: fun())
---@guard condition false
function test.skipIf(condition) end

--- Runs the test only when `condition` is true; the callback is skipped otherwise.
---@param condition boolean
---@return fun(name: string, fn: fun())
---@guard condition true
function test.skipUnless(condition) end

--- Fails the test unless `value` is truthy; returns only when it is.
---@overload fun(value: false|nil, msg?: string): never
---@param value unknown
---@param msg string?
function test.truthy(value, msg) end

--- Fails the test unless `value` is falsy; returns only when it is.
---@overload fun(value: false|nil, msg?: string)
---@param value unknown
---@param msg string?
---@return never
function test.falsy(value, msg) end

--- Fails unless `a == b`. After it returns, `a` has `b`'s type (a literal or `nil` narrows exactly).
---@generic T
---@param a unknown
---@param b T
---@param msg string?
---@return asserts a is T
function test.equal(a, b, msg) end

--- Fails if `a == b`. For a singleton `b`, that value is removed from `a`'s type.
---@overload fun(a: nil, b: nil, msg?: string): never
---@overload fun(a: true, b: true, msg?: string): never
---@overload fun(a: false, b: false, msg?: string): never
---@param a unknown
---@param b unknown
---@param msg string?
function test.notEqual(a, b, msg) end

--- Fails unless the deep comparison holds. No narrowing: equal contents do not prove a class.
---@param a unknown
---@param b unknown
---@param msg string?
function test.deepEqual(a, b, msg) end

return test
