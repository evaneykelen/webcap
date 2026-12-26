SWIFTC     := swiftc
SWIFTFLAGS := -O -swift-version 5
FRAMEWORKS := -framework Cocoa -framework SwiftUI -framework WebKit -framework UniformTypeIdentifiers -framework CoreGraphics -framework ImageIO

APP_BUNDLE := Webcap.app
APP_BIN    := $(APP_BUNDLE)/Contents/MacOS/Webcap
APP_PLIST  := $(APP_BUNDLE)/Contents/Info.plist
APP_ICON   := $(APP_BUNDLE)/Contents/Resources/AppIcon.icns
TEST_BIN   := build/test_core

APP_SRCS   := Sources/URLNormalizer.swift \
              Sources/OutputPath.swift \
              Sources/WebRenderer.swift \
              Sources/ContentView.swift \
              Sources/main.swift

TEST_SRCS  := Sources/URLNormalizer.swift \
              Sources/OutputPath.swift \
              Tests/TestCore.swift

.PHONY: all app test clean

all: app

app: $(APP_BIN) $(APP_PLIST) $(APP_ICON)
	codesign --force --deep --sign - $(APP_BUNDLE)

$(APP_BIN): $(APP_SRCS)
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFTFLAGS) $(APP_SRCS) $(FRAMEWORKS) -o $@

$(APP_PLIST): Info.plist
	@mkdir -p $(dir $@)
	cp $< $@

$(APP_ICON): Resources/AppIcon.icns
	@mkdir -p $(dir $@)
	cp $< $@

test: $(TEST_BIN)
	./$(TEST_BIN)

$(TEST_BIN): $(TEST_SRCS)
	@mkdir -p $(dir $@)
	$(SWIFTC) $(SWIFTFLAGS) $(TEST_SRCS) -o $@

clean:
	rm -rf build $(APP_BUNDLE)
