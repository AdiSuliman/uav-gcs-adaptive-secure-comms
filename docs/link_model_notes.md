# Link model notes

The design notes and sources of two link files, moved here from their header comments.
Each section holds that header as it stood, with the leading `%` removed; the code keeps a short
header with the calls, the outputs and the seeds, and points here.

## build_threat_model.m

```text
BUILD_THREAT_MODEL - GCS -> UAV link with a multi-antenna UAV receiver
build_threat_model      params from params.mat, model saved to models/
build_threat_model(p)   params struct p, model built in memory only (parallel
                        workers of build_policy_pools.m)
[Tx: frame + QPSK + RRC] -> [Channel: Rician per UAV antenna] -> [Threat] -> [Level]
  -> [AWGN per antenna] -> [Rx: RRC per antenna, synchronization, channel estimation,
  combining, QPSK demod]

Level     the receiver's thermal noise is fixed (thermal_nv.m, the AWGN block); the gain
          block 'Level' scales everything the antennas receive, our signal and every
          interferer, to the Eb/N0 of the run (set_link_snr.m), as distance does: the
          received power the receiver measures is absolute, and every interferer keeps
          its level over our received signal.

Link: command uplink, tracked directional GCS antenna -> p.n_rx omni antennas on the UAV
(line array along the fuselage over p.ant_aperture_m, spacing from the number of antennas).
The GCS antenna gain is part of Eb/N0; the pointing loss of each flight and the gain of
the tilted UAV antenna toward the GCS at the flight's altitude and attitude scale our
signal through the Constant block 'GCS' (flight_draws.m, set by link_seed.m).
Eb/N0 is per receive antenna (per branch).

Tx        frame_layout.m: quiet slot, short and long training, data with pilot blocks, guard.
Channel   LoS steering vector toward the GCS + diffuse Rayleigh part (sum of 32 sinusoids
          per antenna with random Doppler angles and phases, Jakes spectrum up to fd;
          receive correlation p.rx_corr, centred on the GCS direction). The Constant
          block 'Att' holds the GCS direction and elevation (cone angle on the array),
          the roll and the pitch with its wobble (hover_attitude.m): the pitch tilts the
          array and swings the antennas on their lever arm below the centre of rotation
          (a phase on every path, Banagar & Dhillon); with the roll it sets the gain of
          the tilted antenna toward the GCS on our LoS (uav_attitude_db.m; its
          flight-start value is in 'GCS'). The direction turns at the heading rate of
          the 'Yaw' block (heading_rate.m); a flight that rolls into its turn ('Att'
          holds the roll-in's start and rate, and the roll at which a shadowing event
          started) flies level, then rolls at that rate up to
          the bank, its heading rate following the roll (turn_attitude.m), the roll and
          the direction taken at every frame. 'Body' scales our signal on each antenna by
          the airframe loss (body_loss.m). K-factors of
          our signal and of the interferers come from the Constant block 'Kfac':
          [p.rician_k p.int_rician_k], or, with p.k_random, drawn per seed from
          p.k_range_db by link_seed.m (channel_k.m).
          With p.rx_sync 'real': carrier frequency offset of the two radios per flight
          (uniform within +-2 p.cfo_ppm of the carrier), Doppler shift of the LoS
          path from the GCS direction, fd cos(elevation) sin(direction) at the frame,
          and an unknown arrival time of every frame (uniform fractional delay up to
          p.timing_max_sym; Channel output 2).
          With p.tdl, a tapped delay line: the diffuse part on taps p.tdl_step_ns apart up
          to p.tdl_max_ns, the LoS on tap 0, every tap with its own sinusoids and centred
          on its source; the Constant block 'Tdl' holds the diffuse tap amplitudes of our
          signal and of every interferer (flight_draws.m, tdl_profile.m).
Threat    signal-side threats: path loss scales our signal from its onset frame
          (p.pl_onset_frames, drawn per run when a range: a step of attenuation, an
          obstruction or terrain masking; frames before it carry no threat); airframe
          shadowing, applied in the channel, hides the end of the array farther from
          the GCS while the attitude puts the airframe in its line of sight in a turn
          whose bank buries it, at its deepest with the GCS abeam, as deep as the rolls
          the level is measured at do in Sun et al.'s geometry (shadow_frame.m,
          shadow_equiv_roll.m, shadow_roll_band.m: the GCS above the belly's horizon, the
          heading against the GCS azimuth; never while hovering): the hidden antenna loses
          the share of the depth the burial has reached (Sun et al.'s shape of an event,
          over a roll-in and as the turn carries the GCS), and it counts as on the air
          while that loss is at least p.shadow_evt_db, its K-factor the shadow's from
          then on; no threat on the air otherwise. An antenna fault (one antenna, drawn
          per seeded run) is an open or lossy connector between the antenna and its
          receiver, so it attenuates
          everything that antenna receives, our signal and every interferer, before the
          receiver's thermal noise, from its onset frame (p.fault_onset_frames, drawn per
          run when a range: a step within one frame; frames before it carry no threat).
          Every additive threat is ONE waveform arriving through its own spatial channel
          (own diffuse fading). The reactive jammer listens to our transmitted frame (the
          Tx output, before any channel) with an energy detector and is on from its
          start plus p.reactive_delay_s until its end, at the frame's arrival at the UAV.
          In-band cap: every additive component reaches at most p.inband_cap_db
          over our received signal on every antenna over the run: its power is fixed
          against the 'Cap' block, our signal's weakest antenna at the worst frame
          of the run (flight_draws.m: the 'GCS' block's loss, the 'Body' block's
          airframe loss, the attitude, the airframe-shadowing depth), and the path-loss
          step (inband_cap_amp.m), taken on its level before any countermeasure
          (p.inband_ref, apply_countermeasure.m), so a countermeasure still lowers it
          by its own amount.
          Output 2: share of the frame's samples with the threat on the air, the union
          over its components: 1 while a component that is not gated is on the air (path
          loss and an antenna fault from their onset, airframe shadowing while an antenna is
          hidden by at least p.shadow_evt_db, every other threat always), else the largest
          share of a gated one (benign packet traffic,
          the sweeping jammer on our channel); 0 for none. Output 3: [actc levc], each
          component's share and the level an additive one reaches over our signal on the
          weakest antenna in the frame [dB], in the threat's order (NaN beyond it); with
          p.idle_rssi_hz > 0 then, component by component, the on-share of a WLAN's
          packets or the noise bursts in every RSSI bin of the idle time before the frame
          (idle_rssi.m; NaN for the other components and the run's first frame), recorded
          from the schedule's own draws in their own order, so no draw moves.
          With p.proc_gain_db > 0 (rate_reduce) or p.own_out, output 4 is our own received component
          (after the path-loss step, a faulty connector and the chain errors), logged as
          Thr_sig: the receiver-side emulation of the chip-rate field its level
          measurements read (extract_closed_loop_frames.m), never a decision input.
          A twin token of p.rx_ne_fix also feeds it, at the received level (gain
          'LevelTw' = 'Level'), to the receiver's third input (diagnostic only).
          The gated jammers run with the timing of the Constant block 'Gate'
          (jam_timing.m): the sweeping jammer is on our channel while
          mod(t + p0, T) of the channel clock lies in sweep_window_s.m, and the
          noise bursts switch on and off at random with the flight's duty: a random
          jammer (Xu et al.) at their duties, or a sparse jammer of one-symbol slots
          (Marti et al.'s J4) at its own.
          Last, every antenna's receive chain: a gain and phase error fixed per flight
          (p.chain_amp_db, p.chain_phase_deg). The 'Cal' block (to the 'Cal_db' sink)
          holds each antenna's level calibration error [dB], applied to the levels the
          receiver reports (extract_closed_loop_frames.m).
          Interferer directions come from the Constant block 'AoA': p.int_aoa_deg,
          or, with p.int_aoa_random, drawn per seed from p.int_aoa_range_deg by
          link_seed.m (interferer_aoa.m); they turn with the heading and the pitch
          as our LoS does, in the UAV's horizontal plane. Every interferer's LoS has
          the Doppler shift of its direction as it turns, fd sin(aoa + heading
          change), its phase that frequency's integral (los_phase.m), and its diffuse
          part is centred on its own direction. With p.tdl every interferer has a delay line
          as ours, its waveform running from the line's longest delay before the frame.
Rx        Front end (p.adc_bits, adc_frontend.m): per antenna an AGC that sets its gain
          from the quiet slot and the start of the short training and steps it down
          within the frame when a block of 16 samples rises p.adc_attack_db above that
          level (fast attack; Inf: held), and an ADC of p.adc_bits per rail with hard
          clipping at full scale, p.adc_backoff_db above the rail RMS; before
          synchronization and combining, and on output 2.
          'real': coarse frequency from the repeats of the short training, timing from
          the long training over the arrival window, fine frequency from the two long
          repeats; every statistic over all antennas in a whitened domain: whitening
          with the quiet slot before the frame (interference already on the air; from
          its first sample whose receive-filter memory lies in the frame) or with
          the training region (also an interferer that appears only with the frame,
          at the cost of nulling part of our signal: power inversion, Ogawa et al.), or
          power inversion local to each long-training-sized segment of the training
          (an interferer channel that changes fast); the one whose timing peak stands
          out more. Timing and coarse frequency are found jointly on the whole known
          training (de-modulated at every arrival, a frequency grid search by FFT:
          Morelli & D'Amico; La Pan et al.). Channel per antenna
          from the long training and every pilot block (pilot blocks smoothed
          [1 2 1]/4, linear interpolation between them), estimated on the whitened
          samples and mapped back to the antennas; interference + noise
          covariance from the residuals at the known symbols; residual frequency from
          the phase progression over the pilot blocks, removed before interpolation
          (MMSE: each step weighed by the inverse covariance of the samples between the
          two blocks, the interferer as it is there).
          Decision-directed passes (p.rx_dd_iter) treat the previous decisions as known
          symbols and repeats the per-window estimation of the 'ideal' receiver, so
          an interferer channel that changes within the frame is followed; the
          channel estimator's outputs 4-5 come from the last pass.
          With the delay line the real receiver spans its delays (rx_taps.m):
          MRC over the antennas and the channel's symbol lags, then a linear MMSE
          equalizer of that channel and a white noise level (no spatial nulling: the
          baseline). Its synchronization searches the training's energy over the
          arrival window and the line's delays after it: the frequency where that
          energy summed over the delays peaks (a path one symbol off an arrival peaks
          1/(16 T) away on the chirp of the long training), the whitening whose
          frequency peak stands out more, the arrival the largest energy at that
          frequency, and the lags moved by whole symbols to where they hold the most of
          it. Its first pass takes the channel of every lag by LS on the training, its
          phase at every pilot block from the pilots' share of the block's samples.
          p.rx_ne_fix (absent or 'off' default; tokens joined by '+': rx_ne_fix_code
          below) changes steps of its first pass or adds per-frame diagnostic prints.
          MMSE over space-time vectors, every antenna's samples half a
          symbol apart around each symbol. Its synchronization: frequency first from
          the space-time coherence of the training (loaded with the noise floor, the
          median eigenvalue of the quiet slot's space-time covariance), the arrival
          from the antennas' coherence at that frequency. Its passes: the channel of
          our signal by LS on the symbols around every snapshot (the training's in
          the first pass, the whole frame's known and decided ones after), the
          interference + noise covariance of the residuals free of our signal, loaded
          with the noise floor; the first pass window by window with the phase of every
          window and the residual frequency from their slope, then DDI passes over the
          frame; per frame the space-time or the antennas-alone output, whichever
          reproduces the pilots better under weights whose last pass excludes the pilot
          rows.
          'ideal': known timing, frequency and transmitted symbols; per window of
          data symbols the LS channel estimate from the OTHER symbols of the window
          (leave-one-out) and the covariance of the residual r - h*s.
          'mrc'  : w = h,          window p.csi_block symbols (baseline)
          'mmse' : w = R^-1 * h, window p.mmse_window symbols (spatial_diversity
                   action: nulls up to n_rx-1 interferers; with white noise alone it is
                   MRC with an estimation loss);
                   'real' first pass: per window, whitening with the covariance of
                   the window and its neighbourhood (needs no symbol knowledge), the
                   nearest known symbols give the channel in that domain, MRC there
          Output 2 = received IQ of every antenna (sensing tap for the detector),
          output 3 = combiner output (data soft symbols), outputs 4-5 = the channel
          estimator's per-32-data-symbol channel estimates and the frame's
          interference + noise covariance, output 6 = synchronization: arrival
          [samples], frequency offset [Hz], timing peak over the window mean,
          second timing peak (more than one symbol away) over the first,
          fractional arrival [samples] from a parabola through the timing peak, sync
          coherence (0..1: the training's space-time coherence at the frame's arrival
          and frequency), the sync-failure flag (1: coherence below p.sync_coh_min,
          the training was not found; reported, not an erasure) and the pilots' mean
          squared error under the frame's final weights (space-time: the pilot rows
          excluded from the last pass's weights, of the output kept;
          antennas alone: MVDR weights from the decisions only; equalizer: its last
          pass); zeros with an ideal receiver.
          The receiver measurements of extract_closed_loop_frames.m use only
          outputs 1-6.
Seeds     p.seed, or drawn from the global stream when empty; channel, interferer
          channels, threat waveforms, AWGN and bit source all derive from it, each
          from its own stream (link_seed.m, seed_stream.m).
          Seed and Doppler reach the blocks through the Constant blocks 'Seed' and
          'Doppler', so link_seed.m changes them without a rebuild and the compiled
          block code is reused across seeds and UAV speeds.
```

## extract_closed_loop_frames.m

```text
EXTRACT_CLOSED_LOOP_FRAMES  Every frame of one sim() run: what the UAV receiver
measures, and the ground truth kept for evaluation. Single source for the
per-frame measurements of the dataset, the decision-layer pools and the GUI.
[F, T] = ...: T the run's ground-truth inputs (closed_loop_truth.m), from which the
truth under another p.fec is computed without a new run (pool_cell.m).

Inputs:
  out         Simulink SimulationOutput of the threat link (build_threat_model.m)
  p           params of the run (frame_length, sps, rolloff, filter_span, fec)
  delay_bits  Tx + Rx filter delay in bits (20); 0 with a quiet slot longer than
              the filter delay (the receiver then outputs each frame's own bits)

Output F (vectors 1 x nf, one entry per frame):
  nf, iq{f}   number of frames; received IQ of frame f on the reference antenna
  ref         reference antenna of each frame: the antenna with the highest SINR
  sinr_ant    SINR of every antenna [dB] (antennas x frames), diagnostics only
  Ground truth (evaluation and training reward only, never an input of the
  detector or of a policy):
    ber       bit error rate (with p.fec: decoded information bits); NaN when the
              frame runs past the aligned bit range (the last frame of a run
              without a quiet slot), and with p.fec for a last frame without its pair
    fer       1 when the frame has at least one bit error
  Receiver measurements (the transmitted bits and waveform are never used):
  The IQ measurements (rssi, sinr, env_corr, iot) are taken on the reference
  antenna, so a fault or airframe shadowing on either antenna does not bias them;
  the other antenna is compared with it (sinr_gap, branch_dip, branch_gap).
    rssi      received power on the reference antenna [dB]
    crc_fail  CRC-32 check of the frame failed: the packet is lost. The frame
              carries 1000 information bits + 32 CRC bits (p.crc_bits); the
              channel's actual error pattern of the frame is applied to a
              CRC-protected codeword and the codeword is checked (crc32_fail.m)
    ber_est   BER estimated from the combiner output: decision-directed SNR per
              32-symbol block, BER = mean of Q(sqrt(SNR)) over the blocks (QPSK,
              Alouini & Goldsmith 1999, eq. (15)), so bursts are averaged as conditional BERs
    snr_post  post-combining SNR estimate [dB]
    sinr      SINR on the reference antenna [dB]: LS fit of the waveform
              re-modulated from the receiver's own decisions to the received samples
    sinr_gap  SINR of the reference antenna minus the lowest SINR of the others [dB]
    env_corr  correlation between the residual power and the re-modulated
              envelope (32-sample block fit): ~0 for interference independent of
              our transmission, > 0 when it is triggered by it (reactive jamming)
    iot       interference over thermal [dB] (iot_db.m); the thermal floor is the
              receiver's calibration constant (thermal_nv.m)
    mmse_gain SINR gain of MMSE over MRC combining [dB] read from the interference
              covariance and the channel estimate of the decision-directed pass (optimum
              combining, Winters): a detector input; it follows the decisions, so it
              reads little gain where those fail (a strong or CW interferer)
    align     alignment of the dominant interference direction with the GCS
              channel (0 = orthogonal, 1 = same direction: no spatial null)
    mmse_pred predicted SINR gain of MMSE over MRC combining [dB] from the frame's
              known symbols only (mmse_predict.m): the policies' nulling input
    branch_dip deepest drop of one antenna's channel gain inside the frame [dB]:
              per antenna, median minus minimum of the 32-symbol channel-gain
              estimates, the larger of the antennas. A fading branch
              changes little within 0.5 ms (fd <= 267 Hz); a failing antenna
              drops by tens of dB (per-branch monitoring of a diversity receiver)
    branch_gap gap between the antennas' mean channel gains over the frame [dB]:
              fading moves both around the same mean, a shadowed antenna (the
              airframe between it and the GCS in a banking turn) stays tens of
              dB below the other (Khawaja et al.)
  The last four come from the receiver's channel estimator (per-32-symbol
  channel estimates and the frame's interference + noise covariance, the
  quantities MMSE combining uses; from the training, the pilots and the decision-directed passes).
  Quiet slot (p.quiet_symbols): the start of every frame carries no signal of ours.
    q_iot     interference over thermal in the quiet slot [dB], mean of the
              antennas: what occupies the channel while we are silent
    q_react   residual power while we transmit over the quiet-slot power on the
              reference antenna [dB]: ~0 for interference independent of us,
              large for a jammer that transmits only while it senses our signal
    coh       spatial coherence of the quiet slot: mean over the antenna pairs of
              |R_ij| / sqrt(R_ii R_jj) of the matched-filtered quiet-slot
              covariance (interference + noise, none of our signal; the
              covariance the real receiver whitens with before synchronization):
              thermal noise alone stays at its estimation floor at every Eb/N0,
              one directional source -> 1
    q_sfm     spectral flatness of the quiet slot, exp(mean ln S) / mean S of the
              periodogram averaged over the antennas: ~1 for noise and wideband
              interference, near 0 for a tone, one spectral line (Shahriar et al.
              2015, eq. 19, p. 7); a modulated signal in between
    q_par     peak-to-average power ratio of the quiet-slot envelope [dB] on the
              antenna with the most slot power: a tone's envelope is constant (envelope
              dynamic range as a feature: Grimaldi et al. 2019, p. 4)
    duty      share of the frame's 32-sample residual blocks on the reference antenna
              more than 3 dB over thermal: busy time over observed time (Cheema &
              Salous 2019, eq. 1, p. 5; duty cycle, Airshark F3, Rayanchu et al., p. 7)
    edges     busy/idle changes between those blocks: the energy edges of packets and
              bursts inside the frame (burst length, envelope ripple: Grimaldi et al.
              2019, p. 4; inter-pulse timing: Airshark, p. 5)
    est_margin  lowest over the antennas of the channel gain over the noise of its
              32-symbol estimate, |h|^2 / (R_aa / 32) [dB], floor -30 dB: below 0 dB
              the antenna's gain estimate is mostly noise
    gain_ant  mean channel gain of every antenna over the frame [dB] (antennas x
              frames), for measurements over several decision cycles
  Synchronization (receiver output 6; zeros with an ideal receiver):
    sync_d    arrival of the frame found from its training [samples]
    cfo_hz    frequency offset found from the training [Hz]
    sync_pk   timing peak over the mean of the arrival window (a clean frame stands out)
    sync_p2   second timing peak, more than one symbol away, over the first (two
              frames with our training on the air: a spoofer)
    sync_coh  coherence of the training with the received space-time snapshots at the
              frame's arrival and frequency, 0..1 (build_threat_model.m, st_coh)
    sync_fail 1 when sync_coh is below p.sync_coh_min: the training was not found
              (reported, not an erasure: the decoder's erasures are the erase flag)
    pilot_err mean squared error of the frame's pilots under its final weights, the
              unit-power pilot symbol as reference (build_threat_model.m, output 6)
    erase     1 when the frame is unreliable for a decoder: pilot_err above
              p.erase_pilot_mse (its bits are erasures for fec_packets.m)
  Ground truth: act, share of the frame with the threat on the air (packet traffic
  of benign interference, the sweeping jammer on our channel; for a combination the
  union over its components, build_threat_model.m output 2), analysis and labels only;
  act_comp (3 x frames), the share of each component in the threat's order, and lev_db
  (3 x frames), the level an additive component reaches over our signal on the weakest
  antenna in the frame [dB] (output 3; NaN beyond the threat's components).
  Idle time (p.idle_rssi_hz > 0): the RSSI of every antenna between the previous frame and
  this one (idle_rssi.m, from the run's own block values, idle_context.m, and the threat
  block's recorded schedule), idle_R (bins x antennas x frames, dB over the floor constant,
  NaN for the first frame), its record idle (24 x frames, idle_summary.m), the receiver's
  input of the fusion, and act_idle (1 x frames), the share of that idle time with one of the
  threat's emitters on the air (ground truth: the per-cycle labels, threat_active.m);
  idle_ctx and idle_on keep what idle_rssi.m read (an emitter of opportunity can be added
  to the same idle time afterwards, emitter_reading.m).
  Level calibration: cal_db, each antenna's calibration error [dB] (the model's 'Cal'
  block, flight_draws.m). The receiver reports its absolute levels with it: the received
  samples behind rssi, iot, q_iot, duty, edges and the detector image (iq) and the channel
  gains behind gain_ant and branch_gap are those of each antenna scaled by its error;
  ratios within a chain (sinr, env_corr, q_react, coh, q_sfm, q_par, est_margin,
  branch_dip) do not change, and the combiner and its predictions (mmse_gain, align)
  work on the samples as they are.
With p.proc_gain_db (rate_reduce, apply_countermeasure.m) the field is that of the
despread link, our signal up by the processing gain; a despreading receiver measures the
chip-rate field, where our signal keeps its power. The level measurements it takes there
are taken with our signal scaled back by the gain: our own received component on every
antenna (the threat block's output 4, Thr_sig, through the Level gain and the antenna's
calibration error: the field the despreading receiver sees at the chip rate, emulated
exactly) is scaled before rssi and the detector image (iq); a model without that output
takes the receiver's own estimate of it (the re-modulated decisions fitted per 32-sample
block, as for env_corr), which a receiver broken by a jammer gets wrong. gain_ant, our
channel's gain per antenna, loses the gain. The despread measurements keep it: ber_est, snr_post, sinr and
est_margin (the channel estimate over the despread pilots), so the Eb/N0 estimate
(sinr + iot) rises by the gain, which the link monitor takes out (policy_monitor.m); iot
and the residual measurements are those of the interference and noise, which keep their
power.
With p.fec (fec_interleave) ber, fer and crc_fail are those of the decoded packet,
1000 + 32 bits over p.fec_frames frames, decoded from the combiner output's soft values
with the erased frames' bits as erasures, one packet per frame pair: ber and fer on both
frames of the pair it ends on, crc_fail on the second only, when the receiver has
decoded it (NaN on the first; fec_packets.m).
```
