/*
 * WP2 board-specific network bring-up for IWZU47DR_BL1156_8T8R Rev 1.0.
 *
 * Evidence binding:
 *   PS GEM3 / XPAR_XEMACPS_0_BASEADDR 0xFF0E0000
 *   RGMII MIO64..75, MDC/MDIO MIO76..77
 *   U23 DP83867IRRGZ at Clause-22 address 12
 *   active-low ENET_RESET_B from MIO44 through U24
 *   T1 RJ45, independent X5 25 MHz PHY crystal
 *
 * See docs/00_board_hardware_audit.md for page, sheet and net references.
 */

#include "ethernet_interface.h"

#include "lwip/init.h"
#include "lwip/ip4_addr.h"
#include "lwip/netif.h"
#include "lwip/priv/tcp_priv.h"
#include "netif/xadapter.h"
#include "sleep.h"
#include "xemacps.h"
#include "xgpiops.h"
#include "xil_exception.h"
#include "xil_printf.h"
#include "xparameters.h"
#include "xparameters_ps.h"
#include "xscugic.h"
#include "xstatus.h"
#include "xttcps.h"
#include "processor_device_tree.h"

#define DPD_NETIF_TIMER_RATE_HZ       4U
#define DPD_PHY_ID1_REG               2U
#define DPD_PHY_ID2_REG               3U
#define DPD_PHY_BMSR_REG              1U
#define DPD_PHY_PHYSTS_REG           0x11U
#define DPD_PHY_EXPECTED_ID1      0x2000U
#define DPD_PHY_EXPECTED_ID2_MASK 0xFFF0U
#define DPD_PHY_EXPECTED_ID2      0xA230U

static struct netif network_interface;
static XTtcPs timer_instance;
static XEmacPs mdio_instance;
static volatile uint32_t tcp_fast_timer_flag;
static volatile uint32_t tcp_slow_timer_flag;
#ifdef SDT
static XInterval timer_interval;
#else
static uint16_t timer_interval;
#endif
static uint8_t timer_prescaler;
static uint32_t link_speed_mbps;
static uint32_t phy_identifier;
static int network_initialized;
#ifdef SDT
static UINTPTR netif_gic_dist_base;
static UINTPTR netif_gic_cpu_base;
#define NETIF_GIC_DIST_BASE netif_gic_dist_base
#define NETIF_GIC_CPU_BASE netif_gic_cpu_base
#define NETIF_GIC_INIT_KEY netif_gic_dist_base
#define NETIF_GIC_ISR_KEY netif_gic_cpu_base
#else
#define NETIF_GIC_DIST_BASE XPAR_SCUGIC_0_DIST_BASEADDR
#define NETIF_GIC_CPU_BASE XPAR_SCUGIC_0_CPU_BASEADDR
#define NETIF_GIC_INIT_KEY XPAR_SCUGIC_SINGLE_DEVICE_ID
#define NETIF_GIC_ISR_KEY XPAR_SCUGIC_SINGLE_DEVICE_ID
#endif

static void clear_timer_interrupt(XTtcPs *timer)
{
    uint32_t status = XTtcPs_GetInterruptStatus(timer);
    XTtcPs_ClearInterruptStatus(timer, status);
}

static void timer_callback(void *reference)
{
    static uint32_t odd;
    tcp_fast_timer_flag = 1U;
    odd ^= 1U;
    if (odd != 0U) {
        tcp_slow_timer_flag = 1U;
    }
    clear_timer_interrupt((XTtcPs *)reference);
}

static int setup_timer_and_interrupts(void)
{
    XTtcPs_Config *timer_config;
    int status;

    timer_config = XTtcPs_LookupConfig(WAVEFORM_TTC_KEY);
    if (timer_config == NULL) {
        return XST_FAILURE;
    }
#ifdef SDT
    {
        XScuGic_Config *interrupt_config = XScuGic_LookupConfig(XPAR_XSCUGIC_0_BASEADDR);
        if (interrupt_config == NULL) return XST_FAILURE;
        netif_gic_dist_base = interrupt_config->DistBaseAddress;
        netif_gic_cpu_base = interrupt_config->CpuBaseAddress;
    }
#endif
    /* A53-only restart does not reset TTC. CfgInitialize explicitly rejects a
     * running counter (ttcps_v3_12). Quiesce only this application's timer/IRQ
     * before initializing the new software instance; do not reset the PS/PL.
     * The ISR is clear-on-read on this device. */
    XScuGic_DisableIntr(NETIF_GIC_DIST_BASE, XPAR_XTTCPS_0_INTR);
    XTtcPs_WriteReg(timer_config->BaseAddress, XTTCPS_IER_OFFSET, 0U);
    XTtcPs_WriteReg(timer_config->BaseAddress, XTTCPS_CNT_CNTRL_OFFSET,
        XTtcPs_ReadReg(timer_config->BaseAddress, XTTCPS_CNT_CNTRL_OFFSET) |
        XTTCPS_CNT_CNTRL_DIS_MASK);
    (void)XTtcPs_ReadReg(timer_config->BaseAddress, XTTCPS_ISR_OFFSET);
    status = XTtcPs_CfgInitialize(&timer_instance, timer_config,
                                  timer_config->BaseAddress);
    if (status != XST_SUCCESS) {
        xil_printf("[NET] ERROR TTC CfgInitialize status=%d\r\n", status);
        return status;
    }
    XTtcPs_SetOptions(&timer_instance,
                      XTTCPS_OPTION_INTERVAL_MODE | XTTCPS_OPTION_WAVE_DISABLE);
    XTtcPs_CalcIntervalFromFreq(&timer_instance, DPD_NETIF_TIMER_RATE_HZ,
                                &timer_interval, &timer_prescaler);
    XTtcPs_SetInterval(&timer_instance, timer_interval);
    XTtcPs_SetPrescaler(&timer_instance, timer_prescaler);

    Xil_ExceptionInit();
    status = XScuGic_DeviceInitialize(NETIF_GIC_INIT_KEY);
    if (status != XST_SUCCESS) {
        xil_printf("[NET] ERROR GIC DeviceInitialize status=%d\r\n", status);
        return status;
    }
    Xil_ExceptionRegisterHandler(
        XIL_EXCEPTION_ID_IRQ_INT,
        (Xil_ExceptionHandler)XScuGic_DeviceInterruptHandler,
        (void *)(UINTPTR)NETIF_GIC_ISR_KEY);
    XScuGic_RegisterHandler(
        NETIF_GIC_CPU_BASE, XPAR_XTTCPS_0_INTR,
        (Xil_ExceptionHandler)timer_callback, (void *)&timer_instance);
    XScuGic_EnableIntr(NETIF_GIC_DIST_BASE, XPAR_XTTCPS_0_INTR);
    return XST_SUCCESS;
}

static int reset_board_phy(void)
{
    XGpioPs gpio;
    XGpioPs_Config *config = XGpioPs_LookupConfig(WAVEFORM_GPIO_KEY);
    int status;

    if (config == NULL) {
        return XST_FAILURE;
    }
    status = XGpioPs_CfgInitialize(&gpio, config, config->BaseAddr);
    if (status != XST_SUCCESS) {
        return status;
    }
    XGpioPs_SetDirectionPin(&gpio, DPD_NETIF_PHY_RESET_MIO, 1U);
    XGpioPs_SetOutputEnablePin(&gpio, DPD_NETIF_PHY_RESET_MIO, 1U);
    XGpioPs_WritePin(&gpio, DPD_NETIF_PHY_RESET_MIO, 0U);
    usleep(1000U);
    XGpioPs_WritePin(&gpio, DPD_NETIF_PHY_RESET_MIO, 1U);
    usleep(20000U);
    return XST_SUCCESS;
}

static uint32_t decode_dp83867_speed(uint16_t physts)
{
    switch ((physts >> 14U) & 0x3U) {
    case 2U:
        return 1000U;
    case 1U:
        return 100U;
    default:
        return 10U;
    }
}

static int probe_board_phy(void)
{
    XEmacPs_Config *config = XEmacPs_LookupConfig(WAVEFORM_GEM_KEY);
    uint16_t id1 = 0xFFFFU;
    uint16_t id2 = 0xFFFFU;
    uint16_t bmsr_first = 0xFFFFU;
    uint16_t bmsr_second = 0xFFFFU;
    uint16_t physts = 0xFFFFU;
    int status;

    if (config == NULL) {
        return XST_FAILURE;
    }
    status = XEmacPs_CfgInitialize(&mdio_instance, config, config->BaseAddress);
    if (status != XST_SUCCESS) {
        return status;
    }
    XEmacPs_SetMdioDivisor(&mdio_instance, MDC_DIV_224);
    if ((XEmacPs_PhyRead(&mdio_instance, DPD_NETIF_PHY_ADDRESS,
                         DPD_PHY_ID1_REG, &id1) != XST_SUCCESS) ||
        (XEmacPs_PhyRead(&mdio_instance, DPD_NETIF_PHY_ADDRESS,
                         DPD_PHY_ID2_REG, &id2) != XST_SUCCESS)) {
        return XST_FAILURE;
    }
    (void)XEmacPs_PhyRead(&mdio_instance, DPD_NETIF_PHY_ADDRESS,
                          DPD_PHY_BMSR_REG, &bmsr_first);
    (void)XEmacPs_PhyRead(&mdio_instance, DPD_NETIF_PHY_ADDRESS,
                          DPD_PHY_BMSR_REG, &bmsr_second);
    (void)XEmacPs_PhyRead(&mdio_instance, DPD_NETIF_PHY_ADDRESS,
                          DPD_PHY_PHYSTS_REG, &physts);
    phy_identifier = ((uint32_t)id1 << 16U) | id2;
    link_speed_mbps = decode_dp83867_speed(physts);
    xil_printf("[NET] GEM%lu base=0x%08lx PHY addr=%lu ID=%04x:%04x\r\n",
               (unsigned long)DPD_NETIF_GEM_INSTANCE,
               (unsigned long)XPAR_XEMACPS_0_BASEADDR,
               (unsigned long)DPD_NETIF_PHY_ADDRESS, id1, id2);
    xil_printf("[NET] BMSR=%04x/%04x PHYSTS=%04x link=%s speed=%luMbps\r\n",
               bmsr_first, bmsr_second, physts,
               (bmsr_second & 0x0004U) != 0U ? "UP" : "DOWN",
               (unsigned long)link_speed_mbps);
    if ((id1 != DPD_PHY_EXPECTED_ID1) ||
        ((id2 & DPD_PHY_EXPECTED_ID2_MASK) != DPD_PHY_EXPECTED_ID2)) {
        xil_printf("[NET] ERROR expected DP83867 ID 2000:A23x\r\n");
        return XST_FAILURE;
    }
    return XST_SUCCESS;
}

static void enable_network_interrupts(void)
{
    Xil_ExceptionEnableMask(XIL_EXCEPTION_IRQ);
    XScuGic_EnableIntr(NETIF_GIC_DIST_BASE, XPAR_XTTCPS_0_INTR);
    XTtcPs_EnableInterrupts(&timer_instance, XTTCPS_IXR_INTERVAL_MASK);
    XTtcPs_Start(&timer_instance);
}

int ethernet_interface_init(void)
{
    ip_addr_t ip_address;
    ip_addr_t netmask;
    ip_addr_t gateway;
    static unsigned char mac_address[6] = {0x02U, 0x47U, 0x44U, 0x50U, 0x44U, 0x01U};

    if (network_initialized != 0) {
        return XST_SUCCESS;
    }
    xil_printf("[NET] board=IWZU47DR_BL1156_8T8R doc-rev=1.0\r\n");
    xil_printf("[NET] path=GEM3/MIO64-77/U23-DP83867/T1 reset=MIO44-low\r\n");
    if (reset_board_phy() != XST_SUCCESS) {
        xil_printf("[NET] ERROR PHY reset via MIO44 failed\r\n");
        return XST_FAILURE;
    }
    if (probe_board_phy() != XST_SUCCESS) {
        xil_printf("[NET] ERROR DP83867 probe at address 12 failed\r\n");
        return XST_FAILURE;
    }
    if (setup_timer_and_interrupts() != XST_SUCCESS) {
        xil_printf("[NET] ERROR TTC/GIC setup failed\r\n");
        return XST_FAILURE;
    }

    IP4_ADDR(&ip_address, DPD_NETIF_STATIC_IP_A, DPD_NETIF_STATIC_IP_B,
             DPD_NETIF_STATIC_IP_C, DPD_NETIF_STATIC_IP_D);
    IP4_ADDR(&netmask, DPD_NETIF_NETMASK_A, DPD_NETIF_NETMASK_B,
             DPD_NETIF_NETMASK_C, DPD_NETIF_NETMASK_D);
    IP4_ADDR(&gateway, DPD_NETIF_GATEWAY_A, DPD_NETIF_GATEWAY_B,
             DPD_NETIF_GATEWAY_C, DPD_NETIF_GATEWAY_D);
    lwip_init();
    if (xemac_add(&network_interface, &ip_address, &netmask, &gateway,
                  mac_address, XPAR_XEMACPS_0_BASEADDR) == NULL) {
        xil_printf("[NET] ERROR xemac_add GEM3 failed\r\n");
        return XST_FAILURE;
    }
    netif_set_default(&network_interface);
    netif_set_up(&network_interface);
    /* SDT xemac_add() initializes the shared GIC through XSetupInterruptSystem.
     * XScuGic_CfgInitialize preserves Handler but replaces every CallBackRef
     * with its GIC instance. Restore the TTC reference after that initialization
     * and before starting TTC, otherwise its ISR cannot clear the timer source.
     */
    XScuGic_RegisterHandler(
        NETIF_GIC_CPU_BASE, XPAR_XTTCPS_0_INTR,
        (Xil_ExceptionHandler)timer_callback, (void *)&timer_instance);
    enable_network_interrupts();
    network_initialized = 1;
    xil_printf("[NET] MAC=%02x:%02x:%02x:%02x:%02x:%02x\r\n",
               mac_address[0], mac_address[1], mac_address[2],
               mac_address[3], mac_address[4], mac_address[5]);
    xil_printf("[NET] IPv4=%lu.%lu.%lu.%lu mask=%lu.%lu.%lu.%lu gateway=%lu.%lu.%lu.%lu\r\n",
               (unsigned long)DPD_NETIF_STATIC_IP_A,
               (unsigned long)DPD_NETIF_STATIC_IP_B,
               (unsigned long)DPD_NETIF_STATIC_IP_C,
               (unsigned long)DPD_NETIF_STATIC_IP_D,
               (unsigned long)DPD_NETIF_NETMASK_A,
               (unsigned long)DPD_NETIF_NETMASK_B,
               (unsigned long)DPD_NETIF_NETMASK_C,
               (unsigned long)DPD_NETIF_NETMASK_D,
               (unsigned long)DPD_NETIF_GATEWAY_A,
               (unsigned long)DPD_NETIF_GATEWAY_B,
               (unsigned long)DPD_NETIF_GATEWAY_C,
               (unsigned long)DPD_NETIF_GATEWAY_D);
    return XST_SUCCESS;
}

void ethernet_interface_poll(void)
{
    if (network_initialized == 0) {
        return;
    }
    if (tcp_fast_timer_flag != 0U) {
        tcp_fast_timer_flag = 0U;
        tcp_fasttmr();
    }
    if (tcp_slow_timer_flag != 0U) {
        tcp_slow_timer_flag = 0U;
        tcp_slowtmr();
    }
    (void)xemacif_input(&network_interface);
}

uint32_t ethernet_interface_now_ms(void)
{
    XTime now;
    XTime_GetTime(&now);
    return (uint32_t)(now / (COUNTS_PER_SECOND / 1000U));
}

uint32_t ethernet_interface_link_speed_mbps(void)
{
    return link_speed_mbps;
}

uint32_t ethernet_interface_phy_id(void)
{
    return phy_identifier;
}

int ethernet_interface_is_link_up(void)
{
    return (network_initialized != 0) && netif_is_link_up(&network_interface);
}
