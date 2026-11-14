/* Host callback harness for the actual production waveform_tcp_server.c. No PL model,
 * no APPLIED claims, no real sockets. Compile via run_offline_tests.ps1. */
#include "waveform_protocol.h"
#include "waveform_tcp_server.h"
#include "lwip/tcp.h"
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static struct tcp_pcb *listener, *client, *deferred_close;
static unsigned pcbs, pbufs, checks, write_failures, close_failures, uart_lines;
static uint32_t now_ms = 100, random_state = 0x71a5cafe;
static unsigned char transmitted[DPD_MAX_FRAME_BYTES * 2];
static size_t transmitted_bytes;
#define CHECK(x)                                                               \
  do {                                                                         \
    ++checks;                                                                  \
    if (!(x)) {                                                                \
      fprintf(stderr, "FAIL line=%d: %s\n", __LINE__, #x);                     \
      exit(1);                                                                 \
    }                                                                          \
  } while (0)
uint32_t ethernet_interface_now_ms(void) { return now_ms; }
uint32_t ethernet_interface_link_speed_mbps(void) { return 1000; }
int xil_printf(const char *format, ...) {
  (void)format;
  ++uart_lines;
  return 0;
}
struct tcp_pcb *tcp_new_ip_type(int type) {
  struct tcp_pcb *p;
  (void)type;
  p = calloc(1, sizeof(*p));
  CHECK(p != NULL);
  ++pcbs;
  return p;
}
err_t tcp_bind(struct tcp_pcb *p, const void *a, uint16_t port) {
  (void)p;
  (void)a;
  CHECK(port == 5001);
  return ERR_OK;
}
struct tcp_pcb *tcp_listen_with_backlog(struct tcp_pcb *p, int n) {
  CHECK(n == 1);
  listener = p;
  return p;
}
void tcp_abort(struct tcp_pcb *p) {
  CHECK(pcbs > 0);
  if (client == p)
    client = NULL;
  if (listener == p)
    listener = NULL;
  --pcbs;
  free(p);
}
err_t tcp_close(struct tcp_pcb *p) {
  if (close_failures) {
    --close_failures;
    /* AMD 2025.2 lwIP 2.2.0 tcp_close_shutdown_fin() sets TF_CLOSEPEND
     * and returns ERR_OK (also true of the earlier lwIP 2.1.1 BSP).
     * The caller must drop its handle; the TCP timer owns eventual disposal. */
    CHECK(deferred_close == NULL);
    deferred_close = p;
    if (client == p)
      client = NULL;
    return ERR_OK;
  }
  tcp_abort(p);
  return ERR_OK;
}
uint16_t tcp_sndbuf(struct tcp_pcb *p) {
  return (uint16_t)(65535 - p->pending);
}
err_t tcp_write(struct tcp_pcb *p, const void *data, uint16_t len,
                uint8_t flags) {
  if (write_failures) {
    --write_failures;
    return ERR_MEM;
  }
  CHECK(flags & TCP_WRITE_FLAG_COPY);
  CHECK(p->pending + len <= 65535);
  CHECK(transmitted_bytes + len <= sizeof(transmitted));
  memcpy(transmitted + transmitted_bytes, data, len);
  transmitted_bytes += len;
  p->pending += len;
  return ERR_OK;
}
err_t tcp_output(struct tcp_pcb *p) {
  (void)p;
  return ERR_OK;
}
void tcp_recved(struct tcp_pcb *p, uint16_t len) {
  (void)p;
  (void)len;
}
uint8_t pbuf_free(struct pbuf *p) {
  uint8_t total = 0;
  while (p) {
    struct pbuf *next = p->next;
    unsigned char *b = p->payload;
    CHECK(b[p->len] == 0xA5 && b[p->len + 1] == 0x5A);
    free(p->payload);
    free(p);
    CHECK(pbufs > 0);
    --pbufs;
    ++total;
    p = next;
  }
  return total;
}
static uint32_t random_u32(void) {
  random_state = random_state * 1664525U + 1013904223U;
  return random_state;
}
static struct pbuf *part(const unsigned char *bytes, unsigned n) {
  struct pbuf *p = calloc(1, sizeof(*p));
  CHECK(p != NULL);
  p->payload = malloc(n + 2);
  CHECK(p->payload != NULL);
  memcpy(p->payload, bytes, n);
  ((unsigned char *)p->payload)[n] = 0xA5;
  ((unsigned char *)p->payload)[n + 1] = 0x5A;
  p->len = p->tot_len = (uint16_t)n;
  ++pbufs;
  return p;
}
static void connect_client(void) {
  CHECK(listener && listener->accept && !client);
  client = tcp_new_ip_type(0);
  CHECK(listener->accept(listener->arg, client, ERR_OK) == ERR_OK);
  CHECK(client->recv != NULL);
}
static void close_client(void) {
  struct tcp_pcb *p = client;
  CHECK(p != NULL);
  CHECK(p->recv(p->arg, p, NULL, ERR_OK) == ERR_OK);
  CHECK(client == NULL);
}
static void acknowledge(void) {
  unsigned guard = 0;
  while (client && client->pending) {
    struct tcp_pcb *p = client;
    uint16_t n = (uint16_t)p->pending;
    CHECK(++guard < 1000);
    p->pending = 0;
    CHECK(p->sent(p->arg, p, n) == ERR_OK);
  }
  CHECK(pbufs == 0);
}
static void receive(const unsigned char *bytes, unsigned n, int chain) {
  struct pbuf *p;
  CHECK(client && n <= 65535);
  if (chain && n > 1) {
    unsigned a = n / 2;
    p = part(bytes, a);
    p->next = part(bytes + a, n - a);
    p->tot_len = (uint16_t)n;
  } else
    p = part(bytes, n);
  CHECK(client->recv(client->arg, client, p, ERR_OK) == ERR_OK);
  CHECK(pbufs == 0);
}
static void send_frame(const unsigned char *bytes, size_t n, int single) {
  size_t at = 0;
  while (at < n) {
    unsigned chunk = single ? 1 : 1 + random_u32() % 1460;
    if (chunk > n - at) {
      chunk = (unsigned)(n - at);
    }
    receive(bytes + at, chunk, (at & 1) != 0);
    at += chunk;
  }
}
static unsigned char *load(const char *directory, const char *name,
                           size_t *size) {
  char path[1024];
  FILE *f;
  long n;
  unsigned char *b;
  CHECK(snprintf(path, sizeof(path), "%s/%s.bin", directory, name) > 0);
  f = fopen(path, "rb");
  CHECK(f != NULL);
  CHECK(fseek(f, 0, SEEK_END) == 0);
  n = ftell(f);
  CHECK(n >= 32);
  rewind(f);
  b = malloc((size_t)n);
  CHECK(b != NULL);
  CHECK(fread(b, 1, (size_t)n, f) == (size_t)n);
  CHECK(fclose(f) == 0);
  *size = (size_t)n;
  return b;
}
static void expect_response(unsigned type, unsigned status) {
  CHECK(transmitted_bytes >= 32);
  CHECK(transmitted[6] == type);
  CHECK(dpd_get_le32(transmitted + 28) == status);
  CHECK(dpd_get_le32(transmitted + 24) ==
        waveform_protocol_header_crc(transmitted, 32));
  acknowledge();
}
static void fresh_output(void) {
  CHECK(!client || client->pending == 0);
  transmitted_bytes = 0;
}
static void set_id(unsigned char *frame, uint32_t id) {
  unsigned header = dpd_get_le16(frame + 8);
  dpd_put_le32(frame + 12, id);
  dpd_put_le32(frame + 24, waveform_protocol_header_crc(frame, header));
}
int main(int argc, char **argv) {
  size_t ns, nm, nh;
  unsigned char *small, *maximum, *hello;
  unsigned char pair[64], bad[32];
  unsigned valid_before;
  CHECK(argc == 2);
  small = load(argv[1], "dpd_update_small", &ns);
  maximum = load(argv[1], "dpd_update_max", &nm);
  hello = load(argv[1], "hello_request", &nh);
  CHECK(nm == 524416 && nh == 32);
  CHECK(waveform_tcp_server_server_init() == 0);
  connect_client();
  /* Empty and short headers: no access past pbuf, no early response. */
  receive(hello, 0, 0);
  CHECK(transmitted_bytes == 0);
  send_frame(hello, 15, 1);
  CHECK(transmitted_bytes == 0);
  send_frame(hello + 15, nh - 15, 1);
  expect_response(DPD_MSG_HELLO_ACK, 0);
  fresh_output();
  /* Coalesced frames remain queued until the first ACK drains. */
  memcpy(pair, hello, 32);
  memcpy(pair + 32, hello, 32);
  receive(pair, 64, 1);
  CHECK(transmitted_bytes == 64);
  acknowledge();
  CHECK(transmitted_bytes == 128 && transmitted[70] == DPD_MSG_HELLO_ACK);
  fresh_output();
  /* Long full payload, randomized fragments and pbuf chains, 100 distinct IDs.
   */
  valid_before = waveform_tcp_server_valid_frame_count();
  for (unsigned i = 0; i < 100; ++i) {
    set_id(maximum, 1000 + i);
    send_frame(maximum, nm, 0);
    expect_response(DPD_MSG_VALIDATED, 0);
    CHECK(dpd_get_le32(transmitted + 32) == 524288);
    CHECK(dpd_get_le32(transmitted + 44) == 1000 + i);
    fresh_output();
    close_client();
    connect_client();
    CHECK(pcbs == 2 && pbufs == 0);
  }
  CHECK(waveform_tcp_server_valid_frame_count() == valid_before + 100);
  /* Existing VALIDATED history, not hardware successful-apply history. */
  send_frame(maximum, nm, 0);
  expect_response(DPD_MSG_VALIDATED, 0);
  fresh_output();
  set_id(small, 1099);
  send_frame(small, ns, 1);
  expect_response(DPD_MSG_NACK, DPD_STATUS_DUPLICATE_CONFLICT);
  fresh_output();
  /* Header validation must reject oversized lengths before receiving payload.
   */
  memcpy(bad, hello, 32);
  dpd_put_le32(bad + 16, DPD_MAX_PAYLOAD_BYTES + 1);
  send_frame(bad, 32, 1);
  expect_response(DPD_MSG_NACK, DPD_STATUS_PAYLOAD_TOO_LARGE);
  fresh_output();
  memcpy(bad, hello, 32);
  bad[4] = 99;
  send_frame(bad, 32, 0);
  expect_response(DPD_MSG_NACK, DPD_STATUS_UNSUPPORTED_VERSION);
  fresh_output();
  memcpy(bad, hello, 32);
  bad[24] ^= 1;
  send_frame(bad, 32, 0);
  expect_response(DPD_MSG_NACK, DPD_STATUS_HEADER_CRC);
  fresh_output();
  set_id(small, 2000);
  small[ns - 1] ^= 1;
  send_frame(small, ns, 0);
  expect_response(DPD_MSG_NACK, DPD_STATUS_PAYLOAD_CRC);
  small[ns - 1] ^= 1;
  fresh_output();
  /* Disconnect mid-frame, then a fresh connection and server restart. */
  send_frame(maximum, 12345, 0);
  CHECK(transmitted_bytes == 0);
  close_client();
  connect_client();
  send_frame(hello, nh, 0);
  expect_response(DPD_MSG_HELLO_ACK, 0);
  fresh_output();
  now_ms = UINT32_MAX - 100;
  send_frame(hello, 7, 1);
  now_ms += 5000;
  waveform_tcp_server_server_poll();
  CHECK(transmitted_bytes == 0);
  ++now_ms;
  waveform_tcp_server_server_poll();
  expect_response(DPD_MSG_NACK, DPD_STATUS_FRAME_TIMEOUT);
  fresh_output();
  /* Temporary send allocation failure recovers by poll; no duplicated data. */
  write_failures = 2;
  send_frame(hello, nh, 0);
  CHECK(transmitted_bytes == 0);
  waveform_tcp_server_server_poll();
  CHECK(transmitted_bytes == 0);
  waveform_tcp_server_server_poll();
  expect_response(DPD_MSG_HELLO_ACK, 0);
  fresh_output();
  send_frame(hello, nh, 0);
  now_ms += 5001;
  waveform_tcp_server_server_poll();
  CHECK(client == NULL && pcbs == 1);
  fresh_output();
  /* Seeded malformed-header fuzz: mutation and arbitrary fragment boundaries.
   * Either a NACK or silent magic resync is legal; never APPLIED or a leak.
   * Every fault is followed by a new healthy connection and HELLO. */
  {
    uint8_t selector[256];
    waveform_protocol_build_header(selector,sizeof(selector),DPD_MSG_PLAN_SWITCH_PROFILE,
                              DPD_FLAG_ACK_REQUIRED,123,0,0,0);
    connect_client();
    send_frame(selector,sizeof(selector),0);
    expect_response(DPD_MSG_NACK,DPD_STATUS_UNSUPPORTED_MESSAGE);
    close_client();fresh_output();
    CHECK(pcbs==1 && pbufs==0);
  }
  for (unsigned i = 0; i < 1000; ++i) {
    connect_client();
    memcpy(bad, hello, 32);
    bad[random_u32() % 32] ^= (unsigned char)(1U << (random_u32() % 8));
    send_frame(bad, 1 + random_u32() % 32, 0);
    if (transmitted_bytes) {
      CHECK(transmitted[6] == DPD_MSG_NACK);
      acknowledge();
    }
    close_client();
    fresh_output();
    connect_client();
    send_frame(hello, nh, 1);
    expect_response(DPD_MSG_HELLO_ACK, 0);
    close_client();
    fresh_output();
    CHECK(pcbs == 1 && pbufs == 0);
  }
  /* BSP close-pending behavior: caller detaches and timer retires the PCB. */
  connect_client();
  close_failures = 1;
  close_client();
  CHECK(deferred_close != NULL && pcbs == 2);
  CHECK(deferred_close->recv == NULL && deferred_close->sent == NULL &&
        deferred_close->error == NULL);
  tcp_abort(deferred_close); /* mock TCP timer completion */
  deferred_close = NULL;
  CHECK(pcbs == 1 && pbufs == 0);
  waveform_tcp_server_server_shutdown();
  CHECK(pcbs == 0 && pbufs == 0);
  CHECK(waveform_tcp_server_server_init() == 0);
  connect_client();
  send_frame(maximum, nm, 0);
  expect_response(DPD_MSG_VALIDATED, 0);
  waveform_tcp_server_server_shutdown();
  CHECK(pcbs == 0 && pbufs == 0);
  free(small);
  free(maximum);
  free(hello);
  printf("WP7A_STREAM_PASS checks=%u max_frames=100 reconnects=100 "
         "malformed_fuzz=1000 outstanding_pcb=%u outstanding_pbuf=%u "
         "uart_calls=%u seed=71a5cafe VALIDATED_ONLY=1\n",
         checks, pcbs, pbufs, uart_lines);
  return 0;
}
