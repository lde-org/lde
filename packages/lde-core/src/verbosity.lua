--- How much lde prints. One table which everything shares, so setting a field reaches all of it.
const verbosity = {
	isVerbose = false,
	-- `lde ... --json` pipes a report to stdout; progress output must not mix in.
	isQuiet = false,
}

return verbosity
