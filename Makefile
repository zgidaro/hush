.PHONY: build install test check
build:
	./scripts/build.sh
install: build
	-pkill -x Hush && sleep 1
	rm -rf /Applications/Hush.app
	cp -cR build/Hush.app /Applications/
	open /Applications/Hush.app
test:
	./scripts/setup.sh && swift test
check:
	build/Hush.app/Contents/MacOS/Hush --check </dev/null
