VERSION ?= $(shell tr -d '[:space:]' < VERSION)
CODESIGN_IDENTITY ?= Apple Development
EXPECTED_CODESIGN_AUTHORITY_PREFIX ?= Authority=Apple Development:
CODE_SIGN_STYLE ?= Manual
DEVELOPMENT_TEAM ?=
BUILD_NUMBER ?= 1
RELEASE_DIR ?= .release
RELEASE_TAG ?= v$(VERSION)
APP_INSTALL_DIR ?= /Applications
SPARKLE_PUBLIC_KEY ?=
ARGS ?=

.PHONY: xcodeproj build build-clean run run-clean cli check periphery release install installed clean

xcodeproj:
	/bin/bash -lc 'cd "$(CURDIR)" && \
	source ./script/setup.sh && \
	export XCODEGEN_WINMUX_VERSION="$(VERSION)" && \
	export XCODEGEN_WINMUX_BUILD_NUMBER="$(BUILD_NUMBER)" && \
	export XCODEGEN_WINMUX_CODE_SIGN_IDENTITY="$(CODESIGN_IDENTITY)" && \
	export XCODEGEN_WINMUX_DEVELOPMENT_TEAM="$(DEVELOPMENT_TEAM)" && \
	export XCODEGEN_WINMUX_SPARKLE_PUBLIC_KEY="$(SPARKLE_PUBLIC_KEY)" && \
	./script/install-dep.sh --xcodegen && \
	./.deps/xcodegen/xcodegen'

build:
	/bin/bash -lc 'cd "$(CURDIR)" && \
	source ./script/setup.sh && \
	swift build --force-resolved-versions && \
	swift build --force-resolved-versions --target AppBundleTests && \
	rm -rf .debug && \
	mkdir .debug && \
	cp -r .build/debug/winmuxx .debug && \
	cp -r .build/debug/WinMuxApp .debug'

build-clean:
	/bin/bash -lc 'cd "$(CURDIR)" && rm -rf .build .debug'
	$(MAKE) build VERSION="$(VERSION)"

run:
	$(MAKE) build VERSION="$(VERSION)"
	/bin/bash -lc 'cd "$(CURDIR)" && \
	if pgrep -x yabai >/dev/null 2>&1; then echo "warning: yabai is still running and may conflict with WinMuxX" >&2; fi && \
	if pgrep -x skhd >/dev/null 2>&1; then echo "warning: skhd is still running; its yabai shortcuts will keep firing" >&2; fi && \
	config_path="$${WINMUX_CONFIG_PATH:-}"; \
	if [ -n "$$config_path" ]; then \
	    if [ ! -f "$$config_path" ]; then \
	        echo "Missing WinMuxX config: $$config_path" >&2; \
	        exit 1; \
	    fi; \
	    exec ./.debug/WinMuxApp --config-path "$$config_path" $(ARGS); \
	else \
	    exec ./.debug/WinMuxApp $(ARGS); \
	fi'

run-clean:
	$(MAKE) build-clean VERSION="$(VERSION)"
	/bin/bash -lc 'cd "$(CURDIR)" && \
	if pgrep -x yabai >/dev/null 2>&1; then echo "warning: yabai is still running and may conflict with WinMuxX" >&2; fi && \
	if pgrep -x skhd >/dev/null 2>&1; then echo "warning: skhd is still running; its yabai shortcuts will keep firing" >&2; fi && \
	config_path="$${WINMUX_CONFIG_PATH:-}"; \
	if [ -n "$$config_path" ]; then \
	    if [ ! -f "$$config_path" ]; then \
	        echo "Missing WinMuxX config: $$config_path" >&2; \
	        exit 1; \
	    fi; \
	    exec ./.debug/WinMuxApp --config-path "$$config_path" $(ARGS); \
	else \
	    exec ./.debug/WinMuxApp $(ARGS); \
	fi'

cli:
	$(MAKE) build VERSION="$(VERSION)"
	/bin/bash -lc 'cd "$(CURDIR)" && exec ./.debug/winmuxx $(ARGS)'

check:
	/bin/bash -lc 'cd "$(CURDIR)" && \
	set -euo pipefail && \
	{ test -x ./.deps/config-schema/bin/python || { echo "Missing schema test environment. Run: python3 -m venv .deps/config-schema && ./.deps/config-schema/bin/pip install --requirement requirements-schema.txt" >&2; exit 1; }; } && \
	source ./script/setup.sh && \
	mkdir -p .build && \
	python3 script/check_contributor_guidance.py && \
	python3 script/check_file_size.py && \
	python3 -m unittest script/test_contributor_guidance.py && \
	./.deps/config-schema/bin/python script/test_config_schema.py && \
	swift test --force-resolved-versions --no-parallel 2>&1 | tee .build/test-output.log && \
	python3 -m unittest script/test_validate_appcast.py && \
	python3 -m unittest script/test_fork_identity.py && \
	python3 -m unittest script/test_swift_version.py && \
	python3 -m unittest script/test_signing_cleanup.py && \
	python3 -m unittest script/test_sketchybar_state.py && \
	python3 -m unittest script/test_profile_runtime.py script/test_compare_runtime_profiles.py script/test_install_fork.py && \
	swift package --force-resolved-versions resolve'

# Manual dead-code scan (not part of `make check`); `periphery:ignore`
# annotations in Sources are reviewed through this target.
periphery:
	/bin/bash -lc 'cd "$(CURDIR)" && source ./script/setup.sh && ./script/install-dep.sh --periphery && ./.deps/periphery/periphery scan'

release:
	$(MAKE) fork-build VERSION="$(VERSION)" BUILD_NUMBER="$(BUILD_NUMBER)"

install:
	@echo 'Install .release/WinMuxX.app explicitly. This target never replaces WinMux.app.' >&2
	@exit 1
installed: install

.PHONY: fork-build
fork-build:
	VERSION="$(VERSION)" BUILD_NUMBER="$(BUILD_NUMBER)" bash script/fork-build.sh

# Renders the site/README pictures from the real sidebar and tab views around drawn windows;
# see docs/MARKETING.md.
MARKETING_DIR ?= $(RELEASE_DIR)/marketing
.PHONY: marketing-images
marketing-images:
	/bin/bash -lc 'cd "$(CURDIR)" && \
	set -euo pipefail && \
	source ./script/setup.sh && \
	swift build --force-resolved-versions --product winmux-marketing-renderer && \
	renderer="$$(swift build --show-bin-path)/winmux-marketing-renderer" && \
	"$$renderer" "$(MARKETING_DIR)"'

clean:
	/bin/bash -lc 'cd "$(CURDIR)" && rm -rf .build .debug .deps .derived "$(RELEASE_DIR)" WinMux.xcodeproj'
