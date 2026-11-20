#define WAVEFORM_MODEL_ONLY
#define checks hal_checks
#include "mock_waveform_hardware.c"
#undef checks
#undef CHECK
#define main legacy_stream_suite
#include "mock_tcp_stream.c"
#undef main
#include "mock_compact_waveform_model.h"
#include "compact_plan_frames.h"
static void lab_wire(uint8_t type,uint32_t status,uint32_t bytes)
{if(dpd_get_le32(transmitted+28)!=status)fprintf(stderr,"CW TCP mismatch expected=%u got=%u calls=%u type=%u\n",status,dpd_get_le32(transmitted+28),0U,transmitted[6]);CHECK(dpd_get_le32(transmitted+16)==bytes&&transmitted_bytes==32+bytes&&transmitted[5]==0);CHECK(dpd_get_le32(transmitted+20)==dpd_crc32_iso_hdlc(transmitted+32,bytes));expect_response(type,status);}
static unsigned cw_calls;
static dpd_status_t cw_stub(void *v,const uint32_t c[32],uint32_t r[64])
{
 (void)v;cw_calls++;memset(r,0,256);r[0]=3;r[40]=DPD_CWQ2_CAPABILITY;r[53]=256;r[54]=256;r[55]=7;
 if(c[0]==32)CHECK(c[1]==0 && c[2]==256 && c[3]==1 && c[4]==123);
 return DPD_STATUS_OK;
}
static void make_cw(uint8_t f[168],uint32_t magic,uint32_t epoch,uint32_t op)
{
 memset(f,0,168);dpd_put_le32(f+32,magic);dpd_put_le32(f+36,epoch);dpd_put_le32(f+40,op);
 if(op==32){dpd_put_le32(f+48,256);dpd_put_le32(f+52,1);dpd_put_le32(f+56,123);}
 waveform_protocol_build_header(f,32,DPD_MSG_CW_SEQUENCE,1,77,136,dpd_crc32_iso_hdlc(f+32,136),0);
}
int main(void)
{
 uint8_t frame[168];lab_reset();vcontrol.hal.cw_command=cw_stub;
 waveform_tcp_server_attach_transaction_manager(NULL);waveform_tcp_server_attach_waveform_manager(&vcontrol);CHECK(!waveform_tcp_server_server_init());connect_client();for(unsigned i=0;i<32;i++){v_tick();waveform_tcp_server_server_poll();}
 /* Establish a successful historical STOP before CW takes ownership. */
 {
  size_t n;unsigned guard=1000;uint8_t *plan=lab_frame(1,1,1,100,&n);
  uint8_t *stop=lab_selector(plan,DPD_MSG_PLAN_STOP,1,0);
  fresh_output();send_frame(stop,256,1);
  while(!transmitted_bytes&&guard--){v_tick();waveform_tcp_server_server_poll();}
  expect_response(DPD_MSG_PLAN_STOPPED,DPD_STATUS_OK);free(plan);free(stop);
 }
 make_cw(frame,0x43573531U,vcontrol.boot_epoch,32);fresh_output();send_frame(frame,sizeof(frame),1);
 lab_wire(DPD_MSG_NACK,DPD_STATUS_BAD_LUT_LAYOUT,16);CHECK(cw_calls==0);
 make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch+1,32);fresh_output();send_frame(frame,sizeof(frame),1);
 lab_wire(DPD_MSG_NACK,DPD_STATUS_EPOCH_MISMATCH,16);CHECK(cw_calls==0);
 vcontrol.armed_operation=99;vcontrol.armed_target=3;vcontrol.armed_generation=2;
 make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch,32);fresh_output();send_frame(frame,sizeof(frame),1);
 lab_wire(DPD_MSG_CW_SEQUENCE_ACK,0,256);CHECK(cw_calls==1 && dpd_get_le32(transmitted+32+45*4)==vcontrol.boot_epoch);
 CHECK(!vcontrol.armed_operation && !vcontrol.armed_target && !vcontrol.armed_generation);
 /* A rejected STOP must not release CW ownership or resume LAB polling. */
 {
  size_t n;uint8_t *plan=lab_frame(1,1,1,100,&n);
  uint8_t *stop=lab_selector(plan,DPD_MSG_PLAN_STOP,2,0);
  uint8_t *query=lab_selector(plan,DPD_MSG_PLAN_STATUS,3,0);
  dpd_put_le32(stop+52,vcontrol.boot_epoch+1);
  dpd_put_le32(stop+24,waveform_protocol_header_crc(stop,256));
  fresh_output();send_frame(stop,256,1);expect_response(DPD_MSG_NACK,DPD_STATUS_EPOCH_MISMATCH);
  fresh_output();send_frame(query,256,1);expect_response(DPD_MSG_NACK,DPD_STATUS_MODE_SWITCH_REQUIRES_RELOAD);
  free(stop);stop=lab_selector(plan,DPD_MSG_PLAN_STOP,1,0);
  fresh_output();send_frame(stop,256,1);expect_response(DPD_MSG_PLAN_STOPPED,DPD_STATUS_OK);
  fresh_output();send_frame(query,256,1);expect_response(DPD_MSG_NACK,DPD_STATUS_MODE_SWITCH_REQUIRES_RELOAD);
  free(plan);free(stop);free(query);
 }
 make_cw(frame,DPD_CWQ2_CAPABILITY,0,9);fresh_output();send_frame(frame,sizeof(frame),0);
 lab_wire(DPD_MSG_CW_SEQUENCE_ACK,0,256);CHECK(cw_calls==2);
 frame[167]^=1;fresh_output();send_frame(frame,sizeof(frame),1);lab_wire(DPD_MSG_NACK,DPD_STATUS_PAYLOAD_CRC,16);CHECK(cw_calls==2);
 vcontrol.armed_operation=100;vcontrol.armed_target=4;vcontrol.armed_generation=3;
 make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch,1);fresh_output();send_frame(frame,sizeof(frame),1);
 lab_wire(DPD_MSG_CW_SEQUENCE_ACK,0,256);CHECK(!vcontrol.armed_operation && !vcontrol.armed_target && !vcontrol.armed_generation);
 /* A genuinely new PLAN_STOP transfers ownership and drains successfully. */
 make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch,32);fresh_output();send_frame(frame,sizeof(frame),1);lab_wire(DPD_MSG_CW_SEQUENCE_ACK,0,256);
 {
  size_t n;unsigned guard=1000;uint8_t *plan=lab_frame(1,1,1,100,&n);
  uint8_t *stop=lab_selector(plan,DPD_MSG_PLAN_STOP,2,0);
  uint8_t *query=lab_selector(plan,DPD_MSG_PLAN_STATUS,3,0);
  fresh_output();send_frame(stop,256,1);
  while(!transmitted_bytes&&guard--){v_tick();waveform_tcp_server_server_poll();}
  expect_response(DPD_MSG_PLAN_STOPPED,DPD_STATUS_OK);
  fresh_output();send_frame(query,256,1);expect_response(DPD_MSG_PLAN_STATUS_ACK,DPD_STATUS_OK);
  /* A rejected LAB load must leave the previously loaded CW image usable. */
  amend_v(plan,DPD_MSG_PLAN_LOAD,4);
  dpd_put_le32(plan+52,vcontrol.boot_epoch+1);lab_repair(plan,n);
  fresh_output();send_frame(plan,n,1);expect_response(DPD_MSG_NACK,DPD_STATUS_EPOCH_MISMATCH);
  make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch,36);
  fresh_output();send_frame(frame,sizeof(frame),1);lab_wire(DPD_MSG_CW_SEQUENCE_ACK,0,256);
  make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch,37);
  fresh_output();send_frame(frame,sizeof(frame),1);lab_wire(DPD_MSG_CW_SEQUENCE_ACK,0,256);
  /* Accepted loading replaces the image; retrying its cached result does not. */
  dpd_put_le32(plan+52,vcontrol.boot_epoch);lab_repair(plan,n);
  fresh_output();send_frame(plan,n,1);guard=1000;
  CHECK(vcontrol.high_operation==4 && vcontrol.resolving);
  while(!transmitted_bytes&&guard--){v_tick();waveform_tcp_server_server_poll();}
  expect_response(DPD_MSG_PLAN_LOADED,DPD_STATUS_OK);
  make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch,36);
  fresh_output();send_frame(frame,sizeof(frame),1);lab_wire(DPD_MSG_NACK,DPD_STATUS_NOT_SEALED,16);
  make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch,32);
  fresh_output();send_frame(frame,sizeof(frame),1);lab_wire(DPD_MSG_CW_SEQUENCE_ACK,0,256);
  make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch,37);
  fresh_output();send_frame(frame,sizeof(frame),1);lab_wire(DPD_MSG_CW_SEQUENCE_ACK,0,256);
  fresh_output();send_frame(plan,n,1);expect_response(DPD_MSG_PLAN_LOADED,DPD_STATUS_OK);
  make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch,36);
  fresh_output();send_frame(frame,sizeof(frame),1);lab_wire(DPD_MSG_CW_SEQUENCE_ACK,0,256);
  /* Once a new load is accepted, a timeout cannot revive the older CW image. */
  make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch,37);
  fresh_output();send_frame(frame,sizeof(frame),1);lab_wire(DPD_MSG_CW_SEQUENCE_ACK,0,256);
  amend_v(plan,DPD_MSG_PLAN_LOAD,5);fresh_output();pl.hold=1;send_frame(plan,n,1);
  now_ms+=5001;waveform_tcp_server_server_poll();expect_response(DPD_MSG_NACK,DPD_STATUS_HW_TIMEOUT);
  CHECK(vcontrol.resolving);
  make_cw(frame,DPD_CWQ2_CAPABILITY,vcontrol.boot_epoch,36);
  fresh_output();send_frame(frame,sizeof(frame),1);lab_wire(DPD_MSG_NACK,DPD_STATUS_SERVER_BUSY,16);
  pl.hold=0;guard=1000;while(vcontrol.resolving&&guard--){v_tick();waveform_tcp_server_server_poll();}
  CHECK(!vcontrol.resolving);
  fresh_output();send_frame(frame,sizeof(frame),1);lab_wire(DPD_MSG_NACK,DPD_STATUS_NOT_SEALED,16);
  free(plan);free(stop);free(query);
 }
 waveform_tcp_server_server_shutdown();waveform_tcp_server_attach_waveform_manager(NULL);CHECK(!pcbs&&!pbufs);
 puts("CW256_TCP_PASS old_magic=1 epoch=1 fragmented_begin=1 random_parameters=1 query=1 crc=1 old_lab_arm_cleared=1 rejected_stop_retains_owner=1 replay_stop_retains_owner=1 new_stop_transfers_owner=1 rejected_load_preserves_cw=1 accepted_load_invalidates_cw=1 replayed_load_preserves_cw=1 timed_out_load_invalidates_cw=1");return 0;
}

