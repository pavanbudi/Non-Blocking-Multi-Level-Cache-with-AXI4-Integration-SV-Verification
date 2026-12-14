`timescale 1ns / 1ps
module l2_cache_4way_datapath #(
    parameter ADDR_WIDTH = 32,
    parameter LINE_SIZE  = 128,
    parameter SETS       = 256,
    parameter WAYS       = 4,
    parameter NUM_MSHRS  = 4,
    parameter MSHR_ID_W  = 2
)(
    input  wire                     clk,
    input  wire                     rst_n,
    input  wire                     req_valid,
    input  wire                     req_we,
    input  wire                     req_is_mem_fill,
    input  wire [3:0]               req_wmask,
    input  wire [ADDR_WIDTH-1:0]    req_addr,
    input  wire [LINE_SIZE-1:0]     req_wdata,
    input  wire [WAYS-1:0]          req_way_sel,
    output reg                      out_valid,
    output reg                      out_hit,
    output reg  [WAYS-1:0]          out_hit_way,
    output reg  [LINE_SIZE-1:0]     out_rdata,
    output wire                     cache_ready,
    output wire                     victim_dirty,
    output wire                     mem_req_valid,
    output wire [ADDR_WIDTH-1:0]    mem_req_addr,
    output wire [MSHR_ID_W-1:0]     mem_req_id,
    input  wire                     mem_fill_valid,
    input  wire [MSHR_ID_W-1:0]     mem_fill_id,
    input  wire [LINE_SIZE-1:0]     mem_fill_data
);
    localparam INDEX_BITS  = 8;
    localparam OFFSET_BITS = 4;
    localparam TAG_BITS    = ADDR_WIDTH - INDEX_BITS - OFFSET_BITS;

    wire [TAG_BITS-1:0]   req_tag   = req_addr[ADDR_WIDTH-1 : INDEX_BITS+OFFSET_BITS];
    wire [INDEX_BITS-1:0] req_index = req_addr[INDEX_BITS+OFFSET_BITS-1 : OFFSET_BITS];

    reg [WAYS-1:0]      valid_array   [0:SETS-1];
    reg [WAYS-1:0]      dirty_array   [0:SETS-1];
    reg [TAG_BITS-1:0]  tag_array_w0  [0:SETS-1];
    reg [TAG_BITS-1:0]  tag_array_w1  [0:SETS-1];
    reg [TAG_BITS-1:0]  tag_array_w2  [0:SETS-1];
    reg [TAG_BITS-1:0]  tag_array_w3  [0:SETS-1];
    reg [LINE_SIZE-1:0] data_array_w0 [0:SETS-1];
    reg [LINE_SIZE-1:0] data_array_w1 [0:SETS-1];
    reg [LINE_SIZE-1:0] data_array_w2 [0:SETS-1];
    reg [LINE_SIZE-1:0] data_array_w3 [0:SETS-1];

    reg                  mshr_valid [0:NUM_MSHRS-1];
    reg [TAG_BITS-1:0]   mshr_tag   [0:NUM_MSHRS-1];
    reg [INDEX_BITS-1:0] mshr_index [0:NUM_MSHRS-1];
    reg [WAYS-1:0]       mshr_way   [0:NUM_MSHRS-1];

    reg                  stg2_valid;
    reg [TAG_BITS-1:0]   stg2_tag;
    reg [INDEX_BITS-1:0] stg2_index;
    reg [WAYS-1:0]       stg2_way_sel;
    reg [WAYS-1:0]       stg2_valid_bits;
    reg [TAG_BITS-1:0]   stg2_tag_read [0:WAYS-1];

    reg                  stg3_valid;
    reg                  stg3_hit;
    reg [WAYS-1:0]       stg3_hit_way;
    reg [LINE_SIZE-1:0]  stg3_rdata;

    integer i;

    wire [WAYS-1:0] way_hit;
    assign way_hit[0] = stg2_valid_bits[0] && (stg2_tag_read[0] == stg2_tag);
    assign way_hit[1] = stg2_valid_bits[1] && (stg2_tag_read[1] == stg2_tag);
    assign way_hit[2] = stg2_valid_bits[2] && (stg2_tag_read[2] == stg2_tag);
    assign way_hit[3] = stg2_valid_bits[3] && (stg2_tag_read[3] == stg2_tag);

    wire stg2_is_miss = stg2_valid && !(|way_hit);

    wire [NUM_MSHRS-1:0] mshr_valid_vec = {mshr_valid[3], mshr_valid[2], mshr_valid[1], mshr_valid[0]};
    wire [2:0] mshr_count = {2'b00, mshr_valid[0]} + {2'b00, mshr_valid[1]} + {2'b00, mshr_valid[2]} + {2'b00, mshr_valid[3]};
    wire mshr_table_full  = &mshr_valid_vec;
    wire mshr_alloc_stall = mshr_table_full || ((mshr_count == 3'd3) && stg2_is_miss);

    wire mshr_addr_match =
        (mshr_valid[0] && (mshr_tag[0] == req_tag) && (mshr_index[0] == req_index)) ||
        (mshr_valid[1] && (mshr_tag[1] == req_tag) && (mshr_index[1] == req_index)) ||
        (mshr_valid[2] && (mshr_tag[2] == req_tag) && (mshr_index[2] == req_index)) ||
        (mshr_valid[3] && (mshr_tag[3] == req_tag) && (mshr_index[3] == req_index));

    wire stg2_addr_match = stg2_is_miss && (stg2_tag == req_tag) && (stg2_index == req_index);

    wire stall = mshr_alloc_stall || mem_fill_valid || (req_valid && (mshr_addr_match || stg2_addr_match));
    assign cache_ready = !stall;

    reg [MSHR_ID_W-1:0] free_id;
    always @(*) begin
        if (!mshr_valid_vec[0])      free_id = 2'd0;
        else if (!mshr_valid_vec[1]) free_id = 2'd1;
        else if (!mshr_valid_vec[2]) free_id = 2'd2;
        else                         free_id = 2'd3;
    end

    assign mem_req_valid = stg2_is_miss && !mshr_table_full;
    assign mem_req_addr  = {stg2_tag, stg2_index, {OFFSET_BITS{1'b0}}};
    assign mem_req_id    = free_id;

    wire [INDEX_BITS-1:0] fill_index = mshr_index[mem_fill_id];
    wire [TAG_BITS-1:0]   fill_tag   = mshr_tag[mem_fill_id];
    wire [WAYS-1:0]       fill_way   = mshr_way[mem_fill_id];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < SETS; i = i + 1) begin
                valid_array[i] <= 4'b0000;
                dirty_array[i] <= 4'b0000;
            end
            for (i = 0; i < NUM_MSHRS; i = i + 1) begin
                mshr_valid[i] <= 1'b0;
                mshr_tag[i]   <= {TAG_BITS{1'b0}};
                mshr_index[i] <= {INDEX_BITS{1'b0}};
                mshr_way[i]   <= 4'b0000;
            end
            stg2_valid       <= 1'b0;
            stg2_tag         <= {TAG_BITS{1'b0}};
            stg2_index       <= {INDEX_BITS{1'b0}};
            stg2_way_sel     <= 4'b0000;
            stg2_valid_bits  <= 4'b0000;
            stg2_tag_read[0] <= {TAG_BITS{1'b0}};
            stg2_tag_read[1] <= {TAG_BITS{1'b0}};
            stg2_tag_read[2] <= {TAG_BITS{1'b0}};
            stg2_tag_read[3] <= {TAG_BITS{1'b0}};
        end else begin
            if (stg2_is_miss && !mshr_table_full) begin
                mshr_valid[free_id] <= 1'b1;
                mshr_tag[free_id]   <= stg2_tag;
                mshr_index[free_id] <= stg2_index;
                mshr_way[free_id]   <= stg2_way_sel;
            end
            if (mem_fill_valid) begin
                mshr_valid[mem_fill_id] <= 1'b0;
            end

            if (!stall && req_valid && !req_we) begin
                stg2_valid       <= 1'b1;
                stg2_tag         <= req_tag;
                stg2_index       <= req_index;
                stg2_way_sel     <= req_way_sel;
                stg2_valid_bits  <= valid_array[req_index];
                stg2_tag_read[0] <= tag_array_w0[req_index];
                stg2_tag_read[1] <= tag_array_w1[req_index];
                stg2_tag_read[2] <= tag_array_w2[req_index];
                stg2_tag_read[3] <= tag_array_w3[req_index];
            end else begin
                stg2_valid <= 1'b0;
            end

            if (mem_fill_valid) begin
                if (fill_way[0]) begin
                    valid_array[fill_index][0] <= 1'b1;
                    dirty_array[fill_index][0] <= 1'b0;
                    tag_array_w0[fill_index]   <= fill_tag;
                    data_array_w0[fill_index]  <= mem_fill_data;
                end
                if (fill_way[1]) begin
                    valid_array[fill_index][1] <= 1'b1;
                    dirty_array[fill_index][1] <= 1'b0;
                    tag_array_w1[fill_index]   <= fill_tag;
                    data_array_w1[fill_index]  <= mem_fill_data;
                end
                if (fill_way[2]) begin
                    valid_array[fill_index][2] <= 1'b1;
                    dirty_array[fill_index][2] <= 1'b0;
                    tag_array_w2[fill_index]   <= fill_tag;
                    data_array_w2[fill_index]  <= mem_fill_data;
                end
                if (fill_way[3]) begin
                    valid_array[fill_index][3] <= 1'b1;
                    dirty_array[fill_index][3] <= 1'b0;
                    tag_array_w3[fill_index]   <= fill_tag;
                    data_array_w3[fill_index]  <= mem_fill_data;
                end
            end else if (!stall && req_valid && req_we) begin
                if (req_is_mem_fill) begin
                    if (req_way_sel[0]) begin
                        valid_array[req_index][0] <= 1'b1;
                        dirty_array[req_index][0] <= 1'b0;
                        tag_array_w0[req_index]   <= req_tag;
                        data_array_w0[req_index]  <= req_wdata;
                    end
                    if (req_way_sel[1]) begin
                        valid_array[req_index][1] <= 1'b1;
                        dirty_array[req_index][1] <= 1'b0;
                        tag_array_w1[req_index]   <= req_tag;
                        data_array_w1[req_index]  <= req_wdata;
                    end
                    if (req_way_sel[2]) begin
                        valid_array[req_index][2] <= 1'b1;
                        dirty_array[req_index][2] <= 1'b0;
                        tag_array_w2[req_index]   <= req_tag;
                        data_array_w2[req_index]  <= req_wdata;
                    end
                    if (req_way_sel[3]) begin
                        valid_array[req_index][3] <= 1'b1;
                        dirty_array[req_index][3] <= 1'b0;
                        tag_array_w3[req_index]   <= req_tag;
                        data_array_w3[req_index]  <= req_wdata;
                    end
                end else begin
                    if (req_way_sel[0] && valid_array[req_index][0] && (tag_array_w0[req_index] == req_tag)) begin
                        dirty_array[req_index][0] <= 1'b1;
                        if (req_wmask[0]) data_array_w0[req_index][31:0]   <= req_wdata[31:0];
                        if (req_wmask[1]) data_array_w0[req_index][63:32]  <= req_wdata[63:32];
                        if (req_wmask[2]) data_array_w0[req_index][95:64]  <= req_wdata[95:64];
                        if (req_wmask[3]) data_array_w0[req_index][127:96] <= req_wdata[127:96];
                    end
                    if (req_way_sel[1] && valid_array[req_index][1] && (tag_array_w1[req_index] == req_tag)) begin
                        dirty_array[req_index][1] <= 1'b1;
                        if (req_wmask[0]) data_array_w1[req_index][31:0]   <= req_wdata[31:0];
                        if (req_wmask[1]) data_array_w1[req_index][63:32]  <= req_wdata[63:32];
                        if (req_wmask[2]) data_array_w1[req_index][95:64]  <= req_wdata[95:64];
                        if (req_wmask[3]) data_array_w1[req_index][127:96] <= req_wdata[127:96];
                    end
                    if (req_way_sel[2] && valid_array[req_index][2] && (tag_array_w2[req_index] == req_tag)) begin
                        dirty_array[req_index][2] <= 1'b1;
                        if (req_wmask[0]) data_array_w2[req_index][31:0]   <= req_wdata[31:0];
                        if (req_wmask[1]) data_array_w2[req_index][63:32]  <= req_wdata[63:32];
                        if (req_wmask[2]) data_array_w2[req_index][95:64]  <= req_wdata[95:64];
                        if (req_wmask[3]) data_array_w2[req_index][127:96] <= req_wdata[127:96];
                    end
                    if (req_way_sel[3] && valid_array[req_index][3] && (tag_array_w3[req_index] == req_tag)) begin
                        dirty_array[req_index][3] <= 1'b1;
                        if (req_wmask[0]) data_array_w3[req_index][31:0]   <= req_wdata[31:0];
                        if (req_wmask[1]) data_array_w3[req_index][63:32]  <= req_wdata[63:32];
                        if (req_wmask[2]) data_array_w3[req_index][95:64]  <= req_wdata[95:64];
                        if (req_wmask[3]) data_array_w3[req_index][127:96] <= req_wdata[127:96];
                    end
                end
            end
        end
    end

    assign victim_dirty = |(req_way_sel & valid_array[req_index] & dirty_array[req_index]);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            stg3_valid   <= 1'b0;
            stg3_hit     <= 1'b0;
            stg3_hit_way <= 4'b0000;
            stg3_rdata   <= {LINE_SIZE{1'b0}};
        end else begin
            stg3_valid <= stg2_valid;
            if (stg2_valid) begin
                stg3_hit     <= |way_hit;
                stg3_hit_way <= way_hit;
                if (way_hit[0])      stg3_rdata <= data_array_w0[stg2_index];
                else if (way_hit[1]) stg3_rdata <= data_array_w1[stg2_index];
                else if (way_hit[2]) stg3_rdata <= data_array_w2[stg2_index];
                else if (way_hit[3]) stg3_rdata <= data_array_w3[stg2_index];
                else                 stg3_rdata <= {LINE_SIZE{1'b0}};
            end
        end
    end

    always @(*) begin
        out_valid = stg3_valid;
        if (stg3_valid) begin
            out_hit     = stg3_hit;
            out_hit_way = stg3_hit_way;
            out_rdata   = stg3_hit ? stg3_rdata : {LINE_SIZE{1'b0}};
        end else begin
            out_hit     = 1'b0;
            out_hit_way = 4'b0000;
            out_rdata   = {LINE_SIZE{1'b0}};
        end
    end
endmodule
