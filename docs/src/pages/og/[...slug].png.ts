import { ImageResponse } from "@vercel/og";
import type { APIRoute, GetStaticPaths } from "astro";
import { getCollection } from "astro:content";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const read = (path: string) => readFileSync(join(process.cwd(), path));
const svg = (path: string) => `data:image/svg+xml;base64,${read(path).toString("base64")}`;
const gem = svg("src/assets/gem.svg");
const logo = svg("public/lde-nospace.svg");
const font = (weight: 500 | 700) => ({
	name: "Rubik",
	weight,
	style: "normal" as const,
	data: read(`node_modules/@fontsource/rubik/files/rubik-latin-${weight}-normal.woff`),
});
const options = { width: 1200, height: 630, fonts: [font(500), font(700)] };

const box = (style: Record<string, unknown>, ...children: unknown[]) => ({
	type: "div",
	props: { style: { display: "flex", ...style }, children },
});
const image = (src: string, size: number, style = {}) => ({ type: "img", props: { src, width: size, height: size, style } });

export const getStaticPaths: GetStaticPaths = async () => {
	const [blogPosts, docEntries] = await Promise.all([
		getCollection("blog"),
		getCollection("docs"),
	]);

	const blog = blogPosts.map((post) => ({
		params: { slug: `blog/${post.id}` },
		props: {
			title: post.data.title,
			description: post.data.description ?? "",
			date: post.data.published.toLocaleDateString("en-US", {
				year: "numeric",
				month: "long",
				day: "numeric",
				timeZone: "UTC",
			}),
			index: false,
		},
	}));

	const docs = docEntries.map((entry) => {
		const body = entry.body ?? "";
		const firstParagraph =
			body
				.split("\n")
				.find((l) => l.trim() && !l.startsWith("#"))
				?.trim() ?? "";
		return {
			params: { slug: `docs/${entry.id}` },
			props: {
				title: entry.data.title,
				description: firstParagraph,
				date: "",
				index: false,
			},
		};
	});

	// Packages published after this have the image of the registry until the next build.
	const index = await fetch("https://raw.githubusercontent.com/lde-org/registry/refs/heads/dist/index.json", {
		signal: AbortSignal.timeout(10_000),
	})
		.then((response) => (response.ok ? response.json() : []))
		.catch(() => []) as { name: string; description: string | null }[];
	const packages = index.map((pkg) => ({
		params: { slug: `registry/${pkg.name}` },
		props: { title: pkg.name, description: pkg.description ?? "", date: "", index: false },
	}));

	const pages = [
		{
			params: { slug: "index" },
			props: {
				title: "lde",
				description:
					"The runtime, package manager, test runner and compiler for Lua, in one download.",
				date: "",
				index: true,
			},
		},
		{
			params: { slug: "blog" },
			props: {
				title: "Blog",
				description: "News and updates from the lde team.",
				date: "",
				index: false,
			},
		},
		{
			params: { slug: "docs" },
			props: {
				title: "Documentation",
				description: "Learn how to use lde.",
				date: "",
				index: false,
			},
		},
		{
			params: { slug: "registry" },
			props: {
				title: "Registry",
				description: "Browse and discover Lua packages for lde.",
				date: "",
				index: false,
			},
		},
		{
			params: { slug: "download" },
			props: { title: "Download", description: "One file with everything in it.", date: "", index: false },
		},
		{
			params: { slug: "compare" },
			props: { title: "How lde compares", description: "Next to LuaRocks and Lux.", date: "", index: false },
		},
		{
			params: { slug: "registry/publish" },
			props: { title: "Publish a package", description: "", date: "", index: false },
		},
		{
			params: { slug: "registry/claim" },
			props: { title: "Claim a namespace", description: "", date: "", index: false },
		},
	];

	return [...blog, ...docs, ...packages, ...pages];
};

export const GET: APIRoute = async ({ props }) => {
	const { title, description, date, index } = props as {
		title: string;
		description: string;
		date: string;
		index: boolean;
	};

	const line = (word: string) =>
		box({}, box({ fontWeight: 700 }, word[0]), box({ fontWeight: 500, color: "#8f8fff" }, word.slice(1)));

	const content = index
		? [
				box({ flexDirection: "column", fontSize: 144, lineHeight: 0.92, letterSpacing: "-0.045em" }, line("Lua"), line("Done"), line("Easy")),
				box({ marginTop: 32, fontSize: 30, lineHeight: 1.35, color: "#b4b4d8", maxWidth: 560 }, description),
			]
		: [
				box({ alignItems: "center", fontSize: 40, fontWeight: 700, letterSpacing: "-0.04em" }, image(logo, 44, { marginRight: 16 }), "lde"),
				box({ marginTop: "auto", fontSize: title.length > 24 ? 72 : 96, fontWeight: 700, lineHeight: 1.02, letterSpacing: "-0.035em", maxWidth: 820 }, title),
				box(
					{ marginTop: 28, fontSize: 30, lineHeight: 1.35, color: "#b4b4d8", maxWidth: 760 },
					date || (description.length > 130 ? `${description.slice(0, 127)}...` : description),
				),
			];

	return new ImageResponse(
		box(
			{ width: "100%", height: "100%", background: "#07071c", color: "#fff", fontFamily: "Rubik", fontWeight: 500, position: "relative" },
			image(gem, index ? 760 : 560, { position: "absolute", right: index ? -190 : -200, top: index ? -110 : -170 }),
			box({ flexDirection: "column", justifyContent: index ? "center" : "flex-start", width: "100%", height: "100%", padding: index ? "48px 72px" : 72 }, ...content),
		) as unknown as React.ReactElement,
		options,
	);
};
