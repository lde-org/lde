---@alias lde.Package.Config.Dependencies table<string, lde.Dependency>

--- The config module table exposed as `lde.Package.Config`.
---@class lde.Package.ConfigClass
---@field new fun(conf: lde.Package.Config): lde.Package.Config

---@class lde.Package.Config
---@field name string
---@field version string
---@field description string?
---@field license string?
---@field authors string[]?
---@field tags string[]? # search keywords, lowercase (max 10)
---@field bin string?
---@field engine string?
---@field scripts table<string, string>?
---@field dependencies lde.Package.Config.Dependencies?
---@field devDependencies lde.Package.Config.Dependencies?
---@field features lde.Package.Config.FeatureDeclarations? # a flag and the entries it claims, as the manifest writes them
---@field web lde.webapp.Config? # what `lde compile --target web` puts on the page
const Config = {}
Config.__index = Config

---@param conf lde.Package.Config
function Config.new(conf)
	return setmetatable(conf, Config) --[[@as lde.Package.Config]]
end

---@alias lde.Package.Config.FeatureFlag "windows" | "linux" | "macos" | string

--- What one entry of "dependencies" says. One of `git`, `path`, `archive`, `luarocks` and `version` is set,
--- and says where the package comes from. A lockfile has the same entries, with what was found.
---@class lde.Dependency
---@field name string? # Of the package, if the entry has another one.
---@field git string?
---@field branch string?
---@field commit string?
---@field path string?
---@field archive string? # URL
---@field sha256 string? # Of the archive.
---@field luarocks string? # Name of a rock.
---@field version string? # In the registry of lde, or of the rock.
---@field rockspec string? # File or URL, for a package without lde.json.
---@field features lde.Package.Config.FeatureFlag[]?
---@field optional boolean? # Only used if a feature asks for it.
---@field exclude string[]? # Only in a lockfile: modules which features that are off leave out of a bundle.

return Config
