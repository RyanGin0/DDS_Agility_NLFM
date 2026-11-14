#include "waveform_protocol.h"
#include <stdio.h>
#include <string.h>
#define CHECK(x) do {if(!(x)){fprintf(stderr,"CW_PROTOCOL_FAIL line=%d\n",__LINE__);return 1;}}while(0)
int main(void){
 uint8_t header[32]={0},payload[136]={0};dpd_frame_info_t f;dpd_error_detail_t e;
 dpd_put_le32(header,DPD_PROTOCOL_MAGIC_U32);header[4]=1;header[6]=DPD_MSG_CW_SEQUENCE;header[7]=1;
 header[8]=32;dpd_put_le32(header+12,1001);dpd_put_le32(header+16,sizeof(payload));
 dpd_put_le32(payload,0x43575132U);dpd_put_le32(payload+4,10);dpd_put_le32(payload+8,32);dpd_put_le32(payload+12,6);
 dpd_put_le32(header+20,dpd_crc32_iso_hdlc(payload,sizeof(payload)));
 dpd_put_le32(header+24,waveform_protocol_header_crc(header,sizeof(header)));
 CHECK(waveform_protocol_validate_frame(header,sizeof(header),payload,sizeof(payload),&f,&e)==DPD_STATUS_OK);
 CHECK(f.message_type==DPD_MSG_CW_SEQUENCE && f.header_bytes==32 && f.payload_bytes==136);
 payload[135]^=1;CHECK(waveform_protocol_validate_frame(header,sizeof(header),payload,sizeof(payload),&f,&e)==DPD_STATUS_PAYLOAD_CRC);payload[135]^=1;
 header[12]^=1;CHECK(waveform_protocol_validate_frame(header,sizeof(header),payload,sizeof(payload),&f,&e)==DPD_STATUS_HEADER_CRC);
 puts("CW_PROTOCOL_PASS valid=1 payload_crc=1 header_crc=1");return 0;
}
