#ifndef CORRECTION_RAM_SELFTEST_H
#define CORRECTION_RAM_SELFTEST_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Frozen WP1/WP4 LUT geometry and wire/storage representation. */
#define DPD_LUT_MEMTEST_CHANNEL_COUNT UINT32_C(2)
#define DPD_LUT_MEMTEST_ENTRY_COUNT UINT32_C(65536)
#define DPD_LUT_MEMTEST_ENTRY_BYTES UINT32_C(4)
#define DPD_LUT_MEMTEST_CHANNEL_BYTES UINT32_C(0x40000)
#define DPD_LUT_MEMTEST_IMAGE_BYTES UINT32_C(0x80000)
#define DPD_LUT_MEMTEST_IDENTITY_ENTRY UINT32_C(0xFFFF0000)
#define DPD_LUT_MEMTEST_MMIO_OK 0
#define DPD_LUT_MEMTEST_INVALID_CHANNEL UINT32_MAX

typedef enum {
    DPD_LUT_MEMTEST_SUCCESS = 0,
    DPD_LUT_MEMTEST_ERROR_INVALID_ARGUMENT = -1,
    DPD_LUT_MEMTEST_ERROR_INVALID_MAP = -2,
    DPD_LUT_MEMTEST_ERROR_ADDRESS_OVERFLOW = -3,
    DPD_LUT_MEMTEST_ERROR_MMIO_READ = -4,
    DPD_LUT_MEMTEST_ERROR_MMIO_WRITE = -5,
    DPD_LUT_MEMTEST_ERROR_DATA_MISMATCH = -6,
    DPD_LUT_MEMTEST_ERROR_CRC_MISMATCH = -7,
    DPD_LUT_MEMTEST_ERROR_RESTORE = -8
} correction_ram_selftest_result_t;

/*
 * Each callback performs one ordered, non-cached transfer of exactly 1, 2,
 * or 4 bytes.  For 1/2-byte accesses value uses its least-significant byte(s).
 * The callback returns DPD_LUT_MEMTEST_MMIO_OK or a platform-specific status.
 */
typedef int (*correction_ram_selftest_read_fn)(void *context,
                                       uintptr_t address,
                                       size_t transfer_bytes,
                                       uint32_t *value);
typedef int (*correction_ram_selftest_write_fn)(void *context,
                                        uintptr_t address,
                                        size_t transfer_bytes,
                                        uint32_t value);

typedef struct {
    uintptr_t base_address[DPD_LUT_MEMTEST_CHANNEL_COUNT];
    uintptr_t high_address[DPD_LUT_MEMTEST_CHANNEL_COUNT];
    correction_ram_selftest_read_fn read;
    correction_ram_selftest_write_fn write;
    void *io_context;
} correction_ram_selftest_t;

typedef struct {
    uint32_t checks_completed;
    uint32_t restored;
    uintptr_t failure_address;
    uint32_t expected_word;
    uint32_t observed_word;
    int io_status;
} correction_ram_selftest_narrow_report_t;

typedef struct {
    uint32_t entries_per_channel;
    uint32_t expected_crc[DPD_LUT_MEMTEST_CHANNEL_COUNT];
    uint32_t readback_crc[DPD_LUT_MEMTEST_CHANNEL_COUNT];
    uint32_t expected_image_crc;
    uint32_t readback_image_crc;
    uint64_t write_count;
    uint64_t read_count;
    uint64_t mismatch_count;
    uint32_t first_mismatch_channel;
    uint32_t first_mismatch_entry;
    uint32_t first_expected_word;
    uint32_t first_observed_word;
    uint32_t io_channel;
    uint32_t io_entry;
    uintptr_t io_address;
    int io_status;
} correction_ram_selftest_full_report_t;

/*
 * The caller must pass address values from the generated hardware platform,
 * normally:
 *   XPAR_LFM_DPD_LUT_CH0_BASEADDR/HIGHADDR
 *   XPAR_LFM_DPD_LUT_CH1_BASEADDR/HIGHADDR
 * This module deliberately does not include xparameters.h and contains no
 * final physical address.  Each aperture must be exactly 0x40000 bytes.
 */
correction_ram_selftest_result_t correction_ram_selftest_init(
    correction_ram_selftest_t *memory_test,
    uintptr_t ch0_base,
    uintptr_t ch0_high,
    uintptr_t ch1_base,
    uintptr_t ch1_high,
    correction_ram_selftest_read_fn read,
    correction_ram_selftest_write_fn write,
    void *io_context);

/* Convenience initializer for direct volatile MMIO on standalone A53. */
correction_ram_selftest_result_t correction_ram_selftest_init_direct(
    correction_ram_selftest_t *memory_test,
    uintptr_t ch0_base,
    uintptr_t ch0_high,
    uintptr_t ch1_base,
    uintptr_t ch1_high);

correction_ram_selftest_result_t correction_ram_selftest_entry_address(
    const correction_ram_selftest_t *memory_test,
    unsigned channel,
    uint32_t entry_index,
    uintptr_t *address);

uint32_t correction_ram_selftest_pack_entry(uint16_t amplitude_uq0_16,
                                    uint16_t phase_u16);
void correction_ram_selftest_word_to_le_bytes(uint32_t word, uint8_t bytes[4]);
uint32_t correction_ram_selftest_crc32_iso_hdlc(const uint8_t *bytes,
                                        size_t length);

/* Public direct callbacks also make A53 byte/halfword code generation auditable. */
int correction_ram_selftest_direct_read(void *context,
                                uintptr_t address,
                                size_t transfer_bytes,
                                uint32_t *value);
int correction_ram_selftest_direct_write(void *context,
                                 uintptr_t address,
                                 size_t transfer_bytes,
                                 uint32_t value);

/*
 * Destructively exercises entry_index and entry_index+1, then restores both.
 * entry_index must be 0..65534.  The sequence covers all four byte lanes,
 * both naturally aligned halfword lanes, and the next-entry byte boundary.
 */
correction_ram_selftest_result_t correction_ram_selftest_verify_narrow_mapping(
    const correction_ram_selftest_t *memory_test,
    unsigned channel,
    uint32_t entry_index,
    correction_ram_selftest_narrow_report_t *report);

/*
 * Programs CH0 then CH1 using aligned 32-bit writes, reads both back in the
 * same order, compares every word, and computes channel plus concatenated
 * image CRC-32/ISO-HDLC over each word's little-endian byte sequence.
 */
correction_ram_selftest_result_t correction_ram_selftest_program_and_verify(
    const correction_ram_selftest_t *memory_test,
    const uint32_t *const channel_entries[DPD_LUT_MEMTEST_CHANNEL_COUNT],
    uint32_t entries_per_channel,
    correction_ram_selftest_full_report_t *report);

#ifdef __cplusplus
}
#endif

#endif
