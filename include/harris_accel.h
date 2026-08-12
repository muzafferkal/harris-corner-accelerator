#ifndef HARRIS_ACCEL_H_
#define HARRIS_ACCEL_H_

#include <stddef.h>
#include <stdint.h>

#include "harris_accel_regs.h"

#ifdef __cplusplus
extern "C" {
#endif

/*
 * ABI shared by the CPU and DMA engine.  xy contains x0,y0,x1,y1,... as
 * unsigned Q10.6 values.  Hardware writes every point before writing count.
 */
#if defined(__cplusplus)
typedef struct alignas(8) harris_output {
#else
typedef struct __attribute__((aligned(8))) harris_output {
#endif
  uint16_t count;
  uint16_t xy[2u * HARRIS_MAXIMUM_CORNERS];
#if defined(__cplusplus)
} harris_output;
#else
} harris_output;
#endif

typedef struct harris_accel_request {
  const uint8_t *input;
  harris_output *output;
  uint32_t output_capacity;
  int64_t threshold;
  uint16_t command_id;
} harris_accel_request;

typedef struct harris_accel_result {
  uint16_t command_id;
  uint32_t status;
  uint32_t error_code;
  uint32_t points_written;
  uint32_t bytes_read;
  uint32_t bytes_written;
} harris_accel_result;

/*
 * Optional non-coherent cache hooks. Either all callbacks or none. The clean
 * hook is also used to publish the leading zero count before START.
 */
typedef void (*harris_cache_range_fn)(const void *address, size_t bytes,
                                      void *context);
typedef struct harris_cache_ops {
  harris_cache_range_fn clean_for_device_read;
  harris_cache_range_fn prepare_for_device_write;
  harris_cache_range_fn invalidate_after_device_write;
  void *context;
} harris_cache_ops;

enum harris_driver_status {
  HARRIS_DRIVER_OK = 0,
  HARRIS_DRIVER_INVALID_ARGUMENT = -1,
  HARRIS_DRIVER_BUSY = -2,
  HARRIS_DRIVER_TIMEOUT = -3,
  HARRIS_DRIVER_ACCELERATOR_ERROR = -4,
  HARRIS_DRIVER_ABORTED = -5,
  HARRIS_DRIVER_INCOMPATIBLE = -6
};

/*
 * Submit is asynchronous.  On a non-coherent system pass cache_ops so the
 * input is cleaned before START.  The output is invalidated by collect().
 * Pointer values are programmed directly as DMA addresses, which is valid for
 * bare-metal/identity-mapped systems only.  An OS driver must DMA-map both
 * buffers and pass their device-visible IOVAs through a platform integration.
 */
int harris_accel_submit(uintptr_t mmio_base,
                        const harris_accel_request *request,
                        const harris_cache_ops *cache_ops);

/* Returns 1 when DONE is visible, 0 while busy, or a negative driver status. */
int harris_accel_poll(uintptr_t mmio_base, harris_accel_result *result);

/*
 * Poll with a finite software spin limit. A timeout does not release either
 * DMA buffer; issue abort and keep polling until terminal QUIESCED status.
 * An already accepted final-count write cannot be retracted by abort.
 */
int harris_accel_wait(uintptr_t mmio_base, uint32_t spin_limit,
                      harris_accel_result *result);

/*
 * Acquire completed output.  Call only after poll/wait reports completion.
 * This performs the optional output cache invalidation before reading count.
 */
int harris_accel_collect(uintptr_t mmio_base,
                         const harris_accel_request *request,
                         const harris_cache_ops *cache_ops,
                         harris_accel_result *result);

void harris_accel_abort(uintptr_t mmio_base);
void harris_accel_irq_enable(uintptr_t mmio_base, uint32_t irq_mask);
void harris_accel_irq_ack(uintptr_t mmio_base, uint32_t irq_mask);

static inline float harris_uq10_6_to_float(uint16_t coordinate) {
  return (float)coordinate / 64.0f;
}

#ifdef __cplusplus
}

static_assert(offsetof(harris_output, count) == 0, "count ABI mismatch");
static_assert(offsetof(harris_output, xy) == 2, "xy ABI mismatch");
static_assert(sizeof(((harris_output *)0)->count) == 2, "count must be u16");
static_assert(sizeof(((harris_accel_request *)0)->command_id) == 2,
              "command ID must be u16");
#else
_Static_assert(offsetof(harris_output, count) == 0, "count ABI mismatch");
_Static_assert(offsetof(harris_output, xy) == 2, "xy ABI mismatch");
_Static_assert(sizeof(((harris_output *)0)->count) == 2, "count must be u16");
_Static_assert(sizeof(((harris_accel_request *)0)->command_id) == 2,
               "command ID must be u16");
_Static_assert(_Alignof(harris_output) == 8, "output must be 8-byte aligned");
_Static_assert(sizeof(harris_output) % 8 == 0, "output size must preserve array alignment");
#endif

#endif  /* HARRIS_ACCEL_H_ */
