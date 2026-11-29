#include "waveform_device.h"
#include "waveform_tcp_server.h"
#include "correction_register_map.h"
#include "xiltimer.h"
#include "xil_cache.h"
#include "xil_io.h"
#include "xil_mmu.h"
#include "xpseudo_asm.h"
#include <string.h>
#ifndef SDT
#error "waveform mailbox production adapter requires the validated 2025.2 SDT BSP"
#endif
#ifndef DPD_TCP_BUILD_ID
#error "Pass the candidate build ID to all production translation units"
#endif
#ifndef XPAR_WAVEFORM_CONTROL_BASEADDR
#error "Generated XSA is missing the actual waveform mailbox command aperture"
#endif
#ifndef XPAR_WAVEFORM_CONTROL_HIGHADDR
#error "Generated XSA is missing the actual waveform mailbox aperture limit"
#endif
#if XPAR_WAVEFORM_CONTROL_HIGHADDR-XPAR_WAVEFORM_CONTROL_BASEADDR+1 < 0x300
#error "Generated waveform mailbox aperture cannot contain the full mailbox ABI"
#endif
#if COUNTS_PER_SECOND == 0
#error "The SDT xiltimer frequency must be nonzero"
#endif
#if !WAVEFORM_LAB_PLATFORM
static correction_controller_t quality;
#endif
static waveform_hw_access_context_t hardware;
static int (*nyquist_handler)(uint32_t,uint32_t);
static int mmio_read(void *context,uintptr_t address,uint32_t *value)
{
 (void)context;
 if(address>=WAVEFORM_BOOT_MAILBOX_ADDRESS&&address<WAVEFORM_BOOT_MAILBOX_ADDRESS+20)
  Xil_DCacheInvalidateRange((INTPTR)WAVEFORM_BOOT_MAILBOX_ADDRESS,64);
 dsb();*value=Xil_In32((UINTPTR)address);dsb();return LFM_DPD_CTRL_MMIO_OK;
}
static int mmio_write(void *context,uintptr_t address,uint32_t value)
{
 (void)context;Xil_Out32((UINTPTR)address,value);dsb();
 if(address>=WAVEFORM_BOOT_MAILBOX_ADDRESS&&address<WAVEFORM_BOOT_MAILBOX_ADDRESS+20){
  Xil_DCacheFlushRange((INTPTR)WAVEFORM_BOOT_MAILBOX_ADDRESS,64);dsb();
 }
 /* Standalone synchronous external aborts are fatal. No invented translation
  * into an OK/SLVERR return after an exception. */
 return LFM_DPD_CTRL_MMIO_OK;
}
static uint32_t now_ms(void *context)
{
 XTime ticks;uint64_t seconds,remainder;(void)context;XTime_GetTime(&ticks);
 seconds=(uint64_t)ticks/COUNTS_PER_SECOND;remainder=(uint64_t)ticks%COUNTS_PER_SECOND;
 return (uint32_t)(seconds*1000+(remainder*1000)/COUNTS_PER_SECOND);
}
static dpd_status_t nyquist(void *context,uint32_t zone0,uint32_t zone1)
{(void)context;return nyquist_handler&&nyquist_handler(zone0,zone1)==0?DPD_STATUS_OK:DPD_STATUS_HW_REJECTED;}
void waveform_device_bind_nyquist(int (*handler)(uint32_t,uint32_t))
{nyquist_handler=handler;}
dpd_status_t waveform_device_boot_epoch(uint32_t *epoch)
{return boot_epoch_consume(mmio_read,mmio_write,NULL,DPD_TCP_BUILD_ID,epoch);}
dpd_status_t waveform_device_init(uint32_t epoch)
{
 waveform_hal_t callbacks;dpd_status_t result;
 /* Take exclusive controller ownership before any async boot work. Legacy
  * init may have probed the old controller; it must never tick concurrently. */
 waveform_tcp_server_attach_transaction_manager(NULL);
 waveform_runtime_platform_bind(NULL);
 memset(waveform_runtime_platform_manager(),0,sizeof(waveform_runtime_t));
 waveform_runtime_platform_manager()->boot_epoch=epoch;
 waveform_runtime_platform_manager()->dirty=1;
 waveform_runtime_platform_manager()->run_state=WAVEFORM_RUN_FAULT;
 waveform_runtime_platform_manager()->last_error=DPD_STATUS_HW_REJECTED;
 Xil_SetTlbAttributes(XPAR_WAVEFORM_CONTROL_BASEADDR,DEVICE_MEMORY);
#if WAVEFORM_LAB_PLATFORM
 dsb();
 result=waveform_hw_access_init(&hardware,XPAR_WAVEFORM_CONTROL_BASEADDR,NULL,0,0,mmio_read,mmio_write,NULL,now_ms);
 if(!result&&(hardware.abi_id!=WAVEFORM_ABI_ID||(hardware.abi_version!=WAVEFORM_COMPACT_ABI_VERSION&&hardware.abi_version!=WAVEFORM_NLFM_ABI_VERSION)))return DPD_STATUS_UNSUPPORTED_MODE;
#else
 Xil_SetTlbAttributes(XPAR_LFM_DPD_CTRL_BASEADDR,DEVICE_MEMORY);
 Xil_SetTlbAttributes(XPAR_LFM_DPD_LUT_CH0_BASEADDR,DEVICE_MEMORY);
 Xil_SetTlbAttributes(XPAR_LFM_DPD_LUT_CH1_BASEADDR,DEVICE_MEMORY);dsb();
 if(correction_controller_init(&quality,XPAR_LFM_DPD_CTRL_BASEADDR,mmio_read,mmio_write,NULL))return DPD_STATUS_HW_REJECTED;
 result=waveform_hw_access_init(&hardware,XPAR_WAVEFORM_CONTROL_BASEADDR,&quality,XPAR_LFM_DPD_LUT_CH0_BASEADDR,XPAR_LFM_DPD_LUT_CH1_BASEADDR,mmio_read,mmio_write,NULL,now_ms);
#endif
 if(result)return result;
 callbacks=waveform_hw_access_callbacks(&hardware);callbacks.nyquist=nyquist;
 waveform_runtime_platform_bind(&callbacks);
 return waveform_runtime_platform_init(epoch);
}
waveform_runtime_t *waveform_device_manager(void){return waveform_runtime_platform_manager();}
