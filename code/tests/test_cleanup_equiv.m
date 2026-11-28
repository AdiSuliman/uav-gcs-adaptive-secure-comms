function tests = test_cleanup_equiv
%TEST_CLEANUP_EQUIV  The shared helpers of the cleanup (batch B3) against the local copies they
%   replace: each local copy is read from the base commit (16831e1) through parent_copy_rev and run
%   beside the shared file on the same inputs. Run from the repository root:
%   results = runtests('code/tests/test_cleanup_equiv.m').
tests = functiontests(localfunctions);
end

function setupOnce(tc)
tc.TestData.root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(tc.TestData.root, 'code'));
setup_paths;
addpath(fullfile(tc.TestData.root, 'code', 'tests', 'helpers'));
tc.TestData.base = '16831e1';                            % the batch's base commit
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

function f = old_fn(tc, rel, names, tag)
% The local function names{1} of rel as the base commit holds it, renamed old_<tag>, with the
% local functions names{2:end} it calls, in a function file on the path; f is its handle.
d = parent_copy_rev(tc, rel, tc.TestData.base);
[~, nm, ext] = fileparts(rel);
src = fileread(fullfile(d, [nm ext])); rmdir(d, 's');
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
