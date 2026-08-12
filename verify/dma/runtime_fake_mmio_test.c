#include "harris_accel.h"

#include <stdalign.h>
#include <stdint.h>
#include <stdio.h>

static unsigned cache_clean_calls;
static unsigned cache_prepare_calls;
static unsigned cache_invalidate_calls;

static void count_clean(const void *address, size_t bytes, void *context) {
  (void)address;
  (void)bytes;
  (void)context;
  ++cache_clean_calls;
}

static void count_prepare(const void *address, size_t bytes, void *context) {
  (void)address;
  (void)bytes;
  (void)context;
  ++cache_prepare_calls;
}

static void count_invalidate(const void *address, size_t bytes, void *context) {
  (void)address;
  (void)bytes;
  (void)context;
  ++cache_invalidate_calls;
}

#define CHECK(condition)                                                     \
  do {                                                                       \
    if (!(condition)) {                                                      \
      fprintf(stderr, "CHECK failed at %s:%d: %s\n", __FILE__, __LINE__,    \
              #condition);                                                   \
      return 1;                                                              \
    }                                                                        \
  } while (0)

int main(void) {
  alignas(64) uint32_t regs[64] = {0};
  static alignas(8) uint8_t input[HARRIS_VGA_INPUT_BYTES] = {0};
  static alignas(8) harris_output output = {0};
  const uintptr_t base = (uintptr_t)regs;
  regs[HARRIS_REG_ID / 4] = HARRIS_ACCEL_ID_VALUE;
  regs[HARRIS_REG_VERSION / 4] = HARRIS_ACCEL_VERSION_VALUE;
  regs[HARRIS_REG_CAPABILITIES / 4] =
      HARRIS_CAP_DMA_ADDR64 | HARRIS_CAP_OUTPUT_UQ10_6 |
      HARRIS_CAP_COUNT_LAST | HARRIS_CAP_COMPLETION_IRQ |
      HARRIS_CAP_FIXED_VGA_U8 | HARRIS_CAP_ABORT_AND_DRAIN |
      HARRIS_CAP_LITTLE_ENDIAN;
  regs[HARRIS_REG_STATUS / 4] = HARRIS_STATUS_QUIESCED;

  harris_accel_request request = {
      .input = input,
      .output = &output,
      .output_capacity = 4,
      .threshold = INT64_C(8000000000),
      .command_id = UINT16_C(0x5678),
  };
  harris_cache_ops cache_ops = {
      .clean_for_device_read = count_clean,
      .prepare_for_device_write = count_prepare,
      .invalidate_after_device_write = count_invalidate,
      .context = NULL,
  };

  output.count = 17;
  CHECK(harris_accel_submit(base, &request, &cache_ops) == HARRIS_DRIVER_OK);
  CHECK(output.count == 0);
  CHECK(regs[HARRIS_REG_COMMAND_ID / 4] == UINT32_C(0x5678));
  CHECK(regs[HARRIS_REG_INPUT_ADDR_LO / 4] ==
        (uint32_t)(uintptr_t)request.input);
  CHECK(regs[HARRIS_REG_OUTPUT_ADDR_LO / 4] ==
        (uint32_t)(uintptr_t)request.output);
  CHECK(regs[HARRIS_REG_OUTPUT_CAPACITY / 4] == 4);
  CHECK(regs[HARRIS_REG_IMAGE_GEOMETRY / 4] == HARRIS_GEOMETRY_VALUE);
  CHECK(regs[HARRIS_REG_CONTROL / 4] == HARRIS_CONTROL_START);
  CHECK(cache_clean_calls == 2 && cache_prepare_calls == 1);

  regs[HARRIS_REG_STATUS / 4] = HARRIS_STATUS_BUSY;
  CHECK(harris_accel_submit(base, &request, &cache_ops) == HARRIS_DRIVER_BUSY);
  regs[HARRIS_REG_STATUS / 4] = 0;
  CHECK(harris_accel_submit(base, &request, &cache_ops) == HARRIS_DRIVER_BUSY);

  regs[HARRIS_REG_STATUS / 4] = HARRIS_STATUS_DONE | HARRIS_STATUS_QUIESCED;
  regs[HARRIS_REG_COMPLETED_COMMAND / 4] = request.command_id;
  regs[HARRIS_REG_POINTS_WRITTEN / 4] = 3;
  regs[HARRIS_REG_BYTES_READ / 4] = HARRIS_VGA_INPUT_BYTES;
  regs[HARRIS_REG_BYTES_WRITTEN / 4] = 14;
  harris_accel_result result = {0};
  CHECK(harris_accel_poll(base, &result) == 1);
  CHECK(result.command_id == request.command_id);
  CHECK(result.points_written == 3);

  regs[HARRIS_REG_COMPLETED_COMMAND / 4] = UINT32_C(0x1234);
  CHECK(harris_accel_collect(base, &request, &cache_ops, &result) ==
        HARRIS_DRIVER_ACCELERATOR_ERROR);
  regs[HARRIS_REG_COMPLETED_COMMAND / 4] = request.command_id;

  output.count = 3;
  CHECK(harris_accel_collect(base, &request, &cache_ops, &result) ==
        HARRIS_DRIVER_OK);
  CHECK(cache_invalidate_calls == 1);
  output.count = 5;
  CHECK(harris_accel_collect(base, &request, &cache_ops, &result) ==
        HARRIS_DRIVER_ACCELERATOR_ERROR);

  regs[HARRIS_REG_STATUS / 4] = HARRIS_STATUS_DONE |
                                HARRIS_STATUS_QUIESCED |
                                HARRIS_STATUS_ABORTED;
  CHECK(harris_accel_collect(base, &request, &cache_ops, &result) ==
        HARRIS_DRIVER_ABORTED);
  regs[HARRIS_REG_STATUS / 4] = HARRIS_STATUS_DONE |
                                HARRIS_STATUS_QUIESCED |
                                HARRIS_STATUS_ERROR;
  CHECK(harris_accel_collect(base, &request, &cache_ops, &result) ==
        HARRIS_DRIVER_ACCELERATOR_ERROR);

  puts("PASS: C ABI and fake-MMIO runtime");
  return 0;
}
