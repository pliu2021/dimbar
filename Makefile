APP := build/DimBar.app
BIN := $(APP)/Contents/MacOS/DimBar
SOURCES := Sources/main.m Sources/Brightness.m Sources/PowerMode.m Sources/Preferences.m Sources/PreferencesLink.m
HEADERS := Sources/Brightness.h Sources/PowerMode.h Sources/PreferencesLink.h

.PHONY: all
all: $(BIN)

$(BIN): $(SOURCES) $(HEADERS) Info.plist Makefile
	mkdir -p "$(APP)/Contents/MacOS"
	/usr/bin/xcrun clang -arch x86_64 -mmacosx-version-min=15.0 -Os -fobjc-arc \
		-Wall -Wextra -Werror -Wl,-dead_strip -Wl,-x \
		-framework AppKit -framework CoreGraphics -framework ColorSync -framework ServiceManagement \
		$(SOURCES) -o "$@"
	cp Info.plist "$(APP)/Contents/Info.plist"
	/usr/bin/codesign --force --sign - "$(APP)"
