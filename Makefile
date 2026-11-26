# Xcode is required: the command line tools alone cannot build an app target.
DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
XCODEBUILD = DEVELOPER_DIR=$(DEVELOPER_DIR) xcodebuild -project DevNest.xcodeproj -scheme DevNest -destination 'platform=macOS'
APP = $(shell DEVELOPER_DIR=$(DEVELOPER_DIR) xcodebuild -project DevNest.xcodeproj -scheme DevNest -configuration Debug -showBuildSettings 2>/dev/null | awk -F' = ' '/ BUILT_PRODUCTS_DIR /{print $$2}')/DevNest.app

.PHONY: build test run clean

build:
	$(XCODEBUILD) -configuration Debug build

test:
	$(XCODEBUILD) -configuration Debug test

run: build
	@pkill -f "DevNest.app/Contents/MacOS/DevNest" || true
	open "$(APP)"

clean:
	$(XCODEBUILD) clean
