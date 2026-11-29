#include "waveform_runtime.h"
#include "waveform_mailbox_registers.h"
#include <string.h>

/* Streaming SHA-256, FIPS 180-4. Tests compare both domains against the
 * independent frozen Python hashlib oracle, including maximum-length frames. */
typedef struct {uint32_t s[8];uint64_t n;uint8_t block[64];unsigned used;} sha_t;
static uint32_t rr(uint32_t x,unsigned n){return (x>>n)|(x<<(32-n));}
static void sha_block(sha_t *s,const uint8_t *p)
{
 static const uint32_t k[64]={
 0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
 0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
 0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
 0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
 0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
 0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
 0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
 0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
 uint32_t w[64],a,b,c,d,e,f,g,h,t1,t2;unsigned i;
 for(i=0;i<16;i++) w[i]=(uint32_t)p[i*4]<<24|(uint32_t)p[i*4+1]<<16|(uint32_t)p[i*4+2]<<8|p[i*4+3];
 for(i=16;i<64;i++) w[i]=w[i-16]+(rr(w[i-15],7)^rr(w[i-15],18)^(w[i-15]>>3))+w[i-7]+(rr(w[i-2],17)^rr(w[i-2],19)^(w[i-2]>>10));
 a=s->s[0];b=s->s[1];c=s->s[2];d=s->s[3];e=s->s[4];f=s->s[5];g=s->s[6];h=s->s[7];
 for(i=0;i<64;i++){t1=h+(rr(e,6)^rr(e,11)^rr(e,25))+((e&f)^(~e&g))+k[i]+w[i];t2=(rr(a,2)^rr(a,13)^rr(a,22))+((a&b)^(a&c)^(b&c));h=g;g=f;f=e;e=d+t1;d=c;c=b;b=a;a=t1+t2;}
 s->s[0]+=a;s->s[1]+=b;s->s[2]+=c;s->s[3]+=d;s->s[4]+=e;s->s[5]+=f;s->s[6]+=g;s->s[7]+=h;
}
static void sha_byte(sha_t *s,uint8_t b){s->block[s->used++]=b;s->n++;if(s->used==64){sha_block(s,s->block);s->used=0;}}
void waveform_runtime_fingerprint(const uint8_t *h,size_t hn,const uint8_t *p,size_t pn,int content,uint8_t out[32])
{
 const char domain[]="AGILITY_NLFM_WAVEFORM_SHA256_1";const char *purpose=content?"content":"action";
 sha_t s={{0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19},0,{0},0};
 size_t i;uint64_t bits;
 for(i=0;i<sizeof(domain);i++) sha_byte(&s,(uint8_t)domain[i]);
 for(i=0;purpose[i];i++) sha_byte(&s,(uint8_t)purpose[i]);
 sha_byte(&s,0);
 for(i=0;i<hn;i++) {uint8_t b=h[i];if(i==7||(i>=12&&i<16)||(i>=20&&i<28)||(i>=48&&i<56)||(content&&(i==6||(i>=40&&i<44))))b=0;sha_byte(&s,b);}
 for(i=0;i<pn;i++) sha_byte(&s,p[i]);
 bits=s.n*8;sha_byte(&s,0x80);while(s.used!=56)sha_byte(&s,0);
 for(i=0;i<8;i++)sha_byte(&s,(uint8_t)(bits>>(56-i*8)));
 for(i=0;i<32;i++)out[i]=(uint8_t)(s.s[i/4]>>(24-(i%4)*8));
}
static uint32_t now_ms(waveform_runtime_t *c){return c->hal.now_ms?c->hal.now_ms(c->hal.context):0;}
static dpd_status_t snapshot(waveform_runtime_t *c,waveform_hw_snapshot_t *s)
{
 dpd_status_t r;memset(s,0,sizeof(*s));
 if(!c->hal.read_status)return DPD_STATUS_HW_REJECTED;
 r=c->hal.read_status(c->hal.context,s);
 if(!r){c->base_fault=s->base_fault;c->correction_fault=s->correction_fault;}
 return r;
}
static void result(waveform_runtime_t *c,uint32_t op,uint32_t elapsed,uint32_t crc,uint8_t *p)
{
 uint32_t a[]={op,c->plan_id,c->ram_generation,c->publish_generation,c->apply_count,elapsed,(c->mode&65535U)|(c->active_profile<<16),crc};unsigned i;
 for(i=0;i<8;i++)dpd_put_le32(p+i*4,a[i]);
}
static void status_payload(waveform_runtime_t *c,uint8_t *p)
{
 uint32_t a[]={c->boot_epoch,c->last_operation,c->plan_id,c->ram_generation,c->publish_generation,c->active_generation,c->apply_count,c->run_state,c->dirty?1U:(c->sealed?10U:0U),c->sealed,c->dirty,c->last_error,0,(c->mode&65535U)|(c->active_profile<<16),(c->base_fault&65535U)|(c->correction_fault<<16),0};unsigned i;
 for(i=0;i<16;i++)dpd_put_le32(p+i*4,a[i]);
}
static void remember_plan(waveform_runtime_t *c,const dpd_frame_info_t *f,const uint8_t *h,const uint8_t *p)
{
 uint32_t i,j;const uint32_t stride=f->slot_entry_bytes?f->slot_entry_bytes:48;
 c->plan_id=f->plan_id;c->mode=f->mode;c->compensation=f->compensation_policy;c->active_profile=f->target_profile_id;c->profile_count=f->profile_count;c->schema_version=f->schema_version;
 c->slot_duration_words=0;c->armed_target=0;c->armed_operation=0;c->armed_generation=0;
 for(i=0;i<f->profile_count;i++){
  c->profile_ids[i]=dpd_get_le32(p+i*104);c->profile_words[i]=dpd_get_le32(p+i*104+12);c->profile_channels[i]=dpd_get_le32(p+i*104+4);
  c->profile_pair[i]=0;c->profile_slot_words[i]=0;c->profile_end_samples[i]=0;
 }
 for(i=0;i<f->slot_count;i++){
  const uint8_t *s=p+f->slot_table_offset+i*stride;uint32_t pair0=dpd_get_le32(s+12),pair1=dpd_get_le32(s+24),duration=dpd_get_le32(s+4),k;
  if(dpd_get_le32(s)==dpd_get_le32(h+108))c->slot_duration_words=duration;
  for(j=0;j<2;j++){
   uint32_t o=j?20:8,id=dpd_get_le32(s+o+4),end=0;
   for(k=0;k<c->profile_count;k++)if(c->profile_ids[k]==id)break;
   if(k==c->profile_count)continue;
   if(dpd_get_le32(s+o))end=dpd_get_le32(s+o+8)*16+(c->profile_words[k]-1)*16+(stride==64?dpd_get_le32(s+52+j*4):16)+(stride==64?dpd_get_le32(s+44+j*4):0);
   c->profile_pair[k]=j?pair0:pair1;c->profile_slot_words[k]=duration;c->profile_end_samples[k]=end;
  }
 }
}
static dpd_status_t check_selector(waveform_runtime_t *c,const dpd_frame_info_t *f)
{
 uint32_t i,j;
 if(c->mode!=2||c->run_state!=WAVEFORM_RUN_RUNNING)return DPD_STATUS_SWITCH_NOT_ARMED;
 if(!c->sealed||c->dirty)return DPD_STATUS_NOT_SEALED;
 if(f->plan_id!=c->plan_id)return DPD_STATUS_PLAN_NOT_LOADED;
 if((c->schema_version?c->schema_version:2)!=f->schema_version)return DPD_STATUS_MODE_SWITCH_REQUIRES_RELOAD;
 if(c->base_fault)return DPD_STATUS_BASE_COEFF_FAULT;
 for(i=0;i<c->profile_count;i++)if(c->profile_ids[i]==f->target_profile_id)break;
 if(i==c->profile_count)return DPD_STATUS_SWITCH_TARGET_NOT_PRELOADED;
 if(f->schema_version==3){
  if(c->profile_channels[i]!=0)return DPD_STATUS_SWITCH_TARGET_NOT_PRELOADED;
  for(j=0;j<c->profile_count;j++)if(c->profile_ids[j]==c->profile_pair[i])break;
  if(j==c->profile_count)return DPD_STATUS_BAD_SLOT_BINDING;
  /* Dwell does not truncate the selected pulse; a later trigger may abort it. */
  if(!f->dwell_words||f->dwell_words>c->profile_slot_words[i])return DPD_STATUS_SLOT_GEOMETRY;
 }else {
  uint32_t end=c->profile_end_samples[i];
  for(j=0;j<c->profile_count;j++)if(c->profile_ids[j]==c->profile_pair[i])break;
  if(j<c->profile_count&&c->profile_end_samples[j]>end)end=c->profile_end_samples[j];
  if(f->dwell_words>c->slot_duration_words||(uint64_t)f->dwell_words*16<end)return DPD_STATUS_SLOT_GEOMETRY;
 }
 return DPD_STATUS_OK;
}
dpd_status_t waveform_runtime_init(waveform_runtime_t *c,uint32_t epoch,const waveform_hal_t *hal)
{
 dpd_status_t r;if(!c||(!epoch&&(!hal||!hal->poll||!hal->completion)))return DPD_STATUS_EPOCH_MISMATCH;
 memset(c,0,sizeof(*c));c->boot_epoch=epoch;c->dirty=1;
 if(hal)c->hal=*hal;
 r=c->hal.stop_drain?c->hal.stop_drain(c->hal.context):DPD_STATUS_HW_REJECTED;
 if(!epoch){c->ready=0;c->run_state=WAVEFORM_RUN_FAULT;c->last_error=DPD_STATUS_EPOCH_MISMATCH;return DPD_STATUS_EPOCH_MISMATCH;}
 c->ready=(r==DPD_STATUS_OK);c->run_state=r?WAVEFORM_RUN_FAULT:WAVEFORM_RUN_IDLE;c->last_error=r;return r;
}
static void hardware_fault(waveform_runtime_t *c,const waveform_hw_snapshot_t *s,int stop)
{
 dpd_status_t stopped=stop&&c->hal.stop_drain?c->hal.stop_drain(c->hal.context):DPD_STATUS_HW_REJECTED;
 c->sealed=0;c->dirty=1;c->run_state=WAVEFORM_RUN_FAULT;c->last_error=DPD_STATUS_HW_REJECTED;
 if(s){c->mode=s->mode;c->compensation=s->compensation;c->active_profile=s->profile;}
 if(!stopped)c->active_generation=0;
}
static int binding_matches(waveform_runtime_t *c,const waveform_hw_snapshot_t *s,uint32_t operation,uint32_t profile)
{
 uint32_t i;
 if(s->operation_id!=operation||s->mode!=c->mode||s->compensation!=c->compensation||s->active_generation!=c->ram_generation||s->profile!=profile||!s->running)return 0;
 if(c->schema_version==3){for(i=0;i<c->profile_count;i++)if(c->profile_ids[i]==profile)break;if(i==c->profile_count||s->profile1!=c->profile_pair[i])return 0;}
 return 1;
}
static dpd_status_t accept_external_snapshot(waveform_runtime_t *c,const waveform_hw_snapshot_t *s,int stopped)
{
 waveform_timing_t t;waveform_hw_snapshot_t binding=*s;
 if(c->schema_version!=3||!c->armed_operation||s->external_count==c->external_count)return DPD_STATUS_OK;
 if(s->external_count-c->external_count!=1||s->active_generation!=c->armed_generation||s->operation_id!=c->armed_operation||s->profile!=c->armed_target)return DPD_STATUS_HW_REJECTED;
 if((!s->running&&!stopped)||!c->hal.read_timing||c->hal.read_timing(c->hal.context,&t)||!t.valid||t.operation_id!=c->armed_operation||t.first_new_operation_id!=c->armed_operation)return DPD_STATUS_HW_TIMEOUT;
 /* A completed STOP may retain a proven earlier first-new event. */
 if(stopped)binding.running=1;
 if(!binding_matches(c,&binding,c->armed_operation,c->armed_target))return DPD_STATUS_HW_REJECTED;
 c->active_profile=s->profile;c->active_generation=s->active_generation;c->external_count=s->external_count;c->apply_count++;c->publish_generation++;c->armed_operation=0;c->armed_target=0;c->armed_generation=0;
 return DPD_STATUS_OK;
}
static dpd_status_t refresh(waveform_runtime_t *c)
{
 waveform_hw_snapshot_t s;dpd_status_t r;
 if(c->hal.poll&&c->hal.completion){
  waveform_runtime_poll(c);if(c->resolving)return DPD_STATUS_HW_TIMEOUT;
  r=snapshot(c,&s);if(r)return r;
  r=accept_external_snapshot(c,&s,0);if(r){if(r==DPD_STATUS_HW_REJECTED)hardware_fault(c,&s,0);return r;}
  if(c->active_generation&&c->run_state!=WAVEFORM_RUN_FAULT){
   if(s.mode!=c->mode||s.compensation!=c->compensation||s.active_generation!=c->active_generation||s.profile!=c->active_profile){hardware_fault(c,&s,0);return DPD_STATUS_HW_REJECTED;}
   c->run_state=s.running?WAVEFORM_RUN_RUNNING:WAVEFORM_RUN_IDLE;
  }
  return DPD_STATUS_OK;
 }
 if(c->resolving){
  waveform_operation_t *o=&c->history[c->pending_history];
  if(c->pending_stage==WAVEFORM_PENDING_STOP||c->pending_stage==WAVEFORM_PENDING_LOAD){
   r=snapshot(c,&s);if(r||s.running)return DPD_STATUS_HW_TIMEOUT;
   /* A late stop or partial load cannot prove a new sealed/published plan. */
   r=c->pending_kind==DPD_MSG_PLAN_STOP?DPD_STATUS_OK:DPD_STATUS_HW_REJECTED;
   c->run_state=WAVEFORM_RUN_IDLE;
   if(c->pending_kind!=DPD_MSG_PLAN_STOP){c->sealed=0;c->dirty=1;}
  }else{
   if(!c->hal.resolve)return DPD_STATUS_HW_TIMEOUT;
   r=c->hal.resolve(c->hal.context,o->operation_id,&s);
   if(r==DPD_STATUS_HW_TIMEOUT||r==DPD_STATUS_APPLY_TIMEOUT)return r;
   if(!r&&!binding_matches(c,&s,o->operation_id,c->active_profile)) {hardware_fault(c,&s,0);r=DPD_STATUS_HW_REJECTED;}
   if(!r){c->active_generation=c->ram_generation;c->publish_generation++;c->apply_count++;c->run_state=WAVEFORM_RUN_RUNNING;}
  }
  c->resolving=0;c->last_error=r;o->status=r;result(c,o->operation_id,0,0,o->response);
 }
 r=snapshot(c,&s);
 if(r){if(c->ready){c->last_error=r;c->run_state=WAVEFORM_RUN_FAULT;}return r;}
 if(c->active_generation&&c->run_state!=WAVEFORM_RUN_RESOLVING&&c->run_state!=WAVEFORM_RUN_FAULT){
  if(s.mode!=c->mode||s.compensation!=c->compensation||s.active_generation!=c->active_generation||s.profile!=c->active_profile){hardware_fault(c,&s,0);return DPD_STATUS_HW_REJECTED;}
  c->run_state=s.running?WAVEFORM_RUN_RUNNING:WAVEFORM_RUN_IDLE;
 }
 return r;
}
dpd_status_t waveform_runtime_dispatch(waveform_runtime_t *c,const uint8_t *h,size_t hn,const uint8_t *p,size_t pn,uint8_t *type,uint8_t *response,uint32_t *length)
{
 dpd_frame_info_t f;dpd_error_detail_t e;dpd_status_t r;uint8_t action[32],content[32];uint32_t i,start,old_pending,old_profile;waveform_operation_t *o;
 if(!c||!type||!response||!length)return DPD_STATUS_INTERNAL;
 *length=0;*type=DPD_MSG_NACK;r=waveform_protocol_validate_frame(h,hn,p,pn,&f,&e);if(r)return r;
 if(f.message_type==DPD_MSG_NYQUIST){
  if(pn!=8)return DPD_STATUS_BAD_LUT_LAYOUT;
  if(dpd_get_le32(p)>2||!dpd_get_le32(p)||dpd_get_le32(p+4)>2||!dpd_get_le32(p+4))return DPD_STATUS_BAD_CHANNEL_RANGE;
  if(c->run_state!=WAVEFORM_RUN_IDLE||c->resolving)return DPD_STATUS_NOT_SAFE_IDLE;
  if(!c->ready)return DPD_STATUS_HW_REJECTED;
  if(c->hal.poll&&c->hal.completion){c->nyquist_fault=1;c->sealed=0;c->dirty=1;}
  r=c->hal.nyquist?c->hal.nyquist(c->hal.context,dpd_get_le32(p),dpd_get_le32(p+4)):DPD_STATUS_HW_REJECTED;
  if(!r)c->nyquist_fault=0;
  if(!r){memcpy(response,p,8);dpd_put_le32(response+8,0);dpd_put_le32(response+12,1);*length=16;*type=DPD_MSG_NYQUIST_ACK;}return r;
 }
 if(f.message_type<DPD_MSG_PLAN_VALIDATE||f.message_type>DPD_MSG_PLAN_DISARM)return DPD_STATUS_UNSUPPORTED_MESSAGE;
  /* Parsing remains historical-format compatible; actual compact hardware
   * only accepts its explicit schema3 contract, including selectors/VALIDATE. */
  if(c->hal.read_capabilities){uint32_t caps[4];
   if(!c->hal.read_capabilities(c->hal.context,caps)){
    int lab_hw=caps[0]==WAVEFORM_ABI_ID&&(caps[1]==WAVEFORM_COMPACT_ABI_VERSION||caps[1]==WAVEFORM_NLFM_ABI_VERSION);
    int lab_frame=f.schema_version==3&&(f.feature_flags&DPD_ONLINE_LAB_COMPACT);
    if(lab_hw!=lab_frame||((f.feature_flags&DPD_ONLINE_GENERAL_NLFM)&&caps[1]!=WAVEFORM_NLFM_ABI_VERSION))return DPD_STATUS_UNSUPPORTED_MODE;
   }else if(f.schema_version==3&&(f.feature_flags&DPD_ONLINE_LAB_COMPACT))return DPD_STATUS_UNSUPPORTED_MODE;
  }else if(f.schema_version==3&&(f.feature_flags&DPD_ONLINE_LAB_COMPACT))return DPD_STATUS_UNSUPPORTED_MODE;
 if(f.message_type==DPD_MSG_PLAN_STATUS){
  if(f.boot_epoch && f.boot_epoch!=c->boot_epoch)return DPD_STATUS_EPOCH_MISMATCH;
  (void)refresh(c);status_payload(c,response);*length=64;*type=DPD_MSG_PLAN_STATUS_ACK;
  if(f.schema_version==3){uint32_t d[64];if(!c->hal.read_diagnostics)return DPD_STATUS_UNSUPPORTED_MODE;r=c->hal.read_diagnostics(c->hal.context,d);if(r)return r;for(i=0;i<48;i++)dpd_put_le32(response+64+i*4,d[i]);*length=256;}
  return DPD_STATUS_OK;
 }
 if(f.boot_epoch!=c->boot_epoch)return DPD_STATUS_EPOCH_MISMATCH;
 if(f.message_type==DPD_MSG_PLAN_VALIDATE){result(c,f.operation_id,0,f.payload_crc32,response);*length=32;*type=DPD_MSG_PLAN_VALIDATED;return DPD_STATUS_OK;}
 waveform_runtime_fingerprint(h,hn,p,pn,0,action);
 for(i=0;i<WAVEFORM_HISTORY_DEPTH;i++)if(c->history[i].operation_id==f.operation_id){
  o=&c->history[i];if(memcmp(action,o->action_sha256,32))return DPD_STATUS_OPERATION_CONFLICT;
  (void)refresh(c);memcpy(response,o->response,32);*length=32;*type=o->type;return o->status;
 }
 if(f.operation_id<=c->high_operation)return DPD_STATUS_BAD_OPERATION_ID;
 if(c->resolving && f.message_type!=DPD_MSG_PLAN_STOP)return DPD_STATUS_SERVER_BUSY;
 if(c->run_state==WAVEFORM_RUN_FAULT && f.message_type!=DPD_MSG_PLAN_STOP && f.message_type!=DPD_MSG_PLAN_LOAD && f.message_type!=DPD_MSG_PLAN_LOAD_APPLY)return DPD_STATUS_HW_REJECTED;
 if(!c->ready)return DPD_STATUS_HW_REJECTED;
 if(f.schema_version==3){uint32_t caps[4];if(!c->hal.read_capabilities||c->hal.read_capabilities(c->hal.context,caps))return DPD_STATUS_UNSUPPORTED_MODE;}
 if(c->nyquist_fault&&f.message_type!=DPD_MSG_PLAN_STOP&&f.message_type!=DPD_MSG_PLAN_LOAD)return DPD_STATUS_HW_REJECTED;
 if(f.schema_version==3&&(f.message_type==DPD_MSG_PLAN_SWITCH_PROFILE||f.message_type==DPD_MSG_PLAN_ARM||f.message_type==DPD_MSG_PLAN_DISARM)){r=refresh(c);if(r)return r;}
 old_pending=c->resolving?c->pending_history:WAVEFORM_HISTORY_DEPTH;old_profile=c->active_profile;
 start=now_ms(c);o=&c->history[c->history_next];memset(o,0,sizeof(*o));o->operation_id=f.operation_id;memcpy(o->action_sha256,action,32);
 c->pending_history=c->history_next;c->history_next=(c->history_next+1)%WAVEFORM_HISTORY_DEPTH;c->high_operation=f.operation_id;c->last_operation=f.operation_id;
 o->type=DPD_MSG_PLAN_APPLIED;r=DPD_STATUS_OK;c->pending_stage=0;
 if(c->hal.poll&&c->hal.completion){
  c->async_frame=f;c->async_started=start;c->async_crc=f.payload_crc32;c->async_old_pending=old_pending;
  memcpy(c->async_header,h,hn);if(pn)memcpy(c->async_payload,p,pn);
  if(f.message_type==DPD_MSG_PLAN_START){
   if(!c->sealed||c->dirty)r=DPD_STATUS_NOT_SEALED;
   else if(f.plan_id!=c->plan_id)r=DPD_STATUS_PLAN_NOT_LOADED;
   else {waveform_runtime_fingerprint(h,hn,p,pn,1,content);if(memcmp(content,c->content_sha256,32))r=DPD_STATUS_MODE_SWITCH_REQUIRES_RELOAD;}
  }
  if(f.message_type==DPD_MSG_PLAN_SWITCH_PROFILE||f.message_type==DPD_MSG_PLAN_ARM){o->type=f.message_type==DPD_MSG_PLAN_ARM?DPD_MSG_PLAN_ARMED:DPD_MSG_PLAN_SWITCHED;r=check_selector(c,&f);if(!r&&f.message_type==DPD_MSG_PLAN_ARM&&!c->hal.arm_profile)r=DPD_STATUS_UNSUPPORTED_MODE;}
  if(f.message_type==DPD_MSG_PLAN_DISARM){o->type=DPD_MSG_PLAN_DISARMED;if(f.plan_id!=c->plan_id)r=DPD_STATUS_PLAN_NOT_LOADED;else if(!c->hal.disarm)r=DPD_STATUS_UNSUPPORTED_MODE;}
  if(r)goto finish;
  o->expected_mode=(f.message_type==DPD_MSG_PLAN_LOAD||f.message_type==DPD_MSG_PLAN_LOAD_APPLY)?f.mode:c->mode;
  o->expected_compensation=(f.message_type==DPD_MSG_PLAN_LOAD||f.message_type==DPD_MSG_PLAN_LOAD_APPLY)?f.compensation_policy:c->compensation;
  o->expected_profile=(f.message_type==DPD_MSG_PLAN_LOAD||f.message_type==DPD_MSG_PLAN_LOAD_APPLY||f.message_type==DPD_MSG_PLAN_SWITCH_PROFILE||f.message_type==DPD_MSG_PLAN_ARM)?f.target_profile_id:c->active_profile;
  if(old_pending<WAVEFORM_HISTORY_DEPTH&&c->hal.cancel)c->hal.cancel(c->hal.context);
  c->pending_kind=f.message_type;c->async_phase=1;
  if(f.message_type==DPD_MSG_PLAN_SWITCH_PROFILE||f.message_type==DPD_MSG_PLAN_ARM){c->pending_stage=f.message_type==DPD_MSG_PLAN_ARM?WAVEFORM_PENDING_ARM:WAVEFORM_PENDING_SWITCH;
   o->pending_stage=c->pending_stage;
   if(f.message_type==DPD_MSG_PLAN_ARM)r=c->hal.arm_profile(c->hal.context,f.operation_id,f.target_profile_id,f.switch_policy,f.dwell_words,c->ram_generation);
   else r=c->hal.switch_profile(c->hal.context,f.operation_id,f.target_profile_id,f.switch_policy,f.dwell_words,c->ram_generation);}
  else if(f.message_type==DPD_MSG_PLAN_DISARM){c->pending_stage=WAVEFORM_PENDING_DISARM;o->pending_stage=WAVEFORM_PENDING_DISARM;r=c->hal.disarm(c->hal.context,f.operation_id);}
  else {c->pending_stage=WAVEFORM_PENDING_STOP;r=c->hal.stop_drain(c->hal.context);
   if(f.message_type==DPD_MSG_PLAN_STOP)o->type=DPD_MSG_PLAN_STOPPED;
   else if(f.message_type==DPD_MSG_PLAN_LOAD)o->type=DPD_MSG_PLAN_LOADED;}
  if(r!=DPD_STATUS_HW_TIMEOUT&&r!=DPD_STATUS_APPLY_TIMEOUT&&r){c->async_phase=0;goto finish;}
  r=DPD_STATUS_HW_TIMEOUT;goto finish;
 }
 if(f.message_type==DPD_MSG_PLAN_STOP){
  c->pending_stage=WAVEFORM_PENDING_STOP;
  o->type=DPD_MSG_PLAN_STOPPED;r=c->hal.stop_drain?c->hal.stop_drain(c->hal.context):DPD_STATUS_HW_REJECTED;
  if(!r){c->run_state=WAVEFORM_RUN_IDLE;c->resolving=0;c->armed_operation=0;c->armed_target=0;c->armed_generation=0;if(old_pending<WAVEFORM_HISTORY_DEPTH){c->history[old_pending].status=DPD_STATUS_CONNECTION_ABORTED;}}
 }else if(f.message_type==DPD_MSG_PLAN_LOAD||f.message_type==DPD_MSG_PLAN_LOAD_APPLY){
  o->type=f.message_type==DPD_MSG_PLAN_LOAD?DPD_MSG_PLAN_LOADED:DPD_MSG_PLAN_APPLIED;
  c->pending_stage=WAVEFORM_PENDING_STOP;
  r=c->hal.stop_drain?c->hal.stop_drain(c->hal.context):DPD_STATUS_HW_REJECTED;
  if(!r){
   c->run_state=WAVEFORM_RUN_IDLE;c->sealed=0;c->dirty=1;c->active_generation=0;
   if(c->ram_generation==~0U)r=DPD_STATUS_GENERATION_MISMATCH;
   else {c->ram_generation++;c->pending_stage=WAVEFORM_PENDING_LOAD;r=c->hal.load_seal?c->hal.load_seal(c->hal.context,h,p,pn,c->ram_generation):DPD_STATUS_HW_REJECTED;}
   if(!r){
    remember_plan(c,&f,h,p);
    waveform_runtime_fingerprint(h,hn,p,pn,1,c->content_sha256);c->sealed=1;c->dirty=0;
   }
  }
  if(!r && f.message_type==DPD_MSG_PLAN_LOAD)goto finish;
 }else if(f.message_type==DPD_MSG_PLAN_START){
  if(!c->sealed||c->dirty)r=DPD_STATUS_NOT_SEALED;
  else if(f.plan_id!=c->plan_id)r=DPD_STATUS_PLAN_NOT_LOADED;
  else {waveform_runtime_fingerprint(h,hn,p,pn,1,content);if(memcmp(content,c->content_sha256,32))r=DPD_STATUS_MODE_SWITCH_REQUIRES_RELOAD;}
  if(!r){c->pending_stage=WAVEFORM_PENDING_STOP;r=c->hal.stop_drain?c->hal.stop_drain(c->hal.context):DPD_STATUS_HW_REJECTED;if(!r)c->run_state=WAVEFORM_RUN_IDLE;}
 }else if(f.message_type==DPD_MSG_PLAN_ARM||f.message_type==DPD_MSG_PLAN_DISARM){
  /* Production online controls require the asynchronous hardware mailbox. */
  r=DPD_STATUS_UNSUPPORTED_MODE;
 }else if(f.message_type==DPD_MSG_PLAN_SWITCH_PROFILE){
  o->type=DPD_MSG_PLAN_SWITCHED;
  if(c->mode!=2||c->run_state!=WAVEFORM_RUN_RUNNING)r=DPD_STATUS_SWITCH_NOT_ARMED;
  else if(!c->sealed||c->dirty)r=DPD_STATUS_NOT_SEALED;
  else if(f.plan_id!=c->plan_id)r=DPD_STATUS_PLAN_NOT_LOADED;
  else if((r=refresh(c))!=DPD_STATUS_OK) { /* diagnostic read failure: no submission */ }
  else if((r=check_selector(c,&f))!=DPD_STATUS_OK) { /* no submission */ }
  else{
   for(i=0;i<c->profile_count;i++)if(c->profile_ids[i]==f.target_profile_id)break;
   if(i==c->profile_count)r=DPD_STATUS_SWITCH_TARGET_NOT_PRELOADED;
   else if(f.dwell_words>c->slot_duration_words)r=DPD_STATUS_SLOT_GEOMETRY;
   else {c->active_profile=f.target_profile_id;c->pending_stage=WAVEFORM_PENDING_SWITCH;r=c->hal.switch_profile?c->hal.switch_profile(c->hal.context,f.operation_id,f.target_profile_id,f.switch_policy,f.dwell_words,c->ram_generation):DPD_STATUS_HW_REJECTED;}
   if(r && r!=DPD_STATUS_HW_TIMEOUT && r!=DPD_STATUS_APPLY_TIMEOUT)c->active_profile=old_profile;
   if(!r){waveform_hw_snapshot_t hw;r=snapshot(c,&hw);if(r)hardware_fault(c,NULL,1);if(!r&&!binding_matches(c,&hw,f.operation_id,f.target_profile_id)){hardware_fault(c,&hw,1);r=DPD_STATUS_HW_REJECTED;}}
  }
 }
 if(!r && (f.message_type==DPD_MSG_PLAN_START||f.message_type==DPD_MSG_PLAN_LOAD_APPLY)){
  waveform_hw_snapshot_t hw;r=snapshot(c,&hw);
  if(!r && c->base_fault)r=DPD_STATUS_BASE_COEFF_FAULT;
  if(!r && !c->mode && c->compensation && c->correction_fault)r=DPD_STATUS_CORRECTION_LUT_FAULT;
  if(!r){c->pending_stage=WAVEFORM_PENDING_PUBLISH;r=c->hal.publish?c->hal.publish(c->hal.context,f.operation_id,c->mode,c->compensation,c->active_profile,c->ram_generation):DPD_STATUS_HW_REJECTED;}
  if(!r){r=snapshot(c,&hw);if(r)hardware_fault(c,NULL,1);if(!r&&!binding_matches(c,&hw,f.operation_id,c->active_profile)){hardware_fault(c,&hw,1);r=DPD_STATUS_HW_REJECTED;}}
 }
 if(!r && f.message_type!=DPD_MSG_PLAN_STOP){c->active_generation=c->ram_generation;c->publish_generation++;c->apply_count++;c->run_state=WAVEFORM_RUN_RUNNING;}
finish:
 if(r==DPD_STATUS_HW_TIMEOUT||r==DPD_STATUS_APPLY_TIMEOUT){c->resolving=1;c->run_state=WAVEFORM_RUN_RESOLVING;c->pending_kind=f.message_type;}
 c->last_error=r;o->status=r;o->generation=c->ram_generation;result(c,f.operation_id,now_ms(c)-start,f.payload_crc32,o->response);
 memcpy(response,o->response,32);*length=32;*type=o->type;return r;
}
static void async_finish(waveform_runtime_t *c,dpd_status_t r)
{
 waveform_operation_t *o=&c->history[c->pending_history];
 c->resolving=0;c->async_phase=0;c->last_error=r;o->status=r;
 if(r==DPD_STATUS_SERVER_BUSY&&(c->pending_stage==WAVEFORM_PENDING_SWITCH||c->pending_stage==WAVEFORM_PENDING_ARM||c->pending_stage==WAVEFORM_PENDING_DISARM))c->run_state=c->active_generation?WAVEFORM_RUN_RUNNING:WAVEFORM_RUN_IDLE;
 else if(r){c->run_state=WAVEFORM_RUN_FAULT;c->dirty=1;c->sealed=0;}
 result(c,o->operation_id,now_ms(c)-c->async_started,c->async_crc,o->response);
}
void waveform_runtime_poll(waveform_runtime_t *c)
{
 waveform_hw_snapshot_t s;dpd_status_t r;dpd_frame_info_t *f;
 if(!c||!c->hal.poll||!c->hal.completion)return;
 c->hal.poll(c->hal.context);
 /* Boot readiness is an actual completed STOP/drain, never a software flag. */
 if(!c->ready&&!c->resolving){
  if(!c->boot_epoch)return;
  r=c->hal.completion(c->hal.context,WAVEFORM_PENDING_STOP,&s);
  if(!r&&!s.running){c->ready=1;c->run_state=WAVEFORM_RUN_IDLE;c->last_error=0;}
  return;
 }
 if(!c->resolving||!c->async_phase)return;
 f=&c->async_frame;r=c->hal.completion(c->hal.context,c->pending_stage,&s);
 if(r==DPD_STATUS_HW_TIMEOUT||r==DPD_STATUS_APPLY_TIMEOUT)return;
 if(r){async_finish(c,r);return;}
 c->base_fault=s.base_fault;c->correction_fault=s.correction_fault;
 if(c->pending_stage==WAVEFORM_PENDING_STOP){
  if(s.running){async_finish(c,DPD_STATUS_HW_REJECTED);return;}
  /* Observe a late first-new event once; a stopped/cancelled arm cannot remain
   * eligible for a later generation. STOP success itself never implies apply. */
  (void)accept_external_snapshot(c,&s,1);c->external_count=s.external_count;c->armed_operation=0;c->armed_target=0;c->armed_generation=0;
  c->run_state=WAVEFORM_RUN_IDLE;
  if(c->async_old_pending<WAVEFORM_HISTORY_DEPTH){
   waveform_operation_t *old=&c->history[c->async_old_pending];waveform_timing_t timing;uint32_t d[64],pi;
   int accepted=(old->pending_stage==WAVEFORM_PENDING_PUBLISH||old->pending_stage==WAVEFORM_PENDING_SWITCH||old->pending_stage==WAVEFORM_PENDING_ARM)&&s.operation_id==old->operation_id&&s.active_generation==old->generation&&s.mode==old->expected_mode&&s.compensation==old->expected_compensation&&s.profile==old->expected_profile&&c->hal.read_timing&&!c->hal.read_timing(c->hal.context,&timing)&&timing.valid&&timing.operation_id==old->operation_id&&timing.first_new_operation_id==old->operation_id;
   int arm_accepted=old->pending_stage==WAVEFORM_PENDING_ARM&&c->schema_version==3&&c->hal.read_diagnostics&&!c->hal.read_diagnostics(c->hal.context,d)&&d[32]==3&&d[34]==old->operation_id&&d[35]==old->generation;
   if(accepted&&c->schema_version==3){for(pi=0;pi<c->profile_count;pi++)if(c->profile_ids[pi]==old->expected_profile)break;accepted=pi<c->profile_count&&s.profile1==c->profile_pair[pi];}
   old->status=accepted||arm_accepted?DPD_STATUS_OK:DPD_STATUS_CONNECTION_ABORTED;
   if(accepted){c->active_profile=s.profile;c->active_generation=s.active_generation;c->apply_count++;c->publish_generation++;}
   if(accepted||arm_accepted)result(c,old->operation_id,0,0,old->response);
  }
  if(f->message_type==DPD_MSG_PLAN_STOP){c->armed_operation=0;c->armed_target=0;c->armed_generation=0;async_finish(c,DPD_STATUS_OK);return;}
  if(f->message_type!=DPD_MSG_PLAN_START){
   c->sealed=0;c->dirty=1;c->active_generation=0;
   if(c->ram_generation==~0U){async_finish(c,DPD_STATUS_GENERATION_MISMATCH);return;}
   c->ram_generation++;c->history[c->pending_history].generation=c->ram_generation;c->pending_stage=WAVEFORM_PENDING_LOAD;
   r=c->hal.load_seal(c->hal.context,c->async_header,c->async_payload,f->payload_bytes,c->ram_generation);
   if(r&&r!=DPD_STATUS_HW_TIMEOUT&&r!=DPD_STATUS_APPLY_TIMEOUT)async_finish(c,r);
   return;
  }
 }
 if(c->pending_stage==WAVEFORM_PENDING_LOAD){
  remember_plan(c,f,c->async_header,c->async_payload);
  waveform_runtime_fingerprint(c->async_header,DPD_PLAN_HEADER_BYTES,c->async_payload,f->payload_bytes,1,c->content_sha256);
  c->sealed=1;c->dirty=0;
  if(f->message_type==DPD_MSG_PLAN_LOAD){c->run_state=WAVEFORM_RUN_IDLE;async_finish(c,DPD_STATUS_OK);return;}
 }
 if(c->pending_stage==WAVEFORM_PENDING_ARM){
  if(s.active_generation!=c->ram_generation||s.mode!=c->mode){async_finish(c,DPD_STATUS_HW_REJECTED);return;}
  if(c->armed_operation&&s.operation_id!=f->operation_id){r=accept_external_snapshot(c,&s,0);if(r){async_finish(c,r);return;}}
  c->armed_target=f->target_profile_id;c->armed_operation=f->operation_id;c->armed_generation=c->ram_generation;
  if(!s.armed){r=accept_external_snapshot(c,&s,0);if(r||c->armed_operation){async_finish(c,r?r:DPD_STATUS_HW_REJECTED);return;}}
  c->external_count=s.external_count;c->run_state=WAVEFORM_RUN_RUNNING;async_finish(c,DPD_STATUS_OK);return;
 }
 if(c->pending_stage==WAVEFORM_PENDING_DISARM){if(s.armed){async_finish(c,DPD_STATUS_HW_REJECTED);return;}r=accept_external_snapshot(c,&s,0);if(r){if(r==DPD_STATUS_HW_TIMEOUT)return;async_finish(c,r);return;}c->armed_target=0;c->armed_operation=0;c->armed_generation=0;c->external_count=s.external_count;c->run_state=s.running?WAVEFORM_RUN_RUNNING:WAVEFORM_RUN_IDLE;async_finish(c,DPD_STATUS_OK);return;}
 if(c->pending_stage==WAVEFORM_PENDING_PUBLISH||c->pending_stage==WAVEFORM_PENDING_SWITCH){
  uint32_t profile=c->pending_stage==WAVEFORM_PENDING_SWITCH?f->target_profile_id:c->active_profile;
  if(!binding_matches(c,&s,f->operation_id,profile)){async_finish(c,DPD_STATUS_HW_REJECTED);return;}
  c->active_profile=profile;c->active_generation=c->ram_generation;c->publish_generation++;c->apply_count++;c->run_state=WAVEFORM_RUN_RUNNING;
  async_finish(c,DPD_STATUS_OK);return;
 }
 c->pending_stage=WAVEFORM_PENDING_PUBLISH;
 c->history[c->pending_history].pending_stage=WAVEFORM_PENDING_PUBLISH;
 r=c->hal.publish(c->hal.context,f->operation_id,c->mode,c->compensation,c->active_profile,c->ram_generation);
 if(r&&r!=DPD_STATUS_HW_TIMEOUT&&r!=DPD_STATUS_APPLY_TIMEOUT)async_finish(c,r);
}
dpd_status_t waveform_runtime_operation(waveform_runtime_t *c,uint32_t id,uint8_t *type,uint8_t response[32])
{
 uint32_t i;if(!c||!type||!response)return DPD_STATUS_INTERNAL;
 for(i=0;i<WAVEFORM_HISTORY_DEPTH;i++)if(c->history[i].operation_id==id){*type=c->history[i].type;memcpy(response,c->history[i].response,32);return c->history[i].status;}
 return DPD_STATUS_BAD_OPERATION_ID;
}
dpd_status_t waveform_runtime_read_timing(waveform_runtime_t *c,waveform_timing_t *t)
{if(!c||!t||!c->hal.read_timing)return DPD_STATUS_HW_REJECTED;return c->hal.read_timing(c->hal.context,t);}
static waveform_runtime_t platform_control;
static waveform_hal_t platform_hal;
void waveform_runtime_platform_bind(const waveform_hal_t *h)
{memset(&platform_hal,0,sizeof(platform_hal));if(h)platform_hal=*h;}
dpd_status_t waveform_runtime_platform_init(uint32_t epoch)
{return waveform_runtime_init(&platform_control,epoch,&platform_hal);}
waveform_runtime_t *waveform_runtime_platform_manager(void){return &platform_control;}
