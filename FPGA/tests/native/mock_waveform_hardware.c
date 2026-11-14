/* Exercise production async controller/HAL against independent MMIO state,
 * reusing the frozen legacy controller model. This is host evidence, not PL. */
#define main legacy_manager_suite
#include "mock_correction_transaction.c"
#undef main
#include "waveform_hw_access.h"
#include "boot_epoch.h"
#define VBASE 0x80000000U
static struct {
 uint32_t args[32],response[64],snapshot[64],command,delay,result;
 uint32_t profiles[8][26],crcs[8],words[8],generation,mode,compensation;
 uint32_t reject_command,reject_result,reject_remaining;
 unsigned counts[17];
 int online,trigger_on_arm;
 uint32_t schema,profile_index,bindings[4][8],binding_count,lut_words[2],lut[2][65536];
 int hold,corrupt_profile,corrupt_segment,corrupt_base,wrong_snapshot,command_bus_error;
 uint32_t mailbox[5];int consume_error;
} pl;
static waveform_hw_access_context_t hal_context;
static waveform_runtime_t vcontrol;
static uint8_t vresponse[256],vtype;
static uint32_t vlength;
static unsigned nyquist_calls;static int nyquist_fail;
static dpd_status_t nyquist_test(void *v,uint32_t a,uint32_t b)
{(void)v;CHECK(a==2&&b==1);nyquist_calls++;return nyquist_fail?DPD_STATUS_HW_REJECTED:DPD_STATUS_OK;}
static void model_command(void)
{
 uint32_t *a=pl.args,*s=pl.snapshot;uint8_t bytes[104];unsigned i;
 memset(pl.response,0,sizeof(pl.response));pl.result=0;
 if(pl.reject_remaining&&pl.command==pl.reject_command){
  pl.reject_remaining--;pl.result=pl.reject_result;pl.response[31]=pl.result;
  if(pl.result==DPD_STATUS_BASE_COEFF_FAULT)s[5]=1;
  return;
 }
 switch(pl.command){
 case WAVEFORM_CMD_STOP:s[4]=0;s[18]=1;s[19]=0;s[33]=~0U;break;
 case WAVEFORM_CMD_BEGIN:pl.generation=a[0];pl.mode=a[1];pl.compensation=a[2];pl.schema=a[3];s[32]=pl.schema;s[17]=0;pl.binding_count=0;break;
 case WAVEFORM_CMD_PROFILE:
  CHECK(a[26]<8);pl.profile_index=a[26];memcpy(pl.profiles[a[26]],a,104);
  for(i=0;i<26;i++)dpd_put_le32(bytes+i*4,a[i]);
  pl.response[0]=dpd_crc32_iso_hdlc(bytes,100)^(pl.corrupt_profile?1U:0U);break;
 case WAVEFORM_CMD_SEGMENT:
  for(i=0;i<(pl.online&&pl.schema==3?22U:14U);i++)dpd_put_le32(bytes+i*4,a[i]);
  pl.response[0]=dpd_crc32_iso_hdlc(bytes,pl.online&&pl.schema==3?84U:52U)^(pl.corrupt_segment?1U:0U);break;
 case WAVEFORM_CMD_GENERATE:
  pl.words[a[0]]=pl.profiles[a[0]][3];pl.crcs[a[0]]=pl.profiles[a[0]][25]^0xd055dd55U;
  pl.response[0]=pl.crcs[a[0]];pl.response[1]=pl.words[a[0]];break;
 case WAVEFORM_CMD_READ_BASE_CRC:pl.response[0]=pl.crcs[a[0]]^(pl.corrupt_base?1U:0U);pl.response[1]=pl.words[a[0]];break;
 case WAVEFORM_CMD_SEAL:s[17]=1;s[18]=1;break;
 case WAVEFORM_CMD_BIND:CHECK(pl.online&&a[0]<4);memcpy(pl.bindings[a[0]],a,32);pl.binding_count++;break;
 case WAVEFORM_CMD_LUT:
  CHECK(pl.online&&pl.schema==3&&pl.mode==0&&!s[4]&&a[0]<2&&a[2]&&a[2]<=29&&a[1]+a[2]<=65536);
  for(i=0;i<a[2];i++)pl.lut[a[0]][a[1]+i]=a[3+i];
  pl.lut_words[a[0]]+=a[2];break;
 case WAVEFORM_CMD_ARM:
  CHECK(pl.online&&s[4]&&a[4]==pl.generation);s[19]=1;s[33]=a[1];s[34]=a[0];s[35]=a[4];
  if(pl.trigger_on_arm){s[2]=a[1];s[7]=a[0];s[9]=now;s[13]=now+12;s[15]=a[0];s[16]=a[0];s[25]=now;s[27]++;s[29]=s[13];s[30]=s[14];s[19]=0;s[33]=~0U;s[38]=a[3];s[39]=0;}
  break;
 case WAVEFORM_CMD_DISARM:CHECK(pl.online);s[19]=0;s[33]=~0U;break;
 case WAVEFORM_CMD_PUBLISH:
  s[0]=pl.mode;s[1]=pl.compensation;s[2]=a[1];s[3]=pl.generation;s[4]=1;s[7]=a[0];s[18]=0;
  s[9]=100+a[0]*100;s[11]=s[9]+4;s[13]=s[9]+12;s[15]=a[0];s[16]=a[0];s[29]=s[13];s[30]=s[14];break;
 case WAVEFORM_CMD_SWITCH:s[2]=a[1];s[7]=a[0];s[9]+=100;s[11]=s[9]+4;s[13]=s[9]+12;s[15]=a[0];s[16]=a[0];s[29]=s[13];s[30]=s[14];s[38]=a[3];s[39]=0;break;
 case WAVEFORM_CMD_SNAPSHOT:
  if(pl.online){uint32_t k,z;for(k=0;k<pl.binding_count;k++)if(pl.bindings[k][2]==s[2]){s[20]=pl.bindings[k][3];s[21]=pl.bindings[k][6]&1?pl.bindings[k][7]&255:~0U;s[22]=pl.bindings[k][6]&2?(pl.bindings[k][7]>>8)&255:~0U;s[23]=pl.bindings[k][6]&1?(s[21]+((pl.bindings[k][7]>>16)&255)+15)&15:~0U;s[24]=pl.bindings[k][6]&2?(s[22]+(pl.bindings[k][7]>>24)+15)&15:~0U;break;}s[36]=now;s[37]=0;for(z=40;z<64;z++)s[z]=0x10800000U+z;}
  memcpy(pl.response,s,sizeof(pl.response));if(pl.wrong_snapshot)pl.response[3]++;break;
 case WAVEFORM_CMD_CLEAR_FAULT:s[5]=0;s[6]=0;break;
 default:CHECK(0);
 }
}
static int bus_read(void *context,uintptr_t addr,uint32_t *value)
{
 if(addr>=WAVEFORM_BOOT_MAILBOX_ADDRESS&&addr<WAVEFORM_BOOT_MAILBOX_ADDRESS+20){*value=pl.mailbox[(addr-WAVEFORM_BOOT_MAILBOX_ADDRESS)/4];return 0;}
 if(addr>=VBASE&&addr<VBASE+0x300){uint32_t off=(uint32_t)(addr-VBASE);
  if(off==WAVEFORM_REG_ID)*value=pl.online?WAVEFORM_ABI_ID:WAVEFORM_LEGACY_ABI_ID;
  else if(off==WAVEFORM_REG_VERSION)*value=pl.online?WAVEFORM_ADVANCED_ABI_VERSION:WAVEFORM_LEGACY_ABI_VERSION;
  else if(off==WAVEFORM_REG_BUSY){if(pl.delay&&!pl.hold&&!--pl.delay)model_command();*value=pl.delay?1U:4U;}
  else if(off==WAVEFORM_REG_RESULT)*value=pl.result;
  else if(off>=WAVEFORM_REG_RESPONSE)*value=pl.response[(off-WAVEFORM_REG_RESPONSE)/4];
  else {CHECK(0);return 1;}return 0;
 }
 return read32(context,addr,value);
}
static int bus_write(void *context,uintptr_t addr,uint32_t value)
{
 if(addr==WAVEFORM_BOOT_MAILBOX_ADDRESS){if(pl.consume_error)return 1;pl.mailbox[0]=value;return 0;}
 if(addr>=VBASE&&addr<VBASE+0x300){uint32_t off=(uint32_t)(addr-VBASE);
  if(off>=WAVEFORM_REG_ARGS&&off<WAVEFORM_REG_ARGS+128)pl.args[(off-WAVEFORM_REG_ARGS)/4]=value;
  else {CHECK(off==WAVEFORM_REG_COMMAND&&!pl.delay&&value<(pl.online?17U:12U));pl.command=value;pl.counts[value]++;pl.delay=3;if(pl.command_bus_error)return 1;}
  return 0;
 }
 {int rc=write32(context,addr,value);if(!rc&&addr==CTRL_BASE+LFM_DPD_CTRL_REG_CONTROL&&value==LFM_DPD_CTRL_CONTROL_START_IF_IDLE)R(STATUS)|=LFM_DPD_CTRL_STATUS_RUNNING;return rc;}
}
static uint32_t bus_clock(void *context){(void)context;return now;}
static void v_tick(void)
{unsigned before=hw.writes+hw.reads;now++;waveform_runtime_poll(&vcontrol);CHECK(hw.writes+hw.reads-before<=WAVEFORM_LUT_WORD_BUDGET);}
static void v_reset_mode(int online)
{waveform_hal_t callbacks;reset();memset(&pl,0,sizeof(pl));pl.online=online;pl.snapshot[18]=1;pl.snapshot[33]=~0U;
 CHECK(!correction_controller_init(&ctrl,CTRL_BASE,bus_read,bus_write,NULL));
 CHECK(!waveform_hw_access_init(&hal_context,VBASE,&ctrl,LUT0,LUT1,bus_read,bus_write,NULL,bus_clock));callbacks=waveform_hw_access_callbacks(&hal_context);
 CHECK(waveform_runtime_init(&vcontrol,1,&callbacks)==DPD_STATUS_HW_TIMEOUT);
 {unsigned guard=100;while(!vcontrol.ready&&guard--)v_tick();CHECK(vcontrol.ready&&hw.starts==0&&hw.commit==0);}
}
static void v_reset(void){v_reset_mode(0);}
static uint8_t *load_plan(const char *dir,const char *name,size_t *len)
{char path[1024];FILE *file;uint8_t *p;snprintf(path,sizeof(path),"%s/%s.bin",dir,name);file=fopen(path,"rb");CHECK(file);CHECK(!fseek(file,0,SEEK_END));*len=(size_t)ftell(file);CHECK(!fseek(file,0,SEEK_SET));p=malloc(*len);CHECK(p);CHECK(fread(p,1,*len,file)==*len);fclose(file);return p;}
static void amend_v(uint8_t *p,uint8_t msg,uint32_t op)
{p[6]=msg;dpd_put_le32(p+12,op+100);dpd_put_le32(p+48,op);dpd_put_le32(p+24,waveform_protocol_header_crc(p,256));}
static dpd_status_t submit_v(uint8_t *p,size_t n)
{return waveform_runtime_dispatch(&vcontrol,p,256,p+256,n-256,&vtype,vresponse,&vlength);}
static dpd_status_t finish_v(void)
{unsigned guard=20000;dpd_status_t rc;while(vcontrol.resolving&&guard--)v_tick();if(vcontrol.resolving)fprintf(stderr,"HAL hang kind=%u phase=%u quality=%u wait=%u command=%u\n",hal_context.kind,hal_context.phase,hal_context.quality_phase,hal_context.wait,hal_context.command);CHECK(!vcontrol.resolving);rc=waveform_runtime_operation(&vcontrol,vcontrol.last_operation,&vtype,vresponse);if(rc)fprintf(stderr,"HAL result=%u kind=%u phase=%u quality=%u command=%u\n",rc,hal_context.kind,hal_context.phase,hal_context.quality_phase,hal_context.command);return rc;}
static void repair_plan(uint8_t *p,size_t n)
{unsigned i;uint32_t pc=dpd_get_le32(p+72),sc=dpd_get_le32(p+76),gc=dpd_get_le32(p+80),so=dpd_get_le32(p+88),go=dpd_get_le32(p+92),lo=dpd_get_le32(p+96),lb=dpd_get_le32(p+100);
 for(i=0;i<pc;i++)dpd_put_le32(p+256+i*104+100,dpd_crc32_iso_hdlc(p+256+i*104,100));
 for(i=0;i<sc;i++)dpd_put_le32(p+256+so+i*48+44,dpd_crc32_iso_hdlc(p+256+so+i*48,44));
 for(i=0;i<gc;i++)dpd_put_le32(p+256+go+i*56+52,dpd_crc32_iso_hdlc(p+256+go+i*56,52));
 dpd_put_le32(p+44,dpd_crc32_iso_hdlc(p+256,lo));if(lb)dpd_put_le32(p+104,dpd_crc32_iso_hdlc(p+256+lo,lb));dpd_put_le32(p+20,dpd_crc32_iso_hdlc(p+256,n-256));dpd_put_le32(p+24,waveform_protocol_header_crc(p,256));}
static void epoch_tests(void)
{uint8_t image[16];uint32_t epoch;unsigned i;memset(&pl,0,sizeof(pl));
 CHECK(boot_epoch_consume(bus_read,bus_write,NULL,0x20261001U,&epoch)==DPD_STATUS_EPOCH_MISMATCH&&epoch==0);
 pl.mailbox[0]=WAVEFORM_BOOT_MAILBOX_MAGIC;pl.mailbox[1]=19;pl.mailbox[2]=0x20261001U;
 for(i=0;i<4;i++)dpd_put_le32(image+i*4,pl.mailbox[i]);
 pl.mailbox[4]=dpd_crc32_iso_hdlc(image,16);
 CHECK(boot_epoch_consume(bus_read,bus_write,NULL,0x20261002U,&epoch)==DPD_STATUS_EPOCH_MISMATCH);
 pl.mailbox[4]^=1;CHECK(boot_epoch_consume(bus_read,bus_write,NULL,0x20261001U,&epoch)==DPD_STATUS_EPOCH_MISMATCH);pl.mailbox[4]^=1;
 pl.consume_error=1;CHECK(boot_epoch_consume(bus_read,bus_write,NULL,0x20261001U,&epoch)==DPD_STATUS_EPOCH_MISMATCH&&epoch==0);pl.consume_error=0;
 CHECK(!boot_epoch_consume(bus_read,bus_write,NULL,0x20261001U,&epoch)&&epoch==19&&!pl.mailbox[0]);
 CHECK(boot_epoch_consume(bus_read,bus_write,NULL,0x20261001U,&epoch)==DPD_STATUS_EPOCH_MISMATCH);
 puts("WAVEFORM_EPOCH_MISSING_BUILD_CRC_CONSUMPTION_REPLAY=PASS");
}
static void raw_result_recovery_tests(uint8_t *base,size_t bn,uint8_t *stop,size_t tn)
{
 const uint32_t command[4]={WAVEFORM_CMD_PROFILE,WAVEFORM_CMD_READ_BASE_CRC,WAVEFORM_CMD_SEAL,WAVEFORM_CMD_PUBLISH};
 const dpd_status_t status[4]={DPD_STATUS_BASE_COEFF_FAULT,DPD_STATUS_BASE_COEFF_FAULT,DPD_STATUS_NOT_SEALED,DPD_STATUS_HW_TIMEOUT};
 unsigned i,j,before_stop;
 for(i=0;i<4;i++){
  v_reset();pl.reject_command=command[i];pl.reject_result=status[i];pl.reject_remaining=1;
  amend_v(base,DPD_MSG_PLAN_LOAD_APPLY,1);CHECK(submit_v(base,bn)==DPD_STATUS_HW_TIMEOUT);
  if(status[i]==DPD_STATUS_HW_TIMEOUT){for(j=0;j<2000;j++)v_tick();CHECK(vcontrol.resolving&&!pl.snapshot[4]);}
  else CHECK(finish_v()==status[i]&&!vcontrol.apply_count);
  CHECK(!pl.reject_remaining&&pl.counts[command[i]]==1);
  before_stop=pl.counts[WAVEFORM_CMD_STOP];amend_v(stop,DPD_MSG_PLAN_STOP,2);
  CHECK(submit_v(stop,tn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());
  CHECK(pl.counts[WAVEFORM_CMD_STOP]==before_stop+1&&!pl.snapshot[4]&&!pl.snapshot[5]);
  amend_v(base,DPD_MSG_PLAN_LOAD_APPLY,3);CHECK(submit_v(base,bn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());
  CHECK(vcontrol.run_state==WAVEFORM_RUN_RUNNING&&vcontrol.apply_count==1&&hal_context.timing.valid);
 }
 puts("WAVEFORM_RAW_RESULT_54_43_21_STOP_AND_NEW_LOAD_RECOVERY=PASS");
}
int waveform_hw_access_suite(int argc,char **argv)
{
 const char *dir=argc>1?argv[1]:"docs/agility_nlfm_integration/execution_waveform_20260930/review_20261001/v101/golden";
 uint8_t *quality,*base,*agile,*selector,*stop;size_t qn,bn,an,sn,tn;unsigned i,count;
 quality=load_plan(dir,"waveform_lfm_quality_compensated",&qn);base=load_plan(dir,"waveform_nlfm_demo_quadratic_20us",&bn);agile=load_plan(dir,"waveform_agile_preloaded_set",&an);selector=load_plan(dir,"waveform_agile_switch_profile_fast_abort",&sn);stop=load_plan(dir,"waveform_agile_op_stop",&tn);
 epoch_tests();
 raw_result_recovery_tests(base,bn,stop,tn);
 v_reset();{waveform_hal_t callbacks=waveform_hw_access_callbacks(&hal_context);CHECK(waveform_runtime_init(&vcontrol,0,&callbacks)==DPD_STATUS_EPOCH_MISMATCH);for(i=0;i<30;i++)v_tick();CHECK(!vcontrol.ready&&!vcontrol.boot_epoch&&pl.counts[WAVEFORM_CMD_STOP]==2&&!pl.snapshot[WAVEFORM_S_RUNNING]);}
 puts("WAVEFORM_EPOCH_ZERO_DRAINS_HARDWARE_NEVER_GRANTS_READY=PASS");
 v_reset();amend_v(base,DPD_MSG_PLAN_LOAD,1);CHECK(submit_v(base,bn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());CHECK(vcontrol.sealed&&!vcontrol.dirty&&!vcontrol.active_generation&&vcontrol.run_state==WAVEFORM_RUN_IDLE&&pl.counts[WAVEFORM_CMD_PUBLISH]==0);
 count=pl.counts[WAVEFORM_CMD_GENERATE];CHECK(!submit_v(base,bn));CHECK(pl.counts[WAVEFORM_CMD_GENERATE]==count);
 amend_v(base,DPD_MSG_PLAN_START,2);CHECK(submit_v(base,bn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());CHECK(vcontrol.active_generation==1&&vcontrol.apply_count==1&&hal_context.timing.valid);
 count=pl.counts[WAVEFORM_CMD_PUBLISH];CHECK(!submit_v(base,bn));CHECK(pl.counts[WAVEFORM_CMD_PUBLISH]==count);
 puts("WAVEFORM_ASYNC_LOAD_SEAL_CACHED_START_NO_EARLY_PUBLICATION=PASS");
 for(i=0;i<10;i++){uint8_t *p[4]={quality,base,agile,quality};size_t n[4]={qn,bn,an,qn};unsigned j;for(j=0;j<4;j++){amend_v(p[j],DPD_MSG_PLAN_LOAD_APPLY,3+i*4+j);CHECK(submit_v(p[j],n[j])==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());CHECK(vcontrol.mode==(j==3?0:j)&&vcontrol.run_state==WAVEFORM_RUN_RUNNING);}}
 puts("WAVEFORM_PRODUCTION_HAL_10_MODE_ROUNDS_REAL_LUT_READBACK=PASS");
 v_reset();pl.corrupt_profile=1;amend_v(base,DPD_MSG_PLAN_LOAD_APPLY,1);CHECK(submit_v(base,bn)==DPD_STATUS_HW_TIMEOUT);CHECK(finish_v()==DPD_STATUS_BASE_COEFF_FAULT&&pl.counts[WAVEFORM_CMD_PUBLISH]==0);
 v_reset();pl.corrupt_base=1;CHECK(submit_v(base,bn)==DPD_STATUS_HW_TIMEOUT);CHECK(finish_v()==DPD_STATUS_BASE_COEFF_FAULT&&pl.counts[WAVEFORM_CMD_PUBLISH]==0);
 v_reset();hw.corrupt=1;amend_v(quality,DPD_MSG_PLAN_LOAD_APPLY,1);CHECK(submit_v(quality,qn)==DPD_STATUS_HW_TIMEOUT);CHECK(finish_v()==DPD_STATUS_CORRECTION_LUT_FAULT&&hw.seal==0&&hw.commit==0);
 puts("WAVEFORM_DESCRIPTOR_BASE_AND_CORRECTION_CRC_FAIL_CLOSED=PASS");
 v_reset();pl.hold=1;CHECK(submit_v(base,bn)==DPD_STATUS_HW_TIMEOUT);for(i=0;i<20;i++)v_tick();now+=5001;v_tick();CHECK(vcontrol.resolving);amend_v(stop,DPD_MSG_PLAN_STOP,2);CHECK(submit_v(stop,tn)==DPD_STATUS_HW_TIMEOUT);pl.hold=0;CHECK(!finish_v());CHECK(vcontrol.history[0].status==DPD_STATUS_CONNECTION_ABORTED&&!vcontrol.resolving&&pl.counts[WAVEFORM_CMD_PUBLISH]==0);
 puts("WAVEFORM_UNKNOWN_PENDING_LOAD_STOP_DRAIN_RECOVERY=PASS");
 v_reset();amend_v(base,DPD_MSG_PLAN_LOAD_APPLY,1);CHECK(submit_v(base,bn)==DPD_STATUS_HW_TIMEOUT);
 {unsigned guard=20000;while(!pl.counts[WAVEFORM_CMD_PUBLISH]&&guard--)v_tick();CHECK(pl.counts[WAVEFORM_CMD_PUBLISH]==1&&vcontrol.resolving);}
 pl.hold=1;amend_v(stop,DPD_MSG_PLAN_STOP,2);CHECK(submit_v(stop,tn)==DPD_STATUS_HW_TIMEOUT);pl.hold=0;CHECK(!finish_v());
 CHECK(vcontrol.history[0].status==DPD_STATUS_OK&&vcontrol.apply_count==1&&vcontrol.run_state==WAVEFORM_RUN_IDLE);
 CHECK(!submit_v(base,bn)&&pl.counts[WAVEFORM_CMD_PUBLISH]==1&&!pl.snapshot[WAVEFORM_S_RUNNING]);
 puts("WAVEFORM_STOP_LATE_FIRST_WORD_SUCCESS_RETAINED_NOT_ABORTED=PASS");
 v_reset();pl.command_bus_error=1;CHECK(submit_v(base,bn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());CHECK(pl.counts[WAVEFORM_CMD_GENERATE]==1);
 puts("WAVEFORM_UNCERTAIN_CMD_WRITE_READBACK_NO_RESUBMISSION=PASS");
 v_reset();amend_v(quality,DPD_MSG_PLAN_LOAD_APPLY,1);dpd_put_le32(quality+176,0);dpd_put_le32(quality+256+92,32000);dpd_put_le32(quality+256+96,1234);repair_plan(quality,qn);
 CHECK(submit_v(quality,qn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());CHECK(R(ACTIVE_DPD_ENABLE)==1&&R(ACTIVE_CH0_LUT_LENGTH)==1&&R(ACTIVE_CH0_LUT_HOLD)==R(ACTIVE_CH0_LENGTH_WORDS)&&hw.ram[0][0]==(32000U|(1234U<<16))&&vcontrol.compensation==0);
 amend_v(quality,DPD_MSG_PLAN_START,2);CHECK(submit_v(quality,qn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());CHECK(hw.commit==1&&hw.starts==1);
 puts("WAVEFORM_QUALITY_MANUAL_OFF_PATH_AND_CACHED_RESTART=PASS");
 for(i=0;i<2;i++){
  unsigned guard=20000;v_reset();hw.hold_commit=1;hw.late_cancel=(int)i;amend_v(quality,DPD_MSG_PLAN_LOAD_APPLY,1);
  CHECK(submit_v(quality,qn)==DPD_STATUS_HW_TIMEOUT);
  while(!hw.commit&&guard--)v_tick();CHECK(hw.commit==1&&vcontrol.resolving);
  amend_v(stop,DPD_MSG_PLAN_STOP,2);CHECK(submit_v(stop,tn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());
  CHECK(hw.aborts==1&&!(R(STATUS)&LFM_DPD_CTRL_STATUS_RUNNING)&&vcontrol.history[0].status==DPD_STATUS_CONNECTION_ABORTED);
 }
 puts("WAVEFORM_QUALITY_UNKNOWN_COMMIT_STOP_CANCEL_AND_TOO_LATE_DRAIN=PASS");
 v_reset();amend_v(agile,DPD_MSG_PLAN_LOAD_APPLY,1);CHECK(submit_v(agile,an)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());count=pl.counts[WAVEFORM_CMD_GENERATE];amend_v(selector,DPD_MSG_PLAN_SWITCH_PROFILE,2);CHECK(submit_v(selector,sn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());CHECK(pl.counts[WAVEFORM_CMD_GENERATE]==count&&pl.counts[WAVEFORM_CMD_SWITCH]==1);
 puts("WAVEFORM_BARE_SWITCH_NO_LUT_GENERATION=PASS");
 v_reset();amend_v(base,DPD_MSG_PLAN_LOAD,1);CHECK(submit_v(base,bn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());
 {uint8_t header[32],payload[8];nyquist_calls=0;nyquist_fail=1;vcontrol.hal.nyquist=nyquist_test;dpd_put_le32(payload,2);dpd_put_le32(payload+4,1);waveform_protocol_build_header(header,32,DPD_MSG_NYQUIST,0,99,8,dpd_crc32_iso_hdlc(payload,8),0);
  CHECK(waveform_runtime_dispatch(&vcontrol,header,32,payload,8,&vtype,vresponse,&vlength)==DPD_STATUS_HW_REJECTED);CHECK(vcontrol.nyquist_fault&&!vcontrol.sealed&&vcontrol.dirty);
  amend_v(base,DPD_MSG_PLAN_LOAD_APPLY,2);CHECK(submit_v(base,bn)==DPD_STATUS_HW_REJECTED);
  amend_v(stop,DPD_MSG_PLAN_STOP,3);CHECK(submit_v(stop,tn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v()&&vcontrol.nyquist_fault);
  nyquist_fail=0;CHECK(!waveform_runtime_dispatch(&vcontrol,header,32,payload,8,&vtype,vresponse,&vlength)&&!vcontrol.nyquist_fault&&nyquist_calls==2);
  amend_v(base,DPD_MSG_PLAN_START,4);CHECK(submit_v(base,bn)==DPD_STATUS_NOT_SEALED);
  amend_v(base,DPD_MSG_PLAN_LOAD_APPLY,5);CHECK(submit_v(base,bn)==DPD_STATUS_HW_TIMEOUT);CHECK(!finish_v());
 }
 puts("WAVEFORM_NYQUIST_PARTIAL_FAILURE_STOP_RETRY_RELOAD=PASS");
 free(quality);free(base);free(agile);free(selector);free(stop);printf("WAVEFORM_PS_HAL_PASS checks=%u hardware=NOT_RUN\n",checks);return 0;
}
#ifndef WAVEFORM_MODEL_ONLY
int main(int argc,char **argv){return waveform_hw_access_suite(argc,argv);}
#endif
