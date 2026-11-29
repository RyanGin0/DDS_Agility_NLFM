#include "waveform_hw_access.h"
#include <string.h>
#define Q_MOVING (LFM_DPD_CTRL_STATUS_RUNNING|LFM_DPD_CTRL_STATUS_STOP_PENDING|LFM_DPD_CTRL_STATUS_DRAINING|LFM_DPD_CTRL_STATUS_CONFIG_PENDING|LFM_DPD_CTRL_STATUS_PREFETCH|LFM_DPD_CTRL_STATUS_GUARD|LFM_DPD_CTRL_STATUS_BUSY|LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING|LFM_DPD_CTRL_STATUS_OUTPUT_VALID)
static int rd(waveform_hw_access_context_t *h,uint32_t off,uint32_t *v){return h->read32(h->io_context,h->base+off,v);}
static int wr(waveform_hw_access_context_t *h,uint32_t off,uint32_t v){return h->write32(h->io_context,h->base+off,v);}
static int abi(waveform_hw_access_context_t *h){uint32_t a,b;if(rd(h,WAVEFORM_REG_ID,&a)||rd(h,WAVEFORM_REG_VERSION,&b))return 0;
 if((a!=WAVEFORM_LEGACY_ABI_ID||b!=WAVEFORM_LEGACY_ABI_VERSION)&&(a!=WAVEFORM_ABI_ID||(b!=WAVEFORM_ADVANCED_ABI_VERSION&&b!=WAVEFORM_COMPACT_ABI_VERSION&&b!=WAVEFORM_NLFM_ABI_VERSION)))return 0;
 if(h->abi_id&&(a!=h->abi_id||b!=h->abi_version))return 0;
 h->abi_id=a;h->abi_version=b;h->online=a==WAVEFORM_ABI_ID;return 1;}
static int legacy_quality(waveform_hw_access_context_t *h){return !h->mode&&h->schema!=3;}
static int compact_lab(waveform_hw_access_context_t *h){return h->abi_id==WAVEFORM_ABI_ID&&(h->abi_version==WAVEFORM_COMPACT_ABI_VERSION||h->abi_version==WAVEFORM_NLFM_ABI_VERSION);}
static void done(waveform_hw_access_context_t *h,dpd_status_t r){h->terminal=r;h->completed=1;}
static int safe(waveform_hw_access_context_t *h){return (h->observation.last_status&(Q_MOVING|LFM_DPD_CTRL_STATUS_SAFE_IDLE))==LFM_DPD_CTRL_STATUS_SAFE_IDLE;}
static int qsample(waveform_hw_access_context_t *h){correction_controller_result_t r=correction_controller_poll_session(h->quality,&h->observation);return r==LFM_DPD_CTRL_SUCCESS?1:r==LFM_DPD_CTRL_IN_PROGRESS?0:-1;}
/* One 32-word staging write followed by one command. No polling loop. */
static int send(waveform_hw_access_context_t *h,uint32_t cmd,const uint32_t *a)
{uint32_t b,i;if(!abi(h)||rd(h,WAVEFORM_REG_BUSY,&b)){done(h,DPD_STATUS_HW_REJECTED);return 0;}
 if(!(b&WAVEFORM_SESSION_READY)||(b&(WAVEFORM_BUSY_COMMAND|WAVEFORM_BUSY_GENERATOR)))return 0;
 for(i=0;i<32;i++)if(wr(h,WAVEFORM_REG_ARGS+i*4,a?a[i]:0)){done(h,DPD_STATUS_HW_REJECTED);return 0;}
 /* A bus error after CMD is uncertain: never automatically resend CMD. */
 h->wait=1;h->command=cmd;
 if(wr(h,WAVEFORM_REG_COMMAND,cmd))h->terminal=DPD_STATUS_HW_TIMEOUT;
 return 1;
}
static void decode_snapshot(waveform_hw_access_context_t *h)
{uint32_t *p=h->response;waveform_hw_snapshot_t *s=&h->snapshot;
 s->mode=p[0];s->compensation=p[1];s->profile=p[2];s->active_generation=p[3];s->running=p[4];s->base_fault=p[5];s->correction_fault=p[6];s->operation_id=p[7];s->operation_status=p[8];
 h->timing.accept_cycle=(uint64_t)p[10]<<32|p[9];h->timing.last_old_cycle=(uint64_t)p[12]<<32|p[11];h->timing.first_new_cycle=(uint64_t)p[14]<<32|p[13];
 h->timing.operation_id=p[15];h->timing.first_new_operation_id=p[16];h->timing.profile_id=p[2];
 h->timing.valid=!p[5]&&!p[6]&&!p[8]&&p[15]&&p[15]==p[16]&&p[15]==p[7]&&h->timing.first_new_cycle>=h->timing.accept_cycle;
 s->armed=h->online?p[19]:0;s->profile1=h->online?p[20]:0;s->external_count=h->online?p[27]:0;s->rejected_count=h->online?p[28]:0;s->timing_complete=h->timing.valid;
 memcpy(h->diagnostics,p,sizeof(h->diagnostics));h->have_snapshot=1;
}
static dpd_status_t begin_action(waveform_hw_access_context_t *h,uint32_t kind)
{if(h->kind&&!h->completed)return DPD_STATUS_SERVER_BUSY;h->kind=kind;h->phase=0;h->completed=0;h->terminal=DPD_STATUS_HW_TIMEOUT;return DPD_STATUS_HW_TIMEOUT;}
static dpd_status_t stop_cb(void *v){waveform_hw_access_context_t *h=v;dpd_status_t r=begin_action(h,WAVEFORM_PENDING_STOP);if(r==DPD_STATUS_HW_TIMEOUT)h->quality_abort_sent=0;return r;}
static const uint8_t *profile_id(waveform_hw_access_context_t *h,uint32_t id)
{uint32_t i;for(i=0;i<h->frame.profile_count;i++)if(dpd_get_le32(h->payload+i*104)==id)return h->payload+i*104;return NULL;}
static dpd_status_t map_quality(waveform_hw_access_context_t *h)
{uint32_t ch;correction_controller_config_t *c=&h->quality_config;memset(c,0,sizeof(*c));
 if(h->frame.slot_count!=1)return DPD_STATUS_UNSUPPORTED_MODE;
 c->transaction_id=h->frame.operation_id;c->pri_max=dpd_get_le32(h->slot+4)-1;c->dpd_enable=1;c->lut_format=1;
 for(ch=0;ch<2;ch++){
  uint32_t o=ch?20:8;const uint8_t *p=profile_id(h,dpd_get_le32(h->slot+o+4));correction_controller_channel_config_t *q=&c->channel[ch];
  if(!dpd_get_le32(h->slot+o)||!p)return DPD_STATUS_BAD_SLOT_BINDING;
  h->quality_profile[ch]=p;q->start_word=dpd_get_le32(h->slot+o+8);q->length_words=dpd_get_le32(p+12);q->f_cw=dpd_get_le32(p+16);q->k_cw=dpd_get_le32(p+20);
  q->lut_hold_cycles=dpd_get_le32(p+80);q->lut_length=dpd_get_le32(p+76);h->unity[ch]=!h->compensation;
  h->manual_word[ch]=dpd_get_le32(p+92)|(dpd_get_le32(p+96)<<16);
  if(h->unity[ch]){q->lut_hold_cycles=q->length_words;q->lut_length=1;}
  h->source_offset[ch]=h->frame.lut_blob_offset+dpd_get_le32(p+72);
 }
 return correction_controller_validate_config(c)?DPD_STATUS_BAD_CHANNEL_RANGE:DPD_STATUS_OK;
}
static dpd_status_t load_cb(void *v,const uint8_t *hdr,const uint8_t *p,size_t n,uint32_t gen)
{waveform_hw_access_context_t *h=v;dpd_error_detail_t e;dpd_status_t r;uint32_t i,total=0;
 r=waveform_protocol_validate_frame(hdr,DPD_PLAN_HEADER_BYTES,p,n,&h->frame,&e);if(r)return r;
 if(h->frame.mode==2)return DPD_STATUS_UNSUPPORTED_MODE;
 if(!abi(h))return DPD_STATUS_HW_REJECTED;
 if((h->frame.feature_flags&DPD_ONLINE_GENERAL_NLFM)&&h->abi_version!=WAVEFORM_NLFM_ABI_VERSION)return DPD_STATUS_UNSUPPORTED_MODE;
 if(compact_lab(h)&&(h->frame.schema_version!=3||!(h->frame.feature_flags&DPD_ONLINE_LAB_COMPACT)))return DPD_STATUS_UNSUPPORTED_MODE;
 if(!compact_lab(h)&&h->frame.schema_version==3&&(h->frame.feature_flags&DPD_ONLINE_LAB_COMPACT))return DPD_STATUS_UNSUPPORTED_MODE;
 if(h->frame.profile_count>2||h->frame.slot_count!=1)return DPD_STATUS_CAPACITY_EXCEEDED;
 h->header=hdr;h->payload=p;h->generation=gen;h->mode=h->frame.mode;h->compensation=h->frame.compensation_policy;h->profile=h->frame.target_profile_id;h->slot=NULL;
 h->schema=h->frame.schema_version;
 if(h->schema==3&&!h->online)return DPD_STATUS_UNSUPPORTED_MODE;
 for(i=0;i<h->frame.slot_count;i++)if(dpd_get_le32(p+h->frame.slot_table_offset+i*h->frame.slot_entry_bytes)==dpd_get_le32(hdr+108)){h->slot=p+h->frame.slot_table_offset+i*h->frame.slot_entry_bytes;break;}
 if(!h->slot)return DPD_STATUS_BAD_SLOT_BINDING;
 if(h->mode&&h->schema!=3){for(i=0;i<h->frame.profile_count;i++){uint32_t words=dpd_get_le32(p+i*104+12);if(words>WAVEFORM_BASE_WORD_CAPACITY-total)return DPD_STATUS_CAPACITY_EXCEEDED;total+=words;}}
 else if(legacy_quality(h)){r=map_quality(h);if(r)return r;}
 h->index=0;h->segment=0;h->base_offset=0;h->quality_phase=0;h->quality_prepared=0;h->quality_commit_sent=0;h->bind_index=0;h->lut_profile=0;h->lut_cursor=0;
 return begin_action(h,WAVEFORM_PENDING_LOAD);
}
static dpd_status_t publish_cb(void *v,uint32_t op,uint32_t mode,uint32_t comp,uint32_t profile,uint32_t gen)
{waveform_hw_access_context_t *h=v;if(mode!=h->mode||comp!=h->compensation||gen!=h->generation)return DPD_STATUS_GENERATION_MISMATCH;
 h->operation=op;h->profile=profile;h->quality_start_sent=0;return begin_action(h,WAVEFORM_PENDING_PUBLISH);}
static uint32_t crc_word(uint32_t crc,uint32_t w)
{uint32_t i,j;for(i=0;i<4;i++){crc^=(w>>(8*i))&255;for(j=0;j<8;j++)crc=(crc>>1)^((crc&1)?0xedb88320U:0);}return crc;}
static int qopen(waveform_hw_access_context_t *h)
{return safe(h)&&h->observation.ram_generation==h->quality_generation&&h->observation.ram_state==5&&(h->observation.last_status&LFM_DPD_CTRL_STATUS_LUT_WRITE_ALLOWED);}
static int qverified(waveform_hw_access_context_t *h)
{return !(h->observation.ram_state&5)&&(h->observation.ram_state&2)&&h->observation.ram_generation==h->quality_generation&&h->observation.verified_generation==h->quality_generation;}
/* Separate legacy-controller session. At most 256 LUT accesses per main tick. */
static int quality_load_tick(waveform_hw_access_context_t *h)
{uint32_t i,v;correction_controller_config_t actual;correction_controller_channel_config_t *c=&h->quality_config.channel[h->channel];int s=qsample(h);
 if(s<0){done(h,DPD_STATUS_HW_REJECTED);return 0;}if(!s)return 0;
 switch(h->quality_phase){
 case 0:
  if(!safe(h)){done(h,DPD_STATUS_NOT_SAFE_IDLE);return 0;}
  h->quality_generation=h->observation.ram_generation+1;h->quality_count=h->observation.apply_count_after;
  if(correction_controller_write_ram_command(h->quality,LFM_DPD_CTRL_RAM_COMMAND_BEGIN_WRITE,&h->observation)){done(h,DPD_STATUS_HW_REJECTED);return 0;}
  h->quality_phase=1;return 0;
 case 1:
  if(!qopen(h))return 0;
  h->channel=0;h->cursor=0;h->crc=0xffffffffU;h->quality_phase=2;return 0;
 case 2: case 3:
  if(!qopen(h)){done(h,DPD_STATUS_BRAM_PROGRAM);return 0;}
  for(i=0;i<WAVEFORM_LUT_WORD_BUDGET&&h->cursor<c->lut_length;i++,h->cursor++){
   uintptr_t addr=h->lut_base[h->channel]+h->cursor*4;
   if(h->quality_phase==2){v=h->unity[h->channel]?h->manual_word[h->channel]:dpd_get_le32(h->payload+h->source_offset[h->channel]+h->cursor*4);if(h->write32(h->io_context,addr,v)){done(h,DPD_STATUS_BRAM_PROGRAM);return 0;}}
   else if(h->read32(h->io_context,addr,&v)){done(h,DPD_STATUS_BRAM_PROGRAM);return 0;}
   h->crc=crc_word(h->crc,v);
  }
  if(h->cursor<c->lut_length)return 0;
  if(h->quality_phase==2)c->lut_crc=h->crc^0xffffffffU;
  else if(c->lut_crc!=(h->crc^0xffffffffU)){done(h,DPD_STATUS_CORRECTION_LUT_FAULT);return 0;}
  h->cursor=0;h->crc=0xffffffffU;
  if(++h->channel==2){h->channel=0;h->quality_phase++;}return 0;
 case 4: {
  uint32_t values[3]={h->quality_config.pri_max,h->quality_config.dpd_enable,h->quality_config.lut_format};uint32_t ch,j;
  if(!qopen(h)){done(h,DPD_STATUS_BRAM_PROGRAM);return 0;}
  for(i=0;i<3;i++)if(h->write32(h->io_context,h->quality->base_address+LFM_DPD_CTRL_REG_SHADOW_PRI_MAX+i*4,values[i])){done(h,DPD_STATUS_SHADOW_WRITE);return 0;}
  for(ch=0;ch<2;ch++){correction_controller_channel_config_t *q=&h->quality_config.channel[ch];uint32_t a[7]={q->start_word,q->length_words,q->f_cw,q->k_cw,q->lut_hold_cycles,q->lut_length,q->lut_crc};for(j=0;j<7;j++)if(h->write32(h->io_context,h->quality->base_address+LFM_DPD_CTRL_REG_SHADOW_CH0_START_WORD+ch*32+j*4,a[j])){done(h,DPD_STATUS_SHADOW_WRITE);return 0;}}
  /* Transaction ID written last, after both channel configurations. */
  if(h->write32(h->io_context,h->quality->base_address+LFM_DPD_CTRL_REG_SHADOW_TRANSACTION_ID,h->quality_config.transaction_id)||correction_controller_read_shadow(h->quality,&actual,&h->observation)||memcmp(&actual,&h->quality_config,sizeof(actual))){done(h,DPD_STATUS_SHADOW_WRITE);return 0;}
  h->quality_phase=5;return 0;
 }
 case 5:
  if(!qopen(h)||!(h->observation.last_status&LFM_DPD_CTRL_STATUS_SHADOW_VALID)||correction_controller_write_ram_command(h->quality,LFM_DPD_CTRL_RAM_COMMAND_SEAL_VERIFIED,&h->observation)){done(h,DPD_STATUS_SHADOW_WRITE);return 0;}
  h->quality_phase=6;return 0;
 case 6: if(safe(h)&&qverified(h)){h->quality_prepared=1;return 1;}return 0;
 default:done(h,DPD_STATUS_INTERNAL);return 0;
 }
}
static int quality_publish_tick(waveform_hw_access_context_t *h)
{correction_controller_config_t active;uint32_t crc[2];int s=qsample(h);if(s<0){done(h,DPD_STATUS_HW_REJECTED);return 0;}if(!s)return 0;
 if(!h->quality_commit_sent){
  if(!h->quality_prepared||!safe(h)||!qverified(h)){done(h,DPD_STATUS_NOT_SEALED);return 0;}
  h->quality_commit_sent=1;
  if(correction_controller_write_control(h->quality,LFM_DPD_CTRL_CONTROL_COMMIT,&h->observation))done(h,DPD_STATUS_COMMIT_REJECTED);
  return 0;
 }
 if(safe(h)&&h->observation.active_generation==h->quality_generation&&!h->quality_start_sent){
  h->quality_start_sent=1;
  if(correction_controller_write_control(h->quality,LFM_DPD_CTRL_CONTROL_START_IF_IDLE,&h->observation))done(h,DPD_STATUS_HW_REJECTED);
  return 0;
 }
 if(h->quality_start_sent&&!(h->observation.last_status&LFM_DPD_CTRL_STATUS_RUNNING))return 0;
 if(h->observation.last_status&(LFM_DPD_CTRL_STATUS_BUSY|LFM_DPD_CTRL_STATUS_CONFIG_PENDING|LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING))return 0;
 if(!qverified(h)||h->observation.active_generation!=h->quality_generation||h->observation.active_transaction_id!=h->quality_config.transaction_id||h->observation.apply_count_after!=h->quality_count+1||correction_controller_read_active(h->quality,&active,&h->observation)||memcmp(&active,&h->quality_config,sizeof(active))||h->read32(h->io_context,h->quality->base_address+LFM_DPD_CTRL_REG_LAST_LUT_CRC_CH0,&crc[0])||h->read32(h->io_context,h->quality->base_address+LFM_DPD_CTRL_REG_LAST_LUT_CRC_CH1,&crc[1])||crc[0]!=active.channel[0].lut_crc||crc[1]!=active.channel[1].lut_crc){done(h,DPD_STATUS_HW_REJECTED);return 0;}
 return 1;
}
static void poll_cb(void *v)
{waveform_hw_access_context_t *h=v;uint32_t a[32]={0},i,b,r;const uint8_t *p;
 if(!h->kind&&!h->wait)return;
 if(h->completed&&!h->wait){(void)send(h,WAVEFORM_CMD_SNAPSHOT,NULL);return;}
 if(h->wait){
  if(!abi(h)||rd(h,WAVEFORM_REG_BUSY,&b)){done(h,DPD_STATUS_HW_REJECTED);return;}
  if(b&(WAVEFORM_BUSY_COMMAND|WAVEFORM_BUSY_GENERATOR))return;
  if(rd(h,WAVEFORM_REG_RESULT,&r)){done(h,DPD_STATUS_HW_REJECTED);return;}
  if(r&&!h->discard_wait){
   /* BUSY is clear and RESULT is terminal. Consume this command even on a
    * rejection, so a later STOP cannot reread its old error forever. An
    * uncertain CMD transport write still remains pending until this sample. */
   h->wait=0;done(h,(dpd_status_t)r);return;
  }
  for(i=0;i<(h->online?64U:32U);i++)if(rd(h,WAVEFORM_REG_RESPONSE+i*4,&h->response[i])){done(h,DPD_STATUS_HW_REJECTED);return;}
  if(h->command==WAVEFORM_CMD_SNAPSHOT)decode_snapshot(h);
  h->wait=0;
  h->discard_wait=0;
 }
 if(h->completed)return;
 if(h->kind==WAVEFORM_PENDING_STOP){
  /* The compact image has no legacy QUALITY controller/LUT MMIO aperture. */
  if(compact_lab(h)){
   if(h->phase==0){if(send(h,WAVEFORM_CMD_STOP,NULL))h->phase=1;return;}
   if(h->phase==1||h->phase==3){if(send(h,WAVEFORM_CMD_SNAPSHOT,NULL))h->phase++;return;}
   if(h->snapshot.running||!h->response[WAVEFORM_S_SAFE_IDLE]){done(h,DPD_STATUS_NOT_SAFE_IDLE);return;}
   if(h->phase==2&&(h->snapshot.base_fault||h->snapshot.correction_fault)){if(send(h,WAVEFORM_CMD_CLEAR_FAULT,NULL))h->phase=3;return;}
   done(h,(h->snapshot.base_fault||h->snapshot.correction_fault)?DPD_STATUS_HW_REJECTED:DPD_STATUS_OK);return;
  }
  if(h->phase==0){int s=qsample(h);if(s==0)return;if(s<0&&!(h->observation.last_status&LFM_DPD_CTRL_STATUS_ERROR_STICKY)){done(h,DPD_STATUS_HW_REJECTED);return;}
   if(correction_controller_write_control(h->quality,LFM_DPD_CTRL_CONTROL_STOP_REQUEST,&h->observation)){done(h,DPD_STATUS_HW_REJECTED);return;}h->phase=1;return;}
  if(h->phase==1){if(send(h,WAVEFORM_CMD_STOP,NULL))h->phase=2;return;}
  if(h->phase==2){int s=qsample(h);if(s==0)return;
   if((h->observation.last_status&LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING)&&!h->quality_abort_sent){
    h->quality_abort_sent=1;
    if(correction_controller_write_control(h->quality,LFM_DPD_CTRL_CONTROL_ABORT_PENDING,&h->observation))done(h,DPD_STATUS_HW_REJECTED);
    return;
   }
   if(!safe(h)){
    if(h->quality_abort_sent==1&&!(h->observation.last_status&LFM_DPD_CTRL_STATUS_MAILBOX_REQ_PENDING)){
     h->quality_abort_sent=2;
     if(correction_controller_write_control(h->quality,LFM_DPD_CTRL_CONTROL_STOP_REQUEST,&h->observation))done(h,DPD_STATUS_HW_REJECTED);
    }
    return;
   }
   if(s<0){if(correction_controller_write_control(h->quality,LFM_DPD_CTRL_CONTROL_CLEAR_ERROR,&h->observation))done(h,DPD_STATUS_HW_REJECTED);return;}
   if(send(h,WAVEFORM_CMD_SNAPSHOT,NULL))h->phase=3;
   return;}
  if(h->phase==4){if(send(h,WAVEFORM_CMD_SNAPSHOT,NULL))h->phase=5;return;}
  if(h->snapshot.running||!h->response[WAVEFORM_S_SAFE_IDLE]){done(h,DPD_STATUS_NOT_SAFE_IDLE);return;}
  if(h->phase==3&&(h->snapshot.base_fault||h->snapshot.correction_fault)){if(send(h,WAVEFORM_CMD_CLEAR_FAULT,NULL))h->phase=4;return;}
  if(h->snapshot.base_fault||h->snapshot.correction_fault){done(h,DPD_STATUS_HW_REJECTED);return;}done(h,DPD_STATUS_OK);return;
 }
 if(h->kind==WAVEFORM_PENDING_LOAD){
  p=h->payload+h->index*104;
  switch(h->phase){
  case 0:a[0]=h->generation;a[1]=h->mode;a[2]=h->compensation;a[3]=h->schema;if(compact_lab(h))a[4]=h->frame.feature_flags;a[5]=h->frame.mask_count;if(send(h,WAVEFORM_CMD_BEGIN,a))h->phase=h->frame.mask_count?14U:(h->schema==3&&(!h->mode||h->compensation)?10U:1U);return;
  case 1:
   if(legacy_quality(h)&&!quality_load_tick(h))return;
   for(i=0;i<26;i++)a[i]=dpd_get_le32(p+i*4);
   a[26]=h->index;a[27]=h->base_offset;
   if(send(h,WAVEFORM_CMD_PROFILE,a))h->phase=2;
   return;
  case 2:
   if(h->response[0]!=dpd_get_le32(p+100)){done(h,DPD_STATUS_BASE_COEFF_FAULT);return;}h->segment=0;h->phase=3;return;
  case 3:
   if(h->segment<dpd_get_le32(p+88)){const uint8_t *seg=h->payload+h->frame.segment_table_offset+(dpd_get_le32(p+84)+h->segment)*h->frame.segment_entry_bytes;for(i=0;i<h->frame.segment_entry_bytes/4;i++)a[i]=dpd_get_le32(seg+i*4);if(send(h,WAVEFORM_CMD_SEGMENT,a))h->phase=4;return;}
   a[0]=h->index;if(send(h,WAVEFORM_CMD_GENERATE,a))h->phase=5;return;
  case 4:{const uint8_t *seg=h->payload+h->frame.segment_table_offset+(dpd_get_le32(p+84)+h->segment)*h->frame.segment_entry_bytes;if(h->response[0]!=dpd_get_le32(seg+h->frame.segment_entry_bytes-4)){done(h,DPD_STATUS_BASE_COEFF_FAULT);return;}h->segment++;h->phase=3;return;}
  case 5:
   if(!legacy_quality(h)&&h->response[1]!=dpd_get_le32(p+12)){done(h,DPD_STATUS_BASE_COEFF_FAULT);return;}
   h->base_crc=h->response[0];a[0]=h->index;if(send(h,WAVEFORM_CMD_READ_BASE_CRC,a))h->phase=6;return;
  case 6:
   if(h->response[0]!=h->base_crc||(!legacy_quality(h)&&h->response[1]!=dpd_get_le32(p+12))){done(h,DPD_STATUS_BASE_COEFF_FAULT);return;}
   h->base_offset+=h->mode?dpd_get_le32(p+12):0;
   if(++h->index<h->frame.profile_count){h->phase=1;return;}
   h->phase=h->online?12U:7U;return;
  case 7:
   a[0]=h->generation;a[1]=h->mode;a[2]=h->compensation;a[3]=h->profile;
   i=h->online?5U:4U;if(h->online)a[4]=h->frame.feature_flags;
   a[i]=dpd_get_le32(h->slot+4);a[i+1]=dpd_get_le32(h->slot+12);a[i+2]=dpd_get_le32(h->slot+24);a[i+3]=dpd_get_le32(h->slot+16);a[i+4]=dpd_get_le32(h->slot+28);a[i+5]=(dpd_get_le32(h->slot+8)?1U:0U)|(dpd_get_le32(h->slot+20)?2U:0U);
   if(h->online)a[11]=h->schema==3?dpd_get_le32(h->slot+44)|(dpd_get_le32(h->slot+48)<<8)|(dpd_get_le32(h->slot+52)<<16)|(dpd_get_le32(h->slot+56)<<24):0x10100000U;
   if(send(h,WAVEFORM_CMD_SEAL,a))h->phase=8;
   return;
  case 8:if(send(h,WAVEFORM_CMD_SNAPSHOT,NULL))h->phase=9;return;
  case 9:if(!h->response[WAVEFORM_S_SEALED]||!h->response[WAVEFORM_S_SAFE_IDLE])done(h,DPD_STATUS_NOT_SEALED);else done(h,DPD_STATUS_OK);return;
  case 10: /* New quality RAM: bounded command batches, hardware readback verifies every value. */
   if(h->lut_profile>=h->frame.profile_count){h->index=0;h->phase=1;return;}
   p=h->payload+h->lut_profile*104;
   if(h->lut_cursor>=dpd_get_le32(p+76)){h->lut_cursor=0;h->lut_profile++;return;}
   a[0]=dpd_get_le32(p+4);a[1]=h->lut_cursor;a[2]=dpd_get_le32(p+76)-h->lut_cursor;if(a[2]>29)a[2]=29;
   for(i=0;i<a[2];i++)a[3+i]=dpd_get_le32(h->payload+h->frame.lut_blob_offset+dpd_get_le32(p+72)+(h->lut_cursor+i)*4);
   if(send(h,WAVEFORM_CMD_LUT,a)){h->lut_cursor+=a[2];h->phase=11;}return;
  case 11:h->phase=10;return;
  case 14:
   if(h->segment<h->frame.mask_count){
    const uint8_t *entry=h->payload+h->frame.lut_blob_offset+h->frame.lut_blob_bytes+8U*h->segment;
    a[0]=h->segment;a[1]=dpd_get_le32(entry);a[2]=dpd_get_le32(entry+4);
    if(send(h,WAVEFORM_CMD_RF_MASK,a))h->segment++;
   }else{h->segment=0;h->phase=h->compensation?10U:1U;}
   return;
  case 12:
   if(h->bind_index>=h->frame.slot_count){h->phase=7;return;}
   p=h->payload+h->frame.slot_table_offset+h->bind_index*h->frame.slot_entry_bytes;
   a[0]=h->bind_index;a[1]=dpd_get_le32(p+4);a[2]=dpd_get_le32(p+12);a[3]=dpd_get_le32(p+24);a[4]=dpd_get_le32(p+16);a[5]=dpd_get_le32(p+28);a[6]=(dpd_get_le32(p+8)?1U:0U)|(dpd_get_le32(p+20)?2U:0U);
   a[7]=h->schema==3?dpd_get_le32(p+44)|(dpd_get_le32(p+48)<<8)|(dpd_get_le32(p+52)<<16)|(dpd_get_le32(p+56)<<24):0x10100000U;
   if(send(h,WAVEFORM_CMD_BIND,a)){h->bind_index++;h->phase=13;}return;
  case 13:h->phase=12;return;
  default:done(h,DPD_STATUS_INTERNAL);return;
  }
 }
 if(h->phase==0){
  if(h->kind==WAVEFORM_PENDING_PUBLISH){
   if(legacy_quality(h)){
    /* The sealed shadow ID was the LOAD operation. COMMIT must retain it;
     * new publication operation ownership belongs to the V1 mailbox. */
    h->quality_config.transaction_id=h->frame.operation_id;
    if(!quality_publish_tick(h))return;}
   a[0]=h->operation;a[1]=h->profile;a[2]=h->generation;
   if(send(h,WAVEFORM_CMD_PUBLISH,a))h->phase=1;
  }else done(h,DPD_STATUS_UNSUPPORTED_MODE);
  return;
 }
 if(h->phase==1){if(send(h,WAVEFORM_CMD_SNAPSHOT,NULL))h->phase=2;return;}
 if(h->snapshot.operation_status){done(h,(dpd_status_t)h->snapshot.operation_status);return;}
 if(h->snapshot.operation_id!=h->operation||h->snapshot.active_generation!=h->generation||h->snapshot.profile!=h->profile||h->snapshot.mode!=h->mode||h->snapshot.compensation!=h->compensation||!h->snapshot.running||!h->timing.valid||h->timing.operation_id!=h->operation){done(h,DPD_STATUS_HW_REJECTED);return;}
 done(h,DPD_STATUS_OK);
}
static dpd_status_t completion_cb(void *v,uint32_t kind,waveform_hw_snapshot_t *s)
{waveform_hw_access_context_t *h=v;if(kind!=h->kind)return DPD_STATUS_HW_REJECTED;*s=h->snapshot;return h->completed?h->terminal:DPD_STATUS_HW_TIMEOUT;}
static dpd_status_t status_cb(void *v,waveform_hw_snapshot_t *s)
{waveform_hw_access_context_t *h=v;*s=h->snapshot;return abi(h)?DPD_STATUS_OK:DPD_STATUS_HW_REJECTED;}
static dpd_status_t resolve_cb(void *v,uint32_t op,waveform_hw_snapshot_t *s)
{waveform_hw_access_context_t *h=v;if(op!=h->operation)return DPD_STATUS_OPERATION_CONFLICT;return completion_cb(v,h->kind,s);}
static dpd_status_t timing_cb(void *v,waveform_timing_t *t){waveform_hw_access_context_t *h=v;*t=h->timing;return t->valid?DPD_STATUS_OK:DPD_STATUS_HW_REJECTED;}
static dpd_status_t diagnostics_cb(void *v,uint32_t *p){waveform_hw_access_context_t *h=v;if(!abi(h)||!h->online)return DPD_STATUS_UNSUPPORTED_MODE;if(!h->have_snapshot)return DPD_STATUS_HW_TIMEOUT;memcpy(p,h->diagnostics,sizeof(h->diagnostics));return DPD_STATUS_OK;}
static dpd_status_t capabilities_cb(void *v,uint32_t *p){waveform_hw_access_context_t *h=v;if(!abi(h)||!h->online)return DPD_STATUS_UNSUPPORTED_MODE;p[0]=h->abi_id;p[1]=h->abi_version;p[2]=h->abi_version==WAVEFORM_NLFM_ABI_VERSION?DPD_NLFM_MAX_PROFILE_SEGMENTS:(compact_lab(h)?DPD_LAB_MAX_PROFILE_SEGMENTS:512);p[3]=compact_lab(h)?2U*p[2]:4096;return DPD_STATUS_OK;}
/* Experimental CW command: one write only, bounded mailbox wait. No resend.
 * Caller gates this path against an in-flight V1 transaction. */
static uint32_t clock_cb(void *v);
static dpd_status_t cw_command_cb(void *v,const uint32_t command[32],uint32_t response[64])
{
 waveform_hw_access_context_t *h=v;uint32_t b,cap,i,start=clock_cb(v),code;
 if(!abi(h)||rd(h,0x14,&cap)||cap!=DPD_CWQ2_CAPABILITY)return DPD_STATUS_UNSUPPORTED_MODE;
 if(command[0]==2 && (command[1]==0 || command[2]!=2 || command[3]!=0 || command[4]!=3 || command[5]!=16))return DPD_STATUS_BAD_PLAN_SCHEMA;
 if(command[0]!=2 && command[0]!=9 && command[0]!=1 && (command[0]<32 || command[0]>37))return DPD_STATUS_UNSUPPORTED_MESSAGE;
 if(command[0]==32 && (command[2]<1 || command[2]>DPD_CWQ2_MAX_POINTS || command[3]>1 ||
    (command[3]==0 && (command[1]<1 || command[1]>DPD_CWQ2_MAX_CODES)) ||
    (command[3]==1 && (command[2]<2 || command[1]!=0 || command[4]==0))))return DPD_STATUS_BAD_CHANNEL_RANGE;
 if(command[0]==33 && (command[1]>=DPD_CWQ2_MAX_POINTS || command[2]>1 || command[4]>0x0fffffffU ||
    command[6]>0x0fffffffU || command[7]>65535U || !(command[3]|command[4])))return DPD_STATUS_BAD_CHANNEL_RANGE;
 if(command[0]==34 && (command[1]>=DPD_CWQ2_MAX_CODES || command[2]>=DPD_CWQ2_MAX_POINTS))return DPD_STATUS_BAD_CHANNEL_RANGE;

 do {if(rd(h,WAVEFORM_REG_BUSY,&b))return DPD_STATUS_HW_REJECTED;
     if(clock_cb(v)-start>20U)return DPD_STATUS_HW_TIMEOUT;
 }while(!(b&WAVEFORM_SESSION_READY)||(b&(WAVEFORM_BUSY_COMMAND|WAVEFORM_BUSY_GENERATOR)));
 h->kind=0;h->wait=0;h->completed=0;
 for(i=0;i<31;i++)if(wr(h,WAVEFORM_REG_ARGS+i*4,command[i+1]))return DPD_STATUS_HW_REJECTED;
 if(wr(h,WAVEFORM_REG_ARGS+31*4,0)||wr(h,WAVEFORM_REG_COMMAND,command[0]))return DPD_STATUS_HW_TIMEOUT;
 /* Ordered read after CMD observes the mailbox busy, including launch. */
 do {if(rd(h,WAVEFORM_REG_BUSY,&b))return DPD_STATUS_HW_TIMEOUT;
     if(clock_cb(v)-start>20U)return DPD_STATUS_HW_TIMEOUT;
 }while(b&(WAVEFORM_BUSY_COMMAND|WAVEFORM_BUSY_GENERATOR));
 if(rd(h,WAVEFORM_REG_RESULT,&code))return DPD_STATUS_HW_TIMEOUT;
 for(i=0;i<64;i++)if(rd(h,WAVEFORM_REG_RESPONSE+i*4,&response[i]))return DPD_STATUS_HW_TIMEOUT;
 memcpy(h->response,response,sizeof(h->response));decode_snapshot(h);
 return (dpd_status_t)code;
}
static void cancel_cb(void *v){waveform_hw_access_context_t *h=v;h->discard_wait=h->wait!=0;h->kind=0;h->completed=0;h->phase=0;/* Outstanding physical command is drained before STOP is issued. */}
static uint32_t clock_cb(void *v){waveform_hw_access_context_t *h=v;return h->now_ms?h->now_ms(h->io_context):0;}
dpd_status_t waveform_hw_access_init(waveform_hw_access_context_t *h,uintptr_t base,correction_controller_t *q,uintptr_t lut0,uintptr_t lut1,correction_controller_read32_fn read,correction_controller_write32_fn write,void *io,uint32_t (*clock)(void *))
{if(!h||!read||!write||!clock)return DPD_STATUS_HW_REJECTED;memset(h,0,sizeof(*h));h->base=base;h->quality=q;h->lut_base[0]=lut0;h->lut_base[1]=lut1;h->read32=read;h->write32=write;h->io_context=io;h->now_ms=clock;
 if(!abi(h)||(!compact_lab(h)&&(!q||correction_controller_probe(q,&h->observation))))return DPD_STATUS_HW_REJECTED;
 return DPD_STATUS_OK;}
waveform_hal_t waveform_hw_access_callbacks(waveform_hw_access_context_t *h)
{waveform_hal_t a={0};a.context=h;a.stop_drain=stop_cb;a.load_seal=load_cb;a.publish=publish_cb;a.read_status=status_cb;a.resolve=resolve_cb;a.read_timing=timing_cb;a.now_ms=clock_cb;a.poll=poll_cb;a.completion=completion_cb;a.cancel=cancel_cb;a.read_diagnostics=diagnostics_cb;a.read_capabilities=capabilities_cb;a.cw_command=cw_command_cb;return a;}
