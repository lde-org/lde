import type { APIContext } from "astro";
import { getGithubSession, getRegistryBranch, getRegistryRepo, githubRequest, json } from "../../../lib/server/github";
import { ownersFor, readAuthority, readIndex } from "../../../lib/server/registry";
import type { ManageData, PendingRequest } from "../../../lib/manage";

export const prerender = false;

/** Pull requests and issues of the user in the registry which nobody has merged or answered yet. */
async function readPending(token: string, repo: string, login: string): Promise<PendingRequest[]> {
	const query = encodeURIComponent(`repo:${repo} is:open author:${login}`);
	const found = await githubRequest<{ items: { title: string; html_url: string; created_at: string }[] }>(
		token,
		`/search/issues?per_page=20&q=${query}`,
	);
	return found.items.map((item) => ({ title: item.title, url: item.html_url, created: item.created_at }));
}

export async function GET(context: APIContext) {
	try {
		const session = await getGithubSession(context);
		if (!session) return json({ error: "Sign in with GitHub first." }, 401);

		const repo = getRegistryRepo(context);
		const { login, id } = session.user;
		const [authority, index, pending] = await Promise.all([
			readAuthority(repo, getRegistryBranch(context)),
			readIndex(repo),
			// The packages are what matters. They are there without this.
			readPending(session.accessToken, repo, login).catch(() => []),
		]);

		const known = new Map(index.map((entry) => [entry.name, entry]));
		const names = new Set([...Object.keys(authority.top), ...known.keys()]);
		const data: ManageData = {
			user: { login },
			packages: [...names]
				.filter((name) => ownersFor(authority, name).includes(id))
				.sort()
				.map((name) => ({
					name,
					latest: known.get(name)?.latest ?? null,
					lastUpdated: known.get(name)?.lastUpdated ?? null,
				})),
			namespaces: Object.keys(authority.namespaces)
				.filter((name) => authority.namespaces[name].includes(id))
				.sort(),
			pending,
		};
		return json(data);
	} catch (error) {
		return json(
			{ error: error instanceof Error ? error.message : "Could not load registry." },
			400,
		);
	}
}
