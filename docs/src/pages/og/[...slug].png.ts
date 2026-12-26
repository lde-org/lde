import type { APIRoute, GetStaticPaths } from "astro";
import { getCollection } from "astro:content";
import { BENCHMARKS } from "../../data/benchmarks";
import { excerpt, firstCode } from "../../lib/excerpt";
import * as preview from "../../lib/preview";

const SECTIONS: Record<string, string> = {
	general: "Guide",
	runtime: "Runtime",
	"test-runner": "Test runner",
	bundler: "Bundler",
	"package-manager": "Package manager",
	registry: "Registry",
};

type Render = () => Response;

export const getStaticPaths: GetStaticPaths = async () => {
	const [posts, docs, packages] = await Promise.all([
		getCollection("blog"),
		getCollection("docs"),
		// Packages published after this have the image of the registry until the next build.
		fetch("https://raw.githubusercontent.com/lde-org/registry/refs/heads/dist/index.json", {
			signal: AbortSignal.timeout(10_000),
		})
			.then((response) => (response.ok ? response.json() : []))
			.catch(() => []) as Promise<{ name: string; description: string | null }[]>,
	]);

	const pages: [string, Render][] = [
		["index", preview.home],
		["download", preview.download],
		["compare", () => preview.compare(BENCHMARKS[0].results)],
		["registry", () => preview.registry(packages.map((pkg) => pkg.name))],
		["blog", () => preview.simple({ title: "Blog", description: "What is new in lde, and how it is made." })],
		["registry/publish", () => preview.simple({ title: "Publish a package", description: "From your project to everyone, with one command." })],
		["registry/claim", () => preview.simple({ title: "Claim a namespace", description: "One place for all of your packages." })],
		...posts.map((post): [string, Render] => [
			`blog/${post.id}`,
			() => preview.blogPost({
				title: post.data.title,
				description: post.data.description,
				date: post.data.published.toLocaleDateString("en-US", { year: "numeric", month: "long", day: "numeric", timeZone: "UTC" }),
			}),
		]),
		...docs.map((entry): [string, Render] => [
			`docs/${entry.id}`,
			() => preview.docs({
				title: entry.data.title,
				section: SECTIONS[entry.id.split("/")[0]] ?? "Docs",
				description: excerpt(entry.body ?? ""),
				code: firstCode(entry.body ?? ""),
			}),
		]),
		...packages.map((pkg): [string, Render] => [
			`registry/${pkg.name}`,
			() => preview.registryPackage({ name: pkg.name, description: pkg.description ?? undefined }),
		]),
	];
	return pages.map(([slug, render]) => ({ params: { slug }, props: { render } }));
};

export const GET: APIRoute = ({ props }) => (props as { render: Render }).render();
