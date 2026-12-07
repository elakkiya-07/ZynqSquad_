# Real-Time On-Board Cloud/Ocean Filtering on a Low-Cost FPGA

**Team ZynqSquad (M2026-157) · VConnecTech Engineering Marathon 2026 · Track: FPGA Design**
Elakkiya K (Lead), M Mohith Chandar, Aishwwarya G, Sai Aditiyaa R S, Aruna Devi K, R.M.K. Engineering College

An on-board filter for Earth-observation satellites. Every pixel of a 256 × 256 multispectral tile is labelled
cloud, water or land, the labels are counted in hardware, and the tile is dropped before it is committed to
storage when cloud + water cover at least 70% of it. Target platform: PYNQ-Z2 (Zynq-7020, XC7Z020-1CLG400C).

![System architecture](rtl_tile_gate/figures/system_architecture.png)

## Repository

| Part | What it is | Status |
|---|---|---|
| [`reference_model/`](reference_model) | Python reference model (Colab): CloudSEN12 expert cloud masks + ESA WorldCover water → per-pixel labels → 70% rule → expected keep/drop for 200 real tiles (golden reference) | Done |
| [`rtl_tile_gate/`](rtl_tile_gate) | Verilog tile decision unit and commit/drop control, self-checking testbench, Vivado results | Done: verified and implemented |
| Spectral classifier (Brevitas + FINN), DMA integration, compressor, board run | Next phase | Planned |

```
reference_model/
  cloudsen12_tile_discard.ipynb   data pipeline: load labels, build 3-class maps, tile, decide, export
  threshold_table.py              recomputes the discard table from results/tiles.csv
  requirements.txt
  results/  tiles.csv · golden_decisions.txt · labels_hex.zip · used_ids.csv · summary.txt
  figures/  hist.png · demo_tiles.png
rtl_tile_gate/
  rtl/tile_gate.v                 the gate (design source)
  sim/tb_tile_gate.v              self-checking testbench on the 200 real tiles
  constraints/timing.xdc          100 MHz clock
  results/  sim_log.txt · waveforms · utilization · timing summary
  figures/  system_architecture.png · per_tile_flow.png
```

---

## Part 1: Reference model

200 tiles (13,107,200 pixels) from 50 CloudSEN12 high-quality patches (seed 42, 47 locations); each
512 × 512 patch gives four 256 × 256 tiles.

**Label rules (one 2-bit label per pixel)**
- Cloud (2): CloudSEN12 thick or thin cloud (expert annotations)
- Water (1): ESA WorldCover 2020 class 80 (permanent water), only where the pixel is not cloud
- Land (0): everything else, including cloud shadow
- Decision: discard if `cloud + water ≥ 45,876` (= ⌈0.70 × 65,536⌉)

**Result (reference labels = ideal classifier)**

| Threshold | Cloud-only rule | Cloud + water rule |
|---|---|---|
| 60% | 34.5% | 38.5% |
| **70%** | **27.5%** (55 tiles) | **33.0%** (66 tiles) |
| 80% | 22.5% | 27.5% |

Only 15 of 200 tiles lie between 65% and 75%, where a classifier error could change the decision.

<img src="reference_model/figures/hist.png" width="48%"> <img src="reference_model/figures/demo_tiles.png" width="48%">

**Run:** open the notebook in Google Colab and run the cells in order (data is read remotely with `tacoreader`;
only the label and land-cover layers are fetched). Locally: `python reference_model/threshold_table.py reference_model/results/tiles.csv`.

---

## Part 2: RTL tile gate

**What it does.** One 2-bit label per clock (`in_valid`, `in_label`, `in_last`). Two 17-bit counters tally cloud
and water (water only if `cfg_water_en = 1`). On the last pixel it compares cloud + water (including that pixel)
with `cfg_thresh`, then on the next clock edge latches `decision`, pulses `done` and either `commit` (KEEP: flip
`buf_sel` A↔B) or `drop` (DISCARD: buffer reused), and clears the counters for the next tile.

**Verification.** `tb_tile_gate.v` streams all 200 real tiles back to back at one label per clock and checks every
decision and count against `golden_decisions.txt` and counts recomputed from the label files.

| Test | Result |
|---|---|
| T1/T2: joint rule, 200 tiles, decisions and counts | 200/200 match, 66 dropped |
| T3: cloud-only rule (`cfg_water_en = 0`) | 55 dropped (27.5%) |
| T4: threshold edge | 45,876 → DROP, 45,875 → KEEP |
| T5: tiles back to back, no gaps | pass |

**Implementation (Vivado, XC7Z020-1CLG400C, out-of-context, 100 MHz)**

| Metric | Value |
|---|---|
| LUTs (post-synthesis) | 48 (0.09%) |
| Flip-flops | 89 (0.08%) |
| WNS / WHS | +2.099 ns / +0.142 ns, all constraints met |
| Decision latency | 1 clock after the last pixel |

| Tile 0: 60.2% cloud → KEEP | Tile 2: 79.9% cloud → DROP |
|---|---|
| ![keep](rtl_tile_gate/results/waveform_tile0_keep.png) | ![drop](rtl_tile_gate/results/waveform_tile2_drop.png) |

**Run the simulation (Vivado)**
1. Add `rtl/tile_gate.v` as a design source and `sim/tb_tile_gate.v` as a simulation source.
2. Unzip `reference_model/results/labels_hex.zip`; set `DATA_DIR` and `GOLD_FILE` at the top of the testbench
   to the `labels` folder and `golden_decisions.txt` (forward slashes).
3. Run Behavioral Simulation, then `run all` in the Tcl console. Expected last line: `PASS: all tests passed (T1-T5)`.

For synthesis, add `constraints/timing.xdc`, set `tile_gate` as top and add `-mode out_of_context` to the
synthesis options.

---

## Data sources and licences

- CloudSEN12 (Aybar et al., Sci. Data 2022), CC BY-NC-SA 4.0. Label files in `reference_model/results/` are
  derived from it and shared under the same licence for non-commercial research use.
- ESA WorldCover 10 m 2020 v100 (Zanaga et al., 2021), CC BY 4.0.
