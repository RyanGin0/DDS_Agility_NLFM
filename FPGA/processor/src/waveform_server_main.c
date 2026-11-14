#include <stdio.h>
#include <stdint.h>

#include "processor_platform.h"
#include "ethernet_interface.h"
#include "waveform_tcp_server.h"
#include "correction_device_adapter.h"
#include "waveform_runtime.h"
#include "processor_device_tree.h"
#include "waveform_device.h"
#include "correction_register_map.h"
#if WAVEFORM_LAB_PLATFORM && defined(DPD_WP6_BOARD_SELFTEST)
#error "Legacy WP6 board self-test is unavailable in the compact lab image"
#endif
#include "sleep.h"
#include "clock_chip_spi.h"
#include "clock_chip_status.h"
#ifndef LMK_STATUS_PIN_VERIFY
#define LMK_STATUS_PIN_VERIFY 0
#endif
#include "xil_printf.h"
#include "xrfdc.h"
#ifndef SDT
#include "xrfdc_mts.h"
#endif

/*
 * Build with -DDDS_DIAG_STATUS_ONLY=1 to inspect the RFDC/LMK state without
 * shutting down or reconfiguring any converter tile.
 */
#ifndef DDS_DIAG_STATUS_ONLY
#define DDS_DIAG_STATUS_ONLY 0
#endif

#define LMK_LOCK_TIMEOUT_MS       10000U
#define LMK_LOCK_POLL_INTERVAL_MS   100U
#define RFDC_TILE_COUNT                4U
#define LMK_REF_SELECT0_VALUE          0U
#define LMK_REF_SELECT1_VALUE          1U
#define LMK_RESET_ASSERTED             1U
#define LMK_RESET_DEASSERTED           0U
#define LMK_CONFIG_ATTEMPTS            2U

extern spi_device lmk04828_spi;

static XRFdc RFdcInst;
/* Tile0 block0/2 are trigger DACs: fixed Nyquist1, inverse-sinc disabled.
 * Logical CH0 -> block0, CH1 -> block2 on waveform DAC tiles 1..3.
 * Inv-sinc is kept disabled if disabled; enabled mode tracks the new zone.
 * Caller owns STOP/SAFE_IDLE. Return only after all eight physical readbacks. */
static int set_dac_nyquist(uint32_t zone0, uint32_t zone1)
{
    u32 tile, channel, zone, observed;
    u16 sinc[4][2], read_sinc;
    if ((zone0 != 1U && zone0 != 2U) || (zone1 != 1U && zone1 != 2U)) return -1;
    for (tile = 0; tile < 4; ++tile)
        for (channel = 0; channel < 2; ++channel)
            if (XRFdc_GetInvSincFIR(&RFdcInst, tile, channel * 2U, &sinc[tile][channel]) != XRFDC_SUCCESS)
                return -1;
    for (tile = 0; tile < 4; ++tile) {
        for (channel = 0; channel < 2; ++channel) {
            zone = tile == 0U ? 1U : (channel ? zone1 : zone0);
            if (XRFdc_SetNyquistZone(&RFdcInst, XRFDC_DAC_TILE, tile, channel * 2U, zone) != XRFDC_SUCCESS ||
                XRFdc_SetInvSincFIR(&RFdcInst, tile, channel * 2U,
                    tile != 0U && sinc[tile][channel] ? (u16)zone : 0U) != XRFDC_SUCCESS) return -1;
        }
    }
    for (tile = 0; tile < 4; ++tile) {
        for (channel = 0; channel < 2; ++channel) {
            zone = tile == 0U ? 1U : (channel ? zone1 : zone0);
            if (XRFdc_GetNyquistZone(&RFdcInst, XRFDC_DAC_TILE, tile, channel * 2U, &observed) != XRFDC_SUCCESS ||
                observed != zone ||
                XRFdc_GetInvSincFIR(&RFdcInst, tile, channel * 2U, &read_sinc) != XRFDC_SUCCESS ||
                read_sinc != (tile != 0U && sinc[tile][channel] ? (u16)zone : 0U)) return -1;
            printf("[NYQUIST] DAC%lu block%lu zone=%lu invsinc=%u verified\r\n",
                (unsigned long)tile, (unsigned long)(channel * 2U), (unsigned long)observed, read_sinc);
        }
    }
    return 0;
}
static int adc_path_degraded;

static void diag_stage(unsigned int stage, const char *message)
{
	printf("[DDS-DIAG][STAGE %02u] %s\r\n", stage, message);
}

static int report_rfdc_status(const char *label)
{
	XRFdc_IPStatus ip_status;
	u32 status;
	u32 tile;

	status = XRFdc_GetIPStatus(&RFdcInst, &ip_status);
	if (status != XRFDC_SUCCESS) {
		printf("[DDS-DIAG][ERROR] XRFdc_GetIPStatus(%s)=%lu\r\n",
		       label, (unsigned long)status);
		return XRFDC_FAILURE;
	}

	printf("[DDS-DIAG][RFDC] %s IPState=0x%08lx\r\n",
	       label, (unsigned long)ip_status.State);
	for (tile = 0U; tile < RFDC_TILE_COUNT; ++tile) {
		const XRFdc_TileStatus *dac = &ip_status.DACTileStatus[tile];
		const XRFdc_TileStatus *adc = &ip_status.ADCTileStatus[tile];

		printf("[DDS-DIAG][RFDC] DAC%lu en=%lu state=%lu power=%lu pll=%lu blocks=0x%02x\r\n",
		       (unsigned long)tile, (unsigned long)dac->IsEnabled,
		       (unsigned long)dac->TileState, (unsigned long)dac->PowerUpState,
		       (unsigned long)dac->PLLState, dac->BlockStatusMask);
		printf("[DDS-DIAG][RFDC] ADC%lu en=%lu state=%lu power=%lu pll=%lu blocks=0x%02x\r\n",
		       (unsigned long)tile, (unsigned long)adc->IsEnabled,
		       (unsigned long)adc->TileState, (unsigned long)adc->PowerUpState,
		       (unsigned long)adc->PLLState, adc->BlockStatusMask);
	}

	return XRFDC_SUCCESS;
}

static void report_dac_block_status(u32 tile, u32 block)
{
	XRFdc_BlockStatus block_status;
	u32 status;

	status = XRFdc_GetBlockStatus(&RFdcInst, XRFDC_DAC_TILE, tile, block,
	                              &block_status);
	if (status != XRFDC_SUCCESS) {
		printf("[DDS-DIAG][ERROR] DAC%lu block%lu status read=%lu\r\n",
		       (unsigned long)tile, (unsigned long)block,
		       (unsigned long)status);
		return;
	}

	printf("[DDS-DIAG][RFDC] DAC%lu block%lu fs=%0.3fGHz analog=%lu digital=%lu clocks=%u fifo_en=%u fifo_assert=%u\r\n",
	       (unsigned long)tile, (unsigned long)block,
	       block_status.SamplingFreq,
	       (unsigned long)block_status.AnalogDataPathStatus,
	       (unsigned long)block_status.DigitalDataPathStatus,
	       block_status.DataPathClocksStatus,
	       block_status.IsFIFOFlagsEnabled,
	       block_status.IsFIFOFlagsAsserted);
}

static int rfdc_initialize(WAVEFORM_DRIVER_KEY device_id)
{
	XRFdc_Config *config;
	u32 status;

	config = XRFdc_LookupConfig(device_id);
	if (config == NULL) {
		printf("[DDS-DIAG][ERROR] XRFdc_LookupConfig(0x%llx) returned NULL\r\n",
		       (unsigned long long)device_id);
		return XRFDC_FAILURE;
	}

	status = XRFdc_CfgInitialize(&RFdcInst, config);
	printf("[DDS-DIAG][RFDC] CfgInitialize=%lu\r\n", (unsigned long)status);
	return (status == XRFDC_SUCCESS) ? XRFDC_SUCCESS : XRFDC_FAILURE;
}

static int set_all_tile_state(u32 type, int start_up)
{
	u32 tile;
	u32 status;
	int result = XRFDC_SUCCESS;
	const char *type_name = (type == XRFDC_DAC_TILE) ? "DAC" : "ADC";
	const char *operation = start_up ? "StartUp" : "Shutdown";

	for (tile = 0U; tile < RFDC_TILE_COUNT; ++tile) {
		status = start_up ? XRFdc_StartUp(&RFdcInst, type, (int)tile)
		                  : XRFdc_Shutdown(&RFdcInst, type, (int)tile);
		printf("[DDS-DIAG][RFDC] %s %s%lu=%lu\r\n", operation,
		       type_name, (unsigned long)tile, (unsigned long)status);
		if (status != XRFDC_SUCCESS) {
			result = XRFDC_FAILURE;
		}
	}

	return result;
}

static int wait_for_lmk_lock(void)
{
#if LMK_STATUS_PIN_VERIFY
	u32 stable = 0U;
	for (u32 elapsed = 0U; elapsed <= LMK_LOCK_TIMEOUT_MS; elapsed += LMK_LOCK_POLL_INTERVAL_MS) {
		u32 flags = 0U;
		int rc = lmk04828_read_lock_pins(&lmk04828_spi, &flags);
		if (rc != 0) {
			printf("[DDS-DIAG][ERROR] LMK pin controls or restoration failed\r\n");
			return XRFDC_FAILURE;
		}
		stable = flags == (LMK_PIN_PLL1_LOCK | LMK_PIN_PLL2_LOCK) ? stable + 1U : 0U;
		printf("[DDS-DIAG][LMK-PIN] t=%lu flags=%lu stable=%lu raw182=%02lx raw183=%02lx SPI_ID_STATUS_UNVERIFIED\r\n",
		       (unsigned long)elapsed, (unsigned long)flags, (unsigned long)stable,
		       (long)spi_read24(&lmk04828_spi, 0x182U), (long)spi_read24(&lmk04828_spi, 0x183U));
		if (stable >= 3U) return XRFDC_SUCCESS;
		usleep(LMK_LOCK_POLL_INTERVAL_MS * 1000U);
	}
	return XRFDC_FAILURE;
#else
	u32 elapsed_ms = 0U;
	int32_t pll1_raw;
	int32_t pll2_raw;
	u32 pll1_lock;
	u32 pll2_lock;

	while (elapsed_ms <= LMK_LOCK_TIMEOUT_MS) {
		pll1_raw = spi_read24(&lmk04828_spi, 0x182U);
		pll2_raw = spi_read24(&lmk04828_spi, 0x183U);
		if ((pll1_raw < 0) || (pll2_raw < 0)) {
			printf("[DDS-DIAG][ERROR] LMK lock read failed: pll1=%ld pll2=%ld\r\n",
			       (long)pll1_raw, (long)pll2_raw);
			return XRFDC_FAILURE;
		}

		pll1_lock = ((u32)pll1_raw >> 1U) & 0x1U;
		pll2_lock = ((u32)pll2_raw >> 1U) & 0x1U;
		if ((elapsed_ms == 0U) || ((elapsed_ms % 1000U) == 0U) ||
		    ((pll1_lock == 1U) && (pll2_lock == 1U))) {
			printf("[DDS-DIAG][LMK] t=%lums pll1=%lu pll2=%lu raw1=0x%02lx raw2=0x%02lx\r\n",
			       (unsigned long)elapsed_ms, (unsigned long)pll1_lock,
			       (unsigned long)pll2_lock, (unsigned long)pll1_raw,
			       (unsigned long)pll2_raw);
		}

		if ((pll1_lock == 1U) && (pll2_lock == 1U)) {
			return XRFDC_SUCCESS;
		}

		usleep(LMK_LOCK_POLL_INTERVAL_MS * 1000U);
		elapsed_ms += LMK_LOCK_POLL_INTERVAL_MS;
	}

	printf("[DDS-DIAG][ERROR] LMK PLL lock timeout after %lu ms\r\n",
	       (unsigned long)LMK_LOCK_TIMEOUT_MS);
	return XRFDC_FAILURE;
#endif
}

static int report_lmk_configuration(void)
{
	static const u16 addresses[] = {
		0x006U, 0x146U, 0x147U, 0x157U, 0x158U, 0x159U, 0x15AU,
		0x15BU, 0x15CU, 0x15DU, 0x15FU, 0x16EU, 0x184U, 0x185U,
		0x188U
	};
	u32 index;
	int32_t value;
	int32_t reg184 = -1;
	int32_t reg185 = -1;

	for (index = 0U; index < (u32)ARRAY_SIZE(addresses); ++index) {
		value = spi_read24(&lmk04828_spi, addresses[index]);
		if (value < 0) {
			printf("[DDS-DIAG][ERROR] LMK readback reg0x%03x=%ld\r\n",
			       addresses[index], (long)value);
			return XRFDC_FAILURE;
		}
		printf("[DDS-DIAG][LMK-RB] reg0x%03x=0x%02lx\r\n",
		       addresses[index], (unsigned long)value);
		if (addresses[index] == 0x184U) {
			reg184 = value;
		} else if (addresses[index] == 0x185U) {
			reg185 = value;
		}
	}

	if ((reg184 >= 0) && (reg185 >= 0)) {
		printf("[DDS-DIAG][LMK-RB] clkin_sel={2:%ld,1:%ld,0:%ld} "
		       "clkin_los={1:%ld,0:%ld} dac=%ld\r\n",
		       (long)(((u32)reg184 >> 5U) & 1U),
		       (long)(((u32)reg184 >> 4U) & 1U),
		       (long)(((u32)reg184 >> 3U) & 1U),
		       (long)(((u32)reg184 >> 1U) & 1U),
		       (long)((u32)reg184 & 1U),
		       (long)((((u32)reg184 >> 6U) & 0x3U) << 8U |
		              ((u32)reg185 & 0xFFU)));
	}

	return XRFDC_SUCCESS;
}

static int prepare_lmk_reference(unsigned int attempt)
{
	int32_t reset_value;
	int32_t select0_value;
	int32_t select1_value;

	/* Keep LMK in reset while selecting the board reference. This prevents
	 * the PLL from starting against a floating or transitioning input. */
	if (gpio_set_value(LMK_RESET, LMK_RESET_ASSERTED) < 0) {
		return XRFDC_FAILURE;
	}
	usleep(100000U);
	if ((gpio_set_value(LMK_REF_SELECT0, LMK_REF_SELECT0_VALUE) < 0) ||
	    (gpio_set_value(LMK_REF_SELECT1, LMK_REF_SELECT1_VALUE) < 0)) {
		return XRFDC_FAILURE;
	}
	usleep(2000000U);

	reset_value = gpio_get_value(LMK_RESET);
	select0_value = gpio_get_value(LMK_REF_SELECT0);
	select1_value = gpio_get_value(LMK_REF_SELECT1);
	printf("[DDS-DIAG][LMK] attempt=%u asserted GPIO reset=%ld ref0=%ld ref1=%ld\r\n",
	       attempt, (long)reset_value, (long)select0_value,
	       (long)select1_value);
	if ((reset_value != (int32_t)LMK_RESET_ASSERTED) ||
	    (select0_value != (int32_t)LMK_REF_SELECT0_VALUE) ||
	    (select1_value != (int32_t)LMK_REF_SELECT1_VALUE)) {
		printf("[DDS-DIAG][ERROR] LMK control GPIO readback mismatch\r\n");
		return XRFDC_FAILURE;
	}

	if (gpio_set_value(LMK_RESET, LMK_RESET_DEASSERTED) < 0) {
		return XRFDC_FAILURE;
	}
	usleep(500000U);
	reset_value = gpio_get_value(LMK_RESET);
	printf("[DDS-DIAG][LMK] attempt=%u deasserted GPIO reset=%ld\r\n",
	       attempt, (long)reset_value);
	return (reset_value == (int32_t)LMK_RESET_DEASSERTED) ?
	       XRFDC_SUCCESS : XRFDC_FAILURE;
}

static int configure_lmk(void)
{
	u32 attempt;
	int32_t status;
	int32_t reg006;

	for (attempt = 1U; attempt <= LMK_CONFIG_ATTEMPTS; ++attempt) {
		diag_stage(30U, "LMK assert reset, select reference, then release reset");
		if (prepare_lmk_reference(attempt) != XRFDC_SUCCESS) {
			printf("[DDS-DIAG][ERROR] LMK reset/reference preparation failed on attempt %lu\r\n",
			       (unsigned long)attempt);
			return XRFDC_FAILURE;
		}

		diag_stage(31U, "LMK SPI register programming");
		status = lmk04828_init(&lmk04828_spi);
		printf("[DDS-DIAG][LMK] attempt=%lu lmk04828_init=%ld\r\n",
		       (unsigned long)attempt, (long)status);
		if (status < 0) {
			return XRFDC_FAILURE;
		}

		reg006 = spi_read24(&lmk04828_spi, 0x006U);
		printf("[DDS-DIAG][LMK] reg006=0x%02lx\r\n", (long)reg006);
		if ((reg006 < 0) || (report_lmk_configuration() != XRFDC_SUCCESS)) {
			return XRFDC_FAILURE;
		}

		usleep(2000000U);
		diag_stage(32U, "Wait for LMK PLL1 and PLL2 lock");
		if (wait_for_lmk_lock() == XRFDC_SUCCESS) {
			return XRFDC_SUCCESS;
		}
		printf("[DDS-DIAG][WARN] LMK lock attempt %lu failed; issuing a full reset retry\r\n",
		       (unsigned long)attempt);
	}

	return XRFDC_FAILURE;
}

static int run_mts(void)
{
	XRFdc_MultiConverter_Sync_Config adc_sync;
	XRFdc_MultiConverter_Sync_Config dac_sync;
	u32 factor;
	u32 status;
	u32 tile;
	int status_adc;
	int status_dac;
	int startup_adc;
	int startup_dac;

	diag_stage(40U, "Start all RFDC tiles");
	startup_dac = set_all_tile_state(XRFDC_DAC_TILE, 1);
	startup_adc = set_all_tile_state(XRFDC_ADC_TILE, 1);
	(void)report_rfdc_status("after-startup");
	if (startup_dac != XRFDC_SUCCESS) {
		printf("[DDS-DIAG][ERROR] One or more DAC tiles failed to start\r\n");
		return XRFDC_FAILURE;
	}
	if (startup_adc != XRFDC_SUCCESS) {
		adc_path_degraded = 1;
		printf("[DDS-DIAG][WARN] ADC startup degraded; continuing the independent DAC/LFM path\r\n");
	}

	diag_stage(41U, "Run DAC multi-tile synchronization");
#ifdef SDT
	XRFdc_MultiConverter_Init(&dac_sync, 0, 0, XRFDC_TILE_ID0);
#else
	XRFdc_MultiConverter_Init(&dac_sync, 0, 0);
#endif
	dac_sync.Tiles = 0xFU;
	status_dac = XRFdc_MultiConverter_Sync(&RFdcInst, XRFDC_DAC_TILE,
	                                      &dac_sync);
	printf("[DDS-DIAG][MTS] DAC result=%d\r\n", status_dac);

	diag_stage(42U, "Run ADC multi-tile synchronization");
#ifdef SDT
	XRFdc_MultiConverter_Init(&adc_sync, 0, 0, XRFDC_TILE_ID0);
#else
	XRFdc_MultiConverter_Init(&adc_sync, 0, 0);
#endif
	adc_sync.Tiles = 0xFU;
	status_adc = XRFdc_MultiConverter_Sync(&RFdcInst, XRFDC_ADC_TILE,
	                                      &adc_sync);
	printf("[DDS-DIAG][MTS] ADC result=%d\r\n", status_adc);

	for (tile = 0U; tile < RFDC_TILE_COUNT; ++tile) {
		if ((dac_sync.Tiles & (1U << tile)) != 0U) {
			status = XRFdc_GetInterpolationFactor(&RFdcInst, tile, 0U, &factor);
			printf("[DDS-DIAG][MTS] DAC%lu status=%lu latency=%d factor=%lu offset=%d\r\n",
			       (unsigned long)tile, (unsigned long)status,
			       dac_sync.Latency[tile], (unsigned long)factor,
			       dac_sync.Offset[tile]);
		}
		if ((adc_sync.Tiles & (1U << tile)) != 0U) {
			status = XRFdc_GetDecimationFactor(&RFdcInst, tile, 0U, &factor);
			printf("[DDS-DIAG][MTS] ADC%lu status=%lu latency=%d factor=%lu offset=%d\r\n",
			       (unsigned long)tile, (unsigned long)status,
			       adc_sync.Latency[tile], (unsigned long)factor,
			       adc_sync.Offset[tile]);
		}
	}

	if (status_dac != XRFDC_MTS_OK) {
		printf("[DDS-DIAG][ERROR] DAC MTS failed: DAC=%d ADC=%d\r\n",
		       status_dac, status_adc);
		return XRFDC_FAILURE;
	}
	if (status_adc != XRFDC_MTS_OK) {
		adc_path_degraded = 1;
		printf("[DDS-DIAG][WARN] ADC MTS failed (%d); DAC MTS succeeded and LFM may continue\r\n",
		       status_adc);
	}

	diag_stage(43U, "Set DAC output current and report active blocks");
	for (tile = 0U; tile < RFDC_TILE_COUNT; ++tile) {
		/* Tile0 is the marker pair. Tile1..3 mirror the two RF channels.
		 * XRFdc_SetDACVOP uses microamps and checks the actual coupling limit. */
		const u32 requested_ua = (tile == 0U) ? 10000U : 40000U;
		u32 block;
		for (block = 0U; block <= 2U; block += 2U) {
			u32 actual_ua = 0U;
			status = XRFdc_SetDACVOP(&RFdcInst, tile, block, requested_ua);
			printf("[DDS-DIAG][RFDC] SetDACVOP DAC%lu block%lu requested_uA=%lu status=%lu\r\n",
			       (unsigned long)tile, (unsigned long)block,
			       (unsigned long)requested_ua, (unsigned long)status);
			if (status != XRFDC_SUCCESS) return XRFDC_FAILURE;
			status = XRFdc_GetOutputCurr(&RFdcInst, tile, block, &actual_ua);
			printf("[DDS-DIAG][RFDC] GetOutputCurr DAC%lu block%lu actual_uA=%lu status=%lu\r\n",
			       (unsigned long)tile, (unsigned long)block,
			       (unsigned long)actual_ua, (unsigned long)status);
			if (status != XRFDC_SUCCESS) return XRFDC_FAILURE;
		}
	}

	report_dac_block_status(3U, 0U);
	report_dac_block_status(3U, 2U);
	return XRFDC_SUCCESS;
}

int main(void)
{
	int status;

	init_platform();
	diag_stage(0U, "BOOT: dds_q16 diagnostic application");
	printf("[DDS-DIAG] mode=%s build=%s %s\r\n",
	       DDS_DIAG_STATUS_ONLY ? "STATUS_ONLY" : "FULL_INIT",
	       __DATE__, __TIME__);

	diag_stage(10U, "Initialize LMK GPIO and PS SPI0");
	status = platform_init();
	printf("[DDS-DIAG] platform_init=%d\r\n", status);
	if (status != 0) {
		diag_stage(90U, "FAILED: platform initialization");
		return XRFDC_FAILURE;
	}

	diag_stage(20U, "Initialize RFDC driver");
	if (rfdc_initialize(WAVEFORM_RFDC_KEY) != XRFDC_SUCCESS) {
		diag_stage(91U, "FAILED: RFDC initialization");
		return XRFDC_FAILURE;
	}
	(void)report_rfdc_status("initial");
	report_dac_block_status(3U, 0U);
	report_dac_block_status(3U, 2U);

	if (DDS_DIAG_STATUS_ONLY != 0) {
		diag_stage(80U, "STATUS_ONLY: RFDC untouched; continue with WP2 network test");
		goto start_ethernet_server;
	}

	diag_stage(21U, "Shutdown all RFDC tiles");
	if ((set_all_tile_state(XRFDC_ADC_TILE, 0) != XRFDC_SUCCESS) ||
	    (set_all_tile_state(XRFDC_DAC_TILE, 0) != XRFDC_SUCCESS)) {
		diag_stage(92U, "FAILED: RFDC tile shutdown");
		return XRFDC_FAILURE;
	}
	(void)report_rfdc_status("after-shutdown");
	usleep(1000000U);

	if (configure_lmk() != XRFDC_SUCCESS) {
		diag_stage(93U, "FAILED: LMK configuration or PLL lock");
		return XRFDC_FAILURE;
	}
	diag_stage(33U, "LMK PLL1/PLL2 locked");
	usleep(1000000U);

	if (run_mts() != XRFDC_SUCCESS) {
		diag_stage(94U, "FAILED: RFDC startup or MTS");
		return XRFDC_FAILURE;
	}

	(void)report_rfdc_status("ready");
	printf("[DDS-DIAG] ADC_PATH_DEGRADED=%d\r\n", adc_path_degraded);

start_ethernet_server:
	diag_stage(48U, "Initialize GEM3/lwIP raw-mode network interface");
	if (ethernet_interface_init() != XST_SUCCESS) {
		diag_stage(95U, "FAILED: GEM3/PHY/lwIP initialization");
		return XST_FAILURE;
	}
#if !WAVEFORM_LAB_PLATFORM
	if (correction_device_adapter_init() != XST_SUCCESS) {
		diag_stage(97U, "FAILED: WP6 control ABI v2 required for hardware updates");
		return XST_FAILURE;
	}
#endif
	/* The 2025.2 XSA supplies all AXI addresses. A host-provisioned monotonic
	 * boot epoch is consumed once; missing/replayed identity leaves READY off.
	 * The new platform takes exclusive controller ownership and starts STOP. */
	{
		uint32_t waveform_epoch = 0;
		dpd_status_t epoch_status, bind_status;
		waveform_device_bind_nyquist(set_dac_nyquist);
		epoch_status = waveform_device_boot_epoch(&waveform_epoch);
		bind_status = waveform_device_init(waveform_epoch);
		waveform_tcp_server_attach_waveform_manager(waveform_device_manager());
		printf("[V1] epoch=%lu epoch_status=%lu bind_status=%lu; safe-stop resolving\r\n",
		       (unsigned long)waveform_epoch, (unsigned long)epoch_status, (unsigned long)bind_status);
	}
	waveform_tcp_server_attach_nyquist_setter(set_dac_nyquist);
	if (waveform_tcp_server_server_init() != XST_SUCCESS) {
		diag_stage(96U, "FAILED: TCP server initialization");
		return XST_FAILURE;
	}

	diag_stage(50U, "READY: WP7 TCP hardware-update server on port 5001; startup resolving");
	while (1) {
		ethernet_interface_poll();
		waveform_tcp_server_server_poll();
	}
}
