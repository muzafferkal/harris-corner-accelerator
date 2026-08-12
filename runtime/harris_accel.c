#include "harris_accel.h"

#include <stdatomic.h>

static inline volatile uint32_t *harris_reg(uintptr_t base,
                                             uint32_t offset) {
  return (volatile uint32_t *)(base + (uintptr_t)offset);
}

static inline uint32_t harris_mmio_read(uintptr_t base, uint32_t offset) {
  return *harris_reg(base, offset);
}

static inline void harris_mmio_write(uintptr_t base, uint32_t offset,
                                     uint32_t value) {
  *harris_reg(base, offset) = value;
}

static inline void harris_io_fence(void) {
#if defined(__riscv)
  __asm__ volatile("fence iorw, iorw" ::: "memory");
#else
  atomic_thread_fence(memory_order_seq_cst);
#endif
}

static int harris_cache_ops_valid(const harris_cache_ops *ops) {
  if (ops == NULL) {
    return 1;
  }
  return ops->clean_for_device_read != NULL &&
         ops->prepare_for_device_write != NULL &&
         ops->invalidate_after_device_write != NULL;
}

static int harris_ranges_overlap(uint64_t a, uint64_t a_size,
                                 uint64_t b, uint64_t b_size) {
  const uint64_t a_end = a + a_size;
  const uint64_t b_end = b + b_size;
  if (a_end < a || b_end < b) {
    return 1;
  }
  return a < b_end && b < a_end;
}

static void harris_read_result(uintptr_t base, uint32_t status,
                               harris_accel_result *result) {
  if (result == NULL) {
    return;
  }
  result->command_id =
      (uint16_t)harris_mmio_read(base, HARRIS_REG_COMPLETED_COMMAND);
  result->status = status;
  result->error_code = harris_mmio_read(base, HARRIS_REG_LAST_ERROR);
  result->points_written = harris_mmio_read(base, HARRIS_REG_POINTS_WRITTEN);
  result->bytes_read = harris_mmio_read(base, HARRIS_REG_BYTES_READ);
  result->bytes_written = harris_mmio_read(base, HARRIS_REG_BYTES_WRITTEN);
}

int harris_accel_submit(uintptr_t mmio_base,
                        const harris_accel_request *request,
                        const harris_cache_ops *cache_ops) {
  if (mmio_base == 0 || request == NULL || request->input == NULL ||
      request->output == NULL || !harris_cache_ops_valid(cache_ops)) {
    return HARRIS_DRIVER_INVALID_ARGUMENT;
  }
  if (request->output_capacity == 0 ||
      request->output_capacity > HARRIS_MAXIMUM_CORNERS) {
    return HARRIS_DRIVER_INVALID_ARGUMENT;
  }

  const uint64_t input_addr = (uint64_t)(uintptr_t)request->input;
  const uint64_t output_addr = (uint64_t)(uintptr_t)request->output;
  const uint64_t output_bytes =
      (uint64_t)HARRIS_OUTPUT_LOGICAL_BYTES(request->output_capacity);
  if ((input_addr & UINT64_C(7)) != 0 ||
      (output_addr & UINT64_C(7)) != 0 ||
      input_addr + HARRIS_VGA_INPUT_BYTES < input_addr ||
      output_addr + output_bytes < output_addr ||
      harris_ranges_overlap(input_addr, HARRIS_VGA_INPUT_BYTES,
                            output_addr, output_bytes)) {
    return HARRIS_DRIVER_INVALID_ARGUMENT;
  }

  if (harris_mmio_read(mmio_base, HARRIS_REG_ID) != HARRIS_ACCEL_ID_VALUE ||
      harris_mmio_read(mmio_base, HARRIS_REG_VERSION) !=
          HARRIS_ACCEL_VERSION_VALUE) {
    return HARRIS_DRIVER_INCOMPATIBLE;
  }
  const uint32_t required_caps = HARRIS_CAP_DMA_ADDR64 |
                                 HARRIS_CAP_OUTPUT_UQ10_6 |
                                 HARRIS_CAP_COUNT_LAST |
                                 HARRIS_CAP_FIXED_VGA_U8 |
                                 HARRIS_CAP_LITTLE_ENDIAN;
  if ((harris_mmio_read(mmio_base, HARRIS_REG_CAPABILITIES) & required_caps) !=
      required_caps) {
    return HARRIS_DRIVER_INCOMPATIBLE;
  }
  const uint32_t initial_status =
      harris_mmio_read(mmio_base, HARRIS_REG_STATUS);
  if ((initial_status & HARRIS_STATUS_BUSY) != 0) {
    return HARRIS_DRIVER_BUSY;
  }
  if ((initial_status & HARRIS_STATUS_QUIESCED) == 0) {
    return HARRIS_DRIVER_BUSY;
  }

  // Count is the commit record. Clear any stale result before the device can
  // issue payload writes, then make that zero visible before START.
  if (cache_ops != NULL) {
    cache_ops->prepare_for_device_write(request->output, (size_t)output_bytes,
                                        cache_ops->context);
  }
  request->output->count = 0;
  atomic_thread_fence(memory_order_release);
  if (cache_ops != NULL) {
    cache_ops->clean_for_device_read(&request->output->count,
                                     sizeof(request->output->count),
                                     cache_ops->context);
    cache_ops->clean_for_device_read(request->input, HARRIS_VGA_INPUT_BYTES,
                                     cache_ops->context);
  }

  const uint64_t threshold_bits = (uint64_t)request->threshold;
  harris_mmio_write(mmio_base, HARRIS_REG_CONTROL,
                    HARRIS_CONTROL_CLEAR_FLAGS);
  harris_mmio_write(mmio_base, HARRIS_REG_COMMAND_ID, request->command_id);
  harris_mmio_write(mmio_base, HARRIS_REG_INPUT_ADDR_LO,
                    (uint32_t)input_addr);
  harris_mmio_write(mmio_base, HARRIS_REG_INPUT_ADDR_HI,
                    (uint32_t)(input_addr >> 32));
  harris_mmio_write(mmio_base, HARRIS_REG_OUTPUT_ADDR_LO,
                    (uint32_t)output_addr);
  harris_mmio_write(mmio_base, HARRIS_REG_OUTPUT_ADDR_HI,
                    (uint32_t)(output_addr >> 32));
  harris_mmio_write(mmio_base, HARRIS_REG_OUTPUT_CAPACITY,
                    request->output_capacity);
  harris_mmio_write(mmio_base, HARRIS_REG_THRESHOLD_LO,
                    (uint32_t)threshold_bits);
  harris_mmio_write(mmio_base, HARRIS_REG_THRESHOLD_HI,
                    (uint32_t)(threshold_bits >> 32));
  harris_mmio_write(mmio_base, HARRIS_REG_IMAGE_GEOMETRY,
                    HARRIS_GEOMETRY_VALUE);
  harris_io_fence();
  harris_mmio_write(mmio_base, HARRIS_REG_CONTROL, HARRIS_CONTROL_START);
  harris_io_fence();
  return HARRIS_DRIVER_OK;
}

int harris_accel_poll(uintptr_t mmio_base, harris_accel_result *result) {
  if (mmio_base == 0) {
    return HARRIS_DRIVER_INVALID_ARGUMENT;
  }
  const uint32_t status = harris_mmio_read(mmio_base, HARRIS_REG_STATUS);
  if ((status & HARRIS_STATUS_BUSY) != 0) {
    return 0;
  }
  if ((status & HARRIS_STATUS_DONE) == 0 ||
      (status & HARRIS_STATUS_QUIESCED) == 0) {
    return 0;
  }
  harris_io_fence();
  harris_read_result(mmio_base, status, result);
  if ((status & HARRIS_STATUS_ABORTED) != 0) {
    return HARRIS_DRIVER_ABORTED;
  }
  if ((status & HARRIS_STATUS_ERROR) != 0) {
    return HARRIS_DRIVER_ACCELERATOR_ERROR;
  }
  return 1;
}

int harris_accel_wait(uintptr_t mmio_base, uint32_t spin_limit,
                      harris_accel_result *result) {
  for (uint32_t spin = 0; spin < spin_limit; ++spin) {
    const int polled = harris_accel_poll(mmio_base, result);
    if (polled != 0) {
      return polled;
    }
  }
  return HARRIS_DRIVER_TIMEOUT;
}

int harris_accel_collect(uintptr_t mmio_base,
                         const harris_accel_request *request,
                         const harris_cache_ops *cache_ops,
                         harris_accel_result *result) {
  if (request == NULL || request->output == NULL ||
      request->output_capacity == 0 ||
      request->output_capacity > HARRIS_MAXIMUM_CORNERS ||
      !harris_cache_ops_valid(cache_ops)) {
    return HARRIS_DRIVER_INVALID_ARGUMENT;
  }
  harris_accel_result local_result;
  harris_accel_result *completed = result != NULL ? result : &local_result;
  const int polled = harris_accel_poll(mmio_base, completed);
  if (polled != 1) {
    return polled;
  }
  if (completed->command_id != request->command_id) {
    return HARRIS_DRIVER_ACCELERATOR_ERROR;
  }
  if (cache_ops != NULL) {
    const size_t bytes =
        (size_t)HARRIS_OUTPUT_LOGICAL_BYTES(request->output_capacity);
    cache_ops->invalidate_after_device_write(request->output, bytes,
                                             cache_ops->context);
  }
  harris_io_fence();
  if (request->output->count > request->output_capacity) {
    return HARRIS_DRIVER_ACCELERATOR_ERROR;
  }
  return HARRIS_DRIVER_OK;
}

void harris_accel_abort(uintptr_t mmio_base) {
  harris_mmio_write(mmio_base, HARRIS_REG_CONTROL, HARRIS_CONTROL_ABORT);
  harris_io_fence();
}

void harris_accel_irq_enable(uintptr_t mmio_base, uint32_t irq_mask) {
  harris_mmio_write(mmio_base, HARRIS_REG_IRQ_ENABLE,
                    irq_mask & (HARRIS_IRQ_DONE | HARRIS_IRQ_ERROR |
                                HARRIS_IRQ_ABORTED));
  harris_io_fence();
}

void harris_accel_irq_ack(uintptr_t mmio_base, uint32_t irq_mask) {
  harris_mmio_write(mmio_base, HARRIS_REG_IRQ_STATUS,
                    irq_mask & (HARRIS_IRQ_DONE | HARRIS_IRQ_ERROR |
                                HARRIS_IRQ_ABORTED));
  harris_io_fence();
}
