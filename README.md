# UAV-GCS Adaptive Secure Communications System

**Course:** 50076 (HIT) capstone | **Semester:** 2026-27 A
**Students:** Adi Suliman, Bar Dvir Hassan
**Supervisor:** Golan Ein-Tzvi
**Platform:** MATLAB R2026a + Simulink (Communications, DSP System, Signal Processing, Deep Learning, Statistics and Machine Learning, Parallel Computing toolboxes)
**Status (2026-10-03):** v7 code ready (DECISIONS.md D73); the v6 and v7 full runs are in progress. The overview describes v7; the results sections below are still those of v4/v5 and will be replaced by the v7 results.

---

## Overview

A closed-loop simulation of the command uplink from a ground control station (GCS) to a small UAV under electronic-warfare threats. A Simulink link model, validated against theory, generates its own labeled data; a CNN on the spectrogram plus link measurements detects the threat and flags threats it has never seen; a decision layer (expert rule, a class table and a Double DQN with a safety shield) chooses a countermeasure; and every policy is compared on measured frames of the real link that were never used in training.

- **Link:** GCS → UAV command uplink, QPSK, 1 Msym/s, RRC (roll-off 0.25, span 10, 4 samples/symbol), 1032-bit frames, 2.4 GHz. Each frame has a quiet slot, short and long training and pilot blocks. Rician K drawn per flight (−5 to 20 dB), sum-of-sinusoids Doppler fading for 0–161 km/h on a tapped delay line (RMS delay spread drawn per flight for our signal and every interferer, Rodriguez-Pineiro et al.), hover in wind and banked turns at measured bank angles and yaw rates, the GCS direction drawn per flight. The GCS is an AD9361-class radio on a tracked 12 dBi antenna under the 10.2 dBm licence-exempt e.i.r.p. cap (10 dBm in any 1 MHz); the UAV has two, three or four spatially separated omni antennas (profiles 2, 1, 3), each with its own airframe loss.
- **Receiver:** a real receiver: timing and frequency synchronization from the training, channel estimation from the training and the pilots, decision-directed passes; MRC combining, adaptive MMSE combining as the spatial countermeasure (nulls an interferer arriving from another direction). The ideal receiver (known timing, frequency and symbols) remains only as the validation reference. Everything the detector and the decision layer see is measured at the receiver: CRC-32 packet check, BER estimated from the combiner output, SINR and envelope correlation against the receiver's own decisions, interference over thermal, the spatial coherence of the quiet slot, the predicted MMSE gain and direction of the interference from the channel estimator, and the deepest dip of each antenna's channel gain. Between our frames (one per 20 ms decision cycle) the receiver is idle and reads each antenna's RSSI there (a sample every 54 us, 128 us average, 1 dB steps, as the CC2420 Grimaldi et al. read; the antenna's ±2 dB calibration error), so it sees what is on the air for the whole cycle: packets, sweeps, bursts and their lengths, timing and levels feed the temporal fusion, and the gated threats (WLAN, sweeping jammer) are labelled per decision cycle, while on the air anywhere in it (D85).
- **Threats (10 + clean link):** jamming, reactive jamming, sweeping jammer, tone jamming, noise burst, spoofing (a counterfeit GCS), benign interference (WLAN traffic), path loss, antenna fault (open connector), airframe shadowing; eight severity levels in the detector dataset, five in the decision layer; ten pairs and four triples of threats. Every interferer reaches the array from its own direction, drawn per seeded run (flight geometry).
- **Countermeasures (36 configurations):** one choice per domain (Liu et al.'s combined action): frequency (none, channel switch, frequency diversity) × space (none, spatial diversity with MMSE) × link budget (none, rate reduction, power control, FEC with interleaving, rate + power, power + FEC).

---

## Repository structure

```
├── startup.m                # runs when MATLAB starts in this folder: puts code/ on the path
├── code/
│   ├── main.m               # pipeline entry point: RUN flags, phases A to DASH, logs to logs/
│   ├── run_stage.m          # one or more stages by name, logged, with a smoke mode
│   ├── disk_guard.m         # empties Simulink's run data after every simulation, guards free disk space
│   ├── link/                # link model, threats, countermeasures, receiver measurements, PHY validation
│   │                        #   init_params, build_threat_model, apply_countermeasure, extract_closed_loop_frames,
│   │                        #   link_seed, interferer_aoa, link_budget_table, validate_phy
│   ├── detection/           # dataset, detector, unknown-threat scores
│   │                        #   run_dataset_sweep, extract_spectrograms, prepare_data, link_features, train_detector,
│   │                        #   eval_detector, eval_unseen_snr, compare_architectures, fit_ood_model, ood_score_set,
│   │                        #   eval_ood_detection, detect_scores
│   ├── decision/            # frame pools, environment, policies, DQN training and evaluation
│   │                        #   build_policy_pools, pool_cell, link_env, policy_*, rule_based_policy, dqn_agent,
│   │                        #   train_dqn, dqn_train_run, evaluate_policies, experiment_combo_generalization,
│   │                        #   decision_config
│   ├── evaluation/          # survivability map, latency, KPIs, dashboard, bootstrap
│   ├── gui/                 # operator console demo_gui.m; gui/viz3d/ the Unreal 3D view (D57, D58)
│   ├── tests/               # unit tests: runtests('code/tests')
│   ├── diagnostics/         # one-off investigation scripts
│   ├── dev/                 # dev-flight scripts behind the receiver's and the coded link's thresholds (D77-D79);
│   │                        #   outputs to tempdir/uav_gcs_dev, never data/ or results/
│   └── legacy/              # replaced code kept for the record (not on the path)
├── docs/
│   ├── DECISIONS.md         # decision record D1–D61 (why every design choice was made)
│   ├── PROJECT_LOG.md       # execution log: runs, results, fixes
│   ├── ROADMAP.md           # plan and status by phase
│   └── LITERATURE.md        # what each source of the proposal contributes
├── models/  params.mat      # Simulink link models and link parameters (built by the code, kept in git)
└── data/  results/  logs/   # generated by the pipeline (results/ holds the last complete run)
```

**legacy/** holds code that newer decisions replaced: the CNN-LSTM detector study (D13) and the one-shot decision scripts of D39, replaced in D44–D46 by `evaluate_policies.m`, `measure_latency.m` and the `policy_*` files.

---

## Quick start

1. MATLAB R2026a with Simulink, Communications, DSP System, Deep Learning and Statistics toolboxes; Parallel Computing for the frame pools.
2. Open MATLAB in the repository folder: `startup.m` puts `code/` on the path.
3. Full pipeline: `matlab -batch "main"` from the repository folder. The flags at the top of `code/main.m` choose the stages.
4. Single stages: `matlab -batch "run_stage('B2','B3')"`; `run_stage('smoke', ...)` runs a reduced version to check the chain. A full run takes about 6-7.2 days per profile, about 14.4-19.0 days for the three profiles (docs/DECISIONS.md, "Cost and resources, re-derived (2026-10-16)").
5. Unit tests: `runtests('code/tests')`.
6. Operator console: start from an exported bundle: `export_gui_bundle` after the pipeline, then `demo_gui('rx<n>')` (the profile's bundle in `profiles/`). The console starts only in a folder holding the `gui_bundle.marker` that `export_gui_bundle` writes (it writes `params.mat` into its folder); `demo_gui('', 'dev')` starts it elsewhere, for development.
7. 3D view (Simulink 3D Animation and UAV Toolbox): `v3d_live` for the live console, `v3d_videos` for the defense videos.
8. Every run writes its console output to `logs/`. `disk_guard` stops a run before the drive falls below 150 GB free.

| Stage | What it does | Time, profile 1 (RTX 4070) |
|---|---|---|
| A4v `validate_phy` | BER vs theory: AWGN, Rician, MRC 2 and 3 antennas, correlated branches; MMSE under jamming; seeds | ~6-8 h |
| A5–A6 | 43,200 frames from 2,160 seeded sub-runs; spectrograms and 23 link features | A5 ~3.6-4 h, A6 ~35 min |
| B1–B3a | split by sub-run, detector training, test evaluation with bootstrap intervals; architecture comparison | B1 ~4 min, B2 ~20-35 min, B3 ~2 min, B3a ~45-75 min |
| B4, OOD, B4s | detector at unseen Eb/N0; leave-one-threat-out unknown-threat study, score selection, new-threat learning; detector at unseen severities | ~40-50 min + 3.7-4 h + 20-35 min |
| C1p | frame pools: every scenario × configuration × Eb/N0 × geometry through the real link | ~90-105 h |
| C1c, C1d | clean link on 100 new geometries per Eb/N0 (validation and test sets, KPI 6); path-loss drop threshold | C1c ~11-13 h |
| C2, C2e | DQN training (2 monitors × 2 false-switch penalties × 2 discount factors × 3 seeds, and 2 reward-weight retrains); every policy on the test pools | C2 ~12 h, C2e ~0.5-1.5 h |
| C2g | combined threats never trained on: DQN retrained without each combination | ~3.6 h |
| SURV, SURV3 | survivability map; 2 vs 3 antennas vs relay path | SURV ~2.6-4.2 h, SURV3 ~3.6-6 h |
| LAT, KPI, DASH | latency per decision cycle, proposal KPIs, dashboard | LAT ~1-6 min |

---

## Method

### Link validation (D41)
`validate_phy.m` compares the simulated BER with closed-form results (AWGN; the MGF method of Alouini & Goldsmith for Rician branches; the MGF of the non-central quadratic form of Ramírez-Espinosa et al. for correlated branches): pass when the gap is within 0.3 dB or two standard errors over 20 channel realizations. It also checks MMSE against MRC under a 10 dB jammer and that equal seeds reproduce the same run. `main.m` stops if the validation fails.

### Dataset (D42, D45, D59)
8 threats × 5 severity levels × 6 Eb/N0 (0–10 dB) × 8 seeded sub-runs × 20 frames, plus the clean link: 43,200 frames. Each sub-run has its own seed (fading, interferer direction, waveform, noise, bits) and its own UAV speed. The split into train / validation / test (5 / 1 / 2 sub-runs per cell) is by sub-run, so no channel realization or feature window appears in two parts.

### Receiver measurements (D59)
`extract_closed_loop_frames.m` derives every observation from what the receiver has; the true BER is kept for the KPIs and the training reward only.
- **Packet loss:** each frame carries 1000 payload bits and a CRC-32 (IEEE polynomial); the frame's actual error pattern is applied to the CRC-protected codeword and the CRC is checked (with FEC, on the decoded bits).
- **Estimated BER:** decision-directed SNR per 32-symbol block of the combiner output, BER = mean of Q(√SNR) over the blocks (Alouini & Goldsmith, eq. 15); post-combining SNR from the same statistics.
- **SINR, envelope correlation:** against the waveform re-modulated from the receiver's own decisions; interference over thermal.
- **Spatial features:** spatial coherence of the quiet slot (the antennas' matched-filtered covariance while the GCS is silent: interference + noise, none of our signal); from the per-block channel estimates and the residual covariance the MMSE combiner already computes: predicted MMSE gain over MRC (h^H R⁻¹ h · h^H R h / ‖h‖⁴) and the alignment of the dominant interference direction with the GCS channel (Shebert et al.: MMSE weights from the steering vector, separation harder at close angles).
- **Per-antenna dip:** for each UAV antenna, the median minus the minimum of its per-block channel gain (dB) over the frame, the larger of the two. It tells a fault or a deep fade of one antenna from attenuation of the whole link.
- 23 link features per frame (`link_features.m`): SINR, estimated BER and its change, RSSI and its variance, CRC failure and packet loss over the window, envelope correlation, IoT, post-combining SNR, coherence, predicted MMSE gain, alignment, per-antenna dip, the gap between the antennas' mean channel gains, the SINR gap to the other antennas, the quiet slot's interference over thermal, residual, spectral flatness and peak-to-average power, the frame's busy share and busy/idle edges, and the lowest antenna's estimate margin.

### Detection (D42, D43, D59)
- Input: 128×128 spectrogram of the antenna-1 frame and the 23 link features.
- Network: CNN (32-64-128 filters, global pooling) and a feature branch, merged into a 64-unit embedding, softmax over 9 classes; cosine learning rate, L2, time/frequency masking of the spectrogram. `compare_architectures.m` compares it with a spectrogram-only network, a features-only network, a random forest and a kernel SVM on the same splits.
- Unknown threats: candidate scores are the Mahalanobis distance of the last hidden layer (Lee et al.), Lee et al.'s feature ensemble over five layers (weights fitted on known validation frames against their FGSM versions), the Mahalanobis distance of the link features, and the lower of two standardized scores (last layer with the link features, or with an isolation forest). Leave-one-threat-out (the detector retrained without each threat in turn) chooses the production score; the reported value is the nested estimate, where each held-out threat is scored with the candidate chosen on the other seven. Threshold keeping 95% of known validation frames.
- Learning a new threat (Lee et al., Algorithm 2): a flagged and labelled threat becomes a new class from 100 of its frames (class mean and tied covariance update in the last hidden layer), without retraining the network.

### Decision layer (D44–D52, D59)
- **Frame pools** (`build_policy_pools.m`, `pool_cell.m`): the clean link, the 8 single threats at three severities and 8 combined threats, each × 36 configurations × 6 Eb/N0 through the real link with the detector applied; 6 train, 4 validation and 8 test geometries per (cell, Eb/N0). The test geometries are flights never used in training. A geometry (seed: fading, UAV speed, interferer directions, threat waveform) is shared by every configuration and every cell, so an episode stays in one flight before and after the onset and when it changes configuration.
- **Episodes** (`link_env.m`): 30 decision cycles, clean link until an onset at cycle 3–10; a follower jammer re-acquires the channel 0–5 cycles after every hop in training and validation (0 = Liu et al.'s comb jammer); the test keeps its follower set at 2–5 cycles and reports the comb set apart. A decision cycle is one received frame, with a decision period of 20 ms (the latency target); recovery times are reported in cycles and in ms.
- **Reward** (`decision_config.m`): 100 when the configuration's BER in the episode's geometry is ≤ 2× the clean link (the KPI), otherwise at most 40 (log-linear down to 0 at the unmitigated BER), minus goodput, spectrum, power and processing costs, 5 points per change, 20 for a change on a healthy link. Because 40 is below 100 minus the largest running cost, a restoring configuration always earns more than a non-restoring one (Liu et al.'s rate-if-successful reward). Training may raise the healthy-link penalty; validation and test use the standard reward.
- **Link monitor and shield** (`policy_monitor.m`, `policy_mask.m`): estimated BER over 5 frames against the clean link's estimated BER at the estimated Eb/N0 (like with like), or CRC packet loss when FEC is on (a coded packet spans two frames and counts once, when its second frame is decoded); class; the Eb/N0 drop from the episode's reference. An alarm is a hostile threat class or a degraded link ('none', benign interference and 'unknown' count only with degradation); it is confirmed on 3 of 3 cycles (three consecutive detections, Barajas et al.; chosen on validation, D64), and only then may a policy start a new configuration (Alshiekh et al., shielded RL); within 3 cycles of a change only the current configuration is allowed (hold, D63). The state never contains the episode clock.
- **Agent state** (`policy_state.m`): the receiver observations of the last 4 cycles (Liu et al.'s spectrum waterfall, Mnih et al.'s stacked frames), the current configuration, dwell time and the confirmed alarm.
- **Policies** (`policy_decide.m`, one function for training, evaluation and the GUI): expert rule (spatial-aware: it also nulls an interferer when the predicted MMSE gain is ≥ 6 dB, and escalates through combined configurations), class → configuration table tuned on the train pools, Double DQN (hidden 256-256, 20,000 episodes, experience replay, target network, Huber loss, gradient clipping; evaluated as plain matrix products in the decision cycle). The confirmation, the training false-switch penalty, the discount factor and the seed are chosen on the validation split by recovered episodes, under the false-alarm bound on independent clean validation geometries.
- **Escalation** (D44, D64): when the policy keeps a configuration it applied while the link stays degraded for 3 cycles, or keeps no_action while the alarm stays confirmed for 3 cycles, the next configuration not yet tried in the incident is applied (the DQN's next-highest Q). The deployed policy is the DQN with escalation.
- **Evaluation** (`evaluate_policies.m`): test pools only (8 geometries per cell, never used in training or selection); sets single (three severities), follower, combined (new flights), unknown (detector output withheld), clean, and comb (jamming on every channel we can use, Liu et al.'s comb jammer, reported apart); false alarms (KPI 6) on 600 further clean geometries, one episode each (`build_clean_test_pools.m`); baselines no response, random, always-on MMSE, best fixed configuration, rule, table and a one-step oracle. An episode is *recovered* when BER and CRC packet loss are both ≤ 2× the clean link (packet loss + one packet) for 5 consecutive cycles, and *recoverable* when some configuration restores both in its geometry. 95% intervals by bootstrap over geometries (`boot_cluster.m`); breakdowns per threat and severity, Eb/N0, interferer direction and UAV speed.
- **Combinations never trained on** (`experiment_combo_generalization.m`): the DQN is retrained without one combined threat at a time and tested on it, next to the DQN that trained on it, rule + escalation and the table.

### Survivability boundary (D30, D46, D59)
Every threat × severity × Eb/N0 through the 36 configurations on one seeded run shared by all actions (in-band threats up to 28 dB JSR, path loss up to 26 dB): recoverable (BER and packet loss ≤ 2× clean), marginal (≤ 5×) or not, and which configuration achieves it. Map A uses only configurations without goodput loss, Map B any configuration. Directional threats are mapped with the interferer 45° and 10° from the GCS direction. `experiment_survivability_options.m` repeats recoverability for the combined threats and the directional threats at high severity with 2 antennas, 3 antennas and 2 antennas plus a relay path (deliverable 8 of the proposal). The system keeps two antennas; the number of antennas is a parameter (`n_rx`).

---

## Proposal KPIs (section 5)

| # | KPI | Target | Source |
|---|---|---|---|
| 1 | Detection vs SNR | macro-F1 and the F1 of every class ≥ 90% above an Eb/N0 threshold | `eval_detector.m` |
| 2 | Unknown threats | mean AUROC ≥ 0.8, leave-one-threat-out (nested estimate) | `eval_ood_detection.m` |
| 3 | Physical validation | BER within 0.3 dB of theory | `validate_phy.m` |
| 4 | Restoration | ≥ 90% of the recoverable episodes recovered (BER and packet loss ≤ 2× clean), for every threat including the combined ones, at three severities; boundary mapped | `evaluate_policies.m`, `map_survivability_boundary.m` |
| 5 | DQN vs baselines | better than the rule (paired bootstrap 95% interval), with follower jammer and unseen combinations; no-response baseline reported | `evaluate_policies.m` |
| 6 | False alarms | one-sided 95% bound ≤ 5% over ≥ 600 clean-link episodes | `evaluate_policies.m` |
| 7 | Real time and speed | latency per decision cycle median < 10 ms and p95 < 20 ms (decision period 20 ms); recovery spread ≤ 10 points over the speed envelope (0–161 km/h) | `measure_latency.m`, `evaluate_policies.m` |
| 8 | Minimum | closed loop restoring at least one recoverable threat | `evaluate_policies.m` |

`measure_all_kpis.m` writes the status of each (MET / NOT MET / STALE / MISSING) to `results/kpi_summary.txt`; `build_kpi_dashboard.m` draws `results/kpi_dashboard.png`.

---

## Results (v4, final test reading, 2026-09-30)

All numbers on data never used for training or selection: the detector on the test split (by sub-run), the decision layer on the fourth set of test flights (seed block 8, read once, D67) and the false alarms on 600 further clean geometries (block 9). Intervals are 95% bootstrap over flight geometries. Deployed decision layer: Double DQN (γ 0.5, 3-of-3 alarm confirmation, path-loss alarm after a 3 dB Eb/N0 drop; training reward with running costs ×0.5 and false-switch penalty 160) with escalation (D64, D67).

| # | KPI | Result | Status |
|---|---|---|---|
| 1 | Detection vs SNR | macro-F1 97.02% [96.24, 97.60]; every class ≥ 93.85% from 0 dB; unseen Eb/N0 97.93% vs 97.69% | MET |
| 2 | Unknown threats | mean AUROC 0.859 (nested leave-one-threat-out); reactive jamming 0.641 is the hardest | MET |
| 3 | BER vs theory | 5/5 within 0.3 dB (+0.05, −0.21, +0.05, +0.13, +0.17 dB); seeds reproducible | MET |
| 4 | Restoration | 14 of 16 threats ≥ 90% of the recoverable episodes; benign interference 87.2%, noise burst + antenna fault 88.7% (62 recoverable episodes); pooled 96.1% [94.8, 97.5] | NOT MET |
| 5 | DQN + escalation vs baselines | +16.5 points recovered vs rule + escalation [+14.8, +18.4] | MET |
| 6 | False alarms | 13 of 600 independent clean geometries, one-sided bound 3.42%; rule + escalation 161/600 | MET |
| 7 | Real time + speed | latency median 2.91 ms, p95 3.97 ms per decision cycle (desktop, GPU detector); recovery per speed band 96.4 / 97.6 / 95.0 / 97.3% (spread 2.6 points) | MET |
| 8 | End-to-end loop | all 16 threats recovered on ≥ 50% of their recoverable episodes | MET |

**Recovered among recoverable episodes, per episode set** (test flights):

| Set | DQN + esc. | rule + esc. | table | best fixed | oracle |
|---|---|---|---|---|---|
| single threats, 3 severities | 96.2 | 86.8 | 92.4 | 92.5 | 94.8 |
| follower jammer (2–5 cycles) | 95.0 | 91.9 | 88.7 | 96.6 | 93.8 |
| combined threats (new flights) | 97.1 | 42.9 | 41.6 | 57.2 | 94.8 |
| comb (immediate follower), reported apart | 97.6 | 90.6 | 18.1 | 94.1 | 93.8 |
| unknown (detector output withheld) | 83.5 | 84.3 | 85.7 | 92.5 | 94.8 |
| threat sets pooled | **96.1** | 79.6 | 81.9 | 86.7 | 94.6 |

Per threat (KPI 4): jamming 96.4, noise burst 97.2, reactive jamming 96.7, path loss 94.7, spoofing 95.8, antenna fault 98.3, benign interference 87.2, sweeping jammer 99.7; combined: jamming + path loss 100, noise burst + antenna fault 88.7, sweeping jammer + path loss 96.9, spoofing + noise burst 95.8, reactive jamming + path loss 97.9, jamming + antenna fault 100, spoofing + sweeping jammer 100, benign interference + noise burst 94.8 (%). Detector baselines on the same test split: hybrid network 97.0% macro-F1, link-feature MLP 85.7%, random forest 85.2%, spectrogram-only CNN 74.8%, kernel SVM 69.6%.

**Findings:**
- The learned policy's advantage is largest where the rule's class mapping breaks: combined threats (97.1% vs 42.9%) and the immediate follower (97.6% vs 90.6%). On single static threats the tuned table is close (92.4% vs 96.2%).
- Escalation matters: DQN alone 94.5% pooled, with escalation 96.1%; out of no_action it fires on a confirmed alarm held for 3 cycles, which fixed antenna fault (87.2% → 99.0% between the second and third readings).
- The remaining misses share one mechanism, measured on validation: the monitor judges degradation from the estimated BER of 5 frames, which cannot resolve a 2× BER excess near the clean link's error rate. Benign interference raises an alarm only through degradation, and with 3-of-3 confirmation three degraded cycles in a row are rare (validation: 96.5% with 2-of-2, 91.0% with 3-of-3). Four fixes were tested on validation and not adopted (D64, D65), the last because degradation confirmed on 2 of 2 raised the clean-link false alarms above the bound (21–33 of 600). Lower running costs in the training reward with a higher false-switch penalty (D67) raised both (benign 86.5 → 87.2%, noise burst + antenna fault 85.0 → 88.7% between the third and fourth readings), not to 90%.
- Combinations never trained on: 84.4% vs 97.6% for the same combinations trained on; sweeping jammer + path loss falls to 25.0% (D61 experiment).
- Recovery per speed band is 95.0–97.6% (spread 2.6 points). In the third reading the 85–102 km/h band was 87.6%, from five flights of that set on which benign interference failed; the new flights of the fourth reading do not show it.
- Survivability: Map A 82% recoverable, Map B 93% (threat × severity × Eb/N0 × geometry).

**Test readings:** the decision layer was read on test flights four times: the first v4 agent (first reading; KPI 4 14/16), the D63 agent (second; KPI 4 12/16), both on the same flights, the D64 agent on new flights (third; KPI 4 14/16, KPI 7 not met) and the D67 agent on new flights (fourth, above; adopted as a documented exception to its adoption rule, D67). Each change after a reading was decided on validation and recorded in `docs/DECISIONS.md` before the next reading; the earlier readings are kept in `archive/`.

Full tables: `results/kpi_summary.txt`, `results/policy_evaluation.txt`, `results/dqn_training.txt`, `results/combo_generalization.txt`, `results/architecture_comparison.txt`, `results/latency.txt`; figures: `results/kpi_dashboard.png`, `results/policy_breakdown.png`, `results/threat_gallery/`.

---

## Operator console (`demo_gui.m`)

- **Live operations:** a queue of threat × Eb/N0 cells at a chosen UAV speed and severity. Each run is a real Simulink run; every frame passes through the detector, the Mahalanobis unknown-threat score (slider: retention level) and `policy_decide.m`; the configuration at the end of the run is simulated again to measure the result. Shows spectrogram, constellation, BER/RSSI timeline, class probabilities, DQN Q-values with the rule's choice, BER before / DQN / rule and a verdict on the survivability thresholds.
- **Link state and core rule:** beside the 11-class detector, a panel shows the proposal's three link states (clean, narrowband jamming, wideband jamming) read by the B3c CNN (`data/core_cnn_model.mat`) on the run's spectrogram over its window (N = 3 frames); the decision panel adds the core rule (`rule_core`: channel switching and rate reduction) next to the DQN and the rule. `console_core.m` holds this part apart from the figure.
- **Continuous episode:** one link cycle by cycle, clean cycles then a threat onset, DQN and rule (and, as a choice, the core rule) on identical frames; every configuration is simulated on the same seeds. A strip shows the three-state reading per cycle. T_detect, T_act, T_recover, switches, goodput; CSV and screenshot export.
- **KPI & results:** KPI cards and plots from `results/`, and the lecturer's KPI lines as the pipeline wrote them (read only).
- **Survivability map:** Map A / B per threat and geometry, with the last live run marked.
- **Session log:** run history, export to CSV / MAT.
- **3D VIEW** (continuous episode tab): replays the last episode in the Unreal 3D view (`v3d_live('replay', file)`).

The file has no nested functions (D24): static state lives in `fig.UserData`, changing state in appdata; `params.mat` is restored after every run.

The console runs the policy that training deployed, read from `data/trained_dqn.mat` (`console_policy.m`): the selected DQN with or without the escalation, or the rule fallback with its own monitor when the DQN did not pass validation. The escalation checkbox of the episode tab starts at the deployed setting and says so; the Live tab always runs the deployed policy.

`export_gui_bundle.m` copies what the console needs into `profiles/rx<n>`, including a small `data/policy_pools.mat` that holds the clean-link reference alone (the link monitor reads it; the export and the console's start both stop when it is not finite or its mean clean BER at 9 dB, `clean_ref.ber`, is outside the pre-registered 3e-4 to 6e-3) and, when present, the three-state model and `results/core_cnn.txt`. `code/tests/test_gui.m` tests the exporter, `console_core.m`, `console_policy.m` (stubs for the DQN with and without escalation and for the rule fallback) and the decision cycle headless on a bundle exported from a smoke tree.

---

## 3D view (`code/gui/viz3d/`, D57–D58)

An Unreal Engine view of the closed loop, driven from MATLAB (Simulink 3D Animation). Two identical arenas side by side: the DQN agent (left) and a comparison policy (right), on the same flight geometry and the same measured frames.

| Entry point | What it does |
|---|---|
| `v3d_live` | Live operations console. Inject any of the 16 test threats (8 single, 8 combined, nominal severity) at any time, a jammer that follows channel hops, or a threat whose class is hidden (unknown threat); pick Eb/N0 and test geometry; compare with rules + escalation, no response, or **your own responses** (operator vs AI); play the defense scenarios; auto director or fixed cameras; save a picture, save the session, render it to MP4. Keys: Space pause, I inject, O off, N new, 1–8 camera. The Unreal window is a free camera. |
| `v3d_videos` | Renders the defense scenarios to `results/viz3d_videos/<id>.mp4` and a `showreel.mp4` (about 4 min per scenario). |
| `v3d_live('replay', file)` | Plays a console episode (`GUI_Results/episode_*.mat`, full Simulink link, any severity and speed) or a saved session. |

**What is shown.** The black fixed-wing UAV orbits the GCS with its two antennas along the fuselage and the GCS at broadside (0°); the link model draws the GCS direction per flight (`gcs_aoa.m`), which the view does not show. Each interferer is a vehicle on the ground placed at the exact broadside angle of the geometry's seed; it moves with the UAV so the angle holds. The command link is a beam coloured by the BER of the configuration in use against the clean link (green ≤ 2×, amber ≤ 5×, red above), with packets on it; the receive pattern of the array is drawn as an antenna plot through the array axis (radius in dB, red at a null), so the MMSE null visibly points at the interferer. Every response shows as what it changes: channel hop on the channel bar above the GCS, a second carrier, a thicker beam for power, slower packets for a lower rate, cube packets for FEC. The data panels show the link-quality timeline of both policies, the phases (detected, confirmed, responding, restored), the detector's class probabilities, the agent's Q-values with the shield, the interferer direction against the GCS direction, and a scoreboard.

**What is not.** Positions and distances are illustrative (the model has directions, not range); one decision cycle is one received frame (0.516 ms), so playback is slowed; live sessions and scenarios use the measured test pools at nominal severity. The countryside is procedural scenery.

**Defense scenarios** (`v3d_scenarios.m`): jammer far from the GCS direction, jammer almost in line with the GCS, follower jammer, unknown threat, spoofer + noise bursts, path loss, antenna fault. The geometry is chosen by a rule fixed in advance: the test geometry whose first interferer direction is nearest the target angle; the outcome is whatever the policies do.

| File | Role |
|---|---|
| `v3d_engine.m` | episode engine: `link_env` + `policy_decide` on the test pools, two sides, live threat control, events and scores |
| `v3d_scene.m`, `v3d_environment.m`, `v3d_geometry.m` | Unreal actors of one arena, the countryside, and the geometry (placement, rotations, array pattern) |
| `v3d_player.m`, `v3d_hud.m`, `v3d_render.m` | two arenas and the auto director; the composited frame; MP4 output |
| `v3d_live.m`, `v3d_replay.m`, `v3d_scenarios.m`, `v3d_videos.m` | console, console-episode replay, scenarios, batch render |
| `sim3d_probe.m` | calibration of the sim3d API (axes, sizes, rotations, cameras, models, scenes) |

---

## Modeling assumptions and limitations

- **True BER only for scoring.** The detector, the monitor and the agent see receiver measurements (CRC check, estimated BER, decision-directed SINR, channel-estimator statistics, D59); the true BER, counted against the transmitted bits, is used only for the KPIs and the training reward.
- **Real receiver.** Timing, frequency and the channel come from each frame's training and pilot blocks (every radio within ±25 ppm, D73), at their overhead; the ideal receiver (known timing, frequency and symbols) is only the validation reference (`validate_phy.m`).
- **Countermeasures are modeled, not built:** channel switch through adjacent-channel rejection (30 dB), rate reduction and power control as Eb/N0 gains (power up to the licence-exempt e.i.r.p. cap), FEC decoded on the received bits of each 1032-bit packet over two frames (decoded one cycle later than an uncoded packet), MMSE combining in the receiver. A change requested from the GCS reaches the link one cycle (20 ms) later; the edge map also gives its verdict at 2 and 7 cycles and for the receiver alone, without any request. The return link that carries the request, and its authentication, are assumed, not modeled.
- **Spoofing** is a counterfeit transmitter on our channel, modulation and pulse shape that does not reproduce our training or frame timing; attacks aware of our protocol (on the training, the pilots or the frame timing) are outside the commitment.
- **Decisions on measured frames.** The decision layer is trained and evaluated on frames measured through the real link (pools), not with Simulink inside the learning loop; one decision cycle is one frame, the frames 20 ms apart on the channel clock.
- **Received level.** The receiver's thermal noise is fixed and distance scales our signal and every interferer together, so Eb/N0 is our signal over thermal noise and JSR, INR and SIR stay the interferer over our received signal (D83). The receiver reports its levels against its floor within the ±2 dB RSSI accuracy of an AD9361-class radio, an error drawn per flight and antenna (D84). A reactive jammer listens to our transmitted frame and jams it from its start plus a measured reaction delay to its end (D84).
- **Path loss** as a threat is a sudden step of attenuation inside the run (an obstruction or terrain, up to 22 dB, below the 33–42 dB a building costs a 2 GHz low-elevation UAV link, Simunek et al.); a loss present from the first frame, or the gradual loss of moving away (at most 1.4 dB/s), is the clean link at a longer range (D83).
- **Airframe shadowing** is modeled as measured events on one antenna (6–25 dB, the hidden antenna loses its line of sight), only while the flight's attitude puts the airframe in the line of sight: the UAV banks toward the GCS by more than its elevation, the GCS more than 30° off the heading, and a roll at which Sun et al.'s fit of the loss against the roll supports the level (16.1–57.9°; none while hovering, which no source measures; D83, D84); spatially separated antennas keep the others clear. The dataset, the decision-layer pools (alone and in combinations) and the detector's unseen-Eb/N0 and unseen-severity blocks fly it on flights selected before simulation so that an antenna is hidden at its level, the clean link of the same flights as their reference; its readings are conditioned on such a flight, the share of flights that hide one stated beside them (docs/d84_shadow.md). An **antenna fault** attenuates everything its antenna receives, interferers included.
- **The onset of a lost branch** (docs/d85_onset.md): an open connector steps in within one frame; airframe shadowing ramps in as the UAV rolls into its turn (a constant roll rate between Allen & Lin's measured roll-in and the largest rate Gross et al. measured over a window as long as the roll-in), the loss following Sun et al.'s shape of an event from where the airframe enters the line of sight to the bank, and counting from 5 dB (Sun et al.'s event criterion). No source measures the loss against time on a small UAV, so tying that shape to the roll-in is an assumption. The detector's sub-runs carry both onsets inside them; the pools' shadowing flights roll in so that an episode's onset meets the ramp. The receiver reads the onset's shape from its per-antenna gains (`onset_shape.m`): as fusion evidence while the onset lies in the window, and as the monitor's latched cause of the lost branch after it.
- **Simulation only.** Validation on hardware (SDR testbed) is future work.

---

## Readings by tag

The book's numbers come from readings run between 19.11 and 25.11.2026. Each reading's code is kept under an annotated tag on the commit that ran it. This line (`asrun-2611-code-line`) merges them. `tools/b1r/b1r_repro.m` (B1-R) reran them from the saved pools with this line's code and compared the outputs with the registered files, on both profiles.

| Reading | Tag of the code that ran it | Reproduced from this line |
|---|---|---|
| Profile 1 tree: detector, C2e, KPI summary, D126 latency | `asrun-2511-tree-p1` | yes, by B1-R (`off`, `render`); B1-R replays the tree's own C2e draws |
| Profile 3 tree: detector, C2e, KPI summary | `asrun-2511-tree-p3` | yes, by B1-R (`off`, `render`) |
| Profile 1 adopted (rule fix, D126) | `asrun-2511-adopt-p1-d126` | yes, by B1-R (`on`) |
| Profile 3 adopted rule fix | `asrun-2511-final-line` | yes, by B1-R (`on`) |
| Profile 3 adopted DQN hop rows (D125, D127) | `asrun-2511-adopt-hop-p3` | no: its stages pin the tree's HEAD; run them from the tag |
| D125/D127 rule rows reader | `asrun-2511-w19-rulerows` | the reader is on this line, its tests pass; not rerun by B1-R |
| CORE_BW rule fix | `asrun-2511-core-bw-rule-fix` | yes, by B1-R (`bw`, profile 1) |
| CORE_BW adopted KPIs (G4) | `asrun-2511-core-bw-g4` | the reader is on this line, its tests pass; not rerun by B1-R. `experiment_core_bw.m` here also prints D121's receiver-robust side line, the additive difference B1-R's `bw` stage shows |
| System false alarms broken down | `asrun-2511-final-line` | yes, by B1-R (`sysfa`, both profiles) |
| KPI per Eb/N0 (G5), profile 3 | `asrun-2511-adopt-hop-p3` | `lect_kpis_by_ebno.m` and `lect_kpis.m` on this line are the files it ran; not rerun by B1-R |
| KPI per Eb/N0 (G5), profile 1 | `asrun-2511-lect-ebno` | no: this line holds the profile 3 reader, which extends profile 1's; run the profile 1 gate from the tag |
| Lecturer KPI table (463 rows) | built from the frozen sources | its numbers checked against the reproduced files by B1-R (`lect`) |
| Operator console captures | `asrun-2511-gui-adopt` | the console is on this line, its tests pass |
| B1-R itself | `asrun-2511-b1r` | the tool is on this line |

Profile 1's C2e draws: on this line `evaluate_policies.m` seeds episode set `si` with `20000 + 1000*si`; profile 1's registered run used `30000 + 100*si`. A plain run of profile 1's C2e from this line therefore draws other episodes. B1-R reproduces the registered numbers because it replays each tree's own draws.

B1-R on this line against the accepted runs of 23-24.11: every row the same on both profiles, except the lecturer table check. That table was rebuilt on 25.11. Its row N442 cites the registered KPI 1 detail line, which this line prints longer, with the same three numbers and every word of the cited line. The check's word-overlap rule calls it missing.

---

## Decision record

`docs/DECISIONS.md` records every decision with its reason and consequences. The current system rests on:
- **D41** multi-antenna UAV receiver (MRC / MMSE), validation against theory, seeding of every random source
- **D42–D43** detector v2: seeded sub-runs split by run, receiver-side features, interference over thermal, Mahalanobis and isolation-forest unknown-threat scores
- **D44** sequential decision layer on measured frame pools: Double DQN, follower jammer, escalation, baselines
- **D45** random interferer geometry, per-geometry episodes, reward floor, confirmation shield, table baseline
- **D46** discount-factor selection, training combinations, one decision interface in the GUI, latency, KPI aggregation, survivability map on shared seeds with two geometries
- **D47** documentation in `docs/`; code split into folders at the end of the project
- **D48–D50** false alarms: alarm definition, M-of-N confirmation, training false-switch penalty and Eb/N0 drop, chosen on validation; one forward pass for the detector
- **D51** KPI 6 on 600 independent clean geometries
- **D52** path_loss alarm threshold chosen from the train pools; alarm selected on an independent clean validation set
- **D53–D56** operator console: clean lead-in, hover help, operator language, 3D episode view
- **D57–D58** 3D view in Unreal Engine: live console with threat control and operator vs AI, defense videos, console-episode replay
- **D59** v4: receiver-side measurements, spatial features, 36 combined configurations, three severities, stricter evaluation
- **D60** unknown-threat score chosen by nested leave-one-threat-out selection
- **D61** per-antenna feature, unknown-threat score selection and new-threat learning, combined threats in training, monitor grid, 20 ms decision period, disk guard, code in `code/`

---

## Known issues and future work

- **Benign interference (87.2%).** The failures are concentrated at low severity (79.2%). After a channel switch the measured interference over thermal is the same in restored and non-restored cycles (about 0 dB, within ±0.15 dB, validation): the residual degradation, a BER just above 2× a small clean BER, is not observable by the receiver within the decision time. Tested on validation and not adopted: a pre-incident degradation reference, escalation while a threat class is still detected, a 20-frame degradation window, degradation confirmed on 2 of 2 (D65, false alarms above the bound), and the expert rule for benign incidents (+2 episodes).
- **Noise burst + antenna fault (88.7%)**: 62 recoverable episodes (±8 points); few configurations restore it and the policy tries several before one does.
- **Monitor resolution**: a 5-frame BER estimate cannot resolve a 2× excess near the clean link's error rate; path loss at high severity (83.3%) and the unknown set (83.5%, degradation-only alarms under 3-of-3 confirmation) share this limit.
- **Combinations never trained on**: 84.4% vs 97.6% trained; sweeping jammer + path loss 25.0%. Composing a response across domains without examples is future work.
- An episode replays one flight's 20 frames (0.4 s of channel at the 20 ms cycle) over its 30 cycles (a rolling-in shadowing flight its 38 frames in order from its lead-in, docs/d85_onset.md); pointing, shadowing, tracker and altitude are fixed per flight, and changes over seconds are covered across flights by the bands of the edge map.
- Reactive jamming is the hardest unknown threat (AUROC 0.641): from the receiver it looks like barrage jamming on a continuous uplink.
- Latency is measured on a desktop with a GPU detector, not on UAV hardware.
- N antennas null up to N−1 interferers; one antenna more or fewer and a relay path are evaluated per profile as experiments.
- Hardware validation (SDR); the return link that carries the GCS reconfiguration and command authentication; keyed or randomised training against protocol-aware attacks; online learning.

---

## References

Numbered as in the updated project proposal (v2, IEEE):
1. A. Oli and E. Mahalal, "UAV security: Attacks, defenses, and open challenges," IEEE Access, vol. 13, pp. 215606–215635, 2025. https://doi.org/10.1109/ACCESS.2025.3647023
2. D. Papathanasiou et al., "Secure communication protocols and AI-based anomaly detection in UAV-GCS," Applied Sciences, vol. 16, no. 7, 3339, 2026. https://www.mdpi.com/2076-3417/16/7/3339
3. U. Tariq, T. A. Ahanger, M. Ihsan, "Systematic review of machine and deep learning models for unmanned aerial vehicles cyber threat defense," Discover Artificial Intelligence, vol. 6, 216, 2026. https://link.springer.com/article/10.1007/s44163-026-00960-7
4. X. Liu et al., "Anti-jamming communications using spectrum waterfall: A deep reinforcement learning approach," IEEE Communications Letters, vol. 22, no. 5, pp. 998–1001, 2018. https://arxiv.org/abs/1710.04830
5. M.-S. Alouini and A. J. Goldsmith, "A unified approach for calculating error rates of linearly modulated signals over generalized fading channels," IEEE Trans. Commun., vol. 47, no. 9, pp. 1324–1334, 1999.
6. K. Lee, K. Lee, H. Lee, J. Shin, "A simple unified framework for detecting out-of-distribution samples and adversarial attacks," NeurIPS, 2018. https://arxiv.org/abs/1807.03888
7. F. T. Liu, K. M. Ting, Z.-H. Zhou, "Isolation forest," ICDM, 2008.
8. V. Mnih et al., "Human-level control through deep reinforcement learning," Nature, vol. 518, pp. 529–533, 2015.
9. H. van Hasselt, A. Guez, D. Silver, "Deep reinforcement learning with double Q-learning," AAAI, 2016. https://arxiv.org/abs/1509.06461
10. L. Barajas, C. Jeardoe, J. Kim, E. Hammad, "Resilient control loops in autonomous vehicles under adversarial jamming via spectral perception and network-layer failover," IEEE WF-PST, 2026. https://arxiv.org/abs/2609.05739
11. M. Alshiekh et al., "Safe reinforcement learning via shielding," AAAI, 2018. https://arxiv.org/abs/1708.08611
12. M. Thulin, "The cost of using exact confidence intervals for a binomial proportion," Electron. J. Statist., vol. 8, no. 1, pp. 817–840, 2014.
13. B. Dixit et al., "Design and performance evaluation of secure RF and WiFi-based communication in drone swarms via testbed implementation," arXiv:2606.27028, 2026.
14. W. Xu, W. Trappe, Y. Zhang, T. Wood, "The feasibility of launching and detecting jamming attacks in wireless networks," ACM MobiHoc, pp. 46–57, 2005.
15. S. R. Shebert, B. H. Kirk, R. M. Buehrer, "Open set wireless signal classification: Augmenting deep learning with expert feature classifiers," arXiv:2302.03749, 2023.
16. P. Ramírez-Espinosa et al., "A new approach to the statistical analysis of non-central complex Gaussian quadratic forms with applications," IEEE Trans. Veh. Technol., vol. 68, no. 7, pp. 6734–6746, 2019.

---

**Last updated:** 2026-09-30 (D67). **Status:** v4 full run and four test readings done; the fourth is final (above). Next: code comment pass, interim report, final report and defense.
