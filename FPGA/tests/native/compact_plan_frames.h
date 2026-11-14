/* Independent bounded wire fixtures. These test parser/transport contracts,
 * not compiler math or a physical FPGA. CRCs use the production wire format. */
#ifndef WAVEFORM_LAB_TEST_FRAMES_H
#define WAVEFORM_LAB_TEST_FRAMES_H
#include <stdlib.h>
#include <string.h>
#include "waveform_protocol.h"

static void lab_put64(uint8_t *p,uint64_t v)
{dpd_put_le32(p,(uint32_t)v);dpd_put_le32(p+4,(uint32_t)(v>>32));}
static void lab_repair(uint8_t *p,size_t n)
{
 uint32_t i,pc=dpd_get_le32(p+72),sc=dpd_get_le32(p+76),gc=dpd_get_le32(p+80),so=dpd_get_le32(p+88),go=dpd_get_le32(p+92),lo=dpd_get_le32(p+96),lb=dpd_get_le32(p+100);
 for(i=0;i<pc;i++)dpd_put_le32(p+256+i*104+100,dpd_crc32_iso_hdlc(p+256+i*104,100));
 for(i=0;i<sc;i++)dpd_put_le32(p+256+so+i*64+60,dpd_crc32_iso_hdlc(p+256+so+i*64,60));
 for(i=0;i<gc;i++)dpd_put_le32(p+256+go+i*88+84,dpd_crc32_iso_hdlc(p+256+go+i*88,84));
 dpd_put_le32(p+44,dpd_crc32_iso_hdlc(p+256,lo));dpd_put_le32(p+104,lb?dpd_crc32_iso_hdlc(p+256+lo,lb):0);
 dpd_put_le32(p+20,n>256?dpd_crc32_iso_hdlc(p+256,n-256):0);dpd_put_le32(p+24,waveform_protocol_header_crc(p,256));
}
static uint8_t *lab_frame(uint32_t mode,uint32_t pairs,uint32_t segments,uint32_t words,size_t *n)
{
 uint32_t pc=pairs*2,gc=pc*segments,so=pc*104,go=so+pairs*64,lo=go+gc*88,lb=mode?0:8,i,j;uint8_t *p;
 *n=256+lo+lb;p=calloc(1,*n);CHECK(p);
 waveform_protocol_build_header(p,256,DPD_MSG_PLAN_LOAD_APPLY,1,1,lo+lb,0,0);p[5]=1;
 dpd_put_le32(p+32,0x504c4e31U);dpd_put_le32(p+36,3);dpd_put_le32(p+40,0x108);
 dpd_put_le32(p+48,1);dpd_put_le32(p+52,1);dpd_put_le32(p+64,1);dpd_put_le32(p+68,2);
 dpd_put_le32(p+72,pc);dpd_put_le32(p+76,pairs);dpd_put_le32(p+80,gc);dpd_put_le32(p+88,so);dpd_put_le32(p+92,go);dpd_put_le32(p+96,lo);dpd_put_le32(p+100,lb);
 dpd_put_le32(p+148,2500);dpd_put_le32(p+152,16);dpd_put_le32(p+156,16);lab_put64(p+160,6400000000ULL);dpd_put_le32(p+168,400000000);
 dpd_put_le32(p+172,mode);dpd_put_le32(p+176,mode?0:1);dpd_put_le32(p+180,1);dpd_put_le32(p+188,400000);
 dpd_put_le32(p+192,104);dpd_put_le32(p+196,64);dpd_put_le32(p+200,88);dpd_put_le32(p+204,0x17);
 for(i=0;i<pc;i++){
  uint8_t *q=p+256+i*104;uint32_t at=0;dpd_put_le32(q,i);dpd_put_le32(q+4,i&1U);dpd_put_le32(q+8,mode?2:0);dpd_put_le32(q+12,words);dpd_put_le32(q+16,0x04000000U);dpd_put_le32(q+20,512);
  dpd_put_le32(q+84,i*segments);dpd_put_le32(q+88,segments);dpd_put_le32(q+92,65535);
  if(!mode){dpd_put_le32(q+72,i*4);dpd_put_le32(q+76,1);dpd_put_le32(q+80,words);dpd_put_le32(p+256+lo+i*4,0x4321abcdU+i);}
  for(j=0;j<segments;j++){
   uint8_t *s=p+256+go+(i*segments+j)*88;uint32_t sw=words/segments+(j<words%segments);
   dpd_put_le32(s,j);dpd_put_le32(s+4,at);dpd_put_le32(s+8,sw);lab_put64(s+12,((uint64_t)at<<48)&((1ULL<<60)-1));lab_put64(s+20,1ULL<<44);lab_put64(s+44,1ULL<<59);at+=sw;
  }
 }
 for(i=0;i<pairs;i++){
  uint8_t *s=p+256+so+i*64;dpd_put_le32(s,i);dpd_put_le32(s+4,400000);dpd_put_le32(s+8,1);dpd_put_le32(s+12,i*2);dpd_put_le32(s+20,1);dpd_put_le32(s+24,i*2+1);dpd_put_le32(s+32,1);dpd_put_le32(s+36,~0U);dpd_put_le32(s+44,3);dpd_put_le32(s+48,11);dpd_put_le32(s+52,13);dpd_put_le32(s+56,5);
 }
 lab_repair(p,*n);return p;
}
static uint8_t *lab_selector(const uint8_t *source,uint8_t kind,uint32_t operation,uint32_t target)
{
 static const unsigned empty[]={16,20,44,72,76,80,84,88,92,96,100,104};unsigned i;uint8_t *p=malloc(256);CHECK(p);memcpy(p,source,256);p[6]=kind;
 for(i=0;i<sizeof(empty)/sizeof(empty[0]);i++)dpd_put_le32(p+empty[i],0);
 dpd_put_le32(p+12,operation+100);dpd_put_le32(p+48,operation);dpd_put_le32(p+184,target);dpd_put_le32(p+24,waveform_protocol_header_crc(p,256));return p;
}
#endif
