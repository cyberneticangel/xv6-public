.DEFAULT_GOAL := all
.DELETE_ON_ERROR:

BUILD := build
OBJS := $(addprefix $(BUILD)/,bio.o console.o exec.o file.o fs.o ide.o \
	ioapic.o kalloc.o kbd.o lapic.o log.o main.o mp.o picirq.o pipe.o proc.o \
	sleeplock.o spinlock.o string.o swtch.o syscall.o sysfile.o sysproc.o \
	trapasm.o trap.o uart.o vectors.o vm.o)
ULIB := $(addprefix $(BUILD)/,ulib.o usys.o printf.o umalloc.o)
UPROGS := $(addprefix $(BUILD)/_,cat echo forktest grep init kill ln ls \
	mkdir rm sh stressfs uptime usertests wc zombie)
MEMFSOBJS := $(filter-out $(BUILD)/ide.o,$(OBJS)) $(BUILD)/memide.o
KERNEL_COMMON := $(BUILD)/entry.o $(BUILD)/initcode $(BUILD)/entryother kernel/kernel.ld

# Set TOOLPREFIX for a cross-compiler, e.g. i386-jos-elf-.
ifndef TOOLPREFIX
TOOLPREFIX := $(shell if i386-jos-elf-objdump -i 2>/dev/null | grep -q '^elf32-i386$$'; then printf 'i386-jos-elf-'; fi)
endif
QEMU ?= $(or $(shell command -v qemu-system-i386 || command -v qemu-system-x86_64 || command -v qemu),qemu-system-i386)
CC = $(TOOLPREFIX)gcc
LD = $(TOOLPREFIX)ld
OBJCOPY = $(TOOLPREFIX)objcopy
OBJDUMP = $(TOOLPREFIX)objdump
PERL ?= perl
HOSTCC ?= gcc

CPPFLAGS += -iquote include -iquote kernel -iquote user
CFLAGS = -fno-pic -static -fno-builtin -fno-strict-aliasing -O2 -Wall -MD -ggdb -m32 -Werror -fno-omit-frame-pointer
# xv6 does not initialize or save SSE/MMX registers.
CFLAGS += -mno-sse -mno-mmx
CFLAGS += $(shell $(CC) -fno-stack-protector -E -x c /dev/null >/dev/null 2>&1 && echo -fno-stack-protector)
ASFLAGS = -m32 -gdwarf-2 -Wa,-divide
# FreeBSD ld wants elf_i386_fbsd.
LDFLAGS += -m $(shell $(LD) -V | grep elf_i386 2>/dev/null | head -n 1)

ifneq ($(shell $(CC) -dumpspecs 2>/dev/null | grep -e '[^f]no-pie'),)
CFLAGS += -fno-pie -no-pie
endif
ifneq ($(shell $(CC) -dumpspecs 2>/dev/null | grep -e '[^f]nopie'),)
CFLAGS += -fno-pie -nopie
endif

all: $(BUILD)/xv6.img $(BUILD)/fs.img

$(BUILD):
	mkdir -p $@

$(BUILD)/xv6.img: $(BUILD)/bootblock $(BUILD)/kernel
$(BUILD)/xv6memfs.img: $(BUILD)/bootblock $(BUILD)/kernelmemfs
$(BUILD)/xv6.img $(BUILD)/xv6memfs.img:
	dd if=/dev/zero of=$@ count=10000
	dd if=$(word 1,$^) of=$@ conv=notrunc
	dd if=$(word 2,$^) of=$@ seek=1 conv=notrunc

$(BUILD)/bootmain.o: boot/bootmain.c | $(BUILD)
	$(CC) $(CPPFLAGS) $(CFLAGS) -O -nostdinc -c -o $@ $<

$(BUILD)/bootasm.o: boot/bootasm.S | $(BUILD)
	$(CC) $(CPPFLAGS) $(CFLAGS) -nostdinc -c -o $@ $<

$(BUILD)/bootblock: $(BUILD)/bootasm.o $(BUILD)/bootmain.o boot/sign.pl
	$(LD) $(LDFLAGS) -N -e start -Ttext 0x7C00 -o $@.o $(filter %.o,$^)
	$(OBJDUMP) -S $@.o > $@.asm
	$(OBJCOPY) -S -O binary -j .text $@.o $@
	$(PERL) boot/sign.pl $@

$(BUILD)/entryother: $(BUILD)/entryother.o
	$(LD) $(LDFLAGS) -N -e start -Ttext 0x7000 -o $@.out $<
	$(OBJCOPY) -S -O binary -j .text $@.out $@
	$(OBJDUMP) -S $@.out > $@.asm

$(BUILD)/initcode: $(BUILD)/initcode.o
	$(LD) $(LDFLAGS) -N -e start -Ttext 0 -o $@.out $<
	$(OBJCOPY) -S -O binary -j .text $@.out $@
	$(OBJDUMP) -S $@.out > $@.asm

$(BUILD)/kernel: $(KERNEL_COMMON) $(OBJS)
$(BUILD)/kernelmemfs: $(KERNEL_COMMON) $(MEMFSOBJS) $(BUILD)/fs.img
$(BUILD)/kernel $(BUILD)/kernelmemfs:
	# Link from build/ so embedded binaries keep their _binary_* symbol names.
	cd $(BUILD) && $(LD) $(LDFLAGS) -T ../kernel/kernel.ld -o $(@F) $(notdir $(filter %.o,$^)) -b binary $(notdir $(filter-out %.o %.ld,$^))
	$(OBJDUMP) -S $@ > $@.asm
	$(OBJDUMP) -t $@ | sed '1,/SYMBOL TABLE/d; s/ .* / /; /^$$/d' > $@.sym

$(BUILD)/vectors.S: kernel/vectors.pl | $(BUILD)
	$(PERL) $< > $@

$(BUILD)/%.o: kernel/%.c | $(BUILD)
	$(CC) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<
$(BUILD)/%.o: user/%.c | $(BUILD)
	$(CC) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<
$(BUILD)/%.o: tests/%.c | $(BUILD)
	$(CC) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<
$(BUILD)/%.o: kernel/%.S | $(BUILD)
	$(CC) $(CPPFLAGS) $(ASFLAGS) -MD -c -o $@ $<
$(BUILD)/%.o: user/%.S | $(BUILD)
	$(CC) $(CPPFLAGS) $(ASFLAGS) -MD -c -o $@ $<
$(BUILD)/vectors.o: $(BUILD)/vectors.S
	$(CC) $(CPPFLAGS) $(ASFLAGS) -MD -c -o $@ $<

$(BUILD)/_%: $(BUILD)/%.o $(ULIB)
	$(LD) $(LDFLAGS) -N -e main -Ttext 0 -o $@ $^
	$(OBJDUMP) -S $@ > $(BUILD)/$*.asm
	$(OBJDUMP) -t $@ | sed '1,/SYMBOL TABLE/d; s/ .* / /; /^$$/d' > $(BUILD)/$*.sym

# Link a smaller library so forktest can fill the process table.
$(BUILD)/_forktest: $(addprefix $(BUILD)/,forktest.o ulib.o usys.o)
	$(LD) $(LDFLAGS) -N -e main -Ttext 0 -o $@ $^
	$(OBJDUMP) -S $@ > $(BUILD)/forktest.asm

$(BUILD)/mkfs: tools/mkfs.c | $(BUILD)
	$(HOSTCC) -iquote include -Werror -Wall -MMD -o $@ $<

$(BUILD)/fs.img: $(BUILD)/mkfs docs/README $(UPROGS)
	$< $@ $(filter-out $<,$^)

.PRECIOUS: $(BUILD)/%.o
-include $(wildcard $(BUILD)/*.d)

clean:
	rm -rf $(BUILD)

tags: $(BUILD)/TAGS
$(BUILD)/TAGS: $(wildcard boot/*.[cS] kernel/*.[cSh] include/*.h user/*.[cSh] tests/*.c) $(BUILD)/vectors.S
	etags -o $@ $^

PRINT_DIR := tools/print
PRINT_TOOLS := $(wildcard $(PRINT_DIR)/*)
PRINT_NAMES = $(shell grep -v '^[#]' $(PRINT_DIR)/runoff.list)
PRINT_SOURCES = $(foreach name,$(PRINT_NAMES),$(wildcard boot/$(name) include/$(name) kernel/$(name) user/$(name)))

print: $(BUILD)/xv6.pdf
$(BUILD)/xv6.pdf: $(PRINT_TOOLS) $(PRINT_SOURCES) docs/README | $(BUILD)
	mkdir -p $(BUILD)/print
	cp $^ $(BUILD)/print/
	cd $(BUILD)/print && sh ./runoff
	mv $(BUILD)/print/xv6.pdf $@

bochs: all
	cd $(BUILD) && bochs -q -f ../tools/debug/dot-bochsrc

CPUS ?= 2
GDBPORT ?= $(shell expr `id -u` % 5000 + 25000)
QEMUGDB = $(shell if $(QEMU) -help | grep -q '^-gdb'; then echo '-gdb tcp::$(GDBPORT)'; else echo '-s -p $(GDBPORT)'; fi)
QEMUOPTS = -drive file=$(BUILD)/fs.img,index=1,media=disk,format=raw -drive file=$(BUILD)/xv6.img,index=0,media=disk,format=raw -smp $(CPUS) -m 512 $(QEMUEXTRA)

qemu: all
	$(QEMU) -serial mon:stdio $(QEMUOPTS)

qemu-nox: all
	$(QEMU) -nographic $(QEMUOPTS)

qemu-memfs: $(BUILD)/xv6memfs.img
	$(QEMU) -drive file=$<,index=0,media=disk,format=raw -smp $(CPUS) -m 256 $(QEMUEXTRA)

$(BUILD)/.gdbinit: tools/debug/.gdbinit.tmpl | $(BUILD)
	sed 's/localhost:1234/localhost:$(GDBPORT)/' $< > $@

qemu-gdb: all $(BUILD)/.gdbinit
	@echo "*** Now run 'gdb -x $(BUILD)/.gdbinit' from the repository root." >&2
	$(QEMU) -serial mon:stdio $(QEMUOPTS) -S $(QEMUGDB)

qemu-nox-gdb: all $(BUILD)/.gdbinit
	@echo "*** Now run 'gdb -x $(BUILD)/.gdbinit' from the repository root." >&2
	$(QEMU) -nographic $(QEMUOPTS) -S $(QEMUGDB)

# Keep the traditional build target names as aliases.
ARTIFACTS := xv6.img fs.img xv6memfs.img kernel kernelmemfs mkfs xv6.pdf bootblock entryother initcode
$(ARTIFACTS): %: $(BUILD)/%

DIST := $(BUILD)/dist
dist: | $(BUILD)
	rm -rf $(DIST)
	mkdir -p $(DIST)
	cp -R Makefile flake.nix flake.lock .envrc .gitignore .dir-locals.el boot include kernel user tests tools docs $(DIST)/
	for i in $(PRINT_SOURCES); do sed '/PAGEBREAK/d' $$i > $(DIST)/$$i || exit; done
	: > $(DIST)/$(PRINT_DIR)/runoff.spec

dist-test: dist
	$(MAKE) -C $(DIST) qemu

tar: dist
	tar -czf $(BUILD)/xv6.tar.gz -C $(BUILD) dist

.PHONY: all clean print tags bochs qemu qemu-memfs qemu-nox qemu-gdb qemu-nox-gdb \
	dist dist-test tar $(ARTIFACTS)
