#ifndef CORRECTION_CONTROLLER_H
#define CORRECTION_CONTROLLER_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* WP6 TARGET v2.0. Not compatible with the deployed WP5/v1 bitstream. */
#define LFM_DPD_CTRL_APERTURE_BYTES UINT32_C(0x1000)

#define LFM_DPD_CTRL_REG_IP_ID UINT32_C(0x000)
#define LFM_DPD_CTRL_REG_VERSION UINT32_C(0x004)
#define LFM_DPD_CTRL_REG_CAPABILITY0 UINT32_C(0x008)
#define LFM_DPD_CTRL_REG_CAPABILITY1 UINT32_C(0x00C)
#define LFM_DPD_CTRL_REG_CONTROL UINT32_C(0x010)
#define LFM_DPD_CTRL_REG_STATUS UINT32_C(0x014)
#define LFM_DPD_CTRL_REG_SHADOW_TRANSACTION_ID UINT32_C(0x018)
#define LFM_DPD_CTRL_REG_ACTIVE_TRANSACTION_ID UINT32_C(0x01C)
#define LFM_DPD_CTRL_REG_LAST_ERROR_CODE UINT32_C(0x020)
#define LFM_DPD_CTRL_REG_APPLY_COUNT UINT32_C(0x024)
#define LFM_DPD_CTRL_REG_LAST_REJECT_TRANSACTION_ID UINT32_C(0x028)
#define LFM_DPD_CTRL_REG_MAILBOX_DIAGNOSTIC UINT32_C(0x02C)
#define LFM_DPD_CTRL_REG_DRAIN_CYCLES UINT32_C(0x030)
#define LFM_DPD_CTRL_REG_PREFETCH_CYCLES UINT32_C(0x034)
#define LFM_DPD_CTRL_REG_LAST_LUT_CRC_CH0 UINT32_C(0x038)
#define LFM_DPD_CTRL_REG_LAST_LUT_CRC_CH1 UINT32_C(0x03C)

#define LFM_DPD_CTRL_REG_SHADOW_PRI_MAX UINT32_C(0x040)
#define LFM_DPD_CTRL_REG_SHADOW_DPD_ENABLE UINT32_C(0x044)
#define LFM_DPD_CTRL_REG_SHADOW_LUT_FORMAT UINT32_C(0x048)
#define LFM_DPD_CTRL_REG_SHADOW_RESERVED UINT32_C(0x04C)
#define LFM_DPD_CTRL_REG_SHADOW_CH0_START_WORD UINT32_C(0x050)
#define LFM_DPD_CTRL_REG_SHADOW_CH0_LENGTH_WORDS UINT32_C(0x054)
#define LFM_DPD_CTRL_REG_SHADOW_CH0_F_CW UINT32_C(0x058)
#define LFM_DPD_CTRL_REG_SHADOW_CH0_K_CW UINT32_C(0x05C)
#define LFM_DPD_CTRL_REG_SHADOW_CH0_LUT_HOLD UINT32_C(0x060)
#define LFM_DPD_CTRL_REG_SHADOW_CH0_LUT_LENGTH UINT32_C(0x064)
#define LFM_DPD_CTRL_REG_SHADOW_CH0_LUT_CRC UINT32_C(0x068)
#define LFM_DPD_CTRL_REG_SHADOW_CH0_RESERVED UINT32_C(0x06C)
#define LFM_DPD_CTRL_REG_SHADOW_CH1_START_WORD UINT32_C(0x070)
#define LFM_DPD_CTRL_REG_SHADOW_CH1_LENGTH_WORDS UINT32_C(0x074)
#define LFM_DPD_CTRL_REG_SHADOW_CH1_F_CW UINT32_C(0x078)
#define LFM_DPD_CTRL_REG_SHADOW_CH1_K_CW UINT32_C(0x07C)
#define LFM_DPD_CTRL_REG_SHADOW_CH1_LUT_HOLD UINT32_C(0x080)
#define LFM_DPD_CTRL_REG_SHADOW_CH1_LUT_LENGTH UINT32_C(0x084)
#define LFM_DPD_CTRL_REG_SHADOW_CH1_LUT_CRC UINT32_C(0x088)
#define LFM_DPD_CTRL_REG_SHADOW_CH1_RESERVED UINT32_C(0x08C)

#define LFM_DPD_CTRL_REG_ACTIVE_PRI_MAX UINT32_C(0x100)
#define LFM_DPD_CTRL_REG_ACTIVE_DPD_ENABLE UINT32_C(0x104)
#define LFM_DPD_CTRL_REG_ACTIVE_LUT_FORMAT UINT32_C(0x108)
#define LFM_DPD_CTRL_REG_ACTIVE_RESERVED UINT32_C(0x10C)
#define LFM_DPD_CTRL_REG_ACTIVE_CH0_START_WORD UINT32_C(0x110)
#define LFM_DPD_CTRL_REG_ACTIVE_CH0_LENGTH_WORDS UINT32_C(0x114)
#define LFM_DPD_CTRL_REG_ACTIVE_CH0_F_CW UINT32_C(0x118)
#define LFM_DPD_CTRL_REG_ACTIVE_CH0_K_CW UINT32_C(0x11C)
#define LFM_DPD_CTRL_REG_ACTIVE_CH0_LUT_HOLD UINT32_C(0x120)
#define LFM_DPD_CTRL_REG_ACTIVE_CH0_LUT_LENGTH UINT32_C(0x124)
#define LFM_DPD_CTRL_REG_ACTIVE_CH0_LUT_CRC UINT32_C(0x128)
#define LFM_DPD_CTRL_REG_ACTIVE_CH0_RESERVED UINT32_C(0x12C)
#define LFM_DPD_CTRL_REG_ACTIVE_CH1_START_WORD UINT32_C(0x130)
#define LFM_DPD_CTRL_REG_ACTIVE_CH1_LENGTH_WORDS UINT32_C(0x134)
#define LFM_DPD_CTRL_REG_ACTIVE_CH1_F_CW UINT32_C(0x138)
#define LFM_DPD_CTRL_REG_ACTIVE_CH1_K_CW UINT32_C(0x13C)
#define LFM_DPD_CTRL_REG_ACTIVE_CH1_LUT_HOLD UINT32_C(0x140)
#define LFM_DPD_CTRL_REG_ACTIVE_CH1_LUT_LENGTH UINT32_C(0x144)
#define LFM_DPD_CTRL_REG_ACTIVE_CH1_LUT_CRC UINT32_C(0x148)
#define LFM_DPD_CTRL_REG_ACTIVE_CH1_RESERVED UINT32_C(0x14C)

#define LFM_DPD_CTRL_REG_RAM_COMMAND UINT32_C(0x150)
#define LFM_DPD_CTRL_REG_RAM_STATE UINT32_C(0x154)
#define LFM_DPD_CTRL_REG_RAM_GENERATION UINT32_C(0x158)
#define LFM_DPD_CTRL_REG_VERIFIED_GENERATION UINT32_C(0x15C)
#define LFM_DPD_CTRL_REG_ACTIVE_GENERATION UINT32_C(0x160)
#define LFM_DPD_CTRL_RAM_COMMAND_BEGIN_WRITE (UINT32_C(1) << 0)
#define LFM_DPD_CTRL_RAM_COMMAND_SEAL_VERIFIED (UINT32_C(1) << 1)
#define LFM_DPD_CTRL_RAM_STATE_DIRTY (UINT32_C(1) << 0)
#define LFM_DPD_CTRL_RAM_STATE_VERIFIED (UINT32_C(1) << 1)
#define LFM_DPD_CTRL_RAM_STATE_WRITE_SESSION_OPEN (UINT32_C(1) << 2)
#define LFM_DPD_CTRL_RAM_STATE_START_ALLOWED (UINT32_C(1) << 3)
#define LFM_DPD_CTRL_CAP_RAM_SESSION_GENERATION (UINT32_C(1) << 29)

#define LFM_DPD_CTRL_CONTROL_STOP_REQUEST (UINT32_C(1) << 0)
#define LFM_DPD_CTRL_CONTROL_COMMIT (UINT32_C(1) << 1)
#define LFM_DPD_CTRL_CONTROL_CLEAR_ERROR (UINT32_C(1) << 2)
#define LFM_DPD_CTRL_CONTROL_ABORT_PENDING (UINT32_C(1) << 3)
#define LFM_DPD_CTRL_CONTROL_START_IF_IDLE (UINT32_C(1) << 4)
#define LFM_DPD_CTRL_CONTROL_VALID_MASK UINT32_C(0x0000001F)

#define LFM_DPD_CTRL_STATUS_RUNNING (UINT32_C(1) << 0)
#define LFM_DPD_CTRL_STATUS_STOP_PENDING (UINT32_C(1) << 1)
#define LFM_DPD_CTRL_STATUS_DRAINING (UINT32_C(1) << 2)
#define LFM_DPD_CTRL_STATUS_SAFE_IDLE (UINT32_C(1) << 3)
#define LFM_DPD_CTRL_STATUS_CONFIG_PENDING (UINT32_C(1) << 4)
#define LFM_DPD_CTRL_STATUS_PREFETCH (UINT32_C(1) << 5)
#define LFM_DPD_CTRL_STATUS_GUARD (UINT32_C(1) << 6)
#define LFM_DPD_CTRL_STATUS_BUSY (UINT32_C(1) << 7)
#define LFM_DPD_CTRL_STATUS_ERROR_STICKY (UINT32_C(1) << 8)
#define LFM_DPD_CTRL_STATUS_LUT_WRITE_ALLOWED (UINT32_C(1) << 9)
#define LFM_DPD_CTRL_STATUS_DPD_ACTIVE (UINT32_C(1) << 10)
#define LFM_DPD_CTRL_STATUS_SHADOW_VALID (UINT32_C(1) << 11)
#define LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING (UINT32_C(1) << 12)
#define LFM_DPD_CTRL_STATUS_OUTPUT_VALID (UINT32_C(1) << 13)

#define LFM_DPD_CTRL_HW_ERROR_NONE UINT32_C(0x000)
#define LFM_DPD_CTRL_HW_ERROR_AXI_PARTIAL_WRITE UINT32_C(0x100)
#define LFM_DPD_CTRL_HW_ERROR_AXI_READ_ONLY_WRITE UINT32_C(0x101)
#define LFM_DPD_CTRL_HW_ERROR_AXI_RESERVED_ADDRESS UINT32_C(0x102)
#define LFM_DPD_CTRL_HW_ERROR_CONTROL_CONFLICT UINT32_C(0x103)
#define LFM_DPD_CTRL_HW_ERROR_SHADOW_WHILE_BUSY UINT32_C(0x104)
#define LFM_DPD_CTRL_HW_ERROR_COMMIT_NOT_SAFE_IDLE UINT32_C(0x105)
#define LFM_DPD_CTRL_HW_ERROR_COMMIT_INVALID_SHADOW UINT32_C(0x106)
#define LFM_DPD_CTRL_HW_ERROR_COMMIT_ALREADY_PENDING UINT32_C(0x107)
#define LFM_DPD_CTRL_HW_ERROR_ABORT_NO_PENDING UINT32_C(0x108)
#define LFM_DPD_CTRL_HW_ERROR_ABORT_TOO_LATE UINT32_C(0x109)
#define LFM_DPD_CTRL_HW_ERROR_START_NOT_IDLE UINT32_C(0x10A)
#define LFM_DPD_CTRL_HW_ERROR_START_NO_ACTIVE UINT32_C(0x10B)
#define LFM_DPD_CTRL_HW_ERROR_RAM_COMMAND_INVALID UINT32_C(0x10C)
#define LFM_DPD_CTRL_HW_ERROR_RAM_SESSION_STATE UINT32_C(0x10D)
#define LFM_DPD_CTRL_HW_ERROR_RAM_NOT_VERIFIED UINT32_C(0x10E)
#define LFM_DPD_CTRL_HW_ERROR_RAM_SHADOW_LOCKED UINT32_C(0x10F)
#define LFM_DPD_CTRL_HW_ERROR_RAM_SEAL_INVALID_SHADOW UINT32_C(0x110)
#define LFM_DPD_CTRL_HW_ERROR_RAM_WRITE_DENIED UINT32_C(0x111)

#define LFM_DPD_CTRL_IP_ID_VALUE UINT32_C(0x4C464D44)
#define LFM_DPD_CTRL_VERSION_VALUE UINT32_C(0x00020000)
#define LFM_DPD_CTRL_CAPABILITY0_VALUE UINT32_C(0x30102002)
#define LFM_DPD_CTRL_CAPABILITY1_VALUE UINT32_C(400000000)
#define LFM_DPD_CTRL_LUT_FORMAT_COMPOSITE_AMPLITUDE_PHASE UINT32_C(1)
#define LFM_DPD_CTRL_MAX_PRI_MAX UINT32_C(399999)
#define LFM_DPD_CTRL_MAX_LENGTH_WORDS UINT32_C(200000)
#define LFM_DPD_CTRL_MAX_LUT_LENGTH UINT32_C(65536)

/*
 * Callback return values.  A test double or platform adapter that can observe
 * AXI BRESP/RRESP must return MMIO_SLVERR for a slave error.  A plain
 * Xil_In32/Xil_Out32 or volatile load/store cannot do that: on Cortex-A53 an
 * interconnect SLVERR may arrive as a synchronous external abort before the C
 * callback returns.  BSP integration must either install the platform's abort
 * handling/translation or accept that this boundary is fatal.  Sticky control
 * rejections remain observable through STATUS.ERROR_STICKY and
 * LAST_ERROR_CODE independently of callback-level transport errors.
 */
typedef enum {
    LFM_DPD_CTRL_MMIO_OK = 0,
    LFM_DPD_CTRL_MMIO_SLVERR = 1,
    LFM_DPD_CTRL_MMIO_FAULT = 2
} correction_controller_mmio_status_t;

typedef int (*correction_controller_read32_fn)(void *context,
                                     uintptr_t address,
                                     uint32_t *value);
typedef int (*correction_controller_write32_fn)(void *context,
                                      uintptr_t address,
                                      uint32_t value);
typedef int (*correction_controller_program_luts_fn)(void *context);
/* Monotonic microseconds from a real platform timer; no wall-clock jumps.
 * Deadline must not wrap uint64_t during a call. Adapter remains caller-owned. */
typedef uint64_t (*correction_controller_now_us_fn)(void *context);

/*
 * MMIO callbacks must perform one naturally aligned, non-cached 32-bit access
 * and preserve program order (writes use full WSTRB=0xF). The LUT callback
 * must program BOTH channel images and perform actual complete readback/CRC
 * against the images/CRCs in config before returning zero. Flush/invalidate
 * caches and use platform barriers as required. A nonzero return forbids SEAL
 * and COMMIT. NULL is rejected even with DPD disabled. Tests use explicit mocks.
 */

typedef struct {
    uint32_t start_word;
    uint32_t length_words;
    uint32_t f_cw;
    uint32_t k_cw;
    uint32_t lut_hold_cycles;
    uint32_t lut_length;
    uint32_t lut_crc;
} correction_controller_channel_config_t;

typedef struct {
    uint32_t transaction_id;
    uint32_t pri_max;
    uint32_t dpd_enable;
    uint32_t lut_format;
    correction_controller_channel_config_t channel[2];
} correction_controller_config_t;

typedef struct {
    uintptr_t base_address;
    correction_controller_read32_fn read32;
    correction_controller_write32_fn write32;
    void *io_context;
} correction_controller_t;

typedef struct {
    uint32_t safe_idle_polls;
    uint32_t apply_polls;
} correction_controller_poll_limits_t;

typedef enum {
    LFM_DPD_CTRL_STAGE_NONE = 0,
    LFM_DPD_CTRL_STAGE_VALIDATE,
    LFM_DPD_CTRL_STAGE_STOP_REQUEST,
    LFM_DPD_CTRL_STAGE_WAIT_SAFE_IDLE,
    LFM_DPD_CTRL_STAGE_LUT_PROGRAM,
    LFM_DPD_CTRL_STAGE_SHADOW_WRITE,
    LFM_DPD_CTRL_STAGE_SHADOW_READBACK,
    LFM_DPD_CTRL_STAGE_SHADOW_VALID,
    LFM_DPD_CTRL_STAGE_COMMIT,
    LFM_DPD_CTRL_STAGE_WAIT_APPLY,
    LFM_DPD_CTRL_STAGE_ACTIVE_READBACK,
    LFM_DPD_CTRL_STAGE_COMPLETE,
    LFM_DPD_CTRL_STAGE_PROBE,
    LFM_DPD_CTRL_STAGE_BEGIN_WRITE,
    LFM_DPD_CTRL_STAGE_WAIT_BEGIN,
    LFM_DPD_CTRL_STAGE_SEAL_VERIFIED,
    LFM_DPD_CTRL_STAGE_WAIT_SEAL
} correction_controller_stage_t;

typedef enum {
    LFM_DPD_CTRL_SUCCESS = 0,
    LFM_DPD_CTRL_ERROR_INVALID_ARGUMENT = -1,
    LFM_DPD_CTRL_ERROR_INVALID_CONFIG = -2,
    LFM_DPD_CTRL_ERROR_MMIO_READ = -3,
    LFM_DPD_CTRL_ERROR_MMIO_WRITE = -4,
    LFM_DPD_CTRL_ERROR_MMIO_SLVERR = -5,
    LFM_DPD_CTRL_ERROR_HARDWARE_REJECTED = -6,
    LFM_DPD_CTRL_ERROR_SAFE_IDLE_TIMEOUT = -7,
    LFM_DPD_CTRL_ERROR_LUT_PROGRAM = -8,
    LFM_DPD_CTRL_ERROR_SHADOW_READBACK = -9,
    LFM_DPD_CTRL_ERROR_SHADOW_INVALID = -10,
    LFM_DPD_CTRL_ERROR_APPLY_TIMEOUT = -11,
    LFM_DPD_CTRL_ERROR_ACTIVE_TRANSACTION_ID = -12,
    LFM_DPD_CTRL_ERROR_APPLY_COUNT = -13,
    LFM_DPD_CTRL_ERROR_ACTIVE_READBACK = -14,
    LFM_DPD_CTRL_ERROR_ABI_MISMATCH = -15,
    LFM_DPD_CTRL_ERROR_RAM_STATE = -16,
    LFM_DPD_CTRL_ERROR_GENERATION = -17,
    LFM_DPD_CTRL_ERROR_BEGIN_TIMEOUT = -18,
    LFM_DPD_CTRL_ERROR_SEAL_TIMEOUT = -19,
    LFM_DPD_CTRL_RESOLVING = -20,
    LFM_DPD_CTRL_IN_PROGRESS = 1
} correction_controller_result_t;

typedef struct {
    correction_controller_stage_t stage;
    uintptr_t mmio_address;
    int mmio_status;
    int callback_status;
    uint32_t last_status;
    uint32_t hardware_error_code;
    uint32_t transaction_id;
    uint32_t active_transaction_id;
    uint32_t apply_count_before;
    uint32_t apply_count_after;
    uint32_t safe_idle_polls;
    uint32_t apply_polls;
    uint32_t last_lut_crc[2];
    uint32_t ip_id;
    uint32_t version;
    uint32_t capability0;
    uint32_t ram_state;
    uint32_t ram_generation;
    uint32_t verified_generation;
    uint32_t active_generation;
    uint32_t expected_generation;
    uint32_t begin_polls;
    uint32_t seal_polls;
    /* Independent valid: generation 0 is legal after wrap. */
    int expected_generation_valid;
    int resolving;
    correction_controller_result_t timeout_reason;
} correction_controller_observation_t;

/* Probe reads ONLY the old identification offsets. No cached authorization;
 * every write rechecks IP_ID/VERSION/CAPABILITY0. init itself performs no IO. */
correction_controller_result_t correction_controller_probe(
    correction_controller_t *controller, correction_controller_observation_t *observation);

/* Single bounded read-only sample, no retry/sleep/command. IN_PROGRESS means
 * status/generation changed during the sample; call again on a later tick.
 * Sticky errors are returned AFTER collecting RAM/active/count diagnostics.
 * SUCCESS means a stable sample, NOT completion of an operation or permission.
 * WP7-B must inspect BUSY, state/valid, expected generation, ID/count and full
 * active readback; keep the original transaction observation across resolving.
 * Not an atomic hardware snapshot: serialize all writers; PL owns reset gates. */
correction_controller_result_t correction_controller_poll_session(
    correction_controller_t *controller, correction_controller_observation_t *observation);

/* One full-strobe RAM command. SUCCESS means accepted ONLY; caller must poll.
 * SEAL is a declaration that both images have already passed real readback CRC
 * and the complete shadow/readback is ready. No retry or implicit CLEAR_ERROR. */
correction_controller_result_t correction_controller_write_ram_command(
    correction_controller_t *controller, uint32_t command,
    correction_controller_observation_t *observation);

/*
 * The base address is always supplied by the caller.  During BSP integration,
 * include generated xparameters.h in the integration source and pass its
 * generated LFM control-IP BASEADDR macro here.  This driver intentionally
 * neither includes xparameters.h nor guesses the final macro/address.
 */
correction_controller_result_t correction_controller_init(
    correction_controller_t *controller,
    uintptr_t base_address,
    correction_controller_read32_fn read32,
    correction_controller_write32_fn write32,
    void *io_context);

correction_controller_result_t correction_controller_validate_config(
    const correction_controller_config_t *config);

correction_controller_result_t correction_controller_write_control(
    correction_controller_t *controller,
    uint32_t command,
    correction_controller_observation_t *observation);

correction_controller_result_t correction_controller_read_status(
    correction_controller_t *controller,
    uint32_t *status,
    correction_controller_observation_t *observation);

correction_controller_result_t correction_controller_read_shadow(
    correction_controller_t *controller,
    correction_controller_config_t *config,
    correction_controller_observation_t *observation);

correction_controller_result_t correction_controller_read_active(
    correction_controller_t *controller,
    correction_controller_config_t *config,
    correction_controller_observation_t *observation);

/*
 * Executes the frozen single-bank sequence:
 * probe -> STOP -> SAFE_IDLE (without pending) -> BEGIN completion -> mandatory
 * dual LUT programming/readback CRC -> complete shadow/readback (ID last) ->
 * SEAL completion -> COMMIT -> terminal ID/count/active snapshot/generation.
 *
 * Legacy limits are finite ATTEMPTS, with NO millisecond guarantee. BEGIN and
 * SEAL each reuse safe_idle_polls. This is a blocking convenience API, not a
 * WP7 manager. Use apply_transaction_until for a real deadline, or schedule
 * poll_session independently. The LUT callback must return zero on success.
 * Existing sticky errors are reported and are never cleared implicitly; call
 * correction_controller_write_control(CLEAR_ERROR) only after recording the old error.
 *
 * Expiry returns RESOLVING with the original stage and timeout_reason; it does
 * not cancel, resend BEGIN/COMMIT/START, roll back RAM or clear an error. Caller
 * must retain the transaction/generation/count and resolve via read-only
 * observations before any new update/start. A failed callback after BEGIN
 * requires complete retransmission in a new explicitly authorized session.
 * Calls must be serialized by the owner of the control IP; concurrent writers
 * make APPLY_COUNT/active-ID exact-once verification intentionally fail.
 */
correction_controller_result_t correction_controller_apply_transaction(
    correction_controller_t *controller,
    const correction_controller_config_t *config,
    const correction_controller_poll_limits_t *limits,
    correction_controller_program_luts_fn program_luts,
    void *program_luts_context,
    correction_controller_observation_t *observation);

/* Same blocking sequence, one absolute monotonic deadline for the entire call.
 * Checked before commands, callback, and each wait attempt. MMIO/callback must
 * themselves be bounded: this API cannot preempt a stalled bus or callback.
 * An overrun inside callback is detected on return and cannot reach SEAL.
 * An already expired deadline before STOP returns RESOLVING without a write. */
correction_controller_result_t correction_controller_apply_transaction_until(
    correction_controller_t *controller, const correction_controller_config_t *config,
    correction_controller_now_us_fn now_us, void *clock_context, uint64_t deadline_us,
    correction_controller_program_luts_fn program_luts, void *program_luts_context,
    correction_controller_observation_t *observation);

#ifdef __cplusplus
}
#endif

#endif
