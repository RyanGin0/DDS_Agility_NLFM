#ifndef WAVEFORM_DEVICE_H
#define WAVEFORM_DEVICE_H
#include "waveform_hw_access.h"
#include "boot_epoch.h"
/* Only built against the exact Vivado 2025.2 SDT platform. */
dpd_status_t waveform_device_boot_epoch(uint32_t *);
dpd_status_t waveform_device_init(uint32_t epoch);
waveform_runtime_t *waveform_device_manager(void);
void waveform_device_bind_nyquist(int (*)(uint32_t,uint32_t));
#endif
