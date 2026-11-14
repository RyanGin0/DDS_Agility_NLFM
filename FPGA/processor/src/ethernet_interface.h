#ifndef ETHERNET_INTERFACE_H
#define ETHERNET_INTERFACE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define DPD_NETIF_GEM_INSTANCE       3U
#define DPD_NETIF_PHY_ADDRESS       12U
#define DPD_NETIF_PHY_RESET_MIO     44U
#ifndef DPD_NETIF_STATIC_IP_A
#define DPD_NETIF_STATIC_IP_A      192U
#endif
#ifndef DPD_NETIF_STATIC_IP_B
#define DPD_NETIF_STATIC_IP_B      168U
#endif
#ifndef DPD_NETIF_STATIC_IP_C
#define DPD_NETIF_STATIC_IP_C        1U
#endif
#ifndef DPD_NETIF_STATIC_IP_D
#define DPD_NETIF_STATIC_IP_D       10U
#endif
#ifndef DPD_NETIF_NETMASK_A
#define DPD_NETIF_NETMASK_A        255U
#define DPD_NETIF_NETMASK_B        255U
#define DPD_NETIF_NETMASK_C        255U
#define DPD_NETIF_NETMASK_D          0U
#endif
#ifndef DPD_NETIF_GATEWAY_A
#define DPD_NETIF_GATEWAY_A DPD_NETIF_STATIC_IP_A
#define DPD_NETIF_GATEWAY_B DPD_NETIF_STATIC_IP_B
#define DPD_NETIF_GATEWAY_C DPD_NETIF_STATIC_IP_C
#define DPD_NETIF_GATEWAY_D          1U
#endif

int ethernet_interface_init(void);
void ethernet_interface_poll(void);
uint32_t ethernet_interface_now_ms(void);
uint32_t ethernet_interface_link_speed_mbps(void);
uint32_t ethernet_interface_phy_id(void);
int ethernet_interface_is_link_up(void);

#ifdef __cplusplus
}
#endif

#endif
