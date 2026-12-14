`timescale 1ns / 1ps
module l1_cache_direct_mapped #(
    parameter ADDR_WIDTH = 32,
    parameter LINE_SIZE  = 128,
    parameter SETS       = 64
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire                     req_valid,
    input  wire                     req_we,
    input  wire                     req_is_mem_fill,
    input  wire [3:0]               req_wmask,
    input  wire [ADDR_WIDTH-1:0]    req_addr,
    input  wire [LINE_SIZE-1:0]     req_wdata,
    output wire                     l1_hit,
    output wire [LINE_SIZE-1:0]     l1_rdata,
    output wire                     l1_victim_dirty,
    output wire [ADDR_WIDTH-1:0]    l1_evict_addr,
    output wire [LINE_SIZE-1:0]     l1_evict_data
);
    localparam INDEX_BITS  = 6;
    localparam OFFSET_BITS = 4;
    localparam TAG_BITS    = ADDR_WIDTH - INDEX_BITS - OFFSET_BITS;

    wire [TAG_BITS-1:0]   req_tag   = req_addr[ADDR_WIDTH-1 : INDEX_BITS+OFFSET_BITS];
    wire [INDEX_BITS-1:0] req_index = req_addr[INDEX_BITS+OFFSET_BITS-1 : OFFSET_BITS];

    reg                 valid_array [0:SETS-1];
    reg                 dirty_array [0:SETS-1];
    reg [TAG_BITS-1:0]  tag_array   [0:SETS-1];
    reg [LINE_SIZE-1:0] data_array  [0:SETS-1];
    integer i;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < SETS; i = i + 1) begin
                valid_array[i] <= 1'b0;
                dirty_array[i] <= 1'b0;
            end
        end else begin
            if (req_valid && req_we) begin
                valid_array[req_index] <= 1'b1;
                dirty_array[req_index] <= !req_is_mem_fill;
                tag_array[req_index]   <= req_tag;
                if (req_wmask[0]) data_array[req_index][31:0]   <= req_wdata[31:0];
                if (req_wmask[1]) data_array[req_index][63:32]  <= req_wdata[63:32];
                if (req_wmask[2]) data_array[req_index][95:64]  <= req_wdata[95:64];
                if (req_wmask[3]) data_array[req_index][127:96] <= req_wdata[127:96];
            end
        end
    end

    assign l1_hit          = req_valid && valid_array[req_index] && (tag_array[req_index] == req_tag);
    assign l1_rdata        = data_array[req_index];
    assign l1_victim_dirty = valid_array[req_index] && dirty_array[req_index];
    assign l1_evict_data   = data_array[req_index];
    assign l1_evict_addr   = {tag_array[req_index], req_index, {OFFSET_BITS{1'b0}}};
endmodule
