# Makefile — the TRS-80 Model I Virtual Cassette Recorder ROM
# Copyright (C) 2026 Piers Finlayson <piers@piers.rocks>
#
# Requires:
#   zmac     Z80 assembler from http://48k.ca/zmac.html
#   python3  for tools/make_images.py
#
# Assembles each image's patch as Intel HEX.  Image 1's patch uses image 2's
# symbols, which tools/hexsyms.py reads from image 2's listing.
# tools/make_images.py applies the patches to Level II BASIC's ROMs, which
# aren't in the repository.  It and cassette_server.py are copied to build/,
# where the release files are taken from.
#
# Build:   make [ZMAC=path/to/zmac]
# Clean:   make clean

ZMAC      ?= zmac
ZFLAGS     = -I . -I src -I ../../rbcp

BUILD      = build
SERVER     = $(BUILD)/cassette_server.py
MAKER      = $(BUILD)/make_images.py

DEPS       = rbcp_config.z ../../rbcp/rbcp_defs.z src/image_defs.z src/shared.z

.PHONY: all clean

all: $(BUILD)/image1.hex $(BUILD)/image2.hex $(SERVER) $(MAKER)

$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/image2.hex: src/image2.z $(DEPS) | $(BUILD)
	$(ZMAC) $(ZFLAGS) -o $@ -o $(BUILD)/image2.lst $<

$(BUILD)/image2_syms.z: $(BUILD)/image2.hex tools/hexsyms.py
	python3 tools/hexsyms.py $(BUILD)/image2.lst drv_entry > $@

$(BUILD)/image1.hex: src/image1.z $(DEPS) $(BUILD)/image2_syms.z
	$(ZMAC) $(ZFLAGS) -o $@ -o $(BUILD)/image1.lst $<

$(SERVER): ../server/cassette_server.py | $(BUILD)
	cp $< $@

$(MAKER): tools/make_images.py | $(BUILD)
	cp $< $@

clean:
	rm -rf $(BUILD)
