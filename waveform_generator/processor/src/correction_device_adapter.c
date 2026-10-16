#include "correction_device_adapter.h"
#include "waveform_tcp_server.h"
#include "correction_register_map.h"
#include "xil_io.h"
#include "xil_mmu.h"
#include "xil_printf.h"
#include "xstatus.h"
#include "xpseudo_asm.h"

#if !WAVEFORM_LAB_PLATFORM
static correction_controller_t controller;
static correction_transaction_t transaction;

correction_controller_t *correction_device_adapter_controller(void)
{ return &controller; }

static int mmio_read(void *context, uintptr_t address, uint32_t *value)
{
    (void)context;
    dsb();
    *value = Xil_In32((UINTPTR)address);
    dsb();
    return LFM_DPD_CTRL_MMIO_OK;
}

static int mmio_write(void *context, uintptr_t address, uint32_t value)
{
    (void)context;
    Xil_Out32((UINTPTR)address, value);
    dsb();
    /* This BSP's synchronous external abort remains fatal, as documented by
     * the shared driver. No invented OK/error translation after an abort. */
    return LFM_DPD_CTRL_MMIO_OK;
}

static void trace(void *context, uint32_t id, correction_transaction_stage_t stage,
                  uint32_t status, uint32_t error)
{
    (void)context;
    xil_printf("[DPD-TX] tx=%lu stage=%s status=0x%08lx hw_error=0x%08lx\r\n",
               (unsigned long)id, correction_transaction_stage_name(stage),
               (unsigned long)status, (unsigned long)error);
}

int correction_device_adapter_init(void)
{
    correction_controller_observation_t observation = {0};
    /* ARMv8 standalone uses 2 MiB blocks below 4 GiB. These three generated
     * PL apertures occupy peripheral space; no DDR image buffer is remapped.
     * Device-nGnRE accesses plus DSB give real ordered BRAM readback, without
     * relying on volatile or cache flushes of a cacheable BRAM alias. */
    Xil_SetTlbAttributes(XPAR_LFM_DPD_CTRL_BASEADDR, DEVICE_MEMORY);
    Xil_SetTlbAttributes(XPAR_LFM_DPD_LUT_CH0_BASEADDR, DEVICE_MEMORY);
    Xil_SetTlbAttributes(XPAR_LFM_DPD_LUT_CH1_BASEADDR, DEVICE_MEMORY);
    dsb();
    if (correction_controller_init(&controller, XPAR_LFM_DPD_CTRL_BASEADDR,
                          mmio_read, mmio_write, NULL) != LFM_DPD_CTRL_SUCCESS)
        return XST_FAILURE;
    /* The deployed WP5/v1 image must fail closed, never silently VALIDATED. */
    if (correction_controller_probe(&controller, &observation) != LFM_DPD_CTRL_SUCCESS) {
        xil_printf("[DPD-TX] ABI_MISMATCH id=%08lx version=%08lx cap=%08lx\r\n",
            (unsigned long)observation.ip_id, (unsigned long)observation.version,
            (unsigned long)observation.capability0);
        return XST_FAILURE;
    }
    correction_transaction_init(&transaction, &controller,
        XPAR_LFM_DPD_LUT_CH0_BASEADDR, XPAR_LFM_DPD_LUT_CH1_BASEADDR, trace, NULL);
    waveform_tcp_server_attach_transaction_manager(&transaction);
    return XST_SUCCESS;
}
#else
/* No controller or direct-LUT address exists in the compact image. */
correction_controller_t *correction_device_adapter_controller(void){return NULL;}
int correction_device_adapter_init(void)
{waveform_tcp_server_attach_transaction_manager(NULL);return XST_FAILURE;}
#endif
