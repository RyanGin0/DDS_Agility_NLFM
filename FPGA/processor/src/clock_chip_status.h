#ifndef CLOCK_CHIP_STATUS_H
#define CLOCK_CHIP_STATUS_H
#include "clock_chip_spi.h"
#define LMK_PIN_PLL1_LOCK 1U
#define LMK_PIN_PLL2_LOCK 2U
#define LMK_PIN_HOLDOVER 4U
/* Startup-only; exclusive SPI owner. No PLL/divider or RFDC writes.
 * Returns flags only after static-low/high controls and restoration succeed.
 * Mixed DLD samples count as not locked; mixed holdover counts as holdover.
 */
int32_t lmk04828_read_lock_pins(spi_device *spi, uint32_t *flags);
#endif
