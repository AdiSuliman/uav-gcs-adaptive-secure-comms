# Edge map notes

The reading definitions of evaluation/edge_map.m, moved here from its header comment.
The text is the header as it stood, with the leading `%` removed; the code keeps a short
header with the inputs, the layers and their targets, and the outputs, and points here.

## edge_map.m

```
EDGE_MAP - Where the system is committed: a verdict at every point of the envelope
Reads the test pools (data/policy_pools.mat: the test and second test splits give 72
flights per (cell, Eb/N0) to the clean link and the single threats, 36 to the combined
threats; the edge-speed split flies hover at every level of the single threats and 161
km/h at the nominal level), the clean-link pools of data/clean_test_pools.mat, the
off-grid check flights of data/check_pools.mat, the leave-one-out agents of
data/unknown_threat_agents.mat and the trained policy, all from the same detector
(check_det_id.m). Restoration is judged against the same flight's clean link
(link_env.m 'flight'). Airframe shadowing, alone and in combinations, flies flights of
its own that hide an antenna at its level (build_policy_pools.m, build_check_pools.m;
none at hover or below 8 m/s, outside the sources), the clean link on the same flights
as their reference and lead-in only (PP.ref_geo, never in FA or LINK): its points are
conditioned on such a geometry, the share of flights that hide one stated beside them
(shadow_note.m). Every policy runs with the deployed policy's monitor (alarm,
confirmation, drop threshold: the DQN's, or rule_sel's when the rule fallback is
deployed), and so does DET's drop alarm. The deployed policy as train_dqn.m chose it
(the selected DQN with escalation, or the rule with escalation on its own monitor) runs every flight at
the signalling delays DLY (cycles from a decision to the first frame the link runs it
on: the model's 1, 2, and 7, about the 141 ms switch Barajas et al. measured); no
response, the rule with escalation, the one-step oracle, the random policy and the
receiver alone (always-on MMSE: no request to the GCS after the onset) at the first.
Sets: single and combined threats (static); the four followable threats with a
follower that re-acquires the channel 0, 1 or 2 cycles after a hop (the sources'
1-50 ms); a jammer on every channel (comb, the jamming cells); the clean link; the
single threats with the detector output withheld after the onset (unknown: the
leave-one-out agent of the threat when the DQN is deployed; evidence only, no rate is
committed for an emitter outside the detector's classes).
Layers and targets:
  DET    detection of the deployed detector and monitor (det_frames.m: the fused class,
         fused_class.m, and the cause of a lost branch latched from the shape of its
         onset, onset_shape.m) on the threat-active frames at no_action
         (threat_active.m): the class calls for the countermeasure of the threat
         (rule_based_policy.m), for a combined threat that of one of its components; an
         antenna fault and airframe shadowing take the same answer, so each counts as
         detected only as its own class there (DET_b, beside it, no target: the branch
         level, either of the two as one branch lost, branch_level.m; and the frames
         with and without the onset in the fusion window, by the monitor's class and the
         fused class alone). A path-loss step or an antenna fault, alone or in a
         combination: every frame after the same flight's clean link at no_action (the
         onset); a rolling-in flight (every cell on the shadowing groups' flights) from
         its event's frame on, after the same flight's clean link before it, as its
         episodes read it; with the monitor's drop alarm ('class_drop', 'class_cusum') the
         class path_loss counts only with the drop, so the path-loss component is
         detected by the drop alarm alone (policy_monitor.m), the others by their
         classes; with 'class' by the fused class
                                                                              >= 90%
  DET_h  DET on the flights whose unmitigated link is not restored (harmed)   >= 90%
         (DET_u, DET on the unharmed flights, is reported beside it, no target)
  SURV   flights with the threat on the air (link_env.m K.on: airframe shadowing only
         where the attitude hides an antenna) that some configuration restores
         (link_env.m); follower rows: one without channel_switch; comb rows: without
         channel_switch and freq_diversity                                    >= 90%
  REC    held recovery among the recoverable flights: restored for 5 cycles and
         on every cycle after, but one follower re-acquisition of 1 + D cycles
         (rollout_policy.m); the share of held onsets, a rate over flights   >= 90%
  PROT   held recovery among all threat flights, per onset                   >= 90%
         (beside both, no target: the flight-level share, a flight held when every
         one of its onsets is)
  LINK_T packet loss from the start of the recovery run to the end of the episode,
         pooled over the point     <= max(2x the same flights' clean link, 1.4%)
  FA     clean link: flights with a configuration change (KPI 6)              <= 5%
  LINK   clean link: packet loss at no_action. 802.11a's PER < 10% at a 1000-byte
         PSDU carried to our 1032-bit frame through the simulated block fading
         (Rician K and receive correlation as drawn, ideal MRC)               <= 5.7% (3 antennas; 5.39% with 4)
         (beside it, no target: the same PER carried through an AWGN bit error rate,
         1.4%, and the operating-point tag J, packet loss below 10%)
  Beside the clean link: the C&C reliability of 3GPP TR 36.777 Table 5.1-1 (up to 1e-3
  packet error loss rate), a service requirement after the link layer, not modelled here.
  COMMITTED, the commitment, per signalling delay: PROT, DET_h, FA, LINK and LINK_T
         COMMITTED (DET_h only not NOT COMMITTED below 36 harmed flights; FA that of
         the claim, the clean flights of every Eb/N0 from the KPI 1 threshold up (KPI 6)
         or from the point up for a point below it, and the point's own FA not NOT
         COMMITTED), the deployed policy within the false-alarm bound on validation (F),
         and no band of the point NOT COMMITTED (B): speed, altitude, K, alignment of
         the first interferer with the GCS (directional threats), receive correlation,
         bank and delay spread where PP.cov records them, pooled over the point and the
         COMMITTED points above it in the distance walk (edge speeds: verdicts of
         their own)
  SYSTEM DET, SURV and REC COMMITTED and F (the proposal's relative criterion);
         SYSTEM+LINK with LINK
A point where the random policy's PROT is COMMITTED too (r), or no response's (n: the
threat seldom harms the link there), is not attributable to the decision layer. Beside REC
and PROT, REC_h and PROT_h on the harmed flights only (no_action does not restore them), no
target of their own. The receiver alone (its PROT, LINK and LINK_T) is the floor
without signalling. Horizon: held for the rest of a 0.6 s episode (at most 0.54 s
after the onset). Every policy runs with the deployed policy's monitor and decision-time
settings (decision_settings.m), the off-grid check flights alike.
Interval and verdict: edge_verdict.m (95%, bootstrap over flights and Clopper-Pearson,
COMMITTED / NOT COMMITTED / UNDETERMINED, at least 36 flights to commit).
Tables per (threat, level, Eb/N0 with its distance, link_distance_km.m), per Eb/N0 for
the clean link, and per band of each (threat, level) over the Eb/N0 from the KPI 1
threshold up (fixed on validation; all six points without one); a band commits with
the claim's FA and its own clean flights' FA not NOT COMMITTED. Per-point verdicts are
for moving flights; hover is hover in wind, the tilt and wobble of hover_attitude.m
(HOVER). Edges, every layer
apart: fixed-sequence walks that stop at the first point not COMMITTED (each "up to"
claim keeps a 5% family error): Eb/N0 from 15 dB down (its km, and x0.63 for every
position of a flight, link_budget_table.m), levels from the nominal one down and up,
follower re-acquisition from 2 cycles down to 0, the run of speed and altitude bands
around the nominal band, K down from 15-20 dB; a COMMITTED point beyond a NOT
COMMITTED one is flagged (!), and a COMMITTED point outside every walk is reported,
not committed. Off-grid check points (build_check_pools.m: between the Eb/N0 points at
the nominal level, between the levels at 9 dB, 36 flights each): an "up to" edge that
spans a check point NOT COMMITTED stops before it (x); an edge that spans none (levels
at another Eb/N0, distance at another level) holds at the grid points it lists only.
Overhead pass (overhead_pass.m), per altitude, distance and speed band: the pass is a
ramp, so the path_loss commitment (at the smallest level at or above the drop) holds
only where the drop the monitor reads along it (win_drop_db; a lost tracker's fallback a
step on top) reaches the deployed drop threshold; elsewhere the policy sees no drop and
the link is as without a response: the no-response PROT at that level, COMMITTED when
it is, else UNDETERMINED. COMMITTED when both bounds (tracked, tracker lost) are, NOT
COMMITTED when the tracked bound's commitment is not; a drop above the top level is not
measured. The detector beyond 0-15 dB and between levels: eval_unseen_snr.m and
eval_unseen_severity.m.
Level basis: the spoofer at 30 dB, every antenna-fault level (5-31 dB spread evenly over
the range the sources back; no source measured a fault depth) and WLAN at 30 dB are
assumed levels, the others measured; * marks a level the detector never trained on; the
comb row is assumed (no source jams every channel).
Output: results/edge_map.{txt,mat}, results/edge_summary.txt, results/edge_bands.png,
results/edge_heatmap_{det,surv,rec,prot,system,commit}.png, results/link_budget.{txt,mat}
```
