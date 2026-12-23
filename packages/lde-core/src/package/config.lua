---@alias lde.Package.Config.Dependencies table<string, lde.Package.Config.Dependency>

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
---@field web { title: string?, files: string[]? }? # what `lde compile --target web` puts on the page
const Config = {}
Config.__index = Config

---@param conf lde.Package.Config
function Config.new(conf)
	return setmetatable(conf, Config) --[[@as lde.Package.Config]]
end

---@alias lde.Package.Config.FeatureFlag "windows" | "linux" | "macos" | string

---@class lde.Package.Config.BaseDependency
---@field name string? # The actual package name in the registry, when aliasing
---@field rockspec string? # Path to the rockspec file, relative to the dependency directory
---@field features lde.Package.Config.FeatureFlag[]? # Feature flags to enable for this dependency
---@field optional boolean? # If true, the dependency is not required for the project to run
---@field archive string? # lockfile pins can overlay an archive source onto any declared dep (see mergeLockedEntry)
---@field sha256 string? # expected SHA-256 of an archive source; a lockfile pin can overlay it onto any declared dep (see mergeLockedEntry)

---@class lde.Package.Config.GitDependency: lde.Package.Config.BaseDependency
---@field git string
---@field commit string?
---@field branch string?

---@class lde.Package.Config.PathDependency: lde.Package.Config.BaseDependency
---@field path string

---@class lde.Package.Config.RegistryDependency: lde.Package.Config.BaseDependency
---@field version string # Pinned version from the lde registry

---@class lde.Package.Config.LuarocksDependency: lde.Package.Config.BaseDependency
---@field luarocks string # Package name on luarocks.org
---@field version string? # Optional version constraint e.g. ">= 1.0"

---@class lde.Package.Config.ArchiveDependency: lde.Package.Config.BaseDependency
---@field archive string # URL to a .zip, .tar.gz, .tar.bz2, etc.
---@field sha256 string? # expected SHA-256 of the archive

---@alias lde.Package.Config.Dependency
--- | lde.Package.Config.GitDependency
--- | lde.Package.Config.PathDependency
--- | lde.Package.Config.RegistryDependency
--- | lde.Package.Config.LuarocksDependency
--- | lde.Package.Config.ArchiveDependency

return Config
