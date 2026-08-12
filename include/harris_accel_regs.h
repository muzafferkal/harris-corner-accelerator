#ifndef HARRIS_ACCEL_REGS_H_
#define HARRIS_ACCEL_REGS_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* All registers are 32-bit little-endian MMIO words. */
enum harris_accel_register {
  HARRIS_REG_ID                 = 0x00,
  HARRIS_REG_VERSION            = 0x04,
  HARRIS_REG_CAPABILITIES       = 0x08,
  HARRIS_REG_CONTROL            = 0x0c,
  HARRIS_REG_STATUS             = 0x10,
  HARRIS_REG_IRQ_ENABLE         = 0x14,
  HARRIS_REG_IRQ_STATUS         = 0x18,
  HARRIS_REG_COMMAND_ID         = 0x1c,
  HARRIS_REG_INPUT_ADDR_LO      = 0x20,
  HARRIS_REG_INPUT_ADDR_HI      = 0x24,
  HARRIS_REG_OUTPUT_ADDR_LO     = 0x28,
  HARRIS_REG_OUTPUT_ADDR_HI     = 0x2c,
  HARRIS_REG_OUTPUT_CAPACITY    = 0x30,
  HARRIS_REG_THRESHOLD_LO       = 0x34,
  HARRIS_REG_THRESHOLD_HI       = 0x38,
  HARRIS_REG_IMAGE_GEOMETRY     = 0x3c,
  HARRIS_REG_LAST_ERROR         = 0x40,
  HARRIS_REG_POINTS_WRITTEN     = 0x44,
  HARRIS_REG_BYTES_READ         = 0x48,
  HARRIS_REG_BYTES_WRITTEN      = 0x4c,
  HARRIS_REG_COMPLETED_COMMAND  = 0x50,
  HARRIS_REG_SCRATCH            = 0x54,
  HARRIS_REG_BLOCK_BYTES        = 0x58
};

#define HARRIS_ACCEL_ID_VALUE        UINT32_C(0x48415252) /* "HARR" */
#define HARRIS_ACCEL_VERSION_VALUE   UINT32_C(0x00010000) /* 1.0 */

enum harris_accel_control_bits {
  HARRIS_CONTROL_START       = 1u << 0,
  HARRIS_CONTROL_ABORT       = 1u << 1,
  HARRIS_CONTROL_CLEAR_FLAGS = 1u << 2
};

enum harris_accel_status_bits {
  HARRIS_STATUS_BUSY          = 1u << 0,
  HARRIS_STATUS_DONE          = 1u << 1,
  HARRIS_STATUS_ERROR         = 1u << 2,
  HARRIS_STATUS_ABORTED       = 1u << 3,
  HARRIS_STATUS_IRQ_PENDING   = 1u << 4,
  HARRIS_STATUS_QUIESCED      = 1u << 5,
  HARRIS_STATUS_SCAN_FINISHED = 1u << 6
};

enum harris_accel_irq_bits {
  HARRIS_IRQ_DONE    = 1u << 0,
  HARRIS_IRQ_ERROR   = 1u << 1,
  HARRIS_IRQ_ABORTED = 1u << 2
};

enum harris_accel_capability_bits {
  HARRIS_CAP_DMA_ADDR64       = 1u << 0,
  HARRIS_CAP_OUTPUT_UQ10_6    = 1u << 1,
  HARRIS_CAP_COUNT_LAST       = 1u << 2,
  HARRIS_CAP_COMPLETION_IRQ   = 1u << 3,
  HARRIS_CAP_FIXED_VGA_U8     = 1u << 4,
  HARRIS_CAP_ABORT_AND_DRAIN  = 1u << 5,
  HARRIS_CAP_LITTLE_ENDIAN    = 1u << 6
};

enum harris_accel_error_code {
  HARRIS_ERROR_NONE             = 0,
  HARRIS_ERROR_BAD_ALIGNMENT    = 1,
  HARRIS_ERROR_BAD_CAPACITY     = 2,
  HARRIS_ERROR_BAD_GEOMETRY     = 3,
  HARRIS_ERROR_ADDRESS_OVERFLOW = 4,
  HARRIS_ERROR_BUFFER_OVERLAP   = 5,
  HARRIS_ERROR_DMA_READ         = 6,
  HARRIS_ERROR_DMA_WRITE        = 7,
  HARRIS_ERROR_OUTPUT_OVERFLOW  = 8,
  HARRIS_ERROR_START_WHILE_BUSY = 9
};

#define HARRIS_VGA_WIDTH             UINT32_C(640)
#define HARRIS_VGA_HEIGHT            UINT32_C(480)
#define HARRIS_VGA_INPUT_BYTES       UINT32_C(307200)
#define HARRIS_MAXIMUM_CORNERS       UINT32_C(33338)
#define HARRIS_COMMAND_ID_BITS       16u
#define HARRIS_COMMAND_ID_MAX        UINT16_MAX
#define HARRIS_OUTPUT_FRAC_BITS      6u
#define HARRIS_OUTPUT_COUNT_BYTES    UINT32_C(2)
#define HARRIS_OUTPUT_POINT_BYTES    UINT32_C(4)
#define HARRIS_GEOMETRY_VALUE \
  ((HARRIS_VGA_HEIGHT << 16) | HARRIS_VGA_WIDTH)

/* Bytes actually touched by DMA for a requested capacity. */
#define HARRIS_OUTPUT_LOGICAL_BYTES(capacity) \
  (HARRIS_OUTPUT_COUNT_BYTES + HARRIS_OUTPUT_POINT_BYTES * (uint32_t)(capacity))

#ifdef __cplusplus
}
#endif

#endif  /* HARRIS_ACCEL_REGS_H_ */
