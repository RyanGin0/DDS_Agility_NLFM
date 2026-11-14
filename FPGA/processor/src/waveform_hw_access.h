#ifndef WAVEFORM_HW_ACCESS_H
#define WAVEFORM_HW_ACCESS_H
#include "waveform_runtime.h"
#include "correction_controller.h"
#include "waveform_mailbox_registers.h"
#define WAVEFORM_LUT_WORD_BUDGET 256U
typedef struct {
 uintptr_t base,lut_base[2];
 correction_controller_read32_fn read32;
 correction_controller_write32_fn write32;
 void *io_context;
 uint32_t (*now_ms)(void *);
 correction_controller_t *quality;
 correction_controller_observation_t observation;
 correction_controller_config_t quality_config;
 dpd_frame_info_t frame;
 const uint8_t *header,*payload,*slot,*quality_profile[2];
 uint32_t generation,mode,compensation,profile,operation,policy,dwell;
 uint32_t kind,phase,wait,command,response[64],diagnostics[64],index,segment,base_offset,base_crc;
 uint32_t abi_id,abi_version,schema,bind_index,lut_profile,lut_cursor,arm_baseline;
 uint32_t quality_phase,quality_generation,quality_count,cursor,channel,crc,source_offset[2],unity[2],manual_word[2],quality_start_sent,quality_abort_sent;
 dpd_status_t terminal;
 int completed,quality_prepared,quality_commit_sent,discard_wait,online,have_snapshot;
 waveform_hw_snapshot_t snapshot;
 waveform_timing_t timing;
} waveform_hw_access_context_t;
/* Call with generated BASEADDR values and ordered noncached MMIO adapters.
 * Init only probes ABI, does not write, start, or infer READY. */
dpd_status_t waveform_hw_access_init(waveform_hw_access_context_t *,uintptr_t,
 correction_controller_t *,uintptr_t,uintptr_t,correction_controller_read32_fn,
 correction_controller_write32_fn,void *,uint32_t (*)(void *));
waveform_hal_t waveform_hw_access_callbacks(waveform_hw_access_context_t *);
#endif
