APP_NAME      := SeatLock
DISPLAY_NAME  := Safe Lock
BUNDLE_ID     := in.vjex.seatlock
BUILD_DIR     := build
APP           := $(BUILD_DIR)/$(DISPLAY_NAME).app
INSTALLED_APP := /Applications/$(DISPLAY_NAME).app
LEGACY_APP    := /Applications/SeatLock.app
SIGN_IDENTITY ?= SeatLock Dev
VERSION       ?= $(shell cat VERSION)
DMG           := $(BUILD_DIR)/SafeLock-$(VERSION).dmg

ifeq ($(UNIVERSAL),1)
SWIFT_FLAGS   := --arch arm64 --arch x86_64
BINARY        := .build/apple/Products/Release/$(APP_NAME)
else
SWIFT_FLAGS   :=
BINARY        := .build/release/$(APP_NAME)
endif

.PHONY: all build bundle sign run install dmg test clean

all: sign

build:
	swift build -c release $(SWIFT_FLAGS)

bundle: build
	rm -rf "$(APP)" $(BUILD_DIR)/$(APP_NAME).app
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp $(BINARY) "$(APP)/Contents/MacOS/$(APP_NAME)"
	sed -e 's/__VERSION__/$(VERSION)/g' -e 's/__BUNDLE_ID__/$(BUNDLE_ID)/g' Resources/Info.plist > "$(APP)/Contents/Info.plist"
	cp Resources/*.icns "$(APP)/Contents/Resources/" 2>/dev/null || true
	cp Resources/*.gif "$(APP)/Contents/Resources/"

sign: bundle
	@if security find-identity -v -p codesigning | grep -q "$(SIGN_IDENTITY)"; then \
		codesign --force --options runtime --entitlements Resources/SeatLock.entitlements --sign "$(SIGN_IDENTITY)" "$(APP)"; \
	else \
		echo "warning: identity '$(SIGN_IDENTITY)' not found, ad-hoc signing (camera permission will re-prompt after rebuilds)"; \
		codesign --force --entitlements Resources/SeatLock.entitlements --sign - "$(APP)"; \
	fi
	codesign --verify --verbose=2 "$(APP)"

run: sign
	pkill -x $(APP_NAME) || true
	open "$(APP)"

install: sign
	pkill -x $(APP_NAME) || true
	rm -rf "$(INSTALLED_APP)" "$(LEGACY_APP)"
	cp -R "$(APP)" /Applications/
	open "$(INSTALLED_APP)"

dmg:
	$(MAKE) sign UNIVERSAL=1
	./scripts/make-dmg.sh "$(APP)" "$(DMG)" "$(DISPLAY_NAME)"

test:
	swift test

clean:
	rm -rf .build $(BUILD_DIR)
