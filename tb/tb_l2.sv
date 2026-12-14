`timescale 1ns / 1ps

interface l2_if (input logic clk, input logic rst_n);
    logic         req_valid, req_we, req_is_mem_fill;
    logic [3:0]   req_wmask;
    logic [31:0]  req_addr;
    logic [127:0] req_wdata;
    logic [3:0]   req_way_sel;
    logic         out_valid, out_hit;
    logic [3:0]   out_hit_way;
    logic [127:0] out_rdata;
    logic         cache_ready, victim_dirty;
    logic         mem_req_valid;
    logic [31:0]  mem_req_addr;
    logic [1:0]   mem_req_id;
    logic         mem_fill_valid;
    logic [1:0]   mem_fill_id;
    logic [127:0] mem_fill_data;
    int unsigned  sva_err = 0;

    clocking drv_cb @(posedge clk);
        default input #1step output #1;
        output req_valid, req_we, req_is_mem_fill, req_wmask, req_addr, req_wdata, req_way_sel;
        input  cache_ready, mem_req_valid, mem_req_addr, mem_req_id, mem_fill_valid, mem_fill_id;
    endclocking

    clocking mon_cb @(posedge clk);
        default input #1step;
        input req_valid, req_we, req_is_mem_fill, req_wmask, req_addr, req_wdata, req_way_sel;
        input out_valid, out_hit, out_hit_way, out_rdata, cache_ready, victim_dirty;
        input mem_req_valid, mem_req_addr, mem_req_id, mem_fill_valid, mem_fill_id, mem_fill_data;
    endclocking

    modport DRV (clocking drv_cb, input rst_n);
    modport MON (clocking mon_cb, input rst_n);

    a_latency: assert property (@(posedge clk) disable iff (!rst_n)
        (req_valid && !req_we && cache_ready) |-> ##2 out_valid)
        else begin sva_err++; $error("[SVA] read response not exactly 2 cycles after accepted request"); end

    a_no_spurious: assert property (@(posedge clk) disable iff (!rst_n)
        out_valid |-> $past(req_valid && !req_we && cache_ready, 2))
        else begin sva_err++; $error("[SVA] out_valid without an accepted read 2 cycles earlier"); end

    a_hit_implies_valid: assert property (@(posedge clk) disable iff (!rst_n)
        out_hit |-> out_valid)
        else begin sva_err++; $error("[SVA] out_hit without out_valid"); end

    a_hit_onehot: assert property (@(posedge clk) disable iff (!rst_n)
        out_hit |-> $onehot(out_hit_way))
        else begin sva_err++; $error("[SVA] out_hit_way not one-hot"); end

    a_clean_when_no_hit: assert property (@(posedge clk) disable iff (!rst_n)
        !out_hit |-> (out_hit_way == '0 && out_rdata == '0))
        else begin sva_err++; $error("[SVA] data/way not zero when no hit"); end

    a_no_x: assert property (@(posedge clk) disable iff (!rst_n)
        !$isunknown({out_valid, out_hit, out_hit_way, cache_ready, victim_dirty, mem_req_valid}))
        else begin sva_err++; $error("[SVA] X/Z on control outputs"); end

    a_hit_data_known: assert property (@(posedge clk) disable iff (!rst_n)
        out_hit |-> !$isunknown(out_rdata))
        else begin sva_err++; $error("[SVA] X in hit data"); end
endinterface

typedef enum int {OP_READ = 0, OP_FILL = 1, OP_WRITE = 2} op_e;

class l2_txn;
    rand op_e         op;
    rand bit [19:0]   tag;
    rand bit [7:0]    idx;
    rand bit [3:0]    way;
    rand bit [127:0]  wdata;
    rand bit [3:0]    wmask;
    rand int unsigned gap;

    constraint c_op   { op dist {OP_READ := 45, OP_FILL := 30, OP_WRITE := 25}; }
    constraint c_tag  { tag inside {[20'h00010:20'h00015]}; }
    constraint c_idx  { idx dist {[0:3] :/ 70, [4:255] :/ 30}; }
    constraint c_way  { way inside {4'b0001, 4'b0010, 4'b0100, 4'b1000}; }
    constraint c_mask {
        (op == OP_WRITE) -> (wmask inside {[4'h1:4'hE]});
        (op != OP_WRITE) -> (wmask == 4'hF);
    }
    constraint c_gap  { gap dist {0 :/ 60, [1:3] :/ 40}; }

    function bit [31:0] addr();
        return {tag, idx, 4'h0};
    endfunction
endclass

class l2_shadow;
    bit        res  [256][4];
    bit [19:0] rtag [256][4];
    bit [19:0] mshr_tag [4];
    bit [7:0]  mshr_idx [4];
    bit [3:0]  mshr_way [4];

    function int find(bit [7:0] idx, bit [19:0] tag);
        for (int w = 0; w < 4; w++)
            if (res[idx][w] && rtag[idx][w] == tag) return w;
        return -1;
    endfunction

    function void legalize_only(l2_txn t);
        int f;
        f = find(t.idx, t.tag);
        if (t.op == OP_WRITE && f < 0) begin
            t.op    = OP_FILL;
            t.wmask = 4'hF;
        end
        if (t.op != OP_READ && f >= 0) begin
            t.way = 4'b0001 << f;
        end
    endfunction

    function void commit(l2_txn t);
        if (t.op != OP_READ) begin
            for (int w = 0; w < 4; w++) begin
                if (t.way[w]) begin
                    res[t.idx][w]  = 1;
                    rtag[t.idx][w] = t.tag;
                end
            end
        end
    endfunction

    function void on_mshr_alloc(bit [1:0] id, bit [31:0] addr, bit [3:0] way);
        mshr_tag[id] = addr[31:12];
        mshr_idx[id] = addr[11:4];
        mshr_way[id] = way;
    endfunction

    function void on_mem_fill(bit [1:0] id);
        bit [7:0]  fi;
        bit [19:0] ft;
        bit [3:0]  fw;
        fi = mshr_idx[id];
        ft = mshr_tag[id];
        fw = mshr_way[id];
        for (int w = 0; w < 4; w++) begin
            if (fw[w]) begin
                res[fi][w]  = 1;
                rtag[fi][w] = ft;
            end
        end
    endfunction
endclass

class l2_item;
    int unsigned cyc;
    bit          req_valid, req_we, req_fill;
    bit [3:0]    wmask, way;
    bit [31:0]   addr;
    bit [127:0]  wdata;
    bit          victim_dirty, cache_ready;
    bit          out_valid, out_hit;
    bit [3:0]    out_way;
    bit [127:0]  out_rdata;
    bit          mem_req_valid;
    bit [31:0]   mem_req_addr;
    bit [1:0]    mem_req_id;
    bit          mem_fill_valid;
    bit [1:0]    mem_fill_id;
    bit [127:0]  mem_fill_data;
endclass

class l2_exp;
    bit         hit;
    bit [3:0]   way;
    bit [127:0] data;
    bit [31:0]  addr;
endclass

class l2_cov;
    op_e         s_op;
    bit [7:0]    s_idx;
    bit [3:0]    s_way, s_mask;
    bit          s_hit, s_vd;
    int unsigned s_d;

    covergroup cg_req;
        cp_op   : coverpoint s_op;
        cp_set  : coverpoint s_idx { bins hot = {[0:3]}; bins cold = {[4:255]}; }
        cp_way  : coverpoint s_way { bins w0 = {4'b0001}; bins w1 = {4'b0010}; bins w2 = {4'b0100}; bins w3 = {4'b1000}; }
        cp_mask : coverpoint s_mask {
            bins full   = {4'hF};
            bins lane[] = {4'h1, 4'h2, 4'h4, 4'h8};
            bins multi  = {4'h3, 4'h5, 4'h6, 4'h7, 4'h9, 4'hA, 4'hB, 4'hC, 4'hD, 4'hE};
        }
        cp_vd     : coverpoint s_vd;
        x_op_way  : cross cp_op, cp_way;
        x_wr_mask : cross cp_op, cp_mask { ignore_bins rd = binsof(cp_op) intersect {OP_READ}; }
    endgroup

    covergroup cg_rd;
        cp_hit    : coverpoint s_hit;
        cp_way    : coverpoint s_way { bins w0 = {4'b0001}; bins w1 = {4'b0010}; bins w2 = {4'b0100}; bins w3 = {4'b1000}; }
        x_hit_way : cross cp_hit, cp_way { ignore_bins miss_way = binsof(cp_hit) intersect {0}; }
    endgroup

    covergroup cg_raw;
        cp_d : coverpoint s_d { bins d1 = {1}; bins d2 = {2}; bins d3 = {3}; bins far = {[4:$]}; }
    endgroup

    function new();
        cg_req = new();
        cg_rd  = new();
        cg_raw = new();
    endfunction
endclass

class l2_generator;
    mailbox #(l2_txn) gen2drv;
    int unsigned      n_sent = 0;

    function new(mailbox #(l2_txn) m);
        gen2drv = m;
    endfunction

    function l2_txn mk(op_e op, bit [19:0] tag, bit [7:0] idx, bit [3:0] way, bit [127:0] d, bit [3:0] m, int unsigned gap);
        l2_txn t;
        t = new();
        t.op = op; t.tag = tag; t.idx = idx; t.way = way; t.wdata = d; t.wmask = m; t.gap = gap;
        return t;
    endfunction

    task send(l2_txn t);
        gen2drv.put(t);
        n_sent++;
    endtask

    function bit [127:0] rnd128();
        return {$urandom, $urandom, $urandom, $urandom};
    endfunction

    task directed();
        bit [3:0]    masks [$];
        int unsigned base;
        masks = '{4'hF, 4'h1, 4'h2, 4'h4, 4'h8, 4'h5, 4'hA};
        send(mk(OP_READ, 20'h00010, 8'd7, 4'b0001, '0, 4'hF, 3));
        foreach (masks[m]) begin
            for (int d = 0; d < 4; d++) begin
                base = 16 + m * 4 + d;
                send(mk(OP_FILL,  20'h00020, base[7:0], 4'b0001, rnd128(), 4'hF,     2));
                send(mk(OP_WRITE, 20'h00020, base[7:0], 4'b0001, rnd128(), masks[m], 0));
                send(mk(OP_READ,  20'h00020, base[7:0], 4'b0001, '0,       4'hF,     d));
            end
        end
        send(mk(OP_FILL,  20'h00030, 8'd100, 4'b0100, rnd128(), 4'hF, 2));
        send(mk(OP_WRITE, 20'h00030, 8'd100, 4'b0100, rnd128(), 4'h1, 0));
        send(mk(OP_WRITE, 20'h00030, 8'd100, 4'b0100, rnd128(), 4'h2, 0));
        send(mk(OP_READ,  20'h00030, 8'd100, 4'b0100, '0,       4'hF, 0));
        send(mk(OP_FILL,  20'h00031, 8'd101, 4'b1000, rnd128(), 4'hF, 2));
        send(mk(OP_WRITE, 20'h00031, 8'd101, 4'b1000, rnd128(), 4'h4, 0));
        send(mk(OP_READ,  20'h00031, 8'd101, 4'b1000, '0,       4'hF, 2));
    endtask

    task rand_run(int unsigned n);
        repeat (n) begin
            l2_txn t;
            t = new();
            if (!t.randomize()) $fatal(1, "[GEN] randomize failed");
            send(t);
        end
    endtask
endclass

class l2_driver;
    virtual l2_if.DRV vif;
    mailbox #(l2_txn) gen2drv;
    l2_shadow         sh;
    int unsigned      n_driven = 0;

    function new(virtual l2_if.DRV vif, mailbox #(l2_txn) m, l2_shadow s);
        this.vif = vif;
        gen2drv  = m;
        sh       = s;
    endfunction

    task idle();
        vif.drv_cb.req_valid <= 1'b0;
    endtask

    task drive(l2_txn t);
        vif.drv_cb.req_valid       <= 1'b1;
        vif.drv_cb.req_we          <= (t.op != OP_READ);
        vif.drv_cb.req_is_mem_fill <= (t.op == OP_FILL);
        vif.drv_cb.req_wmask       <= t.wmask;
        vif.drv_cb.req_addr        <= t.addr();
        vif.drv_cb.req_wdata       <= t.wdata;
        vif.drv_cb.req_way_sel     <= t.way;
    endtask

    task run();
        l2_txn       cur_t;
        bit          driving     = 0;
        bit          has_pending = 0;
        int unsigned idle_left   = 0;
        bit [3:0]    last_rd_way = 4'b0001;

        vif.drv_cb.req_valid       <= 0;
        vif.drv_cb.req_we          <= 0;
        vif.drv_cb.req_is_mem_fill <= 0;
        vif.drv_cb.req_wmask       <= 0;
        vif.drv_cb.req_addr        <= 0;
        vif.drv_cb.req_wdata       <= 0;
        vif.drv_cb.req_way_sel     <= 4'b0001;

        wait (vif.rst_n === 1'b1);

        forever begin
            @(vif.drv_cb);

            if (vif.drv_cb.mem_req_valid === 1'b1) begin
                sh.on_mshr_alloc(vif.drv_cb.mem_req_id, vif.drv_cb.mem_req_addr, last_rd_way);
            end
            if (vif.drv_cb.mem_fill_valid === 1'b1) begin
                sh.on_mem_fill(vif.drv_cb.mem_fill_id);
            end

            if (driving) begin
                if (vif.drv_cb.cache_ready === 1'b1) begin
                    sh.commit(cur_t);
                    if (cur_t.op == OP_READ) last_rd_way = cur_t.way;
                    n_driven++;
                    driving = 0;
                end else begin
                    sh.legalize_only(cur_t);
                    drive(cur_t);
                end
            end

            if (!driving) begin
                if (has_pending) begin
                    if (idle_left > 0) begin
                        idle_left--;
                        idle();
                    end else begin
                        has_pending = 0;
                        sh.legalize_only(cur_t);
                        drive(cur_t);
                        driving = 1;
                    end
                end else if (gen2drv.try_get(cur_t)) begin
                    if (cur_t.gap > 0) begin
                        idle_left   = cur_t.gap - 1;
                        has_pending = 1;
                        idle();
                    end else begin
                        sh.legalize_only(cur_t);
                        drive(cur_t);
                        driving = 1;
                    end
                end else begin
                    idle();
                end
            end
        end
    endtask
endclass

class l2_monitor;
    virtual l2_if.MON  vif;
    mailbox #(l2_item) mon2scb;
    int unsigned       cyc = 0;

    function new(virtual l2_if.MON vif, mailbox #(l2_item) m);
        this.vif = vif;
        mon2scb  = m;
    endfunction

    task run();
        l2_item it;
        forever begin
            @(vif.mon_cb);
            if (vif.rst_n === 1'b1) begin
                it                = new();
                it.cyc            = cyc++;
                it.req_valid      = vif.mon_cb.req_valid;
                it.req_we         = vif.mon_cb.req_we;
                it.req_fill       = vif.mon_cb.req_is_mem_fill;
                it.wmask          = vif.mon_cb.req_wmask;
                it.way            = vif.mon_cb.req_way_sel;
                it.addr           = vif.mon_cb.req_addr;
                it.wdata          = vif.mon_cb.req_wdata;
                it.victim_dirty   = vif.mon_cb.victim_dirty;
                it.cache_ready    = vif.mon_cb.cache_ready;
                it.out_valid      = vif.mon_cb.out_valid;
                it.out_hit        = vif.mon_cb.out_hit;
                it.out_way        = vif.mon_cb.out_hit_way;
                it.out_rdata      = vif.mon_cb.out_rdata;
                it.mem_req_valid  = vif.mon_cb.mem_req_valid;
                it.mem_req_addr   = vif.mon_cb.mem_req_addr;
                it.mem_req_id     = vif.mon_cb.mem_req_id;
                it.mem_fill_valid = vif.mon_cb.mem_fill_valid;
                it.mem_fill_id    = vif.mon_cb.mem_fill_id;
                it.mem_fill_data  = vif.mon_cb.mem_fill_data;
                mon2scb.put(it);
            end
        end
    endtask
endclass

class l2_scoreboard;
    mailbox #(l2_item) mon2scb;
    l2_cov             cov;
    bit                mv   [256][4];
    bit                md   [256][4];
    bit [19:0]         mt   [256][4];
    bit [127:0]        mdat [256][4];
    int unsigned       lw_cyc [256][4];
    bit                lw_ok  [256][4];

    bit                mshr_v [4];
    bit [19:0]         mshr_t [4];
    bit [7:0]          mshr_i [4];
    bit [3:0]          mshr_w [4];

    bit                p_stg2_miss = 0;
    bit [19:0]         p_stg2_tag  = 0;
    bit [7:0]          p_stg2_idx  = 0;
    bit [3:0]          p_stg2_way  = 0;

    l2_exp             exp_q [$];

    int unsigned errors = 0, reads = 0, hits = 0, misses = 0, writes = 0;
    int unsigned vd_checks = 0, vd_ones = 0, fwd_cases = 0;
    int unsigned mshr_allocs = 0, mshr_fills = 0, stalls = 0;

    function new(mailbox #(l2_item) m);
        mon2scb = m;
        cov     = new();
    endfunction

    task run();
        l2_item it;
        forever begin
            mon2scb.get(it);
            step(it);
        end
    endtask

    function void step(l2_item it);
        int        idx, hwi, mshr_cnt;
        bit [19:0] tag;
        bit [3:0]  hw;
        bit        pred_vd, mshr_tfull, mshr_astall, mshr_match, stg2_match, exp_ready, exp_mem_req;
        bit        next_stg2_miss;
        bit [19:0] next_stg2_tag;
        bit [7:0]  next_stg2_idx;
        bit [3:0]  next_stg2_way;
        bit [7:0]  fi;
        bit [19:0] ft;
        bit [3:0]  fw;
        l2_exp     e;

        idx = it.addr[11:4];
        tag = it.addr[31:12];

        mshr_cnt    = mshr_v[0] + mshr_v[1] + mshr_v[2] + mshr_v[3];
        mshr_tfull  = (mshr_cnt == 4);
        mshr_astall = mshr_tfull || ((mshr_cnt == 3) && p_stg2_miss);
        mshr_match  = 0;
        for (int m = 0; m < 4; m++) begin
            if (mshr_v[m] && (mshr_t[m] == tag) && (mshr_i[m] == idx[7:0])) mshr_match = 1;
        end
        stg2_match = p_stg2_miss && (p_stg2_tag == tag) && (p_stg2_idx == idx[7:0]);
        exp_ready  = !(mshr_astall || it.mem_fill_valid || (it.req_valid && (mshr_match || stg2_match)));

        if (it.cache_ready !== exp_ready) begin
            errors++;
            $error("[SCB] cyc %0d cache_ready=%b expected %b", it.cyc, it.cache_ready, exp_ready);
        end
        if (!it.cache_ready) stalls++;

        exp_mem_req = p_stg2_miss && !mshr_tfull;
        if (it.mem_req_valid !== exp_mem_req) begin
            errors++;
            $error("[SCB] cyc %0d mem_req_valid=%b expected %b", it.cyc, it.mem_req_valid, exp_mem_req);
        end else if (exp_mem_req && (it.mem_req_addr !== {p_stg2_tag, p_stg2_idx, 4'h0})) begin
            errors++;
            $error("[SCB] cyc %0d mem_req_addr=%h expected %h", it.cyc, it.mem_req_addr, {p_stg2_tag, p_stg2_idx, 4'h0});
        end

        if (it.out_valid) begin
            if (exp_q.size() == 0) begin
                errors++;
                $error("[SCB] cyc %0d out_valid with no outstanding read", it.cyc);
            end else begin
                e = exp_q.pop_front();
                if (it.out_hit !== e.hit) begin
                    errors++;
                    $error("[SCB] cyc %0d addr %08h hit=%b expected %b", it.cyc, e.addr, it.out_hit, e.hit);
                end else if (e.hit) begin
                    if (it.out_way !== e.way) begin
                        errors++;
                        $error("[SCB] cyc %0d addr %08h way=%b expected %b", it.cyc, e.addr, it.out_way, e.way);
                    end
                    if (it.out_rdata !== e.data) begin
                        errors++;
                        $error("[SCB] cyc %0d addr %08h DATA MISMATCH exp=%h act=%h", it.cyc, e.addr, e.data, it.out_rdata);
                    end
                end
            end
        end

        pred_vd = 0;
        if (it.req_valid) begin
            for (int w = 0; w < 4; w++)
                if (it.way[w] && mv[idx][w] && md[idx][w]) pred_vd = 1;
            vd_checks++;
            if (pred_vd) vd_ones++;
            if (it.victim_dirty !== pred_vd) begin
                errors++;
                $error("[SCB] cyc %0d victim_dirty=%b expected %b (set %0d way %b)", it.cyc, it.victim_dirty, pred_vd, idx, it.way);
            end
        end

        next_stg2_miss = 0;
        next_stg2_tag  = 0;
        next_stg2_idx  = 0;
        next_stg2_way  = 0;

        if (it.req_valid && it.cache_ready) begin
            if (!it.req_we) begin
                hw  = 0;
                hwi = -1;
                for (int w = 0; w < 4; w++) begin
                    if (mv[idx][w] && mt[idx][w] == tag) begin
                        hw[w] = 1;
                        hwi   = w;
                    end
                end
                e      = new();
                e.hit  = (hw != 0);
                e.way  = hw;
                e.addr = it.addr;
                e.data = (hwi >= 0) ? mdat[idx][hwi] : '0;
                exp_q.push_back(e);
                reads++;
                if (e.hit) begin
                    hits++;
                end else begin
                    misses++;
                    next_stg2_miss = 1;
                    next_stg2_tag  = tag;
                    next_stg2_idx  = idx[7:0];
                    next_stg2_way  = it.way;
                end

                cov.s_op = OP_READ; cov.s_idx = idx[7:0]; cov.s_way = it.way; cov.s_mask = it.wmask;
                cov.s_hit = e.hit; cov.s_vd = pred_vd;
                cov.cg_req.sample();
                if (e.hit) begin
                    cov.s_way = hw;
                    cov.cg_rd.sample();
                    if (lw_ok[idx][hwi]) begin
                        cov.s_d = it.cyc - lw_cyc[idx][hwi];
                        cov.cg_raw.sample();
                        if (cov.s_d == 1) fwd_cases++;
                    end
                end else begin
                    cov.cg_rd.sample();
                end
            end else begin
                writes++;
                cov.s_op = it.req_fill ? OP_FILL : OP_WRITE; cov.s_idx = idx[7:0]; cov.s_way = it.way;
                cov.s_mask = it.wmask; cov.s_hit = 0; cov.s_vd = pred_vd;
                cov.cg_req.sample();
                if (it.req_fill) begin
                    for (int w = 0; w < 4; w++) begin
                        if (it.way[w]) begin
                            mv[idx][w]     = 1;
                            md[idx][w]     = 0;
                            mt[idx][w]     = tag;
                            mdat[idx][w]   = it.wdata;
                            lw_cyc[idx][w] = it.cyc;
                            lw_ok[idx][w]  = 1;
                        end
                    end
                end else begin
                    for (int w = 0; w < 4; w++) begin
                        if (it.way[w] && mv[idx][w] && (mt[idx][w] == tag)) begin
                            md[idx][w] = 1;
                            for (int k = 0; k < 4; k++)
                                if (it.wmask[k]) mdat[idx][w][k*32 +: 32] = it.wdata[k*32 +: 32];
                            lw_cyc[idx][w] = it.cyc;
                            lw_ok[idx][w]  = 1;
                        end
                    end
                end
            end
        end

        if (p_stg2_miss && !mshr_tfull) begin
            mshr_v[it.mem_req_id] = 1;
            mshr_t[it.mem_req_id] = p_stg2_tag;
            mshr_i[it.mem_req_id] = p_stg2_idx;
            mshr_w[it.mem_req_id] = p_stg2_way;
            mshr_allocs++;
        end

        if (it.mem_fill_valid) begin
            fi = mshr_i[it.mem_fill_id];
            ft = mshr_t[it.mem_fill_id];
            fw = mshr_w[it.mem_fill_id];
            mshr_v[it.mem_fill_id] = 0;
            for (int w = 0; w < 4; w++) begin
                if (fw[w]) begin
                    mv[fi][w]     = 1;
                    md[fi][w]     = 0;
                    mt[fi][w]     = ft;
                    mdat[fi][w]   = it.mem_fill_data;
                    lw_cyc[fi][w] = it.cyc;
                    lw_ok[fi][w]  = 1;
                end
            end
            mshr_fills++;
        end

        p_stg2_miss = next_stg2_miss;
        p_stg2_tag  = next_stg2_tag;
        p_stg2_idx  = next_stg2_idx;
        p_stg2_way  = next_stg2_way;
    endfunction

    function void report();
        $display("---------------- L2 SCOREBOARD ----------------");
        $display(" reads=%0d (hit=%0d miss=%0d) writes/fills=%0d", reads, hits, misses, writes);
        $display(" MSHR allocs=%0d fills=%0d stalls=%0d", mshr_allocs, mshr_fills, stalls);
        $display(" victim_dirty checks=%0d (dirty=%0d) RAW distance-1 cases=%0d", vd_checks, vd_ones, fwd_cases);
        $display(" outstanding reads at end=%0d errors=%0d", exp_q.size(), errors);
        $display(" coverage: req=%0.1f%% rd=%0.1f%% raw=%0.1f%%",
            cov.cg_req.get_inst_coverage(), cov.cg_rd.get_inst_coverage(), cov.cg_raw.get_inst_coverage());
    endfunction
endclass

class l2_env;
    virtual l2_if      vif;
    mailbox #(l2_txn)  gen2drv;
    mailbox #(l2_item) mon2scb;
    l2_shadow          sh;
    l2_generator       gen;
    l2_driver          drv;
    l2_monitor         mon;
    l2_scoreboard      scb;
    int unsigned       n_rand = 3000;

    function new(virtual l2_if vif);
        this.vif = vif;
        gen2drv  = new();
        mon2scb  = new();
        sh       = new();
        gen      = new(gen2drv);
        drv      = new(vif, gen2drv, sh);
        mon      = new(vif, mon2scb);
        scb      = new(mon2scb);
    endfunction

    task run();
        fork
            drv.run();
            mon.run();
            scb.run();
        join_none
        wait (vif.rst_n === 1'b1);
        repeat (3) @(posedge vif.clk);
        gen.directed();
        gen.rand_run(n_rand);
        wait (drv.n_driven == gen.n_sent);
        repeat (40) @(posedge vif.clk);
    endtask

    function bit passed();
        return (scb.errors == 0) && (vif.sva_err == 0) && (scb.exp_q.size() == 0) &&
               (scb.hits > 0) && (scb.misses > 0) && (scb.vd_ones > 0) &&
               (scb.fwd_cases > 0) && (scb.mshr_allocs > 0) && (scb.mshr_allocs == scb.mshr_fills);
    endfunction
endclass

module tb_l2;
    logic clk   = 0;
    logic rst_n = 0;

    always #5 clk = ~clk;

    initial begin
        $dumpfile("dump.vcd");
        $dumpvars(0, tb_l2);
    end

    initial begin
        rst_n = 0;
        repeat (5) @(posedge clk);
        #1 rst_n = 1;
    end

    l2_if vif (.clk(clk), .rst_n(rst_n));

    l2_cache_4way_datapath dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .req_valid       (vif.req_valid),
        .req_we          (vif.req_we),
        .req_is_mem_fill (vif.req_is_mem_fill),
        .req_wmask       (vif.req_wmask),
        .req_addr        (vif.req_addr),
        .req_wdata       (vif.req_wdata),
        .req_way_sel     (vif.req_way_sel),
        .out_valid       (vif.out_valid),
        .out_hit         (vif.out_hit),
        .out_hit_way     (vif.out_hit_way),
        .out_rdata       (vif.out_rdata),
        .cache_ready     (vif.cache_ready),
        .victim_dirty    (vif.victim_dirty),
        .mem_req_valid   (vif.mem_req_valid),
        .mem_req_addr    (vif.mem_req_addr),
        .mem_req_id      (vif.mem_req_id),
        .mem_fill_valid  (vif.mem_fill_valid),
        .mem_fill_id     (vif.mem_fill_id),
        .mem_fill_data   (vif.mem_fill_data)
    );

    typedef struct {
        bit [1:0]    id;
        bit [127:0]  data;
        int unsigned delay;
    } fill_req_t;

    fill_req_t fill_q [$];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fill_q.delete();
            vif.mem_fill_valid <= 1'b0;
            vif.mem_fill_id    <= 2'd0;
            vif.mem_fill_data  <= 128'd0;
        end else begin
            int idx_ready;
            fill_req_t nf;
            if (vif.mem_req_valid) begin
                nf.id    = vif.mem_req_id;
                nf.data  = {$urandom, $urandom, $urandom, $urandom};
                nf.delay = 3 + ($urandom % 4);
                fill_q.push_back(nf);
            end
            for (int i = 0; i < fill_q.size(); i++) begin
                if (fill_q[i].delay > 0) fill_q[i].delay--;
            end
            idx_ready = -1;
            for (int i = 0; i < fill_q.size(); i++) begin
                if (fill_q[i].delay == 0) begin
                    idx_ready = i;
                    break;
                end
            end
            if (idx_ready >= 0) begin
                vif.mem_fill_valid <= 1'b1;
                vif.mem_fill_id    <= fill_q[idx_ready].id;
                vif.mem_fill_data  <= fill_q[idx_ready].data;
                fill_q.delete(idx_ready);
            end else begin
                vif.mem_fill_valid <= 1'b0;
            end
        end
    end

    l2_env env;

    initial begin
        env = new(vif);
        env.run();
        env.scb.report();
        $display("SVA errors = %0d", vif.sva_err);
        if (env.passed()) $display("TB1 RESULT: PASS");
        else              $display("TB1 RESULT: FAIL");
        $finish;
    end

    initial begin
        #20_000_000;
        $display("TB1 RESULT: FAIL (timeout)");
        $finish;
    end
endmodule
