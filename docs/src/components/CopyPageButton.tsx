import { CopyButton } from "./CopyButton";

interface CopyPageButtonProps {
	/** Raw markdown body of the page to copy. */
	markdown: string;
}

export default function CopyPageButton({ markdown }: CopyPageButtonProps) {
	return (
		<CopyButton
			getText={() => markdown}
			label="Copy page"
			copiedLabel="Copied"
			className="justify-center min-w-32 min-h-11 px-3.5 whitespace-nowrap border border-gray-700 font-medium text-gray-300 hover:text-white hover:border-white"
		/>
	);
}
