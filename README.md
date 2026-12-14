# Non-Blocking Multi-Level Cache Subsystem with AXI4-Full Wrapper

Synthesizable Verilog-2001/SystemVerilog cache hierarchy combining a direct-mapped write-back L1 cache, a 3-stage phased-access 4-way non-blocking L2 cache with 4-entry MSHRs, an area-efficient Tree-PLRU replacement unit, a Gray-encoded controller FSM, and an AXI4-Full 4-beat burst wrapper.

[![Run L2 SV Verification on EDA Playground](https://img.shields.io/badge/EDA%20Playground-L2%20SV%20Verification-blue?style=for-the-badge)](https://www.edaplayground.com/x/YXQE)
[![Run Sub-Units Suite on EDA Playground](https://img.shields.io/badge/EDA%20Playground-Sub--Units%20Test%20Suite-brightgreen?style=for-the-badge)](https://www.edaplayground.com/x/L4kD)

---

## System Architecture

```mermaid
flowchart LR
    CPU[CPU Master] <-->|AXI4-Full Slave<br/>32-bit, 4-Beat INCR| AXI[AXI4-Full Cache Wrapper]
    AXI <-->|128-bit Line Interface| FSM[Gray-Coded Controller FSM<br/>+ MSHR Control]
    FSM <--> L1[L1 Direct-Mapped Cache<br/>64 Sets x 128-bit = 1 KB]
    FSM <--> L2[L2 4-Way Pipelined Cache<br/>256 Sets x 4 Ways = 16 KB<br/>4-Entry Non-Blocking MSHRs]
    L2 <--> PLRU[4-Way Tree-PLRU<br/>3 bits/set = 768 FFs]
    AXI <-->|AXI4-Full Master<br/>4-Beat Evict / Refill| DRAM[Main Memory / DRAM]
```

---

## Design Decisions & PPA Optimizations

| Module | File | Key Engineering Decisions & Optimizations |
| :--- | :--- | :--- |
| **L1 Cache** | [`rtl/l1_cache_direct_mapped.v`](rtl/l1_cache_direct_mapped.v) | • **Single-cycle combinational hit** for minimum CPU read latency.<br>• **32-bit lane write-masking (`req_wmask[3:0]`)** avoids read-modify-write overhead on partial stores.<br>• **Synchronous writes + dirty eviction address reconstruction** prevent glitch-induced SRAM corruption. |
| **L2 Cache Datapath** | [`rtl/l2_cache_4way_datapath.v`](rtl/l2_cache_4way_datapath.v) | • **3-Stage Phased Access (Power):** Stage 1 reads Tag SRAMs only → Stage 2 compares tags → Stage 3 reads only the matched Data SRAM way, eliminating ~75% wasted Data SRAM reads.<br>• **4-Entry Non-Blocking MSHRs (Performance):** Supports hits-under-miss and out-of-order DRAM fills using 2-bit transaction IDs instead of 32-bit return comparators.<br>• **SRAM-Friendly Coding (Area):** Tag/Data arrays intentionally omit resets so synthesis infers dense BRAM/SRAM macros instead of flip-flops. |
| **Tree-PLRU** | [`rtl/tree_plru_4way.v`](rtl/tree_plru_4way.v) | • **62.5% Flip-Flop Reduction:** Uses 3 decision bits/set (**768 FFs** for 256 sets) vs. True LRU's 8 bits/set (2,048 FFs).<br>• **Zero Comparators (Timing):** Eviction uses a 2-level 2:1 mux walk instead of 4 parallel age comparators.<br>• **Empty-way fill priority** avoids premature evictions while invalid ways exist. |
| **Controller FSM** | [`rtl/cache_controller_fsm.v`](rtl/cache_controller_fsm.v) | • **Gray-Encoded 6-State FSM:** Single-bit state transitions reduce switching glitches and simplify STA.<br>• **Latch-Free Combinational Logic:** Explicit default assignments at block entry guarantee clean synthesis.<br>• **Asynchronous MSHR Fill Path:** Resolves returning memory fills immediately regardless of FSM state; priority encoder allocates free MSHR slots in one cycle. |
| **AXI4-Full Wrapper** | [`rtl/axi4_full_cache_wrapper.v`](rtl/axi4_full_cache_wrapper.v) | • **5-Channel Decoupled AXI4-Full:** Packs/unpacks 128-bit lines over a 32-bit bus in a single 4-beat `INCR` burst (75% fewer address phases than AXI4-Lite).<br>• **Registered `s_axi_awready` (STA):** Decouples ready/valid handshaking to eliminate combinational timing loops across the CPU interface. |

> Architectural trade-offs & interview deep-dive: [`docs/design_notes.md`](docs/design_notes.md)

---

## Verification Architecture

### 1. L2 Non-Blocking SystemVerilog OOP Testbench ([`tb/tb_l2.sv`](tb/tb_l2.sv))
* **Layered OOP Environment:** `l2_if` with `drv_cb`/`mon_cb` clocking blocks (race-free `#1step` sampling / `#1` driving) and `DRV`/`MON` modports, constrained-random `l2_txn`, shadow legalizer (`l2_shadow`), `cache_ready`-aware driver, passive monitor, cycle-accurate golden scoreboard (`l2_scoreboard`), and out-of-order DRAM MSHR fill responder.
* **Directed + Random Stress:** Directed Read-After-Write (RAW) distance 1–4 matrix across 7 write masks, back-to-back partial-write merging, dirty victim checks, plus **3,000 constrained-random transactions** weighted 70% onto 4 hot sets.
* **7 Concurrent SVA Protocol Assertions:** Exact 2-cycle read latency (gated by `cache_ready`), zero spurious `out_valid`, `out_hit -> out_valid`, `$onehot(out_hit_way)`, zero-clean miss outputs, and X/Z checks on control and hit data.
* **3 Functional Covergroups:** Operation × way cross, operation × write-mask cross, hot/cold sets, read hit/miss × way, and RAW distance bins (`d1`, `d2`, `d3`, `far`).

### 2. Multi-Module Unit Test Suite ([`tb/tb_modules_unit.v`](tb/tb_modules_unit.v))
* Self-checking directed verification covering **L1** (cold miss, fill hit, word-masked dirty write, eviction address), **Tree-PLRU** (empty-way priority + full 4-way tree rotation), **Controller FSM** (L1 hit, non-blocking MSHR allocation, async fill), and **AXI4-Full Wrapper** (4-beat CPU write + `BRESP`, 4-beat read hit + `RLAST`, 4-beat dirty eviction burst to DRAM).

---

## Simulation Results

```text
=== Run A: L2 Cache SV Verification (Synopsys VCS / Aldec Riviera-PRO) ===
---------------- L2 SCOREBOARD ----------------
#  reads=1405 (hit=744 miss=661) writes/fills=1687
#  MSHR allocs=661 fills=661 stalls=713
#  victim_dirty checks=3559 (dirty=617) RAW distance-1 cases=22
#  outstanding reads at end=0 errors=0
#  coverage: req=94.0% rd=100.0% raw=100.0%
# SVA errors = 0
# TB1 RESULT: PASS

=== Run B: Subsystem Unit Suite (Icarus Verilog 12.0) ===
[UNIT 1] L1 Direct-Mapped Cache checked
[UNIT 2] Tree-PLRU Replacement Policy checked
[UNIT 3] Cache Controller FSM + MSHR checked
[UNIT 4] AXI4-Full Cache Wrapper checked
UNIT SUITE RESULT: PASS (0 errors)
```

---

## Waveform Captures (EPWave)

### L2 Non-Blocking MSHR Allocations & Out-of-Order Fills
*Shows concurrent misses (`0001_4020`, `0001_34c0`, `0001_0000`, `0001_5010`) allocating MSHR IDs `0 → 1 → 2 → 3`, out-of-order memory fills returning (`mem_fill_id` = `1`, `0`), and single-cycle `cache_ready` backpressure during SRAM fill writes.*

![L2 Non-Blocking MSHR Waveform](docs/l2_mshr_waveform.jpg)

### AXI4-Full 4-Beat CPU Write & Master Dirty Eviction Burst
*Shows 4-beat Slave write at `0x3000` with `s_axi_wlast` and `s_axi_bvalid/bready` handshake, followed by `cache_evict_valid` triggering a 4-beat Master `INCR` eviction burst at `0x7000` (`9abc_def0` → `cafe_babe`) and `cache_evict_ready` completion.*

![AXI4-Full Burst Waveform](docs/axi4_burst_waveform.jpg)

---

## Run Live in Browser (Zero Setup)

1. **L2 SystemVerilog OOP + SVA + Coverage:** Open [EDA Playground (`YXQE`)](https://www.edaplayground.com/x/YXQE) → click **Run**.
2. **L1, Tree-PLRU, FSM & AXI4 Unit Suite:** Open [EDA Playground (`L4kD`)](https://www.edaplayground.com/x/L4kD) → click **Run**.
