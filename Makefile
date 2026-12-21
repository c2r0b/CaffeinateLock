.PHONY: build install clean

# make build                       build build/CaffeinateLock.app (ad-hoc signed unless CODESIGN_IDENTITY is set)
# make install                     build, then install into /Applications and launch
# make install INSTALL_DIR=~/Applications
# make install RESET_PERMISSIONS=1 also clear the stale Accessibility / Input Monitoring entries
build:
	./scripts/build_app.sh

install: build
	./scripts/install_app.sh

clean:
	rm -rf build .build
