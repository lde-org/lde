import { useState, useEffect } from "preact/hooks";
import Registry from "./Registry.tsx";
import PackageDetail from "./PackageDetail.tsx";

function getPackageName(): string | null {
	const match = window.location.pathname.match(/^\/registry\/([^/]+)\/?$/);
	const name = match ? match[1] : null;
	return name && name !== "publish" ? name : null;
}

const DOC_LINKS = [
	{
		label: "How it works",
		href: "/docs/registry/getting-started/introduction",
	},
	{
		label: "Publishing guide",
		href: "/docs/registry/guides/publish",
	},
	{
		label: "Custom registries",
		href: "/docs/general/misc/custom-registry",
	},
];

const COMPARISON = [
	"You get to choose your own host. The registry is just a convenience to find your package.",
	"Reads are static; writes go through GitHub, so GitHub owns authentication, audit, and abuse protection.",
	"You go straight to the sauce instead of relying on a slow middleman.",
	"The simplicity of lde projects is not well supported by LuaRocks' explicit per-file listings.",
];

export default function RegistryPage({ name }: { name?: string }) {
	// The Astro route resolves the slug, so the server-rendered view already
	// matches the URL — no list→detail layout swap when the page hydrates.
	const [packageName, setPackageName] = useState<string | null>(name ?? null);

	useEffect(() => {
		if (!name) {
			setPackageName(getPackageName());
		}
	}, [name]);

	if (packageName) {
		return (
			<div class="px-4 md:px-8 pt-10 pb-24 max-w-7xl mx-auto w-full">
				<a
					href="/registry"
					class="inline-flex items-center gap-1.5 text-sm text-black/50 dark:text-white/70 hover:text-blue-500 transition-colors mb-8"
				>
					<svg
						xmlns="http://www.w3.org/2000/svg"
						class="size-3.5"
						viewBox="0 0 24 24"
						fill="none"
						stroke="currentColor"
						stroke-width="2.5"
						stroke-linecap="round"
						stroke-linejoin="round"
					>
						<polyline points="15 18 9 12 15 6" />
					</svg>
					Registry
				</a>
				<PackageDetail name={packageName} />
			</div>
		);
	}

	return (
		<div class="px-4 md:px-8 pt-16 md:pt-24 pb-24 max-w-7xl mx-auto w-full">
			{/* Hero */}
			<div class="mb-10">
				<h1 class="text-page font-semibold">
					Registry
				</h1>
				<p class="mt-5 text-xl text-gray-400">
					Packages for lde. Rocks from LuaRocks work next to them.
				</p>
				<div class="mt-6 flex flex-wrap items-center gap-x-6 gap-y-3">
					{DOC_LINKS.map((link) => (
						<a
							key={link.href}
							href={link.href}
							class="inline-flex items-center gap-1.5 text-sm font-medium text-blue-500 hover:text-blue-400 transition-colors"
						>
							{link.label}
							<svg
								xmlns="http://www.w3.org/2000/svg"
								class="size-3.5"
								viewBox="0 0 24 24"
								fill="none"
								stroke="currentColor"
								stroke-width="2"
								stroke-linecap="round"
								stroke-linejoin="round"
							>
								<path d="M5 12h14" />
								<path d="m12 5 7 7-7 7" />
							</svg>
						</a>
					))}
				</div>
			</div>

			<Registry />

			{/* Comparison */}
			<section class="mt-24">
				<div class="mb-8">
					<h2 class="text-3xl font-semibold tracking-tight">
						Why another registry?
					</h2>
				</div>
				<ul class="grid md:grid-cols-2 gap-px">
					{COMPARISON.map((point) => (
						<li key={point} class="bg-gray-900 p-6 text-gray-300 leading-relaxed">{point}</li>
					))}
				</ul>
			</section>
		</div>
	);
}
