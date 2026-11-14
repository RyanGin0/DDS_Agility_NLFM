/* The existing independent mailbox model is reused unchanged. Override only
 * the ABI read and reject every removed legacy MMIO access at the boundary. */
#ifndef WAVEFORM_LAB_TEST_MODEL_H
#define WAVEFORM_LAB_TEST_MODEL_H
static uint32_t lab_test_version=WAVEFORM_COMPACT_ABI_VERSION,lab_begin_flags,lab_seal_flags;
static unsigned lab_removed_reads,lab_removed_writes;
static int lab_bus_read(void *context,uintptr_t addr,uint32_t *value)
{
 if(addr==VBASE+WAVEFORM_REG_VERSION){*value=lab_test_version;return 0;}
 if(addr<VBASE||addr>=VBASE+0x300){lab_removed_reads++;return 1;}
 return bus_read(context,addr,value);
}
static int lab_bus_write(void *context,uintptr_t addr,uint32_t value)
{
 if(addr<VBASE||addr>=VBASE+0x300){lab_removed_writes++;return 1;}
 if(addr==VBASE+WAVEFORM_REG_COMMAND&&value==WAVEFORM_CMD_BEGIN)lab_begin_flags=pl.args[4];
 if(addr==VBASE+WAVEFORM_REG_COMMAND&&value==WAVEFORM_CMD_SEAL)lab_seal_flags=pl.args[4];
 return bus_write(context,addr,value);
}
static void lab_reset(void)
{
 waveform_hal_t callbacks;unsigned guard=100;reset();memset(&pl,0,sizeof(pl));pl.online=1;pl.snapshot[18]=1;pl.snapshot[33]=~0U;
 lab_removed_reads=lab_removed_writes=lab_begin_flags=lab_seal_flags=0;lab_test_version=WAVEFORM_COMPACT_ABI_VERSION;
 CHECK(!waveform_hw_access_init(&hal_context,VBASE,NULL,0,0,lab_bus_read,lab_bus_write,NULL,bus_clock));callbacks=waveform_hw_access_callbacks(&hal_context);
 CHECK(waveform_runtime_init(&vcontrol,1,&callbacks)==DPD_STATUS_HW_TIMEOUT);while(!vcontrol.ready&&guard--)v_tick();CHECK(vcontrol.ready&&!lab_removed_reads&&!lab_removed_writes);
}
#endif
