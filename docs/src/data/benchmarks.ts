/**
 * Seconds, as measured by tools/benchmarks on Ubuntu 22.04. Each tool has an empty home, and Lua 5.1 is installed:
 * without its development files, Lux compiles Lua each time.
 */
export const BENCHMARKS = [
	{
		name: "Busted, first time",
		results: [
			{ tool: "lde", time: 2.268 },
			{ tool: "luarocks", time: 13.159 },
			{ tool: "lx", time: 3.234 },
		],
	},
	{
		name: "Another project",
		results: [
			{ tool: "lde", time: 0.043 },
			{ tool: "luarocks", time: 5.310 },
			{ tool: "lx", time: 2.969 },
		],
	},
	{
		name: "Installed already",
		results: [
			{ tool: "lde", time: 0.007 },
			{ tool: "luarocks", time: 1.042 },
			{ tool: "lx", time: 0.021 },
		],
	},
	{
		name: "LuaFileSystem",
		results: [
			{ tool: "lde", time: 0.997 },
			{ tool: "luarocks", time: 1.774 },
			{ tool: "lx", time: 3.455 },
		],
	},
];
