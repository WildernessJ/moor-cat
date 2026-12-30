# Moor Cat — developer tasks. Run `make help` to list targets.
PROJECT := MoorCat.xcodeproj
SCHEME  := MoorCat
SIM     ?= iPhone 17
# DERIVED_DATA=<folder> keeps the build products of test-build and test out of Xcode's own folder.
DERIVED := $(if $(DERIVED_DATA),-derivedDataPath "$(DERIVED_DATA)")
.DEFAULT_GOAL := help
.PHONY: help hooks build device testflight test-build test ci-local live-check live-check-build live-ui-test widget-ui-test screenshots seed-dev

help: ## List available targets
	@grep -E '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*## "}{printf "  %-16s %s\n",$$1,$$2}'

hooks: ## Turn on the repo's git hooks (once per clone)
	git config core.hooksPath scripts/git-hooks

build: ## Build for a generic iOS device, unsigned
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination 'generic/platform=iOS' \
	  -configuration Debug build CODE_SIGNING_ALLOWED=NO

device: ## Build and install on a reachable iPhone (DEVICE=<UDID or name> picks one)
	scripts/device.sh

testflight: ## Archive the Release app and upload it to TestFlight (NO_UPLOAD=1 only archives)
	scripts/testflight.sh

test-build: ## Compile app, tests, the live UI check and live-check without running them
	scripts/check-typetext.sh
	scripts/live-check-build.sh
	xcodebuild $(DERIVED) -project $(PROJECT) -scheme $(SCHEME) -destination 'generic/platform=iOS Simulator' \
	  build-for-testing CODE_SIGNING_ALLOWED=NO
	xcodebuild $(DERIVED) -project $(PROJECT) -scheme MoorCatLiveUI -destination 'generic/platform=iOS Simulator' \
	  build-for-testing CODE_SIGNING_ALLOWED=NO

# Ad-hoc signed, not unsigned: an unsigned simulator app has no Keychain access (-34018).
test: ## Run the tests on a simulator (needs an iOS Simulator runtime)
	xcodebuild $(DERIVED) -project $(PROJECT) -scheme $(SCHEME) -destination 'platform=iOS Simulator,name=$(SIM)' \
	  test CODE_SIGN_IDENTITY=-

ci-local: ## Run the CI steps on this Mac for a pull request that got no runner (PR=<number>)
	scripts/ci-local.sh "$(PR)"

live-check-build: ## Compile live-check only (no credentials, no network)
	scripts/live-check-build.sh

live-check: ## Compare derived relationships, job order, notes, activities, their photos, reminders, life events and gifts with a real server (MEERKAT_URL, MEERKAT_TOKEN; MEERKAT_USERNAME and MEERKAT_PASSWORD add a password and a browser sign-in check, and with MEERKAT_ALLOW_WRITES=1 a password change and back; MEERKAT_ALLOW_WRITES=1 adds note, reminder (complete and skip), activity, relationship, job, life event, gift and bulk edit (Meerkat 2.0), birthday reminder, contact, contact photo, archive and field settings write round trips, MEERKAT_WRITES_ONLY=1 runs only those)
	scripts/live-check.sh

seed-dev: ## Fill an empty account with made-up test data (MEERKAT_URL, MEERKAT_TOKEN, SEED_CONTACTS)
	scripts/seed-dev.sh

# Stops a hung UI test after 15 minutes. The longest one takes about 10.
UI_TEST_TIMEOUT := -test-timeouts-enabled YES -default-test-execution-time-allowance 900 -maximum-test-execution-time-allowance 900

# $(1): the scheme. $(2): the start of the result bundle's name.
define run-live-ui
	@test -n "$$MEERKAT_URL" && test -n "$$MEERKAT_TOKEN" || \
	  { echo "$@: set MEERKAT_URL and MEERKAT_TOKEN in the environment" >&2; exit 2; }
	scripts/check-typetext.sh
	TEST_RUNNER_MEERKAT_URL="$$MEERKAT_URL" TEST_RUNNER_MEERKAT_TOKEN="$$MEERKAT_TOKEN" \
	  TEST_RUNNER_MEERKAT_USERNAME="$$MEERKAT_USERNAME" TEST_RUNNER_MEERKAT_PASSWORD="$$MEERKAT_PASSWORD" \
	  TEST_RUNNER_MEERKAT_ALLOW_WRITES="$$MEERKAT_ALLOW_WRITES" \
	  xcodebuild -project $(PROJECT) -scheme $(1) -destination 'platform=iOS Simulator,name=$(SIM)' \
	  -resultBundlePath build/$(2)-$$(date +%Y%m%d-%H%M%S).xcresult $(UI_TEST_TIMEOUT) test CODE_SIGN_IDENTITY=-
endef

live-ui-test: ## Drive the app against a real server (MEERKAT_URL, MEERKAT_TOKEN; MEERKAT_USERNAME and MEERKAT_PASSWORD add a password sign-in and, on Meerkat 2.0, a browser sign-in, and with MEERKAT_ALLOW_WRITES=1 a password change and back; MEERKAT_ALLOW_WRITES=1 adds and completes a test reminder and adds and deletes two test activities, one with no people, and a relationship with a new contact, on Meerkat 2.0 a contact with the 2.0 fields, a gift, a life event and a note with a photo, and a circle for two selected contacts, and changes the field settings, on Meerkat 2.0 the birthday filter too, and puts them back)
	$(call run-live-ui,MoorCatLiveUI,LiveUI)

widget-ui-test: ## Drive the Home Screen widgets against a real server (MEERKAT_URL, MEERKAT_TOKEN). Run it when widget code changes
	$(call run-live-ui,MoorCatWidgetUI,WidgetUI)

screenshots: ## Take the App Store screenshots into build/AppStoreShots (MEERKAT_URL, MEERKAT_TOKEN of the seeded dev server)
	scripts/check-typetext.sh
	scripts/screenshots.sh
