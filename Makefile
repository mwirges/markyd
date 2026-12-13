SHELL := /bin/zsh
.DEFAULT_GOAL := build

DERIVED := .build/DerivedData
PROJECT := Markyd.xcodeproj
ARCH := arm64
DEST := platform=macOS,arch=$(ARCH)
XCTEST := $(shell xcrun --find xctest)
WEB_BUNDLE := Resources/WebBundle/index.html
WEB_SRCS := $(wildcard WebRenderer/src/*) WebRenderer/build.mjs WebRenderer/package.json
ICON_SRC ?= Design/IconCandidates/markyd-appicon-master.png
CLI_INSTALL_DIR ?= $(HOME)/.local/bin

.PHONY: all generate web-bundle build test test-ui icons archive dmg notarize install-cli check audit install-hooks clean help

all: build

help: ## Show available targets
	@grep -E '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}'

$(PROJECT): project.yml
	xcodegen generate

generate: ## Regenerate Markyd.xcodeproj from project.yml
	xcodegen generate

web-bundle: ## Build offline WebRenderer bundle into Resources/WebBundle
	./Scripts/build-web-bundle.sh

$(WEB_BUNDLE): $(WEB_SRCS)
	./Scripts/build-web-bundle.sh

build: $(PROJECT) $(WEB_BUNDLE) ## Build Markyd.app and embedded markyd CLI (Debug)
	xcodebuild build \
		-project $(PROJECT) \
		-scheme Markyd \
		-configuration Debug \
		-destination '$(DEST)' \
		-derivedDataPath $(DERIVED)

test: $(PROJECT) ## Run headless MarkydCoreTests
	xcodebuild build-for-testing \
		-project $(PROJECT) \
		-scheme MarkydTests \
		-configuration Debug \
		-destination '$(DEST)' \
		-derivedDataPath $(DERIVED) \
		CODE_SIGN_IDENTITY="" \
		CODE_SIGNING_REQUIRED=NO
	"$(XCTEST)" "$(DERIVED)/Build/Products/Debug/MarkydCoreTests.xctest"

test-ui: $(PROJECT) $(WEB_BUNDLE) ## Run MarkydUITests under caffeinate
	caffeinate -dims xcodebuild test \
		-project $(PROJECT) \
		-scheme MarkydUITests \
		-configuration Debug \
		-destination '$(DEST)' \
		-derivedDataPath $(DERIVED) \
		-collect-test-diagnostics never

icons: ## Generate AppIcon.appiconset PNGs from ICON_SRC (default: markyd-appicon-master.png)
	./Scripts/generate-appicon.sh "$(ICON_SRC)"

archive: $(PROJECT) $(WEB_BUNDLE) ## Build Hardened Runtime Developer ID Release archive
	./Scripts/archive-release.sh

dmg: $(PROJECT) $(WEB_BUNDLE) ## Build signed Hardened Runtime Developer ID Release DMG
	./Scripts/archive-release.sh --dmg

notarize: ## Submit release artifact to Apple notarytool and staple ticket (requires MARKYD_NOTARY_SUBMIT=1)
	./Scripts/notarize.sh

install-cli: build ## Symlink built markyd CLI into ~/.local/bin/markyd
	@mkdir -p "$(CLI_INSTALL_DIR)"
	@ln -sf "$(CURDIR)/$(DERIVED)/Build/Products/Debug/Markyd.app/Contents/MacOS/markyd-cli" "$(CLI_INSTALL_DIR)/markyd"
	@echo "Installed markyd -> $(CLI_INSTALL_DIR)/markyd"
	@case ":$$PATH:" in \
		*":$(CLI_INSTALL_DIR):"*) ;; \
		*) echo "Note: $(CLI_INSTALL_DIR) is not currently on your PATH." ;; \
	esac

check: ## Run full WebRenderer, Xcode, unit test, and hygiene checks
	./Scripts/check.sh

audit: ## Run fast lint, target-uniqueness, and leak/hygiene checks
	./Scripts/check.sh --audit-only

install-hooks: ## Configure git core.hooksPath to .githooks
	git config core.hooksPath .githooks
	@echo "Configured git core.hooksPath -> .githooks"

clean: ## Remove generated Xcode project, DerivedData, and build artifacts
	rm -rf .build DerivedData $(PROJECT)
