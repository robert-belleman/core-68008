# prog.mk - compile and link rules for MON68K C programs (included by Makefile;
# also usable on its own: make -f path/to/c/prog.mk PROG=name SRCS="a.c b.c")

C68K    := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))
NEWLIB  ?= $(HOME)/opt/m68k-newlib/m68k-elf
CROSS   ?= m68k-elf-
CC      := $(CROSS)gcc
OBJCOPY := $(CROSS)objcopy
OBJDUMP := $(CROSS)objdump
SIZE    := $(CROSS)size

ARCH     = -mcpu=68000
CFLAGS  ?= -Os -g -Wall -Wextra
CFLAGS  += $(ARCH) -ffunction-sections -fdata-sections \
           -I$(C68K)/include -isystem $(NEWLIB)/include
ASFLAGS  = $(ARCH) -I$(C68K)/include
LDFLAGS  = $(ARCH) -nostdlib -T $(C68K)/lib/ram.ld -L$(NEWLIB)/lib -Wl,--gc-sections -Wl,--no-warn-rwx-segments
LDLIBS   = -Wl,--start-group -lc -lm -lgcc -Wl,--end-group
# newlib-nano leaves out float/double in printf/scanf; make PRINTF_FLOAT=1 puts it in
ifdef PRINTF_FLOAT
LDFLAGS += -u _printf_float -u _scanf_float
endif

RT_OBJS  = $(C68K)/lib/crt0.o $(C68K)/lib/syscalls.o
.SECONDARY: $(RT_OBJS)

%.o: %.c
	$(CC) $(CFLAGS) -c -o $@ $<

%.o: %.S
	$(CC) $(ASFLAGS) -c -o $@ $<

%.s28: %.elf
	$(OBJCOPY) -O srec $< $*.srec
	python3 $(C68K)/tools/srec28.py $*.srec > $@
	rm -f $*.srec
	$(OBJDUMP) -d -S $< > $*.lst
	$(SIZE) $<

ifdef PROG
$(PROG).s28: $(PROG).elf
$(PROG).elf: $(SRCS:.c=.o) $(RT_OBJS)
	$(CC) $(LDFLAGS) -Wl,-Map,$(PROG).map -o $@ $(RT_OBJS) $(SRCS:.c=.o) $(LDLIBS)
endif
