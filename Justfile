test:
	lde test

check:
	lde -C tools run
	lye check packages tools
