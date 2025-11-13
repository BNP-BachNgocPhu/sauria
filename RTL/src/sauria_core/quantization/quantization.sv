`timescale 1ns/1ps

module quantization #(
    parameter int SRAMC_W = 128,                           
    parameter int ADRC_W = 11,                             
    parameter int SRAMC_N = 8                             
    //parameter logic [63:0] M_Q32_32 = 64'sd256,           
    //parameter logic [15:0] Z_DEF    = 16'sd128             
    //parameter logic [63:0] M_Q32_32 = 64'sd1825361,
    //parameter logic [15:0] Z_DEF = 16'sd0
)(

    input  logic               i_clk,
    input  logic               i_rstn,
    input  logic [63:0]        M_Q32_32,
    input  logic [15:0]        Z_DEF,

    input  logic [SRAMC_W-1:0] i_data_q,          
    input  logic [ADRC_W-1:0]  i_addr_q,          
    input  logic [0:SRAMC_N-1] i_wmask_q,          
    input  logic               i_wren_q,           
    input  logic               i_rden_q,           


    output logic [SRAMC_W-1:0] o_wdata_q,           
    output logic [ADRC_W-1:0]  o_addr_q,           
    output logic [0:SRAMC_N-1] o_wmask_q,          
    output logic               o_wren_q,           
    output logic               o_rden_q            
);
    //=========================================================================
    // 4-LANE PARALLEL QUANTIZATION
    //=========================================================================

    // Split 128-bit input into 4×32-bit lanes
    wire signed [31:0] in0 = i_data_q[31:0];
    wire signed [31:0] in1 = i_data_q[63:32];
    wire signed [31:0] in2 = i_data_q[95:64];
    wire signed [31:0] in3 = i_data_q[127:96];

    // Quantize 4 lanes in parallel
    wire [7:0] q0,q1,q2,q3;

    quantization_core core_0 (.clk(i_clk), .rstn(i_rstn), .M_Q32_32(M_Q32_32), .Z_DEF(Z_DEF), .in_i(in0), .q_o(q0));
    quantization_core core_1 (.clk(i_clk), .rstn(i_rstn), .M_Q32_32(M_Q32_32), .Z_DEF(Z_DEF), .in_i(in1), .q_o(q1));
    quantization_core core_2 (.clk(i_clk), .rstn(i_rstn), .M_Q32_32(M_Q32_32), .Z_DEF(Z_DEF), .in_i(in2), .q_o(q2));
    quantization_core core_3 (.clk(i_clk), .rstn(i_rstn), .M_Q32_32(M_Q32_32), .Z_DEF(Z_DEF), .in_i(in3), .q_o(q3));
    
    // Combine quantized outputs (replicated pattern)
    logic [SRAMC_W-1:0] combined_output;
    always_comb begin
        combined_output = {q3, q2, q1, q0, q3, q2, q1, q0, q3, q2, q1, q0, q3, q2, q1, q0};
    end

    //=========================================================================
    // CONTROL SIGNAL DELAY LINE (6-Clock Synchronization)
    //=========================================================================
    
    // Delay control signals to match quantization pipeline latency
    logic [ADRC_W-1:0]  addr_delay [0:5];
    logic [0:SRAMC_N-1] mask_delay [0:5];
    logic               wren_delay [0:5];
    logic               rden_delay [0:5];   
     
    always_ff @(posedge i_clk or negedge i_rstn) begin
        if (!i_rstn) begin
            for (int i = 0; i < 6; i++) begin
                addr_delay[i] <= '0;
                mask_delay[i] <= '0;
                wren_delay[i] <= 1'b0;
                rden_delay[i] <= 1'b0; 
            end
        end else begin
            // 6-stage shift register
            addr_delay[0] <= i_addr_q;
            mask_delay[0] <= i_wmask_q;
            wren_delay[0] <= i_wren_q;
            rden_delay[0] <= i_rden_q; 
            
            for (int i = 1; i < 6; i++) begin
                addr_delay[i] <= addr_delay[i-1];
                mask_delay[i] <= mask_delay[i-1];
                wren_delay[i] <= wren_delay[i-1];
                rden_delay[i] <= rden_delay[i-1];
            end
        end
    end
     
    // Use delayed signals for AMD logic
    logic [ADRC_W-1:0]  delayed_addr;
    logic [0:SRAMC_N-1] delayed_mask;
    logic               delayed_wren;
    logic               delayed_rden;

    assign delayed_addr = addr_delay[5];
    assign delayed_mask = mask_delay[5];
    assign delayed_wren = wren_delay[5];
    assign delayed_rden = rden_delay[5];

    logic [ADRC_W-1:0]  addr_temp;
    logic [1:0]         addr_mod4;
    logic [0:SRAMC_N-1] mask_new;
    
    always_comb begin
        // Address adjustment: divide by 4
        addr_temp = delayed_addr >> 2;  // Divide by 4 
        addr_mod4 = delayed_addr[1:0];  // Address mod 4
        
        // Mask adjustment based on address mod 4
        if (delayed_mask == 8'hFF) begin
            case (addr_mod4)
                2'b00: mask_new = 8'b11000000;  
                2'b01: mask_new = 8'b00110000; 
                2'b10: mask_new = 8'b00001100;  
                2'b11: mask_new = 8'b00000011;  
                default: mask_new = 8'b00000000;
            endcase
        end else begin
            mask_new = delayed_mask;  
        end
    end

    // Output assignments
    assign o_wdata_q = combined_output;
    assign o_addr_q  = addr_temp;
    assign o_wmask_q = mask_new;
    assign o_wren_q  = delayed_wren;
    assign o_rden_q  = delayed_rden;

endmodule
