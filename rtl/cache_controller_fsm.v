`timescale 1ns / 1ps
module cache_controller_fsm #(
    parameter ADDR_WIDTH       = 32,
    parameter CACHE_LINE_WIDTH = 128,
    parameter MEM_BUS_WIDTH    = 32,
    parameter MSHR_ENTRIES     = 4
)(
    input  wire                        clk,
    input  wire                        rst_n,
    input  wire                        cpu_req,
    input  wire                        cpu_rw,
    input  wire [ADDR_WIDTH-1:0]       cpu_addr,
    output reg                         cpu_ready,
    input  wire                        l1_hit,
    input  wire                        l1_victim_dirty,
    input  wire [ADDR_WIDTH-1:0]       l1_evict_addr,
    input  wire [CACHE_LINE_WIDTH-1:0] l1_evict_data,
    input  wire                        hit,
    input  wire [3:0]                  hit_way,
    input  wire                        victim_dirty,
    output reg                         cache_we,
    output reg  [3:0]                  cache_way_sel,
    output reg                         dirty_set,
    output reg                         dirty_clear,
    output reg                         l2_req_valid,
    output reg                         l2_req_we,
    output reg                         l2_req_is_mem_fill,
    output reg  [3:0]                  l2_req_wmask,
    output reg  [ADDR_WIDTH-1:0]       l2_req_addr,
    output reg  [CACHE_LINE_WIDTH-1:0] l2_req_wdata,
    input  wire                        l2_cache_ready,
    input  wire [3:0]                  evict_way,
    output reg                         update_plru,
    output reg                         mem_req,
    output reg                         mem_rw,
    output reg  [1:0]                  mem_req_id,
    input  wire [1:0]                  mem_return_id,
    input  wire                        mem_ready
);
    localparam IDLE          = 3'b000;
    localparam CHECK_L1      = 3'b001;
    localparam CHECK_L2      = 3'b011;
    localparam L1_WRITE_BACK = 3'b010;
    localparam ALLOCATE      = 3'b101;
    localparam WRITE_BACK    = 3'b111;

    reg [2:0] state, next_state;
    reg [MSHR_ENTRIES-1:0] mshr_valid;
    reg [ADDR_WIDTH-1:0]   mshr_addr [0:MSHR_ENTRIES-1];

    reg       mshr_full;
    reg       mshr_hit;
    reg [1:0] free_mshr_index;

    wire [ADDR_WIDTH-1:0] mshr_addr_0      = mshr_addr[0];
    wire [ADDR_WIDTH-1:0] mshr_addr_1      = mshr_addr[1];
    wire [ADDR_WIDTH-1:0] mshr_addr_2      = mshr_addr[2];
    wire [ADDR_WIDTH-1:0] mshr_addr_3      = mshr_addr[3];
    wire [ADDR_WIDTH-1:0] return_mshr_addr = mshr_addr[mem_return_id];
    wire mem_ready_return = mem_ready && (state != WRITE_BACK) && mshr_valid[mem_return_id];

    always @(*) begin
        mshr_full       = &mshr_valid;
        mshr_hit        = 1'b0;
        free_mshr_index = 2'b00;

        if (!mshr_valid[0])      free_mshr_index = 2'd0;
        else if (!mshr_valid[1]) free_mshr_index = 2'd1;
        else if (!mshr_valid[2]) free_mshr_index = 2'd2;
        else if (!mshr_valid[3]) free_mshr_index = 2'd3;

        if (mshr_valid[0] && (mshr_addr_0 == cpu_addr)) mshr_hit = 1'b1;
        if (mshr_valid[1] && (mshr_addr_1 == cpu_addr)) mshr_hit = 1'b1;
        if (mshr_valid[2] && (mshr_addr_2 == cpu_addr)) mshr_hit = 1'b1;
        if (mshr_valid[3] && (mshr_addr_3 == cpu_addr)) mshr_hit = 1'b1;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= IDLE;
            mshr_valid <= {MSHR_ENTRIES{1'b0}};
        end else begin
            state <= next_state;

            if ((state == CHECK_L2 && !mem_ready_return && !hit && !victim_dirty && !mshr_full && !mshr_hit) ||
                (state == ALLOCATE && !mem_ready_return && !mshr_full && !mshr_hit)) begin
                mshr_valid[free_mshr_index] <= 1'b1;
                mshr_addr[free_mshr_index]  <= cpu_addr;
            end

            if (mem_ready_return) begin
                mshr_valid[mem_return_id] <= 1'b0;
            end
        end
    end

    always @(*) begin
        next_state         = state;
        cpu_ready          = 1'b0;
        cache_we           = 1'b0;
        cache_way_sel      = 4'b0000;
        dirty_set          = 1'b0;
        dirty_clear        = 1'b0;
        update_plru        = 1'b0;
        mem_req            = 1'b0;
        mem_rw             = 1'b0;
        mem_req_id         = 2'b00;
        l2_req_valid       = 1'b0;
        l2_req_we          = 1'b0;
        l2_req_is_mem_fill = 1'b1;
        l2_req_wmask       = 4'b0000;
        l2_req_addr        = cpu_addr;
        l2_req_wdata       = {CACHE_LINE_WIDTH{1'b0}};

        if (mem_ready_return) begin
            cache_we           = 1'b1;
            cache_way_sel      = evict_way;
            dirty_clear        = 1'b1;
            update_plru        = 1'b1;
            cpu_ready          = 1'b1;
            l2_req_valid       = 1'b1;
            l2_req_we          = 1'b1;
            l2_req_is_mem_fill = 1'b1;
            l2_req_wmask       = 4'b1111;
            l2_req_addr        = return_mshr_addr;
            next_state         = state;
        end else begin
            case (state)
                IDLE: begin
                    if (cpu_req)
                        next_state = CHECK_L1;
                end

                CHECK_L1: begin
                    if (l1_hit) begin
                        cpu_ready  = 1'b1;
                        next_state = IDLE;
                    end else if (l1_victim_dirty) begin
                        next_state = L1_WRITE_BACK;
                    end else begin
                        next_state = CHECK_L2;
                    end
                end

                L1_WRITE_BACK: begin
                    l2_req_valid       = 1'b1;
                    l2_req_we          = 1'b1;
                    l2_req_is_mem_fill = 1'b0;
                    l2_req_wmask       = 4'b1111;
                    l2_req_addr        = l1_evict_addr;
                    l2_req_wdata       = l1_evict_data;
                    if (l2_cache_ready) begin
                        next_state = CHECK_L2;
                    end
                end

                CHECK_L2: begin
                    l2_req_valid = 1'b1;
                    l2_req_we    = 1'b0;
                    l2_req_addr  = cpu_addr;
                    if (hit) begin
                        cpu_ready   = 1'b1;
                        update_plru = 1'b1;
                        if (cpu_rw) begin
                            cache_we      = 1'b1;
                            cache_way_sel = hit_way;
                            dirty_set     = 1'b1;
                        end
                        next_state = IDLE;
                    end else begin
                        if (victim_dirty) begin
                            next_state = WRITE_BACK;
                        end else if (mshr_hit) begin
                            next_state = IDLE;
                        end else if (!mshr_full) begin
                            mem_req    = 1'b1;
                            mem_rw     = 1'b0;
                            mem_req_id = free_mshr_index;
                            next_state = IDLE;
                        end else begin
                            next_state = ALLOCATE;
                        end
                    end
                end

                WRITE_BACK: begin
                    mem_req = 1'b1;
                    mem_rw  = 1'b1;
                    if (mem_ready) begin
                        next_state = ALLOCATE;
                    end
                end

                ALLOCATE: begin
                    if (mshr_hit) begin
                        next_state = IDLE;
                    end else if (!mshr_full) begin
                        mem_req    = 1'b1;
                        mem_rw     = 1'b0;
                        mem_req_id = free_mshr_index;
                        next_state = IDLE;
                    end
                end

                default: next_state = IDLE;
            endcase
        end
    end
endmodule
