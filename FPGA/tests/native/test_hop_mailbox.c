#include "waveform_hw_access.h"
#include <stdio.h>
#include <string.h>
#define CHECK(x) do {if(!(x)){fprintf(stderr,"CW_HAL_FAIL line=%d\n",__LINE__);return 1;}}while(0)
#define BASE ((uintptr_t)0x100000U)
typedef struct {uint32_t ms,cap,args[32],reply[64],writes,busy;int forever,write_uncertain;} model_t;
static int read32(void *v,uintptr_t address,uint32_t *value){
 model_t *m=v;uint32_t off=(uint32_t)(address-BASE);
 if(off==WAVEFORM_REG_ID)*value=WAVEFORM_ABI_ID;
 else if(off==WAVEFORM_REG_VERSION)*value=WAVEFORM_COMPACT_ABI_VERSION;
 else if(off==0x14)*value=m->cap;
 else if(off==WAVEFORM_REG_BUSY){*value=WAVEFORM_SESSION_READY|((m->forever || m->busy)?WAVEFORM_BUSY_COMMAND:0);if(m->busy)m->busy--;}
 else if(off==WAVEFORM_REG_RESULT)*value=0;
 else if(off>=WAVEFORM_REG_RESPONSE && off<WAVEFORM_REG_RESPONSE+256)*value=m->reply[(off-WAVEFORM_REG_RESPONSE)/4];
 else return 1;
 return 0;
}
static int write32(void *v,uintptr_t address,uint32_t value){
 model_t *m=v;uint32_t off=(uint32_t)(address-BASE);
 if(off>=WAVEFORM_REG_ARGS && off<WAVEFORM_REG_ARGS+128){m->args[(off-WAVEFORM_REG_ARGS)/4]=value;return 0;}
 if(off!=WAVEFORM_REG_COMMAND)return 1;
 m->writes++;m->busy=2;return m->write_uncertain?1:0;
}
static uint32_t now_ms(void *v){return ((model_t*)v)->ms++;}
int main(void){
 model_t m={0};waveform_hw_access_context_t h;waveform_hal_t api;uint32_t command[32]={0},response[64];
 m.cap=0x43575132U;m.reply[0]=3;m.reply[4]=1;m.reply[7]=7;m.reply[15]=7;m.reply[16]=7;
 m.reply[13]=100;m.reply[17]=1;m.reply[32]=3;m.reply[40]=m.cap;
 CHECK(waveform_hw_access_init(&h,BASE,NULL,0,0,read32,write32,&m,now_ms)==DPD_STATUS_OK);api=waveform_hw_access_callbacks(&h);CHECK(api.cw_command!=NULL);
 command[0]=32;command[1]=256;command[2]=256;command[4]=1;
 CHECK(api.cw_command(&h,command,response)==DPD_STATUS_OK);
 CHECK(m.writes==1 && m.args[0]==256 && m.args[31]==0 && response[40]==m.cap);
 CHECK(h.have_snapshot && h.snapshot.running && h.snapshot.mode==3 && h.timing.valid);
 command[2]=257;CHECK(api.cw_command(&h,command,response)==DPD_STATUS_BAD_CHANNEL_RANGE && m.writes==1);
 command[2]=256;command[1]=0;command[3]=1;command[4]=0;CHECK(api.cw_command(&h,command,response)==DPD_STATUS_BAD_CHANNEL_RANGE && m.writes==1);
 command[0]=34;command[1]=256;CHECK(api.cw_command(&h,command,response)==DPD_STATUS_BAD_CHANNEL_RANGE && m.writes==1);
 memset(command,0,sizeof(command));command[0]=2;command[1]=2;command[2]=2;command[4]=3;command[5]=16;
 CHECK(api.cw_command(&h,command,response)==DPD_STATUS_OK && m.writes==2);
 command[3]=1;CHECK(api.cw_command(&h,command,response)==DPD_STATUS_BAD_PLAN_SCHEMA && m.writes==2);command[3]=0;
 m.cap=0;CHECK(api.cw_command(&h,command,response)==DPD_STATUS_UNSUPPORTED_MODE && m.writes==2);m.cap=0x43575132U;
 m.forever=1;CHECK(api.cw_command(&h,command,response)==DPD_STATUS_HW_TIMEOUT && m.writes==2);m.forever=0;
 m.write_uncertain=1;CHECK(api.cw_command(&h,command,response)==DPD_STATUS_HW_TIMEOUT && m.writes==3);
 puts("CW_HAL_PASS args=1 snapshot=1 compensation_disable=1 invalid_prelude=1 old_capability=1 timeout=1 no_resend=1");return 0;
}
