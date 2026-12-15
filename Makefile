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

.PHONY: build run test benchmark terra compatible smoke
build: $(APP)/Contents/MacOS/Skyfall
$(APP)/Contents/MacOS/Skyfall: $(SRC) Resources/Info.plist Makefile
	mkdir -p $(APP)/Contents/MacOS
	cp Resources/Info.plist $(APP)/Contents/
	$(COMPILE) -O -whole-module-optimization $(SRC) -o $@
	codesign --force --sign - --identifier org.skyfall.widget $(APP)
	codesign --verify --strict $(APP)
run: build
	open $(APP)
.build/checks: $(SRC) $(TEST) Makefile
	mkdir -p .build
	$(COMPILE) -D CHECKS -O -whole-module-optimization $(SRC) $(TEST) -o $@
test: .build/checks
	.build/checks
benchmark terra compatible smoke: .build/checks
	.build/checks $@

.PHONY: voice
voice: .build/checks
	say -o .build/command.aiff "open Calculator"
	.build/checks voice
