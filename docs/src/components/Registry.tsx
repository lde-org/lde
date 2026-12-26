import {
	useState,
	useEffect,
	useMemo,
	useRef,
	useCallback,
} from "preact/hooks";
import {
	byName,
	formatAge,
	sortByDate,
	type RegistryPackage,
	useRegistry,
} from "../hooks/useRegistry";

// Where the packages of the lde project and its author live.
const FEATURED_OWNERS = /^https:\/\/github\.com\/(?:lde-org|bycruz|wfl-org|beat-player)\//;

// The registry counts no downloads, so nothing says which packages matter most. Each day shows others of the
// project instead. Bindings (-sys) are left out: they are there for other packages.
function featuredToday(packages: RegistryPackage[]): RegistryPackage[] {
	const all = packages
		.filter((p) => FEATURED_OWNERS.test(p.git ?? "") && !p.name.endsWith("-sys"))
		.sort(byName);
	const start = (Math.floor(Date.now() / 86_400_000) * COLUMN_SLOTS) % (all.length || 1);
	return [...all.slice(start), ...all.slice(0, start)].slice(0, COLUMN_SLOTS).sort(byName);
}

// Rows of a column, filled with placeholders while it loads.
const COLUMN_SLOTS = 10;

function CompactCard({
	pkg,
	date,
}: {
	pkg: RegistryPackage;
	date?: string | null;
}) {
	return (
		<a
			href={`/registry/${pkg.name}`}
			class="group flex items-center justify-between gap-3 px-4 py-3.5 bg-gray-900 hover:bg-blue-600"
		>
			<div class="min-w-0">
				<span class="flex items-baseline gap-1.5">
					<span class="font-medium truncate">{pkg.name}</span>
					{date && (
						<span
							class="text-xs text-black/35 dark:text-white/60 shrink-0"
							title={
								pkg.approximate
									? "Date estimated from registry history"
									: undefined
							}
						>
							{pkg.approximate ? "~" : ""}
							{formatAge(date)}
						</span>
					)}
				</span>
				{pkg.description && (
					<span class="block text-sm text-gray-400 group-hover:text-blue-100 truncate">
						{pkg.description}
					</span>
				)}
			</div>
			<div class="flex items-center gap-2 shrink-0">
				{pkg.latest && (
					<span class="text-xs font-mono text-blue-400 group-hover:text-white">
						v{pkg.latest}
					</span>
				)}
				<svg
					xmlns="http://www.w3.org/2000/svg"
					class="size-4 text-black/25 dark:text-white/60 group-hover:text-blue-500 dark:group-hover:text-blue-400 transition"
					viewBox="0 0 24 24"
					fill="none"
					stroke="currentColor"
					stroke-width="2"
					stroke-linecap="round"
					stroke-linejoin="round"
				>
					<path d="m9 18 6-6-6-6" />
				</svg>
			</div>
		</a>
	);
}

// Gray skeleton bar with a highlight that sweeps left to right.
function SkeletonBar({ className }: { className: string }) {
	return (
		<div
			class={`relative overflow-hidden bg-black/10 dark:bg-white/10 ${className}`}
		>
			<div class="absolute inset-y-0 left-0 w-full animate-shimmer bg-gradient-to-r from-transparent via-white/60 dark:via-white/25 to-transparent" />
		</div>
	);
}

// Skeleton row mirroring the layout of a CompactCard.
function SkeletonRow() {
	return (
		<div
			aria-hidden="true"
			class="flex items-center justify-between gap-3 px-4 py-3.5 bg-gray-900"
		>
			<div class="min-w-0 flex-1 flex flex-col gap-2">
				<SkeletonBar className="h-4 w-2/3 max-w-40" />
				<SkeletonBar className="h-3.5 w-1/2 max-w-52" />
			</div>
			<SkeletonBar className="h-4 w-12 shrink-0" />
		</div>
	);
}

function Column({
	title,
	packages,
	loading = false,
	date,
}: {
	title: string;
	packages: RegistryPackage[];
	loading?: boolean;
	/** Which date to show on each row. */
	date?: (pkg: RegistryPackage) => string | null;
}) {
	return (
		<div class="flex flex-col min-w-0">
			<h2 class="text-xl font-semibold mb-3">{title}</h2>
			<div class="flex flex-col gap-px max-md:[&>:nth-child(n+6)]:hidden">
				{loading
					? Array.from({ length: COLUMN_SLOTS }, (_, i) => <SkeletonRow key={i} />)
					: packages.map((pkg) => <CompactCard key={pkg.name} pkg={pkg} date={date ? date(pkg) : null} />)}
			</div>
		</div>
	);
}

export default function Registry() {
	const { packages, loading, error } = useRegistry();
	const [query, setQuery] = useState("");
	const [activeIdx, setActiveIdx] = useState(0);
	const searchRef = useRef<HTMLInputElement>(null);
	const searchWrapRef = useRef<HTMLDivElement>(null);
	const listRef = useRef<HTMLUListElement>(null);

	const handleKeyDown = useCallback((e: KeyboardEvent) => {
		const target = e.target as HTMLElement;
		const tag = target.tagName;
		if (tag === "INPUT" || tag === "TEXTAREA" || target.isContentEditable)
			return;
		if (e.metaKey || e.ctrlKey || e.altKey) return;
		if (e.key.length === 1) {
			searchRef.current?.focus();
		}
	}, []);

	useEffect(() => {
		document.addEventListener("keydown", handleKeyDown);
		return () => document.removeEventListener("keydown", handleKeyDown);
	}, [handleKeyDown]);

	// Close the dropdown when clicking anywhere outside the search box.
	useEffect(() => {
		const handler = (e: MouseEvent) => {
			if (!searchWrapRef.current?.contains(e.target as Node)) {
				setQuery("");
			}
		};
		document.addEventListener("mousedown", handler);
		return () => document.removeEventListener("mousedown", handler);
	}, []);

	// /registry?q=audio is what the tags of a package link to.
	useEffect(() => {
		const q = new URLSearchParams(window.location.search).get("q");
		if (q) {
			setQuery(q);
			searchRef.current?.focus();
		}
	}, []);

	const searching = query.trim() !== "";

	const filtered = useMemo(() => {
		const q = query.trim().toLowerCase();
		if (!q) return [];
		return packages
			.filter(
				(p) =>
					p.name.toLowerCase().includes(q) ||
					(p.description ?? "").toLowerCase().includes(q) ||
					(p.tags ?? []).some((tag) => tag.toLowerCase().includes(q)),
			)
			.sort(byName);
	}, [packages, query]);

	const featured = useMemo(() => featuredToday(packages), [packages]);
	const alphabetical = useMemo(() => [...packages].sort(byName), [packages]);

	// Re-sorting on every keystroke would repeat this work while the list does
	// not change, so the time-ordered columns stay memoized.
	const latestUpdated = useMemo(
		() => sortByDate(packages, "lastUpdated"),
		[packages],
	);

	// "New" is genuinely newest-first by first publish: the dates come from the
	// registry's metadata, not from commit times.
	const newest = useMemo(
		() => sortByDate(packages, "firstPublished"),
		[packages],
	);

	// Reset the highlighted result when the query changes.
	useEffect(() => setActiveIdx(0), [query]);

	// Keep the highlighted result in view while navigating with the keyboard.
	useEffect(() => {
		const el = listRef.current?.children[activeIdx] as HTMLElement | undefined;
		el?.scrollIntoView({ block: "nearest" });
	}, [activeIdx]);

	const handleInputKeyDown = (e: KeyboardEvent) => {
		if (e.key === "ArrowDown" && filtered.length > 0) {
			e.preventDefault();
			setActiveIdx((i) => Math.min(i + 1, filtered.length - 1));
		} else if (e.key === "ArrowUp" && filtered.length > 0) {
			e.preventDefault();
			setActiveIdx((i) => Math.max(i - 1, 0));
		} else if (e.key === "Enter" && filtered[activeIdx]) {
			window.location.href = `/registry/${filtered[activeIdx].name}`;
		} else if (e.key === "Escape") {
			setQuery("");
		}
	};

	return (
		<div class="flex flex-col gap-6">
			{/* Search + dropdown */}
			<div ref={searchWrapRef} class="relative">
				<svg
					xmlns="http://www.w3.org/2000/svg"
					class="absolute left-4 top-1/2 -translate-y-1/2 size-5 text-black/40 dark:text-white/60 pointer-events-none"
					viewBox="0 0 24 24"
					fill="none"
					stroke="currentColor"
					stroke-width="2"
					stroke-linecap="round"
					stroke-linejoin="round"
				>
					<circle cx="11" cy="11" r="8" />
					<line x1="21" y1="21" x2="16.65" y2="16.65" />
				</svg>
				<input
					ref={searchRef}
					type="text"
					placeholder="Search packages..."
					value={query}
					onInput={(e) => setQuery((e.target as HTMLInputElement).value)}
					onKeyDown={handleInputKeyDown}
					class="w-full pl-12 pr-4 py-4 text-base border border-black/15 dark:border-white/15 bg-black/5 dark:bg-white/5 outline-none focus:border-blue-600/60 focus:ring-2 focus:ring-blue-600/20 transition placeholder:text-black/30 dark:placeholder:text-white/60"
				/>
				{searching && !loading && !error && (
					<div class="absolute left-0 right-0 top-full z-20 bg-white dark:bg-gray-950 border border-black/15 dark:border-white/15 shadow-xl shadow-black/10 dark:shadow-black/40">
						{filtered.length === 0 ? (
							<div class="px-4 py-8 text-center text-sm text-black/40 dark:text-white/60">
								No packages found for "{query.trim()}"
							</div>
						) : (
							<ul ref={listRef} class="max-h-80 overflow-y-auto py-1">
								{filtered.map((pkg, i) => (
									<li key={pkg.name}>
										<a
											href={`/registry/${pkg.name}`}
											onMouseEnter={() => setActiveIdx(i)}
											class={`flex flex-col gap-0.5 px-4 py-2.5 transition ${
												i === activeIdx
													? "bg-blue-500/10"
													: "hover:bg-black/5 dark:hover:bg-white/5"
											}`}
										>
											<span class="flex items-baseline gap-2">
												<span class="text-sm font-medium truncate">
													{pkg.name}
												</span>
												{pkg.latest && (
													<span class="text-xs font-mono text-blue-400 group-hover:text-white shrink-0">
														v{pkg.latest}
													</span>
												)}
											</span>
											{pkg.description && (
												<span class="text-xs text-black/50 dark:text-white/70 truncate">
													{pkg.description}
												</span>
											)}
										</a>
									</li>
								))}
							</ul>
						)}
					</div>
				)}
			</div>

			{/* Publish CTA + namespace request */}
			<div class="flex flex-wrap items-center gap-3 mt-4 mb-16">
				<a
					href="/registry/publish"
					class="inline-flex items-center gap-2 px-5 py-3 font-medium bg-blue-600 text-white hover:bg-blue-700 transition"
				>
					<svg
						xmlns="http://www.w3.org/2000/svg"
						class="size-4"
						viewBox="0 0 24 24"
						fill="none"
						stroke="currentColor"
						stroke-width="2"
						stroke-linecap="round"
						stroke-linejoin="round"
					>
						<path d="M5 12h14" />
						<path d="M12 5v14" />
					</svg>
					Publish a package
				</a>
				<a
					href="/registry/manage"
					class="inline-flex items-center px-5 py-3 font-medium border border-gray-600 text-white hover:border-white transition"
				>
					Manage your packages
				</a>
			</div>

			{loading && (
				<div
					class="grid grid-cols-1 md:grid-cols-3 gap-6 md:gap-8 items-start"
					role="status"
					aria-label="Loading registry"
				>
					<Column title="Featured" packages={[]} loading />
					<Column title="Updated" packages={[]} loading />
					<Column title="New" packages={[]} loading />
				</div>
			)}

			{error && (
				<div class="flex items-center justify-center py-20 text-sm text-red-500">
					{error}
				</div>
			)}

			{!loading && !error && (
				<div class="grid grid-cols-1 md:grid-cols-3 gap-6 md:gap-8 items-start">
					<Column
						title="Featured"
						packages={featured}
					/>
					<Column
						title="Updated"
						packages={latestUpdated.slice(0, COLUMN_SLOTS)}
						date={(pkg) => pkg.lastUpdated}
					/>
					<Column
						title="New"
						packages={newest.slice(0, COLUMN_SLOTS)}
						date={(pkg) => pkg.firstPublished}
					/>
				</div>
			)}

			{!loading && !error && (
				<section class="mt-14">
					<h2 id="all" class="text-3xl font-semibold tracking-tight mb-5">All {packages.length} packages</h2>
					<div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-px">
						{alphabetical.map((pkg) => <CompactCard key={pkg.name} pkg={pkg} />)}
					</div>
				</section>
			)}
		</div>
	);
}
