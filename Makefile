APP := build/Dozebot.app
INSTALLED := /Applications/Dozebot.app

.PHONY: help build test quit icon app installer run install uninstall clean

help:
	@echo "make install   - build the app, copy it to /Applications and open it"
	@echo "make run       - build the app and open it from build/"
	@echo "make test      - all tests (needs Xcode, not only the Command Line Tools)"
	@echo "make installer - build/Dozebot.pkg, for other Macs (needs Xcode)"
	@echo "make icon      - draw Resources/AppIcon.icns again, after a change to the robot"
	@echo "make uninstall - quit the app and remove it from /Applications"
	@echo "make clean"

build:
	swift build

test: build
	swift test
	python3 scripts/test-app.py

# The app turns normal sleep back on when it quits. Wait for that. Before 0.3.0 its process was AIWork.
quit:
	-@pkill -x 'AIWork|Dozebot'
	@while pgrep -x 'AIWork|Dozebot' >/dev/null; do sleep 0.2; done

icon: build
	rm -rf build/AppIcon.iconset
	.build/debug/Dozebot --app-icon build/AppIcon.iconset
	iconutil --convert icns --output Resources/AppIcon.icns build/AppIcon.iconset

app:
	./scripts/make-app-bundle.sh

installer:
	./scripts/make-installer.sh

run: app quit
	open "$(APP)"

install: app quit
	rm -rf "$(INSTALLED)"
	ditto "$(APP)" "$(INSTALLED)"
	@if [ "$$(plutil -extract CFBundleIdentifier raw '/Applications/AI Work.app/Contents/Info.plist' 2>/dev/null)" = io.github.aiwork.app ]; then rm -rf '/Applications/AI Work.app'; echo "Removed AI Work, the app's name before 0.3.0"; fi
	open "$(INSTALLED)"

# Turn off Start at login in the app first.
uninstall: quit
	rm -rf "$(INSTALLED)"
	@if ls /etc/sudoers.d/ai-work-* >/dev/null 2>&1; then echo "Removing the permissions needs your password."; sudo rm -f /etc/sudoers.d/ai-work-lid /etc/sudoers.d/ai-work-wake; fi

clean:
	rm -rf .build build
