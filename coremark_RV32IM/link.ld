MEMORY
{
    ram_data  (wxa) : ORIGIN = 0x00000, LENGTH = 128K
    ram_instr (rx)  : ORIGIN = 0x20000, LENGTH = 128K
}

SECTIONS
{
    .text : {
        *(.text.startup)
        *(.text)
        *(.text.*)
    } > ram_instr

    .rodata : { *(.rodata) *(.rodata.*) } > ram_data
    
    .data : { 
        _data_start = .;
        *(.data) 
        *(.data.*)
        *(.sdata)
        *(.sdata.*)
    } > ram_data

    /* Vùng BSS vẫn phải khai báo để Linker cấp phát địa chỉ, 
       nhưng ta sẽ không dùng code để xóa nó nữa */
    .bss : {
        *(.bss)
        *(.bss.*)
        *(.sbss)
        *(.sbss.*)
        *(COMMON)
    } > ram_data

    __global_pointer$ = _data_start + 0x800;
    _stack_top = ORIGIN(ram_data) + LENGTH(ram_data);
}