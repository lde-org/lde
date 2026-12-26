test:
	lde test

check:
	lde -C tools/layers run
	lye check packages tools
