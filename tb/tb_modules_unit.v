`timescale 1ns / 1ps
module tb_modules_unit;
    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    integer errs = 0;

    always #5 clk = ~clk;

    reg          l1_req_valid, l1_req_we, l1_req_is_mem_fill;
    reg  [3:0]   l1_req_wmask;
    reg  [31:0]  l1_req_addr;
    reg  [127:0] l1_req_wdata;
    wire         l1_hit, l1_victim_dirty;
    wire [127:0] l1_rdata, l1_evict_data;
    wire [31:0]  l1_evict_addr;

    l1_cache_direct_mapped u_l1 (
        .clk             (clk),
        .rst_n           (rst_n),
        .req_valid       (l1_req_valid),
        .req_we          (l1_req_we),
        .req_is_mem_fill (l1_req_is_mem_fill),
        .req_wmask       (l1_req_wmask),
        .req_addr        (l1_req_addr),
        .req_wdata       (l1_req_wdata),
        .l1_hit          (l1_hit),
        .l1_rdata        (l1_rdata),
        .l1_victim_dirty (l1_victim_dirty),
        .l1_evict_addr   (l1_evict_addr),
        .l1_evict_data   (l1_evict_data)
    );

    reg        plru_upd;
    reg  [7:0] plru_idx;
    reg  [3:0] plru_acc_way, plru_valid_bits;
    wire [3:0] plru_evict_way;

    tree_plru_4way u_plru (
        .clk          (clk),
        .rst_n        (rst_n),
        .update_en    (plru_upd),
        .index        (plru_idx),
        .accessed_way (plru_acc_way),
        .valid_bits   (plru_valid_bits),
        .evict_way    (plru_evict_way)
    );

    reg          f_cpu_req, f_cpu_rw, f_l1_hit, f_l1_dirty, f_l2_hit, f_vdirty, f_l2_ready, f_mem_ready;
    reg  [31:0]  f_cpu_addr, f_l1_eaddr;
    reg  [127:0] f_l1_edata;
    reg  [3:0]   f_hit_way, f_evict_way;
    reg  [1:0]   f_ret_id;
    wire         f_cpu_ready, f_cache_we, f_dset, f_dclr, f_l2_val, f_l2_we, f_l2_fill, f_upd_plru, f_mem_req, f_mem_rw;
    wire [3:0]   f_way_sel, f_l2_wmask;
    wire [31:0]  f_l2_addr;
    wire [127:0] f_l2_wdata;
    wire [1:0]   f_req_id;

    cache_controller_fsm u_fsm (
        .clk                (clk),
        .rst_n              (rst_n),
        .cpu_req            (f_cpu_req),
        .cpu_rw             (f_cpu_rw),
        .cpu_addr           (f_cpu_addr),
        .cpu_ready          (f_cpu_ready),
        .l1_hit             (f_l1_hit),
        .l1_victim_dirty    (f_l1_dirty),
        .l1_evict_addr      (f_l1_eaddr),
        .l1_evict_data      (f_l1_edata),
        .hit                (f_l2_hit),
        .hit_way            (f_hit_way),
        .victim_dirty       (f_vdirty),
        .cache_we           (f_cache_we),
        .cache_way_sel      (f_way_sel),
        .dirty_set          (f_dset),
        .dirty_clear        (f_dclr),
        .l2_req_valid       (f_l2_val),
        .l2_req_we          (f_l2_we),
        .l2_req_is_mem_fill (f_l2_fill),
        .l2_req_wmask       (f_l2_wmask),
        .l2_req_addr        (f_l2_addr),
        .l2_req_wdata       (f_l2_wdata),
        .l2_cache_ready     (f_l2_ready),
        .evict_way          (f_evict_way),
        .update_plru        (f_upd_plru),
        .mem_req            (f_mem_req),
        .mem_rw             (f_mem_rw),
        .mem_req_id         (f_req_id),
        .mem_return_id      (f_ret_id),
        .mem_ready          (f_mem_ready)
    );

    reg  [31:0]  s_awaddr, s_wdata, s_araddr, m_rdata, c_eaddr;
    reg  [7:0]   s_arlen;
    reg  [1:0]   m_bresp, m_rresp;
    reg  [127:0] c_rdata, c_edata;
    reg          s_awvalid, s_wlast, s_wvalid, s_bready, s_arvalid, s_rready;
    reg          m_awready, m_wready, m_bvalid, m_arready, m_rlast, m_rvalid;
    reg          c_ready, c_resp_valid, c_evalid;
    wire         s_awready, s_wready, s_bvalid, s_arready, s_rlast, s_rvalid;
    wire [1:0]   s_bresp, s_rresp, m_awburst, m_arburst;
    wire [31:0]  s_rdata, m_awaddr, m_wdata, m_araddr, c_req_addr;
    wire [7:0]   m_awlen, m_arlen;
    wire [2:0]   m_awsize, m_arsize;
    wire [3:0]   m_wstrb;
    wire         m_awvalid, m_wlast, m_wvalid, m_bready, m_arvalid, m_rready;
    wire         c_req_valid, c_req_rw, c_eready;
    wire [127:0] c_req_data;

    axi4_full_cache_wrapper u_axi (
        .aclk              (clk),
        .aresetn           (rst_n),
        .s_axi_awaddr      (s_awaddr),
        .s_axi_awvalid     (s_awvalid),
        .s_axi_awready     (s_awready),
        .s_axi_wdata       (s_wdata),
        .s_axi_wlast       (s_wlast),
        .s_axi_wvalid      (s_wvalid),
        .s_axi_wready      (s_wready),
        .s_axi_bresp       (s_bresp),
        .s_axi_bvalid      (s_bvalid),
        .s_axi_bready      (s_bready),
        .s_axi_araddr      (s_araddr),
        .s_axi_arvalid     (s_arvalid),
        .s_axi_arlen       (s_arlen),
        .s_axi_arready     (s_arready),
        .s_axi_rdata       (s_rdata),
        .s_axi_rresp       (s_rresp),
        .s_axi_rlast       (s_rlast),
        .s_axi_rvalid      (s_rvalid),
        .s_axi_rready      (s_rready),
        .m_axi_awaddr      (m_awaddr),
        .m_axi_awlen       (m_awlen),
        .m_axi_awsize      (m_awsize),
        .m_axi_awburst     (m_awburst),
        .m_axi_awvalid     (m_awvalid),
        .m_axi_awready     (m_awready),
        .m_axi_wdata       (m_wdata),
        .m_axi_wstrb       (m_wstrb),
        .m_axi_wlast       (m_wlast),
        .m_axi_wvalid      (m_wvalid),
        .m_axi_wready      (m_wready),
        .m_axi_bresp       (m_bresp),
        .m_axi_bvalid      (m_bvalid),
        .m_axi_bready      (m_bready),
        .m_axi_araddr      (m_araddr),
        .m_axi_arlen       (m_arlen),
        .m_axi_arsize      (m_arsize),
        .m_axi_arburst     (m_arburst),
        .m_axi_arvalid     (m_arvalid),
        .m_axi_arready     (m_arready),
        .m_axi_rdata       (m_rdata),
        .m_axi_rresp       (m_rresp),
        .m_axi_rlast       (m_rlast),
        .m_axi_rvalid      (m_rvalid),
        .m_axi_rready      (m_rready),
        .cache_req_valid   (c_req_valid),
        .cache_req_rw      (c_req_rw),
        .cache_req_addr    (c_req_addr),
        .cache_req_data    (c_req_data),
        .cache_ready       (c_ready),
        .cache_resp_valid  (c_resp_valid),
        .cache_rdata       (c_rdata),
        .cache_evict_valid (c_evalid),
        .cache_evict_addr  (c_eaddr),
        .cache_evict_data  (c_edata),
        .cache_evict_ready (c_eready)
    );

    reg [127:0] captured_evict;
    integer b;

    task check;
        input         cond;
        input [319:0] msg;
        begin
            if (!cond) begin
                errs = errs + 1;
                $display("FAIL: %0s at time %0t", msg, $time);
            end
        end
    endtask

    initial begin
        $dumpfile("dump.vcd");
        $dumpvars(0, tb_modules_unit);

        l1_req_valid = 0; l1_req_we = 0; l1_req_is_mem_fill = 0;
        l1_req_wmask = 4'h0; l1_req_addr = 32'd0; l1_req_wdata = 128'd0;
        plru_upd = 0; plru_idx = 8'd5; plru_acc_way = 4'b0000; plru_valid_bits = 4'b0000;
        f_cpu_req = 0; f_cpu_rw = 0; f_cpu_addr = 32'd0; f_l1_hit = 0; f_l1_dirty = 0;
        f_l1_eaddr = 32'd0; f_l1_edata = 128'd0; f_l2_hit = 0; f_hit_way = 4'b0000;
        f_vdirty = 0; f_l2_ready = 1; f_evict_way = 4'b0100; f_ret_id = 2'd0; f_mem_ready = 0;
        s_awaddr = 0; s_awvalid = 0; s_wdata = 0; s_wlast = 0; s_wvalid = 0; s_bready = 0;
        s_araddr = 0; s_arvalid = 0; s_arlen = 8'd3; s_rready = 0;
        m_awready = 0; m_wready = 0; m_bresp = 2'b00; m_bvalid = 0;
        m_arready = 0; m_rdata = 0; m_rresp = 2'b00; m_rlast = 0; m_rvalid = 0;
        c_ready = 1; c_resp_valid = 0; c_rdata = 128'd0;
        c_evalid = 0; c_eaddr = 32'd0; c_edata = 128'd0;

        rst_n = 0;
        repeat (4) @(posedge clk);
        #1 rst_n = 1;
        @(posedge clk);

        l1_req_valid = 1; l1_req_we = 0; l1_req_addr = 32'h0000_1000;
        #1; check(l1_hit == 1'b0, "L1 cold miss");
        l1_req_we = 1; l1_req_is_mem_fill = 1; l1_req_wmask = 4'hF;
        l1_req_wdata = 128'hAAAA_BBBB_CCCC_DDDD_1111_2222_3333_4444;
        @(posedge clk); #1;
        l1_req_we = 0;
        #1; check(l1_hit == 1'b1 && l1_victim_dirty == 1'b0 && l1_rdata[31:0] == 32'h3333_4444, "L1 fill hit");
        l1_req_we = 1; l1_req_is_mem_fill = 0; l1_req_wmask = 4'b0001;
        l1_req_wdata = 128'h0000_0000_0000_0000_0000_0000_DEAD_BEEF;
        @(posedge clk); #1;
        l1_req_we = 0;
        #1; check(l1_hit == 1'b1 && l1_victim_dirty == 1'b1 && l1_rdata[31:0] == 32'hDEAD_BEEF, "L1 partial write dirty");
        l1_req_addr = 32'h0000_2000;
        #1; check(l1_hit == 1'b0 && l1_victim_dirty == 1'b1 && l1_evict_addr == 32'h0000_1000, "L1 dirty evict addr");
        l1_req_valid = 0;
        $display("[UNIT 1] L1 Direct-Mapped Cache checked");

        plru_idx = 8'd5;
        plru_valid_bits = 4'b0000; #1; check(plru_evict_way == 4'b0001, "PLRU empty way0");
        plru_valid_bits = 4'b0001; #1; check(plru_evict_way == 4'b0010, "PLRU empty way1");
        plru_valid_bits = 4'b0011; #1; check(plru_evict_way == 4'b0100, "PLRU empty way2");
        plru_valid_bits = 4'b0111; #1; check(plru_evict_way == 4'b1000, "PLRU empty way3");
        plru_valid_bits = 4'b1111;
        plru_upd = 1; plru_acc_way = 4'b0001; @(posedge clk); #1; check(plru_evict_way == 4'b0100, "PLRU after way0");
        plru_acc_way = 4'b0100;               @(posedge clk); #1; check(plru_evict_way == 4'b0010, "PLRU after way2");
        plru_acc_way = 4'b0010;               @(posedge clk); #1; check(plru_evict_way == 4'b1000, "PLRU after way1");
        plru_acc_way = 4'b1000;               @(posedge clk); #1; check(plru_evict_way == 4'b0001, "PLRU after way3");
        plru_upd = 0;
        $display("[UNIT 2] Tree-PLRU Replacement Policy checked");

        f_cpu_req = 1; f_l1_hit = 1;
        @(posedge clk); #1;
        check(f_cpu_ready == 1'b1, "FSM L1 hit ready");
        f_cpu_req = 0;
        @(posedge clk); #1;
        f_l1_hit = 0;

        f_cpu_req = 1; f_cpu_rw = 0; f_cpu_addr = 32'h0000_5000;
        f_l1_hit = 0; f_l1_dirty = 0; f_l2_hit = 0; f_vdirty = 0;
        @(posedge clk); #1;
        f_cpu_req = 0;
        @(posedge clk); #1;
        check(f_mem_req == 1'b1 && f_mem_rw == 1'b0 && f_req_id == 2'd0, "FSM non-blocking miss alloc");
        @(posedge clk); #1;
        f_mem_ready = 1; f_ret_id = 2'd0;
        #1;
        check(f_cache_we == 1'b1 && f_dclr == 1'b1 && f_cpu_ready == 1'b1 && f_l2_addr == 32'h0000_5000, "FSM async MSHR fill");
        @(posedge clk); #1;
        f_mem_ready = 0;
        $display("[UNIT 3] Cache Controller FSM + MSHR checked");

        @(posedge clk); #1;
        wait (s_awready == 1'b1);
        s_awaddr = 32'h0000_3000; s_awvalid = 1'b1;
        @(posedge clk); #1;
        s_awvalid = 1'b0;
        for (b = 0; b < 4; b = b + 1) begin
            s_wvalid = 1'b1;
            s_wlast  = (b == 3);
            s_wdata  = 32'h1000_0000 * (b + 1) + b;
            @(posedge clk); #1;
        end
        s_wvalid = 1'b0; s_wlast = 1'b0;
        check(c_req_valid == 1'b1 && c_req_rw == 1'b1 && c_req_addr == 32'h0000_3000, "AXI4 write commit");
        check(c_req_data == 128'h4000_0003_3000_0002_2000_0001_1000_0000, "AXI4 128-bit write assembly");
        c_resp_valid = 1'b1;
        @(posedge clk); #1;
        c_resp_valid = 1'b0;
        check(s_bvalid == 1'b1 && s_bresp == 2'b00, "AXI4 write BRESP");
        s_bready = 1'b1;
        @(posedge clk); #1;
        s_bready = 1'b0;

        c_rdata   = 128'h4000_0003_3000_0002_2000_0001_1000_0000;
        s_araddr  = 32'h0000_3000; s_arlen = 8'd3; s_arvalid = 1'b1;
        #1; check(s_arready == 1'b1, "AXI4 ARREADY");
        @(posedge clk); #1;
        s_arvalid    = 1'b0;
        c_resp_valid = 1'b1;
        @(posedge clk); #1;
        c_resp_valid = 1'b0;
        s_rready     = 1'b1;
        for (b = 0; b < 4; b = b + 1) begin
            #1;
            check(s_rvalid == 1'b1 && s_rdata == (32'h1000_0000 * (b + 1) + b), "AXI4 read beat");
            check(s_rlast == (b == 3), "AXI4 RLAST");
            @(posedge clk);
        end
        #1; s_rready = 1'b0;

        c_evalid = 1'b1; c_eaddr = 32'h0000_7000;
        c_edata  = 128'hCAFE_BABE_DEAD_BEEF_1234_5678_9ABC_DEF0;
        @(posedge clk); #1;
        check(m_awvalid == 1'b1 && m_awaddr == 32'h0000_7000 && m_awlen == 8'd3, "AXI4 evict AW");
        m_awready = 1'b1;
        @(posedge clk); #1;
        m_awready = 1'b0;
        m_wready  = 1'b1;
        captured_evict = 128'd0;
        for (b = 0; b < 4; b = b + 1) begin
            #1;
            check(m_wvalid == 1'b1 && m_wlast == (b == 3), "AXI4 evict W beat");
            captured_evict[b*32 +: 32] = m_wdata;
            @(posedge clk);
        end
        #1; m_wready = 1'b0;
        check(captured_evict == c_edata, "AXI4 evict 128-bit payload");
        m_bvalid = 1'b1;
        #1; check(c_eready == 1'b1, "AXI4 evict B handshake");
        @(posedge clk); #1;
        m_bvalid = 1'b0; c_evalid = 1'b0;
        $display("[UNIT 4] AXI4-Full Cache Wrapper checked");

        if (errs == 0) $display("UNIT SUITE RESULT: PASS (0 errors)");
        else           $display("UNIT SUITE RESULT: FAIL (%0d errors)", errs);
        $finish;
    end
endmodule
