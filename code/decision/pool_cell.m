function [P, info] = pool_cell(p, threat, actions, ebno, geo, det, opt)
%POOL_CELL  Measured frames of one threat cell under every configuration:
%   the shared worker of build_policy_pools.m and build_clean_test_pools.m.
%   p        params with the threat and its severity configured (active_threat set)
%   threat   true threat name (apply_countermeasure.m)
%   actions  configuration names (policy_actions.m)
%   ebno     Eb/N0 grid [dB]
%   geo      1 x nS cell, one per Eb/N0: 1 x nSplit struct array, fields seed,
%            speed (km/h), run (ids), and optionally alt (m), ksig (dB), aoa1 (deg) and
%            rho, which replace the seed's altitude, K of our signal, first interferer
%            direction and receive correlation (NaN: the seed's own), frames (the run's
%            frames, default opt.F_SUB) and event (the frame before which the UAV's roll-in
%            brings the airframe into the line of sight, flight_draws.m geo.event_frame;
%            NaN: none);
%            one entry per geometry (sub-run); the same geometries under every
%            configuration (common random numbers)
%   det      detector: net, ood, classes, mu, sd (feature normalization), fs; [] = no
%            detector (link measurements and ground truth only: survivability maps);
%            optional core3.net, the three-state CNN (core_cnn_config.m): its probabilities
%            of every frame's image, on the CPU, in probs3 (frames x 3, clean, narrowband,
%            wideband); without it the pools hold no probs3 field
%   opt      F_SUB (frames per sub-run), tw (temporal window), delay_bits
%   P        {nS, nA, nSplit} pools; per frame: probs (classes x ... stored N x C),
%            maha, feat (link_features.m), gant (mean channel gain of every antenna),
%            ber and fer (ground truth), crc (the receiver's CRC result, NaN on a coded
%            packet's first frame), run, aoa, act (share of the frame with the threat
%            on the air, the union over a combination's components), act_comp (frames x 3,
%            each component's share in the threat's order), ebno_rx (received Eb/N0
%            [dB]: the Eb/N0 of the configuration, its gain and the relay loss included,
%            less the path-loss step on the frames where it is on the air, received_ebno.m),
%            idle (frames x 24, the record of the idle time before the frame,
%            idle_summary.m), act_idle (the share of that idle time with the threat on
%            the air: the per-cycle labels, threat_active.m) and mmse_pred (the predicted
%            MMSE gain over MRC [dB] from the frame's known symbols, mmse_predict.m: the
%            policies' nulling input)
%   info     configurations actually simulated: n_unique of them, map the one whose frames
%            each configuration takes (identical physics is simulated once). A configuration
%            that differs from an earlier one in p.fec alone shares its run and gets its own
%            ground truth and CRC from it (pool_configs.m, closed_loop_truth.m)
modelName = 'UAV_GCS_Threat_Link';
nA = numel(actions); nS = numel(ebno); nSp = numel(geo{1});
stop_of = @(nf) num2str((nf - 1) * p.frame_duration);   % frames at 0 .. the stop time: nf of them, whole FEC packets
P = cell(nS, nA, nSp);
[C, map, twin] = pool_configs(p, threat, actions);
info = struct('n_unique', sum(map == 1:nA), 'map', map);
ic = idle_cache('new');                             % the idle time's channel powers, shared by the configurations' runs
for a = find(twin == 1:nA)
    tw = find(twin == a);                           % this run's configurations, a first
    p2 = C(a).p; g_db = C(a).g_db;
    build_threat_model(p2);
    if ~isempty(det), det.nv = thermal_nv(p2); end         % the receiver's thermal floor (spec_image.m)
    for s = 1:nS
        snr_dB = ebno(s) + 10*log10(p2.bits_per_symbol) - 10*log10(p2.sps);
        loss = 0; if isfield(p2, 'link_loss_db'), loss = p2.link_loss_db; end   % extra path loss (relay experiment)
        set_link_snr(modelName, snr_dB + g_db - loss, p2);
        for sp = 1:nSp
            g = geo{s}(sp);
            if isempty(det), Q0 = empty_pool(0, 0); else, Q0 = empty_pool(numel(det.classes), numel(det.mu), core3_on(det)); end
            Q = repmat({Q0}, 1, numel(tw));
            for r = 1:numel(g.seed)
                seed = g.seed(r);
                fd = g.speed(r) / 3.6 * p.carrier_freq / p.c_light;
                nf = geo_value(g, 'frames', r); if ~isfinite(nf), nf = opt.F_SUB; end
                d = link_seed(modelName, seed, fd, struct('ebno', ebno(s), 'alt_m', geo_value(g, 'alt', r), ...
                    'k_sig_db', geo_value(g, 'ksig', r), 'aoa1_deg', geo_value(g, 'aoa1', r), 'rho', geo_value(g, 'rho', r), ...
                    'event_frame', geo_value(g, 'event', r), 'frames', nf));
                [F, T] = extract_closed_loop_frames(sim(modelName, 'StopTime', stop_of(nf)), p2, opt.delay_bits, ic);
                disk_guard;
                erx = received_ebno(p2.active_threat, ebno(s) + g_db - loss, F.act_comp, p2.path_loss_db);
                for i = 1:numel(tw)
                    if i > 1, [F.ber, F.fer, F.crc_fail] = closed_loop_truth(T, C(tw(i)).p); end   % the twin's own truth
                    Q{i} = add_run(Q{i}, F, det, opt.tw, g.run(r), d.aoa, erx);
                end
            end
            P(s, tw, sp) = Q;
        end
    end
end
for a = find(map ~= 1:nA)                           % same physics as an earlier configuration
    P(:, a, :) = P(:, map(a), :);
end
end

function Q = empty_pool(nC, nF, c3)
Q = struct('probs', zeros(0, nC, 'single'), 'maha', zeros(0, 1, 'single'), 'feat', zeros(0, nF, 'single'), ...
    'gant', zeros(0, 0, 'single'), 'ber', zeros(0, 1), 'fer', zeros(0, 1, 'single'), 'crc', zeros(0, 1, 'single'), ...
    'run', zeros(0, 1), ...
    'aoa', zeros(0, 3, 'single'), 'act', zeros(0, 1, 'single'), 'act_comp', zeros(0, 3, 'single'), ...
    'ebno_rx', zeros(0, 1, 'single'), 'idle', zeros(0, numel(idle_summary('names')), 'single'), ...
    'act_idle', zeros(0, 1, 'single'), 'bch', zeros(0, 0, 'single'), 'mmse_pred', zeros(0, 1, 'single'));
if nargin > 2 && c3, Q.probs3 = zeros(0, 3, 'single'); end
end

function on = core3_on(det)
% The three-state CNN scores the frames too.
on = isfield(det, 'core3') && ~isempty(det.core3);
end

function v = geo_value(g, f, r)
% Field f of geometry r, NaN when the geometries do not set it.
if isfield(g, f), v = g.(f)(r); else, v = NaN; end
end

function Q = add_run(Q, F, det, tw, run_id, aoa, erx)
% Complete frames of one sub-run with the detector outputs and link features.
v = find(~isnan(F.ber));
if isempty(v), return; end
n = numel(v);
if ~isempty(det)
    X = zeros(128, 128, 1, n, 'single'); Fr = zeros(n, numel(det.mu));
    for i = 1:n
        X(:, :, 1, i) = spec_image(F.iq{v(i)}, det.fs, det.nv);
        Fr(i, :) = link_features(F, v(i), tw);
    end
    [probs, maha] = detect_scores(det.net, det.ood, X, ((Fr - det.mu) ./ det.sd)', 'cpu');
    Q.probs = [Q.probs; single(probs')]; Q.maha = [Q.maha; single(maha(:))]; Q.feat = [Q.feat; single(Fr)];
    if core3_on(det)
        p3 = spec_scores(det.core3.net, X, 'cpu');
        assert(isequal(size(p3), [n 3]), 'pool_cell:probs3', 'pool_cell: the three-state CNN returned %s scores for %d frames', mat2str(size(p3)), n);
        Q.probs3 = [Q.probs3; single(p3)];
    end
end
if isfield(F, 'gain_ant'), Q.gant = [Q.gant; single(F.gain_ant(:, v)')]; end
Q.ber = [Q.ber; F.ber(v)']; Q.fer = [Q.fer; single(F.fer(v)')]; Q.crc = [Q.crc; single(F.crc_fail(v)')];
Q.run = [Q.run; repmat(run_id, n, 1)];
a3 = nan(1, 3); a3(1:min(3, numel(aoa))) = aoa(1:min(3, numel(aoa)));
Q.aoa = [Q.aoa; repmat(single(a3), n, 1)];
Q.act = [Q.act; single(F.act(v)')];
Q.act_comp = [Q.act_comp; single(F.act_comp(:, v)')];
Q.ebno_rx = [Q.ebno_rx; single(erx(v)')];
Q.idle = [Q.idle; single(F.idle(:, v)')]; Q.act_idle = [Q.act_idle; single(F.act_idle(v)')];
Q.bch = [Q.bch; single(F.bch(:, v)')];
Q.mmse_pred = [Q.mmse_pred; single(F.mmse_pred(v)')];
end
