/** Markdown as plain text, for places which show no formatting. */
function plain(markdown: string): string {
	return markdown
		.replace(/!\[[^\]]*\]\([^)]*\)/g, "")
		.replace(/\[([^\]]*)\]\([^)]*\)/g, "$1")
		.replace(/[`*]|(?<!\w)_|_(?!\w)/g, "")
		.replace(/\s+/g, " ")
		.trim();
}

/** At most this many characters, without a cut word. */
export function shorten(text: string, length: number): string {
	if (text.length <= length) return text;
	return `${text.slice(0, length + 1).replace(/[\s,.:;-]*\s\S*$/, "")}…`;
}

/** The first paragraph of a page, or nothing if it starts with something else, like a list. */
export function excerpt(body: string): string | undefined {
	const blocks = body.replace(/^```[\s\S]*?^```/gm, "").split(/\n\s*\n/);
	const paragraph = blocks.map((b) => b.trim()).find((b) => /^[\w[`"']/.test(b) && !/^\d+\. /.test(b));
	return paragraph && plain(paragraph).replace(/:$/, ".");
}

/** The first lines of code of a page, if it has any that say something out of context. */
export function firstCode(body: string): { language: string; lines: string[] } | undefined {
	for (const [, language, code] of body.matchAll(/^```(\w+)[^\n]*\n([\s\S]*?)^```/gm)) {
		const lines = code.replace(/\t/g, "  ").split("\n").filter((line) => line.trim() && !/^\s*#/.test(line));
		// Of a session with a prompt, only what is typed says something.
		const typed = lines.filter((line) => line.startsWith("~> ")).map((line) => line.slice(3));
		if (typed.length > 0) return { language, lines: typed };
		if (language === "text" || lines.length === 0 || lines[0].trim() === "{") continue;
		return { language, lines };
	}
}
