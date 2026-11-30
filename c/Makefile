# C programs for the core68008 under MON68K.
#
#   make                build every examples/*.c as examples/NAME.s28 (+ .elf, .map, .lst)
#   make test           run examples/hello.s28 in the board emulator
#   make clean
#
# Needs: brew install m68k-elf-gcc, and newlib built with tools/build-newlib.sh
# (installed in $(NEWLIB), default ~/opt/m68k-newlib).
#
# Your own program elsewhere:  make -f /path/to/c/prog.mk PROG=foo SRCS="foo.c bar.c"

PROGS := $(patsubst examples/%.c,%,$(wildcard examples/*.c))

all: $(PROGS:%=examples/%.s28)

include prog.mk

examples/%.elf: examples/%.o $(RT_OBJS)
	$(CC) $(LDFLAGS) -Wl,-Map,examples/$*.map -o $@ $(RT_OBJS) $< $(LDLIBS)

EMU := ../monitor/test/emu/emu
ROM := ../monitor/monitor.bin

$(EMU):
	$(MAKE) -C ../monitor/test/emu

test: examples/hello.s28 $(EMU)
	$(EMU) -r $(ROM) -s test/hello.txt > test/hello.got 2>&1
	diff test/hello.out test/hello.got && echo "test OK" && rm test/hello.got

clean:
	rm -f examples/*.o examples/*.elf examples/*.s28 examples/*.srec examples/*.map examples/*.lst lib/*.o

.PHONY: all test clean
.PRECIOUS: examples/%.elf examples/%.o lib/%.o
