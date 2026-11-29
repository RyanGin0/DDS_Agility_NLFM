#include "waveform_protocol.h"

#include <string.h>

#define DPD_ERROR_OFFSET_UNKNOWN 0xFFFFFFFFU

static void set_error(dpd_error_detail_t *error, dpd_status_t code,
                      uint32_t offset, uint32_t expected, uint32_t observed)
{
    if (error != NULL) {
        error->code = code;
        error->offset = offset;
        error->expected = expected;
        error->observed = observed;
    }
}

uint16_t dpd_get_le16(const uint8_t *bytes)
{
    return (uint16_t)((uint16_t)bytes[0] | ((uint16_t)bytes[1] << 8U));
}

uint32_t dpd_get_le32(const uint8_t *bytes)
{
    return (uint32_t)bytes[0] |
           ((uint32_t)bytes[1] << 8U) |
           ((uint32_t)bytes[2] << 16U) |
           ((uint32_t)bytes[3] << 24U);
}

void dpd_put_le16(uint8_t *bytes, uint16_t value)
{
    bytes[0] = (uint8_t)value;
    bytes[1] = (uint8_t)(value >> 8U);
}

void dpd_put_le32(uint8_t *bytes, uint32_t value)
{
    bytes[0] = (uint8_t)value;
    bytes[1] = (uint8_t)(value >> 8U);
    bytes[2] = (uint8_t)(value >> 16U);
    bytes[3] = (uint8_t)(value >> 24U);
}

static uint32_t crc32_table[256];
static int crc32_table_ready;

static void crc32_initialize_table(void)
{
    uint32_t index;

    if (crc32_table_ready != 0) {
        return;
    }
    for (index = 0U; index < 256U; ++index) {
        uint32_t entry = index;
        uint32_t bit;
        for (bit = 0U; bit < 8U; ++bit) {
            uint32_t mask = 0U - (entry & 1U);
            entry = (entry >> 1U) ^ (0xEDB88320U & mask);
        }
        crc32_table[index] = entry;
    }
    crc32_table_ready = 1;
}

static uint32_t crc32_update(uint32_t crc, uint8_t value)
{
    return (crc >> 8U) ^ crc32_table[(crc ^ (uint32_t)value) & 0xFFU];
}

uint32_t dpd_crc32_iso_hdlc(const uint8_t *bytes, size_t length)
{
    uint32_t crc = 0xFFFFFFFFU;
    size_t index;
    crc32_initialize_table();
    for (index = 0U; index < length; ++index) {
        crc = crc32_update(crc, bytes[index]);
    }
    return ~crc;
}

uint32_t waveform_protocol_header_crc(const uint8_t *header, size_t header_bytes)
{
    uint32_t crc = 0xFFFFFFFFU;
    size_t index;
    crc32_initialize_table();
    for (index = 0U; index < header_bytes; ++index) {
        uint8_t value = ((index >= 24U) && (index < 28U)) ? 0U : header[index];
        crc = crc32_update(crc, value);
    }
    return ~crc;
}

static int is_request_message(uint8_t type)
{
    return (type == (uint8_t)DPD_MSG_HELLO) ||
           (type == (uint8_t)DPD_MSG_ECHO) ||
           (type == (uint8_t)DPD_MSG_UPLOAD_TEST) ||
           (type == (uint8_t)DPD_MSG_UPDATE) ||
           (type == (uint8_t)DPD_MSG_CW_SEQUENCE) ||
           ((type >= DPD_MSG_NYQUIST) && (type <= DPD_MSG_PLAN_DISARM));
}

static uint16_t expected_header_bytes(uint8_t type)
{
    if (type >= DPD_MSG_PLAN_VALIDATE && type <= DPD_MSG_PLAN_DISARM) return DPD_PLAN_HEADER_BYTES;
    return (type == (uint8_t)DPD_MSG_UPDATE) ?
           (uint16_t)DPD_UPDATE_HEADER_BYTES :
           (uint16_t)DPD_COMMON_HEADER_BYTES;
}

dpd_status_t waveform_protocol_peek_header(const uint8_t *header,
                                      size_t available_bytes,
                                      dpd_frame_info_t *frame,
                                      dpd_error_detail_t *error)
{
    uint16_t header_bytes;
    uint8_t message_type;

    if ((header == NULL) || (frame == NULL) ||
        (available_bytes < DPD_COMMON_HEADER_BYTES)) {
        set_error(error, DPD_STATUS_BAD_HEADER_BYTES, 8U,
                  DPD_COMMON_HEADER_BYTES, (uint32_t)available_bytes);
        return DPD_STATUS_BAD_HEADER_BYTES;
    }
    memset(frame, 0, sizeof(*frame));
    if (dpd_get_le32(&header[0]) != DPD_PROTOCOL_MAGIC_U32) {
        set_error(error, DPD_STATUS_BAD_MAGIC, 0U,
                  DPD_PROTOCOL_MAGIC_U32, dpd_get_le32(&header[0]));
        return DPD_STATUS_BAD_MAGIC;
    }

    frame->version_major = header[4];
    frame->version_minor = header[5];
    frame->message_type = header[6];
    frame->flags = header[7];
    frame->header_bytes = dpd_get_le16(&header[8]);
    frame->transaction_id = dpd_get_le32(&header[12]);
    frame->payload_bytes = dpd_get_le32(&header[16]);
    frame->payload_crc32 = dpd_get_le32(&header[20]);
    frame->header_crc32 = dpd_get_le32(&header[24]);
    frame->status_code = dpd_get_le32(&header[28]);

    if ((frame->version_major != DPD_PROTOCOL_VERSION_MAJOR) ||
        (frame->version_minor > DPD_PROTOCOL_MAX_VERSION_MINOR)) {
        set_error(error, DPD_STATUS_UNSUPPORTED_VERSION, 4U,
                  (DPD_PROTOCOL_VERSION_MAJOR << 8U) | DPD_PROTOCOL_MAX_VERSION_MINOR,
                  ((uint32_t)frame->version_major << 8U) | frame->version_minor);
        return DPD_STATUS_UNSUPPORTED_VERSION;
    }
    message_type = frame->message_type;
    if (!is_request_message(message_type)) {
        set_error(error, DPD_STATUS_UNSUPPORTED_MESSAGE, 6U, 0U, message_type);
        return DPD_STATUS_UNSUPPORTED_MESSAGE;
    }
    if ((frame->flags & (uint8_t)~DPD_FLAG_ACK_REQUIRED) != 0U) {
        set_error(error, DPD_STATUS_RESERVED_NONZERO, 7U,
                  DPD_FLAG_ACK_REQUIRED, frame->flags);
        return DPD_STATUS_RESERVED_NONZERO;
    }
    if (dpd_get_le16(&header[10]) != 0U) {
        set_error(error, DPD_STATUS_RESERVED_NONZERO, 10U, 0U,
                  dpd_get_le16(&header[10]));
        return DPD_STATUS_RESERVED_NONZERO;
    }
    if (frame->status_code != 0U) {
        set_error(error, DPD_STATUS_RESERVED_NONZERO, 28U, 0U,
                  frame->status_code);
        return DPD_STATUS_RESERVED_NONZERO;
    }
    if (frame->transaction_id == 0U) {
        set_error(error, DPD_STATUS_BAD_TRANSACTION_ID, 12U, 1U, 0U);
        return DPD_STATUS_BAD_TRANSACTION_ID;
    }
    header_bytes = expected_header_bytes(message_type);
    if (frame->header_bytes != header_bytes) {
        set_error(error, DPD_STATUS_BAD_HEADER_BYTES, 8U,
                  header_bytes, frame->header_bytes);
        return DPD_STATUS_BAD_HEADER_BYTES;
    }
    if (frame->payload_bytes > (header_bytes == DPD_PLAN_HEADER_BYTES ? DPD_MAX_PLAN_PAYLOAD_BYTES : DPD_MAX_PAYLOAD_BYTES)) {
        set_error(error, DPD_STATUS_PAYLOAD_TOO_LARGE, 16U,
                  header_bytes == DPD_PLAN_HEADER_BYTES ? DPD_MAX_PLAN_PAYLOAD_BYTES : DPD_MAX_PAYLOAD_BYTES, frame->payload_bytes);
        return DPD_STATUS_PAYLOAD_TOO_LARGE;
    }
    if ((message_type == (uint8_t)DPD_MSG_HELLO) &&
        (frame->payload_bytes != 0U)) {
        set_error(error, DPD_STATUS_BAD_LUT_LAYOUT, 16U, 0U,
                  frame->payload_bytes);
        return DPD_STATUS_BAD_LUT_LAYOUT;
    }
    set_error(error, DPD_STATUS_OK, DPD_ERROR_OFFSET_UNKNOWN, 0U, 0U);
    return DPD_STATUS_OK;
}

static dpd_status_t decode_update(const uint8_t *header, const uint8_t *payload,
                                  size_t payload_bytes, dpd_frame_info_t *frame,
                                  dpd_error_detail_t *error)
{
    uint32_t channel_index;
    uint64_t pri_words;
    uint64_t ch0_end;
    uint64_t ch1_end;
    uint64_t expected_payload;

    frame->pri_max = dpd_get_le32(&header[32]);
    frame->dpd_enable = dpd_get_le32(&header[36]);
    frame->channel_count = dpd_get_le16(&header[40]);
    frame->lut_entry_bytes = dpd_get_le16(&header[42]);
    frame->lut_format = dpd_get_le32(&header[44]);

    if ((frame->dpd_enable & ~1U) != 0U) {
        set_error(error, DPD_STATUS_RESERVED_NONZERO, 36U, 1U, frame->dpd_enable);
        return DPD_STATUS_RESERVED_NONZERO;
    }
    if (frame->channel_count != 2U) {
        set_error(error, DPD_STATUS_BAD_CHANNEL_COUNT, 40U, 2U, frame->channel_count);
        return DPD_STATUS_BAD_CHANNEL_COUNT;
    }
    if (frame->lut_entry_bytes != DPD_LUT_ENTRY_BYTES) {
        set_error(error, DPD_STATUS_BAD_LUT_LAYOUT, 42U,
                  DPD_LUT_ENTRY_BYTES, frame->lut_entry_bytes);
        return DPD_STATUS_BAD_LUT_LAYOUT;
    }
    if (frame->lut_format != DPD_LUT_FORMAT_AMP_PHASE_U16) {
        set_error(error, DPD_STATUS_BAD_LUT_LAYOUT, 44U,
                  DPD_LUT_FORMAT_AMP_PHASE_U16, frame->lut_format);
        return DPD_STATUS_BAD_LUT_LAYOUT;
    }
    for (channel_index = 0U; channel_index < 16U; ++channel_index) {
        if (header[112U + channel_index] != 0U) {
            set_error(error, DPD_STATUS_RESERVED_NONZERO, 112U + channel_index,
                      0U, header[112U + channel_index]);
            return DPD_STATUS_RESERVED_NONZERO;
        }
    }

    pri_words = (uint64_t)frame->pri_max + 1ULL;
    if (pri_words > DPD_MAX_PRI_WORDS) {
        set_error(error, DPD_STATUS_BAD_CHANNEL_RANGE, 32U,
                  DPD_MAX_PRI_WORDS, (uint32_t)pri_words);
        return DPD_STATUS_BAD_CHANNEL_RANGE;
    }

    for (channel_index = 0U; channel_index < 2U; ++channel_index) {
        uint32_t base = 48U + channel_index * 32U;
        dpd_channel_descriptor_t *channel = &frame->channel[channel_index];
        uint64_t covered_words;
        uint64_t end_word;

        channel->start_word = dpd_get_le32(&header[base + 0U]);
        channel->length_words = dpd_get_le32(&header[base + 4U]);
        channel->f_cw = dpd_get_le32(&header[base + 8U]);
        channel->k_cw = dpd_get_le32(&header[base + 12U]);
        channel->lut_hold_cycles = dpd_get_le32(&header[base + 16U]);
        channel->lut_length = dpd_get_le32(&header[base + 20U]);
        channel->lut_payload_offset = dpd_get_le32(&header[base + 24U]);
        channel->lut_crc32 = dpd_get_le32(&header[base + 28U]);

        if ((channel->length_words == 0U) ||
            (channel->length_words > DPD_MAX_CHANNEL_WORDS)) {
            set_error(error, DPD_STATUS_BAD_CHANNEL_RANGE, base + 4U,
                      DPD_MAX_CHANNEL_WORDS, channel->length_words);
            return DPD_STATUS_BAD_CHANNEL_RANGE;
        }
        if (channel->lut_hold_cycles == 0U) {
            set_error(error, DPD_STATUS_BAD_LUT_HOLD, base + 16U, 1U, 0U);
            return DPD_STATUS_BAD_LUT_HOLD;
        }
        if ((channel->lut_length == 0U) ||
            (channel->lut_length > DPD_MAX_LUT_ENTRIES)) {
            set_error(error, DPD_STATUS_BAD_LUT_LENGTH, base + 20U,
                      DPD_MAX_LUT_ENTRIES, channel->lut_length);
            return DPD_STATUS_BAD_LUT_LENGTH;
        }
        covered_words = (uint64_t)channel->lut_length *
                        (uint64_t)channel->lut_hold_cycles;
        if (covered_words < (uint64_t)channel->length_words) {
            set_error(error, DPD_STATUS_BAD_LUT_LENGTH, base + 20U,
                      channel->length_words, (uint32_t)covered_words);
            return DPD_STATUS_BAD_LUT_LENGTH;
        }
        end_word = (uint64_t)channel->start_word + channel->length_words;
        if (end_word > pri_words) {
            set_error(error, DPD_STATUS_BAD_CHANNEL_RANGE, base,
                      (uint32_t)pri_words, (uint32_t)end_word);
            return DPD_STATUS_BAD_CHANNEL_RANGE;
        }
    }

    expected_payload = ((uint64_t)frame->channel[0].lut_length +
                        (uint64_t)frame->channel[1].lut_length) *
                       DPD_LUT_ENTRY_BYTES;
    if ((frame->channel[0].lut_payload_offset != 0U) ||
        (frame->channel[1].lut_payload_offset !=
         frame->channel[0].lut_length * DPD_LUT_ENTRY_BYTES) ||
        (expected_payload != payload_bytes)) {
        set_error(error, DPD_STATUS_BAD_LUT_LAYOUT, 72U,
                  (uint32_t)expected_payload, (uint32_t)payload_bytes);
        return DPD_STATUS_BAD_LUT_LAYOUT;
    }

    ch0_end = (uint64_t)frame->channel[0].start_word + frame->channel[0].length_words;
    ch1_end = (uint64_t)frame->channel[1].start_word + frame->channel[1].length_words;
    if ((frame->channel[0].start_word > frame->channel[1].start_word) ||
        (ch0_end > frame->channel[1].start_word) || (ch1_end > pri_words)) {
        set_error(error, DPD_STATUS_BAD_CHANNEL_RANGE, 48U,
                  frame->channel[1].start_word, (uint32_t)ch0_end);
        return DPD_STATUS_BAD_CHANNEL_RANGE;
    }

    for (channel_index = 0U; channel_index < 2U; ++channel_index) {
        const dpd_channel_descriptor_t *channel = &frame->channel[channel_index];
        size_t byte_count = (size_t)channel->lut_length * DPD_LUT_ENTRY_BYTES;
        uint32_t actual_crc = dpd_crc32_iso_hdlc(
            &payload[channel->lut_payload_offset], byte_count);
        if (actual_crc != channel->lut_crc32) {
            set_error(error, DPD_STATUS_CHANNEL_CRC,
                      48U + channel_index * 32U + 28U,
                      channel->lut_crc32, actual_crc);
            return DPD_STATUS_CHANNEL_CRC;
        }
    }
    return DPD_STATUS_OK;
}


/* Derived from frozen WAVEFORM_01 schema: 104-byte profile,48-byte slot,56-byte
 * segment. CRC is integrity; manager uses SHA256 for content/replay identity. */
static uint64_t get64(const uint8_t *p)
{ return (uint64_t)dpd_get_le32(p) | ((uint64_t)dpd_get_le32(p+4)<<32); }
static const uint8_t *profile_by_id(const uint8_t *p,uint32_t n,uint32_t id)
{ uint32_t i; for(i=0;i<n;i++) if(dpd_get_le32(p+i*104)==id) return p+i*104; return NULL; }
static int slot_present(const uint8_t *p,uint32_t n,uint32_t id)
{ uint32_t i; for(i=0;i<n;i++) if(dpd_get_le32(p+i*48)==id) return 1; return 0; }
static dpd_status_t decode_plan(const uint8_t *h,const uint8_t *p,size_t n,
                                dpd_frame_info_t *f,dpd_error_detail_t *e)
{
 uint32_t i,j,pc,sc,gc,so,go,lo,lb,mode,comp;
 const uint8_t *slots;
#define FAIL(c,o,x,y) do {set_error(e,(c),(o),(uint32_t)(x),(uint32_t)(y));return(c);} while(0)
#define H(o) dpd_get_le32(h+(o))
 if(H(32)!=0x504c4e31U) FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,32,0x504c4e31U,H(32));
 if(H(36)!=2) FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,36,2,H(36));
 f->schema_version=DPD_SCHEMA_LEGACY;f->profile_entry_bytes=104;f->slot_entry_bytes=48;f->segment_entry_bytes=56;
 for(i=192;i<256;i++) if(h[i]) FAIL(DPD_STATUS_RESERVED_NONZERO,i,0,h[i]);
 f->plan_id=H(40); f->operation_id=H(48); f->boot_epoch=H(52);
 f->mode=mode=H(172); f->compensation_policy=comp=H(176);
 f->switch_policy=H(180); f->target_profile_id=H(184); f->dwell_words=H(188);
 pc=H(72);sc=H(76);gc=H(80);so=H(88);go=H(92);lo=H(96);lb=H(100);
 f->profile_count=pc;f->slot_count=sc;f->segment_count=gc;
 f->slot_table_offset=so;f->segment_table_offset=go;f->lut_blob_offset=lo;f->lut_blob_bytes=lb;
 if(!f->operation_id) FAIL(DPD_STATUS_BAD_OPERATION_ID,48,1,0);
 if(H(124)) FAIL(DPD_STATUS_UNSUPPORTED_MODE,124,0,H(124));
 if(H(56)>1 || H(60)>1) FAIL(DPD_STATUS_BAD_EXECUTION_MODE,H(56)>1?56:60,1,H(H(56)>1?56:60));
 if(H(64)<1||H(64)>2||H(68)<1||H(68)>2) FAIL(DPD_STATUS_BAD_CHANNEL_RANGE,64,2,H(64));
 if(H(120)>1) FAIL(DPD_STATUS_RESERVED_NONZERO,120,1,H(120));
 if(H(148)!=2500 || H(152)!=16 || H(156)!=16 || get64(h+160)!=6400000000ULL || H(168)!=400000000) FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,148,2500,H(148));

 if(mode>2) FAIL(DPD_STATUS_BAD_MODE,172,2,mode);
 if(comp>1) FAIL(DPD_STATUS_BAD_COMPENSATION_POLICY,176,1,comp);
 if(mode && comp) FAIL(DPD_STATUS_COMPENSATION_NOT_ALLOWED,176,0,comp);
 /* Empty STATUS and STOP support read-only discovery and safe recovery. */
 if(!n && (f->message_type==DPD_MSG_PLAN_STATUS || f->message_type==DPD_MSG_PLAN_STOP)) {
  const unsigned z[]={44,72,76,80,84,88,92,96,100,104};
  for(i=0;i<sizeof(z)/sizeof(z[0]);i++) if(H(z[i])) FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,z[i],0,H(z[i]));
  return DPD_STATUS_OK;
 }
 if(H(84)) FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,84,0,H(84));
 if((uint64_t)pc*104!=so) FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,88,(uint64_t)pc*104,so);
 if((uint64_t)so+(uint64_t)sc*48!=go) FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,92,(uint64_t)so+(uint64_t)sc*48,go);
 if((uint64_t)go+(uint64_t)gc*56!=lo) FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,96,(uint64_t)go+(uint64_t)gc*56,lo);
 if(lo>n) FAIL(DPD_STATUS_CAPACITY_EXCEEDED,96,lo,n);
 if(lb!=n-lo) FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,100,n-lo,lb);
 if(!pc || pc>16) FAIL(DPD_STATUS_BAD_PROFILE_COUNT,72,16,pc);
 if(!sc || sc>64) FAIL(DPD_STATUS_BAD_SLOT_COUNT,76,64,sc);
 if(gc>1024) FAIL(DPD_STATUS_CAPACITY_EXCEEDED,80,1024,gc);
 if(dpd_crc32_iso_hdlc(p,lo)!=H(44)) FAIL(DPD_STATUS_TABLE_CRC,44,H(44),dpd_crc32_iso_hdlc(p,lo));
 if(lb && dpd_crc32_iso_hdlc(p+lo,lb)!=H(104)) FAIL(DPD_STATUS_TABLE_CRC,104,H(104),dpd_crc32_iso_hdlc(p+lo,lb));
 if(mode==2) {
  if(f->switch_policy>1) FAIL(DPD_STATUS_BAD_EXECUTION_MODE,180,1,f->switch_policy);
  if(!profile_by_id(p,pc,f->target_profile_id)) FAIL(DPD_STATUS_SWITCH_TARGET_NOT_PRELOADED,184,~0U,f->target_profile_id);
  if(!f->dwell_words) FAIL(DPD_STATUS_SLOT_GEOMETRY,188,1,0);
 }
 for(i=0;i<pc;i++) {
  const uint8_t *q=p+i*104;uint32_t base=i*104,id=dpd_get_le32(q),ch=dpd_get_le32(q+4),kind=dpd_get_le32(q+8);
  uint32_t len=dpd_get_le32(q+12),ll=dpd_get_le32(q+76),hold=dpd_get_le32(q+80),sn=dpd_get_le32(q+88);
#define P(o) dpd_get_le32(q+(o))
  if(dpd_crc32_iso_hdlc(q,100)!=P(100)) FAIL(DPD_STATUS_TABLE_CRC,base+100,P(100),dpd_crc32_iso_hdlc(q,100));
  for(j=0;j<i;j++) if(dpd_get_le32(p+j*104)==id) FAIL(DPD_STATUS_BAD_PROFILE_COUNT,base,~0U,id);
  if(ch>1) FAIL(DPD_STATUS_BAD_SLOT_BINDING,base+4,1,ch);
  if(kind>3) FAIL(DPD_STATUS_BAD_WAVEFORM_TYPE,base+8,3,kind);
  if(mode==0 && kind>=2) FAIL(DPD_STATUS_UNSUPPORTED_MODE,base+8,1,kind);
  if(P(64)) FAIL(DPD_STATUS_BAD_PHASE_POLICY,base+64,0,P(64));
  if(!len || len>200000) FAIL(DPD_STATUS_BAD_CHANNEL_RANGE,base+12,200000,len);
  if(P(92)>65535) FAIL(DPD_STATUS_MANUAL_PARAM_OUT_OF_RANGE,base+92,65535,P(92));
  if(P(96)>65535) FAIL(DPD_STATUS_MANUAL_PARAM_OUT_OF_RANGE,base+96,65535,P(96));
  if(P(68)) FAIL(DPD_STATUS_RESERVED_NONZERO,base+68,0,P(68));
  if(ll) {
   if(!hold) FAIL(DPD_STATUS_BAD_LUT_HOLD,base+80,1,0);
   if(ll>65536) FAIL(DPD_STATUS_CAPACITY_EXCEEDED,base+76,65536,ll);
   if((uint64_t)ll*hold<len) FAIL(DPD_STATUS_BAD_LUT_LENGTH,base+76,len,(uint64_t)ll*hold);
   if((uint64_t)P(72)+(uint64_t)ll*4>lb) FAIL(DPD_STATUS_CAPACITY_EXCEEDED,base+72,lb,(uint64_t)P(72)+(uint64_t)ll*4);
  }
  if(kind>=2) {
   if(P(16)||P(20)) FAIL(DPD_STATUS_BAD_NLFM_RANGE,base+16,0,P(16)|P(20));
   if(!get64(q+32)||get64(q+32)>=(1ULL<<60)) FAIL(DPD_STATUS_BAD_NLFM_RANGE,base+32,~0U,P(32));
   if(kind==2 && get64(q+56)) FAIL(DPD_STATUS_BAD_NLFM_RANGE,base+56,0,P(56)|P(60));
   if(kind==3 && (get64(q+40)||get64(q+48))) FAIL(DPD_STATUS_BAD_NLFM_RANGE,base+40,0,P(40)|P(44)|P(48)|P(52));
   if(kind==3 && get64(q+56)>=(1ULL<<48)) FAIL(DPD_STATUS_BAD_NLFM_RANGE,base+56,~0U,P(56));
   if(sn && (uint64_t)P(84)+sn>gc) FAIL(DPD_STATUS_CAPACITY_EXCEEDED,base+84,gc,(uint64_t)P(84)+sn);
   if(get64(q+24)>=(1ULL<<60)||get64(q+40)>=(1ULL<<60)||get64(q+48)>=(1ULL<<60)) FAIL(DPD_STATUS_BAD_NLFM_RANGE,base+24,~0U,P(24));
   if(sn){uint64_t expected=0;uint32_t k;
    for(k=0;k<sn;k++) {const uint8_t *seg=p+go+(P(84)+k)*56;uint32_t segment_len=dpd_get_le32(seg+8);unsigned coeff;
     if(dpd_get_le32(seg)!=k||dpd_get_le32(seg+4)!=expected||!segment_len) FAIL(DPD_STATUS_BAD_NLFM_RANGE,(P(84)+k)*56,expected,dpd_get_le32(seg+4));
     for(coeff=12;coeff<=36;coeff+=8)if(get64(seg+coeff)>=(1ULL<<60)) FAIL(DPD_STATUS_BAD_NLFM_RANGE,(P(84)+k)*56+coeff,~0U,dpd_get_le32(seg+coeff));
     if(get64(seg+44)>=(1ULL<<48)) FAIL(DPD_STATUS_BAD_NLFM_RANGE,(P(84)+k)*56+44,~0U,dpd_get_le32(seg+44));
     expected+=segment_len;
    }
    if(expected!=len) FAIL(DPD_STATUS_BAD_NLFM_RANGE,base+88,len,expected);
   }

  } else {
   if(get64(q+40)||get64(q+48)||get64(q+56)) FAIL(DPD_STATUS_BAD_NLFM_RANGE,base+40,0,P(40)|P(48)|P(56));
   if(kind==1 && P(20)) FAIL(DPD_STATUS_BAD_WAVEFORM_TYPE,base+20,0,P(20));
  }
#undef P
 }
 slots=p+so;
 for(i=0;i<sc;i++) {
  const uint8_t *q=slots+i*48;uint32_t base=i*48,dur=dpd_get_le32(q+4),start[2]={0,0},end[2]={0,0};int used[2]={0,0};
  if(dpd_crc32_iso_hdlc(q,44)!=dpd_get_le32(q+44)) FAIL(DPD_STATUS_TABLE_CRC,base+44,dpd_get_le32(q+44),dpd_crc32_iso_hdlc(q,44));
  if(dpd_get_le32(q+8)>1||dpd_get_le32(q+20)>1) FAIL(DPD_STATUS_BAD_SLOT_BINDING,base+8,1,dpd_get_le32(q+8));
  if(!dur||dur>DPD_MAX_PRI_WORDS) FAIL(DPD_STATUS_SLOT_GEOMETRY,base+4,DPD_MAX_PRI_WORDS,dur);
  for(j=0;j<i;j++)if(dpd_get_le32(slots+j*48)==dpd_get_le32(q)) FAIL(DPD_STATUS_BAD_SLOT_BINDING,base,~0U,dpd_get_le32(q));
  if(!dpd_get_le32(q+32)) FAIL(DPD_STATUS_SLOT_GEOMETRY,base+32,1,0);
  if(dpd_get_le32(q+40)&~15U) FAIL(DPD_STATUS_RESERVED_NONZERO,base+40,0,dpd_get_le32(q+40));
  for(j=0;j<2;j++) {
   unsigned off=j?20:8; const uint8_t *prof;
   if(!dpd_get_le32(q+off)) continue;
   prof=profile_by_id(p,pc,dpd_get_le32(q+off+4));
   if(!prof) FAIL(DPD_STATUS_BAD_SLOT_BINDING,base+off+4,~0U,dpd_get_le32(q+off+4));
   if(dpd_get_le32(prof+4)!=j) FAIL(DPD_STATUS_BAD_SLOT_BINDING,base+off+4,j,dpd_get_le32(prof+4));
   if(comp && !dpd_get_le32(prof+76)) FAIL(DPD_STATUS_CORRECTION_LUT_FAULT,base+off+4,1,0);
   start[j]=dpd_get_le32(q+off+8);
   if((uint64_t)start[j]+dpd_get_le32(prof+12)>dur) FAIL(DPD_STATUS_SLOT_GEOMETRY,base+off+8,dur,(uint64_t)start[j]+dpd_get_le32(prof+12));
   end[j]=start[j]+dpd_get_le32(prof+12);used[j]=1;
   if(dpd_get_le32(prof+8)==1 && dpd_get_le32(prof+12)<64) FAIL(DPD_STATUS_MIN_DWELL_TOO_SHORT,base+off+8,64,dpd_get_le32(prof+12));
  }
  if(used[0]&&used[1]&&start[0]<end[1]&&start[1]<end[0]) FAIL(DPD_STATUS_SLOT_GEOMETRY,base,end[0],start[1]);
  if(dpd_get_le32(q+36)!=~0U&&!slot_present(slots,sc,dpd_get_le32(q+36))) FAIL(DPD_STATUS_BAD_SLOT_BINDING,base+36,~0U,dpd_get_le32(q+36));
 }
 for(i=0;i<gc;i++) {const uint8_t *q=p+go+i*56;
  if(dpd_crc32_iso_hdlc(q,52)!=dpd_get_le32(q+52)) FAIL(DPD_STATUS_TABLE_CRC,i*56+52,dpd_get_le32(q+52),dpd_crc32_iso_hdlc(q,52));
 }
 if(H(56)==1) {
  if(!slot_present(slots,sc,H(112))) FAIL(DPD_STATUS_BAD_SLOT_BINDING,112,~0U,H(112));
  if(!slot_present(slots,sc,H(116))||H(112)==H(116)) FAIL(DPD_STATUS_BAD_SLOT_BINDING,116,~0U,H(116));
 } else if(!slot_present(slots,sc,H(108))) FAIL(DPD_STATUS_BAD_SLOT_BINDING,108,~0U,H(108));
#undef H
#undef FAIL
 return DPD_STATUS_OK;
}

/* Exact integer cubic range checks. A cubic's extrema occur next to roots of
 * its quadratic first difference. Split that difference at its vertex, then
 * locate crossings by integer bisection; no floating-point or sample loop. */
typedef __int128 wide_int;
static wide_int finite_value(const int64_t a[4],uint32_t n)
{
 wide_int x=n;
 return (wide_int)a[0]+x*a[1]+x*(x-1)/2*a[2]+x*(x-1)*(x-2)/6*a[3];
}
static wide_int finite_delta(const int64_t a[4],uint32_t n)
{wide_int x=n;return (wide_int)a[1]+x*a[2]+x*(x-1)/2*a[3];}
static int amplitude_point_ok(const int64_t a[4],uint32_t n)
{wide_int v=finite_value(a,n);return v>=0 && v<=((wide_int)1<<60);}
static uint32_t clamp_index(wide_int n,uint32_t last)
{return n<0?0:n>last?last:(uint32_t)n;}
static int amplitude_range_ok(const uint8_t *segment,uint32_t samples)
{
 int64_t a[4];uint32_t cut[4],last=samples-1,i,j,count=2;
 for(i=0;i<4;i++){uint64_t raw=get64(segment+44+i*8);memcpy(&a[i],&raw,8);}
 if(!amplitude_point_ok(a,0)||!amplitude_point_ok(a,last))return 0;
 cut[0]=0;cut[1]=last;
 if(a[3]){wide_int vertex=-(wide_int)a[2]/a[3];cut[count++]=clamp_index(vertex,last);cut[count++]=clamp_index(vertex+1,last);}
 for(i=0;i<count;i++)for(j=i+1;j<count;j++)if(cut[j]<cut[i]){uint32_t swap=cut[i];cut[i]=cut[j];cut[j]=swap;}
 for(i=0;i+1<count;i++){
  uint32_t lo=cut[i],hi=cut[i+1],n;wide_int l=finite_delta(a,lo),r=finite_delta(a,hi);
  if(lo==hi)continue;
  if(l&&r&&((l<0)==(r<0)))continue;
  while(hi-lo>1){uint32_t mid=lo+(hi-lo)/2;wide_int m=finite_delta(a,mid);if(!m){lo=hi=mid;break;}if((m<0)==(l<0)){lo=mid;l=m;}else hi=mid;}
  for(n=lo>1?lo-1:0;n<=last && n<=hi+2;n++)if(!amplitude_point_ok(a,n))return 0;
 }
 return 1;
}

static dpd_status_t decode_online(const uint8_t *h,const uint8_t *p,size_t n,
                                  dpd_frame_info_t *f,dpd_error_detail_t *e)
{
 uint32_t pc,sc,gc,so,go,lo,lb,mode,comp,i,j,lab,general,capacity,owners[8]={0};
 unsigned char segment_used[DPD_ONLINE_MAX_SEGMENTS]={0};
 const uint8_t *slots;
#define O_FAIL(c,o,x,y) do{set_error(e,(c),(o),(uint32_t)(x),(uint32_t)(y));return(c);}while(0)
#define O_H(o) dpd_get_le32(h+(o))
 if(f->version_minor!=1)O_FAIL(DPD_STATUS_UNSUPPORTED_VERSION,5,1,f->version_minor);
 if(O_H(32)!=0x504c4e31U||O_H(36)!=3)O_FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,36,3,O_H(36));
 if(O_H(192)!=104||O_H(196)!=64||O_H(200)!=88)O_FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,192,104,O_H(192));
 if((O_H(204)&~63U)!=0 || (O_H(204)&7U)!=7U)O_FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,204,7,O_H(204));
 lab=O_H(204)&DPD_ONLINE_LAB_COMPACT;
 general=O_H(204)&DPD_ONLINE_GENERAL_NLFM;
 capacity=general?DPD_NLFM_MAX_PROFILE_SEGMENTS:DPD_LAB_MAX_PROFILE_SEGMENTS;
 f->mask_count=general?O_H(208):0;
 if(general&&(!lab||O_H(172)!=1U||f->mask_count>DPD_NLFM_MAX_MASKS))
  O_FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,204,DPD_ONLINE_LAB_COMPACT|DPD_ONLINE_GENERAL_NLFM,O_H(204));
 for(i=general?212:208;i<256;i++)if(h[i])O_FAIL(DPD_STATUS_RESERVED_NONZERO,i,0,h[i]);
 f->schema_version=3;f->profile_entry_bytes=104;f->slot_entry_bytes=64;f->segment_entry_bytes=88;f->feature_flags=O_H(204);
 f->plan_id=O_H(40);f->operation_id=O_H(48);f->boot_epoch=O_H(52);
 f->mode=mode=O_H(172);f->compensation_policy=comp=O_H(176);f->switch_policy=O_H(180);f->target_profile_id=O_H(184);f->dwell_words=O_H(188);
 f->profile_count=pc=O_H(72);f->slot_count=sc=O_H(76);f->segment_count=gc=O_H(80);
 f->slot_table_offset=so=O_H(88);f->segment_table_offset=go=O_H(92);f->lut_blob_offset=lo=O_H(96);f->lut_blob_bytes=lb=O_H(100);
 /* Mode 2 and its selectors are retired. Preserve their wire numbers so
  * stale clients receive an explicit rejection, never a different action. */
 if(mode==2 || f->message_type==DPD_MSG_PLAN_SWITCH_PROFILE ||
    f->message_type==DPD_MSG_PLAN_ARM || f->message_type==DPD_MSG_PLAN_DISARM)
  O_FAIL(DPD_STATUS_UNSUPPORTED_MODE,172,1,mode);
 if(mode>2)O_FAIL(DPD_STATUS_BAD_MODE,172,1,mode);
 if(comp>1)O_FAIL(DPD_STATUS_BAD_COMPENSATION_POLICY,176,1,comp);
 if(mode&&comp&&!general)O_FAIL(DPD_STATUS_COMPENSATION_NOT_ALLOWED,176,0,comp);
 if(lab&&mode&&(O_H(204)&8U))O_FAIL(DPD_STATUS_UNSUPPORTED_MODE,204,7U|DPD_ONLINE_LAB_COMPACT,O_H(204));
 if(!f->operation_id)O_FAIL(DPD_STATUS_BAD_OPERATION_ID,48,1,0);
 if(O_H(56)>1||O_H(60)||O_H(124)||O_H(120)>1)O_FAIL(DPD_STATUS_UNSUPPORTED_MODE,56,1,O_H(56));
 if(O_H(64)<1||O_H(64)>2||O_H(68)<1||O_H(68)>2)O_FAIL(DPD_STATUS_BAD_CHANNEL_RANGE,64,2,O_H(64));
 if(O_H(148)!=2500||O_H(152)!=16||O_H(156)!=16||get64(h+160)!=6400000000ULL||O_H(168)!=400000000)O_FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,148,2500,O_H(148));
 if(f->message_type==DPD_MSG_PLAN_STATUS||f->message_type==DPD_MSG_PLAN_STOP||f->message_type==DPD_MSG_PLAN_DISARM||f->message_type==DPD_MSG_PLAN_SWITCH_PROFILE||f->message_type==DPD_MSG_PLAN_ARM){
  const unsigned empty[]={44,72,76,80,84,88,92,96,100,104,208};
  if(general)O_FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,204,DPD_ONLINE_LAB_COMPACT,O_H(204));
  if(n)O_FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,16,0,n);
  for(i=0;i<sizeof(empty)/sizeof(empty[0]);i++)if(O_H(empty[i]))O_FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,empty[i],0,O_H(empty[i]));
  if(f->message_type==DPD_MSG_PLAN_SWITCH_PROFILE||f->message_type==DPD_MSG_PLAN_ARM){
   if(mode!=2)O_FAIL(DPD_STATUS_SWITCH_NOT_ARMED,172,2,mode);
   if(f->switch_policy>1||(lab&&f->switch_policy!=1))O_FAIL(DPD_STATUS_BAD_EXECUTION_MODE,180,1,f->switch_policy);
   if(!f->dwell_words||f->dwell_words>DPD_MAX_PRI_WORDS)O_FAIL(DPD_STATUS_SLOT_GEOMETRY,188,DPD_MAX_PRI_WORDS,f->dwell_words);
  }
  return DPD_STATUS_OK;
 }
 if(!pc||pc>8||(pc&1U))O_FAIL(DPD_STATUS_BAD_PROFILE_COUNT,72,8,pc);
 if(!sc||sc>4||(mode==0&&sc!=1))O_FAIL(DPD_STATUS_BAD_SLOT_COUNT,76,mode==0?1:4,sc);
 if(pc!=2*sc)O_FAIL(DPD_STATUS_BAD_PROFILE_COUNT,72,2*sc,pc);
 if(lab&&((mode!=2&&sc!=1)||(mode==2&&sc>DPD_LAB_MAX_PAIRS)))O_FAIL(DPD_STATUS_BAD_SLOT_COUNT,76,mode==2?DPD_LAB_MAX_PAIRS:1,sc);
 if(lab&&gc>2U*capacity)O_FAIL(DPD_STATUS_CAPACITY_EXCEEDED,80,2U*capacity,gc);
 if(gc>4096)O_FAIL(DPD_STATUS_CAPACITY_EXCEEDED,80,4096,gc);
 if(O_H(84)||(uint64_t)pc*104!=so||(uint64_t)so+sc*64!=go||(uint64_t)go+gc*88!=lo)O_FAIL(DPD_STATUS_BAD_PLAN_SCHEMA,88,pc*104,so);
 if(lo>n||(uint64_t)lb+8U*f->mask_count!=n-lo)O_FAIL(DPD_STATUS_CAPACITY_EXCEEDED,96,n,lo);
 if(mode&&lb&&!general)O_FAIL(DPD_STATUS_COMPENSATION_NOT_ALLOWED,100,0,lb);
 if(lb>DPD_MAX_PAYLOAD_BYTES)O_FAIL(DPD_STATUS_CAPACITY_EXCEEDED,100,DPD_MAX_PAYLOAD_BYTES,lb);
 if(dpd_crc32_iso_hdlc(p,lo)!=O_H(44))O_FAIL(DPD_STATUS_TABLE_CRC,44,O_H(44),dpd_crc32_iso_hdlc(p,lo));
 if((lb?dpd_crc32_iso_hdlc(p+lo,lb):0)!=O_H(104))O_FAIL(DPD_STATUS_TABLE_CRC,104,O_H(104),lb?dpd_crc32_iso_hdlc(p+lo,lb):0);
 for(i=0;i<pc;i++){
  const uint8_t *q=p+i*104;uint32_t id=dpd_get_le32(q),ch=dpd_get_le32(q+4),kind=dpd_get_le32(q+8),len=dpd_get_le32(q+12),sn=dpd_get_le32(q+88),off=dpd_get_le32(q+84),ll=dpd_get_le32(q+76),hold=dpd_get_le32(q+80),lut=dpd_get_le32(q+72);uint64_t coverage=0,prefetch_complete=0;
  if(dpd_crc32_iso_hdlc(q,100)!=dpd_get_le32(q+100))O_FAIL(DPD_STATUS_TABLE_CRC,i*104+100,0,dpd_get_le32(q+100));
  if(id>65535||ch!=(i&1U))O_FAIL(DPD_STATUS_BAD_SLOT_BINDING,i*104+4,i&1U,ch);
  for(j=0;j<i;j++)if(dpd_get_le32(p+j*104)==id)O_FAIL(DPD_STATUS_BAD_PROFILE_COUNT,i*104,~0U,id);
  if(kind>(lab?2U:3U)||(mode==0&&kind>1))O_FAIL(DPD_STATUS_BAD_WAVEFORM_TYPE,i*104+8,mode==0?1:(lab?2:3),kind);
  if(!len||len>DPD_MAX_CHANNEL_WORDS)O_FAIL(DPD_STATUS_BAD_CHANNEL_RANGE,i*104+12,200000,len);
  if(lab&&mode==2&&len>DPD_LAB_AGILE_MAX_WORDS)O_FAIL(DPD_STATUS_BAD_CHANNEL_RANGE,i*104+12,DPD_LAB_AGILE_MAX_WORDS,len);
  if(dpd_get_le32(q+64)||dpd_get_le32(q+68))O_FAIL(DPD_STATUS_BAD_PHASE_POLICY,i*104+64,0,dpd_get_le32(q+64));
  if(dpd_get_le32(q+92)>65535||dpd_get_le32(q+96)>65535)O_FAIL(DPD_STATUS_MANUAL_PARAM_OUT_OF_RANGE,i*104+92,65535,dpd_get_le32(q+92));
  if(dpd_get_le32(q+92)!=65535||dpd_get_le32(q+96))O_FAIL(DPD_STATUS_MANUAL_PARAM_OUT_OF_RANGE,i*104+92,65535,dpd_get_le32(q+92));
  if(kind==1&&dpd_get_le32(q+20))O_FAIL(DPD_STATUS_BAD_WAVEFORM_TYPE,i*104+20,0,dpd_get_le32(q+20));
  if((mode&&!sn)||sn>(general?DPD_NLFM_MAX_PROFILE_SEGMENTS:512U)||(uint64_t)off+sn>gc)O_FAIL(DPD_STATUS_CAPACITY_EXCEEDED,i*104+88,512,sn);
  if(lab&&!sn)O_FAIL(DPD_STATUS_CAPACITY_EXCEEDED,i*104+88,1,sn);
  if(lab&&sn>capacity)O_FAIL(DPD_STATUS_CAPACITY_EXCEEDED,i*104+88,capacity,sn);
  if(mode&&!general&&(ll||hold||lut))O_FAIL(DPD_STATUS_COMPENSATION_NOT_ALLOWED,i*104+72,0,ll|hold|lut);
  if(!mode||general){
   if(general&&!comp&&(ll||hold||lut))O_FAIL(DPD_STATUS_COMPENSATION_NOT_ALLOWED,i*104+72,0,ll|hold|lut);
   if(comp&&!ll)O_FAIL(DPD_STATUS_CORRECTION_LUT_FAULT,i*104+76,1,ll);
   if(ll){if(!hold||ll>65536||(uint64_t)ll*hold<len||(uint64_t)lut+ll*4>lb||(lut&3U))O_FAIL(DPD_STATUS_BAD_LUT_LENGTH,i*104+76,len,ll);}
   else if(hold||lut)O_FAIL(DPD_STATUS_BAD_LUT_LAYOUT,i*104+72,0,hold|lut);
   if(general&&ll){
    for(j=0;j<ll;j++)if(dpd_get_le32(p+lo+lut+4U*j)&65535U)
     O_FAIL(DPD_STATUS_BAD_COMPENSATION_POLICY,lo+lut+4U*j,0,dpd_get_le32(p+lo+lut+4U*j)&65535U);
   }
  }
  for(j=0;j<sn;j++){
   const uint8_t *s=p+go+(off+j)*88;uint32_t sw=dpd_get_le32(s+8);
   if(segment_used[off+j])O_FAIL(DPD_STATUS_BAD_SLOT_BINDING,go+(off+j)*88,0,off+j);
   segment_used[off+j]=1;
   if(dpd_get_le32(s)!=j||dpd_get_le32(s+4)!=coverage||!sw||coverage+sw>len)O_FAIL(DPD_STATUS_BAD_NLFM_RANGE,go+(off+j)*88+4,coverage,dpd_get_le32(s+4));
   if(get64(s+12)>=(1ULL<<60)||dpd_get_le32(s+76)||dpd_get_le32(s+80))O_FAIL(DPD_STATUS_BAD_NLFM_RANGE,go+(off+j)*88+12,0,dpd_get_le32(s+12));
   if(dpd_crc32_iso_hdlc(s,84)!=dpd_get_le32(s+84))O_FAIL(DPD_STATUS_TABLE_CRC,go+(off+j)*88+84,0,dpd_get_le32(s+84));
   /* Three cached heads and a four-entry queue: one conservative serial
    * prefetch, released after the segment three positions earlier starts.
    * Keep short guards that actually meet their deadline; no blanket minlen. */
   if(lab&&j>=3){
    uint64_t earliest=0;
    if(j>3){uint32_t release=dpd_get_le32(p+go+(off+j-3)*88+4);earliest=prefetch_complete+1;if(earliest<release)earliest=release;}
    prefetch_complete=earliest+(general?DPD_NLFM_PREFETCH_WORDS:DPD_LAB_PREFETCH_LATENCY_WORDS);
    if(prefetch_complete>=coverage)O_FAIL(DPD_STATUS_BAD_NLFM_RANGE,go+(off+j)*88+4,prefetch_complete+1,coverage);
   }
   if(lab&&mode&&(get64(s+52)||get64(s+60)||get64(s+68)))O_FAIL(DPD_STATUS_UNSUPPORTED_MODE,go+(off+j)*88+52,0,1);
   if(lab&&mode&&get64(s+44)!=get64(p+go+off*88+44))O_FAIL(DPD_STATUS_UNSUPPORTED_MODE,go+(off+j)*88+44,dpd_get_le32(p+go+off*88+44),dpd_get_le32(s+44));
   if(!amplitude_range_ok(s,sw*16))O_FAIL(DPD_STATUS_BAD_NLFM_RANGE,go+(off+j)*88+44,1U<<28,dpd_get_le32(s+48));
   coverage+=sw;
  }
  if(sn&&coverage!=len)O_FAIL(DPD_STATUS_BAD_NLFM_RANGE,i*104+88,len,coverage);
 }
 for(i=0;i<gc;i++)if(!segment_used[i])O_FAIL(DPD_STATUS_BAD_SLOT_BINDING,go+i*88,1,0);
 slots=p+so;
 if(general&&!f->mask_count&&dpd_get_le32(slots+8)==1&&dpd_get_le32(slots+20)==1)
  O_FAIL(DPD_STATUS_SLOT_GEOMETRY,208,1,0);
 if(f->mask_count){
  uint32_t words=dpd_get_le32(p+12),previous=0;
  if(dpd_get_le32(slots+8)!=1 || dpd_get_le32(slots+20)!=1 || dpd_get_le32(p+116)!=words ||
     dpd_get_le32(slots+16)||dpd_get_le32(slots+28)||dpd_get_le32(slots+44)||
     dpd_get_le32(slots+48)||dpd_get_le32(slots+52)!=dpd_get_le32(slots+56))
   O_FAIL(DPD_STATUS_SLOT_GEOMETRY,so,0,1);
  for(i=0;i<f->mask_count;i++){
   uint32_t at=lo+lb+i*8,word=dpd_get_le32(p+at);
   if(word>=words||(i&&word<=previous)||dpd_get_le32(p+at+4)>65535U)
    O_FAIL(DPD_STATUS_SLOT_GEOMETRY,at,words,word);
   previous=word;
  }
 }
 for(i=0;i<sc;i++){
  const uint8_t *s=slots+i*64;uint32_t id=dpd_get_le32(s),dur=dpd_get_le32(s+4),enabled=0;
  if(dpd_crc32_iso_hdlc(s,60)!=dpd_get_le32(s+60))O_FAIL(DPD_STATUS_TABLE_CRC,so+i*64+60,0,dpd_get_le32(s+60));
  if(!dur||dur>400000||!dpd_get_le32(s+32)||dpd_get_le32(s+36)!=~0U||(dpd_get_le32(s+40)&~15U))O_FAIL(DPD_STATUS_SLOT_GEOMETRY,so+i*64+4,400000,dur);
  for(j=0;j<i;j++)if(dpd_get_le32(slots+j*64)==id)O_FAIL(DPD_STATUS_BAD_SLOT_BINDING,so+i*64,~0U,id);
  for(j=0;j<2;j++){
   uint32_t o=j?20:8,en=dpd_get_le32(s+o),pid=dpd_get_le32(s+o+4),start=dpd_get_le32(s+o+8),fine=dpd_get_le32(s+44+j*4),tail=dpd_get_le32(s+52+j*4),k;const uint8_t *q=profile_by_id(p,pc,pid);uint64_t end;
   if(en>1||fine>15||tail<1||tail>16||!q||dpd_get_le32(q+4)!=j)O_FAIL(DPD_STATUS_BAD_SLOT_BINDING,so+i*64+o,1,en);
   for(k=0;k<pc;k++)if(dpd_get_le32(p+k*104)==pid){owners[k]++;break;}
   if(j){uint32_t z;for(z=0;z<pc;z++)if(dpd_get_le32(p+z*104)==dpd_get_le32(s+12))break;if(k!=z+1)O_FAIL(DPD_STATUS_BAD_SLOT_BINDING,so+i*64+o+4,z+1,k);}
   if(en){enabled++;end=(uint64_t)start*16+fine+(uint64_t)(dpd_get_le32(q+12)-1)*16+tail;if(end>(uint64_t)dur*16)O_FAIL(DPD_STATUS_SLOT_GEOMETRY,so+i*64+o+8,dur*16,end);}
  }
  if(!enabled)O_FAIL(DPD_STATUS_BAD_SLOT_BINDING,so+i*64+8,1,0);
 }
 for(i=0;i<pc;i++)if(owners[i]!=1)O_FAIL(DPD_STATUS_BAD_SLOT_BINDING,i*104,1,owners[i]);
 for(i=0;i<sc;i++)if(dpd_get_le32(slots+i*64)==O_H(108))break;
 if(i==sc)O_FAIL(DPD_STATUS_BAD_SLOT_BINDING,108,~0U,O_H(108));
 if(f->target_profile_id!=dpd_get_le32(slots+i*64+12))O_FAIL(DPD_STATUS_BAD_SLOT_BINDING,184,dpd_get_le32(slots+i*64+12),f->target_profile_id);
 if(lab&&mode==2&&f->switch_policy!=1)O_FAIL(DPD_STATUS_BAD_EXECUTION_MODE,180,1,f->switch_policy);
 if(mode==2&&(f->switch_policy>1||!f->dwell_words||f->dwell_words>dpd_get_le32(slots+i*64+4)))O_FAIL(DPD_STATUS_SLOT_GEOMETRY,188,dpd_get_le32(slots+i*64+4),f->dwell_words);
#undef O_H
#undef O_FAIL
 return DPD_STATUS_OK;
}
dpd_status_t waveform_protocol_validate_frame(const uint8_t *header,
                                         size_t header_bytes,
                                         const uint8_t *payload,
                                         size_t payload_bytes,
                                         dpd_frame_info_t *frame,
                                         dpd_error_detail_t *error)
{
    dpd_status_t status = waveform_protocol_peek_header(header, header_bytes, frame, error);
    uint32_t actual_crc;
    if (status != DPD_STATUS_OK) {
        return status;
    }
    if ((header_bytes != frame->header_bytes) ||
        (payload_bytes != frame->payload_bytes) ||
        ((payload_bytes != 0U) && (payload == NULL))) {
        set_error(error, DPD_STATUS_BAD_LUT_LAYOUT, 16U,
                  frame->payload_bytes, (uint32_t)payload_bytes);
        return DPD_STATUS_BAD_LUT_LAYOUT;
    }
    actual_crc = waveform_protocol_header_crc(header, header_bytes);
    if (actual_crc != frame->header_crc32) {
        set_error(error, DPD_STATUS_HEADER_CRC, 24U, frame->header_crc32, actual_crc);
        return DPD_STATUS_HEADER_CRC;
    }
    if (payload_bytes == 0U) {
        if (frame->payload_crc32 != 0U) {
            set_error(error, DPD_STATUS_PAYLOAD_CRC, 20U, 0U, frame->payload_crc32);
            return DPD_STATUS_PAYLOAD_CRC;
        }
    } else {
        actual_crc = dpd_crc32_iso_hdlc(payload, payload_bytes);
        if (actual_crc != frame->payload_crc32) {
            set_error(error, DPD_STATUS_PAYLOAD_CRC, 20U,
                      frame->payload_crc32, actual_crc);
            return DPD_STATUS_PAYLOAD_CRC;
        }
    }
    if(frame->message_type>=DPD_MSG_PLAN_VALIDATE && frame->message_type<=DPD_MSG_PLAN_DISARM && dpd_get_le32(header+36)==DPD_SCHEMA_ONLINE){
        status=decode_online(header,payload,payload_bytes,frame,error);
        if(status!=DPD_STATUS_OK)return status;
        set_error(error,DPD_STATUS_OK,DPD_ERROR_OFFSET_UNKNOWN,0,0);return DPD_STATUS_OK;
    }
    if(frame->message_type==DPD_MSG_PLAN_ARM || frame->message_type==DPD_MSG_PLAN_DISARM){
        set_error(error,DPD_STATUS_BAD_PLAN_SCHEMA,36,3,dpd_get_le32(header+36));return DPD_STATUS_BAD_PLAN_SCHEMA;
    }
    if (frame->message_type == (uint8_t)DPD_MSG_UPDATE) {
        status = decode_update(header, payload, payload_bytes, frame, error);
        if (status != DPD_STATUS_OK) {
            return status;
        }
    }
    if (frame->message_type >= DPD_MSG_PLAN_VALIDATE && frame->message_type <= DPD_MSG_PLAN_STOP) {
        status = decode_plan(header,payload,payload_bytes,frame,error);
        if(status != DPD_STATUS_OK) return status;
    }
    if (frame->message_type == (uint8_t)DPD_MSG_PLAN_SWITCH_PROFILE) {
        size_t index;
        const unsigned empty_fields[] = {44,72,76,80,84,88,92,96,100,104};
        if (dpd_get_le32(header+32) != 0x504C4E31U) {
            set_error(error,DPD_STATUS_BAD_PLAN_SCHEMA,32U,0x504C4E31U,dpd_get_le32(header+32));
            return DPD_STATUS_BAD_PLAN_SCHEMA;
        }
        if (dpd_get_le32(header+36) != 2U) {
            set_error(error,DPD_STATUS_BAD_PLAN_SCHEMA,36U,2U,dpd_get_le32(header+36));
            return DPD_STATUS_BAD_PLAN_SCHEMA;
        }
        if (dpd_get_le32(header+124) != 0U) {
            set_error(error,DPD_STATUS_UNSUPPORTED_MODE,124U,0U,dpd_get_le32(header+124));
            return DPD_STATUS_UNSUPPORTED_MODE;
        }
        if (payload_bytes != 0U || dpd_get_le32(header+172) != 2U) {
            set_error(error,DPD_STATUS_SWITCH_NOT_ARMED,172U,2U,dpd_get_le32(header+172));
            return DPD_STATUS_SWITCH_NOT_ARMED;
        }
        if (dpd_get_le32(header+176) != 0U) {
            set_error(error,DPD_STATUS_COMPENSATION_NOT_ALLOWED,176U,0U,dpd_get_le32(header+176));
            return DPD_STATUS_COMPENSATION_NOT_ALLOWED;
        }
        if (dpd_get_le32(header+180) > 1U) {
            set_error(error,DPD_STATUS_BAD_EXECUTION_MODE,180U,1U,dpd_get_le32(header+180));
            return DPD_STATUS_BAD_EXECUTION_MODE;
        }
        if (dpd_get_le32(header+188) < 64U) {
            set_error(error,DPD_STATUS_MIN_DWELL_TOO_SHORT,188U,64U,dpd_get_le32(header+188));
            return DPD_STATUS_MIN_DWELL_TOO_SHORT;
        }
        if (dpd_get_le32(header+48) == 0U) {
            set_error(error,DPD_STATUS_BAD_OPERATION_ID,48U,1U,0U);
            return DPD_STATUS_BAD_OPERATION_ID;
        }
        for (index=0; index<sizeof(empty_fields)/sizeof(empty_fields[0]); ++index)
            if (dpd_get_le32(header+empty_fields[index]) != 0U) {
                set_error(error,DPD_STATUS_SWITCH_NOT_ARMED,empty_fields[index],0U,dpd_get_le32(header+empty_fields[index]));
                return DPD_STATUS_SWITCH_NOT_ARMED;
            }
        for (index=192; index<256; ++index)
            if (header[index] != 0U) {
                set_error(error,DPD_STATUS_RESERVED_NONZERO,(uint32_t)index,0U,header[index]);
                return DPD_STATUS_RESERVED_NONZERO;
            }
        frame->plan_id=dpd_get_le32(header+40);
        frame->operation_id=dpd_get_le32(header+48);
        frame->boot_epoch=dpd_get_le32(header+52);
        frame->target_profile_id=dpd_get_le32(header+184);
        frame->switch_policy=dpd_get_le32(header+180);
        frame->dwell_words=dpd_get_le32(header+188);
        frame->schema_version=2;frame->profile_entry_bytes=104;frame->slot_entry_bytes=48;frame->segment_entry_bytes=56;
    }
    set_error(error, DPD_STATUS_OK, DPD_ERROR_OFFSET_UNKNOWN, 0U, 0U);
    return DPD_STATUS_OK;
}

void waveform_protocol_build_header(uint8_t *header, uint16_t header_bytes,
                               uint8_t message_type, uint8_t flags,
                               uint32_t transaction_id, uint32_t payload_bytes,
                               uint32_t payload_crc32, uint32_t status_code)
{
    memset(header, 0, header_bytes);
    dpd_put_le32(&header[0], DPD_PROTOCOL_MAGIC_U32);
    header[4] = (uint8_t)DPD_PROTOCOL_VERSION_MAJOR;
    header[5] = (uint8_t)DPD_PROTOCOL_VERSION_MINOR;
    header[6] = message_type;
    header[7] = flags;
    dpd_put_le16(&header[8], header_bytes);
    dpd_put_le32(&header[12], transaction_id);
    dpd_put_le32(&header[16], payload_bytes);
    dpd_put_le32(&header[20], payload_bytes == 0U ? 0U : payload_crc32);
    dpd_put_le32(&header[28], status_code);
    dpd_put_le32(&header[24], waveform_protocol_header_crc(header, header_bytes));
}

const char *waveform_protocol_status_name(dpd_status_t status)
{
    static const char *const names[] = {
        "OK", "BAD_MAGIC", "UNSUPPORTED_VERSION", "UNSUPPORTED_MESSAGE",
        "BAD_HEADER_BYTES", "PAYLOAD_TOO_LARGE", "FRAME_TIMEOUT", "HEADER_CRC",
        "PAYLOAD_CRC", "BAD_TRANSACTION_ID", "RESERVED_NONZERO",
        "BAD_CHANNEL_COUNT", "BAD_CHANNEL_RANGE", "BAD_LUT_HOLD",
        "BAD_LUT_LENGTH", "BAD_LUT_LAYOUT", "CHANNEL_CRC",
        "DUPLICATE_CONFLICT", "SERVER_BUSY", "CONNECTION_ABORTED",
        "NOT_SAFE_IDLE", "HW_TIMEOUT", "HW_REJECTED", "INTERNAL",
        "BRAM_PROGRAM", "SHADOW_WRITE", "COMMIT_REJECTED", "APPLY_TIMEOUT",
        "BAD_PLAN_SCHEMA", "BAD_EXECUTION_MODE", "BAD_PROFILE_COUNT", "BAD_SLOT_COUNT",
        "BAD_WAVEFORM_TYPE", "BAD_NLFM_RANGE", "BAD_PHASE_POLICY", "BAD_SLOT_BINDING",
        "MIN_DWELL_TOO_SHORT", "SLOT_GEOMETRY", "UNSUPPORTED_MODE", "TABLE_CRC",
        "CAPACITY_EXCEEDED", "GENERATION_MISMATCH", "PLAN_NOT_LOADED", "NOT_SEALED",
        "OPERATION_CONFLICT", "BAD_OPERATION_ID", "EPOCH_MISMATCH", "BAD_MODE",
        "BAD_COMPENSATION_POLICY", "COMPENSATION_NOT_ALLOWED", "MANUAL_PARAM_OUT_OF_RANGE",
        "SWITCH_TARGET_NOT_PRELOADED", "SWITCH_NOT_ARMED", "MODE_SWITCH_REQUIRES_RELOAD",
        "BASE_COEFF_FAULT", "CORRECTION_LUT_FAULT"
    };
    uint32_t index = (uint32_t)status;
    return index < (sizeof(names) / sizeof(names[0])) ? names[index] : "UNKNOWN";
}
