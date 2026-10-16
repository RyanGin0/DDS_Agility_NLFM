/******************************************************************************/
/***************************** Include Files **********************************/
/******************************************************************************/
#include "clock_chip_spi.h"
#include "xgpiops.h"
#include <stdio.h>



static XSpiPs_Config 	*spi_config;
static XSpiPs			spi_instance, spi_instance_id0;


spi_device lmk04828_spi = {
	WAVEFORM_SPI_BASEADDR,	// generated SPI0 base address
	WAVEFORM_SPI_DEVICE_INDEX,	// diagnostic controller index, not a driver lookup key
	6, 							// chip_select bit set 0 select channel
	0, 							// cpha
	0, 							// cpol
	0							// id_no
};

uint32_t lmk04828_init_data[] = {
		0x000090,
		0x000010,
		0x000200,
		0x000306,
		0x0004D0,
		0x00055B,
		0x000600,
		0x000C51,
		0x000D04,
		0x010006,
		0x010155,
		0x010255,
		0x010300,
		0x010422,
		0x010500,
		0x0106F0,
		0x010755,
		0x010806,
		0x010955,
		0x010A55,
		0x010B00,
		0x010C22,
		0x010D00,
		0x010EF0,
		0x010F55,
		0x011006,
		0x011155,
		0x011255,
		0x011300,
		0x011422,
		0x011500,
		0x0116F0,
		0x011755,
		0x011806,
		0x011955,
		0x011A55,
		0x011B00,
		0x011C22,
		0x011D00,
		0x011EF0,
		0x011F55,
		0x012006,
		0x012155,
		0x012255,
		0x012300,
		0x012422,
		0x012500,
		0x0126F0,
		0x012755,
		0x012806,
		0x012955,
		0x012A55,
		0x012B00,
		0x012C22,
		0x012D00,
		0x012EF0,
		0x012F55,
		0x013006,
		0x013155,
		0x013255,
		0x013300,
		0x013422,
		0x013500,
		0x0136F0,
		0x013755,
		0x013800,
		0x013903,
		0x013A01,
		0x013BE0,
		0x013C00,
		0x013D08,
		0x013E03,
		0x013F00,
		0x014003,
		0x014100,
		0x014200,
		0x014351,
		0x0144FF,
		0x01457F,
		0x014620,
		0x01472F,
		0x014802,
		0x014942,
		0x014A02,
		0x014B16,
		0x014C00,
		0x014D00,
		0x014EC0,
		0x014F7F,
		0x015003,
		0x015102,
		0x015200,
		0x015300,
		0x015478,
		0x015500,
		0x015678,
		0x015700,
		0x01580A,
		0x015900,
		0x015A64,
		0x015BD4,
		0x015C20,
		0x015D00,
		0x015E00,
		/* Route PLL1&PLL2 DLD to LD1 so register 0x183 is valid while
		 * LD2 remains assigned to four-wire SPI readback (0x16E = 0x3B). */
		0x015F1C,
		0x016000,
		0x016101,
		0x016244,
		0x016300,
		0x016400,
		0x01650C,
		0x0171AA,
		0x017202,
		0x017C15,
		0x017D33,
		0x016600,
		0x016700,
		0x01680C,
		0x016959,
		0x016A20,
		0x016B00,
		0x016C00,
		0x016D00,
		/* LD2 carries four-wire SPI readback. Use non-inverting push-pull;
		 * 0x3C inverted every returned bit and reversed the PLL lock result. */
		0x016E3B,
		0x017300,
		0x018200,
		0x018300,
		0x018400,
		0x018500,
		0x018800,
		0x018900,
		0x018A00,
		0x018B00,
		0x1FFD00,
		0x1FFE00,
		0x1FFF53,

//		0x000090,
//		0x000010,
//		0x000200,
//		0x000306,
//		0x0004D0,
//		0x00055B,
//		0x000600,
//		0x000C51,
//		0x000D04,
//		0x010006,
//		0x010155,
//		0x010255,
//		0x010300,
//		0x010422,
//		0x010500,
//		0x0106F0,
//		0x010755,
//		0x010806,
//		0x010955,
//		0x010A55,
//		0x010B00,
//		0x010C22,
//		0x010D00,
//		0x010EF0,
//		0x010F55,
//		0x011006,
//		0x011155,
//		0x011255,
//		0x011300,
//		0x011422,
//		0x011500,
//		0x0116F0,
//		0x011755,
//		0x011806,
//		0x011955,
//		0x011A55,
//		0x011B00,
//		0x011C22,
//		0x011D00,
//		0x011EF0,
//		0x011F55,
//		0x012006,
//		0x012155,
//		0x012255,
//		0x012300,
//		0x012422,
//		0x012500,
//		0x0126F0,
//		0x012755,
//		0x012806,
//		0x012955,
//		0x012A55,
//		0x012B00,
//		0x012C22,
//		0x012D00,
//		0x012EF0,
//		0x012F55,
//		0x013006,
//		0x013155,
//		0x013255,
//		0x013300,
//		0x013422,
//		0x013500,
//		0x0136F0,
//		0x013755,
//		0x013800,
//		0x013903,
//		0x013A01,
//		0x013BE0,
//		0x013C00,
//		0x013D08,
//		0x013E03,
//		0x013F00,
//		0x014003,
//		0x014100,
//		0x014200,
//		0x014351,
//		0x0144FF,
//		0x01457F,
//		0x014620,
//		0x01472F,
//		0x014802,
//		0x014942,
//		0x014A02,
//		0x014B32,
//		0x014C00,
//		0x014D00,
//		0x014EC0,
//		0x014F7F,
//		0x015003,
//		0x01510F,
//		0x015200,
//		0x015300,
//		0x015478,
//		0x015500,
//		0x015678,
//		0x01570C,
//		0x015864,
//		0x015903,
//		0x015AE8,
//		0x015BD4,
//		0x015C20,
//		0x015D00,
//		0x015E00,
//		0x015F0C,//B,
//		0x016000,
//		0x016101,
//		0x016224,
//		0x016300,
//		0x016400,
//		0x01650C,
//		0x0171AA,
//		0x017202,
//		0x017C15,
//		0x017D33,
//		0x016600,
//		0x016700,
//		0x01680C,
//		0x016959,
//		0x016A20,
//		0x016B00,
//		0x016C00,
//		0x016D00,
//		0x016E3C,//14,
//		0x017300,
//		0x018200,
//		0x018300,
//		0x018400,
//		0x018500,
//		0x018800,
//		0x018900,
//		0x018A00,
//		0x018B00,
//		0x1FFD00,
//		0x1FFE00,
//		0x1FFF53


		};

int32_t spi_write_and_read(spi_device *dev, uint8_t *data, uint8_t bytes_number)
{
	uint32_t initss;
	int32_t status;
	spi_instance = spi_instance_id0 ;
	initss = XSpiPs_ReadReg(dev->base_address, XSPIPS_CR_OFFSET);
	initss = initss & (uint32_t)(~XSPIPS_CR_SSCTRL_MASK);
	initss = initss | (0x7 << XSPIPS_CR_SSCTRL_SHIFT);
	XSpiPs_WriteReg(dev->base_address, XSPIPS_CR_OFFSET, initss);

	status = XSpiPs_SetOptions(&spi_instance, XSPIPS_MASTER_OPTION |
			XSPIPS_DECODE_SSELECT_OPTION | XSPIPS_FORCE_SSELECT_OPTION |
			((dev->cpol == 1) ? XSPIPS_CLK_ACTIVE_LOW_OPTION : 0) |
			((dev->cpha == 1) ? XSPIPS_CLK_PHASE_1_OPTION : 0));
	if (status != 0)
		return -1;

	status = XSpiPs_SetSlaveSelect(&spi_instance, (uint8_t) 0x7);
	if (status != 0)
		return -1;

	status = XSpiPs_SetClkPrescaler(&spi_instance, XSPIPS_CLK_PRESCALE_64);
	if (status != 0)
		return -1;

	status = XSpiPs_SetSlaveSelect(&spi_instance, (uint8_t)dev->chip_select);
	if (status != 0)
		return -1;
/////////////////////////////////////////sendbuf  rev buf
	status = XSpiPs_PolledTransfer(&spi_instance, data, data, bytes_number);
	(void)XSpiPs_SetSlaveSelect(&spi_instance, (uint8_t)0x7);
	if (status != 0)
		return -1;

	return 0;
}



int32_t spi_write32(spi_device *spi, uint32_t val) {
	uint8_t buf[4];
	int32_t ret;
	uint32_t cmd = val;

	buf[0] = cmd >> 24;
	buf[1] = cmd >> 16;
	buf[2] = cmd >> 8;
	buf[3] = cmd & 0xFF;

	ret = spi_write_and_read(spi, buf, 4);
	return ret;
}

int32_t spi_write24(spi_device *spi, uint32_t val) {
	uint8_t buf[3];
	int32_t ret;
	uint32_t cmd = val;

	buf[0] = cmd >> 16;
	buf[1] = cmd >> 8;
	buf[2] = cmd & 0xFF;

	ret = spi_write_and_read(spi, buf, 3);
	return ret;
}

int32_t ad9520_spi_readm(spi_device *spi, uint32_t reg,
		uint8_t *rbuf)
{
	uint8_t buf[3];
	int32_t ret;
	uint16_t cmd;

	cmd = 0x8000 | (reg & 0x7FF);
	buf[0] = cmd >> 8;
	buf[1] = cmd & 0xFF;
	buf[2] = 0;
//	buf[3] = 0;
	ret = spi_write_and_read(spi, buf, 3);
	rbuf[0] = buf[2];
	return ret;
}

int32_t spi_read24(spi_device *spi, uint32_t reg) {
	uint8_t buf[2];
	int32_t ret;

	ret = ad9520_spi_readm(spi, reg, buf);
	if (ret < 0)
		return ret;
	return (uint8_t)buf[0];
}


int32_t lmk04828_init(spi_device *spi) {
	int ret;
	int i;


	uint8_t val;

	ret = spi_write24(spi, lmk04828_init_data[0]);
	if (ret < 0)
		return ret;
	sleep(1);
	for (i = 1; i < ARRAY_SIZE(lmk04828_init_data); i++) {
		ret = spi_write24(spi, lmk04828_init_data[i]);
		if (ret < 0)
			return ret;
		/* sleep() truncates fractional seconds; use an explicit settling delay. */
		usleep(100U);
	}
	xil_printf("rf:%d,total register number=%d\n", spi->device_id+1, i);
    val = spi_read24(spi, 6);
	printf("rf:%d,lmk04828_reg[6]=%x\n", spi->device_id+1, val);
	return ret;
}

int32_t lmk04828_update_sysref_pulse(spi_device *spi) {
	int ret;
	ret = spi_write24(spi, 0x0144FF);
	ret = spi_write24(spi, 0x014352);
	ret = spi_write24(spi, 0x013902);
	return ret;
}

int32_t lmk04828_set_sysref_shots(spi_device *spi, uint32_t mode) {
	int ret;
	ret = spi_write24(spi, 0x013E00 | (mode & 0x3));
	return ret;
}


int32_t spi_init(WAVEFORM_DRIVER_KEY device_id, XSpiPs *spi_instance)
{
	#ifdef _XPARAMETERS_PS_H_
	spi_config = XSpiPs_LookupConfig(device_id);
	if (spi_config == NULL)
		return -1;

	if (XSpiPs_CfgInitialize(spi_instance, spi_config, spi_config->BaseAddress) != 0)
		return -1;
	#endif
	return 0;
}




#define GPIO_DEVICE_ID  	WAVEFORM_GPIO_KEY



XGpioPs_Config	*gpio_config;
XGpioPs			gpio_instance;
static XSpiPs_Config 	*spi_config;
#define IO_OUTPUT           1
#define IO_INPUT            0

/***************************************************************************//**
 * @brief gpio_set_value
 *******************************************************************************/
int32_t gpio_set_value(uint8_t gpio, uint8_t value)
{
	XGpioPs_WritePin(&gpio_instance, gpio, value);

	return 0;
}

int32_t gpio_get_value(uint8_t gpio)
{
	return (int32_t)XGpioPs_ReadPin(&gpio_instance, gpio);
}

/***************************************************************************//**
 * @brief gpio_init
 *******************************************************************************/
int32_t gpio_init(WAVEFORM_DRIVER_KEY device_id)
{
	gpio_config = XGpioPs_LookupConfig(device_id);
	if (gpio_config == NULL)
		return -1;
	if (XGpioPs_CfgInitialize(&gpio_instance, gpio_config,
	                          gpio_config->BaseAddr) != 0)
		return -1;

	 XGpioPs_SetDirectionPin(&gpio_instance,LMK_REF_SELECT0, IO_OUTPUT);
	 XGpioPs_SetDirectionPin(&gpio_instance,LMK_REF_SELECT1, IO_OUTPUT);
	 XGpioPs_SetDirectionPin(&gpio_instance,LMK_RESET, IO_OUTPUT);
	 XGpioPs_SetDirectionPin(&gpio_instance,LMK_SYNC, IO_OUTPUT);
//	 XGpioPs_SetDirectionPin(&gpio_instance,LMK_STATUS0, IO_INPUT);
	 XGpioPs_SetOutputEnablePin(&gpio_instance,LMK_REF_SELECT0, 1);
	 XGpioPs_SetOutputEnablePin(&gpio_instance,LMK_REF_SELECT1, 1);
	 XGpioPs_SetOutputEnablePin(&gpio_instance,LMK_RESET, 1);
	 XGpioPs_SetOutputEnablePin(&gpio_instance,LMK_SYNC, 1);
	 gpio_set_value(LMK_RESET, 1);
	 gpio_set_value(LMK_SYNC, 0);

	return 0;
}




int32_t platform_init(void)
{
	int32_t status;

	status = gpio_init(GPIO_DEVICE_ID);
	if (status < 0)
		return status;
//	gpio_platform_init();
	status = spi_init(WAVEFORM_SPI_KEY, &spi_instance_id0);
	if (status < 0)
		return status;
//	spi_init(XPAR_PSU_SPI_1_DEVICE_ID, &spi_instance_id1);


	return 0;
}
