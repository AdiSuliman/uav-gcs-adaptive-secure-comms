function [F, T] = extract_closed_loop_frames(out, p, delay_bits)
%EXTRACT_CLOSED_LOOP_FRAMES  Every frame of one sim() run: what the UAV receiver
% measures, and the ground truth kept for evaluation. Single source for the
% per-frame measurements of the dataset, the decision-layer pools and the GUI.
% [F, T] = ...: T the run's ground-truth inputs (closed_loop_truth.m), from which the
% truth under another p.fec is computed without a new run (pool_cell.m).
%
% Inputs:
%   out         Simulink SimulationOutput of the threat link (build_threat_model.m)
%   p           params of the run (frame_length, sps, rolloff, filter_span, fec)
%   delay_bits  Tx + Rx filter delay in bits (20); 0 with a quiet slot longer than
%               the filter delay (the receiver then outputs each frame's own bits)
%
% Output F, one entry per frame (1 x nf unless stated):
%   nf, iq{f}, ref, sinr_ant (antennas x frames, diagnostics only)
%   Ground truth, for evaluation and the training reward only, never an input of the detector
%   or of a policy: ber, fer, act, act_comp (3 x frames), lev_db (3 x frames), act_idle.
%   Receiver measurements (the transmitted bits and waveform are never used): rssi, crc_fail,
%   ber_est, snr_post, sinr, sinr_gap, env_corr, iot, mmse_gain, align, mmse_pred, branch_dip,
%   branch_gap; quiet slot q_iot, q_react, coh, q_sfm, q_par; duty, edges, est_margin,
%   gain_ant (antennas x frames); synchronization (receiver output 6) sync_d, cfo_hz, sync_pk,
%   sync_p2, sync_coh, sync_fail, pilot_err, erase; idle time (p.idle_rssi_hz > 0) idle_R,
%   idle, idle_ctx, idle_on; level calibration cal_db.
% Every field's definition and source, and the p.proc_gain_db and p.fec cases:
% docs/link_model_notes.md of the documentation repository (uav-gcs-v7-docs).
% An output the model did not log (Cal_db, Thr_sig, Thr_act, Thr_comp: an older model) falls
% back with a warning, once per session, as does a Thr_act or Thr_comp more than one sample
% short of the frames (its last sample repeated); a Thr_comp of another size stops.

NQ = 0; if isfield(p, 'quiet_symbols'), NQ = p.quiet_symbols; end
if NQ >= p.filter_span, delay_bits = 0; end              % the receiver aligns each frame's bits
txb = double(squeeze(out.get('tx_bits_out')));
rxb = double(squeeze(out.get('rx_bits_out')));
iqa = out.get('Rx_IQ');                                  % samples x antennas x frames
zc  = squeeze(out.get('Rx_Z'));
Hq  = out.get('Rx_H');
Rq  = out.get('Rx_R');
syr = out.get('Rx_S');
if ismatrix(iqa), iqa = reshape(iqa, size(iqa, 1), 1, []); end
if isvector(zc), zc = zc(:); end
[ns, na, nf] = size(iqa);
logged = out.who;                                        % the run's logged outputs (an older model lacks some)
cal_db = zeros(1, na);
if ismember('Cal_db', logged)
    c = out.get('Cal_db');
    if ndims(c) == 3, c = permute(c, [3 2 1]); end      % 1 x antennas x samples: a row per sample
    if ~isempty(c), cal_db = reshape(c(1, 1:na), 1, na); end
else
    warn_once('absent', 'Cal_db', 'no Cal_db output: the receivers read without a calibration error (0 dB)');
end
gcal = reshape(10.^(cal_db / 20), 1, na);
iqa = iqa .* gcal;                                       % the levels as the receiver reports them
if numel(syr) ~= 8 * nf
    error('extract_closed_loop_frames: receiver output 6 holds %d values for %d frames, not 8 per frame (a model built before its eighth row: rebuild it)', numel(syr), nf);
end
sy = reshape(syr, 8, nf);

tx_all = txb(:); rx_all = rxb(:);
Lmax = min(numel(tx_all), numel(rx_all)) - delay_bits;
tx_al = tx_all(1:Lmax);
rx_al = rx_all(delay_bits+1:delay_bits+Lmax);

F = struct('nf', nf);
F.sync_d = sy(1, 1:nf); F.cfo_hz = sy(2, 1:nf); F.sync_pk = sy(3, 1:nf); F.sync_p2 = sy(4, 1:nf);
F.sync_coh = sy(6, 1:nf); F.sync_fail = sy(7, 1:nf); F.pilot_err = sy(8, 1:nf);
F.erase = false(1, nf);
if isfield(p, 'erase_pilot_mse'), F.erase = F.pilot_err > p.erase_pilot_mse; end

% Ground truth and CRC: the only part that reads p.fec (closed_loop_truth.m)
T = struct('tx_al', tx_al, 'rx_al', rx_al, 'iq', reshape(iqa(:, 1, :), ns, nf), 'zc', zc, ...
    'delay_bits', delay_bits, 'nf', nf, 'erase', F.erase, 'pilot_err', F.pilot_err);
[F.ber, F.fer, F.crc_fail] = closed_loop_truth(T, p);

% Decision-directed link quality, channel-estimator spatial measurements
[F.ber_est, F.snr_post] = symbol_metrics(zc, p);
[F.mmse_gain, F.align] = spatial_metrics(Hq, Rq, nf);
F.mmse_pred = mmse_predict(iqa ./ gcal, p, sy);             % the combiner's samples, before the level calibration
F.branch_dip = branch_dip(Hq, nf);
F.branch_gap = branch_gap(Hq .* gcal(:), nf);
F.gain_ant = gain_ant(Hq .* gcal(:), nf);
F.cal_db = cal_db;
F.est_margin = est_margin(Hq, Rq, nf);
F.hq = branch_channel(Hq .* gcal(:), nf); F.hq_nb = size(Hq, 2);   % every antenna's frame-mean channel (branch_record.m)
F.rq = branch_noise(Rq, nf, gcal);
xh = remod_frames(rx_all(delay_bits+1:end), p, ns, nf, sy(1, 1:nf) + sy(5, 1:nf), sy(2, 1:nf));
tdl_max = 0; if isfield(p, 'tdl') && p.tdl && isfield(p, 'tdl_max_ns'), tdl_max = p.tdl_max_ns; end
[F.cir, F.cir_nv, F.cir_d] = lag_channels(xh, iqa, NQ * p.sps, p.sps, -3:1 + ceil(tdl_max * 1e-9 * p.symbol_rate));   % every antenna's channel at whole-symbol lags
qn = NQ * p.sps;                                         % quiet slot before the frame: free of our pulse tails
F.coh = quiet_coherence(iqa, p, qn);
[F.q_sfm, F.q_par] = quiet_shape(iqa, qn);
nv = thermal_nv(p);                                      % thermal noise power per sample
dat = (qn + 1:ns)';                                      % samples that carry our signal
rs = nan(na, nf); sn = nan(na, nf); ec = nan(na, nf); io = nan(na, nf); pe = nan(na, nf); pq = nan(na, nf);
du = nan(na, nf); ed = nan(na, nf);
gp = 0; if isfield(p, 'proc_gain_db') && ~isempty(p.proc_gain_db), gp = p.proc_gain_db; end
ys = [];                                                 % our own received component (rate_reduce)
if gp > 0
    mdl = out.SimulationMetadata.ModelInfo.ModelName;
    if ~ismember('Thr_sig', logged)
        warn_once('absent', 'Thr_sig', 'no Thr_sig output: the chip-rate field from the decided waveform');
    elseif bdIsLoaded(mdl)                               % a stored out without its model: the decided waveform
        ys = out.get('Thr_sig') * str2double(get_param([mdl '/Level'], 'Gain'));
        ys = ys(:, :, 1:nf) .* gcal;
    end
end
for a = 1:na
    ia = reshape(iqa(:, a, :), ns, nf);
    rs(a, :) = 10*log10(mean(abs(ia(dat, :)).^2, 1) + eps);
    [sn(a, :), ec(a, :), pe(a, :), du(a, :), ed(a, :)] = residual_metrics(xh(dat, :), ia(dat, :), nv);
    io(a, :) = iot_db(rs(a, :), sn(a, :), nv);
    if qn > 0, pq(a, :) = mean(abs(ia(1:qn, :)).^2, 1); end
    if gp > 0 && ~isempty(ys)                            % the chip-rate field of the level measurements
        ia = ia - (1 - 10^(-gp / 20)) * reshape(ys(:, a, :), ns, nf);
        iqa(:, a, :) = reshape(ia, ns, 1, nf);
        rs(a, :) = 10*log10(mean(abs(ia(dat, :)).^2, 1) + eps);
    elseif gp > 0
        ia(dat, :) = chip_field(xh(dat, :), ia(dat, :), gp);
        iqa(:, a, :) = reshape(ia, ns, 1, nf);
        rs(a, :) = 10*log10(mean(abs(ia(dat, :)).^2, 1) + eps);
    end
end
if gp > 0, F.gain_ant = F.gain_ant - gp; end
F.bch = branch_record(F);                                % the fusion's branch-coherence record (window_cues.m)
s0 = sn; s0(isnan(s0)) = -Inf;
[~, ref] = max(s0, [], 1);                                  % reference antenna per frame
k = sub2ind([na nf], ref, 1:nf);
F.ref = ref; F.sinr_ant = sn;
F.iq = arrayfun(@(f) iqa(:, ref(f), f), 1:nf, 'UniformOutput', false);
F.rssi = rs(k); F.sinr = sn(k); F.env_corr = ec(k); F.iot = io(k);
F.sinr_gap = F.sinr - min(sn, [], 1);
F.duty = du(k); F.edges = ed(k);
if ismember('Thr_act', logged)
    a = squeeze(out.get('Thr_act'));
    F.act = pad_last(reshape(a(1:min(nf, numel(a))), 1, []), nf, 'Thr_act');
else
    F.act = ones(1, nf);
    warn_once('absent', 'Thr_act', 'no Thr_act output: the threat counts as on the air in every frame');
end
F.act_comp = [F.act; nan(2, nf)]; F.lev_db = nan(3, nf);
ion = [];
if ismember('Thr_comp', logged)
    c = out.get('Thr_comp');
    nc = size(c, 2); if ndims(c) == 3, nc = numel(c) / size(c, 3); end   % 6, then the idle on-shares
    if nc < 6 || mod(nc - 6, 3) ~= 0
        error('extract_closed_loop_frames:thr_comp', ['extract_closed_loop_frames: Thr_comp holds %g values per sample, ' ...
            'not 6 and 3 per idle bin'], nc);
    end
    if ndims(c) == 3, c = reshape(c, nc, []); else, c = reshape(c, [], nc).'; end
    c = pad_last(c(:, 1:min(nf, size(c, 2))), nf, 'Thr_comp');
    F.act_comp = c(1:3, :); F.lev_db = c(4:6, :);
    if nc > 6, ion = permute(reshape(c(7:end, :), [], 3, nf), [2 1 3]); end
else
    warn_once('absent', 'Thr_comp', 'no Thr_comp output: no per-component activity, levels or idle on-shares');
end
F.q_iot = 10*log10(mean(pq, 1) / nv);
F.q_react = 10*log10(pe(k) ./ pq(k));
[F.idle, F.act_idle, F.idle_R, F.idle_ctx, F.idle_on] = idle_measure(out, p, ion, nf);
end

function [S, A, R, ctx, ion] = idle_measure(out, p, ion, nf)
% The idle time before every frame (idle_rssi.m, idle_summary.m): S its record (24 x frames),
% A the share of it with the threat on the air, R the RSSI (bins x antennas x frames), ctx the
% run's block values; NaN without idle sensing (p.idle_rssi_hz 0) or the model's blocks.
nm = idle_summary('names');
S = nan(numel(nm), nf); A = nan(1, nf); R = []; ctx = [];
if ~isfield(p, 'idle_rssi_hz') || isempty(p.idle_rssi_hz) || p.idle_rssi_hz <= 0, return; end
try
    ctx = idle_context(out.SimulationMetadata.ModelInfo.ModelName);
catch
    ctx = [];
end
if isempty(ctx), return; end
[R, A] = idle_rssi(p, ctx, ion, 1:nf);
S = idle_summary(R, p)';
R = single(R); ion = single(ion);
end

function x = pad_last(x, nf, name)
% x (rows x samples) to nf samples, the last sample repeated; more than one missing warns.
k = size(x, 2);
if k >= nf, return; end
if nf - k > 1
    warn_once('pad', name, sprintf('%s holds %d samples for %d frames: the last one repeated', name, k, nf));
end
x(:, k+1:nf) = repmat(x(:, k), 1, nf - k);
end

function warn_once(kind, name, msg)
% A warning the first time this session meets an absent or short output.
persistent seen
if isempty(seen), seen = {}; end
key = [kind ':' name];
if any(strcmp(seen, key)), return; end
seen{end+1} = key;
warning(['extract_closed_loop_frames:' kind], '%s', msg);
end

%% ===================== Symbol-level estimates =====================
function [ber_est, snr_post] = symbol_metrics(zc, p)
% Decisions of the combiner output are the reference: per 32-symbol block the
% complex gain g and the error z - g*s give the SNR (error vector magnitude).
B = 32; Dt = p.filter_span;
nf = size(zc, 2);
ber_est = nan(1, nf); snr_post = nan(1, nf);
for f = 1:nf
    z = zc(:, f);
    if f == 1, z = z(Dt+1:end); end                    % filter transient of the first frame
    s = (sign0(real(z)) + 1j * sign0(imag(z))) / sqrt(2);
    nb = floor(numel(z) / B);
    pb = zeros(1, nb); gs = zeros(1, nb); es = zeros(1, nb);
    for b = 1:nb
        k = (b-1)*B + (1:B);
        g = mean(z(k) .* conj(s(k)));
        gs(b) = abs(g)^2; es(b) = mean(abs(z(k) - g * s(k)).^2);
        pb(b) = 0.5 * erfc(sqrt(gs(b) / max(es(b), eps) / 2));
    end
    ber_est(f) = mean(pb);
    snr_post(f) = 10*log10(mean(gs) / max(mean(es), eps));
end
end

function y = sign0(x)
y = sign(x); y(y == 0) = 1;
end

function [mmse_gain, align] = spatial_metrics(Hq, Rq, nf)
% Hq: antennas x blocks x frames channel estimates, Rq: antennas x antennas x
% frames interference + noise covariance, both from the receiver's estimator.
mmse_gain = nan(1, nf); align = nan(1, nf);
nr = size(Rq, 1);
for f = 1:min(nf, size(Rq, 3))
    R = Rq(:, :, f); R = (R + R') / 2;
    H = Hq(:, :, f);
    [V, D] = eig(R);
    [~, im] = max(real(diag(D)));
    v1 = V(:, im);
    Ri = inv(R + 1e-9 * real(trace(R)) * eye(nr));
    nb = size(H, 2);
    G = zeros(1, nb); A = zeros(1, nb);
    for b = 1:nb
        h = H(:, b); hh = real(h' * h);
        G(b) = real(h' * Ri * h) * real(h' * R * h) / max(hh^2, eps);
        A(b) = abs(v1' * h)^2 / max(hh, eps);
    end
    mmse_gain(f) = 10*log10(mean(G));
    align(f) = mean(A);
end
end

function d = branch_dip(Hq, nf)
% Deepest within-frame drop of one antenna's channel gain [dB] (Hq: antennas x
% blocks x frames): per antenna, median minus minimum over the blocks.
d = nan(1, nf);
for f = 1:min(nf, size(Hq, 3))
    g = 20*log10(abs(Hq(:, :, f)) + eps);
    if f == 1, g = g(:, 2:end); end                      % filter transient in the first block of the run
    d(f) = max(median(g, 2) - min(g, [], 2));
end
end

function d = branch_gap(Hq, nf)
% Gap between the largest and smallest mean channel gain of the antennas over the
% frame [dB] (Hq: antennas x blocks x frames).
d = nan(1, nf);
for f = 1:min(nf, size(Hq, 3))
    g = 10*log10(mean(abs(Hq(:, :, f)).^2, 2) + eps);
    d(f) = max(g) - min(g);
end
end

%% ===================== Sample-level estimates =====================
function X = remod_frames(bits, p, ns, nf, dly, cfo)
% Transmit waveform rebuilt from the receiver's decisions (frame_layout.m: training,
% pilots, the decided data symbols, quiet slot; same QPSK mapping and RRC filter as
% the transmitter), cut into frames of ns samples and moved to the arrival time and
% frequency offset the receiver found; frames whose decisions are incomplete are NaN.
X = nan(ns, nf);
L = frame_layout(p);
nfr = min(nf, floor(numel(bits) / p.frame_length));
if nfr < 1, return; end
txf = comm.RaisedCosineTransmitFilter('RolloffFactor', p.rolloff, 'FilterSpanInSymbols', p.filter_span, ...
    'OutputSamplesPerSymbol', p.sps);
S = repmat(L.tmpl, 1, nfr);
S(L.idx_data, :) = reshape(pskmod(bits(1:nfr*p.frame_length), 4, pi/4, 'gray', 'InputType', 'bit'), L.n_data, nfr);
x = txf(S(:));
nc = min(nfr, floor(numel(x) / ns));
X(:, 1:nc) = reshape(x(1:nc*ns), ns, nc);
fs = p.symbol_rate * p.sps;
kk = [0:ceil(ns/2)-1, -floor(ns/2):-1]';
t = (0:ns-1)' / fs;
for f = 1:nc
    if dly(f) ~= 0
        X(:, f) = ifft(fft(X(:, f)) .* exp(-1j*2*pi*kk*dly(f)/ns));
    end
    if cfo(f) ~= 0
        X(:, f) = X(:, f) .* exp(1j*2*pi*cfo(f)*t);
    end
end
end

function [sinr, ec, pe, du, ed] = residual_metrics(x, r, nv)
% Per frame: whole-frame LS gain for the SINR and the residual power pe;
% 32-sample block LS gains (absorb fading and gain steps) for the residual used in
% the envelope correlation, and the residual blocks more than 3 dB over the thermal
% power nv: their share du and the busy/idle changes between them ed.
B = 32;
nf = size(r, 2);
sinr = nan(1, nf); ec = nan(1, nf); pe = nan(1, nf); du = nan(1, nf); ed = nan(1, nf);
for f = 1:nf
    xf = x(:, f); rf = r(:, f);
    if any(isnan(xf)), continue; end
    px = real(xf' * xf);
    if px <= 0, continue; end
    h = (xf' * rf) / px;
    e = rf - h * xf;
    sinr(f) = 10*log10(abs(h)^2 * px / max(real(e' * e), eps));
    pe(f) = real(e' * e) / numel(e);
    n = floor(numel(xf) / B) * B;
    X = reshape(xf(1:n), B, []); R = reshape(rf(1:n), B, []);
    hb = sum(conj(X) .* R, 1) ./ max(sum(abs(X).^2, 1), eps);
    E = R - X .* hb;
    c = corrcoef(abs(E(:)).^2, abs(X(:)).^2);
    ec(f) = c(1, 2);
    if isfinite(nv)
        busy = mean(abs(E).^2, 1) > 2 * nv;
        du(f) = mean(busy); ed(f) = sum(diff(busy) ~= 0);
    end
end
end

function r = chip_field(x, r, g)
% The received samples r (samples x frames) with our own signal scaled down by g dB: the
% re-modulated waveform x fitted to r per 32-sample block (the last block's gain for the
% samples after the last whole block); frames without complete decisions are kept.
B = 32; c = 1 - 10^(-g / 20);
for f = 1:size(r, 2)
    xf = x(:, f);
    if any(isnan(xf)), continue; end
    n = floor(numel(xf) / B) * B;
    if n == 0, continue; end
    X = reshape(xf(1:n), B, []); R = reshape(r(1:n, f), B, []);
    hb = sum(conj(X) .* R, 1) ./ max(sum(abs(X).^2, 1), eps);
    s = [reshape(X .* hb, [], 1); xf(n+1:end) * hb(end)];
    r(:, f) = r(:, f) - c * s;
end
end

function coh = quiet_coherence(iqa, p, qn)
% Spatial coherence of every frame's quiet slot, no signal of ours. The receive filter
% runs over the whole run as in the receiver, and the slot counts, as there, from its
% first sample whose filter memory lies in this frame (consecutive frames are a
% decision cycle apart in channel time).
[ns, na, nf] = size(iqa);
coh = nan(1, nf);
q0 = p.filter_span * p.sps + 1;
if qn < q0, return; end
h = rcosdesign(p.rolloff, p.filter_span, p.sps, 'sqrt');
rf = reshape(filter(h, 1, reshape(permute(iqa, [1 3 2]), ns * nf, na)), ns, nf, na);
for f = 1:nf
    q = reshape(rf(q0:qn, f, :), qn - q0 + 1, na);
    coh(f) = pair_coherence(q' * q);
end
end

function c = pair_coherence(R)
% Mean over the antenna pairs of |R_ij| / sqrt(R_ii R_jj); 0 with one antenna.
nr = size(R, 1);
dg = real(diag(R));
c = 0; np = 0;
for i = 1:nr
    for j = i+1:nr
        c = c + abs(R(i, j)) / sqrt(max(dg(i) * dg(j), eps)); np = np + 1;
    end
end
c = c / max(np, 1);
end

function [sfm, par] = quiet_shape(iqa, qn)
% Spectral flatness of the quiet slot (periodogram averaged over the antennas) and the
% peak-to-average power of its envelope on the antenna with the most slot power [dB].
[~, na, nf] = size(iqa);
sfm = nan(1, nf); par = nan(1, nf);
if qn < 2, return; end
for f = 1:nf
    q = reshape(iqa(1:qn, :, f), qn, na);
    S = mean(abs(fft(q, [], 1)).^2, 2) + eps;
    sfm(f) = exp(mean(log(S))) / mean(S);
    pw = abs(q).^2;
    [~, a] = max(sum(pw, 1));
    par(f) = 10*log10(max(pw(:, a)) / max(mean(pw(:, a)), eps));
end
end

function m = est_margin(Hq, Rq, nf)
% Lowest over the antennas of |h|^2 over the noise of its 32-symbol estimate, R_aa / 32
% [dB] (Hq: antennas x blocks x frames, Rq: antennas x antennas x frames). The mean
% |h_est|^2 holds that noise once, so it is taken out; floor -30 dB.
m = nan(1, nf);
for f = 1:min([nf, size(Hq, 3), size(Rq, 3)])
    g = mean(abs(Hq(:, :, f)).^2, 2);
    m(f) = 10*log10(max(min(32 * g ./ max(real(diag(Rq(:, :, f))), eps)) - 1, 1e-3));
end
end

function d = gain_ant(Hq, nf)
% Mean channel gain of every antenna over the frame [dB] (antennas x frames).
d = nan(size(Hq, 1), nf);
for f = 1:min(nf, size(Hq, 3))
    d(:, f) = 10*log10(mean(abs(Hq(:, :, f)).^2, 2) + eps);
end
end

function h = branch_channel(Hq, nf)
% Frame mean of every antenna's complex channel estimate (antennas x frames).
h = nan(size(Hq, 1), nf);
for f = 1:min(nf, size(Hq, 3)), h(:, f) = mean(Hq(:, :, f), 2); end
end

function r = branch_noise(Rq, nf, gcal)
% Residual power of every antenna per frame (the diagonal of the residual covariance), on
% the scale of the calibrated channel estimates.
r = nan(size(Rq, 1), nf);
for f = 1:min(nf, size(Rq, 3)), r(:, f) = real(diag(Rq(:, :, f))) .* abs(gcal(:)).^2; end
end

function [G, nv, dg] = lag_channels(xh, iqa, qn, sps, lags)
% Every antenna's channel at whole-symbol lags from the receiver's arrival: LS of its
% received samples on the frame rebuilt from the decisions (remod_frames), delayed by each
% lag (antennas x lags x frames); nv the residual power per antenna, dg the diagonal of
% inv(X'X) per lag (the estimate's noise power is nv dg). The equalizer's first pass
% estimates the same lag channels from the training (build_threat_model.m, eq_train).
[ns, na, nf] = size(iqa); nl = numel(lags);
G = nan(na, nl, nf); nv = nan(na, nf); dg = nan(nl, nf); dat = (qn + 1:ns)';
for f = 1:min(nf, size(xh, 2))
    x = xh(:, f); if any(isnan(x)), continue; end
    X = zeros(ns, nl);
    for i = 1:nl
        k = lags(i) * sps;
        if k >= 0, X(k + 1:end, i) = x(1:end - k); else, X(1:end + k, i) = x(1 - k:end); end
    end
    Xd = X(dat, :); R = reshape(iqa(dat, :, f), [], na);
    g = Xd \ R; E = R - Xd * g;
    G(:, :, f) = g.'; nv(:, f) = mean(abs(E).^2, 1).'; dg(:, f) = real(diag(inv(Xd' * Xd)));
end
end
