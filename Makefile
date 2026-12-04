APP_NAME      := SeatLock
BUNDLE_ID     := in.vjex.seatlock
BUILD_DIR     := build
APP           := $(BUILD_DIR)/$(APP_NAME).app
BINARY        := .build/release/$(APP_NAME)
SIGN_IDENTITY ?= SeatLock Dev
VERSION       ?= 0.1.0

.PHONY: all build bundle sign run install test clean

all: sign

build:
	swift build -c release

bundle: build
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp $(BINARY) $(APP)/Contents/MacOS/$(APP_NAME)
	sed -e 's/__VERSION__/$(VERSION)/g' -e 's/__BUNDLE_ID__/$(BUNDLE_ID)/g' Resources/Info.plist > $(APP)/Contents/Info.plist
	cp Resources/*.icns $(APP)/Contents/Resources/ 2>/dev/null || true

sign: bundle
	@if security find-identity -v -p codesigning | grep -q "$(SIGN_IDENTITY)"; then \
		codesign --force --options runtime --entitlements Resources/SeatLock.entitlements --sign "$(SIGN_IDENTITY)" $(APP); \
	else \
		echo "warning: identity '$(SIGN_IDENTITY)' not found, ad-hoc signing (camera permission will re-prompt after rebuilds)"; \
		codesign --force --entitlements Resources/SeatLock.entitlements --sign - $(APP); \
	fi
	codesign --verify --verbose=2 $(APP)

run: sign
	pkill -x $(APP_NAME) || true
	open $(APP)

install: sign
	pkill -x $(APP_NAME) || true
	rm -rf /Applications/$(APP_NAME).app
	cp -R $(APP) /Applications/
	open /Applications/$(APP_NAME).app

test:
	swift test

clean:
	rm -rf .build $(BUILD_DIR)
