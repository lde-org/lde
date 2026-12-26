import { useState, useEffect } from "preact/hooks";
import { readCache, writeCache } from "../lib/cache";

/** One entry of the registry index (`dist/index.json`). */
export interface RegistryPackage {
	name: string;
	description: string | null;
	authors: string[];
	tags?: string[];
	latest: string | null;
	git: string | null;
	/** When a new version was last added to this package. */
	lastUpdated: string | null;
	/** When this package was first published to the registry. */
	firstPublished: string | null;
	/**
	 * True when the dates were reconstructed from registry history rather than
	 * recorded as packages were published, so they are estimates.
	 */
	approximate?: boolean;
}

const REGISTRY_URL =
	"https://raw.githubusercontent.com/lde-org/registry/refs/heads/dist/index.json";

const CACHE_KEY = "lde-registry-index";
// Bump when the index shape changes so browsers don't serve an old payload.
const CACHE_VERSION = 3;
const CACHE_TTL = 5 * 60 * 1000;

/** Milliseconds since epoch for a date, or 0 when it is missing/unparseable. */
export function timeOf(date: string | null | undefined): number {
	if (!date) return 0;
	const time = new Date(date).getTime();
	return Number.isNaN(time) ? 0 : time;
}

/** How long ago, in short: "3d", "5mo", "2y". */
export function formatAge(iso: string): string {
	const days = Math.floor((Date.now() - timeOf(iso)) / 86_400_000);
	if (days <= 0) return "today";
	if (days < 7) return `${days}d`;
	if (days < 31) return `${Math.floor(days / 7)}w`;
	if (days < 365) return `${Math.floor(days / 30)}mo`;
	return `${Math.floor(days / 365)}y`;
}

export function byName(a: RegistryPackage, b: RegistryPackage) {
	return a.name.localeCompare(b.name);
}

/** Newest first. Packages without a date sort last, alphabetically. */
export function sortByDate(
	packages: RegistryPackage[],
	field: "lastUpdated" | "firstPublished",
): RegistryPackage[] {
	return [...packages].sort((a, b) => {
		const ta = timeOf(a[field]);
		const tb = timeOf(b[field]);
		if (tb !== ta) return tb - ta;
		return byName(a, b);
	});
}

export function useRegistry() {
	const [packages, setPackages] = useState<RegistryPackage[]>([]);
	const [loading, setLoading] = useState(true);
	const [error, setError] = useState<string | null>(null);

	useEffect(() => {
		const cached = readCache<RegistryPackage[]>(
			CACHE_KEY,
			CACHE_TTL,
			CACHE_VERSION,
		);
		if (cached) {
			setPackages(cached);
			setLoading(false);
			return;
		}

		fetch(REGISTRY_URL)
			.then((r) => {
				if (!r.ok)
					throw new Error(`Failed to fetch registry (${r.status})`);
				return r.json();
			})
			.then((data: RegistryPackage[]) => {
				// The index is already sorted newest-first; this keeps the list
				// correct even if a client gets an older payload.
				const sorted = sortByDate(data, "lastUpdated");
				writeCache(CACHE_KEY, sorted, CACHE_VERSION);
				setPackages(sorted);
				setLoading(false);
			})
			.catch((e) => {
				setError(e.message);
				setLoading(false);
			});
	}, []);

	return { packages, loading, error };
}
