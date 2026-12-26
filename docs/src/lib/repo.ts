import { cachedFetch } from "./cache";
import { joinRepoPath } from "./packageRoot";

export type Host = "github" | "gitlab" | "codeberg" | "bitbucket";

export interface Repo {
	host: Host;
	owner: string;
	repo: string;
}

// Parse a package git URL into host + owner + repo. Only hosts with public
// raw-file endpoints and tree APIs are supported: GitHub, GitLab, Codeberg
// (Forgejo/Gitea), and Bitbucket.
const HOSTS: Record<string, Host> = {
	"github.com": "github",
	"gitlab.com": "gitlab",
	"codeberg.org": "codeberg",
	"bitbucket.org": "bitbucket",
};
export function parseGitUrl(git: string): Repo | null {
	const m = git.replace(/\.git$/, "").match(
		/^https?:\/\/(github\.com|gitlab\.com|codeberg\.org|bitbucket\.org)\/([^/]+)\/([^/]+)/,
	);
	if (!m) return null;
	return { host: HOSTS[m[1]], owner: m[2], repo: m[3] };
}

// Codeberg's URLs scope the ref as either a branch or a commit — a 40-char
// hex string is a commit SHA, anything else (branch, tag, HEAD) is a branch.
export const SHA_RE = /^[0-9a-f]{40}$/;
function refScope(ref: string): "branch" | "commit" {
	return SHA_RE.test(ref) ? "commit" : "branch";
}

// Raw file URL at a pinned ref (branch, tag, commit SHA, or HEAD). Codeberg's
// raw and GitLab's -/raw endpoints send no CORS headers, so those hosts fetch
// through their CORS-enabled APIs; GitHub's and Bitbucket's raw endpoints
// allow cross-origin reads directly.
export function repoFileUrl(repo: Repo, ref: string, path: string): string {
	switch (repo.host) {
		case "github":
			return `https://raw.githubusercontent.com/${repo.owner}/${repo.repo}/${ref}/${encodeURI(path)}`;
		case "gitlab": {
			const project = encodeURIComponent(`${repo.owner}/${repo.repo}`);
			return `https://gitlab.com/api/v4/projects/${project}/repository/files/${encodeURIComponent(path)}/raw?ref=${encodeURIComponent(ref)}`;
		}
		case "codeberg":
			return `https://codeberg.org/api/v1/repos/${repo.owner}/${repo.repo}/raw/${encodeURI(path)}?ref=${encodeURIComponent(ref)}`;
		case "bitbucket":
			return `https://bitbucket.org/${repo.owner}/${repo.repo}/raw/${ref}/${encodeURI(path)}`;
	}
}

// Web URL for browsing a file (blob) or directory (tree) at a pinned ref.
export function repoWebUrl(
	repo: Repo,
	ref: string,
	path: string,
	kind: "blob" | "tree",
): string {
	switch (repo.host) {
		case "github":
			return `https://github.com/${repo.owner}/${repo.repo}/${kind}/${ref}/${path}`;
		case "gitlab":
			return `https://gitlab.com/${repo.owner}/${repo.repo}/-/${kind}/${ref}/${path}`;
		case "codeberg":
			return `https://codeberg.org/${repo.owner}/${repo.repo}/src/${refScope(ref)}/${ref}/${path}`;
		case "bitbucket":
			return `https://bitbucket.org/${repo.owner}/${repo.repo}/src/${ref}/${path}`;
	}
}

// Resolve a README.md URL for a supported host, pinned to the given ref
// (commit SHA, branch, or HEAD) and to the package's directory inside the repo
// ("" when the package sits at the repo root).
export function repoReadmeUrl(repo: Repo, ref: string, dir: string): string {
	return repoFileUrl(repo, ref, joinRepoPath(dir, "README.md"));
}

export interface GitTreeNode {
	path: string;
	type: "blob" | "tree";
	size?: number;
}

export const TREE_TTL = 15 * 60 * 1000;
const PER_PAGE = 100;
const MAX_PAGES = 25;

// Fetch the flattened file tree of a repo at a pinned ref from the host's
// tree API:
//  - GitHub truncates huge trees; keep the top two levels in that case.
//  - GitLab and Codeberg paginate; fetch until a short (or empty) page.
//  - Bitbucket flattens with max_depth=0 and paginates with an opaque cursor.
export async function fetchFileTree(repo: Repo, ref: string): Promise<GitTreeNode[]> {
	switch (repo.host) {
		case "github": {
			const url = `https://api.github.com/repos/${repo.owner}/${repo.repo}/git/trees/${ref}?recursive=1`;
			const data = await cachedFetch<{
				tree?: GitTreeNode[];
				truncated?: boolean;
			}>(
				`lde-tree:${repo.owner}/${repo.repo}/${ref}`,
				url,
				// A commit never changes, and GitHub answers a visitor only 60 times an hour.
				SHA_RE.test(ref) ? 24 * 60 * 60 * 1000 : TREE_TTL,
				(r) => r.json(),
			);
			if (!data) throw new Error("GitHub API request failed");
			const nodes = data.tree ?? [];
			// Huge repos get truncated — keep only the top two levels so the
			// listing stays usable.
			return data.truncated
				? nodes.filter((n) => n.path.split("/").length <= 2)
				: nodes;
		}
		case "gitlab": {
			const project = encodeURIComponent(`${repo.owner}/${repo.repo}`);
			const all: GitTreeNode[] = [];
			for (let page = 1; page <= MAX_PAGES; page++) {
				const url = `https://gitlab.com/api/v4/projects/${project}/repository/tree?ref=${encodeURIComponent(ref)}&recursive=true&per_page=${PER_PAGE}&page=${page}`;
				const entries = await cachedFetch<
					{ path: string; type: "blob" | "tree"; size?: number }[]
				>(`lde-tree:${url}`, url, TREE_TTL, (r) => r.json());
				if (!entries) throw new Error("GitLab API request failed");
				if (entries.length === 0) break;
				for (const e of entries)
					all.push({
						path: e.path,
						type: e.type === "tree" ? "tree" : "blob",
						size: e.size,
					});
				if (entries.length < PER_PAGE) break;
			}
			return all;
		}
		case "codeberg": {
			const all: GitTreeNode[] = [];
			for (let page = 1; page <= MAX_PAGES; page++) {
				const url = `https://codeberg.org/api/v1/repos/${repo.owner}/${repo.repo}/git/trees/${ref}?recursive=true&per_page=${PER_PAGE}&page=${page}`;
				const data = await cachedFetch<{
					tree?: { path: string; type: string; size?: number }[];
				}>(`lde-tree:${url}`, url, TREE_TTL, (r) => r.json());
				if (!data) throw new Error("Codeberg API request failed");
				const entries = data.tree ?? [];
				if (entries.length === 0) break;
				for (const e of entries)
					all.push({
						path: e.path,
						type: e.type === "tree" ? "tree" : "blob",
						size: e.size,
					});
				if (entries.length < PER_PAGE) break;
			}
			return all;
		}
		case "bitbucket": {
			const all: GitTreeNode[] = [];
			const base = `https://api.bitbucket.org/2.0/repositories/${repo.owner}/${repo.repo}/src/${ref}/?format=json&max_depth=0&pagelen=${PER_PAGE}`;
			let cursor: string | null = base;
			for (let pages = 0; pages < MAX_PAGES && cursor; pages++) {
				const pageUrl: string = cursor;
				const data: {
					values?: { path: string; type: string; size?: number }[];
					next?: string | null;
				} | null = await cachedFetch<{
					values?: { path: string; type: string; size?: number }[];
					next?: string | null;
				}>(`lde-tree:${pageUrl}`, pageUrl, TREE_TTL, (r) => r.json());
				if (!data) throw new Error("Bitbucket API request failed");
				for (const v of data.values ?? []) {
					if (v.type === "commit_file")
						all.push({ path: v.path, type: "blob", size: v.size });
					else if (v.type === "commit_directory")
						all.push({ path: v.path, type: "tree" });
				}
				cursor = data.next ?? null;
			}
			return all;
		}
	}
}

// A nested node in the file tree — children are the entries directly inside
// a directory.
export interface TreeNode extends GitTreeNode {
	children: TreeNode[];
}

// Build a nested tree from the flat GitHub trees API response. Entries come
// back with full paths ("src/init.lua"); parent directories the API didn't
// include explicitly are synthesized so every file still nests under its
// folders.
export function buildTree(entries: GitTreeNode[]): TreeNode[] {
	const nodes = new Map<string, TreeNode>();
	const ensure = (path: string): TreeNode => {
		let node = nodes.get(path);
		if (!node) {
			node = { path, type: "tree", children: [] };
			nodes.set(path, node);
		}
		return node;
	};

	// Create a node for every entry, normalizing trailing slashes.
	for (const entry of entries) {
		const path = entry.path.replace(/\/+$/, "");
		const node = ensure(path);
		node.type = entry.type;
		if (entry.type === "blob") node.size = entry.size;
	}

	// Link each node under its parent directory.
	const root: TreeNode[] = [];
	for (const [path, node] of nodes) {
		const slash = path.lastIndexOf("/");
		if (slash === -1) root.push(node);
		else ensure(path.slice(0, slash)).children.push(node);
	}

	// Directories first, then files — both alphabetical, per level.
	const sortLevel = (level: TreeNode[]) => {
		level.sort((a, b) => {
			if (a.type !== b.type) return a.type === "tree" ? -1 : 1;
			return a.path.localeCompare(b.path);
		});
		for (const node of level)
			if (node.type === "tree") sortLevel(node.children);
	};
	sortLevel(root);
	return root;
}
