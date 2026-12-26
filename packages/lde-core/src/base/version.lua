--- The version of the running lde. The build script of the `lde` package writes `lde.version`, so
--- there is none where lde-core runs on its own.
const hasVersion, found = pcall(require, "lde.version")
const version = hasVersion and type(found) == "string" and found or "0.11.2" ---@type string

return version
