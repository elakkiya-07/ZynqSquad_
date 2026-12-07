# On-Board Cloud and Water Tile Filtering on a Zynq-7020

Team ZynqSquad (Team ID M2026-157), VConnecTech Engineering Marathon 2026, FPGA Design track
R.M.K. Engineering College: Elakkiya K (lead), M Mohith Chandar, Aishwwarya G, Sai Aditiyaa R S, Aruna Devi K

## 1. Overview

Earth-observation satellites capture more imagery than they can send to the ground in their short ground-station
passes, and a large share of it is cloud or open sea. This project builds a filter for the PYNQ-Z2
(Zynq-7020) that labels each pixel of a 256 x 256 tile as cloud, water or land, counts the labels in hardware,
and decides before the tile is committed to storage whether to keep it. A tile is dropped when cloud plus water
cover at least 70% of it (45,876 of 65,536 pixels). The threshold and whether water counts are register
settings, so the policy can be changed without a new bitstream.

![System architecture](rtl_tile_gate/figures/system_architecture.png)

## 2. Current status

| Component | Status | Evidence |
|---|---|---|
| Python reference model on real Sentinel-2 data | Complete | `reference_model/` |
| RTL tile gate (decision unit + commit/drop control) | Complete: simulated, synthesized, implemented | `rtl_tile_gate/` |
| Spectral classifier (PyTorch, Brevitas, FINN) | Not started | Implementation phase |
| DMA integration, compressor, PYNQ driver | Not started | Implementation phase |
| On-board run and power measurement | Not started | Implementation phase |

The classifier does not exist yet. In this repository the per-pixel labels come from expert annotations, and
the gate is verified against them. The classifier will later produce the same 2-bit labels and will be scored
against the same reference.

## 3. Repository structure

```
reference_model/
    cloudsen12_tile_discard.ipynb   builds labels, tiles, decisions and testbench input files
    threshold_table.py              recomputes the discard table from results/tiles.csv
    requirements.txt                Python dependencies
    results/                        tiles.csv, golden_decisions.txt, labels_hex.zip, used_ids.csv, summary.txt
    figures/                        hist.png, demo_tiles.png
rtl_tile_gate/
    rtl/tile_gate.v                 design source
    sim/tb_tile_gate.v              self-checking testbench
    constraints/timing.xdc          100 MHz clock constraint
    results/                        sim_log.txt, waveforms, utilization and timing reports
    figures/                        system_architecture.png, per_tile_flow.png
```

## 4. Requirements

| Part | Tools |
|---|---|
| Reference model | Google Colab or Python 3.10+, packages in `reference_model/requirements.txt` (tacoreader 0.5.3, rasterio, numpy, pandas, matplotlib) |
| RTL | AMD Vivado Design Suite with the xsim simulator |
| Target device | XC7Z020-1CLG400C (PYNQ-Z2) |

## 5. Part 1: Reference model

### What it does

1. Selects 50 high-quality patches from CloudSEN12 L1C (random seed 42, 47 locations). Only the expert cloud
   mask and the ESA WorldCover layer are read; the multispectral bands are not downloaded.
2. Assigns one label per pixel:
   - cloud (2): thick or thin cloud in the expert mask
   - water (1): WorldCover class 80 (permanent water), where the pixel is not cloud
   - land (0): everything else, including cloud shadow
3. Splits each 512 x 512 patch into four 256 x 256 tiles, giving 200 tiles (13,107,200 pixels).
4. Applies the rule `cloud + water >= 45,876` and records the decision for each tile.
5. Writes the expected decisions (`golden_decisions.txt`) and one label file per tile (`tile_XXX.hex`,
   65,536 lines, one hex digit per pixel in raster order) for the RTL testbench.

### How to run

Open `cloudsen12_tile_discard.ipynb` in Google Colab and run the cells in order. The first cell installs the
dependencies. Outputs are written to `/content/out/` and zipped as `out.zip`.

To regenerate the table below from the saved results:

```
python reference_model/threshold_table.py reference_model/results/tiles.csv
```

### Result

Share of the 200 tiles that are discarded:

| Threshold | Cloud only | Cloud + water |
|---|---|---|
| 60% | 34.5% | 38.5% |
| 70% (design point) | 27.5% (55 tiles) | 33.0% (66 tiles) |
| 80% | 22.5% | 27.5% |

Counting water discards 11 more tiles at the design point. 15 tiles lie between 65% and 75% coverage, which is
the range where a classifier error could change the decision. Because the labels are expert annotations, these
figures are an upper bound for what a trained classifier can reach.

<img src="reference_model/figures/hist.png" width="49%"> <img src="reference_model/figures/demo_tiles.png" width="49%">

## 6. Part 2: RTL tile gate

### Interface

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk`, `rst` | in | 1 | clock, synchronous active-high reset |
| `in_valid` | in | 1 | a label is present this cycle |
| `in_label` | in | 2 | 0 land, 1 water, 2 cloud |
| `in_last` | in | 1 | last pixel of the tile |
| `cfg_thresh` | in | 17 | discard threshold, 45,876 for 70% |
| `cfg_water_en` | in | 1 | 1: water counts toward discard |
| `cloud_cnt`, `water_cnt` | out | 17 | final counts of the last completed tile |
| `decision` | out | 1 | 1 discard, 0 keep |
| `done`, `commit`, `drop` | out | 1 | one-cycle pulses at the end of a tile |
| `buf_sel` | out | 1 | buffer for the next tile (A = 0, B = 1) |
| `keep_total`, `drop_total` | out | 8 | running tile counts |

### Operation

Two 17-bit counters accumulate cloud and water labels, one label per clock. On the cycle that carries
`in_last`, the comparison uses the counts including that final pixel. On the next clock edge the module latches
the counts and the decision and pulses `done`. A kept tile pulses `commit` and toggles `buf_sel`, so the next
tile is written to the other buffer. A discarded tile pulses `drop` and leaves `buf_sel` unchanged, so its
buffer is overwritten. The counters clear in the same cycle, and the next tile can start immediately.

### Verification

`tb_tile_gate.v` reads each `tile_XXX.hex` with `$readmemh`, streams the 200 tiles back to back at one label per
clock, and compares every decision and both counts with `golden_decisions.txt` and with counts recomputed from
the label files.

| Test | Check | Result |
|---|---|---|
| T1 | decisions vs golden file, joint rule | 200/200, 66 discarded |
| T2 | cloud and water counts per tile | all exact |
| T3 | cloud-only rule (`cfg_water_en = 0`) | 55 discarded |
| T4 | threshold boundary, synthetic tiles | 45,876 discard, 45,875 keep |
| T5 | no idle cycles between tiles | pass |

The testbench was also run against a copy of the design with `>=` changed to `>`; T4 failed as expected.
Console output: `rtl_tile_gate/results/sim_log.txt`.

| Tile 0, 60.2% cloud: keep | Tile 2, 79.9% cloud: discard |
|---|---|
| ![keep](rtl_tile_gate/results/waveform_tile0_keep.png) | ![drop](rtl_tile_gate/results/waveform_tile2_drop.png) |

### Implementation

Vivado, XC7Z020-1CLG400C, out-of-context synthesis and implementation, 10 ns clock:

| Metric | Value |
|---|---|
| LUTs (post-synthesis) | 48 of 53,200 (0.09%) |
| Flip-flops | 89 of 106,400 (0.08%) |
| Worst negative slack | +2.099 ns |
| Worst hold slack | +0.142 ns |
| Decision latency | 1 clock after the last pixel |

Reports: `rtl_tile_gate/results/utilization_xc7z020.png`, `rtl_tile_gate/results/timing_summary_100mhz.png`.

### How to run

1. Create a Vivado RTL project for part `xc7z020clg400-1`.
2. Add `rtl/tile_gate.v` as a design source and `sim/tb_tile_gate.v` as a simulation source.
3. Unzip `reference_model/results/labels_hex.zip`. At the top of the testbench, set `DATA_DIR` to the extracted
   `labels` folder and `GOLD_FILE` to `reference_model/results/golden_decisions.txt`, using forward slashes.
4. Run Behavioral Simulation, then enter `run all` in the Tcl console. The run ends with
   `PASS: all tests passed (T1-T5)`.
5. For synthesis, add `constraints/timing.xdc`, set `tile_gate` as top, add `-mode out_of_context` under
   Synthesis settings, and run implementation.

## 7. Limitations

- Pixel labels come from expert annotations, not from a classifier. Classifier accuracy and false-discard rate
  are not yet measured.
- Water labels come from a fixed 2020 land-cover map and include only permanent water.
- The reference uses 200 tiles from 50 patches. Classifier training will use a larger set split by location.
- Resource and timing figures cover the gate alone, not the full system.

## 8. Next steps

1. Train the spectral classifier and two baselines (plain first layer, RGB only) on CloudSEN12, then quantize to
   4 bits with Brevitas and build the accelerator with FINN.
2. Add an AXI4-Lite register interface to the gate and connect it to the AXI DMA and buffer addressing.
3. Add the lossless compressor (Vitis HLS) for kept tiles.
4. Run the 200 reference tiles on the PYNQ-Z2 and measure throughput, false-discard rate and power.

## 9. Data sources and licences

- CloudSEN12: C. Aybar et al., Scientific Data, 2022. CC BY-NC-SA 4.0. The files in `reference_model/results/`
  are derived from it and are shared under the same licence for non-commercial research use.
- ESA WorldCover 10 m 2020 v100: D. Zanaga et al., 2021. CC BY 4.0.
