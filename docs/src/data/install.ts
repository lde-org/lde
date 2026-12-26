export interface InstallCommand {
	id: string;
	name: string;
	/** Matches the user agent of the system. The first one is for all others. */
	pattern?: string;
	command: string;
	nightly: string;
}

export const INSTALL: InstallCommand[] = [
	{
		id: "unix",
		name: "Linux and macOS",
		command: "curl -fsSL https://lde.sh/install | sh",
		nightly: "curl -fsSL https://lde.sh/install | sh -s -- --nightly",
	},
	{
		id: "windows",
		name: "Windows",
		pattern: "Windows",
		command: `powershell -c "irm https://lde.sh/install.ps1 | iex"`,
		nightly: `iex "& {$(irm https://lde.sh/install.ps1)} --nightly"`,
	},
];
