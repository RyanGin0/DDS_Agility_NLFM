#include "clock_chip_status.h"

/* LD2 is wired to PS SPI0 MISO on the audited board. While it is routed to
 * a status signal, sample all 24 received bits of harmless SPI READ frames.
 * Static low/high controls reject stuck, floating, inverted or wrong inputs.
 * The exact original non-inverted readback mode is restored on every exit
 * after a write attempt, before any ordinary register read is interpreted.
 */
static int sample_pin(spi_device *spi, uint8_t mux_type)
{
    unsigned int trial, byte;
    int all_low=1, all_high=1;
    if (spi_write24(spi,0x016E00U | mux_type)<0) return -1;
    usleep(100U);
    for (trial=0U; trial<16U; ++trial) {
        uint8_t data[3]={0x80U,0x06U,0U};
        if (spi_write_and_read(spi,data,3U)<0) return -1;
        for (byte=0U; byte<3U; ++byte) {
            if (data[byte]!=0U) all_low=0;
            if (data[byte]!=0xFFU) all_high=0;
        }
        usleep(20U);
    }
    return all_low ? 0 : (all_high ? 1 : 2);
}

int32_t lmk04828_read_lock_pins(spi_device *spi, uint32_t *flags)
{
    int result=-1, p1, p2, holdover, restore;
    uint32_t sampled=0U;
    if (spi==0 || flags==0) return -1;
    *flags=0U;
    if (spi_read24(spi,0x16EU)!=0x3B) return -1;
    if (sample_pin(spi,0x03U)!=0 || sample_pin(spi,0x04U)!=1) goto restore;
    p1=sample_pin(spi,0x0BU);
    p2=sample_pin(spi,0x13U);
    holdover=sample_pin(spi,0x23U);
    if (p1<0 || p2<0 || holdover<0) goto restore;
    if (p1==1) sampled|=LMK_PIN_PLL1_LOCK;
    if (p2==1) sampled|=LMK_PIN_PLL2_LOCK;
    if (holdover!=0) sampled|=LMK_PIN_HOLDOVER;
    result=0;
restore:
    restore=spi_write24(spi,0x016E3BU);
    usleep(100U);
    if (restore<0 || spi_read24(spi,0x16EU)!=0x3B) result=-1;
    if (result==0) *flags=sampled;
    return result;
}
