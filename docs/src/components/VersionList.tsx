import { useState } from "preact/hooks";
import type { ComponentChildren } from "preact";
import { versionCommit, versionGit, type Portfile } from "../hooks/usePortfile";
import { latestVersion, sortedVersions } from "../lib/versions";

interface Props {
	portfile: Portfile;
	/** How many to show before "Show all". */
	limit: number;
	/** What can be done with a version. */
	children: (version: string, isRevoked: boolean) => ComponentChildren;
}

/** For buttons in it, which are there on every row and so should be quiet. */
export const VERSION_ACTION =
	"inline-flex items-center gap-2 min-h-11 px-3 text-sm font-medium text-gray-300 hover:bg-gray-800 hover:text-white cursor-pointer";

export default function VersionList({ portfile, limit, children }: Props) {
	const [isOpen, setIsOpen] = useState(false);
	const versions = sortedVersions(portfile.versions ?? {});
	const latest = latestVersion(portfile);

	if (versions.length === 0) return <p class="text-gray-400">No versions yet.</p>;

	return (
		<div>
			<ul class="border-t border-gray-800">
				{(isOpen ? versions : versions.slice(0, limit)).map(([version, entry]) => {
					const isRevoked = portfile.revoked?.includes(version) ?? false;
					const archive = typeof entry === "object" ? entry.archive : undefined;
					const git = versionGit(portfile, entry)?.replace(/\.git$/, "");
					const commit = versionCommit(entry);
					return (
						<li key={version} class="flex items-center gap-x-3 min-h-14 border-b border-gray-800">
							<span class={`font-mono ${isRevoked ? "line-through text-gray-500" : ""}`}>{version}</span>
							{version === latest && <span class="px-2 py-0.5 text-sm font-medium bg-blue-600">Latest</span>}
							{isRevoked && <span class="text-sm text-[#ff8f9c]">Revoked</span>}
							{(archive || (git && commit)) && (
								<a
									href={archive ?? `${git}/commit/${commit}`}
									target="_blank"
									rel="noopener noreferrer"
									class="ml-auto py-2 font-mono text-sm text-gray-400 hover:text-white hover:underline underline-offset-4"
								>
									{archive ? "Archive" : commit!.slice(0, 7)}
								</a>
							)}
							<span class="w-28 flex justify-end">{children(version, isRevoked)}</span>
						</li>
					);
				})}
			</ul>
			{versions.length > limit && (
				<button
					type="button"
					onClick={() => setIsOpen(!isOpen)}
					class="mt-2 min-h-11 text-blue-400 underline underline-offset-4 hover:text-white cursor-pointer"
				>
					{isOpen ? "Show fewer" : `Show all ${versions.length} versions`}
				</button>
			)}
		</div>
	);
}
