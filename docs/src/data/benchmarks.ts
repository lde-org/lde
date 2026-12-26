/**
 * Seconds, as measured by tools/benchmarks on Ubuntu 22.04. Each tool has an empty home, and Lua 5.1 is installed:
 * without its development files, Lux compiles Lua each time.
 */
export const BENCHMARKS = [
	{
		name: "Busted, first time",
		results: [
			{ tool: "lde", time: 3.470 },
			{ tool: "luarocks", time: 12.146 },
			{ tool: "lx", time: 3.841 },
		],
	},
	{
		name: "Another project",
		results: [
			{ tool: "lde", time: 0.780 },
			{ tool: "luarocks", time: 5.205 },
			{ tool: "lx", time: 4.313 },
		],
	},
	{
		name: "Installed already",
		results: [
			{ tool: "lde", time: 0.007 },
			{ tool: "luarocks", time: 1.402 },
			{ tool: "lx", time: 0.007 },
		],
	},
	{
		name: "LuaFileSystem",
		results: [
			{ tool: "lde", time: 1.579 },
			{ tool: "luarocks", time: 2.134 },
			{ tool: "lx", time: 1.953 },
		],
	},
];
