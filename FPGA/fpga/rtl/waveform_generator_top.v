`timescale 1ns / 1ps

module waveform_generator_top(
    FPGA_clk_n_0,
    FPGA_clk_p_0,
    //SYS_C_P,
    //SYS_C_N,
     PL_SYSREF_N,
     PL_SYSREF_P,
    LMK04828_cs_0,
    LMK04828_sclk_0,
    LMK04828_sdata_0,
    LMK04828_sdata_out,
    ps_4io,
    
    trigger0,
    trigger1,
 
    adc1_clk_clk_n,
    adc1_clk_clk_p,
  
    dac0_clk_clk_n,
    dac0_clk_clk_p,

    sysref_in_diff_n,
    sysref_in_diff_p,
    vin0_01_v_n,
    vin0_01_v_p,
    vin0_23_v_n,
    vin0_23_v_p,
    vin1_01_v_n,
    vin1_01_v_p,
    vin1_23_v_n,
    vin1_23_v_p,
    vin2_01_v_n,
    vin2_01_v_p,
    vin2_23_v_n,
    vin2_23_v_p,
    vin3_01_v_n,
    vin3_01_v_p,
    vin3_23_v_n,
    vin3_23_v_p,
    vout00_v_n,
    vout00_v_p,
    vout01_v_n,
    vout01_v_p,
    vout02_v_n,
    vout02_v_p,
    vout03_v_n,
    vout03_v_p,
    vout10_v_n,
    vout10_v_p,
    vout11_v_n,
    vout11_v_p,
    vout12_v_n,
    vout12_v_p,
    vout13_v_n,
    vout13_v_p
    );
    input FPGA_clk_n_0;
    input FPGA_clk_p_0;
    //input SYS_C_P;
    //input SYS_C_N;
    input PL_SYSREF_N;
    input PL_SYSREF_P;
    output LMK04828_cs_0;
    output LMK04828_sclk_0;
    output LMK04828_sdata_0;  
    input  LMK04828_sdata_out;
    //  input PLsysref_in_diff_n_0;
    //  input PLsysref_in_diff_p_0;
    //  output SEL_1204;
    inout[3:0] ps_4io;
    
    inout trigger0;
    inout trigger1;
    
    input adc1_clk_clk_n;
    input adc1_clk_clk_p;
    
    input dac0_clk_clk_n;
    input dac0_clk_clk_p;
    
    input sysref_in_diff_n;
    input sysref_in_diff_p;
    input vin0_01_v_n;
    input vin0_01_v_p;
    input vin0_23_v_n;
    input vin0_23_v_p;
    input vin1_01_v_n;
    input vin1_01_v_p;
    input vin1_23_v_n;
    input vin1_23_v_p;
    input vin2_01_v_n;
    input vin2_01_v_p;
    input vin2_23_v_n;
    input vin2_23_v_p;
    input vin3_01_v_n;
    input vin3_01_v_p;
    input vin3_23_v_n;
    input vin3_23_v_p;
    output vout00_v_n;
    output vout00_v_p;
    output vout01_v_n;
    output vout01_v_p;
    output vout02_v_n;
    output vout02_v_p;
    output vout03_v_n;
    output vout03_v_p;
    output vout10_v_n;
    output vout10_v_p;
    output vout11_v_n;
    output vout11_v_p;
    output vout12_v_n;
    output vout12_v_p;
    output vout13_v_n;
    output vout13_v_p;
    
    wire FPGA_clk_n_0;
    wire FPGA_clk_p_0;
    
    
    wire trigger0;
    wire trigger1;
    
    wire adc1_clk_clk_n;
    wire adc1_clk_clk_p;
    wire dac0_clk_clk_n;
    wire dac0_clk_clk_p;
    wire sysref_in_diff_n;
    wire sysref_in_diff_p;
    wire vin0_01_v_n;
    wire vin0_01_v_p;
    wire vin0_23_v_n;
    wire vin0_23_v_p;
    wire vin1_01_v_n;
    wire vin1_01_v_p;
    wire vin1_23_v_n;
    wire vin1_23_v_p;
    wire vin2_01_v_n;
    wire vin2_01_v_p;
    wire vin2_23_v_n;
    wire vin2_23_v_p;
    wire vin3_01_v_n;
    wire vin3_01_v_p;
    wire vin3_23_v_n;
    wire vin3_23_v_p;
    wire vout00_v_n;
    wire vout00_v_p;
    wire vout01_v_n;
    wire vout01_v_p;
    wire vout02_v_n;
    wire vout02_v_p;
    wire vout03_v_n;
    wire vout03_v_p;
    wire vout10_v_n;
    wire vout10_v_p;
    wire vout11_v_n;
    wire vout11_v_p;
    wire vout12_v_n;
    wire vout12_v_p;
    wire vout13_v_n;
    wire vout13_v_p;

    wire spi1_ss0;
    wire spi1_sclk;
    wire spi1_miso;
    wire spi1_mosi_o;
    
    
    

    
    assign LMK04828_cs_0   = spi1_ss0;
    assign LMK04828_sclk_0  =spi1_sclk;
    assign LMK04828_sdata_0 =spi1_mosi_o;
    assign spi1_miso=LMK04828_sdata_out;//lmk_spi_miso; 
    
     waveform_system_wrapper u_waveform_system
       (.FPGA_clk_n_0(FPGA_clk_n_0),
        .FPGA_clk_p_0(FPGA_clk_p_0),
        .PL_SYSREF_N(PL_SYSREF_N),
        .PL_SYSREF_P(PL_SYSREF_P),
        .SPI0_MOSI_I(spi1_miso),
        .SPI0_MOSI_O(spi1_mosi_o),
        .SPI0_SCLK_I(spi1_sclk),
        .SPI0_SCLK_O(spi1_sclk),
        .SPI0_SS_O(spi1_ss0),
        .ps_4io_tri_io(ps_4io),
        
        .trigger0_tri_io(trigger0),
        .trigger1_tri_io(trigger1),
        
        .adc1_clk_clk_n(adc1_clk_clk_n),
        .adc1_clk_clk_p(adc1_clk_clk_p),
        
        .dac0_clk_clk_n(dac0_clk_clk_n),
        .dac0_clk_clk_p(dac0_clk_clk_p),
     
        .sysref_in_diff_n(sysref_in_diff_n),
        .sysref_in_diff_p(sysref_in_diff_p),
        .vin0_01_v_n(vin0_01_v_n),
        .vin0_01_v_p(vin0_01_v_p),
        .vin0_23_v_n(vin0_23_v_n),
        .vin0_23_v_p(vin0_23_v_p),
        .vin1_01_v_n(vin1_01_v_n),
        .vin1_01_v_p(vin1_01_v_p),
        .vin1_23_v_n(vin1_23_v_n),
        .vin1_23_v_p(vin1_23_v_p),
        .vin2_01_v_n(vin2_01_v_n),
        .vin2_01_v_p(vin2_01_v_p),
        .vin2_23_v_n(vin2_23_v_n),
        .vin2_23_v_p(vin2_23_v_p),
        .vin3_01_v_n(vin3_01_v_n),
        .vin3_01_v_p(vin3_01_v_p),
        .vin3_23_v_n(vin3_23_v_n),
        .vin3_23_v_p(vin3_23_v_p),
        .vout00_v_n(vout00_v_n),
        .vout00_v_p(vout00_v_p),
        .vout01_v_n(vout01_v_n),
        .vout01_v_p(vout01_v_p),
        .vout02_v_n(vout02_v_n),
        .vout02_v_p(vout02_v_p),
        .vout03_v_n(vout03_v_n),
        .vout03_v_p(vout03_v_p),
        .vout10_v_n(vout10_v_n),
        .vout10_v_p(vout10_v_p),
        .vout11_v_n(vout11_v_n),
        .vout11_v_p(vout11_v_p),
        .vout12_v_n(vout12_v_n),
        .vout12_v_p(vout12_v_p),
        .vout13_v_n(vout13_v_n),
        .vout13_v_p(vout13_v_p));
endmodule

