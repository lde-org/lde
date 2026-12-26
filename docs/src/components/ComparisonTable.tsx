export type ComparisonRow = {
	feature: string;
	href: string;
	subtitle?: string;
	/** "y", "n" and "wip", or text. What follows "y:" and "a:" is the name of it. */
	values: string[];
};

const TOOLS = ["lde", "LuaRocks", "Lux"];

function Value({ value, href }: { value: string; href: string }) {
	if (value === "y") return <span class="text-[#7fe0b0] font-medium">Yes</span>;
	if (value === "n") return <span class="text-gray-500">No</span>;
	if (value === "wip") return <span class="text-[#ffc978]">In progress</span>;
	if (value.startsWith("y:")) return <span class="text-[#7fe0b0] font-medium">Yes, {value.slice(2)}</span>;
	if (value.startsWith("a:")) return <a href={href} class="font-mono text-sm text-blue-400 underline underline-offset-4">{value.slice(2)}</a>;
	return <span>{value}</span>;
}

export default function ComparisonTable({ rows }: { rows: ComparisonRow[] }) {
	return (
		<table class="w-full block sm:table">
			<thead class="hidden sm:table-header-group">
				<tr class="text-left border-b border-gray-700">
					<th scope="col" class="py-3 pr-4 w-1/2"><span class="sr-only">Feature</span></th>
					{TOOLS.map((tool) => <th key={tool} scope="col" class="py-3 px-4 font-semibold">{tool}</th>)}
				</tr>
			</thead>
			<tbody class="block sm:table-row-group">
				{rows.map(({ feature, href, subtitle, values }) => (
					<tr key={feature} class="grid grid-cols-3 gap-x-3 gap-y-3 py-5 sm:py-0 sm:table-row border-b border-gray-800">
						<th scope="row" class="col-span-3 sm:py-4 sm:pr-4 text-left font-medium">
							<a href={href} class="hover:underline underline-offset-4">{feature}</a>
							{subtitle && <span class="block text-sm font-normal text-gray-400">{subtitle}</span>}
						</th>
						{values.map((value, i) => (
							<td key={TOOLS[i]} class={`sm:px-4 sm:py-4 align-top ${i === 0 ? "sm:bg-gray-900" : ""}`}>
								<span class="block sm:hidden text-sm text-gray-400">{TOOLS[i]}</span>
								<Value value={value} href={href} />
							</td>
						))}
					</tr>
				))}
			</tbody>
		</table>
	);
}
