#ifndef WP7_MOCK_PBUF_H
#define WP7_MOCK_PBUF_H
#include <stdint.h>
struct pbuf {
  struct pbuf *next;
  void *payload;
  uint16_t len, tot_len;
};
uint8_t pbuf_free(struct pbuf *p);
#endif
