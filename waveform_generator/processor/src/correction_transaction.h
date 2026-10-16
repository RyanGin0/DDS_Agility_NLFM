#ifndef CORRECTION_TRANSACTION_H
#define CORRECTION_TRANSACTION_H

#include "waveform_protocol.h"
#include "correction_controller.h"

#define DPD_TRANSACTION_HISTORY_DEPTH 128U
#define DPD_TRANSACTION_WORD_BUDGET 256U
#define DPD_TRANSACTION_TIMEOUT_MS 5000U

typedef enum {
    DPD_TX_BOOT, DPD_TX_BOOT_WAIT, DPD_TX_IDLE, DPD_TX_STOP,
    DPD_TX_WAIT_IDLE, DPD_TX_BEGIN, DPD_TX_WAIT_BEGIN,
    DPD_TX_WRITE, DPD_TX_READ, DPD_TX_SHADOW, DPD_TX_SEAL,
    DPD_TX_WAIT_SEAL, DPD_TX_COMMIT, DPD_TX_WAIT_APPLY,
    DPD_TX_RESOLVING
} correction_transaction_stage_t;

typedef struct {
    uint32_t transaction_id, header_crc, payload_crc, payload_bytes, elapsed_ms;
    uint32_t message_type, nyquist[2];
    uint32_t apply_count, generation;
    dpd_status_t status;
    int valid;
} correction_transaction_result_t;

typedef void (*correction_transaction_trace_fn)(void *context, uint32_t id,
                                        correction_transaction_stage_t stage,
                                        uint32_t status, uint32_t error);

typedef struct {
    correction_controller_t *ctrl;
    uintptr_t lut_base[2];
    correction_transaction_trace_fn trace;
    void *trace_context;
    correction_transaction_stage_t stage;
    correction_controller_observation_t observation;
    dpd_frame_info_t frame;
    correction_controller_config_t config;
    uint8_t image[DPD_MAX_PAYLOAD_BYTES];
    uint32_t started_ms, generation, count_before, cursor, crc;
    unsigned channel;
    int submitted, stop_sent, commit_sent, abort_sent, disconnected;
    dpd_status_t failure;
    correction_transaction_result_t result;
    correction_transaction_result_t history[DPD_TRANSACTION_HISTORY_DEPTH];
    unsigned history_next;
    int nyquist_pending;
    int nyquist_fault; /* Block waveform UPDATE after uncertain/partial RFDC write. */
    uint32_t nyquist[2];
    int (*set_nyquist)(uint32_t zone0, uint32_t zone1);
} correction_transaction_t;

dpd_status_t correction_transaction_submit_nyquist(correction_transaction_t *manager,
    const dpd_frame_info_t *frame, const uint8_t *payload, uint32_t now_ms,
    int (*setter)(uint32_t, uint32_t));

/* Serialized owner. MMIO adapters must implement noncached ordered accesses.
 * submit accepts a fully protocol-validated frame and takes its own DDR copy.
 * tick performs at most one bounded stage or 256 LUT words; no sleep/loops
 * waiting for hardware. A deadline never means hardware rollback. */
void correction_transaction_init(correction_transaction_t *manager, correction_controller_t *ctrl,
                          uintptr_t lut0, uintptr_t lut1,
                          correction_transaction_trace_fn trace, void *context);
dpd_status_t correction_transaction_submit(correction_transaction_t *manager,
                                    const dpd_frame_info_t *frame,
                                    const uint8_t *payload, uint32_t now_ms);
void correction_transaction_tick(correction_transaction_t *manager, uint32_t now_ms);
void correction_transaction_disconnect(correction_transaction_t *manager);
int correction_transaction_result(correction_transaction_t *manager,
                            correction_transaction_result_t *result);
const char *correction_transaction_stage_name(correction_transaction_stage_t stage);

#endif
