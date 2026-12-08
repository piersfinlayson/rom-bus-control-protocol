# Makefile — CASDRV/CMD, the TRS-80 Model I virtual cassette
# Copyright (C) 2026 Piers Finlayson <piers@piers.rocks>
#
# Requires:
#   zmac     Z80 assembler from http://48k.ca/zmac.html
#   python3  for tools/reloc.py
#
# The driver is assembled at three origins.  tools/reloc.py makes its
# relocation table from two and checks it against the third.  The installer
# includes the origin 0 image, the table and the driver's symbols.
#
# cassette_server.py is copied to build/, where the release takes its files
# from.
#
# Build:   make [ZMAC=path/to/zmac]
# Clean:   make clean

ZMAC      ?= zmac
ZFLAGS     = -I . -I src -I ../../rbcp -I $(BUILD)

BUILD      = build
TARGET     = $(BUILD)/casdrv.cmd
SERVER     = $(BUILD)/cassette_server.py

# Any origin that isn't a multiple of 256
CHECK_ORG  = 0x1235

LIB        = ../../rbcp/rbcp.z ../../rbcp/rbcp_defs.z ../../rbcp/rbcp_vars.z
DEPS       = rbcp_config.z src/casdrv_defs.z src/session.z $(LIB)

.PHONY: all clean

all: $(TARGET) $(SERVER)

$(BUILD):
	mkdir -p $(BUILD)

# driver_ORIGIN.cim and driver_ORIGIN.lst
$(BUILD)/driver_%.cim: src/driver.z $(DEPS) | $(BUILD)
	$(ZMAC) $(ZFLAGS) -P0=$* -o $@ -o $(BUILD)/driver_$*.lst $<

# The symbols are written with the table.
$(BUILD)/driver_syms.z: $(BUILD)/driver_reloc.bin

$(BUILD)/driver_reloc.bin: tools/reloc.py \
		$(BUILD)/driver_0.cim $(BUILD)/driver_256.cim \
		$(BUILD)/driver_$(CHECK_ORG).cim
	python3 tools/reloc.py $(BUILD)/driver_0.cim $(BUILD)/driver_256.cim \
		$(BUILD)/driver_$(CHECK_ORG).cim $(CHECK_ORG) \
		$(BUILD)/driver_0.lst $(BUILD)/driver_reloc.bin $(BUILD)/driver_syms.z

$(TARGET): src/casdrv.z src/screen.z $(DEPS) $(BUILD)/driver_0.cim \
		$(BUILD)/driver_reloc.bin $(BUILD)/driver_syms.z
	$(ZMAC) $(ZFLAGS) -o $@ -o $(BUILD)/casdrv.lst $<
	@echo "Output: $@ ($$(wc -c < $@ | tr -d ' ') bytes)"

$(SERVER): ../server/cassette_server.py | $(BUILD)
	cp $< $@

clean:
	rm -rf $(BUILD)
