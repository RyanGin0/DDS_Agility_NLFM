#ifndef WAVEFORM_PROTOCOL_H
#define WAVEFORM_PROTOCOL_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define DPD_PROTOCOL_MAGIC_U32          0x31445044U
#define DPD_PROTOCOL_VERSION_MAJOR      1U
#define DPD_PROTOCOL_VERSION_MINOR      0U
#define DPD_PROTOCOL_MAX_VERSION_MINOR  1U
#define DPD_SCHEMA_LEGACY               2U
#define DPD_SCHEMA_ONLINE               3U
#define DPD_ONLINE_PROFILE_BYTES       104U
#define DPD_ONLINE_SLOT_BYTES          64U
#define DPD_ONLINE_SEGMENT_BYTES       88U
#define DPD_ONLINE_MAX_PROFILES         8U
#define DPD_ONLINE_MAX_SLOTS            4U
#define DPD_ONLINE_MAX_SEGMENTS         4096U
#define DPD_ONLINE_MAX_PROFILE_SEGMENTS 512U
#define DPD_ONLINE_STATUS_BYTES         256U
/* Compact lab limits apply only when header[204] carries LAB_COMPACT.
 * Historical schema2/advanced schema3 parsing retains its original limits. */
#define DPD_ONLINE_LAB_COMPACT          0x10U
#define DPD_ONLINE_GENERAL_NLFM         0x20U
#define DPD_NLFM_MAX_PROFILE_SEGMENTS   2048U
#define DPD_NLFM_MAX_MASKS              256U
#define DPD_NLFM_PREFETCH_WORDS         17U
#define DPD_LAB_MAX_PAIRS               3U
#define DPD_LAB_MAX_PROFILE_SEGMENTS    128U
#define DPD_LAB_MAX_SEGMENTS            256U
#define DPD_LAB_AGILE_PROFILE_SEGMENTS  32U
#define DPD_LAB_AGILE_MAX_WORDS         20000U
#define DPD_LAB_PREFETCH_LATENCY_WORDS  33U
#define DPD_COMMON_HEADER_BYTES         32U
#define DPD_UPDATE_HEADER_BYTES         128U
#define DPD_CWQ2_CAPABILITY             0x43575132U
#define DPD_CWQ2_MAX_POINTS             256U
#define DPD_CWQ2_MAX_CODES              256U

#define DPD_MAX_PAYLOAD_BYTES           524288U
#define DPD_PLAN_HEADER_BYTES           256U
#define DPD_MAX_PLAN_PAYLOAD_BYTES      586368U
#define DPD_MAX_FRAME_BYTES             (DPD_UPDATE_HEADER_BYTES + DPD_MAX_PAYLOAD_BYTES)
#define DPD_MAX_PLAN_FRAME_BYTES        (DPD_PLAN_HEADER_BYTES + DPD_MAX_PLAN_PAYLOAD_BYTES)
#define DPD_MAX_LUT_ENTRIES             65536U
#define DPD_LUT_ENTRY_BYTES             4U
#define DPD_MAX_CHANNEL_WORDS           200000U
#define DPD_MAX_PRI_WORDS               400000U
#define DPD_FRAME_TIMEOUT_MS             5000U
#define DPD_RESPONSE_TIMEOUT_MS          5000U
#define DPD_FLAG_ACK_REQUIRED           0x01U
#define DPD_LUT_FORMAT_AMP_PHASE_U16     1U

typedef enum {
    DPD_MSG_HELLO = 0x01,
    DPD_MSG_ECHO = 0x02,
    DPD_MSG_UPLOAD_TEST = 0x03,
    DPD_MSG_UPDATE = 0x10,
    DPD_MSG_NYQUIST = 0x11,
    DPD_MSG_PLAN_VALIDATE = 0x12,
    DPD_MSG_PLAN_LOAD = 0x13,
    DPD_MSG_PLAN_START = 0x14,
    DPD_MSG_PLAN_LOAD_APPLY = 0x15,
    DPD_MSG_PLAN_STATUS = 0x16,
    DPD_MSG_PLAN_STOP = 0x17,
    DPD_MSG_PLAN_SWITCH_PROFILE = 0x18,
    DPD_MSG_PLAN_ARM = 0x19,
    DPD_MSG_PLAN_DISARM = 0x1A,
    DPD_MSG_CW_SEQUENCE = 0x1B,
    DPD_MSG_CW_SEQUENCE_ACK = 0x9B,
    DPD_MSG_NYQUIST_ACK = 0x92,
    DPD_MSG_PLAN_VALIDATED = 0x93,
    DPD_MSG_PLAN_LOADED = 0x94,
    DPD_MSG_PLAN_APPLIED = 0x95,
    DPD_MSG_PLAN_STOPPED = 0x96,
    DPD_MSG_PLAN_STATUS_ACK = 0x97,
    DPD_MSG_PLAN_SWITCHED = 0x98,
    DPD_MSG_PLAN_ARMED = 0x99,
    DPD_MSG_PLAN_DISARMED = 0x9A,
    DPD_MSG_HELLO_ACK = 0x81,
    DPD_MSG_ECHO_ACK = 0x82,
    DPD_MSG_UPLOAD_ACK = 0x83,
    DPD_MSG_VALIDATED = 0x90,
    DPD_MSG_APPLIED = 0x91,
    DPD_MSG_NACK = 0xFF
} dpd_message_type_t;

typedef enum {
    DPD_STATUS_OK = 0,
    DPD_STATUS_BAD_MAGIC = 1,
    DPD_STATUS_UNSUPPORTED_VERSION = 2,
    DPD_STATUS_UNSUPPORTED_MESSAGE = 3,
    DPD_STATUS_BAD_HEADER_BYTES = 4,
    DPD_STATUS_PAYLOAD_TOO_LARGE = 5,
    DPD_STATUS_FRAME_TIMEOUT = 6,
    DPD_STATUS_HEADER_CRC = 7,
    DPD_STATUS_PAYLOAD_CRC = 8,
    DPD_STATUS_BAD_TRANSACTION_ID = 9,
    DPD_STATUS_RESERVED_NONZERO = 10,
    DPD_STATUS_BAD_CHANNEL_COUNT = 11,
    DPD_STATUS_BAD_CHANNEL_RANGE = 12,
    DPD_STATUS_BAD_LUT_HOLD = 13,
    DPD_STATUS_BAD_LUT_LENGTH = 14,
    DPD_STATUS_BAD_LUT_LAYOUT = 15,
    DPD_STATUS_CHANNEL_CRC = 16,
    DPD_STATUS_DUPLICATE_CONFLICT = 17,
    DPD_STATUS_SERVER_BUSY = 18,
    DPD_STATUS_CONNECTION_ABORTED = 19,
    DPD_STATUS_NOT_SAFE_IDLE = 20,
    DPD_STATUS_HW_TIMEOUT = 21,
    DPD_STATUS_HW_REJECTED = 22,
    DPD_STATUS_INTERNAL = 23,
    DPD_STATUS_BRAM_PROGRAM = 24,
    DPD_STATUS_SHADOW_WRITE = 25,
    DPD_STATUS_COMMIT_REJECTED = 26,
    DPD_STATUS_APPLY_TIMEOUT = 27,
    /* Frozen S01/WAVEFORM_01 values, not new wire codes. */
    DPD_STATUS_BAD_PLAN_SCHEMA = 28,
    DPD_STATUS_BAD_EXECUTION_MODE = 29,
    DPD_STATUS_BAD_PROFILE_COUNT = 30,
    DPD_STATUS_BAD_SLOT_COUNT = 31,
    DPD_STATUS_BAD_WAVEFORM_TYPE = 32,
    DPD_STATUS_BAD_NLFM_RANGE = 33,
    DPD_STATUS_BAD_PHASE_POLICY = 34,
    DPD_STATUS_BAD_SLOT_BINDING = 35,
    DPD_STATUS_MIN_DWELL_TOO_SHORT = 36,
    DPD_STATUS_SLOT_GEOMETRY = 37,
    DPD_STATUS_UNSUPPORTED_MODE = 38,
    DPD_STATUS_TABLE_CRC = 39,
    DPD_STATUS_CAPACITY_EXCEEDED = 40,
    DPD_STATUS_GENERATION_MISMATCH = 41,
    DPD_STATUS_PLAN_NOT_LOADED = 42,
    DPD_STATUS_NOT_SEALED = 43,
    DPD_STATUS_OPERATION_CONFLICT = 44,
    DPD_STATUS_BAD_OPERATION_ID = 45,
    DPD_STATUS_EPOCH_MISMATCH = 46,
    DPD_STATUS_BAD_MODE = 47,
    DPD_STATUS_BAD_COMPENSATION_POLICY = 48,
    DPD_STATUS_COMPENSATION_NOT_ALLOWED = 49,
    DPD_STATUS_MANUAL_PARAM_OUT_OF_RANGE = 50,
    DPD_STATUS_SWITCH_TARGET_NOT_PRELOADED = 51,
    DPD_STATUS_SWITCH_NOT_ARMED = 52,
    DPD_STATUS_MODE_SWITCH_REQUIRES_RELOAD = 53,
    DPD_STATUS_BASE_COEFF_FAULT = 54,
    DPD_STATUS_CORRECTION_LUT_FAULT = 55
} dpd_status_t;

typedef struct {
    uint32_t start_word;
    uint32_t length_words;
    uint32_t f_cw;
    uint32_t k_cw;
    uint32_t lut_hold_cycles;
    uint32_t lut_length;
    uint32_t lut_payload_offset;
    uint32_t lut_crc32;
} dpd_channel_descriptor_t;

typedef struct {
    uint8_t version_major;
    uint8_t version_minor;
    uint8_t message_type;
    uint8_t flags;
    uint16_t header_bytes;
    uint32_t transaction_id;
    uint32_t payload_bytes;
    uint32_t payload_crc32;
    uint32_t header_crc32;
    uint32_t status_code;
    uint32_t pri_max;
    uint32_t dpd_enable;
    uint16_t channel_count;
    uint16_t lut_entry_bytes;
    uint32_t lut_format;
    dpd_channel_descriptor_t channel[2];
    /* V1 bare selector; no profile or correction table is carried. */
    uint32_t plan_id, operation_id, boot_epoch, target_profile_id;
    uint32_t switch_policy, dwell_words;
    uint32_t mode, compensation_policy, profile_count, slot_count, segment_count;
    uint32_t slot_table_offset, segment_table_offset, lut_blob_offset, lut_blob_bytes;
    uint32_t mask_count;
    uint32_t schema_version, profile_entry_bytes, slot_entry_bytes, segment_entry_bytes, feature_flags;
} dpd_frame_info_t;

typedef struct {
    dpd_status_t code;
    uint32_t offset;
    uint32_t expected;
    uint32_t observed;
} dpd_error_detail_t;

uint16_t dpd_get_le16(const uint8_t *bytes);
uint32_t dpd_get_le32(const uint8_t *bytes);
void dpd_put_le16(uint8_t *bytes, uint16_t value);
void dpd_put_le32(uint8_t *bytes, uint32_t value);
uint32_t dpd_crc32_iso_hdlc(const uint8_t *bytes, size_t length);
uint32_t waveform_protocol_header_crc(const uint8_t *header, size_t header_bytes);

dpd_status_t waveform_protocol_peek_header(const uint8_t *header,
                                      size_t available_bytes,
                                      dpd_frame_info_t *frame,
                                      dpd_error_detail_t *error);

dpd_status_t waveform_protocol_validate_frame(const uint8_t *header,
                                         size_t header_bytes,
                                         const uint8_t *payload,
                                         size_t payload_bytes,
                                         dpd_frame_info_t *frame,
                                         dpd_error_detail_t *error);

void waveform_protocol_build_header(uint8_t *header,
                               uint16_t header_bytes,
                               uint8_t message_type,
                               uint8_t flags,
                               uint32_t transaction_id,
                               uint32_t payload_bytes,
                               uint32_t payload_crc32,
                               uint32_t status_code);

const char *waveform_protocol_status_name(dpd_status_t status);

#ifdef __cplusplus
}
#endif

#endif
