/* Exercise fatal lwIP writes through the production callbacks. */
#define tcp_write mock_tcp_write
#define main legacy_stream_suite
#include "mock_tcp_stream.c"
#undef main
#undef tcp_write

static int fatal_write;
err_t tcp_write(struct tcp_pcb *pcb, const void *data, uint16_t length,
                uint8_t flags)
{
    return fatal_write ? ERR_VAL : mock_tcp_write(pcb, data, length, flags);
}

int main(int argc, char **argv)
{
    uint8_t hello[64];
    struct tcp_pcb *pcb;
    err_t result;
    CHECK(argc == 2);
    waveform_tcp_server_attach_transaction_manager(NULL);
    waveform_tcp_server_attach_waveform_manager(NULL);
    CHECK(waveform_tcp_server_server_init() == 0);
    connect_client();
    waveform_protocol_build_header(hello, 32, DPD_MSG_HELLO, 1, 1, 0, 0, 0);
    pcb = client;
    if (!strcmp(argv[1], "receive")) {
        struct pbuf *p = part(hello, 32);
        fatal_write = 1;
        result = pcb->recv(pcb->arg, pcb, p, ERR_OK);
    } else if (!strcmp(argv[1], "sent_pending")) {
        uint16_t pending;
        memcpy(hello + 32, hello, 32);
        receive(hello, sizeof(hello), 1);
        CHECK(transmitted_bytes == 64);
        pending = (uint16_t)pcb->pending;
        pcb->pending = 0;
        fatal_write = 1;
        result = pcb->sent(pcb->arg, pcb, pending);
    } else if (!strcmp(argv[1], "sent_flush")) {
        const size_t length = 70000;
        uint8_t *echo = calloc(1, length + 32);
        uint16_t pending;
        CHECK(echo != NULL);
        waveform_protocol_build_header(echo, 32, DPD_MSG_ECHO, 1, 2,
            (uint32_t)length, dpd_crc32_iso_hdlc(echo + 32, length), 0);
        send_frame(echo, length + 32, 0);
        CHECK(transmitted_bytes == 65535);
        pending = (uint16_t)pcb->pending;
        pcb->pending = 0;
        fatal_write = 1;
        result = pcb->sent(pcb->arg, pcb, pending);
        free(echo);
    } else {
        CHECK(!strcmp(argv[1], "poll"));
        write_failures = 1;
        receive(hello, 32, 0);
        CHECK(!transmitted_bytes);
        fatal_write = 1;
        result = pcb->poll(pcb->arg, pcb);
    }
    CHECK(result == ERR_ABRT);
    CHECK(client == NULL && pcbs == 1 && pbufs == 0);
    fatal_write = 0;
    fresh_output();
    connect_client();
    send_frame(hello, 32, 1);
    expect_response(DPD_MSG_HELLO_ACK, 0);
    waveform_tcp_server_server_shutdown();
    CHECK(pcbs == 0 && pbufs == 0);
    printf("TCP_LIFECYCLE_PASS case=%s checks=%u hardware=NOT_RUN\n", argv[1], checks);
    return 0;
}
