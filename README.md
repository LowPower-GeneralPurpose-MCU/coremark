Lệnh Compile (PowerShell): ( chỉnh   -DTOTAL_DATA_SIZE=6000 để chạy test 6k, DITERATIONS để chạy số iteration tùy ý)

riscv-none-elf-gcc -march=rv32im -mabi=ilp32 -O2 -nostdlib -fno-builtin -mno-relax -T link.ld `
>>     -DTOTAL_DATA_SIZE=2000 -DITERATIONS=10 `
>>     startup.S core_main.c core_list_join.c core_matrix.c core_state.c core_portme.c core_util.c `
>>     -o coremark.elf

imem.mem : 
riscv-none-elf-objcopy -j .text -O verilog --change-section-lma .text-0x20000 --verilog-data-width 4 coremark.elf imem.mem

dmem.mem : 
riscv-none-elf-objcopy -j .rodata -j .data -j .bss -O verilog --verilog-data-width 4 coremark.elf dmem.mem

