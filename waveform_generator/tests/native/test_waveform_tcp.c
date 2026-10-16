#define WAVEFORM_MODEL_ONLY
#define checks hal_checks
#include "mock_waveform_hardware.c"
#undef checks
#undef CHECK
#define main legacy_stream_suite
#include "mock_tcp_stream.c"
#undef main
#include "compact_plan_frames.h"
#include "mock_compact_waveform_model.h"
static void lab_tick(void){now++;if((now&63)==0)now_ms++;waveform_tcp_server_server_poll();}
static void lab_terminal(void){unsigned guard=200000;while(!transmitted_bytes&&guard--)lab_tick();CHECK(transmitted_bytes);}
static void lab_wire(uint8_t type,uint32_t status,uint32_t bytes)
{CHECK(dpd_get_le32(transmitted+16)==bytes&&transmitted_bytes==32+bytes&&transmitted[5]==1);CHECK(dpd_get_le32(transmitted+20)==dpd_crc32_iso_hdlc(transmitted+32,bytes));expect_response(type,status);}
int main(void)
{
 uint8_t *p,*arm,*stop,*status,*old,*retired,hello[32];size_t retired_n;size_t n;unsigned i,count;
 p=lab_frame(1,1,32,200000,&n);arm=lab_selector(p,DPD_MSG_PLAN_ARM,2,2);stop=lab_selector(p,DPD_MSG_PLAN_STOP,3,0);status=lab_selector(p,DPD_MSG_PLAN_STATUS,4,0);
 lab_reset();waveform_tcp_server_attach_transaction_manager(NULL);waveform_tcp_server_attach_waveform_manager(&vcontrol);CHECK(!waveform_tcp_server_server_init());connect_client();
 waveform_protocol_build_header(hello,32,DPD_MSG_HELLO,1,1,0,0,0);hello[5]=1;dpd_put_le32(hello+24,waveform_protocol_header_crc(hello,32));fresh_output();send_frame(hello,32,1);
 CHECK((dpd_get_le32(transmitted+36)&0x320U)==0x300U);CHECK(dpd_get_le32(transmitted+64)==WAVEFORM_ABI_ID&&dpd_get_le32(transmitted+68)==WAVEFORM_COMPACT_ABI_VERSION&&dpd_get_le32(transmitted+72)==128&&dpd_get_le32(transmitted+76)==256);lab_wire(DPD_MSG_HELLO_ACK,0,48);
 old=malloc(n);CHECK(old);memcpy(old,p,n);dpd_put_le32(old+204,7);lab_repair(old,n);fresh_output();send_frame(old,n,0);lab_wire(DPD_MSG_NACK,DPD_STATUS_UNSUPPORTED_MODE,16);CHECK(!pl.counts[WAVEFORM_CMD_BEGIN]);
 fresh_output();send_frame(p,n,0);lab_terminal();lab_wire(DPD_MSG_PLAN_APPLIED,0,32);CHECK(pl.binding_count==1&&pl.schema==3&&lab_begin_flags==0x17&&lab_seal_flags==0x17);
 /* Retired mode and selectors must fail before any hardware mutation. */
 count=pl.counts[WAVEFORM_CMD_BEGIN];
 retired=lab_frame(2,3,32,20000,&retired_n);
 fresh_output();send_frame(retired,retired_n,0);lab_wire(DPD_MSG_NACK,DPD_STATUS_UNSUPPORTED_MODE,16);free(retired);
 for(i=0;i<3;i++){
  const uint8_t types[3]={DPD_MSG_PLAN_ARM,DPD_MSG_PLAN_SWITCH_PROFILE,DPD_MSG_PLAN_DISARM};
  amend_v(arm,types[i],2);fresh_output();send_frame(arm,256,1);lab_wire(DPD_MSG_NACK,DPD_STATUS_UNSUPPORTED_MODE,16);
 }
 CHECK(pl.counts[WAVEFORM_CMD_BEGIN]==count&&!pl.counts[WAVEFORM_CMD_ARM]&&!pl.counts[WAVEFORM_CMD_SWITCH]);
 fresh_output();send_frame(status,256,0);lab_wire(DPD_MSG_PLAN_STATUS_ACK,0,256);
 CHECK(dpd_get_le32(transmitted+32+6*4)==1);
 puts("WAVEFORM_LAB_TCP_RETIRED_GROUP_MODE_ARM_SWITCH_DISARM_REJECTED=PASS");
 count=pl.counts[WAVEFORM_CMD_PUBLISH];amend_v(p,DPD_MSG_PLAN_LOAD_APPLY,5);fresh_output();send_frame(p,n,0);
 for(i=0;i<200000&&pl.counts[WAVEFORM_CMD_PUBLISH]==count;i++)lab_tick();
 CHECK(pl.counts[WAVEFORM_CMD_PUBLISH]==count+1&&!transmitted_bytes);pl.hold=1;close_client();connect_client();fresh_output();for(i=0;i<12;i++)lab_tick();CHECK(!transmitted_bytes);pl.hold=0;for(i=0;i<24;i++)lab_tick();CHECK(!transmitted_bytes&&!vcontrol.resolving);send_frame(p,n,1);lab_wire(DPD_MSG_PLAN_APPLIED,0,32);CHECK(pl.counts[WAVEFORM_CMD_PUBLISH]==count+1);
 fresh_output();p[n-1]^=1;send_frame(p,n,0);lab_wire(DPD_MSG_NACK,DPD_STATUS_PAYLOAD_CRC,16);p[n-1]^=1;
 amend_v(p,DPD_MSG_PLAN_START,6);fresh_output();send_frame(p,n,0);pl.hold=1;now_ms+=5001;waveform_tcp_server_server_poll();lab_wire(DPD_MSG_NACK,DPD_STATUS_HW_TIMEOUT,16);CHECK(vcontrol.resolving);
 amend_v(stop,DPD_MSG_PLAN_STOP,7);fresh_output();send_frame(stop,256,1);pl.hold=0;lab_terminal();lab_wire(DPD_MSG_PLAN_STOPPED,0,32);CHECK(!vcontrol.resolving&&!pl.snapshot[4]&&!pl.snapshot[19]&&!lab_removed_reads&&!lab_removed_writes);
 puts("WAVEFORM_LAB_TCP_FRAGMENTATION_LOST_ACK_CRC_TIMEOUT_STOP_NO_LEGACY_MMIO=PASS");
 fresh_output();lab_test_version=0x00030002;send_frame(hello,32,1);lab_wire(DPD_MSG_HELLO_ACK,0,32);CHECK(!(dpd_get_le32(transmitted+36)&0x300U));
 free(p);free(arm);free(stop);free(status);free(old);waveform_tcp_server_server_shutdown();waveform_tcp_server_attach_waveform_manager(NULL);CHECK(!pcbs&&!pbufs);
 printf("WAVEFORM_LAB_TCP_PASS callback_checks=%u hal_checks=%u hardware=NOT_RUN\n",checks,hal_checks);return 0;
}
