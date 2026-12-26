// Tabs that also work with the arrow keys: [data-tabs] has the [role=tab]s and their panels.
for (const group of document.querySelectorAll<HTMLElement>("[data-tabs]")) {
	const tabs = [...group.querySelectorAll<HTMLElement>("[role=tab]")];
	const choose = (chosen: HTMLElement) => {
		for (const tab of tabs) {
			tab.setAttribute("aria-selected", String(tab === chosen));
			tab.tabIndex = tab === chosen ? 0 : -1;
			document.getElementById(tab.getAttribute("aria-controls")!)!.hidden = tab !== chosen;
		}
	};
	tabs.forEach((tab, i) => {
		tab.addEventListener("click", () => choose(tab));
		tab.addEventListener("keydown", (event) => {
			const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[event.key];
			if (!step) return;
			event.preventDefault();
			const next = tabs[(i + step + tabs.length) % tabs.length];
			choose(next);
			next.focus();
		});
	});
	const own = tabs.find((tab) => tab.dataset.system && new RegExp(tab.dataset.system).test(navigator.userAgent));
	if (own) choose(own);
}
