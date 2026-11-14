#include "boot_epoch.h"
dpd_status_t boot_epoch_consume(correction_controller_read32_fn read,
 correction_controller_write32_fn write,void *context,uint32_t expected_build,uint32_t *epoch)
{
 uint8_t image[20];uint32_t i,v,check;
 if(!epoch||!read||!write||!expected_build)return DPD_STATUS_EPOCH_MISMATCH;
 *epoch=0;
 for(i=0;i<5;i++){if(read(context,WAVEFORM_BOOT_MAILBOX_ADDRESS+i*4,&v))return DPD_STATUS_EPOCH_MISMATCH;dpd_put_le32(image+i*4,v);}
 if(dpd_get_le32(image)!=WAVEFORM_BOOT_MAILBOX_MAGIC||!dpd_get_le32(image+4)||dpd_get_le32(image+8)!=expected_build||dpd_get_le32(image+12)||dpd_crc32_iso_hdlc(image,16)!=dpd_get_le32(image+16))return DPD_STATUS_EPOCH_MISMATCH;
 /* Consume BEFORE exposing the epoch. A failed write/readback stays closed. */
 if(write(context,WAVEFORM_BOOT_MAILBOX_ADDRESS,0)||read(context,WAVEFORM_BOOT_MAILBOX_ADDRESS,&check)||check)return DPD_STATUS_EPOCH_MISMATCH;
 *epoch=dpd_get_le32(image+4);return DPD_STATUS_OK;
}
