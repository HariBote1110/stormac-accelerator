APP_NAME := StorMac Accelerator
APP_DIR := build/$(APP_NAME).app
BIN := $(APP_DIR)/Contents/MacOS/StorMacAccelerator
RES := $(APP_DIR)/Contents/Resources

OPT_DIR := $(abspath $(CURDIR)/../stormworks-mac-opt)
FG_DIR  := $(abspath $(CURDIR)/../stormworks-mac-fg-poc)
VENV_PY := $(FG_DIR)/ane_model/.venv/bin/python

.PHONY: all deps app install clean

all: deps app

deps:
	$(MAKE) -C $(OPT_DIR)
	$(MAKE) -C $(FG_DIR)

app: src/main.swift Info.plist scripts/make_icon.py
	@mkdir -p "$(APP_DIR)/Contents/MacOS" "$(RES)"
	swiftc -O -parse-as-library -target arm64-apple-macosx14.0 \
		-framework SwiftUI -framework AppKit -framework Carbon \
		src/main.swift -o "$(BIN)"
	cp Info.plist "$(APP_DIR)/Contents/Info.plist"
	cp "$(OPT_DIR)/build/libsw_mac_opt.dylib" "$(RES)/"
	cp "$(OPT_DIR)/build/libmimalloc.dylib" "$(RES)/"
	cp "$(FG_DIR)/build/libsw_gl_capture.dylib" "$(RES)/"
	cp "$(FG_DIR)/build/sw_metal_helper" "$(RES)/"
	rm -rf "$(RES)/RIFE_v425_lite_320x192.mlmodelc"
	cp -R "$(FG_DIR)/build/RIFE_v425_lite_320x192.mlmodelc" "$(RES)/"
	@if [ -x "$(VENV_PY)" ]; then \
		"$(VENV_PY)" scripts/make_icon.py "$(RES)/AppIcon.icns"; \
		rm -rf "$(RES)/AppIcon.iconset"; \
	fi
	@echo "✅ Built: $(APP_DIR)"

install: all
	rm -rf "/Applications/$(APP_NAME).app"
	cp -R "$(APP_DIR)" "/Applications/$(APP_NAME).app"
	@echo "✅ Installed to /Applications/$(APP_NAME).app"

clean:
	rm -rf build
