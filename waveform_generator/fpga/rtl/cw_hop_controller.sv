`timescale 1ns/1ps
`default_nettype none
// CWQ2: a synchronous parameter table shared by sequence and random hopping.
// START arms silently; only accepted physical edges consume prepared targets.
module cw_hop_controller #(parameter integer SEQUENCE_DEPTH=256, POINT_DEPTH=256, DRAIN_CYCLES=48)(
 input wire clk,resetn,stop,fault_in,trigger_edge,output_ack,
 input wire cmd_valid,input wire [1023:0] command,
 output reg cmd_done,output reg [31:0] cmd_status,
 output reg sealed,running,ready,valid,first,fault,
 output reg path,output reg [15:0] gain,
 output wire [511:0] phases,
 output reg [31:0] word_index,accepted,rejected,event_id,
 output reg [7:0] sequence_index,output reg [7:0] point_index,
 output reg [63:0] trigger_cycle,output reg [63:0] cycles,
 output reg random_mode,has_current,
 output reg [8:0] point_count,sequence_length,
 output reg [31:0] random_seed,rng_state
);
 localparam PREP_IDLE=0,PREP_SELECT=1,PREP_RANDOM=2,PREP_FETCH=3,PREP_LOAD=4,PREP_SEED=5,PREP_READY=6;
 reg [2:0] prep_state;
 (* ram_style="block" *) reg [136:0] points[0:POINT_DEPTH-1];
 reg [136:0] point_read;
 reg [POINT_DEPTH-1:0] point_written;
 reg [7:0] codes[0:SEQUENCE_DEPTH-1];
 reg [SEQUENCE_DEPTH-1:0] code_written;
 reg [8:0] points_loaded,codes_loaded;
 reg [7:0] next_index,next_point;
 reg [59:0] prepared_step,seed;
 reg [59:0] prepared_phase[0:15],phase_lane[0:15];
 reg [59:0] active_word_step;
 reg [15:0] prepared_gain;
 reg prepared_path,await_output;
 reg [4:0] seed_lane;
 reg [5:0] drain;
 reg [31:0] rng_work,prepared_rng;
 reg [9:0] rng_attempts;
 wire accept_edge=trigger_edge && running && ready && !await_output && !fault && !fault_in && drain==0 && !stop && !cmd_valid;
 wire point_write_ok=cmd_valid && command[31:0]==33 && !running && !sealed &&
  command[63:32]<point_count && command[95:64]<=1 && command[159:156]==0 &&
  command[223:220]==0 && command[255:224]<=65535 && (command[127:96]!=0 || command[159:128]!=0);
 // No reset of sample memories: retain synchronous RAM inference.
 always @(posedge clk)begin
  if(resetn && !stop && !fault_in && point_write_ok)
   points[command[39:32]]<={command[64],command[239:224],command[219:160],command[155:96]};
  if(prep_state==PREP_FETCH)point_read<=points[next_point];
 end
 function automatic [31:0] xorshift(input [31:0] x);
  reg [31:0] a,b;begin a=x^(x<<13);b=a^(a>>17);xorshift=b^(b<<5);end
 endfunction
 wire [31:0] rng_next=xorshift(rng_work);
 wire [8:0] random_limit=point_count-(has_current?9'd1:9'd0);
 reg [7:0] random_mask;
 always @*begin
  if(random_limit>128)random_mask=255;
  else if(random_limit>64)random_mask=127;
  else if(random_limit>32)random_mask=63;
  else if(random_limit>16)random_mask=31;
  else if(random_limit>8)random_mask=15;
  else if(random_limit>4)random_mask=7;
  else if(random_limit>2)random_mask=3;
  else if(random_limit>1)random_mask=1;
  else random_mask=0;
 end
 wire [7:0] candidate=rng_next[31:24]&random_mask;
 generate for(genvar l=0;l<16;l=l+1)begin:g_phase
  wire [59:0] rounded=phase_lane[l]+60'h000000008000000;
  assign phases[l*32+:32]=rounded[59:28];
 end endgenerate
 integer i;
 always @(posedge clk)begin
  cmd_done<=0;first<=0;cycles<=cycles+1;
  if(!resetn)begin
   cmd_done<=0;cmd_status<=0;sealed<=0;running<=0;ready<=0;valid<=0;first<=0;fault<=0;
   path<=0;gain<=0;point_written<=0;code_written<=0;sequence_length<=0;point_count<=0;
   points_loaded<=0;codes_loaded<=0;random_mode<=0;has_current<=0;random_seed<=1;rng_state<=1;
   rng_work<=1;prepared_rng<=1;rng_attempts<=0;
   prep_state<=PREP_IDLE;await_output<=0;drain<=0;seed_lane<=0;
   next_index<=0;next_point<=0;sequence_index<=0;point_index<=0;
   word_index<=0;accepted<=0;rejected<=0;event_id<=0;cycles<=0;trigger_cycle<=0;
  end else if(stop || fault_in)begin
   running<=0;ready<=0;valid<=0;has_current<=0;await_output<=0;prep_state<=PREP_IDLE;drain<=0;
   if(fault_in)begin fault<=1;sealed<=0;end
  end else begin
   if(output_ack)await_output<=0;
   if(valid)begin
    word_index<=word_index+1;
    for(i=0;i<16;i=i+1)phase_lane[i]<=phase_lane[i]+active_word_step;
   end
   if(drain!=0)begin
    drain<=drain-1;
    if(drain==1)begin valid<=1;first<=1;word_index<=0;end
   end
   case(prep_state)
    PREP_SELECT:begin next_point<=codes[next_index];prep_state<=PREP_FETCH;end
    PREP_RANDOM:begin
     rng_work<=rng_next;
     if({1'b0,candidate}<random_limit)begin
      next_point<=has_current && candidate>=point_index?candidate+8'd1:candidate;
      prepared_rng<=rng_next;prep_state<=PREP_FETCH;
     end else if(rng_attempts==1023)begin
      fault<=1;sealed<=0;running<=0;valid<=0;ready<=0;has_current<=0;drain<=0;prep_state<=PREP_IDLE;
     end else rng_attempts<=rng_attempts+1;
    end
    PREP_FETCH:prep_state<=PREP_LOAD;
    PREP_LOAD:begin
     prepared_step<=point_read[59:0];seed<=point_read[119:60];
     prepared_gain<=point_read[135:120];prepared_path<=point_read[136];
     seed_lane<=0;prep_state<=PREP_SEED;
    end
    PREP_SEED:begin
     prepared_phase[seed_lane[3:0]]<=seed;seed<=seed+prepared_step;
     if(seed_lane==15)begin ready<=1;prep_state<=PREP_READY;end
     else seed_lane<=seed_lane+1;
    end
    default:begin end
   endcase
   if(trigger_edge)begin
    if(accept_edge)begin accepted<=accepted+1;trigger_cycle<=cycles;end
    else rejected<=rejected+1;
   end
   if(accept_edge)begin
    valid<=0;ready<=0;drain<=DRAIN_CYCLES;has_current<=1;
    sequence_index<=next_index;point_index<=next_point;
    path<=prepared_path;gain<=prepared_gain;active_word_step<=prepared_step<<4;
    for(i=0;i<16;i=i+1)phase_lane[i]<=prepared_phase[i];
    event_id<=event_id+1;word_index<=0;await_output<=1;
    next_index<=({1'b0,next_index}+1>=sequence_length)?0:next_index+1;
    if(random_mode)begin rng_state<=prepared_rng;rng_work<=prepared_rng;rng_attempts<=0;prep_state<=PREP_RANDOM;end
    else prep_state<=PREP_SELECT;
   end
   if(cmd_valid)begin
    cmd_done<=1;cmd_status<=0;
    case(command[31:0])
     // BEGIN: sequence_length, point_count, mode(0=sequence,1=random), seed.
     32:if(running || command[95:64]<1 || command[95:64]>POINT_DEPTH || command[127:96]>1 ||
           (command[127:96]==0 && (command[63:32]<1 || command[63:32]>SEQUENCE_DEPTH)) ||
           (command[127:96]==1 && (command[95:64]<2 || command[63:32]!=0 || command[159:128]==0)))cmd_status<=40;
        else begin
         sequence_length<=command[40:32];point_count<=command[72:64];random_mode<=command[96];
         random_seed<=command[159:128];rng_state<=command[159:128];
         point_written<=0;code_written<=0;points_loaded<=0;codes_loaded<=0;sealed<=0;fault<=0;
         ready<=0;valid<=0;has_current<=0;prep_state<=PREP_IDLE;event_id<=0;accepted<=0;rejected<=0;trigger_cycle<=0;
        end
     33:if(!point_write_ok)cmd_status<=40;
        else begin
         if(!point_written[command[39:32]])points_loaded<=points_loaded+1;
         point_written[command[39:32]]<=1;
        end
     34:if(running || sealed || random_mode || command[63:32]>=sequence_length || command[95:64]>=point_count)cmd_status<=40;
        else begin
         codes[command[39:32]]<=command[71:64];
         if(!code_written[command[39:32]])codes_loaded<=codes_loaded+1;
         code_written[command[39:32]]<=1;
        end
     35:if(running || point_count==0 || points_loaded!=point_count || (!random_mode && codes_loaded!=sequence_length))cmd_status<=43;else sealed<=1;
     36:if(!sealed || fault || running)cmd_status<=43;
        else begin
         next_index<=0;running<=1;ready<=0;valid<=0;has_current<=0;await_output<=0;drain<=0;
         rng_state<=random_seed;rng_work<=random_seed;rng_attempts<=0;
         prep_state<=random_mode?PREP_RANDOM:PREP_SELECT;
        end
     37:begin running<=0;valid<=0;ready<=0;has_current<=0;await_output<=0;prep_state<=PREP_IDLE;drain<=0;end
     default:cmd_status<=3;
    endcase
   end
  end
 end
endmodule
`default_nettype wire
