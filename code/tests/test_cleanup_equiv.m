function tests = test_cleanup_equiv
%TEST_CLEANUP_EQUIV  The shared helpers of the cleanup (batch B3) against the local copies they
%   replace: each local copy is read from the base commit (16831e1) through parent_copy_rev and run
%   beside the shared file on the same inputs. The run-time changes of batch B5 against their base
%   commit (eec6ed8), the same way. Run from the repository root:
%   results = runtests('code/tests/test_cleanup_equiv.m').
tests = functiontests(localfunctions);
end

function setupOnce(tc)
tc.TestData.root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(tc.TestData.root, 'code'));
setup_paths;
addpath(fullfile(tc.TestData.root, 'code', 'tests', 'helpers'));
tc.TestData.base = '16831e1';                            % the batch's base commit
tc.TestData.base5 = 'eec6ed8';                           % batch B5's
tmp_workdir(tc);
end

function teardownOnce(tc)
cd(tc.TestData.cwd);
end

%% ---------- ternary ----------
function test_ternary_decision_dev(tc)
% Row 1: the decision and dev copies.
ternary_vs(tc, {'code/decision/aprime_admit.m', 'code/decision/choose_drop_threshold.m', 'code/decision/clt_step.m', ...
    'code/decision/dconf_step.m', 'code/decision/experiment_core_bw.m', 'code/decision/lb_adopt.m', ...
    'code/decision/relm_adopt.m', 'code/decision/rule_based_policy.m', 'code/decision/s1g_adopt.m', ...
    'code/dev/dev_d91_compare.m', 'code/dev/dev_fec_burst.m'}, 'ternary');
end

%% ---------- cp_upper ----------
function test_cp_upper_both_forms(tc)
% Row 2: cp_upper(k, n) is the 1-at-n=0 copies' (lb_adopt, nb_pick), cp_upper(k, n, true) the
% NaN-at-n=0 copies' (choose_drop_threshold, clt_step, dconf_step), for n = 0..60, k = 0..n.
one = {'code/decision/lb_adopt.m', 'code/decision/nb_pick.m'};
nan0 = {'code/decision/choose_drop_threshold.m', 'code/decision/clt_step.m', 'code/decision/dconf_step.m'};
F = [cellfun(@(r) {old_fn(tc, r, {'cp_upper'}, ['cp1_' strrep(r(15:end - 2), '_', '')]), false}, one, 'UniformOutput', false), ...
    cellfun(@(r) {old_fn(tc, r, {'cp_upper'}, ['cpn_' strrep(r(15:end - 2), '_', '')]), true}, nan0, 'UniformOutput', false)];
R = [one, nan0];
for q = 1:numel(F)
    old = F{q}{1}; nf = F{q}{2};
    for n = 0:60
        for k = 0:n
            if nf, u = cp_upper(k, n, true); else, u = cp_upper(k, n); end
            verifyTrue(tc, isequaln(u, old(k, n)), sprintf('%s: k %d, n %d', R{q}, k, n));
        end
    end
    if ~nf, verifyTrue(tc, isequaln(cp_upper(0, 0, false), old(0, 0)), R{q}); end
end
verifyEqual(tc, cp_upper(0, 0), 1); verifyTrue(tc, isnan(cp_upper(0, 0, true)));
end

%% ---------- file_sha256 ----------
function test_file_sha256_digests_and_ids(tc)
% Row 8: the digest of the five copies (core3_model, core_bw_rules, kpi6_fresh_marker, fusion_nogo,
% train_core_cnn) on an empty file, a 1-byte file, a CRLF text and a 100 MB file, and the error each
% raises on a file it cannot open (its own id; core3_model's copy has none and fails in fread).
C = {'code/decision/core3_model.m', 'file_sha', ''; 'code/decision/core_bw_rules.m', 'file_sha', 'core_bw_rules:sha'; ...
    'code/decision/kpi6_fresh_marker.m', 'file_sha', 'kpi6_fresh_marker:read'; ...
    'code/detection/fusion_nogo.m', 'file_sha256', 'fusion_nogo:read'; 'code/detection/train_core_cnn.m', 'cc_sha', 'train_core_cnn:sha'};
d = fullfile(tc.TestData.tmp, 'sha_files'); mkdir(d);
f = {fullfile(d, 'empty.bin'), fullfile(d, 'one.bin'), fullfile(d, 'crlf.txt'), fullfile(d, 'big.bin')};
put(f{1}, uint8([])); put(f{2}, uint8('a'));
put(f{3}, uint8(sprintf('line one\r\nline two\r\n\r\nend')));
rs = RandStream('mt19937ar', 'Seed', 1);
put(f{4}, uint8(randi(rs, [0 255], 100 * 2^20, 1)));
verifyEqual(tc, file_sha256(f{1}), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
verifyEqual(tc, file_sha256(f{2}), 'ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb');
miss = fullfile(d, 'none.bin');
for q = 1:size(C, 1)
    old = old_fn(tc, C{q, 1}, C(q, 2), sprintf('sha%d', q));
    for k = 1:numel(f)
        if isempty(C{q, 3}), h = file_sha256(f{k}); else, h = file_sha256(f{k}, C{q, 3}); end
        verifyEqual(tc, h, old(f{k}), sprintf('%s: %s', C{q, 1}, f{k}));
    end
    if isempty(C{q, 3}), en = outcome(@() file_sha256(miss)); else, en = outcome(@() file_sha256(miss, C{q, 3})); end
    eo = outcome(@() old(miss));
    verifyFalse(tc, eo{1}); verifyEqual(tc, en, eo, C{q, 1});
end
verifyEqual(tc, core_bw_rules('sha', f{3}), file_sha256(f{3}));
verifyEqual(tc, kpi6_fresh_marker('sha', f{3}), file_sha256(f{3}));
delete(f{4});
end

%% ---------- monitor_cf ----------
function test_monitor_cf_names(tc)
% Row 9: monitor_cf equals the five inline parses of choose_drop_threshold.m at the base commit on
% the four monitor names of decision_config.m and on other names of the same form.
d = parent_copy_rev(tc, 'code/decision/choose_drop_threshold.m', tc.TestData.base);
L = splitlines(strrep(fileread(fullfile(d, 'choose_drop_threshold.m')), char(13), '')); rmdir(d, 's');
L = strtrim(L(contains(L, 'sscanf(tk{2}, ''%d/%d'')''')));
verifyNumElements(tc, L, 5);
t = regexp(regexprep(L, '\s*%#ok<\w+>$', ''), '^tk = strsplit\([^;]+\); [^=]+ = (sscanf\(tk\{2\}, ''%d/%d''\)'');$', 'tokens', 'once');
verifyFalse(tc, any(cellfun(@isempty, t)));
x = unique(cellfun(@(c) c{1}, t, 'UniformOutput', false));
assertNumElements(tc, x, 1);
dd = fullfile(tc.TestData.tmp, 'old_mcf'); mkdir(dd);
write_text(fullfile(dd, 'old_mcf.m'), sprintf('function cf = old_mcf(name)\ntk = strsplit(name); cf = %s;\nend\n', x{1}));
addpath(dd); clear old_mcf; cl = onCleanup(@() fixture_off(dd, 'old_mcf')); %#ok<NASGU>
N = [decision_config().monitors, {'class_cusum 2/3', 'class_drop 10/12', 'drop 1/1'}];
verifyEqual(tc, decision_config().monitors, {'class_drop 3/3', 'class_drop 2/2', 'class_drop 4/5', 'class_drop 5/5'});
for k = 1:numel(N)
    verifyEqual(tc, monitor_cf(N{k}), old_mcf(N{k}), N{k});
end
verifyEqual(tc, monitor_cf('class_drop 4/5'), [4 5]);
end

%% ---------- detection and link helpers ----------
function test_ternary_detection_link(tc)
% P7: the detection and link copies (the D111-frozen ood_k2_run.m and ood_k2_rules.m keep theirs).
ternary_vs(tc, {'code/detection/compare_architectures.m', 'code/detection/eval_detector.m', ...
    'code/detection/eval_ood_detection.m', 'code/detection/eval_unseen_severity.m', 'code/detection/eval_unseen_snr.m', ...
    'code/detection/head_cost.m', 'code/link/build_threat_model.m', 'code/link/validate_phy.m'}, 'ternary');
end

function test_macro_f1_integer_labels(tc)
% P7: macro_f1 equals the integer-label copies of select_fusion, train_hybrid_net and train_spec_net
% on random labels (RandStream mt19937ar seed 1), labels outside 1..C and empty sets included.
R = {'code/detection/select_fusion.m', 'code/detection/train_hybrid_net.m', 'code/detection/train_spec_net.m'};
F = cellfun(@(r, k) old_fn(tc, r, {'macro_f1'}, sprintf('mf%d', k)), R, num2cell(1:numel(R)), 'UniformOutput', false);
rs = RandStream('mt19937ar', 'Seed', 1);
for t = 1:300
    C = randi(rs, [1 11]); n = randi(rs, [0 400]);
    y = randi(rs, [0 C + 1], n, 1); yh = randi(rs, [0 C + 1], n, 1);
    if mod(t, 3) == 0, y = y'; yh = yh'; end
    if mod(t, 7) == 0, yh = y; end
    for q = 1:numel(F)
        verifyTrue(tc, isequaln(macro_f1(y, yh, C), F{q}(y, yh, C)), sprintf('%s, trial %d', R{q}, t));
    end
end
end

function test_sign0(tc)
% P7: sign0 equals the copies of bit_reliability, extract_closed_loop_frames and jsi_inputs on random
% arrays (RandStream mt19937ar seed 1) with zeros, -0, NaN, Inf, complex and integer values.
R = {'code/link/bit_reliability.m', 'code/link/extract_closed_loop_frames.m', 'code/link/jsi_inputs.m'};
F = cellfun(@(r, k) old_fn(tc, r, {'sign0'}, sprintf('s0_%d', k)), R, num2cell(1:numel(R)), 'UniformOutput', false);
rs = RandStream('mt19937ar', 'Seed', 1);
X = {[], 0, -0, NaN, Inf, -Inf, [0 -0 NaN 1 -2], int8([-3 0 4]), single([0 -1.5]), complex([0 1 -1], [0 0 2])};
for t = 1:100
    x = randn(rs, randi(rs, [0 6]), randi(rs, [0 6]), randi(rs, [1 3]));
    x(rand(rs, size(x)) < 0.3) = 0; x(rand(rs, size(x)) < 0.05) = NaN;
    X{end+1} = x; %#ok<AGROW>
end
for i = 1:numel(X)
    for q = 1:numel(F)
        verifyTrue(tc, isequaln(sign0(X{i}), F{q}(X{i})), sprintf('%s, input %d', R{q}, i));
        verifyEqual(tc, class(sign0(X{i})), class(F{q}(X{i})));
    end
end
end

function test_load_norm(tc)
% P7: load_norm equals the copies of eval_unseen_snr and eval_unseen_severity: no cache, a cache
% newer than the split (read as is), a cache older than the split (rebuilt); same N, same cache.
R = {'code/detection/eval_unseen_snr.m', 'code/detection/eval_unseen_severity.m'};
F = cellfun(@(r, k) old_fn(tc, r, {'load_norm'}, sprintf('ln%d', k)), R, num2cell(1:numel(R)), 'UniformOutput', false);
rs = RandStream('mt19937ar', 'Seed', 1);
splits = struct('norm', struct('feat_mean', randn(rs, 1, 17), 'feat_std', rand(rs, 1, 17)));
other = struct('feat_mean', randn(rs, 1, 17), 'feat_std', rand(rs, 1, 17));
here = pwd; cb = onCleanup(@() cd(here)); %#ok<NASGU>
for q = 1:numel(F)
    for st = 1:3
        out = cell(1, 2);
        for v = 1:2
            w = fullfile(tc.TestData.tmp, sprintf('ln_%d_%d_%d', q, st, v)); mkdir(fullfile(w, 'data')); cd(w);
            save('data/splits.mat', 'splits');
            if st > 1
                feat_mean = other.feat_mean; feat_std = other.feat_std; save('data/gui_norm_stats.mat', 'feat_mean', 'feat_std');
                t0 = java.io.File(fullfile(w, 'data', 'splits.mat')).lastModified();
                java.io.File(fullfile(w, 'data', 'gui_norm_stats.mat')).setLastModified(t0 + 1e5 * (2 * (st == 2) - 1));
            end
            if v == 1, N = load_norm(); else, N = F{q}(); end
            out{v} = {N, load('data/gui_norm_stats.mat')};
            cd(here);
        end
        verifyTrue(tc, isequaln(out{1}, out{2}), sprintf('%s, state %d', R{q}, st));
    end
end
end

%% ---------- evaluation and console ----------
function test_ternary_evaluation_gui(tc)
% E1: the evaluation copies and demo_gui's ternaryTxt and ternaryStr, whose calls are now ternary
% (measure_all_kpis.m keeps its copy until B3w).
ternary_vs(tc, {'code/evaluation/ebno_rows.m', 'code/evaluation/edge_map.m', 'code/evaluation/lect_kpis.m', ...
    'code/evaluation/speed_reading.m', 'code/evaluation/weak_points.m'}, 'ternary');
ternary_vs(tc, {'code/gui/demo_gui.m'}, 'ternaryTxt');
ternary_vs(tc, {'code/gui/demo_gui.m'}, 'ternaryStr');
verifyEmpty(tc, regexp(src_of('demo_gui'), 'ternary(Txt|Str)', 'once'));
end

%% ---------- evaluation/private ----------
function test_private_vsym_nan_file_time(tc)
% E2: evaluation/private/vsym_nan.m equals edge_map.m's vsym_nan (with its vsym) and
% measure_all_kpis.m's vsym for v in {-1, 0, 1, NaN}; evaluation/private/file_time.m equals the
% file_time of result_status.m and measure_all_kpis.m on a file, a missing file and a folder. The
% private files are copied out under new names (private/ is visible to evaluation/ only).
pv = fullfile(tc.TestData.root, 'code', 'evaluation', 'private');
nv = new_copy(tc, fullfile(pv, 'vsym_nan.m'), 'vsym_nan', 'new_vsym_nan');
nt = new_copy(tc, fullfile(pv, 'file_time.m'), 'file_time', 'new_file_time');
ov = {old_fn(tc, 'code/evaluation/edge_map.m', {'vsym_nan', 'vsym'}, 'vsn_edge'), ...
    old_fn(tc, 'code/evaluation/measure_all_kpis.m', {'vsym'}, 'vsn_kpis')};
for v = [-1 0 1 NaN]
    for q = 1:numel(ov), verifyEqual(tc, nv(v), ov{q}(v), sprintf('v %g, copy %d', v, q)); end
end
f = fullfile(tc.TestData.tmp, 'ft.txt'); write_text(f, 'x');
ot = {old_fn(tc, 'code/evaluation/result_status.m', {'file_time'}, 'ft_rs'), ...
    old_fn(tc, 'code/evaluation/measure_all_kpis.m', {'file_time'}, 'ft_kpis')};
for g = {f, fullfile(tc.TestData.tmp, 'none.txt'), tc.TestData.tmp}
    for q = 1:numel(ot), verifyEqual(tc, nt(g{1}), ot{q}(g{1}), sprintf('%s, copy %d', g{1}, q)); end
end
verifyEqual(tc, nt(fullfile(tc.TestData.tmp, 'none.txt')), -inf);
end

%% ---------- pool_open ----------
function test_pool_open_turn_held(tc)
% E11: pool_open refuses a call that drops its turn (no turn taken, no pool), and each of the seven
% pool stages holds the turn it returns in its own variable turn, cleared first, with the smoke's
% NWP = 0 or the pool left empty as before.
verifyError(tc, @() pool_open(1), 'pool_open:nargout');
C = {'build_check_pools', 1; 'build_clean_test_pools', 1; 'build_policy_pools', 1; 'experiment_core_bw', 2; ...
    'experiment_survivability_options', 1; 'map_survivability_boundary', 1};
for k = 1:size(C, 1)
    s = strrep(fileread(which(C{k, 1})), char(13), '');
    verifyNumElements(tc, regexp(s, '\n    turn = \[\]; turn = pool_open\([^\n]*\n    pl = gcp\(''nocreate''\);\nend\n'), C{k, 2}, C{k, 1});
    verifyNumElements(tc, strfind(s, 'pool_open('), C{k, 2}, C{k, 1});
    verifyEmpty(tc, strfind(s, 'parallel_turn('), C{k, 1});
end
for f = {'build_check_pools', 'build_clean_test_pools', 'build_policy_pools', 'experiment_survivability_options'}
    verifyNotEmpty(tc, strfind(fileread(which(f{1})), 'NWP = 0;'), f{1});
end
end

%% ---------- B5: idle_rssi's cache (P1) ----------
function test_idle_cache_bit_identical(tc)
% P1: idle_rssi.m with the cache equals it without and the base commit's copy, on a tone in a
% combination, a faulty connector, WLAN packets with noise bursts, the sweeper beside a spoofer
% and the reactive jammer, all on the delay line, in a roll-in: the first call and the reuse,
% another Level gain, calibration, cap reference and gate timing under the same key, subsets of
% frames, an ambient emitter without the measurement, another configuration's level and
% combiner under the same key; a changed key field (Doppler, tone offset) is a new entry.
p = b5_params(tc); p.tdl = true; nr = p.n_rx;
old = old_fn(tc, 'code/link/idle_rssi.m', {'idle_rssi', 'level_field', 'on_share', 'seed_stream_of', 'gam_m'}, ...
    'idle', tc.TestData.base5);
ctx = idle_ctx_fixture(p);
nf = 5; T = {'tone_jamming+path_loss', 'jamming+antenna_fault', 'benign_interference+noise_burst', ...
    'spoofing+sweeping_jammer', 'reactive_jamming'};
for i = 1:numel(T)
    q = p; q.active_threat = T{i}; q.fault_onset_frames = [2 4];
    [~, ~, in] = idle_rssi(q, ctx, [], 1);
    ion = rand(RandStream('mt19937ar', 'Seed', i), 3, in.NBI, nf);
    o0 = cached(@idle_rssi, q, ctx, ion, 1:nf, struct(), []);
    verifyTrue(tc, isequaln(o0, cached(old, q, ctx, ion, 1:nf, struct(), [])), [T{i} ': no cache vs the base commit']);
    M = idle_cache('new');
    o1 = cached(@idle_rssi, q, ctx, ion, 1:nf, struct(), M); n1 = M.Count;
    o2 = cached(@idle_rssi, q, ctx, ion, 1:nf, struct(), M);
    verifyTrue(tc, isequaln(o1, o0) && isequaln(o2, o0), [T{i} ': first call, reuse']);
    verifyEqual(tc, double([n1, M.Count]), [1 1], T{i});
    c2 = ctx; c2.lev = 0.6; c2.cal = -c2.cal; c2.cap = 0.5; c2.gate = [0.043 0.012 0 0.5];
    verifyTrue(tc, isequaln(cached(@idle_rssi, q, c2, ion, 1:nf, struct(), M), cached(@idle_rssi, q, c2, ion, 1:nf, struct(), [])), ...
        [T{i} ': other block values under the key']);
    verifyTrue(tc, isequaln(cached(@idle_rssi, q, ctx, ion(:, :, [1 4]), [1 4], struct(), M), ...
        cached(@idle_rssi, q, ctx, ion(:, :, [1 4]), [1 4], struct(), [])), [T{i} ': frames 1 and 4']);
    amb = 50 * thermal_nv(q) * rand(RandStream('mt19937ar', 'Seed', 10 + i), in.NBI, nr, 2);
    o = struct('meas', false, 'ambient', amb);
    verifyTrue(tc, isequaln(cached(@idle_rssi, q, ctx, ion(:, :, [3 5]), [3 5], o, M), ...
        cached(@idle_rssi, q, ctx, ion(:, :, [3 5]), [3 5], o, [])), [T{i} ': ambient, no measurement']);
    q2 = q; q2.jsr_db = q.jsr_db - 7; q2.tone_jsr_db = q.tone_jsr_db - 7; q2.rx_combiner = 'mmse';
    verifyTrue(tc, isequaln(cached(@idle_rssi, q2, ctx, ion, 1:nf, struct(), M), cached(@idle_rssi, q2, ctx, ion, 1:nf, struct(), [])), ...
        [T{i} ': another configuration, same key']);
    verifyEqual(tc, double(M.Count), 1, T{i});
    c3 = ctx; c3.fd = 120;
    verifyTrue(tc, isequaln(cached(@idle_rssi, q, c3, ion, 1:nf, struct(), M), cached(@idle_rssi, q, c3, ion, 1:nf, struct(), [])), ...
        [T{i} ': another Doppler']);
    q3 = q; q3.tone_offset_hz = q.tone_offset_hz / 2;
    verifyTrue(tc, isequaln(cached(@idle_rssi, q3, ctx, ion, 1:nf, struct(), M), cached(@idle_rssi, q3, ctx, ion, 1:nf, struct(), [])), ...
        [T{i} ': another tone offset']);
    verifyEqual(tc, double(M.Count), 3, T{i});
end
verifyNotEmpty(tc, strfind(fileread(which('idle_rssi')), 'los_phase(ctx.aoa(c), att, ctx.yaw, ctx.fd, tq)'));
end

function test_idle_cache_emitter_path(tc)
% P1: emitter_idle.m (the dataset's idle time with an emitter of opportunity) through this
% checkout's idle_rssi.m equals the base commit's emitter_idle.m with its idle_rssi.m.
p = b5_params(tc); p.tdl = true;
old_fn(tc, 'code/link/idle_rssi.m', {'idle_rssi', 'level_field', 'on_share', 'seed_stream_of', 'gam_m'}, 'eidr', tc.TestData.base5);
d = parent_copy_rev(tc, 'code/link/emitter_idle.m', tc.TestData.base5);
s = strrep(fileread(fullfile(d, 'emitter_idle.m')), 'idle_rssi(', 'old_eidr(');
s = regexprep(s, '\<emitter_idle\(', 'old_emitter_idle(', 'once');
rmdir(d, 's'); dd = fullfile(tc.TestData.tmp, 'old_emitter_idle'); mkdir(dd);
write_text(fullfile(dd, 'old_emitter_idle.m'), s);
addpath(dd); clear old_emitter_idle
tc.addTeardown(@() fixture_off(dd, 'old_emitter_idle'));
ctx = idle_ctx_fixture(p);
for T = {'antenna_fault', 'airframe_shadowing'}
    q = p; q.active_threat = T{1};
    [~, ~, in] = idle_rssi(q, ctx, [], 1);
    F = struct('idle_ctx', ctx, 'idle_on', single(rand(RandStream('mt19937ar', 'Seed', 7), 3, in.NBI, 6)));
    [Z1, n1] = emitter_idle(F, q, 4930011, 2:6);
    [Z0, n0] = old_emitter_idle(F, q, 4930011, 2:6);
    verifyTrue(tc, isequaln({Z1, n1}, {Z0, n0}), T{1});
    verifyTrue(tc, any(isfinite(Z1(:))), T{1});
end
end

function test_idle_cache_pool_cell(tc)
% P1: pool_cell.m's pools with the cache equal the base commit's pool_cell.m,
% extract_closed_loop_frames.m and idle_rssi.m (no cache) on one flight with geo overrides at two
% Eb/N0, a tone in a combination and WLAN packets on the delay line, four configurations (two
% sharing a run through p.fec alone).
p = b5_params(tc); p.quiet_build = true; p.tdl = true;
fns = {'pool_cell', 'extract_closed_loop_frames', 'idle_rssi'};
od = fullfile(tc.TestData.tmp, 'b5_old_pool'); mkdir(od);
for f = {'code/decision/pool_cell.m', 'code/link/extract_closed_loop_frames.m', 'code/link/idle_rssi.m'}
    d = parent_copy_rev(tc, f{1}, tc.TestData.base5); [~, nm] = fileparts(f{1});
    copyfile(fullfile(d, [nm '.m']), fullfile(od, [nm '.m'])); rmdir(d, 's');
end
tc.addTeardown(@() fixture_off(od, 'pool_cell'));
opt = struct('F_SUB', 5, 'tw', 10, 'delay_bits', 20);
g = struct('seed', 4930021, 'speed', 90, 'run', 1, 'alt', 140, 'ksig', 6, 'aoa1', 25, 'rho', 0.5);
A = {'no_action', 'spatial_diversity', 'power_control', 'fec_interleave'};
C = decision_config();
for T = {'tone_jamming+path_loss', 'benign_interference'}
    q = threat_params(p, T{1}, C.nominal, C);
    addpath(od, '-begin'); clear(fns{:});
    verifyEqual(tc, which('pool_cell'), fullfile(od, 'pool_cell.m'));
    P0 = pool_cell(q, T{1}, A, [4 11], {g, g}, [], opt);
    rmpath(od); clear(fns{:});
    P1 = pool_cell(q, T{1}, A, [4 11], {g, g}, [], opt);
    verifyTrue(tc, isequaln(P1, P0), T{1});
    verifyTrue(tc, all(cellfun(@(Q) any(isfinite(Q.idle(:))), P1(:))), T{1});
end
close_system('UAV_GCS_Threat_Link', 0);
end

%% ---------- B5: compare_architectures' validation windows (P5) ----------
function test_fused_oof_windows(tc)
% P5: fused_oof returns the validation windows compare_architectures.m built a second time
% (fuse_classes 'windows' on the same split, probabilities, N and cues); its other outputs are the
% base commit's.
rel = 'code/detection/compare_architectures.m';
nw = old_fn(tc, rel, {'fused_oof', 'per_class_f1'}, 'foof_new', '');
od = old_fn(tc, rel, {'fused_oof', 'per_class_f1'}, 'foof_old', tc.TestData.base5);
rs = RandStream('mt19937ar', 'Seed', 6); nr = 3; nR = 10; L = 9; n = nR * L; Nf = 3;
nm = idle_summary('names'); nF = numel(link_features('names'));
cls = {'none', 'antenna_fault', 'airframe_shadowing'};
I = 2 * rand(rs, n, numel(nm)); I(:, strcmp(nm, 'gap_ms')) = 10;
va = struct('run', repelem((1:nR)', L), 'pos', repmat((1:L)', nR, 1), 'gain_ant', randn(rs, n, nr), ...
    'feats_raw', randn(rs, n, nF), 'feat_names', {link_features('names')}, 'idle', I);
P = rand(rs, n, 3); P = P ./ sum(P, 2);
tv = randi(rs, 3, n, 1); fold = mod(va.run - 1, 5) + 1; tf = [0.2 0.5 0.8 1.1 1.4];
cues = struct('cfar', [1 0.5 0.4], 'iso', true);
FMd = fuse_classes('fit', fuse_classes('windows', va, P, Nf, cues), tv, 3, 1e-3);
[m1, f1, Z] = nw(va, P, Nf, 1e-3, tv, fold, cls, tf, cues, FMd);
[m0, f0] = od(va, P, Nf, 1e-3, tv, fold, cls, tf, cues, FMd);
verifyTrue(tc, isequaln({m1, f1}, {m0, f0}));
verifyTrue(tc, isequal(Z, fuse_classes('windows', va, P, Nf, cues)));
s = strrep(fileread(fullfile(tc.TestData.root, rel)), char(13), '');
verifyNumElements(tc, strfind(s, '[VA(v, 2:3), FV(v, :), Zv] = fused_oof(sp.val, Pv, FZ.N, FZ.lambda, tv, fold, cls_names, tf, cues, FZ.FM);'), 1);
verifyEmpty(tc, strfind(s, 'fuse_classes(''windows'', sp.val'));
end

%% ---------- B5: validate_phy's parallel arms (P2) ----------
function test_validate_phy_parallel_arms(tc)
% P2: validate_phy.m runs its independent runs (the V1-V8 cases, V11, V12, the V12c and V13 rows)
% as parfor loops on nw workers (0: here, in order), each body the base commit's statements or a
% call of a row function holding them; V11 after the cases; the workers through pool_open.m at
% the session's thread count, the turn held to the end; the run-time proof against the base
% commit is the B5 harness (b5_p2proof.m: serial vs 6 workers, isequal).
s = strrep(fileread(which('validate_phy')), char(13), '');
d = parent_copy_rev(tc, 'code/link/validate_phy.m', tc.TestData.base5);
o = strrep(fileread(fullfile(d, 'validate_phy.m')), char(13), ''); rmdir(d, 's');
verifyNumElements(tc, regexp(s, 'parfor \([a-z] = 1:[^,]+, nw\)'), 5);
verifyEmpty(tc, strfind(o, 'parfor'));
verifyNotEmpty(tc, strfind(s, 'function [ok, v12] = validate_phy(only, rows, nw)'));
verifyNotEmpty(tc, regexp(s, 'turn = \[\];\nif nw > 0\n    turn = pool_open\(nw\);[^\n]*\n    nt = maxNumCompThreads;\n    spmd, maxNumCompThreads\(nt\); end', 'once'));
verifyLessThan(tc, strfind(s, 'CV = case_curves(p0, cases, 1:nC, CFG, modelName, delay_bits, iEnd, iFroz, nw);'), ...
    strfind(s, '%% V11 real receiver against the ideal one'));
verifyNumElements(tc, strfind(s, 'evalc(''build_threat_model(p)'')'), 2);    % run_curve and the V13 row, outside any parfor body
pb = regexp(s, 'parfor \([^\n]*\n(.*?)\nend\n', 'tokens');
verifyNumElements(tc, pb, 5);
for k = 1:numel(pb), verifyEmpty(tc, strfind(pb{k}{1}, 'eval'), pb{k}{1}); end
% the bodies: the base commit's statements (case loop, V11, the V12c and V13 rows)
for k = {'p.jsr_db = 10; p.seed = 1000 + c; p.rx_sync = ''ideal'';', 'p.jsr_db = 10; p.seed = 1000 + c; p.rx_sync = ''real'';', ...
        'p.int_aoa_deg(1) = p0.int_aoa_deg(end); p.seed = 1000 + iEnd;', 'p.tdl = true; p.tdl_random = false;', ...
        'link_seed(modelName, p.seed * 100 + r, p.v_max * p.carrier_freq / p.c_light);', ...
        'T = v13_theory(out, p, [F.sync_d; F.cfo_hz], D);'}
    verifyNotEmpty(tc, strfind(o, k{1}), k{1}); verifyNotEmpty(tc, strfind(s, k{1}), k{1});
end
verifyNotEmpty(tc, strfind(s, 'TH(c,:) = ber_theory(CFG.EbNo, cases{c,3}, L, cases{c,4});'));   % p.rician_k, p.rx_corr of case c
verifyNotEmpty(tc, strfind(o, 'p.rician_k = cases{c,3}; p.int_rician_k = 10;'));
verifyNotEmpty(tc, strfind(o, 'p.rx_corr = cases{c,4};'));
end

%% ---------- B5: link_seed's per-run block loop (P8) ----------
function test_link_seed_check_then_set(tc)
% P8: link_seed.m sets the noise and bit sources' stream and seed source only where they are not
% so already: for seeds 1 and 2, each on a fresh build (the build's own call included), then a
% second flight on the same build, every dialog field of the two blocks and every Constant block
% link_seed sets, and the sim outputs, equal the base commit's link_seed.m's.
p = b5_params(tc); p.quiet_build = true; p.active_threat = 'jamming'; mdl = 'UAV_GCS_Threat_Link';
od = fullfile(tc.TestData.tmp, 'b5_old_seed'); mkdir(od);
d = parent_copy_rev(tc, 'code/link/link_seed.m', tc.TestData.base5);
copyfile(fullfile(d, 'link_seed.m'), fullfile(od, 'link_seed.m')); rmdir(d, 's');
tc.addTeardown(@() fixture_off(od, 'link_seed'));
cl = onCleanup(@() close_model(mdl)); %#ok<NASGU>
geo = struct('ebno', 9, 'alt_m', 130, 'frames', 4);
for sd = [1 2]
    S = cell(1, 2); O = cell(1, 2);
    for v = 1:2                                                % 1: the base commit's link_seed.m, the build's call included
        if v == 1, addpath(od, '-begin'); end
        clear link_seed
        verifyEqual(tc, strcmp(which('link_seed'), fullfile(od, 'link_seed.m')), v == 1);
        evalc('build_threat_model(p)');
        set_link_snr(mdl, 9 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
        d = link_seed(mdl, sd, 150, geo);
        o = sim(mdl, 'StopTime', num2str(3 * p.frame_duration));
        link_seed(mdl, sd + 10, 90, geo);                      % a second flight on the same build
        S{v} = {seed_state(mdl), d};
        O{v} = {o.get('tx_bits_out'), o.get('rx_bits_out'), o.get('Rx_IQ')};
        if v == 1, rmpath(od); end
    end
    clear link_seed
    f = fieldnames(S{1}{1}); df = f(~cellfun(@(x) isequal(S{1}{1}.(x), S{2}{1}.(x)), f));
    verifyEmpty(tc, df, sprintf('seed %d: block values %s', sd, strjoin(cellfun(@(x) sprintf('%s [%s] [%s]', x, ...
        disp_of(S{1}{1}.(x)), disp_of(S{2}{1}.(x))), df, 'UniformOutput', false), '; ')));
    verifyTrue(tc, isequaln(S{1}{2}, S{2}{2}), sprintf('seed %d: flight draws', sd));
    verifyTrue(tc, isequal(O{1}, O{2}), sprintf('seed %d: sim outputs', sd));
end
end

%% ---------- helpers ----------
function ternary_vs(tc, rels, name)
% ternary equals the local copy name of each file on logical, numeric, char, cell, struct and
% empty conditions and values; a condition if cannot read fails with the same error.
C = {true, false, 1, 0, [1 1], [1 0], [], logical([]), zeros(0, 3), 'abc', '', {1}, {}, struct('a', 1), ...
    struct([]), NaN, int8(2), single(0)};
V = {'x', '', 3, [], {1, 'b'}, {}, struct('q', 2), struct([]), 1:3, true};
for r = 1:numel(rels)
    old = old_fn(tc, rels{r}, {name}, sprintf('%s_%d', name, r));
    for i = 1:numel(C)
        for j = 1:numel(V)
            b = V{mod(j, numel(V)) + 1};
            verifyEqual(tc, outcome(@() ternary(C{i}, V{j}, b)), outcome(@() old(C{i}, V{j}, b)), ...
                sprintf('%s: condition %d, value %d', rels{r}, i, j));
        end
    end
end
end

function p = b5_params(tc)
% This checkout's params (init_params.m, profile 1) in the test's folder.
cd(tc.TestData.tmp); evalc('init_params'); p = load('params.mat').params;
end

function ctx = idle_ctx_fixture(p)
% Block values of a run (idle_context.m) in a roll-in, the delay line's first taps on.
NT = 1 + p.tdl * floor(p.tdl_max_ns / p.tdl_step_ns);
tdl = zeros(NT, 4); tdl(1, :) = 1; tdl(2:min(4, NT), :) = 0.4;
ctx = struct('seed', seed_base(4930001), 'fd', 310, 'lev', 1.3, 'aoa', [10 -20 35], 'kfac', [8 6], 'yaw', 4, ...
    'rho', 0.4, 'att', [5 2 20 1 0.5 2 0.3 0.01 25 0], 'gate', [0.05 0.01 0 0.5], 'tdl', tdl, 'cap', 0.9, ...
    'cal', 0.1 * (1:p.n_rx));
end

function o = cached(f, q, ctx, ion, pos, opt, M)
% All three outputs of f(q, ctx, ion, pos, opt) with the cache M ([] none).
if isa(M, 'containers.Map'), opt.cache = M; end
o = cell(1, 3); [o{:}] = f(q, ctx, ion, pos, opt);
end

function s = seed_state(mdl)
% Every dialog field of the noise and bit sources and the values of the Constant blocks link_seed.m sets.
s = struct();
for b = {'AWGN', 'BitSource'}
    blk = [mdl '/' b{1}];
    for f = fieldnames(get_param(blk, 'DialogParameters'))'
        s.([b{1} '_' f{1}]) = get_param(blk, f{1});
    end
end
for b = {'Seed', 'Doppler', 'AoA', 'Kfac', 'Yaw', 'Corr', 'GCS', 'Att', 'Body', 'Gate', 'Tdl', 'Cap', 'Cal'}
    if getSimulinkBlockHandle([mdl '/' b{1}]) ~= -1, s.(b{1}) = get_param([mdl '/' b{1}], 'Value'); end
end
end

function s = disp_of(x)
s = strtrim(evalc('disp(x)'));
end

function close_model(mdl)
if bdIsLoaded(mdl), close_system(mdl, 0); end
end

function o = outcome(f)
% {true, value} or {false, error identifier}.
try
    o = {true, f()};
catch e
    o = {false, e.identifier};
end
end

function put(f, b)
fid = fopen(f, 'w'); fwrite(fid, b, 'uint8'); fclose(fid);
end

function f = new_copy(tc, file, name, fn)
% The function file file (a private one) renamed fn, in a folder on the path; f is its handle.
s = regexprep(fileread(file), ['\<' name '\('], [fn '('], 'once');
dd = fullfile(tc.TestData.tmp, fn); mkdir(dd);
write_text(fullfile(dd, [fn '.m']), s);
addpath(dd); clear(fn);
tc.addTeardown(@() fixture_off(dd, fn));
f = str2func(fn);
end

function f = old_fn(tc, rel, names, tag, rev)
% The local function names{1} of rel as the base commit (or rev; '' this checkout) holds it,
% renamed old_<tag>, with the local functions names{2:end} it calls, in a function file on the
% path; f is its handle.
if nargin < 5, rev = tc.TestData.base; end
[~, nm, ext] = fileparts(rel);
if isempty(rev)
    src = fileread(fullfile(tc.TestData.root, rel));
else
    d = parent_copy_rev(tc, rel, rev);
    src = fileread(fullfile(d, [nm ext])); rmdir(d, 's');
end
L = splitlines(strrep(src, char(13), ''));
fn = ['old_' tag];
txt = {};
for k = 1:numel(names)
    s = find(~cellfun(@isempty, regexp(L, ['^function [^\n]*\<' names{k} '\('], 'once')));
    assertNumElements(tc, s, 1, sprintf('%s: function %s', rel, names{k}));
    e = find(startsWith(L(s + 1:end), 'function '), 1);
    if isempty(e), b = L(s:end); else, b = L(s:s + e - 1); end
    while ~isempty(b) && (isempty(strtrim(b{end})) || startsWith(strtrim(b{end}), '%')), b(end) = []; end
    if k == 1, b{1} = regexprep(b{1}, ['\<' names{k} '\('], [fn '('], 'once'); end
    txt = [txt; b; {''}]; %#ok<AGROW>
end
dd = fullfile(tc.TestData.tmp, fn); mkdir(dd);
write_text(fullfile(dd, [fn '.m']), strjoin(txt, newline));
addpath(dd); clear(fn);
tc.addTeardown(@() fixture_off(dd, fn));
f = str2func(fn);
end
