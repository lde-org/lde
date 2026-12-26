import { env } from "cloudflare:workers";
import { getRegistryBranch, getRegistryRepo, type SessionContext } from "./github";
import { PACKAGE_RE } from "./registry";

interface PackagePage {
	exists: boolean;
	description?: string;
	/** The preview image under /og. Packages which are newer than the site have none of their own. */
	ogSlug: string;
}

/**
 * What the page of a package says before its script runs, for search engines and previews of links. If the
 * registry does not answer in time, the page is there without it.
 */
export async function readPackagePage(context: SessionContext, name: string): Promise<PackagePage> {
	const missing = { exists: false, ogSlug: "registry" };
	if (name.length > 128 || !PACKAGE_RE.test(name)) return missing;

	const url = `https://raw.githubusercontent.com/${getRegistryRepo(context)}/${getRegistryBranch(context)}/packages/${name}.json`;
	const image = `registry/${name}`;
	const assets = (env as { ASSETS?: { fetch: typeof fetch } }).ASSETS;
	const [portfile, hasImage] = await Promise.all([
		fetch(url, {
			signal: AbortSignal.timeout(2000),
			// Cloudflare keeps it as long as GitHub does.
			cf: { cacheEverything: true, cacheTtlByStatus: { "200-299": 300, "404": 60, "500-599": 0 } },
		} as RequestInit).catch(() => null),
		assets
			?.fetch(new URL(`/og/${image}.png`, context.url), { method: "HEAD" })
			.then((response) => response.ok)
			.catch(() => false) ?? false,
	]);
	if (portfile?.status === 404) return missing;

	const data = portfile?.ok ? ((await portfile.json().catch(() => null)) as { description?: string } | null) : null;
	return { exists: true, description: data?.description, ogSlug: hasImage ? image : "registry" };
}
