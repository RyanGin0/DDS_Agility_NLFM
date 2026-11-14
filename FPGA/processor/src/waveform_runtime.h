#ifndef WAVEFORM_RUNTIME_H
#define WAVEFORM_RUNTIME_H
#include "waveform_protocol.h"
#define WAVEFORM_HISTORY_DEPTH 64U
/* Local lifecycle states; no new wire status or guessed AXI register. */
#define WAVEFORM_RUN_IDLE 0U
#define WAVEFORM_RUN_RUNNING 1U
#define WAVEFORM_RUN_RESOLVING 2U
#define WAVEFORM_RUN_FAULT 3U
#define WAVEFORM_PENDING_STOP 1U
#define WAVEFORM_PENDING_LOAD 2U
#define WAVEFORM_PENDING_PUBLISH 3U
#define WAVEFORM_PENDING_SWITCH 4U
#define WAVEFORM_PENDING_ARM 5U
#define WAVEFORM_PENDING_DISARM 6U
typedef struct {
 uint32_t mode,compensation,profile,active_generation,running;
 uint32_t base_fault,correction_fault,operation_id,operation_status;
 uint32_t armed,profile1,external_count,rejected_count,timing_complete;
} waveform_hw_snapshot_t;
typedef struct {
 uint64_t accept_cycle,last_old_cycle,first_new_cycle;
 uint32_t operation_id,first_new_operation_id,profile_id,valid;
} waveform_timing_t;
typedef struct {
 void *context;
 /* Each callback must finish only after its actual hardware event/readback.
  * Timeout is OUTCOME_UNKNOWN; resolve() determines the terminal outcome.
  * load_seal starts a new single-bank generation and performs read-back/SEAL.
  * publish atomically latches mode, compensation, profile and generation. */
 dpd_status_t (*stop_drain)(void *);
 dpd_status_t (*load_seal)(void *,const uint8_t *,const uint8_t *,size_t,uint32_t);
 dpd_status_t (*publish)(void *,uint32_t,uint32_t,uint32_t,uint32_t,uint32_t);
 dpd_status_t (*switch_profile)(void *,uint32_t,uint32_t,uint32_t,uint32_t,uint32_t);
 dpd_status_t (*read_status)(void *,waveform_hw_snapshot_t *);
 dpd_status_t (*resolve)(void *,uint32_t,waveform_hw_snapshot_t *);
 dpd_status_t (*read_timing)(void *,waveform_timing_t *);
 dpd_status_t (*nyquist)(void *,uint32_t,uint32_t);
 uint32_t (*now_ms)(void *);
 /* Optional asynchronous backend. Submission returns HW_TIMEOUT while in
  * flight; completion is authoritative and never resubmits hardware work. */
 void (*poll)(void *);
 dpd_status_t (*completion)(void *,uint32_t,waveform_hw_snapshot_t *);
 void (*cancel)(void *);
 dpd_status_t (*arm_profile)(void *,uint32_t,uint32_t,uint32_t,uint32_t,uint32_t);
 dpd_status_t (*disarm)(void *,uint32_t);
 dpd_status_t (*read_diagnostics)(void *,uint32_t [64]);
 dpd_status_t (*read_capabilities)(void *,uint32_t [4]);
 dpd_status_t (*cw_command)(void *,const uint32_t [32],uint32_t [64]);
} waveform_hal_t;
typedef struct {
 uint32_t operation_id,generation;
 uint8_t action_sha256[32],response[32],type;
 dpd_status_t status;
 uint32_t expected_mode,expected_compensation,expected_profile,pending_stage;
} waveform_operation_t;
typedef struct {
 waveform_hal_t hal;
 uint32_t boot_epoch,plan_id,ram_generation,publish_generation,active_generation;
 uint32_t apply_count,run_state,sealed,dirty,last_error,last_operation,high_operation;
 uint32_t mode,compensation,active_profile,base_fault,correction_fault,ready,resolving;
 uint32_t profile_ids[16],profile_words[16],profile_count,slot_duration_words;
 uint8_t content_sha256[32];
 waveform_operation_t history[WAVEFORM_HISTORY_DEPTH];
 uint32_t history_next,pending_history,pending_kind,pending_stage;
 uint32_t async_phase,async_started,async_crc,async_old_pending;
 uint32_t nyquist_fault;
 uint32_t schema_version,profile_channels[16],profile_pair[16],profile_slot_words[16];
 uint32_t profile_end_samples[16],armed_target,armed_operation,armed_generation,external_count;
 dpd_frame_info_t async_frame;
 uint8_t async_header[DPD_PLAN_HEADER_BYTES];
 uint8_t async_payload[DPD_MAX_PLAN_PAYLOAD_BYTES];
} waveform_runtime_t;
/* Caller supplies a unique nonzero epoch for each PS process boot. READY is
 * granted only after stop_drain confirms safe idle; STATUS still works unbound. */
dpd_status_t waveform_runtime_init(waveform_runtime_t *,uint32_t,const waveform_hal_t *);
dpd_status_t waveform_runtime_dispatch(waveform_runtime_t *,const uint8_t *,size_t,
 const uint8_t *,size_t,uint8_t *,uint8_t *,uint32_t *);
dpd_status_t waveform_runtime_read_timing(waveform_runtime_t *,waveform_timing_t *);
/* Main-loop tick; bounded HAL step, including disconnected/late operations. */
void waveform_runtime_poll(waveform_runtime_t *);
dpd_status_t waveform_runtime_operation(waveform_runtime_t *,uint32_t,uint8_t *,uint8_t[32]);
void waveform_runtime_fingerprint(const uint8_t *,size_t,const uint8_t *,size_t,int,uint8_t [32]);
/* Platform binding is explicit. waveform mailbox must register callbacks for the validated
 * BD. NULL backend makes no fabric writes and rejects mutations. */
void waveform_runtime_platform_bind(const waveform_hal_t *);
dpd_status_t waveform_runtime_platform_init(uint32_t);
waveform_runtime_t *waveform_runtime_platform_manager(void);
#endif
