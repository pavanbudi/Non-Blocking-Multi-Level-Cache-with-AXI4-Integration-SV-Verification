```markdown
# Architectural Trade-Offs & Design Notes

Concise rationale behind the major microarchitectural choices in this cache subsystem.

## 1. Why Full AXI4 Instead of APB, AHB, or AXI4-Lite?
| Protocol | Bottleneck in a 128-bit Cache Subsystem |
| :--- | :--- |
| **APB** | Unpipelined 2-cycle transfers with no burst support; stalls on every refill/eviction. |
| **AHB / AHB-Lite** | Shared single-pipeline bus; cannot overlap dirty evictions with refill fetches. |
| **AXI4-Lite** | Strictly 1 beat/transaction; moving one 128-bit line needs 4× address/response phases. |
| **AXI4-Full (Chosen)** | 5 decoupled channels (`AW`, `W`, `B`, `AR`, `R`) + 4-beat `INCR` bursts transfer a full 128-bit line in one address phase. |

## 2. Why 3-Stage Phased Access in L2?
* **Trade-off:** Adds 1 cycle of hit latency vs. parallel tag+data access.
* **Benefit:** Reads all 4 Tag SRAMs in Stage 1, matches in Stage 2, and activates **only 1 of 4 Data SRAM ways** in Stage 3—cutting Data SRAM dynamic power by ~75% and isolating tag comparison from SRAM reads for cleaner Static Timing Analysis (STA).

## 3. Why Tree-PLRU Over True LRU?
* **Storage:** 3 bits/set (768 FFs for 256 sets) vs. 8 bits/set (2,048 FFs) — **62.5% area reduction**.
* **Timing:** 2-level 2:1 mux tree with zero comparators vs. four parallel 2-bit equality comparators.
* **Honest Trade-off:** Approximate recency tracking can rarely pick a non-strict-LRU victim, which is an accepted PPA trade-off in 4-way+ caches.

## 4. Why 2-Bit MSHR Transaction IDs?
* Instead of comparing 32-bit returning DRAM addresses against all 4 MSHR slots (deep XOR + AND comparator trees), tagging requests with a 2-bit `mem_req_id` allows direct O(1) indexing on out-of-order returns (`mem_fill_id`), saving area, power, and critical-path delay.

## 5. Why Register `s_axi_awready` in the AXI4 Wrapper?
* Driving `s_axi_awready` sequentially inside `always @(posedge aclk)` breaks combinational `VALID -> READY` timing loops across the CPU-to-wrapper boundary and explicitly holds the channel disabled (`0`) during reset. All other Slave `READY` signals default to `0` automatically when the FSM resets to `IDLE`.

## 6. Why Gray Encoding & Serialized L1 Write-Back in the FSM?
* **Gray Encoding:** Only 1 state bit flips on adjacent transitions, minimizing multi-bit routing skew glitches.
* **Serialized `L1_WRITE_BACK`:** Avoids adding a deep eviction FIFO + complex forwarding muxes for a rare event (<10% L1 miss rate × dirty fraction), preserving strict data integrity and clean STA.

## 7. Known Scope & Next Enhancements
* Add **RAW hazard forwarding** in L2 (currently handled cleanly via `cache_ready` stall).
* Add **SECDED ECC / Parity** on tag, dirty, and data arrays for soft-error resilience.
* Extend `tb_l2.sv` into a full **UVM environment** (`uvm_agent`, `uvm_scoreboard`, `uvm_subscriber`).
