import { ImageResponse } from "@vercel/og";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { shorten } from "./excerpt";

// The images of links in chats and feeds. Those are about 400 pixels wide there, a third of the size here, so
// nothing is smaller than 34, and everything says something about its page. X puts the title of the page over the
// bottom left corner, where there is only what may be covered.

const WIDTH = 1200;
const HEIGHT = 630;
const INK = "#07071c";
const PANEL = "#15153a";
const SOFT = "#c6c6e2";
const DIM = "#8f8fff";
const BLUE = "#1a1aff";

const read = (path: string) => readFileSync(join(process.cwd(), path));
const svg = (path: string) => `data:image/svg+xml;base64,${read(path).toString("base64")}`;
const gem = svg("src/assets/gem.svg");
const logo = svg("public/lde-nospace.svg");
const rubik = (weight: 500 | 600 | 700) => ({
	name: "Rubik",
	weight,
	style: "normal" as const,
	data: read(`node_modules/@fontsource/rubik/files/rubik-latin-${weight}-normal.woff`),
});
const fonts = [
	rubik(500),
	rubik(600),
	rubik(700),
	{ name: "Mono", weight: 500 as const, style: "normal" as const, data: read("node_modules/@fontsource/jetbrains-mono/files/jetbrains-mono-latin-500-normal.woff") },
];

type Style = Record<string, string | number>;
type Node = { type: string; props: Record<string, unknown> } | string;

const box = (style: Style, ...children: Node[]): Node => ({ type: "div", props: { style: { display: "flex", ...style }, children } });
const image = (src: string, size: number, style: Style): Node => ({ type: "img", props: { src, width: size, height: size, style } });
const moon = (size: number, right: number, top: number) => image(gem, size, { position: "absolute", right, top });

const brand = (section?: string) =>
	box(
		{ alignItems: "center", fontSize: 46, fontWeight: 700, letterSpacing: "-0.04em" },
		image(logo, 52, { marginRight: 16 }),
		"lde",
		...(section ? [box({ marginLeft: 22, paddingLeft: 22, borderLeft: `3px solid ${DIM}`, fontSize: 36, fontWeight: 500, letterSpacing: "0", color: SOFT }, section)] : []),
	);

/** As large as it can be in one or two lines. */
const title = (text: string, largest: number, width: number) => {
	const longestWord = Math.max(...text.split(" ").map((word) => word.length));
	const size = Math.min(largest, width / (longestWord * 0.58), (width / (text.length * 0.56)) * 1.9);
	return box({ fontSize: Math.floor(size), fontWeight: 600, lineHeight: 1, letterSpacing: "-0.04em", maxWidth: width }, text);
};

const text = (content: string, length: number, style: Style = {}) =>
	box({ marginTop: 26, fontSize: 38, lineHeight: 1.3, color: SOFT, maxWidth: 800, ...style }, shorten(content, length));

const command = (line: string, style: Style = {}) =>
	box(
		{ alignSelf: "flex-start", padding: "24px 34px", background: PANEL, fontFamily: "Mono", fontSize: 40, whiteSpace: "pre", ...style },
		box({ color: DIM, marginRight: 24, flexShrink: 0 }, "$"),
		box({ flexShrink: 0 }, line),
	);

const isShell = (language: string) => /^(sh|bash|powershell)$/.test(language);

/** The largest size for a line of code to fit. What is longer than that is cut off. */
const codeSize = (length: number, largest: number) => Math.max(32, Math.min(largest, Math.floor(1040 / (length * 0.6))));

function code({ language, lines }: { language: string; lines: string[] }) {
	const hasPrompt = isShell(language);
	// The font has only these characters. For others it would have to be fetched.
	const printable = (part: string) => part.replace(/[^ -~]/g, "");
	const shown = lines.slice(0, 6).map((line) => {
		const [, before, comment] = printable(line).match(/^(.*?)(?:\s*((?:#|--)\s.*))?$/)!;
		// A comment next to a command would be cut off.
		return hasPrompt && before ? { before, comment: undefined } : { before, comment };
	});
	const size = codeSize(Math.max(...shown.map((l) => l.before.length)) + 2, 40);
	const rows = shown.map(({ before, comment }) =>
		box(
			{ whiteSpace: "pre", height: size * 1.5 },
			...(hasPrompt && before ? [box({ color: DIM, flexShrink: 0, marginRight: size * 0.6 }, "$")] : []),
			...(before ? [box({ flexShrink: 0 }, before)] : []),
			...(comment ? [box({ flexShrink: 0, color: "#9a9ac4", marginLeft: before ? size * 1.2 : 0 }, comment)] : []),
		),
	);
	return box({ flexDirection: "column", padding: "32px 40px", background: PANEL, fontFamily: "Mono", fontSize: size, width: WIDTH, flexGrow: 1 }, ...rows);
}

function render(...children: Node[]) {
	return new ImageResponse(
		box({ position: "relative", width: "100%", height: "100%", overflow: "hidden", background: INK, color: "#fff", fontFamily: "Rubik", fontWeight: 500 }, ...children) as unknown as React.ReactElement,
		{ width: WIDTH, height: HEIGHT, fonts },
	);
}

const column = (style: Style, ...children: Node[]) =>
	box({ flexDirection: "column", width: "100%", height: "100%", padding: "56px 64px", ...style }, ...children);

export function home() {
	const line = (word: string) => box({}, box({ fontWeight: 700 }, word[0]), box({ color: DIM }, word.slice(1)));
	return render(
		moon(860, -200, -90),
		column(
			{ justifyContent: "center", paddingBottom: 72 },
			box({ flexDirection: "column", fontSize: 176, lineHeight: 0.9, letterSpacing: "-0.045em" }, line("Lua"), line("Done"), line("Easy")),
		),
	);
}

/** A page of the documentation, with the start of its first example. */
export function docs(page: { title: string; section: string; description?: string; code?: { language: string; lines: string[] } }) {
	if (!page.code) {
		return render(
			moon(620, -210, -190),
			column({}, brand(page.section), box({ flexDirection: "column", marginTop: 84 }, title(page.title, 124, 1000), ...(page.description ? [text(page.description, 130, { maxWidth: 940 })] : []))),
		);
	}
	const { language, lines } = page.code;
	if (isShell(language) && lines.length <= 2) {
		const [line] = lines.map((l) => l.replace(/\s+#\s.*$/, ""));
		return render(
			moon(620, -230, -190),
			column(
				{},
				brand(page.section),
				box({ marginTop: 64 }, title(page.title, 128, 1060)),
				// A long title takes two lines, and leaves no room.
				...(page.description && page.title.length <= 16 ? [text(page.description, 92, { marginTop: 22, maxWidth: 1000 })] : []),
				box({ marginTop: 36 }, command(line, { fontSize: codeSize(line.length + 4, 40) })),
			),
		);
	}
	return render(
		moon(560, -200, -230),
		column(
			{ padding: "56px 0 0 64px" },
			brand(page.section),
			box({ marginTop: 48 }, title(page.title, 104, 960)),
			box({ marginTop: 48, flexGrow: 1 }, code(page.code)),
		),
	);
}

export function blogPost(page: { title: string; description?: string; date: string }) {
	const version = page.title.match(/^Release v(\d+\.\d+)(\.\d+)?$/);
	if (!version) {
		return render(
			moon(560, -210, -200),
			column({}, brand("Blog"), box({ flexDirection: "column", marginTop: 72 }, title(page.title, 92, 1000), text(page.description ?? page.date, 120, { maxWidth: 960 }))),
		);
	}
	return render(
		moon(760, -170, -130),
		column(
			{},
			brand("Release"),
			box({ marginTop: 30, fontSize: 290, fontWeight: 700, lineHeight: 1, letterSpacing: "-0.06em" }, version[1], box({ color: "#a3a3ff", fontWeight: 500 }, version[2] ?? "")),
			...(page.description ? [text(page.description, 95, { marginTop: 8, maxWidth: 1000, color: "#fff" })] : []),
		),
	);
}

export function registryPackage(page: { name: string; description?: string }) {
	return render(
		moon(620, -230, -170),
		column(
			{},
			brand("Registry"),
			box({ marginTop: 52 }, title(page.name, 170, 1040)),
			...(page.description ? [text(page.description, 80, { marginTop: 18, maxWidth: 1000 })] : []),
			box({ marginTop: 36 }, command(`lde add ${page.name}`)),
		),
	);
}

export function registry(names: string[]) {
	return render(
		column({ width: 640 }, brand(), box({ marginTop: 120 }, title("Registry", 132, 600)), text("Packages for Lua, and yours next.", 80, { maxWidth: 480 })),
		box(
			{ position: "absolute", right: -30, top: -26, width: 610, flexWrap: "wrap", justifyContent: "flex-end" },
			...names.slice(0, 40).map((name, i) =>
				box({ margin: 6, padding: "14px 22px", fontSize: 34, background: [BLUE, "#1212dd", "#0000b0", "#0000cc", "#000090"][(i * 7) % 5] }, name),
			),
		),
	);
}

export function download() {
	return render(
		moon(700, -200, -170),
		column(
			{},
			brand(),
			box({ marginTop: 88 }, title("Download lde", 136, 1060)),
			box({ marginTop: 44 }, command("curl -fsSL https://lde.sh/install | sh", { fontSize: 38 })),
		),
	);
}

export function compare(results: { tool: string; time: number }[]) {
	const slowest = Math.max(...results.map((r) => r.time));
	return render(
		column(
			{ paddingBottom: 0 },
			brand(),
			box({ marginTop: 36, fontSize: 64, fontWeight: 600, letterSpacing: "-0.035em" }, "Installing busted"),
			box(
				{ flexDirection: "column", marginTop: 30 },
				...[...results].sort((a, b) => a.time - b.time).map(({ tool, time }) =>
					box(
						{ alignItems: "center", marginBottom: 22, fontSize: 42 },
						box({ width: 210 }, tool),
						box({ width: Math.round((time / slowest) * 660), height: 82, marginRight: 24, background: tool === "lde" ? BLUE : "#2f2f66" }),
						`${time.toFixed(1)} s`,
					),
				),
			),
		),
	);
}

/** A page with nothing more to show than what it is. */
export function simple(page: { title: string; description?: string }) {
	return render(
		moon(620, -210, -170),
		column({}, brand(), box({ flexDirection: "column", marginTop: 96 }, title(page.title, 128, 1000), ...(page.description ? [text(page.description, 110)] : []))),
	);
}
