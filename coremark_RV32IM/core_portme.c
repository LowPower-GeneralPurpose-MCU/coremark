#include "coremark.h"
#include "core_portme.h"
#include <stdarg.h>

#ifndef ITERATIONS
#define ITERATIONS 1
#endif

#define UART_ADDR       0x00010000u
#define TIMER_SIGNAL    0x00010004u
#define TIMER_CYCLE_LO  0x00010008u   
#define CPU_FREQ_HZ     100000000u    

#if VALIDATION_RUN
volatile ee_s32 seed1_volatile = 0x3415;
volatile ee_s32 seed2_volatile = 0x3415;
volatile ee_s32 seed3_volatile = 0x66;
#endif

#if PERFORMANCE_RUN
volatile ee_s32 seed1_volatile = 0x0;
volatile ee_s32 seed2_volatile = 0x0;
volatile ee_s32 seed3_volatile = 0x66;
#endif

#if PROFILE_RUN
volatile ee_s32 seed1_volatile = 0x8;
volatile ee_s32 seed2_volatile = 0x8;
volatile ee_s32 seed3_volatile = 0x8;
#endif

volatile ee_s32 seed4_volatile = ITERATIONS;
volatile ee_s32 seed5_volatile = 0;

ee_u32 default_num_contexts = 1;

static volatile ee_u32 start_cycle = 0;
static volatile ee_u32 stop_cycle  = 0;

static inline void mmio_write32(ee_u32 addr, ee_u32 value) {
    *(volatile ee_u32 *)addr = value;
}

static inline ee_u32 mmio_read32(ee_u32 addr) {
    return *(volatile ee_u32 *)addr;
}

static inline ee_u32 read_cycle(void) {
    return mmio_read32(TIMER_CYCLE_LO);
}

void ee_putchar(char c) {
    mmio_write32(UART_ADDR, (ee_u32)(ee_u8)c);
}

static void ee_print_int(unsigned int n, int base, int sign) {
    char buf[32];
    int i = 0;

    if (sign && (int)n < 0) {
        ee_putchar('-');
        n = (unsigned int)(-(int)n);
    }

    do {
        unsigned int m = n % (unsigned int)base;
        buf[i++] = (char)((m < 10) ? (m + '0') : (m - 10 + 'a'));
        n /= (unsigned int)base;
    } while (n > 0);

    while (i > 0) {
        ee_putchar(buf[--i]);
    }
}

static void ee_print_hex(unsigned int n, int width) {
    char buf[8];
    int i = 0;

    do {
        unsigned int m = n & 0xF;
        buf[i++] = (char)((m < 10) ? (m + '0') : (m - 10 + 'a'));
        n >>= 4;
    } while (n > 0);

    while (i < width) {
        ee_putchar('0');
        width--;
    }

    while (i > 0) {
        ee_putchar(buf[--i]);
    }
}

void ee_printf(const char *fmt, ...) {
    va_list args;
    va_start(args, fmt);

    for (const char *p = fmt; *p != '\0'; p++) {
        if (*p != '%') {
            ee_putchar(*p);
            continue;
        }

        p++;

        if (*p == '%') {
            ee_putchar('%');
            continue;
        }

        int width = 0;
        if (*p == '0') {
            p++;
            while (*p >= '0' && *p <= '9') {
                width = width * 10 + (*p - '0');
                p++;
            }
        }

        if (*p == 'l') {
            p++; /* bỏ qua 'l' trong %lu, %ld */
        }

        switch (*p) {
            case 'p':
                ee_putchar('0');
                ee_putchar('x');
                ee_print_hex(va_arg(args, unsigned int), 8);
                break;

            case 'x':
                ee_print_hex(va_arg(args, unsigned int), width);
                break;

            case 'd':
            case 'u':
                ee_print_int(va_arg(args, unsigned int), 10, (*p == 'd'));
                break;

            case 's': {
                char *s = va_arg(args, char *);
                if (!s) s = "(null)";
                while (*s) ee_putchar(*s++);
                break;
            }

            case 'c':
                ee_putchar((char)va_arg(args, int));
                break;

            default:
                ee_putchar('%');
                ee_putchar(*p);
                break;
        }
    }

    va_end(args);
}

void start_time(void) { 
    mmio_write32(TIMER_SIGNAL, 1);  
    start_cycle = read_cycle();      
}

void stop_time(void) {
    stop_cycle = read_cycle();     
    mmio_write32(TIMER_SIGNAL, 0);   
    ee_printf("start=%u stop=%u ticks=%u\n", start_cycle, stop_cycle, get_time());
}

CORE_TICKS get_time(void) {
    return (CORE_TICKS)(stop_cycle - start_cycle);
}

secs_ret time_in_secs(CORE_TICKS ticks) {
    return ((secs_ret)ticks) / (secs_ret)CPU_FREQ_HZ;
}

void portable_init(core_portable *p, int *argc, char *argv[]) {
    (void)argc;
    (void)argv;
    p->portable_id = 1;
}

void portable_fini(core_portable *p) {
    p->portable_id = 0;
    ee_printf("\n--- COREMARK FINISHED ---\n");
    __asm__ volatile ("ecall");
}

void *align_mem(void *p) {
    return (void *)(((ee_ptr_int)p + 3) & ~3);
}

void *portable_malloc(ee_size_t size) {
    (void)size;
    return NULL;
}

void portable_free(void *p) {
    (void)p;
}