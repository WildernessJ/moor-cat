# Moor Cat — developer tasks. Run `make help` to list targets.
PROJECT := MoorCat.xcodeproj
SCHEME  := MoorCat
SIM     ?= iPhone 17
.DEFAULT_GOAL := help
.PHONY: help build test-build test live-check live-ui-test

help: ## List available targets
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*## "}{printf "  %-12s %s\n",$$1,$$2}'

build: ## Build for a generic iOS device, unsigned
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination 'generic/platform=iOS' \
	  -configuration Debug build CODE_SIGNING_ALLOWED=NO

test-build: ## Compile app, tests and the live UI check for the simulator without running them
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination 'generic/platform=iOS Simulator' \
	  build-for-testing CODE_SIGNING_ALLOWED=NO
	xcodebuild -project $(PROJECT) -scheme MoorCatLiveUI -destination 'generic/platform=iOS Simulator' \
	  build-for-testing CODE_SIGNING_ALLOWED=NO

# Ad-hoc signed, not unsigned: an unsigned simulator app has no Keychain access (-34018).
test: ## Run the tests on a simulator (needs an iOS Simulator runtime)
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination 'platform=iOS Simulator,name=$(SIM)' \
	  test CODE_SIGN_IDENTITY=-

live-check: ## Compare derived relationships with a real server (MEERKAT_URL, MEERKAT_TOKEN)
	scripts/live-check.sh

# The token travels in the environment only, so make never echoes its value.
live-ui-test: ## Drive the app against a real server (MEERKAT_URL, MEERKAT_TOKEN, opt. MEERKAT_SEARCH)
	@test -n "$$MEERKAT_URL" && test -n "$$MEERKAT_TOKEN" || \
	  { echo "live-ui-test: set MEERKAT_URL and MEERKAT_TOKEN in the environment" >&2; exit 2; }
	TEST_RUNNER_MEERKAT_URL="$$MEERKAT_URL" TEST_RUNNER_MEERKAT_TOKEN="$$MEERKAT_TOKEN" \
	  TEST_RUNNER_MEERKAT_SEARCH="$$MEERKAT_SEARCH" \
	  xcodebuild -project $(PROJECT) -scheme MoorCatLiveUI -destination 'platform=iOS Simulator,name=$(SIM)' \
	  -resultBundlePath build/LiveUI-$$(date +%Y%m%d-%H%M%S).xcresult test CODE_SIGN_IDENTITY=-
