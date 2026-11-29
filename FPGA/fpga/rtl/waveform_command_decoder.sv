`timescale 1ns/1ps
`default_nettype none
// LAB cold controller: compact descriptor readback for every segment; only the
// first three segments are expanded into startup caches before START.
module waveform_command_decoder (
 input wire clk,resetn,session_ready,launch,
 input wire [31:0] opcode,input wire [1023:0] arguments,
 output wire busy,output reg [31:0] result,output reg [2047:0] response,
 output reg wave_send=1'b0,output reg [1023:0] wave_command,
 input wire wave_received,wave_reply_valid,input wire [2047:0] wave_reply,
 output reg wave_reply_ack,output reg base_fault
);
 localparam IDLE=0,CRC=1,SEND=2,WAIT_REPLY=3,EXPAND=4,EXPAND_REPLY=5,SYNTH_SEG=6,
            COMPACT_SEND=7,COMPACT_REPLY=8;
 reg [3:0] state;
 reg [31:0] original_op,generation,mode,compensation,schema;
 reg [1023:0] args;
 reg [831:0] profiles[0:1];
 reg [31:0] table_crc[0:1],covered[0:1],uploaded[0:1];
 reg [1:0] present,generated;
 reg [2:0] current_profile;
 reg sealed;
 reg [31:0] crc_acc,entry_crc;
 reg [7:0] crc_index,crc_length;
 reg [4:0] lane;
 reg [31:0] seg_index,seg_length;
 reg [63:0] pp,pd1,pd2,pd3,wpd1,wpd2,wpd3,wpinc;
 reg signed [63:0] aa,ad1,ad2,ad3,wad1,wad2,wad3,wainc;
 reg synthetic;
 assign busy=state!=IDLE;
 function automatic [31:0] crc_byte(input [31:0] c0,input [7:0] b);
  reg [31:0] c;begin c=c0^{24'b0,b};
   for(integer k=0;k<8;k=k+1)c=c[0]?(c>>1)^32'hedb88320:c>>1;
   crc_byte=c;end
 endfunction
 wire [31:0] next_crc=crc_byte(crc_acc,args[crc_index*8+:8]);
 task automatic finish(input [31:0] code);
  begin result<=code;response[31*32+:32]<=code;state<=IDLE;end
 endtask
 task automatic forward(input [31:0] code,input [991:0] payload);
  begin wave_command<={payload,code};state<=SEND;end
 endtask
 task automatic expand_init(input [31:0] ix,input [31:0] len,
  input [63:0] p,input [63:0] d1,input [63:0] d2,input [63:0] d3,
  input signed [63:0] a,input signed [63:0] a1,input signed [63:0] a2,input signed [63:0] a3);
  begin
   seg_index<=ix;seg_length<=len;lane<=0;
   pp<=p;pd1<=d1;pd2<=d2;pd3<=d3;
   wpd1<=16*d1+120*d2+560*d3;wpd2<=256*d2+3840*d3;wpd3<=4096*d3;
   wpinc<=16*d2+120*d3;
   aa<=a;ad1<=a1;ad2<=a2;ad3<=a3;
   wad1<=16*a1+120*a2+560*a3;wad2<=256*a2+3840*a3;wad3<=4096*a3;
   wainc<=16*a2+120*a3;
   state<=COMPACT_SEND;
  end
 endtask
 task automatic complete_segment;
  begin
   covered[current_profile]<=covered[current_profile]+seg_length;uploaded[current_profile]<=uploaded[current_profile]+1;
   if(synthetic)begin generated[current_profile]<=1;response[31:0]<=table_crc[current_profile];response[63:32]<=seg_length;finish(0);end
   else begin table_crc[current_profile]<=table_crc[current_profile]^entry_crc;response[31:0]<=entry_crc;finish(0);end
  end
 endtask
 always @(posedge clk)begin
  if(!resetn || !session_ready)begin
   state<=IDLE;result<=0;response<=0;base_fault<=0;
   wave_send<=wave_send && !wave_received;wave_reply_ack<=0;
   if(!wave_send || wave_received)wave_command<=0;
   args<=0;original_op<=0;generation<=0;mode<=0;compensation<=0;schema<=2;
   present<=0;generated<=0;sealed<=0;current_profile<=0;
   crc_acc<=0;entry_crc<=0;crc_index<=0;crc_length<=0;lane<=0;seg_index<=0;seg_length<=0;synthetic<=0;
   pp<=0;pd1<=0;pd2<=0;pd3<=0;wpd1<=0;wpd2<=0;wpd3<=0;wpinc<=0;
   aa<=0;ad1<=0;ad2<=0;ad3<=0;wad1<=0;wad2<=0;wad3<=0;wainc<=0;
   for(integer i=0;i<2;i=i+1)begin profiles[i]<=0;table_crc[i]<=0;covered[i]<=0;uploaded[i]<=0;end
  end else begin
   if(wave_received)wave_send<=0;
   if(!wave_reply_valid)wave_reply_ack<=0;
   case(state)
    IDLE:if(launch)begin
     args<=arguments;original_op<=opcode;result<=0;response<=0;synthetic<=0;
     case(opcode)
      1,9,10,12,26,32,33,34,35,36,37:forward(opcode,arguments[991:0]);
      8,14,15:finish(3); // Retired waveform-group selectors.
      16:if(arguments[31:0]>1 || arguments[63:32]>65535 || arguments[95:64]==0 || arguments[95:64]>29)finish(40);
       else begin
        wave_command<=0;wave_command[31:0]<=16;
        wave_command[32+:32]<={10'b0,arguments[68:64],arguments[0],arguments[47:32]};
        wave_command[64+:928]<=arguments[96+:928];state<=SEND;
       end
      2:if(arguments[31:0]==0 || arguments[63:32]>1 || arguments[95:64]>1 ||
             (arguments[63:32]!=0 && arguments[95:64]!=0 && !arguments[133]) ||
             (arguments[133] && (arguments[63:32]!=1 || arguments[191:160]>256)) ||
             arguments[127:96]!=3 || (arguments[159:128]&32'h10)==0)finish(49);
        else forward(opcode,arguments[991:0]);
      3,4:if(generation==0)finish(41);
        else if(sealed || (opcode==4 && generated[current_profile]))finish(43);
        else begin crc_acc<=32'hffffffff;crc_index<=0;
         crc_length<=opcode==3?100:(schema==3?84:52);state<=CRC;end
      5:if(sealed || arguments[31:0]>1 || !present[arguments[2:0]])finish(43);
       else begin current_profile<=arguments[2:0];state<=SYNTH_SEG;end
      11:if(arguments[31:0]>1 || !generated[arguments[2:0]])finish(54);
       else begin response[31:0]<=table_crc[arguments[2:0]];response[63:32]<=profiles[arguments[2:0]][127:96];finish(0);end
      6:if(arguments[31:0]!=generation || arguments[63:32]!=mode ||
          arguments[95:64]!=compensation || present==0 || generated!=present)finish(43);
        else forward(opcode,arguments[991:0]);
      7:if(!sealed || arguments[95:64]!=generation)finish(43);
        else forward(opcode,arguments[991:0]);
      default:finish(3);
     endcase
    end
    CRC:begin
     crc_acc<=next_crc;
     if(crc_index==crc_length-1)begin
      entry_crc<=next_crc^32'hffffffff;
      if((next_crc^32'hffffffff)!=(original_op==3?args[831:800]:(schema==3?args[703:672]:args[447:416])))begin base_fault<=1;finish(54);end
      else if(original_op==3)begin
       if(args[26*32+:32]>1 || args[127:96]==0 || args[127:96]>200000 ||
          args[63:32]>1 || args[735:704]>2048 || args[95:64]>3 ||
          args[767:736]>65535 || args[799:768]>65535)begin base_fault<=1;finish(54);end
       else begin
        current_profile<=args[26*32+:3];profiles[args[26*32+:3]]<=args[831:0];
        present[args[26*32+:3]]<=1;generated[args[26*32+:3]]<=0;
        table_crc[args[26*32+:3]]<=next_crc^32'hffffffff;
        covered[args[26*32+:3]]<=0;uploaded[args[26*32+:3]]<=0;
        wave_command<=0;wave_command[31:0]<=3;
        wave_command[1*32+:32]<=args[26*32+:32];wave_command[2*32+:32]<=args[31:0];
        wave_command[3*32+:32]<=args[127:96];wave_command[4*32+:32]<=args[63:32];
        wave_command[5*32+:32]<=args[735:704];wave_command[6*32+:32]<=args[607:576];
        wave_command[7*32+:32]<=args[639:608];wave_command[8*32+:32]<=args[671:640];
        wave_command[9*32+:32]<=args[767:736];wave_command[10*32+:32]<=args[799:768];
        state<=SEND;
       end
      end else begin
       if(!present[current_profile] || uploaded[current_profile]>=profiles[current_profile][735:704] ||
          args[31:0]!=uploaded[current_profile] || args[63:32]!=covered[current_profile] ||
          args[95:64]==0 || covered[current_profile]+{1'b0,args[95:64]}>profiles[current_profile][127:96] ||
          (schema==3 && (args[639:608]!=0 || args[671:640]!=0 || args[159:156]!=0)) ||
          (mode!=0 && (args[479:416]!=0 || args[543:480]!=0 || args[607:544]!=0)))begin base_fault<=1;finish(54);end
       else if(schema==3)expand_init(args[31:0],args[95:64],args[159:96],args[223:160],args[287:224],args[351:288],
              args[415:352],args[479:416],args[543:480],args[607:544]);
       else expand_init(args[31:0],args[95:64],args[159:96]+{4'b0,profiles[current_profile][783:768],44'b0},
              args[223:160],args[287:224],args[351:288],
              profiles[current_profile][767:736]==65535?64'h1000000000000000:{4'b0,profiles[current_profile][751:736],44'b0},0,0,0);
      end
     end else crc_index<=crc_index+1;
    end
    SYNTH_SEG:begin
     if(mode==0 && schema==2)begin generated[current_profile]<=1;
      response[31:0]<=table_crc[current_profile];response[63:32]<=profiles[current_profile][127:96];finish(0);end
     else if(profiles[current_profile][735:704]!=0)begin
      if(uploaded[current_profile]!=profiles[current_profile][735:704] || covered[current_profile]!=profiles[current_profile][127:96])begin base_fault<=1;finish(54);end
      else begin generated[current_profile]<=1;response[31:0]<=table_crc[current_profile];response[63:32]<=covered[current_profile];finish(0);end
     end else begin
      synthetic<=1;
      if(profiles[current_profile][95:64]<=1)
       expand_init(0,profiles[current_profile][127:96],{4'b0,profiles[current_profile][783:768],44'b0},
        {profiles[current_profile][159:128],28'b0}+{{20{profiles[current_profile][191]}},profiles[current_profile][191:160],12'b0},
        {{19{profiles[current_profile][191]}},profiles[current_profile][191:160],13'b0},0,
        profiles[current_profile][767:736]==65535?64'h1000000000000000:{4'b0,profiles[current_profile][751:736],44'b0},0,0,0);
      else expand_init(0,profiles[current_profile][127:96],profiles[current_profile][255:192]+{4'b0,profiles[current_profile][783:768],44'b0},
       profiles[current_profile][319:256],profiles[current_profile][383:320],profiles[current_profile][447:384],
       profiles[current_profile][767:736]==65535?64'h1000000000000000:{4'b0,profiles[current_profile][751:736],44'b0},0,0,0);
     end
    end
    COMPACT_SEND:if(!wave_received && !wave_send)begin
     wave_command<=0;wave_command[31:0]<=25;
     wave_command[1*32+:32]<={18'b0,seg_index[10:9],current_profile,seg_index[8:0]};
     wave_command[2*32+:32]<=seg_length;
     wave_command[3*32+:512]<={ad3,ad2,ad1,aa,pd3,pd2,pd1,pp};
     wave_send<=1;state<=COMPACT_REPLY;
    end
    COMPACT_REPLY:if(wave_reply_valid && !wave_reply_ack)begin
     wave_reply_ack<=1;
     if(wave_reply[31*32+:32]!=0)begin base_fault<=1;response<=wave_reply;finish(wave_reply[31*32+:32]);end
     else if(seg_index<3)state<=EXPAND;
     else complete_segment();
    end
    EXPAND:if(!wave_received && !wave_send)begin
     wave_command<=0;wave_command[31:0]<=17;
     wave_command[1*32+:32]<={18'b0,seg_index[10:9],current_profile,seg_index[8:0]};wave_command[2*32+:32]<=lane;
     wave_command[3*32+:384]<={wad2,wad1,aa,wpd2,wpd1,pp};
     wave_command[15*32+:64]<=wpd3;wave_command[17*32+:64]<=wad3;
     wave_command[19*32+:32]<=seg_length;
     wave_send<=1;state<=EXPAND_REPLY;
    end
    EXPAND_REPLY:if(wave_reply_valid && !wave_reply_ack)begin
     wave_reply_ack<=1;
     if(wave_reply[31*32+:32]!=0)begin base_fault<=1;response<=wave_reply;finish(wave_reply[31*32+:32]);end
     else if(lane==15)begin
      complete_segment();
     end else begin
      lane<=lane+1;pp<=pp+pd1;pd1<=pd1+pd2;pd2<=pd2+pd3;
      wpd1<=wpd1+wpinc;wpinc<=wpinc+(pd3<<4);wpd2<=wpd2+(pd3<<8);
      aa<=aa+ad1;ad1<=ad1+ad2;ad2<=ad2+ad3;
      wad1<=wad1+wainc;wainc<=wainc+(ad3<<4);wad2<=wad2+(ad3<<8);
      state<=EXPAND;
     end
    end
    SEND:if(!wave_received && !wave_send)begin wave_send<=1;state<=WAIT_REPLY;end
    WAIT_REPLY:if(wave_reply_valid && !wave_reply_ack)begin
     wave_reply_ack<=1;response<=wave_reply;
     if(wave_reply[31*32+:32]==0)begin
      if(original_op==2)begin generation<=args[31:0];mode<=args[63:32];compensation<=args[95:64];schema<=args[127:96];
       present<=0;generated<=0;sealed<=0;base_fault<=0;end
      if(original_op==6)sealed<=1;
      if(original_op==10)base_fault<=0;
      if(original_op==3)response[31:0]<=entry_crc;
     end
     finish(wave_reply[31*32+:32]);
    end
    default:finish(23);
   endcase
  end
 end
endmodule
`default_nettype wire
