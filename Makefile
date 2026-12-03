# Moor Cat — developer tasks. Run `make help` to list targets.
PROJECT := MoorCat.xcodeproj
SCHEME  := MoorCat
SIM     ?= iPhone 17
.DEFAULT_GOAL := help
.PHONY: help build test-build test

help: ## List available targets
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*## "}{printf "  %-12s %s\n",$$1,$$2}'

build: ## Build for a generic iOS device, unsigned
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination 'generic/platform=iOS' \
	  -configuration Debug build CODE_SIGNING_ALLOWED=NO

test-build: ## Compile app and tests for the simulator without running them
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination 'generic/platform=iOS Simulator' \
	  build-for-testing CODE_SIGNING_ALLOWED=NO

# Ad-hoc signed, not unsigned: an unsigned simulator app has no Keychain access (-34018).
test: ## Run the tests on a simulator (needs an iOS Simulator runtime)
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination 'platform=iOS Simulator,name=$(SIM)' \
	  test CODE_SIGN_IDENTITY=-
