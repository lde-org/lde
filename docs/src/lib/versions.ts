import type { Portfile, VersionEntry } from "../hooks/usePortfile";

// "1.2.0-beta.1" is older than "1.2.0".
function compare(a: string, b: string): number {
	const [releaseA, beforeA = ""] = a.split("+")[0].split(/-(.*)/);
	const [releaseB, beforeB = ""] = b.split("+")[0].split(/-(.*)/);
	const byRelease = releaseA.localeCompare(releaseB, "en", { numeric: true });
	if (byRelease !== 0) return byRelease;
	if (!beforeA || !beforeB) return Number(!beforeA) - Number(!beforeB);
	return beforeA.localeCompare(beforeB, "en", { numeric: true });
}

/** Newest first. */
export function sortedVersions(versions: Record<string, VersionEntry>): [string, VersionEntry][] {
	return Object.entries(versions).sort(([a], [b]) => compare(b, a));
}

/** The newest version which is not revoked. */
export function latestVersion(portfile: Pick<Portfile, "versions" | "revoked">): string | null {
	const found = sortedVersions(portfile.versions).find(([version]) => !portfile.revoked?.includes(version));
	return found ? found[0] : null;
}
