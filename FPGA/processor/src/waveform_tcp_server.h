#ifndef WAVEFORM_TCP_SERVER_H
#define WAVEFORM_TCP_SERVER_H

#include <stdint.h>
#include "correction_transaction.h"
#include "waveform_runtime.h"

#ifdef __cplusplus
extern "C" {
#endif

#define DPD_TCP_SERVER_PORT 5001U

int waveform_tcp_server_server_init(void);
/* Attach before init. NULL explicitly selects the legacy parser test mode. */
void waveform_tcp_server_attach_transaction_manager(correction_transaction_t *manager);
void waveform_tcp_server_attach_waveform_manager(waveform_runtime_t *manager);
void waveform_tcp_server_attach_nyquist_setter(int (*setter)(uint32_t,uint32_t));
void waveform_tcp_server_server_poll(void);
void waveform_tcp_server_server_shutdown(void);
uint32_t waveform_tcp_server_connection_count(void);
uint32_t waveform_tcp_server_valid_frame_count(void);
uint32_t waveform_tcp_server_error_frame_count(void);

#ifdef __cplusplus
}
#endif

#endif
