#ifndef WP7_MOCK_TCP_H
#define WP7_MOCK_TCP_H
#include "err.h"
#include "pbuf.h"
#include <stddef.h>
struct tcp_pcb {
  void *arg;
  err_t (*recv)(void *, struct tcp_pcb *, struct pbuf *, err_t);
  err_t (*sent)(void *, struct tcp_pcb *, uint16_t);
  err_t (*poll)(void *, struct tcp_pcb *);
  err_t (*accept)(void *, struct tcp_pcb *, err_t);
  void (*error)(void *, err_t);
  unsigned pending;
};
#define IPADDR_TYPE_ANY 0
#define IP_ANY_TYPE NULL
#define TCP_WRITE_FLAG_COPY 1
#define TCP_WRITE_FLAG_MORE 2
#define tcp_arg(p, x) ((p)->arg = (x))
#define tcp_recv(p, x) ((p)->recv = (x))
#define tcp_sent(p, x) ((p)->sent = (x))
#define tcp_poll(p, x, n) ((void)(n), (p)->poll = (x))
#define tcp_err(p, x) ((p)->error = (x))
#define tcp_accept(p, x) ((p)->accept = (x))
#define tcp_nagle_disable(p) ((void)(p))
struct tcp_pcb *tcp_new_ip_type(int type);
err_t tcp_bind(struct tcp_pcb *pcb, const void *addr, uint16_t port);
struct tcp_pcb *tcp_listen_with_backlog(struct tcp_pcb *pcb, int backlog);
void tcp_abort(struct tcp_pcb *pcb);
err_t tcp_close(struct tcp_pcb *pcb);
uint16_t tcp_sndbuf(struct tcp_pcb *pcb);
err_t tcp_write(struct tcp_pcb *pcb, const void *data, uint16_t len,
                uint8_t flags);
err_t tcp_output(struct tcp_pcb *pcb);
void tcp_recved(struct tcp_pcb *pcb, uint16_t len);
#endif
