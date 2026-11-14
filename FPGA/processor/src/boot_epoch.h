#ifndef BOOT_EPOCH_H
#define BOOT_EPOCH_H
#include "waveform_protocol.h"
#include "correction_controller.h"
#define WAVEFORM_BOOT_MAILBOX_ADDRESS UINT32_C(0x3fff0000)
#define WAVEFORM_BOOT_MAILBOX_MAGIC UINT32_C(0x56314550)
#define WAVEFORM_BOOT_MAILBOX_WORDS 5U
/* LE words: MAGIC, unique nonzero epoch, build_id, reserved=0, CRC(first16B).
 * JTAG host journal supplies uniqueness. This is NOT cold-boot persistence. */
dpd_status_t boot_epoch_consume(correction_controller_read32_fn,
 correction_controller_write32_fn,void *,uint32_t expected_build,uint32_t *epoch);
#endif
