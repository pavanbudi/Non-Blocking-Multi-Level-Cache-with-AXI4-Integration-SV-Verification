`timescale 1ns / 1ps
module axi4_full_cache_wrapper #(
    parameter ADDR_WIDTH       = 32,
    parameter DATA_WIDTH       = 32,
    parameter CACHE_LINE_WIDTH = 128
)(
    input  wire                        aclk,
    input  wire                        aresetn,
    input  wire [ADDR_WIDTH-1:0]       s_axi_awaddr,
    input  wire                        s_axi_awvalid,
    output reg                         s_axi_awready,
    input  wire [DATA_WIDTH-1:0]       s_axi_wdata,
    input  wire                        s_axi_wlast,
    input  wire                        s_axi_wvalid,
    output reg                         s_axi_wready,
    output reg  [1:0]                  s_axi_bresp,
    output reg                         s_axi_bvalid,
    input  wire                        s_axi_bready,
    input  wire [ADDR_WIDTH-1:0]       s_axi_araddr,
    input  wire                        s_axi_arvalid,
    input  wire [7:0]                  s_axi_arlen,
    output reg                         s_axi_arready,
    output reg  [DATA_WIDTH-1:0]       s_axi_rdata,
    output reg  [1:0]                  s_axi_rresp,
    output reg                         s_axi_rlast,
    output reg                         s_axi_rvalid,
    input  wire                        s_axi_rready,
    output reg  [ADDR_WIDTH-1:0]       m_axi_awaddr,
    output reg  [7:0]                  m_axi_awlen,
    output reg  [2:0]                  m_axi_awsize,
    output reg  [1:0]                  m_axi_awburst,
    output reg                         m_axi_awvalid,
    input  wire                        m_axi_awready,
    output reg  [DATA_WIDTH-1:0]       m_axi_wdata,
    output reg  [3:0]                  m_axi_wstrb,
    output reg                         m_axi_wlast,
    output reg                         m_axi_wvalid,
    input  wire                        m_axi_wready,
    input  wire [1:0]                  m_axi_bresp,
    input  wire                        m_axi_bvalid,
    output reg                         m_axi_bready,
    output reg  [ADDR_WIDTH-1:0]       m_axi_araddr,
    output reg  [7:0]                  m_axi_arlen,
    output reg  [2:0]                  m_axi_arsize,
    output reg  [1:0]                  m_axi_arburst,
    output reg                         m_axi_arvalid,
    input  wire                        m_axi_arready,
    input  wire [DATA_WIDTH-1:0]       m_axi_rdata,
    input  wire [1:0]                  m_axi_rresp,
    input  wire                        m_axi_rlast,
    input  wire                        m_axi_rvalid,
    output reg                         m_axi_rready,
    output reg                         cache_req_valid,
    output reg                         cache_req_rw,
    output reg  [ADDR_WIDTH-1:0]       cache_req_addr,
    output reg  [CACHE_LINE_WIDTH-1:0] cache_req_data,
    input  wire                        cache_ready,
    input  wire                        cache_resp_valid,
    input  wire [CACHE_LINE_WIDTH-1:0] cache_rdata,
    input  wire                        cache_evict_valid,
    input  wire [ADDR_WIDTH-1:0]       cache_evict_addr,
    input  wire [CACHE_LINE_WIDTH-1:0] cache_evict_data,
    output reg                         cache_evict_ready
);
    localparam IDLE       = 4'd0;
    localparam WAIT_WRITE = 4'd1;
    localparam COMMIT_MEM = 4'd2;
    localparam RESP_WRITE = 4'd3;
    localparam WAIT_READ  = 4'd4;
    localparam RESP_READ  = 4'd5;
    localparam EVICT_AW   = 4'd6;
    localparam EVICT_W    = 4'd7;
    localparam EVICT_B    = 4'd8;
    localparam REFILL_AR  = 4'd9;
    localparam REFILL_R   = 4'd10;

    reg [3:0]                  state, next_state;
    reg [CACHE_LINE_WIDTH-1:0] write_buffer;
    reg [7:0]                  burst_count;
    reg [7:0]                  ar_len_latch;
    reg [CACHE_LINE_WIDTH-1:0] evict_data_reg;
    reg [ADDR_WIDTH-1:0]       evict_addr_reg;
    reg                        is_refill;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            state         <= IDLE;
            s_axi_awready <= 1'b0;
        end else begin
            state <= next_state;
            if (state == IDLE) begin
                if (s_axi_awvalid && s_axi_awready) begin
                    s_axi_awready <= 1'b0;
                end else if (cache_evict_valid || (s_axi_arvalid && cache_ready)) begin
                    s_axi_awready <= 1'b0;
                end else if (cache_ready) begin
                    s_axi_awready <= 1'b1;
                end else begin
                    s_axi_awready <= 1'b0;
                end
            end else begin
                s_axi_awready <= 1'b0;
            end
        end
    end

    always @(*) begin
        s_axi_wready      = 1'b0;
        s_axi_bvalid      = 1'b0;
        s_axi_bresp       = 2'b00;
        s_axi_arready     = 1'b0;
        s_axi_rvalid      = 1'b0;
        s_axi_rresp       = 2'b00;
        s_axi_rlast       = 1'b0;
        m_axi_awvalid     = 1'b0;
        m_axi_awaddr      = evict_addr_reg;
        m_axi_awlen       = 8'd3;
        m_axi_awsize      = 3'd2;
        m_axi_awburst     = 2'b01;
        m_axi_wvalid      = 1'b0;
        m_axi_wlast       = 1'b0;
        m_axi_wstrb       = 4'b1111;
        m_axi_bready      = 1'b0;
        m_axi_arvalid     = 1'b0;
        m_axi_araddr      = cache_req_addr;
        m_axi_arlen       = 8'd3;
        m_axi_arsize      = 3'd2;
        m_axi_arburst     = 2'b01;
        m_axi_rready      = 1'b0;
        cache_req_valid   = 1'b0;
        cache_req_rw      = 1'b0;
        cache_req_data    = write_buffer;
        cache_evict_ready = 1'b0;

        case (burst_count[1:0])
            2'b00:   s_axi_rdata = is_refill ? write_buffer[31:0]   : cache_rdata[31:0];
            2'b01:   s_axi_rdata = is_refill ? write_buffer[63:32]  : cache_rdata[63:32];
            2'b10:   s_axi_rdata = is_refill ? write_buffer[95:64]  : cache_rdata[95:64];
            2'b11:   s_axi_rdata = is_refill ? write_buffer[127:96] : cache_rdata[127:96];
            default: s_axi_rdata = 32'd0;
        endcase

        case (burst_count[1:0])
            2'b00:   m_axi_wdata = evict_data_reg[31:0];
            2'b01:   m_axi_wdata = evict_data_reg[63:32];
            2'b10:   m_axi_wdata = evict_data_reg[95:64];
            2'b11:   m_axi_wdata = evict_data_reg[127:96];
            default: m_axi_wdata = 32'd0;
        endcase

        next_state = state;
        case (state)
            IDLE: begin
                if (s_axi_awvalid && s_axi_awready) begin
                    next_state = WAIT_WRITE;
                end else if (cache_evict_valid) begin
                    next_state = EVICT_AW;
                end else if (s_axi_arvalid && cache_ready) begin
                    s_axi_arready   = 1'b1;
                    cache_req_valid = 1'b1;
                    cache_req_rw    = 1'b0;
                    next_state      = WAIT_READ;
                end
            end

            WAIT_WRITE: begin
                s_axi_wready = 1'b1;
                if (s_axi_wvalid && s_axi_wready && s_axi_wlast) begin
                    next_state = COMMIT_MEM;
                end
            end

            COMMIT_MEM: begin
                cache_req_valid = 1'b1;
                cache_req_rw    = 1'b1;
                if (cache_resp_valid) begin
                    next_state = is_refill ? RESP_READ : RESP_WRITE;
                end
            end

            RESP_WRITE: begin
                s_axi_bvalid = 1'b1;
                if (s_axi_bready) begin
                    next_state = IDLE;
                end
            end

            WAIT_READ: begin
                if (cache_resp_valid) begin
                    next_state = RESP_READ;
                end else if (!cache_ready) begin
                    next_state = REFILL_AR;
                end
            end

            RESP_READ: begin
                s_axi_rvalid = 1'b1;
                if (burst_count == ar_len_latch) begin
                    s_axi_rlast = 1'b1;
                end
                if (s_axi_rvalid && s_axi_rready && s_axi_rlast) begin
                    next_state = IDLE;
                end
            end

            EVICT_AW: begin
                m_axi_awvalid = 1'b1;
                if (m_axi_awvalid && m_axi_awready) begin
                    next_state = EVICT_W;
                end
            end

            EVICT_W: begin
                m_axi_wvalid = 1'b1;
                if (burst_count == 8'd3) begin
                    m_axi_wlast = 1'b1;
                end
                if (m_axi_wvalid && m_axi_wready && m_axi_wlast) begin
                    next_state = EVICT_B;
                end
            end

            EVICT_B: begin
                m_axi_bready = 1'b1;
                if (m_axi_bvalid && m_axi_bready) begin
                    cache_evict_ready = 1'b1;
                    next_state        = IDLE;
                end
            end

            REFILL_AR: begin
                m_axi_arvalid = 1'b1;
                if (m_axi_arvalid && m_axi_arready) begin
                    next_state = REFILL_R;
                end
            end

            REFILL_R: begin
                m_axi_rready = 1'b1;
                if (m_axi_rvalid && m_axi_rready && m_axi_rlast) begin
                    next_state = COMMIT_MEM;
                end
            end

            default: next_state = IDLE;
        endcase
    end

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            cache_req_addr <= {ADDR_WIDTH{1'b0}};
            write_buffer   <= {CACHE_LINE_WIDTH{1'b0}};
            evict_addr_reg <= {ADDR_WIDTH{1'b0}};
            evict_data_reg <= {CACHE_LINE_WIDTH{1'b0}};
            burst_count    <= 8'd0;
            ar_len_latch   <= 8'd0;
            is_refill      <= 1'b0;
        end else begin
            if (state == IDLE) begin
                burst_count <= 8'd0;
                is_refill   <= 1'b0;
                if (s_axi_awvalid && s_axi_awready) begin
                    cache_req_addr <= s_axi_awaddr;
                end else if (cache_evict_valid) begin
                    evict_addr_reg <= cache_evict_addr;
                    evict_data_reg <= cache_evict_data;
                end else if (s_axi_arvalid && cache_ready) begin
                    cache_req_addr <= s_axi_araddr;
                    ar_len_latch   <= s_axi_arlen;
                end
            end

            if (state == WAIT_READ && !cache_resp_valid && !cache_ready) begin
                is_refill <= 1'b1;
            end

            if (state == COMMIT_MEM && cache_resp_valid) begin
                burst_count <= 8'd0;
            end

            if (state == WAIT_WRITE && s_axi_wvalid && s_axi_wready) begin
                case (burst_count[1:0])
                    2'b00: write_buffer[31:0]   <= s_axi_wdata;
                    2'b01: write_buffer[63:32]  <= s_axi_wdata;
                    2'b10: write_buffer[95:64]  <= s_axi_wdata;
                    2'b11: write_buffer[127:96] <= s_axi_wdata;
                endcase
                burst_count <= burst_count + 8'd1;
            end

            if (state == RESP_READ && s_axi_rvalid && s_axi_rready) begin
                burst_count <= burst_count + 8'd1;
            end

            if (state == EVICT_W && m_axi_wvalid && m_axi_wready) begin
                burst_count <= burst_count + 8'd1;
            end

            if (state == REFILL_R && m_axi_rvalid && m_axi_rready) begin
                case (burst_count[1:0])
                    2'b00: write_buffer[31:0]   <= m_axi_rdata;
                    2'b01: write_buffer[63:32]  <= m_axi_rdata;
                    2'b10: write_buffer[95:64]  <= m_axi_rdata;
                    2'b11: write_buffer[127:96] <= m_axi_rdata;
                endcase
                burst_count <= burst_count + 8'd1;
            end
        end
    end
endmodule
