.DEFAULT_GOAL := build
APP := .build/Skyfall.app
SRC := $(wildcard Sources/Skyfall/*.swift)
TEST := $(wildcard Tests/SkyfallTests/*.swift)
SDK ?= $(shell xcrun --show-sdk-path)
CLT := /Library/Developer/CommandLineTools
ifeq ($(shell xcode-select -p),$(CLT))
SDK := $(CLT)/SDKs/MacOSX.sdk
endif
COMPILE = xcrun swiftc -parse-as-library -swift-version 5 -sdk "$(SDK)" -target $(shell uname -m)-apple-macosx14.0 -module-cache-path .build/cache

.PHONY: build run test benchmark terra smoke
build: $(APP)/Contents/MacOS/Skyfall
$(APP)/Contents/MacOS/Skyfall: $(SRC) Sources/Skyfall/Orb.html Resources/Info.plist Makefile
	mkdir -p $(APP)/Contents/MacOS
	cp Resources/Info.plist $(APP)/Contents/
	mkdir -p $(APP)/Contents/Resources
	cp Sources/Skyfall/Orb.html $(APP)/Contents/Resources/
	$(COMPILE) -O -whole-module-optimization $(SRC) -o $@
	codesign --force --sign - --identifier org.skyfall.widget $(APP)
	codesign --verify --strict $(APP)
.build/launch: scripts/Launch.swift Makefile
	mkdir -p .build
	$(COMPILE) $< -o $@
run: build .build/launch
	@.build/launch
.build/checks: $(SRC) $(TEST) Makefile
	mkdir -p .build
	$(COMPILE) -D CHECKS -O -whole-module-optimization $(SRC) $(TEST) -o $@
test: .build/checks
	.build/checks
benchmark terra smoke: .build/checks
	.build/checks $@

.PHONY: voice
voice: .build/checks
	say -o .build/command.aiff "open Calculator"
	.build/checks voice

.PHONY: lint check package
lint:
	plutil -lint Resources/Info.plist
	swift format lint --recursive --strict Sources Tests scripts/Launch.swift
check: lint build test
	codesign --verify --strict $(APP)

# Cross-compile only when packaging. Daily builds stay native and incremental.
package: build
	xcrun swiftc -parse-as-library -swift-version 5 -sdk "$(SDK)" -module-cache-path .build/cache \
		-target $(if $(filter arm64,$(shell uname -m)),x86_64,arm64)-apple-macosx14.0 \
		-O -whole-module-optimization $(SRC) -o .build/Skyfall-other
	bash scripts/package.sh

.PHONY: rehearsal realtime eval
eval: .build/checks
	.build/checks eval
realtime: .build/checks
	.build/checks realtime
rehearsal: .build/checks
	.build/checks rehearsal

.PHONY: brief-voice brief-linear handsfree-voice visual-voice
brief-voice brief-linear handsfree-voice visual-voice: .build/checks
	.build/checks $@
