import { useEffect, useMemo, useState } from "preact/hooks";
import type { JSX } from "preact";
import { CopyButton } from "./CopyButton";
import { cachedFetch } from "../lib/cache";
import { highlightFile, isViewableFile } from "../lib/highlight";
import { buildTree, fetchFileTree, repoFileUrl, repoWebUrl, type GitTreeNode, type Repo, type TreeNode } from "../lib/repo";

interface Props {
	repo: Repo;
	/** The commit, or the branch. */
	treeRef: string;
	/** Where the package is in its repository, "" for all of it. */
	directory: string;
}

const DAY = 24 * 60 * 60 * 1000;
/** What to open first: where a package begins. */
const FIRST = ["src/init.lua", "src/init.tl", "init.lua", "lde.json", "README.md"];

function formatSize(bytes: number): string {
	if (bytes < 1024) return `${bytes} B`;
	if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} kB`;
	return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function findFirst(files: GitTreeNode[]): string | null {
	const blobs = files.filter((f) => f.type === "blob");
	const known = FIRST.find((path) => blobs.some((f) => f.path === path));
	return known ?? blobs.find((f) => isViewableFile(f.path))?.path ?? null;
}

const parentsOf = (path: string) => path.split("/").slice(0, -1).map((_, i, parts) => parts.slice(0, i + 1).join("/"));

export default function PackageFiles({ repo, treeRef, directory }: Props) {
	const [files, setFiles] = useState<GitTreeNode[] | null>(null);
	const [hasFailed, setHasFailed] = useState(false);
	const [openDirectories, setOpenDirectories] = useState<Set<string>>(new Set());
	const [selected, setSelected] = useState<string | null>(null);
	// A narrow window has either the list or the file.
	const [isReading, setIsReading] = useState(false);

	useEffect(() => {
		let cancelled = false;
		setFiles(null);
		setHasFailed(false);
		fetchFileTree(repo, treeRef)
			.then((nodes) => {
				if (cancelled) return;
				const prefix = directory ? `${directory}/` : "";
				const own = nodes
					.filter((n) => n.path.startsWith(prefix) && n.path !== prefix)
					.map((n) => ({ ...n, path: n.path.slice(prefix.length) }));
				const wanted = new URLSearchParams(window.location.search).get("file");
				const isKnown = own.some((n) => n.type === "blob" && n.path === wanted);
				const first = isKnown ? wanted : findFirst(own);
				setFiles(own);
				setSelected(first);
				setIsReading(isKnown);
				setOpenDirectories(new Set(first ? parentsOf(first) : []));
			})
			.catch(() => !cancelled && setHasFailed(true));
		return () => {
			cancelled = true;
		};
	}, [repo.host, repo.owner, repo.repo, treeRef, directory]);

	const tree = useMemo(() => (files ? buildTree(files) : []), [files]);

	const choose = (path: string) => {
		setSelected(path);
		setIsReading(true);
		window.history.replaceState(null, "", `?tab=files&file=${encodeURIComponent(path)}`);
	};

	const toggle = (path: string) => {
		const next = new Set(openDirectories);
		if (!next.delete(path)) next.add(path);
		setOpenDirectories(next);
	};

	const rows = (nodes: TreeNode[], depth: number): JSX.Element[] =>
		nodes.map((node) => {
			const isDirectory = node.type === "tree";
			const isOpen = openDirectories.has(node.path);
			return (
				<li key={node.path}>
					<button
						type="button"
						onClick={() => (isDirectory ? toggle(node.path) : choose(node.path))}
						aria-expanded={isDirectory ? isOpen : undefined}
						aria-current={!isDirectory && node.path === selected ? "true" : undefined}
						class="flex w-full items-center gap-2 min-h-11 md:min-h-8 pr-3 text-left font-mono text-sm cursor-pointer text-gray-300 hover:bg-gray-800 hover:text-white md:aria-[current=true]:bg-blue-600 md:aria-[current=true]:text-white"
						style={{ paddingLeft: `${0.75 + depth}rem` }}
					>
						<svg class={`size-3 shrink-0 ${isDirectory ? "" : "invisible"} ${isOpen ? "rotate-90" : ""}`} viewBox="0 0 12 12" aria-hidden="true">
							<path d="M4 2l4 4-4 4" fill="none" stroke="currentColor" stroke-width="1.75" />
						</svg>
						<span class="truncate">{node.path.split("/").pop()}</span>
						{node.size != null && !isDirectory && <span class="ml-auto shrink-0 text-xs text-gray-400 md:hidden">{formatSize(node.size)}</span>}
					</button>
					{isDirectory && isOpen && <ul>{rows(node.children, depth + 1)}</ul>}
				</li>
			);
		});

	if (hasFailed) {
		return (
			<p class="text-gray-300">
				The files can't be shown right now.{" "}
				<a href={repoWebUrl(repo, treeRef, directory, "tree")} class="text-blue-400 underline underline-offset-4 hover:text-white">
					See them at their source
				</a>
			</p>
		);
	}
	if (!files) return <div class="h-64 animate-pulse bg-gray-900" role="status" aria-label="Loading files" />;
	if (files.length === 0) return <p class="text-gray-400">There are no files.</p>;

	return (
		<div class="md:grid md:grid-cols-[15rem_minmax(0,1fr)] md:gap-px md:h-[min(46rem,80vh)]">
			<ul class={`bg-gray-900 py-2 md:overflow-y-auto ${isReading ? "hidden md:block" : ""}`}>{rows(tree, 0)}</ul>
			<div class={`min-w-0 md:flex md:flex-col md:min-h-0 ${isReading ? "" : "hidden"}`}>
				{selected && (
					<FileView
						key={selected}
						repo={repo}
						treeRef={treeRef}
						path={directory ? `${directory}/${selected}` : selected}
						name={selected}
						size={files.find((f) => f.path === selected)?.size}
						onBack={() => setIsReading(false)}
					/>
				)}
			</div>
		</div>
	);
}

interface FileViewProps {
	repo: Repo;
	treeRef: string;
	path: string;
	name: string;
	size?: number;
	onBack: () => void;
}

function FileView({ repo, treeRef, path, name, size, onBack }: FileViewProps) {
	const [text, setText] = useState<string | null>(null);
	const [problem, setProblem] = useState<string | null>(isViewableFile(path) ? null : "This file is not text.");

	useEffect(() => {
		if (problem) return;
		let cancelled = false;
		const url = repoFileUrl(repo, treeRef, path);
		cachedFetch<string | null>(`lde-file:${url}`, url, DAY, (r) => r.text())
			.then((content) => {
				if (cancelled) return;
				if (content == null) setProblem("This file could not be loaded.");
				else if (content.includes("\0")) setProblem("This file is not text.");
				else setText(content);
			})
			.catch(() => !cancelled && setProblem("This file could not be loaded."));
		return () => {
			cancelled = true;
		};
	}, []);

	// Highlighting takes long for a very large file.
	const html = useMemo(() => (text && text.length <= 100_000 ? highlightFile(text, path) : null), [text]);
	const lines = text ? text.replace(/\n$/, "").split("\n").length : 0;

	return (
		<>
			<div class="flex items-center gap-1 min-h-12 pl-1 pr-1 md:pl-4 bg-gray-900 mb-px">
				<button type="button" onClick={onBack} class="md:hidden min-h-11 px-3 font-medium text-blue-400 cursor-pointer">
					Files
				</button>
				<span class="min-w-0 truncate font-mono text-sm">{name}</span>
				{size != null && <span class="hidden sm:inline ml-2 text-sm text-gray-400 shrink-0">{formatSize(size)}</span>}
				<span class="ml-auto shrink-0 flex items-center">
					{text !== null && <CopyButton getText={() => text} className="size-11 justify-center text-gray-300 hover:text-white" />}
					<a
						href={repoWebUrl(repo, treeRef, path, "blob")}
						target="_blank"
						rel="noopener noreferrer"
						class="px-3 py-2.5 text-sm text-blue-400 underline underline-offset-4 hover:text-white"
					>
						Source
					</a>
				</span>
			</div>
			{problem ? (
				<p class="p-5 bg-gray-900 md:flex-1 text-gray-400">{problem}</p>
			) : text === null ? (
				<div class="h-64 md:h-auto md:flex-1 animate-pulse bg-gray-900" role="status" aria-label="Loading the file" />
			) : (
				<div class="flex md:flex-1 md:min-h-0 max-h-[75vh] md:max-h-none overflow-auto bg-gray-900 font-mono text-[0.8125rem] leading-relaxed">
					<pre aria-hidden="true" class="sticky left-0 shrink-0 select-none self-start bg-gray-900 py-4 pl-4 pr-3 text-right text-gray-600">
						{Array.from({ length: lines }, (_, i) => i + 1).join("\n")}
					</pre>
					<pre class="py-4 pr-6 self-start">
						{html ? <code class="!overflow-visible hljs" dangerouslySetInnerHTML={{ __html: html }} /> : <code>{text}</code>}
					</pre>
				</div>
			)}
		</>
	);
}
