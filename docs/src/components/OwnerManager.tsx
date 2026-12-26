import { useEffect, useState } from "preact/hooks";
import type { PendingRequest } from "../lib/manage";

interface Owner {
	id: number;
	login: string | null;
}

interface OwnersResponse {
	owners?: Owner[];
	canEdit?: boolean;
	error?: string;
}

interface Props {
	kind: "package" | "namespace";
	name: string;
	/** With this, owners can be added here. Without, there is a link to where they can. */
	onRequest?: (request: PendingRequest) => void;
}

export default function OwnerManager({ kind, name, onRequest }: Props) {
	const [owners, setOwners] = useState<Owner[] | null>(null);
	const [canEdit, setCanEdit] = useState(false);
	const [error, setError] = useState<string | null>(null);
	const [login, setLogin] = useState("");
	const [submitting, setSubmitting] = useState(false);

	useEffect(() => {
		let cancelled = false;
		fetch(`/api/owners?${kind}=${encodeURIComponent(name)}`)
			.then((response) => response.json() as Promise<OwnersResponse>)
			.then((data) => {
				if (cancelled) return;
				if (data.error) return setError(data.error);
				setOwners(data.owners ?? []);
				setCanEdit(data.canEdit === true);
			})
			.catch(() => !cancelled && setError("The owners could not be loaded."));
		return () => {
			cancelled = true;
		};
	}, [kind, name]);

	const submit = async (event: Event) => {
		event.preventDefault();
		const who = login.trim().replace(/^@/, "");
		if (!who || submitting) return;
		setSubmitting(true);
		setError(null);
		try {
			const response = await fetch("/api/owners", {
				method: "POST",
				headers: { "Content-Type": "application/json" },
				body: JSON.stringify({ [kind]: name, login: who }),
			});
			const data = (await response.json()) as { url?: string; error?: string };
			if (!response.ok || !data.url) throw new Error(data.error ?? "The owner could not be added.");
			onRequest!({ title: `Add @${who} as an owner of ${name}`, url: data.url, created: new Date().toISOString() });
			setLogin("");
		} catch (e) {
			setError(e instanceof Error ? e.message : "The owner could not be added.");
		} finally {
			setSubmitting(false);
		}
	};

	return (
		<div>
			{owners && (
				<p class="flex flex-wrap gap-x-4 gap-y-1">
					{owners.length === 0 && <span class="text-gray-400">Nobody</span>}
					{owners.map((owner) => (
						<a
							key={owner.id}
							href={owner.login ? `https://github.com/${owner.login}` : `https://api.github.com/user/${owner.id}`}
							target="_blank"
							rel="noopener noreferrer"
							class="text-blue-400 hover:text-white hover:underline underline-offset-4"
						>
							{owner.login ? `@${owner.login}` : `User ${owner.id}`}
						</a>
					))}
				</p>
			)}
			{!owners && !error && <div class="h-6 w-24 animate-pulse bg-gray-800" role="status" aria-label="Loading owners" />}

			{canEdit && !onRequest && (
				<a
					href={`/registry/manage?${kind}=${encodeURIComponent(name)}`}
					class="mt-3 inline-block py-1 text-blue-400 underline underline-offset-4 hover:text-white"
				>
					Manage this {kind}
				</a>
			)}

			{canEdit && onRequest && (
				<form onSubmit={submit} class="mt-4 max-w-md">
					<div class="flex">
						<input
							type="text"
							value={login}
							onInput={(event) => setLogin(event.currentTarget.value)}
							placeholder="GitHub username"
							aria-label="GitHub username"
							autocapitalize="none"
							class="min-w-0 flex-1 min-h-12 px-4 bg-gray-950 border border-gray-700 border-r-0 outline-none focus:border-blue-500 placeholder:text-gray-500"
						/>
						<button
							type="submit"
							disabled={submitting || !login.trim()}
							class="min-h-12 px-5 font-medium bg-blue-600 hover:bg-blue-700 cursor-pointer disabled:cursor-default disabled:bg-gray-800 disabled:text-gray-400"
						>
							{submitting ? "Adding" : "Add owner"}
						</button>
					</div>
					<p class="mt-2 text-sm text-gray-400">An owner can publish, revoke, and add other owners. A moderator confirms it.</p>
				</form>
			)}
			{error && <p class="mt-2 text-[#ff8f9c]">{error}</p>}
		</div>
	);
}
