import { useState, useEffect, useMemo } from "preact/hooks";
import DOMPurify from "dompurify";
import { CopyButton } from "./CopyButton";
import OwnerManager from "./OwnerManager";
import PackageFiles from "./PackageFiles";
import VersionList, { VERSION_ACTION } from "./VersionList";
import { usePortfile, versionCommit, versionGit } from "../hooks/usePortfile";
import { useRegistry } from "../hooks/useRegistry";
import { highlightCodeBlocks } from "../lib/highlight";
import { createReadmeMarked } from "../lib/readmeMarked";
import { joinRepoPath, resolvePackageDir } from "../lib/packageRoot";
import { cachedFetch, readCache, writeCache } from "../lib/cache";
import { fetchFileTree, parseGitUrl, repoFileUrl, repoReadmeUrl, repoWebUrl, SHA_RE, TREE_TTL, type Host, type Repo } from "../lib/repo";
import { latestVersion } from "../lib/versions";

function parseAuthor(author: string) {
	const match = author.match(/^(.*?)\s*<([^>]+)>\s*$/);
	if (match) return { name: match[1].trim(), email: match[2] };
	return { name: author, email: null };
}

function formatDate(iso: string) {
	return new Date(iso).toLocaleDateString("en-US", {
		year: "numeric",
		month: "short",
		day: "numeric",
	});
}

// Rewrite a relative README image path to its raw host URL at the pinned ref.
// Absolute URLs, anchors, and data: URIs are left untouched. A path starting
// with "/" is relative to the repo root, since that is how the hosts read it;
// anything else is relative to the directory the README lives in.
function resolveAssetUrl(
	href: string,
	repo: Repo | null,
	ref: string,
	dir: string,
): string {
	if (
		!repo ||
		/^(https?:)?\/\//.test(href) ||
		href.startsWith("data:") ||
		href.startsWith("#")
	)
		return href;
	const fromRoot = href.startsWith("/");
	const clean = href.replace(/^\/+/, "");
	return repoFileUrl(repo, ref, fromRoot ? clean : joinRepoPath(dir, clean));
}

// Rewrite a relative README link to its host blob URL at the pinned ref.
function resolveLinkUrl(
	href: string,
	repo: Repo | null,
	ref: string,
	dir: string,
): string {
	if (
		!repo ||
		/^(https?:)?\/\//.test(href) ||
		href.startsWith("mailto:") ||
		href.startsWith("tel:") ||
		href.startsWith("data:") ||
		href.startsWith("#")
	)
		return href;
	const fromRoot = href.startsWith("/");
	const clean = href.replace(/^\/+/, "");
	return fromRoot
		? repoWebUrl(repo, ref, clean, "blob")
		: repoWebUrl(repo, ref, joinRepoPath(dir, clean), "blob");
}

// Render a README with marked (GFM), sanitize the result, highlight code
// blocks (declared language when known, auto-detected otherwise), then
// resolve relative image and link URLs against the package's host URLs at the
// pinned ref so they work outside the repo page. `dir` is the directory the
// README was read from, which relative URLs are resolved against.
function renderReadme(
	src: string,
	repo: Repo | null,
	ref: string,
	dir: string,
): string {
	const html = highlightCodeBlocks(
		DOMPurify.sanitize(createReadmeMarked().parse(src) as string),
	);
	if (!repo) return html;
	// This runs after sanitizing, so only safe URLs remain; rewriting a
	// relative URL into an absolute one cannot reintroduce anything.
	return html
		.replace(
			/(<img\b[^>]*\bsrc=["'])([^"']+)(["'])/g,
			(_m, pre, val, post) =>
				pre + resolveAssetUrl(val, repo, ref, dir) + post,
		)
		.replace(
			/(<a\b[^>]*\bhref=["'])([^"']+)(["'])/g,
			(_m, pre, val, post) =>
				pre + resolveLinkUrl(val, repo, ref, dir) + post,
		);
}


// Marks for the repository link, inlined from simple-icons (24x24 single
// paths) so the island doesn't drag an icon pack into the client bundle. A
// host with no mark of its own — a self-hosted Forgejo, say — gets the git
// mark rather than someone else's logo.
const HOST_MARKS: Record<Host | "git", string> = {
	github:
		"M12 .297c-6.63 0-12 5.373-12 12c0 5.303 3.438 9.8 8.205 11.385c.6.113.82-.258.82-.577c0-.285-.01-1.04-.015-2.04c-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729c1.205.084 1.838 1.236 1.838 1.236c1.07 1.835 2.809 1.305 3.495.998c.108-.776.417-1.305.76-1.605c-2.665-.3-5.466-1.332-5.466-5.93c0-1.31.465-2.38 1.235-3.22c-.135-.303-.54-1.523.105-3.176c0 0 1.005-.322 3.3 1.23c.96-.267 1.98-.399 3-.405c1.02.006 2.04.138 3 .405c2.28-1.552 3.285-1.23 3.285-1.23c.645 1.653.24 2.873.12 3.176c.765.84 1.23 1.91 1.23 3.22c0 4.61-2.805 5.625-5.475 5.92c.42.36.81 1.096.81 2.22c0 1.606-.015 2.896-.015 3.286c0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12",
	gitlab:
		"m23.6 9.593l-.033-.086L20.3.98a.85.85 0 0 0-.336-.405a.875.875 0 0 0-1 .054a.9.9 0 0 0-.29.44L16.47 7.818H7.537L5.333 1.07a.86.86 0 0 0-.29-.441a.875.875 0 0 0-1-.054a.86.86 0 0 0-.336.405L.433 9.502l-.032.086a6.066 6.066 0 0 0 2.012 7.01l.01.009l.03.021l4.977 3.727l2.462 1.863l1.5 1.132a1.01 1.01 0 0 0 1.22 0l1.499-1.132l2.461-1.863l5.006-3.75l.013-.01a6.07 6.07 0 0 0 2.01-7.002",
	codeberg:
		"M11.999.747A11.974 11.974 0 0 0 0 12.75c0 2.254.635 4.465 1.833 6.376L11.837 6.19c.072-.092.251-.092.323 0l4.178 5.402h-2.992l.065.239h3.113l.882 1.138h-3.674l.103.374h3.86l.777 1.003h-4.358l.135.483h4.593l.695.894h-5.038l.165.589h5.326l.609.785h-5.717l.182.65h6.038l.562.727h-6.397l.183.65h6.717A12 12 0 0 0 24 12.75A11.977 11.977 0 0 0 11.999.747m3.654 19.104l.182.65h5.326c.173-.204.353-.433.513-.65zm.385 1.377l.18.65h3.563c.233-.198.485-.428.712-.65zm.383 1.377l.182.648h1.203c.356-.204.685-.412 1.042-.648z",
	bitbucket:
		"M.778 1.213a.768.768 0 0 0-.768.892l3.263 19.81c.084.5.515.868 1.022.873H19.95a.77.77 0 0 0 .77-.646l3.27-20.03a.768.768 0 0 0-.768-.891zM14.52 15.53H9.522L8.17 8.466h7.561z",
	git: "M13.09 23.549a1.54 1.54 0 0 1-2.18 0L.451 13.089a1.54 1.54 0 0 1 0-2.179l7.191-7.19l2.733 2.733a1.85 1.85 0 0 0 .964 2.326v6.66a1.849 1.849 0 1 0 1.54 0V8.957l2.508 2.508a1.85 1.85 0 1 0 1.09-1.09l-2.634-2.634a1.85 1.85 0 0 0-2.378-2.377L8.73 2.63L10.91.451a1.54 1.54 0 0 1 2.179 0l10.459 10.46a1.54 1.54 0 0 1 0 2.179z",
};

type Tab = "overview" | "versions" | "files";

const TABS: { id: Tab; label: string }[] = [
	{ id: "overview", label: "Overview" },
	{ id: "versions", label: "Versions" },
	{ id: "files", label: "Files" },
];

export default function PackageDetail({ name: nameProp }: { name: string }) {
	const { portfile, loading: portfileLoading } = usePortfile(nameProp);
	const { packages, loading: registryLoading } = useRegistry();

	const pkg = packages.find((p) => p.name === nameProp) ?? null;

	const loading = portfileLoading || (registryLoading && !pkg);

	// Rendered README source plus the directory it was read from, which its
	// relative links resolve against.
	const [readme, setReadme] = useState<{ text: string; dir: string } | null>(
		null,
	);
	const [readmeLoading, setReadmeLoading] = useState(false);
	const [tab, setTab] = useState<Tab>("overview");

	useEffect(() => {
		const wanted = new URLSearchParams(window.location.search).get("tab");
		const found = TABS.find((t) => t.id === wanted);
		if (found) setTab(found.id);
	}, []);

	const chooseTab = (id: Tab) => {
		setTab(id);
		window.history.replaceState(null, "", id === "overview" ? window.location.pathname : `?tab=${id}`);
	};

	// The package's directory inside its repo ("" for the repo root), null
	// while it is still being resolved.
	const [pkgDir, setPkgDir] = useState<string | null>(null);

	const description = portfile?.description ?? pkg?.description ?? null;
	const authors = portfile?.authors ?? pkg?.authors ?? [];
	const tags = portfile?.tags ?? pkg?.tags ?? [];
	const git = portfile?.git ?? pkg?.git ?? "";
	const latest =
		(portfile ? latestVersion(portfile) : null) ?? pkg?.latest ?? null;
	// Both dates come from the registry's metadata: when the package first
	// landed, and when a new version was last added.
	const lastUpdated = pkg?.lastUpdated ?? null;
	const firstPublished = pkg?.firstPublished ?? null;
	const license = portfile?.license ?? null;
	const deps = portfile?.dependencies
		? Object.entries(portfile.dependencies)
		: null;

	const latestEntry = portfile?.versions?.[latest ?? ""] ?? null;
	const latestCommit = latestEntry ? versionCommit(latestEntry) : null;
	const latestGit = latestEntry ? versionGit(portfile ?? { git }, latestEntry) : git;
	const repo = parseGitUrl(latestGit ?? "");
	const treeRef = latestCommit ?? portfile?.branch ?? "HEAD";

	// Content at a pinned commit never changes, so it can be cached for a day;
	// a branch or HEAD can move, so those are only held briefly.
	const refTtl = SHA_RE.test(treeRef)
		? 24 * 60 * 60 * 1000
		: TREE_TTL;

	// Resolve where the package lives inside its repo. Monorepos keep the
	// manifest in a subdirectory, and the README sits next to it — so this
	// decides which README is the package's own. Cached per repo+ref+name,
	// since it only changes when the commit or the package name does.
	useEffect(() => {
		setPkgDir(null);
		if (!repo) return;
		let cancelled = false;

		const key = `lde-pkgdir:${repo.host}/${repo.owner}/${repo.repo}/${treeRef}/${nameProp}`;
		const cached = readCache<string>(key, refTtl);
		if (cached !== null) {
			setPkgDir(cached);
			return;
		}

		const manifestUrl = (path: string) => repoFileUrl(repo, treeRef, path);
		resolvePackageDir({
			packageName: nameProp,
			readManifest: (path) =>
				cachedFetch<string | null>(
					`lde-manifest:${manifestUrl(path)}`,
					manifestUrl(path),
					refTtl,
					(r) => r.text(),
				),
			readTree: () => fetchFileTree(repo, treeRef),
		})
			.then((dir) => {
				if (cancelled) return;
				writeCache(key, dir);
				setPkgDir(dir);
			})
			// A host API failure leaves the repo root as the only guess.
			.catch(() => {
				if (!cancelled) setPkgDir("");
			});

		return () => {
			cancelled = true;
		};
	}, [repo?.host, repo?.owner, repo?.repo, treeRef, nameProp]);

	// Try to resolve a README.md from the package's directory at the pinned
	// commit of the latest version (falling back to the default branch). A
	// package without one of its own still gets the repo's front page, which is
	// what this page showed for every package before. Cached locally — the
	// content is immutable per commit, so it's held for a day.
	useEffect(() => {
		setReadme(null);
		setReadmeLoading(false);
		if (!repo || pkgDir === null) return;
		setReadmeLoading(true);

		const candidates = [
			[repoReadmeUrl(repo, treeRef, pkgDir), pkgDir] as const,
			...(pkgDir === ""
				? []
				: [[repoReadmeUrl(repo, treeRef, ""), ""] as const]),
		];

		(async () => {
			for (const [url, dir] of candidates) {
				const text = await cachedFetch<string | null>(
					`lde-readme:${url}`,
					url,
					24 * 60 * 60 * 1000,
					(r) => r.text(),
				);
				if (text != null) return { text, dir };
			}
			return null;
		})()
			.then((found) => {
				setReadme(found);
				setReadmeLoading(false);
			})
			.catch(() => setReadmeLoading(false));
	}, [repo?.host, repo?.owner, repo?.repo, treeRef, pkgDir]);

	// Rendered README HTML — memoized so marked only re-parses when the
	// source or the pinned ref changes.
	const readmeHtml = useMemo(
		() => (readme ? renderReadme(readme.text, repo, treeRef, readme.dir) : null),
		[readme, repo?.host, repo?.owner, repo?.repo, treeRef],
	);

	if (loading) {
		return (
			<div class="flex flex-col gap-8 animate-pulse">
				<div class="flex flex-col gap-3">
					<div class="h-9 w-48 bg-black/10 dark:bg-white/10" />
					<div class="h-4 w-96 max-w-full bg-black/5 dark:bg-white/5" />
				</div>
				<div class="h-12 bg-black/5 dark:bg-white/5" />
				<div class="h-6 w-32 bg-black/5 dark:bg-white/5" />
			</div>
		);
	}

	if (!portfile && !pkg) {
		return (
			<div class="flex flex-col gap-4 py-12 text-center">
				<p class="text-2xl font-semibold">Package not found</p>
				<p class="text-black/50 dark:text-white/70">
					<code class="font-mono text-sm">{nameProp}</code> doesn't exist
					in the registry.
				</p>
			</div>
		);
	}

	const installCmd = `lde add ${nameProp}`;
	const repoName = git
		.replace(/\.git$/, "")
		.replace(/\/$/, "")
		.split("/")
		.slice(-2)
		.join("/");

	const install = (
		<div class="flex flex-col gap-2">
			<h2 class="font-semibold">
				Install
			</h2>
			<div class="flex items-center gap-2 bg-gray-900 px-4 py-3">
				<code class="text-sm font-mono flex-1 break-all">
					{installCmd}
				</code>
				<CopyButton getText={() => installCmd} />
			</div>
		</div>
	);

	return (
		<div class="flex flex-col gap-8">
			{/* Header */}
			<div class="flex flex-col gap-3">
				<h1 class="text-page font-semibold flex flex-wrap items-baseline gap-x-4 break-all">
					{nameProp}
					{latest && (
						<span class="text-2xl tracking-normal text-gray-400 font-normal">
							v{latest}
						</span>
					)}
				</h1>

				{description && (
					<p class="text-xl text-gray-400 max-w-3xl">
						{description}
					</p>
				)}

				{tags.length > 0 && (
					<div class="flex flex-wrap gap-1.5">
						{tags.map((tag) => (
							<a
								key={tag}
								href={`/registry?q=${encodeURIComponent(tag)}`}
								class="text-sm font-medium px-3 py-1.5 bg-gray-900 text-gray-300 hover:bg-blue-600 hover:text-white"
							>
								{tag}
							</a>
						))}
					</div>
				)}
			</div>

			<div class="lg:hidden">{install}</div>

			{/* Body: tabs + sidebar */}
			<div class="flex flex-col lg:flex-row gap-10">
				{/* Main content */}
				<div class="flex-1 min-w-0">
					{/* Tab bar */}
					<div
						class="flex border-b border-black/10 dark:border-white/10"
						role="tablist"
					>
						{TABS.map((t) => (
							<button
								key={t.id}
								type="button"
								role="tab"
								aria-selected={tab === t.id}
								onClick={() => chooseTab(t.id)}
								class={`-mb-px border-b-2 px-4 min-h-12 font-medium cursor-pointer ${
									tab === t.id
										? "border-blue-500 text-black dark:text-white"
										: "border-transparent text-black/45 dark:text-white/60 hover:text-black dark:hover:text-white"
								}`}
							>
								{t.label}
							</button>
						))}
					</div>

					{/* Overview */}
					{tab === "overview" && (
						<div class="pt-6">
							{repo && (pkgDir === null || readmeLoading) ? (
								<div class="h-32 animate-pulse bg-black/5 dark:bg-white/5" />
							) : readme ? (
								<div class="max-w-3xl">
									<div
										class="markdown readme"
										dangerouslySetInnerHTML={{ __html: readmeHtml ?? "" }}
									/>
								</div>
							) : (
								<p class="text-sm text-black/40 dark:text-white/60">
									No README found for this package.
								</p>
							)}
						</div>
					)}

					{tab === "versions" && portfile && (
						<div class="pt-6">
							<VersionList portfile={portfile} limit={10}>
								{(version) => <CopyButton getText={() => `lde add ${nameProp}@${version}`} label="lde add" className={VERSION_ACTION} />}
							</VersionList>
						</div>
					)}

					{tab === "files" && (
						<div class="pt-6">
							{!repo ? (
								<p class="text-gray-400">Only packages on GitHub, GitLab, Codeberg and Bitbucket show their files here.</p>
							) : (
								pkgDir !== null && <PackageFiles repo={repo} treeRef={treeRef} directory={pkgDir} />
							)}
						</div>
					)}
				</div>

				{/* Sidebar */}
				<aside class="lg:w-64 shrink-0 grid grid-cols-2 lg:flex lg:flex-col gap-6">

					<div class="hidden lg:block">{install}</div>

					{/* Metadata */}
					{(authors.length > 0 ||
						license ||
						lastUpdated ||
						firstPublished) && (
						<div class="flex flex-col gap-3">
							{authors.length > 0 && (
								<div class="flex flex-col gap-1">
									<h2 class="font-semibold">
										Authors
									</h2>
									<p class="text-sm">
										{authors.map((a, i) => {
											const { name, email } =
												parseAuthor(a);
											return (
												<span key={i}>
													{i > 0 && ", "}
													{email ? (
														<a
															href={`mailto:${email}`}
															class="text-blue-500 hover:underline"
														>
															{name}
														</a>
													) : (
														name
													)}
												</span>
											);
										})}
									</p>
								</div>
							)}
							{license && (
								<div class="flex flex-col gap-1">
									<h2 class="font-semibold">
										License
									</h2>
									<p class="text-sm font-mono">{license}</p>
								</div>
							)}
							{lastUpdated && (
								<div class="flex flex-col gap-1">
									<h2 class="font-semibold">
										Updated
									</h2>
									<p
										class="text-sm"
										title={lastUpdated}
									>
										{pkg?.approximate ? "~" : ""}
										{formatDate(lastUpdated)}
									</p>
								</div>
							)}
							{firstPublished &&
								firstPublished !== lastUpdated && (
									<div class="flex flex-col gap-1">
										<h2 class="font-semibold">
											First published
										</h2>
										<p
											class="text-sm"
											title={firstPublished}
										>
											{pkg?.approximate ? "~" : ""}
											{formatDate(firstPublished)}
										</p>
									</div>
								)}
						</div>
					)}

					{/* Owners */}
					<div class="flex flex-col gap-1">
						<h2 class="font-semibold">Owners</h2>
						<OwnerManager kind="package" name={nameProp} />
					</div>

					{/* Repository */}
					{git && (
						<div class="flex flex-col gap-2">
							<h2 class="font-semibold">
								Repository
							</h2>
							<a
								href={git}
								target="_blank"
								rel="noopener noreferrer"
								class="inline-flex items-center gap-2 text-sm text-blue-500 hover:underline"
							>
								<svg
									xmlns="http://www.w3.org/2000/svg"
									aria-hidden="true"
									class="size-4 shrink-0"
									viewBox="0 0 24 24"
									fill="currentColor"
								>
									<path d={HOST_MARKS[repo?.host ?? "git"]} />
								</svg>
								{repoName}
							</a>
						</div>
					)}

					{/* Dependencies */}
					{deps && deps.length > 0 && (
						<div class="flex flex-col gap-2">
							<h2 class="font-semibold">
								Dependencies
							</h2>
							<div class="flex flex-wrap gap-2">
								{deps.map(([depName, version]) => (
									<a
										key={depName}
										href={`/registry/${depName}`}
										class="inline-flex items-center gap-1.5 px-2.5 py-1 text-xs font-mono border border-black/10 dark:border-white/10 bg-black/5 dark:bg-white/5 hover:border-blue-600/40 hover:text-blue-500 transition-colors"
									>
										{depName}
										<span class="text-black/30 dark:text-white/60">
											{version}
										</span>
									</a>
								))}
							</div>
						</div>
					)}
				</aside>
			</div>
		</div>
	);
}
