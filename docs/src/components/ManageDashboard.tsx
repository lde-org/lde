import { useEffect, useRef, useState } from "preact/hooks";
import type { ComponentChildren } from "preact";
import { CopyButton } from "./CopyButton";
import OwnerManager from "./OwnerManager";
import VersionList, { VERSION_ACTION } from "./VersionList";
import { usePortfile } from "../hooks/usePortfile";
import { formatAge } from "../hooks/useRegistry";
import type { ManageData, PendingRequest } from "../lib/manage";
import { latestVersion } from "../lib/versions";

type Selection = { kind: "package" | "namespace"; name: string } | null;

function readSelection(): Selection {
	const query = new URLSearchParams(window.location.search);
	for (const kind of ["package", "namespace"] as const) {
		const name = query.get(kind);
		if (name) return { kind, name };
	}
	return null;
}

export default function ManageDashboard({ user }: { user: { login: string } }) {
	const [data, setData] = useState<ManageData | null>(null);
	const [error, setError] = useState<string | null>(null);
	const [selection, setSelection] = useState<Selection>(null);
	const [filter, setFilter] = useState("");

	useEffect(() => {
		const update = () => setSelection(readSelection());
		update();
		window.addEventListener("popstate", update);
		return () => window.removeEventListener("popstate", update);
	}, []);

	useEffect(() => {
		fetch("/api/manage")
			.then(async (response) => {
				if (response.status === 401) {
					window.location.href = `/api/auth/login?returnTo=${encodeURIComponent("/registry/manage")}`;
					return;
				}
				const body = (await response.json()) as ManageData & { error?: string };
				if (!response.ok) throw new Error(body.error);
				setData(body);
			})
			.catch((e: Error) => setError(e.message || "Your packages could not be loaded."));
	}, []);

	const choose = (event: MouseEvent, next: Selection) => {
		if (event.metaKey || event.ctrlKey || event.shiftKey) return;
		event.preventDefault();
		window.history.pushState(null, "", next ? `?${next.kind}=${encodeURIComponent(next.name)}` : window.location.pathname);
		setSelection(next);
		window.scrollTo(0, 0);
	};

	const addPending = (request: PendingRequest) =>
		setData((d) => d && { ...d, pending: [request, ...d.pending] });

	const signOut = async () => {
		await fetch("/api/auth/logout", { method: "POST" });
		window.location.href = "/registry";
	};

	const packages = data?.packages.filter((p) => p.name.includes(filter.trim().toLowerCase())) ?? [];
	const owned = selection && data && (selection.kind === "package"
		? data.packages.some((p) => p.name === selection.name)
		: data.namespaces.includes(selection.name));

	return (
		<main class="w-full max-w-7xl mx-auto px-4 md:px-8 pt-10 md:pt-16 pb-24">
			<header class={`flex-wrap items-end justify-between gap-x-8 gap-y-3 mb-8 md:mb-12 ${selection ? "hidden md:flex" : "flex"}`}>
				<h1 class="text-page font-semibold">Your packages</h1>
				<p class="text-gray-400">
					@{user.login}
					<button type="button" onClick={signOut} class="ml-4 min-h-11 text-blue-400 underline underline-offset-4 hover:text-white cursor-pointer">
						Sign out
					</button>
				</p>
			</header>

			{error && <p class="text-[#ff8f9c]">{error}</p>}

			{data && data.pending.length > 0 && (
				<section class="mb-10 bg-gray-900 px-5 py-4 md:px-6 md:py-5">
					<h2 class="font-semibold">Waiting for review</h2>
					<ul class="mt-1">
						{data.pending.map((request) => (
							<li key={request.url} class="flex flex-wrap items-baseline gap-x-3">
								<a href={request.url} target="_blank" rel="noopener noreferrer" class="py-1.5 text-blue-400 underline underline-offset-4 hover:text-white">
									{request.title}
								</a>
								<span class="text-sm text-gray-400">{formatAge(request.created)}</span>
							</li>
						))}
					</ul>
				</section>
			)}

			<div class="md:grid md:grid-cols-[18rem_minmax(0,1fr)] md:gap-12 lg:gap-16 items-start">
				<div class={`md:sticky md:top-24 md:max-h-[calc(100vh-8rem)] md:overflow-y-auto ${selection ? "hidden md:block" : ""}`}>
					{!data && !error && <div class="h-96 animate-pulse bg-gray-900" role="status" aria-label="Loading your packages" />}
					{data && data.packages.length > 8 && (
						<input
							type="search"
							value={filter}
							onInput={(event) => setFilter(event.currentTarget.value)}
							placeholder={`Find in ${data.packages.length} packages`}
							aria-label="Find a package"
							autocapitalize="none"
							class="w-full min-h-12 px-4 mb-3 bg-gray-900 border border-gray-700 outline-none focus:border-blue-500 placeholder:text-gray-400"
						/>
					)}
					{data && (
						<nav aria-label="Your packages and namespaces">
							{data.packages.length === 0 && <p class="text-gray-400">You have none yet.</p>}
							{packages.map((pkg) => (
								<Row
									key={pkg.name}
									href={`?package=${encodeURIComponent(pkg.name)}`}
									isCurrent={selection?.kind === "package" && selection.name === pkg.name}
									onClick={(event) => choose(event, { kind: "package", name: pkg.name })}
									note={pkg.latest ?? "New"}
								>
									{pkg.name}
								</Row>
							))}
							{data.packages.length > 0 && packages.length === 0 && <p class="py-3 text-gray-400">None of yours is called that.</p>}

							<h2 class="mt-8 mb-2 font-semibold">Namespaces</h2>
							{data.namespaces.map((name) => (
								<Row
									key={name}
									href={`?namespace=${encodeURIComponent(name)}`}
									isCurrent={selection?.kind === "namespace" && selection.name === name}
									onClick={(event) => choose(event, { kind: "namespace", name })}
								>
									{name}
								</Row>
							))}
							<a href="/registry/claim" class="inline-block mt-1 py-2.5 text-blue-400 underline underline-offset-4 hover:text-white">
								Claim a namespace
							</a>
						</nav>
					)}
				</div>

				<div class={selection ? "" : "hidden md:block"}>
					{selection && (
						<a href="/registry/manage" onClick={(event) => choose(event, null)} class="md:hidden inline-block py-2 mb-4 text-blue-400 underline underline-offset-4">
							Your packages
						</a>
					)}
					{!data ? null : !selection ? (
						<PublishHelp />
					) : !owned ? (
						<p class="text-gray-400">You don't own a {selection.kind} called {selection.name}.</p>
					) : selection.kind === "package" ? (
						<Package key={selection.name} name={selection.name} onRequest={addPending} />
					) : (
						<Namespace
							key={selection.name}
							name={selection.name}
							packages={data.packages.map((p) => p.name).filter((p) => p.startsWith(`${selection.name}/`))}
							onRequest={addPending}
						/>
					)}
				</div>
			</div>
		</main>
	);
}

function Row({ href, isCurrent, onClick, note, children }: {
	href: string;
	isCurrent: boolean;
	onClick: (event: MouseEvent) => void;
	note?: string;
	children: ComponentChildren;
}) {
	return (
		<a
			href={href}
			onClick={onClick}
			aria-current={isCurrent ? "page" : undefined}
			class="flex items-center justify-between gap-3 min-h-12 md:min-h-10 px-4 mb-px bg-gray-900 md:bg-transparent hover:bg-gray-800 aria-[current=page]:bg-blue-600"
		>
			<span class="truncate font-medium">{children}</span>
			{note && <span class="shrink-0 font-mono text-sm text-gray-400 [[aria-current=page]>&]:text-blue-100">{note}</span>}
		</a>
	);
}

function PublishCommand() {
	return (
		<div class="flex items-center max-w-md bg-gray-900">
			<code class="flex-1 px-5 py-4">lde publish</code>
			<CopyButton getText={() => "lde publish"} className="size-12 justify-center text-gray-300 hover:text-white" />
		</div>
	);
}

function PublishHelp() {
	return (
		<section>
			<h2 class="text-2xl font-semibold tracking-tight">Publish something new</h2>
			<p class="mt-2 mb-4 text-gray-400 max-w-xl">
				Run this in the folder of your project. A moderator looks at the first version of a package. Later ones are there within a minute.
			</p>
			<PublishCommand />
			<a href="/registry/publish" class="mt-3 inline-block py-2 text-blue-400 underline underline-offset-4 hover:text-white">How publishing works</a>
		</section>
	);
}

type OnRequest = (request: PendingRequest) => void;

function Package({ name, onRequest }: { name: string; onRequest: OnRequest }) {
	const { portfile, loading } = usePortfile(name);
	const [revoking, setRevoking] = useState<string | null>(null);
	const [requested, setRequested] = useState<Set<string>>(new Set());
	const latest = portfile && latestVersion(portfile);

	return (
		<article class="flex flex-col gap-12">
			<header>
				<h2 class="flex flex-wrap items-baseline gap-x-4 text-4xl font-semibold tracking-tight break-all">
					{name}
					{latest && <span class="font-mono text-xl font-normal tracking-normal text-gray-400">{latest}</span>}
				</h2>
				{portfile?.description && <p class="mt-2 text-gray-400">{portfile.description}</p>}
				<a href={`/registry/${name}`} class="mt-1 inline-block py-2 text-blue-400 underline underline-offset-4 hover:text-white">See its page</a>
			</header>

			<section>
				<h3 class="mb-3 text-xl font-semibold">Versions</h3>
				{loading && <div class="h-48 animate-pulse bg-gray-900" role="status" aria-label="Loading versions" />}
				{!loading && !portfile && <p class="text-[#ff8f9c]">The versions could not be loaded.</p>}
				{portfile && (
					<>
						{revoking && (
							<Revoke
								key={revoking}
								name={name}
								version={revoking}
								onCancel={() => setRevoking(null)}
								onRequest={(request) => {
									setRequested(new Set([...requested, revoking]));
									setRevoking(null);
									onRequest(request);
								}}
							/>
						)}
						<VersionList portfile={portfile} limit={5}>
							{(version, isRevoked) =>
								requested.has(version) ? (
									<span class="px-3 text-sm text-gray-400">Requested</span>
								) : (
									!isRevoked && (
										<button type="button" onClick={() => setRevoking(version)} aria-label={`Revoke ${version}`} class={VERSION_ACTION}>
											Revoke
										</button>
									)
								)
							}
						</VersionList>
					</>
				)}
			</section>

			<section>
				<h3 class="text-xl font-semibold">Publish a version</h3>
				<p class="mt-1 mb-4 text-gray-400">Raise the version in <code class="text-sm">lde.json</code>, then run this in the project.</p>
				<PublishCommand />
				{portfile?.git?.includes("github.com") && <Upload name={name} onRequest={onRequest} />}
			</section>

			<section>
				<h3 class="mb-3 text-xl font-semibold">Owners</h3>
				<OwnerManager kind="package" name={name} onRequest={onRequest} />
			</section>
		</article>
	);
}

function Revoke({ name, version, onCancel, onRequest }: { name: string; version: string; onCancel: () => void; onRequest: OnRequest }) {
	const [busy, setBusy] = useState(false);
	const [error, setError] = useState<string | null>(null);
	const box = useRef<HTMLDivElement>(null);

	useEffect(() => {
		box.current?.focus();
		box.current?.scrollIntoView({ block: "nearest" });
	}, []);

	const revoke = async () => {
		setBusy(true);
		setError(null);
		try {
			const response = await fetch("/api/revoke", {
				method: "POST",
				headers: { "Content-Type": "application/json" },
				body: JSON.stringify({ package: name, version }),
			});
			const data = (await response.json()) as { url?: string; error?: string };
			if (!response.ok || !data.url) throw new Error(data.error ?? "It could not be revoked.");
			onRequest({ title: `Revoke ${name}@${version}`, url: data.url, created: new Date().toISOString() });
		} catch (e) {
			setError(e instanceof Error ? e.message : "It could not be revoked.");
			setBusy(false);
		}
	};

	return (
		<div ref={box} tabIndex={-1} role="alertdialog" aria-label={`Revoke ${version}`} class="mb-4 p-5 bg-gray-900 border-l-4 border-[#ff8f9c] outline-none scroll-mt-24">
			<p class="font-semibold">Revoke {version}?</p>
			<p class="mt-1 text-gray-300 max-w-xl">
				lde no longer picks this version. Its files stay where they are. You can't undo it here.
			</p>
			{error && <p class="mt-3 text-[#ff8f9c]">{error}</p>}
			<div class="mt-4 flex flex-wrap gap-3">
				<button type="button" onClick={revoke} disabled={busy} class="min-h-11 px-5 font-medium bg-[#ff8f9c] text-gray-950 hover:bg-[#ffb0b9] cursor-pointer disabled:opacity-60">
					{busy ? "Revoking" : `Revoke ${version}`}
				</button>
				<button type="button" onClick={onCancel} disabled={busy} class="min-h-11 px-5 font-medium border border-gray-600 hover:border-white cursor-pointer">
					Keep it
				</button>
			</div>
		</div>
	);
}

const VERSION_RE = /^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$/;

function Upload({ name, onRequest }: { name: string; onRequest: OnRequest }) {
	const [version, setVersion] = useState("");
	const [file, setFile] = useState<File | null>(null);
	const [busy, setBusy] = useState(false);
	const [error, setError] = useState<string | null>(null);

	const upload = async (event: Event) => {
		event.preventDefault();
		if (!file) return setError("Choose an archive first.");
		if (!VERSION_RE.test(version.trim())) return setError("A version looks like 1.0.0.");
		setBusy(true);
		setError(null);
		try {
			const form = new FormData();
			form.set("package", name);
			form.set("version", version.trim());
			form.set("file", file);
			const response = await fetch("/api/upload", { method: "POST", body: form });
			const data = (await response.json()) as { url?: string; error?: string };
			if (!response.ok || !data.url) throw new Error(data.error ?? "The upload failed.");
			onRequest({ title: `Publish ${name}@${version.trim()} from an archive`, url: data.url, created: new Date().toISOString() });
			setFile(null);
			setVersion("");
			(event.target as HTMLFormElement).reset();
		} catch (e) {
			setError(e instanceof Error ? e.message : "The upload failed.");
		} finally {
			setBusy(false);
		}
	};

	return (
		<details class="mt-3 max-w-xl">
			<summary class="inline-block py-2 text-blue-400 underline underline-offset-4 hover:text-white cursor-pointer">Upload an archive instead</summary>
			<form onSubmit={upload} class="mt-3 p-5 bg-gray-900 flex flex-col gap-4 items-start">
				<label class="w-full">
					<span class="block mb-1.5 font-medium">Version</span>
					<input
						type="text"
						value={version}
						onInput={(event) => setVersion(event.currentTarget.value)}
						placeholder="1.0.0"
						class="w-40 min-h-12 px-4 font-mono bg-gray-950 border border-gray-700 outline-none focus:border-blue-500 placeholder:text-gray-500"
					/>
				</label>
				<label class="w-full">
					<span class="block mb-1.5 font-medium">Archive</span>
					<input
						type="file"
						accept=".tar.gz,.tgz,.tar.bz2,.tbz2,.tar.xz,.txz,.zip"
						onChange={(event) => setFile(event.currentTarget.files?.[0] ?? null)}
						class="w-full text-gray-300 file:mr-4 file:min-h-12 file:px-4 file:border-0 file:bg-gray-800 file:text-white file:font-medium file:cursor-pointer"
					/>
				</label>
				<p class="text-sm text-gray-400">A .tar.gz, .tar.bz2, .tar.xz or .zip of at most 50 MB. It is kept in a release of your GitHub repository.</p>
				{error && <p class="text-[#ff8f9c]">{error}</p>}
				<button type="submit" disabled={busy} class="min-h-12 px-5 font-medium bg-blue-600 hover:bg-blue-700 cursor-pointer disabled:opacity-60">
					{busy ? "Uploading" : "Upload"}
				</button>
			</form>
		</details>
	);
}

function Namespace({ name, packages, onRequest }: { name: string; packages: string[]; onRequest: OnRequest }) {
	return (
		<article class="flex flex-col gap-12">
			<header>
				<h2 class="text-4xl font-semibold tracking-tight break-all">{name}</h2>
				<p class="mt-2 text-gray-400 max-w-xl">
					Name a package <code class="text-sm text-white">{name}/example</code> in its <code class="text-sm text-white">lde.json</code> to publish it here.
				</p>
			</header>
			<section>
				<h3 class="mb-3 text-xl font-semibold">Packages</h3>
				{packages.length === 0 ? (
					<p class="text-gray-400">There are none in it yet.</p>
				) : (
					<ul class="flex flex-col items-start">
						{packages.map((pkg) => (
							<li key={pkg}>
								<a href={`?package=${encodeURIComponent(pkg)}`} class="inline-block py-1.5 text-blue-400 underline underline-offset-4 hover:text-white">{pkg}</a>
							</li>
						))}
					</ul>
				)}
			</section>
			<section>
				<h3 class="mb-3 text-xl font-semibold">Owners</h3>
				<OwnerManager kind="namespace" name={name} onRequest={onRequest} />
			</section>
		</article>
	);
}
