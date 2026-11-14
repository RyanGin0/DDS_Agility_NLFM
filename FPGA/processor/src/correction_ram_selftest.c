#include "correction_ram_selftest.h"

#include <stdatomic.h>
#include <string.h>

typedef struct {
    uint32_t value;
} crc32_state_t;

static void mmio_barrier(void)
{
#if defined(__aarch64__) || defined(__arm__)
    __asm__ volatile("dmb sy" ::: "memory");
#else
    atomic_signal_fence(memory_order_seq_cst);
#endif
}

static int aperture_end(uintptr_t base, uintptr_t *expected_high)
{
    uintptr_t last_offset =
        (uintptr_t)DPD_LUT_MEMTEST_CHANNEL_BYTES - (uintptr_t)1u;

    if (base > UINTPTR_MAX - last_offset) {
        return 0;
    }
    *expected_high = base + last_offset;
    return 1;
}

static void crc32_begin(crc32_state_t *state)
{
    state->value = UINT32_C(0xFFFFFFFF);
}

static void crc32_add_byte(crc32_state_t *state, uint8_t byte)
{
    unsigned bit;

    state->value ^= byte;
    for (bit = 0u; bit < 8u; ++bit) {
        state->value = (state->value >> 1u) ^
            (UINT32_C(0xEDB88320) &
             (uint32_t)(0u - (state->value & 1u)));
    }
}

static void crc32_add_word_le(crc32_state_t *state, uint32_t word)
{
    unsigned byte_index;

    for (byte_index = 0u; byte_index < 4u; ++byte_index) {
        crc32_add_byte(state,
                       (uint8_t)(word >> (8u * byte_index)));
    }
}

static uint32_t crc32_finish(const crc32_state_t *state)
{
    return ~state->value;
}

static int transfer_is_valid(uintptr_t address, size_t transfer_bytes)
{
    if (transfer_bytes == 1u) {
        return 1;
    }
    if (transfer_bytes == 2u) {
        return (address & (uintptr_t)1u) == 0u;
    }
    if (transfer_bytes == 4u) {
        return (address & (uintptr_t)3u) == 0u;
    }
    return 0;
}

static correction_ram_selftest_result_t read_transfer(
    const correction_ram_selftest_t *memory_test,
    uintptr_t address,
    size_t transfer_bytes,
    uint32_t *value,
    int *io_status)
{
    int status;

    if ((memory_test == NULL) || (memory_test->read == NULL) ||
        (value == NULL) || !transfer_is_valid(address, transfer_bytes)) {
        return DPD_LUT_MEMTEST_ERROR_INVALID_ARGUMENT;
    }
    status = memory_test->read(memory_test->io_context, address,
                               transfer_bytes, value);
    if (io_status != NULL) {
        *io_status = status;
    }
    return status == DPD_LUT_MEMTEST_MMIO_OK
        ? DPD_LUT_MEMTEST_SUCCESS
        : DPD_LUT_MEMTEST_ERROR_MMIO_READ;
}

static correction_ram_selftest_result_t write_transfer(
    const correction_ram_selftest_t *memory_test,
    uintptr_t address,
    size_t transfer_bytes,
    uint32_t value,
    int *io_status)
{
    int status;

    if ((memory_test == NULL) || (memory_test->write == NULL) ||
        !transfer_is_valid(address, transfer_bytes)) {
        return DPD_LUT_MEMTEST_ERROR_INVALID_ARGUMENT;
    }
    status = memory_test->write(memory_test->io_context, address,
                                transfer_bytes, value);
    if (io_status != NULL) {
        *io_status = status;
    }
    return status == DPD_LUT_MEMTEST_MMIO_OK
        ? DPD_LUT_MEMTEST_SUCCESS
        : DPD_LUT_MEMTEST_ERROR_MMIO_WRITE;
}

correction_ram_selftest_result_t correction_ram_selftest_init(
    correction_ram_selftest_t *memory_test,
    uintptr_t ch0_base,
    uintptr_t ch0_high,
    uintptr_t ch1_base,
    uintptr_t ch1_high,
    correction_ram_selftest_read_fn read,
    correction_ram_selftest_write_fn write,
    void *io_context)
{
    uintptr_t expected_ch0_high;
    uintptr_t expected_ch1_high;

    if ((memory_test == NULL) || (read == NULL) || (write == NULL)) {
        return DPD_LUT_MEMTEST_ERROR_INVALID_ARGUMENT;
    }
    if (((ch0_base | ch1_base) & (uintptr_t)3u) != 0u) {
        return DPD_LUT_MEMTEST_ERROR_INVALID_MAP;
    }
    if (!aperture_end(ch0_base, &expected_ch0_high) ||
        !aperture_end(ch1_base, &expected_ch1_high)) {
        return DPD_LUT_MEMTEST_ERROR_ADDRESS_OVERFLOW;
    }
    if ((ch0_high != expected_ch0_high) ||
        (ch1_high != expected_ch1_high)) {
        return DPD_LUT_MEMTEST_ERROR_INVALID_MAP;
    }
    if (!((ch0_high < ch1_base) || (ch1_high < ch0_base))) {
        return DPD_LUT_MEMTEST_ERROR_INVALID_MAP;
    }

    memory_test->base_address[0] = ch0_base;
    memory_test->base_address[1] = ch1_base;
    memory_test->high_address[0] = ch0_high;
    memory_test->high_address[1] = ch1_high;
    memory_test->read = read;
    memory_test->write = write;
    memory_test->io_context = io_context;
    return DPD_LUT_MEMTEST_SUCCESS;
}

correction_ram_selftest_result_t correction_ram_selftest_init_direct(
    correction_ram_selftest_t *memory_test,
    uintptr_t ch0_base,
    uintptr_t ch0_high,
    uintptr_t ch1_base,
    uintptr_t ch1_high)
{
    return correction_ram_selftest_init(
        memory_test, ch0_base, ch0_high, ch1_base, ch1_high,
        correction_ram_selftest_direct_read, correction_ram_selftest_direct_write, NULL);
}

correction_ram_selftest_result_t correction_ram_selftest_entry_address(
    const correction_ram_selftest_t *memory_test,
    unsigned channel,
    uint32_t entry_index,
    uintptr_t *address)
{
    uintptr_t byte_offset;

    if ((memory_test == NULL) || (address == NULL) ||
        (channel >= DPD_LUT_MEMTEST_CHANNEL_COUNT) ||
        (entry_index >= DPD_LUT_MEMTEST_ENTRY_COUNT)) {
        return DPD_LUT_MEMTEST_ERROR_INVALID_ARGUMENT;
    }
    byte_offset = (uintptr_t)entry_index *
                  (uintptr_t)DPD_LUT_MEMTEST_ENTRY_BYTES;
    *address = memory_test->base_address[channel] + byte_offset;
    return DPD_LUT_MEMTEST_SUCCESS;
}

uint32_t correction_ram_selftest_pack_entry(uint16_t amplitude_uq0_16,
                                    uint16_t phase_u16)
{
    return ((uint32_t)amplitude_uq0_16 << 16u) |
           (uint32_t)phase_u16;
}

void correction_ram_selftest_word_to_le_bytes(uint32_t word, uint8_t bytes[4])
{
    if (bytes != NULL) {
        bytes[0] = (uint8_t)word;
        bytes[1] = (uint8_t)(word >> 8u);
        bytes[2] = (uint8_t)(word >> 16u);
        bytes[3] = (uint8_t)(word >> 24u);
    }
}

uint32_t correction_ram_selftest_crc32_iso_hdlc(const uint8_t *bytes,
                                        size_t length)
{
    crc32_state_t state;
    size_t index;

    if ((bytes == NULL) && (length != 0u)) {
        return 0u;
    }
    crc32_begin(&state);
    for (index = 0u; index < length; ++index) {
        crc32_add_byte(&state, bytes[index]);
    }
    return crc32_finish(&state);
}

int correction_ram_selftest_direct_read(void *context,
                                uintptr_t address,
                                size_t transfer_bytes,
                                uint32_t *value)
{
    (void)context;
    if ((value == NULL) || !transfer_is_valid(address, transfer_bytes)) {
        return -1;
    }

    mmio_barrier();
    switch (transfer_bytes) {
    case 1u:
        *value = *(const volatile uint8_t *)address;
        break;
    case 2u:
        *value = *(const volatile uint16_t *)address;
        break;
    case 4u:
        *value = *(const volatile uint32_t *)address;
        break;
    default:
        return -1;
    }
    mmio_barrier();
    return DPD_LUT_MEMTEST_MMIO_OK;
}

int correction_ram_selftest_direct_write(void *context,
                                 uintptr_t address,
                                 size_t transfer_bytes,
                                 uint32_t value)
{
    (void)context;
    if (!transfer_is_valid(address, transfer_bytes)) {
        return -1;
    }

    mmio_barrier();
    switch (transfer_bytes) {
    case 1u:
        *(volatile uint8_t *)address = (uint8_t)value;
        break;
    case 2u:
        *(volatile uint16_t *)address = (uint16_t)value;
        break;
    case 4u:
        *(volatile uint32_t *)address = value;
        break;
    default:
        return -1;
    }
    mmio_barrier();
    return DPD_LUT_MEMTEST_MMIO_OK;
}

static correction_ram_selftest_result_t narrow_read_expect(
    const correction_ram_selftest_t *memory_test,
    uintptr_t address,
    uint32_t expected,
    correction_ram_selftest_narrow_report_t *report)
{
    uint32_t observed = 0u;
    correction_ram_selftest_result_t result;

    result = read_transfer(memory_test, address, 4u, &observed,
                           &report->io_status);
    report->failure_address = address;
    report->expected_word = expected;
    report->observed_word = observed;
    if (result != DPD_LUT_MEMTEST_SUCCESS) {
        return result;
    }
    report->checks_completed++;
    if (observed != expected) {
        return DPD_LUT_MEMTEST_ERROR_DATA_MISMATCH;
    }
    return DPD_LUT_MEMTEST_SUCCESS;
}

static correction_ram_selftest_result_t narrow_write(
    const correction_ram_selftest_t *memory_test,
    uintptr_t address,
    size_t transfer_bytes,
    uint32_t value,
    correction_ram_selftest_narrow_report_t *report)
{
    correction_ram_selftest_result_t result =
        write_transfer(memory_test, address, transfer_bytes, value,
                       &report->io_status);

    if (result != DPD_LUT_MEMTEST_SUCCESS) {
        report->failure_address = address;
    }
    return result;
}

correction_ram_selftest_result_t correction_ram_selftest_verify_narrow_mapping(
    const correction_ram_selftest_t *memory_test,
    unsigned channel,
    uint32_t entry_index,
    correction_ram_selftest_narrow_report_t *report)
{
    static const uint8_t byte_values[4] = {
        UINT8_C(0xA1), UINT8_C(0xB2),
        UINT8_C(0xC3), UINT8_C(0xD4)
    };
    uintptr_t first_address;
    uintptr_t second_address;
    uint32_t original[2] = {0u, 0u};
    uint32_t expected_first = UINT32_C(0x44332211);
    uint32_t expected_second = UINT32_C(0x88776655);
    correction_ram_selftest_result_t result;
    correction_ram_selftest_result_t primary_result = DPD_LUT_MEMTEST_SUCCESS;
    unsigned lane;
    int originals_valid = 0;

    if (report == NULL) {
        return DPD_LUT_MEMTEST_ERROR_INVALID_ARGUMENT;
    }
    memset(report, 0, sizeof(*report));
    if ((memory_test == NULL) ||
        (channel >= DPD_LUT_MEMTEST_CHANNEL_COUNT) ||
        (entry_index >= DPD_LUT_MEMTEST_ENTRY_COUNT - 1u)) {
        return DPD_LUT_MEMTEST_ERROR_INVALID_ARGUMENT;
    }
    result = correction_ram_selftest_entry_address(
        memory_test, channel, entry_index, &first_address);
    if (result != DPD_LUT_MEMTEST_SUCCESS) {
        return result;
    }
    second_address = first_address + DPD_LUT_MEMTEST_ENTRY_BYTES;

    result = read_transfer(memory_test, first_address, 4u, &original[0],
                           &report->io_status);
    if (result != DPD_LUT_MEMTEST_SUCCESS) {
        report->failure_address = first_address;
        return result;
    }
    result = read_transfer(memory_test, second_address, 4u, &original[1],
                           &report->io_status);
    if (result != DPD_LUT_MEMTEST_SUCCESS) {
        report->failure_address = second_address;
        return result;
    }
    originals_valid = 1;

#define NARROW_TRY(expression)                 \
    do {                                       \
        result = (expression);                 \
        if (result != DPD_LUT_MEMTEST_SUCCESS) { \
            primary_result = result;           \
            goto restore_entries;              \
        }                                      \
    } while (0)

    NARROW_TRY(narrow_write(memory_test, first_address, 4u,
                            expected_first, report));
    NARROW_TRY(narrow_write(memory_test, second_address, 4u,
                            expected_second, report));
    NARROW_TRY(narrow_read_expect(memory_test, first_address,
                                  expected_first, report));
    NARROW_TRY(narrow_read_expect(memory_test, second_address,
                                  expected_second, report));

    for (lane = 0u; lane < 4u; ++lane) {
        uint32_t mask = UINT32_C(0xFF) << (8u * lane);

        NARROW_TRY(narrow_write(memory_test, first_address + lane, 1u,
                                byte_values[lane], report));
        expected_first = (expected_first & ~mask) |
                         ((uint32_t)byte_values[lane] << (8u * lane));
        NARROW_TRY(narrow_read_expect(memory_test, first_address,
                                      expected_first, report));
    }

    NARROW_TRY(narrow_write(memory_test, second_address, 1u,
                            UINT8_C(0xE5), report));
    expected_second = (expected_second & UINT32_C(0xFFFFFF00)) |
                      UINT32_C(0xE5);
    NARROW_TRY(narrow_read_expect(memory_test, first_address,
                                  expected_first, report));
    NARROW_TRY(narrow_read_expect(memory_test, second_address,
                                  expected_second, report));

    NARROW_TRY(narrow_write(memory_test, first_address, 2u,
                            UINT16_C(0x0617), report));
    expected_first = (expected_first & UINT32_C(0xFFFF0000)) |
                     UINT32_C(0x0617);
    NARROW_TRY(narrow_read_expect(memory_test, first_address,
                                  expected_first, report));
    NARROW_TRY(narrow_write(memory_test, first_address + 2u, 2u,
                            UINT16_C(0x2839), report));
    expected_first = UINT32_C(0x28390000) |
                     (expected_first & UINT32_C(0xFFFF));
    NARROW_TRY(narrow_read_expect(memory_test, first_address,
                                  expected_first, report));

    NARROW_TRY(narrow_write(memory_test, second_address, 2u,
                            UINT16_C(0x4A5B), report));
    expected_second = (expected_second & UINT32_C(0xFFFF0000)) |
                      UINT32_C(0x4A5B);
    NARROW_TRY(narrow_read_expect(memory_test, second_address,
                                  expected_second, report));
    NARROW_TRY(narrow_write(memory_test, second_address + 2u, 2u,
                            UINT16_C(0x6C7D), report));
    expected_second = UINT32_C(0x6C7D0000) |
                      (expected_second & UINT32_C(0xFFFF));
    NARROW_TRY(narrow_read_expect(memory_test, second_address,
                                  expected_second, report));
    NARROW_TRY(narrow_read_expect(memory_test, first_address,
                                  expected_first, report));

restore_entries:
    if (originals_valid != 0) {
        correction_ram_selftest_result_t restore_result;

        restore_result = narrow_write(memory_test, first_address, 4u,
                                      original[0], report);
        if (restore_result == DPD_LUT_MEMTEST_SUCCESS) {
            restore_result = narrow_write(memory_test, second_address, 4u,
                                          original[1], report);
        }
        if (restore_result == DPD_LUT_MEMTEST_SUCCESS) {
            restore_result = narrow_read_expect(memory_test, first_address,
                                                original[0], report);
        }
        if (restore_result == DPD_LUT_MEMTEST_SUCCESS) {
            restore_result = narrow_read_expect(memory_test, second_address,
                                                original[1], report);
        }
        if (restore_result == DPD_LUT_MEMTEST_SUCCESS) {
            report->restored = 1u;
        } else if (primary_result == DPD_LUT_MEMTEST_SUCCESS) {
            primary_result = DPD_LUT_MEMTEST_ERROR_RESTORE;
        }
    }
#undef NARROW_TRY
    return primary_result;
}

static void record_full_io_error(correction_ram_selftest_full_report_t *report,
                                 unsigned channel,
                                 uint32_t entry,
                                 uintptr_t address,
                                 int io_status)
{
    report->io_channel = channel;
    report->io_entry = entry;
    report->io_address = address;
    report->io_status = io_status;
}

correction_ram_selftest_result_t correction_ram_selftest_program_and_verify(
    const correction_ram_selftest_t *memory_test,
    const uint32_t *const channel_entries[DPD_LUT_MEMTEST_CHANNEL_COUNT],
    uint32_t entries_per_channel,
    correction_ram_selftest_full_report_t *report)
{
    crc32_state_t expected_channel[DPD_LUT_MEMTEST_CHANNEL_COUNT];
    crc32_state_t readback_channel[DPD_LUT_MEMTEST_CHANNEL_COUNT];
    crc32_state_t expected_image;
    crc32_state_t readback_image;
    unsigned channel;
    uint32_t entry;

    if (report == NULL) {
        return DPD_LUT_MEMTEST_ERROR_INVALID_ARGUMENT;
    }
    memset(report, 0, sizeof(*report));
    report->first_mismatch_channel = DPD_LUT_MEMTEST_INVALID_CHANNEL;
    report->io_channel = DPD_LUT_MEMTEST_INVALID_CHANNEL;
    report->first_mismatch_entry = UINT32_MAX;
    report->io_entry = UINT32_MAX;

    if ((memory_test == NULL) || (channel_entries == NULL) ||
        (channel_entries[0] == NULL) || (channel_entries[1] == NULL) ||
        (entries_per_channel == 0u) ||
        (entries_per_channel > DPD_LUT_MEMTEST_ENTRY_COUNT)) {
        return DPD_LUT_MEMTEST_ERROR_INVALID_ARGUMENT;
    }
    report->entries_per_channel = entries_per_channel;
    crc32_begin(&expected_image);
    crc32_begin(&readback_image);
    for (channel = 0u;
         channel < DPD_LUT_MEMTEST_CHANNEL_COUNT;
         ++channel) {
        crc32_begin(&expected_channel[channel]);
        crc32_begin(&readback_channel[channel]);
    }

    for (channel = 0u;
         channel < DPD_LUT_MEMTEST_CHANNEL_COUNT;
         ++channel) {
        for (entry = 0u; entry < entries_per_channel; ++entry) {
            uintptr_t address;
            uint32_t word = channel_entries[channel][entry];
            int io_status = DPD_LUT_MEMTEST_MMIO_OK;
            correction_ram_selftest_result_t result;

            result = correction_ram_selftest_entry_address(
                memory_test, channel, entry, &address);
            if (result != DPD_LUT_MEMTEST_SUCCESS) {
                return result;
            }
            result = write_transfer(memory_test, address, 4u, word,
                                    &io_status);
            if (result != DPD_LUT_MEMTEST_SUCCESS) {
                record_full_io_error(report, channel, entry, address,
                                     io_status);
                return result;
            }
            report->write_count++;
            crc32_add_word_le(&expected_channel[channel], word);
            crc32_add_word_le(&expected_image, word);
        }
        report->expected_crc[channel] =
            crc32_finish(&expected_channel[channel]);
    }
    report->expected_image_crc = crc32_finish(&expected_image);

    for (channel = 0u;
         channel < DPD_LUT_MEMTEST_CHANNEL_COUNT;
         ++channel) {
        for (entry = 0u; entry < entries_per_channel; ++entry) {
            uintptr_t address;
            uint32_t observed = 0u;
            uint32_t expected = channel_entries[channel][entry];
            int io_status = DPD_LUT_MEMTEST_MMIO_OK;
            correction_ram_selftest_result_t result;

            result = correction_ram_selftest_entry_address(
                memory_test, channel, entry, &address);
            if (result != DPD_LUT_MEMTEST_SUCCESS) {
                return result;
            }
            result = read_transfer(memory_test, address, 4u, &observed,
                                   &io_status);
            if (result != DPD_LUT_MEMTEST_SUCCESS) {
                record_full_io_error(report, channel, entry, address,
                                     io_status);
                return result;
            }
            report->read_count++;
            crc32_add_word_le(&readback_channel[channel], observed);
            crc32_add_word_le(&readback_image, observed);
            if (observed != expected) {
                if (report->mismatch_count == 0u) {
                    report->first_mismatch_channel = channel;
                    report->first_mismatch_entry = entry;
                    report->first_expected_word = expected;
                    report->first_observed_word = observed;
                }
                report->mismatch_count++;
            }
        }
        report->readback_crc[channel] =
            crc32_finish(&readback_channel[channel]);
    }
    report->readback_image_crc = crc32_finish(&readback_image);

    if (report->mismatch_count != 0u) {
        return DPD_LUT_MEMTEST_ERROR_DATA_MISMATCH;
    }
    for (channel = 0u;
         channel < DPD_LUT_MEMTEST_CHANNEL_COUNT;
         ++channel) {
        if (report->expected_crc[channel] !=
            report->readback_crc[channel]) {
            return DPD_LUT_MEMTEST_ERROR_CRC_MISMATCH;
        }
    }
    if (report->expected_image_crc != report->readback_image_crc) {
        return DPD_LUT_MEMTEST_ERROR_CRC_MISMATCH;
    }
    return DPD_LUT_MEMTEST_SUCCESS;
}
