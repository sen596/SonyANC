.PHONY: all test build build-universal run package install clean

APP_NAME = SonyANC.app
ZIP_NAME = SonyANC-v1.0.0-macOS-Universal.zip

all: test build

test:
	@chmod +x scripts/clt_build.sh scripts/test.sh
	@./scripts/test.sh

build:
	@chmod +x scripts/clt_build.sh scripts/build.sh
	@./scripts/build.sh

build-universal:
	@chmod +x scripts/clt_build.sh scripts/build.sh
	@./scripts/build.sh --universal

run: build
	@open $(APP_NAME)

package: build-universal
	@echo "=== Creating Universal Distribution Archive ==="
	@rm -f $(ZIP_NAME) $(ZIP_NAME).sha256
	@ditto -c -k --keepParent $(APP_NAME) $(ZIP_NAME)
	@shasum -a 256 $(ZIP_NAME) > $(ZIP_NAME).sha256
	@echo "Archive created: $(ZIP_NAME)"
	@cat $(ZIP_NAME).sha256

install: build
	@echo "=== Installing to /Applications ==="
	@pkill -x SonyANC 2>/dev/null || true
	@rm -rf /Applications/$(APP_NAME)
	@cp -R $(APP_NAME) /Applications/
	@touch /Applications/$(APP_NAME)
	@/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/$(APP_NAME) 2>/dev/null || true
	@echo "Installed to /Applications/$(APP_NAME)"

clean:
	@echo "=== Cleaning Build Artifacts ==="
	@rm -rf $(APP_NAME) .build SonyANC SonyANC_arm64 SonyANC_x86_64 AppIcon.icns AppIcon.iconset $(ZIP_NAME) $(ZIP_NAME).sha256
	@echo "Clean completed."
