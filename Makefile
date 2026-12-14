# Xcode is required: the command line tools alone cannot build an app target.
DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
XCODEBUILD = DEVELOPER_DIR=$(DEVELOPER_DIR) xcodebuild -project Overture.xcodeproj -scheme Overture -destination 'platform=macOS'
APP = $(shell DEVELOPER_DIR=$(DEVELOPER_DIR) xcodebuild -project Overture.xcodeproj -scheme Overture -configuration Debug -showBuildSettings 2>/dev/null | awk -F' = ' '/ BUILT_PRODUCTS_DIR /{print $$2}')/Overture.app

.PHONY: build test run clean screenshots dmg

build:
	$(XCODEBUILD) -configuration Debug build

test:
	$(XCODEBUILD) -configuration Debug test

run: build
	@pkill -f "Overture.app/Contents/MacOS/Overture" || true
	open "$(APP)"

clean:
	$(XCODEBUILD) clean

# Renders the README images in assets/readme from the real views fed a made-up machine.
screenshots:
	TEST_RUNNER_OVERTURE_SCREENSHOTS=1 $(XCODEBUILD) -configuration Debug test -only-testing:OvertureTests/ReadmeScreenshots

# A Release DMG for GitHub Releases: universal (Apple Silicon and Intel), ad-hoc signed,
# not notarized. Writes build/Overture-<version>.dmg.
VERSION = $(shell awk -F' = ' '/MARKETING_VERSION/{gsub(/;/,"",$$2); print $$2; exit}' Overture.xcodeproj/project.pbxproj)
RELEASE_DIR = build/release
DMG = build/Overture-$(VERSION).dmg

dmg:
	rm -rf $(RELEASE_DIR) $(DMG)
	$(XCODEBUILD) -configuration Release -derivedDataPath build/derived \
		ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build
	mkdir -p $(RELEASE_DIR)
	cp -R build/derived/Build/Products/Release/Overture.app $(RELEASE_DIR)/
	ln -s /Applications $(RELEASE_DIR)/Applications
	hdiutil create -volname "Overture $(VERSION)" -srcfolder $(RELEASE_DIR) -fs HFS+ -format UDZO -ov $(DMG)
	@echo "Built $(DMG)"
