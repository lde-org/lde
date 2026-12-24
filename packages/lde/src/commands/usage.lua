-- Single source of truth for `lde help` and shell completions; kept pure data for cheap loading.

---@class lde.CommandOption
---@field arg? string # placeholder shown after the flag (e.g. "url" for --git)
---@field desc string

---@class lde.CommandSpec
---@field usage string
---@field description string
---@field arguments? string
---@field options? table<string, lde.CommandOption>

---@type table<string, lde.CommandSpec>
local commands = {
	help = {
		usage = "lde help [<command>]",
		description = "Show help for a command, or the full command list.",
		arguments = "<command>  Show detailed help for this command",
	},
	run = {
		usage = "lde run [--target web] [<script>] [-- <args>...]",
		description = "Run the project's entry point (src/init.lua or bin), a named script from lde.json, or a Lua file.",
		arguments = "<script>  Entry point, script name, or path to a Lua file. Args after -- are passed to the script.",
		options = {
			["--hot"] = { desc = "Hot-reload: patch require() caches and re-run in the same state (exposes package.hot)" },
			["--watch"] = { desc = "Re-run on file changes (fresh state each run)" },
			["--target"] = { arg = "target", desc = "Only web: build the project for browsers and serve it on this machine. With --watch, open pages load again after a change" },
			["--port"] = { arg = "port", desc = "With --target web: the port to serve on (default: 8080, or the next free one)" },
			["--profile"] = { desc = "Print a flat call profile on exit" },
			["--flamegraph"] = { arg = "file", desc = "Also write a flamegraph HTML file (default: profile.html)" },
			["--json"] = { arg = "file", desc = "Also write the profile data as JSON (default: profile.json)" },
			["--memprof"] = { desc = "Report allocation sites, leak suspects and retained memory" },
			["--memgraph"] = { arg = "file", desc = "Also write an HTML graph of memory over time (default: memory.html)" },
			["--jit"] = { desc = "JIT diagnostics: report trace aborts (code that could not be JIT-compiled) with source locations and reasons, plus a summary on exit" },
		},
	},
	x = {
		usage = "lde x <name>[@<version>] [--offline] [args...]",
		description = "Run a package from the registry, a git repo, or a local path without adding it as a dependency.",
		arguments = "<name>  Registry name, rocks:<name>, or a git shorthand (gh:owner/repo, gh:<pkg>@owner/repo for a monorepo package, github:owner/repo, codeberg:owner/repo, gitlab:owner/repo)",
		options = {
			["--git"] = { arg = "url", desc = "Run a package cloned from a git repository" },
			["--path"] = { arg = "dir", desc = "Run a package from a local directory" },
			["--offline"] = { desc = "Resolve from the local cache only; fail instead of updating the registry" },
		},
	},
	search = {
		usage = "lde search <query> [--all]",
		description = "Search package names and descriptions in the lde registry and on luarocks (rocks marked with a rock emoji); rocks:<query> searches luarocks only.",
		arguments = "<query>  Substring matched against package names and descriptions; rocks:<query> searches luarocks only",
		options = {
			["--all"] = { desc = "Show every match instead of the first 10 (still scrollable interactively)" },
		},
	},
	repl = {
		usage = "lde repl",
		description = "Start an interactive LuaJIT REPL in the project context.",
	},
	test = {
		usage = "lde test [<filter>...]",
		description = "Run all *.test.lua files (Teal .tl tests are compiled first), or every package's tests when run outside a package.",
		arguments = "<filter>  Optional glob patterns limiting which test files run",
		options = {
			["--watch"] = { desc = "Re-run tests on file changes" },
			["--coverage"] = { desc = "Print a per-file line coverage report" },
			["--json"] = { arg = "file", desc = "Also write the coverage report as JSON (default: coverage.json; implies --coverage)" },
			["--jobs"] = { arg = "n", desc = "Test files (and packages) to run at once (default: one per CPU, max 8; 1 disables)" },
		},
	},
	new = {
		usage = "lde new [<name>] [--type <blank|library>] [--language <lua|teal>] [--name <pkg>]",
		description = "Create a new project directory with a package skeleton. Prompts interactively for the project name, type, language, and package name; flags skip the prompts.",
		arguments = "<name>  Project name, also used as the directory name (prompted for when omitted)",
		options = {
			["--type"] = { arg = "blank|library", desc = "Scaffold a blank runnable app or a library module (default: blank)" },
			["--language"] = { arg = "lua|teal", desc = "Entry point language; teal adds a check script and tlconfig.lua (default: lua)" },
			["--name"] = { arg = "pkg", desc = "Manifest name (default: the directory name)" },
		},
	},
	init = {
		usage = "lde init [<path>] [--type <blank|library>] [--language <lua|teal>] [--name <pkg>]",
		description = "Initialize a directory as an lde project (defaults to the current directory). Prompts for project type, language, and package name interactively, unless flags are given.",
		arguments = "<path>  Directory to initialize (default: current directory)",
		options = {
			["--type"] = { arg = "blank|library", desc = "Scaffold a blank runnable app or a library module (default: blank)" },
			["--language"] = { arg = "lua|teal", desc = "Entry point language; teal adds a check script and tlconfig.lua (default: lua)" },
			["--name"] = { arg = "pkg", desc = "Manifest name (default: the directory name)" },
		},
	},
	upgrade = {
		usage = "lde upgrade",
		description = "Upgrade lde to the latest version.",
		options = {
			["--force"] = { desc = "Upgrade even when already on the latest version" },
			["--nightly"] = { desc = "Upgrade to the nightly build" },
			["--version"] = { arg = "version", desc = "Upgrade to a specific version" },
		},
	},
	sync = {
		usage = "lde sync [--locked] [--production] [--timings [--json]]",
		description = "Install the project's dependencies.",
		options = {
			["--locked"] = { desc = "Install only what is recorded in the lockfile" },
			["--production"] = { desc = "Skip dev dependencies" },
			["--timings"] = { desc = "Write a build timings HTML report to target/timings.html" },
			["--json"] = { desc = "With --timings: write the report as JSON (target/timings.json) instead of HTML" },
		},
	},
	install = {
		usage = "lde install [<name>[@<version>]]",
		description = "Install the current project's dependencies, or install a tool to PATH via --git, --path, rocks:, or a git shorthand (gh:owner/repo).",
		options = {
			["--git"] = { arg = "url", desc = "Install a tool from a git repository" },
			["--path"] = { arg = "dir", desc = "Install a tool from a local directory" },
			["--production"] = { desc = "Skip dev dependencies" },
		},
	},
	uninstall = {
		usage = "lde uninstall <name>",
		description = "Uninstall a tool from PATH.",
		arguments = "<name>  Name of the installed tool",
	},
	add = {
		usage = "lde add <name>[@<version>]... [--git <url> | --path <dir>]",
		description = "Add a dependency to lde.json. Always use this instead of editing the manifest by hand, so the lockfile stays in sync.",
		arguments = "<name>  Dependency key; rocks:<name> adds a luarocks dep, and a git shorthand (gh:owner/repo or gh:<pkg>@owner/repo) adds a git dep",
		options = {
			["--dev"] = { desc = "Add to devDependencies" },
			["--git"] = { arg = "url", desc = "Add a git dependency (commit auto-pinned)" },
			["--path"] = { arg = "dir", desc = "Add a local path dependency" },
			["--branch"] = { arg = "branch", desc = "With --git: use a specific branch" },
			["--commit"] = { arg = "sha", desc = "With --git: pin a specific commit" },
			["--version"] = { arg = "version", desc = "Registry dependency version or range (defaults to newest, saved as ^<version>)" },
		},
	},
	remove = {
		usage = "lde remove <name>...",
		description = "Remove a dependency from lde.json.",
		arguments = "<name>  Dependency key to remove",
	},
	tree = {
		usage = "lde tree [--why <name>]",
		description = "Show the dependency tree. --why highlights the chain that pulls in <name> and dims the rest.",
		options = {
			["--why"] = { arg = "name", desc = "Highlight the dependency chain leading to <name>; everything else is dimmed" },
		},
	},
	update = {
		usage = "lde update [<name>]",
		description = "Update dependencies to their latest versions.",
		arguments = "<name>  Only update this dependency",
	},
	outdated = {
		usage = "lde outdated",
		description = "Show dependencies with newer versions available.",
	},
	publish = {
		usage = "lde publish [--archive <url>] [--sha256 <hash>] [--dry-run]",
		description = "Publish the current package to the lde registry by opening a pull request on GitHub.",
		options = {
			["--archive"] = { arg = "url", desc = "Publish this version from a tarball URL instead of the current git commit" },
			["--sha256"] = { arg = "hash", desc = "Expected SHA-256 of --archive (computed when omitted)" },
			["--dry-run"] = { desc = "Print the authorization check and generated portfile without pushing anything" },
		},
	},
	login = {
		usage = "lde login",
		description = "Log in to GitHub with the device flow. Required to publish packages.",
	},
	logout = {
		usage = "lde logout",
		description = "Remove the stored GitHub session.",
	},
	compile = {
		usage = "lde compile [--outfile <path>] [--target <target>] [--shared] [--timings [--json]]",
		description = "Compile the current project into a single executable, or a shared library with --shared.",
		options = {
			["--outfile"] = { arg = "path", desc = "Output path (defaults to ./<project-name>)" },
			["--shared"] = { desc = "Build a shared library (.so/.dll/.dylib) exporting the project's ---@export functions" },
			["--target"] = { arg = "target", desc = "Cross-compile for a release target (linux-x86-64, linux-aarch64, windows-x86-64, windows-aarch64, macos-x86-64, macos-aarch64, freebsd-x86-64, freebsd-aarch64, android-aarch64, android-x86-64, android-aarch64-apk, android-x86-64-apk, android-aarch64-aab, android-x86-64-aab, ios-aarch64, ios-aarch64-app, ios-sim-aarch64, ios-sim-aarch64-app, ios-sim-x86-64, ios-sim-x86-64-app, web); defaults to the host" },
			["--timings"] = { desc = "Write a build timings HTML report to target/timings.html" },
			["--json"] = { desc = "With --timings: write the report as JSON (target/timings.json) instead of HTML" },
		},
	},
	bundle = {
		usage = "lde bundle [--outfile <path>] [--target <target>] [--bytecode]",
		description = "Bundle the current project into a single Lua file.",
		options = {
			["--outfile"] = { arg = "path", desc = "Output path (defaults to ./<name>.lua, or ./<name>-<target>.lua with --target)" },
			["--target"] = { arg = "target", desc = "Build native dependencies for another platform and embed those (e.g. android-aarch64, windows-x86-64, ios-sim-aarch64)" },
			["--bytecode"] = { desc = "Precompile bundled modules to bytecode" },
		},
	},
	bloat = {
		usage = "lde bloat [--binary [<path>]] [--json [<path>]]",
		description = "Build the project and show what makes up the compiled bundle: a proportional bar and per-dependency, per-file sizes as a percentage of the total. Interactive in a terminal (↑/↓ select, enter expands a dependency).",
		options = {
			["--binary"] = { arg = "path", desc = "Also show the LuaJIT runtime share against a compiled executable (default: ./<name> from a previous lde compile)" },
			["--json"] = { arg = "path", desc = "Print the report as JSON (default: stdout; a path writes to that file)" },
		},
	},
	completion = {
		usage = "lde completion <bash|zsh|fish>",
		description = "Print a shell completion script. Add it to your shell rc, e.g. eval \"$(lde completion bash)\".",
		arguments = "<shell>  One of: bash, zsh, fish",
	},
}

---@type table<string, string> # alias -> canonical command
local aliases = {
	i = "install",
}

-- Global flags valid anywhere (also offered after a command by the completions).
---@type table<string, lde.CommandOption>
local globalFlags = {
	["--help"] = { desc = "Show help" },
	["--version"] = { desc = "Show the lde version" },
	["-v"] = { desc = "Show the lde version (alias for --version)" },
	["--cwd"] = { arg = "dir", desc = "Change working directory before running" },
	["-C"] = { arg = "dir", desc = "Change working directory (alias for --cwd)" },
	["--tree"] = { arg = "dir", desc = "Use <dir> as the global lde directory" },
	["--verbose"] = { desc = "Stream full build/install output (default: compact progress + summary)" },
}

-- Global flags that only make sense before a command.
---@type table<string, lde.CommandOption>
local topLevelFlags = {
	["--lua"] = { desc = "Run the lde binary as a plain Lua interpreter" },
	["-e"] = { arg = "code", desc = "Run a Lua expression in the project context" },
	["--setup"] = { desc = "Set up PATH and install helper binaries" },
	["--update-path"] = { desc = "Add lde's directories to PATH" },
	["--ensure-mingw"] = { desc = "Install the MinGW toolchain (Windows)" },
}

-- Flags whose value is a directory (shells complete directories for these).
local dirFlags = { "-C", "--cwd", "--tree", "--path" }

local fileFlags = { "--outfile" }

-- Value-taking flags: completion suppresses suggestions at the value position.
local valueFlags = { "-C", "--cwd", "--tree", "--path", "--git", "--branch", "--commit", "--version", "--outfile", "--flamegraph", "--type", "--language", "--name", "--target", "--archive", "--sha256" }

-- Known values for these flags; the completion backend offers them at the value position.
---@type table<string, string[]>
local flagValues = {
	["--target"] = { "linux-x86-64", "linux-aarch64", "windows-x86-64", "windows-aarch64", "macos-x86-64", "macos-aarch64", "freebsd-x86-64", "freebsd-aarch64", "android-aarch64", "android-x86-64", "android-aarch64-apk", "android-x86-64-apk", "android-aarch64-aab", "android-x86-64-aab", "ios-aarch64", "ios-aarch64-app", "ios-sim-aarch64", "ios-sim-aarch64-app", "ios-sim-x86-64", "ios-sim-x86-64-app", "web" },
}

-- Canonical command names in display order.
local names = { "help", "run", "x", "search", "repl", "test", "new", "init", "upgrade", "sync", "install", "uninstall", "add", "remove", "tree", "update", "outdated", "publish", "login", "logout", "compile", "bundle", "bloat", "completion" }

local completionNames = {}
for _, name in ipairs(names) do
	completionNames[#completionNames + 1] = name
end
for alias in pairs(aliases) do
	completionNames[#completionNames + 1] = alias
end
table.sort(completionNames)

return {
	commands = commands,
	aliases = aliases,
	globalFlags = globalFlags,
	topLevelFlags = topLevelFlags,
	dirFlags = dirFlags,
	fileFlags = fileFlags,
	valueFlags = valueFlags,
	flagValues = flagValues,
	names = names,
	completionNames = completionNames,
}
