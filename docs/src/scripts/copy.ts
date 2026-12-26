// Copies the text of the <code> before a button.
for (const button of document.querySelectorAll<HTMLElement>("button.copy")) {
	button.addEventListener("click", async () => {
		await navigator.clipboard.writeText(button.previousElementSibling!.textContent!.trim());
		button.textContent = "Copied";
		setTimeout(() => (button.textContent = "Copy"), 1500);
	});
}
