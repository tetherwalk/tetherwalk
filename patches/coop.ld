/* The code is loaded into free ROM (0xFF from 0x08E3CF64, feasibility section 1). */
MEMORY { ROM (rx) : ORIGIN = 0x08E3D000, LENGTH = 0x4000 }
SECTIONS
{
  /* .oracle: patches/oracle.c's entry, which nothing in the stub references (the client jumps to it) */
  .text : { KEEP(*(.header)) *(.text*) KEEP(*(.oracle)) *(.rodata*) . = ALIGN(4); } > ROM
  /DISCARD/ : { *(.data*) *(.bss*) *(COMMON) *(.ARM.*) *(.comment) *(.note*) }
}
