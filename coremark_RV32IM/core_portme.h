#ifndef CORE_PORTME_H
#define CORE_PORTME_H

#include <stdint.h>
#include <stddef.h>

/* 1. ĐỊNH NGHĨA KIỂU DỮ LIỆU */
typedef uint8_t  ee_u8;
typedef uint16_t ee_u16;
typedef int16_t  ee_s16;
typedef uint32_t ee_u32;
typedef int32_t  ee_s32;
typedef float    ee_f32;

typedef uint32_t ee_ptr_int;
typedef uint32_t ee_size_t;
typedef uint32_t ee_tick_t;
typedef ee_tick_t CORE_TICKS;

/* 2. CẤU HÌNH TÍNH NĂNG */
#define HAS_FLOAT   0
#define HAS_TIME_H  0
#define USE_PTHREAD 0
#define HAS_STDIO   0
#define HAS_PRINTF  0

#ifndef ITERATIONS
#define ITERATIONS 1
#endif

typedef struct CP_PORTABLE_S {
    ee_u8 portable_id;
} core_portable;

#define MULTITHREAD      1
#define MASTER_CONTEXT   0
#define COMPILER_VERSION "GCC RISC-V"
#define COMPILER_FLAGS   "-O2 -march=rv32im -mabi=ilp32"
#define MEM_LOCATION     "DMEM"

void portable_init(core_portable *p, int *argc, char *argv[]);
void portable_fini(core_portable *p);
void ee_printf(const char *fmt, ...);
void *align_mem(void *p);
void *portable_malloc(ee_size_t size);
void portable_free(void *p);

extern ee_u32 default_num_contexts;

#endif