#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "waveform_protocol.h"

static uint8_t frame[DPD_MAX_PLAN_FRAME_BYTES];

static dpd_status_t validate(size_t length, dpd_frame_info_t *info, dpd_error_detail_t *error)
{
    return waveform_protocol_validate_frame(frame, DPD_PLAN_HEADER_BYTES,
        frame + DPD_PLAN_HEADER_BYTES, length - DPD_PLAN_HEADER_BYTES, info, error);
}

static void update_crc(size_t length)
{
    dpd_put_le32(frame + 20, dpd_crc32_iso_hdlc(frame + DPD_PLAN_HEADER_BYTES,
        length - DPD_PLAN_HEADER_BYTES));
    dpd_put_le32(frame + 24, 0);
    dpd_put_le32(frame + 24, dpd_crc32_iso_hdlc(frame, DPD_PLAN_HEADER_BYTES));
}

int main(int argc, char **argv)
{
    dpd_frame_info_t info;
    dpd_error_detail_t error;
    dpd_status_t status;
    FILE *file;
    size_t length;
    uint8_t *event;

    if (argc != 2 || (file = fopen(argv[1], "rb")) == NULL) return 1;
    length = fread(frame, 1, sizeof(frame), file);
    fclose(file);
    if (length <= DPD_PLAN_HEADER_BYTES) return 1;
    status = validate(length, &info, &error);
    if (status || info.mask_count != 64 || info.segment_count != 4096 || !info.compensation_policy) {
        fprintf(stderr, "pressure frame rejected: %s offset=%u expected=%u actual=%u\n",
            waveform_protocol_status_name(status), error.offset, error.expected, error.observed);
        return 1;
    }
    event = frame + DPD_PLAN_HEADER_BYTES + info.lut_blob_offset + info.lut_blob_bytes;
    memcpy(event + 8, event, 4); /* Repeat a word index with valid packet CRCs. */
    update_crc(length);
    if (validate(length, &info, &error) != DPD_STATUS_SLOT_GEOMETRY) return 1;

    /* A dual-channel general profile cannot omit lane selection. */
    length = (size_t)(event - frame);
    dpd_put_le32(frame + 16, (uint32_t)(length - DPD_PLAN_HEADER_BYTES));
    dpd_put_le32(frame + 208, 0);
    update_crc(length);
    if (validate(length, &info, &error) != DPD_STATUS_SLOT_GEOMETRY) return 1;
    puts("GENERAL_NLFM_NATIVE_PASS MATLAB pressure frame, duplicate and missing event rejection");
    return 0;
}
