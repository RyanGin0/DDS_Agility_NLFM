/*
 * lwIP RAW TCP server. Hardware work is scheduled by the attached WP7 manager;
 * a NULL manager explicitly retains the WP2 offline VALIDATED-only test mode.
 */

#include "waveform_tcp_server.h"

#include "ethernet_interface.h"
#include "waveform_protocol.h"
#include "waveform_mailbox_registers.h"
#include "lwip/err.h"
#include "lwip/pbuf.h"
#include "lwip/tcp.h"
#include "xil_printf.h"
#include "xstatus.h"

#include <string.h>

#ifndef DPD_TCP_BUILD_ID
#define DPD_TCP_BUILD_ID             0x20261001U
#endif
#define DPD_TCP_CAPABILITY           0x00000007U
#define DPD_TCP_SMALL_PAYLOAD_BYTES         256U
#define DPD_TCP_WRITE_CHUNK_BYTES         16384U
#define DPD_TRANSACTION_HISTORY_DEPTH        128U
#define DPD_ERROR_OFFSET_UNKNOWN     0xFFFFFFFFU

typedef struct {
    uint8_t active;
    uint8_t header[DPD_COMMON_HEADER_BYTES];
    uint8_t small_payload[DPD_TCP_SMALL_PAYLOAD_BYTES];
    const uint8_t *payload;
    uint32_t payload_bytes;
    uint32_t total_bytes;
    uint32_t queued_bytes;
    uint32_t acknowledged_bytes;
    uint32_t started_ms;
} dpd_tx_state_t;

typedef struct {
    uint32_t transaction_id;
    uint32_t header_crc;
    uint32_t payload_crc;
    uint8_t valid;
} correction_transaction_record_t;

typedef struct {
    struct tcp_pcb *listener;
    struct tcp_pcb *client;
    uint8_t rx_header[DPD_PLAN_HEADER_BYTES];
    uint32_t rx_header_bytes;
    uint32_t rx_expected_header_bytes;
    uint32_t rx_payload_bytes;
    uint32_t rx_expected_payload_bytes;
    uint32_t rx_started_ms;
    uint8_t rx_payload[DPD_MAX_PLAN_PAYLOAD_BYTES] __attribute__((aligned(64)));
    uint8_t pending_rx[DPD_MAX_PLAN_FRAME_BYTES] __attribute__((aligned(64)));
    uint32_t pending_rx_bytes;
    dpd_tx_state_t tx;
    uint32_t connection_count;
    uint32_t valid_frame_count;
    uint32_t error_frame_count;
    correction_transaction_record_t update_history[DPD_TRANSACTION_HISTORY_DEPTH];
    uint32_t update_history_next;
    int awaiting_apply;
    uint32_t waveform_wait_operation,waveform_wait_transaction,waveform_wait_started;
} waveform_tcp_server_state_t;

static waveform_tcp_server_state_t server;
static correction_transaction_t *transaction_manager;
static waveform_runtime_t *waveform_manager;
static int (*nyquist_setter)(uint32_t,uint32_t);
void waveform_tcp_server_attach_nyquist_setter(int (*setter)(uint32_t,uint32_t)) { nyquist_setter=setter; }
void waveform_tcp_server_attach_waveform_manager(waveform_runtime_t *manager) { waveform_manager=manager; }

void waveform_tcp_server_attach_transaction_manager(correction_transaction_t *manager)
{ transaction_manager = manager; }
static const uint8_t protocol_magic[4] = {0x44U, 0x50U, 0x44U, 0x31U};

static void reset_receiver(void)
{
    server.rx_header_bytes = 0U;
    server.rx_expected_header_bytes = 0U;
    server.rx_payload_bytes = 0U;
    server.rx_expected_payload_bytes = 0U;
    server.rx_started_ms = 0U;
}

static void detach_client(void)
{
    if (transaction_manager) correction_transaction_disconnect(transaction_manager);
    server.awaiting_apply = 0;
    server.client = NULL;
    memset(&server.tx, 0, sizeof(server.tx));
    server.pending_rx_bytes = 0U;
    reset_receiver();
}

static void abort_client(void)
{
    struct tcp_pcb *pcb = server.client;
    if (transaction_manager) correction_transaction_disconnect(transaction_manager);
    server.awaiting_apply = 0;
    if (pcb != NULL) {
        tcp_arg(pcb, NULL);
        tcp_recv(pcb, NULL);
        tcp_sent(pcb, NULL);
        tcp_poll(pcb, NULL, 0U);
        tcp_err(pcb, NULL);
        server.client = NULL;
        tcp_abort(pcb);
    }
    memset(&server.tx, 0, sizeof(server.tx));
    server.pending_rx_bytes = 0U;
    reset_receiver();
}

static void flush_transmit(void)
{
    struct tcp_pcb *pcb = server.client;
    dpd_tx_state_t *tx = &server.tx;

    if ((pcb == NULL) || (tx->active == 0U)) {
        return;
    }
    while (tx->queued_bytes < tx->total_bytes) {
        const uint8_t *source;
        uint32_t segment_remaining;
        uint32_t chunk;
        uint16_t send_buffer = tcp_sndbuf(pcb);
        uint8_t flags = TCP_WRITE_FLAG_COPY;
        err_t error;

        if (send_buffer == 0U) {
            break;
        }
        if (tx->queued_bytes < DPD_COMMON_HEADER_BYTES) {
            source = &tx->header[tx->queued_bytes];
            segment_remaining = DPD_COMMON_HEADER_BYTES - tx->queued_bytes;
        } else {
            uint32_t payload_offset = tx->queued_bytes - DPD_COMMON_HEADER_BYTES;
            source = &tx->payload[payload_offset];
            segment_remaining = tx->payload_bytes - payload_offset;
        }
        chunk = segment_remaining;
        if (chunk > send_buffer) {
            chunk = send_buffer;
        }
        if (chunk > DPD_TCP_WRITE_CHUNK_BYTES) {
            chunk = DPD_TCP_WRITE_CHUNK_BYTES;
        }
        if ((tx->queued_bytes + chunk) < tx->total_bytes) {
            flags |= TCP_WRITE_FLAG_MORE;
        }
        error = tcp_write(pcb, source, (uint16_t)chunk, flags);
        if (error == ERR_MEM) {
            break;
        }
        if (error != ERR_OK) {
            xil_printf("[TCP] tcp_write error=%d\r\n", error);
            abort_client();
            return;
        }
        tx->queued_bytes += chunk;
    }
    if (server.client != NULL) {
        (void)tcp_output(server.client);
    }
}

static int start_response(uint8_t type, uint32_t transaction_id,
                          dpd_status_t status, const uint8_t *payload,
                          uint32_t payload_bytes, int payload_is_receive_buffer)
{
    uint32_t payload_crc;
    dpd_tx_state_t *tx = &server.tx;

    if ((server.client == NULL) || (tx->active != 0U) ||
        ((payload_bytes != 0U) && (payload == NULL))) {
        return XST_FAILURE;
    }
    payload_crc = payload_bytes == 0U ? 0U :
                  dpd_crc32_iso_hdlc(payload, payload_bytes);
    memset(tx, 0, sizeof(*tx));
    if (payload_bytes != 0U) {
        if (payload_is_receive_buffer != 0) {
            tx->payload = payload;
        } else {
            if (payload_bytes > sizeof(tx->small_payload)) {
                return XST_FAILURE;
            }
            memcpy(tx->small_payload, payload, payload_bytes);
            tx->payload = tx->small_payload;
        }
    } else {
        tx->payload = tx->small_payload;
    }
    tx->payload_bytes = payload_bytes;
    tx->total_bytes = DPD_COMMON_HEADER_BYTES + payload_bytes;
    tx->started_ms = ethernet_interface_now_ms();
    tx->active = 1U;
    waveform_protocol_build_header(tx->header, DPD_COMMON_HEADER_BYTES, type, 0U,
                              transaction_id, payload_bytes, payload_crc,
                              (uint32_t)status);
    if (server.rx_header_bytes >= 6U && server.rx_header[5] == 1U) {
        tx->header[5] = 1U;
        dpd_put_le32(tx->header + 24, waveform_protocol_header_crc(tx->header, DPD_COMMON_HEADER_BYTES));
    }
    flush_transmit();
    return XST_SUCCESS;
}

static int start_nack(uint32_t transaction_id, const dpd_error_detail_t *detail)
{
    uint8_t payload[16];
    dpd_error_detail_t fallback;
    const dpd_error_detail_t *selected = detail;

    if (selected == NULL) {
        fallback.code = DPD_STATUS_INTERNAL;
        fallback.offset = DPD_ERROR_OFFSET_UNKNOWN;
        fallback.expected = 0U;
        fallback.observed = 0U;
        selected = &fallback;
    }
    dpd_put_le32(&payload[0], (uint32_t)selected->code);
    dpd_put_le32(&payload[4], selected->offset);
    dpd_put_le32(&payload[8], selected->expected);
    dpd_put_le32(&payload[12], selected->observed);
    ++server.error_frame_count;
    xil_printf("[TCP] NACK tx=%lu code=%lu(%s) offset=%lu expected=%lu observed=%lu\r\n",
               (unsigned long)transaction_id, (unsigned long)selected->code,
               waveform_protocol_status_name(selected->code),
               (unsigned long)selected->offset,
               (unsigned long)selected->expected,
               (unsigned long)selected->observed);
    return start_response((uint8_t)DPD_MSG_NACK, transaction_id,
                          selected->code, payload, sizeof(payload), 0);
}

static correction_transaction_record_t *find_update_record(uint32_t transaction_id)
{
    uint32_t index;
    for (index = 0U; index < DPD_TRANSACTION_HISTORY_DEPTH; ++index) {
        correction_transaction_record_t *record = &server.update_history[index];
        if ((record->valid != 0U) &&
            (record->transaction_id == transaction_id)) {
            return record;
        }
    }
    return NULL;
}

static void remember_update(const dpd_frame_info_t *frame)
{
    correction_transaction_record_t *record =
        &server.update_history[server.update_history_next];
    record->transaction_id = frame->transaction_id;
    record->header_crc = frame->header_crc32;
    record->payload_crc = frame->payload_crc32;
    record->valid = 1U;
    server.update_history_next =
        (server.update_history_next + 1U) % DPD_TRANSACTION_HISTORY_DEPTH;
}

static int cw_api_active,cw_api_loaded;
static int complete_frame(void)
{
    dpd_frame_info_t frame;
    dpd_error_detail_t detail;
    dpd_status_t status;
    uint32_t elapsed_ms = ethernet_interface_now_ms() - server.rx_started_ms;
    uint8_t response[DPD_TCP_SMALL_PAYLOAD_BYTES];

    memset(&frame, 0, sizeof(frame));
    status = waveform_protocol_validate_frame(
        server.rx_header, server.rx_expected_header_bytes,
        server.rx_payload, server.rx_expected_payload_bytes, &frame, &detail);
    if (status != DPD_STATUS_OK) {
        return start_nack(frame.transaction_id, &detail);
    }
    ++server.valid_frame_count;
    xil_printf("[TCP] RX tx=%lu type=0x%02x payload=%lu crc=0x%08lx ms=%lu\r\n",
               (unsigned long)frame.transaction_id, frame.message_type,
               (unsigned long)frame.payload_bytes,
               (unsigned long)frame.payload_crc32, (unsigned long)elapsed_ms);

    if(frame.message_type==DPD_MSG_CW_SEQUENCE){
        uint32_t command[32],reply[64],i;
        if(!waveform_manager || !waveform_manager->hal.cw_command || waveform_manager->resolving || !waveform_manager->ready){
            detail.code=DPD_STATUS_SERVER_BUSY;return start_nack(frame.transaction_id,&detail);}
        if(frame.payload_bytes!=136 || dpd_get_le32(server.rx_payload)!=DPD_CWQ2_CAPABILITY){
            detail.code=DPD_STATUS_BAD_LUT_LAYOUT;return start_nack(frame.transaction_id,&detail);}
        if(dpd_get_le32(server.rx_payload+4)!=waveform_manager->boot_epoch && !(dpd_get_le32(server.rx_payload+4)==0 && dpd_get_le32(server.rx_payload+8)==9)){
            detail.code=DPD_STATUS_EPOCH_MISMATCH;return start_nack(frame.transaction_id,&detail);}
        for(i=0;i<32;i++)command[i]=dpd_get_le32(server.rx_payload+8+4*i);
        if(command[0]>=33 && command[0]<=37 && !cw_api_loaded){
            detail.code=DPD_STATUS_NOT_SEALED;return start_nack(frame.transaction_id,&detail);}
        if(command[0]!=9 && command[0]!=1 && !waveform_manager->ready){
            detail.code=DPD_STATUS_HW_REJECTED;return start_nack(frame.transaction_id,&detail);}
        status=waveform_manager->hal.cw_command(waveform_manager->hal.context,command,reply);
        if(status){detail.code=status;return start_nack(frame.transaction_id,&detail);}
        if(command[0]==2 || command[0]==32){cw_api_active=1;cw_api_loaded=command[0]==32;
            waveform_manager->active_generation=0;waveform_manager->sealed=0;waveform_manager->dirty=1;waveform_manager->run_state=WAVEFORM_RUN_IDLE;}
        if(command[0]==2 || command[0]==32 || command[0]==1 || command[0]==37){
            /* CW owns a separate trigger counter. Never interpret its edges
             * as completion of an earlier LAB ARM after ownership changes. */
            waveform_manager->armed_operation=0;waveform_manager->armed_target=0;waveform_manager->armed_generation=0;
        }
        if(command[0]==36)cw_api_active=1;
        if(command[0]==1 || command[0]==37)waveform_manager->run_state=WAVEFORM_RUN_IDLE;
        if(command[0]==1 || command[0]==37)cw_api_active=0;
        reply[45]=waveform_manager->boot_epoch;
        for(i=0;i<64;i++)dpd_put_le32(response+4*i,reply[i]);
        return start_response(DPD_MSG_CW_SEQUENCE_ACK,frame.transaction_id,DPD_STATUS_OK,response,256,0);
    }
    if(cw_api_active && frame.message_type!=DPD_MSG_PLAN_STOP && frame.message_type>=DPD_MSG_PLAN_VALIDATE && frame.message_type<=DPD_MSG_PLAN_DISARM){
        detail.code=DPD_STATUS_MODE_SWITCH_REQUIRES_RELOAD;return start_nack(frame.transaction_id,&detail);
    }
    if (frame.message_type >= DPD_MSG_PLAN_VALIDATE && frame.message_type <= DPD_MSG_PLAN_DISARM) {
        uint8_t response_type; uint32_t response_length, previous_operation;
        if (!waveform_manager) { detail.code=DPD_STATUS_UNSUPPORTED_MESSAGE; detail.offset=6U; detail.expected=0; detail.observed=frame.message_type; return start_nack(frame.transaction_id,&detail); }
        if (transaction_manager && (transaction_manager->stage != DPD_TX_IDLE || transaction_manager->submitted) && frame.message_type != DPD_MSG_PLAN_STATUS && frame.message_type != DPD_MSG_PLAN_VALIDATE) {
            detail.code=DPD_STATUS_SERVER_BUSY;detail.offset=6U;detail.expected=0;detail.observed=frame.message_type;return start_nack(frame.transaction_id,&detail);
        }
        if (transaction_manager && transaction_manager->nyquist_fault && frame.message_type != DPD_MSG_PLAN_STATUS && frame.message_type != DPD_MSG_PLAN_VALIDATE && frame.message_type != DPD_MSG_PLAN_STOP) {
            detail.code=DPD_STATUS_HW_REJECTED;detail.offset=6U;detail.expected=0;detail.observed=frame.message_type;return start_nack(frame.transaction_id,&detail);
        }
        previous_operation=waveform_manager->high_operation;
        status=waveform_runtime_dispatch(waveform_manager,server.rx_header,server.rx_expected_header_bytes,server.rx_payload,server.rx_expected_payload_bytes,&response_type,response,&response_length);
        /* Rejecting or replaying a LAB request does not replace the CW image.
         * A newly accepted load invalidates it even if hardware later times out. */
        if((frame.message_type==DPD_MSG_PLAN_LOAD || frame.message_type==DPD_MSG_PLAN_LOAD_APPLY) &&
           frame.operation_id>previous_operation && waveform_manager->high_operation==frame.operation_id)cw_api_loaded=0;
        /* Invalid or replayed STOP frames did not stop the current CW run.
         * Transfer ownership only when a new STOP was actually accepted. */
        if(frame.message_type==DPD_MSG_PLAN_STOP && frame.operation_id>previous_operation &&
           (status==DPD_STATUS_OK || (waveform_manager->resolving &&
            (status==DPD_STATUS_HW_TIMEOUT || status==DPD_STATUS_APPLY_TIMEOUT))))cw_api_active=0;
        if(waveform_manager->hal.poll&&waveform_manager->hal.completion&&waveform_manager->resolving&&(status==DPD_STATUS_HW_TIMEOUT||status==DPD_STATUS_APPLY_TIMEOUT)){
            server.awaiting_apply=2;server.waveform_wait_operation=frame.operation_id;
            server.waveform_wait_transaction=frame.transaction_id;server.waveform_wait_started=ethernet_interface_now_ms();return XST_SUCCESS;
        }
        if(status) { detail.code=status;detail.offset=DPD_ERROR_OFFSET_UNKNOWN;detail.expected=0;detail.observed=frame.operation_id;return start_nack(frame.transaction_id,&detail); }
        return start_response(response_type,frame.transaction_id,status,response,response_length,0);
    }
    switch (frame.message_type) {
    case DPD_MSG_HELLO: {
        uint32_t caps[4],hello_bytes=32U;
        dpd_put_le32(&response[0], 0x00010000U);
        dpd_put_le32(&response[4], DPD_TCP_CAPABILITY | (waveform_manager ? 16U : 0U) | (waveform_manager && waveform_manager->ready && waveform_manager->hal.switch_profile && waveform_manager->hal.publish && waveform_manager->hal.load_seal && waveform_manager->hal.read_status ? 32U : 0U) | (nyquist_setter ? 8U : 0U));
        dpd_put_le32(&response[8], DPD_MAX_PAYLOAD_BYTES);
        dpd_put_le32(&response[12], DPD_MAX_LUT_ENTRIES);
        dpd_put_le32(&response[16], DPD_NETIF_GEM_INSTANCE);
        dpd_put_le32(&response[20], DPD_NETIF_PHY_ADDRESS);
        dpd_put_le32(&response[24], ethernet_interface_link_speed_mbps());
        dpd_put_le32(&response[28], DPD_TCP_BUILD_ID);
        if(waveform_manager&&waveform_manager->hal.read_capabilities&&!waveform_manager->hal.read_capabilities(waveform_manager->hal.context,caps)){
            uint32_t i;
            dpd_put_le32(&response[4],dpd_get_le32(&response[4])|0x100U);
            if(caps[0]==WAVEFORM_ABI_ID&&caps[1]==WAVEFORM_COMPACT_ABI_VERSION&&caps[2]==DPD_LAB_MAX_PROFILE_SEGMENTS&&caps[3]==DPD_LAB_MAX_SEGMENTS)
                dpd_put_le32(&response[4],dpd_get_le32(&response[4])|0x200U);
            if(caps[0]==WAVEFORM_ABI_ID&&caps[1]==WAVEFORM_NLFM_ABI_VERSION)
                dpd_put_le32(&response[4],dpd_get_le32(&response[4])|0x600U);
            for(i=0;i<4;i++)dpd_put_le32(&response[32+i*4],caps[i]);
            hello_bytes=48U;
        }
        return start_response((uint8_t)DPD_MSG_HELLO_ACK,
                              frame.transaction_id, DPD_STATUS_OK,
                              response, hello_bytes, 0);
    }

    case DPD_MSG_ECHO:
        return start_response((uint8_t)DPD_MSG_ECHO_ACK,
                              frame.transaction_id, DPD_STATUS_OK,
                              server.rx_payload, frame.payload_bytes, 1);

    case DPD_MSG_UPLOAD_TEST:
        dpd_put_le32(&response[0], frame.payload_bytes);
        dpd_put_le32(&response[4], frame.payload_crc32);
        dpd_put_le32(&response[8], elapsed_ms);
        dpd_put_le32(&response[12], frame.transaction_id);
        return start_response((uint8_t)DPD_MSG_UPLOAD_ACK,
                              frame.transaction_id, DPD_STATUS_OK,
                              response, 16U, 0);

    case DPD_MSG_NYQUIST:
        if(waveform_manager&&waveform_manager->hal.poll&&waveform_manager->hal.completion){
            uint8_t type;uint32_t length;
            status=waveform_runtime_dispatch(waveform_manager,server.rx_header,server.rx_expected_header_bytes,server.rx_payload,server.rx_expected_payload_bytes,&type,response,&length);
            if(status){detail.code=status;detail.offset=DPD_ERROR_OFFSET_UNKNOWN;detail.expected=0;detail.observed=frame.message_type;return start_nack(frame.transaction_id,&detail);}
            if(waveform_manager->ram_generation){waveform_manager->sealed=0;waveform_manager->dirty=1;}
            return start_response(type,frame.transaction_id,status,response,length,0);
        }
        if (waveform_manager && waveform_manager->ready && (waveform_manager->run_state != WAVEFORM_RUN_IDLE || waveform_manager->resolving)) {
            detail.code=DPD_STATUS_NOT_SAFE_IDLE;detail.offset=6U;detail.expected=0;detail.observed=frame.message_type;return start_nack(frame.transaction_id,&detail);
        }
        status = transaction_manager ? correction_transaction_submit_nyquist(transaction_manager,&frame,server.rx_payload,ethernet_interface_now_ms(),nyquist_setter) : DPD_STATUS_UNSUPPORTED_MESSAGE;
        if(status) {detail.code=status;detail.offset=32U;detail.expected=1U;detail.observed=0;return start_nack(frame.transaction_id,&detail);}
        if(waveform_manager && waveform_manager->ready && waveform_manager->ram_generation) {waveform_manager->sealed=0;waveform_manager->dirty=1;}
        server.awaiting_apply=1;return XST_SUCCESS;
    case DPD_MSG_UPDATE:
        if(waveform_manager&&waveform_manager->hal.poll&&waveform_manager->hal.completion){
            detail.code=DPD_STATUS_MODE_SWITCH_REQUIRES_RELOAD;detail.offset=6U;detail.expected=DPD_MSG_PLAN_LOAD_APPLY;detail.observed=frame.message_type;return start_nack(frame.transaction_id,&detail);
        }
        if(waveform_manager && waveform_manager->ready && waveform_manager->ram_generation) {
            detail.code=DPD_STATUS_MODE_SWITCH_REQUIRES_RELOAD;detail.offset=6U;detail.expected=DPD_MSG_PLAN_LOAD_APPLY;detail.observed=frame.message_type;return start_nack(frame.transaction_id,&detail);
        }
        if (transaction_manager != NULL) {
            status = correction_transaction_submit(transaction_manager, &frame,
                                            server.rx_payload, ethernet_interface_now_ms());
            if (status != DPD_STATUS_OK) {
                detail.code = status; detail.offset = 12U;
                detail.expected = 0U; detail.observed = frame.transaction_id;
                return start_nack(frame.transaction_id, &detail);
            }
            server.awaiting_apply = 1;
            return XST_SUCCESS;
        }
        {
            correction_transaction_record_t *record =
                find_update_record(frame.transaction_id);
            if ((record != NULL) &&
                ((record->header_crc != frame.header_crc32) ||
                 (record->payload_crc != frame.payload_crc32))) {
                detail.code = DPD_STATUS_DUPLICATE_CONFLICT;
                detail.offset = 12U;
                detail.expected = record->payload_crc;
                detail.observed = frame.payload_crc32;
                return start_nack(frame.transaction_id, &detail);
            }
            if (record == NULL) {
                remember_update(&frame);
            } else {
                xil_printf("[TCP] IDEMPOTENT_RETRY tx=%lu\r\n",
                           (unsigned long)frame.transaction_id);
            }
        }
        dpd_put_le32(&response[0], frame.payload_bytes);
        dpd_put_le32(&response[4], frame.payload_crc32);
        dpd_put_le32(&response[8], elapsed_ms);
        dpd_put_le32(&response[12], frame.transaction_id);
        xil_printf("[TCP] VALIDATED tx=%lu; no PL apply in WP2\r\n",
                   (unsigned long)frame.transaction_id);
        return start_response((uint8_t)DPD_MSG_VALIDATED,
                              frame.transaction_id, DPD_STATUS_OK,
                              response, 16U, 0);

    default:
        detail.code = DPD_STATUS_UNSUPPORTED_MESSAGE;
        detail.offset = 6U;
        detail.expected = 0U;
        detail.observed = frame.message_type;
        return start_nack(frame.transaction_id, &detail);
    }
}

static int validate_received_header_crc(void)
{
    uint32_t expected = dpd_get_le32(&server.rx_header[24]);
    uint32_t observed = waveform_protocol_header_crc(
        server.rx_header, server.rx_expected_header_bytes);

    if (observed != expected) {
        dpd_error_detail_t detail;
        detail.code = DPD_STATUS_HEADER_CRC;
        detail.offset = 24U;
        detail.expected = expected;
        detail.observed = observed;
        (void)start_nack(dpd_get_le32(&server.rx_header[12]), &detail);
        return XST_FAILURE;
    }
    return XST_SUCCESS;
}

/* Return the number of stream bytes consumed.  Stop as soon as one response
 * starts; later coalesced frames stay in pending_rx until that response is
 * acknowledged, preserving the protocol's stop-and-wait response ordering. */
static uint32_t consume_bytes(const uint8_t *bytes, uint32_t length)
{
    const uint8_t *const start = bytes;
    while (length != 0U) {
        uint32_t chunk;

        if (server.tx.active != 0U || server.awaiting_apply) {
            break;
        }
        if (server.rx_header_bytes < 4U) {
            uint8_t value = *bytes++;
            --length;
            if (value == protocol_magic[server.rx_header_bytes]) {
                server.rx_header[server.rx_header_bytes++] = value;
                if (server.rx_header_bytes == 1U) {
                    server.rx_started_ms = ethernet_interface_now_ms();
                }
            } else if (value == protocol_magic[0]) {
                server.rx_header[0] = value;
                server.rx_header_bytes = 1U;
                server.rx_started_ms = ethernet_interface_now_ms();
            } else {
                server.rx_header_bytes = 0U;
            }
            continue;
        }

        if (server.rx_header_bytes < DPD_COMMON_HEADER_BYTES) {
            chunk = DPD_COMMON_HEADER_BYTES - server.rx_header_bytes;
            if (chunk > length) {
                chunk = length;
            }
            memcpy(&server.rx_header[server.rx_header_bytes], bytes, chunk);
            server.rx_header_bytes += chunk;
            bytes += chunk;
            length -= chunk;
            if (server.rx_header_bytes == DPD_COMMON_HEADER_BYTES) {
                dpd_frame_info_t frame;
                dpd_error_detail_t detail;
                dpd_status_t status = waveform_protocol_peek_header(
                    server.rx_header, DPD_COMMON_HEADER_BYTES, &frame, &detail);
                if (status != DPD_STATUS_OK) {
                    (void)start_nack(frame.transaction_id, &detail);
                    break;
                }
                /* V1 dispatch is opt-in; NULL retains the legacy guard. */
                if (frame.header_bytes > sizeof(server.rx_header) ||
                    (frame.header_bytes == DPD_PLAN_HEADER_BYTES && !waveform_manager)) {
                    detail.code = DPD_STATUS_UNSUPPORTED_MESSAGE;
                    detail.offset = 6U;
                    detail.expected = DPD_MSG_UPDATE;
                    detail.observed = frame.message_type;
                    (void)start_nack(frame.transaction_id, &detail);
                    break;
                }
                server.rx_expected_header_bytes = frame.header_bytes;
                server.rx_expected_payload_bytes = frame.payload_bytes;
                if (server.rx_expected_header_bytes ==
                    DPD_COMMON_HEADER_BYTES) {
                    if (validate_received_header_crc() != XST_SUCCESS) {
                        break;
                    }
                    if (server.rx_expected_payload_bytes == 0U) {
                        (void)complete_frame();
                        break;
                    }
                }
            }
            continue;
        }

        if (server.rx_header_bytes < server.rx_expected_header_bytes) {
            chunk = server.rx_expected_header_bytes - server.rx_header_bytes;
            if (chunk > length) {
                chunk = length;
            }
            memcpy(&server.rx_header[server.rx_header_bytes], bytes, chunk);
            server.rx_header_bytes += chunk;
            bytes += chunk;
            length -= chunk;
            if ((server.rx_header_bytes == server.rx_expected_header_bytes) &&
                (validate_received_header_crc() != XST_SUCCESS)) {
                break;
            }
            if ((server.rx_header_bytes == server.rx_expected_header_bytes) &&
                (server.rx_expected_payload_bytes == 0U)) {
                (void)complete_frame();
                break;
            }
            continue;
        }

        chunk = server.rx_expected_payload_bytes - server.rx_payload_bytes;
        if (chunk > length) {
            chunk = length;
        }
        memcpy(&server.rx_payload[server.rx_payload_bytes], bytes, chunk);
        server.rx_payload_bytes += chunk;
        bytes += chunk;
        length -= chunk;
        if (server.rx_payload_bytes == server.rx_expected_payload_bytes) {
            (void)complete_frame();
            break;
        }
    }
    return (uint32_t)(bytes - start);
}

static void process_pending_stream(void)
{
    while ((server.client != NULL) && (server.tx.active == 0U) && !server.awaiting_apply &&
           (server.pending_rx_bytes != 0U)) {
        uint32_t consumed = consume_bytes(server.pending_rx,
                                          server.pending_rx_bytes);
        uint32_t remaining;
        /* A fatal tcp_write can abort the client inside consume_bytes and
         * clear pending_rx_bytes. Do not subtract from that reset count. */
        if (server.client == NULL) {
            return;
        }
        if (consumed == 0U) {
            break;
        }
        remaining = server.pending_rx_bytes - consumed;
        if (remaining != 0U) {
            memmove(server.pending_rx, &server.pending_rx[consumed], remaining);
        }
        server.pending_rx_bytes = remaining;
    }
}

static err_t receive_callback(void *argument, struct tcp_pcb *pcb,
                              struct pbuf *pbuf, err_t error)
{
    struct pbuf *part;
    uint16_t total;
    (void)argument;

    if (pbuf == NULL) {
        xil_printf("[TCP] client closed\r\n");
        tcp_recv(pcb, NULL);
        tcp_sent(pcb, NULL);
        tcp_poll(pcb, NULL, 0U);
        tcp_err(pcb, NULL);
        (void)tcp_close(pcb);
        detach_client();
        return ERR_OK;
    }
    if (error != ERR_OK) {
        pbuf_free(pbuf);
        abort_client();
        return ERR_ABRT;
    }
    if ((uint32_t)pbuf->tot_len >
        (DPD_MAX_PLAN_FRAME_BYTES - server.pending_rx_bytes)) {
        /* Do not acknowledge or free this pbuf.  lwIP will retry after the
         * current response drains and pending_rx has capacity again. */
        return ERR_MEM;
    }

    total = pbuf->tot_len;
    for (part = pbuf; part != NULL; part = part->next) {
        memcpy(&server.pending_rx[server.pending_rx_bytes], part->payload,
               part->len);
        server.pending_rx_bytes += part->len;
    }
    tcp_recved(pcb, total);
    pbuf_free(pbuf);
    process_pending_stream();
    /* lwIP must not touch a PCB that this callback has aborted. */
    return server.client == pcb ? ERR_OK : ERR_ABRT;
}

static err_t sent_callback(void *argument, struct tcp_pcb *pcb, uint16_t length)
{
    (void)argument;
    server.tx.acknowledged_bytes += length;
    if (server.tx.acknowledged_bytes >= server.tx.total_bytes) {
        memset(&server.tx, 0, sizeof(server.tx));
        reset_receiver();
        process_pending_stream();
    } else {
        flush_transmit();
    }
    return server.client == pcb ? ERR_OK : ERR_ABRT;
}

static void error_callback(void *argument, err_t error)
{
    (void)argument;
    xil_printf("[TCP] client error=%d\r\n", error);
    detach_client();
}

static err_t poll_callback(void *argument, struct tcp_pcb *pcb)
{
    (void)argument;
    waveform_tcp_server_server_poll();
    return server.client == pcb ? ERR_OK : ERR_ABRT;
}

static err_t accept_callback(void *argument, struct tcp_pcb *pcb, err_t error)
{
    (void)argument;
    if ((error != ERR_OK) || (pcb == NULL)) {
        return ERR_VAL;
    }
    if (server.client != NULL) {
        tcp_abort(pcb);
        return ERR_ABRT;
    }
    server.client = pcb;
    ++server.connection_count;
    server.pending_rx_bytes = 0U;
    reset_receiver();
    memset(&server.tx, 0, sizeof(server.tx));
    tcp_arg(pcb, &server);
    tcp_recv(pcb, receive_callback);
    tcp_sent(pcb, sent_callback);
    tcp_err(pcb, error_callback);
    tcp_poll(pcb, poll_callback, 2U);
    tcp_nagle_disable(pcb);
    xil_printf("[TCP] client connected count=%lu\r\n",
               (unsigned long)server.connection_count);
    return ERR_OK;
}

static int protocol_power_on_self_test(void)
{
    static const uint8_t check_bytes[] = "123456789";
    uint8_t header[DPD_COMMON_HEADER_BYTES];
    dpd_frame_info_t frame;
    dpd_error_detail_t detail;

    if (dpd_crc32_iso_hdlc(check_bytes, sizeof(check_bytes) - 1U) !=
        0xCBF43926U) {
        return XST_FAILURE;
    }
    waveform_protocol_build_header(header, DPD_COMMON_HEADER_BYTES,
                              (uint8_t)DPD_MSG_HELLO,
                              DPD_FLAG_ACK_REQUIRED, 1U, 0U, 0U, 0U);
    return waveform_protocol_validate_frame(header, sizeof(header), NULL, 0U,
                                       &frame, &detail) == DPD_STATUS_OK ?
           XST_SUCCESS : XST_FAILURE;
}

int waveform_tcp_server_server_init(void)
{
    struct tcp_pcb *pcb;
    err_t error;

    memset(&server, 0, sizeof(server));
    if (protocol_power_on_self_test() != XST_SUCCESS) {
        xil_printf("[TCP] PROTOCOL_SELF_TEST=FAIL\r\n");
        return XST_FAILURE;
    }
    xil_printf("[TCP] PROTOCOL_SELF_TEST=PASS crc=CBF43926\r\n");
    pcb = tcp_new_ip_type(IPADDR_TYPE_ANY);
    if (pcb == NULL) {
        return XST_FAILURE;
    }
    error = tcp_bind(pcb, IP_ANY_TYPE, DPD_TCP_SERVER_PORT);
    if (error != ERR_OK) {
        tcp_abort(pcb);
        return XST_FAILURE;
    }
    server.listener = tcp_listen_with_backlog(pcb, 1U);
    if (server.listener == NULL) {
        tcp_abort(pcb);
        return XST_FAILURE;
    }
    tcp_arg(server.listener, &server);
    tcp_accept(server.listener, accept_callback);
    xil_printf("[TCP] listening port=%u max_payload=%lu mode=%s build_id=0x%08lx\r\n",
               DPD_TCP_SERVER_PORT, (unsigned long)DPD_MAX_PAYLOAD_BYTES,
               transaction_manager ? "WP7_HARDWARE_APPLY" : "WP2_VALIDATE_ONLY",
               (unsigned long)DPD_TCP_BUILD_ID);
    return XST_SUCCESS;
}

void waveform_tcp_server_server_poll(void)
{
    uint32_t now = ethernet_interface_now_ms();
    if(waveform_manager && !cw_api_active){
        waveform_runtime_poll(waveform_manager);
        if(server.client&&server.awaiting_apply==2){
            uint8_t response[32],type;dpd_status_t status=waveform_runtime_operation(waveform_manager,server.waveform_wait_operation,&type,response);
            int pending=status==DPD_STATUS_HW_TIMEOUT||status==DPD_STATUS_APPLY_TIMEOUT;
            if(!pending||(now-server.waveform_wait_started)>=DPD_TRANSACTION_TIMEOUT_MS){
                server.awaiting_apply=0;
                if(!status)(void)start_response(type,server.waveform_wait_transaction,status,response,sizeof(response),0);
                else {dpd_error_detail_t detail={status,DPD_ERROR_OFFSET_UNKNOWN,0,server.waveform_wait_operation};(void)start_nack(server.waveform_wait_transaction,&detail);}
            }
        }
    }
    if (transaction_manager != NULL) {
        correction_transaction_result_t result;
        correction_transaction_tick(transaction_manager, now);
        if (correction_transaction_result(transaction_manager, &result)) {
            if (server.client && server.awaiting_apply==1) {
                uint8_t response[16];
                server.awaiting_apply = 0;
                if (result.status == DPD_STATUS_OK) {
                    if(result.message_type == DPD_MSG_NYQUIST) {
                        dpd_put_le32(response,result.nyquist[0]);dpd_put_le32(response+4,result.nyquist[1]);
                        dpd_put_le32(response+8,result.elapsed_ms);dpd_put_le32(response+12,1U);
                        (void)start_response(DPD_MSG_NYQUIST_ACK,result.transaction_id,DPD_STATUS_OK,response,sizeof(response),0);
                    } else {
                    dpd_put_le32(response, result.payload_bytes);
                    dpd_put_le32(response + 4, result.payload_crc);
                    dpd_put_le32(response + 8, result.elapsed_ms);
                    dpd_put_le32(response + 12, result.transaction_id);
                    xil_printf("[TCP] APPLIED tx=%lu count=%lu generation=%lu ms=%lu\r\n",
                        (unsigned long)result.transaction_id, (unsigned long)result.apply_count,
                        (unsigned long)result.generation, (unsigned long)result.elapsed_ms);
                    (void)start_response(DPD_MSG_APPLIED, result.transaction_id,
                        DPD_STATUS_OK, response, sizeof(response), 0);
                    }
                } else {
                    dpd_error_detail_t detail = {result.status, DPD_ERROR_OFFSET_UNKNOWN, 0, 0};
                    (void)start_nack(result.transaction_id, &detail);
                }
            }
        }
    }
    if (server.client == NULL) {
        return;
    }
    now = ethernet_interface_now_ms();
    if (server.tx.active != 0U) {
        flush_transmit();
        if ((now - server.tx.started_ms) > DPD_RESPONSE_TIMEOUT_MS) {
            xil_printf("[TCP] response timeout; abort client\r\n");
            abort_client();
        }
    } else if (!server.awaiting_apply && (server.rx_header_bytes != 0U) &&
               ((now - server.rx_started_ms) > DPD_FRAME_TIMEOUT_MS)) {
        dpd_error_detail_t detail;
        detail.code = DPD_STATUS_FRAME_TIMEOUT;
        detail.offset = server.rx_header_bytes;
        detail.expected = server.rx_expected_header_bytes +
                          server.rx_expected_payload_bytes;
        detail.observed = server.rx_header_bytes + server.rx_payload_bytes;
        (void)start_nack(server.rx_header_bytes >= 16U ?
                         dpd_get_le32(&server.rx_header[12]) : 0U, &detail);
    }
}

void waveform_tcp_server_server_shutdown(void)
{
    abort_client();
    if (server.listener != NULL) {
        tcp_arg(server.listener, NULL);
        tcp_accept(server.listener, NULL);
        (void)tcp_close(server.listener);
        server.listener = NULL;
    }
}

uint32_t waveform_tcp_server_connection_count(void)
{
    return server.connection_count;
}

uint32_t waveform_tcp_server_valid_frame_count(void)
{
    return server.valid_frame_count;
}

uint32_t waveform_tcp_server_error_frame_count(void)
{
    return server.error_frame_count;
}

