import { GITHUB_RELEASES_URL } from "../data/info";

export interface ReleaseFile {
	name: string;
	url: string;
	/** In bytes. */
	size?: number;
	sha256?: string;
}

export interface Release {
	version?: string;
	published?: Date;
	url: string;
	file: (name: string) => ReleaseFile | undefined;
}

interface GithubRelease {
	tag_name: string;
	published_at: string;
	html_url: string;
	assets: { name: string; size: number; digest: string | null; browser_download_url: string }[];
}

/**
 * The latest release, as it is when the site is built. GitHub answers few requests without a token, so if it
 * does not, the page is built without details, and its links go to whatever release is the latest.
 */
export async function latestRelease(): Promise<Release> {
	const token = process.env.GITHUB_TOKEN;
	try {
		const response = await fetch("https://api.github.com/repos/lde-org/lde/releases/latest", {
			headers: { "User-Agent": "lde.sh", ...(token ? { Authorization: `Bearer ${token}` } : {}) },
			signal: AbortSignal.timeout(10_000),
		});
		if (!response.ok) throw new Error(`HTTP ${response.status}`);
		const release = (await response.json()) as GithubRelease;
		return {
			version: release.tag_name.replace(/^v/, ""),
			published: new Date(release.published_at),
			url: release.html_url,
			file: (name) => {
				const asset = release.assets.find((a) => a.name === name);
				return asset && {
					name,
					url: asset.browser_download_url,
					size: asset.size,
					sha256: asset.digest?.replace(/^sha256:/, ""),
				};
			},
		};
	} catch (error) {
		console.warn(`[download] Built without the details of the latest release: ${error}`);
		return {
			url: `${GITHUB_RELEASES_URL}/latest`,
			file: (name) => ({ name, url: `${GITHUB_RELEASES_URL}/latest/download/${name}` }),
		};
	}
}
