--- The version of the running lde. The build script of the `lde` package writes `lde.version`, so
--- there is none where lde-core runs on its own.
const hasVersion, version = pcall(require, "lde.version")

return hasVersion and type(version) == "string" and version or "0.11.2"
