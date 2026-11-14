#ifndef CLOCK_CHIP_SPI_H
#define CLOCK_CHIP_SPI_H
#include <stdint.h>
#include <xspips.h>
#include <sleep.h>
#include "xparameters.h"
#include "processor_device_tree.h"


#define GPIO_OFFSET			78

#define LMK_REF_SELECT0	    GPIO_OFFSET + 0
#define LMK_REF_SELECT1   	GPIO_OFFSET + 1
#define LMK_RESET	        GPIO_OFFSET + 2
#define LMK_SYNC            GPIO_OFFSET + 3

#define Y1	          GPIO_OFFSET + 4
#define Y2            GPIO_OFFSET + 5




#define ARRAY_SIZE(ar)		(sizeof(ar)/sizeof(ar[0]))

typedef struct {
	uint32_t	base_address;
	uint32_t	device_id;
	uint8_t		chip_select;
	uint32_t	cpha;
	uint32_t	cpol;
	uint8_t		id_no;
} spi_device;

int32_t spi_write_and_read(spi_device *dev, uint8_t *data, uint8_t bytes_number);
int32_t spi_write24(spi_device *spi, uint32_t val);
int32_t spi_write32(spi_device *spi, uint32_t val);
int32_t spi_read24(spi_device *spi, uint32_t reg);
int32_t lmk01010_init(spi_device *spi);
int32_t lmk01010_2594divinit(spi_device *spi);
int32_t lmk2594_init(spi_device *spi);
int32_t lmk04828_init(spi_device *spi);
int32_t lmk04828_update_sysref_pulse(spi_device *spi);
int32_t lmk04828_set_sysref_shots(spi_device *spi, uint32_t mode);
int32_t spi_init(WAVEFORM_DRIVER_KEY device_id, XSpiPs *spi_instance);
int32_t gpio_set_value(uint8_t gpio, uint8_t value);
int32_t gpio_get_value(uint8_t gpio);
int32_t platform_init(void);



#endif /* CLOCK_CHIP_SPI_H */
