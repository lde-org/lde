/** Seconds, as measured by .github/workflows/benchmark.yml. */
export const BENCHMARKS = [
	{
		name: "Busted (Cold)",
		results: [
			{ tool: "lde", time: 1.528 },
			{ tool: "luarocks", time: 6.131 },
			{ tool: "lx", time: 2.293 },
		],
	},
	{
		name: "Busted (Warm)",
		results: [
			{ tool: "lde", time: 0.009 },
			{ tool: "luarocks", time: 1.364 },
			{ tool: "lx", time: 0.007 },
		],
	},
	{
		name: "LuaFileSystem",
		results: [
			{ tool: "lde", time: 0.267 },
			{ tool: "luarocks", time: 0.824 },
			{ tool: "lx", time: 1.022 },
		],
	},
];
