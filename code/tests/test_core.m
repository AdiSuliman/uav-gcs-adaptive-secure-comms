function tests = test_core
%TEST_CORE  Unit tests of the core functions. Run from the repository root:
%   results = runtests('code/tests')
tests = functiontests(localfunctions);
end

function setupOnce(tc)
% Work in a temporary folder with its own Simulink cache, so the tests never
% touch the repository's params.mat or compiled model code.
tc.TestData.root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(tc.TestData.root, 'code'));
setup_paths;
addpath(fullfile(tc.TestData.root, 'code', 'tests', 'helpers'));
s = dir(fullfile(tc.TestData.root, 'code', '**', '*.m'));   % the tree's .m files and their text, read once for the scans
tc.TestData.tree = struct('folder', {s.folder}, 'name', {s.name}, ...
    'text', cellfun(@(d, n) fileread(fullfile(d, n)), {s.folder}, {s.name}, 'UniformOutput', false));
tmp_workdir(tc);
tc.TestData.cfg = Simulink.fileGenControl('getConfig');
Simulink.fileGenControl('set', 'CacheFolder', tc.TestData.tmp, 'CodeGenFolder', tc.TestData.tmp);
if ispc
    % Stateflow build files add up to ~110 characters below the work folder (long names).
    w = char(java.io.File(tc.TestData.tmp).getCanonicalPath());
    assertLessThanOrEqual(tc, numel(w), 150, sprintf(['ENVIRONMENT, not code: the test work ' ...
        'folder %s has %d characters, so Stateflow build files under it pass the Windows limit of ' ...
        '260. Set TEMP and TMP to a short folder (e.g. C:\\Users\\<name>\\t) and rerun.'], w, numel(w)));
end
end

function teardownOnce(tc)
Simulink.fileGenControl('setConfig', 'config', tc.TestData.cfg);
cd(tc.TestData.cwd);
end

%% ---------- code ----------
function test_m_files_parse(tc)
% Every .m file of the code (legacy excepted) parses, so no stage stops on a syntax
% error in a file the other tests never reach.
f = tc.TestData.tree;
f = f(~contains({f.folder}, [filesep 'legacy']));
bad = {};
for i = 1:numel(f)
    t = mtree(f(i).text);
    if strcmp(t.root.kind, 'ERR'), bad{end+1} = f(i).name; end %#ok<AGROW>
end
verifyGreaterThan(tc, numel(f), 50);
verifyEmpty(tc, bad, strjoin(bad, ', '));
end

function test_src_of_equals_fileread(tc)
% src_of returns the stored text of the file behind a name: byte-equal to fileread for
% every file of the code that a name resolves to (all four source-reading targets among them).
f = dir(fullfile(tc.TestData.root, 'code', '**', '*.m'));
f = f(~contains({f.folder}, [filesep 'legacy']));
n = 0; bad = {};
for i = 1:numel(f)
    [~, nm] = fileparts(f(i).name);
    p = which(nm);
    if isempty(p) || ~strcmpi(p, fullfile(f(i).folder, f(i).name)), continue; end
    n = n + 1;
    if ~strcmp(src_of(nm), fileread(p)), bad{end+1} = nm; end %#ok<AGROW>
end
verifyGreaterThan(tc, n, 50);
verifyEmpty(tc, bad, strjoin(bad, ', '));
for nm = {'edge_map', 'demo_gui', 'measure_all_kpis', 'build_threat_model'}
    verifyEqual(tc, src_of(nm{1}), fileread(which(nm{1})));
end
verifyError(tc, @() src_of('no_such_function_xyz'), ?MException);
end

function test_stage_smoke_hands_cfg_to_c2g_c2u(tc)
% stage_smoke runs the C2g / C2u scripts with SMOKE set and CFG in their workspace: every entity
% with CFG.smoke_all_entities, the first one without it (stub scripts with the production guard).
d = fullfile(tc.TestData.tmp, 'stage_smoke_stub'); mkdir(d);
for f = {{'experiment_combo_generalization', 'combos'}, {'experiment_unknown_threat', 'threats'}}
    fid = fopen(fullfile(d, [f{1}{1} '.m']), 'w');
    fprintf(fid, '%s = {''a'', ''b'', ''c''};\n', f{1}{2});
    fprintf(fid, 'if exist(''SMOKE'', ''var'') && SMOKE\n');
    fprintf(fid, '    if ~(exist(''CFG'', ''var'') && isstruct(CFG) && isfield(CFG, ''smoke_all_entities'') && isequal(CFG.smoke_all_entities, true))\n');
    fprintf(fid, '        %s = %s(1);\n    end\nend\n', f{1}{2}, f{1}{2});
    fclose(fid);
end
addpath(d, '-begin'); clear experiment_combo_generalization experiment_unknown_threat
cl = onCleanup(@() cleanup_stub(d)); %#ok<NASGU>
o = stage_smoke();
verifyEqual(tc, [o.C2g.entities, o.C2u.entities], [3 3]);
o = stage_smoke({'C2u'});
verifyEqual(tc, fieldnames(o), {'C2u'});
o = stage_smoke({'C2g', 'C2u'}, struct());
verifyEqual(tc, [o.C2g.entities, o.C2u.entities], [1 1]);
o = stage_smoke({'C2g'}, struct('smoke_all_entities', false));
verifyEqual(tc, o.C2g.entities, 1);
verifyError(tc, @() stage_smoke({'C2e'}), ?MException);
end

function cleanup_stub(d)
rmpath(d); clear experiment_combo_generalization experiment_unknown_threat
end

function test_run_stage_hands_cfg_to_stage_scripts(tc)
% run_stage's trailing struct is the stage scripts' CFG (smoke_all_entities: every entity); without
% it no CFG exists in their workspace and the smoke reaches the first entity only. Stub C2g / C2u
% scripts with the production guard stand in for the stages, a stub disk_guard for the Simulink part and a
% stub setup_paths (run_stage's own call would put the real scripts back in front of the stand-ins).
d = fullfile(tc.TestData.tmp, 'run_stage_stub'); mkdir(d);
for f = {{'experiment_combo_generalization', 'combos'}, {'experiment_unknown_threat', 'threats'}}
    fid = fopen(fullfile(d, [f{1}{1} '.m']), 'w');
    fprintf(fid, '%s = {''a'', ''b'', ''c''};\n', f{1}{2});
    fprintf(fid, 'has_cfg = exist(''CFG'', ''var'') > 0;\n');
    fprintf(fid, 'if exist(''SMOKE'', ''var'') && SMOKE\n');
    fprintf(fid, '    if ~(exist(''CFG'', ''var'') && isstruct(CFG) && isfield(CFG, ''smoke_all_entities'') && isequal(CFG.smoke_all_entities, true))\n');
    fprintf(fid, '        %s = %s(1);\n    end\nend\n', f{1}{2}, f{1}{2});
    fprintf(fid, 'setappdata(0, ''RS_STUB_%s'', [numel(%s), has_cfg]);\n', f{1}{1}, f{1}{2});
    fclose(fid);
end
fid = fopen(fullfile(d, 'disk_guard.m'), 'w'); fprintf(fid, 'function disk_guard(varargin)\nend\n'); fclose(fid);
root = tc.TestData.root;
fid = fopen(fullfile(d, 'setup_paths.m'), 'w'); fprintf(fid, 'function root = setup_paths()\nroot = ''%s'';\nend\n', root); fclose(fid);
lg0 = dir(fullfile(root, 'logs', 'stage_C2g_*.txt'));
c0 = cd(); w0 = warning('query', 'Simulink:cgxe:LeakedJITEngine');
addpath(d, '-begin'); clear experiment_combo_generalization experiment_unknown_threat disk_guard setup_paths
cl = onCleanup(@() run_stage_stub_off(d, c0, w0, root, {lg0.name})); %#ok<NASGU>
got = @() [getappdata(0, 'RS_STUB_experiment_combo_generalization'); getappdata(0, 'RS_STUB_experiment_unknown_threat')];
evalc('run_stage(''smoke'', ''C2g'', ''C2u'', struct(''smoke_all_entities'', true))');
verifyEqual(tc, got(), [3 1; 3 1]);
evalc('run_stage(''smoke'', ''C2g'', ''C2u'')');
verifyEqual(tc, got(), [1 0; 1 0]);                         % no CFG in the workspace: as before
evalc('run_stage(''smoke'', ''C2g'', ''C2u'', struct())');
verifyEqual(tc, got(), [1 1; 1 1]);
evalc('run_stage(''C2g'', struct(''smoke_all_entities'', true))');
verifyEqual(tc, got(), [3 1; 1 1]);                         % outside the smoke the stub keeps every entity
end

function run_stage_stub_off(d, c0, w0, root, keep)
cd(c0); warning(w0); diary('off');
rmpath(d); clear experiment_combo_generalization experiment_unknown_threat disk_guard setup_paths
for n = {'RS_STUB_experiment_combo_generalization', 'RS_STUB_experiment_unknown_threat'}
    if isappdata(0, n{1}), rmappdata(0, n{1}); end
end
lg = dir(fullfile(root, 'logs', 'stage_C2*_*.txt'));          % the logs of these runs
for i = 1:numel(lg)
    if ~ismember(lg(i).name, keep) && startsWith(lg(i).name, {'stage_C2g_'}), delete(fullfile(lg(i).folder, lg(i).name)); end
end
end

function test_surv_stops_on_changed_params(tc)
% SURV and SURV3 load params.mat and stop when its params_id is not the one init_params gives (A0's)
% instead of regenerating it; with unchanged params the outputs equal those of a standalone run.
here = pwd; back = onCleanup(@() cd(here)); %#ok<NASGU>
w0 = fullfile(here, 'surv_alone'); mkdir(w0); cd(w0); mkdir('results'); mkdir('data');
run_surv_stubbed('surv'); run_surv_stubbed('surv3');                      % no params.mat: init_params writes it
pick1 = @() load(fullfile('data', 'survivability_boundary.mat'), 'grid_data_A', 'grid_data_B', 'ber_all', 'fer_all');
pick3 = @() load(fullfile('data', 'survivability_options.mat'), 'best', 'clean', 'rec', 'jobs');
A1 = pick1(); A3 = pick3();
w1 = fullfile(here, 'surv_a0'); mkdir(w1); cd(w1); mkdir('results'); mkdir('data');
evalc('init_params');                                                    % A0
p = load('params.mat').params;
run_surv_stubbed('surv'); run_surv_stubbed('surv3');
verifyEqual(tc, pick1(), A1);
verifyEqual(tc, pick3(), A3);
verifyEqual(tc, load('params.mat').params, p);
params = p; params.n_rx = p.n_rx + 1; save('params.mat', 'params');       % a params.mat that is not A0's
verifyError(tc, @() run_surv_stubbed('surv'), 'params_checked:changed');
verifyError(tc, @() run_surv_stubbed('surv3'), 'params_checked:changed');
verifyEqual(tc, load('params.mat').params.n_rx, p.n_rx + 1);              % and not regenerated
end

function run_surv_stubbed(which_one)
% The smoke of SURV or SURV3 in the current folder on its stand-in pool_cell.m.
global SURV_STUB_LOG SURV3_STUB_LOG SURV3_HIDE_LOG %#ok<GVMIS>
SURV_STUB_LOG = {}; SURV3_STUB_LOG = {}; SURV3_HIDE_LOG = {};
if strcmp(which_one, 'surv')
    d = surv_stub_dir(); cl = onCleanup(@() stub_off(d)); %#ok<NASGU>
    evalc('surv_script_run(true)');
else
    d = surv3_stub_dir(); cl = onCleanup(@() surv3_stub_off(d)); %#ok<NASGU>
    evalc('surv3_script_run(true)');
end
end

function test_parallel_turn_owner(tc)
% The parallel turn is held only by a running MATLAB session under the recorded id that
% started before the turn file was written: this session's fresh turn is held; a file
% dated a minute before this session started, yet after the computer's last start (as
% after a Fast Startup power-on), or the id of a process of another image (4, the
% system), is free and taken over; a session that waits prints the holder every hour.
assumeTrue(tc, ispc);
f = [tempname '.txt']; me = feature('getpid');
fid = fopen(f, 'w'); fprintf(fid, '%d', me); fclose(fid);
verifyEqual(tc, parallel_turn('owner', f), me);
[~, out] = system(sprintf(['powershell -NoProfile -Command "$e = [datetime]''1970-01-01''; ' ...
    '[long]((Get-Process -Id %d).StartTime.ToUniversalTime() - $e).TotalMilliseconds; ' ...
    '[long]((Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToUniversalTime() - $e).TotalMilliseconds"'], me));
t = str2double(strsplit(strtrim(out)));                 % this session's start, the computer's last start [ms]
assertNumElements(tc, t, 2);
assumeGreaterThan(tc, t(1) - 60e3, t(2));
java.io.File(f).setLastModified(t(1) - 60e3);           % a minute before this session started
verifyEmpty(tc, parallel_turn('owner', f));
fid = fopen(f, 'w'); fprintf(fid, '%d', 4); fclose(fid);
assertEmpty(tc, parallel_turn('owner', f));
verifyEqual(tc, parallel_turn('take', f), me);
verifyEqual(tc, str2double(fileread(f)), me);
parallel_turn('give', f);
verifyFalse(tc, isfile(f));
verifyEmpty(tc, parallel_turn('owner', f));
src = fileread(which('parallel_turn'));
verifyNotEmpty(tc, strfind(src, 'toc(t0) >= 3600 * said'));
verifyNotEmpty(tc, strfind(src, '*win64*'));
end

function test_latency_load_logged(tc)
% KPI 7's timings carry the machine's load before and after them (machine_load.m), in
% latency.txt and beside KPI 7, as the unknown-threat candidates' timings do.
src = fileread(which('measure_latency'));
a = strfind(src, 'ld0 = machine_load();'); b = strfind(src, 'ld1 = machine_load();');
verifyNumElements(tc, a, 1); verifyNumElements(tc, b, 1);
verifyGreaterThan(tc, a, strfind(src, '%% 2. Timed cycles'));
verifyLessThan(tc, a, strfind(src, 'for di = 1:numel(devs)'));
verifyGreaterThan(tc, b, strfind(src, 'T.(dv) = struct('));
verifyLessThan(tc, b, strfind(src, '%% 3. Report'));
verifyNotEmpty(tc, strfind(src, 'LAT.load = struct(''before'', ld0, ''after'', ld1);'));
verifyNotEmpty(tc, strfind(src, 'rep{end+1} = LAT.load_text;'));
verifyNotEmpty(tc, strfind(src_of('measure_all_kpis'), 'det{end+1} = Lt.load_text;'));
end

function test_gui_bundle_drops_stale(tc)
% An optional result the export does not copy, missing or stale (result_status.m), leaves
% no older copy in the bundle: the console shows none, never an older number.
root = fullfile(tc.TestData.tmp, 'bundle_root'); tgt = fullfile(tc.TestData.tmp, 'bundle_target');
mkdir(fullfile(root, 'data')); mkdir(fullfile(root, 'results'));
params = struct('n_rx', 3); save(fullfile(root, 'params.mat'), 'params');
clean_ref = struct('ebno', [0 3 6 9 12], 'ber', 10.^-[1 2 2.5 3 4], 'ber_est', 10.^-(1:5), 'plr_fec', 10.^-(1:5));
save(fullfile(root, 'data', 'policy_pools.mat'), 'clean_ref');                % the export reads the clean reference
x = 1;
for f = {'trained_detector', 'trained_dqn', 'gui_norm_stats', 'ood_thresholds', 'fusion'}
    save(fullfile(root, 'data', [f{1} '.mat']), 'x');
end
save(fullfile(root, 'results', 'eval_detector_metrics.mat'), 'x');           % current: exported
save(fullfile(root, 'results', 'kpi_summary.mat'), 'x');                     % older than its latency: stale
java.io.File(fullfile(root, 'results', 'kpi_summary.mat')).setLastModified(0);
LAT = struct('n', 1); save(fullfile(root, 'results', 'latency.mat'), 'LAT'); % no identity: stale
dst = fullfile(tgt, 'rx3'); mkdir(fullfile(dst, 'data')); mkdir(fullfile(dst, 'results'));
y = 2;                                                                       % an older bundle
old = {'results/latency.mat', 'results/kpi_summary.mat', 'results/policy_evaluation.mat', ...
    'data/survivability_boundary.mat', 'results/eval_detector_metrics.mat'};
for f = old, save(fullfile(dst, f{1}), 'y'); end
w = warning('off', 'MATLAB:load:variableNotFound'); c = onCleanup(@() warning(w));
verifyWarning(tc, @() export_gui_bundle(tgt, root), 'export_gui_bundle:stale');
for f = old(1:4), verifyFalse(tc, isfile(fullfile(dst, f{1})), f{1}); end
verifyEqual(tc, load(fullfile(dst, 'results', 'eval_detector_metrics.mat')), struct('x', 1));
verifyTrue(tc, isfile(fullfile(dst, 'data', 'fusion.mat')));
end

function test_console_shadowing_rolls_in(tc)
% The console flies airframe shadowing as the evaluated flights do: a drawn turn the UAV
% rolls into (console_scenario.m) on flights selected as the pools select theirs
% (console_flights.m, hides_antenna.m): no antenna hidden before the event's frame, one
% hidden after it, none below the speed at which the level can occur; the live run, its
% lead-in and the responses fly that flight; the episode pools carry the antennas' gains
% and read the event's frame at the onset.
p0 = base_params(); C = decision_config();
DL = dataset_levels(); sev = struct();
for t = 1:numel(DL), sev.(DL(t).name) = struct('param', DL(t).param, 'levels', DL(t).levels); end
for th = {'airframe_shadowing', 'jamming+airframe_shadowing'}
    p = console_scenario(p0, sev, th{1}, 0, 72);
    verifyTrue(tc, p.yaw_random); verifyEqual(tc, p.roll_deg, 0);
    [fl, why] = console_flights(p, 9, 72, 1000, 2);
    verifyEmpty(tc, why); verifyNumElements(tc, fl.seed, 2);
    verifyEqual(tc, [fl.k fl.nf], [C.event_frame C.event_run]);
    verifyEqual(tc, str2double(fl.stop), (C.event_run - 1) * p.frame_duration, 'RelTol', 1e-6);
    fd = 72 / 3.6 * p.carrier_freq / p.c_light;
    for s = fl.seed
        d = flight_draws(s, fd, p, fl.geo);
        verifyGreaterThan(tc, d.roll_in(2), 0);                                 % rolls in
        verifyEqual(tc, d.hidden(1:fl.k - 1), zeros(1, fl.k - 1));              % the lead-in hides nothing
        verifyTrue(tc, any(d.hidden(fl.k:C.event_count) > 0));
    end
end
p = console_scenario(p0, sev, 'airframe_shadowing', 0, 10);
[fl, why] = console_flights(p, 9, 10, 1000, 1);
verifyEmpty(tc, fl); verifyNotEmpty(tc, why);
src = src_of('demo_gui');
verifyNotEmpty(tc, strfind(src, '[~, FL] = simRun(env, pl, snr_dB, fl);'));
verifyNotEmpty(tc, strfind(src, '[out, F] = simRun(env, p, snr_dB, fl);'));
verifyNotEmpty(tc, strfind(src, '[out2, F2] = simRun(env, p2, snr_dB + g_db, fl);'));
verifyNotEmpty(tc, strfind(src, 'link_seed(env.modelName, fl.seed(1), p.fd_max, fl.geo);'));
verifyNotEmpty(tc, strfind(src, 'F.gant = [F.gant; single(Fr.gain_ant(:, v)'')];'));
verifyNotEmpty(tc, strfind(src, 'if isfinite(ev), k0 = ev - 2 - N_PRE; end'));
verifyNotEmpty(tc, strfind(src, 'if ~isfield(P{1}, ''gant''), remove(M, kk{1}); end'));
end

function test_v3d_inject_resets_event(tc)
% The 3D engine reads a flight from its event's frame only while it flies a rolling-in
% one: a threat injected after shadowing that moves to a shared flight clears the flag.
M = struct('split', 3, 'avail', 1:3);
M.PP.scen = {'none', 'airframe_shadowing', 'jamming'};
M.K.clean = 1; M.K.geo = cell(3, 3); M.K.geo(:, 3) = {[1 2]; [3 4]; [1 2]};
M.K.ev = {[], [], [NaN NaN 11 11]};
G = struct('r', 1, 'events0', {{}});
G.E = struct('scn', [1 1], 'onset', [inf inf], 't', [5 5], 'follow', [false false], 'unk', [false false], ...
    'fdelay', [3 3], 'hop_live', [-inf -inf], 'r', [1 1], 'ev', [false false], 'k0', [2 2]);
G = v3d_engine('inject', G, M, 'airframe_shadowing', false, false);
verifyEqual(tc, G.r, 3); verifyEqual(tc, G.E.ev, [true true]); verifyEqual(tc, G.E.k0, [4 4]);
G = v3d_engine('inject', G, M, 'jamming', false, false);
verifyEqual(tc, G.r, 1); verifyEqual(tc, G.E.ev, [false false]);
end

%% ---------- configurations and countermeasures ----------
function test_actions_one_per_domain(tc)
A = policy_actions();
verifyEqual(tc, numel(A), 36);
verifyEqual(tc, numel(unique(A)), 36);
verifyTrue(tc, any(strcmp(A, 'no_action')));
verifyTrue(tc, any(strcmp(A, 'channel_switch+spatial_diversity+rate_reduce+power_control')));
verifyFalse(tc, any(contains(A, 'channel_switch') & contains(A, 'freq_diversity')));
end

function test_countermeasure_gains(tc)
p = base_params();
[~, g] = apply_countermeasure(p, 'path_loss', 'rate_reduce+power_control');
verifyEqual(tc, g, 10*log10(p.cm_rate_factor) + power_step_db(p), 'AbsTol', 1e-9);
% the power step never takes the GCS above the e.i.r.p. cap
verifyLessThanOrEqual(tc, p.gcs_pt_dbm + p.gcs_ant_dbi + power_step_db(p), p.gcs_eirp_cap_dbm + 1e-9);
verifyEqual(tc, power_step_db(rmfield(p, 'gcs_ant_dbi')), ...
    floor((p.gcs_pmax_dbm - p.gcs_papr_db - p.gcs_pt_dbm) / p.gcs_step_db) * p.gcs_step_db, 'AbsTol', 1e-12);   % the radio's own limit
p2 = apply_countermeasure(p, 'sweeping_jammer', 'freq_diversity+power_control');
verifyTrue(tc, p2.sweep_fdiv);
verifyEqual(tc, p2.jsr_db, p.jsr_db - power_step_db(p), 'AbsTol', 1e-9);
p2 = apply_countermeasure(p, 'sweeping_jammer', 'channel_switch');
verifyFalse(tc, isfield(p2, 'sweep_fdiv'));
[p2, ~, cm] = apply_countermeasure(p, 'jamming', 'channel_switch+spatial_diversity');
verifyEqual(tc, p2.jsr_db, p.jsr_db - p.cm_acr_db, 'AbsTol', 1e-9);
verifyEqual(tc, p2.rx_combiner, 'mmse');
verifyEqual(tc, cm.goodput_factor, 1);
[~, ~, cm] = apply_countermeasure(p, 'none', 'freq_diversity+power_control+fec_interleave');
verifyEqual(tc, cm.goodput_factor, p.cm_fec_rate, 'AbsTol', 1e-12);
verifyEqual(tc, cm.bw_factor, 2);
end

function test_rule_policy(tc)
verifyEqual(tc, rule_based_policy('path_loss'), 'rate_reduce+power_control');
verifyEqual(tc, rule_based_policy('jamming', false, 0), 'channel_switch');
verifyEqual(tc, rule_based_policy('jamming', false, 10), 'channel_switch+spatial_diversity');
verifyEqual(tc, rule_based_policy('none', false, 0), 'no_action');
verifyEqual(tc, rule_based_policy('none', true, 0), 'freq_diversity+power_control');
A = policy_actions(); C = decision_config();
verifyTrue(tc, all(ismember(C.ladder, A)));
for c = {'jamming', 'reactive_jamming', 'spoofing', 'sweeping_jammer', 'noise_burst', 'path_loss', ...
         'antenna_fault', 'benign_interference', 'none', 'unknown'}
    for deg = [false true]
        for gdb = [0 10]
            verifyTrue(tc, ismember(rule_based_policy(c{1}, deg, gdb), A));
        end
    end
end
end

function test_rule_quiet_slot(tc)
% A degraded link read as clean while the quiet slot holds interference is interference
% on our channel (low delivery at a high signal level, Xu et al.): the rule leaves the
% channel instead of the generic diversity; below the alarm, or on a healthy link, not.
C = decision_config();
verifyEqual(tc, rule_based_policy('none', true, 0, 10, 5), 'channel_switch');
verifyEqual(tc, rule_based_policy('none', true, 10, 10, 5), 'channel_switch+spatial_diversity');
verifyEqual(tc, rule_based_policy('none', true, 0, 4, 5), 'freq_diversity+power_control');
verifyEqual(tc, rule_based_policy('none', true, 10, 4, 5), 'spatial_diversity+power_control');
verifyEqual(tc, rule_based_policy('none', false, 0, 10, 5), 'no_action');
verifyEqual(tc, rule_based_policy('benign_interference', true, 0, 0, 5), 'channel_switch');
verifyEqual(tc, rule_based_policy('unknown', true, 0, 10, 5), 'freq_diversity+power_control');
verifyEqual(tc, rule_based_policy('none', true, 0, C.q_alarm_db), 'channel_switch');          % default alarm
verifyEqual(tc, rule_based_policy('none', true, 0, C.q_alarm_db, NaN), 'channel_switch');
verifyEqual(tc, rule_based_policy('none', true, 0, C.q_alarm_db - 0.1), 'freq_diversity+power_control');
% through the decision cycle: the pools' alarm PP.q_thr reaches the rule
A = policy_actions();
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
na = find(strcmp(A, 'no_action'));
for qt = [8 12]
    PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'q_thr', qt);
    obs = struct('probs', double(strcmp(cls, 'none')), 'unknown', false, ...
        'feat', zeros(1, numel(link_features('names'))));
    obs.feat(feature_index('log_ber')) = -1; obs.feat(feature_index('crc_fail')) = 1;
    obs.feat(feature_index('q_iot')) = 10;
    mem = []; a = na;
    for k = 1:4, [a, mem] = policy_decide('rule', obs, a, mem, PP, []); end
    if qt < 10, verifyEqual(tc, A{a}, 'channel_switch'); else, verifyEqual(tc, A{a}, 'freq_diversity+power_control'); end
end
end

function test_shield(tc)
m = policy_mask([3 5], [false true], [10 10], 36, 1);
verifyEqual(tc, size(m), [36 2]);
verifyEqual(tc, find(m(:, 1))', [1 3]);            % no confirmed alarm: keep or release only
verifyTrue(tc, all(m(:, 2)));                        % confirmed alarm: everything allowed
C = decision_config();
m = policy_mask([3 5 7], [true true false], [C.hold - 1, C.hold, 0], 36, 1);
verifyEqual(tc, find(m(:, 1))', 3);                 % within the hold: keep only, even with an alarm
verifyTrue(tc, all(m(:, 2)));                        % hold over
verifyEqual(tc, find(m(:, 3))', 7);
end

%% ---------- operator console ----------
function test_console_scenario(tc)
% Every combined threat of the decision layer builds in the console: each component at
% the selected level of its own severity axis, the components the detector classes that
% count as correct, and the countermeasures act on the combination.
p0 = base_params(); C = decision_config();
DL = dataset_levels(); sev = struct();
for t = 1:numel(DL), sev.(DL(t).name) = struct('param', DL(t).param, 'levels', DL(t).levels); end
verifyTrue(tc, any(cellfun(@(x) numel(strsplit(x, '+')) == 3, C.combos)));      % the triples are there
for i = 1:numel(C.combos)
    th = C.combos{i}; parts = strsplit(th, '+');
    [p, txt, fd, comps] = console_scenario(p0, sev, th, 3, 72);
    verifyEqual(tc, p.active_threat, th);
    verifyEqual(tc, comps, parts);
    verifyTrue(tc, all(isfield(sev, parts)));                                   % every component is a detector class
    verifyEqual(tc, fd, 20 * p0.carrier_freq / p0.c_light, 'RelTol', 1e-12);
    for j = 1:numel(parts)
        sv = sev.(parts{j});
        verifyEqual(tc, p.(sv.param), sv.levels(3), th);
        verifyTrue(tc, contains(txt, sprintf('%s=%g', sv.param, sv.levels(3))), th);
    end
    pn = console_scenario(p0, sev, th, 0, 72);                                  % nominal: init_params' values
    for j = 1:numel(parts), verifyEqual(tc, pn.(sev.(parts{j}).param), p0.(sev.(parts{j}).param)); end
    p2 = apply_countermeasure(p, th, 'channel_switch+spatial_diversity');
    verifyEqual(tc, p2.active_threat, th);
end
[p, txt, ~, comps] = console_scenario(p0, sev, 'none', 5, 0);
verifyEqual(tc, comps, {'none'}); verifyEqual(tc, txt, 'nominal'); verifyEqual(tc, p.fd_max, 0);
end

%% ---------- signalling delay, follower and comb jammers ----------
function test_follower_rehop_delay(tc)
% A policy that holds channel_switch against a follower: the request needs D frames,
% then fdelay good frames and D + 1 jammed ones per re-acquisition (the re-hop is asked
% on the first failed CRC, the link stays on the jammed channel until it arrives, no
% second hop while one is on its way); none at fdelay 0; at fdelay 5 the first run is
% exactly 5, so only fdelay >= 5 "recovers" by hopping alone. A re-hop is a change at
% the switch cost, and a jammed frame that passes its CRC asks for none.
[PP, K] = toy_world(true);
cs = find(strcmp(PP.actions, 'channel_switch')); T = 24;
for D = [1 2]
    for f = [0 3 4 5]
        [ok, ch] = hold_config(PP, K, cs, f, D, T);
        t = 1:T; u = mod(t - D - 1, f + D + 1);
        verifyEqual(tc, ok, t > D & u < f, sprintf('D %d, fdelay %d', D, f));
        verifyEqual(tc, find(ch(D+2:end)) + D, find(t > D & t < T & u == f), sprintf('re-hops D %d, fdelay %d', D, f));
    end
end
ok = hold_config(PP, K, cs, 5, 1, T);
verifyEqual(tc, find(~ok(2:end), 1) - 1, 5);                     % first run of good frames
spec = struct('scn', [2 2], 's', [1 1], 'onset', [1 1], 'follow', [true true], 'fdelay', [4 5], 'unk', [false false], ...
    'T', 20, 'r', [1 1], 'delay', 1);
R = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', cs), 3);
verifyEqual(tc, R.recovered, [false true]);
R = rollout_policy('oracle', PP, K, spec, 1, [], [], 3);         % the oracle runs on the same hop rule
verifyEqual(tc, size(R.ok_post), [1 2]);
[PP0, K0] = toy_world(false);                                   % jammed frames pass their CRC
verifyEqual(tc, find(hold_config(PP0, K0, cs, 3, 1, T)), 2:4);
end

function test_held_recovery(tc)
% Held recovery: restored for 5 cycles and on every cycle to the end, but one follower
% re-acquisition of 1 + D cycles. Holding channel_switch against a follower at fdelay 5
% holds through one re-acquisition and not through two; the lost packets and frames
% count from the start of the recovery run.
[PP, K] = toy_world(true);
cs = find(strcmp(PP.actions, 'channel_switch'));
for D = [1 2]
    for T = [7 + 2 * D, 24]
        spec = struct('scn', 2, 's', 1, 'onset', 1, 'follow', true, 'fdelay', 5, 'unk', false, 'T', T, 'r', 1, 'delay', D);
        R = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', cs), 3);
        verifyEqual(tc, [R.recovered, R.held], [true, T < 24], sprintf('D %d, T %d', D, T));
        ok = hold_config(PP, K, cs, 5, D, T);
        verifyEqual(tc, [R.lost_rec, R.n_rec], [sum(~ok(D+1:end)), T - D], sprintf('lost, D %d, T %d', D, T));
    end
end
spec = struct('scn', 2, 's', 1, 'onset', 1, 'follow', false, 'fdelay', 0, 'unk', false, 'T', 12, 'r', 1, 'delay', 1);
R = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', cs), 3);
verifyEqual(tc, [R.recovered, R.held, R.lost_rec, R.n_rec], [1 1 0 11]);     % a static jammer: held, no loss
% the allowance is a follower's re-acquisition: the same run of 1 + D bad cycles under a
% comb jammer (on every channel from the onset, nothing to re-acquire) is not held
spec = struct('scn', 2, 's', 1, 'onset', 1, 'follow', true, 'fdelay', 5, 'unk', false, 'T', 9, 'r', 1, 'delay', 1);
R = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', cs), 3);
spec.comb = true;
Rc = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', cs), 3);
verifyEqual(tc, [R.recovered, R.held, Rc.recovered, Rc.held], [true true true false]);
verifyEqual(tc, [Rc.lost_rec, Rc.n_rec], [R.lost_rec, R.n_rec]);
end

function test_fec_restoration_start(tc)
% After the link turns coded (a configuration with fec_interleave reaches it after one
% without) the first coded packet is decoded on the fourth coded frame: the three frames
% before are neither restored nor restored_plr, from the arrival of the change on (the
% signalling delay first); a change between coded configurations keeps the code running.
% The cycles to recover count them and the packet loss after recovery leaves them out.
[PP, K] = toy_world(true);
A = PP.actions; na = find(strcmp(A, 'no_action')); fc = find(strcmp(A, 'fec_interleave'));
fp = find(strcmp(A, 'power_control+fec_interleave')); cf = find(strcmp(A, 'channel_switch+fec_interleave'));
for D = [0 1]
    seq = [na na fc fc fc fc fc fp fp na fc fc fc fc];
    spec = struct('scn', 1, 's', 1, 'onset', 99, 'follow', false, 'fdelay', 0, 'unk', false, 'T', numel(seq), ...
        'r', 1, 'delay', D);
    [E, ~] = link_env('reset', PP, K, spec, 1, RandStream('mt19937ar', 'Seed', 1));
    ok = false(1, numel(seq)); gap = ok;
    for t = 1:numel(seq)
        [E, ~, ~, info] = link_env('step', E, PP, K, seq(t));
        ok(t) = info.restored && info.restored_plr; gap(t) = info.fec_gap;
    end
    g = false(1, numel(seq)); g(D + [3 4 5 11 12 13]) = true; g = g(1:numel(seq));
    verifyEqual(tc, gap, g, sprintf('D %d', D));
    verifyEqual(tc, ok, ~g, sprintf('D %d', D));
end
spec = struct('scn', 2, 's', 1, 'onset', 1, 'follow', false, 'fdelay', 0, 'unk', false, 'T', 12, 'r', 1, 'delay', 0);
R = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', cf), 3);
verifyEqual(tc, [R.recovered, R.t_rec, R.held, R.lost_rec, R.n_rec], [1 3 1 0 9]);
end

function test_oracle_timing(tc)
% The one-step oracle scores the frame its choice reaches the link on (t + 1 + D), with
% the channel in use after a hop on its way (its arrival frame) and link_env.m's re-hop
% after a failed CRC: its predicted effective configuration is the link's on that frame,
% where only a hop escapes a follower (re-hops, hops on their way, re-acquisitions) and
% where frequency diversity escapes it too; there its first change reaches the link on
% the onset frame and every frame from the onset is restored.
[PP, K] = toy_world(true);
[Ph, Kh] = toy_world(true, true);                               % only channel_switch escapes
on = 9;
for D = [0 1 2 7]
    for f = [0 1 2 3 5]
        spec = struct('scn', 2, 's', 1, 'onset', on, 'follow', true, 'fdelay', f, 'unk', false, 'T', 30, 'r', 1, ...
            'delay', D);
        [~, ~, pred, eff] = oracle_run(Ph, Kh, spec);
        verifyEqual(tc, pred(1:end-D), eff(1+D:end), sprintf('hop only, D %d, fdelay %d', D, f));
        [ok, a, pred, eff] = oracle_run(PP, K, spec);
        verifyEqual(tc, pred(1:end-D), eff(1+D:end), sprintf('D %d, fdelay %d', D, f));
        verifyTrue(tc, all(ok(on:end)), sprintf('restored, D %d, fdelay %d', D, f));
        verifyEqual(tc, find(a ~= K.na, 1), on - D, sprintf('first change, D %d, fdelay %d', D, f));
    end
end
end

function test_flight_reference(tc)
% With 'flight' the restoration reference is the same flight's clean link (its BER
% floored at C.ber_floor, its packet loss): a flight whose clean link is poor is judged
% against itself, not against the mean of the train split.
[PP, K] = toy_world(true);
na = K.na;
for a = 1:numel(PP.actions)                                     % flight 101's clean link at 10 dB: BER 2e-2, half the packets
    PP.pools{1, 1, a, 1}.ber(:) = 0.02; PP.pools{1, 1, a, 1}.fer(:) = 0.5;
end
PP.pools{2, 1, na, 1}.ber(:) = 0.03;
Km = link_env('tables', PP); Kf = link_env('tables', PP, 'flight');
verifyEqual(tc, {Km.ref, Kf.ref}, {'mean', 'flight'});
verifyEqual(tc, [Km.restored(2, 1, na, 1, 1), Km.restored_plr(2, 1, na, 1, 1), Km.healthy(2, 1, 1, 1)], false(1, 3));
verifyEqual(tc, [Kf.restored(2, 1, na, 1, 1), Kf.restored_plr(2, 1, na, 1, 1), Kf.healthy(2, 1, 1, 1)], true(1, 3));
verifyEqual(tc, Kf.restored(2, 2, :, 1, 1), Km.restored(2, 2, :, 1, 1));   % a clean BER of 0 takes the floor
end

function test_comb_jammer(tc)
% A jammer on every channel takes frequency diversity's second carrier too, at its cost;
% recoverable then means a configuration without channel_switch and freq_diversity.
[PP, K] = toy_world(true);
fd = find(strcmp(PP.actions, 'freq_diversity'));
verifyEqual(tc, PP.actions{K.strip_fd(find(strcmp(PP.actions, 'freq_diversity+spatial_diversity+power_control'), 1))}, ...
    'spatial_diversity+power_control');
spec = struct('scn', [2 2], 's', [1 1], 'onset', [1 1], 'follow', [true true], 'fdelay', [0 0], 'unk', [false false], ...
    'T', 10, 'r', [1 1], 'delay', 1, 'comb', [false true]);
[E, ~] = link_env('reset', PP, K, spec, 1, RandStream('mt19937ar', 'Seed', 1));
ok = false(10, 2); rec = ok; cost = zeros(10, 2);
for t = 1:10
    [E, r, ~, info] = link_env('step', E, PP, K, fd * [1 1]);
    ok(t, :) = info.restored; rec(t, :) = info.recoverable; cost(t, :) = r;
end
verifyEqual(tc, ok(2:end, :), repmat([true false], 9, 1));
verifyEqual(tc, rec(end, :), [true false]);
verifyLessThan(tc, cost(end, 2), 0);                             % the second carrier still costs spectrum
end

function test_escalation_after_arrival(tc)
% No escalation and no hold count while the configuration requested has not reached
% the link; its first frame restarts the BER window and the degraded count, so the
% escalation waits C.esc cycles from there.
C = decision_config(); A = policy_actions();
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0);
c0 = find(strcmp(A, rule_based_policy('jamming', true, 0)));
obs = struct('probs', double(strcmp(cls, 'jamming')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))), ...
    'cfg_link', find(strcmp(A, 'no_action')));
obs.feat(feature_index('log_ber')) = -1; obs.feat(feature_index('crc_fail')) = 1;
mem = [];
for k = 1:8                                                      % requested c0, the link still on no_action
    [a, mem, d] = policy_decide('rule_esc', obs, c0, mem, PP, []);
    verifyEqual(tc, [a, d.escalated, mem.since], [c0, false, 0]);
end
obs.cfg_link = c0; obs.feat(feature_index('log_ber')) = -1.5;
esc = false(1, 8);
for k = 1:8
    [a, mem, d] = policy_decide('rule_esc', obs, c0, mem, PP, []);
    if k == 1, verifyEqual(tc, d.ber_avg, 10^-1.5, 'RelTol', 1e-9); end   % the window restarted
    esc(k) = d.escalated;
    if esc(k), break; end
    verifyEqual(tc, a, c0);
end
verifyEqual(tc, find(esc, 1), C.esc + 1);
% the hold counts from the arrival too: a change requested now waits D frames, then C.hold
m = policy_monitor('change', mem, true);
verifyEqual(tc, m.since, 0);
m = policy_monitor('update', m, obs, PP, c0 + 1);               % frame still on c0
verifyTrue(tc, m.pend);
m = policy_monitor('change', m, false); verifyEqual(tc, m.since, 0);
obs.cfg_link = c0 + 1;
m = policy_monitor('update', m, obs, PP, c0 + 1);
m = policy_monitor('change', m, false);
verifyEqual(tc, [m.since, m.pend], [1 0]);
end

function test_coded_degraded_after_arrival(tc)
% With fec_interleave on the link the CRC packet loss decides (more lost packets in the
% window than twice the clean coded link's loss, 0 without the pools, plus one loss event
% of two packets), from the first frame received with it: two lost packets after the
% arrival are not degraded, whatever the window held before and however high the channel
% BER; a third is.
A = policy_actions();
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0);
na = find(strcmp(A, 'no_action')); cf = find(strcmp(A, 'fec_interleave'));
obs = struct('probs', double(strcmp(cls, 'none')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))), ...
    'cfg_link', na);
obs.feat(feature_index('log_ber')) = -1; obs.feat(feature_index('crc_fail')) = 1;
m = policy_monitor('init', 1, numel(A));
for k = 1:6                                                      % lost packets on the uncoded link
    [m, M] = policy_monitor('update', m, obs, PP, na);
    m = policy_monitor('change', m, k == 6);                     % then fec_interleave is requested
end
verifyTrue(tc, M.degraded);
[m, M] = policy_monitor('update', m, obs, PP, cf); m = policy_monitor('change', m, false);
verifyTrue(tc, m.pend && M.degraded);                            % still on its way: the uncoded frame
obs.cfg_link = cf;
deg = false(1, 4);
for k = 1:4                                                      % lost, received, lost, lost
    obs.feat(feature_index('crc_fail')) = k ~= 2;
    [m, M] = policy_monitor('update', m, obs, PP, cf); m = policy_monitor('change', m, false);
    deg(k) = M.degraded;
end
verifyEqual(tc, deg, [false false false true]);
end

function test_policy_own_monitor(tc)
% A policy's own monitor (the rule fallback of train_dqn.m) replaces the pools' one: the
% same hostile frames confirm after 2 cycles with 2-of-2 and after 3 with 3-of-3.
A = policy_actions();
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'confirm', [2 2], 'alarm_mode', 'class');
obs = struct('probs', double(strcmp(cls, 'jamming')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
obs.feat(feature_index('log_ber')) = -6;
own = struct('monitor', struct('alarm_mode', 'class', 'confirm', [3 3], 'drop_db', []));
[c1, c2] = deal(false(1, 4)); [m1, m2] = deal([]);
for k = 1:4
    [~, m1, d1] = policy_decide('rule_esc', obs, 1, m1, PP, []);
    [~, m2, d2] = policy_decide('rule_esc', obs, 1, m2, PP, [], own);
    c1(k) = d1.confirmed; c2(k) = d2.confirmed;
end
verifyEqual(tc, [find(c1, 1), find(c2, 1)], [2 3]);
end

function test_monitor_m_of_n(tc)
% 4-of-5 confirms on the fourth hostile cycle among five with one miss; 5-of-5 needs five
% hostile cycles in a row; a confirmation longer than the alarm memory stops.
A = policy_actions();
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'confirm', [2 2], 'alarm_mode', 'class');
hos = struct('probs', double(strcmp(cls, 'jamming')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
hos.feat(feature_index('log_ber')) = -6;
cln = hos; cln.probs = double(strcmp(cls, 'none'));
seq = [1 1 0 1 1 1 1 1 1];
first = zeros(1, 2); cf = {[4 5], [5 5]};
for j = 1:2
    own = struct('monitor', struct('alarm_mode', 'class', 'confirm', cf{j}, 'drop_db', []));
    m = []; c = false(size(seq));
    for k = 1:numel(seq)
        o = cln; if seq(k), o = hos; end
        [~, m, d] = policy_decide('rule_esc', o, 1, m, PP, [], own);
        c(k) = d.confirmed;
    end
    first(j) = find(c, 1);
end
verifyEqual(tc, first, [5 8]);
own = struct('monitor', struct('alarm_mode', 'class', 'confirm', [3 9], 'drop_db', []));
msg = '';
try, policy_decide('rule_esc', hos, 1, [], PP, [], own); catch e, msg = e.message; end
verifyTrue(tc, contains(msg, 'alarm memory'));
end

function test_choose_deployed(tc)
% The DQN when it passed its gate; else the rule setting with the best recovery among
% those within the false-alarm bound; else the lowest bound, committed only within it. A
% bound not measured (no clean validation flights) is never met.
[d, m] = choose_deployed(true, 0.03, [0.90 0.95], [0.04 0.06], 0.05);
verifyEqual(tc, {d, m}, {'dqn_esc', true});
[d, m, ir] = choose_deployed(false, 0.03, [0.90 0.95 0.92], [0.04 0.06 0.045], 0.05);
verifyEqual(tc, {d, m, ir}, {'rule_sel', true, 3});
[d, m, ir] = choose_deployed(false, 0.03, [0.90 0.95], [0.07 0.06], 0.05);
verifyEqual(tc, {d, m, ir}, {'dqn_esc', true, 2});
[d, m] = choose_deployed(false, 0.055, [0.90 0.95], [0.07 0.06], 0.05);
verifyEqual(tc, {d, m}, {'dqn_esc', false});
[d, m] = choose_deployed(false, 0.08, [0.90 0.95], [0.07 0.06], 0.05);
verifyEqual(tc, {d, m}, {'rule_sel', false});
[d, m] = choose_deployed(false, NaN, [0.90 0.95], [NaN NaN], 0.05);          % no clean validation flights
verifyEqual(tc, {d, m}, {'rule_sel', false});
[d, m] = choose_deployed(true, NaN, [0.90 0.95], [NaN NaN], 0.05);
verifyEqual(tc, {d, m}, {'dqn_esc', false});
[d, m, ir] = choose_deployed(false, 0.03, [0.90 0.95], [0.04 NaN], 0.05);       % a measured setting first
verifyEqual(tc, {d, m, ir}, {'rule_sel', true, 1});
end

function test_false_change_rate(tc)
% False changes per cycle, per hour and between them at 20 ms; the bound reaches at
% least the Clopper-Pearson bound over all cycles.
F = false_change_rate([zeros(1, 98), 1, 2], 30, 1:100, 20);
verifyEqual(tc, [F.k, F.cycles], [3 3000]);
verifyEqual(tc, [F.rate, F.per_hour, F.mtbf_s], [1e-3, 180, 20], 'RelTol', 1e-12);
verifyGreaterThanOrEqual(tc, F.hi, betaincinv(0.975, 4, 2997) - 1e-12);
verifyEqual(tc, F.mtbf_lo_s, 0.02 / F.hi, 'RelTol', 1e-12);
F0 = false_change_rate(zeros(1, 100), 30, 1:100, 20);
verifyEqual(tc, [F0.rate, F0.hi], [0, 1 - 0.025^(1/3000)], 'AbsTol', 1e-12);
verifyEqual(tc, F0.mtbf_s, Inf);
E = false_change_rate([], 30, [], 20);
verifyTrue(tc, isnan(E.rate) && E.k == 0);
end

function test_check_point_cut(tc)
% An "up to" edge stops before the first check point NOT COMMITTED that it spans: in
% distance (Eb/N0 from the top down) and in level (from the lowest up); check points
% beyond the edge, UNDETERMINED or missing leave it.
x = 15:-3:0; vm = [1 0 -1 NaN -1];                     % between 15/12, 12/9, 9/6, 6/3, 3/0 dB
verifyEqual(tc, nthout(1:2, @check_point_cut, 3, x, vm), {9, true});
verifyEqual(tc, nthout(1:2, @check_point_cut, 9, x, vm), {9, false});
verifyEqual(tc, nthout(1:2, @check_point_cut, 12, x, vm), {12, false});
verifyEqual(tc, nthout(1:2, @check_point_cut, NaN, x, vm), {NaN, false});
verifyEqual(tc, nthout(1:2, @check_point_cut, 5, 1:5, [1 -1 1 1]), {2, true});
end

function test_detector_id(tc)
% One detector, one identity; another training time, unknown-score window, fusion or
% quiet-slot threshold gives another, and pools and agent of two detectors stop the
% reading. The unknown-threat threshold is not part of it: the pools hold every frame's
% score, the threshold is compared at decision time (PP.maha_thr) and any retention is a
% quantile of the validation statistic (unk_threshold.m, as ood_thresholds.m).
FZ = struct('FM', struct('W', ones(3, 2)), 'N', 4, 'q_thr', 5.5); ood = struct('score', 'last', 'win', 3);
id = detector_id(1, ood, FZ);
verifyEqual(tc, detector_id(1, ood, FZ), id);
verifyEqual(tc, numel(id), 16);
verifyEqual(tc, nargin('detector_id'), 3);
o2 = ood; o2.win = 4; F2 = FZ; F2.N = 5; F3 = FZ; F3.FM.W(1) = 2; F4 = FZ; F4.q_thr = 6;
ids = {id, detector_id(2, ood, FZ), detector_id(1, o2, FZ), detector_id(1, ood, F2), ...
    detector_id(1, ood, F3), detector_id(1, ood, F4)};
verifyEqual(tc, numel(unique(ids)), 6);
v = sort(randn(1000, 1));
verifyEqual(tc, unk_threshold(v, 0.95), v(ceil((1 - 0.95) * 1000))); verifyEqual(tc, unk_threshold(v, 0.99), v(ceil((1 - 0.99) * 1000)));
src = fileread(which('ood_thresholds'));
verifyNotEmpty(tc, strfind(src, '''maha'', lowq(mw, 1 - retain), ''maha_val'', sort(mw(:))'));
verifyNotEmpty(tc, strfind(src, 'q = x(max(1, ceil(frac * numel(x))));'));
for f = {'link_env', 'policy_monitor'}                  % read at decision time
    verifyNotEmpty(tc, regexp(fileread(which(f{1})), '< PP\.maha_thr', 'once'), f{1});
end
for f = {'evaluate_policies', 'experiment_unknown_threat', 'experiment_combo_generalization', 'edge_map'}
    verifyNotEmpty(tc, strfind(fileread(which(f{1})), 'decision_settings(PP, '), f{1});
end
verifyNotEmpty(tc, strfind(fileread(which('train_dqn')), 'maha_thr = dec.maha_thr;'));
check_det_id(struct('det_id', id), struct('det_id', id), 'test');
verifyError(tc, @() check_det_id(struct('det_id', id), struct('det_id', ids{2}), 'test'), 'check_det_id:mismatch');
verifyError(tc, @() check_det_id(struct('det_id', id), struct(), 'test'), 'check_det_id:mismatch');
% every stage that reads the agent of data/trained_dqn.mat on the pools checks them
for f = {'evaluate_policies', 'experiment_unknown_threat', 'experiment_combo_generalization', 'edge_map'}
    src = fileread(which(f{1}));
    i0 = strfind(src, 'data/trained_dqn.mat'); i1 = strfind(src, sprintf('check_det_id(PP, Q, ''%s'')', f{1}));
    verifyTrue(tc, ~isempty(i0) && ~isempty(i1) && i1(1) > i0(1), f{1});
end
end

function test_rekey_pools(tc)
% A new fusion re-keys the pools of the same detector: only fuse, fuse_N, q_thr and
% det_id change and a backup is kept; a file without the keys is left as it is. Pools of
% another detector, with a field that might depend on the fusion or with a frame field
% that is not a per-frame output stop it, the file unchanged.
d = fullfile(tc.TestData.tmp, 'rekey'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
ood = struct('score', 'last', 'win', 3); classes = {'none', 'jamming'}; trained_at = 7;
save('data/trained_detector.mat', 'ood', 'classes', 'trained_at');
T = struct('retain', 0.95, 'maha', -2, 'maha_val', [-3; -1], 'win', 3, 'score', 'last');
save('data/ood_thresholds.mat', 'T');
F0 = struct('FM', struct('mu', zeros(1, 11)), 'N', 1, 'q_thr', 4);
FM = struct('mu', zeros(1, 13)); N = 12; q_thr = 4.5;
save('data/fusion.mat', 'FM', 'N', 'q_thr');
Q = struct('probs', single([0.9 0.1]), 'maha', single(0), 'feat', single([1 2]), 'ber', 0, 'run', 1);
PP = struct('pools', {{Q, []}}, 'classes', {classes}, 'maha_thr', -2, 'unk_win', 3, 'fuse', F0.FM, 'fuse_N', 1, ...
    'q_thr', 4, 'det_id', detector_id(trained_at, ood, F0), 'created', 'x');
clean_ref = struct('ebno', 1);
save('data/policy_pools.mat', 'PP', 'clean_ref', '-v7.3');
CT = struct('pools', {{Q}}, 'runs', 1);
save('data/clean_test_pools.mat', 'CT', '-v7.3');
evalc('rekey_pools({''data/policy_pools.mat'', ''data/clean_test_pools.mat''})');
L = load('data/policy_pools.mat');
keys = {'fuse', 'fuse_N', 'q_thr', 'det_id'};
verifyEqual(tc, {L.PP.fuse, L.PP.fuse_N, L.PP.q_thr}, {FM, N, q_thr});
verifyEqual(tc, L.PP.det_id, detector_id(trained_at, ood, struct('FM', FM, 'N', N, 'q_thr', q_thr)));
verifyEqual(tc, rmfield(L.PP, keys), rmfield(PP, keys));
verifyEqual(tc, L.clean_ref, clean_ref);
b = dir('data/policy_pools_before_rekey_*.mat');
verifyNumElements(tc, b, 1);
verifyEqual(tc, load(fullfile('data', b(1).name)).PP, PP);
verifyEmpty(tc, dir('data/clean_test_pools_before_rekey_*.mat'));
evalc('rekey_pools({''data/policy_pools.mat''})');                 % already keyed: nothing to do
verifyNumElements(tc, dir('data/policy_pools_before_rekey_*.mat'), 1);
P2 = PP; P2.fused = 1;
P3 = PP; P3.pools{1}.cls = 1;
P4 = PP; P4.det_id = detector_id(8, ood, F0);
for c = {{P2, 'rekey_pools:field'}, {P3, 'rekey_pools:frame'}, {P4, 'rekey_pools:detector'}}
    S = struct('PP', c{1}{1});
    save('data/policy_pools.mat', '-struct', 'S', '-v7.3');
    verifyError(tc, @() rekey_pools({'data/policy_pools.mat'}), c{1}{2});
    verifyEqual(tc, load('data/policy_pools.mat').PP, c{1}{1});
end
% another unknown-threat threshold (a retention chosen later): the same detector, re-keyed,
% its decision-time threshold and validation statistic kept
P5 = PP; P5.maha_thr = -5; P5.maha_val = single([-6; -5; -1]); P5.unk_retain = 0.99; P5.pools{1}.mmse_pred = single(3);
delete('data/policy_pools_before_rekey_*.mat');
S = struct('PP', P5);
save('data/policy_pools.mat', '-struct', 'S', '-v7.3');
evalc('rekey_pools({''data/policy_pools.mat''})');
L = load('data/policy_pools.mat');
verifyEqual(tc, {L.PP.maha_thr, L.PP.maha_val, L.PP.unk_retain, L.PP.fuse_N}, {-5, single([-6; -5; -1]), 0.99, N});
end

%% ---------- statistics ----------
function test_boot_cluster(tc)
rs = RandStream('mt19937ar', 'Seed', 5);
cl = repelem(1:200, 5);                              % 200 clusters of 5 correlated episodes
x = repelem(rand(rs, 1, 200) < 0.8, 5);
[m, lo, hi] = boot_cluster(double(x), ones(size(x)), cl, 2000, 1);
verifyEqual(tc, m, mean(x), 'AbsTol', 1e-12);
verifyLessThan(tc, lo, m); verifyGreaterThan(tc, hi, m);
[~, lo1, hi1] = boot_cluster(double(x), ones(size(x)), 1:numel(x), 2000, 1);
verifyGreaterThan(tc, hi - lo, hi1 - lo1);           % clustering widens the interval
end

function test_edge_verdict(tc)
% The verdict thresholds for one outcome per flight: against 0.90 at 36 and 72
% flights, all-success below N_MIN, false alarms against 5% at 172 flights (a point), 688
% (four points of a claim) and 96 (the hover clean flights of a band). Two
% episodes per flight widen the interval to the hull; a rate with every flight at 100%
% takes the all-success bound. Packet loss of the clean link at 172 flights of 20
% frames: no loss and one lost frame commit, the verdict never improves as more frames
% are lost, and 5% loss is NOT COMMITTED.
vd = @(k, n) getfield(edge_verdict(double((1:n) <= k), ones(1, n), 1:n, 0.9, 'ge', true), 'verdict');
verifyEqual(tc, [vd(36, 36), vd(35, 36), vd(28, 36)], [1 0 -1]);
verifyEqual(tc, [vd(70, 72), vd(69, 72)], [1 0]);
verifyEqual(tc, vd(35, 35), 0);
fa = @(a, n) getfield(edge_verdict(double((1:n) <= a), ones(1, n), 1:n, 0.05, 'le', true), 'verdict');
verifyEqual(tc, [fa(2, 172), fa(3, 172), fa(15, 172), fa(16, 172)], [1 0 0 -1]);
verifyEqual(tc, [fa(23, 688), fa(24, 688), fa(0, 96), fa(1, 96)], [1 0 1 0]);   % the claim's FA; hover alone
V1 = edge_verdict(double((1:72) <= 66), ones(1, 72), 1:72, 0.9, 'ge', true);
V2 = edge_verdict(double(repelem((1:72) <= 66, 2)), ones(1, 144), repelem(1:72, 2), 0.9, 'ge', true);
verifyEqual(tc, [V2.value, V2.n, V2.k], [V1.value, 72, 66], 'AbsTol', 1e-12);
verifyLessThanOrEqual(tc, V2.lo, V1.lo); verifyGreaterThanOrEqual(tc, V2.hi, V1.hi);
D = edge_verdict(20 * ones(1, 36), 20 * ones(1, 36), 1:36, 0.9, 'ge', false);
verifyEqual(tc, [D.lo, D.verdict], [0.025^(1/36), 1], 'AbsTol', 1e-9);
lk = @(m) edge_verdict(double((1:172) <= m), 20 * ones(1, 172), 1:172, 0.014, 'le', false);
L0 = lk(0);
verifyEqual(tc, [L0.lo, L0.hi], [0, 1 - 0.025^(1/3440)], 'AbsTol', 1e-9);
m = [0 1 2 5 10 20 40 80 120 172];                  % flights with one lost frame, nested
L = arrayfun(lk, m);
verifyEqual(tc, [L(1:2).verdict], [1 1]);
verifyTrue(tc, all(diff([L.verdict]) <= 0) && all(diff([L.hi]) >= 0));
verifyEqual(tc, L(end).verdict, -1);
E = edge_verdict([], [], [], 0.9, 'ge', false);
verifyEqual(tc, [E.n, E.verdict], [0 0]);
% A rate whose flights are all or nothing (fused detection) takes Clopper-Pearson on its
% effective sample size, the flights: 70 of 72 commits, 69 does not (the bootstrap alone
% would commit 69); one wrong frame in each of 30 flights is nearly independent frames
rt = @(k) edge_verdict(20 * double((1:72) <= k), 20 * ones(1, 72), 1:72, 0.9, 'ge', false);
R70 = rt(70); R69 = rt(69);
verifyEqual(tc, [R70.verdict, R69.verdict], [1 0]);
verifyLessThanOrEqual(tc, R69.lo, betaincinv(0.025, 69, 4) + 0.005);
[~, blo] = boot_cluster(20 * double((1:72) <= 69), 20 * ones(1, 72), 1:72, 4000, 74);
verifyGreaterThan(tc, blo, 0.9);
Ri = edge_verdict(20 - double((1:72) <= 30), 20 * ones(1, 72), 1:72, 0.9, 'ge', false);
verifyEqual(tc, Ri.verdict, 1);
verifyGreaterThan(tc, Ri.lo, 0.96);
end

function test_det_layers(tc)
% DET over every flight, DET_h over the harmed ones and DET_u, the third output, over the
% unharmed ones (edge_map.m's three detection layers): 36 harmed flights detected on
% every cycle and 36 unharmed ones on none.
n = 72; harm = (1:n) <= 36;
F = struct('det_k', 10 * harm, 'det_n', 10 * ones(1, n), 'geo', 1:n, 'harm', harm);
TGT = struct('det', 0.9);
[d, dh, du] = det_layers(F, TGT, 500);
verifyEqual(tc, [d.value, dh.value, du.value, dh.n, du.n], [0.5 1 0 36 36], 'AbsTol', 1e-12);
verifyEqual(tc, [dh.verdict, du.verdict, d.verdict], [1 -1 -1]);
[d2, dh2] = det_layers(F, TGT, 500);
verifyEqual(tc, [d2.value, dh2.value], [d.value, dh.value]);
src = src_of('edge_map');
verifyTrue(tc, contains(src, '[BL.det(i, s), BL.deth(i, s), BL.detu(i, s)] = det_layers(F, TGT, B);'));
end

function test_edge_walk(tc)
% Distance: from the top down to the last COMMITTED point, the first NOT COMMITTED and a
% COMMITTED point beyond it. Severity: from the nominal level down and up, so a harmless
% low level that is not COMMITTED stops only the walk down. Follower: from 2 cycles down.
W = edge_walk([1 1 0 1], [15 12 9 6]);
verifyEqual(tc, [W.edge, W.first_not, W.nonmono], [12 NaN 0]);
W = edge_walk([1 -1 1], [15 12 9]);
verifyEqual(tc, [W.edge, W.first_not, W.nonmono], [15 12 1]);
W = edge_walk([0 1 1], [15 12 9]);
verifyTrue(tc, isnan(W.edge));
W = edge_walk([0 1 1 1 -1], 1:5, 3);
verifyEqual(tc, [W.lo, W.hi, W.first_lo, W.first_hi, W.nonmono], [2 4 NaN 5 0]);
W = edge_walk([-1 1 1 1 1], 1:5, 3);
verifyEqual(tc, [W.lo, W.hi, W.first_lo], [2 5 1]);
W = edge_walk([1 1 0 1 1], 1:5, 3);
verifyTrue(tc, isnan(W.lo) && isnan(W.hi));
W = edge_walk([1 1 -1], [2 1 0]);
verifyEqual(tc, W.edge, 1);
end

function test_edge_commit(tc)
% A point commits on PROT, DET_h, FA, LINK, LINK_T and the bound on validation, and no
% band NOT COMMITTED; DET_h on fewer than N_MIN harmed flights only must not fail; the
% bands pool the point and the points above it while they commit from the top, a point
% outside that run its own flights.
one = ones(1, 4);
L = struct('prot', one, 'deth', one, 'deth_n', 72 * one, 'fa', one, 'link', one, 'linkt', one, 'fav', 1);
none = @(R) deal(1, '');
X = edge_commit(L, none);
verifyEqual(tc, X.v, one); verifyTrue(tc, all(cellfun(@isempty, X.lim))); verifyEqual(tc, X.band, one);
Lh = L; Lh.deth = [0 0 -1 0]; Lh.deth_n = [10 40 10 0];
X = edge_commit(Lh, none);
verifyEqual(tc, X.v, [1 0 -1 1]); verifyEqual(tc, X.lim(2:3), {'H', 'H'}); verifyEqual(tc, X.h, [1 0 -1 1]);
Lf = L; Lf.fav = 0;
X = edge_commit(Lf, none);
verifyEqual(tc, X.v, 0 * one); verifyEqual(tc, X.lim{1}, 'F'); verifyTrue(tc, all(isnan(X.band)));
big = @(R) deal(1 - 2 * (numel(R) >= 3), 'speed');            % a band fails once 3 points pool
X = edge_commit(L, big);
verifyEqual(tc, X.v, [-1 -1 1 1]); verifyEqual(tc, X.lim{1}, 'B'); verifyEqual(tc, X.bfail(1:2), {'speed', 'speed'});
Lp = L; Lp.prot = [1 0 1 1];                                   % point 1 lies outside the run from the top
X = edge_commit(Lp, big);
verifyEqual(tc, X.v, [1 0 1 1]); verifyEqual(tc, X.lim{2}, 'P'); verifyTrue(tc, isnan(X.band(2)));
Lt = L; Lt.linkt(4) = -1; Lt.fa(3) = 0;
X = edge_commit(Lt, none);
verifyEqual(tc, X.v, [1 1 0 -1]); verifyEqual(tc, X.lim(3:4), {'A', 'T'});
% FA of the claim (pooled over its Eb/N0) decides; the point's own only must not fail
Lc = L; Lc.fa = [1 1 0 1]; Lc.fa_pt = [0 -1 0 1];
X = edge_commit(Lc, none);
verifyEqual(tc, [X.v; X.fa], [1 -1 0 1; 1 -1 0 1]); verifyEqual(tc, X.lim(2:3), {'A', 'A'});
end

function test_edge_rec_rate(tc)
% REC and PROT per onset (held_verdict.m, as edge_map.m calls it: held onsets and onsets
% per flight). With 72 flights of 2 onsets the value is the share of held onsets and its
% interval brackets it; at a true 0.90 the rate rule commits at most 3% of 5000
% replicates at each correlation of a flight's two onsets (0, 0.5, 1); at a true
% 0.97 with independent onsets at least 85% of 500; the flight-level reading printed
% beside is edge_verdict.m's per-flight outcome bit for bit. edge_map.m reads every held
% recovery through held_verdict with TGT.held_flight false, and TGT0's true.
n = 72; ep = 2 * ones(1, n); B = 400;
rs = RandStream('mt19937ar', 'Seed', 72);
h = held_pairs(rs, n, 0.9, 0.5);
V = held_verdict(h, ep, 1:n, 0.9, false, B);
verifyEqual(tc, V.value, sum(h) / sum(ep), 'AbsTol', 1e-12);
verifyLessThanOrEqual(tc, V.lo, V.value); verifyGreaterThanOrEqual(tc, V.hi, V.value);
verifyTrue(tc, isnan(V.k));
Vf = held_verdict(h, ep, 1:n, 0.9, true, B);
verifyEqual(tc, Vf, edge_verdict(h, ep, 1:n, 0.9, 'ge', true, B));
verifyEqual(tc, [Vf.value, Vf.k], [V.value, sum(h == 2)], 'AbsTol', 1e-12);
rho = [0 0.5 1]; cr = zeros(size(rho));
for j = 1:numel(rho)
    for r = 1:5000
        cr(j) = cr(j) + (held_verdict(held_pairs(rs, n, 0.9, rho(j)), ep, 1:n, 0.9, false, B).verdict == 1);
    end
end
verifyLessThanOrEqual(tc, cr / 5000, 0.03 * [1 1 1]);
pw = 0;
for r = 1:500
    pw = pw + (held_verdict(held_pairs(rs, n, 0.97, 0), ep, 1:n, 0.9, false, B).verdict == 1);
end
verifyGreaterThanOrEqual(tc, pw / 500, 0.85);
src = src_of('edge_map');
verifyNotEmpty(tc, strfind(src, '''link'', link_target(p0.n_rx), ''linkt_floor'', 0.014, ...'));
verifyNotEmpty(tc, strfind(src, '''held_flight'', false);'));
verifyNotEmpty(tc, strfind(src, 'TGT0 = TGT; TGT0.link = 0.014; TGT0.held_flight = true;'));
verifyEqual(tc, numel(strfind(src, 'held_verdict(')), 7);
verifyEmpty(tc, strfind(src, '''ge'', true'));
verifyNotEmpty(tc, strfind(src, 'P.prot = held_verdict(F.held_k(:, v), F.ep_n(:, v), F.geo, TGT.prot, hf, B);'));
verifyNotEmpty(tc, strfind(src, 'about 1-2.5%% for a per-onset rate at a true 0.90, depending on the within-flight'));
verifyEmpty(tc, strfind(src, 'whatever the correlation'));
verifyNotEmpty(tc, strfind(src, 'X10.rec(i, s).verdict, FAV], ''DSRF'');'));
verifyNotEmpty(tc, strfind(src, 'PT.sysl_pre(i, s) = all_of([PT.sys_pre(i, s), CL.link_pre(s).verdict], ''SL'');'));
verifyNotEmpty(tc, strfind(src, '''counts_sysl_pre'', [cnt_of(VD.sysl_pre, isg); cnt_of(VD.sysl_pre, ~isg)]'));
verifyNotEmpty(tc, strfind(src_of('measure_all_kpis'), 'cnt(en.commit_pre_combined(k, :))'));
end

function h = held_pairs(rs, n, p, rho)
% Held onsets of n flights with two onsets each, both held with probability p; with
% probability rho the second repeats the first (within-flight correlation rho).
a = rand(rs, 1, n) < p; b = rand(rs, 1, n) < p; c = rand(rs, 1, n) < rho;
b(c) = a(c);
h = double(a) + double(b);
end

function test_edge_link_gate(tc)
% LINK of edge_map.m at 5.7% on 172 clean flights of 20 frames: 2% loss (69 flights with one
% lost frame) commits, 9% (155 flights with two) is NOT COMMITTED, 5% held by 9 flights (19
% lost frames each) is UNDETERMINED. The verdict at 1.4% printed beside reads the same
% interval: 2% is NOT COMMITTED there. The targets and the lines beside in edge_map.m.
n = 172; den = 20 * ones(1, n);
lk = @(num, t) edge_verdict(num, den, 1:n, t, 'le', false);
a = double((1:n) <= 69); b = 2 * double((1:n) <= 155); c = 19 * double((1:n) <= 9);
A = lk(a, 0.057); Bv = lk(b, 0.057); Cv = lk(c, 0.057);
verifyEqual(tc, [A.verdict, Bv.verdict, Cv.verdict], [1 -1 0]);
verifyEqual(tc, [A.value, Bv.value, Cv.value], [69 310 171] / 3440, 'AbsTol', 1e-12);
A0 = lk(a, 0.014);
verifyEqual(tc, A0.verdict, -1);
verifyEqual(tc, [A0.lo, A0.hi], [A.lo, A.hi]);
verifyEqual(tc, lk(zeros(1, n), 0.014).verdict, 1);
src = src_of('edge_map');
verifyNotEmpty(tc, strfind(src, 'CL.link(s) = edge_verdict(F.link_k, F.link_n, F.geo, TGT.link, ''le'', false, B);'));
verifyNotEmpty(tc, strfind(src, 'CL.link_pre(s) = edge_verdict(F.link_k, F.link_n, F.geo, TGT0.link, ''le'', false, B);'));
verifyNotEmpty(tc, strfind(src, 'CB.link_pre(b) = edge_verdict(F.link_k, F.link_n, F.geo, TGT0.link, ''le'', false, B);'));
verifyNotEmpty(tc, strfind(src, 'lk0 = edge_verdict(Fb.link_k, Fb.link_n, Fb.geo, TGT0.link, ''le'', false, B);'));
verifyNotEmpty(tc, strfind(src, 'LINK_J = 0.10;'));
verifyNotEmpty(tc, strfind(src, 'up to 1e-3 packet error loss rate (3GPP TR 36.777, Table 5.1-1)'));
verifyNotEmpty(tc, strfind(src, '''link_verdict_pre'', [CL.link_pre.verdict]'));
verifyNotEmpty(tc, strfind(src_of('measure_all_kpis'), 'lt = en.link_target;'));
end

function test_edge_link_target_by_antennas(tc)
% LINK target of edge_map.m by the profile's receive antennas (link_target.m): 3 -> 5.7%
% (profile 1, the value edge_map.m carried as a literal), 4 -> 5.39% (profile 3), others stop.
% Every printed LINK target reads TGT.link, so the text follows the value.
verifyEqual(tc, link_target(3), 0.057);
verifyEqual(tc, link_target(4), 0.0539);
verifyEqual(tc, sprintf('%g', 100 * link_target(3)), '5.7');
verifyEqual(tc, sprintf('%g', 100 * link_target(4)), '5.39');
for n = [1 2 5 8]
    verifyError(tc, @() link_target(n), 'link_target:noValue');
end
src = src_of('edge_map'); kp = src_of('measure_all_kpis');
verifyNotEmpty(tc, strfind(src, '''fa'', 0.05, ''link'', link_target(p0.n_rx), ''linkt_floor'', 0.014, ...'));
verifyNotEmpty(tc, strfind(src, 'TGT0 = TGT; TGT0.link = 0.014;'));
verifyEmpty(tc, [strfind(src, '0.057'), strfind(src, '0.0539'), strfind(kp, '0.057'), strfind(kp, '0.0539')]);
verifyNotEmpty(tc, strfind(src, '100 * [TGT.det TGT.surv TGT.rec TGT.linkt_floor TGT.fa TGT.link], N_MIN, ebno_thr);'));
verifyNotEmpty(tc, strfind(src, '''marginal (D99, descriptive, point estimate). %s.''], 100 * TGT.link, 100 * TGT0.link, 100 * LINK_J, C2REF);'));
verifyNotEmpty(tc, strfind(src, 'strjoin(compose(''%g'', PP.ebno), ''/''), 100 * TGT.link, ...'));
verifyNotEmpty(tc, strfind(src, '''link_target'', TGT.link,'));
verifyNotEmpty(tc, strfind(kp, 'lt = en.link_target;'));
verifyNotEmpty(tc, strfind(kp, 'LINK <= %g%% %s'', ...'));
end

function test_edge_linkt_unchanged(tc)
% LINK_T's target and verdict do not move with LINK: edge_map.m's pol_layers is run beside
% its text before the change on synthetic flights where the 1.4% floor binds and where twice
% the clean link does. Under TGT0 (the definitions printed beside) every output equals the
% earlier one, REC and PROT per flight included; under TGT only REC and PROT change.
old = {'function P = pol_layers_old(F, v, sk, TGT, B)', 's = F.(sk); h = F.harm;', ...
    'P.rec = edge_verdict(F.held_k(s, v), F.ep_n(s, v), F.geo(s), TGT.rec, ''ge'', true, B);', ...
    'P.prot = edge_verdict(F.held_k(:, v), F.ep_n(:, v), F.geo, TGT.prot, ''ge'', true, B);', ...
    'P.rec_h = edge_verdict(F.held_k(s & h, v), F.ep_n(s & h, v), F.geo(s & h), TGT.rec, ''ge'', true, B);', ...
    'P.prot_h = edge_verdict(F.held_k(h, v), F.ep_n(h, v), F.geo(h), TGT.prot, ''ge'', true, B);', ...
    'P.tgt = max(2 * sum(F.cl_k, ''omitnan'') / max(sum(F.cl_n, ''omitnan''), 1), TGT.link);', ...
    'P.linkt = edge_verdict(F.lt_k(:, v), F.lt_n(:, v), F.geo, P.tgt, ''le'', false, B);', 'end'};
src = src_of('edge_map');
i0 = strfind(src, 'function P = pol_layers(');
verifyNumElements(tc, i0, 1);
i1 = regexp(src(i0:end), '\r?\nend\r?\n', 'end', 'once');
new = strrep(src(i0:i0 + i1 - 1), 'function P = pol_layers(', 'function P = pol_layers_new(');
d = fullfile(tc.TestData.tmp, 'linkt_unchanged'); mkdir(d);
fid = fopen(fullfile(d, 'pol_layers_old.m'), 'w'); fprintf(fid, '%s\n', old{:}); fclose(fid);
fid = fopen(fullfile(d, 'pol_layers_new.m'), 'w'); fwrite(fid, new); fclose(fid);
addpath(d); back = onCleanup(@() rmpath(d));
rs = RandStream('mt19937ar', 'Seed', 14);
nF = 80; held = double(rand(rs, nF, 2) < 0.85) + double(rand(rs, nF, 2) < 0.85);
To = struct('rec', 0.9, 'prot', 0.9, 'link', 0.014);
Tn = struct('rec', 0.9, 'prot', 0.9, 'link', 0.057, 'linkt_floor', 0.014, 'held_flight', false);
Tp = Tn; Tp.link = 0.014; Tp.held_flight = true;
for cl = [0 3]                                         % clean frames lost per flight: the floor binds, then 2x clean
    F = struct('surv', (1:nF)' <= 60, 'harm', mod((1:nF)', 3) == 0, 'held_k', held, 'ep_n', 2 * ones(nF, 2), ...
        'geo', (1:nF)', 'cl_k', cl * double(mod((1:nF)', 2) == 0), 'cl_n', 20 * ones(nF, 1), ...
        'lt_k', floor(4 * rand(rs, nF, 2)), 'lt_n', 40 * ones(nF, 2));
    Po = pol_layers_old(F, 2, 'surv', To, 400);
    Pn = pol_layers_new(F, 2, 'surv', Tn, 400);
    Pp = pol_layers_new(F, 2, 'surv', Tp, 400);
    verifyEqual(tc, Pp, Po);
    verifyEqual(tc, {Pn.tgt, Pn.linkt}, {Po.tgt, Po.linkt});
    verifyEqual(tc, Pn.rec.value, Po.rec.value);
    verifyTrue(tc, isnan(Pn.rec.k) && ~isnan(Po.rec.k));
end
verifyEqual(tc, Po.tgt, 2 * 120 / 1600, 'AbsTol', 1e-12);
verifyNotEmpty(tc, strfind(src, 'tl = max(2 * sum(Fb.cl_k, ''omitnan'') / max(sum(Fb.cl_n, ''omitnan''), 1), TGT.linkt_floor);'));
verifyEmpty(tc, regexp(src, '1\), TGT\.link\);', 'once'));
end

%% ---------- features and state ----------
function test_features(tc)
n = 12;
M = struct('sinr', linspace(-5, 5, n), 'ber_est', logspace(-5, -1, n), 'snr_post', 1:n, 'rssi', zeros(1, n), ...
    'crc_fail', mod(1:n, 2), 'env_corr', zeros(1, n), 'iot', ones(1, n), 'coh', 0.5 * ones(1, n), ...
    'mmse_gain', 3 * ones(1, n), 'align', 0.2 * ones(1, n), 'branch_dip', 2 * ones(1, n), 'branch_gap', 25 * ones(1, n), ...
    'sinr_gap', 7 * ones(1, n));
[raw, names] = link_features(M, 10, 10);
verifyEqual(tc, numel(raw), numel(names));
verifyEqual(tc, raw(feature_index('branch_dip')), 2);
verifyEqual(tc, raw(feature_index('branch_gap')), 25);
verifyEqual(tc, raw(feature_index('sinr_gap')), 7);
verifyEqual(tc, raw(feature_index('log_ber')), log10(M.ber_est(10)), 'AbsTol', 1e-12);
verifyEqual(tc, raw(feature_index('plr')), mean(M.crc_fail(1:10)), 'AbsTol', 1e-12);
verifyEqual(tc, feature_index({'sinr', 'iot'}), [1 9]);
verifyEqual(tc, numel(names), 23);
verifyEqual(tc, raw(feature_index({'q_sfm', 'q_par', 'duty', 'edges', 'est_margin'})), zeros(1, 5));   % not measured: 0
M.q_sfm = 0.01 * ones(1, n); M.q_par = 0.7 * ones(1, n); M.duty = 0.4 * ones(1, n); M.edges = 3 * ones(1, n);
M.est_margin = 12 * ones(1, n);
raw = link_features(M, 10, 10);
verifyEqual(tc, raw(feature_index({'q_sfm', 'q_par', 'duty', 'edges', 'est_margin'})), [0.01 0.7 0.4 3 12]);
end

function test_ood_candidates(tc)
% Unknown-threat candidates (ood_score_set.m): a point at a class mean scores 0 on
% every Mahalanobis part, a far point scores lower, and the fused candidates are
% the lower standardized component.
rng(1);
M = struct('layers', {{'l1', 'l2'}}, 'candidates', {{'last', 'ensemble', 'raw', 'last_or_raw', 'last_or_if'}}, ...
    'score', 'last', 'mu', {{[0 5; 0 5], [0 3; 0 3]}}, 'P', {{eye(2), eye(2)}}, 'raw_mu', [0 4; 0 4; 0 4], ...
    'raw_P', eye(3), 'w', [0 0.5 0.5], 'z_mu', [0 0], 'z_sd', [1 1], ...
    'zs', struct('last', [-1 2], 'raw', [-2 4], 'iforest', [-0.5 0.1]));
M.forest = iforest(randn(500, 3), 'NumLearners', 50, 'NumObservationsPerLearner', 256);
Z = {[0 10; 0 10], [3 10; 3 10]}; Xf = [4 20; 4 20; 4 20];
S = ood_score_set(M, Z, Xf);
verifyEqual(tc, [S.last(1), S.raw(1)], [0 0]);
verifyLessThan(tc, [S.last(2), S.raw(2), S.ensemble(2)], [S.last(1), S.raw(1), S.ensemble(1)]);
verifyEqual(tc, S.last_or_raw, min((S.last + 1) / 2, (S.raw + 2) / 4), 'AbsTol', 1e-12);
verifyEqual(tc, S.last_or_if, min((S.last + 1) / 2, (S.iforest + 0.5) / 0.1), 'AbsTol', 1e-12);
T = ood_score_set(M, {[], Z{2}}, Xf, {'last'});           % the production path reads the last layer only
verifyEqual(tc, T.last, S.last);
end

function test_iforest_fast(tc)
% The packed isolation forest (iforest_pack.m, iforest_score.m) gives the scores of
% isanomaly: a constant predictor dropped at training, a missing value, one frame or many.
rng(2);
F = iforest([randn(600, 2), ones(600, 1), randn(600, 1)], 'NumLearners', 40, 'NumObservationsPerLearner', 256);
P = iforest_pack(F);
X = [3 * randn(4, 200), [NaN; 0; 1; 0]];
[~, a] = isanomaly(F, X');
verifyEqual(tc, iforest_score(P, X), a(:)', 'AbsTol', 1e-12);
[~, a1] = isanomaly(F, X(:, 7)');
verifyEqual(tc, iforest_score(P, X(:, 7)), a1, 'AbsTol', 1e-12);
M = struct('candidates', {{'last_or_if'}}, 'mu', {{zeros(2, 1)}}, 'P', {{eye(2)}}, ...
    'zs', struct('last', [0 1], 'iforest', [0 1]), 'forest', F);
Z = {randn(2, 201)};
S0 = ood_score_set(M, Z, X, {'last_or_if'});
M.forest_pack = P;
S1 = ood_score_set(M, Z, X, {'last_or_if'});
verifyEqual(tc, S1.last_or_if, S0.last_or_if, 'AbsTol', 1e-12);
end

function test_ood_latency_budget(tc)
% KPI 7 budget of the unknown-threat score (kpi7_admit.m): half of the 10 ms
% median and 20 ms p95 targets; the selection (ood_select.m) never picks a candidate
% over it, for the production pair nor for the nested estimate.
[ok, B] = kpi7_admit([1.2 4.9 5.1 3.0 85.8], [2.0 9.9 6.0 10.5 95.8]);
verifyEqual(tc, ok, [true true false false false]);
verifyEqual(tc, [B.det_median_ms B.det_p95_ms], [5 10]);
Mp = [0.70 0.90 0.75; 0.74 0.88 0.60; 0.68 0.91 0.80];   % threats x pairs; pair 2 best but over the budget
[b, nb] = ood_select(Mp, [true false true]);
verifyEqual(tc, b, 3);
verifyEqual(tc, nb, [1 3 1]);                         % chosen on the other threats, within the budget
[b, nb] = ood_select(Mp, true(1, 3));
verifyEqual(tc, b, 2); verifyEqual(tc, nb, [2 2 2]);
end

function test_state_size(tc)
nA = 36; NE = 3; nC = 11;
mem = policy_monitor('init', NE, nA);
PP = struct('actions', {policy_actions()}, 'classes', {repmat({'x'}, 1, nC)}, 'sps', 4, 'bps', 2, 'maha_thr', 0);
PP.classes = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
obs = struct('probs', repmat([1 zeros(1, nC - 1)], NE, 1), 'unknown', false(NE, 1), ...
    'feat', zeros(NE, numel(link_features('names'))));
obs.feat(:, feature_index('log_ber')) = -5;
[mem, M] = policy_monitor('update', mem, obs, PP, ones(1, NE));
st = policy_state(mem, ones(1, NE), M.confirmed, nA);
[nS, cont] = policy_state_size(nA, nC);
verifyEqual(tc, size(st), [nS NE]);
verifyEqual(tc, size(M.te), [NE numel(temporal_evidence('names', 0))]);
verifyTrue(tc, all(cont <= nS));
verifyFalse(tc, any(M.alarm));                       % clean class, low BER: no alarm
% the history of one episode never mixes with another's
obs.feat(2, feature_index('sinr')) = 7;
[mem, M] = policy_monitor('update', mem, obs, PP, ones(1, NE));
st = policy_state(mem, ones(1, NE), M.confirmed, nA);
nObs = nC + 14 + numel(temporal_evidence('names', 0)); isinr = nC + 5;
verifyEqual(tc, st(isinr, :), [0 7 0]);              % newest cycle
verifyEqual(tc, st(nObs + isinr, :), [0 0 0]);       % previous cycle
end

%% ---------- receiver measurements on the real link ----------
function test_slot_and_burst_measurements(tc)
% A tone is one spectral line with a constant envelope in the quiet slot (Shahriar et
% al., eq. 19); a counterfeit of our modulation is flat over its band and not constant;
% thermal noise is flat. WLAN packets fill part of a frame and their edges show inside
% it (busy share and energy edges, Cheema & Salous; Grimaldi et al.); on this flight
% every frame under Xu et al.'s random jammer (its first, 50%) shows edges; the clean link
% none.
p0 = base_params(); mdl = 'UAV_GCS_Threat_Link';
TH = {'none', 'tone_jamming', 'spoofing', 'benign_interference', 'noise_burst'};
F = struct();
for t = 1:numel(TH)
    p = p0; p.quiet_build = true; p.active_threat = TH{t}; p.seed = 11; p.benign_int_db = 12; p.spoof_sir_db = 16;
    p.cal_random = false;                       % the measurements against an exact floor (calibration: test_level_calibration)
    evalc('build_threat_model(p)');
    set_link_snr(mdl, 12 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
    link_seed(mdl, 11, 160);
    if strcmp(TH{t}, 'noise_burst'), set_param([mdl '/Gate'], 'Value', mat2str([20e-3 0 0.5 0.5])); end
    F.(TH{t}) = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(10 * p.frame_duration)), p, 20);
    close_system(mdl, 0);
end
md = @(t, f) median(F.(t).(f));
verifyGreaterThan(tc, md('none', 'q_sfm'), 0.7);
verifyLessThan(tc, md('tone_jamming', 'q_sfm'), 0.05);
verifyGreaterThan(tc, md('spoofing', 'q_sfm'), 2 * md('tone_jamming', 'q_sfm'));
verifyLessThan(tc, md('tone_jamming', 'q_par'), 2);
verifyGreaterThan(tc, md('spoofing', 'q_par'), md('tone_jamming', 'q_par') + 1.5);
verifyEqual(tc, [max(F.none.duty), max(F.none.edges)], [0 0]);
verifyEqual(tc, md('tone_jamming', 'duty'), 1);
B = F.benign_interference;
verifyTrue(tc, any(B.duty > 0 & B.duty < 1 & B.edges >= 1));
c = corrcoef(B.duty, B.act); verifyGreaterThan(tc, c(1, 2), 0.8);
verifyGreaterThanOrEqual(tc, min(F.noise_burst.edges), 1);
verifyGreaterThan(tc, md('none', 'est_margin'), 10);
end

function test_seeds_and_k(tc)
% Pool geometries never share a seed across the blocks in use (the second test 17,
% the reduced chain check 18 and 19); K-factors are reproducible per seed and stay
% inside the range.
blocks = [1 4 5 13 14 15 16 17 18 19]; S = [];
for b = blocks
    [s, r] = ndgrid(1:6, 1:99);
    S = [S; arrayfun(@(si, ri) pool_seed(1, si, b, ri), s(:), r(:))]; %#ok<AGROW>
end
verifyEqual(tc, numel(unique(S)), numel(S));
k1 = channel_k(12345, [-5 20]); k2 = channel_k(12345, [-5 20]);
verifyEqual(tc, k1, k2);
K = cell2mat(arrayfun(@(s) channel_k(s, [-5 20]), (1:500)', 'UniformOutput', false));
verifyTrue(tc, all(K(:) >= -5 & K(:) <= 20));
end

function test_surv3_run_ids(tc)
% The survivability-options experiment builds its geometries and reads their frames back
% with one run id per geometry, the pools' numbering in its seed block 13: the stage builds
% them with surv3_run_id.m, and its job (pool_job.m 'surv3') judges geometry r on the frames
% of run surv3_run_id(r) only (a pool_cell.m stand-in: odd geometries recoverable, frames of
% other run ids recoverable everywhere).
r = 1:99;
verifyEqual(tc, surv3_run_id(r), 100 * 13 + r);
txt = fileread(which('experiment_survivability_options'));
verifyNotEmpty(tc, strfind(txt, '''run'', surv3_run_id(1:N_GEOM)), ...'));
verifyNotEmpty(tc, strfind(txt, '''geo'', {geo}'));
d = fullfile(pwd, 'surv3_stub'); mkdir(d);
fid = fopen(fullfile(d, 'pool_cell.m'), 'w');
fprintf(fid, '%s\n', 'function P = pool_cell(~, ~, A, EB, geo, ~, ~)', ...
    'P = cell(numel(EB), numel(A), 1);', 'for s = 1:numel(EB)', '    for a = 1:numel(A)', ...
    '        run = [repelem(geo{s}.run, 3), 1:numel(geo{s}.run)];', ...
    '        ok = [repelem(mod(geo{s}.run, 2) == 1 & a > 1, 3), true(1, numel(geo{s}.run))];', ...
    '        P{s, a, 1} = struct(''run'', run, ''ber'', double(~ok), ''fer'', zeros(size(run)));', ...
    '    end', 'end', 'end');
fclose(fid);
addpath(d, '-begin'); clear pool_cell
cl = onCleanup(@() stub_off(d)); %#ok<NASGU>
verifyEqual(tc, which('pool_cell'), fullfile(d, 'pool_cell.m'));
N = 6; nS = 2; A = {'no_action', 'power_control'};
S = struct('cases', struct('threat', 'jamming', 'field', '', 'level', NaN), ...
    'VAR', struct('n_rx', 3, 'gcs', 0, 'loss', 0, 'ref', 1), 'jobs', [1 1], 'p0', struct('ant_aperture_m', 1.2, 'carrier_freq', 2.4e9), 'ACTIONS', {A}, ...
    'EBNO', [5 9], 'geo', {repmat({struct('seed', 1:N, 'speed', 50 * ones(1, N), 'run', surv3_run_id(1:N))}, 1, nS)}, ...
    'opt', [], 'nS', nS, 'N_GEOM', N, 'clean', {{struct('ber', [1e-3 1e-3], 'fer', [0 0])}}, ...
    'C', struct('ber_floor', 1e-5), 'RATIO', 2);
out = pool_job('surv3', S, 1);
odd = repmat(mod(1:N, 2) == 1, nS, 1);
verifyEqual(tc, out{1}, odd);
verifyEqual(tc, out{2}(odd), repmat({'power_control'}, nnz(odd), 1));
verifyTrue(tc, all(cellfun(@isempty, out{2}(~odd))));
end

function test_surv3_v2_job(tc)
% Under surv_v2 a survivability-options job (pool_job.m 'surv3', S.V2) judges every geometry
% exactly as without it (the same rec and best on the same frames, surv3_metrics.m and
% surv3_judge.m), keeps each geometry's BER, packet loss and slack, and from them judges the
% same job against another clean link (the system's). Odd geometries lose no frame.
d = fullfile(pwd, 'surv3_v2_stub'); mkdir(d);
fid = fopen(fullfile(d, 'pool_cell.m'), 'w');
fprintf(fid, '%s\n', 'function P = pool_cell(~, ~, A, EB, geo, ~, ~)', ...
    'P = cell(numel(EB), numel(A), 1);', 'for s = 1:numel(EB)', '    for a = 1:numel(A)', ...
    '        rs = RandStream(''mt19937ar'', ''Seed'', 100 * s + a);', ...
    '        run = repelem(geo{s}.run, 7); odd = mod(run, 2) == 1;', ...
    '        b = 0.05 * (1 + rand(rs, size(run))); b(odd) = 1e-3 * (1 + 0.5 * rand(rs, 1, nnz(odd)));', ...
    '        P{s, a, 1} = struct(''run'', run, ''ber'', b, ''fer'', double(rand(rs, size(run)) < 0.25 & ~odd));', ...
    '    end', 'end', 'end');
fclose(fid);
addpath(d, '-begin'); clear pool_cell
cl = onCleanup(@() stub_off(d)); %#ok<NASGU>
N = 6; nS = 3;
A = {'no_action', 'channel_switch', 'fec_interleave', 'power_control+fec_interleave'};
geo = repmat({struct('seed', 1:N, 'speed', 50 * ones(1, N), 'run', surv3_run_id(1:N))}, 1, nS);
own = struct('ber', [2e-3 5e-4 1e-5], 'fer', [0.6 0.1 0]);
sys = struct('ber', [4e-3 4e-3 4e-3], 'fer', [0.6 0.1 0]);
S1 = struct('cases', struct('threat', 'jamming', 'field', '', 'level', NaN), ...
    'VAR', struct('n_rx', 3, 'gcs', 0, 'loss', 0, 'ref', 1), 'jobs', [1 1], 'p0', struct('ant_aperture_m', 1.2, 'carrier_freq', 2.4e9), 'ACTIONS', {A}, ...
    'EBNO', [0 6 12], 'geo', {geo}, 'opt', [], 'nS', nS, 'N_GEOM', N, 'clean', {{own, sys}}, ...
    'C', struct('ber_floor', 1e-4), 'RATIO', 2);
S2 = S1; S2.V2 = true; S2.geo_sh = [];
o1 = pool_job('surv3', S1, 1);
o2 = pool_job('surv3', S2, 1);
verifyEqual(tc, numel(o1), 2); verifyEqual(tc, numel(o2), 3);
verifyEqual(tc, o2(1:2), o1);
odd = mod(1:N, 2) == 1;
verifyEqual(tc, o1{1}, [odd; false(2, N)]);                 % 1-1.5e-3 within 2x 2e-3, not within 2x 5e-4 or 1e-4
P = pool_cell(struct(), 'jamming', A, [0 6 12], geo, [], []);
M = o2{3};
verifyEqual(tc, size(M.ber), [nS N numel(A)]);
for s = 1:nS
    for a = 1:numel(A)
        Q = P{s, a, 1};
        for r = 1:N
            m = Q.run == surv3_run_id(r);
            verifyEqual(tc, M.ber(s, r, a), mean(Q.ber(m)));
            verifyEqual(tc, M.fer(s, r, a), mean(Q.fer(m)));
            verifyEqual(tc, M.slack(s, r, a), packet_share(A{a}, Q.fer(m)));
        end
    end
end
[Rs, Bs] = surv3_judge(M, sys, 2, 1e-4, A);                 % the system's link: 4e-3 at every Eb/N0
verifyEqual(tc, Rs, [odd; odd; odd]);
verifyEqual(tc, Bs(1, odd), o1{2}(1, odd));
end

function test_surv3_link_limited(tc)
% The survivability options' report under surv_v2 (surv3_report.m): an Eb/N0 is link-limited
% (L) for a clean link where 2x its packet loss + 1/20 >= 1, so the packet bound passes 100%;
% profile 1's clean links (160 frames per Eb/N0) give L at 0-9 dB with two antennas and at
% 0-3 dB with three. The like-for-like comparison takes the Eb/N0 where neither is L; the n-1
% column against the system's link is reported beside its own.
EB = 0:3:15; nS = 6; N = 8;
VAR = struct('name', {'2 antennas', '3 antennas', 'relay path'}, 'n_rx', {2, 3, 3}, 'gcs', {0, 0, 60}, ...
    'loss', {0, 0, 3}, 'ref', {1, 2, 2});
cases = [struct('threat', 'noise_burst+antenna_fault', 'field', '', 'level', NaN), ...
    struct('threat', 'tone_jamming', 'field', 'tone_jsr_db', 'level', 30)];
jobs = [kron((1:2)', ones(3, 1)), repmat((1:3)', 2, 1)];
pat = cell2mat(arrayfun(@(s) (1:N) <= s, (1:nS)', 'UniformOutput', false));   % s of 8 geometries at Eb/N0 s
rec = repmat({pat}, 1, 6); rec_sys = repmat({false(nS, N)}, 1, 6); rec_sys([2 3 5 6]) = rec([2 3 5 6]);
clean = {struct('ber', [0.18 0.087 0.037 0.024 3e-3 2e-4], 'fer', [158 150 107 76 31 11] / 160), ...
    struct('ber', [0.11 0.044 0.018 4.5e-3 2.2e-4 0], 'fer', [157 137 58 43 4 0] / 160)};
X = struct('cases', {cases}, 'VAR', {VAR}, 'EBNO', {EB}, 'jobs', {jobs}, 'rec', {rec}, 'rec_sys', {rec_sys}, ...
    'clean', {clean}, 'clean_sh', {{}}, 'nCombo', 1, 'N_GEOM', N, 'RUN_FRAMES', 20, 'RATIO', 2, 'RELAY_DEG', 60, ...
    'RELAY_LOSS_DB', 3, 'floor', 1e-4, 'SH', []);
[rep, T3, T3s, Lm, okS] = surv3_report(X);
verifyEqual(tc, Lm, logical([1 1 1 1 0 0; 1 1 0 0 0 0]));
verifyEqual(tc, okS, logical([0 0 0 0 1 1]));
X.clean_sh = {clean{2}, struct('ber', clean{2}.ber, 'fer', [157 137 58 43 4 76] / 160)};   % a shadowing reference L at 15 dB
[~, ~, ~, Lsh, okSh] = surv3_report(X);
verifyEqual(tc, Lsh, logical([1 1 1 1 0 0; 1 1 0 0 0 0; 1 1 0 0 0 0; 1 1 0 0 0 1]));
verifyEqual(tc, okSh, logical([0 0 0 0 1 0]));
verifyEqual(tc, squeeze(T3(1, 1, :))', 100 * (1:nS) / N);
verifyEqual(tc, squeeze(T3s(1, 1, :))', zeros(1, nS));
verifyEqual(tc, T3s(:, 2:3, :), T3(:, 2:3, :));
txt = strjoin(rep, newline);
verifyNotEmpty(tc, strfind(txt, 'Protocol surv_v2'));
verifyNotEmpty(tc, strfind(txt, '2 ant/3 ref'));
verifyNotEmpty(tc, strfind(txt, 'tone_jamming (most severe, 30)'));
verifyNotEmpty(tc, strfind(txt, 'Like for like, the Eb/N0 where no clean link is link-limited (12, 15 dB):'));
verifyNotEmpty(tc, strfind(txt, 'Clean BER, 3 antennas: 1.1e-01 4.4e-02 1.8e-02 4.5e-03 2.2e-04 <1e-4'));
verifyNotEmpty(tc, strfind(txt, 'Clean packet loss, 2 antennas: 0.988L 0.938L 0.669L 0.475L 0.194  0.069 '));   % a blank in place of L keeps the columns
verifyEmpty(tc, strfind(txt, 'Airframe-shadowing'));
row = @(db) rep{startsWith(rep, sprintf('  %2g dB  ', db))};
marks = @(db) cellfun(@(x) x(end) == 'L', strsplit(strtrim(extractAfter(row(db), 'dB')), ' / '));
verifyEqual(tc, marks(0), true(1, 4));
verifyEqual(tc, marks(9), [true false false false]);
verifyEqual(tc, marks(12), false(1, 4));
end

function test_surv3_levels(tc)
% Under surv_v2 the survivability options' single threats run at the last level of
% decision_config.m, each threat's most severe within its sources: 30 dB for the in-band
% emitters (the in-band cap, Liu et al.) and for the spoofer; profile 1 keeps the 'high' level.
C = decision_config(); p = base_params();
verifyEqual(tc, numel(C.sev_names), 5); verifyEqual(tc, C.sev_names{end}, 'very high');
for t = {'jamming', 'reactive_jamming', 'noise_burst', 'spoofing', 'sweeping_jammer', 'tone_jamming'}
    L = C.sev.(t{1}).levels;
    verifyEqual(tc, L(end), max(L), t{1});
    verifyEqual(tc, L(end), p.inband_cap_db, t{1});
end
src = fileread(which('experiment_survivability_options'));
verifyNotEmpty(tc, strfind(src, 'iHigh = C.nominal + 1;'));
verifyNotEmpty(tc, strfind(src, 'if SV.v2, iHigh = numel(C.sev_names); end'));
end

function test_surv3_shadow_flights(tc)
% The survivability options' airframe-shadowing flights under surv_v2 (surv3_shadow_flights.m)
% on the real flight draws: the kept candidate is the first of its own seed range whose
% roll-in, placed just before the first frame, hides an antenna in the run with two and with
% three antennas (hides_antenna.m); its speed lies at or above the level's speed floor; the
% run id is the geometry's.
p = base_params(); p.quiet_build = true; p.int_aoa_random = true; p.gcs_aoa_deg = 0;
eb = p.EbNo_dB(end); vr = [p.speed_kmh_min p.speed_kmh_max];
[g, SH] = surv3_shadow_flights(p, eb, 1, vr, [2 3], 20);
g = g{1};
verifyEqual(tc, g.seed, surv3_shadow_seed(1, SH.tried));
verifyEqual(tc, [g.run g.frames g.event], [surv3_run_id(1) 20 1]);
verifyGreaterThanOrEqual(tc, g.speed, SH.v_kmh(1)); verifyLessThanOrEqual(tc, g.speed, vr(2));
verifyEqual(tc, SH.v_kmh(1), max(vr(1), shadow_speed_floor(shadow_roll_band(p.shadow_db, p), p)));
geo = struct('ebno', eb, 'event_frame', 1, 'frames', 20);
for n = [2 3 4]
    q = p; q.n_rx = n; q.ant_spacing_wl = ant_spacing(q); q.active_threat = 'airframe_shadowing';
    d = flight_draws(g.seed, g.speed / 3.6 * q.carrier_freq / q.c_light, q, geo);
    verifyTrue(tc, any(d.hidden > 0), sprintf('%d antennas', n));
    verifyEqual(tc, d.onset_frame, 1);
    verifyLessThan(tc, d.roll_in(1), 0);                   % the roll-in starts before the first frame
end
q = p; q.active_threat = 'airframe_shadowing';
for j = 1:min(SH.tried - 1, 20)                             % the candidates before it fail for some antenna count
    [sd, v] = surv3_shadow_seed(1, j, SH.v_kmh);
    h = false(1, 3);
    for n = [2 3 4]
        q.n_rx = n; q.ant_spacing_wl = ant_spacing(q); h(n - 1) = hides_antenna(sd, v, q, geo);
    end
    verifyFalse(tc, all(h), sprintf('candidate %d', j));
end
end

function test_surv3_profile1_identity(tc)
% The whole survivability-options script (experiment_survivability_options.m, smoke) on a
% stand-in pool_cell.m and hides_antenna.m, once without profile.json (profile 1) and once
% with "surv_v2": true. Profile 1: the geometries of seed block 13, the 'high' level, each
% receiver against its own clean link, the saved variables and the text as before. surv_v2:
% the shadowing combination on its selected flights (rolling in before frame 1), the single
% threat at the most severe level, the system's reference beside the own, the L marks, the
% per-geometry values saved; outside the smoke it refuses to start without fec_rx.
d = surv3_stub_dir(); cl = onCleanup(@() surv3_stub_off(d)); %#ok<NASGU>
global SURV3_STUB_LOG SURV3_HIDE_LOG %#ok<GVMIS>
here = pwd; back = onCleanup(@() cd(here)); %#ok<NASGU>
w1 = fullfile(here, 'surv3_p1'); mkdir(w1); cd(w1); mkdir('results'); mkdir('data');
SURV3_STUB_LOG = {}; SURV3_HIDE_LOG = {};
evalc('surv3_script_run(true)');
F = load(fullfile('data', 'survivability_options.mat'));
nS = numel(F.EBNO); A = policy_actions();
verifyEqual(tc, sort(fieldnames(F)), sort({'cases'; 'VAR'; 'EBNO'; 'rec'; 'best'; 'jobs'; 'clean'; 'T3'; 'N_GEOM'; ...
    'RELAY_DEG'; 'RELAY_LOSS_DB'}));
verifyEqual(tc, {F.cases.threat}, {'jamming+path_loss', 'tone_jamming'});
verifyEqual(tc, F.cases(2).level, 23);
verifyEqual(tc, {F.VAR.name}, {'2 antennas', '3 antennas', 'relay path'});
L = [SURV3_STUB_LOG{:}];
verifyEqual(tc, numel(L), (2 + 2 * 3) * nS);
for x = L
    verifyEqual(tc, x.seed, arrayfun(@(r) pool_seed(1, x.s, 13, r), 1:2));
    verifyEqual(tc, x.run, surv3_run_id(1:2));
    verifyEmpty(tc, x.frames); verifyEmpty(tc, x.event);
end
verifyEqual(tc, sort([L(strcmp({L.threat}, 'none')).n_rx]), sort(repmat([2 3], 1, nS)));
verifyEqual(tc, unique([L(strcmp({L.threat}, 'tone_jamming')).tone]), 23);
verifyEqual(tc, sort([L(~strcmp({L.threat}, 'none')).gcs]), sort(repmat([0 0 60], 1, 2 * nS)));
verifyEmpty(tc, SURV3_HIDE_LOG);
verifyEqual(tc, fieldnames(F.clean{1}), {'ber'; 'fer'});
verifyEqual(tc, F.clean{1}.ber, [4e-3 * ones(1, nS - 1), 0], 'AbsTol', 1e-15);
verifyEqual(tc, F.clean{2}.fer, [1, zeros(1, nS - 1)]);
for j = 1:numel(F.rec)
    verifyEqual(tc, F.rec{j}, repmat([true false], nS, 1));
    verifyEqual(tc, F.best{j}(:, 1), repmat(A(2), nS, 1));
end
verifyEqual(tc, F.T3, 50 * ones(2, 3, nS));
txt = fileread(fullfile('results', 'survivability_options.txt'));
verifyNotEmpty(tc, strfind(txt, 'tone_jamming (high, 23)'));
verifyNotEmpty(tc, strfind(txt, 'Clean BER, 2 antennas: 4.0e-03 '));
verifyNotEmpty(tc, strfind(txt, '0.0e+00'));
verifyEmpty(tc, strfind(txt, 'surv_v2')); verifyEmpty(tc, strfind(txt, 'link-limited')); verifyEmpty(tc, strfind(txt, '<1e-4'));
cd(here);
w2 = fullfile(here, 'surv3_v2'); mkdir(w2); cd(w2); mkdir('results'); mkdir('data');
write_text('profile.json', '{"surv_v2":true}');
SURV3_STUB_LOG = {}; SURV3_HIDE_LOG = {};
evalc('surv3_script_run(true)');
F = load(fullfile('data', 'survivability_options.mat'));
for f = {'rec_sys', 'best_sys', 'met', 'T3s', 'Lm', 'okS', 'clean_sh', 'geo', 'geo_sh', 'SH', 'SV', 'iHigh', 'RUN_FRAMES', ...
        'RATIO', 'ACTIONS'}
    verifyTrue(tc, isfield(F, f{1}), f{1});
end
verifyTrue(tc, F.SV.v2); verifyEqual(tc, F.iHigh, 5);
verifyEqual(tc, {F.cases.threat}, {'jamming+path_loss', 'jamming+airframe_shadowing', 'tone_jamming'});
verifyEqual(tc, F.cases(3).level, 30);
L = [SURV3_STUB_LOG{:}];
verifyEqual(tc, numel(L), (4 + 3 * 3) * nS);
H = [SURV3_HIDE_LOG{:}];
verifyEqual(tc, unique([H.n_rx]), [2 3]);
verifyTrue(tc, all([H.event] == 1 & [H.frames] == 20)); verifyTrue(tc, all(strcmp({H.threat}, 'airframe_shadowing')));
for s = 1:nS
    c = surv3_shadow_seed(s, 1:30); k = find(mod(c, 3) == 0, 2);   % the stand-in hides an antenna on seeds divisible by 3
    verifyEqual(tc, F.geo_sh{s}.seed, c(k)); verifyEqual(tc, F.SH.tried(s), k(2));
    verifyGreaterThanOrEqual(tc, F.geo_sh{s}.speed, F.SH.v_kmh(1));
    sh = L([L.s] == s & strcmp({L.threat}, 'jamming+airframe_shadowing'));
    verifyEqual(tc, numel(sh), 3);
    for x = sh
        verifyEqual(tc, x.seed, c(k)); verifyEqual(tc, x.event, [1 1]); verifyEqual(tc, x.frames, [20 20]);
        verifyEqual(tc, x.run, surv3_run_id(1:2));
    end
    verifyEqual(tc, nnz([L.s] == s & strcmp({L.threat}, 'none') & cellfun(@isempty, {L.event})), 2);
    verifyEqual(tc, nnz([L.s] == s & strcmp({L.threat}, 'none') & ~cellfun(@isempty, {L.event})), 2);
end
for x = L(cellfun(@isempty, {L.event}))
    verifyEqual(tc, x.seed, arrayfun(@(r) pool_seed(1, x.s, 13, r), 1:2));
end
verifyEqual(tc, unique([L(strcmp({L.threat}, 'tone_jamming')).tone]), 30);
verifyEqual(tc, F.Lm, [true(4, 1), false(4, nS - 1)]);
verifyEqual(tc, F.okS, [false, true(1, nS - 1)]);
verifyEqual(tc, size(F.clean{1}.ber_geo), [nS 2]); verifyEqual(tc, numel(F.clean_sh), 2);
verifyEqual(tc, F.clean_sh{1}.ber, 4 * F.clean{1}.ber, 'AbsTol', 1e-15);
for j = 1:numel(F.rec)
    k = F.jobs(j, 2);
    verifyEqual(tc, F.rec{j}, repmat([true false], nS, 1));
    verifyEqual(tc, size(F.met{j}.ber), [nS 2 numel(A)]);
    verifyEqual(tc, F.met{j}.ber(1, 1, 1), 0.2, 'AbsTol', 1e-15);   % a mean over the flight's frames
    if contains(F.cases(F.jobs(j, 1)).threat, 'airframe_shadowing')   % against the clean link of its own flights
        verifyEqual(tc, surv3_judge(F.met{j}, F.clean_sh{F.VAR(k).ref}, 2, 1e-4, F.ACTIONS), F.rec{j});
        verifyEqual(tc, surv3_judge(F.met{j}, F.clean{F.VAR(k).ref}, 2, 1e-4, F.ACTIONS), [false(nS - 1, 2); true false]);
    else
        verifyEqual(tc, surv3_judge(F.met{j}, F.clean{F.VAR(k).ref}, 2, 1e-4, F.ACTIONS), F.rec{j});
    end
    if k == 1                                            % 0.75 x 4e-3 within 2x of 4e-3, not of 1e-3 (x4 on the shadowing flights)
        verifyEqual(tc, F.rec_sys{j}, [false(nS - 1, 2); true false]);
    else
        verifyEqual(tc, F.rec_sys{j}, F.rec{j});
    end
end
txt = fileread(fullfile('results', 'survivability_options.txt'));
verifyNotEmpty(tc, strfind(txt, 'Protocol surv_v2'));
verifyNotEmpty(tc, strfind(txt, 'tone_jamming (most severe, 30)'));
verifyNotEmpty(tc, strfind(txt, '2 ant/3 ref'));
verifyNotEmpty(tc, strfind(txt, 'Airframe-shadowing combinations:'));
verifyNotEmpty(tc, strfind(txt, 'Like for like, the Eb/N0 where no clean link is link-limited (3, 6, 9, 12, 15 dB):'));
verifyNotEmpty(tc, strfind(txt, 'Clean BER, 2 antennas, shadowing flights: 1.6e-02 '));
verifyNotEmpty(tc, strfind(txt, 'judged against the clean link of the same flights'));
verifyNotEmpty(tc, strfind(txt, 'Clean packet loss, 2 antennas: 1.000L 0.000 '));
verifyNotEmpty(tc, strfind(txt, '<1e-4'));
cd(here);
w3 = fullfile(here, 'surv3_v2_full'); mkdir(w3); cd(w3);
write_text('profile.json', '{"surv_v2":true}');
verifyError(tc, @() surv3_script_run(false), 'experiment_survivability_options:fec_rx');
cd(here);
end

function surv3_script_run(SMOKE) %#ok<INUSD>
% The survivability-options script in a workspace of its own, with run_stage's SMOKE.
experiment_survivability_options;
end

function d = surv3_stub_dir()
% Stand-ins for the survivability options, first on the path. pool_cell.m logs every call per
% Eb/N0 (global SURV3_STUB_LOG) and returns frames whose BER and loss follow
% surv3_stub_value.m: the clean link at 4e-3 with two antennas and 1e-3 with more, 0 at the
% last Eb/N0, every packet lost at the first; under any threat no_action at 0.2, the other
% configurations at 0.75x the clean BER on odd geometries and lost on even ones; on flights
% with an event (the shadowing flights) every BER x4, so only their own clean link passes them.
% hides_antenna.m logs its calls (global SURV3_HIDE_LOG) and hides an antenna on seeds
% divisible by 3.
d = fullfile(tempname); mkdir(d);
fid = fopen(fullfile(d, 'pool_cell.m'), 'w');
fprintf(fid, '%s\n', 'function [P, info] = pool_cell(p, threat, A, EB, geo, ~, opt)', 'global SURV3_STUB_LOG', ...
    'P = cell(numel(EB), numel(A), 1);', 'tone = NaN; if isfield(p, ''tone_jsr_db''), tone = p.tone_jsr_db; end', ...
    'for s = 1:numel(EB)', '    g = geo{s};', ...
    ['    SURV3_STUB_LOG{end+1} = struct(''threat'', threat, ''s'', s, ''n_rx'', p.n_rx, ''gcs'', p.gcs_aoa_deg, ' ...
    '''tone'', tone, ''seed'', g.seed, ''run'', g.run, ''speed'', g.speed, ''frames'', {gf(g, ''frames'')}, ' ...
    '''event'', {gf(g, ''event'')});'], ...
    '    for a = 1:numel(A)', '        run = repelem(g.run(:), opt.F_SUB);', ...
    '        [b, f] = surv3_stub_value(threat, p, A{a}, s, numel(EB), run, isfield(g, ''event''));', ...
    '        P{s, a, 1} = struct(''run'', run, ''ber'', b, ''fer'', f);', '    end', 'end', ...
    'info = struct(''n_unique'', numel(A), ''map'', 1:numel(A));', 'end', '', ...
    'function v = gf(g, f)', 'v = []; if isfield(g, f), v = g.(f); end', 'end');
fclose(fid);
fid = fopen(fullfile(d, 'surv3_stub_value.m'), 'w');
fprintf(fid, '%s\n', 'function [b, f] = surv3_stub_value(threat, p, a, s, nS, run, ev)', ...
    'n = numel(run); b = zeros(n, 1); f = zeros(n, 1);', 'w = 1e-3 * (1 + 3 * (p.n_rx < 3)) * (1 + 3 * ev);', ...
    'if s == nS, w = 0; end', 'if strcmp(threat, ''none'')', '    b(:) = w; if s == 1, f(:) = 1; end', '    return', ...
    'end', 'if strcmp(a, ''no_action''), b(:) = 0.2; f(:) = 1; return; end', 'odd = mod(run, 2) == 1;', ...
    'b(odd) = 0.75 * w; b(~odd) = 0.05; f(~odd) = 1;', 'end');
fclose(fid);
fid = fopen(fullfile(d, 'hides_antenna.m'), 'w');
fprintf(fid, '%s\n', 'function h = hides_antenna(seed, ~, p, geo)', 'global SURV3_HIDE_LOG', ...
    ['SURV3_HIDE_LOG{end+1} = struct(''seed'', seed, ''n_rx'', p.n_rx, ''event'', geo.event_frame, ' ...
    '''frames'', geo.frames, ''threat'', p.active_threat);'], 'h = mod(seed, 3) == 0;', 'end');
fclose(fid);
addpath(d, '-begin'); clear pool_cell surv3_stub_value hides_antenna
end

function surv3_stub_off(d)
% Removes the survivability options' stand-ins from the path and the disk.
rmpath(d); clear pool_cell surv3_stub_value hides_antenna
rmdir(d, 's');
end

function test_surv_options(tc)
% The survivability map's protocol switch (profile.json surv_v2, surv_options.m): no file, no
% field (profile 3's file before step 7a) or false run the one-flight map; true runs surv_v2
% with five flights per cell; any other value is refused.
f = [tempname '.json'];
one = struct('v2', false, 'NR', 1);
verifyEqual(tc, surv_options(f), one);
wr = @(t) write_text(f, t);
wr('{"profile":"profile 3: four antennas","n_rx":4}'); verifyEqual(tc, surv_options(f), one);
wr('{"n_rx":4,"surv_v2":false}'); verifyEqual(tc, surv_options(f), one);
wr('{"n_rx":4,"fec_rx":"d78","surv_v2":true}'); verifyEqual(tc, surv_options(f), struct('v2', true, 'NR', 5));
for bad = {'{"surv_v2":1}', '{"surv_v2":"true"}', '{"surv_v2":[true,false]}'}
    wr(bad{1}); verifyError(tc, @() surv_options(f), 'surv_options:value', bad{1});
end
delete(f);
end

function test_surv_flights_crn(tc)
% Common random numbers of the surv_v2 map (surv_flights.m, pool_job.m 'surv'): every cell of
% an entry flies the same NR flights, seeds 900000 + 1000 t + (1:NR), at every level and every
% Eb/N0; the one-flight map keeps its seed per level and Eb/N0 (900000 + 1000 t + 10 li + s,
% one run). The two families are disjoint. The entry's pattern (pset) reaches the job's params.
% surv_runs keeps each flight's BER, packet loss and slack.
g = surv_flights(3, 5, 72);
verifyEqual(tc, g.seed, 903001:903005); verifyEqual(tc, g.run, 1:5); verifyEqual(tc, g.speed, 72 * ones(1, 5));
verifyError(tc, @() surv_flights(1, 11, 72), 'surv_flights:nr');
verifyError(tc, @() surv_flights(1, 0, 72), 'surv_flights:nr');
[t, li, s] = ndgrid(1:20, 1:10, 1:9);
[t2, r] = ndgrid(1:20, 1:10);
verifyEmpty(tc, intersect(900000 + 1000*t(:) + 10*li(:) + s(:), 900000 + 1000*t2(:) + r(:)));
d = surv_stub_dir(); cl = onCleanup(@() stub_off(d)); %#ok<NASGU>
global SURV_STUB_LOG %#ok<GVMIS>
p = base_params(); p.jam_timing_random = false;           % as the map sets it
mp = struct('name', 'noise_burst random 0.775', 'level_field', 'jsr_db', 'levels', [4 16], 'aoa', NaN, ...
    'base', 'noise_burst', 'pset', struct('burst_duty', 0.775));
A = {'no_action', 'power_control'}; EB = [0 3 6];
S = struct('jobs', [1 1; 1 2], 'maps', mp, 'p0', p, 'RUN_FRAMES', 20, 'v_nom', 72, 'nS', 3, 'ACTIONS', {A}, ...
    'SNR_points', EB, 'opt', struct('F_SUB', 20, 'tw', 10, 'delay_bits', 20), 'NR', 5);
SURV_STUB_LOG = {};
o1 = pool_job('surv', S, 1); o2 = pool_job('surv', S, 2);
L = [SURV_STUB_LOG{:}];
verifyEqual(tc, numel(L), 6);
for k = 1:6
    verifyEqual(tc, L(k).seed, 901001:901005); verifyEqual(tc, L(k).run, 1:5);
    verifyEqual(tc, L(k).duty, 0.775); verifyFalse(tc, L(k).timing);
end
verifyEqual(tc, size(o1{1}), [2 3 5]);                                  % configurations x Eb/N0 x flights
verifyEqual(tc, size(o2{3}), [2 3 5]);
verifyEqual(tc, squeeze(o1{1}(1, 1, :))', 0.3 * ones(1, 5), 'AbsTol', 1e-15);   % the stand-in at duty 0.775: every flight hit
verifyEqual(tc, squeeze(o1{3}(1, 1, :))', ones(1, 5) / 20);             % one frame of a flight's 20
S.NR = []; S.maps.pset = struct();
SURV_STUB_LOG = {};
o = pool_job('surv', S, 2);
L = [SURV_STUB_LOG{:}];
verifyEqual(tc, [L.seed], 900000 + 1000 + 20 + (1:3));                  % profile 1's: per level and Eb/N0
verifyEqual(tc, [L.run], ones(1, 3));
verifyEqual(tc, [L.duty], p.burst_duty * ones(1, 3));
verifyEqual(tc, size(o{1}), [2 3]);
verifyEqual(tc, o{1}, [0.3 0.3 0.3; 0 0 0], 'AbsTol', 1e-15);             % duty 0.5: no_action hit, its run's mean
% surv_runs on a stand-in pool: two flights of four frames
Q = struct('run', [1 1 1 1 2 2 2 2]', 'ber', [0 0.1 0 0.1 0 0 0 0.4]', 'fer', [0 1 0 1 0 0 0 1]');
[rB, rF, rS] = surv_runs({Q, Q}, {'no_action', 'fec_interleave'}, 2);
verifyEqual(tc, squeeze(rB(1, 1, :))', [0.05 0.1], 'AbsTol', 1e-15);
verifyEqual(tc, squeeze(rF(2, 1, :))', [0.5 0.25]);
verifyEqual(tc, squeeze(rS(1, 1, :))', [0.25 0.25]);
verifyEqual(tc, squeeze(rS(2, 1, :))', [packet_share('fec_interleave', [0 1 0 1]) packet_share('fec_interleave', [0 0 0 1])]);
end

function test_surv_nb_entries(tc)
% The noise-burst entries of the surv_v2 map (surv_nb_entries.m): each geometry's noise_burst
% entry becomes Xu et al.'s random jammer at the most severe duty of their range (0.775) and
% Marti et al.'s J4 (0.2), in place; every other entry is kept with an empty pattern. With
% jam_timing_random off the model's gate takes the entry's duty (flight_draws.m).
p = base_params();
DL = dataset_levels();
tcfg = struct('name', {DL.name}, 'level_field', {DL.param}, 'levels', {DL.levels});
maps = struct('name', {}, 'level_field', {}, 'levels', {}, 'aoa', {}, 'base', {});
for t = 1:numel(tcfg)
    if ismember(tcfg(t).name, {'path_loss', 'antenna_fault', 'airframe_shadowing'}), ga = NaN; else, ga = p.geom_aoa_deg; end
    for g = ga
        e = tcfg(t); e.aoa = g; e.base = e.name;
        if ~isnan(g), e.name = sprintf('%s @ %g deg', e.base, g); end
        maps(end+1) = e; %#ok<AGROW>
    end
end
M = surv_nb_entries(maps, p);
verifyEqual(tc, numel(M), numel(maps) + 2);
nb = find(strcmp({M.base}, 'noise_burst'));
verifyEqual(tc, numel(nb), 4);
verifyEqual(tc, arrayfun(@(e) e.pset.burst_duty, M(nb)), [0.775 0.2 0.775 0.2]);
verifyEqual(tc, {M(nb).name}, {sprintf('noise_burst random 0.775 @ %g deg', p.geom_aoa_deg(1)), ...
    sprintf('noise_burst J4 0.2 @ %g deg', p.geom_aoa_deg(1)), sprintf('noise_burst random 0.775 @ %g deg', p.geom_aoa_deg(2)), ...
    sprintf('noise_burst J4 0.2 @ %g deg', p.geom_aoa_deg(2))});
verifyEqual(tc, numel(unique({M.name})), numel(M));
other = M(~strcmp({M.base}, 'noise_burst'));
verifyTrue(tc, all(arrayfun(@(e) isempty(fieldnames(e.pset)), other)));
verifyEqual(tc, rmfield(other, 'pset'), maps(~strcmp({maps.base}, 'noise_burst')));
L0 = maps(find(strcmp({maps.base}, 'noise_burst'), 1)).levels;
verifyEqual(tc, [M(nb(1)).levels; M(nb(2)).levels], [L0; L0]);
q = p; q.jam_timing_random = false;
for k = nb(1:2)
    q.burst_duty = M(k).pset.burst_duty;
    d = flight_draws(17, 100, q);
    verifyEqual(tc, d.jam(4), M(k).pset.burst_duty);
end
verifyLessThan(tc, M(nb(2)).pset.burst_duty, p.burst_duty_range(1));    % J4's one-symbol slots (build_threat_model.m)
q = p; q.burst_j4 = [0.6 0.5];
verifyError(tc, @() surv_nb_entries(maps, q), 'surv_nb_entries:j4');
end

function test_surv_grid_marks(tc)
% The surv_v2 map's cells (surv_grid.m): the status rule on the flights' means is the
% one-flight map's (build_map in map_survivability_boundary.m) on random cells; the marks L
% (an R cell where the clean link loses half of its packets or more), N (no_action passes)
% and saturated; the interval over the flights, its Clopper-Pearson floor at no event, the
% coded link's BER bound from its lost packets (one-sided 95% Clopper-Pearson x 0.5), and
% the committed verdict (the status at both ends of the intervals).
A = {'no_action', 'power_control', 'rate_reduce', 'power_control+fec_interleave'};
Z = struct('ok', 2, 'marg', 5, 'sat', 0.45, 'lim', 0.5, 'frames', 57, 'bits', 1032, 'B', 4000);
% the rule on random cells, against the one-flight map's
rs = RandStream('mt19937ar', 'Seed', 3);
nL = 6; nS = 4;
B = 10 .^ (-6 + 5 * rand(rs, nL, 4, nS)); Fe = rand(rs, nL, 4, nS) .^ 3; Sl = 0.05 * rand(rs, nL, 4, nS);
ref = max(10 .^ (-5 + 2 * rand(rs, 1, nS)), 1e-4); fc = rand(rs, 1, nS) .^ 2;
mp = struct('name', 'x', 'base', 'jamming', 'aoa', 11.4, 'levels', 1:nL);
for as = {A(2:4), A(2)}
    G = surv_grid({B}, {Fe}, {Sl}, {cat(4, B, B)}, {cat(4, Fe, Fe)}, mp, A, as{1}, ref, fc, Z);
    cols = find(ismember(A, as{1}));
    for li = 1:nL
        for s = 1:nS
            okc = B(li, cols, s) <= 2 * ref(s) & Fe(li, cols, s) <= 2 * fc(s) + Sl(li, cols, s);
            if any(okc)
                cand = cols(okc); [bb, k] = min(B(li, cand, s)); kc = cand(k); st = 1;
            else
                [bb, k] = min(B(li, cols, s)); kc = cols(k);
                if bb / ref(s) <= 5, st = 2; else, st = 3; end
            end
            verifyEqual(tc, G.status(li, s), st); verifyEqual(tc, G.best_action{li, s}, A{kc});
            verifyEqual(tc, G.ber_best(li, s), bb); verifyEqual(tc, G.ratio(li, s), bb / ref(s));
            if ~any(cols == 4), verifyTrue(tc, G.committed(li, s)); end % identical uncoded flights: no spread
        end
    end
    verifyEqual(tc, G.link_limited, G.status == 1 & fc >= 0.5);
    verifyEqual(tc, G.ber_attacked, squeeze(B(:, 1, :)));
end
% three levels, five flights, two Eb/N0 (the clean link loses 60% of its packets at the first)
ref = [1e-4 1e-4]; fc = [0.6 0];
Br = zeros(3, 4, 2, 5); Fr = Br; Sl = repmat([1 1 1 2] / 57, [3 1 2]); Sl(:, 4, :) = 1 / 28;
Br(2, 1, :, :) = 0.02; Fr(2, 1, :, :) = 1; Br(2, 3:4, :, :) = 0.01;   % level 2: no_action and the rest hit,
Br(2, 2, :, 1) = 6e-4;                                                % power_control on one flight of five
Br(3, :, :, :) = 0.47; Br(3, 1, :, :) = 0.5; Fr(3, :, :, :) = 1;        % level 3: saturated
mp = struct('name', 'x', 'base', 'jamming', 'aoa', 11.4, 'levels', [4 16 30]);
G = surv_grid({mean(Br, 4)}, {mean(Fr, 4)}, {Sl}, {Br}, {Fr}, mp, A, A(2:4), ref, fc, Z);
verifyEqual(tc, G.status, [1 1; 1 1; 3 3]);
verifyEqual(tc, G.link_limited, logical([1 0; 1 0; 0 0]));
verifyEqual(tc, G.no_action_ok, logical([1 1; 0 0; 0 0]));
verifyEqual(tc, G.saturated, logical([0 0; 0 0; 1 1]));
verifyEqual(tc, G.best_action(2, :), {'power_control', 'power_control'});
verifyEqual(tc, G.committed, logical([1 1; 0 0; 1 1]));                % mean 1.2e-4 within 2x, its interval not
verifyEqual(tc, G.status_hi(2, :), [2 2]);
verifyGreaterThan(tc, G.ber_hi(2, 2), 2e-4); verifyEqual(tc, G.ber_lo(2, 2), 0);
verifyEqual(tc, G.ber_hi(1, 2), 1 - 0.025 ^ (1 / (5 * 57 * 1032)), 'RelTol', 1e-12);   % no error in five flights
verifyEqual(tc, G.fer_hi(1, 2), 1 - 0.025 ^ (1 / (5 * 57)), 'RelTol', 1e-12);
verifyEqual(tc, G.ber_lo(3, 1), 0.47, 'AbsTol', 1e-15); verifyEqual(tc, G.ber_hi(3, 1), 0.47, 'AbsTol', 1e-15);
G = surv_grid({mean(Br, 4)}, {mean(Fr, 4)}, {Sl}, {Br}, {Fr}, mp, A, A(4), ref, fc, Z);
cp0 = 1 - 0.05 ^ (1 / (5 * 28));                                        % no lost packet in 5 x 28
verifyEqual(tc, G.ber_hi(1, 2), 0.5 * cp0, 'RelTol', 1e-9);           % the coded link: lost packets, not bits
verifyEqual(tc, G.fer_hi(1, 2), 1 - 0.025 ^ (1 / (5 * 28)), 'RelTol', 1e-12);
verifyEqual(tc, G.status(1, :), [1 1]); verifyEqual(tc, G.status_hi(1, :), [3 3]);
verifyFalse(tc, G.committed(1, 2));                                     % coded alone, 5 flights: not committed
verifyEqual(tc, G.ber_hi(2, 2), 0.5 * cp0, 'RelTol', 1e-9);           % errors (0.01), no lost packet: the floor
verifyEqual(tc, G.ber_hi(3, 2), 0.5);                                   % every packet lost
Fr(2, 4, 2, 1) = 2 / 28;                                                % two lost packets in one flight
G = surv_grid({mean(Br, 4)}, {mean(Fr, 4)}, {Sl}, {Br}, {Fr}, mp, A, A(4), ref, fc, Z);
verifyEqual(tc, G.ber_hi(2, 2), 0.5 * betaincinv(0.95, 3, 5 * 28 - 2), 'RelTol', 1e-12);
verifyEqual(tc, G.ber_lo(2, 2), 0.01, 'RelTol', 1e-12);
end

function test_surv_cell_label(tc)
% A cell of the surv_v2 map's text (surv_cell_label.m): status letter (L for a link-limited
% R), the configuration's letters, N in their place on R and L when no_action passes, none for a
% saturated X, ? when not committed.
verifyEqual(tc, surv_cell_label(1, 'SP', false, false, false, true), 'RSP');
verifyEqual(tc, surv_cell_label(1, 'SP', true, false, false, true), 'RN');
verifyEqual(tc, surv_cell_label(1, 'SP', true, true, false, false), 'LN?');
verifyEqual(tc, surv_cell_label(1, 'SP', false, true, false, true), 'LSP');
verifyEqual(tc, surv_cell_label(2, 'P', false, true, false, false), 'MP?');    % L marks R cells only
verifyEqual(tc, surv_cell_label(2, 'P', true, false, false, true), 'MP');       % so does N
verifyEqual(tc, surv_cell_label(3, 'E', false, false, true, true), 'Xnone');
verifyEqual(tc, surv_cell_label(3, 'E', false, false, false, true), 'XE');
verifyEqual(tc, surv_cell_label(0, '', false, false, false, true), '.');
end

function test_surv_gap_report(tc)
% The surv_v2 gap analysis (surv_gap_report.m): class 1 Map A X to Map B R or M, class 2
% Map A M to Map B R; no other change counts; a zero ratio reads "0 err"; L and ? marks.
ba = repmat({'power_control'}, 2, 3); bb = repmat({'rate_reduce'}, 2, 3);
GA = struct('threat', 'x', 'levels', [4 16], 'status', [3 3 2; 2 1 3], 'ratio', [100 50 3; 4 1 9], ...
    'best_action', {ba}, 'link_limited', false(2, 3), 'committed', true(2, 3));
GB = struct('threat', 'x', 'levels', [4 16], 'status', [1 2 1; 2 1 3], 'ratio', [0 4 1.5; 4 1 9], ...
    'best_action', {bb}, 'link_limited', logical([1 0 0; 0 0 0]), 'committed', logical([1 1 0; 1 1 1]));
[rep, M] = surv_gap_report(GA, GB, [0 3 6]);
verifyEqual(tc, M.g1, logical([1 1 0; 0 0 0]));
verifyEqual(tc, M.g2, logical([0 0 1; 0 0 0]));
txt = strjoin(rep, newline);
verifyNotEmpty(tc, strfind(txt, 'class 1 level=4, Eb/N0=0dB: Map A 100.00x (power_control) | Map B 0 err (rate_reduce) L'));
verifyNotEmpty(tc, strfind(txt, 'class 2 level=4, Eb/N0=6dB: Map A 3.00x (power_control) | Map B 1.50x (rate_reduce) ?'));
verifyNotEmpty(tc, strfind(txt, 'Total gap cells: 2 class 1, 1 class 2'));
end

function test_surv_map_profile1_identity(tc)
% The whole survivability map script (map_survivability_boundary.m, smoke) on a stand-in
% pool_cell.m, once without profile.json (profile 1) and once with "surv_v2": true.
% Profile 1: seeds per level and Eb/N0, one run each; the one-flight statuses; the saved
% variables, the header and the gap file as before (no marks, "%.2fx"). surv_v2: the same
% flights at every level and Eb/N0 of an entry, the noise-burst entries at duties 0.775 and
% 0.2, the means of the flights in the rule, the L, N and none marks, the committed verdict,
% the two gap classes and the per-flight values saved.
d = surv_stub_dir(); cl = onCleanup(@() stub_off(d)); %#ok<NASGU>
global SURV_STUB_LOG %#ok<GVMIS>
here = pwd; back = onCleanup(@() cd(here)); %#ok<NASGU>
w1 = fullfile(here, 'surv_p1'); mkdir(w1); cd(w1);
SURV_STUB_LOG = {};
evalc('surv_script_run(true)');
L = [SURV_STUB_LOG{:}]; L = L(~strcmp({L.threat}, 'none'));
[t, li, s] = ndgrid(1:3, 1:2, 1:6);
verifyEqual(tc, sort([L.seed]), sort(900000 + 1000*t(:)' + 10*li(:)' + s(:)'));
verifyEqual(tc, [L.run], ones(1, 36));
F = load(fullfile('data', 'survivability_boundary.mat'));
verifyEqual(tc, sort(fieldnames(F)), sort({'grid_data_A'; 'grid_data_B'; 'ber_clean'; 'ber_ref'; 'fer_clean'; 'BER_FLOOR'; ...
    'SNR_points'; 'RATIO_RECOVERABLE'; 'RATIO_MARGINAL'; 'MECH_A'; 'MECH_B'; 'ber_all'; 'fer_all'; 'slack_all'; ...
    'threat_cfg'; 'maps'; 'GEOM_AOA'; 'RUN_FRAMES'; 'ACTIONS'}));
verifyEqual(tc, sort(fieldnames(F.grid_data_A)), sort({'threat'; 'base'; 'aoa'; 'levels'; 'ber_best'; 'ratio'; 'status'; ...
    'ber_attacked'; 'best_action'}));
verifyEqual(tc, {F.maps.name}, {sprintf('jamming @ %g deg', F.GEOM_AOA(1)), sprintf('jamming @ %g deg', F.GEOM_AOA(2)), 'path_loss'});
for k = 1:2
    verifyEqual(tc, F.grid_data_A(k).status, [2 * ones(1, 6); 3 * ones(1, 6)]);
    verifyEqual(tc, F.grid_data_B(k).status, [2 * ones(1, 6); 3 * ones(1, 6)]);   % one flight: 3e-4, 3x
end
verifyEqual(tc, F.grid_data_A(3).status, [ones(1, 6); 3 * ones(1, 6)]);
verifyEqual(tc, F.grid_data_B(3).status, ones(2, 6));
verifyEqual(tc, F.fer_clean, [1 0 0 0 0 0]);
txt = fileread(fullfile('results', 'survivability_boundary_mapA.txt'));
verifyNotEmpty(tc, strfind(txt, 'Clean-link reference BER per Eb/N0 (measured, floor 1e-4 = resolution of a cell):'));
verifyEmpty(tc, strfind(txt, 'LINK-LIMITED'));
verifyEmpty(tc, strfind(txt, 'surv_v2'));
gap = fileread(fullfile('results', 'survivability_gap_analysis.txt'));
verifyNotEmpty(tc, strfind(gap, 'Total gap cells: 6'));
verifyNotEmpty(tc, strfind(gap, '| Map B 0.00x ('));
cd(here);
w2 = fullfile(here, 'surv_v2'); mkdir(w2); cd(w2);
write_text('profile.json', '{"surv_v2":true}');
SURV_STUB_LOG = {};
evalc('surv_script_run(true)');
L = [SURV_STUB_LOG{:}]; L = L(~strcmp({L.threat}, 'none'));
verifyEqual(tc, numel(L), 7 * 2 * 6);
k = arrayfun(@(x) (x.seed(1) - 900001) / 1000, L);
for e = 1:7
    verifyEqual(tc, nnz(k == e), 12, sprintf('entry %d', e));
    for x = L(k == e), verifyEqual(tc, x.seed, 900000 + 1000 * e + (1:2)); verifyEqual(tc, x.run, 1:2); end
end
nb = L(strcmp({L.threat}, 'noise_burst'));
verifyEqual(tc, sort(unique([nb.duty])), [0.2 0.775]);
verifyEqual(tc, nnz([nb.duty] == 0.775), 24);
verifyFalse(tc, any([L.timing]));
F = load(fullfile('data', 'survivability_boundary.mat'));
verifyEqual(tc, F.NR, 2); verifyTrue(tc, F.SV.v2);
nA = numel(F.ACTIONS);
verifyEqual(tc, size(F.ber_run{1}), [2 nA 6 2]);
verifyEqual(tc, F.ber_all{1}, mean(F.ber_run{1}, 4));
verifyEqual(tc, numel(F.maps), 7);
verifyEqual(tc, {F.maps([3 4]).name}, {sprintf('noise_burst random 0.775 @ %g deg', F.GEOM_AOA(1)), ...
    sprintf('noise_burst J4 0.2 @ %g deg', F.GEOM_AOA(1))});
A1 = F.grid_data_A(1); B1 = F.grid_data_B(1);
verifyEqual(tc, A1.status, [2 * ones(1, 6); 3 * ones(1, 6)]);
verifyTrue(tc, all(A1.committed(:)));
verifyEqual(tc, B1.status, [ones(1, 6); 3 * ones(1, 6)]);                % two flights: 1.5e-4 within 2x
verifyEqual(tc, B1.link_limited, logical([1 0 0 0 0 0; zeros(1, 6)]));
verifyEqual(tc, B1.committed, logical([zeros(1, 6); ones(1, 6)]));
verifyTrue(tc, all(B1.saturated(2, :)));
verifyEqual(tc, F.grid_data_B(3).status, 3 * ones(2, 6));               % random 0.775: every configuration hit
verifyEqual(tc, F.grid_data_B(4).status, ones(2, 6));                   % J4
P7 = F.grid_data_B(7);
verifyTrue(tc, all(P7.no_action_ok(1, :))); verifyEqual(tc, P7.link_limited(1, :), [true false(1, 5)]);
verifyTrue(tc, all(F.gap_cls(7).g1(2, :))); verifyTrue(tc, all(F.gap_cls(1).g2(1, :)));
txt = fileread(fullfile('results', 'survivability_boundary_mapB.txt'));
verifyNotEmpty(tc, strfind(txt, 'Protocol surv_v2'));
verifyNotEmpty(tc, strfind(txt, 'the decision layer''s reference floor; cell resolution'));
verifyNotEmpty(tc, strfind(txt, 'Xnone')); verifyNotEmpty(tc, regexp(txt, '\sLN\s', 'once'));
gap = fileread(fullfile('results', 'survivability_gap_analysis.txt'));
verifyNotEmpty(tc, strfind(gap, '| Map B 0 err ('));
verifyNotEmpty(tc, strfind(gap, 'Total gap cells: 6 class 1, 12 class 2'));
cd(here);
end

function surv_script_run(SMOKE) %#ok<INUSD>
% The survivability map script in a workspace of its own, with run_stage's SMOKE.
map_survivability_boundary;
end

function d = surv_stub_dir()
% A stand-in pool_cell.m for the survivability map, first on the path: per Eb/N0 it logs the
% flights and the duty it was given (global SURV_STUB_LOG) and returns frames whose BER and
% loss follow surv_stub_value.m: the clean link loses every packet at the first Eb/N0;
% jamming at 16 dB saturates every configuration; jamming at 4 dB leaves goodput-free
% configurations at 3e-4 and the others at 3e-4 on flight 1 only; path loss of 16 dB hits the
% goodput-free configurations; noise bursts above duty 0.5, and no_action under any threat
% but path loss, are hit.
d = fullfile(tempname); mkdir(d);
fid = fopen(fullfile(d, 'pool_cell.m'), 'w');
fprintf(fid, '%s\n', 'function [P, info] = pool_cell(p, threat, A, EB, geo, ~, opt)', 'global SURV_STUB_LOG', ...
    'P = cell(numel(EB), numel(A), 1);', 'for s = 1:numel(EB)', '    g = geo{s};', ...
    ['    SURV_STUB_LOG{end+1} = struct(''threat'', threat, ''duty'', p.burst_duty, ''timing'', ' ...
    'p.jam_timing_random, ''seed'', g.seed, ''run'', g.run);'], ...
    '    for a = 1:numel(A)', '        run = repelem(g.run(:), opt.F_SUB);', ...
    '        [b, f] = surv_stub_value(threat, p, A{a}, s, run);', ...
    '        P{s, a, 1} = struct(''run'', run, ''ber'', b, ''fer'', f);', '    end', 'end', ...
    'info = struct(''n_unique'', numel(A), ''map'', 1:numel(A));', 'end');
fclose(fid);
fid = fopen(fullfile(d, 'surv_stub_value.m'), 'w');
fprintf(fid, '%s\n', 'function [b, f] = surv_stub_value(threat, p, a, s, run)', ...
    'n = numel(run); b = zeros(n, 1); f = zeros(n, 1);', ...
    'gl = contains(a, ''rate_reduce'') || contains(a, ''fec_interleave'');', 'switch threat', ...
    '    case ''none''', '        if s == 1, f(:) = 1; end', '    case ''jamming''', ...
    '        if p.jsr_db == 16, b(:) = 0.48; f(:) = 1;', ...
    '        elseif strcmp(a, ''no_action''), b(:) = 0.02; f(:) = 1;', '        elseif ~gl, b(:) = 3e-4;', ...
    '        else, b(run == 1) = 3e-4;', '        end', '    case ''path_loss''', ...
    '        if p.path_loss_db == 16 && ~gl, b(:) = 0.01; f(:) = 1; end', '    case ''noise_burst''', ...
    '        if p.burst_duty > 0.5 || strcmp(a, ''no_action''), b(run == 1) = 0.3; f(run == 1) = 1; end', ...
    '        if p.burst_duty > 0.5, b(:) = 0.3; f(:) = 1; end', 'end', 'end');
fclose(fid);
addpath(d, '-begin'); clear pool_cell surv_stub_value
end

function stub_off(d)
% Removes a stand-in folder from the path and the disk.
rmpath(d); clear pool_cell
rmdir(d, 's');
end

function test_seed_streams_disjoint(tc)
% Every purpose of every flight seed draws from its own stream: the purpose offsets
% are distinct and below 64, and the flight seeds of every family are distinct and
% below 2^26.
P = {'channel', 'awgn', 'bits', 'threat', 'aoa', 'ds', 'k', 'yaw', 'corr', 'gcsaoa', 'gcs', 'jam', 'alt', 'speed', ...
    'body', 'wobble', 'cal', 'roll', 'idle', 'amb'};
off = zeros(1, numel(P));
for i = 1:numel(P)
    [~, n] = seed_stream(12345, P{i});
    off(i) = n - seed_base(12345);
end
verifyEqual(tc, numel(unique(off)), numel(P));
verifyTrue(tc, all(off >= 0 & off < 64));
[s, r, b] = ndgrid(1:6, 1:99, 1:19);                    % every pool block that keeps its own seed range
S = arrayfun(@(si, ri, bi) pool_seed(1, si, bi, ri), s(:), r(:), b(:));
[s, r] = ndgrid(1:6, 1:99);                             % the off-grid check flights (family 2, block 10)
S = [S; arrayfun(@(si, ri) pool_seed(2, si, 10, ri), s(:), r(:))];
[s, b] = ndgrid(1:6, [4 15]);                           % the 100th clean-link geometry
S = [S; arrayfun(@(si, bi) pool_seed(1, si, bi, 100), s(:), b(:))];
[s, r, b, f] = ndgrid(1:6, 1:100, [4 15], [3 5]);       % clean-link geometries 101-300 (families 3 and 5)
S = [S; arrayfun(@(si, ri, bi, fi) pool_seed(fi, si, bi, ri), s(:), r(:), b(:), f(:))];
[s, r, f] = ndgrid(1:6, 1:100, [7 8 9]);                % the fresh clean test set (block 15, P1R)
SF = arrayfun(@(si, ri, fi) pool_seed(fi, si, 15, ri), s(:), r(:), f(:));
verifyLessThan(tc, max(SF), 2000000);                   % pool seeds stay below 2 000 000 (shadow_pool_seed.m)
verifyEqual(tc, [min(SF) max(SF)], [1941501 1986600]);
S = [S; SF];
[s, r, f] = ndgrid(1:6, 1:100, [7 8 9]);                % the fresh set's smoke build (block 18)
SF = arrayfun(@(si, ri, fi) pool_seed(fi, si, 18, ri), s(:), r(:), f(:));
verifyLessThan(tc, max(SF), 2000000);
S = [S; SF];
[s, r, b] = ndgrid(1:6, 1:99, [5 7 14 16 18 19]);       % the bandwidth study (family 6)
S = [S; arrayfun(@(si, ri, bi) pool_seed(6, si, bi, ri), s(:), r(:), b(:))];
[t, li, s] = ndgrid(1:20, 1:10, 1:6);                   % survivability map: entries, levels (path loss 10), Eb/N0
S = [S; 900000 + 1000*t(:) + 10*li(:) + s(:); 700000 + (1:5)'];
[t, r] = ndgrid(1:20, 1:5);                             % the surv_v2 map: entries, flights (surv_flights.m)
S = [S; 900000 + 1000*t(:) + r(:)];
k = (1:99999)';
S = [S; 3000000 + k; 4000000 + k; 5000000 + k];         % dataset, unseen Eb/N0 and unseen severity runs
S = [S; 3500000 + k; 4500000 + k; 5500000 + k];         % the second test set and the second B4 and B4s readings
S = [S; 6500000 + k];                                   % the third test set (B3m)
S = [S; 6000000 + k];                                   % the fourth test set (B3q)
% the delay-line receiver's fresh flights (docs/rx_fix_rule3.md 2.1): above every pool seed,
% below the lowest dataset seed, and out of reach of every pool_seed family at Eb/N0 index 1-19
SR = 2400000 + (1:300)';
verifyGreaterThan(tc, min(SR), max(S(S < 3000000)));
verifyLessThan(tc, max(SR), min(S(S >= 3000000)));
[f, s, b] = ndgrid(1:100, 1:19, 1:19);
verifyFalse(tc, any(arrayfun(@(fi, si, bi) any(ismember(pool_seed(fi, si, bi, 1:100), SR)), f(:), s(:), b(:))));
S = [S; SR];
src = fileread(which('run_dataset_sweep'));              % every dataset stream of the sweep is listed above
s0 = cellfun(@(c) str2double(c{1}), regexp(src, 'SEED0\s*=\s*(\d+);', 'tokens'));
verifyEqual(tc, sort(s0), [3000000 3500000 6000000 6500000]);
verifyEqual(tc, numel(unique(S)), numel(S));
verifyLessThan(tc, max(S), 2^26);
N = seed_base(S) + off;
verifyEqual(tc, numel(unique(N(:))), numel(N));
verifyLessThan(tc, max(N(:)), 2^32);
% The candidates of the airframe-shadowing pool flights (shadow_pool_seed.m): a range of their
% own per (group, Eb/N0, seed block), every range above every seed above, the largest below
% 2^26 and its streams below 2^32 (a flight seed owns 64 streams, so distinct seeds never
% share one); B4's and B4s' candidates lie inside their block ranges (4 550 001-4 599 999,
% 5 550 001-5 599 999), above the blocks' own seeds
[g, s, b] = ndgrid(1:8, 1:8, [1 5 10 14 16 17 18 19]);
lo = arrayfun(@(gi, si, bi) shadow_pool_seed(gi, si, bi, 1), g(:), s(:), b(:));
hi = arrayfun(@(gi, si, bi) shadow_pool_seed(gi, si, bi, 99999), g(:), s(:), b(:));
[lo, o] = sort(lo); hi = hi(o);
verifyEqual(tc, hi - lo, 99998 * ones(size(lo)));
verifyTrue(tc, all(hi(1:end-1) < lo(2:end)));
verifyGreaterThan(tc, lo(1), max(S));
verifyLessThan(tc, hi(end), 2^26);
verifyLessThan(tc, seed_base(hi(end)) + 63, 2^32);
verifyError(tc, @() shadow_pool_seed(1, 1, 4, 1), ?MException);       % the clean pools' blocks hold none
verifyError(tc, @() shadow_pool_seed(1, 1, 17, 100000), ?MException);
% The candidates of the survivability options' shadowing flights under surv_v2
% (surv3_shadow_seed.m): a range of their own per Eb/N0, above the pools' candidates, the largest
% below 2^26 and its streams below 2^32
lo3 = arrayfun(@(si) surv3_shadow_seed(si, 1), 1:8); hi3 = arrayfun(@(si) surv3_shadow_seed(si, 99999), 1:8);
verifyEqual(tc, hi3 - lo3, 99998 * ones(1, 8));
verifyTrue(tc, all(hi3(1:end-1) < lo3(2:end)));
verifyGreaterThan(tc, lo3(1), hi(end));
verifyLessThan(tc, hi3(end), 2^26);
verifyLessThan(tc, seed_base(hi3(end)) + 63, 2^32);
verifyError(tc, @() surv3_shadow_seed(9, 1), ?MException);
verifyError(tc, @() surv3_shadow_seed(1, 100000), ?MException);
for f = {{'eval_unseen_snr', 'SEED_SHD  = SEED0 + 50000;'}, {'eval_unseen_severity', 'SEED_SHD = SEED0 + 50000;'}}
    src = fileread(which(f{1}{1}));
    verifyNotEmpty(tc, strfind(src, f{1}{2}), f{1}{1});
    verifyNotEmpty(tc, regexp(src, 'hiding_flight\(p, \w+(\(s\))?, SEED_SHD, jsh, 49999\)', 'once'), f{1}{1});
end
% the permutation streams of the shadowing groups' designs (build_policy_pools.m,
% build_check_pools.m) stay distinct from the designs' own and below every flight stream
[s, sp, gi, pt] = ndgrid(1:8, 1:5, 1:7, 1:2);
L = [7100000 + 100 * s(:) + 10 * (gi(:) + 1) + sp(:) + 5 * (pt(:) - 1); ...
    reshape(7100000 + 100 * (1:8)' + [1:5, 11:15], [], 1); reshape(7200000 + 100 * (1:8)' + (0:7), [], 1)];
verifyEqual(tc, numel(unique(L)), numel(L));
verifyLessThan(tc, max(L), seed_base(700001));
% Frame-draw seeds of the edge map's rollouts (edge_map.m: one base per set, the same at
% every signalling delay, + batch below 1000; the base sets 200 000 + 1000 x set, at
% most 99): disjoint ranges, all below the first flight stream
src = src_of('edge_map');
b = sort(cellfun(@(x) str2double(x{1}), regexp(src, 'policy_run_set\([^\n]*opt, (\d{5,6})', 'tokens')));
verifyEqual(tc, b, [40000 90000 95000 200000]);
verifyEmpty(tc, regexp(src, 'policy_run_set\([^\n]*\* d\)', 'once'));
hi = b + 1000 * [1 1 1 100];
verifyTrue(tc, all(hi(1:end-1) <= b(2:end)));
verifyLessThan(tc, hi(end), seed_base(700001));
% The second test split's single set (evaluate_policies.m single2, kpi7_union): an episode stream
% (Seed 2075, used nowhere else in the code) and a frame-draw base (50 000 + batch below 10 000)
% of its own, none of the other sets', all below the first flight stream
src = fileread(which('evaluate_policies'));
q = cellfun(@(x) str2double(x{1}), regexp(src, 'RandStream\(''mt19937ar'', ''Seed'', (\d+)\)', 'tokens'));
verifyEqual(tc, numel(unique(q)), numel(q));
verifyEqual(tc, sum(q == 2075), 1);
f = tc.TestData.tree;
f = f(~contains({f.folder}, [filesep 'tests']) & ~ismember({f.name}, {'evaluate_policies.m', 'adopt_reading.m'}));   % adopt_reading.m replays single2's draws (hop_off)
verifyEmpty(tc, {f(cellfun(@(t) ~isempty(regexp(t, '(Seed''|rng\()\s*,?\s*2075\>', 'once')), ...
    {f.text})).name}, 'Seed 2075');
b = cellfun(@(x) str2double(x{1}), regexp(src, 'policy_run_set\([^\n]*opt, (\d{5})', 'tokens'));
verifyEqual(tc, sum(b == 50000), 1);
verifyTrue(tc, all(abs(b(b ~= 50000) - 50000) >= 10000));
% the main sets' frame draws, 20000 + 1000 x set + batch: a stride above every set's batch count
% (guarded where the sets are built), so no two sets share a seed; the last set (at most 10) ends
% below every other 5-digit base
tk = regexp(src, 'opt, (\d{5}) \+ (\d+)\*si\);', 'tokens');
verifyNumElements(tc, tk, 1);
base = str2double(tk{1}{1}); stride = str2double(tk{1}{2});
nset = numel(regexp(src, 'sets\(end\+1\) = struct\(', 'match'));
verifyEqual(tc, stride, 1000);
verifyLessThanOrEqual(tc, nset, 10);
verifyNotEmpty(tc, strfind(src, 'assert(max(cellfun(@numel, {sets.spec})) < 1000, ''evaluate_policies:seeds'''));
verifyLessThan(tc, base + stride * (nset + 1), min(b(b ~= base & b ~= 50000 & b > base)));
bt = base + stride * (1:nset) + (1:stride - 1)';                % every set's batches, the guard keeps them below the stride
verifyEqual(tc, numel(unique(bt(:))), numel(bt));
verifyEmpty(tc, intersect(bt(:), [b(b ~= base), 50000 + (1:10000)]));
verifyLessThan(tc, 50000 + 10000, seed_base(700001));
% The fusion selection's resampling streams (select_fusion.m: the folds and the bootstrap over
% sub-runs, of validation and of the enlarged fit set) are each their own
src = fileread(which('select_fusion'));
q = [cellfun(@(x) str2double(x{1}), regexp(src, '''Seed'', (\d+)', 'tokens')), ...
    cellfun(@(x) str2double(x{1}), regexp(src, 'sb = (\d+)', 'tokens'))];
verifyEqual(tc, sort(q), [61 62 9101 9102]);
% The d91 measurement's resampling streams (docs/d91_fuse.md, sections 5 and 8: folds 9101,
% bootstraps 9102, 9103, 9111-9115 and 9151-9155, trees 9131-9135 and 9141-9145) are each their
% own, and every one lies below the lowest flight stream
m = [9101 9102 9103 9111:9115 9131:9135 9141:9145 9151:9155];
verifyEqual(tc, numel(unique(m)), numel(m));
% D110's streams (m_head.m, fuse_head.m): the heads' trees, 9400 + the mask of the folds left out
% for LBH and 9500 + it for LBH+CFAR, and the inner folds' bootstraps 9161-9165; R1's bootstrap
% of the unseen Eb/N0 gap (eval_unseen_snr.m, 4251): each its own and none of the d91 streams.
% B2F's re-check and B3a's refit (fuse_classes.m 'refit') fit their heads on the same per-mask streams
h = [9400:9431, 9500:9531, 9161:9165, 4251];
verifyEqual(tc, numel(unique([h, m])), numel([h, m]));
verifyEmpty(tc, intersect(h, q));
verifyEqual(tc, arrayfun(@(e) fuse_head('seed', 'LBH', find(bitget(e, 1:5))), 0:31), 9400:9431);
verifyEqual(tc, arrayfun(@(e) fuse_head('seed', 'LBH+CFAR', find(bitget(e, 1:5))), 0:31), 9500:9531);
verifyNotEmpty(tc, strfind(fileread(which('fuse_classes')), 'fuse_head(''seed'', ''LBH'', E)'));
src = fileread(fullfile(tc.TestData.root, 'code', 'dev', 'm_head.m'));
verifyEqual(tc, cellfun(@(x) str2double(x{1}), regexp(src, '''Seed'', (\d+)', 'tokens')), 9101);
verifyNotEmpty(tc, strfind(src, 'fusion_adopt(''boot'', fit.run, 1000, 9102)'));
verifyNotEmpty(tc, strfind(src, 'fusion_adopt(''boot'', fit.run(tr), 1000, 9160 + k)'));
verifyNotEmpty(tc, strfind(fileread(which('eval_unseen_snr')), 'boot_cluster([b.correct], [b.n], 1:numel(b), 2000, 4251, double(un))'));
% D111's streams (ood_k2_run.m: the fold models' trees 9700 + h, the validation bootstraps 9800 + h
% and the test bootstraps 9900 + h, h one of the 10 held-out threats): each its own, none of d91's or
% D110's. K2-1 (k2_1_screen.m, 9100 + h) was read before they were numbered; its h = 1..3 meet d91's
% 9101-9103, bootstrap indices against trees on other data
k2 = [9700 + (1:10), 9800 + (1:10), 9900 + (1:10)];
verifyEqual(tc, numel(unique([k2, h, m])), numel([k2, h, m]));
verifyEmpty(tc, intersect(k2, q));
src = fileread(fullfile(tc.TestData.root, 'code', 'detection', 'ood_k2_run.m'));
verifyEqual(tc, sort(cellfun(@(x) str2double(x{1}), regexp(src, '(\d{4}) \+ h\)', 'tokens'))), [9700 9800 9900]);
verifyNotEmpty(tc, strfind(fileread(fullfile(tc.TestData.root, 'code', 'detection', 'k2_1_screen.m')), 'NB, 9100 + h);'));
for x = {q, m, h, k2}
    verifyEmpty(tc, intersect(x{1}, N(:)));
    verifyLessThan(tc, max(x{1}), min(N(:)));
end
% Dev set C (dev_fec_burst.m): link seeds of its own, none of the earlier dev sets' (7001-7060,
% 7201-7260, 7301-7360, 7401-7415, 7601-7730) nor of the flights above, nor their streams
DC = (7801:7860)';
verifyEmpty(tc, intersect(DC, [7001:7060, 7201:7260, 7301:7360, 7401:7415, 7601:7730]'));
verifyEmpty(tc, intersect(DC, S));
verifyEmpty(tc, intersect(reshape(seed_base(DC) + off, [], 1), N(:)));
verifyNotEmpty(tc, strfind(fileread(fullfile(tc.TestData.root, 'code', 'dev', 'dev_fec_burst.m')), 'SEEDS = 7801:7860;'));
end

function test_draws_independent(tc)
% The draws of a flight are independent: our signal's K is uncorrelated with the
% heading rate and the other draws (the hover attitude and wobble and the airframe loss
% included), and no draw repeats on another seed (the AoA of geometry r+12 is not the K
% of geometry r).
p = base_params();
[r, s, b] = ndgrid(1:99, 1:6, [5 14 16 17]);            % pool geometries, consecutive seeds along r
[S, v] = arrayfun(@(bi, si, ri) pool_seed(1, si, bi, ri, [0 1]), b(:), s(:), r(:));
K = cell2mat(arrayfun(@(x) channel_k(x, [0 1]), S, 'UniformOutput', false));
A = cell2mat(arrayfun(@(x) interferer_aoa(x, [0 1], 3), S, 'UniformOutput', false));
wmax = min(rad2deg(9.81 * tand(p.roll_max_deg) / p.turn_v_floor), p.yaw_rate_max);
w = arrayfun(@(x) heading_rate(x, 1, p), S) / wmax;     % 1 Hz: below the speed floor
rho = arrayfun(@(x) rx_correlation(x, [0 1]), S);
G = arrayfun(@(x) gcs_aoa(x, [0 1]), S);
W = cell2mat(arrayfun(@(x) hover_attitude(x, 0, p), S, 'UniformOutput', false));
am = min([p.wobble_amp_deg * ones(size(W, 1), 1), p.wobble_pitch_lim_deg(2) - W(:, 2), W(:, 2) - p.wobble_pitch_lim_deg(1)], [], 2);
W = [(W(:, 1) - p.wobble_roll_deg(1)) / diff(p.wobble_roll_deg), (W(:, 2) - p.wobble_pitch_deg(1)) / diff(p.wobble_pitch_deg), ...
    (W(:, 3) ./ am + 1) / 2, (W(:, 4) - p.wobble_freq_hz(1)) / diff(p.wobble_freq_hz), W(:, 5) / (2*pi)];
bm = p.body_loss_db; cn = @(x) 0.5 * erfc(-(x - bm(1)) / (bm(2) * sqrt(2)));
B = (cn(cell2mat(arrayfun(@(x) body_loss(x, 3, bm), S, 'UniformOutput', false))) - cn(bm(3))) / (cn(bm(4)) - cn(bm(3)));
J = cell2mat(arrayfun(@(x) jam_timing(x, [0 1], [0 1], [0 0]), S, 'UniformOutput', false));
J(:, 2) = J(:, 2) ./ J(:, 1);
Kc = cell2mat(arrayfun(@(x) rand(seed_stream(x, 'cal'), 1, 3), S, 'UniformOutput', false));
Kc = [Kc, cell2mat(arrayfun(@(x) rand(seed_stream(x, 'roll'), 1, 3), S, 'UniformOutput', false))];   % the roll-in's draws
q = p; q.tdl_clip_ns = Inf;                             % no altitude: every channel on the omni fit
Z = cell2mat(arrayfun(@(x) delay_spread(x, NaN, 3, q), S, 'UniformOutput', false));
Z = 0.5 * erfc(-(log10(Z * 1e-9) - q.tdl_int_ds(1)) / sqrt(2 * q.tdl_int_ds(2)));
U = [K, A, (w + 1) / 2, rho, v, G, W, J, Z, B, Kc];     % the uniform behind every draw
c = corrcoef(K(:, 1), w);
verifyLessThan(tc, abs(c(1, 2)), 0.1);
C = corrcoef(U);
verifyLessThan(tc, max(abs(C(~eye(size(C))))), 0.1);
i = find(r(:) <= 87);
verifyTrue(tc, all(A(i + 12, 1) ~= K(i, 1)));
verifyGreaterThan(tc, min(diff(sort(U(:)))), 1e-12);
end

function test_lhs_nested(tc)
% The test (12) and second test (60) designs of build_policy_pools.m put 2 + 10
% flights in every sixth of the speed range and of the first interferer's direction, and
% 4 + 20 in every third of the altitude range and of the receive correlation at every
% Eb/N0, a design of 24 (the smaller second test) 4 and 8; every axis has one flight per
% stratum, the value inside it is the flight's own draw, and every value lies in its
% range. The edge-speed split flies exactly hover (the first 24) and 161 km/h; the
% check flights of build_check_pools.m are a design of 36 in a family of their own.
p = base_params();
vr = [p.speed_kmh_min p.speed_kmh_max]; ha = p.alt_range_m; kr = p.k_range_db; ar = p.int_aoa_range_deg; cr = p.corr_range;
six = @(x, rg) histcounts(x, linspace(rg(1), rg(2), 7));
thr = @(x, rg) histcounts(x, linspace(rg(1), rg(2), 4));
for s = 1:6
    g1 = pool_geometries(s, 14, 1:12, vr, p, 7100000 + 100*s + 3);
    g2 = pool_geometries(s, 17, 1:60, vr, p, 7100000 + 100*s + 5);
    gc = pool_geometries(s, 17, 61:84, vr, p, 7100000 + 100*s + 15);
    G = [g1, g2, gc];
    verifyEqual(tc, cell2mat(arrayfun(@(x) six(x.speed, vr), G', 'UniformOutput', false)), repmat([2; 10; 4], 1, 6));
    verifyEqual(tc, cell2mat(arrayfun(@(x) six(x.aoa1, ar), G', 'UniformOutput', false)), repmat([2; 10; 4], 1, 6));
    verifyEqual(tc, cell2mat(arrayfun(@(x) thr(x.alt, ha), G', 'UniformOutput', false)), repmat([4; 20; 8], 1, 3));
    verifyEqual(tc, cell2mat(arrayfun(@(x) thr(x.rho, cr), G', 'UniformOutput', false)), repmat([4; 20; 8], 1, 3));
    verifyEqual(tc, histcounts(g2.ksig, kr(1):5:kr(2)), 12 * ones(1, 5));    % 5-dB K bands
    for g = {g1, g2, gc}
        x = g{1}; n = numel(x.seed);
        verifyEqual(tc, sort(floor(n * (x.speed - vr(1)) / diff(vr))), 0:n-1);
        verifyEqual(tc, sort(floor(n * (x.alt - ha(1)) / diff(ha))), 0:n-1);
        verifyEqual(tc, sort(floor(n * (x.ksig - kr(1)) / diff(kr))), 0:n-1);
        verifyEqual(tc, sort(floor(n * (x.aoa1 - ar(1)) / diff(ar))), 0:n-1);
        verifyEqual(tc, sort(floor(n * (x.rho - cr(1)) / diff(cr))), 0:n-1);
        verifyTrue(tc, all(x.speed > vr(1) & x.speed < vr(2) & x.alt > ha(1) & x.alt < ha(2) ...
            & x.ksig > kr(1) & x.ksig < kr(2) & x.aoa1 > ar(1) & x.aoa1 < ar(2) & x.rho > cr(1) & x.rho < cr(2)));
        u = rand(seed_stream(x.seed(1), 'alt'));
        k = floor(n * (x.alt(1) - ha(1)) / diff(ha));
        verifyEqual(tc, x.alt(1), ha(1) + diff(ha) * (k + u) / n, 'AbsTol', 1e-9);
        u = rand(seed_stream(x.seed(1), 'aoa'));
        k = floor(n * (x.aoa1(1) - ar(1)) / diff(ar));
        verifyEqual(tc, x.aoa1(1), ar(1) + diff(ar) * (k + u) / n, 'AbsTol', 1e-9);
        d = flight_draws(x.seed(1), 100, p, struct('aoa1_deg', x.aoa1(1), 'rho', x.rho(1)));
        verifyEqual(tc, [d.aoa(1) d.rho], [x.aoa1(1) x.rho(1)]);
    end
end
verifyEqual(tc, pool_geometries(6, 17, 1:60, vr, p, 7100605), g2);              % reproducible
q = @(x) floor(numel(x.seed) * (x.alt - ha(1)) / diff(ha));
verifyNotEqual(tc, q(pool_geometries(1, 14, 1:12, vr, p, 7100103)), q(g1));    % own permutation per Eb/N0
verifyLessThan(tc, 7200000 + 100*6, seed_base(700001));                        % below every flight stream
gk = pool_geometries(1, 10, 1:36, vr, p, 7200100, 2);                          % check flights
verifyEqual(tc, gk.seed, arrayfun(@(r) pool_seed(2, 1, 10, r), 1:36));
verifyEqual(tc, [six(gk.speed, vr), thr(gk.alt, ha), six(gk.aoa1, ar), thr(gk.rho, cr)], [6 * ones(1, 6), 12 * ones(1, 3), ...
    6 * ones(1, 6), 12 * ones(1, 3)]);
p.alt_random = false; p.int_aoa_random = false; p.corr_random = false;
x = pool_geometries(1, 17, 1:12, vr, p, 7100105);
verifyTrue(tc, all(isnan([x.alt x.aoa1 x.rho])));
VOUT = [0 0; 161 161]; NHOVER = 24;
ge = pool_geometries(1, 16, 1:36, VOUT(1 + ((1:36)' > NHOVER), :), p);
verifyEqual(tc, ge.speed, [zeros(1, 24), 161 * ones(1, 12)]);
verifyTrue(tc, all(isnan([ge.alt ge.ksig ge.aoa1 ge.rho])));
txt = fileread(which('build_policy_pools'));
verifyNotEmpty(tc, regexp(txt, 'NHOVER = 24;', 'once'));
verifyNotEmpty(tc, regexp(fileread(which('pool_layout')), 'sp == iSpd && sev\(c\) ~= nominal', 'once'));   % hover at every level
end

function test_receiver_measurements(tc)
check_receiver_measurements(tc, 3);
end

function test_receiver_measurements_4_antennas(tc)
%% Profile 3's array: the same checks with four antennas.
check_receiver_measurements(tc, 4);
end

function check_receiver_measurements(tc, nrx)
p = base_params_n(nrx); p.quiet_build = true; p.active_threat = 'none'; p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false; p.gcs_tracked = false; p.seed = 11;
p.k_random = false; p.gcs_aoa_random = false; p.body_random = false;
p.tdl = false;                                       % the measurements on the flat channel (the delay line: test_delay_line)
p.cal_random = false;                                % against an exact floor (calibration: test_level_calibration)
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
snr = 12 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps);
set_link_snr(mdl, snr, p);
link_seed(mdl, 11, 160);
out = sim(mdl, 'StopTime', num2str(10 * p.frame_duration));
F = extract_closed_loop_frames(out, p, 20);
v = ~isnan(F.ber);
verifyEqual(tc, F.crc_fail(v), F.fer(v));            % CRC detects every errored frame here
txb = double(squeeze(out.get('tx_bits_out'))); txi = squeeze(out.get('Tx_IQ'));
txf = comm.RaisedCosineTransmitFilter('RolloffFactor', p.rolloff, 'FilterSpanInSymbols', p.filter_span, ...
    'OutputSamplesPerSymbol', p.sps);
L = frame_layout(p);
sd = reshape(pskmod(txb(:), 4, pi/4, 'gray', 'InputType', 'bit'), L.n_data, []);
sy = repmat(L.tmpl, 1, size(sd, 2)); sy(L.idx_data, :) = sd;    % quiet slot, training, data and pilots, guard
verifyLessThan(tc, max(abs(txf(sy(:)) - txi(:))), 1e-12);
verifyEqual(tc, F.ber(v), zeros(1, sum(v)));                    % the real receiver finds every frame at 12 dB
verifyLessThan(tc, max(abs(F.cfo_hz)), 2 * p.cfo_ppm * 1e-6 * p.carrier_freq + 1e3);
verifyEqual(tc, sum(~isnan(F.ber)), F.nf);                     % every frame complete: bits aligned per frame
verifyLessThan(tc, abs(median(F.q_iot)), 1.5);                 % nothing but thermal noise in the quiet slot
verifyLessThan(tc, mean(F.ber_est(v)), 1e-3);        % clean link at 12 dB
verifyLessThan(tc, max(F.branch_dip), 6);            % fading changes little within a frame, first frame included
sinr_clean = median(F.sinr(v));
% quiet-slot spatial coherence of the clean link: thermal noise alone, at the floor of
% matched-filtered white noise over the same slot at every Eb/N0; the flights' noise is
% the same at every Eb/N0, so any signal of ours in the slot would move it
EQ = [-3 0 6 12 18 24]; CS = 11:13;
coh0 = quiet_coh(mdl, p, EQ, CS);
verifyLessThan(tc, max(abs(coh0 - coh_floor(p))), 0.04);
verifyLessThan(tc, max(coh0) - min(coh0), 0.01);
% the flight's draws reach the blocks: first stream seed, and our signal's amplitude with
% the UAV antenna's gain toward the GCS at 120 m and 0.28 km
d = link_seed(mdl, 11, 160, struct('ebno', 15, 'alt_m', 120));
verifyEqual(tc, str2double(get_param([mdl '/Seed'], 'Value')), seed_base(11));
verifyEqual(tc, d.el_db, uav_dipole_db(asind(110 / (1000 * link_distance_km(15, p)))), 'AbsTol', 1e-12);
verifyEqual(tc, str2double(get_param([mdl '/GCS'], 'Value')), 10^(d.el_db / 20), 'RelTol', 1e-6);
close_system(mdl, 0);
% an open connector: one antenna stays tens of dB below the others in every frame
p.active_threat = 'antenna_fault'; p.fault_atten_db = 31;
evalc('build_threat_model(p)');
set_link_snr(mdl, snr, p);
link_seed(mdl, 11, 160);
F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(10 * p.frame_duration)), p, 20);
g = sort(F.gain_ant, 1);
verifyGreaterThan(tc, mean(g(2, :) - g(1, :) >= 15), 0.9);
verifySize(tc, F.bch, [9 * p.n_rx, F.nf]);                   % every antenna's channel record (branch_record.m)
verifyGreaterThan(tc, mean(all(isfinite(F.bch), 1)), 0.8);
verifyEqual(tc, F.bch(1:p.n_rx, :), F.gain_ant);
close_system(mdl, 0);
% an antenna hidden by the airframe stays far below the other over the frame: a turn of
% 20 deg with the GCS abeam (shadow_hidden.m)
p.active_threat = 'airframe_shadowing'; p.shadow_db = 20; p.roll_deg = 20;
evalc('build_threat_model(p)');
set_link_snr(mdl, snr, p);
link_seed(mdl, 11, 160);
F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(10 * p.frame_duration)), p, 20);
verifyGreaterThan(tc, median(F.branch_gap), 12);
verifyLessThan(tc, median(F.branch_dip), 10);         % no deep drop inside the frame, unlike a fault (> 10 dB)
verifyGreaterThan(tc, median(F.sinr_gap, 'omitnan'), 10);   % the other antenna, compared with the reference
verifyLessThan(tc, abs(median(F.sinr, 'omitnan') - sinr_clean), 3);   % the reference is the antenna the airframe does not hide
[~, hidden] = min(median(F.sinr_ant, 2, 'omitnan'));
verifyLessThan(tc, mean(F.ref == hidden), 0.1);      % the hidden antenna is not the reference
verifyEqual(tc, hidden, p.n_rx);                     % the GCS abeam: the aft end of the array
verifyEqual(tc, F.act, ones(1, F.nf));
close_system(mdl, 0);
% the attitude decides: the GCS ahead of the beam hides the aft end, behind it the front
% end; level flight hides none (no threat on the air)
for b = [40 -40]
    p.gcs_aoa_deg = b;
    evalc('build_threat_model(p)');
    set_link_snr(mdl, snr, p);
    link_seed(mdl, 11, 160);
    F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(4 * p.frame_duration)), p, 20);
    [~, hidden] = min(median(F.sinr_ant, 2, 'omitnan'));
    verifyEqual(tc, hidden, ternary_(b > 0, p.n_rx, 1));
    close_system(mdl, 0);
end
p.gcs_aoa_deg = 0; p.roll_deg = 0;
evalc('build_threat_model(p)');
set_link_snr(mdl, snr, p);
link_seed(mdl, 11, 160);
F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(4 * p.frame_duration)), p, 20);
verifyEqual(tc, F.act, zeros(1, F.nf));
verifyLessThan(tc, median(F.sinr_gap, 'omitnan'), 8);
close_system(mdl, 0);
% quiet slot: a reactive jammer is silent there, a continuous one is not
p.active_threat = 'reactive_jamming'; p.jsr_db = 16;
evalc('build_threat_model(p)');
set_link_snr(mdl, snr, p);
link_seed(mdl, 11, 160);
F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(10 * p.frame_duration)), p, 20);
verifyLessThan(tc, median(F.q_iot), 2);
verifyGreaterThan(tc, median(F.q_react), 10);
verifyLessThan(tc, abs(mean(F.coh) - coh_floor(p)), 0.06);   % silent there: thermal noise alone
close_system(mdl, 0);
p.active_threat = 'jamming';
evalc('build_threat_model(p)');
set_link_snr(mdl, snr, p);
link_seed(mdl, 11, 160);
F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(10 * p.frame_duration)), p, 20);
verifyGreaterThan(tc, median(F.q_iot), 10);
verifyLessThan(tc, abs(median(F.q_react)), 3);
% one directional source: the jammer (16 dB) on the clean link's flights is near 1 at
% every Eb/N0; at the lowest trained level (0 dB) it follows its ratio to the noise
% (JSR + 3 dB + Eb/N0): above the floor everywhere, rising with Eb/N0 and with JSR
c16 = quiet_coh(mdl, p, EQ, CS);
verifyGreaterThan(tc, min(c16), 0.9);
close_system(mdl, 0);
p.jsr_db = 0;
evalc('build_threat_model(p)');
c0 = quiet_coh(mdl, p, EQ, CS);
verifyGreaterThan(tc, min(c0 - coh0), 0.2);
verifyGreaterThan(tc, c0(EQ == 12) - c0(1), 0.3);
verifyGreaterThan(tc, min(diff(c0)), -0.01);
verifyGreaterThan(tc, c16(1) - c0(1), 0.3);
verifyGreaterThan(tc, min(c16 - c0), -0.01);
close_system(mdl, 0);
end

function c = quiet_coh(mdl, p, E, seeds)
% Mean quiet-slot coherence of 10-frame flights (seeds) at every Eb/N0 of E [dB].
c = zeros(numel(seeds), numel(E));
for ie = 1:numel(E)
    set_link_snr(mdl, E(ie) + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
    for k = 1:numel(seeds)
        link_seed(mdl, seeds(k), 160);
        F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(10 * p.frame_duration)), p, 20);
        c(k, ie) = mean(F.coh);
    end
end
c = mean(c, 1);
end

function c = coh_floor(p)
% Mean pairwise coherence of independent white noise on the antennas after the
% receive filter, over the quiet slot from its first sample whose filter memory lies in
% the slot (as extract_closed_loop_frames.m): the estimation floor of thermal noise alone.
h = rcosdesign(p.rolloff, p.filter_span, p.sps, 'sqrt');
qn = p.quiet_symbols * p.sps; n0 = p.filter_span * p.sps;
rs = RandStream('mt19937ar', 'Seed', 3);
c = zeros(1, 1000);
for r = 1:numel(c)
    x = filter(h, 1, complex(randn(rs, qn, p.n_rx), randn(rs, qn, p.n_rx)));
    R = x(n0+1:end, :)' * x(n0+1:end, :);
    g = abs(R) ./ sqrt(real(diag(R)) * real(diag(R))');
    c(r) = mean(g(triu(true(p.n_rx), 1)));
end
c = mean(c);
end

%% ---------- altitude, distance and the in-band cap ----------
function test_altitude(tc)
% altitude drawn per seed inside the range and reproducible; finite geometry fields
% replace the seed's altitude and K, and nothing else
p = base_params();
h = arrayfun(@(s) flight_altitude(s, p), 1:2000);
verifyTrue(tc, all(h >= p.alt_range_m(1) & h <= p.alt_range_m(2)));
verifyGreaterThan(tc, std(h), 0.25 * diff(p.alt_range_m));      % spread over the range (uniform: 0.29)
verifyEqual(tc, flight_altitude(77, p), flight_altitude(77, p));
d0 = flight_draws(77, 100, p);
verifyEqual(tc, d0.alt_m, flight_altitude(77, p));
verifyEqual(tc, d0.el_db, 0);                                   % no distance: no elevation term
d1 = flight_draws(77, 100, p, struct('ebno', 9, 'alt_m', 50, 'k_sig_db', 3));
verifyEqual(tc, [d1.alt_m d1.k_sig], [50 3]);
verifyEqual(tc, [d1.k_int d1.aoa d1.yaw d1.rho d1.gcs_point_db d1.gcs_aoa d1.bank d1.roll d1.pitch d1.wobble d1.body_db], ...
    [d0.k_int d0.aoa d0.yaw d0.rho d0.gcs_point_db d0.gcs_aoa d0.bank d0.roll d0.pitch d0.wobble d0.body_db]);
d2 = flight_draws(77, 100, p, struct('ebno', 9, 'alt_m', NaN, 'k_sig_db', NaN, 'aoa1_deg', NaN, 'rho', NaN));
verifyEqual(tc, [d2.alt_m d2.k_sig d2.aoa d2.rho], [d0.alt_m d0.k_sig d0.aoa d0.rho]);
d4 = flight_draws(77, 100, p, struct('aoa1_deg', 12, 'rho', 0.5));
verifyEqual(tc, [d4.aoa d4.rho], [12 d0.aoa(2:end) 0.5]);
verifyEqual(tc, [d4.k_sig d4.k_int d4.yaw d4.alt_m d4.gcs_aoa d4.bank d4.body_db], ...
    [d0.k_sig d0.k_int d0.yaw d0.alt_m d0.gcs_aoa d0.bank d0.body_db]);
p.alt_random = false;
d3 = flight_draws(77, 100, p, struct('ebno', 9));
verifyTrue(tc, isnan(d3.alt_m));
verifyEqual(tc, d3.el_db, 0);
end

function test_elevation_gain(tc)
% distance of an Eb/N0 (profile A, tracked GCS antenna) and the UAV dipole's gain toward
% the GCS: at most about 1 dB over the altitude range and the Eb/N0 grid
p = base_params();
verifyEqual(tc, link_distance_km(0, p), 1.575, 'AbsTol', 0.005);
verifyEqual(tc, link_distance_km(15, p), 0.280, 'AbsTol', 0.001);
verifyEqual(tc, uav_dipole_db(0), 0, 'AbsTol', 1e-12);
verifyEqual(tc, uav_dipole_db(90), -30, 'AbsTol', 1e-9);
verifyLessThan(tc, diff(uav_dipole_db([30 60])), 0);
p.gcs_tracked = false;
[h, e] = ndgrid(p.alt_range_m(1):5:p.alt_range_m(2), p.EbNo_dB);
G = zeros(size(h)); A = G; T = G;
for i = 1:numel(h)
    d = flight_draws(1, 100, p, struct('ebno', e(i), 'alt_m', h(i)));
    G(i) = d.el_db; A(i) = d.gcs_amp; T(i) = d.att_db;
    verifyEqual(tc, T(i), uav_attitude_db(d.el_deg, d.gcs_aoa, d.roll, d.pitch, p.uav_null_db), 'AbsTol', 1e-12);
end
verifyGreaterThanOrEqual(tc, min(G(:)), -1.1);
verifyLessThan(tc, min(G(:)), -1);                               % 120 m at 0.28 km
verifyEqual(tc, A, 10.^(T / 20), 'AbsTol', 1e-12);               % the gain at the flight's attitude
p.yaw_random = false;                                            % level flight: the elevation gain alone
d = flight_draws(1, 100, p, struct('ebno', 15, 'alt_m', 120));
verifyEqual(tc, d.att_db, d.el_db, 'AbsTol', 1e-12);
end

function test_inband_cap(tc)
% No additive component above the cap over our received signal, whatever its path loss
% and gain; below the cap the component is untouched; a countermeasure lowers a capped
% emitter by its own amount.
verifyEqual(tc, inband_cap_amp(23, 18, 30), 10^(-11/20), 'RelTol', 1e-12);
[L, PL, G] = ndgrid(-12:2:30, [0 6 14 22], [0 -0.4 -1 -6 -15]);   % level, path loss, gain of our signal [dB]
s = min(1, inband_cap_amp(L, PL, 30) .* 10.^(G / 20));             % the threat block's scale
verifyEqual(tc, L + PL - G + 20*log10(s), min(L + PL - G, 30), 'AbsTol', 1e-9);
verifyEqual(tc, s(L + PL - G <= 30), ones(nnz(L + PL - G <= 30), 1), 'AbsTol', 1e-12);
% with the airframe loss: no antenna of any drawn flight above the cap
q = base_params();
D = arrayfun(@(x) flight_draws(x, 100, q, struct('ebno', 15, 'alt_m', 120)), 1:2000);
ga = 20*log10(vertcat(D.gcs_amp) .* vertcat(D.body_amp));             % our signal on each antenna [dB]
sb = min(1, inband_cap_amp(30, 22, 30) * vertcat(D.cap_amp));
verifyLessThanOrEqual(tc, vertcat(D.cap_amp), vertcat(D.gcs_amp) .* min(vertcat(D.body_amp), [], 2) * (1 + 1e-9));   % its worst frame, the first one included
verifyLessThanOrEqual(tc, max(30 + 22 + 20*log10(sb) - ga, [], 'all'), 30 + 1e-9);
verifyGreaterThan(tc, max(max(ga, [], 2) - min(ga, [], 2)), 3);      % the antennas differ
p = base_params(); p.jsr_db = 23; p.path_loss_db = 18;
p2 = apply_countermeasure(p, 'jamming+path_loss', 'power_control');
verifyEqual(tc, p2.inband_ref.jsr_db, 23);
verifyEqual(tc, p2.jsr_db, 23 - power_step_db(p), 'AbsTol', 1e-9);
% in the model: a 30 dB jammer against a 22 dB path loss reaches 30 dB, not 52 dB, over our signal
p = base_params(); p.quiet_build = true; p.active_threat = 'jamming+path_loss'; p.jsr_db = 30; p.path_loss_db = 22;
p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false; p.gcs_tracked = false; p.seed = 11;
mdl = 'UAV_GCS_Threat_Link';
q = zeros(1, 2);
for k = 1:2
    if k == 2, p.inband_cap_db = Inf; end
    evalc('build_threat_model(p)');
    if k == 1   % the threat block caps on the weakest antenna
        verifyTrue(tc, contains(sfroot().find('-isa', 'Stateflow.EMChart', 'Path', [mdl '/Threat']).Script, '* cap);'));
    end
    set_link_snr(mdl, 12 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
    link_seed(mdl, 11, 160);
    F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(4 * p.frame_duration)), p, 20);
    q(k) = median(F.q_iot);
    close_system(mdl, 0);
end
verifyEqual(tc, q(2) - q(1), 22, 'AbsTol', 1.5);
end

function test_overhead_drop(tc)
% largest drop of an overhead pass: 22.9 dB at 300 m without a mast, none at 15 m
verifyEqual(tc, overhead_drop_db(120, 0.56, 10, -30), 15.6, 'AbsTol', 0.2);
verifyEqual(tc, overhead_drop_db(300, 0.5, 0, -30), 22.9, 'AbsTol', 0.1);
verifyLessThan(tc, arrayfun(@(r) overhead_drop_db(15, r, 10, -30), [0.28 0.4 0.56 0.79 1.12 1.58]), 1e-9);
verifyGreaterThan(tc, overhead_drop_db(120, 0.28, 10, -30), overhead_drop_db(60, 0.28, 10, -30));
% banked over the GCS (the largest measured bank, 57.9 deg): 26.9 dB at 120 m and 0.28 km
% against the wings-level cruise gain; no bank is the level pass, and more bank drops more
verifyEqual(tc, overhead_drop_db(120, 0.28, 10, -30, 57.9), 26.9, 'AbsTol', 0.1);
verifyEqual(tc, overhead_drop_db(120, 0.28, 10, -30, 0), overhead_drop_db(120, 0.28, 10, -30));
verifyGreaterThan(tc, overhead_drop_db(60, 0.4, 10, -30, 45), overhead_drop_db(60, 0.4, 10, -30, 20));
end

%% ---------- temporal evidence and fusion ----------
function test_temporal_evidence(tc)
% Fading: independent per cycle, the weakest antenna changes and the local means
% agree; a hidden antenna stays 8 dB down in every cycle.
rng(3);
n = 12; nr = 3; C = 4; nF = numel(link_features('names'));
fade = 10 * log10(-log(rand(1, nr, n)));                       % Rayleigh power per cycle [dB]
sh = fade; sh(1, 2, :) = sh(1, 2, :) - 8;
P = repmat([0.7 0.1 0.1 0.1], 1, 1, n);
Fw = zeros(1, nF, n); Fw(1, feature_index('est_margin'), :) = 20;
nm = temporal_evidence('names', C); col = @(c) find(strcmp(nm, c));
xf = temporal_evidence(P, fade, Fw); xs = temporal_evidence(P, sh, Fw);
verifyEqual(tc, numel(xf), numel(nm)); verifyEqual(tc, numel(nm), C + 11);
verifyEqual(tc, xf(1:C), log([0.7 0.1 0.1 0.1]), 'AbsTol', 1e-9);
verifyGreaterThan(tc, xs(col('gap_w')), xf(col('gap_w')) + 4);           % gap of the local means
verifyGreaterThan(tc, xs(col('weak_w')), xf(col('weak_w')));             % the same antenna is the weakest
Fq = Fw; Fq(1, feature_index('q_iot'), :) = [5 5 5 0 0 0 5 5 5 0 0 0];
xq = temporal_evidence(P, fade, Fq);
verifyEqual(tc, xq(col('occ_w')), 0.5, 'AbsTol', 1e-12);                % share of cycles with quiet-slot interference
op = fade; op(1, 3, 1:3:end) = op(1, 3, 1:3:end) - 30;          % a connector open in every third cycle
xo = temporal_evidence(P, op, Fw);
verifyGreaterThan(tc, xo(col('drop_w')), 0.2);                           % the drops are counted
dp = zeros(1, n); dp(2:3:end) = 25;                            % open for part of other cycles: in-frame drops
Fd = Fw; Fd(1, feature_index('branch_dip'), :) = dp;
xp = temporal_evidence(P, fade, Fd);
verifyEqual(tc, xp(col('drop_w')), mean(dp >= 15), 'AbsTol', 0.1);
verifyLessThan(tc, xf(col('drop_w')), 0.2);                   % fading alone rarely drops 20 dB below the next
end

function test_branch_imbalance(tc)
% Willgert's reading (US 8,548,029, Table 1): a loss in series with one antenna is a
% steady offset with a small spread over its mean, a pattern effect a small mean with a
% large spread. The moment-method K (Aoki & Honda, eq. 2) follows the branch's own
% fading: a series loss keeps the line of sight, a shadowed antenna loses it.
rng(5);
n = 12; nr = 3; nF = numel(link_features('names'));
P = repmat([0.5 0.5], 1, 1, n);
nm = temporal_evidence('names', 2); col = @(c) find(strcmp(nm, c));
Fw = zeros(1, nF, n); Fw(1, feature_index('est_margin'), :) = 20;
K = 10^(15/10);                                                 % K 15 dB on every antenna
h = sqrt(K / (K + 1)) + sqrt(1 / (2 * (K + 1))) * (randn(1, nr, n) + 1j * randn(1, nr, n));
G = 20 * log10(abs(h));
Gf = G; Gf(1, 2, :) = Gf(1, 2, :) - 18;                         % an 18 dB fault
x = temporal_evidence(P, Gf, Fw);
verifyEqual(tc, x(col('off_w')), -18, 'AbsTol', 2);
verifyLessThan(tc, x(col('rat_w')), 0.3);
verifyGreaterThan(tc, x(col('k_w')), 8);
verifyEqual(tc, x(col('kv_w')), 1);
hs = sqrt(1 / 2) * (randn(1, 1, n) + 1j * randn(1, 1, n));      % shadowed: Rayleigh, 15 dB down
Gs = G; Gs(1, 2, :) = 20 * log10(abs(hs)) - 15;
xs = temporal_evidence(P, Gs, Fw);
verifyLessThan(tc, xs(col('k_w')), 5);
verifyGreaterThan(tc, xs(col('rat_w')), x(col('rat_w')));
Gp = G; Gp(1, 2, :) = Gp(1, 2, :) + reshape(4 * (-1) .^ (1:n), 1, 1, n);   % a pattern effect, +-4 dB
xp = temporal_evidence(P, Gp, Fw);
verifyLessThan(tc, abs(xp(col('off_w'))), 3);
verifyGreaterThan(tc, xp(col('rat_w')), 3);
Fl = Fw; Fl(1, feature_index('est_margin'), :) = -5;            % below the noise of its estimate: no K
xl = temporal_evidence(P, Gf, Fl);
verifyEqual(tc, [xl(col('k_w')), xl(col('kv_w'))], [0 0]);
Fb = Fw; Fb(1, feature_index('duty'), :) = linspace(0, 1, n);   % busy share of the window
xb = temporal_evidence(P, G, Fb);
verifyEqual(tc, xb(col('duty_w')), 0.5, 'AbsTol', 1e-12);
xg = temporal_evidence(P, G(:, 1, :), Fw);                     % one antenna: no other to compare
verifyEqual(tc, [xg(col('off_w')), xg(col('rat_w'))], [0 0]);
end

function test_fusion_target(tc)
% A WLAN frame without a packet keeps its per-frame label, but the fused decision is
% judged by its window: with a packet frame among the last N frames of its run the
% target is benign_interference.
cls = {'none', 'jamming', 'benign_interference'};
y   = [3 1 1 1 3 1   1 1 1];
run = [1 1 1 1 1 1   2 2 2];
pos = [1 2 3 4 5 6   3 1 2];
[yt, rk] = fusion_target(y, run, pos, 3, cls);
verifyEqual(tc, yt', [3 3 3 1 3 3   1 1 1]);
verifyEqual(tc, rk', [1 2 3 4 5 6   3 1 2]);
verifyEqual(tc, fusion_target(y, run, pos, 1, cls)', y);    % a window of one frame: the label
end

function test_fusion(tc)
% Two classes told apart only by the persistence gap: the fusion learns it. Input
% layout of fuse_classes.m: the window's C + 9 columns, then the current frame's C.
rng(4);
n = 400; y = [ones(n, 1); 2 * ones(n, 1)];
Z = [log(0.5) * ones(2 * n, 2), [randn(n, 1); 6 + randn(n, 1)], rand(2 * n, 8), log(0.5) * ones(2 * n, 2)];
FM = fuse_classes('fit', Z, y, 2, 1e-3);
[~, k] = fuse_classes('apply', FM, Z);
verifyGreaterThan(tc, mean(k == y), 0.95);
verifyError(tc, @() fuse_classes('apply', FM, Z(:, 1:end-2)), 'fuse_classes:columns');   % a fusion of another layout
end

function test_fusion_current_frame(tc)
% A sweeping jammer hits single frames. Over a window of 12 cycles the hit frame and
% its clean neighbours share the window's evidence; the current frame's own
% log-probabilities, the last C columns of the fusion input, tell them apart. The
% decision cycle (policy_monitor.m) builds the same input and the same decision.
rng(6);
C = 2; nr = 3; N = 12; nRun = 60; nF = 20; fn = link_features('names');
n = nRun * nF;
run = repelem((1:nRun)', nF); pos = repmat((1:nF)', nRun, 1);
y = ones(n, 1);
for r = 1:nRun, y((r - 1) * nF + [4 10 16] + randi([0 2], 1, 3)) = 2; end   % isolated hits, 4 frames apart or more
p2 = 0.02 + 0.38 * rand(n, 1); p2(y == 2) = 0.6 + 0.35 * rand(sum(y == 2), 1);
probs = [1 - p2, p2];
S = struct('run', run, 'pos', pos, 'gain_ant', randn(n, nr), 'feats_raw', zeros(n, numel(fn)), 'feat_names', {fn});
S.feats_raw(:, feature_index('est_margin')) = 20; S.feats_raw(:, feature_index('log_ber')) = -5;
Z = fuse_classes('windows', S, probs, N);
nT = numel(temporal_evidence('names', C)); nW = numel(window_cues('names'));
verifyEqual(tc, size(Z, 2), nT + nW + C);
verifyEqual(tc, Z(:, nT + nW + 1:end), log(probs), 'AbsTol', 1e-12);
tr = run <= nRun / 2; te = ~tr; yt = y(te);
FM = fuse_classes('fit', Z(tr, :), y(tr), C, 1e-3);
[~, k] = fuse_classes('apply', FM, Z(te, :));
verifyGreaterThan(tc, mean(k(yt == 2) == 2), 0.9);             % the hit frames
verifyGreaterThan(tc, mean(k(yt == 1) == 1), 0.9);             % their clean neighbours
Fw = fuse_classes('fit', Z(tr, 1:nT), y(tr), C, 1e-3);          % the window alone misses most hits
[~, kw] = fuse_classes('apply', Fw, Z(te, 1:nT));
verifyLessThan(tc, mean(kw(yt == 2) == 2), 0.5);
PP = struct('actions', {policy_actions()}, 'classes', {{'none', 'sweeping_jammer'}}, 'sps', 4, 'bps', 2, ...
    'maha_thr', 0, 'fuse', FM, 'fuse_N', N);
mem = policy_monitor('init', 1, numel(PP.actions));
r1 = find(run == nRun);
for j = 1:nF
    f = r1(j);
    obs = struct('probs', probs(f, :), 'unknown', false, 'feat', S.feats_raw(f, :), 'gant', S.gain_ant(f, :));
    [mem, M] = policy_monitor('update', mem, obs, PP, 1);
    verifyEqual(tc, M.probs, fuse_classes('apply', FM, Z(f, :)), 'AbsTol', 1e-9);
    verifyEqual(tc, M.cls, PP.classes(y(f)));
end
verifyEqual(tc, size(M.te), [1 nT - C]);                        % the agent's state keeps its size
end

function test_frame_rule_labels(tc)
% The per-frame network and its unknown-threat models learn what the frame itself holds (the
% frame rule: threat_active.m without the idle time); the fusion, the KPI 1 threshold and the
% readings of the system's decision keep the per-cycle labels.
act = [0 0.5 0 0.05]; ai = [0.3 0 0 0.2];
verifyEqual(tc, threat_active('sweeping_jammer', act, 1:4, 10, ai), logical([1 1 0 1]));   % per cycle
verifyEqual(tc, threat_active('sweeping_jammer', act, 1:4, 10), logical([0 1 0 0]));       % per frame
cls = {'none', 'sweeping_jammer'};
S = struct('Y', categorical([2; 2; 1; 2], 1:2, cls), 'Y_frame', categorical([1; 2; 1; 1], 1:2, cls));
F = frame_labels(S);
verifyEqual(tc, F.Y, S.Y_frame);
verifyError(tc, @() frame_labels(rmfield(S, 'Y_frame')), 'frame_labels:missing');
txt = fileread(which('run_dataset_sweep'));
verifyNotEmpty(tc, strfind(txt, 'labf(~threat_active(p.active_threat, F.act(v), v, tw)) = 1;'));
verifyNotEmpty(tc, strfind(txt, 'dataset.label_frame = D.label_frame(:);'));
verifyNotEmpty(tc, strfind(fileread(which('extract_spectrograms')), 'spec.Y_frame = categorical(ds.label_frame'));
txt = fileread(which('prepare_data'));
verifyNotEmpty(tc, strfind(txt, 'splits.(names{i}).Y_frame = sp0.Y_frame(m);'));
verifyNotEmpty(tc, strfind(txt, 'splits.test.Y_frame = sp0.Y_frame;'));          % splits_fresh.mat
verifyNotEmpty(tc, strfind(fileread(which('train_detector')), 'tr = frame_labels(sp.train); va = frame_labels(sp.val);'));
verifyNotEmpty(tc, strfind(fileread(which('ood_loto_split')), 'fresh = frame_labels(fresh);'));
verifyNotEmpty(tc, strfind(fileread(which('compare_architectures')), 'sp.test = frame_labels(sp.test);'));
for f = {'select_fusion', 'fused_class', 'detector_block', 'kpi_ebno'}            % per cycle
    verifyEmpty(tc, strfind(fileread(which(f{1})), 'frame_labels'), f{1});
end
end

function test_params_written_by_init_only(tc)
% The dataset sweep (A5, B3n) and the PHY validation (A4v) build their models in memory and
% never write params.mat, so a stop in the middle leaves A0's file; the stages that set their
% own onsets stop on a params.mat that does not put every threat on from the first frame.
for f = {'run_dataset_sweep', 'validate_phy'}
    s = fileread(which(f{1}));
    verifyEmpty(tc, strfind(s, 'save(''params.mat'''), f{1});
    verifyNotEmpty(tc, strfind(s, 'evalc(''build_threat_model(p)'')'), f{1});
    verifyEmpty(tc, strfind(s, 'evalc(''build_threat_model'')'), f{1});
end
p = base_params();
assert_frame1_onsets(p);                                         % A0's parameters pass
q = p; q.pl_onset_frames = p.pl_onset_det;
verifyError(tc, @() assert_frame1_onsets(q), 'assert_frame1_onsets:params');
q = p; q.fault_onset_frames = p.pl_onset_det;
verifyError(tc, @() assert_frame1_onsets(q), 'assert_frame1_onsets:params');
q = p; q.roll_in_frames = p.pl_onset_det;
verifyError(tc, @() assert_frame1_onsets(q), 'assert_frame1_onsets:params');
verifyError(tc, @() assert_frame1_onsets(rmfield(p, 'roll_in_frames')), 'assert_frame1_onsets:params');
for f = {'build_policy_pools', 'build_check_pools', 'build_clean_test_pools', 'measure_latency', 'threat_gallery'}
    verifyNotEmpty(tc, strfind(fileread(which(f{1})), 'assert_frame1_onsets(p0);'), f{1});
end
end

function test_monitor_class_reading(tc)
% KPI 1, its validation threshold, B4 and B4s read the monitor's class (policy_monitor.m):
% the fused class with the latched cause of a lost branch (latch_runs.m, fused_class.m), the
% fused class alone beside it. The latch over the shuffled frames of several runs is each
% run's latch in time order.
rng(3);
cls = {'none', 'antenna_fault', 'airframe_shadowing'};
n = 30; G1 = 0.3 * randn(n, 3); G1(10:end, 2) = G1(10:end, 2) - 15;   % an open connector at cycle 10
G2 = 0.3 * randn(n, 3);
P1 = repmat([0.1 0.4 0.5], n, 1); P2 = repmat([0.8 0.1 0.1], n, 1);   % the fusion leans to shadowing
[q1, c1] = onset_shape('sequence', G1, P1, cls, 5, 0);
[q2, c2] = onset_shape('sequence', G2, P2, cls, 5, 0);
o = randperm(2 * n)'; G = [G1; G2]; P = [P1; P2]; Q = [q1; q2]; Cz = [c1; c2];
run = [ones(n, 1); 2 * ones(n, 1)]; pos = [(1:n)'; (1:n)'];
[pl, cz] = latch_runs(P(o, :), run(o), pos(o), G(o, :), cls, 0, 5);
verifyEqual(tc, pl, Q(o, :), 'AbsTol', 1e-12);
verifyEqual(tc, cz, Cz(o));
verifyEqual(tc, latch_runs(P(o, :), run(o), pos(o), G(o, :), cls, 0), pl);   % the deployed heal by default
[k, kf] = fused_class(P1, struct('run', ones(n, 1), 'pos', (1:n)', 'gain_ant', G1), [], 1, cls);
verifyEqual(tc, kf, 3 * ones(n, 1));                             % the fused class alone
[~, ke] = max(q1, [], 2);
verifyEqual(tc, k, ke);                                          % the monitor's class
verifyEqual(tc, k(end), 2);                                      % the fault latched from its step
src = fileread(which('eval_detector'));
verifyNotEmpty(tc, strfind(src, ['latch_runs(double(Y_pred_prob''), sp.test.run, sp.test.pos, ' ...
    'sp.test.gain_ant, cls_names, os_thr);']));
verifyNotEmpty(tc, strfind(src, 'pv = fus.val_latch_oof;'));
verifyNotEmpty(tc, strfind(src, '''y_fused'', Y_fused'));
src = fileread(which('select_fusion'));
verifyNotEmpty(tc, strfind(src, 'val_latch_oof(m, :) = latch_runs(val_probs_oof(m, :)'));
verifyNotEmpty(tc, strfind(src, '''val_probs_oof'', ''val_latch_oof'''));
verifyNotEmpty(tc, strfind(fileread(which('detector_block')), 'G.FM, G.FN, G.classes);'));
end

function test_latch_choice(tc)
% Whether the monitor latches a lost branch's cause is a validation choice (FM.latch,
% select_fusion.m) that every reading honours alike: off, the monitor's class is the fused
% class (fused_class.m, policy_monitor.m, det_frames.m, eval_detector.m); on, or a fusion
% fitted before the choice (no flag), the latch as before.
cls = {'none', 'antenna_fault', 'airframe_shadowing'}; C = 3;
nZ = numel(temporal_evidence('names', C)) + numel(window_cues('names')) + C;
FMn = struct('W', [zeros(nZ, C); 0 0 5], 'mu', zeros(1, nZ), 'sd', ones(1, nZ), 'C', C, 'lambda', 0);   % reads shadowing
FM1 = FMn; FM1.latch = true; FM0 = FMn; FM0.latch = false;
verifyTrue(tc, onset_shape('on', FMn)); verifyTrue(tc, onset_shape('on', FM1)); verifyTrue(tc, onset_shape('on', []));
verifyFalse(tc, onset_shape('on', FM0));
% fused_class.m (KPI 1, B4, B4s)
rng(3); n = 30; nf = numel(link_features('names'));
G = 0.3 * randn(n, 3); G(10:end, 2) = G(10:end, 2) - 15;           % an open connector at cycle 10
S = struct('run', ones(n, 1), 'pos', (1:n)', 'gain_ant', G, 'feats_raw', zeros(n, nf));
P = repmat([0.2 0.3 0.5], n, 1);
[kn, kfn] = fused_class(P, S, FMn, 4, cls);
[k0, kf0] = fused_class(P, S, FM0, 4, cls);
verifyEqual(tc, kfn, 3 * ones(n, 1)); verifyEqual(tc, kf0, kfn);
verifyEqual(tc, k0, kf0);                                             % off: the fused class everywhere
verifyEqual(tc, kn(end), 2);                                          % no flag: the fault latched from its step
verifyEqual(tc, fused_class(P, S, FM1, 4, cls), kn);                  % on: as without the flag
% policy_monitor.m (the closed loop)
A = policy_actions();
for v = 1:3
    FM = {FMn, FM1, FM0}; PP = struct('actions', {A}, 'classes', {cls}, 'maha_thr', -Inf, 'sps', 4, 'bps', 2, ...
        'fuse', FM{v}, 'fuse_N', 4);
    mem = policy_monitor('init', 1, numel(A)); cl = cell(1, n);
    for t = 1:n
        obs = struct('probs', P(t, :), 'unknown', false, 'feat', zeros(1, nf), 'gant', G(t, :), 'maha', 0);
        obs.feat(feature_index('log_ber')) = -6;
        [mem, M] = policy_monitor('update', mem, obs, PP, find(strcmp(A, 'no_action')));
        cl{t} = M.cls{1};
    end
    if v < 3
        verifyEqual(tc, unique(cl(15:n)), {'antenna_fault'});
    else
        verifyEqual(tc, unique(cl), {'airframe_shadowing'});           % off: the fused class
    end
end
% det_frames.m (the edge map's DET)
ok = [strcmp(cls, 'antenna_fault'); ismember(cls, {'antenna_fault', 'airframe_shadowing'})];
Gc = 0.3 * randn(10, 3); Gf = 0.3 * randn(10, 3); Gf(:, 2) = Gf(:, 2) - 18;
mk = @(pr, Gx, act) struct('probs', repmat(pr, 10, 1), 'run', 101 * ones(10, 1), 'gant', Gx, 'feat', zeros(10, nf), ...
    'ber', zeros(10, 1), 'act', act * ones(10, 1));
PP = struct('classes', {cls}, 'fuse', FM0, 'fuse_N', 4, 'sps', 2, 'bps', 2);
[hit, ~, hit_f] = det_frames(mk([0.1 0.4 0.5], Gf, 1), mk([1 0 0], Gc, 0), 'antenna_fault', ok, PP);
verifyEqual(tc, hit, hit_f);                                          % off: the fused class
verifyFalse(tc, any(hit(:, 1)));
PP.fuse = FMn;
hit = det_frames(mk([0.1 0.4 0.5], Gf, 1), mk([1 0 0], Gc, 0), 'antenna_fault', ok, PP);
verifyTrue(tc, all(hit(5:end, 1)));                                   % no flag: the cause latched from the step
% the choice and its readings
src = fileread(which('select_fusion'));
verifyNotEmpty(tc, strfind(src, 'FM.latch = mf_latch > mf_fused;'));
verifyLessThan(tc, strfind(src, 'FM.latch = mf_latch > mf_fused;'), strfind(src, 'save(fz_tmp, ''FM'''));
src = fileread(which('eval_detector'));
verifyNotEmpty(tc, strfind(src, 'latch_on = onset_shape(''on'', fus.FM);'));
verifyNotEmpty(tc, strfind(src, 'pv = fus.val_probs_oof;'));
verifyNotEmpty(tc, strfind(src, '&& latch_on'));
verifyNotEmpty(tc, strfind(fileread(which('policy_monitor')), '&& onset_shape(''on'', FZ)'));
verifyNotEmpty(tc, strfind(fileread(which('det_frames')), '&& onset_shape(''on'', PP.fuse)'));
end

function test_det_frames_clean_pool_without_channel_records(tc)
% A clean pool without bch beside a threat pool with it joins as NaN rows (as idle does) instead of
% an index error; with the records on both sides, or on neither, the reading is as before.
cls = {'none', 'antenna_fault', 'airframe_shadowing'}; nf = numel(link_features('names'));
ok = [strcmp(cls, 'antenna_fault'); ismember(cls, {'antenna_fault', 'airframe_shadowing'})];
rng(5); Gc = 0.3 * randn(10, 3); Gf = 0.3 * randn(10, 3); Gf(:, 2) = Gf(:, 2) - 18;
mk = @(pr, Gx, act) struct('probs', repmat(pr, 10, 1), 'run', 101 * ones(10, 1), 'gant', Gx, 'feat', zeros(10, nf), ...
    'ber', zeros(10, 1), 'act', act * ones(10, 1));
PP = struct('classes', {cls}, 'fuse', [], 'fuse_N', 4, 'sps', 2, 'bps', 2);
Pf = mk([0.1 0.4 0.5], Gf, 1); Pc = mk([1 0 0], Gc, 0);
h0 = det_frames(Pf, Pc, 'antenna_fault', ok, PP);                    % neither pool has the records
Pfb = Pf; Pfb.bch = ones(10, 4); Pcb = Pc; Pcb.bch = ones(10, 4);
verifyEqual(tc, det_frames(Pfb, Pcb, 'antenna_fault', ok, PP), h0);   % both have them
verifyEqual(tc, det_frames(Pfb, Pc, 'antenna_fault', ok, PP), h0);    % the clean pool has none
verifyEqual(tc, det_frames(Pf, Pcb, 'antenna_fault', ok, PP), h0);    % the threat pool has none
end

function test_roll_in_false_alarms(tc)
% The false-alarm reading beside KPI 1 (roll_in_false_alarms.m, eval_detector.m): the frames of
% the clean sub-runs inside their roll-in, the share read as any threat, as path_loss and as
% airframe_shadowing, next to the same shares over every frame whose target is none.
cls = {'none', 'path_loss', 'airframe_shadowing', 'jamming'};
n = 6; pos = repmat((1:n)', 3, 1); run = kron((1:3)', ones(n, 1));
P = struct('run', run, 'pos', pos, 'class_run', [ones(2 * n, 1); 3 * ones(n, 1)], ...
    'roll_in', [repmat([2 10], n, 1); zeros(n, 2); repmat([2 10], n, 1)], 'bank', [-20 * ones(n, 1); 20 * ones(2 * n, 1)]);
yt = repmat({'none'}, 3 * n, 1); yt(2 * n + 4:end) = {'airframe_shadowing'};
yp = repmat({'none'}, 3 * n, 1);
yp([1 3 4]) = {'jamming', 'path_loss', 'airframe_shadowing'};      % run 1: frame 1 before its roll-in
yp(n + 2) = {'jamming'};                                           % run 2 holds its bank from the start
yp([2 * n + 2, 2 * n + 5]) = {'path_loss', 'airframe_shadowing'};
yt = categorical(yt, cls); yp = categorical(yp, cls);
R = roll_in_false_alarms(P, yt, yp, 1);                            % frame k lies k - 1 s into its run
% run 1 rolls in from 2 s to 2 + 20 / 10 = 4 s: its frames 3, 4 and 5 (the end of the roll-in counts);
% run 2 has no roll-in, run 3 is not clean
verifyEqual(tc, [R.roll_in.n R.roll_in.n_runs], [3 1]);
verifyEqual(tc, [R.roll_in.any_pct R.roll_in.path_loss_pct R.roll_in.airframe_shadowing_pct], 100 * [2 1 1] / 3, 'AbsTol', 1e-9);
verifyEqual(tc, [R.clean.n R.clean.n_runs], [3 * n - 3, 3]);        % every frame whose target is none
verifyEqual(tc, [R.clean.any_pct R.clean.path_loss_pct R.clean.airframe_shadowing_pct], 100 * [5 2 1] / 15, 'AbsTol', 1e-9);
P.roll_in(:) = 0;                                                  % no clean sub-run rolls in
R = roll_in_false_alarms(P, yt, yp, 1);
verifyEqual(tc, [R.roll_in.n R.roll_in.n_runs], [0 0]);
verifyTrue(tc, all(isnan([R.roll_in.any_pct R.roll_in.path_loss_pct R.roll_in.airframe_shadowing_pct])));
verifyEqual(tc, R.clean.n, 3 * n - 3);
P.roll_in = repmat([2 10], 3 * n, 1); P.pos = P.pos + 100;          % every frame past the roll-in
verifyEqual(tc, roll_in_false_alarms(P, yt, yp, 1).roll_in.n, 0);
src = fileread(which('eval_detector'));
verifyNotEmpty(tc, strfind(src, 'roll_in_false_alarms(sp.test, Y_test, Y_pred, cyc_s);'));
verifyNotEmpty(tc, strfind(src, 'metrics.roll_in_false_alarms = roll_in_fa;'));
verifyNotEmpty(tc, strfind(fileread(which('run_dataset_sweep')), 'dataset.class_run = D.class_run(:);'));
verifyNotEmpty(tc, strfind(fileread(which('extract_spectrograms')), '''class_run'', ''roll_in''}'));
verifyNotEmpty(tc, strfind(fileread(which('prepare_data')), '''class_run'', ''roll_in''}'));   % test, fresh test and the folds alike
end

function test_onset_events_branch(tc)
% The latch threshold's events (select_fusion.m) are read as the deployed latch reads them:
% the deployed heal, the first diagnosis on the threat's branch. A fading dip on another
% branch before a fault's step is diagnosed first, heals and leaves the step to be scored; a
% ramp diagnosed before its labelled frame still counts; an event on another branch that
% never heals leaves none.
rng(11);
n = 30; L = 0.3 * randn(n, 3);
G = L; G(5:9, 3) = G(5:9, 3) - [3 6 9 9 6]'; G(13:end, 1) = G(13:end, 1) - 15;
verifyGreaterThan(tc, onset_shape('events', G), 0);              % the first event: the dip, ramp-like
g = onset_shape('events', G, 13, 5);
verifyLessThan(tc, g, 0);                                        % the step on the fault's branch
verifyTrue(tc, isnan(onset_shape('events', G, 13, Inf)));        % never healed: the step not reached
verifyEqual(tc, onset_shape('events', G, 13), g);                % the deployed heal by default
verifyEqual(tc, decision_config().heal, 5);
Lr = L; Lr(:, 2) = Lr(:, 2) - 15 * min(1, max(0, ((1:n)' - 5) / 12));
verifyGreaterThan(tc, onset_shape('events', Lr, 16), 0);
verifyEqual(tc, onset_shape('events', Lr, 16), onset_shape('events', Lr));   % diagnosed before its labelled frame
Gw = L; Gw(6:end, 3) = Gw(6:end, 3) - 15; Gw(13:end, 1) = Gw(13:end, 1) - 15;
verifyTrue(tc, isnan(onset_shape('events', Gw, 13)));            % another branch, lost for good
verifyNotEmpty(tc, strfind(fileread(which('select_fusion')), 'onset_shape(''events'', va.gain_ant(ix, :), j0, heal)'));
end

function test_ood_halves_stratified(tc)
% The validation halves of the unknown-threat folds (ood_loto_split.m) on A5's run and fold
% layout: every (class, Eb/N0) and (class, level) has sub-runs in both halves, the halves
% differ by at most one sub-run per (class, Eb/N0), and a class with one sub-run per cell is
% a checkerboard over level and Eb/N0.
NS = [6 6 6 6 6 13 10 46 8 8]; EB = 0:3:15; nL = 8; nC = numel(NS);
cls = [{'none'}, compose('t%d', 1:nC)];
run = []; y = []; eb = []; lv = []; rid = 0;
for c = 1:nC
    nk = 0;
    for l = 1:nL
        for e = 1:6
            for s = 1:NS(c)
                rid = rid + 1; nk = nk + 1;
                if mod(nk + l - 2, 6) + 1 == 5
                    run(end+1) = rid; y(end+1) = c + 1; eb(end+1) = EB(e); lv(end+1) = l; %#ok<AGROW>
                end
            end
        end
    end
end
for e = 1:6
    for k = 1:nL * 6
        rid = rid + 1;
        if mod(k - 1, 6) + 1 == 5, run(end+1) = rid; y(end+1) = 1; eb(end+1) = EB(e); lv(end+1) = NaN; end %#ok<AGROW>
    end
end
n = numel(run); run = run(:); y = y(:); eb = eb(:); lv = lv(:);
Yc = categorical(y, 1:nC + 1, cls);
va = struct('X', zeros(2, 2, 1, n, 'single'), 'feats', zeros(n, 1), 'Y', Yc, 'Y_frame', Yc, 'run', run, ...
    'pos', ones(n, 1), 'ebno', eb, 'level', lv);
sp = struct('train', va, 'val', va, 'norm', struct('feat_mean', 0, 'feat_std', 1), 'classes', {cls'});
[~, ~, V] = ood_loto_split(sp, va, 't1');
for c = 1:nC + 1
    m = y == c;
    for e = EB
        a = sum(m & eb == e & ~V.sel); b = sum(m & eb == e & V.sel);
        verifyGreaterThan(tc, [a b], 0); verifyLessThanOrEqual(tc, abs(a - b), 1);
    end
    for l = 1:nL * (c > 1)
        verifyGreaterThan(tc, [sum(m & lv == l & ~V.sel), sum(m & lv == l & V.sel)], 0);
    end
end
m = y == 2; [~, ie] = ismember(eb(m), EB);
verifyEqual(tc, ~V.sel(m), mod(ie + lv(m), 2) == 1);             % fit where level + Eb/N0 index is odd
end

function test_spec_only_baseline_unmasked(tc)
% The features-only baseline of the architecture comparison holds its spectrogram at zero, where
% the masking would paint noise-level bands (spec_mask.m): it trains without masking, the other
% variants with it.
rng(2); verifyGreaterThan(tc, nnz(spec_mask(zeros(128, 128, 1, 8, 'single'))), 0);
src = fileread(which('compare_architectures'));
verifyNotEmpty(tc, strfind(src, 'if strcmp(V(v).mask, ''spec''), opts.augment = false; end'));
verifyNotEmpty(tc, strfind(src, 'net = train_hybrid_net(tr, va, classes, opts);'));
end

function test_kpi2_deployed_statistic(tc)
% KPI 2's summary gives the statistic the decision cycle compares (the production score over
% its window) with its FPR95, and the nested estimate's FPR95 beside the nested AUROC.
d = fullfile(tc.TestData.tmp, 'kpi2'); mkdir(fullfile(d, 'results')); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
SC = {'msp', 'energy', 'iforest', 'last', 'raw'}; WIN = [2 5 8]; RETAIN = 0.95; sel = 'last'; sel_win = 5;
R = struct('held_out', {'jamming', 'tone_jamming'}, 'auroc', {[0.6 0.6 0.6 0.81 0.7], [0.6 0.6 0.6 0.83 0.7]}, ...
    'fpr95', {[0.5 0.5 0.5 0.41 0.6], [0.5 0.5 0.5 0.43 0.6]}, 'auroc_win', {0.9 * ones(5, 3), 0.9 * ones(5, 3)});
pj = repelem(4:5, 4); pw = repmat([1 WIN], 1, 2);                % (candidate, window) pairs
MpT = repmat(0.1 * (1:8), 2, 1); FpT = MpT / 10; MpV = MpT;
NEST = struct('auroc', [0.84 0.86], 'fpr95', [0.31 0.33], 'auroc_val', [0.8 0.8], 'pick', {{'last over 5', 'last over 5'}});
TEST_SET = 'second test set'; %#ok<NASGU>
save('results/ood_detection.mat', 'R', 'SC', 'sel', 'sel_win', 'NEST', 'WIN', 'RETAIN', 'MpV', 'MpT', 'FpT', 'pj', 'pw', ...
    'TEST_SET');
evalc('measure_all_kpis');
K = load('results/kpi_summary.mat', 'KPI'); k2 = K.KPI([K.KPI.id] == 2);
verifyEqual(tc, k2.value, 'mean AUROC 0.850, FPR95 0.32 (nested)');
verifyNotEmpty(tc, strfind(k2.detail{1}, ['deployed statistic: last averaged over the last 5 cycles, mean AUROC ' ...
    '0.300, FPR at 95% known kept 0.03']));
verifyNotEmpty(tc, strfind(k2.detail{1}, 'nested estimate: mean AUROC 0.850, FPR95 0.32'));
verifyNotEmpty(tc, strfind(k2.detail{2}, '(per frame)'));
end

function test_pre_features(tc)
% Lee et al.'s input pre-processing moves inputs toward the closest known class: the
% smallest Mahalanobis distance of the last layer drops for most inputs
rng(4);
lg = layerGraph([imageInputLayer([8 8 1], 'Normalization', 'none', 'Name', 'img')
    convolution2dLayer(3, 2, 'Name', 'conv'); reluLayer('Name', 'relu1')
    fullyConnectedLayer(4, 'Name', 'fc_img'); concatenationLayer(1, 2, 'Name', 'cat')
    fullyConnectedLayer(4, 'Name', 'fc_m'); reluLayer('Name', 'relu_merge')
    fullyConnectedLayer(2, 'Name', 'fc_out')]);
lg = addLayers(lg, [featureInputLayer(3, 'Name', 'feat'); fullyConnectedLayer(4, 'Name', 'fc_f')]);
lg = connectLayers(lg, 'fc_f', 'cat/in2');
net = dlnetwork(lg);
X = rand(8, 8, 1, 40); F = randn(3, 40);
M = struct('layers', {{'relu_merge'}}, 'mu', {{rand(4, 2)}}, 'P', {{eye(4)}}, 'eps_pre', [0 0]);
d = @(Z) min([sum((Z - M.mu{1}(:, 1)).^2, 1); sum((Z - M.mu{1}(:, 2)).^2, 1)], [], 1);
d0 = d(pre_features(net, M, X, F, [0 0]));
d1 = d(pre_features(net, M, X, F, [0.01 0.05]));
verifyGreaterThan(tc, mean(d1 < d0 | d0 == 0), 0.8);
end

function test_frame_layout(tc)
% quiet slot first, then training, data and pilots without overlap, a guard at the end
p = base_params();
L = frame_layout(p);
verifyEqual(tc, numel(unique([L.idx_data; L.idx_pil])), L.n_data + L.n_pil);
verifyGreaterThan(tc, min([L.idx_data; L.idx_pil]), L.NQ + L.n_pre);
verifyLessThanOrEqual(tc, max([L.idx_data; L.idx_pil]), L.NQ + L.n_sig);
verifyEqual(tc, L.air, L.NQ + L.n_sig + L.G);
verifyEqual(tc, nnz(L.tmpl(1:L.NQ)), 0);
verifyEqual(tc, nnz(L.tmpl(end - L.G + 1:end)), 0);
verifyEqual(tc, abs(L.tmpl(L.NQ + (1:L.n_pre))), ones(L.n_pre, 1), 'AbsTol', 1e-12);
verifyEqual(tc, L.n_pil / (L.n_pil + L.n_data), p.pilot_block / (p.pilot_block + p.pilot_every), 'AbsTol', 0.01);
verifyEqual(tc, p.air_symbols, L.air);
end

function test_heading_rate(tc)
% turns stay within the measured bank angle and yaw rate; same seed, same rate
p = base_params();
w = arrayfun(@(s) heading_rate(s, 1, p), 1:200);
verifyLessThanOrEqual(tc, max(abs(w)), p.yaw_rate_max + 1e-9);
verifyEqual(tc, heading_rate(7, 300, p), heading_rate(7, 300, p));
v = p.v_max; wf = rad2deg(9.81 * tand(p.roll_max_deg) / v);
verifyLessThanOrEqual(tc, max(abs(arrayfun(@(s) heading_rate(s, v * p.carrier_freq / p.c_light, p), 1:200))), min(wf, p.yaw_rate_max) + 1e-9);
end

function test_hover_no_yaw(tc)
% a hovering UAV (no Doppler) does not turn: no source gives a hover yaw rate
p = base_params();
verifyEqual(tc, arrayfun(@(s) heading_rate(s, 0, p), 1:200), zeros(1, 200));
[sd, v] = pool_seed(1, 3, 16, 7, [0 0]);                % a hover flight of the edge-speed pools
verifyEqual(tc, heading_rate(sd, v / 3.6 * p.carrier_freq / p.c_light, p), 0);
verifyNotEqual(tc, heading_rate(sd, 1, p), 0);
end

function test_gcs_pointing(tc)
% same seed, same loss; mean loss as the F.1336 main lobe gives for the measured errors
p = base_params();
verifyEqual(tc, gcs_pointing(5, p), gcs_pointing(5, p));
[g, L] = arrayfun(@(s) gcs_pointing(s, p), 1:4000);
verifyEqual(tc, g, 10.^(-L / 20), 'AbsTol', 1e-12);
verifyTrue(tc, all(L >= 0 & L <= p.gcs_floor_db));
phi3 = sqrt(27000 * 10^(-p.gcs_ant_dbi / 10));
verifyEqual(tc, mean(L), 12 * sum((p.gcs_err_deg * sqrt(pi / 2)).^2) / phi3^2, 'RelTol', 0.1);
p.gcs_tracked = false;
verifyEqual(tc, gcs_pointing(5, p), 1);
end

%% ---------- flight geometry: GCS direction, bank, airframe, attitude in wind ----------
function test_gcs_direction(tc)
% The GCS direction is drawn per flight over every broadside angle, reproducible, added to
% p.gcs_aoa_deg (the relay path) and fixed when the draw is off; each interferer's
% alignment is taken against the GCS's cone angle.
p = base_params();
b = arrayfun(@(s) gcs_aoa(s, p.gcs_aoa_range_deg), 1:4000);
verifyTrue(tc, all(b >= -90 & b <= 90));
verifyEqual(tc, histcounts(b, -90:45:90) / 4000, 0.25 * ones(1, 4), 'AbsTol', 0.03);
verifyEqual(tc, gcs_aoa(9, p.gcs_aoa_range_deg), gcs_aoa(9, p.gcs_aoa_range_deg));
d = flight_draws(9, 100, p, struct('ebno', 9, 'alt_m', 90));
verifyEqual(tc, d.gcs_aoa, gcs_aoa(9, p.gcs_aoa_range_deg));
[~, ca] = uav_attitude_db(d.el_deg, d.gcs_aoa, d.roll, d.pitch, p.uav_null_db);
verifyEqual(tc, ca, cosd(d.el_deg) * sind(d.gcs_aoa), 'AbsTol', 1e-12);     % no pitch above 8 m/s
st = @(c) exp(-1j * 2*pi * p.ant_spacing_wl * (0:p.n_rx-1)' * c);
verifyEqual(tc, d.align, abs(st(ca)' * st(sind(d.aoa))).^2 / p.n_rx^2, 'AbsTol', 1e-12);
p.gcs_aoa_deg = 60;
verifyEqual(tc, getfield(flight_draws(9, 100, p), 'gcs_aoa'), 60 + d.gcs_aoa, 'AbsTol', 1e-12);
p.gcs_aoa_random = false;
verifyEqual(tc, getfield(flight_draws(9, 100, p), 'gcs_aoa'), 60);
end

function test_bank_angle(tc)
% Bank of a coordinated turn: the largest measured (57.9 deg) at 161 km/h at the largest
% rate, 45.6 deg at 72 km/h under the yaw-rate cap, 0 at hover; every flight's roll is its
% bank to the side of the turn.
p = base_params();
fd = @(v) v * p.carrier_freq / p.c_light;
wmax = min(rad2deg(9.81 * tand(p.roll_max_deg) / p.v_max), p.yaw_rate_max);
verifyEqual(tc, bank_angle(wmax, fd(p.v_max), p), p.roll_max_deg, 'AbsTol', 1e-9);
verifyEqual(tc, bank_angle(-p.yaw_rate_max, fd(20), p), 45.6, 'AbsTol', 0.05);
verifyEqual(tc, bank_angle(p.yaw_rate_max, 0, p), 0);
for v = [0 20 p.v_max]
    C = arrayfun(@(s) flight_draws(s, fd(v), p), 1:200, 'UniformOutput', false); D = [C{:}];
    verifyLessThanOrEqual(tc, max([D.bank]), p.roll_max_deg + 1e-9);
    if v > 0
        verifyEqual(tc, [D.roll], sign([D.yaw]) .* [D.bank], 'AbsTol', 1e-12);
        verifyGreaterThan(tc, mean([D.bank] > 30), 0.3);         % fast flights often bank past 30 deg
    else
        verifyEqual(tc, [D.bank], zeros(1, 200));
    end
end
end

function test_attitude_gain(tc)
% Gain of the tilted UAV antenna toward the GCS: the level pattern without tilt; with the
% GCS abeam the pattern at the bank (-6.98 dB at 57.9 deg), with the GCS ahead the
% polarization loss 20 log10(cos(bank)) (Badi et al.); outside the turn at 120 m and
% 0.28 km 17 dB below level, the inside less; the floor; never above the horizon gain.
[E, B] = ndgrid(0:5:60, -90:15:90);
[g, ca] = uav_attitude_db(E, B, 0, 0, -30);
verifyEqual(tc, g, uav_dipole_db(E), 'AbsTol', 1e-9);
verifyEqual(tc, ca, cosd(E) .* sind(B), 'AbsTol', 1e-12);
verifyEqual(tc, uav_attitude_db(0, 0, 57.9, 0, -30), -6.98, 'AbsTol', 0.01);
verifyEqual(tc, uav_attitude_db(0, 0, -57.9, 0, -30), uav_attitude_db(0, 0, 57.9, 0, -30), 'AbsTol', 1e-12);
verifyEqual(tc, uav_attitude_db(0, 90, 57.9, 0, -30), 20*log10(cosd(57.9)), 'AbsTol', 1e-9);
verifyEqual(tc, uav_attitude_db(0, 90, 0, 30, -30), uav_dipole_db(30), 'AbsTol', 1e-9);   % the nose up, the GCS ahead
h = asind(110 / (1000 * link_distance_km(15, base_params())));
verifyEqual(tc, uav_attitude_db(h, 0, -57.9, 0, -30) - uav_dipole_db(h), -17.1, 'AbsTol', 0.2);
verifyGreaterThan(tc, uav_attitude_db(h, 0, 57.9, 0, -30), uav_attitude_db(h, 0, -57.9, 0, -30));
verifyEqual(tc, uav_attitude_db(0, 0, 90, 0, -30), -30, 'AbsTol', 1e-9);
rs = RandStream('mt19937ar', 'Seed', 3); u = rand(rs, 1e4, 4);
g = uav_attitude_db(90 * u(:, 1), 180 * u(:, 2) - 90, 120 * u(:, 3) - 60, 60 * u(:, 4) - 30, -30);
verifyTrue(tc, all(g <= 1e-9 & g >= -30));
end

function test_body_loss(tc)
% Airframe loss per antenna inside Badi et al.'s measured 0.016-10.96 dB; the spread
% between the strongest and weakest of three antennas from the measured mean and SD
% (median 3.3 dB, 95th percentile 6.8 dB); only the spread reaches our signal.
p = base_params();
B = cell2mat(arrayfun(@(s) body_loss(s, 3, p.body_loss_db), (1:20000)', 'UniformOutput', false));
verifyTrue(tc, all(B(:) >= p.body_loss_db(3) & B(:) <= p.body_loss_db(4)));
S = sort(max(B, [], 2) - min(B, [], 2));
verifyEqual(tc, S(10000), 3.3, 'AbsTol', 0.2);
verifyEqual(tc, S(19000), 6.8, 'AbsTol', 0.3);
verifyEqual(tc, body_loss(4, 3, p.body_loss_db), body_loss(4, 3, p.body_loss_db));
d = flight_draws(4, 100, p);
verifyEqual(tc, d.body_db, body_loss(4, p.n_rx, p.body_loss_db));
verifyEqual(tc, -20*log10(d.body_amp), d.body_db - mean(d.body_db), 'AbsTol', 1e-12);
p.body_random = false;
verifyEqual(tc, getfield(flight_draws(4, 100, p), 'body_amp'), ones(1, p.n_rx));
end

function test_hover_wobble(tc)
% Attitude in wind: none from 8 m/s up; below, the static tilt within Polle et al.'s
% measured means and the pitch wobble within Banagar & Dhillon's ranges, the pitch with
% its wobble within Polle et al.'s largest calibrated tilts. Banagar & Dhillon's wobble,
% its lever-arm phase k aD cos(phi) sin(pitch) (phi = 20 deg, their example),
% decorrelates the channel (ACF 0.5 at the worst phase) after 6.74 ms at 10 deg and
% 12.26 ms at 7 deg (+-30%), and never at 5 deg, as they found at 2.4 GHz.
p = base_params();
fd = @(v) v * p.carrier_freq / p.c_light;
verifyEqual(tc, hover_attitude(5, fd(p.wobble_v_max), p), zeros(1, 5));
verifyEqual(tc, hover_attitude(5, fd(p.v_max), p), zeros(1, 5));
W = cell2mat(arrayfun(@(s) hover_attitude(s, fd(3), p), (1:4000)', 'UniformOutput', false));
verifyTrue(tc, all(W(:, 1) >= p.wobble_roll_deg(1) & W(:, 1) <= p.wobble_roll_deg(2)));
verifyTrue(tc, all(W(:, 2) >= p.wobble_pitch_deg(1) & W(:, 2) <= p.wobble_pitch_deg(2)));
verifyTrue(tc, all(abs(W(:, 3)) <= p.wobble_amp_deg & W(:, 4) >= p.wobble_freq_hz(1) & W(:, 4) < p.wobble_freq_hz(2)));
verifyTrue(tc, all(W(:, 2) + abs(W(:, 3)) <= p.wobble_pitch_lim_deg(2) + 1e-9 & ...
    W(:, 2) - abs(W(:, 3)) >= p.wobble_pitch_lim_deg(1) - 1e-9));
verifyGreaterThan(tc, max(abs(W(:, 3))), 9.5);                 % the full wobble where the tilt leaves room
verifyLessThan(tc, max(W(:, 2) + abs(W(:, 3))), 21.1 + 1e-9);
d = flight_draws(5, fd(3), p);
verifyEqual(tc, [d.roll - sign(d.yaw) * d.bank, d.pitch, d.wobble], hover_attitude(5, fd(3), p), 'AbsTol', 1e-12);
d = flight_draws(5, fd(p.wobble_v_max), p);
verifyEqual(tc, [d.pitch d.wobble], zeros(1, 4));
ka = 2*pi * p.wobble_arm_m * p.carrier_freq / p.c_light;
tau = (0:0.05:30) * 1e-3;
tco = zeros(1, 3); m = [10 7 5];
A = 2 * rand(RandStream('mt19937ar', 'Seed', 5), size(W, 1), 1) - 1;   % their amplitude, uniform in +-m
for i = 1:3
    R = abs(mean(exp(1j * ka * cosd(20) * sind(A * m(i) .* sin(2*pi * W(:, 4) * tau))), 1));
    j = find(R <= 0.5, 1); tco(i) = Inf; if ~isempty(j), tco(i) = tau(j); end
end
verifyEqual(tc, tco(1:2), [6.74 12.26] * 1e-3, 'RelTol', 0.3);
verifyEqual(tc, tco(3), Inf);
end

function test_channel_geometry(tc)
check_channel_geometry(tc, 3);
end

function test_channel_geometry_4_antennas(tc)
%% Profile 3's array: the same checks with four antennas.
check_channel_geometry(tc, 4);
end

function check_channel_geometry(tc, nrx)
% Our signal in the model: the LoS arrives at the GCS's cone angle set at run time, the
% diffuse part is centred on the GCS direction, the airframe loss scales each antenna,
% the antenna gain toward the GCS follows the pitch, and at hover the wobble decorrelates
% the channel between frames 20 ms apart while a calm hover keeps it frozen.
p = base_params_n(nrx); p.quiet_build = true; p.active_threat = 'none'; p.rx_sync = 'ideal'; p.seed = 11;
p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false; p.gcs_tracked = false; p.k_random = false;
p.gcs_aoa_random = false; p.body_random = false; p.wobble_random = false; p.chain_amp_db = 0; p.chain_phase_deg = 0;
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
set_link_snr(mdl, 60 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
n = p.n_rx; fs = p.symbol_rate * p.sps; fdx = p.v_max * p.carrier_freq / p.c_light;
st = @(c) exp(-1j * 2*pi * p.ant_spacing_wl * (0:n-1)' * c) / sqrt(n);
Y = run_link(mdl, p, 160, [60 10], 0.3, [40 30 zeros(1, 5)], ones(1, n), 4);
v = lead_dir(Y);
verifyGreaterThan(tc, abs(st(cosd(30) * sind(40))' * v)^2, 0.99);    % the cone angle, not the azimuth
verifyLessThan(tc, abs(st(sind(40))' * v)^2, 0.5);
Y = run_link(mdl, p, fdx, [-60 10], 0.9, [40 30 zeros(1, 5)], ones(1, n), 20);
verifyGreaterThan(tc, abs(st(cosd(30) * sind(40))' * lead_dir(Y))^2, 0.9);
b = [0 -6 4 -2]; b = b(1:n);
Y = run_link(mdl, p, 160, [60 10], 0.3, zeros(1, 7), 10.^(b / 20), 4);
pw = 10*log10(mean(abs(Y).^2, [1 3]));
verifyEqual(tc, pw - pw(1), b - b(1), 'AbsTol', 0.2);
% hovering, the GCS ahead at 30 deg below: the pitch wobble moves the antenna gain by
% the pattern at 30 deg + pitch, frame by frame
a0 = [90 30 0 0 0 0 0]; aw = [90 30 0 0 10 15 0];
Y0 = run_link(mdl, p, 0, [60 10], 0.3, a0, ones(1, n), 10);
Yw = run_link(mdl, p, 0, [60 10], 0.3, aw, ones(1, n), 10);
[ns, ~, nf] = size(Y0);
t = (0:ns-1)' / fs + (0:nf-1) * round(p.cycle_s * fs) / fs;
g = uav_attitude_db(30, 90, 0, 10 * sin(2*pi * 15 * t), p.uav_null_db) - uav_attitude_db(30, 90, 0, 0, p.uav_null_db);
verifyEqual(tc, 10*log10(squeeze(mean(sum(abs(Yw).^2, 2), 1) ./ mean(sum(abs(Y0).^2, 2), 1)))', ...
    10*log10(mean(10.^(g / 10), 1)), 'AbsTol', 0.05);
[~, H0] = run_link(mdl, p, 0, [10 10], 0.3, a0, ones(1, n), 10);
[~, Hw] = run_link(mdl, p, 0, [10 10], 0.3, aw, ones(1, n), 10);
verifyGreaterThan(tc, frame_corr(H0), 0.99);
verifyLessThan(tc, frame_corr(Hw), 0.7);
close_system(mdl, 0);
end

function test_interferer_channel(tc)
check_interferer_channel(tc, 3);
end

function test_interferer_channel_4_antennas(tc)
%% Profile 3's array: the same checks with four antennas.
check_interferer_channel(tc, 4);
end

function check_interferer_channel(tc, nrx)
% An interferer's LoS carries the Doppler shift of its direction: against the same flight
% hovering, its phase advances 2 pi fd sin(aoa) per second; its diffuse part is centred on
% its own direction.
p = base_params_n(nrx); p.quiet_build = true; p.active_threat = 'jamming'; p.jsr_db = 30; p.rx_sync = 'ideal'; p.seed = 11;
p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false; p.gcs_tracked = false; p.k_random = false;
p.gcs_aoa_random = false; p.body_random = false; p.wobble_random = false; p.chain_amp_db = 0; p.chain_phase_deg = 0;
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
set_link_snr(mdl, 60 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
n = p.n_rx; fs = p.symbol_rate * p.sps; fdx = p.v_max * p.carrier_freq / p.c_light;
Y1 = run_link(mdl, p, fdx, [10 60], 0.3, zeros(1, 7), ones(1, n), 10);
Y0 = run_link(mdl, p, 0, [10 60], 0.3, zeros(1, 7), ones(1, n), 10);
[ns, ~, nf] = size(Y1);
t = (0:ns-1)' / fs + (0:nf-1) * round(p.cycle_s * fs) / fs;
z = squeeze(Y1(:, 1, :) .* conj(Y0(:, 1, :)));
coh = @(f) abs(sum(z .* exp(-1j * 2*pi * f * t), 'all')) / sum(abs(z), 'all');
verifyGreaterThan(tc, coh(fdx * sind(p.int_aoa_deg(1))), 0.98);
verifyLessThan(tc, coh(0), 0.5);
st = @(c) exp(-1j * 2*pi * p.ant_spacing_wl * (0:n-1)' * c) / sqrt(n);
Y = run_link(mdl, p, fdx, [10 -60], 0.9, zeros(1, 7), ones(1, n), 20);
verifyGreaterThan(tc, abs(st(sind(p.int_aoa_deg(1)))' * lead_dir(Y))^2, 0.9);
close_system(mdl, 0);
end

function test_tdl_profile(tc)
% The delay line's diffuse profile: exponential on taps 250 ns apart with unit power, and
% with the LoS on tap 0 at the K-factor the composite RMS delay spread is the target; a
% spread the 4.5 us window cannot hold at that K gets the flat profile (767 ns at
% K 10 dB); no spread puts it all on tap 0.
tau = (0:18)' * 250;
for k = [-5 2 10]
    q = 1 / (10^(k/10) + 1);
    for ds = [64 138 234 302 372]
        [a, r] = tdl_profile(ds, k, 19, 250);
        P = a.^2;
        verifyEqual(tc, sum(P), 1, 'AbsTol', 1e-12);
        verifyEqual(tc, P(2:end) ./ P(1:end-1), P(2) / P(1) * ones(18, 1), 'RelTol', 1e-9);
        w = [1 - q + q * P(1); q * P(2:end)];
        verifyEqual(tc, [r, sqrt(sum(w .* tau.^2) - sum(w .* tau)^2)], [ds ds], 'RelTol', 1e-6);
    end
end
[a, r] = tdl_profile(1000, 10, 19, 250);
verifyEqual(tc, a, ones(19, 1) / sqrt(19), 'AbsTol', 1e-12);
verifyEqual(tc, r, 767.4, 'AbsTol', 0.1);
verifyEqual(tc, tdl_profile(0, 10, 19, 250), [1; zeros(18, 1)]);
verifyEqual(tc, tdl_profile(300, 10, 1, 250), 1);
end

function test_delay_spread(tc)
% Per-flight RMS delay spreads, log-normal as Rodriguez-Pineiro et al.'s fits (Table VII,
% environment II, the larger of the omni and directional fits per height band): our
% signal below 25 m on the directional OLoS fit (median 302 ns, sigma 0.566 decades),
% 25-75 m and without an altitude on the omni fit (234 ns, 0.4), from 75 m on the
% directional fit (372 ns, 0.51); every interferer on the omni fit; all clipped at half the
% measured profile's 4.5 us range (2.25 us). flight_draws turns them into the delay line's
% profiles at the flight's K, and gives a flat channel without the line.
p = base_params(); p.tdl = true; p.tdl_random = true;
verifyEqual(tc, p.tdl_clip_ns, p.tdl_max_ns / 2);
n = 4000;
lo = cell2mat(arrayfun(@(s) delay_spread(s, 20, 3, p), (1:n)', 'UniformOutput', false));
hi = cell2mat(arrayfun(@(s) delay_spread(s, 60, 3, p), (1:n)', 'UniformOutput', false));
up = cell2mat(arrayfun(@(s) delay_spread(s, 80, 3, p), (1:n)', 'UniformOutput', false));
verifyEqual(tc, hi, cell2mat(arrayfun(@(s) delay_spread(s, NaN, 3, p), (1:n)', 'UniformOutput', false)));
verifyEqual(tc, up, cell2mat(arrayfun(@(s) delay_spread(s, 75, 3, p), (1:n)', 'UniformOutput', false)));
verifyEqual(tc, lo(:, 2:end), hi(:, 2:end)); verifyEqual(tc, up(:, 2:end), hi(:, 2:end));
q = @(x, f) log10(sort(x(:)) * 1e-9);
for c = {lo(:, 1), -6.52, 0.32; hi(:, 1), -6.63, 0.16; up(:, 1), -6.43, 0.26; hi(:, 2:end), -6.63, 0.16}'
    v = q(c{1}); m = numel(v);
    verifyEqual(tc, v(round(m / 2)), c{2}, 'AbsTol', 0.03);
    verifyEqual(tc, (v(round(0.75 * m)) - v(round(0.25 * m))) / (2 * 0.6745), sqrt(c{3}), 'RelTol', 0.08);
end
verifyLessThanOrEqual(tc, max([lo(:); hi(:); up(:)]), p.tdl_clip_ns);
verifyEqual(tc, mean(up(:, 1) == p.tdl_clip_ns), 0.5 * erfc((log10(p.tdl_clip_ns * 1e-9) + 6.43) / sqrt(2 * 0.26)), 'AbsTol', 0.01);
verifyEqual(tc, mean(up(:, 1) > 1000), 0.5 * erfc((-6 + 6.43) / sqrt(2 * 0.26)), 'AbsTol', 0.02);   % about a fifth above 1 us
d = flight_draws(5, 100, p, struct('ebno', 9, 'alt_m', 20, 'k_sig_db', 2));
ds = delay_spread(5, 20, numel(p.int_aoa_deg), p);
verifyEqual(tc, size(d.tdl), [19, 1 + numel(p.int_aoa_deg)]);
verifyEqual(tc, sum(d.tdl.^2, 1), ones(1, size(d.tdl, 2)), 'AbsTol', 1e-12);
verifyEqual(tc, d.ds_ns(1), ds(1), 'RelTol', 1e-6);
verifyTrue(tc, all(d.ds_ns(2:end) <= ds(2:end) + 1e-6));
p.tdl = false;
d = flight_draws(5, 100, p);
verifyEqual(tc, [d.tdl; d.ds_ns], [ones(1, 1 + numel(p.int_aoa_deg)); zeros(1, 1 + numel(p.int_aoa_deg))]);
end

function test_delay_line(tc)
% In the model with the delay line: our channel's correlation across frequency follows
% the profile (K 0 dB, 500 ns: the LoS share plus every tap's power at its delay) and the
% received power stays the flat channel's; an interferer's channel is spread too, so in
% the quiet slot its spatial covariance gains a second eigenvalue the flat channel lacks,
% and its waveform runs from before the frame, so the slot's first samples hold its full
% power; every other waveform runs over the line as well.
p = base_params(); p.quiet_build = true; p.active_threat = 'none'; p.rx_sync = 'ideal'; p.seed = 11;
p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false; p.gcs_tracked = false; p.k_random = false;
p.gcs_aoa_random = false; p.body_random = false; p.wobble_random = false; p.chain_amp_db = 0; p.chain_phase_deg = 0;
p.tdl = true; p.tdl_random = false; p.tdl_ds_ns = [500 500]; p.rician_k = 0; p.int_rician_k = 0;
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
gl = set_link_snr(mdl, 60, p);                          % the received level's amplitude gain
Y = []; X = [];
for s = 1:10                                            % fd 50 Hz: frames 20 ms apart fade apart
    d = link_seed(mdl, s, 50);
    out = sim(mdl, 'StopTime', num2str(30 * p.frame_duration));
    Y = cat(3, Y, out.get('Rx_IQ')); X = cat(3, X, out.get('Tx_IQ'));
end
close_system(mdl, 0);
fs = p.symbol_rate * p.sps; ns = size(Y, 1);
f = ((0:ns-1)' - floor(ns/2)) * fs / ns;
P = d.tdl(:, 1).^2; m = (0:numel(P)-1)';
for df = [0.25 0.5] * 1e6
    k = round(df * ns / fs); v = find(abs(f) <= 0.45e6 & abs(f + k * fs / ns) <= 0.45e6);
    num = 0; den = 0;
    for fr = 1:size(Y, 3)
        H = fftshift(fft(Y(:, :, fr)), 1) ./ fftshift(fft(X(:, 1, fr)));
        num = num + sum(H(v + k, :) .* conj(H(v, :)), 'all'); den = den + sum(abs(H(v, :)).^2, 'all');
    end
    verifyEqual(tc, abs(num / den), abs(0.5 + 0.5 * sum(P .* exp(-1j * 2*pi * k * fs / ns * m * 250e-9))), 'AbsTol', 0.06);
end
verifyEqual(tc, mean(abs(Y).^2, 'all') / mean(abs(X).^2, 'all') / gl^2, 1, 'AbsTol', 0.1);
p.active_threat = 'jamming'; p.jsr_db = 30; p.rician_k = 10;
e = zeros(1, 2); g = e;
for t = [false true]
    p.tdl = t;
    evalc('build_threat_model(p)');
    set_link_snr(mdl, 60, p);
    link_seed(mdl, 11, 0);
    out = sim(mdl, 'StopTime', num2str(40 * p.frame_duration));
    Y = out.get('Rx_IQ');
    R = 0;
    for fr = 1:size(Y, 3), R = R + Y(1:128, :, fr).' * conj(Y(1:128, :, fr)); end
    l = sort(real(eig((R + R') / 2)), 'descend');
    e(1 + t) = l(2) / l(1);
    g(1 + t) = mean(abs(Y(1:4, :, :)).^2, 'all') / mean(abs(Y(40:120, :, :)).^2, 'all');
    close_system(mdl, 0);
end
verifyLessThan(tc, e(1), 1e-3);
verifyGreaterThan(tc, e(2), 0.05);
verifyEqual(tc, g(2), 1, 'AbsTol', 0.15);
% the other waveforms run over the line too
p.active_threat = 'reactive_jamming+spoofing+benign_interference'; p.tdl_random = true;
evalc('build_threat_model(p)');
link_seed(mdl, 11, 160);
out = sim(mdl, 'StopTime', num2str(3 * p.frame_duration));
verifyTrue(tc, all(isfinite(out.get('Rx_IQ')), 'all'));
close_system(mdl, 0);
end

function test_rx_taps(tc)
% The real receiver's taps span the delay line's delays: MRC lags 2 before and the line's
% 4.5 us window after, the equalizer +-10 symbols, the space-time MMSE +-2 us (twice the
% 1 us clip) half a symbol apart, its window twice the 27 degrees of freedom, its
% snapshots reached by the symbols within 2 + 2 of their own; on the flat channel every
% count is 1, and so is the receiver built for it. The sync statistic has 5 taps (+-1
% symbol) and the noise floor 9 in every configuration.
p = base_params();
p.tdl = false;
t = rx_taps(p);
verifyEqual(tc, [t.lags t.ne t.nt t.window t.mh t.ns t.nn], [0 0 1 1 p.mmse_window 0 5 9]);
verifyEqual(tc, rx_taps(rmfield(p, 'tdl')), t);
p.tdl = true;
t = rx_taps(p);
verifyEqual(tc, [t.lags t.ne t.nt t.window t.mh t.ns t.nn], [2 5 21 9 64 4 5 9]);
q = p; q.tdl_max_ns = 2000; q.rx_span_ns = 500;
t = rx_taps(q);
verifyEqual(tc, [t.lags t.ne t.nt t.window t.mh], [2 2 9 5 32 3]);
q = p; q.tdl_clip_ns = 2250;                            % the channel's clip does not move the receiver
verifyEqual(tc, rx_taps(q).nt, 9);
p.quiet_build = true; p.rx_sync = 'real';
mdl = 'UAV_GCS_Threat_Link';
C = {false, 'mrc', 'NT = 1;', 'MH = 0;'; false, 'mmse', 'NT = 1;', 'MH = 0;'; ...
     true, 'mrc', 'NT = 1;', 'NE = 21;'; true, 'mmse', 'NT = 9;', 'MH = 4;'};
for i = 1:size(C, 1)
    p.tdl = C{i, 1}; p.rx_combiner = C{i, 2};
    evalc('build_threat_model(p)');
    ch = sfroot().find('-isa', 'Stateflow.EMChart', 'Path', [mdl '/Rx']);
    verifyTrue(tc, contains(ch.Script, C{i, 3}) && contains(ch.Script, C{i, 4}));
    close_system(mdl, 0);
end
end

function test_receiver_delay_spread(tc)
% The real receiver on the delay line, three flights at 160 Hz: MRC over the antennas and
% the channel's lags with the linear MMSE equalizer keeps a clean link at K -5 dB and a
% 1 us RMS delay spread, and at the clip (2.25 us, the line's flat profile, 1.5 us), below
% 1e-3 at 12 dB; the MMSE receiver keeps a 16 dB jammer whose channel spreads 234 ns below
% 0.03 at 15 dB, and one that spreads 64 ns, nearly flat, about as well as the flat
% receiver on the flat channel at 6 dB (each frame keeps the space-time or the
% antennas-alone output by its pilots); a 30 dB jammer on the flat channel stays below
% 0.06, and one whose channel spreads 234 ns below 0.03 (the space-time sync finds the
% frame under it).
p = base_params(); p.quiet_build = true; p.rx_sync = 'real'; p.int_aoa_random = false; p.yaw_random = false;
p.corr_random = false; p.gcs_tracked = false; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false;
p.tdl = true; p.tdl_random = false;
mdl = 'UAV_GCS_Threat_Link';
q = p; q.active_threat = 'none'; q.rx_combiner = 'mrc'; q.rician_k = -5; q.tdl_ds_ns = [1000 0];
verifyLessThan(tc, link_ber(mdl, q, 12, 21:23, 20), 1e-3);
q.tdl_ds_ns = [2250 0];
verifyLessThan(tc, link_ber(mdl, q, 12, 21:23, 20), 1e-3);
q = p; q.active_threat = 'jamming'; q.jsr_db = 16; q.rx_combiner = 'mmse'; q.rician_k = 10; q.int_rician_k = 10;
q.tdl_ds_ns = [0 234];
verifyLessThan(tc, link_ber(mdl, q, 15, 21:23, 20), 0.03);
q.tdl_ds_ns = [0 64];
b64 = link_ber(mdl, q, 6, 21:23, 20);
q.tdl = false;
verifyLessThan(tc, b64, 1.5 * link_ber(mdl, q, 6, 21:23, 20));
q.jsr_db = 30;
verifyLessThan(tc, link_ber(mdl, q, 15, 21:23, 20), 0.06);
q.tdl = true; q.tdl_ds_ns = [0 234];
verifyLessThan(tc, link_ber(mdl, q, 15, 21:23, 20), 0.03);
end

function test_sync_flag(tc)
% Sync coherence and the sync-failure flag: on a clean link at 6 dB the training is found
% in every frame (coherence above p.sync_coh_min, no flag) and no frame is erased for the
% decoder (pilot error below p.erase_pilot_mse); with our signal absent from the air (the
% 'GCS' amplitude 0) every frame is flagged and erased, on the flat and the delay-line
% receivers alike. The clean frames coded (soft values, four frames per codeword) decode
% every packet, the CRC result on the second frame of each pair.
p = base_params(); p.quiet_build = true; p.rx_sync = 'real'; p.int_aoa_random = false; p.yaw_random = false;
p.corr_random = false; p.gcs_tracked = false; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false;
p.tdl_random = false; p.active_threat = 'none'; p.rician_k = 10;
mdl = 'UAV_GCS_Threat_Link';
C = {false, 'mrc', [0 0]; true, 'mmse', [234 0]};
for i = 1:size(C, 1)
    p.tdl = C{i, 1}; p.rx_combiner = C{i, 2}; p.tdl_ds_ns = C{i, 3};
    evalc('build_threat_model(p)');
    set_link_snr(mdl, 6 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
    link_seed(mdl, 31, 160);
    o = sim(mdl, 'StopTime', num2str(10 * p.frame_duration));
    F = extract_closed_loop_frames(o, p, 20);
    q = p; q.fec = true;                                         % the same frames coded: every packet decoded
    Fc = extract_closed_loop_frames(o, q, 20); n2 = 2 * floor(F.nf / 2);
    verifyEqual(tc, [Fc.ber(1:n2); Fc.crc_fail(2:2:n2), zeros(1, n2 / 2)], zeros(2, n2));
    verifyTrue(tc, all(isnan(Fc.crc_fail(1:2:n2))));
    verifyGreaterThan(tc, min(F.sync_coh(2:end)), p.sync_coh_min);
    verifyEqual(tc, F.sync_fail(2:end), zeros(1, F.nf - 1));
    verifyLessThan(tc, max(F.pilot_err(2:end)), p.erase_pilot_mse);
    verifyEqual(tc, F.erase(2:end), false(1, F.nf - 1));
    set_param([mdl '/GCS'], 'Value', '0');
    F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(10 * p.frame_duration)), p, 20);
    verifyEqual(tc, F.sync_fail, ones(1, F.nf));
    verifyEqual(tc, F.erase, true(1, F.nf));
    close_system(mdl, 0);
end
end

function test_adc_frontend(tc)
% Receive front end: the AGC puts full scale adc_backoff_db to 1 dB more above the rail
% RMS (1 dB gain steps); a tone within full scale is quantized with the SQNR of a uniform
% 12-bit quantizer (step^2 / 12 per rail); samples beyond full scale are clipped to the
% outermost level; 0 bits leave the samples unchanged. A burst 20 dB above the frame's
% level that starts after the AGC windows clips for the rest of the frame with the gain
% held; with the fast attack the gain steps down 32 samples (16 averaged, 16 waited) after
% the burst's first block, on the 1 dB grid bo_db above the burst's rail RMS, and only
% those samples clip; the attack leaves a steady frame unchanged.
rs = RandStream('mt19937ar', 'Seed', 3);
N = 4000; iq = 1:500; is = 501:1000;
u = 0.01 * exp(1j * 2*pi * 0.0123 * (0:N-1).') * [1 3];
[y, fs, clip] = adc_frontend(u, 12, 12, iq, is);
lv = 20*log10(fs ./ sqrt(mean(real(u).^2)));
verifyGreaterThanOrEqual(tc, lv, 12 - 1e-9);
verifyLessThan(tc, lv, 13);
verifyEqual(tc, clip, 0);
d = fs / 2^11;
sq = 10*log10(mean(abs(u).^2) ./ mean(abs(y - u).^2));
verifyEqual(tc, sq, 10*log10(mean(abs(u).^2) ./ (2 * d.^2 / 12)), 'AbsTol', 0.5);
verifyGreaterThan(tc, sq, 60);
v = u; v(2000, 1) = 10 * fs(1) * (1 + 1j);                 % far beyond full scale
[w, ~, clip] = adc_frontend(v, 12, 12, iq, is);
verifyEqual(tc, real(w(2000, 1)), fs(1) - d(1) / 2, 'AbsTol', 1e-12);
verifyEqual(tc, clip, 2 / (2 * numel(v)));
g = complex(randn(rs, N, 2), randn(rs, N, 2));
verifyEqual(tc, adc_frontend(g, 0, 12, iq, is), g);
verifyEqual(tc, adc_frontend(g, Inf, 12, iq, is), g);
verifyEqual(tc, adc_frontend(g, 12, 12, iq, is, 6), adc_frontend(g, 12, 12, iq, is));   % steady: no step
b = g; k0 = is(end) + 1 + 16 * 63; b(k0:end, :) = 10 * b(k0:end, :);   % +20 dB from a block start
[~, ~, ch] = adc_frontend(b, 12, 12, iq, is);
[yb, fb, ca] = adc_frontend(b, 12, 12, iq, is, 6);
verifyGreaterThan(tc, ch, 0.05);
cl = abs(real(b)) >= fb | abs(imag(b)) >= fb;                     % rails beyond the final full scale
verifyLessThan(tc, mean(cl(k0 + 32:end, :), 'all'), 1e-3);
verifyLessThan(tc, ca, 32 / N);
lv = 20*log10(fb ./ sqrt(mean(real(b(k0:end, :)).^2)));
verifyGreaterThan(tc, lv, 11); verifyLessThan(tc, lv, 14);
ok = ~cl(k0 + 32:end, :);
e = abs(real(yb(k0 + 32:end, :) - b(k0 + 32:end, :)));
verifyLessThanOrEqual(tc, max(e(ok)), max(fb) / 2^11 / 2 + 1e-12);   % half a step off, at the new gain
end

function test_power_cap(tc)
% The licence-exempt density cap of 10 dBm in any 1 MHz (ETSI EN 300 328) on our RRC
% signal: 95.5% of its power in the central 1 MHz, so 10.20 dBm; the AD9361-class radio
% steps up by its largest 0.25 dB step under it, +4.0 dB to 10.0 dBm e.i.r.p.; on the omni
% its 7.5 dBm CW output, less our waveform's peak-to-average ratio (4-6 dB for RRC QPSK at
% a 0.25 roll-off; no lower than the model's own transmit filter shows), binds first. The
% share also from the transmit filter's own spectrum, and one frame per cycle within the
% standard's limits for non-adaptive equipment.
p = base_params();
[cap, share] = eirp_cap_dbm(10, 0.25, 1e6);
verifyEqual(tc, share, 0.75 + 2 * (0.25/4 + 0.25/(2*pi)), 'AbsTol', 1e-12);
verifyEqual(tc, cap, 10.20, 'AbsTol', 0.01);
verifyEqual(tc, p.gcs_eirp_cap_dbm, cap, 'AbsTol', 1e-12);
verifyEqual(tc, power_step_db(p), 4.0, 'AbsTol', 1e-12);
verifyEqual(tc, p.gcs_pt_dbm + p.gcs_ant_dbi + power_step_db(p), 10.0, 'AbsTol', 1e-12);
N = 2^16; os = 64;
H = abs(fft(rcosdesign(p.rolloff, 40, os, 'sqrt'), N)).^2;
f = (0:N-1) / N * os * p.symbol_rate; f = min(f, os * p.symbol_rate - f);
verifyEqual(tc, sum(H(f <= 0.5e6)) / sum(H), share, 'AbsTol', 2e-3);
q = p; q.gcs_ant_dbi = p.gcs_omni_dbi;
verifyEqual(tc, power_step_db(q), floor((p.gcs_pmax_dbm - p.gcs_papr_db - p.gcs_pt_dbm) / 0.25) * 0.25, 'AbsTol', 1e-12);
verifyEqual(tc, p.gcs_papr_db, papr_db(p));
verifyTrue(tc, p.gcs_papr_db > 4 && p.gcs_papr_db < 6);
txf = comm.RaisedCosineTransmitFilter('RolloffFactor', p.rolloff, 'FilterSpanInSymbols', p.filter_span, ...
    'OutputSamplesPerSymbol', p.sps);
y = txf(pskmod(randi(RandStream('mt19937ar', 'Seed', 2), [0 3], 4096, 1), 4, pi/4));
a = abs(y(p.filter_span * p.sps + 1:end)).^2;
verifyLessThanOrEqual(tc, 10*log10(max(a) / mean(a)), p.gcs_papr_db + 0.3);
o = rmfield(p, {'gcs_pmax_dbm', 'gcs_step_db'}); o.cm_power_db = 6; o.gcs_eirp_cap_dbm = 10 + 10*log10(1.25);
verifyEqual(tc, power_step_db(o), 10*log10(1.25) + 4, 'AbsTol', 1e-12);    % without the radio fields: its next step under the cap
ton = p.air_symbols / p.symbol_rate;
verifyLessThanOrEqual(tc, ton, 10e-3);                                       % Tx-sequence
verifyGreaterThanOrEqual(tc, p.cycle_s - ton, max(ton, 3.5e-3));             % Tx-gap
verifyLessThanOrEqual(tc, 10^((p.gcs_eirp_cap_dbm - 20) / 10) * ton / p.cycle_s, 0.1);   % medium utilisation
end

function test_jam_timing(tc)
% Gated jammers per flight, from the flight's own 'jam' stream: the sweep period uniform
% in 20-83.5 ms, its phase in [0, T), the burst phase in [0, 1); the noise bursts half the
% flights Marti et al.'s sparse jammer J4 at 20%, half Xu et al.'s random jammer at a duty
% uniform in 50-77.5%; fixed: the shortest period at phase 0, Xu et al.'s 50%. The sweeper
% covers our channel for (4 + 1.25) MHz / 1 GHz/s = 5.25 ms of each sweep; with frequency
% diversity on a carrier 25 MHz away never on both at once, on one 2 MHz away from 2 ms on.
p = base_params();
verifyEqual(tc, [p.burst_duty_range p.burst_j4], [0.5 0.775 0.2 0.5]);
W = cell2mat(arrayfun(@(s) jam_timing(s, p.sweep_period_s, p.burst_duty_range, p.burst_j4), (1:4000)', 'UniformOutput', false));
verifyTrue(tc, all(W(:, 1) >= 20e-3 & W(:, 1) <= 83.5e-3));
verifyTrue(tc, all(W(:, 2) >= 0 & W(:, 2) < W(:, 1) & W(:, 3) >= 0 & W(:, 3) < 1));
j4 = W(:, 4) == 0.2;
verifyTrue(tc, all(j4 | (W(:, 4) >= 0.5 & W(:, 4) <= 0.775)));   % Marti et al.'s 20%, or Xu et al.'s 50% to 77.5%
verifyEqual(tc, mean(j4), 0.5, 'AbsTol', 0.03);
verifyEqual(tc, mean(W(~j4, 4)), 0.6375, 'AbsTol', 0.01);
verifyEqual(tc, mean(W(:, 1)), mean(p.sweep_period_s), 'AbsTol', 1e-3);
u = rand(seed_stream(17, 'jam'), 1, 4);
T = 20e-3 + 63.5e-3 * u(1);
a = 0.2; if u(4) >= 0.5, a = 0.5 + 0.275 * (u(4) - 0.5) / 0.5; end
w = [T, T * u(2), u(3), a];
verifyEqual(tc, jam_timing(17, p.sweep_period_s, p.burst_duty_range, p.burst_j4), w, 'AbsTol', 1e-15);
d = flight_draws(17, 100, p);
verifyEqual(tc, d.jam, w, 'AbsTol', 1e-15);
p.jam_timing_random = false;
d = flight_draws(17, 100, p);
verifyEqual(tc, d.jam, [20e-3 0 0 0.5]);
verifyEqual(tc, sweep_window_s(p), [0 5.25e-3], 'AbsTol', 1e-15);
p.sweep_fdiv = true;
g = sweep_window_s(p);
verifyGreaterThanOrEqual(tc, g(1), g(2));
p.fdiv_spacing_hz = 2e6;
verifyEqual(tc, sweep_window_s(p), [2e-3 5.25e-3], 'AbsTol', 1e-15);
verifyEqual(tc, threat_active('sweeping_jammer', [0 0.05 0.1 1]), [false false true true]);   % labels as the WLAN's
end

function test_sweep_hit_share(tc)
% The sweeping jammer counts in about 13% of the frames (Liu et al.'s 5.25 ms window per
% 20-83.5 ms sweep): the share the frames of seeded flights, a cycle apart on the channel
% clock, have with at least 10% of their air time inside the window; the dataset flies its
% cells 1/share times the sub-runs. Without idle sensing (with it: test_threat_active_cycle).
p = base_params(); p.idle_rssi_hz = 0;
h = sweep_hit_share(p);
verifyGreaterThan(tc, h, 0.10); verifyLessThan(tc, h, 0.16);
g = sweep_window_s(p); ta = p.air_symbols / p.symbol_rate;
J = cell2mat(arrayfun(@(x) jam_timing(x, p.sweep_period_s), (1:4000)', 'UniformOutput', false));
t = (0:19) * p.cycle_s + linspace(0, ta, 200)';                  % air time of 20 frames
on = zeros(4000, 20);
for i = 1:4000
    u = mod(t + J(i, 2), J(i, 1));
    on(i, :) = mean(u >= g(1) & u < g(2), 1);
end
verifyEqual(tc, mean(on(:) >= 0.1), h, 'AbsTol', 0.01);
verifyEqual(tc, round(6 / h), 45, 'AbsTol', 3);
end

function test_receiver_coherence_tdl(tc)
% With the delay line, the production channel, the quiet slot of a jammer at a low
% trained level (4 dB) is still more coherent than the clean link's on the same five
% flights.
p = base_params(); p.quiet_build = true; p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false;
p.gcs_tracked = false; p.seed = 11; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false;
p.tdl = true;
mdl = 'UAV_GCS_Threat_Link';
CS = 11:15; coh = zeros(2, numel(CS)); thr = {'none', 'jamming'};
for j = 1:2
    p.active_threat = thr{j}; p.jsr_db = 4;
    evalc('build_threat_model(p)');
    set_link_snr(mdl, 12 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
    for k = 1:numel(CS)
        link_seed(mdl, CS(k), 160);
        F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(10 * p.frame_duration)), p, 20);
        coh(j, k) = mean(F.coh, 'omitnan');
    end
    close_system(mdl, 0);
end
verifyGreaterThan(tc, mean(coh(2, :)) - mean(coh(1, :)), 0.10);
end

function test_gated_jammers(tc)
% In the model, on the channel clock (frames 20 ms apart): the sweeping jammer is on the
% samples whose time falls in its window of the sweep, with the flight's period and phase
% of the 'Gate' block, so a frame is hit whole, in part or not at all, and its on-air
% share is the share of the window; the frames outside are clean. With frequency
% diversity (25 MHz) it never hits, and with FEC every frame of a run with the pools'
% stop time (pool_cell.m) carries a whole packet. The noise bursts start on when the
% flight's draw gate(3) is below its duty gate(4), off otherwise (six flights each).
p = base_params(); p.quiet_build = true; p.active_threat = 'sweeping_jammer'; p.jsr_db = 16; p.seed = 11;
p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false; p.gcs_tracked = false; p.k_random = false;
p.gcs_aoa_random = false; p.body_random = false; p.wobble_random = false; p.jam_timing_random = false;
mdl = 'UAV_GCS_Threat_Link'; nfr = 8; gate = [25e-3 0.2e-3 0 0.5];
fs = p.symbol_rate * p.sps; ns = p.air_symbols * p.sps;
t = (0:ns-1)' / fs + (0:nfr-1) * round(p.cycle_s * fs) / fs;
for fdiv = [false true]
    q = p;
    if fdiv, q = apply_countermeasure(p, 'sweeping_jammer', 'freq_diversity+fec_interleave'); end
    evalc('build_threat_model(q)');
    set_link_snr(mdl, 15 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
    link_seed(mdl, 11, 160);
    set_param([mdl '/Gate'], 'Value', mat2str(gate));
    F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str((nfr - 1) * p.frame_duration)), q, 20);   % frames at 0 .. stop
    g = sweep_window_s(q); ph = mod(t + gate(2), gate(1));
    a = mean(ph >= g(1) & ph < g(2), 1);
    verifyEqual(tc, F.nf, nfr);
    verifyEqual(tc, F.act, a, 'AbsTol', 1e-9);
    if fdiv
        verifyEqual(tc, F.act, zeros(1, nfr));
        verifyEqual(tc, F.ber, zeros(1, nfr));
    else
        verifyEqual(tc, [nnz(a == 1), nnz(a == 0), nnz(a > 0 & a < 1)], [2 5 1]);
        verifyGreaterThan(tc, min(F.ber(a == 1)), 1e-2);
        verifyLessThan(tc, mean(F.ber(a == 0)), 1e-3);
    end
    close_system(mdl, 0);
end
p.active_threat = 'noise_burst';
evalc('build_threat_model(p)');
set_link_snr(mdl, 30 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
link_seed(mdl, 11, 160);
pw = zeros(6, 2);
for s = 1:6
    for k = 1:2
        link_seed(mdl, 10 + s, 160);
        set_param([mdl '/Gate'], 'Value', mat2str([20e-3 0 0.9 * (k - 1) 0.5]));
        out = sim(mdl, 'StopTime', num2str(2 * p.frame_duration));
        Y = out.get('Rx_IQ');
        pw(s, k) = mean(abs(Y(1, :, 1)).^2);    % the first sample: a burst on (0 < 0.5) or a sleep (0.9 >= 0.5)
    end
end
ps = thermal_nv(p) * 10^(30 / 10) * p.bits_per_symbol / p.sps;   % our signal's power per sample at 30 dB
verifyGreaterThan(tc, min(pw(:, 1)), ps);                        % the burst: 16 dB over our signal in band
verifyLessThan(tc, mean(pw(:, 2)), 3 * thermal_nv(p));           % the sleep: the quiet slot's noise
close_system(mdl, 0);
end

function test_fec_packets(tc)
% FEC: one codeword per 1000 + 32-bit packet (2064 coded bits) spread over four frames, one
% packet per frame pair: every channel bit of the run carries one coded bit, every frame
% 516 bits of each of two packets, a packet's four frames are the two pairs up to the one
% it ends on, cyclic over the run. A clean run decodes every frame; both frames of a pair
% carry its packet's BER and error, in steps of 1/1032, and only the second its CRC result
% (decoded there). A frame the receiver flags is erased: one of the four frames of a
% codeword, even jammed whole, still decodes, unflagged it does not unless its soft
% values carry its low reliability; two flagged frames
% of one pair do not (half of each codeword), also across the run's wrap. Scattered errors
% are repaired, a burst only when the receiver sees it (erased by energy). A last frame
% without its pair, and a run shorter than a codeword, is NaN. Two frames per codeword:
% one flagged frame loses its packet.
p = base_params(); L = frame_layout(p); bpf = p.frame_length; nf = 20; d = p.filter_span / 2;
verifyEqual(tc, p.fec_frames, 4);
rs = RandStream('mt19937ar', 'Seed', 3);
tx = randi(rs, [0 1], nf * bpf, 1);
iq = ones(L.air * p.sps, nf);
[b, f, c, map] = fec_packets(tx, tx, iq, p, nf);
verifyEqual(tc, sort(map(:)), (1:nf * bpf)');                          % every channel bit once
fm = ceil(map / bpf);                                                    % frame of every coded bit
for k = 1:nf / 2
    verifyEqual(tc, accumarray(fm(:, k), 1, [nf 1])', 516 * ismember(1:nf, mod(2*k - 4 + (0:3), nf) + 1));
end
verifyEqual(tc, [b; f], zeros(2, nf));
verifyEqual(tc, c(2:2:nf), zeros(1, nf / 2));
verifyTrue(tc, all(isnan(c(1:2:nf))));
verifyEqual(tc, [crc32_fail(tx(1:1000), zeros(bpf, 1)), crc32_fail(tx(1:1000), [1; zeros(bpf - 1, 1)])], [0 1]);
rx = tx;
i1 = map(randperm(rs, 2 * bpf, 10), 2); rx(i1) = 1 - rx(i1);           % packet 2: scattered errors
rx(6*bpf + (1:bpf)) = 1 - rx(6*bpf + (1:bpf));                           % frame 7 inverted whole
er = false(1, nf); er(7) = true;
verifyEqual(tc, fec_packets(tx, rx, iq, p, nf, er), zeros(1, nf));       % erased: packets 4 and 5 decode
rel = ones(nf * bpf, 1); rel(6*bpf + (1:bpf)) = 0.01;                    % or entered with their low reliability
verifyEqual(tc, fec_packets(tx, rx, iq, p, nf, [], rel), zeros(1, nf));
[b, f, c] = fec_packets(tx, rx, iq, p, nf);
verifyEqual(tc, b([1:6 11:nf]), zeros(1, nf - 4));
verifyGreaterThan(tc, b([7 9]), [0 0]);                                  % unflagged: both packets lost
verifyEqual(tc, [f(7) f(8) c(8) b(8)], [1 1 1 b(7)]);
verifyTrue(tc, isnan(c(7)));
verifyEqual(tc, b(7) * bpf, round(b(7) * bpf), 'AbsTol', 1e-9);
rx2 = tx; rx2(18*bpf + (1:2*bpf)) = randi(rs, [0 1], 2*bpf, 1);         % pair 10 jammed, flagged
er2 = false(1, nf); er2([19 20]) = true;
b2 = fec_packets(tx, rx2, iq, p, nf, er2);
verifyEqual(tc, b2(3:18), zeros(1, 16));
verifyGreaterThan(tc, b2([1 19]), [0 0]);                                % packet 1 starts on the run's last pair
s = 101:250;                                                             % 150 data symbols of frame 7, random bits
k = 6*bpf + reshape([2*s - 1; 2*s], [], 1);
rx3 = tx; rx3(k) = randi(rs, [0 1], numel(k), 1);
rx3(map(randperm(rs, 2 * bpf, 60), 4)) = randi(rs, [0 1], 60, 1);      % and noise on packet 4
iq3 = iq;
for m = L.idx_data(s)' + d
    iq3((m-1)*p.sps + 1:m*p.sps, 7) = sqrt(10);                         % 10 dB above the rest: erased
end
verifyEqual(tc, fec_packets(tx, rx3, iq3, p, nf), zeros(1, nf));
b4 = fec_packets(tx(1:19*bpf), tx(1:19*bpf), iq(:, 1:19), p, 19);
verifyEqual(tc, b4(1:18), zeros(1, 18));
verifyTrue(tc, isnan(b4(19)));
verifyTrue(tc, all(isnan(fec_packets(tx(1:3*bpf), tx(1:3*bpf), iq(:, 1:3), p, 3))));
q = p; q.fec_frames = 2;
b5 = fec_packets(tx, rx2, iq, q, nf, er2);
verifyEqual(tc, b5(1:18), zeros(1, 18));
verifyGreaterThan(tc, b5(19), 0);
b6 = fec_packets(tx, tx, iq, q, nf, er);
verifyEqual(tc, b6([1:6 9:nf]), zeros(1, nf - 2));
verifyGreaterThan(tc, b6(7), 0);
end

function test_bit_reliability(tc)
% The reliability of every bit sits on its own rail of the Gray-mapped pi/4 QPSK symbol
% (pskmod): the first bit on Im(conj(g) z), the second on Re(conj(g) z), g the block's gain.
% A symbol pushed onto the real axis leaves its first bit uncertain, one pushed onto the
% imaginary axis its second; the signs of the rails give pskdemod's bits.
p = struct('frame_length', 1032);
rs = RandStream('mt19937ar', 'Seed', 3);
b = randi(rs, [0 1], p.frame_length, 1);
s = pskmod(b, 4, pi/4, 'gray', 'InputType', 'bit');
g = 0.7 * exp(1j * 0.4);
z = g * s + 0.02 * complex(randn(rs, size(s)), randn(rs, size(s)));
k1 = 40; k2 = 300;
z(k1) = g * real(s(k1)) * (1 + 0.01j);                         % Im of conj(g) z near 0
z(k2) = g * 1j * imag(s(k2)) * (1 + 0.01j);                    % Re of conj(g) z near 0
r = bit_reliability(z, p);
verifyEqual(tc, size(r), [p.frame_length, 1]);
verifyLessThan(tc, r(2*k1 - 1), 0.05 * r(2*k1));
verifyLessThan(tc, r(2*k2), 0.05 * r(2*k2 - 1));
y = conj(g) * z; k = setdiff(1:numel(s), [k1 k2]);
hb = reshape([imag(y(:)) < 0, real(y(:)) < 0]', [], 1);       % first bit from Im, second from Re
verifyEqual(tc, hb([2*k - 1, 2*k]), logical(b([2*k - 1, 2*k])));
d = pskdemod(z, 4, pi/4, 'gray', 'OutputType', 'bit');
verifyEqual(tc, d([2*k - 1, 2*k]), b([2*k - 1, 2*k]));
end

function test_fec_rx_switch(tc)
% The decoder switch (profile.json fec_rx, fec_rx_config.m): an absent file or field states
% none, "d78" the D78 rules, a JSI struct its chosen values (frame c with thr and flag_clean);
% a struct without a value or with one out of range is refused. The D78 rules and an unstated
% decoder leave the params as they are, so profile 1's pools, keys and identity stay; the JSI
% decoder enters the params, the policy pools (PP.fec_rx, the model tag) and, from the policy
% pools, the check and clean pools. A full C1p refuses without a stated decoder.
f = [tempname '.json'];
verifyEmpty(tc, fec_rx_config(f));
wr = @(t) write_text(f, t);
wr('{"profile":"profile 3","n_rx":4}'); verifyEmpty(tc, fec_rx_config(f));
wr('{"n_rx":4,"fec_rx":"d78"}'); verifyEqual(tc, fec_rx_config(f), struct('mode', 'd78'));
js = ['{"fec_rx":{"mode":"jsi","rev":"D99","q":0.05,"c":4.6,"h":1,"erase_sym":true,"frame":"c","thr":0.85,' ...
    '"flag_clean":0.009}}'];
wr(js); R = fec_rx_config(f);
verifyEqual(tc, R, struct('mode', 'jsi', 'rev', 'D99', 'q', 0.05, 'c', 4.6, 'h', 1, 'erase_sym', true, 'frame', 'c', ...
    'thr', 0.85, 'flag_clean', 0.009));
wr(strrep(js, '"frame":"c","thr":0.85,"flag_clean":0.009', '"frame":"b"')); Rb = fec_rx_config(f);
verifyTrue(tc, isnan(Rb.thr) && isnan(Rb.flag_clean) && strcmp(Rb.frame, 'b'));
for bad = {strrep(js, '"c":4.6,', ''), strrep(js, '"frame":"c"', '"frame":"d"'), strrep(js, '"h":1', '"h":2'), ...
        strrep(js, ',"thr":0.85', ''), strrep(js, '"erase_sym":true', '"erase_sym":1'), '{"fec_rx":"jsi"}', ...
        strrep(js, '"q":0.05', '"q":0.6'), strrep(js, '"rev":"D99",', '')}
    wr(bad{1}); verifyError(tc, @() fec_rx_config(f), 'fec_rx_config:value', bad{1});
end
delete(f);
p = struct('n_rx', 3, 'fec_frames', 4);
verifyEqual(tc, fec_rx_on(p, []), p);
verifyEqual(tc, fec_rx_on(p, struct('mode', 'd78')), p);
q = fec_rx_on(p, R); verifyEqual(tc, q.fec_rx, R);
verifyEqual(tc, fec_rx_of(p), struct('mode', 'd78'));
verifyEqual(tc, fec_rx_of(struct('fec_rx', struct('mode', 'd78'))), struct('mode', 'd78'));
verifyEqual(tc, fec_rx_of(q), R);
src = fileread(which('build_policy_pools'));
verifyNotEmpty(tc, strfind(src, 'MODEL_TAG = ''v7-D89'';'));
verifyNotEmpty(tc, strfind(src, 'FRX = fec_rx_config();'));
verifyNotEmpty(tc, strfind(src, 'error(''build_policy_pools:fec_rx'''));
verifyNotEmpty(tc, strfind(src, 'if ~(exist(''SMOKE'', ''var'') && SMOKE)'));
verifyNotEmpty(tc, strfind(src, 'TAG = MODEL_TAG; if strcmp(FRX.mode, ''jsi''), TAG = [MODEL_TAG ''+'' FRX.rev]; end'));
verifyNotEmpty(tc, strfind(src, '''model_tag'', TAG, ''fec_rx'', FRX'));
verifyNotEmpty(tc, strfind(src, 'strcmp(Lo.PP.model_tag, TAG)'));
verifyNotEmpty(tc, strfind(src, 'p0 = fec_rx_on(p0, FRX);'));
for g = {'build_check_pools', 'build_clean_test_pools'}
    verifyNotEmpty(tc, strfind(fileread(which(g{1})), 'PRX = fec_rx_of(PP);'), g{1});
end
verifyNotEmpty(tc, strfind(fileread(which('build_clean_test_pools')), '&& isequal(fec_rx_of(Cx.CT), PRX)'));
for g = {'map_survivability_boundary', 'experiment_survivability_options', 'threat_gallery'}
    verifyNotEmpty(tc, strfind(fileread(which(g{1})), 'p0 = fec_rx_on(p0, fec_rx_config());'), g{1});
end
verifyNotEmpty(tc, strfind(fileread(which('rekey_pools')), '''fec_frames'', ''fec_rx'''));
end

function test_jsi_floor(tc)
% The quiet-symbol floor of a codeword (jsi_floor.m) on exponential residuals of unit variance:
% clean, under the random jammer at duty 0.5 and 0.775 (30 dB over the floor), under J4 with
% the RRC leaks of its bursts on their neighbours (0.068, 0.0073, 0.0013 of the burst at 1, 2
% and 3 symbols), which leave few symbols at the thermal floor, and a continuous interferer,
% which the floor follows. The q-quantile alone sits about 1/f too high with a share f of
% clean symbols; the truncated refinement removes that.
rs = RandStream('mt19937ar', 'Seed', 5); n = 2064; q = 0.05;
ex = @(v) -log(rand(rs, n, 1)) .* v;
verifyEqual(tc, jsi_floor(ex(ones(n, 1)), q), 1, 'RelTol', 0.15);
for d = [0.5 0.775]
    r = ex(1 + 1000 * (rand(rs, n, 1) < d));
    verifyEqual(tc, jsi_floor(r, q), 1, 'RelTol', 0.25, sprintf('random %.3f', d));
    x = sort(r);
    if d > 0.7, verifyGreaterThan(tc, x(ceil(q * n)) / -log(1 - q), 3.5); end   % the quantile alone
end
lk = [0.0013 0.0073 0.068 0.847 0.068 0.0073 0.0013];
v = 1 + 1000 * conv(double(rand(rs, n + 6, 1) < 0.2), lk', 'valid');
s0 = jsi_floor(ex(v), q);
verifyGreaterThan(tc, s0, 0.8); verifyLessThan(tc, s0, 2.5);
verifyEqual(tc, jsi_floor(ex(50 * ones(n, 1)), q), 50, 'RelTol', 0.15);
verifyEqual(tc, jsi_floor([NaN; Inf], q), eps);
end

function test_jsi_inputs(tc)
% Per-symbol jammer state information (jsi_inputs.m): every data symbol's residual about its
% block's gain, the median of z conj(s) over the block, twice (one per bit); num the
% magnitudes of conj(g) z on the two rails; h = 1 averages each residual with its neighbours
% in the frame. On a clean frame num over the block's mean residual is bit_reliability.m's
% reliability within the gain estimates' difference; a 30 dB burst on a fifth of the symbols
% leaves the clean symbols' residuals where they were (a block mean gain would not).
p = struct('frame_length', 1032); nd = 516; B = 32;
rs = RandStream('mt19937ar', 'Seed', 7);
b = randi(rs, [0 1], 2 * p.frame_length, 1);
s = reshape(pskmod(b, 4, pi/4, 'gray', 'InputType', 'bit'), nd, 2);
g = 0.8 * exp(1j * 0.3);
z = g * s + 0.05 * complex(randn(rs, nd, 2), randn(rs, nd, 2));
J0 = jsi_inputs(z, p, 0); J1 = jsi_inputs(z, p, 1);
verifyEqual(tc, size(J0.num), [2 * p.frame_length, 1]);
verifyEqual(tc, J0.res(1:2:end), J0.res(2:2:end));
r = reshape(J0.res(1:2:end), nd, 2); w = reshape(J0.num, 2, nd, 2);
nb = floor(nd / B); es = zeros(nd, 2);
for f = 1:2
    zs = (sign(real(z(:, f))) + 1j * sign(imag(z(:, f)))) / sqrt(2);
    for k = 1:nb
        i = (k-1)*B + 1 : k*B; if k == nb, i = (k-1)*B + 1 : nd; end
        y = z(i, f) .* conj(zs(i)); gk = complex(median(real(y)), median(imag(y)));
        verifyEqual(tc, r(i, f), abs(z(i, f) - gk * zs(i)).^2, 'RelTol', 1e-12);
        v = 2 * sqrt(2) * conj(gk) * z(i, f);
        verifyEqual(tc, squeeze(w(:, i, f)), [abs(imag(v)), abs(real(v))]', 'RelTol', 1e-12);
        es(i, f) = mean(r(i, f));
    end
end
verifyEqual(tc, median(J0.num ./ repelem(es(:), 2) ./ bit_reliability(z, p)), 1, 'AbsTol', 0.05);
verifyEqual(tc, reshape(J1.res_h(1:2:end), nd, 2), movmean(r, 3), 'RelTol', 1e-12);
hit = rand(rs, nd, 2) < 0.2;
zb = z; zb(hit) = zb(hit) + 0.8 * sqrt(1000 / 2) * complex(randn(rs, nnz(hit), 1), randn(rs, nnz(hit), 1));
rb = reshape(jsi_inputs(zb, p, 0).res(1:2:end), nd, 2);
verifyLessThan(tc, median(rb(~hit)), 2 * median(r(~hit)));
verifyGreaterThan(tc, mean(rb(hit)), 100 * median(r(:)));
end

function test_fec_packets_jsi(tc)
% The JSI decoder (fec_packets.m with J; closed_loop_truth.m with p.fec_rx). A clean run
% decodes every packet under every variant. J4 bursts (a fifth of the data symbols, 30 dB) in
% the combiner output (MRC): the JSI decoder decodes every packet, the D78 rules, whose
% antenna-1 energy test widened by 11 symbols erases about 91% of the bits, lose them. The
% same bursts on antenna 1 with a combiner output the MMSE null cleaned: the JSI decoder
% decodes and flags about the clean rate, the D78 rules erase the clean symbols and lose the
% packets. Whole frames: a confidently wrong frame (a rotated estimate) with a high pilot
% error costs packets under 'b' and is erased by 'a' and 'c'; the same frame with bursts on
% 30% of its symbols stays symbol-wise under 'c' (a burst frame) and is erased under 'a'.
% Without p.fec_rx closed_loop_truth.m gives the D78 result, and fec_packets.m's D78 path is
% the parent commit's (lect-kpi 8b396e6) bit for bit.
p = base_params(); Lf = frame_layout(p); bpf = p.frame_length; nd = bpf / 2; nf = 20; d = p.filter_span / 2;
rs = RandStream('mt19937ar', 'Seed', 11);
tx = randi(rs, [0 1], nf * bpf, 1);
s = reshape(pskmod(tx, 4, pi/4, 'gray', 'InputType', 'bit'), nd, nf);
g = 0.9 * exp(1j * 0.2); sg = abs(g) * sqrt(10^(-12/10) / 2);          % Es/N0 12 dB
burst = @(m) abs(g) * sqrt(1000 / 2) * complex(randn(rs, m, 1), randn(rs, m, 1));
zc = g * s + sg * complex(randn(rs, nd, nf), randn(rs, nd, nf));
hit = rand(rs, nd, nf) < 0.2;
zb = zc; zb(hit) = zb(hit) + burst(nnz(hit));
dm = @(z) pskdemod(z(:), 4, pi/4, 'gray', 'OutputType', 'bit');
iq = ones(Lf.air * p.sps, nf); iqb = iq;                                % antenna 1 with the bursts' energy
[k, f] = find(hit);
for i = 1:numel(k)
    m = Lf.idx_data(k(i)) + d;
    if m <= Lf.air, iqb((m-1)*p.sps + 1:m*p.sps, f(i)) = sqrt(1000); end
end
R0 = struct('mode', 'jsi', 'rev', 'test', 'q', 0.05, 'c', 4.6, 'h', 0, 'erase_sym', true, 'frame', 'b', 'thr', 0.8, ...
    'flag_clean', 0.02);
z0 = zeros(1, nf); r0 = dm(zc);
for fr = {'a', 'b', 'c'}
    for es = [false true]
        for h = [0 1]
            R = R0; R.frame = fr{1}; R.erase_sym = es; R.h = h;
            verifyEqual(tc, fec_packets(tx, r0, iq, p, nf, false(1, nf), [], jsi_for(zc, p, R, z0)), zeros(1, nf), ...
                sprintf('clean %s %d %d', fr{1}, es, h));
        end
    end
end
rb = dm(zb);
verifyGreaterThan(tc, nnz(rb ~= tx), 0.05 * numel(tx));
verifyEqual(tc, fec_packets(tx, rb, iq, p, nf, [], [], jsi_for(zb, p, R0, z0)), zeros(1, nf));
verifyGreaterThan(tc, nnz(fec_packets(tx, rb, iqb, p, nf, [], bit_reliability(zb, p)) > 0), nf / 2);
J = jsi_for(zc, p, R0, z0);
verifyEqual(tc, fec_packets(tx, r0, iqb, p, nf, [], [], J), zeros(1, nf));
verifyLessThan(tc, mean(J.res_h > R0.c * jsi_floor(J.res, R0.q)), 0.03);
verifyGreaterThan(tc, nnz(fec_packets(tx, r0, iqb, p, nf, [], bit_reliability(zc, p)) > 0), nf / 2);
zr = zc; zr(:, 7) = -zc(:, 7);                                         % frame 7: confident and wrong
pe = z0; pe(7) = 2; er7 = false(1, nf); er7(7) = true;
R = R0; R.frame = 'b';
verifyGreaterThan(tc, max(fec_packets(tx, dm(zr), iq, p, nf, er7, [], jsi_for(zr, p, R, pe))), 0);
R.frame = 'a';
verifyEqual(tc, fec_packets(tx, dm(zr), iq, p, nf, er7, [], jsi_for(zr, p, R, pe)), zeros(1, nf));
R.frame = 'c';
verifyEqual(tc, fec_packets(tx, dm(zr), iq, p, nf, [], [], jsi_for(zr, p, R, pe)), zeros(1, nf));
hq = rand(rs, nd, 1) < 0.3;
zw = zr; zw(hq, 7) = zw(hq, 7) + burst(nnz(hq));                        % and 30% of it jammed
verifyGreaterThan(tc, max(fec_packets(tx, dm(zw), iq, p, nf, [], [], jsi_for(zw, p, R, pe))), 0);
R.frame = 'a';
verifyEqual(tc, fec_packets(tx, dm(zw), iq, p, nf, er7, [], jsi_for(zw, p, R, pe)), zeros(1, nf));
T = struct('tx_al', tx, 'rx_al', rb, 'iq', iqb, 'zc', zb, 'delay_bits', 0, 'nf', nf, 'erase', er7, 'pilot_err', pe);
q = p; q.fec = true;
[b1, f1, c1] = closed_loop_truth(T, q);
[b2, f2, c2] = fec_packets(tx, rb, iqb, q, nf, er7, bit_reliability(zb, q));
verifyTrue(tc, isequaln({b1, f1, c1}, {b2, f2, c2}));
qj = q; qj.fec_rx = R0; qj.fec_rx.frame = 'a';
[b5, f5, c5] = closed_loop_truth(T, qj);
[b6, f6, c6] = fec_packets(tx, rb, iqb, qj, nf, er7, [], jsi_for(zb, qj, qj.fec_rx, pe));
verifyTrue(tc, isequaln({b5, f5, c5}, {b6, f6, c6}));
dp = parent_copy(tc, 'code/link/fec_packets.m', '8b396e6');
addpath(dp, '-begin'); clear fec_packets
cl0 = onCleanup(@() fixture_off(dp, 'fec_packets')); %#ok<NASGU>
verifyEqual(tc, which('fec_packets'), fullfile(dp, 'fec_packets.m'));
[b3, f3, c3] = fec_packets(tx, rb, iqb, q, nf, er7, bit_reliability(zb, q));
b4 = fec_packets(tx, r0, iqb, q, nf);
fixture_off(dp, 'fec_packets');
verifyTrue(tc, isequaln({b1, f1, c1}, {b3, f3, c3}));
verifyTrue(tc, isequaln(b4, fec_packets(tx, r0, iqb, q, nf)));
end

function test_jsi_tails(tc)
% No widening (fec_packets.m JSI): a J4 burst's RRC tails at the matched filter output (shares
% of its in-band energy at offsets 0 to 4: 0.847, 0.068, 0.0073, 0.0013, 0.0002; roll-off 0.25,
% span 10) raise its neighbours' residuals by their own leak, so each neighbour is flagged as
% often as its variance over the floor says, e^(-c floor / variance): at 4 dB the next symbol
% now and then, at 30 dB the third one as well. Thermal variance 1, Es/N0 12 dB.
rs = RandStream('mt19937ar', 'Seed', 9); n = 40000; c = 4.6; lk = [0.847 0.068 0.0073 0.0013 0.0002];
for L = [4 16 30]
    Jb = 10^(L / 10) * 10^(12 / 10);                      % a burst over the thermal variance
    b = rand(rs, n + 8, 1) < 0.2;
    v = 1 + Jb * conv(double(b), [lk(end:-1:2) lk]', 'valid');
    r = -log(rand(rs, n, 1)) .* v;
    s0 = jsi_floor(r, 0.05);
    bc = b(5:end-4);                                     % the bursts aligned with r
    iso = find(bc & movsum(double(bc), 9) == 1);         % no other burst within 4 symbols
    iso = iso(iso > 4 & iso <= n - 4);
    verifyGreaterThan(tc, numel(iso), 500);
    for m = 1:3
        got = mean(r(iso + m) > c * s0);
        want = mean(exp(-c * s0 ./ v(iso + m)));
        verifyEqual(tc, got, want, 'AbsTol', 0.06, sprintf('%d dB, offset %d', L, m));
    end
    if L == 30, verifyGreaterThan(tc, mean(r(iso + 3) > c * s0), 0.3); end
    if L == 4, verifyLessThan(tc, mean(r(iso + 2) > c * s0), 0.05); end
end
end

function test_dev_fec_gates(tc)
% The adoption checks of dev set C (dev_fec_gates.m, dev_fec_burst.m select step 4): J4 at
% 4 dB under no_action within 2 x the clean link's loss at 9 dB, floored at one packet; J4
% at 10 dB under no_action within that bound or more than Q/2 packets below the D78
% decoder's loss; the random jammer at duty 0.775 under no_action flagged when it decodes at
% 10 dB or more, never at 4 dB. The select step adopts only with every check.
cl = dev_path(tc); %#ok<NASGU>
nm = {'clean_no_action', 'clean_no_action', 'nb_j4_04_no_action', 'nb_j4_04_power_control', 'nb_j4_10_no_action', ...
    'nb_r775_04_no_action', 'nb_r775_10_no_action', 'nb_r775_30_no_action', 'd78_j16_mmse'};
lv = [0 0 4 4 10 4 10 30 16];
cf = {'no_action', 'no_action', 'no_action', 'power_control', 'no_action', 'no_action', 'no_action', 'no_action', ''};
eb = [3 9 9 9 9 9 9 9 6];
npk = 600 * ones(1, 9); Q = 4;
lost = [300 0 2 50 40 0 600 600 0];
rl = [300 0 30 50 43 0 600 600 0];
g = @(x, r) dev_fec_gates(x, r, npk, nm, lv, cf, eb, Q);
G = g(lost, rl);
verifyEqual(tc, G.lim, 2 / 600, 'AbsTol', 1e-15);                 % no clean loss at 9 dB: one packet, x 2
verifyTrue(tc, G.j4); verifyTrue(tc, G.j4_10); verifyFalse(tc, G.dec775);
x = lost; x(3) = 3; verifyFalse(tc, g(x, rl).j4);                   % 3 of 600 above the 2 allowed
x = lost; x(4) = 600; verifyTrue(tc, g(x, rl).j4);                  % only no_action counts
x = lost; x(1) = 0; x(2) = 6; x(3) = 12; G = g(x, rl);              % the clean link at 9 dB, not at 3 dB
verifyEqual(tc, G.lim, 12 / 600, 'AbsTol', 1e-15); verifyTrue(tc, G.j4);
x = lost; x(5) = 41; verifyFalse(tc, g(x, rl).j4_10);               % exactly Q/2 fewer than D78: not more
x = lost; x(5) = 38; verifyTrue(tc, g(x, rl).j4_10);
x = lost; x(5) = 2; r = rl; r(5) = 2; verifyTrue(tc, g(x, r).j4_10);    % within the clean bound, no gain over D78
x = lost; x(5) = 3; r = rl; r(5) = 3; verifyFalse(tc, g(x, r).j4_10);   % above the bound, no gain over D78
x = lost; x(5) = 0; r = rl; r(5) = 0; verifyTrue(tc, g(x, r).j4_10);    % a perfect decoder where D78 is perfect too
x = lost; x(7) = 1; verifyTrue(tc, g(x, rl).dec775);                % decodes at 10 dB
x = lost; x(8) = 0; verifyTrue(tc, g(x, rl).dec775);                % or at 30 dB
verifyFalse(tc, g(lost, rl).dec775);                                % at 4 dB it is reported only
src = fileread(which('dev_fec_burst'));
verifyNotEmpty(tc, strfind(src, 'G = dev_fec_gates(lost(best, :), rlost, npk, nm, [D.level], {D.config}, [D.ebno], Q);'));
verifyNotEmpty(tc, strfind(src, 'adopt = ~isempty(best) && ok_floor && ok_j4 && ok_j4_10 && ~dec775;'));
verifyNotEmpty(tc, strfind(src, 'R0 = nb_cutoff_rate(CAP{k, 1}, LV);'));
verifyNotEmpty(tc, strfind(src, 'rlost(i), lost(best, i), npk(i), rber(i), dber(best, i)'));   % the loss beside C and R0
end

function test_nb_cutoff_rate(tc)
% The cutoff rate R0(1) with ideal per-symbol state information in the dev set C table
% (nb_cutoff_rate.m): R0(1) = -log2 E{2^-R0_s} (McEliece and Stark 1984, (4.9)), BPSK rails
% at Eb/N0 9 dB: the values of the protocol's section 1, our own calculation from the
% model's parameters; without a jammer the rail's own R0; never above the states' mean R0
% (Jensen); falling with the level; an unknown pattern refused.
cl = dev_path(tc); %#ok<NASGU>
LV = [4 10 16 23 30];
verifyEqual(tc, nb_cutoff_rate('j4', LV), [0.733066 0.563443 0.417538 0.280687 0.186495], 'AbsTol', 1e-5);
verifyEqual(tc, nb_cutoff_rate('r50', LV), [0.502324 0.438361 0.420868 0.416067 0.415104], 'AbsTol', 1e-5);
verifyEqual(tc, nb_cutoff_rate('r775', LV), [0.287797 0.202974 0.179985 0.173692 0.172430], 'AbsTol', 1e-5);
r0 = 1 - log2(1 + exp(-10^1.2 / 2));
for k = {'j4', 'r50', 'r775'}
    verifyEqual(tc, nb_cutoff_rate(k{1}, -200), r0, 'AbsTol', 1e-12, k{1});
    R = nb_cutoff_rate(k{1}, 0:2:40);
    verifyTrue(tc, all(diff(R) < 0), k{1});
end
J = 10;                                                              % 10 dB, random jammer at duty 0.775
r0s = @(v) 1 - log2(1 + exp(-1 ./ (2 * v)));
verifyLessThanOrEqual(tc, nb_cutoff_rate('r775', 10), 0.225 * r0s(10^-1.2) + 0.775 * r0s(10^-1.2 + J));
verifyError(tc, @() nb_cutoff_rate('r60', 10), 'nb_cutoff_rate:pattern');
end

function cl = dev_path(tc)
% code/dev on the path for one test (startup.m and setup_paths.m leave it off).
d = fullfile(tc.TestData.root, 'code', 'dev');
if any(strcmpi(strsplit(path, pathsep), d)), cl = onCleanup(@() []); return; end
addpath(d); cl = onCleanup(@() rmpath(d));
end

function J = jsi_for(z, p, R, pe)
% JSI inputs of a run without delay (closed_loop_truth.m aligns them by delay_bits).
J = jsi_inputs(z, p, R.h); J.rx = R; J.pe = pe;
end

function test_sync_frequency_sign(tc)
% The space-time synchronization (st_sync on the delay line) reports the frequency offset
% with its sign: a known offset of +-30 kHz on the transmitted frames (three antennas,
% their own gains, 30 dB) is found within 1 kHz with the same sign, and every frame decodes.
p = base_params(); p.quiet_build = true; p.rx_sync = 'real'; p.int_aoa_random = false; p.yaw_random = false;
p.corr_random = false; p.gcs_tracked = false; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false;
p.tdl = true; p.tdl_random = false; p.tdl_ds_ns = [234 0]; p.active_threat = 'none'; p.rx_combiner = 'mmse';
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
link_seed(mdl, 31, 160);
o = sim(mdl, 'StopTime', num2str(4 * p.frame_duration));
X = squeeze(o.get('Tx_IQ')); tb = reshape(double(o.get('tx_bits_out')), p.frame_length, []);
ch = sfroot().find('-isa', 'Stateflow.EMChart', 'Path', [mdl '/Rx']);
src = regexprep(ch.Script, 'function \[bits, iqa, z, Hq, Rq, sy\] = fcn\(u, txbits\)', ...
    'function [bits, iqa, z, Hq, Rq, sy] = rx_sign_check(u, txbits)', 'once');
close_system(mdl, 0);
fid = fopen(fullfile(pwd, 'rx_sign_check.m'), 'w'); fwrite(fid, src); fclose(fid);
rehash;
verifyGreaterThan(tc, rx_taps(p).nt, 1);                         % the space-time path
rs = RandStream('mt19937ar', 'Seed', 7);
G = [1, 0.8j, -0.6 + 0.3j];
fs = p.symbol_rate * p.sps; cyc = round(p.cycle_s * fs); Ns = size(X, 1);
for f0 = [-30e3 30e3]
    clear rx_sign_check
    for k = 1:min(size(X, 2), size(tb, 2))
        t = ((k - 1) * cyc + (0:Ns-1)') / fs;
        u = (X(:, k) .* exp(1j*2*pi*f0*t)) * G + sqrt(1e-3 / p.sps / 2) * complex(randn(rs, Ns, 3), randn(rs, Ns, 3));
        [bits, ~, ~, ~, ~, sy] = rx_sign_check(u, tb(:, k));
        if k > 1
            verifyLessThan(tc, abs(sy(2) - f0), 1e3, sprintf('f0 %g, frame %d', f0, k));
            verifyEqual(tc, double(bits(:)), tb(:, k), sprintf('f0 %g, frame %d', f0, k));
        end
    end
end
delete(fullfile(pwd, 'rx_sign_check.m'));
end

function test_equalizer_sync(tc)
% The MRC receiver on the delay line (its equalizer) on static channels of known paths
% (three antennas, 30 dB, the arrival and frequency given): (1, 2) the frame arrives at the
% end of the arrival window and a path 15.6 / 12.5 dB stronger follows one symbol later,
% beyond the window; (3) six paths in the three symbols before the strongest one; (4) the
% line of sight 3.25 symbols before a path 0.5 dB stronger, more than the equalizer's 2
% lags before the arrival on it. The frequency is found within 500 Hz and every frame
% decodes.
p = base_params(); p.quiet_build = true; p.rx_sync = 'real'; p.int_aoa_random = false; p.yaw_random = false;
p.corr_random = false; p.gcs_tracked = false; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false;
p.tdl = true; p.tdl_random = false; p.tdl_ds_ns = [234 0]; p.active_threat = 'none'; p.rx_combiner = 'mrc';
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
link_seed(mdl, 31, 160);
o = sim(mdl, 'StopTime', num2str(5 * p.frame_duration));
X = squeeze(o.get('Tx_IQ')); tb = reshape(double(o.get('tx_bits_out')), p.frame_length, []);
ch = sfroot().find('-isa', 'Stateflow.EMChart', 'Path', [mdl '/Rx']);
src = regexprep(ch.Script, 'function \[bits, iqa, z, Hq, Rq, sy\] = fcn\(u, txbits\)', ...
    'function [bits, iqa, z, Hq, Rq, sy] = rx_eq_check(u, txbits)', 'once');
close_system(mdl, 0);
fid = fopen(fullfile(pwd, 'rx_eq_check.m'), 'w'); fwrite(fid, src); fclose(fid);
rehash;
verifyGreaterThan(tc, rx_taps(p).ne, 1);                         % the equalizer path
rs = RandStream('mt19937ar', 'Seed', 9);
fs = p.symbol_rate * p.sps; cyc = round(p.cycle_s * fs); Ns = size(X, 1);
kk = [0:ceil(Ns/2)-1, -floor(Ns/2):-1].';
G = [1, 0.8j, -0.6 + 0.3j; 0.5j, -0.9, 0.7];
a1 = G(1, :); a2 = 0.8 * G(1, :) + 0.6 * G(2, :);
C = {15.6, [0 4], [0.25 * a1; 1.5 * a1], 40e3; ...
     15.6, [0 4 9], [0.3 * a1; 1.5 * a2; 0.5 * a1], -40e3; ...
     1.0, [0 2 4 6 8 10 14], [0.5 * [a1; a2; a1; a2; a1; a2]; 1.5 * a1], -70e3; ...
     1.0, [0 13], [0.8 * a1; 1.0 * a2], 20e3};
for c = 1:size(C, 1)
    clear rx_eq_check
    [tau, dl, A, f0] = C{c, :};
    for k = 1:min(size(X, 2), size(tb, 2))
        t = ((k - 1) * cyc + (0:Ns-1)') / fs;
        u = complex(zeros(Ns, 3));
        for m = 1:numel(dl)
            xd = ifft(fft(X(:, k)) .* exp(-1j*2*pi*kk*(tau + dl(m))/Ns));
            u = u + xd * A(m, :);
        end
        u = u .* exp(1j*2*pi*f0*t) + sqrt(1e-3 / p.sps / 2) * complex(randn(rs, Ns, 3), randn(rs, Ns, 3));
        [bits, ~, ~, ~, ~, sy] = rx_eq_check(u, tb(:, k));
        if k > 1
            verifyLessThan(tc, abs(sy(2) - f0), 500, sprintf('case %d, frame %d', c, k));
            verifyEqual(tc, double(bits(:)), tb(:, k), sprintf('case %d, frame %d', c, k));
        end
    end
end
delete(fullfile(pwd, 'rx_eq_check.m'));
end

function test_packet_loss_once(tc)
% A loss event is the slack of the packet-loss criterion: one frame without FEC; with it
% (one packet per frame pair, both frames carrying its result, four frames per codeword)
% the run's longest run of consecutive lost packets, at most the two that share a frame,
% cyclic over the run's pairs, the same count at 20 and 56 frames. The monitor counts a
% lost coded packet once, at the second frame of its pair (decoded there: a result on
% another frame is not read), and only when the four frames of its codeword were received
% coded, so after a switch to the code the first packet counts on the fourth coded frame
% or later. A coded link's loss is read over ten frames (five packets): two lost packets,
% one event, do not degrade it and a third does, eight frames later too, while an
% uncoded link counts its last five frames.
z = zeros(1, 20); f = @(k) reshape([k; k], 1, []);                % frame pattern of packet results
verifyEqual(tc, packet_share('no_action', z), 1 / 20);
verifyEqual(tc, packet_share('power_control+fec_interleave', z), 1 / 10);
verifyEqual(tc, packet_share('fec_interleave', f([0 0 1 0 0 0 0 0 0 0])), 1 / 10);
verifyEqual(tc, packet_share('fec_interleave', f([0 0 1 1 0 0 0 0 0 0])), 2 / 10);
verifyEqual(tc, packet_share('fec_interleave', f([0 1 0 0 0 1 0 0 0 0])), 1 / 10);   % two events of one packet
verifyEqual(tc, packet_share('fec_interleave', f([0 1 1 1 0 0 0 0 0 0])), 2 / 10);   % at most Q/2
verifyEqual(tc, packet_share('fec_interleave', f([1 0 0 0 0 0 0 0 0 1])), 2 / 10);   % across the wrap
verifyEqual(tc, packet_share('fec_interleave', f([zeros(1, 26) 1 1])), 2 / 28);
verifyEqual(tc, packet_share('fec_interleave', f([0 0 1 1 0 0 0 0 0 0]), 2), 1 / 10);
A = policy_actions(); ic = find(strcmp(A, 'fec_interleave')); iu = find(strcmp(A, 'no_action'));
PP = struct('actions', {A}, 'classes', {{'none', 'jamming'}}, 'sps', 4, 'bps', 2, 'maha_thr', -Inf, 'fec_frames', 4);
nF = numel(link_features('names'));
crc = [0 0 0 1 0 1 0 0 0 0 0 0; 0 0 0 1 0 0 0 1 0 0 0 1; 0 0 0 0 0 0 0 1 0 0 0 1; 0 0 0 0 0 1 0 1 0 1 0 0];
mem = policy_monitor('init', 4, numel(A));                      % coded, coded, uncoded, coded from frame 3
cnt = false(4, 12);
for t = 1:12
    cl = [ic; ic; iu; ic]; if t < 3, cl(4) = iu; end
    obs = struct('probs', repmat([1 0], 4, 1), 'unknown', false(4, 1), 'feat', zeros(4, nF), ...
        'cfg_link', cl, 'pkt', floor((t - 1) / 2) * ones(4, 1));
    obs.feat(:, feature_index('crc_fail')) = crc(:, t);
    obs.feat(:, feature_index('log_ber')) = -6;
    [mem, M] = policy_monitor('update', mem, obs, PP, cl');
    cnt(:, t) = ~isnan(mem.crc(:, end));
    verifyTrue(tc, all(isfinite(M.plr)));                                  % no packet decoded yet: no loss seen
    if t == 6, verifyEqual(tc, [M.plr(1), M.degraded(1)], [1 0]); end
    if t == 8, verifyEqual(tc, M.plr(3), 1/5, 'AbsTol', 1e-12); end
end
verifyEqual(tc, cnt, logical([repmat([0 0 0 1 0 1 0 1 0 1 0 1], 2, 1); ones(1, 12); 1 1 0 0 0 1 0 1 0 1 0 1]));
verifyEqual(tc, M.plr, [2/5; 3/5; 2/5; 3/4], 'AbsTol', 1e-12);
verifyEqual(tc, M.degraded, [false true false true]);
PP.fec_frames = 2;                                                        % two frames: counted from the second
mem = policy_monitor('init', 1, numel(A));
for t = 1:4
    obs = struct('probs', [1 0], 'unknown', false, 'feat', zeros(1, nF), 'cfg_link', ic, 'pkt', floor((t + 1) / 2));
    [mem, ~] = policy_monitor('update', mem, obs, PP, ic);
    cnt(1, t) = ~isnan(mem.crc(end));
end
verifyEqual(tc, cnt(1, 1:4), logical([0 1 0 1]));
end

function [Y, H] = run_link(mdl, p, fd, kfac, rho, att, body, nfr)
% Received IQ (samples x antennas x frames) and channel estimates of one flight of the
% built model at seed 11, its blocks then set by hand.
link_seed(mdl, 11, fd);
set_param([mdl '/Kfac'], 'Value', mat2str(kfac));
set_param([mdl '/Corr'], 'Value', num2str(rho));
att(end+1:10) = 0;                                      % no roll-in (turn_attitude.m)
set_param([mdl '/Att'], 'Value', mat2str(att));
set_param([mdl '/Body'], 'Value', mat2str(body, 10));
out = sim(mdl, 'StopTime', num2str(nfr * p.frame_duration));
Y = out.get('Rx_IQ'); H = out.get('Rx_H');
end

function b = link_ber(mdl, p, ebno, seeds, nfr)
% BER of the built model p at Eb/N0 ebno [dB] over the flights seeds, nfr frames each.
evalc('build_threat_model(p)');
set_link_snr(mdl, ebno + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
e = 0; n = 0;
for s = seeds
    link_seed(mdl, s, 160);
    out = sim(mdl, 'StopTime', num2str(nfr * p.frame_duration));
    tx = double(squeeze(out.get('tx_bits_out'))); rx = double(squeeze(out.get('rx_bits_out')));
    L = min(numel(tx), numel(rx));
    e = e + sum(tx(1:L) ~= rx(1:L)); n = n + L;
end
close_system(mdl, 0);
b = e / n;
end

function v = lead_dir(Y)
% Leading eigenvector of the spatial covariance of samples x antennas x frames.
R = 0;
for f = 1:size(Y, 3), R = R + Y(:, :, f).' * conj(Y(:, :, f)); end
[V, D] = eig((R + R') / 2);
[~, i] = max(real(diag(D)));
v = V(:, i);
end

function c = frame_corr(H)
% Correlation of the first channel estimate of consecutive frames (antennas x blocks x frames).
h = squeeze(H(:, 1, :));
c = abs(sum(sum(conj(h(:, 1:end-1)) .* h(:, 2:end)))) / sum(vecnorm(h(:, 1:end-1)) .* vecnorm(h(:, 2:end)));
end

function p = base_params_n(nrx)
% base_params with nrx receive antennas, set as profile.json sets them (init_params.m); 3 is the default.
if nrx ~= 3
    f = fullfile(pwd, 'profile.json');
    fid = fopen(f, 'w'); fprintf(fid, '{"n_rx": %d}', nrx); fclose(fid);
    cl = onCleanup(@() delete(f)); %#ok<NASGU>
end
p = base_params();
end

function a = ant_spacing(p)
% Element spacing [wavelengths] of the line array over its aperture (init_params.m).
a = p.ant_aperture_m / (p.c_light / p.carrier_freq) / (p.n_rx - 1);
end

function test_four_antenna_params(tc)
% Profile 3's array as init_params.m builds it: four antennas over the same aperture, the
% spacing from the aperture and the interferer angles of the four-antenna branch.
p = base_params_n(4);
verifyEqual(tc, p.n_rx, 4);
verifyEqual(tc, p.ant_spacing_wl, ant_spacing(p), 'AbsTol', 1e-12);
verifyEqual(tc, p.ant_spacing_wl, base_params().ant_spacing_wl * 2 / 3, 'AbsTol', 1e-12);
verifyEqual(tc, p.int_aoa_deg, [42.4 -42.3 62.7]);
verifyFalse(tc, isfile('profile.json'));
end

function test_antenna_spacing_overrides(tc)
% A change of n_rx sets the element spacing from it (antenna_spacing.m): from profile 3's params
% (four antennas) a survivability-options job at three and two antennas hands its pool cell
% (a stand-in that keeps the params it gets) the spacing of the model those params build, the
% one idle_rssi.m and emitter_idle.m then read; the stage's other overrides take the same line.
% init_params.m's spacing is bit for bit the earlier expression at three and four antennas,
% so params.mat and params_id stay as they were.
d = fullfile(pwd, 'spacing_stub'); mkdir(d);
fid = fopen(fullfile(d, 'pool_cell.m'), 'w');
fprintf(fid, '%s\n', 'function P = pool_cell(p, ~, A, EB, geo, ~, ~)', ...
    ['save(''' fullfile(d, 'p_seen.mat') ''', ''p'');'], ...
    'P = cell(numel(EB), numel(A), 1);', 'for s = 1:numel(EB)', '    for a = 1:numel(A)', ...
    '        P{s, a, 1} = struct(''run'', geo{s}.run, ''ber'', zeros(size(geo{s}.run)), ''fer'', zeros(size(geo{s}.run)));', ...
    '    end', 'end', 'end');
fclose(fid);
addpath(d, '-begin'); clear pool_cell
cl = onCleanup(@() stub_off(d)); %#ok<NASGU>
p0 = base_params_n(4); p0.quiet_build = true;
S = struct('cases', struct('threat', 'jamming', 'field', '', 'level', NaN), ...
    'VAR', {struct('n_rx', {3, 2}, 'gcs', 0, 'loss', 0, 'ref', 1)}, 'jobs', [1 1; 1 2], 'p0', p0, 'ACTIONS', {{'no_action'}}, ...
    'EBNO', 9, 'geo', {{struct('seed', 1, 'speed', 50, 'run', surv3_run_id(1))}}, 'opt', [], 'nS', 1, 'N_GEOM', 1, ...
    'clean', {{struct('ber', 1e-3, 'fer', 0)}}, 'C', struct('ber_floor', 1e-5), 'RATIO', 2);
mdl = 'UAV_GCS_Threat_Link';
for j = 1:2
    pool_job('surv3', S, j);
    q = load(fullfile(d, 'p_seen.mat')).p;
    verifyEqual(tc, q.n_rx, S.VAR(j).n_rx);
    evalc('build_threat_model(q)');
    ud = get_param([mdl '/Att'], 'UserData');
    verifyEqual(tc, ud.n_rx, q.n_rx);
    verifyTrue(tc, isequal(q.ant_spacing_wl, ud.ant_spacing_wl), sprintf('%d antennas: job %.4f, model %.4f', q.n_rx, q.ant_spacing_wl, ud.ant_spacing_wl));
end
close_system(mdl, 0);
for n = [3 4]
    p = base_params_n(n);
    verifyTrue(tc, isequal(p.ant_spacing_wl, p.ant_aperture_m / (3e8 / p.carrier_freq) / (p.n_rx - 1)), sprintf('%d antennas', n));
    verifyTrue(tc, isequal(antenna_spacing(p), p.ant_spacing_wl));
end
for f = {'pool_job', 1; 'experiment_survivability_options', 3}'
    src = fileread(which(f{1}));
    verifyNumElements(tc, regexp(src, 'p\.n_rx = [^;]+;'), f{2}, f{1});
    verifyNumElements(tc, regexp(src, 'p\.n_rx = [^;]+; p\.ant_spacing_wl = antenna_spacing\(p\);'), f{2}, f{1});
end
verifyNotEmpty(tc, strfind(fileread(which('init_params')), 'params.ant_spacing_wl = antenna_spacing(params);'));
verifyNotEmpty(tc, strfind(src_of('build_threat_model'), 'p.ant_spacing_wl = antenna_spacing(p);'));
end

function test_four_antenna_draws(tc)
% flight_draws and body_loss at four antennas: one airframe loss per antenna inside the
% measured range, the amplitudes normalised to the mean loss, and the alignment of the GCS
% and the first interferer taken over the four-element steering vectors.
p = base_params_n(4);
B = cell2mat(arrayfun(@(s) body_loss(s, 4, p.body_loss_db), (1:4000)', 'UniformOutput', false));
verifySize(tc, B, [4000 4]);
verifyTrue(tc, all(B(:) >= p.body_loss_db(3) & B(:) <= p.body_loss_db(4)));
d = flight_draws(9, 100, p, struct('ebno', 9, 'alt_m', 90));
verifyEqual(tc, d.body_db, body_loss(9, 4, p.body_loss_db));
verifyEqual(tc, -20*log10(d.body_amp), d.body_db - mean(d.body_db), 'AbsTol', 1e-12);
verifySize(tc, d.body_amp, [1 4]);
[~, ca] = uav_attitude_db(d.el_deg, d.gcs_aoa, d.roll, d.pitch, p.uav_null_db);
st = @(c) exp(-1j * 2*pi * p.ant_spacing_wl * (0:3)' * c);
verifyEqual(tc, d.align, abs(st(ca)' * st(cosd(d.pitch) * sind(d.aoa))).^2 / 16, 'AbsTol', 1e-12);
p.body_random = false;
verifyEqual(tc, getfield(flight_draws(4, 100, p), 'body_amp'), ones(1, 4));
end

function test_four_antenna_rx_taps(tc)
% The space-time MMSE window follows twice the degrees of freedom, n_rx times the taps: it
% grows with the fourth antenna, the other tap counts do not depend on the array.
p3 = base_params(); p4 = base_params_n(4);
p3.tdl = true; p4.tdl = true;
t3 = rx_taps(p3); t4 = rx_taps(p4);
verifyEqual(tc, t4.window, max(p4.mmse_window, 2^nextpow2(2 * 4 * t4.nt)));
verifyGreaterThanOrEqual(tc, t4.window, t3.window);
verifyEqual(tc, [t4.lags t4.ne t4.nt t4.mh t4.ns t4.nn], [t3.lags t3.ne t3.nt t3.mh t3.ns t3.nn]);
end


function p = base_params()
evalc('init_params');
p = load('params.mat').params;
end

function c = nthout(k, f, varargin)
% Outputs k of f(varargin{:}) in a cell array.
out = cell(1, max(k));
[out{:}] = f(varargin{:});
c = out(k);
end

function [PP, K] = toy_world(crc_fails, hop_only)
% Frame pools of one flight: the clean link, and a jammer that only channel_switch and
% freq_diversity escape (hop_only: channel_switch alone); crc_fails false lets the jammed
% frames pass their CRC.
if nargin < 2, hop_only = false; end
A = policy_actions(); nA = numel(A); names = link_features('names');
PP = struct('actions', {A}, 'scen', {{'none', 'jamming'}}, 'ebno', [10 12], 'runs', {{101}}, 'F_SUB', 20, ...
    'classes', {{'none', 'jamming'}}, 'feat_names', {names}, 'maha_thr', 0, 'clean', [1e-6 1e-6], 'clean_fer', [0 0], ...
    'gp', ones(1, nA), 'bw', 1 + contains(A, 'freq_diversity'), 'pw', ones(1, nA), 'sps', 4, 'bps', 2);
PP.pools = cell(2, 2, nA, 1);
for sc = 1:2
    for a = 1:nA
        good = sc == 1 || contains(A{a}, 'channel_switch') || (~hop_only && contains(A{a}, 'freq_diversity'));
        F = zeros(20, numel(names)); F(:, feature_index('crc_fail')) = ~good && crc_fails;
        F(:, feature_index('log_ber')) = log10(max(0.1 * ~good, 1e-6));
        PP.pools(sc, :, a, 1) = {struct('ber', repmat(0.1 * ~good, 20, 1), 'fer', repmat(single(~good), 20, 1), ...
            'run', 101 * ones(20, 1), 'probs', repmat(double([sc == 1, sc == 2]), 20, 1), 'maha', ones(20, 1), 'feat', F)};
    end
end
K = link_env('tables', PP);
end

function [ok, ch] = hold_config(PP, K, a, fdelay, D, T)
% A follower episode in which the policy holds configuration a from the onset (the
% first cycle): frames restored, and the cycles with a change or a hop.
spec = struct('scn', 2, 's', 1, 'onset', 1, 'follow', true, 'fdelay', fdelay, 'unk', false, 'T', T, 'r', 1, 'delay', D);
[E, ~] = link_env('reset', PP, K, spec, 1, RandStream('mt19937ar', 'Seed', 1));
ok = false(1, T); ch = ok;
for t = 1:T
    [E, ~, ~, info] = link_env('step', E, PP, K, a);
    ok(t) = info.restored; ch(t) = info.changed;
end
end

function [ok, a, pred, eff] = oracle_run(PP, K, spec)
% An episode driven by the one-step oracle (oracle_action.m): frames restored, its
% choices, the effective configuration it predicts for the frame each choice reaches
% the link on, and the link's effective configuration of every frame.
[E, ~] = link_env('reset', PP, K, spec, 1, RandStream('mt19937ar', 'Seed', 1));
[ok, a, pred, eff] = deal(zeros(1, spec.T));
for t = 1:spec.T
    [a(t), pred(t)] = oracle_action(E, K);
    [E, ~, ~, info] = link_env('step', E, PP, K, a(t));
    ok(t) = info.restored && info.restored_plr; eff(t) = info.cfg_eff;
end
end

%% ---------- received level, lost branches, path-loss steps, drop alarm ----------
function test_fixed_noise_floor(tc)
% The thermal noise is fixed and the received fields scale with Eb/N0: the quiet slot holds
% thermal noise at the same power at 0 and 12 dB, our signal's level rises by 12 dB, and an
% interferer keeps its level over our signal (its slot power rises with it).
p = base_params(); p.quiet_build = true; p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false;
p.gcs_tracked = false; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false; p.tdl = false;
p.cal_random = false;                                   % the floor exact (calibration: test_level_calibration)
mdl = 'UAV_GCS_Threat_Link';
qn = p.quiet_symbols * p.sps;
for thr = {'none', 'jamming'}
    p.active_threat = thr{1}; p.jsr_db = 10;
    evalc('build_threat_model(p)');
    verifyEqual(tc, str2double(get_param([mdl '/AWGN'], 'Variance')), thermal_nv(p), 'RelTol', 1e-9);
    qs = zeros(1, 2); rs = zeros(1, 2); qi = zeros(1, 2);
    E = [0 12];
    for k = 1:2
        g = set_link_snr(mdl, E(k) + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
        verifyEqual(tc, g, 10^(E(k) / 20), 'RelTol', 1e-9);       % our signal's amplitude at unit symbol energy
        link_seed(mdl, 21, 160);
        out = sim(mdl, 'StopTime', num2str(8 * p.frame_duration));
        F = extract_closed_loop_frames(out, p, 20);
        U = out.get('Rx_IQ');
        qs(k) = 10*log10(mean(abs(U(1:qn, :, :)).^2, 'all'));
        rs(k) = median(F.rssi); qi(k) = median(F.q_iot);
    end
    if strcmp(thr{1}, 'none')
        verifyEqual(tc, qs, 10*log10(thermal_nv(p)) * [1 1], 'AbsTol', 0.5);   % the floor does not move
        pw = @(e) 10*log10(10^(e / 10) / p.sps + thermal_nv(p));               % our signal + noise per sample
        verifyEqual(tc, rs(2) - rs(1), pw(12) - pw(0), 'AbsTol', 1.5);
        verifyLessThan(tc, abs(qi), 1);
    else
        verifyEqual(tc, qs(2) - qs(1), 12, 'AbsTol', 1);                         % the jammer scales with our signal
        verifyEqual(tc, qi(2) - qi(1), 12, 'AbsTol', 1);
    end
    close_system(mdl, 0);
end
% the detector image keeps the absolute level: thermal noise near 0 dB over the floor of a bin
img = spec_image(sqrt(thermal_nv(p) / 2) * complex(randn(4096, 1), randn(4096, 1)), p.symbol_rate * p.sps, thermal_nv(p));
verifyEqual(tc, median(img(:)) * 80 - 25, -1.6, 'AbsTol', 1);   % the median of an exponential bin is 1.6 dB below its mean
% the AGC and the ADC follow the received level: a field n dB stronger (whole dB, the gain
% grid) gives the same quantized samples n dB stronger, with or without the fast attack
rs = RandStream('mt19937ar', 'Seed', 5);
u = complex(randn(rs, 2000, 3), randn(rs, 2000, 3)); u(900:1100, 2) = 20 * u(900:1100, 2);
for att = [Inf p.adc_attack_db]
    [y0, f0, c0] = adc_frontend(u, p.adc_bits, p.adc_backoff_db, 1:200, 201:264, att);
    for n = [-17 23]
        [y1, f1, c1] = adc_frontend(u * 10^(n / 20), p.adc_bits, p.adc_backoff_db, 1:200, 201:264, att);
        verifyEqual(tc, y1, y0 * 10^(n / 20), 'RelTol', 1e-9);
        verifyEqual(tc, [f1 c1], [f0 * 10^(n / 20) c0], 'RelTol', 1e-9);
    end
end
end

function test_fault_scales_interferer(tc)
% An open connector sits between its antenna and the receiver: it attenuates the jammer on
% that antenna as much as our signal, and the receiver's thermal noise stays.
p = base_params(); p.quiet_build = true; p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false;
p.gcs_tracked = false; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false; p.tdl = false;
p.active_threat = 'jamming+antenna_fault'; p.jsr_db = 16; p.fault_atten_db = 31;
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
set_link_snr(mdl, 12 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
link_seed(mdl, 31, 160);
out = sim(mdl, 'StopTime', num2str(6 * p.frame_duration));
F = extract_closed_loop_frames(out, p, 20);
U = out.get('Rx_IQ'); qn = p.quiet_symbols * p.sps;
qa = 10*log10(squeeze(mean(mean(abs(U(1:qn, :, :)).^2, 1), 3)));    % the slot's power per antenna: jammer + noise
[qlo, ia] = min(qa);
[~, ig] = min(mean(F.gain_ant, 2));
verifyEqual(tc, ia, ig);                                            % the jammer is low where our signal is
verifyLessThan(tc, qlo - median(qa(setdiff(1:p.n_rx, ia))), -20);
verifyLessThan(tc, qlo - 10*log10(thermal_nv(p)), 6);             % close to the thermal floor there
close_system(mdl, 0);
end

function test_path_loss_onset(tc)
% A path-loss step starts at its onset frame: no threat on the air before it, our signal's
% level drops by the loss from it on; labels and fused targets count it while the onset
% lies in the window.
p = base_params(); p.quiet_build = true; p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false;
p.gcs_tracked = false; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false; p.tdl = false;
p.cal_random = false;
p.active_threat = 'path_loss'; p.path_loss_db = 14; p.pl_onset_frames = [5 5];
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
set_link_snr(mdl, 15 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
link_seed(mdl, 41, 160);
F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(9 * p.frame_duration)), p, 20);
verifyEqual(tc, F.act(1:F.nf), double((1:F.nf) >= 5));
verifyEqual(tc, F.act_comp(1, :), F.act);
verifyEqual(tc, received_ebno(p.active_threat, 15, F.act_comp, p.path_loss_db), 15 - 14 * ((1:F.nf) >= 5));   % the received Eb/N0
pw = @(e) 10*log10(10^(e / 10) / p.sps + thermal_nv(p));                     % our signal + noise per sample
verifyEqual(tc, median(F.rssi(1:4)) - median(F.rssi(6:F.nf)), pw(15) - pw(1), 'AbsTol', 1.5);
verifyLessThan(tc, abs(median(F.q_iot)), 1);                       % the floor stays: no interference
% the onset drawn per run inside the range
p.pl_onset_frames = [2 11];
evalc('build_threat_model(p)');
on = zeros(1, 6);
for r = 1:6
    link_seed(mdl, 50 + r, 160);
    F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(11 * p.frame_duration)), p, 20);
    on(r) = find(F.act > 0, 1);
end
verifyTrue(tc, all(on >= 2 & on <= 11));
verifyGreaterThan(tc, numel(unique(on)), 1);
close_system(mdl, 0);
% labels: from the onset while the link-feature window still holds a frame before it
verifyEqual(tc, threat_active('path_loss', [0 0 1 1 1 1 1], 1:7, 3), logical([0 0 1 1 0 0 0]));
verifyEqual(tc, threat_active('path_loss', [0 1 1 1 1 1 1 1 1 1 1 1], 1:12, 10), logical([0 1 1 1 1 1 1 1 1 1 0 0]));
verifyEqual(tc, threat_active('path_loss', [1 1 1]), true(1, 3));     % without positions: every attenuated frame
% fused targets: a clean frame whose fusion window holds the onset reads path_loss
cls = {'none', 'path_loss', 'benign_interference'};
y = [1 1 2 2 1 1 1];
yt = fusion_target(y, ones(1, 7), 1:7, 4, cls);
verifyEqual(tc, yt', [1 1 2 2 2 2 1]);
verifyEqual(tc, fusion_target(y, ones(1, 7), 1:7, 1, cls)', y);
end

function test_shadow_attitude(tc)
% Airframe shadowing needs the airframe in the line of sight: the GCS above the belly's
% horizon in the body frame (banking toward it by more than its elevation), more than 30 deg
% off the heading (Sun et al., Sec. III), in an event whose deepest burial (the bank, the GCS
% abeam) is as deep as the rolls the level is measured at bury it at Sun et al.'s elevation
% (Table II, C-band fit: within 1.96 sigma of the level; the equivalent roll,
% shadow_equiv_roll.m), never while hovering; it hides the end of the array farther from
% the GCS. A fixed view banks so that its equivalent roll is the fit's.
p = base_params(); es = p.shadow_el_deg;
verifyEqual(tc, es, 2.9);
[b, r0] = shadow_roll_band(6, p);
verifyEqual(tc, b, [16.1 25.0], 'AbsTol', 0.05); verifyEqual(tc, r0, 16.1 - es, 'AbsTol', 1e-9);
[b, r0] = shadow_roll_band(15.5, p);
verifyEqual(tc, b, [16.1 57.9], 'AbsTol', 1e-9); verifyEqual(tc, r0, 16.1 + (15.5 - 12.4) / 0.25 - es, 'AbsTol', 1e-9);
verifyEqual(tc, shadow_equiv_roll(0, 0, r0, 0, es), 28.5, 'AbsTol', 1e-9);       % abeam on the horizon: the bank plus 2.9 deg
verifyEqual(tc, shadow_roll_band(15.5, p, 4) - shadow_roll_band(15.5, p, 0), [0 0]);
[~, r4] = shadow_roll_band(15.5, p, 4);
verifyEqual(tc, shadow_equiv_roll(0, 4, r4, 0, es), 28.5, 'AbsTol', 1e-9);
[b, r0] = shadow_roll_band(25, p);
verifyEqual(tc, b, [32.0 57.9], 'AbsTol', 0.05); verifyEqual(tc, r0, 57.9 - es, 'AbsTol', 1e-9);
verifyEqual(tc, shadow_roll_band(40, p), [Inf -Inf]);            % no roll supports it: never flown
B = [16.1 57.9]; v = 20; vm = p.shadow_v_min;
for el = [0 0.5 1 2 2.9]                                         % a view on the band's edge (the clamped levels) hides an antenna
    for L = [6 12.4 15.5 22.5 22.85 23 25]
        [bd, r] = shadow_roll_band(L, p, el);
        verifyEqual(tc, shadow_frame(0, el, r, r, 0, 3, bd, 30, v, vm, es), 3, sprintf('%g dB, %g deg', L, el));
        verifyEqual(tc, shadow_hidden(0, el, r, 0, 3, bd, 30, v, vm, es), 3, sprintf('%g dB, %g deg', L, el));
    end
end
for rm = [57.5 57.6 57.7 57.8]                                   % and with another bank limit
    pm = p; pm.roll_max_deg = rm; [bd, r] = shadow_roll_band(25, pm);
    verifyEqual(tc, shadow_frame(0, 0, r, r, 0, 3, bd, 30, v, vm, es), 3, sprintf('%g deg', rm));
end
verifyEqual(tc, shadow_frame(0, 0, 16.1 - es - 1e-4, 16.1 - es - 1e-4, 0, 3, B, 30, v, vm, es), 0);   % just below the band: none
verifyEqual(tc, shadow_hidden(0, 2, 20, 0, 3, B, 30, v, vm, es), 3);       % GCS abeam on the right, banking toward it: the aft end
verifyEqual(tc, shadow_hidden(0, 2, -20, 0, 3, B, 30, v, vm, es), 0);      % banking away: the belly sees it
verifyEqual(tc, shadow_hidden(0, 25, 20, 0, 3, B, 30, v, vm, es), 0);      % 25 deg below: a 20 deg bank keeps it under the belly
verifyEqual(tc, shadow_hidden(40, 2, 20, 0, 3, B, 30, v, vm, es), 3);      % ahead of the beam: the aft end
verifyEqual(tc, shadow_hidden(-40, 2, 20, 0, 3, B, 30, v, vm, es), 1);     % behind it: the front end
verifyEqual(tc, shadow_hidden(-40, 2, 20, 0, 4, B, 30, v, vm, es), 1);
verifyEqual(tc, shadow_hidden(0, 2, 20, 0, 4, B, 30, v, vm, es), 4);       % four antennas: the aft end is the fourth
verifyEqual(tc, shadow_hidden(40, 2, 20, 0, 4, B, 30, v, vm, es), 4);
verifyEqual(tc, shadow_hidden(0, 2, -20, 0, 4, B, 30, v, vm, es), 0);
verifyEqual(tc, shadow_hidden(70, 2, 20, 0, 3, B, 30, v, vm, es), 0);      % 20 deg off the nose
verifyEqual(tc, shadow_hidden(0, 2, 10, 0, 3, B, 30, v, vm, es), 0);       % buried less than at the smallest roll of the measured events
verifyEqual(tc, shadow_hidden(0, 2, 20, 0, 3, [32 57.9], 30, v, vm, es), 0);   % a burial the level is not measured at
verifyEqual(tc, shadow_hidden(0, 2, 20, 0, 3, B, 30, 7, vm, es), 0);       % hovering or holding position in wind
verifyEqual(tc, shadow_hidden(0, 15, 17, 0, 3, B, 30, v, vm, es), 0);      % 15 deg below, a 17 deg bank: 2 deg deep, not Sun's 16.1 deg roll
verifyEqual(tc, shadow_hidden(0, 15, 29, 0, 3, B, 30, v, vm, es), 3);      % 14 deg deep: as Sun's 16.9 deg roll
% the flights' draws: the hidden antenna at every frame start as the model's channel takes it
q = p; q.active_threat = 'airframe_shadowing'; q.shadow_db = 15.5;
s = shadow_spec(q);
verifyEqual(tc, s, [15.5 16.1 57.9 30 8 -16 5 2.9], 'AbsTol', 1e-9);
verifyEqual(tc, shadow_spec(p), zeros(1, 8));                           % no shadowing in the threat
for k = 1:200
    fd = 40 + 2 * k;                                                    % 5-55 m/s
    d = flight_draws(k, fd, q, struct('ebno', 9));
    vk = fd * q.c_light / q.carrier_freq;
    hs = arrayfun(@(j) shadow_hidden(d.gcs_aoa + d.yaw * (j - 1) * q.cycle_s, d.el_deg, d.roll, d.pitch, q.n_rx, ...
        s(2:3), s(4), vk, s(5), s(8)), 1:q.cap_frames);
    verifyEqual(tc, d.shadow_g > 0, hs > 0);
    verifyEqual(tc, d.hidden, hs .* (s(1) * d.shadow_g >= s(7)));    % counted from the event's 5 dB
end
verifyEqual(tc, flight_draws(3, 30, q, struct('ebno', 9)).hidden, zeros(1, q.cap_frames));   % 3.75 m/s: none
h = shadow_hit_share(q, 800);
verifyGreaterThan(tc, h, 0.15); verifyLessThan(tc, h, 0.35);
q6 = q; q6.shadow_db = 6;
verifyLessThan(tc, shadow_hit_share(q6, 800), h);                      % a level paired with fewer rolls
% the dataset flies its shadowing cells on flights that hide an antenna, one per fold
txt = fileread(which('run_dataset_sweep'));
verifyNotEmpty(tc, regexp(txt, 'while shd && ~hides_antenna\(', 'once'));
verifyNotEmpty(tc, regexp(fileread(which('hides_antenna')), 'any\(d\.hidden > 0\)', 'once'));
% the fixed views fly the bank whose equivalent roll the fit pairs with the level, the GCS
% abeam, a coordinated turn; the survivability map's view (57 frames at 72 km/h, the turn
% carrying the GCS through the beam at mid-run) hides an antenna over the whole run, the
% level's whole depth at mid-run and within 0.5 dB of it over the run
q.yaw_random = false; q.gcs_aoa_random = false; [~, q.roll_deg] = shadow_roll_band(q.shadow_db, q);
d = flight_draws(7, 100, q);
verifyEqual(tc, d.roll, 28.5 - es, 'AbsTol', 1e-9);
verifyGreaterThan(tc, d.hidden(1), 0);
verifyNotEmpty(tc, strfind(fileread(which('pool_job')), ['p.gcs_aoa_deg = p.gcs_aoa_deg - ' ...
    'rad2deg(9.81 * tand(p.roll_deg) / max(p.v_nominal, p.turn_v_floor)) * (S.RUN_FRAMES - 1) * p.cycle_s / 2;']));   % the map's job
verifyNotEmpty(tc, strfind(fileread(which('map_survivability_boundary')), '''RUN_FRAMES'', {RUN_FRAMES}'));
for L = [6 8 12 15.5 20 22.5 23 25]
    qv = q; qv.shadow_db = L; qv.alt_random = false; qv.cap_frames = 57; [~, qv.roll_deg] = shadow_roll_band(L, qv);
    qv.gcs_aoa_deg = qv.gcs_aoa_deg - rad2deg(9.81 * tand(qv.roll_deg) / max(qv.v_nominal, qv.turn_v_floor)) * 56 * qv.cycle_s / 2;
    dv = flight_draws(7, qv.v_nominal * qv.carrier_freq / qv.c_light, qv);
    verifyTrue(tc, all(dv.hidden > 0), sprintf('%g dB', L));
    verifyEqual(tc, L * dv.shadow_g(29), L, 'AbsTol', 1e-6, sprintf('%g dB', L));
    verifyGreaterThan(tc, L * min(dv.shadow_g), L - 0.5, sprintf('%g dB', L));
end
v = max(100 * q.c_light / q.carrier_freq, q.turn_v_floor);
verifyEqual(tc, d.yaw, rad2deg(9.81 * tand(q.roll_deg) / v), 'RelTol', 1e-9);
verifyEqual(tc, bank_angle(d.yaw, 100, q), q.roll_deg, 'AbsTol', 1e-9);   % above the speed floor
verifyEqual(tc, flight_draws(7, 0, q).yaw, 0);
verifyEqual(tc, flight_draws(7, 0, q).hidden, zeros(1, q.cap_frames));  % hover: a tilt, no shadowing
q.roll_deg = 0;
verifyEqual(tc, flight_draws(7, 100, q).yaw, 0);
end

function test_threat_on_air(tc)
% A threat cell whose threat never reaches the air in a geometry (airframe shadowing in
% level flight: act 0 in every frame, pool_cell.m) holds no threat episode there: link_env.m
% K.on, and the episodes rolled out on it count as no threat (dqn_eval_batches.m).
[PP, ~] = toy_world(true);
na = find(strcmp(PP.actions, 'no_action'));
for a = 1:numel(PP.actions)
    for s = 1:2
        for c = 1:2
            PP.pools{c, s, a, 1}.act = zeros(20, 1, 'single');
        end
    end
end
K = link_env('tables', PP);
verifyFalse(tc, any(K.on(:)));
PP.pools{2, 1, na, 1}.act(7) = 1;                       % on the air in one frame at the first Eb/N0
K = link_env('tables', PP);
verifyEqual(tc, squeeze(K.on(:, :, 1, 1)), logical([0 0; 1 0]));
spec = struct('scn', [2 2 1], 's', [1 2 1], 'onset', [1 1 1], 'follow', false(1, 3), 'fdelay', [0 0 0], ...
    'unk', false(1, 3), 'T', 5, 'r', [1 1 1]);
R = dqn_eval_batches('fixed', PP, K, {spec}, [], struct('fixed', na), 1, 1);
verifyEqual(tc, R.threat, logical([1 0 0]));
[PP, K] = toy_world(true);                             % pools without act: every threat cell on the air
verifyEqual(tc, squeeze(K.on(:, :, 1, 1)), logical([0 0; 1 1]));
end

function test_rule_lost_branch_and_drop(tc)
% A lost branch (fault or shadowing) takes power_control, with spatial_diversity only where
% the receiver predicts a separable interferer; a drop alarm without a class answers with
% power_control, and rate_reduce on top when the link is degraded too.
C = decision_config();
for c = {'antenna_fault', 'airframe_shadowing'}
    verifyEqual(tc, rule_based_policy(c{1}), 'power_control');
    verifyEqual(tc, rule_based_policy(c{1}, false, C.rule_mmse_db - 1), 'power_control');
    verifyEqual(tc, rule_based_policy(c{1}, false, C.rule_mmse_db), 'spatial_diversity+power_control');
end
verifyEqual(tc, rule_based_policy('none', false, 0, -Inf, 3, true), 'power_control');
verifyEqual(tc, rule_based_policy('none', true, 0, -Inf, 3, true), 'rate_reduce+power_control');
verifyEqual(tc, rule_based_policy('unknown', false, 0, -Inf, 3, true), 'power_control');
verifyEqual(tc, rule_based_policy('none', true, 0, 10, 3, true), 'channel_switch');      % interference in the slot
verifyEqual(tc, rule_based_policy('benign_interference', false, 0, -Inf, 3, true), 'no_action');
verifyEqual(tc, rule_based_policy('jamming', false, 0, -Inf, 3, true), 'channel_switch');
A = policy_actions();
verifyTrue(tc, all(ismember({'power_control', 'spatial_diversity+power_control', 'rate_reduce+power_control'}, A)));
[~, names] = branch_level({'none', 'antenna_fault', 'airframe_shadowing', 'jamming'});
verifyEqual(tc, names, {'none'; 'one_branch_lost'; 'jamming'});
end

function test_drop_alarm(tc)
% The monitor's drop alarm fires on a 4 dB step of our signal over thermal noise within a
% few cycles, and not on the clean link moving away at the largest rate, 1.4 dB/s
% (161 km/h at 0.28 km, 8.69 v / d), over 3 s.
A = policy_actions();
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'confirm', [2 2], ...
    'alarm_mode', 'class_drop', 'drop_db', 4);
o = struct('probs', double(strcmp(cls, 'none')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
o.feat(feature_index('log_ber')) = -6;
eb = @(e) e - 10*log10(PP.sps) + 10*log10(PP.bps);              % SINR (iot 0) for an Eb/N0 estimate e
p = base_params();
ramp = 20 / log(10) * p.v_max / (1000 * link_distance_km(15, p));
verifyLessThan(tc, ramp, 1.5);
dt = decision_config().period_ms / 1000;
seqs = {[15 * ones(1, 15), 11 * ones(1, 10)], 15 - ramp * dt * (0:149)};
first = nan(1, 2); conf = nan(1, 2);
for j = 1:2
    m = []; cfg = find(strcmp(A, 'no_action'));
    for k = 1:numel(seqs{j})
        x = o; x.feat(feature_index('sinr')) = eb(seqs{j}(k));
        [a, m, d] = policy_decide('rule_esc', x, cfg, m, PP, []);
        if d.drop_alarm && isnan(first(j)), first(j) = k; end
        if a ~= cfg && isnan(conf(j)), conf(j) = k; verifyEqual(tc, A{a}, 'power_control'); end
    end
end
verifyLessThanOrEqual(tc, first(1) - 15, 3);                     % the step at cycle 16
verifyLessThanOrEqual(tc, conf(1) - 15, 5);                      % confirmed, then the rule's dwell
verifyTrue(tc, isnan(first(2)) && isnan(conf(2)));
end

%% ---------- link, threats and dataset after the pre-launch review ----------
function test_reactive_trigger(tc)
% The reactive jammer listens to our transmitted frame (the Tx output, before any channel):
% with our signal gone at the UAV ('GCS' 0) it still jams, from the frame's first sample
% above its energy detector's threshold plus the reaction delay (3.75 us, 15 samples,
% Wilhelm et al.) to the frame's last, and is silent outside; after a path-loss step it
% keeps jamming at its fixed power.
p = base_params(); p.quiet_build = true; p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false;
p.gcs_tracked = false; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false; p.tdl = false;
p.wobble_random = false; p.cal_random = false; p.rx_sync = 'ideal'; p.int_rician_k = 30;
p.chain_amp_db = 0; p.chain_phase_deg = 0; p.active_threat = 'reactive_jamming'; p.jsr_db = 30;
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
src = sfroot().find('-isa', 'Stateflow.EMChart', 'Path', [mdl '/Threat']).Script;
verifyNotEmpty(tc, regexp(src, 'abs\(xt\(i\)\)\^2', 'once'));            % the trigger is our transmitter's output
verifyEmpty(tc, regexp(src, 'abs\(ys\(', 'once'));
set_link_snr(mdl, 20 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
link_seed(mdl, 41, 160);
set_param([mdl '/GCS'], 'Value', '0');
out = sim(mdl, 'StopTime', num2str(3 * p.frame_duration));
close_system(mdl, 0);
X = squeeze(out.get('Tx_IQ')); Y = out.get('Rx_IQ'); nv = thermal_nv(p);
dr = round(p.reactive_delay_s * p.symbol_rate * p.sps);
verifyEqual(tc, dr, 15);
for f = 2:3
    a = find(abs(X(:, f)).^2 > p.reactive_threshold / p.sps);
    P = mean(abs(Y(:, :, f)).^2, 2);
    verifyLessThan(tc, mean(P(1:a(1) + dr - 2)), 3 * nv);              % the quiet slot and the reaction delay
    verifyGreaterThan(tc, mean(P(a(1) + dr + 1:a(end))), 300 * nv);    % on over the frame
    verifyLessThan(tc, mean(P(a(end) + 2:end)), 3 * nv);               % off after it
end
% after a 22 dB path-loss step the jammer stays on, at the power the cap fixed for the run
p.active_threat = 'reactive_jamming+path_loss'; p.jsr_db = 16; p.path_loss_db = 22; p.pl_onset_frames = [4 4];
p.rx_sync = 'real';
evalc('build_threat_model(p)');
set_link_snr(mdl, 12 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
link_seed(mdl, 41, 160);
F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(8 * p.frame_duration)), p, 20);
close_system(mdl, 0);
verifyGreaterThan(tc, min(F.q_react), 10);
verifyEqual(tc, median(F.q_react(5:F.nf)), median(F.q_react(1:3)), 'AbsTol', 2);
verifyEqual(tc, F.act, ones(1, F.nf));
verifyEqual(tc, F.act_comp(2, :), double((1:F.nf) >= 4));
verifyEqual(tc, F.lev_db(1, 5:F.nf), 30 * ones(1, F.nf - 4), 'AbsTol', 0.5);   % at the cap after the step
end

function test_inband_cap_run(tc)
% The in-band cap holds on every antenna over the run (Liu et al.: 30 dB): a 23 dB jammer
% on a flight in which the airframe hides an antenna by 20 dB reaches about 30 dB over our
% signal there (43 dB if the cap left the depth out) and about 10 dB on the others, its
% power fixed; the recorded level never exceeds the cap; and the cap's reference is our
% signal's weakest antenna over the run, the depth included (flight_draws.m, d.cap_amp).
p = base_params(); p.quiet_build = true; p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false;
p.gcs_tracked = false; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false; p.tdl = false;
p.wobble_random = false; p.cal_random = false; p.rician_k = 30; p.int_rician_k = 30; p.chain_amp_db = 0;
p.chain_phase_deg = 0; p.jsr_db = 23; p.shadow_db = 20; [~, p.roll_deg] = shadow_roll_band(p.shadow_db, p);
mdl = 'UAV_GCS_Threat_Link'; nf = 20; qn = p.quiet_symbols * p.sps;
pw = zeros(3, p.n_rx);
for c = 1:3
    q = p;
    if c == 3, q.active_threat = 'airframe_shadowing'; else, q.active_threat = 'jamming+airframe_shadowing'; end
    evalc('build_threat_model(q)');
    set_link_snr(mdl, 40 + 10*log10(q.bits_per_symbol) - 10*log10(q.sps), q);
    d = link_seed(mdl, 51, 160);
    if c == 2, set_param([mdl '/GCS'], 'Value', '0'); end           % the jammer alone
    out = sim(mdl, 'StopTime', num2str((nf - 1) * q.frame_duration));
    U = out.get('Rx_IQ');
    pw(c, :) = reshape(mean(abs(U(qn+1:end, :, :)).^2, [1 3]), 1, []) - thermal_nv(q);
    if c == 1, F = extract_closed_loop_frames(out, q, 20); end
    close_system(mdl, 0);
end
hs = d.hidden(1);
verifyGreaterThan(tc, hs, 0);
verifyTrue(tc, all(d.hidden == hs));
verifyLessThan(tc, 20*log10(d.cap_amp / d.gcs_amp), -19);             % the depth is in the reference
jsr = 10*log10(pw(2, :) ./ pw(3, :)) - 10*log10(p.sps);              % in band: the jammer fills the sampled band, our signal 1 / sps of it
verifyEqual(tc, jsr(hs), 30, 'AbsTol', 1.5);
verifyEqual(tc, jsr(setdiff(1:p.n_rx, hs)), 10 * ones(1, p.n_rx - 1), 'AbsTol', 2);
verifyLessThanOrEqual(tc, max(F.lev_db(1, :)), 30 + 1e-6);
verifyGreaterThan(tc, min(F.lev_db(1, :)), 29);
verifyEqual(tc, F.act_comp(1:2, :), ones(2, F.nf));
end

function test_combination_on_air(tc)
% A combination is on the air while any of its components is: a spoofer with a sweeping
% jammer counts in every frame, the sweeper's own share kept per component; with gated
% components only the 10% rule of the gated threats holds.
verifyEqual(tc, threat_active('benign_interference+sweeping_jammer', [0 0.05 0.3 1]), [false false true true]);
verifyEqual(tc, threat_active('jamming+airframe_shadowing', [1 1]), [true true]);
verifyEqual(tc, threat_active('airframe_shadowing', [0 1]), [false true]);
p = base_params(); p.quiet_build = true; p.active_threat = 'spoofing+sweeping_jammer'; p.jsr_db = 16; p.seed = 11;
p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false; p.gcs_tracked = false; p.k_random = false;
p.gcs_aoa_random = false; p.body_random = false; p.wobble_random = false; p.jam_timing_random = false; p.tdl = false;
mdl = 'UAV_GCS_Threat_Link'; nfr = 8; gate = [25e-3 0.2e-3 0 0.5];
evalc('build_threat_model(p)');
set_link_snr(mdl, 15 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
link_seed(mdl, 11, 160);
set_param([mdl '/Gate'], 'Value', mat2str(gate));
F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str((nfr - 1) * p.frame_duration)), p, 20);
close_system(mdl, 0);
fs = p.symbol_rate * p.sps; ns = p.air_symbols * p.sps;
t = (0:ns-1)' / fs + (0:nfr-1) * round(p.cycle_s * fs) / fs;
g = sweep_window_s(p); a = mean(mod(t + gate(2), gate(1)) >= g(1) & mod(t + gate(2), gate(1)) < g(2), 1);
verifyGreaterThan(tc, nnz(a == 0), 0);
verifyEqual(tc, F.act, ones(1, nfr));                                   % the spoofer is always on the air
verifyEqual(tc, F.act_comp(1, :), ones(1, nfr));
verifyEqual(tc, F.act_comp(2, :), a, 'AbsTol', 1e-9);
verifyTrue(tc, all(isnan(F.act_comp(3, :))) && all(isnan(F.lev_db(3, :))));
verifyTrue(tc, all(isfinite(F.lev_db(1:2, :)), 'all'));
verifyEqual(tc, threat_active(p.active_threat, F.act), true(1, nfr));
end

function test_received_ebno(tc)
% The received Eb/N0 of a frame: the configured value less a path-loss step on the frames
% where it is on the air, in the dataset, the splits (the second test set too), the pools
% and the detector's blocks.
verifyEqual(tc, received_ebno('path_loss', 12, [0 0 1 1], 14), [12 12 -2 -2]);
verifyEqual(tc, received_ebno('jamming+path_loss', 12, [1 1; 0 1; NaN NaN], 14), [12 -2]);
verifyEqual(tc, received_ebno('jamming', 9, [1 1 1], 14), [9 9 9]);
verifyEqual(tc, received_ebno('none', 9, nan(3, 2), 14), [9 9]);
txt = fileread(which('run_dataset_sweep'));
verifyNotEmpty(tc, regexp(txt, 'D\.ebno_rx = \[D\.ebno_rx, received_ebno\(', 'once'));
verifyNotEmpty(tc, regexp(txt, 'dataset\.ebno_rx = ', 'once'));
verifyNotEmpty(tc, regexp(fileread(which('extract_spectrograms')), 'spec\.ebno_rx = ds\.ebno_rx', 'once'));
txt = fileread(which('prepare_data'));
verifyNotEmpty(tc, regexp(txt, 'splits\.\(names\{i\}\)\.ebno_rx = sp0\.ebno_rx\(m\)', 'once'));
verifyNotEmpty(tc, regexp(txt, 'splits\.test\.ebno_rx = sp0\.ebno_rx', 'once'));    % splits_fresh.mat
verifyNotEmpty(tc, regexp(fileread(which('pool_cell')), 'Q\.ebno_rx = \[Q\.ebno_rx', 'once'));
verifyEqual(tc, nargout('detector_block'), 4);
end

function test_dataset_balance(tc)
% Every class keeps its labelled frames: a path-loss cell N_SUB F_SUB / (TW - 1) sub-runs
% (9 labelled frames of 20), the WLAN N_SUB over its labelled share by the frame rule, the
% per-frame network's labels (about 0.58, 10), which holds the per-cycle labels' need too
% (above 0.8, at most 7), the sweeper over its (about 0.13, 46; per cycle about 0.56, 11);
% the extra sub-runs go round the folds from cell to cell, each level starting one fold
% further, so every fold holds about the same share of every Eb/N0 point.
p = base_params(); q = p; q.idle_rssi_hz = 0;
h = benign_hit_share(q);                                % the dataset's: 3000 runs of 20 frames
verifyGreaterThan(tc, h, 0.5); verifyLessThan(tc, h, 0.65);
verifyEqual(tc, round(6 / h), 10);
hc = benign_hit_share(p);                               % per decision cycle (threat_active.m with act_idle)
verifyGreaterThan(tc, hc, 0.8); verifyLessThanOrEqual(tc, round(6 / hc), 7);
verifyEqual(tc, max(round(6 / h), round(6 / hc)), 10);
hs = sweep_hit_share(q); hsc = sweep_hit_share(p);
verifyLessThan(tc, hs, hsc);
verifyEqual(tc, max(round(6 / hs), round(6 / hsc)), round(6 / hs));
verifyEqual(tc, round(6 / hs), 46, 'AbsTol', 3);
txt = fileread(which('run_dataset_sweep'));
verifyNotEmpty(tc, regexp(txt, 'round\(N_SUB \* F_SUB / \(TW - 1\)\)', 'once'));
verifyNotEmpty(tc, strfind(txt, 'q           = p0; q.idle_rssi_hz = 0;'));
verifyNotEmpty(tc, strfind(txt, 'max(round(N_SUB / hit_f), round(N_SUB / hit))'));
verifyNotEmpty(tc, strfind(txt, 'max(round(N_SUB / wlan_f), round(N_SUB / wlan))'));
verifyNotEmpty(tc, regexp(txt, 'FOLD\(nk \+ lv - 1\)', 'once'));
for ns = [8 10 13 46]                                   % fault and shadowing, WLAN, path loss, sweeper
    k = 0; fo = zeros(8, 6, ns);                        % 8 levels x 6 Eb/N0 points x ns sub-runs
    for lv = 1:8
        for e = 1:6
            for j = 1:ns, k = k + 1; fo(lv, e, j) = mod(k + lv - 2, 6) + 1; end
        end
    end
    for f = 1:6
        m = fo == f;
        verifyEqual(tc, nnz(m), 8 * ns);                                         % every fold the same share
        verifyEqual(tc, reshape(sum(m, [2 3]), 1, []), ns * ones(1, 8));          % of every level
        verifyLessThanOrEqual(tc, max(abs(reshape(sum(m, [1 3]), 1, []) - 8 * ns / 6)), 2);   % and Eb/N0 point
    end
    nf = arrayfun(@(i) numel(unique(fo(mod(i - 1, 8) + 1, ceil(i / 8), :))), 1:48);
    verifyEqual(tc, nf, 6 * ones(1, 48));                                       % every cell in every fold
end
end

function test_noise_burst_duty(tc)
% Noise bursts, one of two measured patterns per flight. Xu et al.'s random jammer at their
% duties (50% and 77.5%): bursts of U[0, 31] symbols and sleeps that give the duty, at most
% 31 symbols, so the share of the time on matches the duty, a burst lasts 15.5 symbols on
% average and a 32-symbol quiet slot is hardly ever free of it. Marti et al.'s sparse jammer
% J4 at 20%: one-symbol slots of its own clock, each jammed with probability 0.2, so a run of
% jammed slots lasts 1 / (1 - 0.2) = 1.25 symbols on average and a 32-symbol window is free
% of it with probability 0.8^32 = 0.08%.
p = base_params(); p.quiet_build = true; p.active_threat = 'noise_burst'; p.jsr_db = 30; p.seed = 11;
p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false; p.gcs_tracked = false; p.k_random = false;
p.gcs_aoa_random = false; p.body_random = false; p.wobble_random = false; p.jam_timing_random = false; p.tdl = false;
p.int_rician_k = 30; p.cal_random = false;
mdl = 'UAV_GCS_Threat_Link'; nv = thermal_nv(p);
evalc('build_threat_model(p)');
set_link_snr(mdl, 10 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
for a = [0.2 0.5 0.775]
    link_seed(mdl, 11, 160);
    set_param([mdl '/GCS'], 'Value', '0');
    set_param([mdl '/Gate'], 'Value', mat2str([20e-3 0 0.5 a]));
    Y = sim(mdl, 'StopTime', num2str(12 * p.frame_duration)).get('Rx_IQ');
    on = squeeze(mean(abs(Y).^2, 2)) > 30 * nv;                         % samples x frames
    verifyEqual(tc, mean(on, 'all'), a, 'AbsTol', 0.05 + 0.03 * (a > 0.2));
    r = diff([false; on(:); false]); len = (find(r == -1) - find(r == 1)) / p.sps;
    w = 32 * p.sps; W = reshape(on(1:floor(size(on, 1) / w) * w, :), w, []);
    free = mean(~any(W, 1));                                            % 32-symbol windows without a jammed sample
    if a == 0.2
        verifyEqual(tc, mean(len), 1 / (1 - a), 'AbsTol', 0.15);
        verifyLessThan(tc, free, 0.01);
    elseif a == 0.5
        verifyEqual(tc, mean(len), p.burst_on_sym / 2, 'AbsTol', 4);
        verifyLessThan(tc, free, 0.05);
    end
end
close_system(mdl, 0);
end

function test_shadow_burial(tc)
% Sun et al. measured their events at 1.4-2.9 deg elevation (Part IV, Sec. II), where the
% roll sets how deep the airframe lies in the line of sight; in their turns the station
% passed the beam. An event is paired with their fit by its deepest burial, the bank with the
% GCS abeam, through the equivalent roll at 2.9 deg (shadow_equiv_roll.m): their geometry
% maps onto itself; a 15 deg elevation under a 16.1 deg bank grazes the belly by 1.1 deg,
% Sun et al.'s 4 deg roll, and takes no level. Within an event the depth follows the burial
% (Sun et al.'s shape on its progress), so the whole depth lies only near the deepest
% burial, at least the band's smallest roll less 2.9 deg (13.2 deg at 16.1 deg, 29.1 deg at
% 32 deg), beyond what Sun et al.'s geometry gives at that roll anywhere off the nose (5.2
% and 12.8 deg); the dataset's shadowing flights carry exactly that share.
p = base_params(); es = p.shadow_el_deg;
verifyEqual(tc, shadow_equiv_roll(0, es, 5:5:55, 0, es), 5:5:55, 'AbsTol', 1e-9);
[e, dl] = shadow_equiv_roll(0, 15, 16.1, 0, es);
verifyEqual(tc, [dl e], [1.1 4.0], 'AbsTol', 1e-9);
verifyEqual(tc, shadow_frame(0, 15, 16.1, 16.1, 0, 3, [16.1 25], 30, 20, 8, es), 0);
smin = @(lo) asind(cosd(es) * 0.5 * sind(lo) - sind(es) * cosd(lo));    % Sun et al.'s, the GCS 30 deg off the nose
verifyEqual(tc, smin([16.1 32.0]), [5.16 12.81], 'AbsTol', 0.01);
sh = @(x) (3 * x - x .^ 3) / 2;
[Bt, E, R] = ndgrid(-90:5:60, [0 1 3 8 16 23], 16:2:57);
for i = 1:numel(Bt)
    for band = {[16.1 25.0], [32.0 57.9]}
        [k, g] = shadow_frame(Bt(i), E(i), R(i), R(i), 0, 3, band{1}, 30, 20, 8, es);
        if k == 0, continue; end
        [ep, dp] = shadow_equiv_roll(0, E(i), R(i), 0, es); [~, dl] = shadow_equiv_roll(Bt(i), E(i), R(i), 0, es);
        verifyTrue(tc, ep >= band{1}(1) && ep <= band{1}(2));
        verifyEqual(tc, g, sh(min(1, max(0, dl / dp))), 'AbsTol', 1e-9);
        if g > 0.99, verifyGreaterThan(tc, dl, max(0.9 * (band{1}(1) - es), smin(band{1}(1)))); end
    end
end
q = p; q.active_threat = 'airframe_shadowing'; q.roll_in_frames = q.pl_onset_det; q.cap_frames = 20;
for L = [6 25]
    q.shadow_db = L; s = shadow_spec(q); n = 0; k = 0;
    while n < 30
        k = k + 1;
        v = 30 + 130 * mod(k * 0.618, 1); eb = q.EbNo_dB(1 + mod(k, numel(q.EbNo_dB)));
        d = flight_draws(3100000 + k, v / 3.6 * q.carrier_freq / q.c_light, q, struct('ebno', eb));
        if ~any(d.hidden > 0), continue; end
        n = n + 1;
        att = [d.gcs_aoa d.el_deg d.roll d.pitch d.wobble d.roll_in];
        [ep, dp] = shadow_equiv_roll(0, d.el_deg, d.bank, d.pitch, es);
        verifyTrue(tc, ep >= s(2) - 1e-9 && ep <= s(3) + 1e-9);
        for j = find(d.hidden > 0)
            [bt, rt] = turn_attitude(att, d.yaw, (j - 1) * q.cycle_s);
            [~, dl] = shadow_equiv_roll(bt, d.el_deg, abs(rt), d.pitch, es);
            [~, ds] = shadow_equiv_roll(bt, d.el_deg, d.roll_in(3), d.pitch, es); ds = max(ds, 0) * (d.roll_in(3) > 0);
            verifyEqual(tc, d.shadow_g(j), sh(min(1, max(0, (dl - ds) / (dp - ds)))), 'AbsTol', 1e-9);
            if d.shadow_g(j) > 0.99, verifyGreaterThan(tc, dl, smin(s(2))); end
        end
    end
end
end

function test_los_phase_turns(tc)
% An interferer's line of sight turns with the heading, and its Doppler shift with it,
% fd sin(aoa + heading change) at every instant; its phase is that frequency's integral
% (los_phase.m): in closed form for a constant or steadily turning heading, over a roll-in
% within 2e-3 rad of a fine integral; the threat block (the frame's start, then the
% frame's frequency) and the idle time (idle_rssi.m, emitter_idle.m) take the same law.
fd = 358; t = [0 0.05 0.3 0.9 1.25 1.5 2.4]'; tt = (0:1e-6:2.4)';
for att = {[12 3 -30 0 0 0 0 0.1 25 0], [12 3 -30 0 0 0 0 -0.5 25 0], [12 3 30 0 0 0 0 -5 25 0]}
    a = att{1}; y = 15 * sign(a(3));
    [~, ~, dg] = turn_attitude(a, y, tt);
    ref = 2*pi*fd * interp1(tt, cumtrapz(tt, sind(40 + dg)), t);
    verifyEqual(tc, los_phase(40, a, y, fd, t), ref, 'AbsTol', 2e-3);
end
verifyEqual(tc, los_phase(40, [0 0 20 0 0 0 0], 10, fd, t), 2*pi*fd * (cosd(40) - cosd(40 + 10 * t)) / deg2rad(10), 'AbsTol', 1e-9);
verifyEqual(tc, los_phase(40, zeros(1, 10), 0, fd, t), 2*pi*fd * sind(40) * t, 'AbsTol', 1e-9);
a = [0 0 30 0 0 0 0 0.2 25 0]; h = 1e-5;
for t0 = [0.1 0.6 1.0 2.2]
    [~, ~, dp] = turn_attitude(a, 20, t0);
    f = (los_phase(40, a, 20, fd, t0 + h) - los_phase(40, a, 20, fd, t0 - h)) / (2 * h) / (2*pi);
    verifyEqual(tc, f, fd * sind(40 + dp), 'AbsTol', 0.5);
end
verifyNotEmpty(tc, strfind(src_of('build_threat_model'), ...
    'los_phase(aoa(%d), att, yaw, fd, t(1)) + 2*pi*fd*sind(aoa(%d) + dp) * (t - t(1))'));
verifyNotEmpty(tc, strfind(fileread(which('idle_rssi')), 'los_phase(ctx.aoa(c), att, ctx.yaw, ctx.fd, tq)'));
verifyNotEmpty(tc, strfind(fileread(which('emitter_idle')), 'los_phase(be, ctx.att, ctx.yaw, ctx.fd * cosd(ee(u)), tq)'));
end

function test_shadow_k_onset(tc)
check_shadow_k_onset(tc, 3);
end

function test_shadow_k_onset_4_antennas(tc)
%% Profile 3's array: the same checks with four antennas.
check_shadow_k_onset(tc, 4);
end

function check_shadow_k_onset(tc, nrx)
% The hidden antenna keeps its own K-factor until its loss counts as an event (5 dB, Sun et
% al., Sec. III) and has the shadow's (-16 dB, Fig. 12) from then on, so the frames labelled
% clean before the onset carry no shadowed K: our signal's weakest antenna (sig_weak_db.m)
% and the channel's code alike.
p = base_params_n(nrx); q = p; q.active_threat = 'airframe_shadowing'; q.shadow_db = 20;
s = shadow_spec(q); bdy = ones(1, q.n_rx); att = [0 2 30 0 0 0 0 0 25 0]; yaw = 20; kd = 15;
pre = 0; post = 0;
for t1 = 0.1:0.05:1.3
    [b, r] = turn_attitude(att, yaw, t1); [~, r0] = turn_attitude(att, yaw, 0);
    [hs, gs] = shadow_frame(b, 2, r, [30 0], 0, q.n_rx, s(2:3), s(4), 20, s(5), s(8));
    gl2 = 10^((uav_attitude_db(2, b, r, 0, -30) - uav_attitude_db(2, 0, r0, 0, -30)) / 10);
    m = @(k) 10^(k / 10) / (10^(k / 10) + 1) * gl2 + 1 / (10^(k / 10) + 1);
    x = m(kd) * ones(1, q.n_rx);
    if hs > 0
        kh = kd; if s(1) * gs >= s(7), kh = s(6); post = post + 1; else, pre = pre + 1; end
        x(hs) = 10^(-s(1) * gs / 10) * m(kh);
    end
    verifyEqual(tc, sig_weak_db(att, yaw, t1, [t1; t1], kd, bdy, s, 20, -30), 10*log10(min(x)), 'AbsTol', 1e-9);
end
verifyGreaterThan(tc, pre, 0); verifyGreaterThan(tc, post, 0);
q.quiet_build = true; mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(q)');
ch = sfroot().find('-isa', 'Stateflow.EMChart', 'Path', [mdl '/Channel']);
src = ch.Script;
verifyNotEmpty(tc, strfind(src, sprintf('if %.6f * gs >= %.6f', 20, 5)));
verifyNotEmpty(tc, strfind(src, sprintf('Kk = %.10g;', 10^(-16 / 10))));
verifyEmpty(tc, strfind(src, 'kdb(1) + gs *'));
close_system(mdl, 0);
end

function test_roll_in_every_class(tc)
% In the detector's sub-runs (p.roll_in_frames) every turning flight rolls into its turn,
% whatever its class, from its own 'roll' stream: the clean link and every threat alike,
% the rate as roll_rate.m draws it and the start uniform over the times that put some of
% the roll-in inside the run, level flight before it; such a flight hides no antenna and
% its labels stay its threat's. Without p.roll_in_frames (the pools) a flight that the data
% place no event in holds its bank; the dataset's base params ask for the roll-in, so its
% clean class rolls in as every threat does.
p = base_params(); p.roll_in_frames = p.pl_onset_det; p.cap_frames = 20; cyc = p.cycle_s;
for thr = {'none', 'jamming', 'antenna_fault', 'path_loss'}
    q = p; q.active_threat = thr{1}; n = 0;
    for s = 1:120
        fd = (30 + 130 * mod(s * 0.618, 1)) / 3.6 * q.carrier_freq / q.c_light;
        d = flight_draws(3200000 + s, fd, q, struct('ebno', 9));
        if d.bank == 0, verifyEqual(tc, d.roll_in, [0 0 0]); continue; end
        r = rand(seed_stream(3200000 + s, 'roll'), 1, 3);
        w = roll_rate(r(1), d.bank, q); T = d.bank / w;
        verifyEqual(tc, d.roll_in, [-T + r(3) * (T + 19 * cyc), w, 0], 'AbsTol', 1e-12);
        verifyTrue(tc, all(d.hidden == 0) && isnan(d.onset_frame));
        att = [d.gcs_aoa d.el_deg d.roll d.pitch d.wobble d.roll_in];
        tf = (0:19) * cyc;
        [b0, ro] = turn_attitude(att, d.yaw, tf);
        verifyEqual(tc, b0(1), d.gcs_aoa);
        verifyEqual(tc, ro(tf <= d.roll_in(1)), zeros(1, nnz(tf <= d.roll_in(1))));
        k = tf >= d.roll_in(1) + T;
        verifyEqual(tc, ro(k), d.roll * ones(1, nnz(k)), 'AbsTol', 1e-9);
        n = n + 1;
    end
    verifyGreaterThan(tc, n, 100);
end
q = p; q.roll_in_frames = []; q.active_threat = 'none';
verifyEqual(tc, flight_draws(3200001, 300, q, struct('ebno', 9)).roll_in, [0 0 0]);
src = fileread(which('run_dataset_sweep'));
i0 = strfind(src, 'p0.roll_in_frames = p0.pl_onset_det;');
verifyNotEmpty(tc, i0);
verifyLessThan(tc, i0(1), strfind(src, 'p = p0; p.active_threat = ''none''; p.seed = [];'));
verifyLessThan(tc, i0(1), strfind(src, 'p = p0; p.active_threat = cfg.name;'));
verifyEmpty(tc, regexp(src, 'roll_in_frames = \[\]', 'once'));
q = p; q.active_threat = 'none'; q.quiet_build = true; mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(q)');
d = link_seed(mdl, 3200002, 300, struct('ebno', 9, 'alt_m', NaN, 'k_sig_db', NaN));
a = str2num(get_param([mdl '/Att'], 'Value')); %#ok<ST2NM>
verifyEqual(tc, a(8:10), d.roll_in, 'AbsTol', 1e-8);
verifyGreaterThan(tc, d.roll_in(2), 0);
close_system(mdl, 0);
end

function test_shadow_reach(tc)
% A level is flown only where the airframe can bank deep enough: with the GCS at elevation el
% the smallest bank whose equivalent roll reaches the band is lo - 2.9 + el, and a turn at
% speed v banks at most atand(min(tan(57.9 deg), w_max v / g)) (heading_rate.m), so below
% g tan(lo - 2.9 + el) / w_max (shadow_speed_floor.m at el) no flight hides an antenna, and
% none at all where that bank exceeds 57.9 deg; just above it the largest bank reaches the
% band. Seeded flights over the whole envelope at the shortest distance agree: none below
% the floor at their altitude hides one, some above it do (shadow_alt_floor.m,
% hides_antenna.m).
p = base_params(); g = 9.81; wm = deg2rad(p.yaw_rate_max); es = p.shadow_el_deg;
verifyEqual(tc, shadow_speed_floor([16.1 57.9; 32.0 57.9], p), shadow_speed_floor([16.1 57.9; 32.0 57.9], p, 0));
el = [0 2 5 10 20 23]; bd = shadow_roll_band(25, p);
vf = shadow_speed_floor(bd, p, el);
verifyEqual(tc, vf, 3.6 * max(p.shadow_v_min, g * tand(bd(1) - es + el) / wm), 'RelTol', 1e-12);
verifyEqual(tc, shadow_speed_floor(bd, p, 29), Inf);                    % 58.1 deg of bank
verifyEqual(tc, shadow_speed_floor(bd, p, 28.5), 3.6 * g * tand(bd(1) - es + 28.5) / wm, 'RelTol', 1e-12);
bmax = @(v) atand(min(tand(p.roll_max_deg), wm * v / 3.6 / g));
for i = 1:numel(el)
    verifyGreaterThanOrEqual(tc, shadow_equiv_roll(0, el(i), bmax(vf(i) + 1e-6), 0, es), bd(1) - 1e-6);
    verifyLessThan(tc, shadow_equiv_roll(0, el(i), bmax(vf(i) - 1e-3), 0, es), bd(1));
end
q = p; q.shadow_db = 25; eb = q.EbNo_dB(end); d = 1000 * link_distance_km(eb, q);
verifyEqual(tc, shadow_alt_floor([15 120; 60 90], eb, q), ...
    reshape(shadow_speed_floor(bd, q, asind(([15 60 120 90] - q.gcs_h_m) / d)), 2, 2), 'RelTol', 1e-12);
verifyEqual(tc, shadow_alt_floor(NaN, eb, q), shadow_speed_floor(bd, q));   % no altitude: the GCS on the horizon
verifyEqual(tc, shadow_alt_floor(50, NaN, q), shadow_speed_floor(bd, q));
q.active_threat = 'airframe_shadowing'; q.cap_frames = 20;
for L = [6 25]
    q.shadow_db = L; nb = 0; na = 0;
    for k = 1:500
        v = 161 * mod(k * 0.618, 1); a = q.alt_range_m(1) + diff(q.alt_range_m) * mod(k * 0.382 + 0.1, 1);
        h = hides_antenna(3300000 + k, v, q, struct('ebno', eb, 'alt_m', a, 'k_sig_db', NaN));
        r = v >= shadow_alt_floor(a, eb, q);
        verifyFalse(tc, h && ~r);
        nb = nb + ~r; na = na + h;
    end
    verifyGreaterThan(tc, nb, 50); verifyGreaterThan(tc, na, 5);
end
end

function test_level_calibration(tc)
% Each antenna's receiver reports its level within the RSSI accuracy of an AD9361-class
% radio (+-2 dB, drawn per flight from its own stream): RSSI and interference over thermal
% move by the reference antenna's error, the antenna gains by each one's; SINR and the
% decoded bits do not.
p = base_params();
d = flight_draws(17, 160, p);
verifyEqual(tc, d.cal_db, 2 * (2 * rand(seed_stream(17, 'cal'), 1, p.n_rx) - 1), 'AbsTol', 1e-12);
C = cell2mat(arrayfun(@(s) getfield(flight_draws(s, 160, p), 'cal_db'), (1:2000)', 'UniformOutput', false));
verifyTrue(tc, all(abs(C(:)) <= 2)); verifyGreaterThan(tc, max(abs(C(:))), 1.95);
p.quiet_build = true; p.active_threat = 'jamming'; p.jsr_db = 10; p.tdl = false;
mdl = 'UAV_GCS_Threat_Link';
F = cell(1, 2);
for k = 1:2
    p.cal_random = k == 2;
    evalc('build_threat_model(p)');
    set_link_snr(mdl, 12 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
    d = link_seed(mdl, 17, 160);
    F{k} = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(6 * p.frame_duration)), p, 20);
    close_system(mdl, 0);
end
verifyEqual(tc, F{1}.cal_db, zeros(1, p.n_rx));
verifyEqual(tc, F{2}.cal_db, d.cal_db, 'AbsTol', 1e-9);
verifyEqual(tc, F{2}.ref, F{1}.ref);
verifyEqual(tc, F{2}.sinr, F{1}.sinr, 'AbsTol', 1e-6);
verifyEqual(tc, F{2}.ber, F{1}.ber);
verifyEqual(tc, F{2}.rssi - F{1}.rssi, d.cal_db(F{1}.ref), 'AbsTol', 1e-6);
verifyEqual(tc, F{2}.iot - F{1}.iot, d.cal_db(F{1}.ref), 'AbsTol', 1e-6);
verifyEqual(tc, F{2}.gain_ant - F{1}.gain_ant, repmat(d.cal_db(:), 1, F{1}.nf), 'AbsTol', 1e-6);
verifyEqual(tc, F{2}.q_react, F{1}.q_react, 'AbsTol', 1e-6);
end

function test_los_doppler(tc)
% Our LoS carries the Doppler of the GCS direction, fd cos(elevation) sin(direction): the
% receiver finds +fd with the GCS ahead, -fd behind, none abeam (no oscillator offset).
p = base_params(); p.quiet_build = true; p.active_threat = 'none'; p.int_aoa_random = false; p.yaw_random = false;
p.corr_random = false; p.gcs_tracked = false; p.k_random = false; p.rician_k = 40; p.gcs_aoa_random = false;
p.body_random = false; p.wobble_random = false; p.tdl = false; p.cfo_ppm = 0;
mdl = 'UAV_GCS_Threat_Link'; fd = p.v_max * p.carrier_freq / p.c_light;
for b = [90 -90 0]
    p.gcs_aoa_deg = b;
    evalc('build_threat_model(p)');
    set_link_snr(mdl, 20 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
    link_seed(mdl, 13, fd);
    F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(5 * p.frame_duration)), p, 20);
    verifyEqual(tc, median(F.cfo_hz), fd * sind(b), 'AbsTol', 40);
    close_system(mdl, 0);
end
end

function test_citations_in_library(tc)
% The code cites only sources in the library: no Cui et al. (path loss, altitude), no
% Boeing patent (tracker fallback), no Fedde & Carter or Ginart (connector faults), no
% ministry rule (the e.i.r.p. cap is ETSI EN 300 328's); Heath's 5 dB is the imbalance
% indicator of Table 2.
f = tc.TestData.tree;
f = f(~contains({f.folder}, [filesep 'legacy']) & ~strcmp({f.name}, 'test_core.m'));
bad = {};
for i = 1:numel(f)
    t = f(i).text;
    if ~isempty(regexp(t, 'Cui et al|Boeing|8,503,941|Fedde|Ginart|Ministry of Comm|6,147,985', 'once'))
        bad{end+1} = f(i).name; %#ok<AGROW>
    end
end
verifyEmpty(tc, bad, strjoin(bad, ', '));
t = fileread(which('init_params'));
verifyNotEmpty(tc, regexp(t, 'severely degraded antenna connection', 'once'));
verifyNotEmpty(tc, regexp(t, 'Simunek et al\. 2011', 'once'));
end

%% ---------- unknown-threat statistic, KPI 1 Eb/N0, masking, timing load ----------
function test_ood_window_monitor(tc)
% The unknown-threat statistic of the offline readings (ood_window.m) is the decision
% cycle's: the mean over the last unk_win cycles of the run, partial at its start, the same
% flag cycle by cycle as policy_monitor.m; frames given out of order are put in time order,
% and every run has its own window.
A = policy_actions();
PP = struct('actions', {A}, 'classes', {{'none', 'jamming'}}, 'sps', 4, 'bps', 2, 'maha_thr', -1, 'unk_win', 5);
rng(11); mh = -1 + 0.8 * randn(1, 30);
o = struct('probs', [0.9 0.1], 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
o.feat(feature_index('log_ber')) = -6;
mem = policy_monitor('init', 1, numel(A)); cfg = find(strcmp(A, 'no_action'));
flag = false(1, 30);
for k = 1:30
    x = o; x.maha = mh(k); x.unknown = mh(k) < PP.maha_thr;
    mem = policy_monitor('update', mem, x, PP, cfg);
    flag(k) = mem.unk_now(1);
end
w = ood_window(mh, ones(1, 30), 1:30, 5);
verifyEqual(tc, flag, w' < PP.maha_thr);
verifyEqual(tc, w(1:3)', cumsum(mh(1:3)) ./ (1:3), 'AbsTol', 1e-12);   % partial windows at the start
p = randperm(30);
verifyEqual(tc, ood_window(mh(p), ones(1, 30), p, 5), w(p), 'AbsTol', 1e-12);
verifyEqual(tc, ood_window(mh, [ones(1, 15), 2 * ones(1, 15)], 1:30, 5), ...
    [ood_window(mh(1:15), ones(1, 15), [], 5); ood_window(mh(16:30), ones(1, 15), [], 5)], 'AbsTol', 1e-12);
verifyEqual(tc, ood_window(mh, ones(1, 30), [], 1), mh(:));
end

function test_ood_fold_metrics(tc)
% Every score read as the decision cycle reads it: a window over the whole sub-run in time
% order, labelled by its newest frame, so an isolated held-out frame shares its window with
% known neighbours (the held-out frames are not joined); the selection reads the
% validation frames only, and FPR95 takes its threshold from the known validation windows.
s = ones(1, 12); s([4 9]) = -2;                               % two isolated held-out frames
T = struct('run', ones(12, 1), 'pos', (1:12)', 'kn', true(12, 1), 'un', false(12, 1));
T.un([4 9]) = true; T.kn = ~T.un;
Q = ood_fold_metrics(struct('a', s), T, struct('a', s), T, {'a'}, [1 4], 0.95);
verifyEqual(tc, Q.test(1, 1), 1);                             % per frame: separated
verifyEqual(tc, Q.test(1, 2), 0.7, 'AbsTol', 1e-12);          % 4 cycles: 4 known windows above, 6 tied at 0.25
p = [12 1 5 3 9 2 4 11 6 8 7 10];                             % the same frames out of time order
T2 = struct('run', ones(12, 1), 'pos', p', 'kn', ~ismember(p', [4 9]), 'un', ismember(p', [4 9]));
Q2 = ood_fold_metrics(struct('a', s(p)), T2, struct('a', s(p)), T2, {'a'}, [1 4], 0.95);
verifyEqual(tc, Q2.test, Q.test, 'AbsTol', 1e-12);
% 'a' separates on validation, 'b' on the test frames: the selection takes 'a'
k10 = (1:10)';
V = struct('run', [ones(10, 1); 2 * ones(10, 1)], 'pos', [k10; k10], 'kn', [true(10, 1); false(10, 1)], ...
    'un', [false(10, 1); true(10, 1)]);
Sv = struct('a', [linspace(1, 2, 10), zeros(1, 10)], 'b', [linspace(1, 2, 10), 1.5 * ones(1, 10)]);
St = struct('a', [linspace(1, 2, 10), 1.5 * ones(1, 10)], 'b', [linspace(1, 2, 10), zeros(1, 10)]);
Q = ood_fold_metrics(Sv, V, St, V, {'a', 'b'}, 1, 0.95);
verifyEqual(tc, Q.val(:)', [1 0.5], 'AbsTol', 1e-12);
verifyEqual(tc, Q.test(:)', [0.5 1], 'AbsTol', 1e-12);
verifyEqual(tc, ood_select(Q.val', true(1, 2)), 1);
verifyEqual(tc, Q.thr(:)', [1 1], 'AbsTol', 1e-12);           % the lowest of 10 known validation windows
verifyEqual(tc, Q.fpr(:)', [1 0]);
end

function test_ood_loto_split(tc)
% The frames of one held-out threat: no frame of its sub-runs trains, stops the training,
% fits a model or is read as known, the frames the frame rule calls clean included; the
% known windows of the selection come from the other half of the validation sub-runs, the
% halves a checkerboard over level and Eb/N0 within each class; the labels are the frame
% rule's; the reading is the second test set, z-scored with the known training frames'
% statistics.
rng(12);
cls = {'none', 'jamming', 'spoofing'};
i = floor((0:59)' / 5); c = mod(i, 3) + 1;               % 12 sub-runs of 5 frames: none, jamming, spoofing, ...
yf = c; yf(c == 2 & mod((0:59)', 5) == 0) = 1;           % a jamming sub-run's first frame holds no jamming
lvr = 1 + mod(floor(i / 3), 2); lvr(c == 1) = NaN;      % levels 1 2 1 2 per threat, Eb/N0 0 dB then 3 dB
mk = @(r0) struct('X', rand(4, 4, 1, 60), 'feats', randn(60, 2), 'Y', categorical(cls(c), cls), ...
    'Y_frame', categorical(cls(yf), cls), 'run', r0 + i, 'pos', mod((0:59)', 5) + 1, 'ebno', 3 * floor(i / 6), ...
    'level', lvr);
sp = struct('train', mk(1), 'val', mk(101), 'norm', struct('feat_mean', [1 -1], 'feat_std', [2 3]), ...
    'classes', {cls'});
fresh = mk(201); fresh.X = fresh.X(:, :, :, 1:30); fresh.feats = fresh.feats(1:30, :);
fresh.Y = fresh.Y(1:30); fresh.Y_frame = fresh.Y_frame(1:30); fresh.run = fresh.run(1:30); fresh.pos = fresh.pos(1:30);
[tr, vfit, va, vk, te] = ood_loto_split(sp, fresh, 'jamming');
jr = 1 + [1 4 7 10];                                     % the jamming sub-runs of the training split
verifyEqual(tc, categories(tr.Y)', {'none', 'spoofing'});
verifyEqual(tc, numel(tr.Y), 40);                                % without the jamming sub-runs' clean first frames
verifyFalse(tc, any(ismember(tr.run, jr)));
verifyEqual(tc, mean(tr.feats, 1), [0 0], 'AbsTol', 1e-12);
verifyEqual(tc, std(tr.feats, 0, 1), [1 1], 'AbsTol', 1e-12);
verifyFalse(tc, any(vfit.Y == 'jamming'));
verifyFalse(tc, any(ismember(vfit.run, 100 + jr)));
verifyEqual(tc, va.sel, ismember(sp.val.run, 101 + [0 1 2 9 10 11]));   % per class: (level 1, 0 dB), (2, 3 dB)
verifyEqual(tc, va.own, ismember(sp.val.run, 100 + jr));
verifyEqual(tc, te.own, ismember(fresh.run, 200 + jr));
verifyTrue(tc, all(ismember(vfit.run, 101 + [3 5 6 8])));
verifyEqual(tc, numel(vfit.Y), 20);
verifyEqual(tc, numel(va.Y), 60);
verifyEqual(tc, sum(va.Y ~= 'jamming' & va.own), 4);             % clean by the frame rule, not known
verifyEqual(tc, numel(vfit.Y) + sum(va.sel & va.Y ~= 'jamming' & ~va.own), 40);
verifyTrue(tc, all(vk.Y == 'jamming')); verifyEqual(tc, numel(vk.Y), 16);
verifyEqual(tc, te.X, fresh.X);
verifyEqual(tc, te.Y, fresh.Y_frame(:));
src = fileread(which('eval_ood_detection'));
verifyNotEmpty(tc, strfind(src, '''kn'', ismember(yv, known) & va.sel & ~va.own'));
verifyNotEmpty(tc, strfind(src, '''kn'', ismember(yt, known) & ~te.own'));
raw = @(f) f .* sp.norm.feat_std + sp.norm.feat_mean;
k = ~ismember(sp.train.run, jr);
mu = mean(raw(sp.train.feats(k, :)), 1); sd = std(raw(sp.train.feats(k, :)), 0, 1);
verifyEqual(tc, te.feats, (raw(fresh.feats) - mu) ./ sd, 'AbsTol', 1e-12);
verifyEqual(tc, te.pos, fresh.pos);
end

function test_ood_thresholds_window(tc)
% The unknown-threat threshold is the 5% quantile of the statistic the decision cycle
% compares with it: the production score's mean over the last ood.win cycles of each
% validation sub-run; a detector with another window recomputes it.
d = fullfile(tc.TestData.tmp, 'oodthr'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
[net, ood, X, F] = tiny_detector();
ood.win = 4;
run = repelem((1:10)', 8); pos = repmat((1:8)', 10, 1);
splits.val = struct('X', X, 'feats', F', 'run', run, 'pos', pos);
save('data/splits.mat', 'splits');
save('data/trained_detector.mat', 'net', 'ood');
T = ood_thresholds(0.95);
mh = ood_scores(net, ood, X, F);
mw = sort(ood_window(mh, run, pos, 4));
mf = sort(mh(:));
q = max(1, ceil((1 - 0.95) * 80));                            % the quantile's index, as ood_thresholds
verifyEqual(tc, T.maha, mw(q), 'AbsTol', 1e-12);
verifyEqual(tc, T.maha_val, mw, 'AbsTol', 1e-12);
verifyEqual(tc, T.maha_frame, mf(q), 'AbsTol', 1e-12);
verifyEqual(tc, [T.win, T.n_val], [4 80]);
verifyNotEqual(tc, T.maha, T.maha_frame);
ood.win = 1; save('data/trained_detector.mat', 'net', 'ood');
T1 = ood_thresholds(0.95);
verifyEqual(tc, [T1.win, T1.maha], [1 mf(q)], 'AbsTol', 1e-12);
end

function test_kpi_ebno(tc)
% KPI 1 reads a frame at the Eb/N0 our signal is received with: a clean frame after a
% path-loss step's window at the configured Eb/N0 less the step, in the bin of the grid
% point at or below it, beyond range below the grid; a frame judged as path_loss at the
% link's Eb/N0 when the step began; the dataset's ebno_rx when present.
cls = {'none', 'path_loss', 'jamming'};
y = {'none', 'none', 'path_loss', 'path_loss', 'path_loss', 'none', 'none', 'none'};
P = struct('ebno', [12 * ones(8, 1); 3 * ones(8, 1); 0; 6; 9; 15], ...
    'Y', categorical([y, y, {'none', 'jamming', 'none', 'none'}], cls)', ...
    'run', [ones(8, 1); 2 * ones(8, 1); (3:6)'], 'pos', [(1:8)'; (1:8)'; ones(4, 1)], ...
    'level', [10 * ones(8, 1); 13 * ones(8, 1); NaN; 30; NaN; NaN]);
[bin, eb, rx, brx] = kpi_ebno(P, P.Y, cls);
verifyEqual(tc, rx(1:8)', [12 12 2 2 2 2 2 2]);
verifyEqual(tc, eb(1:8)', [12 12 12 12 12 2 2 2]);
verifyEqual(tc, bin(1:8)', [12 12 12 12 12 0 0 0]);
verifyEqual(tc, brx(3:5)', [0 0 0]);
verifyEqual(tc, bin(9:13)', [3 3 3 3 3]);
verifyTrue(tc, all(isnan(bin(14:16))));                       % received at -10 dB: below the grid
verifyEqual(tc, bin(17:20)', [0 6 9 15]);                     % no step: the configured Eb/N0
t = P.Y; t(6) = 'path_loss';                                  % a fused target: the onset in its window
b2 = kpi_ebno(P, double(t), cls);
verifyEqual(tc, b2(6), 12);
P.ebno_rx = rx; P.ebno_rx(6:8) = 9 - 1e-12;                   % the dataset's value, a rounding below 9 dB
b3 = kpi_ebno(P, P.Y, cls);
verifyEqual(tc, b3(6:8)', [9 9 9]);
end

function test_balanced_macro_f1(tc)
% The prevalence-normalized reading: with ten times more clean frames, 5% of them read as
% the threat lower its plain precision, not its precision at equal priors; with equal
% class counts both readings agree; a class absent among the true labels is out of the mean.
cls = {'none', 'jamming'};
yt = categorical([repmat({'none'}, 1, 1000), repmat({'jamming'}, 1, 100)], cls);
yp = yt; yp(1:50) = 'jamming';
[~, f1] = balanced_macro_f1(yt, yp, cls);
pb = 1 / 1.05;                                                % R: none row [0.95 0.05], jamming row [0 1]
verifyEqual(tc, f1(2), 2 * pb / (pb + 1), 'AbsTol', 1e-12);
pp = 100 / 150;
verifyLessThan(tc, 2 * pp / (pp + 1), f1(2));
yt2 = categorical([repmat({'none'}, 1, 100), repmat({'jamming'}, 1, 100)], cls);
yp2 = yt2; yp2(1:5) = 'jamming'; yp2(150) = 'none';
cm = confusionmat(yt2, yp2, 'Order', cls); pr = diag(cm) ./ sum(cm, 1)'; rc = diag(cm) ./ sum(cm, 2);
verifyEqual(tc, balanced_macro_f1(yt2, yp2, cls), mean(2 * pr .* rc ./ (pr + rc)), 'AbsTol', 1e-12);
verifyEqual(tc, balanced_macro_f1(categorical({'none'}, cls), categorical({'jamming'}, cls), cls), 0);
end

function test_spec_mask_fill(tc)
% Masks fill with the image's thermal-noise level, the mean of a noise-only image
% (spec_image('noise'), -2.51 dB over the floor), not with 0 (25 dB below it).
rng(8); nv = 0.5;
iq = sqrt(nv / 2) * complex(randn(6000, 1), randn(6000, 1));
v = spec_image('noise');
verifyEqual(tc, v, (25 - 10 * 0.5772156649 / log(10)) / 80, 'AbsTol', 1e-9);
verifyEqual(tc, mean(spec_image(iq, 1, nv), 'all'), v, 'AbsTol', 0.01);
X = rand(128, 128, 1, 40, 'single') + 0.1;
Xm = spec_mask(X);
ch = Xm ~= X;
verifyTrue(tc, any(ch(:)));
verifyEqual(tc, unique(Xm(ch)), single(v));
verifyFalse(tc, any(Xm(:) == 0));
end

function test_ood_latency_load(tc)
% The detector's cost per candidate is timed with the machine's load logged before and
% after (machine_load.m); this MATLAB counts among the MATLAB processes.
[net, M, X, F] = tiny_detector();
L = ood_latency(net, M, X, F, 5);
verifyEqual(tc, fieldnames(L.load)', {'before', 'after'});
for f = {'before', 'after'}
    q = L.load.(f{1});
    verifyTrue(tc, isnan(q.n_matlab) || q.n_matlab >= 1);
    verifyTrue(tc, isnan(q.cpu_pct) || (q.cpu_pct >= 0 && q.cpu_pct <= 100));
    verifyGreaterThanOrEqual(tc, q.n_cpu, 1);
end
if ispc, verifyGreaterThanOrEqual(tc, L.load.before.n_matlab, 1); end
end

function test_reading_sets_and_labels(tc)
% The unknown-threat stage reads the second test set and never the dataset's test split,
% and selects on validation; the unseen-severity reading counts the windowed statistic;
% the architecture comparison reads the second test set when it exists; the image scale
% is stated as it is.
src = fileread(which('eval_ood_detection'));
verifyEqual(tc, numel(regexp(src, 'sp\.test')), 1);
verifyNotEmpty(tc, strfind(src, 'sp.test = [];'));
verifyNotEmpty(tc, strfind(src, 'data/splits_fresh.mat'));
verifyNotEmpty(tc, strfind(src, 'ood_select(MpV'));
verifyNotEmpty(tc, strfind(fileread(which('eval_unseen_severity')), 'sum(sw(on) < Tood.maha)'));
verifyNotEmpty(tc, strfind(fileread(which('compare_architectures')), 'data/splits_fresh.mat'));
verifyNotEmpty(tc, strfind(fileread(which('extract_spectrograms')), '[-25, 55] dB'));
end

function test_third_test_set(tc)
% Stage B3m builds a third test set with the dataset's recipe, the second test set's counts
% per cell and seeds of its own (6 500 000 + run id, test_seed_streams_disjoint; its own speed
% stream), and reads it once, its outputs suffixed _fresh2; the earlier readings keep theirs.
src = fileread(which('run_dataset_sweep'));
verifyNotEmpty(tc, strfind(src, 'SET2       = FRESH && exist(''FRESH_SET'', ''var'') && isequal(FRESH_SET, 2);'));
i0 = strfind(src, 'if SET2'); verifyNumElements(tc, i0, 1);
e = strfind(src(i0:end), 'end'); seg = src(i0:i0 + e(1) + 1);
verifyNotEmpty(tc, strfind(seg, 'SEED0 = 6500000; f_out = ''data/dataset_fresh2.mat'';'));
verifyEmpty(tc, strfind(seg, 'N_SUB'));                               % the second test set's counts and test fold
verifyLessThan(tc, strfind(src, 'N_SUB = 4; SEED0 = 3500000;'), i0);
verifyNumElements(tc, strfind(src, 'rng(2035'), 1);
verifyNotEmpty(tc, strfind(fileread(which('extract_spectrograms')), ...
    'f_in = ''data/dataset_fresh2.mat''; f_out = ''data/spectrograms_fresh2.mat'';'));
rs = fileread(which('run_stage'));
verifyNotEmpty(tc, strfind(rs, '''B3m'', ''build_fresh_test2'''));
verifyNotEmpty(tc, strfind(rs, 'FRESH_TEST = true; FRESH_SET = 2;'));
verifyNotEmpty(tc, strfind(rs, 'DET_TEST = ''fresh2'';'));
ed = fileread(which('eval_detector'));
verifyNotEmpty(tc, strfind(ed, 'if read_fresh2, tag = ''_fresh2''; end'));
verifyNotEmpty(tc, strfind(ed, 'Sf = load(''data/splits_fresh2.mat'');'));
verifyNotEmpty(tc, strfind(src_of('measure_all_kpis'), 'F.det = kpi1_file(''eval_detector_metrics'');'));
verifyEqual(tc, kpi1_set(), 'fresh3');                                % the deploy commit's switch (docs/d91_deploy.md)
% B1 on the third set: data/spectrograms_fresh2.mat -> data/splits_fresh2.mat, the training
% z-score, the second test set's file untouched
d = fullfile(tc.TestData.tmp, 'fresh2'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
classes = {'none'; 'jamming'}; norm = struct('feat_mean', [1 2], 'feat_std', [2 4], 'feat_names', {{'a', 'b'}}); %#ok<NASGU>
save('data/splits.mat', 'norm', 'classes');
n = 6;
spec = struct('X', zeros(8, 8, 1, n, 'single'), 'Y', categorical([1 2 1 2 1 2]', 1:2, classes), 'feats', [3 6; 5 10; 1 2; 3 6; 5 10; 1 2], ...
    'feat_names', {{'a', 'b'}}, 'fold', 6 * ones(n, 1), 'ebno', zeros(n, 1), 'speed_kmh', ones(n, 1), 'run', [1 1 2 2 3 3]', ...
    'level', ones(n, 1), 'meta', struct('frames_checked', true)); %#ok<NASGU>
save('data/spectrograms_fresh2.mat', 'spec');
FRESH_TEST = true; FRESH_SET = 2; %#ok<NASGU>
evalc('run(''prepare_data'')');
verifyTrue(tc, isfile('data/splits_fresh2.mat')); verifyFalse(tc, isfile('data/splits_fresh.mat'));
L = load('data/splits_fresh2.mat');
verifyEqual(tc, L.splits.test.feats(1, :), [1 1]);
verifyEqual(tc, L.splits.test.run, [1 1 2 2 3 3]');
end

function test_fourth_test_set(tc)
% Stage B3q builds a fourth test set with the third's recipe and seeds of its own (6 000 000 +
% run id, test_seed_streams_disjoint; its own speed stream), data only; B3r reads it once, and
% only after kpi1_set.m names it; until then every KPI 1 reader stays on the third test set.
src = fileread(which('run_dataset_sweep'));
verifyNotEmpty(tc, strfind(src, 'SET3       = FRESH && exist(''FRESH_SET'', ''var'') && isequal(FRESH_SET, 3);'));
i2 = strfind(src, 'if SET2'); i0 = strfind(src, 'if SET3'); verifyNumElements(tc, i0, 1);
verifyGreaterThan(tc, i0, i2);
e = strfind(src(i0:end), 'end'); seg = src(i0:i0 + e(1) + 1);
verifyNotEmpty(tc, strfind(seg, 'SEED0 = 6000000; f_out = ''data/dataset_fresh3.mat'';'));
verifyNotEmpty(tc, strfind(seg, 'rng(2037, ''twister'');'));
verifyEmpty(tc, strfind(seg, 'N_SUB'));                               % the second and third sets' counts and test fold
tw = cellfun(@(c) str2double(c{1}), regexp(src, 'rng\((\d+), ''twister''\)', 'tokens'));
verifyEqual(tc, sort(tw), [2027 2029 2035 2037]);                      % a speed stream per set
ia = strfind(src, 'assert(run_id < 100000, ''run_dataset_sweep:run_id''');   % run ids inside the seed block
verifyNumElements(tc, ia, 1);
verifyGreaterThan(tc, ia, max(strfind(src, 'run_id = run_id + 1;')));
verifyLessThan(tc, ia, strfind(src, 'save(f_out, ''dataset'', ''-v7.3'');'));
verifyNotEmpty(tc, strfind(fileread(which('extract_spectrograms')), ...
    'f_in = ''data/dataset_fresh3.mat''; f_out = ''data/spectrograms_fresh3.mat'';'));
rs = fileread(which('run_stage'));
verifyNotEmpty(tc, strfind(rs, '''B3q'', ''build_fresh_test3'''));
verifyNotEmpty(tc, strfind(rs, '''B3r'', ''read_fresh_test3'''));
i0 = strfind(rs, 'strcmp(name, ''build_fresh_test3'')'); i1 = strfind(rs, 'strcmp(name, ''read_fresh_test3'')');
verifyNumElements(tc, i0, 1); verifyNumElements(tc, i1, 1);
seg = rs(i0:i1);                                                      % B3q builds, never reads
verifyNotEmpty(tc, strfind(seg, 'FRESH_TEST = true; FRESH_SET = 3;'));
verifyEmpty(tc, strfind(seg, 'eval_detector')); verifyEmpty(tc, strfind(seg, 'DET_TEST'));
verifyNotEmpty(tc, strfind(rs(i1:end), 'DET_TEST = ''fresh3'';'));
% B1 on the fourth set: data/spectrograms_fresh3.mat -> data/splits_fresh3.mat, the training
% z-score, the other test sets' files untouched
d = fullfile(tc.TestData.tmp, 'fresh3'); mkdir(fullfile(d, 'data')); mkdir(fullfile(d, 'results'));
c0 = cd(d); back = onCleanup(@() cd(c0));
classes = {'none'; 'jamming'}; norm = struct('feat_mean', [1 2], 'feat_std', [2 4], 'feat_names', {{'a', 'b'}}); %#ok<NASGU>
save('data/splits.mat', 'norm', 'classes');
n = 6;
spec = struct('X', zeros(8, 8, 1, n, 'single'), 'Y', categorical([1 2 1 2 1 2]', 1:2, classes), 'feats', [3 6; 5 10; 1 2; 3 6; 5 10; 1 2], ...
    'feat_names', {{'a', 'b'}}, 'fold', 6 * ones(n, 1), 'ebno', zeros(n, 1), 'speed_kmh', ones(n, 1), 'run', [1 1 2 2 3 3]', ...
    'level', ones(n, 1), 'meta', struct('frames_checked', true)); %#ok<NASGU>
save('data/spectrograms_fresh3.mat', 'spec');
FRESH_TEST = true; FRESH_SET = 3; %#ok<NASGU>
ex = MException('test:none', 'no error');                             % the fourth set records its link model: params.mat first
try, evalc('run(''prepare_data'')'); catch ex, end
verifyEqual(tc, ex.identifier, 'prepare_data:params'); verifyFalse(tc, isfile('data/splits_fresh3.mat'));
params = struct('n_rx', 3); save('params.mat', 'params');
evalc('run(''prepare_data'')');
verifyTrue(tc, isfile('data/splits_fresh3.mat'));
verifyTrue(tc, isfile('data/splits_fresh3_params.mat'));               % params.mat as the set was built with it
verifyEqual(tc, params_id(load('data/splits_fresh3_params.mat').params), params_id(params));
verifyFalse(tc, isfile('data/splits_fresh2.mat')); verifyFalse(tc, isfile('data/splits_fresh.mat'));
L = load('data/splits_fresh3.mat');
verifyEqual(tc, L.splits.test.feats(1, :), [1 1]);
verifyEqual(tc, L.splits.test.run, [1 1 2 2 3 3]');
% The deploy commit names the fourth set (docs/d91_deploy.md). With the switch at 'fresh2' (a
% stand-in: a tree before the deploy) KPI 1 stays on the third test set, even with a fourth
% reading on disk, and the fourth set is not read
x = 1; save('results/eval_detector_metrics_fresh2.mat', 'x'); save('results/eval_detector_metrics_fresh3.mat', 'x');
verifyEqual(tc, kpi1_set(), 'fresh3');
fid = fopen('kpi1_set.m', 'w'); fprintf(fid, 'function s = kpi1_set()\ns = ''fresh2'';\nend\n'); fclose(fid);
rehash; shadow2 = onCleanup(@() remove_shadow(fullfile(d, 'kpi1_set.m')));
verifyEqual(tc, kpi1_set(), 'fresh2');
verifyEqual(tc, kpi1_file('eval_detector_metrics'), 'results/eval_detector_metrics_fresh2.mat');
verifyError(tc, @() det_read_run('fresh3'), 'eval_detector:kpi1_set');
mk = 'results/fresh3_read_started.txt';
verifyFalse(tc, isfile(mk));
clear shadow2
verifyEqual(tc, kpi1_set(), 'fresh3');
% A fusion newer than the readings: the third set's is rerun, the fourth set's cannot be
pause(1.1); FM = 1; save('data/fusion.mat', 'FM'); %#ok<NASGU>
S = result_status();
w2 = status_of(S, 'results/eval_detector_metrics_fresh2.mat'); w3 = status_of(S, 'results/eval_detector_metrics_fresh3.mat');
verifyTrue(tc, w2.stale); verifyTrue(tc, w3.stale);
verifySubstring(tc, w2.why, 'rerun its reading, B3 or B3m');
verifySubstring(tc, w3.why, 'read once with an earlier fusion; cannot be reread, see docs/d91_set4.md');
verifyEmpty(tc, strfind(w3.why, 'rerun'));
% A detector trained after the readings: the same, with the fourth set's own reason
ood = struct('score', 'last', 'win', 3); trained_at = now + 1; %#ok<NASGU>
save('data/trained_detector.mat', 'ood', 'classes', 'trained_at'); save('data/ood_thresholds.mat', 'ood');
S = result_status();
w2 = status_of(S, 'results/eval_detector_metrics_fresh2.mat'); w3 = status_of(S, 'results/eval_detector_metrics_fresh3.mat');
verifySubstring(tc, w2.why, 'older than the detector''s training'); verifyEmpty(tc, strfind(w2.why, 'earlier detector'));
verifySubstring(tc, w3.why, 'older than the detector''s training: the fourth set was read once with an earlier detector; cannot be reread');
delete('data/trained_detector.mat'); delete('data/ood_thresholds.mat');
% Once kpi1_set.m names the fourth set: KPI 1 is read there (missing shows as missing, no
% fallback), and B3r reads it once
fid = fopen('kpi1_set.m', 'w'); fprintf(fid, 'function s = kpi1_set()\ns = ''fresh3'';\nend\n'); fclose(fid);
rehash; shadow = onCleanup(@() remove_shadow(fullfile(d, 'kpi1_set.m')));
verifyEqual(tc, kpi1_set(), 'fresh3');
verifyEqual(tc, kpi1_file('eval_detector_metrics'), 'results/eval_detector_metrics_fresh3.mat');
verifyEqual(tc, kpi1_file('detector_predictions'), 'results/detector_predictions_fresh3.mat');
verifyError(tc, @() det_read_run('fresh3'), 'eval_detector:fresh3_read');
verifyFalse(tc, isfile(mk));
% The start marker: its call after every check and before both data loads, a line in the log
% right after it; no outcome printed before the fusion and the latch have run; the predictions
% saved before the metrics; the code's state read from code, models and startup.m, untracked
% .m files listed
es = fileread(which('eval_detector'));
im = strfind(es, 'fresh3_read_marker(''results/fresh3_read_started.txt'', pid);'); verifyNumElements(tc, im, 1);
verifyLessThan(tc, im, strfind(es, 'S = load(''data/splits.mat'');'));
verifyLessThan(tc, im, strfind(es, 'Sf = load(''data/splits_fresh3.mat'');'));
for id = {'fresh3_fusion_rev', 'fresh3_pick', 'fresh3_fusion_old', 'fresh3_rehearsal', 'fresh3_recorded', 'fresh3_params'}
    verifyGreaterThan(tc, im, max(strfind(es, ['''eval_detector:' id{1} ''''])), id{1});
end
il = strfind(es, 'fprintf(''B3r: start marker written (results/fresh3_read_started.txt)\n'');'); verifyNumElements(tc, il, 1);
verifyEmpty(tc, strtrim(regexprep(es(im:il - 1), 'fresh3_read_marker\([^\n]*\n', '')));
io = strfind(es, 'fprintf(''%s'', out_fus);'); verifyNumElements(tc, io, 1);
verifyGreaterThan(tc, io, strfind(es, 'Y_pred_prob = fuse_classes(''apply'', fus.FM, Z)'''));
verifyGreaterThan(tc, io, strfind(es, '[yt, rk] = fusion_target('));
verifyGreaterThan(tc, io, strfind(es, '[pm, cz_all] = latch_runs('));
verifyLessThan(tc, io, strfind(es, 'fprintf(''Overall Accuracy'));
verifyEmpty(tc, regexp(es(1:io), 'fprintf\([^\n]*(accuracy|macro-F1|Frames judged)', 'once'));
ip = strfind(es, 'save([''results/detector_predictions'' tag ''.mat''], ''pred'');'); verifyNumElements(tc, ip, 1);
verifyLessThan(tc, ip, strfind(es, 'save([''results/eval_detector_metrics'' tag ''.mat''], ''metrics'');'));
verifyNotEmpty(tc, strfind(es, 'status --porcelain --untracked-files=all -- code models startup.m'));
verifyNotEmpty(tc, strfind(es, 'ls-files -o --exclude-standard -- "*.m"'));
verifyNotEmpty(tc, strfind(es, 'rev-parse HEAD HEAD:code'));
% The adopted fusion's id (select_fusion.m stores it as fusion_rev, docs/d91_set4.md step 2)
verifyEqual(tc, fusion_rev_id('enlarged', fusion_pick('')), 'd91_branch_evidence_enlarged');      % the d91 pick's, whatever EXT holds
verifyEqual(tc, fusion_rev_id('validation', fusion_pick('')), 'd91_branch_evidence_validation');
verifyError(tc, @() fusion_rev_id('test'), 'fusion_rev_id:fit');
% Each missing input, a fusion without the monitor's class, a fusion that is not the adopted
% revision, a fusion older than the detector, no current reading of the third set and a
% committed record of a reading refuse before the marker
delete('results/eval_detector_metrics_fresh3.mat');
trained_at = now - 1; save('data/trained_detector.mat', 'trained_at');
FM = 1; val_latch_oof = 1; save('data/fusion.mat', 'FM', 'val_latch_oof');
params = struct('n_rx', 3); save('params.mat', 'params');
for f = {'data/splits.mat', 'data/trained_detector.mat', 'data/fusion.mat', 'params.mat'}
    movefile(f{1}, [f{1} '.away']);
    ex = det_test_error('fresh3');
    movefile([f{1} '.away'], f{1});
    verifyEqual(tc, ex.identifier, 'eval_detector:fresh3_input'); verifySubstring(tc, ex.message, f{1});
    verifyFalse(tc, isfile(mk));
end
save('data/fusion.mat', 'FM');
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_fusion'); verifyFalse(tc, isfile(mk));
save('data/fusion.mat', 'FM', 'val_latch_oof');                     % the old layout
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_fusion_rev'); verifyFalse(tc, isfile(mk));
% A no-go on this profile (fusion_nogo.m): the kept fusion passes the revision's checks while the
% record names it (here the next refusal is the rehearsal's), not once it changed or for another design
evalc('fusion_nogo(''write'', fusion_pick(), struct(''all'', [0 0 0]), ''rule'')');
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_rehearsal'); verifyFalse(tc, isfile(mk));
L = load('data/fusion_nogo.mat'); nogo = L.nogo; nogo.pick.cues.held = false; save('data/fusion_nogo.mat', 'nogo');
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_fusion_rev'); verifyFalse(tc, isfile(mk));
evalc('fusion_nogo(''write'', fusion_pick(), struct(''all'', [0 0 0]), ''rule'')');
q_thr = 1; save('data/fusion.mat', 'FM', 'val_latch_oof', 'q_thr');    % the kept fusion changed after the record
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_fusion_rev'); verifyFalse(tc, isfile(mk));
delete('data/fusion_nogo.mat');
cvy = 1; cvo = 1; fusion_rev = fusion_rev_id('validation'); FM = struct('target_age', 7, 'cues', []); %#ok<NASGU>
save('data/fusion.mat', 'FM', 'val_latch_oof', 'cvy', 'cvo', 'fusion_rev');     % revised, fitted on validation only
ex = det_test_error('fresh3');
verifyEqual(tc, ex.identifier, 'eval_detector:fresh3_fusion_rev'); verifySubstring(tc, ex.message, fusion_rev_id('enlarged'));
verifyFalse(tc, isfile(mk));
fusion_rev = fusion_rev_id('enlarged'); FM = 1;
save('data/fusion.mat', 'FM', 'val_latch_oof', 'cvy', 'cvo', 'fusion_rev');     % the id without the revised fusion
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_fusion_rev'); verifyFalse(tc, isfile(mk));
FM = struct('target_age', 7, 'cues', []);
save('data/fusion.mat', 'FM', 'val_latch_oof', 'cvy', 'cvo', 'fusion_rev');     % the adopted id, no deployed_pick
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_pick'); verifyFalse(tc, isfile(mk));
deployed_pick = fusion_pick(); deployed_pick.cues.held = false; deployed_pick.check = struct('all', [0 0 0]);
save('data/fusion.mat', 'FM', 'val_latch_oof', 'cvy', 'cvo', 'fusion_rev', 'deployed_pick');   % another design
ex = det_test_error('fresh3');
verifyEqual(tc, ex.identifier, 'eval_detector:fresh3_pick'); verifySubstring(tc, ex.message, 'fusion_pick.m'); verifyFalse(tc, isfile(mk));
deployed_pick = fusion_pick();                                          % the design without its rule check
save('data/fusion.mat', 'FM', 'val_latch_oof', 'cvy', 'cvo', 'fusion_rev', 'deployed_pick');
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_pick'); verifyFalse(tc, isfile(mk));
deployed_pick.check = struct('all', [0 0 0]);                           % as B2F records it: this guard passes
save('data/fusion.mat', 'FM', 'val_latch_oof', 'cvy', 'cvo', 'fusion_rev', 'deployed_pick');
trained_at = now + 1; save('data/trained_detector.mat', 'trained_at');
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_fusion_old'); verifyFalse(tc, isfile(mk));
trained_at = now - 1; save('data/trained_detector.mat', 'trained_at');
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_rehearsal'); verifyFalse(tc, isfile(mk));
movefile('results/eval_detector_metrics_fresh2.mat', 'results/fresh2.away');
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_rehearsal'); verifyFalse(tc, isfile(mk));
movefile('results/fresh2.away', 'results/eval_detector_metrics_fresh2.mat');
pause(1.1); save('results/eval_detector_metrics_fresh2.mat', 'x');   % the third set reread with this fusion
pid = params_id(params); mkdir('docs');
rec = @(f, id) write_text(fullfile('docs', f), sprintf('fourth test set (B3r) reading started\nparams_id %s\n', id));
rec('d91_fresh3_read_p1.txt', pid);
ex = det_test_error('fresh3');
verifyEqual(tc, ex.identifier, 'eval_detector:fresh3_recorded'); verifySubstring(tc, ex.message, pid);
verifyFalse(tc, isfile(mk));
delete('docs/d91_fresh3_read_p1.txt');
rec('d91_fresh3_read_p1_aborted_20261022_1200.txt', pid);           % an aborted reading does not count
rec('d91_fresh3_read_p3.txt', repmat('0', 1, 32));                   % nor another link model's reading
% The set's own link model (data/splits_fresh3_params.mat) must be params.mat's: missing, without
% params, or another params_id refuses before the marker
movefile('data/splits_fresh3_params.mat', 'data/p3.away');
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_params'); verifyFalse(tc, isfile(mk));
x = 1; save('data/splits_fresh3_params.mat', 'x');
verifyEqual(tc, det_test_error('fresh3').identifier, 'eval_detector:fresh3_params'); verifyFalse(tc, isfile(mk));
p_other = params; p_other.n_rx = 4; S3 = struct('params', p_other); save('data/splits_fresh3_params.mat', '-struct', 'S3');
ex = det_test_error('fresh3');
verifyEqual(tc, ex.identifier, 'eval_detector:fresh3_params'); verifySubstring(tc, ex.message, params_id(params)); verifyFalse(tc, isfile(mk));
movefile('data/p3.away', 'data/splits_fresh3_params.mat', 'f');
% With every input in place the marker is written before any data is loaded (here
% data/splits.mat holds no splits, so the reading stops right after it); it names the
% detector and the fusion by hash and blocks every later reading
ex = det_test_error('fresh3');
verifyNotEmpty(tc, ex.identifier); verifyFalse(tc, startsWith(ex.identifier, 'eval_detector:'));
verifyTrue(tc, isfile(mk));
txt = fileread(mk);
verifyNotEmpty(tc, regexp(txt, 'time \d{4}-\d\d-\d\d \d\d:\d\d:\d\d', 'once'));
verifyNotEmpty(tc, regexp(txt, 'commit (\w+|unknown)', 'once'));
verifyNotEmpty(tc, regexp(txt, 'code_tree (\w+|unknown)', 'once'));
verifyNotEmpty(tc, strfind(txt, ['params_id ' params_id(params)]));
verifyNotEmpty(tc, regexp(txt, 'untracked_m [^\n]+\n', 'once'));
verifyNotEmpty(tc, strfind(txt, ['data/trained_detector.mat sha256 ' sha256_of('data/trained_detector.mat') ' mtime ']));
verifyNotEmpty(tc, strfind(txt, ['trained_at ' datestr(trained_at, 'yyyy-mm-dd HH:MM:SS')]));
verifyNotEmpty(tc, strfind(txt, ['data/fusion.mat sha256 ' sha256_of('data/fusion.mat') ' mtime ' ...
    datestr(dir('data/fusion.mat').datenum, 'yyyy-mm-dd HH:MM:SS')]));
verifyError(tc, @() det_read_run('fresh3'), 'eval_detector:fresh3_started');
delete('data/splits_fresh3.mat');
verifyError(tc, @() det_read_run('fresh3'), 'eval_detector:fresh3');
clear shadow
verifyEqual(tc, kpi1_set(), 'fresh3');
end

function det_read_run(DET_TEST) %#ok<INUSD>
% eval_detector with DET_TEST set, as run_stage.m runs it.
evalc('run(''eval_detector'')');
end

function ex = det_test_error(DET_TEST) %#ok<INUSD>
% The error eval_detector stops with when run with DET_TEST set (test:none when it does not).
ex = MException('test:none', 'no error');
try
    evalc('run(''eval_detector'')');
catch ex
end
end

function write_text(f, t)
% Writes text to a file.
fid = fopen(f, 'w'); fprintf(fid, '%s', t); fclose(fid);
end

function h = sha256_of(f)
% SHA-256 of a file's bytes, as sha256sum prints it.
fid = fopen(f, 'r'); b = fread(fid, inf, '*uint8'); fclose(fid);
md = java.security.MessageDigest.getInstance('SHA-256');
h = lower(reshape(dec2hex(typecast(md.digest(b), 'uint8'), 2)', 1, []));
end

function remove_shadow(f)
% Removes a stand-in function file and refreshes the path cache.
if isfile(f), delete(f); end
rehash;
end

function [net, M, X, F] = tiny_detector()
% A small network with the detector's named layers and an unknown-threat model on it.
rng(5);
lg = layerGraph([imageInputLayer([8 8 1], 'Normalization', 'none', 'Name', 'img')
    convolution2dLayer(3, 2, 'Name', 'conv'); reluLayer('Name', 'relu1')
    fullyConnectedLayer(4, 'Name', 'fc_img'); concatenationLayer(1, 2, 'Name', 'cat')
    fullyConnectedLayer(4, 'Name', 'fc_m'); reluLayer('Name', 'relu_merge')
    fullyConnectedLayer(2, 'Name', 'fc_out')]);
lg = addLayers(lg, [featureInputLayer(3, 'Name', 'feat'); fullyConnectedLayer(4, 'Name', 'fc_f')]);
lg = connectLayers(lg, 'fc_f', 'cat/in2');
net = dlnetwork(lg);
X = rand(8, 8, 1, 80, 'single'); F = randn(3, 80);
M = struct('layers', {{'relu_merge'}}, 'candidates', {{'last'}}, 'score', 'last', 'mu', {{rand(4, 2)}}, ...
    'P', {{eye(4)}}, 'zs', struct('last', [0 1], 'iforest', [0 1]));
M.forest = iforest(randn(200, 3), 'NumLearners', 20, 'NumObservationsPerLearner', 64);
M.forest_pack = iforest_pack(M.forest);
end

function v = ternary_(c, a, b)
if c, v = a; else, v = b; end
end

%% ---------- known gains, link budget, evaluation identity ----------
function test_config_gain(tc)
% The known Eb/N0 gain of every configuration: the power step of power_control, the
% processing gain of rate_reduce, both together, none for the rest; from the pools when
% they carry it, from the params otherwise.
p = base_params(); A = policy_actions();
g = config_gain_db(A, p);
gr = 10*log10(p.cm_rate_factor);
for a = 1:numel(A)
    e = power_step_db(p) * contains(A{a}, 'power_control') + gr * contains(A{a}, 'rate_reduce');
    verifyEqual(tc, g(a), e, 'AbsTol', 1e-9, A{a});
end
verifyEqual(tc, config_gain_db(struct('actions', {A}, 'cfg_gain_db', 1:numel(A))), 1:numel(A));
verifyEqual(tc, config_gain_db(struct('actions', {A})), g, 'AbsTol', 1e-9);     % params.mat of this folder
verifyEqual(tc, config_gain_db({'power_control', 'rate_reduce'}, struct()), [6 10*log10(4)], 'AbsTol', 1e-9);
end

function test_monitor_known_gain(tc)
% A configuration held on a clean link and released: the frames received with
% power_control or rate_reduce+power_control carry its known gain in the Eb/N0 estimate, and
% the monitor's drop memory takes it out, so the release reads no drop and raises no alarm;
% without the compensation the release reads the gain as a drop. The estimate itself (the
% degradation reference) stays as measured.
A = policy_actions(); na = find(strcmp(A, 'no_action'));
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
p = base_params(); gk = config_gain_db(A, p);
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'confirm', [2 2], ...
    'alarm_mode', 'class_drop', 'drop_db', 3, 'cfg_gain_db', gk);
o = struct('probs', double(strcmp(cls, 'none')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
o.feat(feature_index('log_ber')) = -6;
e0 = 12;                                                        % Eb/N0 of the link without any gain
for c = {'power_control', 'rate_reduce+power_control'}
    ac = find(strcmp(A, c{1}));
    seq = [na * ones(1, 12), ac * ones(1, 12), na * ones(1, 8)];
    for comp = [true false]
        PPc = PP; if ~comp, PPc.cfg_gain_db = zeros(1, numel(A)); end
        m = policy_monitor('init', 1, numel(A)); dr = false(size(seq)); mx = 0;
        for t = 1:numel(seq)
            x = o; x.cfg_link = seq(t);
            x.feat(feature_index('sinr')) = e0 + gk(seq(t)) - 10*log10(4) + 10*log10(2);   % as the frame shows it
            [m, M] = policy_monitor('update', m, x, PPc, seq(t));
            m = policy_monitor('change', m, t < numel(seq) && seq(t + 1) ~= seq(t));
            dr(t) = M.drop_alarm; mx = max(mx, M.drop);
            verifyEqual(tc, M.ebno_est, e0 + gk(seq(t)), 'AbsTol', 1e-9);
        end
        if comp
            verifyFalse(tc, any(dr), c{1}); verifyLessThan(tc, mx, 1e-9);
        else
            verifyTrue(tc, any(dr(25:end)), c{1}); verifyEqual(tc, mx, gk(ac), 'AbsTol', 1e-9);
        end
    end
end
end

function test_rule_budget_match(tc)
% The rule's answer to a loss of our signal is a link-budget match: the smallest
% link-budget gain that covers the drop, the largest when none does, the configuration in
% use when it already covers it; without the budget the class mapping as before. In the
% closed loop a 3 dB step takes power_control and a 5 dB step rate_reduce, once.
p = base_params(); A = policy_actions(); gk = config_gain_db(A, p);
lb = {'power_control', 'rate_reduce', 'rate_reduce+power_control'};
B = @(d, cur) struct('drop_db', d, 'current', cur, 'current_db', gk(strcmp(A, cur)), 'names', {lb}, ...
    'gain_db', arrayfun(@(k) gk(strcmp(A, lb{k})), 1:3));
verifyEqual(tc, rule_based_policy('none', false, 0, -Inf, 3, true, B(3, 'no_action')), 'power_control');
verifyEqual(tc, rule_based_policy('none', true, 0, -Inf, 3, true, B(5, 'no_action')), 'rate_reduce');
verifyEqual(tc, rule_based_policy('unknown', false, 0, -Inf, 3, true, B(8, 'no_action')), 'rate_reduce+power_control');
verifyEqual(tc, rule_based_policy('none', false, 0, -Inf, 3, true, B(30, 'power_control')), 'rate_reduce+power_control');
verifyEqual(tc, rule_based_policy('none', false, 0, -Inf, 3, true, B(8, 'rate_reduce+power_control')), 'rate_reduce+power_control');
verifyEqual(tc, rule_based_policy('path_loss', false, 0, -Inf, 3, true, B(5, 'no_action')), 'rate_reduce');
verifyEqual(tc, rule_based_policy('path_loss', false, 0, -Inf, 3, false, B(-0.5, 'no_action')), 'no_action');
verifyEqual(tc, rule_based_policy('none', false, 0, 10, 3, true, B(5, 'no_action')), 'no_action');    % interference in the slot
verifyEqual(tc, rule_based_policy('jamming', false, 0, -Inf, 3, true, B(5, 'no_action')), 'channel_switch');
verifyEqual(tc, rule_based_policy('path_loss'), 'rate_reduce+power_control');
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'confirm', [2 2], ...
    'alarm_mode', 'class_drop', 'drop_db', 2.5, 'cfg_gain_db', gk);
o = struct('probs', double(strcmp(cls, 'none')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
o.feat(feature_index('log_ber')) = -6;
na = find(strcmp(A, 'no_action'));
for st = [3 5; find(strcmp(A, 'power_control')), find(strcmp(A, 'rate_reduce'))]
    m = []; cfg = na; ch = [];
    for k = 1:40
        x = o; x.cfg_link = cfg;
        x.feat(feature_index('sinr')) = 12 - st(1) * (k > 12) + gk(cfg) - 10*log10(2);
        [a, m] = policy_decide('rule_esc', x, cfg, m, PP, []);
        if a ~= cfg, ch(end+1) = a; end %#ok<AGROW>
        cfg = a;
    end
    verifyEqual(tc, ch, st(2));
end
end

function test_escalation_needs_confirmation(tc)
% Escalation, as every change of the rule and the table, waits for a confirmed alarm: with
% 5-of-5 confirmation three degraded cycles in an applied configuration do not escalate;
% the fifth does.
A = policy_actions();
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
c0 = find(strcmp(A, rule_based_policy('unknown', true, 0)));   % the rule's own answer: it keeps it
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'alarm_mode', 'class');
obs = struct('probs', zeros(1, numel(cls)), 'unknown', true, 'feat', zeros(1, numel(link_features('names'))), 'cfg_link', c0);
obs.feat(feature_index('log_ber')) = -1;
for cf = {[2 2], [5 5]}
    own = struct('monitor', struct('alarm_mode', 'class', 'confirm', cf{1}, 'drop_db', []));
    m = []; esc = 0;
    for k = 1:6
        [a, m, d] = policy_decide('rule_esc', obs, c0, m, PP, [], own);
        if d.escalated, esc = k; break; end
        verifyEqual(tc, a, c0);
    end
    verifyEqual(tc, esc, max(decision_config().esc, cf{1}(1)));
end
end

function test_rate_reduce_chip_level(tc)
% rate_reduce spreads each bit over cm_rate_factor symbols at the same rate and power:
% the simulated field is the despread link, our signal up by the processing gain,
% and the receiver's level measurements, taken before despreading, show the chip-rate
% field: rssi, the detector image and the antennas' channel gains of the same flight
% stay those of no_action, while the despread SINR and the channel estimate's margin over
% its noise (despread pilots) rise by the gain. The counterfeit spoofer, not spread like
% our signal, keeps its power: its field drops by the gain. The chip-rate field is our own
% received component scaled back exactly (Thr_sig): on the same antenna its image is
% no_action's. The reference antenna is the one of the best despread SINR, so a jammed
% receiver that works only with the gain may read another antenna; the levels are
% compared on the frames whose reference antenna is the same.
p = base_params(); p.quiet_build = true; p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false;
p.gcs_tracked = false; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false; p.tdl = false;
mdl = 'UAV_GCS_Threat_Link'; fs = p.symbol_rate * p.sps; nv = thermal_nv(p);
A = {'no_action', 'rate_reduce'}; gr = 10*log10(p.cm_rate_factor);
for thr = {'none', 'jamming'}                                  % the clean link, and a 10 dB jammer
    p.active_threat = thr{1}; p.jsr_db = 10;
    [rs, sn, ga, im, em] = deal(zeros(1, 2)); FF = cell(1, 2);
    for k = 1:2
        [p2, g] = apply_countermeasure(p, thr{1}, A{k});
        evalc('build_threat_model(p2)');
        set_link_snr(mdl, 6 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps) + g, p2);
        link_seed(mdl, 31, 160);
        FF{k} = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(8 * p.frame_duration)), p2, 20);
        F = FF{k}; sn(k) = median(F.sinr); ga(k) = median(F.gain_ant(:)); em(k) = median(F.est_margin);
        close_system(mdl, 0);
    end
    same = FF{1}.ref == FF{2}.ref;                              % the same reference antenna
    verifyGreaterThanOrEqual(tc, sum(same), 4, thr{1});
    for k = 1:2
        rs(k) = median(FF{k}.rssi(same));
        im(k) = 80 * mean(cellfun(@(x) mean(spec_image(x, fs, nv), 'all'), FF{k}.iq(same)));
    end
    verifyEqual(tc, rs(2), rs(1), 'AbsTol', 0.05, thr{1});
    verifyEqual(tc, im(2), im(1), 'AbsTol', 0.05, thr{1});
    if strcmp(thr{1}, 'none')                                  % our channel's estimates (a jammed receiver's track the jammer)
        verifyEqual(tc, ga(2), ga(1), 'AbsTol', 0.5);
        verifyEqual(tc, em(2) - em(1), gr, 'AbsTol', 1);
        verifyEqual(tc, sn(2) - sn(1), gr, 'AbsTol', 1);
    end
end
p.spoof_sir_db = 3;
p3 = apply_countermeasure(p, 'spoofing', 'rate_reduce');
verifyEqual(tc, [p3.spoof_sir_db, p3.proc_gain_db], [3 - gr, gr], 'AbsTol', 1e-9);
p3 = apply_countermeasure(p, 'spoofing', 'power_control');
verifyFalse(tc, isfield(p3, 'proc_gain_db'));
end

function test_drop_step_grid(tc)
% The drop alarm's threshold is selected on validation around each monitor's own (C1d) and
% 2 dB either side, in train_dqn.m and main.m alike; the edge map, DET's drop alarm
% included, runs on the deployed policy's monitor (rule_sel's when the rule is deployed).
verifyNotEmpty(tc, strfind(fileread(which('train_dqn')), 'DROP_STEPS = CD.drop_steps;'));
verifyEqual(tc, decision_config().drop_steps, [-2 0 2]);
verifyNotEmpty(tc, regexp(fileread(which('main')), 'CFG.drop_steps\s*= \[-2 0 2\];', 'once'));
src = src_of('edge_map');
verifyNotEmpty(tc, strfind(src, 'MON = Q; if strcmp(Q.deployed, ''rule_sel''), MON = Q.rule_sel; end'));
verifyNotEmpty(tc, strfind(src, 'PP = decision_settings(PP, MON);'));
end

function test_det_frames_drop(tc)
% DET of a path-loss step, alone or in a combination: with the 'class_drop' monitor
% the class path_loss counts only with the drop, so the path-loss component is detected by
% the drop alarm alone, the other components by their classes; with 'class' the fused
% class counts.
cls = {'none', 'jamming', 'path_loss'};
acts = cellfun(@(x) rule_based_policy(x), cls, 'UniformOutput', false);
nf = numel(link_features('names'));
mk = @(cl, e, n) struct('probs', repmat(double(strcmp(cls, cl)), n, 1), 'run', 101 * ones(n, 1), ...
    'gant', zeros(n, 3), 'feat', [e * ones(n, 1), zeros(n, nf - 1)], 'ber', zeros(n, 1), 'act', ones(n, 1));
Pc = mk('none', 10, 10);
PP = struct('classes', {cls}, 'fuse', [], 'fuse_N', 1, 'sps', 2, 'bps', 2, 'alarm_mode', 'class_drop', 'drop_db', 3);
ok = @(scen) [ismember(acts, cellfun(@(x) rule_based_policy(x), strsplit(scen, '+'), 'UniformOutput', false)); ...
    ismember(acts, cellfun(@(x) rule_based_policy(x), strsplit(scen, '+'), 'UniformOutput', false))];
h = det_frames(mk('path_loss', 10, 10), Pc, 'path_loss', ok('path_loss'), PP);            % the class, no drop
verifyFalse(tc, any(h(:, 1)));
h = det_frames(mk('none', 4, 10), Pc, 'path_loss', ok('path_loss'), PP);                  % a 6 dB drop, read as clean
verifyTrue(tc, all(h(2:end, 1)));
h = det_frames(mk('path_loss', 10, 10), Pc, 'jamming+path_loss', ok('jamming+path_loss'), PP);
verifyFalse(tc, any(h(:, 1)));
h = det_frames(mk('jamming', 10, 10), Pc, 'jamming+path_loss', ok('jamming+path_loss'), PP);
verifyTrue(tc, all(h(:, 1)));
PP.alarm_mode = 'class';
h = det_frames(mk('path_loss', 10, 10), Pc, 'path_loss', ok('path_loss'), PP);
verifyTrue(tc, all(h(:, 1)));
h = det_frames(mk('none', 4, 10), Pc, 'path_loss', ok('path_loss'), PP);
verifyFalse(tc, any(h(:, 1)));
end

function test_clean_split_event_frames(tc)
% A split whose geometries hold rolling-in flights (event frames) replaced by a clean pool
% larger than the split, as C2, C2e, the edge map and the diagnostics replace it
% (clean_split.m): every per-geometry field follows the clean pool's runs (event frames,
% speeds, per-flight draws, the clean cell's geometries, no reference-only geometry), the
% tables build with either reference, and no clean geometry is read as a rolling-in one (no
% event, the episode on the clean pool's own run). Runs replaced without their event frames
% stop link_env at once.
A = policy_actions(); nA = numel(A); fn = link_features('names'); n = 20;
mk = @(runs) struct('ber', zeros(n * numel(runs), 1), 'fer', zeros(n * numel(runs), 1, 'single'), ...
    'run', repelem(runs(:), n), 'probs', repmat([1 0], n * numel(runs), 1), 'maha', ones(n * numel(runs), 1), ...
    'feat', [repelem(runs(:), n), zeros(n * numel(runs), numel(fn) - 1)], 'act', zeros(n * numel(runs), 1));
PP = struct('actions', {A}, 'scen', {{'none', 'airframe_shadowing'}}, 'ebno', 9, 'runs', {{101:103, 201:203}}, ...
    'event_frame', {{nan(1, 3), [NaN 11 11]}}, 'F_SUB', n, 'classes', {{'none', 'airframe_shadowing'}}, ...
    'feat_names', {fn}, 'maha_thr', 0, 'clean', 1e-6, 'clean_fer', 0, 'gp', ones(1, nA), 'bw', ones(1, nA), ...
    'pw', ones(1, nA), 'sps', 4, 'bps', 2, 'speed', {{ones(1, 3), ones(1, 3)}}, 'cell_geo', {{{1:3, 1:3}, {1:3, 2:3}}});
cv = @(m, v) struct('alt_m', v * ones(1, m), 'k_sig', v + ones(1, m), 'yaw', zeros(1, m));
PP.cov = {cv(3, 100), cv(3, 200)}; PP.alt = {100 * ones(1, 3), 200 * ones(1, 3)}; PP.ksig = {101 * ones(1, 3), 201 * ones(1, 3)};
PP.ref_geo = {zeros(1, 0), 1};
PP.pools = cell(2, 1, nA, 2);
for sp = 1:2, for a = 1:nA, PP.pools{1, 1, a, sp} = mk(PP.runs{sp}); PP.pools{2, 1, a, sp} = mk(PP.runs{sp}); end, end
CT = struct('runs', 401:407, 'n_geom', 7, 'speed', 50 * ones(1, 7), 'cov', cv(7, 400));
CT.pools = cell(1, 1, nA);
for a = 1:nA, CT.pools{1, 1, a} = mk(CT.runs); end
W = clean_split(PP, CT, 2);
verifyEqual(tc, W.runs{2}, CT.runs);
verifyEqual(tc, W.event_frame{2}, nan(1, 7));
verifyEqual(tc, W.event_frame{1}, PP.event_frame{1});
verifyEqual(tc, [W.speed{2}; W.cell_geo{1}{2}], [CT.speed; 1:7]);
verifyEqual(tc, {W.cov{2}, W.alt{2}, W.ksig{2}}, {CT.cov, CT.cov.alt_m, CT.cov.k_sig});
verifyEmpty(tc, W.ref_geo{2});
verifyEqual(tc, {W.cov{1}, W.alt{1}, W.ksig{1}, W.ref_geo{1}}, {PP.cov{1}, PP.alt{1}, PP.ksig{1}, PP.ref_geo{1}});
W0 = clean_split(PP, rmfield(CT, {'cov', 'speed'}), 2);             % a clean pool without them: none of the old split's
verifyEqual(tc, {W0.cov{2}, W0.alt{2}, W0.ksig{2}, W0.speed{2}}, {[], [], [], []});
verifyEmpty(tc, W.pools{2, 1, 1, 2});
for ref = {'mean', 'flight'}
    K = link_env('tables', W, ref{1});
    verifyEqual(tc, K.nR, [3 7]);
    verifyTrue(tc, all(isnan(K.ev{2})));
end
spec = struct('scn', ones(1, 4), 's', ones(1, 4), 'onset', 3 * ones(1, 4), 'follow', false(1, 4), 'fdelay', 2 * ones(1, 4), ...
    'unk', false(1, 4), 'T', 30, 'r', 4:7);                          % geometries beyond the replaced split's
[E, obs] = link_env('reset', W, K, spec, 2, RandStream('mt19937ar', 'Seed', 3));
verifyFalse(tc, any(E.ev));
verifyEqual(tc, obs.feat(:, 1)', CT.runs(4:7));
B = PP; B.pools(1, :, :, 2) = CT.pools(1, :, :); B.runs{2} = CT.runs;
verifyError(tc, @() link_env('tables', B), 'link_env:event_frame');
for f = {'clean_world', 'evaluate_policies', 'edge_map', 'diag_false_alarms', 'diag_path_loss'}
    src = fileread(which(f{1}));
    verifyNotEmpty(tc, strfind(src, 'clean_split(PP, CT, '), f{1});
    verifyEmpty(tc, regexp(src, 'runs\{(2|TEST)\} = CT\.runs', 'once'), f{1});
end
verifyNotEmpty(tc, strfind(fileread(which('clean_world')), ...              % C2's cached clean world carries them all
    'for f = {''pools'', ''runs'', ''event_frame'', ''speed'', ''cell_geo'', ''cov'', ''alt'', ''ksig'', ''ref_geo''}'));
end

function test_pool_checkpoint_resume(tc)
% The pool builders keep every finished cell on disk under a key of everything its frames
% depend on (pool_checkpoint.m): a build stopped part-way, with the next cell's write cut
% off, resumes with the cells it holds, computes only the others, and gives the same result
% as an uninterrupted build; a cell of another key (another detector) is computed again; a
% cell file whose result cannot be read (only its key on disk, or cut off as a power loss
% leaves it) is computed again, and reading it stops the assembly naming it and removes it;
% every file is flushed to the disk before its rename; the output is written whole or not at
% all, and the cells are removed after it.
keys = arrayfun(@(c) pool_checkpoint('key', {'v7-tag', 'det-1', 100 + (1:3), c}), 1:5, 'UniformOutput', false);
verifyEqual(tc, numel(unique(keys)), 5);
verifyEqual(tc, pool_checkpoint('key', {'v7-tag', 'det-1', 100 + (1:3), 2}), keys{2});
job = @(c) struct('Pc', {num2cell(c * (1:6))}, 'x', sin(c * (1:1000)));
[R0, ran0] = ckpt_build('full', keys, job, Inf);
verifyEqual(tc, ran0, 1:5);
verifyError(tc, @() ckpt_build('part', keys, job, 3), 'test:stop');
fid = fopen(fullfile('part', 'cell_0004.tmp.mat'), 'w'); fwrite(fid, uint8(1:100)); fclose(fid);   % a write cut off
[R1, ran1] = ckpt_build('part', keys, job, Inf);
verifyEqual(tc, ran1, [4 5]);
verifyEqual(tc, R1, R0);
verifyEmpty(tc, dir(fullfile('part', '*.tmp.mat')));
k2 = keys; k2{2} = pool_checkpoint('key', {'v7-tag', 'det-2', 100 + (1:3), 2});
verifyEqual(tc, pool_checkpoint('todo', 'part', k2), 2);
f3 = fullfile('part', 'cell_0003.mat');
key = keys{3}; save(f3, 'key', '-v7.3');                              % its key on disk, its result not
verifyEqual(tc, pool_checkpoint('todo', 'part', keys), 3);
verifyError(tc, @() pool_checkpoint('load', 'part', 3), 'pool_checkpoint:unreadable');
verifyFalse(tc, isfile(f3));
pool_checkpoint('save', 'part', 3, keys{3}, job(3));
fid = fopen(f3, 'r'); b = fread(fid, Inf, '*uint8'); fclose(fid);
fid = fopen(f3, 'w'); fwrite(fid, b(1:floor(end / 2))); fclose(fid);  % renamed, half of it on the disk
verifyEqual(tc, pool_checkpoint('todo', 'part', keys), 3);
verifyError(tc, @() pool_checkpoint('load', 'part', 3), 'pool_checkpoint:unreadable');
verifyFalse(tc, isfile(f3));
pool_checkpoint('commit', 'out.mat', struct('PP', R1{1}, 'clean_ref', 7));
verifyEqual(tc, sort(who('-file', 'out.mat'))', {'PP', 'clean_ref'});
verifyFalse(tc, isfile('out.tmp.mat'));
pool_checkpoint('clear', 'part');
verifyFalse(tc, isfolder('part'));
src = fileread(which('pool_checkpoint'));
verifyEqual(tc, numel(regexp(src, 'flush_file\(tmp\);\s*\n\s*movefile\(tmp, ')), 2);   % a cell and the output
src = fileread(which('build_policy_pools'));
verifyNotEmpty(tc, strfind(src, 'pool_checkpoint(''key'', [{MODEL_TAG, DET_ID, runs, cells(c), EBNO, ACTIONS, geoc{c}, opt, ...'));
verifyNotEmpty(tc, strfind(src, 'pool_lpt(@(S, c) pool_job(''c1p'', S, c), S, todo, pl);'));
verifyNotEmpty(tc, strfind(fileread(which('pool_worker_init')), 'cd(d);'));   % the workers' own folder: the cells' path is absolute
job = fileread(which('pool_job'));
st = struct('build_policy_pools', 'c1p', 'build_clean_test_pools', 'clean', 'build_check_pools', 'c1c');
for f = fieldnames(st)'
    src = fileread(which(f{1}));
    for c = {'todo', 'load', 'commit', 'clear'}
        verifyNotEmpty(tc, strfind(src, ['pool_checkpoint(''' c{1} ''''])', [f{1} ' ' c{1}]);
    end
    b = regexp(job, ['case ''' st.(f{1}) '''(.*?)(\n    case |\n    otherwise)'], 'tokens', 'once');   % its job saves the cell
    verifyNotEmpty(tc, strfind(b{1}, 'pool_checkpoint(''save'', S.CKD, '), [f{1} ' save']);
    verifyEmpty(tc, regexp(src, 'save\(f_out|save\(''data/policy_pools\.mat''', 'once'), f{1});
    verifyNotEmpty(tc, strfind(src, 'CKD = fullfile(pwd, ''data'', '), f{1});
end
end

function [out, ran] = ckpt_build(dirn, keys, job, stop)
% The pool builders' loop: the cells not on disk, each saved as it finishes (an error after
% cell stop), then every cell read back from disk.
todo = pool_checkpoint('todo', dirn, keys); ran = [];
for c = todo
    pool_checkpoint('save', dirn, c, keys{c}, job(c)); ran(end+1) = c; %#ok<AGROW>
    if c == stop, error('test:stop', 'stopped after cell %d', c); end
end
out = arrayfun(@(c) pool_checkpoint('load', dirn, c), 1:numel(keys), 'UniformOutput', false);
end

%% ---------- shared runs of the FEC twins and the order of the pool stages ----------
function test_fec_twin_configs(tc)
% A configuration that differs from an earlier one in p.fec alone shares its run
% (pool_configs.m): in every cell at every level and every array, each fec_interleave
% configuration takes the run of the same configuration without it, whose params are its
% own less p.fec (the same key) at the same Eb/N0 offset, and every run is flown without
% p.fec; identical physics still takes the first configuration's frames. Only
% closed_loop_truth.m reads p.fec (apply_countermeasure.m sets it, pool_configs.m leaves it
% out of the run's key).
p0 = base_params(); C = decision_config(); A = policy_actions(); nA = numel(A);
sg = fieldnames(C.sev)';
ifec = find(contains(A, 'fec_interleave'));
for n = [2 3 4]
    p0.n_rx = n;
    for t = [{'none'}, sg, C.combos]
        sv = 1:numel(C.sev_names); if strcmp(t{1}, 'none'), sv = C.nominal; elseif contains(t{1}, '+'), sv = C.combo_sev; end
        for v = sv
            [Cf, map, twin] = pool_configs(threat_params(p0, t{1}, v, C), t{1}, A);
            for a = ifec
                b = find(strcmp(A, twin_of(A{a})));
                q = rmfield(Cf(a).p, 'fec');
                verifyTrue(tc, isequal(q, Cf(b).p) && strcmp(jsonencode(q), jsonencode(Cf(b).p)) && Cf(a).g_db == Cf(b).g_db, ...
                    sprintf('%s %d %s', t{1}, v, A{a}));
                verifyEqual(tc, twin(map(a)), map(b), sprintf('%s %d %s', t{1}, v, A{a}));
            end
            lead = find(twin == 1:nA);
            verifyFalse(tc, any(arrayfun(@(a) isfield(Cf(a).p, 'fec'), lead)), t{1});
            verifyEqual(tc, numel(lead), sum(map == 1:nA) - numel(unique(map(ifec))), t{1});
        end
    end
end
[~, map] = pool_configs(threat_params(p0, 'path_loss', C.nominal, C), 'path_loss', A);
verifyEqual(tc, map(strcmp(A, 'channel_switch+fec_interleave')), find(strcmp(A, 'fec_interleave')));
f = tc.TestData.tree;
rel = erase({f.folder}, fullfile(tc.TestData.root, 'code'));   % below code/ only: the checkout's own folder name may hold 'gui'
f = f(~contains(rel, {[filesep 'legacy'], [filesep 'dev'], [filesep 'tests'], [filesep 'gui']}));
rd = {};
for i = 1:numel(f)
    src = regexprep(f(i).text, '%[^\n]*', '');   % code only, no comments
    if ~isempty(regexp(src, '\.fec\>|''fec''', 'once')), rd{end+1} = f(i).name; end %#ok<AGROW>
end
% dqn_fix, lb_complete, policy_decide, rule_fix, rule_fix_reading, weak19_reading name a struct field 'fec' (a switch), not p.fec
verifyEqual(tc, sort(rd), {'apply_countermeasure.m', 'closed_loop_truth.m', 'dqn_fix.m', 'lb_complete.m', 'policy_decide.m', 'pool_configs.m', 'rule_fix.m', 'rule_fix_reading.m', 'weak19_reading.m'});
end

function n = twin_of(a)
% The configuration a without fec_interleave.
n = regexprep(a, '\+?fec_interleave$', '');
if isempty(n), n = 'no_action'; end
end

function test_closed_loop_truth(tc)
% p.fec changes only the ground truth and CRC of a run: the frames with and without it are
% the same apart from ber, fer and crc_fail, the truth inputs are the same, and
% closed_loop_truth.m on them gives either truth exactly.
p = base_params(); p.quiet_build = true; p.active_threat = 'jamming';
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
set_link_snr(mdl, 8 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
link_seed(mdl, 31, 160);
o = sim(mdl, 'StopTime', num2str(9 * p.frame_duration));
[F, T] = extract_closed_loop_frames(o, p, 20);
q = p; q.fec = true;
[Fc, Tc] = extract_closed_loop_frames(o, q, 20);
tf = {'ber', 'fer', 'crc_fail'};
verifyTrue(tc, isequaln(rmfield(F, tf), rmfield(Fc, tf)));
verifyTrue(tc, isequaln(T, Tc));
[b, e, c] = closed_loop_truth(T, q);
verifyTrue(tc, isequaln({b, e, c}, {Fc.ber, Fc.fer, Fc.crc_fail}));
[b, e, c] = closed_loop_truth(Tc, p);
verifyTrue(tc, isequaln({b, e, c}, {F.ber, F.fer, F.crc_fail}));
verifyTrue(tc, all(isnan(Fc.crc_fail(1:2:end))) && ~isnan(F.crc_fail(1)));   % the coded CRC on every second frame only
close_system(mdl, 0);
end

function test_extract_absent_outputs(tc)
% extract_closed_loop_frames.m reads the outputs the run logged (out.who): a stand-in holding
% every one of them gives the run's own frames without a warning; without Thr_act the threat
% counts as on the air in every frame, with a warning once per session; a Thr_act one sample
% short of the frames repeats its last sample quietly, more than one short warns, once; a
% Thr_comp of another size stops.
p = base_params(); p.quiet_build = true; p.active_threat = 'jamming';
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
set_link_snr(mdl, 8 + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
link_seed(mdl, 31, 160);
o = sim(mdl, 'StopTime', num2str(7 * p.frame_duration));
F = extract_closed_loop_frames(o, p, 20); nf = F.nf;
w = o.who; V = struct();
for i = 1:numel(w), V.(w{i}) = o.get(w{i}); end
clear extract_closed_loop_frames
Ff = verifyWarningFree(tc, @() extract_closed_loop_frames(fake_simout(V, mdl), p, 20));
verifyTrue(tc, isequaln(Ff, F));
F0 = verifyWarning(tc, @() extract_closed_loop_frames(fake_simout(rmfield(V, 'Thr_act'), mdl), p, 20), ...
    'extract_closed_loop_frames:absent');
verifyEqual(tc, F0.act, ones(1, nf));
verifyTrue(tc, isequaln(rmfield(F0, 'act'), rmfield(F, 'act')));
verifyWarningFree(tc, @() extract_closed_loop_frames(fake_simout(rmfield(V, 'Thr_act'), mdl), p, 20));
s = squeeze(V.Thr_act); s = reshape(s(1:nf), 1, []);
V1 = V; V1.Thr_act = s(1:nf - 1);
F1 = verifyWarningFree(tc, @() extract_closed_loop_frames(fake_simout(V1, mdl), p, 20));
verifyEqual(tc, F1.act, [s(1:nf - 1) s(nf - 1)]);
V3 = V; V3.Thr_act = s(1:nf - 3);
F3 = verifyWarning(tc, @() extract_closed_loop_frames(fake_simout(V3, mdl), p, 20), 'extract_closed_loop_frames:pad');
verifyEqual(tc, F3.act, [s(1:nf - 3) repmat(s(nf - 3), 1, 3)]);
verifyWarningFree(tc, @() extract_closed_loop_frames(fake_simout(V3, mdl), p, 20));
V5 = V; V5.Thr_comp = zeros(nf, 5);
verifyError(tc, @() extract_closed_loop_frames(fake_simout(V5, mdl), p, 20), 'extract_closed_loop_frames:thr_comp');
close_system(mdl, 0);
end

function test_pool_cell_fec_twins(tc)
% pool_cell.m flies a fec_interleave configuration on the run of its twin without it: the
% frames of every configuration are those it gets when simulated alone, and map and
% n_unique count the configurations as before.
p = threat_params(base_params(), 'jamming', 3); p.quiet_build = true;
opt = struct('F_SUB', 6, 'tw', 10, 'delay_bits', 20);
geo = {struct('seed', 11, 'speed', 80, 'run', 1)};
A = {'no_action', 'fec_interleave', 'channel_switch+fec_interleave', 'power_control+fec_interleave'};
[~, ~, twin] = pool_configs(p, 'jamming', A);
verifyEqual(tc, twin, [1 1 3 4]);
[P, info] = pool_cell(p, 'jamming', A, 8, geo, [], opt);
verifyEqual(tc, info, struct('n_unique', 4, 'map', 1:4));
for a = 1:numel(A)
    Pa = pool_cell(p, 'jamming', A(a), 8, geo, [], opt);
    verifyTrue(tc, isequaln(P{1, a, 1}, Pa{1, 1, 1}), A{a});
end
verifyFalse(tc, isequaln(P{1, 1, 1}.crc, P{1, 2, 1}.crc));
close_system('UAV_GCS_Threat_Link', 0);
end

function test_pool_schedule(tc)
% The pool stages run their jobs longest first (equal costs keep their order), one per free
% worker (pool_lpt.m; on this process in that order without a pool); a job's cost counts a
% shared run once, its frames and its emitters; every stage's job body (pool_job.m) reads only
% variables the stage hands it.
verifyEqual(tc, pool_schedule([3 9 3 1 9]), [2 5 1 3 4]);
out = pool_lpt(@(S, j) S.f(j), struct('f', @(j) j^2), [4 2 7], []);
verifyEqual(tc, out, {16, 4, 49});
M = containers.Map('KeyType', 'double', 'ValueType', 'double');
pool_lpt(@(S, j) note_job(S, j), M, [3 1 2], []);
verifyEqual(tc, cell2mat(values(M)), [3 1 2]);
verifyEqual(tc, pool_lpt(@(S, j) j, [], [], []), cell(1, 0));
p = base_params(); A = policy_actions(); nA = numel(A);
pc = threat_params(p, 'none', 3);
[~, map, twin] = pool_configs(pc, 'none', A);
verifyLessThan(tc, sum(twin == 1:nA), sum(map == 1:nA));
g = {struct('seed', [1 2], 'speed', [50 60], 'run', [1 2], 'frames', [NaN 38])};
verifyEqual(tc, pool_cost(pc, 'none', A, g, struct('F_SUB', 20)), sum(twin == 1:nA) * 58 * 1.75 / 20, 'AbsTol', 1e-9);
pj = threat_params(p, 'spoofing+noise_burst', 3);
verifyEqual(tc, pool_cost(pj, 'spoofing+noise_burst', A, 40, []) / pool_cost(pj, 'spoofing+noise_burst', A, 20, []), 2, 'AbsTol', 1e-12);
[~, ~, tj] = pool_configs(pj, 'spoofing+noise_burst', A);
verifyEqual(tc, pool_cost(pj, 'spoofing+noise_burst', A, 20, []), sum(tj == 1:nA) * (1.75 + 2 * 1.15), 'AbsTol', 1e-9);
job = fileread(which('pool_job'));
st = struct('c1p', 'build_policy_pools', 'c1c', 'build_check_pools', 'clean', 'build_clean_test_pools', ...
    'surv', 'map_survivability_boundary', 'surv3', 'experiment_survivability_options');
for f = fieldnames(st)'
    src = fileread(which(st.(f{1})));
    verifyEmpty(tc, regexp(src, '\nparfor \(k = 1:(numel\(todo\)|nJ)', 'once'), f{1});
    jobs = 'todo'; lpt = 'pool_lpt\('; tl = ', pl\);';
    if startsWith(f{1}, 'surv'), jobs = 'ord'; lpt = 'pool_lpt_kept\('; tl = [', pl, CKD, ''' f{1} '''\);']; end   % each job kept on disk
    verifyNotEmpty(tc, regexp(src, [lpt '@\(S, [cj]\) pool_job\(''' f{1} ''', S, [cj]\), S, ' jobs tl], 'once'), f{1});
    m = regexp(src, '\nS = struct\((.*?)\);', 'tokens', 'once');
    have = regexp(m{1}, '''(\w+)'', \{', 'tokens'); have = [have{:}];
    more = regexp(src, '(?<![\w.])S\.(\w+) = ', 'tokens'); have = unique([have, more{:}]);   % fields set after the struct (surv3's surv_v2)
    b = regexp(job, ['case ''' f{1} '''(.*?)(\n    case |\n    otherwise)'], 'tokens', 'once');
    used = regexp(b{1}, '(?<![\w.])S\.(\w+)', 'tokens'); used = unique([used{:}]);
    verifyEmpty(tc, setdiff(used, have), f{1});
    verifyEmpty(tc, setdiff(have, used), f{1});
end
for f = {'map_survivability_boundary', 'experiment_survivability_options'}
    src = fileread(which(f{1}));
    verifyEmpty(tc, strfind(src, 'res(ord) = res;'), f{1});                      % pool_lpt_kept.m returns job order
    verifyNumElements(tc, strfind(src, 'pool_checkpoint(''clear'', CKD);'), 1, f{1});
end
end

function test_pool_lpt_kept(tc)
% pool_lpt_kept.m returns the jobs in job order and keeps each on disk: a start with the same inputs
% runs none, a removed job runs alone, other inputs run every job.
d = tempname; back = onCleanup(@() kept_rm(d)); %#ok<NASGU>
M = containers.Map('KeyType', 'double', 'ValueType', 'double');
S = struct('a', 3); fn = @(S, j) kept_note(M, S, j);
[~, out] = evalc('pool_lpt_kept(fn, S, [3 1 2], [], d, ''x'')');
verifyEqual(tc, out, {3, 6, 9});
verifyEqual(tc, cell2mat(values(M)), [3 1 2]);
[~, out] = evalc('pool_lpt_kept(fn, S, [3 1 2], [], d, ''x'')');
verifyEqual(tc, out, {3, 6, 9}); verifyEqual(tc, double(M.Count), 3);
delete(fullfile(d, 'cell_0002.mat'));
[~, out] = evalc('pool_lpt_kept(fn, S, [3 1 2], [], d, ''x'')');
verifyEqual(tc, out, {3, 6, 9}); verifyEqual(tc, [double(M.Count) M(4)], [4 2]);
S.a = 4;
[~, out] = evalc('pool_lpt_kept(fn, S, [3 1 2], [], d, ''x'')');
verifyEqual(tc, out, {4, 8, 12}); verifyEqual(tc, double(M.Count), 7);
[~, out] = evalc('pool_lpt_kept(fn, S, [3 1 2], [], d, ''y'')');                 % another stage's tag
verifyEqual(tc, out, {4, 8, 12}); verifyEqual(tc, double(M.Count), 10);
% the run's identity is part of the key: another settings file in the current folder runs every job
w = tempname; mkdir(w); c0 = cd(w); cw = onCleanup(@() cd(c0)); %#ok<NASGU>
[~, out] = evalc('pool_lpt_kept(fn, S, [3 1 2], [], d, ''y'')');
verifyEqual(tc, out, {4, 8, 12}); verifyEqual(tc, double(M.Count), 13);
[~, out] = evalc('pool_lpt_kept(fn, S, [3 1 2], [], d, ''y'')');
verifyEqual(tc, double(M.Count), 13);
fid = fopen('profile.json', 'w'); fprintf(fid, '{"profile":"x"}'); fclose(fid);
[~, out] = evalc('pool_lpt_kept(fn, S, [3 1 2], [], d, ''y'')');
verifyEqual(tc, out, {4, 8, 12}); verifyEqual(tc, double(M.Count), 16);
cd(c0); rmdir(w, 's');
pool_checkpoint('clear', d);
verifyFalse(tc, isfolder(d));
end

function v = kept_note(M, S, j)
% Job j of test_pool_lpt_kept: noted in M, S.a * j.
M(M.Count + 1) = j; v = S.a * j;
end

function test_init_params_atomic_save(tc)
% init_params.m writes params.mat through a temporary file renamed once complete.
d = tempname; mkdir(d); c0 = cd(d); back = onCleanup(@() cd(c0)); %#ok<NASGU>
evalc('init_params');
verifyTrue(tc, isstruct(load('params.mat').params));
verifyFalse(tc, isfile('params.tmp.mat'));
verifyEmpty(tc, who('raf_'));
end

function kept_rm(d)
if isfolder(d), rmdir(d, 's'); end
end

function j = note_job(M, j)
% The order pool_lpt.m runs its jobs in: job j as the next entry of M.
M(M.Count + 1) = j;
end

function test_monitor_release_fusion(tc)
% The fusion's window holds every frame's levels less the known gain of the configuration it
% was received with (policy_monitor.m): released after power_control, rate_reduce or both, a
% clean link reads no level step and the fused class stays that of no_action, while a real
% 4 dB step behind a held configuration still reads as one. Without the compensation the
% release of rate_reduce+power_control reads as a step of our level.
A = policy_actions(); na = find(strcmp(A, 'no_action')); nF = numel(link_features('names'));
p = base_params(); [gk, gw] = config_gain_db(A, p);
cls = {'none', 'path_loss'}; C = numel(cls);
nT = numel(temporal_evidence('names', C)); wn = window_cues('names'); nZ = nT + numel(wn) + C;
FM = struct('W', zeros(nZ + 1, C), 'mu', zeros(1, nZ), 'sd', ones(1, nZ), 'C', C, 'lambda', 0);
FM.W(nT + find(strcmp(wn, 'stp_db')), 2) = 2; FM.W(nT + find(strcmp(wn, 'stp_db_mon')), 2) = 2; FM.W(end, 2) = -12;
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', -Inf, 'confirm', [2 2], ...
    'alarm_mode', 'class_drop', 'drop_db', 3, 'cfg_gain_db', gk, 'pw', 10.^(gw / 10), 'fuse', FM, 'fuse_N', 5);
rng(5); T = 24; ng = 0.3 * randn(T, 3); ns = 0.3 * randn(T, 1);
    function [cl, pr, st] = relrun(PPx, seq, step)
        m = policy_monitor('init', 1, numel(A)); cl = cell(1, T); pr = zeros(T, C); st = zeros(T, 2);
        for t = 1:T
            o = struct('probs', [1 0], 'unknown', false, 'feat', zeros(1, nF), 'maha', 0);
            o.feat(feature_index('log_ber')) = -6; o.feat(feature_index('est_margin')) = 20;
            lv = -step * (t > 12);
            o.feat(feature_index('sinr')) = 12 + lv + gk(seq(t)) + ns(t) - 10*log10(4) + 10*log10(2);
            o.gant = lv + gw(seq(t)) + ng(t, :); o.cfg_link = seq(t);
            [m, M] = policy_monitor('update', m, o, PPx, seq(t));
            m = policy_monitor('change', m, t < T && seq(t + 1) ~= seq(t));
            cl{t} = M.cls{1}; pr(t, :) = M.probs;
            Z = window_cues(m.wg(:, :, end-4:end), m.wf(:, :, end-4:end), [], []);
            st(t, :) = Z([find(strcmp(wn, 'stp_db')), find(strcmp(wn, 'stp_db_mon'))]);
        end
    end
[c0, p0, s0] = relrun(PP, na * ones(1, T), 0);                         % no_action throughout
verifyEqual(tc, unique(c0), {'none'});
for c = {'power_control', 'rate_reduce', 'rate_reduce+power_control'}
    ac = find(strcmp(A, c{1}));
    [c1, p1, s1] = relrun(PP, [ac * ones(1, 12), na * ones(1, 12)], 0);
    verifyEqual(tc, unique(c1), {'none'}, c{1});
    verifyEqual(tc, p1, p0, 'AbsTol', 1e-9, c{1});
    verifyEqual(tc, s1, s0, 'AbsTol', 1e-9, c{1});
    [c2, ~, s2] = relrun(PP, ac * ones(1, T), 4);                    % a real 4 dB step behind it
    verifyTrue(tc, all(strcmp(c2(13:16), 'path_loss')), c{1});
    verifyGreaterThan(tc, min(s2(13:16, :), [], 'all'), 3, c{1});
end
PPu = PP; PPu.cfg_gain_db = zeros(1, numel(A)); PPu.pw = ones(1, numel(A));
ac = find(strcmp(A, 'rate_reduce+power_control'));
cu = relrun(PPu, [ac * ones(1, 12), na * ones(1, 12)], 0);
verifyTrue(tc, all(strcmp(cu(13:16), 'path_loss')));
end

function test_det_frames_rolling_in(tc)
% DET of a rolling-in flight (an event frame) reads it as its episodes do (link_env.m): the
% same flight's clean link before the event's frame as the lead-in, the cell's frames from it
% on; the cell's earlier frames (the jammer alone before the roll-in) never count, the fusion
% window at the event's frame holds the clean lead-in, and the drop alarm's reference is the
% lead-in's (not the clean flight's frames after the event). The edge map's LINK reads the
% reference flights the same way (event_rows.m), in its clean pool and in the check pools.
cls = {'none', 'jamming', 'path_loss', 'airframe_shadowing'}; C = numel(cls); nf = numel(link_features('names'));
n = 38; e0 = 11; is = feature_index('sinr');
oh = @(k, m) repmat(double(strcmp(cls, k)), m, 1);
mk = @(pr, act, sinr) struct('probs', pr, 'run', 101 * ones(n, 1), 'gant', zeros(n, 3), ...
    'feat', [zeros(n, is - 1), sinr(:), zeros(n, nf - is)], 'ber', zeros(n, 1), 'act', act * ones(n, 1));
nT = numel(temporal_evidence('names', C)); nZ = nT + numel(window_cues('names')) + C;
FM = struct('W', [eye(C); zeros(nZ + 1 - C, C)], 'mu', zeros(1, nZ), 'sd', ones(1, nZ), 'C', C, 'lambda', 0);
PP = struct('classes', {cls}, 'fuse', FM, 'fuse_N', 3, 'sps', 2, 'bps', 2);   % fused: the window's mean log-probabilities
P = mk([oh('jamming', e0 - 1); oh('airframe_shadowing', n - e0 + 1)], 1, 10 * ones(n, 1));
Pc = mk(oh('none', n), 0, 10 * ones(n, 1));
okn = repmat(strcmp(cls, 'none'), 2, 1);                             % rows whose class is 'none'
[~, on, hf, age] = det_frames(P, Pc, 'jamming+airframe_shadowing', okn, PP, [99 101], [NaN e0]);
verifyFalse(tc, any(on(1:e0 - 1))); verifyTrue(tc, all(on(e0:end)));
verifyTrue(tc, all(isnan(age(1:e0 - 1)))); verifyEqual(tc, age(e0:end)', 0:n - e0);
verifyTrue(tc, hf(e0, 1));                                           % the window: the clean lead-in and the event's frame
verifyFalse(tc, any(hf(e0 + 2:end, 1)));
[~, on0, hf0] = det_frames(P, Pc, 'jamming+airframe_shadowing', okn, PP);   % read from the run's first frame
verifyTrue(tc, all(on0)); verifyFalse(tc, hf0(e0, 1));
sc = 'jamming+airframe_shadowing+path_loss';
ok = repmat(ismember(cls, {'jamming', 'path_loss', 'airframe_shadowing'}), 2, 1);
PP = struct('classes', {cls}, 'fuse', [], 'fuse_N', 1, 'sps', 2, 'bps', 2, 'alarm_mode', 'class_drop', 'drop_db', 3);
Pc = mk(oh('none', n), 0, [10 * ones(e0 - 1, 1); 30 * ones(n - e0 + 1, 1)]);   % the clean flight rises after the event
for md = {'class_drop', 36; 'class_cusum', 36}'
    PP.alarm_mode = md{1}; if strcmp(md{1}, 'class_drop'), PP.drop_db = 3; else, PP.drop_db = md{2}; end
    h = det_frames(mk(oh('none', n), 1, 10 * ones(n, 1)), Pc, sc, ok, PP, 101, e0);   % no drop below the lead-in
    verifyFalse(tc, any(h(:, 1)), md{1});
    h = det_frames(mk(oh('none', n), 1, 4 * ones(n, 1)), Pc, sc, ok, PP, 101, e0);    % 6 dB below it
    verifyFalse(tc, any(h([1:e0 - 1, e0], 1)), md{1});
    verifyTrue(tc, all(h(e0 + 1:end, 1)), md{1});
end
verifyEqual(tc, find(event_rows(Pc, [99 101], [NaN e0]))', e0:n);
src = src_of('edge_map');
verifyNotEmpty(tc, regexp(src, ['k = event_rows\(P, PP\.runs\{sp\}, K\.ev\{sp\}\);\s*\n[^\n]*flight_of\([^\n]*\n' ...
    '\s*FT\.link_k = FT\.link_k \+ accumarray\(i\(k\), double\(P\.fer\(k\)\), \[nF 1\]\);\s*\n' ...
    '\s*FT\.link_n = FT\.link_n \+ accumarray\(i\(k\), 1, \[nF 1\]\);'], 'once'));
verifyNotEmpty(tc, regexp(src, ['k = event_rows\(P, CK\.runs\{1\}, Kc\.ev\{1\}\);\s*\n' ...
    '\s*KF\.link_k = KF\.link_k \+ accumarray\(i\(k\), double\(P\.fer\(k\)\), \[nKF 1\]\);\s*\n' ...
    '\s*KF\.link_n = KF\.link_n \+ accumarray\(i\(k\), 1, \[nKF 1\]\);'], 'once'));
verifyEmpty(tc, regexp(src, '(FT|KF)\.link_[kn] \+ accumarray\(i, ', 'once'));   % no reference flight over every row
verifyNotEmpty(tc, strfind(src, 'det_frames(P, Pc, CK.scen{c}, ok_c, CK, CK.runs{1}, Kc.ev{1});'));
verifyNotEmpty(tc, regexp(src, 'det_frames\(P, PP\.pools\{clean_cell, s, K\.na, sp\}, PP\.scen\{c\}, ok_c, PP, PP\.runs\{sp\}, \.\.\.\s*\n\s*K\.ev\{sp\}\)', 'once'));
end

function test_drop_cusum_alarm(tc)
% The window-limited CUSUM drop alarm (drop_cusum.m: Page's recursion, the drop's size the
% mean of the last 3 drops held in the path-loss levels' range): its statistic for steps, none
% for a drop below half the smallest level; the monitor's 'class_cusum' and 'class_drop' equal
% their sequence form (drop_alarm_seq.m), the reference held while the statistic builds;
% the pass reading (drop_alarm_any.m) equals the whole sequence's; the form chosen on
% validation (drop_alarm_form.m) and read by the policies, DET and the edge map.
z = zeros(1, 3);
verifyEqual(tc, drop_cusum([z, 6 * ones(1, 4)]), [z, 18 36 54 72], 'AbsTol', 1e-9);
verifyEqual(tc, drop_cusum([z, 10 * ones(1, 4)]), [z, 42 84 84 + 20/3 * (10 - 10/3) 84 + 20/3 * (10 - 10/3) + 50], 'AbsTol', 1e-9);
verifyEqual(tc, drop_cusum(2.5 * ones(1, 30)), zeros(1, 30));        % the attitude's common change, at most 2.5 dB
A = policy_actions(); na = find(strcmp(A, 'no_action')); nF = numel(link_features('names'));
rng(7); n = 60; e = 12 + randn(6, n);
e(2, 31:end) = e(2, 31:end) - 6; e(3, 31:end) = e(3, 31:end) - 4; e(4, 31:end) = e(4, 31:end) - 10;
e(5, :) = 12 - 0.1 * (1:n); e(6, :) = 12; e(6, 21:end) = 8;        % a ramp; a noise-free 4 dB step
for md = {'class_drop', 3; 'class_cusum', 36}'
    PP = struct('actions', {A}, 'classes', {{'none', 'path_loss'}}, 'sps', 4, 'bps', 2, 'maha_thr', -Inf, ...
        'confirm', [2 2], 'alarm_mode', md{1}, 'drop_db', md{2}, 'cfg_gain_db', zeros(1, numel(A)));
    m = policy_monitor('init', 6, numel(A)); da = false(6, n);
    for t = 1:n
        o = struct('probs', repmat([1 0], 6, 1), 'unknown', false(6, 1), 'feat', zeros(6, nF));
        o.feat(:, feature_index('log_ber')) = -6;
        o.feat(:, feature_index('sinr')) = e(:, t) - 10*log10(4) + 10*log10(2);
        [m, M] = policy_monitor('update', m, o, PP, na * ones(1, 6));
        da(:, t) = M.drop_alarm';
    end
    verifyEqual(tc, da, drop_alarm_seq(e, md{1}, md{2}), md{1});
    verifyEqual(tc, drop_alarm_any(e, md{1}, md{2}), any(drop_alarm_seq([repmat(e(:, 1), 1, 20), e], md{1}, md{2}), 2), md{1});
end
verifyEqual(tc, find(da(6, :), 1), 26);                              % 6 per cycle from the step on, the reference held
verifyEqual(tc, find(drop_alarm_seq(e(6, :), 'class_drop', 3), 1), 22);
r = 12 - 0.02 * (1:1000); s = 12 * ones(1, 1000); s(500:end) = 4;
verifyEqual(tc, drop_alarm_any([r; s], 'class_cusum', 36), [false; true]);
V = struct('grid', {2:0.5:10, 18 * (1:0.5:10)}, 'pick', {3, 2}, 'det', {0.80 * ones(1, 17), 0.83 * ones(1, 19)}, ...
    'delay', {2 * ones(1, 17), 3 * ones(1, 19)});
[f, h] = drop_alarm_form(V); verifyEqual(tc, {f, h}, {'class_cusum', 27});
V(2).det(:) = 0.805; [f, h] = drop_alarm_form(V); verifyEqual(tc, {f, h}, {'class_drop', 3});   % within a point, a longer delay
V(2).delay(:) = 1.5; verifyEqual(tc, drop_alarm_form(V), 'class_cusum');
V(1).pick = NaN; V(2).det(:) = 0.5; verifyEqual(tc, drop_alarm_form(V), 'class_cusum');
V(2).pick = NaN; [f, h] = drop_alarm_form(V); verifyEqual(tc, f, 'class_drop'); verifyTrue(tc, isnan(h));
V(1).pick = 5; [f, h] = drop_alarm_form(V); verifyEqual(tc, {f, h}, {'class_drop', 4});   % the median at its own pick
src = fileread(which('train_dqn'));
verifyNotEmpty(tc, strfind(src, 'if strcmp(mode, ''class_drop''), mode = drop_mode; end'));
ln = regexp(src, '[^\n]*(?<!\w)monitor\([^\n]*', 'match');      % the local monitor's calls and definition
verifyEqual(tc, numel(ln), 4); verifyTrue(tc, all(contains(ln, {'DROP_MODE', 'drop_mode'})));
verifyNotEmpty(tc, strfind(fileread(which('choose_drop_threshold')), '''drop_alarm'', ''cusum_db'''));
verifyNotEmpty(tc, strfind(fileread(which('det_frames')), 'use_drop = any(strcmp(mode, {''class_drop'', ''class_cusum''}));'));
verifyNotEmpty(tc, strfind(src_of('edge_map'), 'RD = pass_cusum(OHP, thr_ohp);'));
verifyEqual(tc, {drop_unit('class_drop'), drop_unit('class_cusum')}, {'dB', 'dB^2'});
src = fileread(which('diag_path_loss'));                             % its sweep stays in the deployed form's units
verifyNotEmpty(tc, strfind(src, 'DD = Dd.THC(j:-1:max(1, j - 2));'));
for f = {'diag_path_loss', 'diag_false_alarms', 'diag_failure_modes', 'diag_never_acted', 'diag_switching', 'train_dqn'}
    verifyEmpty(tc, regexp(fileread(which(f{1})), 'drop %(\.1f|s) dB', 'once'), f{1});
end
verifyNotEmpty(tc, strfind(fileread(which('train_dqn')), 'DU = drop_unit(DROP_MODE);'));
end

function test_diag_path_loss_reps(tc)
% diag_path_loss.m flies every geometry of a path-loss cell at every Eb/N0 REPS times: the
% repetition is a code line of its own, not the tail of the grid line's comment, and the grid
% lines give nS x geometries x reps episodes.
src = strrep(fileread(which('diag_path_loss')), char(13), '');
verifyNotEmpty(tc, regexp(src, '\n\s*s = repmat\(s\(:\)'', 1, reps\); r = repmat\(r\(:\)'', 1, reps\);', 'once'));
i0 = strfind(src, '[s, r] = ndgrid(1:nS, rr);'); i1 = strfind(src, 'n = numel(s);');
verifyNumElements(tc, i0, 1); verifyNumElements(tc, i1, 1);
for c = {3, [2 5], 4; 6, 1:5, 1}'
    verifyEqual(tc, grid_count(src(i0(1):i1(1) + 12), c{:}), c{1} * numel(c{2}) * c{3}, sprintf('reps %d', c{3}));
end
end

function n = grid_count(code, nS, rr, reps) %#ok<INUSD>
% n of the grid lines of diag_path_loss.m's val_specs for nS Eb/N0 points, geometries rr, reps.
n = NaN;
eval(code);
end

function test_drop_cusum_bounded(tc)
% The CUSUM drop alarm clears when the drop ends (drop_cusum.m bounded at twice the
% threshold: its end read by the same test in reverse) and its reference resumes
% (drop_ref.m: an excursion of the statistic that returns to 0 without the alarm joins the
% reference, one that raised it does not), in the monitor as in drop_alarm_seq.m; on a noisy
% clean link the reference stays at the link's level. C1d reads both forms through the
% monitor's confirmation (confirm_alarm.m): single-cycle blips are no confirmed alarm, a
% lasting one is, and the median window is deployed at the threshold it was compared at.
z = zeros(1, 3);
verifyEqual(tc, drop_cusum([z, 10 * ones(1, 4), z], 36), [z, 42 72 72 72 22 0 0], 'AbsTol', 1e-9);
verifyEqual(tc, drop_cusum([z, 6 * ones(1, 4)], 36), drop_cusum([z, 6 * ones(1, 4)]));   % to the crossing as unbounded
R0 = [nan(1, 8), 12, 12];
[R, P, x] = drop_ref(R0, nan(1, 10), false, 8, true, 6, false);      % held while the statistic is above 0
verifyEqual(tc, R, R0); verifyEqual(tc, P(end), 8);
verifyEqual(tc, drop_ref(R, P, x, 12, true, 0, false), [nan(1, 6), 12, 12, 8, 12]);
[R, P, x] = drop_ref(R, P, x, 4, false, 40, true);                   % the excursion raised the alarm
verifyEqual(tc, drop_ref(R, P, x, 12, true, 0, false), [nan(1, 7), 12, 12, 12]);
A = policy_actions(); na = find(strcmp(A, 'no_action')); nF = numel(link_features('names'));
rng(8); n = 60; e = 12 * ones(3, n);
e(1, :) = e(1, :) + randn(1, n); e(1, 11:40) = e(1, 11:40) - 10;   % a 30-cycle 10 dB loss in 1 dB noise
e(2, 11:40) = -10; e(2, 51:end) = 6;                                 % a 30-cycle 22 dB loss, then a 6 dB step
e(3, :) = e(3, :) + randn(1, n); e(3, 21:40) = e(3, 21:40) - 6;
for md = {'class_drop', 3; 'class_cusum', 36}'
    PP = struct('actions', {A}, 'classes', {{'none', 'path_loss'}}, 'sps', 4, 'bps', 2, 'maha_thr', -Inf, ...
        'confirm', [2 2], 'alarm_mode', md{1}, 'drop_db', md{2}, 'cfg_gain_db', zeros(1, numel(A)));
    m = policy_monitor('init', 3, numel(A)); da = false(3, n); dc = da;
    for t = 1:n
        o = struct('probs', repmat([1 0], 3, 1), 'unknown', false(3, 1), 'feat', zeros(3, nF));
        o.feat(:, feature_index('log_ber')) = -6;
        o.feat(:, feature_index('sinr')) = e(:, t) - 10*log10(4) + 10*log10(2);
        [m, M] = policy_monitor('update', m, o, PP, na * ones(1, 3));
        da(:, t) = M.drop_alarm'; dc(:, t) = M.confirmed';
    end
    verifyEqual(tc, da, drop_alarm_seq(e, md{1}, md{2}), md{1});
    verifyEqual(tc, dc, confirm_alarm(da, PP.confirm), md{1});
    verifyTrue(tc, all(da(1:2, 13:40), 'all'), md{1});              % held through the loss
    verifyFalse(tc, any(da(1:2, 43:50), 'all'), md{1});             % clear within 2 cycles of its end
    verifyEqual(tc, find(da(2, 43:end), 1), 10, md{1});              % the step after it, read from the restored reference
end
[~, W] = drop_alarm_seq(e(2, :), 'class_cusum', 36);
verifyEqual(tc, W(39:42), [72 72 0 0]);
rng(9); x = 12 + 2.4 * randn(400, 100);                              % a clean link at the estimate's spread
[~, ~, dr] = drop_alarm_seq(x, 'class_cusum', 72);
verifyLessThan(tc, abs(median(dr(:, end) + median(x(:, end - 2:end), 2)) - 12), 0.6);
a = false(3, 30); a(1, [5 9 14 20]) = true; a(2, 10:11) = true; a(3, [5 7 9]) = true;
CF = [2 2; 3 3; 4 5; 5 5];                                           % C2's monitors
c = confirm_alarm(a, CF);
verifyEqual(tc, any(c, 2), [false; true; false]); verifyEqual(tc, find(c(2, :), 1), 11);
rng(10); a = rand(500, 30) < 0.3;
verifyEqual(tc, any(confirm_alarm(a, CF), 2), any(confirm_alarm(a, [2 2]), 2));
src = fileread(which('choose_drop_threshold'));
verifyNotEmpty(tc, strfind(src, 'a = confirm_alarm(drop_alarm_seq(Ecl, FM{f}, GR{f}(j)), CF);'));
verifyNotEmpty(tc, strfind(src, 'a = confirm_alarm(drop_alarm_seq(Epl, FM{f}, GR{f}(j)), CF);'));
verifyNotEmpty(tc, strfind(src, 'drop_db = thr_val; drop_from = ''validation'';'));
verifyNotEmpty(tc, strfind(fileread(which('train_dqn')), 'if isfield(Dd, ''drop_from''), DROP_FROM = Dd.drop_from; end'));
src = fileread(which('det_frames'));
verifyNotEmpty(tc, strfind(src, 'seq_cusum(ref - e(jp), ref - e(jc), C.cusum_win, dd) >= dd'));
verifyNotEmpty(tc, strfind(src, 'w0 = drop_cusum(d(t), w0, dx, thr);'));
end

function test_split_norm_memory(tc)
% The pool builders read the training z-score and the classes alone (split_norm.m: the
% top-level variables prepare_data.m writes beside the splits; a file without them read
% whole); C2 keeps the train and validation pools only, and the check-pool builder no
% frames of the policy pools.
splits = struct('train', struct('X', rand(64, 64, 1, 50)), 'norm', struct('feat_mean', 1:3, 'feat_std', 4:6, ...
    'feat_names', {{'a', 'b', 'c'}}), 'classes', {{'none'; 'jamming'}});
save('splits_old.mat', 'splits', '-v7.3');
save('splits_new.mat', 'splits', '-v7.3');
N = struct('norm', splits.norm, 'classes', {splits.classes});
save('splits_new.mat', '-struct', 'N', '-append');
for f = {'splits_old.mat', 'splits_new.mat'}
    [nm, cl] = split_norm(f{1});
    verifyEqual(tc, nm, splits.norm, f{1}); verifyEqual(tc, cl, splits.classes, f{1});
end
verifyNotEmpty(tc, strfind(fileread(which('prepare_data')), 'save(''data/splits.mat'', ''-struct'', ''N'', ''-append'');'));
for f = {'build_policy_pools', 'build_clean_test_pools', 'build_check_pools'}
    src = fileread(which(f{1}));
    verifyNotEmpty(tc, strfind(src, 'nm = split_norm();'), f{1});
    verifyEmpty(tc, strfind(src, 'load(''data/splits.mat'''), f{1});
end
verifyNotEmpty(tc, regexp(fileread(which('train_dqn')), 'K = link_env\(''tables'', PP\);\r?\nPP\.pools\(:, :, :, 3:end\) = \{\[\]\};', 'once'));
verifyNotEmpty(tc, regexp(fileread(which('build_check_pools')), 'PTAG = PP\.model_tag;[^\n]*\r?\nclear PP', 'once'));
end

function test_clean_pool_draws(tc)
% The clean-link pools keep the seeds and every per-flight draw they flew:
% geometry k takes family 1 + 2 floor((k - 1) / 100), geometry mod(k - 1, 100) + 1 of the
% block; the edge map reads the kept draws; a geometry outside 1-100 of a block stops.
for k = [1 100 101 200 201 300]
    verifyEqual(tc, clean_pool_seed(2, 15, k), pool_seed(1 + 2 * floor((k - 1) / 100), 2, 15, mod(k - 1, 100) + 1));
end
verifyError(tc, @() pool_seed(1, 1, 15, 101), ?MException);
verifyError(tc, @() pool_seed(1, 1, 15, 0), ?MException);
for k = [1 100 101 200 201 300]                         % the fresh set: families 7, 8, 9
    verifyEqual(tc, clean_pool_seed(2, 15, k, [], [7 8 9]), pool_seed(7 + floor((k - 1) / 100), 2, 15, mod(k - 1, 100) + 1));
end
verifyError(tc, @() clean_pool_seed(1, 15, 301), ?MException);
verifyError(tc, @() clean_pool_seed(1, 15, 0), ?MException);
verifyError(tc, @() clean_pool_seed(1, 15, 301, [], [7 8 9]), ?MException);
% 'test' and 'val' keep the parent commit's (lect-kpi fcdc199) seeds and speeds, every geometry
[s, k, b] = ndgrid(1:6, 1:300, [4 15]);
vr = [29 161];
N1 = arrayfun(@(si, ki, bi) clean_pool_seed(si, bi, ki), s(:), k(:), b(:));
[N2, V2] = arrayfun(@(si, ki, bi) clean_pool_seed(si, bi, ki, vr, [1 3 5]), s(:), k(:), b(:));
d = parent_copy(tc, 'code/decision/clean_pool_seed.m', 'fcdc199');
addpath(d, '-begin'); clear clean_pool_seed
cl0 = onCleanup(@() fixture_off(d, 'clean_pool_seed')); %#ok<NASGU>
verifyEqual(tc, which('clean_pool_seed'), fullfile(d, 'clean_pool_seed.m'));
O1 = arrayfun(@(si, ki, bi) clean_pool_seed(si, bi, ki), s(:), k(:), b(:));
[O2, W2] = arrayfun(@(si, ki, bi) clean_pool_seed(si, bi, ki, vr), s(:), k(:), b(:));
fixture_off(d, 'clean_pool_seed');
verifyEqual(tc, N1, O1); verifyEqual(tc, N2, O2); verifyEqual(tc, V2, W2);
verifyEqual(tc, numel(unique(N1)), 2 * 6 * 300);
p = base_params();
s = arrayfun(@(k) clean_pool_seed(1, 4, k), [5 150 250]);
V = flight_cov({struct('seed', s, 'speed', [30 60 90])}, 6, p);
v = [30 60 90];
for q = 1:3
    d = flight_draws(s(q), v(q) / 3.6 * p.carrier_freq / p.c_light, p, struct('ebno', 6));
    verifyEqual(tc, [V.alt_m(q), V.k_sig(q), V.rho(q), V.bank(q), V.ds_ns(q)], [d.alt_m, d.k_sig, d.rho, d.bank, d.ds_ns(1)], ...
        'AbsTol', 1e-9);
end
src = src_of('edge_map');
verifyEmpty(tc, strfind(src, 'pool_seed(1, s_(q), blk, r_(q))'));
verifyNotEmpty(tc, strfind(src, 'V = CT.cov;'));
src = fileread(which('build_clean_test_pools'));
verifyNotEmpty(tc, regexp(src, '''seed'', sds, ''cov'', V', 'once'));
verifyNotEmpty(tc, strfind(src, 'clean_pool_seed(s, SP, k, vrange, FAMS)'));
end

function test_clean_fresh_guard(tc)
% P1R's fresh clean test set (docs/p1r_protocol.md): its own families 7, 8, 9 of block 15, a
% layout that stops on a pair another set owns, and a build only after C1d adopted a test (no
% 'ratio' kept, no forced mark; the smoke skips the check). 'test' and 'val' keep their layout,
% the chain's C1c never builds the fresh set, and only the fresh set saves CT.fams.
[sp, fm, fo] = clean_set_layout('test'); verifyEqual(tc, {sp, fm, fo}, {15, [1 3 5], 'data/clean_test_pools.mat'});
[sp, fm, fo] = clean_set_layout('val'); verifyEqual(tc, {sp, fm, fo}, {4, [1 3 5], 'data/clean_val_pools.mat'});
[sp, fm, fo] = clean_set_layout('fresh'); verifyEqual(tc, {sp, fm, fo}, {15, [7 8 9], 'data/clean_fresh_pools.mat'});
[sp, fm, fo] = clean_set_layout('fresh', true); verifyEqual(tc, {sp, fm, fo}, {18, [7 8 9], 'data/clean_fresh_pools.mat'});
for c = {'test', 'val'}                                  % the smoke flag moves the fresh set only
    [s0, f0, o0] = clean_set_layout(c{1}); [s1, f1, o1] = clean_set_layout(c{1}, true);
    verifyEqual(tc, {s1, f1, o1}, {s0, f0, o0}, c{1});
end
verifyError(tc, @() clean_set_layout('bogus'), 'clean_set_layout:set');
own = {1, 15, 'pools'; 1, 4, 'pools'; 1, 17, 'pools'; 2, 10, 'check'; 3, 15, 'clean'; 5, 4, 'clean'; ...
    6, 14, 'core_bw'; 6, 19, 'core_bw'; 7, 15, 'fresh'; 9, 15, 'fresh'; 8, 18, 'fresh'; 7, 4, ''; 7, 19, ''; ...
    4, 15, ''; 3, 10, ''};
for i = 1:size(own, 1)
    verifyEqual(tc, pool_seed_owner(own{i, 1}, own{i, 2}), own{i, 3}, sprintf('family %d block %d', own{i, 1}, own{i, 2}));
end
for b = [4 15]                                           % every family the clean sets fly is another set's
    verifyTrue(tc, all(arrayfun(@(f) ~isempty(pool_seed_owner(f, b)) && ~strcmp(pool_seed_owner(f, b), 'fresh'), [1 3 5])));
end
dq = tempname; mkdir(dq);                                % an owner table where block 15's family 7 is taken
fid = fopen(fullfile(dq, 'pool_seed_owner.m'), 'w');
fprintf(fid, 'function own = pool_seed_owner(fam, block)\nown = ''clean'';\nend\n'); fclose(fid);
addpath(dq, '-begin'); clear pool_seed_owner
cl0 = onCleanup(@() fixture_off(dq, 'pool_seed_owner')); %#ok<NASGU>
verifyError(tc, @() clean_set_layout('fresh'), 'clean_set_layout:reuse');
fixture_off(dq, 'pool_seed_owner');
verifyEqual(tc, clean_set_layout('fresh'), 15);
% The guard on C1d's file, in a folder of its own
w = tempname; mkdir(w); mkdir(fullfile(w, 'data')); here = pwd; cd(w);
cl1 = onCleanup(@() cd(here)); %#ok<NASGU>
f = 'data/drop_threshold.mat';
verifyError(tc, @() clean_fresh_guard(f, false), 'clean_fresh_guard:none');
verifyEmpty(tc, clean_fresh_guard(f, true));             % the smoke
drop_db = 4; save(f, 'drop_db');
verifyError(tc, @() clean_fresh_guard(f, false), 'clean_fresh_guard:none');
DEG = struct('mode', 'ratio', 'ber_q', [], 'note', 'no clean validation flights: not chosen'); save(f, 'drop_db', 'DEG');
verifyError(tc, @() clean_fresh_guard(f, false), 'clean_fresh_guard:none');
DEG = struct('mode', 'ratio', 'ber_q', [], 'name', 'ratio', 'pick', 0); save(f, 'drop_db', 'DEG');
verifyError(tc, @() clean_fresh_guard(f, false), 'clean_fresh_guard:ratio');
DEG = struct('mode', 'win', 'ber_q', [], 'name', 'F1 win', 'pick', 1, 'rule_pick', 'F1 win', 'forced', 'win');
save(f, 'drop_db', 'DEG');
verifyError(tc, @() clean_fresh_guard(f, false), 'clean_fresh_guard:forced');
DEG = struct('mode', 'win', 'ber_q', [], 'name', 'F1 win', 'pick', 1); save(f, 'drop_db', 'DEG');
verifyEqual(tc, clean_fresh_guard(f, false), DEG);
% The builder: an unknown set and the fresh set without an adoption stop before any load; with
% one the layout and guard pass and the build goes on to read the pools (absent here)
verifyError(tc, @() clean_build_run('bogus'), 'clean_set_layout:set');
delete(f);
verifyError(tc, @() clean_build_run('fresh'), 'clean_fresh_guard:none');
save(f, 'drop_db', 'DEG');
try
    clean_build_run('fresh'); verifyFail(tc, 'the build should stop on the absent pools');
catch e
    verifyFalse(tc, startsWith(e.identifier, {'clean_set_layout', 'clean_fresh_guard'}), e.identifier);
    verifyNotEmpty(tc, strfind(e.message, 'policy_pools'), e.message);
end
cd(here);
src = fileread(which('build_clean_test_pools'));
verifyNotEmpty(tc, strfind(src, '[SP, FAMS, f_out] = clean_set_layout(CLEAN_SET, exist(''SMOKE'', ''var'') && SMOKE);'));
verifyNotEmpty(tc, regexp(src, ['clean_set_layout\(CLEAN_SET, exist\(''SMOKE'', ''var''\) && SMOKE\);[^\n]*\r?\n' ...
    'if strcmp\(CLEAN_SET, ''fresh''\), clean_fresh_guard\(''data/drop_threshold\.mat'', exist\(''SMOKE'', ''var''\) ' ...
    '&& SMOKE\); end'], 'once'));
verifyNotEmpty(tc, strfind(src, 'if strcmp(CLEAN_SET, ''fresh''), CT.fams = FAMS; end'));
verifyNumElements(tc, strfind(src, 'CT.fams = '), 1);
rs = fileread(which('run_stage'));
i0 = strfind(rs, 'elseif strcmp(name, ''build_clean_test_pools'')'); i1 = strfind(rs, 'elseif strcmp(name, ''select_fusion'')');
seg = rs(i0:i1);
verifyNotEmpty(tc, strfind(seg, 'for CLEAN_SET = {''val'', ''test''}'));
verifyEmpty(tc, strfind(seg, 'fresh'));
verifyEmpty(tc, strfind(fileread(which('main')), 'CLEAN_SET = ''fresh'''));
end

function clean_build_run(set)
% build_clean_test_pools.m with CLEAN_SET = set, in this function's workspace.
CLEAN_SET = set; %#ok<NASGU>
build_clean_test_pools;
end

function test_surv_on_air(tc)
% SURV counts the flights with the threat on the air: a shadowing flight whose
% attitude hides no antenna is no threat flight, recoverable or not.
TGT = struct('surv', 0.9);
F = struct('geo', (1:40)', 'surv', [true(36, 1); false(4, 1)], 'on', [true(36, 1); false(4, 1)]);
V = surv_layer(F, 'surv', TGT, 200);
verifyEqual(tc, [V.n, V.value, V.verdict], [36 1 1]);
F.on(:) = true;
V = surv_layer(F, 'surv', TGT, 200);
verifyEqual(tc, V.n, 40); verifyEqual(tc, V.value, 0.9);
verifyEqual(tc, surv_layer(rmfield(F, 'on'), 'surv', TGT, 200).n, 40);
src = src_of('edge_map');
verifyNotEmpty(tc, strfind(src, '''harm'', HM(ii), ''on'', K.on(ii)'));
verifyNotEmpty(tc, strfind(src, '''harm'', hmc(ik), ''on'', Kc.on(ik)'));
end

function test_experiments_keep_on_air(tc)
% The unknown-threat and the unseen-combination experiments keep the threat flag of
% dqn_eval_batches.m (link_env.m K.on) instead of counting every episode as a threat one.
for f = {'experiment_unknown_threat', 'experiment_combo_generalization'}
    src = fileread(which(f{1}));
    verifyEmpty(tc, strfind(src, 'R.threat = true(1, n)'), f{1});
    verifyNotEmpty(tc, strfind(src, 'R.threat = R.threat(1:n) &'), f{1});
end
end

function test_clean_pool_identity(tc)
% The clean-link pools carry the detector and the link model of the pools they belong to:
% another det_id or model tag stops the reader; train_dqn.m, evaluate_policies.m
% and edge_map.m check them; a fusion re-key moves the clean pools' det_id with the pools'.
P = struct('det_id', 'a', 'model_tag', 'm1');
check_det_id(P, struct('det_id', 'a', 'model_tag', 'm1'), 'test', 'data/clean_val_pools.mat');
verifyError(tc, @() check_det_id(P, struct('det_id', 'b', 'model_tag', 'm1'), 'test', 'x'), 'check_det_id:mismatch');
verifyError(tc, @() check_det_id(P, struct('det_id', 'a', 'model_tag', 'm2'), 'test', 'x'), 'check_det_id:model');
verifyError(tc, @() check_det_id(P, struct('model_tag', 'm1'), 'test', 'x'), 'check_det_id:mismatch');
for f = {{'train_dqn', 'CV'}, {'evaluate_policies', 'CT'}, {'edge_map', 'CT'}}
    verifyNotEmpty(tc, strfind(fileread(which(f{1}{1})), sprintf('check_det_id(PP, %s, ''%s'', ''data/clean_', f{1}{2}, f{1}{1})), f{1}{1});
end
d = fullfile(tc.TestData.tmp, 'rekey_ct'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
ood = struct('score', 'last', 'win', 3); classes = {'none', 'jamming'}; trained_at = 7;
save('data/trained_detector.mat', 'ood', 'classes', 'trained_at');
T = struct('retain', 0.95, 'maha', -2, 'maha_val', [-3; -1], 'win', 3, 'score', 'last'); save('data/ood_thresholds.mat', 'T');
F0 = struct('FM', struct('mu', zeros(1, 11)), 'N', 1, 'q_thr', 4);
FM = struct('mu', zeros(1, 13)); N = 12; q_thr = 4.5; save('data/fusion.mat', 'FM', 'N', 'q_thr');
Q = struct('probs', single([0.9 0.1]), 'maha', single(0), 'feat', single([1 2]), 'ber', 0, 'run', 1);
old = detector_id(trained_at, ood, F0);
PP = struct('pools', {{Q, []}}, 'classes', {classes}, 'maha_thr', -2, 'unk_win', 3, 'fuse', F0.FM, 'fuse_N', 1, ...
    'q_thr', 4, 'det_id', old, 'cfg_gain_db', [0 1], 'created', 'x');
save('data/policy_pools.mat', 'PP', '-v7.3');
CT = struct('pools', {{Q}}, 'runs', 1, 'det_id', old); save('data/clean_val_pools.mat', 'CT', '-v7.3');
CT.det_id = 'other'; save('data/clean_test_pools.mat', 'CT', '-v7.3');
evalc('rekey_pools({''data/policy_pools.mat'', ''data/clean_val_pools.mat'', ''data/clean_test_pools.mat''})');
new = detector_id(trained_at, ood, struct('FM', FM, 'N', N, 'q_thr', q_thr));
verifyEqual(tc, load('data/policy_pools.mat').PP.det_id, new);
verifyEqual(tc, load('data/clean_val_pools.mat').CT.det_id, new);
verifyEqual(tc, load('data/clean_test_pools.mat').CT.det_id, 'other');          % not of these pools: left
verifyNumElements(tc, dir('data/clean_val_pools_before_rekey_*.mat'), 1);
end

function test_rekey_unknown_agents(tc)
% After a fusion re-key, the leave-one-out agents of data/unknown_threat_agents.mat keep the
% old det_id until C2u retrains them on the re-keyed pools: edge_map stops on them with a
% message that names that file and C2u (not trained_dqn.mat and C2), and reads them once
% C2u has saved. The deploy smoke runs C2u after the re-key and before EDGE, in chain order.
d = fullfile(tc.TestData.tmp, 'rekey_unk'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
ood = struct('score', 'last', 'win', 3); classes = {'none', 'jamming'}; trained_at = 7;
save('data/trained_detector.mat', 'ood', 'classes', 'trained_at');
T = struct('retain', 0.95, 'maha', -2, 'maha_val', [-3; -1], 'win', 3, 'score', 'last'); save('data/ood_thresholds.mat', 'T');
F0 = struct('FM', struct('mu', zeros(1, 11)), 'N', 1, 'q_thr', 4);
old = detector_id(trained_at, ood, F0);
Q = struct('probs', single([0.9 0.1]), 'maha', single(0), 'feat', single([1 2]), 'ber', 0, 'run', 1);
PP = struct('pools', {{Q, []}}, 'classes', {classes}, 'maha_thr', -2, 'unk_win', 3, 'fuse', F0.FM, 'fuse_N', 1, ...
    'q_thr', 4, 'det_id', old, 'created', 'x');
save('data/policy_pools.mat', 'PP', '-v7.3');
agents_loo = {1}; threats = {'jamming'}; det_id = old; H = struct('T', 1); seed = 1; %#ok<NASGU>
save('data/unknown_threat_agents.mat', 'agents_loo', 'threats', 'det_id', 'H', 'seed', '-v7.3');   % C2u before the swap
FM = struct('mu', zeros(1, 13)); N = 12; q_thr = 4.5; save('data/fusion.mat', 'FM', 'N', 'q_thr');   % the deployed fusion
evalc('rekey_pools({''data/policy_pools.mat''})');
PP = load('data/policy_pools.mat').PP;
new = detector_id(trained_at, ood, struct('FM', FM, 'N', N, 'q_thr', q_thr));
assertEqual(tc, PP.det_id, new);
% C2 on the re-keyed pools: its agent carries their det_id, so edge_map's agent check holds
verifyNotEmpty(tc, strfind(fileread(which('train_dqn')), 'det_id = PP.det_id;'));
check_det_id(PP, struct('det_id', PP.det_id), 'edge_map');
% edge_map's own read of the agents, C2u not rerun (the smoke's dep_EDGE)
[U, ex] = edge_unknown_block(d, PP);
verifyEqual(tc, ex.identifier, 'check_det_id:mismatch');
verifySubstring(tc, ex.message, 'data/unknown_threat_agents.mat');
verifySubstring(tc, ex.message, 'rerun C2u');
verifyEmpty(tc, strfind(ex.message, 'trained_dqn'));
verifyEqual(tc, U.det_id, old);
% C2u's own save on the re-keyed pools, then the read holds
src = fileread(which('experiment_unknown_threat'));
e = 'save(''data/unknown_threat_agents.mat'', ''agents_loo'', ''threats'', ''det_id'', ''H'', ''seed'', ''-v7.3'');';
k1 = strfind(src, 'det_id = PP.det_id;'); k2 = strfind(src, e);
assertTrue(tc, isscalar(k1) && isscalar(k2) && k1 < k2);
f = fullfile(d, 'c2u_save_block.m');
fid = fopen(f, 'w'); fwrite(fid, src(k1:k2 + numel(e) - 1)); fclose(fid);
run(f);
[U, ex] = edge_unknown_block(d, PP);
verifyEqual(tc, ex.identifier, 'test:none');
verifyEqual(tc, U.det_id, new);
% a check on anything but the agent Q of data/trained_dqn.mat names the file it reads
m = tc.TestData.tree;
m = m(~contains({m.folder}, [filesep 'legacy']));
for i = 1:numel(m)
    v = regexp(m(i).text, 'check_det_id\(PP, (\w+), ''\w+''\)', 'tokens');
    v = [v{:}];
    verifyTrue(tc, isempty(v) || all(strcmp(v, 'Q')), m(i).name);
end
% the deploy smoke: after the re-key, every stage that reads the fusion or the pools, in chain order
f = fullfile(tc.TestData.root, 'docs', 'd91_smoke_deploy.m.txt');
assertTrue(tc, isfile(f), f);
dep = regexp(fileread(f), 'dep = \{([^}]*)\}', 'tokens', 'once');
assertNotEmpty(tc, dep);
dep = regexp(dep{1}, '''(\w+)''', 'tokens'); dep = [dep{:}];
[ok, at] = ismember({'C1d', 'C2', 'C2e', 'C2g', 'C2u', 'EDGE', 'LAT'}, dep);
k = find(strcmp(dep, 'REKEY'));
verifyTrue(tc, isscalar(k) && all(ok) && all(at > k) && all(diff(at) > 0), strjoin(dep, ' '));
end

function [U, ex] = edge_unknown_block(d, PP) %#ok<INUSD>
% Runs edge_map.m's read of data/unknown_threat_agents.mat in folder d on the pools PP; ex is
% the error it stops with (test:none when it ends).
src = src_of('edge_map');
k1 = strfind(src, 'U = [];'); k2 = strfind(src, 'if ~isempty(U) || ~startsWith(dep, ''dqn'')');
assert(isscalar(k1) && isscalar(k2) && k1 < k2, 'test:block', 'edge_map''s read of the agents not found');
f = fullfile(d, 'em_unknown_block.m');
fid = fopen(f, 'w'); fwrite(fid, src(k1:k2 - 1)); fclose(fid);
U = []; ex = MException('test:none', 'no error');
try
    run(f);
catch ex
end
end

function test_result_status(tc)
% A latency, an evaluation or an edge map of another detector or deployed policy, or older
% than its inputs, is STALE; the policy stamp follows the deployed policy, its
% monitors and weights; the KPIs read the deployed chain's latency, PENDING without one.
d = fullfile(tc.TestData.tmp, 'status'); mkdir(fullfile(d, 'data')); mkdir(fullfile(d, 'results'));
c0 = cd(d); back = onCleanup(@() cd(c0));
ood = struct('score', 'last', 'win', 3); classes = {'none'}; trained_at = 7; %#ok<NASGU>
save('data/trained_detector.mat', 'ood', 'classes', 'trained_at');
T = struct('retain', 0.95, 'maha', -2, 'maha_val', [-3; -1], 'win', 3, 'score', 'last'); save('data/ood_thresholds.mat', 'T');
FM = struct('mu', zeros(1, 3)); N = 4; q_thr = 4; save('data/fusion.mat', 'FM', 'N', 'q_thr');
id = detector_id(trained_at, ood, fusion_model());
agent = struct('dense', struct('W', {{1, 2}}, 'b', {{0, 0}})); confirm = [4 5]; alarm_mode = 'class_drop'; drop_db = 5;
deployed = 'dqn_esc'; rule_sel = struct('alarm_mode', 'class_drop', 'confirm', [5 5], 'drop_db', 6); det_id = id;
maha_thr = T.maha;
save('data/trained_dqn.mat', 'agent', 'confirm', 'alarm_mode', 'drop_db', 'deployed', 'rule_sel', 'det_id', 'maha_thr');
Q = load('data/trained_dqn.mat'); st = policy_stamp(Q);
Q2 = Q; Q2.deployed = 'rule_sel'; Q3 = Q; Q3.rule_sel.drop_db = 7; Q4 = Q; Q4.agent.dense.W{1} = 3; Q5 = Q; Q5.maha_thr = -3;
verifyEqual(tc, numel(unique({st, policy_stamp(Q2), policy_stamp(Q3), policy_stamp(Q4), policy_stamp(Q5)})), 5);
pause(1.1);
LAT = struct('det_id', id, 'policy_stamp', st); save('results/latency.mat', 'LAT');
KP = struct('policy_stamp', st); save('results/policy_evaluation.mat', 'KP');
pause(1.1);
EM = struct('det_id', id, 'policy_stamp', 'zzz'); save('results/edge_map.mat', 'EM');
S = result_status();
verifyFalse(tc, status_of(S, 'results/latency.mat').stale);
verifyFalse(tc, status_of(S, 'results/policy_evaluation.mat').stale);
verifyTrue(tc, status_of(S, 'results/edge_map.mat').stale);
LAT.det_id = 'other'; save('results/latency.mat', 'LAT');
verifyTrue(tc, status_of(result_status(), 'results/latency.mat').stale);
LAT = rmfield(LAT, 'det_id'); save('results/latency.mat', 'LAT');
verifyTrue(tc, status_of(result_status(), 'results/latency.mat').stale);
verifyFalse(tc, status_of(result_status(), 'results/phy_validation.txt').present);
src = src_of('measure_all_kpis');
verifyNotEmpty(tc, strfind(src, 'st7 = ''PENDING'''));
verifyNotEmpty(tc, strfind(src, 'Lt.total_dep_median_ms < 10 && Lt.total_dep_p95_ms < 20'));
src = fileread(which('measure_latency'));
verifyNotEmpty(tc, strfind(src, '[kindP, agP, optP] = policy_setup(dep, Q, sel, [], [], [], na);'));
end

function test_result_status_det_id_error(tc)
% A detector identity that cannot be computed (a fusion.mat without N) leaves no file that
% carries one unchecked: the latency and the edge map count as STALE with that reason, the
% policy evaluation (no detector identity) is judged as before.
d = fullfile(tc.TestData.tmp, 'status_det'); mkdir(fullfile(d, 'data')); mkdir(fullfile(d, 'results'));
c0 = cd(d); back = onCleanup(@() cd(c0));
ood = struct('score', 'last', 'win', 3); classes = {'none'}; trained_at = 7; %#ok<NASGU>
save('data/trained_detector.mat', 'ood', 'classes', 'trained_at');
T = struct('retain', 0.95, 'maha', -2, 'maha_val', [-3; -1], 'win', 3, 'score', 'last'); save('data/ood_thresholds.mat', 'T');
FM = struct('mu', zeros(1, 3)); N = 4; q_thr = 4; save('data/fusion.mat', 'FM', 'N', 'q_thr');
id = detector_id(trained_at, ood, fusion_model());
agent = struct('dense', struct('W', {{1, 2}}, 'b', {{0, 0}})); confirm = [4 5]; alarm_mode = 'class_drop'; drop_db = 5;
deployed = 'dqn_esc'; rule_sel = struct('alarm_mode', 'class_drop', 'confirm', [5 5], 'drop_db', 6); det_id = id;
maha_thr = T.maha;
save('data/trained_dqn.mat', 'agent', 'confirm', 'alarm_mode', 'drop_db', 'deployed', 'rule_sel', 'det_id', 'maha_thr');
st = policy_stamp(load('data/trained_dqn.mat'));
pause(1.1);
LAT = struct('det_id', id, 'policy_stamp', st); save('results/latency.mat', 'LAT');
KP = struct('policy_stamp', st); save('results/policy_evaluation.mat', 'KP');
pause(1.1);
EM = struct('det_id', id, 'policy_stamp', st); save('results/edge_map.mat', 'EM');
S = result_status();
for f = {'results/latency.mat', 'results/policy_evaluation.mat', 'results/edge_map.mat'}
    verifyFalse(tc, status_of(S, f{1}).stale, f{1});
end
save('data/fusion.mat', 'FM', 'q_thr');                               % no N: fusion_model.m errors
verifyError(tc, @() detector_id(trained_at, ood, fusion_model()), 'MATLAB:nonExistentField');
S = result_status();
for f = {'results/latency.mat', 'results/edge_map.mat'}
    e = status_of(S, f{1});
    verifyTrue(tc, e.stale, f{1});
    verifySubstring(tc, e.why, 'detector identity not computable', f{1});
end
verifyFalse(tc, status_of(S, 'results/policy_evaluation.mat').stale);
end

function e = status_of(S, f)
% The entry of result_status.m for file f.
e = S(strcmp({S.file}, f));
end

function test_clean_ref_rebuild(tc)
% The decision layer's clean reference comes from the clean validation pools alone: the
% frame mean of every field over all their flights, a flight-bootstrap interval around it,
% and the table it replaced kept beside it. 'check' writes nothing. 'write' backs up the
% pools, changes only clean_ref, PP.clean and PP.clean_fer, keeps the pools older than the
% files built from them, and clean_ber_ref reads the new table at once. A second write
% changes nothing. The verdict follows the pre-registered range. Test, check or other-block
% pools and another detector are refused, the pools unchanged.
d = fullfile(tc.TestData.tmp, 'cleanref'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
[PP, clean_ref, CT, ex] = cleanref_fixture();
save('data/policy_pools.mat', 'PP', 'clean_ref', '-v7.3');
save('data/clean_val_pools.mat', 'CT', '-v7.3');
CK = struct('det_id', 'a'); save('data/check_pools.mat', 'CK', '-v7.3');
fp = @(f) fullfile(pwd, f);
getmt = @(f) double(java.io.File(fp(f)).lastModified());
t0 = getmt('data/clean_val_pools.mat');
java.io.File(fp('data/policy_pools.mat')).setLastModified(t0 - 3600e3);     % C1p, then C1c an hour later
java.io.File(fp('data/clean_val_pools.mat')).setLastModified(t0 - 60e3);
java.io.File(fp('data/check_pools.mat')).setLastModified(t0 - 60e3);
t_pp = getmt('data/policy_pools.mat'); by = dir('data/policy_pools.mat').bytes;
opt = struct('expect', struct('ebno', 9, 'range', [1e-3 1e-1]), 'B', 500);
K = {'ber', 'fer', 'ber_est', 'plr', 'plr_fec'};
% check: the table and its intervals, nothing written
[~, R] = evalc('clean_ref_rebuild(''check'', opt)');
for k = K
    verifyEqual(tc, R.ref.(k{1}), ex.(k{1}), 'RelTol', 1e-12, k{1});
    c = R.ref.ci.(k{1});
    verifyTrue(tc, all(c(1, :) <= R.ref.(k{1}) & R.ref.(k{1}) <= c(2, :)), k{1});
end
verifyEqual(tc, R.ref.n_flights, 300 * ones(1, 4));
verifyGreaterThan(tc, R.ref.ci.ber(2, 4), 1.5 * R.ref.ci.ber(1, 4));       % the heavy flights spread the interval
verifyTrue(tc, all(isfinite(R.ref.jackknife.ber)));
verifyEqual(tc, R.verdict, 'confirmed');                                    % 1e-5 replaced, the interval far above it
verifyEqual(tc, R.train, clean_ref);
verifyFalse(tc, R.wrote);
verifyEqual(tc, [getmt('data/policy_pools.mat'), dir('data/policy_pools.mat').bytes], [t_pp, by]);
verifyEmpty(tc, dir('data/policy_pools_before_cleanref_*.mat'));
% the replaced value inside the new interval: contradicted
mkdir('alt'); C2 = clean_ref; C2.ber(4) = ex.ber(4); S = struct('PP', PP, 'clean_ref', C2);
save('alt/policy_pools.mat', '-struct', 'S', '-v7.3');
o2 = opt; o2.pp = 'alt/policy_pools.mat';
[~, R2] = evalc('clean_ref_rebuild(''check'', o2)');
verifyEqual(tc, R2.verdict, 'contradicted');
% outside the pre-registered range: stop, nothing written
o3 = opt; o3.expect.range = [1e-6 1e-5];
verifyError(tc, @() cleanref_quiet(@() clean_ref_rebuild('write', o3)), 'clean_ref_rebuild:verdict');
verifyEqual(tc, [getmt('data/policy_pools.mat'), dir('data/policy_pools.mat').bytes], [t_pp, by]);
verifyEmpty(tc, dir('data/policy_pools_before_cleanref_*.mat'));
% refused sources and another detector, the pools unchanged
bad = {setfield(CT, 'set', 'test'), setfield(CT, 'runs', 1500 + (1:300))}; %#ok<SFLD>
for i = 1:numel(bad)
    S = struct('CT', bad{i}); save('data/clean_val_pools.mat', '-struct', 'S', '-v7.3');
    verifyError(tc, @() clean_ref_rebuild('check', opt), 'clean_ref_rebuild:source');
end
save('data/clean_val_pools.mat', 'CK', '-v7.3');
verifyError(tc, @() clean_ref_rebuild('check', opt), 'clean_ref_rebuild:source');
save('data/clean_test_pools.mat', 'CT', '-v7.3');
o4 = opt; o4.val = 'data/clean_test_pools.mat';
verifyError(tc, @() clean_ref_rebuild('check', o4), 'clean_ref_rebuild:source');
S = struct('CT', setfield(CT, 'det_id', 'b')); save('data/clean_val_pools.mat', '-struct', 'S', '-v7.3'); %#ok<SFLD>
verifyError(tc, @() cleanref_quiet(@() clean_ref_rebuild('write', opt)), 'check_det_id:mismatch');
verifyEqual(tc, [getmt('data/policy_pools.mat'), dir('data/policy_pools.mat').bytes], [t_pp, by]);
save('data/clean_val_pools.mat', 'CT', '-v7.3');
java.io.File(fp('data/clean_val_pools.mat')).setLastModified(t0 - 60e3);
java.io.File(fp('data/clean_test_pools.mat')).setLastModified(t0 - 60e3);
% write
[~, R] = evalc('clean_ref_rebuild(''write'', opt)');
verifyTrue(tc, R.wrote);
b = dir('data/policy_pools_before_cleanref_*.mat');
verifyNumElements(tc, b, 1);
B0 = load(fullfile('data', b(1).name));
verifyEqual(tc, B0.PP, PP); verifyEqual(tc, B0.clean_ref, clean_ref);
L = load('data/policy_pools.mat');
verifyEqual(tc, sort(fieldnames(L.PP)), sort(fieldnames(PP)));             % no new field (rekey_pools.m KNOWN)
verifyEqual(tc, rmfield(L.PP, {'clean', 'clean_fer'}), rmfield(PP, {'clean', 'clean_fer'}));
verifyEqual(tc, L.PP.clean, ex.ber, 'RelTol', 1e-12);
verifyEqual(tc, L.PP.clean_fer, ex.fer, 'RelTol', 1e-12);
for k = K, verifyEqual(tc, L.clean_ref.(k{1}), ex.(k{1}), 'RelTol', 1e-12, k{1}); end
verifyEqual(tc, L.clean_ref.ebno, clean_ref.ebno);
verifyEqual(tc, L.clean_ref.train, clean_ref);
verifyEqual(tc, L.clean_ref.source.set, 'val');
verifyFalse(tc, isfile('data/policy_pools.tmp.mat'));
t1 = getmt('data/policy_pools.mat');
verifyEqual(tc, t1, t_pp + 2000, 'AbsTol', 1000);                            % still older than the C1c files
verifyLessThan(tc, t1, getmt('data/check_pools.mat'));
verifyLessThan(tc, t1, getmt('data/clean_val_pools.mat'));
verifyEqual(tc, clean_ber_ref(9, 'ber_est'), ex.ber_est(4), 'RelTol', 1e-9);   % the monitor reads it at once
verifyEqual(tc, clean_ber_ref(9, 'plr_fec'), ex.plr_fec(4), 'RelTol', 1e-9);
verifyTrue(tc, isfile('results/clean_ref.txt'));
% a second write: already from these pools
[~, R] = evalc('clean_ref_rebuild(''write'', opt)');
verifyFalse(tc, R.wrote); verifyTrue(tc, R.already);
verifyNumElements(tc, dir('data/policy_pools_before_cleanref_*.mat'), 1);
verifyEqual(tc, getmt('data/policy_pools.mat'), t1);
% the chain's mode on fresh pools: written without a verdict and without a backup
S = struct('PP', PP, 'clean_ref', clean_ref); save('data/policy_pools.mat', '-struct', 'S', '-v7.3');
java.io.File(fp('data/policy_pools.mat')).setLastModified(t0 - 3600e3);
[~, R] = evalc('clean_ref_rebuild(''chain'', struct(''expect'', struct(''ebno'', 9, ''range'', [1e-6 1e-5])))');
verifyTrue(tc, R.wrote); verifyEqual(tc, R.verdict, 'n/a');
verifyEqual(tc, load('data/policy_pools.mat').PP.clean, ex.ber, 'RelTol', 1e-12);
verifyNumElements(tc, dir('data/policy_pools_before_cleanref_*.mat'), 1);
end

function test_clean_ref_in_c1c(tc)
% C1c ends with the clean reference from its validation pools, so C1d and every later
% reader see it: run_stage.m and main.m alike.
rs = fileread(which('run_stage'));
i0 = strfind(rs, 'elseif strcmp(name, ''build_clean_test_pools'')');
i1 = strfind(rs, 'elseif strcmp(name, ''select_fusion'')');
verifyNumElements(tc, i0, 1); verifyNumElements(tc, i1, 1);
seg = rs(i0:i1);
verifyNotEmpty(tc, regexp(seg, 'run\(''build_check_pools''\);\r?\n\s*clean_ref_rebuild\(''chain''\);', 'once'));
verifyNumElements(tc, strfind(rs, 'clean_ref_rebuild('), 1);
m = fileread(which('main'));
verifyNotEmpty(tc, regexp(m, 'build_check_pools;\r?\n\s*clean_ref_rebuild\(''chain''\);', 'once'));
end

function cleanref_quiet(f)
% Runs f with its printed output dropped.
evalc('f()');
end

function [PP, clean_ref, CT, ex] = cleanref_fixture()
% Clean validation pools of 300 flights x 2 frames at four Eb/N0, six heavy flights at
% 9 dB (two in each geometry family), the frame means they hold (ex) and the pools'
% 8-flight table they replace.
E = [0 3 6 9]; A = {'no_action', 'fec_interleave'};
nF = numel(link_features('names')); jl = feature_index('log_ber');
runs = 400 + (1:300); base = [5e-2 2e-2 5e-3 1e-5];
CT = struct('pools', {cell(1, 4, 2)}, 'runs', runs, 'ebno', E, 'actions', {A}, 'n_geom', 300, 'set', 'val', ...
    'det_id', 'a', 'model_tag', 'm', 'created', '24-Oct-2026 06:17:52');
for s = 1:4
    r = repelem(runs(:), 2);
    b = base(s) * (1 + 0.5 * mod(r, 3));
    if s == 4, b(ismember(r, [410 455 520 590 630 699])) = 0.2; end
    for a = 1:2
        f = zeros(numel(r), nF, 'single'); f(:, jl) = single(log10(1.5 * b));
        crc = double(b > 1e-3);
        if a == 2, crc(2:2:end) = NaN; crc(1:2:end) = double(b(1:2:end) > 0.1); end
        CT.pools{1, s, a} = struct('ber', b, 'fer', min(1, 20 * b), 'crc', crc, 'feat', f, 'run', r);
    end
end
ex = struct();
for s = 1:4
    Q = CT.pools{1, s, 1}; Qf = CT.pools{1, s, 2};
    ex.ber(s) = mean(Q.ber); ex.fer(s) = mean(Q.fer); ex.ber_est(s) = mean(10.^double(Q.feat(:, jl)));
    ex.plr(s) = mean(Q.crc, 'omitnan'); ex.plr_fec(s) = mean(Qf.crc, 'omitnan');
end
clean_ref = struct('ebno', E, 'ber', base, 'fer', min(1, 20 * base), 'ber_est', 1.5 * base, ...
    'plr', double(base > 1e-3), 'plr_fec', zeros(1, 4));
PP = struct('pools', {{[]}}, 'ebno', E, 'actions', {A}, 'clean', base, 'clean_fer', min(1, 20 * base), ...
    'det_id', 'a', 'model_tag', 'm', 'F_SUB', 2, 'created', 'x');
end

function test_overhead_monitor_drop(tc)
% The pass over the GCS is a ramp: the monitor reads a drop as its 10-cycle
% reference minus its 3-cycle median, the same as monitor_window_drop.m; a step reads in
% full, a ramp of s dB per cycle 4.5 s; the verdict commits the path_loss level only where
% the read drop reaches the threshold, else reads the no-response PROT.
A = policy_actions();
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'alarm_mode', 'class_drop', 'drop_db', 100, ...
    'cfg_gain_db', zeros(1, numel(A)));
o = struct('probs', double(strcmp(cls, 'none')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
o.feat(feature_index('log_ber')) = -6;
for e = {[10 * ones(1, 12), 4 * ones(1, 10)], [10 * ones(1, 12), 10 - 0.2 * (1:60)], [10 * ones(1, 12), 10 - 3 * sin(linspace(0, pi, 40))]}
    m = policy_monitor('init', 1, numel(A)); mx = 0;
    for t = 1:numel(e{1})
        x = o; x.feat(feature_index('sinr')) = e{1}(t) - 10*log10(2);
        [m, M] = policy_monitor('update', m, x, PP, 1); m = policy_monitor('change', m, false);
        mx = max(mx, M.drop);
    end
    verifyEqual(tc, monitor_window_drop(e{1}), mx, 'AbsTol', 1e-9);
end
verifyEqual(tc, monitor_window_drop([10 * ones(1, 12), 4 * ones(1, 10)]), 6, 'AbsTol', 1e-9);
verifyEqual(tc, monitor_window_drop(10 - 0.2 * (0:59)), 0.9, 'AbsTol', 1e-9);
verifyEqual(tc, monitor_window_drop([10 * ones(1, 12), 4, 4, 10 * ones(1, 10)]), 6, 'AbsTol', 1e-9);   % a 2-cycle dip reads
verifyEqual(tc, monitor_window_drop([10 * ones(1, 12), 4, 10 * ones(1, 10)]), 0, 'AbsTol', 1e-9);      % a 1-cycle dip does not
lvs = [6 10 14]; com = [1 1 -1]; nr = [1 0 -1];
verifyEqual(tc, overhead_verdict([5 9], [true true], lvs, com, nr), 1);           % both read, both committed
verifyEqual(tc, overhead_verdict([5 13], [true true], lvs, com, nr), 0);          % the lost bound not committed
verifyEqual(tc, overhead_verdict([11 15], [true true], lvs, com, nr), -1);        % the tracked bound not
verifyEqual(tc, overhead_verdict([5 9], [false true], lvs, com, nr), 1);          % unread: no-response PROT 1 at 6 dB
verifyEqual(tc, overhead_verdict([7 9], [false true], lvs, com, nr), 0);          % unread at 10 dB: UNDETERMINED
verifyEqual(tc, overhead_verdict([11 15], [false false], lvs, com, nr), 0);       % unread: never NOT COMMITTED
[v, lt, ll] = overhead_verdict([5 20], [true true], lvs, com, nr);
verifyEqual(tc, [v lt], [0 6]); verifyTrue(tc, isnan(ll));                         % beyond the top level
p = base_params();
[A0, rel, dd] = overhead_drop_db(120, 0.56, p.gcs_h_m, p.uav_null_db);
verifyEqual(tc, A0, max(0, -min(rel)), 'AbsTol', 1e-12); verifyEqual(tc, rel(end), 0, 'AbsTol', 1e-9);
[Ab, relb] = overhead_drop_db(120, 0.56, p.gcs_h_m, p.uav_null_db, 30);
verifyEqual(tc, size(relb, 1), 72); verifyEqual(tc, Ab, max(0, -min(min(relb, [], 1))), 'AbsTol', 1e-12);
verifyEqual(tc, numel(dd), size(rel, 2));
end

function test_kpi6_union_and_intervals(tc)
% KPI 6 counts the clean flights of the second test split beside the test split's and the
% clean pools', with the threshold's source and a warning on a fallback; KPI 4 lists
% the threats outside the envelope and gives per-threat intervals, KPI 7 the speed spread
% with its bootstrap interval.
src = fileread(which('evaluate_policies'));
verifyNotEmpty(tc, strfind(src, 'sets(end+1) = struct(''name'', ''clean2'''));
verifyNotEmpty(tc, strfind(src, 'RU{pk} = cat_struct(RU{pk}, RES{iC2, pk})'));
verifyNotEmpty(tc, strfind(src, 'warning(''evaluate_policies:kpi1'''));
verifyNotEmpty(tc, strfind(src, 'warning(''evaluate_policies:cleanpools'''));
verifyNotEmpty(tc, strfind(src_of('measure_all_kpis'), 'threats with no level inside the envelope'));
x = [ones(1, 50), zeros(1, 50)]; bin = [ones(1, 50), 2 * ones(1, 50)]; cl = 1:100;
S = spread_boot(x, bin, cl, 2, 500, 1);
verifyEqual(tc, S(1), 1); verifyLessThanOrEqual(tc, S(2), 1); verifyEqual(tc, S(3), 1);
rs = RandStream('mt19937ar', 'Seed', 3);
x = double(rand(rs, 1, 400) < 0.8); bin = repmat(1:4, 1, 100); cl = repelem(1:100, 4);
S = spread_boot(x, bin, cl, 4, 1000, 2);
r = arrayfun(@(b) mean(x(bin == b)), 1:4);
verifyEqual(tc, S(1), max(r) - min(r), 'AbsTol', 1e-12); verifyLessThanOrEqual(tc, S(2), S(3));
verifyTrue(tc, all(S >= 0 & S <= 1));
verifyEqual(tc, spread_boot(x, zeros(size(x)), cl, 4, 100, 1), [NaN NaN NaN]);
end

function test_main_stage_list(tc)
% main.m runs every stage of run_stage.m, the edge map and the other script stages
% in a workspace of their own.
src = fileread(which('run_stage'));
t = regexp(src, '''(\w+)'', ''(\w+)''', 'tokens');
names = cellfun(@(c) c{2}, t, 'UniformOutput', false);
names = setdiff(names, {'build_fresh_test'});            % run_dataset_sweep, extract_spectrograms, prepare_data
m = fileread(which('main'));
for n = names
    verifyTrue(tc, contains(m, n{1}), n{1});
end
verifyNotEmpty(tc, strfind(m, 'run_own(''edge_map'')'));
verifyNotEmpty(tc, strfind(m, 'run_own(scr{1}, true)'));
end

function test_hover_label(tc)
% The hover rows are labelled with the attitude they fly: the tilt and wobble of
% hover_attitude.m, not calm air.
src = src_of('edge_map');
verifyEmpty(tc, strfind(src, 'calm air'));
verifyNotEmpty(tc, strfind(src, 'p0.wobble_roll_deg, p0.wobble_pitch_deg, p0.wobble_amp_deg, p0.wobble_freq_hz'));
p = base_params();
verifyNotEmpty(tc, p.wobble_roll_deg); verifyNotEmpty(tc, p.wobble_freq_hz);
end

function test_episode_cycle_link(tc)
% The live decision cycle tells the monitor the configuration its frame was received with
% (the console draws each frame under the configuration in use), so the known gain comes
% out there too.
src = fileread(which('episode_cycle'));
verifyNotEmpty(tc, strfind(src, 'obs.cfg_link = prev;'));
verifyNotEmpty(tc, strfind(src_of('demo_gui'), '''cfg_gain_db'', config_gain_db(env.action_names, p0)'));
end

function test_params_id(tc)
% The link model's identity is fixed by the parameters' content: the same struct gives the
% same identity, any changed field another one.
p = struct('a', 1, 'b', [1 2 3], 'c', 'x');
verifyEqual(tc, params_id(p), params_id(p));
q = p; q.b(2) = 2.5;
verifyNotEqual(tc, params_id(p), params_id(q));
verifyEqual(tc, numel(params_id(p)), 32);
end

%% ---------- airframe shadowing on flights that hide an antenna ----------
function test_shadow_pool_layout(tc)
% The pools' layout (pool_layout.m): every (cell, Eb/N0) keeps its count per split (train 8,
% validation 6, test 12, second test 60, the combined threats' own 24; the edge speeds 24 at
% hover away from the nominal level and 36 at it); airframe shadowing flies flights of its
% own in every split, the levels flown at the same rolls sharing them (shadow_groups.m), a
% combination beside the single threat at its level and its own in the second test, at the
% edge speeds the 161 km/h flights of the nominal level only (no hover); the clean link
% keeps its own flights and flies the shadowing ones as their reference only.
p = base_params(); C = decision_config();
NGEO = [8 6 12 36 60]; NCOMB = [0 0 0 0 24]; NHOVER = 24; iSpd = 4;
th = {}; sev = [];
for t = {'none', 'jamming', 'airframe_shadowing'}
    v = 1:numel(C.sev_names); if strcmp(t{1}, 'none'), v = C.nominal; end
    th = [th, repmat(t, 1, numel(v))]; sev = [sev, v]; %#ok<AGROW>
end
for t = {'jamming+path_loss', 'jamming+airframe_shadowing', 'tone_jamming+spoofing+airframe_shadowing'}
    th = [th, repmat(t, 1, numel(C.combo_sev))]; sev = [sev, C.combo_sev]; %#ok<AGROW>
end
lv = nan(1, numel(th));
for c = find(contains(th, 'airframe_shadowing')), lv(c) = threat_params(p, th{c}, sev(c), C).shadow_db; end
[grp, band, glv] = shadow_groups(lv, p);
ish = find(strcmp(th, 'airframe_shadowing'));
verifyEqual(tc, grp(ish), [1 2 3 3 4]);                                % 8 | 12 | 15.5 and 20 | 25 dB
verifyEqual(tc, band, [16.1 33.0; 16.1 49.0; 16.1 57.9; 32.0 57.9], 'AbsTol', 0.05);
verifyEqual(tc, glv, [8 12 15.5 25]);
verifyEqual(tc, grp(~contains(th, 'airframe_shadowing')), zeros(1, sum(~contains(th, 'airframe_shadowing'))));
kind = 1 + contains(th, '+'); kind(strcmp(th, 'none')) = 0;
[geo, ref, nG, parts] = pool_layout(kind, grp, sev, C.nominal, NGEO, NCOMB, NHOVER, iSpd);
verifyEqual(tc, nG, [40 30 60 48 372]);
n = @(c) cellfun(@numel, geo{c});
verifyEqual(tc, n(1), [8 6 12 36 84]);                                  % the clean link's own
ij = find(strcmp(th, 'jamming'));
verifyEqual(tc, n(ij(1)), [8 6 12 24 60]);
verifyEqual(tc, n(ij(C.nominal)), [8 6 12 36 60]);
verifyEqual(tc, geo{ij(1)}{4}, 1:24);                                   % hover
for c = ish
    verifyEqual(tc, n(c), [8 6 12 12 * (sev(c) == C.nominal) 60]);      % no hover
    verifyTrue(tc, all(cellfun(@(g, r) all(ismember(g, r)), geo{c}, ref)));
end
verifyEqual(tc, geo{ish(C.nominal)}{4}, 36 + (1:12));                  % after the 24 hover and 12 at 161 km/h
verifyEqual(tc, geo{ish(3)}([1 2 3 5]), geo{ish(4)}([1 2 3 5]));      % 15.5 and 20 dB: the same rolls, the same flights
verifyEmpty(tc, intersect(geo{ish(1)}{3}, geo{ish(2)}{3}));
for c = find(strcmp(th, 'jamming+path_loss')), verifyEqual(tc, n(c), [8 6 12 0 24]); verifyEqual(tc, geo{c}{5}, 61:84); end
for c = find(contains(th, '+') & contains(th, 'airframe_shadowing'))
    verifyEqual(tc, n(c), [8 6 12 0 24]);
    for sp = 1:3, verifyEqual(tc, geo{c}{sp}, geo{ish(sev(c))}{sp}); end   % beside the single at its level
    verifyEmpty(tc, intersect(geo{c}{5}, [geo{ish(sev(c))}{5}, 1:84]));  % its own in the second test
    verifyTrue(tc, all(ismember(geo{c}{5}, ref{5})));
end
for sp = 1:5
    verifyEmpty(tc, intersect(ref{sp}, geo{1}{sp}));                    % reference only
    verifyEqual(tc, sort([geo{1}{sp}, ref{sp}]), 1:nG(sp));             % the clean link flies every geometry
    verifyEqual(tc, sort([parts([parts.split] == sp).pos]), sort(ref{sp}));
end
verifyEqual(tc, sum(arrayfun(@(q) numel(q.pos), parts)), sum(nG - [8 6 12 36 84]));
% the reduced chain check's layout
[geo, ref, nG] = pool_layout(kind, grp, sev, C.nominal, [2 2 2 2 2], [0 0 0 0 2], 1, iSpd);
verifyEqual(tc, nG, [10 10 10 3 16]);
verifyEqual(tc, cellfun(@numel, geo{ish(C.nominal)}), [2 2 2 1 2]);
verifyEqual(tc, cellfun(@numel, ref), [8 8 8 1 12]);
end

function test_shadow_selection(tc)
% The shadowing cells' own flights (pool_geometries.m with a selection): every flight hides an
% antenna at its level in some frame of the run (hides_antenna.m: flight_draws.m d.hidden
% with the draws link_seed.m sets), the candidates are tried once each in order
% (shadow_pool_seed.m), the skipped ones hide none; a Latin hypercube keeps one flight per
% stratum over the speeds shadowing is flown at; the model hides an antenna on a kept flight
% and none on a skipped one; the detector blocks of B4 and B4s select the same way.
p = base_params(); p.active_threat = 'airframe_shadowing'; p.shadow_db = 25; p.cap_frames = 20;
bd = shadow_roll_band(25, p); verifyEqual(tc, bd(1), 32.0, 'AbsTol', 0.01);
vsh = [shadow_speed_floor(bd, p), p.speed_kmh_max]; s = numel(p.EbNo_dB); eb = p.EbNo_dB(s);
fd = @(v) v / 3.6 * p.carrier_freq / p.c_light;
w = arrayfun(@(k) abs(heading_rate(k, fd(vsh(1)), p)), 1:2000);       % the heading rates drawn there stay within the measured one
verifyLessThanOrEqual(tc, max(w), p.yaw_rate_max);
bk = bank_angle(p.yaw_rate_max, fd(vsh(1)), p);                        % its turn: the smallest bank whose equivalent roll is the band's lowest,
verifyEqual(tc, bk, bd(1) - p.shadow_el_deg, 'AbsTol', 1e-9);          % the GCS on the horizon
verifyEqual(tc, shadow_equiv_roll(0, 0, bk, 0, p.shadow_el_deg), bd(1), 'AbsTol', 1e-9);
verifyEqual(tc, vsh(1), 39.2, 'AbsTol', 0.1);
[B, E] = ndgrid(linspace(0.5 * bk, bk - 1e-6, 30), [0 1 3 8 20]);
verifyFalse(tc, any(shadow_equiv_roll(0, E(:), B(:), 0, p.shadow_el_deg) >= bd(1)));   % no smaller bank reaches the band
verifyEqual(tc, shadow_speed_floor([16.1 57.9], p), 3.6 * p.shadow_v_min);   % below 8 m/s none (shadow_hidden.m)
keep = @(sd, v, a, k, o, c) hides_antenna(sd, v, p, struct('ebno', eb, 'alt_m', a, 'k_sig_db', k, 'aoa1_deg', o, 'rho', c));
sel = struct('seed', @(j, v) shadow_pool_seed(4, s, 1, j, v), 'keep', keep, 'j0', 0, 'jmax', 99999);
[g, info] = pool_geometries(s, 1, 9:16, vsh, p, [], 1, sel);           % a train split's own, at 15 dB
verifyEqual(tc, sum(info.tries), info.j);
verifyEqual(tc, g.run, 100 + (9:16));
h = false(1, info.j); sd = zeros(1, info.j);
for j = 1:info.j
    [sd(j), v] = shadow_pool_seed(4, s, 1, j, vsh);
    h(j) = keep(sd(j), v, NaN, NaN, NaN, NaN);
end
verifyEqual(tc, sd(h), g.seed);                                        % kept: exactly the candidates that hide one
verifyEqual(tc, find(h), cumsum(info.tries));
verifyTrue(tc, all(g.speed >= vsh(1) & g.speed <= vsh(2)));
for i = 1:numel(g.seed)
    d = flight_draws(g.seed(i), g.speed(i) / 3.6 * p.carrier_freq / p.c_light, p, struct('ebno', eb));
    verifyTrue(tc, any(d.hidden > 0));
    e = shadow_equiv_roll(0, d.el_deg, d.bank, d.pitch, p.shadow_el_deg);
    verifyTrue(tc, e >= 32 - 1e-9 && e <= 57.9 + 1e-9);                 % 25 dB: equivalent rolls 32.0-57.9 deg
end
verifyLessThan(tc, numel(g.seed) / info.j, 0.5);
sel.j0 = info.j;                                                        % the next flights continue the candidates
[g2, info2] = pool_geometries(s, 1, 17:20, vsh, p, [], 1, sel);
verifyEmpty(tc, intersect(g2.seed, g.seed)); verifyGreaterThan(tc, info2.j, info.j);
% a Latin hypercube of 12 selected flights: one per stratum of every axis, the speed strata
% over the speeds at which the level can be flown at the flight's altitude (from its floor
% there, shadow_alt_floor.m, up), which at 15 dB Eb/N0 rises above the group's floor; where
% it does not (6 dB at 0 dB Eb/N0) the same design as without the floor
lhs = 7100000 + 100 * s + 10 * (4 + 1) + 3; n = 12; ha = p.alt_range_m;
sel = struct('seed', @(j, v) shadow_pool_seed(4, s, 14, j, v), 'keep', keep, 'j0', 0, 'jmax', 99999, ...
    'floor', @(a) shadow_alt_floor(a, eb, p));
[gl, il] = pool_geometries(s, 14, 12 + (1:12), vsh, p, lhs, 1, sel);
vf = max(vsh(1), shadow_alt_floor(gl.alt, eb, p));
verifyGreaterThan(tc, max(vf), vsh(1) + 10);
verifyEqual(tc, sort(floor(n * (gl.speed - vf) ./ (vsh(2) - vf))), 0:n-1);
verifyEqual(tc, sort(floor(n * (gl.alt - ha(1)) / diff(ha))), 0:n-1);
verifyEqual(tc, sort(floor(n * (gl.ksig - p.k_range_db(1)) / diff(p.k_range_db))), 0:n-1);
verifyEqual(tc, sort(floor(n * (gl.rho - p.corr_range(1)) / diff(p.corr_range))), 0:n-1);
verifyTrue(tc, all(arrayfun(@(i) keep(gl.seed(i), gl.speed(i), gl.alt(i), gl.ksig(i), gl.aoa1(i), gl.rho(i)), 1:n)));
verifyEqual(tc, pool_geometries(s, 14, 12 + (1:12), vsh, p, lhs, 1, sel), gl);   % reproducible
verifyEqual(tc, sum(il.tries), il.j);
se = sel; se.j0 = il.j;                                                % the check pools' count: the next candidates, unstratified
[ge, ie] = pool_geometries(s, 14, 12 + (1:12), vsh, p, [], 1, se);
verifyEqual(tc, sum(ie.tries), ie.j - il.j);
verifyTrue(tc, all(isnan(ge.alt)) && all(ge.speed >= vsh(1) & ge.speed <= vsh(2)));
sel.floor = @(a) Inf; sel.jmax = 50;                                    % no speed reaches it: no shadowing flight claimed
verifyError(tc, @() pool_geometries(s, 14, 12 + (1:12), vsh, p, lhs, 1, sel), ?MException);
q6 = p; q6.shadow_db = 6; v6 = [shadow_speed_floor(shadow_roll_band(6, q6), q6), q6.speed_kmh_max];
k6 = @(sd, v, a, k, o, c) hides_antenna(sd, v, q6, struct('ebno', q6.EbNo_dB(1), 'alt_m', a, 'k_sig_db', k, 'aoa1_deg', o, 'rho', c));
s6 = struct('seed', @(j, v) shadow_pool_seed(1, 1, 14, j, v), 'keep', k6, 'j0', 0, 'jmax', 99999);
g6 = pool_geometries(1, 14, 1:12, v6, q6, 7100103, 1, s6);
s6.floor = @(a) shadow_alt_floor(a, q6.EbNo_dB(1), q6);
verifyEqual(tc, pool_geometries(1, 14, 1:12, v6, q6, 7100103, 1, s6), g6);
for f = {'build_policy_pools', 'build_check_pools'}
    verifyNotEmpty(tc, strfind(fileread(which(f{1})), '''floor'', @(a) shadow_alt_floor(a, eb, ps)'), f{1});
end
src = fileread(which('build_policy_pools'));
verifyNotEmpty(tc, strfind(src, '[~, ie] = pool_geometries(s, b, 1:N_COUNT, vshd(gi, :), p0, [], 1, sel);'));
verifyNotEmpty(tc, strfind(src, 'SH.count(gi, :, s) = [sum(ie.tries), N_COUNT];'));
src = fileread(which('build_check_pools'));
verifyNotEmpty(tc, strfind(src, '[~, ie] = pool_geometries(s, BLOCK, gpos{k}, vshd(k, :), p0, [], FAM, se);'));
verifyNotEmpty(tc, strfind(src, 'SH.count(k, :, s) = [sum(ie.tries), N_GEO];'));
% the model: the shadowing is on the air on a kept flight, never on a skipped one
p.quiet_build = true; mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(p)');
set_link_snr(mdl, eb + 10*log10(p.bits_per_symbol) - 10*log10(p.sps), p);
j0 = find(~h, 1);
[s0, v0] = shadow_pool_seed(4, s, 1, j0, vsh);
on = zeros(1, 2);
for k = 1:2
    if k == 1, [sk, vk] = deal(g.seed(1), g.speed(1)); else, [sk, vk] = deal(s0, v0); end
    link_seed(mdl, sk, vk / 3.6 * p.carrier_freq / p.c_light, struct('ebno', eb));
    F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(19 * p.frame_duration)), p, 20);
    on(k) = sum(F.act(1:F.nf) > 0);
end
close_system(mdl, 0);
verifyGreaterThan(tc, on(1), 0); verifyEqual(tc, on(2), 0);
% B4 and B4s: the next candidate of their own range that hides an antenna
q = p; q.shadow_db = 8;
[sb, vb, jb, nb] = hiding_flight(q, 9, 4550000, 0, 49999);
verifyEqual(tc, sb, 4550000 + jb); verifyEqual(tc, nb, jb);
verifyTrue(tc, hides_antenna(sb, vb, q, struct('ebno', 9, 'alt_m', NaN, 'k_sig_db', NaN)));
vk = @(k) q.speed_kmh_min + rand(seed_stream(4550000 + k, 'speed')) * (q.speed_kmh_max - q.speed_kmh_min);
verifyFalse(tc, any(arrayfun(@(k) hides_antenna(4550000 + k, vk(k), q, struct('ebno', 9, 'alt_m', NaN, 'k_sig_db', NaN)), ...
    1:jb - 1)));
[sb2, ~, jb2] = hiding_flight(q, 9, 4550000, jb, 49999);
verifyGreaterThan(tc, jb2, jb); verifyNotEqual(tc, sb2, sb);
for f = {'eval_unseen_snr', 'eval_unseen_severity'}
    verifyNotEmpty(tc, strfind(fileread(which(f{1})), 'if strcmp(cfg.name, ''airframe_shadowing'')'), f{1});
end
end

function test_cell_geometries(tc)
% Every episode runs its cell on a geometry the cell flies (PP.cell_geo, link_env.m K.geo):
% a cell with flights of its own (airframe shadowing) is drawn on them only, with the clean
% link of the same flight before the onset and as its restoration reference; the clean
% link's statistics read its own flights only, never the shadowing reference.
[PP, ~] = toy_world(true);
PP.runs = {[101 102 103]};
for k = find(~cellfun(@isempty, PP.pools(:)))'
    [c, ~, ~] = ind2sub(size(PP.pools), k);
    Q = PP.pools{k}; rr = [101 102 103]; if c == 2, rr = [102 103]; end
    f = fieldnames(Q); X = Q;
    for i = 1:numel(f), X.(f{i}) = repmat(Q.(f{i}), numel(rr), 1); end
    X.run = reshape(repmat(rr, 20, 1), [], 1);
    PP.pools{k} = X;
end
PP.cell_geo = {{1}, {[2 3]}}; PP.ref_geo = {[2 3]};
K = link_env('tables', PP, 'flight');
verifyEqual(tc, K.geo, {1; [2 3]});
verifyTrue(tc, all(isfinite(K.q(2, :, :, 1, 2:3)), 'all'));             % the jammer's flights have their clean reference
verifyTrue(tc, all(isnan(K.q(2, :, :, 1, 1)), 'all'));
spec = struct('scn', repmat([1 2], 1, 20), 's', ones(1, 40), 'onset', 3 * ones(1, 40), 'follow', false(1, 40), ...
    'fdelay', 2 * ones(1, 40), 'unk', false(1, 40), 'T', 5);
E = link_env('reset', PP, K, spec, 1, RandStream('mt19937ar', 'Seed', 3));
verifyTrue(tc, all(E.r(1:2:end) == 1) && all(ismember(E.r(2:2:end), [2 3])));
verifyEqual(tc, numel(unique(E.r(2:2:end))), 2);
[c, s, r] = flight_triples([1 2], K.geo(1:2, 1), 1:2);
verifyEqual(tc, [c; s; r], [1 1 2 2 2 2; 1 2 1 2 1 2; 1 1 2 2 3 3]);
[c, s, r] = flight_triples([1 2], 1:3, 1:2);                           % one list for every cell: ndgrid's order
[c0, s0, r0] = ndgrid([1 2], 1:2, 1:3);
verifyEqual(tc, [c; s; r], [c0(:)'; s0(:)'; r0(:)']);
specs = policy_episodes([1 2], 2, K.geo(1:2, 1), 1, false, false, 4, 5, RandStream('mt19937ar', 'Seed', 4));
x = cell2mat(cellfun(@(q) [q.scn; q.r], specs, 'UniformOutput', false));
verifyTrue(tc, all(x(2, x(1, :) == 1) == 1) && all(ismember(x(2, x(1, :) == 2), [2 3])));
verifyEqual(tc, policy_episodes([1 2], 2, 1:3, 1, false, false, 4, 5, RandStream('mt19937ar', 'Seed', 4)), ...
    policy_episodes([1 2], 2, {1:3, 1:3}, 1, false, false, 4, 5, RandStream('mt19937ar', 'Seed', 4)));
% the clean link's own flights in its statistics: the pools' clean reference, the drop
% threshold, the edge map's FA and LINK, the check points
verifyNotEmpty(tc, strfind(fileread(which('build_policy_pools')), 'own = @(Q, sp) ismember(Q.run, runs{sp}(cells(ic).geo{sp}));'));
verifyNotEmpty(tc, strfind(fileread(which('build_check_pools')), 'own = @(Q) ismember(Q.run, runs(1:N_GEO));'));
verifyNotEmpty(tc, strfind(fileread(which('choose_drop_threshold')), 'RR = PP.cell_geo{icl}{TR};'));
src = src_of('edge_map');
verifyNotEmpty(tc, strfind(src, 'CF = take_rows(FT, FT.c == clean_cell & ismember(FT.sp, SPL) & ~FT.ref);'));
verifyNotEmpty(tc, strfind(src, 'CS = take_rows(FT, FT.c == clean_cell & FT.sp == SPEED & ~FT.ref);'));
verifyNotEmpty(tc, strfind(src, 'Fc = take_rows(KF, KF.c == k0 & KF.s == s & ~KF.ref);'));
for f = {'evaluate_policies', 'experiment_combo_generalization', 'experiment_unknown_threat', 'train_dqn'}
    verifyEmpty(tc, regexp(fileread(which(f{1})), '1:K\.nR\(|1:nG,|K\.nR\(TEST\), REPS', 'once'), f{1});
end
% the statement beside every shadowing reading
SH = struct('band', [16.1 57.9], 'level', 15.5, 'cell_levels', {{[15.5 20]}}, 'cell_group', [0 1 1], 'v_kmh', [28.8 161], ...
    'speed_range', [0 161], 'tried', cat(3, [40 0 50 0 100], [20 0 25 0 60]), 'kept', cat(3, [8 0 12 0 60], [8 0 12 0 60]));
[txt, share, env] = shadow_note(SH, [3 5], [3 12]);
verifyEqual(tc, share, [72 / 150, 72 / 85], 'AbsTol', 1e-12);
verifyEqual(tc, env, share * (161 - 28.8) / 161, 'AbsTol', 1e-12);
verifyNotEmpty(tc, strfind(txt, 'conditioned on such a geometry'));
verifyNotEmpty(tc, strfind(txt, '15.5/20 dB'));
verifyEmpty(tc, shadow_note(struct(), 1, 3));
SH.count = cat(3, [200 30], [300 30]);                                 % the share from the unstratified count, whatever the splits read
[txt, share, env] = shadow_note(SH, [3 5], [3 12]);
verifyEqual(tc, share, [30 / 200, 30 / 300], 'AbsTol', 1e-12);
verifyEqual(tc, env, share * (161 - 28.8) / 161, 'AbsTol', 1e-12);
verifyNotEmpty(tc, strfind(txt, 'shadow_alt_floor.m'));
end

%% ---------- D85 obs: the idle time, the window cues, the per-cycle labels ----------
function test_idle_record_bit_identical(tc)
% Recording a gated schedule's on-shares in the idle time changes no draw: with and without
% the recording (p.idle_rssi_hz 0) the same flight gives the same frames, bit for bit; the
% record holds the idle time before every frame but the first.
p = base_params(); p.quiet_build = true; p.cap_frames = 20;
for thr = {'benign_interference', 'benign_interference+noise_burst'}
    q = p; q.active_threat = thr{1}; q.benign_int_db = 10; q.jsr_db = 8; q.seed = 21;
    q0 = q; q0.idle_rssi_hz = 0;
    F0 = idle_run(q0, 4920001); F1 = idle_run(q, 4920001);
    verifyEqual(tc, F1.iq, F0.iq); verifyEqual(tc, F1.act, F0.act); verifyEqual(tc, F1.act_comp, F0.act_comp, 'AbsTol', 0);
    verifyTrue(tc, all(isnan(F0.idle), 'all'));                         % no idle sensing: no record
    verifyTrue(tc, all(isnan(F1.idle(:, 1))) && all(isfinite(F1.idle(1, 2:end))));
    verifyEqual(tc, size(F1.idle, 1), numel(idle_summary('names')));
    nc = numel(strsplit(thr{1}, '+'));
    verifyTrue(tc, all(isfinite(F1.idle_on(1:nc, :, 2:end)), 'all') && all(F1.idle_on(1:nc, :, 2:end) >= 0, 'all'));
end
close_system('UAV_GCS_Threat_Link', 0);
end

function test_idle_rssi_quiet_slot(tc)
% The idle-time model reads the threat block's own schedule, levels and channels: its last
% bin, 4.5 us before the frame's quiet slot, gives the slot's own interference over thermal
% (q_iot, 128 samples per antenna) frame by frame; a faulty connector holds the emitter the
% fault's depth down on its antenna, from the idle time after its onset frame (the block's
% own draw); a reactive jammer is silent there.
p = base_params(); p.quiet_build = true; p.cap_frames = 20;
cs = {'jamming', 'jsr_db', 16, 0.8; 'benign_interference', 'benign_int_db', 12, 1.0; 'tone_jamming', 'tone_jsr_db', 12, 0.5; ...
    'jamming+antenna_fault', 'jsr_db', 16, 1.0};
for c = 1:size(cs, 1)
    q = p; q.active_threat = cs{c, 1}; q.(cs{c, 2}) = cs{c, 3}; q.fault_atten_db = 18; q.seed = 31;
    F = idle_run(q, 4920100 + c);
    [R, ~, info] = idle_rssi(q, F.idle_ctx, double(F.idle_on), 1:F.nf, struct('meas', false));
    last = squeeze(10*log10(mean(10.^((R(end, :, :) + reshape(F.idle_ctx.cal, 1, [])) / 10), 2)));
    d = last(2:end) - F.q_iot(2:end)';
    verifyLessThan(tc, median(abs(d)), cs{c, 4}, cs{c, 1});
    if contains(cs{c, 1}, 'antenna_fault')
        m = squeeze(mean(R(:, :, 2:end), [1 3]));
        verifyLessThan(tc, m(info.hit) - median(m(setdiff(1:numel(m), info.hit))), -10);
    end
end
q = p; q.active_threat = 'jamming+antenna_fault'; q.jsr_db = 16; q.fault_atten_db = 18; q.seed = 33;
q.fault_onset_frames = [6 9];
F = idle_run(q, 4920112);
[R, ~, info] = idle_rssi(q, F.idle_ctx, double(F.idle_on), 1:F.nf, struct('meas', false));
verifyEqual(tc, info.af_on, find(F.act_comp(2, :) > 0, 1));          % the block's onset frame
m = squeeze(mean(R, 1)); dh = m(info.hit, :) - median(m(setdiff(1:size(m, 1), info.hit), :), 1);
verifyGreaterThan(tc, min(dh(2:info.af_on)), -6);                     % before the connector opens
verifyLessThan(tc, max(dh(info.af_on + 1:end)), -10);                 % after it
q = p; q.active_threat = 'reactive_jamming'; q.jsr_db = 20; q.seed = 32;
F = idle_run(q, 4920111);
verifyLessThan(tc, max(F.idle(strcmp(idle_summary('names'), 'lvl'), 2:end)), 3);   % the floor only
verifyEqual(tc, F.act_idle(2:end), zeros(1, F.nf - 1));
close_system('UAV_GCS_Threat_Link', 0);
end

function test_idle_emitter_attenuation(tc)
% An emitter in the idle time reaches the antenna behind a faulty connector the fault's
% depth down (the connector attenuates everything its antenna receives). The airframe hides
% it as it hides the GCS (emitter_idle.m: its direction drawn over the full circle, at the
% elevation of the farthest emitter that reaches the INR, emitter_elevation.m): in a right
% bank an emitter on the left reaches the antennas alike, one on the right more than 30 deg
% off the nose is hidden from the far end of the array by the level's depth.
p = base_params(); nr = p.n_rx;
ctx = struct('seed', seed_base(4920200), 'fd', 300, 'lev', 1, 'aoa', [10 -20 30], 'kfac', [10 10], 'yaw', 0, ...
    'rho', 0.5, 'att', zeros(1, 10), 'gate', [0.02 0 0 0.5], 'tdl', [ones(1, 4); zeros(18, 4)], 'cap', 1, 'cal', zeros(1, nr));
NB = floor((round(p.cycle_s * p.symbol_rate * p.sps) - p.samples_per_frame - 18) / (p.symbol_rate * p.sps / p.idle_rssi_hz));
amb = 100 * thermal_nv(p) * ones(NB, nr, 3);
q = p; q.active_threat = 'antenna_fault'; q.fault_atten_db = 18;
[R, ~, info] = idle_rssi(q, ctx, [], 1:3, struct('meas', false, 'ambient', amb));
m = 10 * log10(squeeze(mean(10 .^ (R(:, :, 2:3) / 10) - 1, [1 3])));   % the emitter over the floor
o = setdiff(1:nr, info.hit);
verifyEqual(tc, m(info.hit) - mean(m(o)), -18, 'AbsTol', 0.6);           % the chains' 0.1 dB spread aside
q = p; q.active_threat = 'airframe_shadowing'; q.shadow_db = 15.5;
R = idle_rssi(q, ctx, [], 1:3, struct('meas', false, 'ambient', amb));
m = squeeze(mean(R(:, :, 2:3), [1 3]));
verifyLessThan(tc, max(m) - min(m), 0.6);                               % the field emitter_idle.m hands it, as given
% the emitter's elevation: free space at the density cap to each INR, the flight's altitude
q.alt_random = true; h = flight_altitude(4920201, q);
dk = 10 .^ ((10 + 10*log10(1.25) + 2 + 174 - 10*log10(1.25e6) - 5 - q.amb_inr_db - 20*log10(2400) - 32.44) / 20);
verifyEqual(tc, dk, [11.16 3.53 1.117], 'AbsTol', 0.01);                % [km]
verifyEqual(tc, emitter_elevation(4920201, q, q.amb_inr_db), asind((h - q.gcs_h_m) ./ (1000 * dk)), 'AbsTol', 1e-9);
q.alt_random = false;
verifyEqual(tc, emitter_elevation(4920201, q, q.amb_inr_db), [0 0 0]);  % no altitude: on the horizon
% a held 30 deg right bank at 72 km/h, the emitter on the horizon at the INR of 20 dB
cx = ctx; cx.fd = 160; cx.att = [0 2 30 0 0 0 0 0 0 0]; cx.yaw = rad2deg(9.81 * tand(30) / 20);
F = struct('idle_ctx', cx, 'idle_on', []);
be = @(sd) -180 + 360 * [0 0 1] * rand(seed_stream(sd, 'amb'), 3, 1);
seen = [0 0];
for sd = 4920300 + (1:400)
    b = be(sd);
    hid = (b > -50 && b < -5) || (b > 5 && b < 40);
    if ~(hid || (b > 120 && b < 240)) || seen(1 + hid) >= 2, continue; end
    Z = emitter_idle(F, q, sd, 1:11);
    pa = Z(2:end, 10 + (1:nr)); busy = Z(2:end, 15) > 0;
    if nnz(busy) < 3, continue; end
    g = 10 * log10(mean(10 .^ (pa(busy, :) / 10), 1));
    if hid
        k = nr * (b > 0) + (b < 0);                                     % the far end of the array from the emitter
        verifyLessThan(tc, g(k) - median(g(setdiff(1:nr, k))), -7, sprintf('%.0f deg', b));
    else
        verifyLessThan(tc, max(g) - min(g), 6, sprintf('%.0f deg', b));
    end
    seen(1 + hid) = seen(1 + hid) + 1;
    if all(seen >= 2), break; end
end
verifyEqual(tc, seen, [2 2]);
end

function test_idle_summary_and_cues(tc)
% The record of an idle time and the window's idle cues: a quiet channel shows nothing; a
% continuous jammer occupies it all; a sweep returns with one dwell length (5.25 ms); WLAN
% packets of 0.27-3.2 ms spread their lengths.
p = base_params(); nr = p.n_rx; NB = 357; n = 12; tb = 1e3 / p.idle_rssi_hz;
nm = window_cues('names'); col = @(s) find(strcmp(nm, s));
rs = RandStream('mt19937ar', 'Seed', 3);
quiet = zeros(NB, nr, n); jam = 20 * ones(NB, nr, n);
sw = zeros(NB, nr, n); wl = zeros(NB, nr, n);
for j = 1:n
    if mod(j, 2) == 0, a = 60 + mod(17 * j, 100); sw(a:a + 96, :, j) = 15; end   % a 97-bin (5.25 ms) dwell every other cycle
    k = 3;
    while k < NB - 60
        L = randi(rs, [5 59]); wl(k:k + L - 1, :, j) = 15; k = k + L + randi(rs, [3 40]);
    end
end
recs = {quiet, jam, sw, wl}; X = zeros(4, numel(nm));
for i = 1:4
    S = idle_summary(recs{i}, p);
    verifyEqual(tc, size(S), [n numel(idle_summary('names'))]);
    X(i, :) = window_cues(zeros(1, nr, n), zeros(1, 23, n), permute(S, [3 2 1]));
end
verifyEqual(tc, X(1, col('w_occ')), 0); verifyEqual(tc, X(2, col('w_occ')), 1);
verifyLessThan(tc, X(3, col('w_bl_cv')), 0.05);
verifyEqual(tc, X(3, col('w_bl_mean')), 97 * tb, 'AbsTol', 1e-9);
verifyGreaterThan(tc, X(4, col('w_bl_cv')), 0.3);
verifyGreaterThan(tc, X(4, col('w_rate')), 5 * X(3, col('w_rate')));
Xn = window_cues(zeros(1, nr, n), zeros(1, 23, n), nan(1, numel(idle_summary('names')), n));   % no idle record
verifyEqual(tc, Xn(col('i_occ'):end), zeros(1, numel(nm) - col('i_occ') + 1));
end

function test_window_cues_branch_and_step(tc)
% A lost branch's cause in its fading: a faulty connector keeps the link's K on its branch,
% a shadowed antenna loses its line of sight (Sun et al.: K about -16 dB); a step of our
% received level inside the window is found with its size and age. (The cue over 60 cycles:
% the moment K of 12 Rayleigh samples alone scatters by several dB.)
rs = RandStream('mt19937ar', 'Seed', 5); n = 12; m60 = 60; nr = 3;
ric = @(K, m) 10 * log10(abs(sqrt(K / (K + 1)) + sqrt(1 / (K + 1)) * (randn(rs, 1, m) + 1j * randn(rs, 1, m)) / sqrt(2)).^2);
nm = window_cues('names'); col = @(s) find(strcmp(nm, s));
G = zeros(2, nr, m60);
for a = 2:nr, G(:, a, :) = reshape([ric(30, m60); ric(30, m60)], 2, 1, m60); end
G(1, 1, :) = reshape(ric(30, m60) - 15, 1, 1, m60);                     % fault: the link's K, 15 dB down
G(2, 1, :) = reshape(ric(10^(-1.6), m60) - 15, 1, 1, m60);              % shadowing: K -16 dB
X = window_cues(G, zeros(2, 23, m60), []);
verifyLessThan(tc, X(2, col('k_contrast')), X(1, col('k_contrast')) - 10);
verifyGreaterThan(tc, X(2, col('sd_contrast')), X(1, col('sd_contrast')) + 2);
Gs = repmat(reshape(0.3 * randn(rs, nr, n), 1, nr, n), 2, 1, 1);
Gs(1, :, 7:end) = Gs(1, :, 7:end) - 8;                                  % our level 8 dB down from cycle 7
X = window_cues(Gs, zeros(2, 23, n), []);
verifyGreaterThan(tc, X(1, col('stp_t')), 10); verifyLessThan(tc, X(2, col('stp_t')), 4);
verifyEqual(tc, X(1, col('stp_db')), 8, 'AbsTol', 0.5); verifyEqual(tc, X(1, col('stp_age')), 6);
verifyFalse(tc, any(strcmp(nm, 'idx_mid')));                            % the antenna's place in the array is not read
end

function test_window_cues_branch_coherence(tc)
% Branch coherence (branch_record.m records, window_cues.m): a faulty connector scales its
% antenna's whole field, so the branch's normalised correlation with the others and its
% line-of-sight share across delay stay the link's; a hidden antenna keeps only its diffuse
% part (K -16 dB, Sun et al.), correlated with the others by the receive correlation only.
% The columns do not change when the weak branch is scaled; the record's cycles start at
% the weakest antenna's step; no record gives zeros.
rs = RandStream('mt19937ar', 'Seed', 9); nr = 3; nb = window_cues('branch_window');
nm = window_cues('names'); col = @(s) find(strcmp(nm, s));
verifyEqual(tc, numel(nm), 52); verifyEqual(tc, nb, 10);
verifyEqual(tc, numel(branch_record('names', nr)), 9 * nr);
K = 10; rho = 0.5; ks = 10^(-1.6); L = chol(rho .^ abs((1:nr)' - (1:nr)), 'lower');
psi = 2 * pi * rand(rs, nr, 1);
    function B = rec(kw, gw, on)
        % nb cycles of branch records; antenna 1 has K kw and amplitude gw from cycle on
        B = zeros(1, 9 * nr, nb);
        for f = 1:nb
            kv = K * ones(nr, 1); g = ones(nr, 1);
            if f >= on, kv(1) = kw; g(1) = gw; end
            kap = kv ./ (1 + kv); d = L * (randn(rs, nr, 1) + 1j * randn(rs, nr, 1)) / sqrt(2);
            h = g .* (sqrt(kap) .* exp(1j * (psi + 2 * pi * rand(rs))) + sqrt(1 - kap) .* d);
            dl = g .* sqrt(1 - kap) .* (randn(rs, nr, 1) + 1j * randn(rs, nr, 1)) / sqrt(2) * 0.5;   % later lags: diffuse only
            B(1, :, f) = [10 * log10(abs(h).^2 + abs(dl).^2); real(h); imag(h); 1e-9 * ones(nr, 1); real(h); imag(h); ...
                1e-9 * ones(nr, 1); abs(h).^2; abs(dl).^2]';
        end
    end
Gz = zeros(1, nr, 3); Fz = zeros(1, 23, 3);
Xf = zeros(40, 52); Xs = Xf;
for t = 1:40
    Xf(t, :) = window_cues(Gz, Fz, [], rec(K, 10^(-20/20), 1));    % fault: the link's K, 20 dB down
    Xs(t, :) = window_cues(Gz, Fz, [], rec(ks, 10^(-15/20), 1));   % shadowing: K -16 dB, 15 dB down
end
verifyGreaterThan(tc, mean(Xf(:, col('coh_contrast'))), mean(Xs(:, col('coh_contrast'))) + 0.3);
verifyGreaterThan(tc, mean(Xf(:, col('coh_weak')) > Xs(:, col('coh_weak'))), 0.8);
verifyGreaterThan(tc, mean(Xf(:, col('los_contrast'))), mean(Xs(:, col('los_contrast'))) + 5);
B = rec(K, 1, 1); sc = @(B, db) scale1(B, db, nr);                   % the weak branch's field scaled
x0 = window_cues(Gz, Fz, [], sc(B, 25)); x1 = window_cues(Gz, Fz, [], sc(B, 40));
c = col('coh_weak'); verifyEqual(tc, x1(c:c + 9), x0(c:c + 9), 'AbsTol', 1e-6);
Bt = rec(K, 10^(-20/20), 5);                                              % the fault from cycle 5
xt = window_cues(Gz, Fz, [], Bt);
verifyEqual(tc, xt(col('coh_cycles')), 0.6, 'AbsTol', 1e-12);
x = window_cues(Gz, Fz, [], []); verifyEqual(tc, x(end - 9:end), zeros(1, 10));
x = window_cues(Gz, Fz, [], nan(1, 9 * nr, nb)); verifyEqual(tc, x(end - 9:end), zeros(1, 10));
end

function B = scale1(B, db, nr)
% Antenna 1's record with its field scaled by -db dB (amplitudes, powers, gain).
a = 10^(-db / 20); B(1, 1, :) = B(1, 1, :) - db;
B(1, 1 + [1 2 4 5] * nr, :) = B(1, 1 + [1 2 4 5] * nr, :) * a;
B(1, 1 + [3 6 7 8] * nr, :) = B(1, 1 + [3 6 7 8] * nr, :) * a^2;
end

function test_fusion_monitor_branch_columns(tc)
% The closed loop's fusion (policy_monitor.m) builds the same row as fuse_classes.m's
% windows, the branch-coherence columns over the last window_cues('branch_window') cycles
% included: equal fused probabilities at every cycle of a run.
rs = RandStream('mt19937ar', 'Seed', 4); n = 14; nr = 3; Nf = 3;
cls = {'none', 'antenna_fault', 'airframe_shadowing'}; A = policy_actions(); na = find(strcmp(A, 'no_action'));
nF = numel(link_features('names')); nI = numel(idle_summary('names'));
P = rand(rs, n, 3); P = P ./ sum(P, 2); Fr = randn(rs, n, nF); I = rand(rs, n, nI); I(1, :) = NaN;
B = randn(rs, n, 9 * nr); nv = [3 * nr + (1:nr), 6 * nr + (1:nr)]; B(:, nv) = 0.01 * abs(B(:, nv));
B(:, 1:nr) = 3 * randn(rs, n, nr); pw = 7 * nr + (1:2 * nr); B(:, pw) = abs(B(:, pw)) + 0.1;
nZ = numel(temporal_evidence('names', 3)) + numel(window_cues('names')) + 3;
FM = struct('W', 0.1 * randn(rs, nZ + 1, 3), 'mu', zeros(1, nZ), 'sd', ones(1, nZ), 'C', 3, 'lambda', 0);
S = struct('run', ones(n, 1), 'pos', (1:n)', 'gain_ant', zeros(n, nr), 'feats_raw', Fr, 'feat_names', {link_features('names')}, ...
    'idle', I, 'bch', B);
pc = fuse_classes('apply', FM, fuse_classes('windows', S, P, Nf));
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'fuse', FM, 'fuse_N', Nf);
m = policy_monitor('init', 1, numel(A));
for k = 1:n
    obs = struct('probs', P(k, :), 'unknown', false, 'feat', Fr(k, :), 'cfg_link', na, 'gant', zeros(1, nr), ...
        'idle', I(k, :), 'bch', B(k, :));
    [m, M] = policy_monitor('update', m, obs, PP, na); m = policy_monitor('change', m, false);
    verifyEqual(tc, M.probs, pc(k, :), 'AbsTol', 1e-10);
end
verifyGreaterThan(tc, max(abs(fuse_classes('windows', S, P, Nf) - fuse_classes('windows', rmfield(S, 'bch'), P, Nf)), [], 'all'), 0);
end

function test_threat_active_cycle(tc)
% Per decision cycle (idle sensing): a gated threat counts while it is on the air anywhere in
% the cycle, the idle time before the frame or the frame; the first frame keeps its own share;
% the other threats keep their rule; without the idle share the frame rule (10%).
verifyEqual(tc, threat_active('benign_interference', [0 0.05 0 0.5 0], [], [], [0 0 0.2 NaN NaN]), ...
    logical([0 1 1 1 0]));
verifyEqual(tc, threat_active('benign_interference', [0 0.05 0 0.5 0]), logical([0 0 0 1 0]));
verifyEqual(tc, threat_active('sweeping_jammer', [0 0 0.02], [], [], [0 0.01 0]), logical([0 1 1]));
verifyEqual(tc, threat_active('jamming', [1 1], [], [], [0 0]), logical([1 1]));
verifyEqual(tc, threat_active('path_loss', [0 1 1 1], 1:4, 3, [0 0 0 0]), logical([0 1 1 0]));
p = base_params();
h = sweep_hit_share(p);                                              % a 25.25 ms reach over 20-83.5 ms periods
T = linspace(p.sweep_period_s(1), p.sweep_period_s(end), 1001);
verifyEqual(tc, h, mean(min(1, (diff(sweep_window_s(p)) + p.cycle_s) ./ T)), 'AbsTol', 1e-12);
verifyGreaterThan(tc, h, 0.5); verifyLessThan(tc, h, 0.7);
verifyGreaterThan(tc, benign_hit_share(p, 500), 0.8);
q = p; q.idle_rssi_hz = 0;
verifyLessThan(tc, benign_hit_share(q, 500), 0.65);                 % the frame rule without idle sensing
end

function test_monitor_idle_window(tc)
% The decision cycle builds the fusion's row as fuse_classes.m does, the idle time's records
% included: the same fused probabilities frame by frame.
rng(8);
C = 2; nr = 3; N = 6; nF = 20; nRun = 30; fn = link_features('names'); nI = numel(idle_summary('names'));
n = nRun * nF; run = repelem((1:nRun)', nF); pos = repmat((1:nF)', nRun, 1);
y = 1 + (rand(n, 1) < 0.3); probs = [1 - 0.3 * y, 0.3 * y]; probs = probs ./ sum(probs, 2);
I = rand(n, nI) .* (1 + (y == 2)); I(pos == 1, :) = NaN; I(:, end - 1) = 19; I(:, end) = 20;
S = struct('run', run, 'pos', pos, 'gain_ant', randn(n, nr), 'feats_raw', randn(n, numel(fn)), 'feat_names', {fn}, 'idle', I);
Z = fuse_classes('windows', S, probs, N);
verifyEqual(tc, size(Z, 2), numel(temporal_evidence('names', C)) + numel(window_cues('names')) + C);
FM = fuse_classes('fit', Z, y, C, 1e-3);
PP = struct('actions', {policy_actions()}, 'classes', {{'none', 'benign_interference'}}, 'sps', 4, 'bps', 2, ...
    'maha_thr', -Inf, 'fuse', FM, 'fuse_N', N);
mem = policy_monitor('init', 1, numel(PP.actions));
r1 = find(run == 3);
for j = 1:nF
    f = r1(j);
    obs = struct('probs', probs(f, :), 'unknown', false, 'feat', S.feats_raw(f, :), 'gant', S.gain_ant(f, :), 'idle', I(f, :));
    [mem, M] = policy_monitor('update', mem, obs, PP, 1);
    verifyEqual(tc, M.probs, fuse_classes('apply', FM, Z(f, :)), 'AbsTol', 1e-9);
end
end

function F = idle_run(q, seed)
% One 20-frame run of the threat link at 9 dB with the idle time measured.
mdl = 'UAV_GCS_Threat_Link';
evalc('build_threat_model(q)');
link_seed(mdl, seed, 100 / 3.6 * q.carrier_freq / q.c_light, struct('ebno', 9, 'alt_m', NaN, 'k_sig_db', NaN));
set_link_snr(mdl, 9 + 10*log10(q.bits_per_symbol) - 10*log10(q.sps), q);
F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(20 * q.frame_duration)), q, 20);
end

%% ---------- the onset of a lost branch ----------
function test_roll_in_attitude(tc)
% A flight that holds its bank turns at its heading rate; one that rolls in flies level,
% rolls at its rate up to the bank, and its heading follows the roll as a coordinated turn
% (yaw tan(roll) / tan(bank)).
att = [12 3 25 1 0 0 0];
[b, r, dp] = turn_attitude(att, 10, [0 0.37 1.2]);
verifyEqual(tc, b, 12 + 10 * [0 0.37 1.2]); verifyEqual(tc, r, 25 * ones(1, 3)); verifyEqual(tc, dp, 10 * [0 0.37 1.2]);
verifyEqual(tc, turn_attitude([att 0 0 0], 10, 0.37), 12 + 10 * 0.37);   % rate 0: no roll-in
att = [12 3 -30 0 0 0 0 0.1 25 0];
t = (0:1e-4:3)';
[b, r, dp] = turn_attitude(att, -15, t);
verifyEqual(tc, r(t <= 0.1), zeros(sum(t <= 0.1), 1));
verifyEqual(tc, r(t >= 0.1 + 30 / 25 + 1e-9), -30 * ones(sum(t >= 0.1 + 30 / 25 + 1e-9), 1));
k = t > 0.1 & t < 1.3;
verifyEqual(tc, r(k), -25 * (t(k) - 0.1), 'AbsTol', 1e-9);
hn = cumtrapz(t, -15 * tand(abs(r)) / tand(30));                 % the coordinated turn's heading
verifyEqual(tc, dp, hn, 'AbsTol', 1e-4);
verifyEqual(tc, b - 12, dp, 'AbsTol', 1e-12);
[b0, r0] = turn_attitude([12 3 -30 0 0 0 0 -0.5 25 0], -15, 0);  % started before the run: rolled 12.5 deg at t = 0
verifyEqual(tc, [b0 r0], [12 -12.5], 'AbsTol', 1e-12);
end

function test_roll_rate_sources(tc)
% The rate of a roll-in lies between the measured roll-in of a small UAV (Allen & Lin, 30 deg
% in about 1.6 s) and the largest rate measured over a window as long as the roll-in
% (Gross et al.: 45.4 deg/s over 0.5 s, 35.5 deg/s over 1 s; linear in between).
p = base_params();
verifyEqual(tc, p.roll_rate_lo, 30 / 1.6, 'AbsTol', 1e-12);
verifyEqual(tc, p.roll_rate_win, [0.5 45.4; 1 35.5]);
verifyEqual(tc, roll_rate(0, 40, p), 30 / 1.6, 'AbsTol', 1e-12);
verifyEqual(tc, roll_rate(1, 20, p), 45.4, 'AbsTol', 1e-12);       % 20 deg within 0.5 s
verifyEqual(tc, roll_rate(1, 40, p), 35.5, 'AbsTol', 1e-12);       % 40 deg in more than 1 s
for b = 23:0.5:35
    w = roll_rate(1, b, p); T = b / w;
    verifyEqual(tc, w, 45.4 - (45.4 - 35.5) * (T - 0.5) / 0.5, 'AbsTol', 1e-9);
end
w = arrayfun(@(u) roll_rate(u, 30, p), linspace(0, 1, 50));
verifyTrue(tc, all(w >= 30 / 1.6 - 1e-12 & w <= roll_rate(1, 30, p) + 1e-12));
end

function test_shadow_onset_ramp(tc)
% Airframe shadowing ramps in as the bank rolls in: shadow_frame.m is shadow_hidden.m in a
% held bank (the whole depth with the GCS abeam, the share of its burial off the beam);
% during a roll-in the share of the depth rises from 0 where the airframe enters the line of
% sight to 1 at the bank by Sun et al.'s shape, (3x - x^3) / 2.
% flight_draws.m places the dataset's onset (the loss reaching 5 dB) at the drawn frame and
% the pools' event (the airframe's entry) just before frame 11, the clean link of the same
% flight on the same timeline.
B = [16.1 57.9]; vm = 8;
for be = [0 40 -40 70]
    for r = [10 20 -20]
        [k, g] = shadow_frame(be, 2, r, abs(r), 0, 3, B, 30, 20, vm, 2.9);
        verifyEqual(tc, k, shadow_hidden(be, 2, r, 0, 3, B, 30, 20, vm, 2.9));
        [~, dl] = shadow_equiv_roll(be, 2, abs(r), 0, 2.9); x = dl / (abs(r) - 2);   % the burial against its deepest, abeam
        if k > 0, verifyEqual(tc, g, (3 * x - x^3) / 2, 'AbsTol', 1e-9); end
        if k > 0 && be == 0, verifyEqual(tc, g, 1, 'AbsTol', 1e-12); end
    end
end
r = 2.5:0.5:30;                                                  % the GCS abeam, 2 deg below: the event from a 2 deg roll
[k, g] = shadow_frame(zeros(size(r)), 2, r, 30, 0, 3, B, 30, 20, vm, 2.9);
x = (r - 2) / 28;                                                % abeam the equivalent roll is the roll plus 0.9 deg
verifyEqual(tc, k, 3 * ones(size(r)));
verifyEqual(tc, g, (3 * x - x .^ 3) / 2, 'AbsTol', 1e-6);
[~, g2] = shadow_frame(0, 2, 16, [30 10], 0, 3, B, 30, 20, vm, 2.9);  % an event that started at a 10 deg roll
verifyEqual(tc, g2, (3 * 0.3 - 0.3^3) / 2, 'AbsTol', 1e-9);
verifyEqual(tc, shadow_frame(0, 2, 20, 10, 0, 3, B, 30, 20, vm, 2.9), 0);   % a bank the level is not flown at
[k4, g4] = shadow_frame(zeros(size(r)), 2, r, 30, 0, 4, B, 30, 20, vm, 2.9);   % four antennas: the same depth, the fourth is hidden
verifyEqual(tc, k4, 4 * ones(size(r)));
verifyEqual(tc, g4, g, 'AbsTol', 1e-12);
verifyEqual(tc, shadow_frame(-40, 2, 20, 30, 0, 4, B, 30, 20, vm, 2.9), 1);
p = base_params();
q = p; q.active_threat = 'airframe_shadowing'; q.shadow_db = 15.5; q.roll_in_frames = [2 11]; q.cap_frames = 20;
n = 0; f0 = []; fr = [];
for s = 1:300
    v = 30 + 130 * mod(s * 0.618, 1);
    d = flight_draws(7000000 + s, v / 3.6 * q.carrier_freq / q.c_light, q, struct('ebno', 9));
    if ~any(d.hidden > 0), continue; end
    n = n + 1;
    verifyEqual(tc, find(d.hidden > 0, 1), d.onset_frame);
    if d.onset_frame > 1, verifyLessThan(tc, q.shadow_db * d.shadow_g(d.onset_frame - 1), q.shadow_evt_db); end
    f0(end+1) = d.onset_frame; fr(end+1) = d.roll_in(2); %#ok<AGROW>
end
verifyGreaterThan(tc, n, 20);
verifyTrue(tc, all(f0 >= 2 & f0 <= 11)); verifyGreaterThan(tc, numel(unique(f0)), 5);
verifyTrue(tc, all(fr >= q.roll_rate_lo - 1e-9 & fr <= 45.4 + 1e-9));
q.roll_in_frames = [];
d = flight_draws(7000003, 1000, q, struct('ebno', 9));
verifyEqual(tc, d.roll_in, [0 0 0]); verifyTrue(tc, isnan(d.onset_frame));   % a held bank as before
q2 = p; q2.active_threat = 'none';
m = 0; geo = struct('ebno', 9, 'event_frame', 11, 'frames', 38);
for s = 1:300
    fd = (60 + 100 * mod(s * 0.618, 1)) / 3.6 * q.carrier_freq / q.c_light;
    ds = flight_draws(7100000 + s, fd, q, geo);
    if ~any(ds.hidden > 0), continue; end
    m = m + 1;
    dc = flight_draws(7100000 + s, fd, q2, geo);
    verifyEqual(tc, [dc.roll_in dc.gcs_aoa], [ds.roll_in ds.gcs_aoa]);
    verifyEqual(tc, ds.shadow_g(1:10), zeros(1, 10));
    verifyGreaterThan(tc, ds.shadow_g(11), 0); verifyLessThan(tc, ds.shadow_g(11), 0.5);
end
verifyGreaterThan(tc, m, 20);
q.roll_in_frames = [2 11];
verifyEqual(tc, flight_draws(7000003, 40, q, struct('ebno', 9)).hidden, zeros(1, 20));   % 5 m/s: no event
q.yaw_random = false; q.gcs_aoa_random = false; [~, q.roll_deg] = shadow_roll_band(q.shadow_db, q);
verifyEqual(tc, flight_draws(7, 100, q).hidden, zeros(1, 20));   % an onset asked of a fixed view: none placed
end

function test_onsets_in_the_model(tc)
% In the model an antenna fault opens within one frame at its onset (no threat before it),
% drawn per run over a range; airframe shadowing ramps in on the flight's roll-in: its frames
% count from the frame flight_draws.m places and the hidden antenna's loss deepens after it.
p = base_params(); p.quiet_build = true; p.cal_random = false;
mdl = 'UAV_GCS_Threat_Link';
q = p; q.active_threat = 'antenna_fault'; q.fault_atten_db = 18; q.fault_onset_frames = [7 7];
evalc('build_threat_model(q)');
set_link_snr(mdl, 12 + 10*log10(q.bits_per_symbol) - 10*log10(q.sps), q);
link_seed(mdl, 3000501, 160, struct('ebno', 12));
F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(14 * q.frame_duration)), q, 20);
v = 1:14;
verifyEqual(tc, F.act(v), double(v >= 7));
G = F.gain_ant(:, v); [~, h] = min(mean(G(:, 8:end), 2));
off = G(h, :) - median(G(setdiff(1:q.n_rx, h), :), 1);
verifyEqual(tc, median(off(1:6)) - median(off(7:end)), 18, 'AbsTol', 4);   % a step of the level
verifyLessThan(tc, off(7), median(off(1:6)) - 10);                         % on the onset frame itself
q.fault_onset_frames = [2 11];
evalc('build_threat_model(q)');
on = zeros(1, 6);
for s = 1:6
    link_seed(mdl, 50 + s, 160);
    F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(12 * q.frame_duration)), q, 20);
    on(s) = find(F.act > 0, 1);
end
verifyTrue(tc, all(on >= 2 & on <= 11)); verifyGreaterThan(tc, numel(unique(on)), 1);
verifyNotEmpty(tc, strfind(src_of('build_threat_model'), 'if fo2 > fo1'));   % no draw at the pools' [1 1]
q = p; q.active_threat = 'airframe_shadowing'; q.shadow_db = 20; q.roll_in_frames = [6 6]; q.cap_frames = 20;
evalc('build_threat_model(q)');
set_link_snr(mdl, 12 + 10*log10(q.bits_per_symbol) - 10*log10(q.sps), q);
found = 0;
for s = 1:200
    geo = struct('ebno', 12, 'alt_m', NaN, 'k_sig_db', NaN);
    if ~hides_antenna(3000000 + s, 100, q, geo), continue; end
    d = link_seed(mdl, 3000000 + s, 100 / 3.6 * q.carrier_freq / q.c_light, geo);
    F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(20 * q.frame_duration)), q, 20);
    v = 1:20;
    verifyEqual(tc, F.act(v) > 0, d.hidden(v) > 0);
    verifyEqual(tc, find(F.act > 0, 1), 6);
    G = F.gain_ant(:, v); h = d.hidden(6);
    off = G(h, :) - median(G(setdiff(1:q.n_rx, h), :), 1);
    verifyLessThan(tc, mean(off(16:20)), mean(off(1:5)) - 3);          % the loss has deepened
    found = found + 1;
    if found == 2, break; end
end
verifyEqual(tc, found, 2);
close_system(mdl, 0);
end

function test_onset_shape(tc)
% The shape of a lost branch's onset from the per-antenna gains: a step against a ramp; no
% fall, no statistic; the latched cause, the two classes' probability handed to it while the
% branch stays lost, its reset once the branch has recovered for heal cycles.
rng(11);
n = 16; G = 0.3 * randn(n, 3);
Gs = G; Gs(9:end, 2) = Gs(9:end, 2) - 15;                            % a step at cycle 9
Gr = G; Gr(:, 2) = Gr(:, 2) - 15 * min(1, max(0, ((1:n)' - 5) / 10));   % a ramp over 10 cycles from cycle 6
[xs, Fs] = onset_shape(permute(Gs, [3 2 1])); [xr, Fr] = onset_shape(permute(Gr, [3 2 1]));
verifyEqual(tc, [Fs.ant Fs.tau Fs.R], [2 9 1]); verifyEqual(tc, xs(1), 1); verifyLessThan(tc, xs(2), 2);
verifyEqual(tc, Fr.ant, 2); verifyEqual(tc, Fr.R, 10, 'AbsTol', 1); verifyGreaterThan(tc, xr(2), 2); verifyLessThan(tc, xr(1), 0.2);
verifyEqual(tc, onset_shape(permute(G, [3 2 1])), [0 0]);             % no fall
verifyEqual(tc, onset_shape(permute(Gs(1:3, :), [3 2 1])), [0 0]);     % too short a window
verifyEqual(tc, onset_shape('names'), {'os_rate', 'os_glr'});
nm = temporal_evidence('names', 2); nF = numel(link_features('names'));
x = temporal_evidence(repmat([0.5 0.5], 1, 1, n), permute(Gr, [3 2 1]), zeros(1, nF, n));
verifyEqual(tc, x(ismember(nm, {'os_rate', 'os_glr'})), xr, 'AbsTol', 1e-12);
cls = {'none', 'antenna_fault', 'airframe_shadowing'};
L = 0.3 * randn(30, 3); Ls = L; Ls(10:24, 2) = Ls(10:24, 2) - 15;     % a fault from cycle 10, back at 25
[pl, cause] = onset_shape('sequence', Ls, repmat([0.1 0.4 0.5], 30, 1), cls, 5);   % the fusion leans to shadowing
verifyEqual(tc, cause(1:10)', zeros(1, 10));
k = find(cause > 0, 1); verifyLessThanOrEqual(tc, k, 15);
verifyEqual(tc, unique(cause(k:24))', 1);
verifyEqual(tc, pl(k:24, :), repmat([0.1 0.9 0], 24 - k + 1, 1), 'AbsTol', 1e-12);
verifyEqual(tc, cause(end), 0);                                       % reset after 5 healthy cycles
Lr = L; Lr(:, 2) = Lr(:, 2) - 15 * min(1, max(0, ((1:30)' - 5) / 12));
[pl, cause] = onset_shape('sequence', Lr, repmat([0.1 0.5 0.4], 30, 1), cls, 5);
verifyEqual(tc, cause(end), 2);
verifyEqual(tc, pl(end, :), [0.1 0 0.9], 'AbsTol', 1e-12);
pn = repmat([0.8 0.1 0.1], 30, 1);
verifyEqual(tc, onset_shape('sequence', Lr, pn, cls, 5), pn);         % a fused 'none' stays
st = []; c1 = zeros(30, 1);
for t = 1:30, [st, ~, c1(t)] = onset_shape('latch', st, Lr(t, :), [0.1 0.5 0.4], cls, 5); end
verifyEqual(tc, c1, cause);                                           % one cycle at a time: the same
% the threshold: the statistic at the diagnosis, chosen on validation, 0 without a choice
verifyLessThan(tc, onset_shape('events', Ls), 0); verifyGreaterThan(tc, onset_shape('events', Lr), 0);
verifyTrue(tc, isnan(onset_shape('events', L)));                       % no event
verifyEqual(tc, onset_shape('choose', [-5 -3 -2 1 2 4], [1 1 1 2 2 2]), 0);
verifyEqual(tc, onset_shape('choose', [-6 -4 -3 -2 -1 3], [1 1 1 2 2 2]), -2.25);
verifyEqual(tc, onset_shape('choose', [-6 -4], [1 1]), 0);              % one cause only
verifyEqual(tc, [onset_shape('threshold', struct('os_thr', -1.5)), onset_shape('threshold', [])], [-1.5 0]);
[~, c3] = onset_shape('sequence', Lr, repmat([0.1 0.5 0.4], 30, 1), cls, 5, 1e3);   % above every ramp: a step
verifyEqual(tc, c3(end), 1);
verifyNotEmpty(tc, strfind(fileread(which('select_fusion')), 'FM.os_thr = onset_shape(''choose'', og, oy);'));
end

function test_monitor_onset_latch(tc)
% The monitor keeps the cause read from the onset of a lost branch while it stays lost (one
% block calling onset_shape.m): an open connector reads antenna_fault once its onset is read,
% though the fused class leans to airframe shadowing.
A = policy_actions(); nF = numel(link_features('names'));
PP = struct('actions', {A}, 'classes', {{'none', 'antenna_fault', 'airframe_shadowing'}}, 'maha_thr', -Inf, ...
    'sps', 4, 'bps', 2);
mem = policy_monitor('init', 1, numel(A));
rng(2); G = 0.3 * randn(30, 3); G(10:end, 2) = G(10:end, 2) - 18;
cl = cell(1, 30);
for t = 1:30
    obs = struct('probs', [0.1 0.4 0.5], 'unknown', false, 'feat', zeros(1, nF), 'gant', G(t, :), 'maha', 0);
    obs.feat(feature_index('log_ber')) = -6;
    [mem, M] = policy_monitor('update', mem, obs, PP, find(strcmp(A, 'no_action')));
    cl{t} = M.cls{1};
end
verifyEqual(tc, cl(1:9), repmat({'airframe_shadowing'}, 1, 9));
verifyEqual(tc, unique(cl(15:30)), {'antenna_fault'});
verifyEqual(tc, numel(strfind(fileread(which('policy_monitor')), 'onset_shape(''latch''')), 1);
end

function test_event_frame_pools(tc)
% A rolling-in flight of the pools: the episode's onset reads the run's frame where the
% airframe enters the line of sight (PP.event_frame), the cycles before it the same flight's
% clean link before the event, beyond the run's end its last 10 frames; its per-flight tables
% read the run from that frame on (event_rows.m).
A = policy_actions(); nA = numel(A); fn = link_features('names');
n = 38; E0 = 11;
PP = struct('actions', {A}, 'scen', {{'none', 'airframe_shadowing'}}, 'ebno', 9, 'runs', {{101}}, 'F_SUB', 20, ...
    'event_frame', {{E0}}, 'classes', {{'none', 'airframe_shadowing'}}, 'feat_names', {fn}, 'maha_thr', 0, ...
    'clean', 1e-6, 'clean_fer', 0, 'gp', ones(1, nA), 'bw', ones(1, nA), 'pw', ones(1, nA), 'sps', 4, 'bps', 2);
PP.pools = cell(2, 1, nA, 1);
for sc = 1:2
    F = zeros(n, numel(fn)); F(:, 1) = (1:n)' + 100 * sc;            % which frame of which cell was read
    b = zeros(n, 1); if sc == 2, b(1:E0 - 1) = 0.1; end             % only the frames before the event are bad
    for a = 1:nA
        PP.pools{sc, 1, a, 1} = struct('ber', b, 'fer', single(b > 0), 'run', 101 * ones(n, 1), ...
            'probs', repmat([sc == 1, sc == 2], n, 1), 'maha', ones(n, 1), 'feat', F, 'act', double((1:n)' >= E0) * (sc == 2));
    end
end
K = link_env('tables', PP);
verifyTrue(tc, K.healthy(2, 1, 1, 1));                               % the event's frames alone
verifyTrue(tc, K.on(2, 1, 1, 1));
verifyEqual(tc, event_rows(PP.pools{2, 1, 1, 1}, 101, E0)', (1:n) >= E0);
for on = [3 10]
    spec = struct('scn', 2, 's', 1, 'onset', on, 'follow', false, 'fdelay', 2, 'unk', false, 'T', 40, 'r', 1);
    [E, obs] = link_env('reset', PP, K, spec, 1, RandStream('mt19937ar', 'Seed', 1));
    rd = obs.feat(1);
    for t = 1:39
        [E, ~, obs] = link_env('step', E, PP, K, find(strcmp(A, 'no_action')));
        rd(end+1) = obs.feat(1); %#ok<AGROW>
    end
    verifyEqual(tc, rd(1:on), 100 + (E0 - on:E0 - 1));                 % the same flight before the event
    verifyEqual(tc, rd(on + 1), 200 + E0);                            % the onset reads the event's frame
    q = (0:39) + E0 - 1 - on; q(q >= n) = n - 10 + mod(q(q >= n) - n, 10);
    verifyEqual(tc, rd(on + 1:end), 200 + q(on + 1:end) + 1);
end
end

function test_det_frames_onset(tc)
% DET of an antenna fault is read after the same flight's clean link (the connector's step
% between them); age counts the cycles since the threat's first frame on the air; the
% monitor's class takes the cause latched from the onset (onset_shape.m), the fused class
% alone does not.
cls = {'none', 'antenna_fault', 'airframe_shadowing'}; nf = numel(link_features('names'));
ok = [strcmp(cls, 'antenna_fault'); ismember(cls, {'antenna_fault', 'airframe_shadowing'})];
rng(1); Gc = 0.3 * randn(10, 3); Gf = 0.3 * randn(10, 3); Gf(:, 2) = Gf(:, 2) - 18;
mk = @(pr, G, act) struct('probs', repmat(pr, 10, 1), 'run', 101 * ones(10, 1), 'gant', G, 'feat', zeros(10, nf), ...
    'ber', zeros(10, 1), 'act', act * ones(10, 1));
PP = struct('classes', {cls}, 'fuse', [], 'fuse_N', 4, 'sps', 2, 'bps', 2);
[hit, on, hit_f, age] = det_frames(mk([0.1 0.4 0.5], Gf, 1), mk([1 0 0], Gc, 0), 'antenna_fault', ok, PP);
verifyEqual(tc, age', 0:9); verifyTrue(tc, all(on));
verifyFalse(tc, any(hit_f(:, 1)));                                    % the fused class leans to shadowing
verifyTrue(tc, all(hit(5:end, 1)));                                   % the cause latched from the step
verifyTrue(tc, all(hit(:, 2) & hit_f(:, 2)));                         % the branch level either way
[~, ~, ~, age] = det_frames(mk([0.1 0.4 0.5], Gf, 1), [], 'airframe_shadowing', ok, PP);
verifyEqual(tc, age', 0:9);
end

function test_onset_recipes(tc)
% The dataset, the second test set, B4 and B4s fly the fault's and the shadowing's onsets
% inside their sub-runs as path loss does (frames before them clean), and those cells fly
% N_SUB F_SUB over the mean frames from an onset; the pools roll the shadowing flights in.
txt = fileread(which('run_dataset_sweep'));
verifyNotEmpty(tc, strfind(txt, 'p.fault_onset_frames = p0.pl_onset_det;'));
verifyNotEmpty(tc, strfind(txt, 'p0.roll_in_frames = p0.pl_onset_det;'));
verifyNotEmpty(tc, strfind(txt, 'round(N_SUB * F_SUB / on_frames)'));
for f = {'eval_unseen_snr', 'eval_unseen_severity'}
    s = fileread(which(f{1}));
    verifyNotEmpty(tc, strfind(s, 'p0.fault_onset_frames = p0.pl_onset_det;'), f{1});
    verifyNotEmpty(tc, strfind(s, 'p0.roll_in_frames = p0.pl_onset_det;'), f{1});
end
p = base_params();
verifyEqual(tc, p.fault_onset_frames, [1 1]); verifyEmpty(tc, p.roll_in_frames); verifyEqual(tc, p.shadow_evt_db, 5);
verifyEqual(tc, threat_active('antenna_fault', [0 0 1 1 1], 1:5, 10), logical([0 0 1 1 1]));
verifyEqual(tc, threat_active('airframe_shadowing', [0 1 1 0 1], 1:5, 10), logical([0 1 1 0 1]));
verifyEqual(tc, fusion_target([1 1 2 2 2], ones(1, 5), 1:5, 4, {'none', 'antenna_fault', 'path_loss'})', [1 1 2 2 2]);
C = decision_config();
verifyEqual(tc, [C.event_frame C.event_run C.event_count], [11 38 30]);
verifyEqual(tc, C.event_run, C.event_frame - 3 + 30);                % the latest onset's lead-in, the earliest's 27 cycles
src = fileread(which('build_policy_pools'));
verifyNotEmpty(tc, strfind(src, '''event_frame'', C.event_frame, ''frames'', C.event_count'));
verifyNotEmpty(tc, strfind(src, 'g(sp).frames(ref{sp}) = C.event_run; g(sp).event(ref{sp}) = C.event_frame;'));
verifyNotEmpty(tc, strfind(fileread(which('build_check_pools')), '''event_frame'', C.event_frame, ''frames'', C.event_count'));
end

%% ---------- the dataset's align, the predicted MMSE gain, the unknown-threat threshold ----------
function test_dataset_align_fields(tc)
% A5 keeps the flight draw of the interferer's alignment (align_gcs) apart from the
% receiver's measured align, and stops before saving when a field does not hold one entry
% per frame; A6 and B1 check the same on what they read.
txt = fileread(which('run_dataset_sweep'));
i0 = strfind(txt, 'MEAS = {'); i1 = strfind(txt, 'D = struct('); i2 = strfind(txt, 'dup = intersect');
meas = regexp(txt(i0:i1 - 1), '''(\w+)''', 'tokens'); meas = [meas{:}];
dfl = regexp(txt(i1:i2 - 1), '''(\w+)''', 'tokens'); dfl = [dfl{:}];
verifyEmpty(tc, intersect(meas, dfl));
verifyTrue(tc, ismember('align', meas) && ismember('align_gcs', dfl) && ~ismember('align', dfl));
verifyNotEmpty(tc, strfind(txt, 'D.align_gcs = [D.align_gcs, d.align(1) * o];'));
verifyEmpty(tc, regexp(txt, 'D\.align = ', 'once'));
verifyNotEmpty(tc, strfind(txt, 'dataset.align_gcs = D.align_gcs(:);'));
verifyNotEmpty(tc, strfind(txt, 'assert_frames(D, numel(D.label), ''run_dataset_sweep'', {}, 2);'));
verifyNotEmpty(tc, strfind(fileread(which('extract_spectrograms')), 'assert_frames(ds.meas, numel(ds.run)'));
verifyEqual(tc, numel(strfind(fileread(which('prepare_data')), 'assert_frames(sp0, numel(sp0.run)')), 2);
% the guard: columns (A5's rows of frames), rows, cell vectors, the last dimension of an
% array; structs and named fields skipped
S = struct('a', 1:4, 'b', ones(2, 4), 'c', {{1, 2, 3, 4}}, 'x', zeros(2, 2, 4), 'm', struct('q', 1));
assert_frames(S, 4, 'test', {}, 2);
S.a = 1:8;
verifyError(tc, @() assert_frames(S, 4, 'test', {}, 2), 'assert_frames:count');
assert_frames(struct('a', (1:4)', 'n', {{'u', 'v'}}), 4, 'test', {'n'});
end

function test_align_repair(tc)
% A dataset whose align holds the flight draw and the measurement of every sub-run (2N
% values: per sub-run the draw n times, then its n measurements) is split by
% repair_align.m into meas.align (the measurement) and align_gcs (the draw), the original
% kept; a dry run writes nothing; a second call changes nothing; a layout that does not
% hold stops it with the file untouched; the old layout fails A6's guard.
d = fullfile(tc.TestData.tmp, 'align_fix'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
n = [5 3 7]; run = repelem([11; 12; 13], n); N = sum(n);
draw = [0.2 0.7 0.4]; rng(3); meas = rand(N, 1); A = []; k = 0;
for r = 1:3, A = [A; draw(r) * ones(n(r), 1); meas(k + (1:n(r)))]; k = k + n(r); end %#ok<AGROW>
dataset = struct('iq', {num2cell(rand(4, N), 1)}, 'run', run, 'label', ones(N, 1), 'align', A, ...
    'meas', struct('align', A, 'sinr', rand(N, 1)), 'meta', struct('fresh', false));
verifyError(tc, @() assert_frames(dataset.meas, N, 'A6'), 'assert_frames:count');
verifyError(tc, @() assert_frames(dataset, N, 'A6'), 'assert_frames:count');
D0 = dataset;
save('data/dataset.mat', 'dataset', '-v7.3');
R = repair_align('data/dataset.mat', true);
verifyEqual(tc, {R.state, R.n_frames, R.n_runs, R.runs_const, R.runs_vary}, {'checked', N, 3, 3, 3});
verifyEqual(tc, load('data/dataset.mat').dataset, D0);
R = repair_align('data/dataset.mat');
L = load('data/dataset.mat').dataset;
verifyEqual(tc, R.state, 'repaired');
verifyEqual(tc, L.meas.align, meas);
verifyEqual(tc, L.align_gcs, repelem(draw(:), n(:)));
verifyFalse(tc, isfield(L, 'align'));
verifyEqual(tc, {L.meas.sinr, L.run, L.iq}, {D0.meas.sinr, D0.run, D0.iq});
verifyEqual(tc, load('data/dataset_before_align_repair.mat').dataset, D0);
assert_frames(L.meas, N, 'A6'); assert_frames(L, N, 'A6');
verifyEqual(tc, repair_align('data/dataset.mat').state, 'already');
verifyEqual(tc, repair_align('data/dataset.mat', true).state, 'already');
% a draw that is not one value: stopped, nothing written
dataset = D0; dataset.meas.align(2) = 0.99; dataset.align = dataset.meas.align; B = dataset;
save('data/dataset_fresh.mat', 'dataset', '-v7.3');
verifyError(tc, @() repair_align('data/dataset_fresh.mat'), 'repair_align:layout');
verifyEqual(tc, load('data/dataset_fresh.mat').dataset, B);
verifyEmpty(tc, dir('data/dataset_fresh_*repair*'));
end

function test_mmse_predict_known_symbols(tc)
% The predicted MMSE gain over MRC (mmse_predict.m, F.mmse_pred) reads the frame's known
% symbols only: near 0 dB on the clean link (MMSE is MRC in white noise), also on the delay
% line over the pools' draws at the grid's top Eb/N0 (our own echoes add a little there),
% with few frames at the rule's threshold; and against a tone at 16 dB the
% optimum-combining gain of one directional interferer (about JMc(1 - c), Winters, Salz &
% Gitlin 1994), well above the rule's threshold, where the decision-directed mmse_gain of
% the MRC link stays low.
p = base_params(); p.quiet_build = true; p.int_aoa_random = false; p.yaw_random = false; p.corr_random = false;
p.gcs_tracked = false; p.k_random = false; p.gcs_aoa_random = false; p.body_random = false; p.tdl = false;
p.rician_k = 10; p.int_rician_k = 10; p.rx_corr = 0.3; p.seed = 21; p.tone_jsr_db = 16;
mdl = 'UAV_GCS_Threat_Link'; C = decision_config();
G = struct();
for t = {'none', 'tone_jamming'}
    q = p; q.active_threat = t{1};
    evalc('build_threat_model(q)');
    set_link_snr(mdl, 6 + 10*log10(q.bits_per_symbol) - 10*log10(q.sps), q);
    g = []; dd = [];
    for r = 1:2
        link_seed(mdl, 2100 + r, 160);
        F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(9 * q.frame_duration)), q, 20);
        verifyEqual(tc, numel(F.mmse_pred), F.nf);
        g = [g, F.mmse_pred(2:end)]; dd = [dd, F.mmse_gain(2:end)]; %#ok<AGROW>
    end
    G.(t{1}) = [median(g), median(dd)];
end
q = p; q.active_threat = 'none'; q.tdl = true; q.tdl_random = true; q.k_random = true; q.corr_random = true;
evalc('build_threat_model(q)');
set_link_snr(mdl, 15 + 10*log10(q.bits_per_symbol) - 10*log10(q.sps), q);
g = [];
for r = 1:8
    link_seed(mdl, 2110 + r, 160);
    F = extract_closed_loop_frames(sim(mdl, 'StopTime', num2str(9 * q.frame_duration)), q, 20);
    g = [g, F.mmse_pred(2:end)]; %#ok<AGROW>
end
close_system(mdl, 0);
verifyLessThan(tc, abs(G.none(1)), 1.5);
verifyLessThan(tc, abs(median(g)), 1.5);
verifyLessThanOrEqual(tc, mean(g >= C.rule_mmse_db), 0.05);
verifyGreaterThan(tc, G.tone_jamming(1), C.rule_mmse_db + 6);
verifyGreaterThan(tc, G.tone_jamming(1), G.tone_jamming(2) + 6);
end

function test_mmse_predict_search(tc)
% Where MMSE reads no SINR above 0 dB at the receiver's arrival and frequency, mmse_predict
% measures the frame where the MMSE receiver would acquire it: with the receiver's arrival
% 2 symbols off (a fractional arrival, Eb/N0 -3 dB), the arrival of the highest MMSE SINR
% of the window as each candidate measures on its own; with a 30 dB tone and the receiver's
% frequency 3 pilot alias steps off, our signal's frequency. One frame with the previous one
% as the filter's memory reads what the run reads (KPI 7 times that call).
p = base_params(); C = decision_config(); rng(7);
TM = round(p.timing_max_sym * p.sps); fp = p.symbol_rate / (p.pilot_block + p.pilot_every);
nf = 12; tau = 2 + 4 * rand(1, nf);
y = synth_frames(p, -3, tau, zeros(1, nf), -Inf);
sy = [round(tau) + 2 * p.sps; zeros(1, nf)];
[G, D] = mmse_predict(y, p, sy);
c = nan(TM + 1, nf);
for d = 0:TM
    [~, Dd] = mmse_predict(y, p, [d * ones(1, nf); zeros(1, nf)]);
    v = ~Dd.search; c(d + 1, v) = Dd.mmse_db(v);
end
verifyTrue(tc, all(D.search));
verifyLessThan(tc, abs(D.arrival - tau), 1);
verifyGreaterThan(tc, D.mmse_db, max(c, [], 1) - 0.3);
for k = 2:nf
    s2 = sy(:, k-1:k); s2(:, 1) = NaN;
    g2 = mmse_predict(y(:, :, k-1:k), p, s2);
    verifyTrue(tc, isnan(g2(1)));
    verifyEqual(tc, g2(2), G(k), 'AbsTol', 1e-9);
end
fo = 1e3 * (rand(1, nf) - 0.5);
y = synth_frames(p, 6, tau, fo, 30);
[G, D] = mmse_predict(y, p, [round(tau); fo - 3 * fp]);
verifyLessThan(tc, abs(fo - 3 * fp + D.df_hz - fo), fp / 4);
verifyLessThan(tc, abs(D.arrival - tau), 1);
verifyGreaterThan(tc, median(G), C.rule_mmse_db + 6);
end

function y = synth_frames(p, eb, tau, fo, jsr)
% Frames of our signal at arrival tau [samples, fractional] and frequency fo [Hz] on a
% Rician K 10 dB channel from 10 deg, every antenna's noise at Eb/N0 eb, and a tone jsr dB
% above our signal at 37 kHz from -40 deg (none: -Inf); samples x antennas x frames.
L = frame_layout(p); ns = L.air * p.sps; na = p.n_rx; nf = numel(tau);
h = rcosdesign(p.rolloff, p.filter_span, p.sps, 'sqrt');
t = (0:ns-1)' / (p.symbol_rate * p.sps); m = 2 * ns; k = (0:m-1)'; fr = (k - m * (k >= m / 2)) / m;
y = complex(zeros(ns, na, nf));
for f = 1:nf
    sym = L.tmpl; sym(L.idx_data) = exp(1j * pi / 4 * (2 * randi([0 3], L.n_data, 1) + 1));
    x = zeros(ns, 1); x(1:p.sps:end) = sym;
    x = ifft(fft(filter(h, 1, x), m) .* exp(-1j * 2*pi * fr * tau(f)));
    x = x(1:ns) .* exp(1j * 2*pi * fo(f) * t);
    a = sqrt(10/11) * exp(1j * (pi * (0:na-1) * sind(10) + 2*pi * rand)) + sqrt(1/22) * (randn(1, na) + 1j * randn(1, na));
    y(:, :, f) = x * a + sqrt(1 / 10^((eb + 3.01) / 10) / 2) * (randn(ns, na) + 1j * randn(ns, na));
    if isfinite(jsr)
        y(:, :, f) = y(:, :, f) + sqrt(10^(jsr / 10) / p.sps) * exp(1j * (2*pi * 37e3 * t + 2*pi * rand)) * ...
            exp(1j * pi * (0:na-1) * sind(-40));
    end
end
end

function test_latency_times_predictor(tc)
% KPI 7 times the predicted MMSE gain in the cycle: frame k on every antenna as the
% combiner sees it, frame k - 1 only the filter's memory; the observation reads its value.
% The cycle (lat_cycle.m) is timed per chain; the deployed total is its components' sum.
src = fileread(which('measure_latency')); cyc = fileread(which('lat_cycle'));
verifyNotEmpty(tc, strfind(cyc, 't0 = tic; g = mmse_predict(x.iqa, S.p0, x.sy); t_pred = toc(t0);'));
verifyNotEmpty(tc, strfind(src, 'if k > 1, s2(:, 1) = NaN; end'));
verifyNotEmpty(tc, strfind(cyc, 'obs.mmse_pred = g(end);'));
verifyNotEmpty(tc, strfind(cyc, 't = [t_spec, t_feat, t_pred, t_det, t_pol, toc(w0)];'));
verifyNotEmpty(tc, strfind(src, 'tot = @(x) sum(x(:, 1:5), 2);'));
verifyNotEmpty(tc, strfind(src, 'tot_dep = tot(T.(dsel).dep);'));
end

function test_policy_mmse_pred(tc)
% The rule nulls on the predicted MMSE gain of the frame's known symbols (obs.mmse_pred),
% not on the detector's decision-directed mmse_gain, at PP.rule_mmse_db when the pools set
% it (C.rule_mmse_db otherwise; no prediction: not separable); the agent's state reads the
% same value (0 dB without one); the pools carry it frame by frame to the observation.
A = policy_actions(); C = decision_config(); cls = {'none', 'jamming'};
na = find(strcmp(A, 'no_action'));
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', -Inf, 'confirm', [2 2], 'alarm_mode', 'class');
o = struct('probs', [0 1], 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
o.feat(feature_index('log_ber')) = -1; o.feat(feature_index('mmse_gain')) = 20;
x = o; x.mmse_pred = 0;
verifyEqual(tc, A{rule_cycles(x, PP, na)}, 'channel_switch');
x.mmse_pred = C.rule_mmse_db;
verifyEqual(tc, A{rule_cycles(x, PP, na)}, 'channel_switch+spatial_diversity');
P2 = PP; P2.rule_mmse_db = C.rule_mmse_db + 3;
verifyEqual(tc, A{rule_cycles(x, P2, na)}, 'channel_switch');
verifyEqual(tc, A{rule_cycles(o, PP, na)}, 'channel_switch');
verifyEqual(tc, rule_based_policy('jamming', false, 7, [], [], [], [], 8), 'channel_switch');
verifyEqual(tc, rule_based_policy('jamming', false, 8, [], [], [], [], 8), 'channel_switch+spatial_diversity');
verifyEqual(tc, rule_based_policy('jamming', false, NaN), 'channel_switch');
verifyEqual(tc, C.rule_mmse_db, 6);
mem = policy_monitor('init', 1, numel(A));
x.mmse_pred = 13.5; mem = policy_monitor('update', mem, x, PP, na);
verifyEqual(tc, mem.hist(numel(cls) + 9, 1, 1), 13.5);
mem = policy_monitor('update', mem, o, PP, na);
verifyEqual(tc, mem.hist(numel(cls) + 9, 1, 1), 0);
nA = numel(A); fn = link_features('names'); n = 20;
PL = struct('actions', {A}, 'scen', {{'none'}}, 'ebno', 9, 'runs', {{101}}, 'F_SUB', n, 'classes', {cls}, ...
    'feat_names', {fn}, 'maha_thr', 0, 'clean', 1e-6, 'clean_fer', 0, 'gp', ones(1, nA), 'bw', ones(1, nA), ...
    'pw', ones(1, nA), 'sps', 4, 'bps', 2);
PL.pools = cell(1, 1, nA, 1);
for a = 1:nA
    PL.pools{1, 1, a, 1} = struct('ber', zeros(n, 1), 'fer', zeros(n, 1, 'single'), 'run', 101 * ones(n, 1), ...
        'probs', repmat([1 0], n, 1), 'maha', ones(n, 1), 'feat', [(1:n)', zeros(n, numel(fn) - 1)], 'act', zeros(n, 1), ...
        'mmse_pred', single(100 + (1:n)'));
end
K = link_env('tables', PL);
spec = struct('scn', 1, 's', 1, 'onset', 3, 'follow', false, 'fdelay', 0, 'unk', false, 'T', 10, 'r', 1);
[E, ob] = link_env('reset', PL, K, spec, 1, RandStream('mt19937ar', 'Seed', 1));
verifyEqual(tc, ob.mmse_pred, 100 + ob.feat(1));
[~, ~, ob] = link_env('step', E, PL, K, na);
verifyEqual(tc, ob.mmse_pred, 100 + ob.feat(1));
src = fileread(which('pool_cell'));
verifyNotEmpty(tc, strfind(src, 'Q.mmse_pred = [Q.mmse_pred; single(F.mmse_pred(v)'')];'));
verifyNotEmpty(tc, strfind(fileread(which('rekey_pools')), '''bch'', ''mmse_pred'', ''probs3''};   % pool_cell.m'));
end

function a = rule_cycles(o, PP, na)
% The rule's configuration after four cycles of the same observation from no_action.
mem = []; a = na;
for k = 1:4, [a, mem] = policy_decide('rule', o, a, mem, PP, []); end
end

%% ---------- the monitor, the drop alarm, the decision layer's settings and the KPI readings ----------
function test_a6_stamp_required(tc)
% B1 splits only spectrograms the guarded A6 built (spec.meta.frames_checked, written after
% its per-frame guards) and not older than their dataset; A6 names repair_align for a
% dataset of the layout from before align_gcs.
src = fileread(which('extract_spectrograms'));
verifyNotEmpty(tc, strfind(src, 'spec.meta.frames_checked = true;'));
src = fileread(which('prepare_data'));
verifyNotEmpty(tc, strfind(src, 'checked_a6(sp0, ''data/spectrograms.mat'', ''data/dataset.mat'');'));
verifyNotEmpty(tc, strfind(src, 'checked_a6(sp0, [''data/spectrograms_fresh'' sfx ''.mat''], [''data/dataset_fresh'' sfx ''.mat'']);'));
d = fullfile(tc.TestData.tmp, 'b1_stamp'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
spec = struct('fold', [1; 5; 6], 'meta', struct('temporal_window', 10));      % built before the stamp
save('data/spectrograms.mat', 'spec', '-v7.3');
verifyError(tc, @() run_script('prepare_data'), 'prepare_data:stale');
spec.meta.frames_checked = true; save('data/spectrograms.mat', 'spec', '-v7.3');
dataset = struct('run', 1); save('data/dataset.mat', 'dataset');
java.io.File(fullfile(d, 'data', 'dataset.mat')).setLastModified(java.lang.System.currentTimeMillis() + 60e3);   % a newer dataset
verifyError(tc, @() run_script('prepare_data'), 'prepare_data:stale');
n = 4;
dataset = struct('iq', {num2cell(rand(2, n), 1)}, 'run', ones(n, 1), 'label', ones(n, 1), 'align', rand(2 * n, 1), ...
    'meas', struct('align', rand(2 * n, 1)), 'meta', struct());
save('data/dataset.mat', 'dataset', '-v7.3');
params = base_params(); save('params.mat', 'params');
verifyError(tc, @() run_script('extract_spectrograms'), 'extract_spectrograms:align');
end

function run_script(name)
% A pipeline script run in a function's workspace, as run_stage.m runs it.
run(name);
end

function test_kpi1_file(tc)
% KPI 1 is read on the third test set when its reading exists (measure_all_kpis.m), and the
% dashboard, the console, the GUI bundle and the weak points show the same set.
d = fullfile(tc.TestData.tmp, 'kpi1file'); mkdir(fullfile(d, 'results'));
c0 = cd(d); back = onCleanup(@() cd(c0));
verifyEqual(tc, kpi1_set(), 'fresh3');                                % deployed: the fourth set, missing shows as missing
verifyEqual(tc, kpi1_file('eval_detector_metrics'), 'results/eval_detector_metrics_fresh3.mat');
fid = fopen('kpi1_set.m', 'w'); fprintf(fid, 'function s = kpi1_set()\ns = ''fresh2'';\nend\n'); fclose(fid);
rehash; shadow = onCleanup(@() remove_shadow(fullfile(d, 'kpi1_set.m')));   % before the deploy: the third set
verifyEqual(tc, kpi1_file('eval_detector_metrics'), 'results/eval_detector_metrics.mat');
x = 1; save('results/eval_detector_metrics_fresh2.mat', 'x');
verifyEqual(tc, kpi1_file('eval_detector_metrics'), 'results/eval_detector_metrics_fresh2.mat');
verifyEqual(tc, kpi1_file('detector_predictions'), 'results/detector_predictions.mat');
clear shadow
for f = {'measure_all_kpis', 'build_kpi_dashboard', 'demo_gui'}
    verifyNotEmpty(tc, strfind(fileread(which(f{1})), 'kpi1_file(''eval_detector_metrics'')'), f{1});
end
verifyNotEmpty(tc, strfind(fileread(which('analyze_weak_points')), 'kpi1_file(''detector_predictions'')'));
verifyNotEmpty(tc, strfind(fileread(which('export_gui_bundle')), '''results/eval_detector_metrics_fresh2.mat'''));
verifyNotEmpty(tc, strfind(fileread(which('build_kpi_dashboard')), 'set_txt(Md.metrics)'));
end

function test_decision_settings(tc)
% The settings train_dqn.m chose on validation reach every reader through
% decision_settings.m: the deployed DQN's (dec), or the monitor an agent saved before dec;
% an empty drop threshold keeps the pools'; the rule fallback's own through policy_decide's
% opt.monitor; the edge map's check flights, the console and the 3D view alike; the
% deployed policy's stamp follows them.
PP = struct('alarm_mode', 'class', 'confirm', [2 2], 'drop_db', 4, 'maha_thr', -1);
S = struct('alarm_mode', 'class_drop', 'confirm', [3 3], 'drop_db', [], 'maha_thr', -2, 'unk_mode', 'nonhostile', ...
    'rule_mmse_db', 7.5, 'rule_slot', false, 'rule_dwell', 'group', 'esc_drop', true, 'confirm_sweep', [2 6], 'unk_retain', 0.99);
X = decision_settings(PP, S);
verifyEqual(tc, {X.alarm_mode, X.confirm, X.drop_db, X.maha_thr, X.unk_mode, X.rule_mmse_db, X.rule_slot, X.rule_dwell, ...
    X.esc_drop, X.confirm_sweep, X.unk_retain}, {'class_drop', [3 3], 4, -2, 'nonhostile', 7.5, false, 'group', true, [2 6], 0.99});
Q = struct('confirm', [4 5], 'alarm_mode', 'class_cusum', 'drop_db', 36, 'maha_thr', -3);      % an agent saved before dec
X = decision_settings(PP, Q);
verifyEqual(tc, {X.confirm, X.alarm_mode, X.drop_db, X.maha_thr}, {[4 5], 'class_cusum', 36, -3});
Q.dec = S; X = decision_settings(PP, Q); verifyEqual(tc, {X.rule_mmse_db, X.drop_db}, {7.5, 4});
verifyEqual(tc, decision_settings(struct('confirm_sweep', [2 6]), struct('confirm_sweep', [])).confirm_sweep, []);
for f = {'evaluate_policies', 'experiment_unknown_threat', 'experiment_combo_generalization', 'measure_latency'}
    src = fileread(which(f{1}));
    verifyNotEmpty(tc, regexp(src, 'PPm? = decision_settings\(PPm?, Q\);', 'once'), f{1});
    verifyNotEmpty(tc, strfind(src, '''dec'''), f{1});
end
src = src_of('edge_map');
verifyNotEmpty(tc, strfind(src, 'MON = Q; if strcmp(Q.deployed, ''rule_sel''), MON = Q.rule_sel; end'));
verifyNotEmpty(tc, strfind(src, 'PP = decision_settings(PP, MON);'));
verifyNotEmpty(tc, strfind(src, 'CK = decision_settings(CK, PP);'));
for f = {'demo_gui', 'v3d_engine'}
    src = fileread(which(f{1}));
    verifyNotEmpty(tc, regexp(src, 'decision_settings\((env\.)?PP, Q\)', 'once'), f{1});
    verifyNotEmpty(tc, strfind(src, '''maha_thr'', ''dec'''), f{1});
end
verifyNotEmpty(tc, strfind(src_of('demo_gui'), 'ui.thrSlider.Value = env.unk_retain;'));
verifyNotEmpty(tc, strfind(fileread(which('policy_decide')), 'PP = decision_settings(PP, opt.monitor);'));
Q = struct('deployed', 'dqn_esc', 'alarm_mode', 'class_drop', 'confirm', [2 2], 'drop_db', 4, 'det_id', 'x', 'maha_thr', -1, 'dec', S);
s1 = policy_stamp(Q); Q.dec.rule_mmse_db = 9;
verifyNotEqual(tc, policy_stamp(Q), s1);
end

function test_architecture_monitor_stated(tc)
% B3a states the deployed monitor (the fused class, or with the latched cause), labels the
% latch column not deployed when it is off, latches each validation fold at a threshold
% chosen on the other folds (out of fold, as select_fusion.m), and reads the fusion with its
% own further columns and target rule.
src = fileread(which('compare_architectures'));
verifyNotEmpty(tc, strfind(src, 'Deployed monitor: %s'));
verifyNotEmpty(tc, strfind(src, 'tf = fold_thresholds(sp.val, yv_cyc, cls_names, runs, fold_of_run);'));
verifyNotEmpty(tc, strfind(src, 'latch_runs(pc(m, :), va.run(m), va.pos(m), va.gain_ant(m, :), classes, tf(k));'));
verifyNotEmpty(tc, strfind(src, '''fused+latch (not deployed)'''));
verifyNotEmpty(tc, strfind(src, 'fusion_target(yv_cyc, sp.val.run, sp.val.pos, FZ.N, cls_names, FZ.FM)'));
verifyNotEmpty(tc, strfind(src, 'fuse_classes(''windows'', va, P, N, cues)'));
end

function test_window_cues_extra(tc)
% The fusion's further columns (window_cues.m 'extra'): each gap's crest and spread over its
% own floor p10 against thresholds from clean gaps (cfar), and the branch isolated by its own
% step (iso); a fusion without them keeps its row; the closed loop's monitor builds the same
% row as fuse_classes.m with them.
nm = idle_summary('names'); ci = @(s) find(strcmp(nm, s)); nF = numel(link_features('names'));
E = 2; n = 4; nr = 3; Iw = nan(E, numel(nm), n);
for e = 1:E
    for k = 1:n
        v = zeros(1, numel(nm)); v(ci('gap_ms')) = 10; v(ci('p10')) = 1; v(ci('p90')) = 1.5; v(ci('max')) = 2;
        if e == 2 && k >= 3, v(ci('max')) = 7; v(ci('p90')) = 4; end   % a weak emitter's crest over the gap's floor
        Iw(e, :, k) = v;
    end
end
opt = struct('cfar', [1.5 1 0.9], 'iso', false);
verifyEqual(tc, window_cues('extra', zeros(E, nr, n), zeros(E, nF, n), Iw, opt), [0 0 0.1 0; 0.5 0.5 2.6 1], 'AbsTol', 1e-12);
verifyEqual(tc, window_cues('extra_names', opt), {'cf_crest_hi', 'cf_spread_hi', 'cf_crest_ex', 'cf_crest_now'});
verifyEmpty(tc, window_cues('extra_names', []));
G = zeros(1, nr, 8); G(1, 2, 5:8) = -10; G(1, 3, :) = -12;           % antenna 2 steps down 10 dB; antenna 3 weakest by its mean
x = window_cues('extra', G, zeros(1, nF, 8), [], struct('iso', true, 'cfar', []));
verifyEqual(tc, x, [10 / 0.5 / sqrt(0.5), 10, 10 / 0.5 / sqrt(0.5), 0], 'AbsTol', 1e-9);
% the fusion's row with them, and the monitor's
rs = RandStream('mt19937ar', 'Seed', 5); n = 12; Nf = 4;
cls = {'none', 'antenna_fault', 'airframe_shadowing'}; A = policy_actions(); na = find(strcmp(A, 'no_action'));
P = rand(rs, n, 3); P = P ./ sum(P, 2); Fr = randn(rs, n, nF); I = 2 * rand(rs, n, numel(nm)); I(:, ci('gap_ms')) = 10; I(1, :) = NaN;
Gn = randn(rs, n, nr); Gn(7:end, 1) = Gn(7:end, 1) - 8;
S = struct('run', ones(n, 1), 'pos', (1:n)', 'gain_ant', Gn, 'feats_raw', Fr, 'feat_names', {link_features('names')}, 'idle', I);
cues = struct('cfar', [1 0.5 0.4], 'iso', true);
Zx = fuse_classes('windows', S, P, Nf, cues);
verifyEqual(tc, Zx, [fuse_classes('windows', S, P, Nf), fuse_classes('extra', S, Nf, cues)]);
verifyEqual(tc, fuse_classes('windows', S, P, Nf, fuse_classes('cues', struct('W', 1))), fuse_classes('windows', S, P, Nf));
nZ = size(Zx, 2);
FM = struct('W', 0.1 * randn(rs, nZ + 1, 3), 'mu', zeros(1, nZ), 'sd', ones(1, nZ), 'C', 3, 'lambda', 0, 'cues', cues);
verifyEqual(tc, fuse_classes('cues', FM), cues);
pc = fuse_classes('apply', FM, Zx);
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'fuse', FM, 'fuse_N', Nf);
m = policy_monitor('init', 1, numel(A));
for k = 1:n
    obs = struct('probs', P(k, :), 'unknown', false, 'feat', Fr(k, :), 'cfg_link', na, 'gant', Gn(k, :), 'idle', I(k, :));
    [m, M] = policy_monitor('update', m, obs, PP, na); m = policy_monitor('change', m, false);
    verifyEqual(tc, M.probs, pc(k, :), 'AbsTol', 1e-10);
end
verifyNotEmpty(tc, strfind(fileread(which('fused_class')), 'fuse_classes(''windows'', S, pf, N, fuse_classes(''cues'', FM))'));
verifyNotEmpty(tc, strfind(fileread(which('det_frames')), 'fuse_classes(''cues'', PP.fuse)'));
end

function test_branch_evidence_cues(tc)
% A lost branch's evidence (window_cues.m 'extra'): the linear-power GLR follows the antenna
% that steps, not the one weakest by its mean (an airframe's static loss); the K and spread
% cues are taken after its step, and over the whole window on the weakest antenna where no
% antenna drops (then the base columns); the held reference (branch_ref.m) keeps the level
% before a step and takes back a passing dip; the monitor builds the same row as fuse_classes.m.
nF = numel(link_features('names')); nr = 3; n = 8;
rs = RandStream('mt19937ar', 'Seed', 7);
G = 0.3 * randn(rs, 1, nr, n); G(1, 2, 5:8) = G(1, 2, 5:8) - 10; G(1, 3, :) = G(1, 3, :) - 12;
o = struct('glr', true, 'post', true, 'iso', true);
verifyEqual(tc, window_cues('extra_names', o), {'iso_t', 'iso_db', 'iso_margin', 'iso_agree', 'gl_llr', 'gl_db', ...
    'gl_age', 'gl_margin', 'gl_phi', 'ps_k_weak', 'ps_k_strong', 'ps_k_contrast', 'ps_sd_weak', 'ps_sd_contrast', 'ps_n'});
x = window_cues('extra', G, zeros(1, nF, n), [], o);
P = 10 .^ (reshape(G, nr, n) / 10);
r = P(2, :) ./ mean(P([1 3], :), 1); m1 = mean(r(1:4)); m2 = mean(r(5:8)); m = mean(r);
phi = branch_ref('eff', reshape(P, 1, nr, n));
verifyEqual(tc, x(5), phi * (8 * log(m) - 4 * log(m1) - 4 * log(m2)), 'RelTol', 1e-9);   % antenna 2's split at cycle 5
verifyEqual(tc, x([6 7 9]), [10 * log10(m1 / m2), 4, phi], 'AbsTol', 1e-9);
verifyGreaterThan(tc, x(8), 0);
verifyEqual(tc, x(4), 0);                                        % iso's step is not the weakest antenna by its mean
K = @(p) min(max(10 * log10(max(sqrt(max(mean(p)^2 - std(p, 1)^2, 0)) / max(mean(p) - sqrt(max(mean(p)^2 - std(p, 1)^2, 0)), eps), 1e-2)), -20), 30);
ko = mean([K(P(1, 5:8)), K(P(3, 5:8))]);
g = reshape(G, nr, n); sd = std(g(:, 5:8), 0, 2);
verifyEqual(tc, x(10:15), [K(P(2, 5:8)), ko, K(P(2, 5:8)) - ko, sd(2), sd(2) - mean(sd([1 3])), 0.5], 'AbsTol', 1e-9);
G0 = repmat([-1 -4 -2], 1, 1, 6);                                 % no antenna drops: the base columns
x0 = window_cues('extra', G0, zeros(1, nF, 6), [], struct('post', true, 'glr', true));
xb = window_cues(G0, zeros(1, nF, 6), []);
verifyEqual(tc, x0(1:5), [0 0 0 0 1]);
verifyEqual(tc, x0([7 8 9 10]), xb([1 2 3 4]), 'AbsTol', 1e-12);
verifyEqual(tc, x0(11), 1);
% the held reference: a step of 10 dB on antenna 1 at cycle 11 is held out of it, a one-cycle
% dip at cycle 5 on antenna 3 is taken back
T = 30; Gs = 0.2 * randn(rs, T, nr); Gs(11:end, 1) = Gs(11:end, 1) - 10; Gs(5, 3) = Gs(5, 3) - 10;
H = branch_ref('run', Gs);
verifyEqual(tc, branch_ref('names'), {'br_w', 'br_db', 'br_len', 'br_nref'});
verifyEqual(tc, H(1:3, :), zeros(3, 4) + [0 0 0 1/10; 0 0 0 2/10; 0 0 0 3/10], 'AbsTol', 1e-12);   % the reference being built
verifyEqual(tc, H(10, 4), 0.9);                                 % antenna 3's dip at cycle 5 joins no other reference
verifyGreaterThan(tc, H(14, 1), H(12, 1));
verifyEqual(tc, H(14:end, 3), (4:T - 10)');                       % the cycles under test since the step
verifyEqual(tc, H(end, 2), 10, 'AbsTol', 1);
verifyEqual(tc, H(end, 4), 0.9);
st = branch_ref('init', 1, nr);
for t = 1:T, [st, h] = branch_ref('step', st, Gs(t, :)); verifyEqual(tc, h, H(t, :), 'AbsTol', 1e-12); end
R = reshape(st.R(1, 1, :), 1, []); R = R(~isnan(R));
verifyLessThan(tc, max(abs(10 * log10(R / mean(R)))), 2);        % antenna 1's reference keeps the level before its step
st = branch_ref('init', 1, nr);
for t = 1:8, st = branch_ref('step', st, Gs(t, :)); end
verifyEqual(tc, sum(~isnan(st.R(1, 3, :))), 8);                  % the dip's cycle joined antenna 3's reference
verifyLessThan(tc, min(reshape(st.R(1, 3, :), 1, [])), 0.2);
verifyEqual(tc, branch_ref('eff', ones(1, nr, 3)), 1);
pv = reshape(repmat(1:10, nr, 1), 1, nr, 10);                    % a slow fade repeats from cycle to cycle
verifyLessThan(tc, branch_ref('eff', pv), 0.3);
% phi fixed at 1 (opt.phi1): the GLR unscaled, no gl_phi, the other columns unchanged; the
% held CUSUM steps unscaled, cycle by cycle as in the batch run
o1 = o; o1.phi1 = true;
verifyEqual(tc, window_cues('extra_names', o1), setdiff(window_cues('extra_names', o), {'gl_phi'}, 'stable'));
x1 = window_cues('extra', G, zeros(1, nF, n), [], o1);
verifyEqual(tc, x1(5), 8 * log(m) - 4 * log(m1) - 4 * log(m2), 'RelTol', 1e-9);
verifyEqual(tc, x1([1:4 6 7 9:14]), x([1:4 6 7 10:15]), 'AbsTol', 1e-9);
Gf = 10 * log10(reshape(repmat((1:30)', 1, nr), 30, nr)); Gf(20:end, 2) = Gf(20:end, 2) - 10;   % a slow fade, then a step
H0 = branch_ref('run', Gf); H1 = branch_ref('run', Gf, true);
verifyEqual(tc, branch_ref('run', Gf, false), H0);
verifyGreaterThan(tc, max(abs(H1(:, 1) - H0(:, 1))), 0);
st = branch_ref('init', 1, nr, true);
for t = 1:30, [st, h] = branch_ref('step', st, Gf(t, :)); verifyEqual(tc, h, H1(t, :), 'AbsTol', 1e-12); end
% the fusion's row with every column, and the monitor's
nm = idle_summary('names'); ci = @(s) find(strcmp(nm, s));
n = 14; Nf = 5; cls = {'none', 'antenna_fault', 'airframe_shadowing'}; A = policy_actions(); na = find(strcmp(A, 'no_action'));
Pm = rand(rs, n, 3); Pm = Pm ./ sum(Pm, 2); Fr = randn(rs, n, nF); I = 2 * rand(rs, n, numel(nm)); I(:, ci('gap_ms')) = 10;
Gn = randn(rs, n, nr); Gn(8:end, 2) = Gn(8:end, 2) - 9;
S = struct('run', ones(n, 1), 'pos', (1:n)', 'gain_ant', Gn, 'feats_raw', Fr, 'feat_names', {link_features('names')}, 'idle', I);
cues = struct('cfar', [1 0.5 0.4], 'iso', true, 'glr', true, 'held', true, 'post', true);
Zx = fuse_classes('windows', S, Pm, Nf, cues);
X = fuse_classes('extra', S, Nf, cues);
verifyEqual(tc, Zx, [fuse_classes('windows', S, Pm, Nf), X]);
verifyEqual(tc, X(:, end - 3:end), branch_ref('run', Gn));
nZ = size(Zx, 2);
FM = struct('W', 0.1 * randn(rs, nZ + 1, 3), 'mu', zeros(1, nZ), 'sd', ones(1, nZ), 'C', 3, 'lambda', 0, 'cues', cues, ...
    'latch', false);                                             % the monitor's class is the fused class (as deployed)
pc = fuse_classes('apply', FM, Zx);
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'fuse', FM, 'fuse_N', Nf);
m = policy_monitor('init', 1, numel(A));
for k = 1:n
    obs = struct('probs', Pm(k, :), 'unknown', false, 'feat', Fr(k, :), 'cfg_link', na, 'gant', Gn(k, :), 'idle', I(k, :));
    [m, M] = policy_monitor('update', m, obs, PP, na); m = policy_monitor('change', m, false);
    verifyEqual(tc, M.probs, pc(k, :), 'AbsTol', 1e-10);
end
cues1 = cues; cues1.phi1 = true;                                % the same row with phi fixed at 1
X1 = fuse_classes('extra', S, Nf, cues1); Zx1 = fuse_classes('windows', S, Pm, Nf, cues1);
verifyEqual(tc, size(X1, 2), size(X, 2) - 1);
verifyEqual(tc, X1(:, end - 3:end), branch_ref('run', Gn, true));
FM1 = FM; FM1.cues = cues1; FM1.W = FM.W([1:nZ - 11, nZ - 9:end], :); FM1.mu = zeros(1, nZ - 1); FM1.sd = ones(1, nZ - 1);
pc1 = fuse_classes('apply', FM1, Zx1); PP1 = PP; PP1.fuse = FM1;
m = policy_monitor('init', 1, numel(A));
for k = 1:n
    obs = struct('probs', Pm(k, :), 'unknown', false, 'feat', Fr(k, :), 'cfg_link', na, 'gant', Gn(k, :), 'idle', I(k, :));
    [m, M] = policy_monitor('update', m, obs, PP1, na); m = policy_monitor('change', m, false);
    verifyEqual(tc, M.probs, pc1(k, :), 'AbsTol', 1e-10);
end
verifyTrue(tc, isfield(m.br, 'phi1'));
verifyError(tc, @() window_cues('extra', G, zeros(1, nF, 8), [], struct('held', true)), ?MException);
m0 = policy_monitor('init', 1, numel(A));                         % a fusion without the held columns keeps no state
PP.fuse = rmfield(FM, 'cues'); PP.fuse.W = 0.1 * randn(rs, numel(fuse_classes('windows', S, Pm, Nf)) / n + 1, 3);
PP.fuse.mu = zeros(1, size(PP.fuse.W, 1) - 1); PP.fuse.sd = ones(1, size(PP.fuse.W, 1) - 1);
m0 = policy_monitor('update', m0, struct('probs', Pm(1, :), 'unknown', false, 'feat', Fr(1, :), 'cfg_link', na, ...
    'gant', Gn(1, :), 'idle', I(1, :)), PP, na);
verifyFalse(tc, isfield(m0, 'br'));
end

function test_fusion_adopt_rules(tc)
% The adoption rules of the fusion's further columns (fusion_adopt.m, select_fusion.m): a
% lost branch's evidence only with antenna_fault and macro-F1 gains (lower bounds > 0), no
% loss of airframe_shadowing beyond its interval, none at K <= 0 dB, no rise of the clean
% frames read as a threat or a lost branch; the paired bootstrap reads its own sums.
z = [0 -1 1];
d = struct('all', [0.3 0.1 0.5], 'above', [0.3 0.1 0.5], 'cl', z, 'lb', z, 'fault', [2 0.5 3.5], 'shad', z, ...
    'fault_low', z, 'shad_low', z);
verifyTrue(tc, fusion_adopt('branch', d));
for f = {'all', 'above', 'fault'}
    e = d; e.(f{1}) = [0.3 -0.1 0.5]; verifyFalse(tc, fusion_adopt('branch', e), f{1});
end
for f = {'shad', 'fault_low', 'shad_low'}
    e = d; e.(f{1}) = [-2 -3 -0.5]; verifyFalse(tc, fusion_adopt('branch', e), f{1});
end
for f = {'cl', 'lb'}
    e = d; e.(f{1}) = [0.5 0.1 0.9]; verifyFalse(tc, fusion_adopt('branch', e), f{1});
end
c = struct('all', [0.2 0.05 0.4], 'above', [0 -0.05 0.1], 'cl', z);
verifyTrue(tc, fusion_adopt('cfar', c));
no = d; no.fault = [0 -1 1];
G = {[], c, no, d, no, no, no};
[p, bs] = fusion_adopt('choose', G); verifyEqual(tc, [p bs], [0 4]);
verifyEqual(tc, fusion_adopt('combo', G, bs, d), 8);             % both rules hold for the combination
db = d; db.fault = [0.1 -0.2 0.5];
verifyEqual(tc, fusion_adopt('combo', G, bs, db), 4);            % else the single one with the larger gain
G{2} = struct('all', [0.2 -0.05 0.4], 'above', [0 0 0], 'cl', z);
[p, bs] = fusion_adopt('choose', G); verifyEqual(tc, [p bs], [4 4]);
G{4} = no; verifyEqual(tc, fusion_adopt('choose', G), 1);
cls = {'none', 'antenna_fault', 'airframe_shadowing'};
yt = [1 1 2 2 3 3 1 2]'; ya = [1 2 1 2 3 1 1 2]'; run = [1 1 2 2 3 3 4 4]';
B = fusion_adopt('boot', run, 50, 5);
r = fusion_adopt('paired', yt, ya, yt, true(8, 1), false(8, 1), cls, B);
f1 = @(y, c) 2 * sum(y == c & yt == c) / (sum(y == c) + sum(yt == c));
verifyEqual(tc, r.fault(1), 100 * (1 - f1(ya, 2)), 'AbsTol', 1e-9);
verifyEqual(tc, r.shad(1), 100 * (1 - f1(ya, 3)), 'AbsTol', 1e-9);
verifyEqual(tc, r.lb(1), -100 * 1 / 3, 'AbsTol', 1e-9);              % one of the three clean frames was read as a fault
verifyEqual(tc, r.cl(1), -100 * 1 / 3, 'AbsTol', 1e-9);
end

function test_fusion_pick_deploy(tc)
% With FUSION_REV and FUSION_FIT = 'enlarged' select_fusion.m deploys the design the d91
% measurement adopted (fusion_pick.m) as measured, never choosing again: its N and lambda,
% the deployed target rule, no cfar, the latch off as measured; it stops unless the adoption
% rule holds for it on its own fit set, and records the pick and the revision id that B3r
% checks (fusion_rev_id.m); FUSION_PICK overrides the pick only on the validation fit.
P = fusion_pick();
verifyEqual(tc, P.name, 'branch evidence, phi = 1');                 % docs/d91_fuse.md section 12
verifyEqual(tc, [P.N P.lambda], [12 1e-3]);
verifyEqual(tc, P.target_age, 'N');
verifyEmpty(tc, P.cues.cfar);
verifyTrue(tc, P.cues.iso && P.cues.glr && P.cues.held && P.cues.post);
verifyTrue(tc, isfield(P.cues, 'phi1') && P.cues.phi1);
verifyClass(tc, P.latch, 'logical');
verifyFalse(tc, P.latch);                                % the measured state (m_all.m, latch 0)
dp = P; dp.check = struct('all', [0 0 0]); dp.check.latch_val = struct('macro_f1_latched', 0.9, 'macro_f1_fused', 0.91);
verifyTrue(tc, isequal(rmfield(dp, 'check'), fusion_pick()));   % a deployed_pick built as B2F builds it passes the planned guard (section 7); the guard's own test lands with it
verifyEqual(tc, fusion_rev_id('enlarged', fusion_pick('')), 'd91_branch_evidence_enlarged');      % the d91 pick's, whatever EXT holds
verifyEqual(tc, fusion_rev_id('validation', fusion_pick('')), 'd91_branch_evidence_validation');
verifyError(tc, @() fusion_rev_id('test'), 'fusion_rev_id:fit');
src = fileread(which('select_fusion'));
for t = {'ENL = REV && exist(''FUSION_FIT'', ''var'') && strcmp(FUSION_FIT, ''enlarged'');', ...
        'elseif ENL, PK = fusion_pick(); end', 'TA = struct(''target_age'', NS(a));', '''select_fusion:pick_rule''', ...
        'assert(RULE_LOG || rule_ok, ''select_fusion:pick_rule''', 'deployed_pick = PK; deployed_pick.check = GP;', ...
        '''select_fusion:pick_latch''', 'deployed_pick.check.latch_val = struct(''macro_f1_latched'', mf_latch, ''macro_f1_fused'', mf_fused);', ...
        'assert(~ENL || isequal(PK, fusion_pick()), ''select_fusion:pick_measured'''}
    verifyNotEmpty(tc, strfind(src, t{1}), t{1});
end
k1 = strfind(src, 'elseif ENL, PK = fusion_pick(); end'); k2 = strfind(src, '''select_fusion:pick_measured''');
k3 = strfind(src, 'S = load(''data/splits.mat'');');
verifyTrue(tc, isscalar(k1) && isscalar(k2) && isscalar(k3) && k1 < k2 && k2 < k3);   % an override of the enlarged fit stops before any data is read
j1 = strfind(src, 'FM.latch = mf_latch > mf_fused;'); j2 = strfind(src, 'FM.latch = PK.latch;');
j3 = strfind(src, 'save(fz_tmp, ''FM''');
verifyTrue(tc, isscalar(j1) && isscalar(j2) && isscalar(j3) && j1 < j2 && j2 < j3);   % the pick's latch replaces validation's choice before the save
i1 = strfind(src, 'if ~isempty(PK)                                      % the measured design and its rule check');
i2 = strfind(src, '[pick, bs] = fusion_adopt(''choose'', G);');
i3 = regexp(src, '\r?\n    else\r?\n', 'once');
verifyTrue(tc, isscalar(i1) && isscalar(i2) && i1 < i3 && i3 < i2);   % 'choose' only without a pick
% The deploy commit (docs/d91_deploy.md): the fit set's files and the kept fusion as the rule's
% base are checked before any data is read; a failed rule records the no-go before B2F stops;
% the record of an earlier no-go is set aside after a save; deployed_pick names the kept base
for t = {'''select_fusion:fit_sets''', '''select_fusion:pick_base''', ...
        'kept_base.N == PK.N && kept_base.lambda == PK.lambda && kept_base.latch == PK.latch && ~kept_base.cues', ...
        'if ENL && ~RULE_LOG && ~rule_ok, fusion_nogo(''write'', PK, GP, ''rule''); end', ...
        'if ~base_ok, fusion_nogo(''write'', PK, kept_base, ''base''); end', '[~, fs_miss] = enlarged_ready();', ...
        'if ~isempty(kept_base), deployed_pick.check.kept = kept_base; end', 'fusion_nogo(''clear'');'}
    verifyNotEmpty(tc, strfind(src, t{1}), t{1});
end
b1 = strfind(src, '''select_fusion:fit_sets'''); b2 = strfind(src, '''select_fusion:pick_base''');
verifyTrue(tc, isscalar(b1) && ~isempty(b2) && b1 < k3 && max(b2) < k3 && k2 < b1);
n1 = strfind(src, 'fusion_nogo(''write'', PK, GP, ''rule'')'); n2 = strfind(src, 'assert(RULE_LOG || rule_ok, ''select_fusion:pick_rule''');
verifyTrue(tc, isscalar(n1) && isscalar(n2) && n1 < n2);
n1 = strfind(src, 'fusion_nogo(''write'', PK, kept_base, ''base'')'); n2 = strfind(src, 'assert(base_ok, ''select_fusion:pick_base''');
verifyTrue(tc, isscalar(n1) && isscalar(n2) && n1 < n2 && n2 < k3);
c1 = strfind(src, 'fusion_nogo(''clear'');'); verifyTrue(tc, isscalar(c1) && c1 > j3);
% run_stage.m and main.m: B2F with the revision on the enlarged fit set, the smoke on validation
rs = fileread(which('run_stage'));
r1 = strfind(rs, 'elseif strcmp(name, ''select_fusion'')'); verifyNumElements(tc, r1, 1);
seg = rs(r1:r1 + 200);
verifyNotEmpty(tc, strfind(seg, 'FUSION_REV = true;'));
verifyNotEmpty(tc, strfind(seg, 'if ~SMOKE, FUSION_FIT = ''enlarged''; end'));
seg = rs(r1:r1 + 600);                                                  % a profile's first B2F, before B3n and B3m
verifyNotEmpty(tc, strfind(seg, '[~, ~, first] = enlarged_ready();'));
verifyNotEmpty(tc, strfind(seg, 'if ~SMOKE && first'));
verifyNotEmpty(tc, strfind(seg, 'clear FUSION_REV FUSION_FIT'));
verifyEmpty(tc, strfind(rs, 'function run_one(name, SMOKE) %#ok<INUSD>'));
mm = fileread(which('main'));
verifyNotEmpty(tc, strfind(mm, 'FUSION_REV = true; FUSION_FIT = ''enlarged'';'));
verifyNotEmpty(tc, strfind(mm, 'run_fusion();'));
verifyNotEmpty(tc, strfind(mm, '[~, ~, first] = enlarged_ready();'));
verifyNotEmpty(tc, strfind(mm, 'if first, clear FUSION_REV FUSION_FIT; end'));
end

function test_fusion_nogo_reading(tc)
% A no-go record (fusion_nogo.m) names the kept fusion by its SHA-256 and fusion_pick.m's design;
% fusion_reading.m labels a reading of a set the deployed revision was fitted on as in-sample,
% the fourth set's not, and a reading with the kept fusion by its state; the KPI readers carry
% the labels.
d = fullfile(tc.TestData.tmp, 'nogo'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
R = fusion_reading('_fresh2');
verifyEmpty(tc, [R.fusion_rev R.state R.sample]);                     % no fusion
verifyFalse(tc, fusion_nogo('check'));
verifyError(tc, @() fusion_nogo('write', fusion_pick(), struct(), 'rule'), 'fusion_nogo:kept');
FM = 1; val_latch_oof = 1; save('data/fusion.mat', 'FM', 'val_latch_oof');   % the old layout
R = fusion_reading('_fresh2'); verifyEmpty(tc, [R.fusion_rev R.state R.sample]);
evalc('fusion_nogo(''write'', fusion_pick(), struct(''all'', [0 0 0]), ''rule'')');
verifyTrue(tc, fusion_nogo('check'));
L = load('data/fusion_nogo.mat'); verifyEqual(tc, L.nogo.kept_sha256, sha256_of('data/fusion.mat')); verifyEqual(tc, L.nogo.why, 'rule');
R = fusion_reading('_fresh3'); verifyEqual(tc, R.state, 'kept fusion after a no-go'); verifyEmpty(tc, R.sample);
R = fusion_reading('_fresh2'); verifyEmpty(tc, R.sample);              % the kept fusion was not fitted on the test sets
nogo = L.nogo; nogo.pick.cues.phi1 = false; save('data/fusion_nogo.mat', 'nogo');
verifyFalse(tc, fusion_nogo('check'));                                 % a no-go of another design
evalc('fusion_nogo(''write'', fusion_pick(), struct(''all'', [0 0 0]), ''rule'')');
q_thr = 2; save('data/fusion.mat', 'FM', 'val_latch_oof', 'q_thr');
verifyFalse(tc, fusion_nogo('check'));                                 % the kept fusion changed
evalc('fusion_nogo(''write'', fusion_pick(), struct(''N'', 8), ''base'')');   % no valid comparison: also a no-go
verifyTrue(tc, fusion_nogo('check'));
L = load('data/fusion_nogo.mat'); verifyEqual(tc, L.nogo.why, 'base'); verifyEqual(tc, L.nogo.check.N, 8);
verifyError(tc, @() fusion_nogo('write', fusion_pick(), struct(), 'other'), 'fusion_nogo:why');
[~, ok] = evalc('fusion_nogo(''clear'')'); verifyTrue(tc, ok);
verifyFalse(tc, isfile('data/fusion_nogo.mat')); verifyNotEmpty(tc, dir('data/fusion_nogo_superseded_*.mat'));
verifyFalse(tc, fusion_nogo('clear'));
[ok, miss, first] = enlarged_ready(); verifyFalse(tc, ok); verifyNumElements(tc, miss, 5); verifyTrue(tc, first);   % a profile's first B2F
save('data/dataset.mat', 'FM'); save('data/splits_fresh2.mat', 'FM');   % one test set without the other: no fallback
[ok, ~, first] = enlarged_ready(); verifyFalse(tc, ok); verifyFalse(tc, first);
delete('data/splits_fresh2.mat'); save('data/splits_fresh.mat', 'FM');
[ok, ~, first] = enlarged_ready(); verifyFalse(tc, ok); verifyFalse(tc, first);
for f = {'data/dataset.mat', 'data/splits_fresh.mat', 'data/dataset_fresh.mat', 'data/splits_fresh2.mat'}, save(f{1}, 'FM'); end
[ok, miss, first] = enlarged_ready(); verifyFalse(tc, ok); verifyEqual(tc, miss, {'data/dataset_fresh2.mat'}); verifyFalse(tc, first);
save('data/dataset_fresh2.mat', 'FM'); verifyTrue(tc, enlarged_ready());
verifyFalse(tc, enlarged_ready(tempname));
fusion_rev = fusion_rev_id('validation'); save('data/fusion.mat', 'FM', 'val_latch_oof', 'fusion_rev');
R = fusion_reading(''); verifyEqual(tc, R.fusion_rev, fusion_rev_id('validation')); verifyEmpty(tc, [R.state R.sample]);
fusion_rev = fusion_rev_id('enlarged'); save('data/fusion.mat', 'FM', 'val_latch_oof', 'fusion_rev');
for t = {'', '_split', '_fresh2'}
    R = fusion_reading(t{1});
    verifyEqual(tc, R.sample, 'in-sample (fit set of the deployed fusion)', t{1}); verifyEqual(tc, R.state, 'deployed revision');
end
R = fusion_reading('_fresh3'); verifyEmpty(tc, R.sample); verifyEqual(tc, R.state, 'deployed revision');
ed = fileread(which('eval_detector'));
verifyNotEmpty(tc, strfind(ed, 'fz_read = fusion_reading(tag);'));
verifyNotEmpty(tc, strfind(ed, 'metrics.sample = fz_read.sample;'));
verifyLessThan(tc, strfind(ed, 'fz_read = fusion_reading(tag);'), strfind(ed, 'metrics = struct('));
verifyNotEmpty(tc, strfind(ed, 't_nogo = dir(''data/fusion_nogo.mat'').datenum;'));   % after a no-go the rehearsal follows the record
verifyNotEmpty(tc, strfind(ed, 'dir(r2).datenum >= max([t_fus, Dt.trained_at, t_nogo])'));
mk = src_of('measure_all_kpis');
verifyNotEmpty(tc, strfind(mk, 'm.kpi1_threshold_db, smp(m))'));
verifyNumElements(tc, strfind(mk, 'smp(ms), ...'), 3);
verifyNotEmpty(tc, strfind(mk, 'det{end+1} = sprintf(''KPI 1 reading: %s'', read_state(m));'));
verifyNotEmpty(tc, strfind(fileread(which('build_kpi_dashboard')), 'if isfield(m, ''sample'') && ~isempty(m.sample), t = [t '', '' char(m.sample)]; end'));
verifyNotEmpty(tc, strfind(mk, 'm.test_set, ms.test_set, when_fresh2(ms), smp(ms), ...'));   % the third set beside KPI 1: the rehearsal after the deploy
verifyNotEmpty(tc, strfind(mk, 's = [''the rehearsal after the deploy, read with the '' ms.fusion_state];'));
ca = fileread(which('compare_architectures'));                          % B3a: the in-sample label in its text and its numbers
verifyNotEmpty(tc, strfind(ca, 'rd = fusion_reading('''');'));
verifyNotEmpty(tc, strfind(ca, 'if ~isempty(rd.sample), set_name = [set_name '', '' rd.sample]; end'));
verifyNotEmpty(tc, strfind(ca, 'save(''results/architecture_comparison.mat'', ''arch'');'));
verifyLessThan(tc, strfind(ca, 'rd = fusion_reading('''');'), strfind(ca, 'rep = {''=== DETECTOR ARCHITECTURES ==='''));
verifyNotEmpty(tc, strfind(fileread(which('export_report_numbers')), 'N.architectures = take(''results/architecture_comparison.mat'', ''arch'');'));
end

function test_b2f_deploy_guards(tc)
% select_fusion.m's checks before any data is read (docs/d91_deploy.md): FUSION_REV without the
% enlarged fit set only in a smoke or dev copy; the kept fusion is the rule's base, a revision with
% further columns only when this pick was deployed on the enlarged fit set before; a failed base
% writes the no-go record. Past the checks the run stops at the first data load (no splits here).
d = fullfile(tc.TestData.tmp, 'b2fguard'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
verifyEqual(tc, b2f_error(struct('FUSION_REV', true)).identifier, 'select_fusion:rev_fit');
verifyEqual(tc, b2f_error(struct('FUSION_REV', true, 'FUSION_PICK', fusion_pick())).identifier, 'select_fusion:rev_fit');
verifyEqual(tc, b2f_error(struct('FUSION_REV', true, 'SMOKE', false)).identifier, 'select_fusion:rev_fit');
verifyEqual(tc, b2f_error(struct('FUSION_REV', true, 'FUSION_DEV', 'yes')).identifier, 'select_fusion:rev_fit');   % only true counts
for o = {struct('FUSION_REV', true, 'SMOKE', true), struct('FUSION_REV', true, 'FUSION_DEV', true), struct()}
    ex = b2f_error(o{1});                                % past the checks: the first load stops it
    verifyFalse(tc, strcmp(ex.identifier, 'test:none')); verifyFalse(tc, startsWith(ex.identifier, 'select_fusion:'), ex.identifier);
end
E = struct('FUSION_REV', true, 'FUSION_FIT', 'enlarged', 'HEAD_STAGES', 1);   % HEAD_STAGES read only for a pick with D110's head
verifyEqual(tc, b2f_error(E).identifier, 'select_fusion:fit_sets');
for f = {'data/dataset.mat', 'data/splits_fresh.mat', 'data/dataset_fresh.mat', 'data/splits_fresh2.mat', 'data/dataset_fresh2.mat'}
    x = 1; save(f{1}, 'x');
end
verifyEqual(tc, b2f_error(E).identifier, 'select_fusion:pick_base');   % no kept fusion
verifyFalse(tc, isfile('data/fusion_nogo.mat'));
P = fusion_pick();
N = 12; lambda = 1e-3; FM = struct('latch', false); %#ok<NASGU>
save('data/fusion.mat', 'N', 'lambda', 'FM');                           % the old layout at the pick's N, lambda and latch
ex = b2f_error(E); verifyFalse(tc, startsWith(ex.identifier, 'select_fusion:'), ex.identifier);
verifyFalse(tc, isfile('data/fusion_nogo.mat'));
N = 8; save('data/fusion.mat', 'N', 'lambda', 'FM');                    % another window: no valid comparison
verifyEqual(tc, b2f_error(E).identifier, 'select_fusion:pick_base');
L = load('data/fusion_nogo.mat'); verifyEqual(tc, L.nogo.why, 'base'); verifyEqual(tc, L.nogo.check.N, 8);
delete('data/fusion_nogo.mat');
N = 12; FM = struct('latch', false, 'cues', P.cues);                    % further columns: this pick deployed before ...
deployed_pick = P; deployed_pick.check = struct('all', [0 0 0]); fusion_rev = fusion_rev_id('validation'); %#ok<NASGU>
save('data/fusion.mat', 'N', 'lambda', 'FM', 'deployed_pick', 'fusion_rev');   % ... but on the validation fit
verifyEqual(tc, b2f_error(E).identifier, 'select_fusion:pick_base');
L = load('data/fusion_nogo.mat'); verifyTrue(tc, L.nogo.check.cues); delete('data/fusion_nogo.mat');
save('data/fusion.mat', 'N', 'lambda', 'FM', 'deployed_pick');          % no revision id
verifyEqual(tc, b2f_error(E).identifier, 'select_fusion:pick_base'); delete('data/fusion_nogo.mat');
fusion_rev = fusion_rev_id('enlarged'); save('data/fusion.mat', 'N', 'lambda', 'FM', 'deployed_pick', 'fusion_rev');   % a rerun of the deploy
ex = b2f_error(E); verifyFalse(tc, startsWith(ex.identifier, 'select_fusion:'), ex.identifier);
verifyFalse(tc, isfile('data/fusion_nogo.mat'));
dp = P; dp.cues.held = false; deployed_pick = dp; deployed_pick.check = struct('all', [0 0 0]);   % another design deployed before
save('data/fusion.mat', 'N', 'lambda', 'FM', 'deployed_pick', 'fusion_rev');
verifyEqual(tc, b2f_error(E).identifier, 'select_fusion:pick_base'); delete('data/fusion_nogo.mat');
% The smoke's switch that prints a failed rule instead of stopping is honoured with SMOKE only
src = fileread(which('select_fusion'));
verifyNotEmpty(tc, strfind(src, 'RULE_LOG = ENL && SMK && exist(''FUSION_RULE_LOG'', ''var'') && isequal(FUSION_RULE_LOG, true);'));
verifyNotEmpty(tc, strfind(src, 'isequal(KD.fusion_rev, fusion_rev_id(''enlarged''))'));
r1 = strfind(src, 'rule_ok = fusion_adopt(''branch'', GP);'); r2 = strfind(src, 'GP.rule_logged_only = true;');
r3 = strfind(src, 'deployed_pick = PK; deployed_pick.check = GP;');
verifyTrue(tc, isscalar(r1) && isscalar(r2) && isscalar(r3) && r1 < r2 && r2 < r3);
verifyLessThan(tc, strfind(src, '''select_fusion:rev_fit'''), strfind(src, 'S = load(''data/splits.mat'');'));
end

function ex = b2f_error(o)
% The error select_fusion stops with when run with the variables of struct o set (test:none
% when it ends).
for f = fieldnames(o)'
    eval([f{1} ' = o.(f{1});']);
end
ex = MException('test:none', 'no error');
try
    evalc('run(''select_fusion'')');
catch ex
end
end

function test_fusion_atomic_save(tc)
% select_fusion.m writes its whole record (FM, N, lambda, fusion_rev, deployed_pick) to
% data/fusion_new.mat and renames it onto data/fusion.mat (commit_mat.m): a B2F cut inside its
% save leaves the earlier fusion.mat byte for byte, never FM.cues without fusion_rev and
% deployed_pick (docs/d91_deploy.md D5).
d = fullfile(tc.TestData.tmp, 'atomic'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
src = fileread(which('select_fusion'));
verifyEmpty(tc, regexp(src, 'save\(''data/fusion\.mat''', 'once'));   % no write to fusion.mat in place
s1 = strfind(src, 'fz_tmp = ''data/fusion_new.mat'';'); s2 = strfind(src, 'save(fz_tmp, ''deployed_pick'', ''-append'');');
s3 = strfind(src, 'commit_mat(fz_tmp, ''data/fusion.mat'');'); s4 = strfind(src, 'fusion_nogo(''clear'');');
verifyTrue(tc, isscalar(s1) && isscalar(s2) && isscalar(s3) && isscalar(s4) && s1 < s2 && s2 < s3 && s3 < s4);
verifyEqual(tc, numel(strfind(src, 'save(fz_tmp, ')), 4);               % base_fm only with a candidate over the pick (D110)
% commit_mat on its own
x = 1; save('data/a.mat', 'x'); x = 2; save('data/a_new.mat', 'x');
commit_mat('data/a_new.mat', 'data/a.mat');
verifyEqual(tc, load('data/a.mat').x, 2); verifyFalse(tc, isfile('data/a_new.mat'));
h = sha256_of('data/a.mat');
verifyError(tc, @() commit_mat('data/a_new.mat', 'data/a.mat'), 'commit_mat:tmp');
verifyEqual(tc, sha256_of('data/a.mat'), h);
% select_fusion.m's save block, cut after the revision id and before deployed_pick
N = 12; lambda = 1e-3; FM = struct('latch', false); %#ok<NASGU>
save('data/fusion.mat', 'FM', 'N', 'lambda');                           % the kept fusion, the old layout
h = sha256_of('data/fusion.mat');
ex = b2f_save_tail(d, 1);                                               % a check that is no struct stops it
verifyFalse(tc, strcmp(ex.identifier, 'test:none'));
verifyEqual(tc, sha256_of('data/fusion.mat'), h);
verifyTrue(tc, isfile('data/fusion_new.mat'));                          % the cut record stays aside
verifyTrue(tc, ismember('fusion_rev', {whos('-file', 'data/fusion_new.mat').name}));
verifyEqual(tc, ds_of(), 'none');
ex = b2f_save_tail(d, struct('all', [0 0 0]));                          % the rerun saves the whole record
verifyEqual(tc, ex.identifier, 'test:none');
verifyFalse(tc, isfile('data/fusion_new.mat'));
verifyTrue(tc, all(ismember({'FM', 'N', 'lambda', 'q_thr', 'cvy', 'cvo', 'fusion_rev', 'deployed_pick'}, ...
    {whos('-file', 'data/fusion.mat').name})));
verifyEqual(tc, ds_of(), 'deployed');
end

function ex = b2f_save_tail(d, GP) %#ok<INUSD>
% Runs select_fusion.m's save block, from its temporary record to its printout, in folder d as
% the deploy B2F reaches it (enlarged fit, the pick, the kept base) with the rule check GP;
% ex is the error it stops with (test:none when it ends).
src = fileread(which('select_fusion'));
e = 'fprintf(''Saved data/fusion.mat\n'');';
k1 = strfind(src, 'fz_tmp = ''data/fusion_new.mat'';'); k2 = strfind(src, e);
f = fullfile(d, 'sf_save_block.m');                      % not the name of this helper
fid = fopen(f, 'w'); fwrite(fid, src(k1:k2 + numel(e) - 1)); fclose(fid);
PK = fusion_pick(); FM = struct('latch', false, 'cues', PK.cues); N = 12; lambda = 1e-3; NS = 12; LAMBDA = 1e-3; %#ok<NASGU>
cv = 0; val_probs_oof = 0; val_latch_oof = 0; val_target = 0; q_thr = 0; cvy = 0; cvo = 0; %#ok<NASGU>
REV = true; FUSION_FIT = 'enlarged'; mf_latch = 0.9; mf_fused = 0.91; %#ok<NASGU>
kept_base = struct('N', 12, 'lambda', 1e-3, 'latch', false, 'cues', false); base_fm = []; %#ok<NASGU>
ex = MException('test:none', 'no error');
try
    evalc('run(f)');
catch ex
end
end

function test_deploy_state(tc)
% deploy_state.m, the check before a profile's C1p hold is removed or its chain resumes
% (docs/d91_deploy.md section 5): 'deployed' only for the enlarged revision of fusion_pick.m with
% its rule check and kept base; 'nogo' only while a no-go record names the fusion on disk;
% 'none' for everything else, among them a save cut short before its revision record.
d = fullfile(tc.TestData.tmp, 'depstate'); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
st = ds_of(); verifyEqual(tc, st, 'none');                              % no fusion
P = fusion_pick(); N = 12; lambda = 1e-3; FM = struct('latch', false); %#ok<NASGU>
save('data/fusion.mat', 'FM', 'N', 'lambda');                          % the old layout
verifyEqual(tc, ds_of(), 'none');
FM.cues = P.cues; save('data/fusion.mat', 'FM', 'N', 'lambda');        % saved, cut before the revision record
verifyEqual(tc, ds_of(), 'none');
fusion_rev = fusion_rev_id('enlarged'); deployed_pick = P;
deployed_pick.check = struct('all', [0 0 0], 'kept', struct('N', 12, 'lambda', 1e-3, 'latch', false, 'cues', false));
save('data/fusion.mat', 'FM', 'N', 'lambda', 'fusion_rev', 'deployed_pick');
[st, txt] = ds_of(); verifyEqual(tc, st, 'deployed'); verifySubstring(tc, txt, 'kept base N 12');
dp = deployed_pick; deployed_pick.check = rmfield(deployed_pick.check, 'kept');   % no kept base recorded
save('data/fusion.mat', 'FM', 'N', 'lambda', 'fusion_rev', 'deployed_pick');
verifyEqual(tc, ds_of(), 'none');
deployed_pick = dp; deployed_pick.check.rule_logged_only = true;      % the smoke's printed-only rule
save('data/fusion.mat', 'FM', 'N', 'lambda', 'fusion_rev', 'deployed_pick');
verifyEqual(tc, ds_of(), 'none');
deployed_pick = dp; fusion_rev = fusion_rev_id('validation');         % the pick on the validation fit
save('data/fusion.mat', 'FM', 'N', 'lambda', 'fusion_rev', 'deployed_pick');
verifyEqual(tc, ds_of(), 'none');
FM = struct('latch', false); save('data/fusion.mat', 'FM', 'N', 'lambda');   % the kept fusion after a no-go
evalc('fusion_nogo(''write'', fusion_pick(), struct(''all'', [0 0 0]), ''rule'')');
[st, txt] = ds_of(); verifyEqual(tc, st, 'nogo'); verifySubstring(tc, txt, '(rule, ');
q_thr = 1; save('data/fusion.mat', 'FM', 'N', 'lambda', 'q_thr');   %#ok<NASGU> the kept fusion changed after the record
verifyEqual(tc, ds_of(), 'none');
end

function [st, txt] = ds_of()
% deploy_state without its printed line.
[~, st, txt] = evalc('deploy_state()');
end

function test_fusion_target_age(tc)
% A path-loss onset is the fused target while the window still holds a cycle before it
% (pos - onset < N - 1, threat_active.m's rule) for a fusion fitted on that rule
% (FM.target_age, select_fusion.m with FUSION_REV); one fitted before it keeps its own
% (pos - onset < N). With FUSION_REV, N is scored on the frames no candidate's window
% relabels (all candidates share the per-cycle label there), the shortest within one standard
% error; without it the selection, its printout's scores and fusion.mat's layout are the ones
% the profiles' fusions were chosen by.
cls = {'none', 'path_loss'};
y = [1 1 2 2 1 1 1]; run = ones(1, 7); pos = 1:7;
verifyEqual(tc, fusion_target(y, run, pos, 4, cls)', [1 1 2 2 2 2 1]);
verifyEqual(tc, fusion_target(y, run, pos, 4, cls, struct('target_age', 3))', [1 1 2 2 2 1 1]);
verifyEqual(tc, fusion_target(y, run, pos, 4, cls, struct('W', 1))', [1 1 2 2 2 2 1]);
src = fileread(which('select_fusion'));
verifyNotEmpty(tc, strfind(src, 'FM.target_age = TA.target_age; FM.cues = cues;'));
verifyNotEmpty(tc, strfind(src, 'a = find(max(cv, [], 2) >= mx - se, 1);'));
verifyNotEmpty(tc, strfind(src, 'cm = true(size(y)); lab = ''the per-cycle label'';'));
verifyNotEmpty(tc, strfind(src, 'if REV, cm = all(YN == y, 2); lab = ''the frames no candidate relabels''; end'));
verifyNotEmpty(tc, strfind(src, ['save(fz_tmp, ''FM'', ''N'', ''lambda'', ''NS'', ''LAMBDA'', ''cv'', ''val_probs_oof'', ' ...
    '''val_latch_oof'', ''val_target'', ''q_thr'');']));
verifyNotEmpty(tc, strfind(src, 'fusion_rev = fusion_rev_id(fit_name, PKr);'));
verifyNotEmpty(tc, strfind(src, 'save(fz_tmp, ''cvy'', ''cvo'', ''fusion_rev'', ''-append'');'));
verifyNotEmpty(tc, strfind(src, 'cvy(a, b) = macro_f1(y(cm), yh(cm), C); cvo(a, b) = macro_f1(yn, yh, C);'));
verifyNotEmpty(tc, strfind(src, 'REV = exist(''FUSION_REV'', ''var'') && isequal(FUSION_REV, true);'));
verifyNotEmpty(tc, strfind(src, 'TAa = []; if REV, TAa = struct(''target_age'', NS(a) - 1); end'));
for f = {'eval_detector', 'compare_architectures', 'detector_block'}
    verifyNotEmpty(tc, regexp(fileread(which(f{1})), 'fusion_target\([^\n]*(FZ\.FM|fus\.FM|G\.FM)\)', 'once'), f{1});
end
end

function test_sweeper_confirmation(tc)
% The sweeping jammer revisits our channel once per period, on isolated cycles: with its own
% confirmation (PP.confirm_sweep = [2 6]) a 1-0-1-0 sequence of its reads confirms on the
% second read under 2/2 and 3/3, without it never; a clean sequence and another class's
% isolated reads stay unconfirmed; the detector's latency line reads it beside the class path.
A = policy_actions(); na = find(strcmp(A, 'no_action'));
cls = {'none', 'jamming', 'sweeping_jammer'};
seqs = {repmat({'sweeping_jammer', 'none'}, 1, 4), repmat({'none'}, 1, 8), repmat({'jamming', 'none'}, 1, 4)};
for cf = {[2 2], [3 3]}
    for sw = {[], [2 6]}
        PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'confirm', cf{1}, ...
            'alarm_mode', 'class', 'confirm_sweep', sw{1});
        for q = 1:3
            m = []; c = false(1, 8);
            for k = 1:8
                o = struct('probs', double(strcmp(cls, seqs{q}{k})), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
                o.feat(feature_index('log_ber')) = -6;
                [~, m, d] = policy_decide('rule_esc', o, na, m, PP, []); c(k) = d.confirmed;
            end
            msg = sprintf('sequence %d, confirm %s, sweeper %d', q, mat2str(cf{1}), ~isempty(sw{1}));
            if q == 1 && ~isempty(sw{1}), verifyEqual(tc, find(c, 1), 3, msg); else, verifyFalse(tc, any(c), msg); end
        end
    end
end
verifyEqual(tc, decision_config().confirm_sweep, [2 6]);
verifyNotEmpty(tc, strfind(fileread(which('eval_detector')), 'cf = cf | movsum(swr(ix(j0:end)), [CS(2) - 1, 0]) >= CS(1);'));
end

function test_drop_hold_release(tc)
% The median window's reference holds the cycles of a drop above half the smallest path-loss
% level until it ends (drop_ref.m, as the CUSUM's): a 4 dB step below a 5 dB threshold is
% not absorbed, so a further 2 dB step raises the alarm; the monitor equals
% drop_alarm_seq.m with another path's alarm cycles kept out of the reference; a ramp past
% the excursion's start reads its whole depth (monitor_window_drop.m).
e = 12 * ones(1, 60); e(21:end) = 8; e(41:end) = 6;
[a, W] = drop_alarm_seq(e, 'class_drop', 5);
verifyEqual(tc, find(a, 1), 42);
verifyTrue(tc, all(W(22:41)));
A = policy_actions(); na = find(strcmp(A, 'no_action')); nF = numel(link_features('names'));
cls = {'none', 'jamming', 'path_loss'};
rng(11); n = 50; x = 12 + randn(2, n); x(:, 21:end) = x(:, 21:end) - 7; oth = false(2, n); oth(2, [5:8 30:33]) = true;
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', -Inf, 'confirm', [2 2], ...
    'alarm_mode', 'class_drop', 'drop_db', 5, 'cfg_gain_db', zeros(1, numel(A)));
m = policy_monitor('init', 2, numel(A)); da = false(2, n);
for t = 1:n
    o = struct('probs', [double(~oth(:, t)), double(oth(:, t)), zeros(2, 1)], 'unknown', false(2, 1), 'feat', zeros(2, nF));
    o.feat(:, feature_index('log_ber')) = -6;
    o.feat(:, feature_index('sinr')) = x(:, t) - 10*log10(4) + 10*log10(2);
    [m, M] = policy_monitor('update', m, o, PP, na * ones(1, 2)); m = policy_monitor('change', m, false(1, 2));
    da(:, t) = M.drop_alarm';
end
verifyEqual(tc, da, drop_alarm_seq(x, 'class_drop', 5, [], oth));
r = [12 * ones(1, 5), 12 - (1:10), 2 * ones(1, 10)];
verifyGreaterThan(tc, monitor_window_drop(r), 9.5);
verifyEqual(tc, monitor_window_drop(10 - 0.2 * (0:59)), 0.9, 'AbsTol', 1e-9);   % below the start: absorbed as before
end

function test_drop_whole_monitor(tc)
% C1d admits each monitor's drop threshold on the whole monitor (monitor_confirm.m): the drop
% alarm or any other path, confirmed by that monitor's m of n, with the sweeper's own
% confirmation when set; up to a policy's first change its episode is the no_action one
% (monitor_trace.m on the same seeds), so the first confirmation is the policy's earliest.
Tr = struct('other', false(3, 12), 'sw', false(3, 12), 'eg', 12 * ones(3, 12));
Tr.other(1, [3 4]) = true; Tr.other(2, [3 5 7]) = true; Tr.sw(2, [3 5]) = true; Tr.eg(3, 6:end) = 4;
c = @(thr, cf, cs) any(monitor_confirm(Tr, 'class_drop', thr, cf, cs), 2)';
verifyEqual(tc, c(Inf, [2 2], []), [true false false]);
verifyEqual(tc, c(6, [2 2], []), [true false true]);
verifyEqual(tc, c(6, [3 3], []), [false false true]);
verifyEqual(tc, c(Inf, [2 2], [2 6]), [true true false]);
verifyEqual(tc, c(10, [2 2], []), [true false false]);
[PP, K] = toy_world(true);
spec = struct('scn', [1 2 2], 's', [1 1 1], 'onset', [3 3 6], 'follow', false(1, 3), 'fdelay', [0 0 0], 'unk', false(1, 3), ...
    'T', 12, 'r', [1 1 1]);
T = monitor_trace(PP, K, {spec}, 1, 7);
cm = monitor_confirm(T, 'class_drop', Inf, decision_config().confirm);
R = rollout_policy('rule_esc', PP, K, spec, 1, [], struct(), 8);
for i = 1:3
    k = find(cm(i, spec.onset(i) + 1:end), 1);
    if isempty(k), verifyTrue(tc, isnan(R.t_conf(i))); else, verifyEqual(tc, R.t_conf(i), k - 1); end
end
verifyTrue(tc, any(T.other(2, :)) && ~any(T.other(1, :)));
src = fileread(which('choose_drop_threshold'));
verifyNotEmpty(tc, strfind(src, '''MONP'', ''confirm_sweep'''));
verifyNotEmpty(tc, strfind(src, 'Tc = monitor_trace(PPw, Kw, spc, VA, 41000);'));
src = fileread(which('train_dqn'));
verifyNotEmpty(tc, strfind(src, 'if isfield(Dd, ''confirm_sweep''), PP.confirm_sweep = Dd.confirm_sweep; end'));
verifyNotEmpty(tc, strfind(src, 'for dd = drops_of(ALARMS{ai}, MONP, DROP_MODE, DROP_DB, THC, DROP_STEPS, DROP_FLOOR)'));
verifyNotEmpty(tc, strfind(src, '[specs, n] = clean_wide_specs(PP, CT, ebno_thr, H.T);'));
verifyEqual(tc, decision_config().drop_steps, [-2 0 2]);
end

function test_monitor_trace_record_lb_logical(tc)
% With PP.record_lb the trace's lb and dg are logical over two specs, so clt_step.m's T.plb(T.lb) indexes;
% the sweeper's confirmation line of train_dqn.m reads PP.confirm_sweep only when it exists.
[PP, K] = toy_world(true); PP.record_lb = true;
spec = struct('scn', [1 2 2], 's', [1 1 1], 'onset', [3 3 6], 'follow', false(1, 3), 'fdelay', [0 0 0], 'unk', false(1, 3), ...
    'T', 12, 'r', [1 1 1]);
T = monitor_trace(PP, K, {spec, spec}, 1, 7);
verifyTrue(tc, islogical(T.lb) && islogical(T.dg));
verifySize(tc, T.lb, [6 12]); verifySize(tc, T.plb, [6 12]);
verifyEqual(tc, T.plb(T.lb), T.plb(logical(T.lb)));
src = fileread(which('train_dqn'));
verifyEmpty(tc, strfind(src, 'ternary(isfield(PP, ''confirm_sweep'')'));
verifyNotEmpty(tc, strfind(src, 'cs_txt = ''not adopted'';'));
end

function test_dconf_force_deploys_cusum_form(tc)
% The smoke's dconf_force runs on the CUSUM form: a median window from the form rule gives way, its pick
% saved as form_rule_pick; the force's error messages format the [k n] pair as one string.
src = fileread(which('choose_drop_threshold'));
verifyNotEmpty(tc, strfind(src, 'if ~isempty(DCf) && DCx && strcmp(drop_alarm, ''class_drop'')'));
verifyNotEmpty(tc, strfind(src, 'form_rule_pick = drop_alarm; drop_alarm = ''class_cusum'';'));
verifyNotEmpty(tc, strfind(src, 'k = VAL(2).pick; if isnan(k), k = numel(VAL(2).grid); end'));
verifyNotEmpty(tc, strfind(src, 'SV = [SV, {''form_rule_pick''}]'));
verifyLessThan(tc, strfind(src, 'form_rule_pick = drop_alarm;'), strfind(src, 'fm = find(strcmp(FM, drop_alarm)); GF = GR{fm};'));
verifyEmpty(tc, regexp(src, 'error\([^\n]*\[%d %d\][^\n]*DCf\)', 'once'));
verifyEqual(tc, numel(strfind(src, 'mat2str(DCf)')), 3);
end

function test_kpi1_threshold_check(tc)
% C1d and the edge map read the KPI 1 threshold from the base metrics file; it must equal the
% one in the file KPI 1 is read from (kpi1_file.m) when that exists, else an error
d = fullfile(tc.TestData.tmp, 'thr_check'); mkdir(fullfile(d, 'results'));
c0 = cd(d); back = onCleanup(@() cd(c0)); %#ok<NASGU>
f = kpi1_file('eval_detector_metrics');
verifyEqual(tc, f, 'results/eval_detector_metrics_fresh3.mat');
kpi1_threshold_check(4, 'x');                                          % no fourth-set file: nothing to compare
metrics = struct('kpi1_threshold_db', 4); save(f, 'metrics');
kpi1_threshold_check(4, 'x');                                          % equal: passes
verifyError(tc, @() kpi1_threshold_check(6, 'edge_map'), 'kpi1:threshold');
verifyError(tc, @() kpi1_threshold_check(1, 'choose_drop_threshold'), 'kpi1:threshold');   % the default (first Eb/N0) too
metrics = struct('kpi1_threshold_db', NaN); save(f, 'metrics');
kpi1_threshold_check(6, 'x');                                          % the file holds no threshold: nothing to compare
metrics = struct('other', 1); save(f, 'metrics');
kpi1_threshold_check(6, 'x');
for g = {'choose_drop_threshold', 'edge_map'}
    s = fileread(which(g{1}));
    verifyNumElements(tc, strfind(s, ['kpi1_threshold_check(', ternary_t(strcmp(g{1}, 'edge_map'), 'ebno_thr', 'EBNO_THR'), ', ''', g{1}, ''');']), 1, g{1});
end
end

function test_kpi7_status_carries_not_committed(tc)
% The KPI 7 status row says 'MET (not committed)' when the union word does (D117 point 1); other
% statuses and words are unchanged
nc = struct('word_union', 'MET (not committed)'); cm = struct('word_union', 'MET (committed)');
verifyEqual(tc, speed_status_word('MET', nc), 'MET (not committed)');
verifyEqual(tc, speed_status_word('MET', cm), 'MET');
verifyEqual(tc, speed_status_word('MET', struct('word_union', 'NOT MET')), 'MET');
verifyEqual(tc, speed_status_word('NOT MET', nc), 'NOT MET');
verifyEqual(tc, speed_status_word('STALE', nc), 'STALE');
verifyEqual(tc, speed_status_word('MET', struct()), 'MET');
verifyEqual(tc, speed_status_word('MET', []), 'MET');
src = src_of('measure_all_kpis');
verifyNumElements(tc, strfind(src, 'st7 = speed_status_word(st7, P.KP.speed_union);'), 1);
verifyLessThan(tc, strfind(src, 'st7 = speed_status_word('), strfind(src, 'st7 = ''PENDING'''));
end

function test_reward_needs_plr(tc)
% The reward's restoration and the healthy link are KPI 4's test, BER and packet loss: a
% configuration that restores the BER but not the packet loss earns at most C.q_partial, a
% geometry whose no_action loses packets is not healthy; K.restored stays the BER test.
[PP, K] = toy_world(true);
A = PP.actions; na = find(strcmp(A, 'no_action')); C = decision_config();
fd = find(strcmp(A, 'freq_diversity'));
verifyEqual(tc, [K.q(2, 1, fd, 1, 1), K.healthy(1, 1, 1, 1)], [C.q_restored, true]);
PP.pools{2, 1, fd, 1}.fer(1:2:end) = 1;                        % the BER restored, half the packets lost
PP.pools{1, 1, na, 1}.fer(1:2:end) = 1;                        % the clean link's no_action loses packets
K2 = link_env('tables', PP);
verifyTrue(tc, K2.restored(2, 1, fd, 1, 1)); verifyFalse(tc, K2.restored_plr(2, 1, fd, 1, 1));
verifyEqual(tc, K2.q(2, 1, fd, 1, 1), C.q_partial);
verifyFalse(tc, K2.healthy(1, 1, 1, 1));
end

function test_held_selection(tc)
% C2 selects on held recovery (dqn_held.m, the edge map's REC): a hop-only configuration
% against a follower that re-acquires after 5 cycles recovers (KPI 4's 5 cycles) but does not
% hold, and ranks below one that holds; checkpoints, runs and the gate read it.
[PP, K] = toy_world(true);
cs = find(strcmp(PP.actions, 'channel_switch')); fd = find(strcmp(PP.actions, 'freq_diversity'));
spec = struct('scn', [2 2], 's', [1 1], 'onset', [1 1], 'follow', [true true], 'fdelay', [5 5], 'unk', [false false], ...
    'T', 30, 'r', [1 1], 'delay', 1);
Rh = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', cs), 3); Rh.threat = true(1, 2);
Rf = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', fd), 3); Rf.threat = true(1, 2);
verifyEqual(tc, [dqn_recovered(Rh), dqn_held(Rh), dqn_recovered(Rf), dqn_held(Rf)], [1 0 1 1]);
verifyNotEmpty(tc, strfind(fileread(which('dqn_train_run')), 'sc = dqn_held(Re) + 1e-3 * mean(Re.ret);'));
src = fileread(which('train_dqn'));
verifyNotEmpty(tc, strfind(src, 'gate = B.held >= bsel.held && B.fa_ok;'));
verifyNotEmpty(tc, strfind(src, 'top = top([X(top).held] >= max([X(top).held]) - 0.005);'));
end

function test_rule_slot_and_group_dwell(tc)
% The rule's quiet-slot branch is a setting (PP.rule_slot): off, a degraded link read as none
% with interference in the slot takes the generic answer, while the slot still keeps a drop
% alarm from the link-budget answer. The group dwell (PP.rule_dwell 'group') commits a
% proposal whose group appears in 2 of the last 4 cycles, so alternating freq_diversity and
% freq_diversity+power_control proposals commit where the consecutive dwell never does, and
% it never regresses to a configuration the one in use covers.
verifyEqual(tc, rule_based_policy('none', true, 0, 10, 5, false, [], 6, false), 'freq_diversity+power_control');
verifyEqual(tc, rule_based_policy('none', true, 0, 10, 5, false, [], 6, true), 'channel_switch');
verifyEqual(tc, rule_based_policy('none', false, 0, 10, 5, true, [], 6, false), 'no_action');
A = policy_actions(); na = find(strcmp(A, 'no_action')); cls = {'none', 'sweeping_jammer'};
fp = find(strcmp(A, 'freq_diversity+power_control'));
for dw = {'run', 'group'}
    PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'q_thr', 5, 'confirm', [2 2], ...
        'alarm_mode', 'class', 'rule_dwell', dw{1});
    m = []; a = na; trace = zeros(1, 10);
    for k = 1:10
        o = struct('probs', double(strcmp(cls, ternary_t(mod(k, 2) == 1, 'sweeping_jammer', 'none'))), 'unknown', false, ...
            'feat', zeros(1, numel(link_features('names'))));
        o.feat(feature_index('log_ber')) = -1; o.feat(feature_index('crc_fail')) = 1;
        [a, m] = policy_decide('rule', o, a, m, PP, []); trace(k) = a;
    end
    if strcmp(dw{1}, 'run'), verifyTrue(tc, all(trace == na));
    else, verifyEqual(tc, trace, [na, fp * ones(1, 9)]); end
end
end

function test_escalation_on_drop(tc)
% With PP.esc_drop a confirmed drop alarm read as none escalates out of no_action, its first
% step the link-budget configuration with the smallest known gain covering the drop; without
% the setting the class none blocks it; a configuration whose known gain covers the drop is
% not left on degraded cycles.
A = policy_actions(); na = find(strcmp(A, 'no_action')); cls = {'none', 'jamming'}; nF = numel(link_features('names'));
g = zeros(1, numel(A)); pc = find(strcmp(A, 'power_control')); rr = find(strcmp(A, 'rate_reduce'));
rp = find(strcmp(A, 'rate_reduce+power_control')); g([pc rr rp]) = [6 3 9];
opt = struct('table', na * ones(1, 2), 'table_unknown', find(strcmp(A, 'freq_diversity')));
for ed = [false true]
    PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', -Inf, 'confirm', [2 2], ...
        'alarm_mode', 'class_drop', 'drop_db', 4, 'cfg_gain_db', g, 'esc_drop', ed);
    m = []; a = na; first = NaN;
    for k = 1:24
        o = struct('probs', [1 0], 'unknown', false, 'feat', zeros(1, nF), 'cfg_link', a);
        o.feat(feature_index('log_ber')) = -6;
        o.feat(feature_index('sinr')) = 12 - 8 * (k > 12) + g(a) - 10*log10(4) + 10*log10(2);
        b = a; [a, m] = policy_decide('table_esc', o, a, m, PP, [], opt);
        if a ~= b && isnan(first), first = a; end
    end
    if ed, verifyEqual(tc, first, rp); else, verifyTrue(tc, isnan(first)); end
end
PP.esc_drop = true; m = []; a = rp; ch = false(1, 20); opt.table_unknown = rp;   % the table keeps it on a degraded link
for k = 1:20
    o = struct('probs', [1 0], 'unknown', false, 'feat', zeros(1, nF), 'cfg_link', rp);
    o.feat(feature_index('log_ber')) = -6 + 5 * (k > 12);           % degraded cycles from 13 on
    o.feat(feature_index('sinr')) = 12 - 8 * (k > 12) + g(rp) - 10*log10(4) + 10*log10(2);
    b = a; [a, m] = policy_decide('table_esc', o, a, m, PP, [], opt); ch(k) = a ~= b;
end
verifyGreaterThan(tc, m.deg_n, decision_config().esc);             % stuck long enough to escalate but for the cover
verifyFalse(tc, any(ch));
end

function test_unknown_override_mode(tc)
% The unknown-threat flag overrides every class ('all', the default) or only a class that
% raises no alarm ('nonhostile'): a hostile class read keeps its alarm under 'nonhostile',
% none is overridden under both, and the agent's state keeps the flag either way.
A = policy_actions(); na = find(strcmp(A, 'no_action')); cls = {'none', 'jamming'};
for md = {'all', 'nonhostile'}
    PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'unk_mode', md{1});
    for c = {'none', 'jamming'}
        o = struct('probs', double(strcmp(cls, c{1})), 'unknown', true, 'maha', -1, 'feat', zeros(1, numel(link_features('names'))));
        o.feat(feature_index('log_ber')) = -6;
        [m, M] = policy_monitor('update', policy_monitor('init', 1, numel(A)), o, PP, na);
        ex = 'unknown'; if strcmp(md{1}, 'nonhostile') && strcmp(c{1}, 'jamming'), ex = 'jamming'; end
        verifyEqual(tc, M.cls{1}, ex, [md{1} ' ' c{1}]);
        verifyEqual(tc, M.alarm, strcmp(ex, 'jamming'), [md{1} ' ' c{1}]);
        verifyEqual(tc, m.hist(numel(cls) + 1, 1, 1), 1, [md{1} ' ' c{1}]);
    end
end
end

function test_threat_offset(tc)
% A threat that ends (link_env.m spec.offset): from the offset the episode flies the same
% flight's clean link; a change back to no_action decided after it is a release, no false
% switch; rollout_policy.m reads the configuration held at the end, the cycles to its
% release, the running cost held after it and the re-alarms; evaluate_policies.m reports them.
[PP, K] = toy_world(true);
fd = find(strcmp(PP.actions, 'freq_diversity'));
spec = struct('scn', 2, 's', 1, 'onset', 2, 'follow', false, 'fdelay', 0, 'unk', false, 'T', 20, 'r', 1, 'delay', 1, 'offset', 8);
[E, ~] = link_env('reset', PP, K, spec, 1, RandStream('mt19937ar', 'Seed', 1));
seq = [K.na fd fd fd fd fd fd fd fd fd K.na K.na];
[fs, rel] = deal(false(1, numel(seq))); sc = zeros(1, numel(seq));
for t = 1:numel(seq)
    [E, ~, ~, info] = link_env('step', E, PP, K, seq(t));
    fs(t) = info.false_switch; rel(t) = info.released; sc(t) = info.sc_eff;
end
verifyEqual(tc, sc, [1 2 2 2 2 2 2 1 1 1 1 1]);
verifyEqual(tc, find(rel), 11);
verifyFalse(tc, any(fs));
R = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', fd), 3);
verifyEqual(tc, [R.cfg_end, R.rel_t, R.on_end], [fd NaN 1]);
verifyEqual(tc, R.cost_end, K.cost(fd), 'AbsTol', 1e-12);
R0 = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', K.na), 3);
verifyEqual(tc, [R0.cfg_end, R0.rel_t, R0.on_end], [K.na 0 0]);
spec.offset = Inf; R = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', fd), 3);
verifyTrue(tc, isnan(R.rel_t) && isnan(R.cfg_end));
verifyNotEmpty(tc, strfind(fileread(which('evaluate_policies')), 'for b = 1:numel(so), so{b}.offset = so{b}.onset + OFF_AFTER; end'));
end

function test_harmed_readings(tc)
% KPI 4 beside its proposal reading on the harmed episodes only (no response does not
% restore them), its envelope on validation alike, KPI 8 on them; the edge map's REC_h,
% PROT_h and the no-response attribution mark.
[~, K] = toy_world(true);
ih = sub2ind(size(K.restored), [1 2], [1 1], K.na * [1 1], [1 1], [1 1]);
verifyEqual(tc, ~(K.restored(ih) & K.restored_plr(ih)), [false true]);
src = fileread(which('evaluate_policies'));
verifyNotEmpty(tc, strfind(src, 'h = ~(K.restored(ih) & K.restored_plr(ih));'));
verifyNotEmpty(tc, strfind(src, 'HV = harmed(RV, K);'));
verifyNotEmpty(tc, strfind(src, '''per_threat_h'', PTh'));
verifyNotEmpty(tc, strfind(src_of('measure_all_kpis'), ...
    'ph = P.KP.per_threat_h(:, strcmp(P.KP.show, P.POL{iD})); n_ok = sum(ph >= 50);'));
src = src_of('edge_map');
verifyNotEmpty(tc, strfind(src, 'P.prot_h = held_verdict(F.held_k(h, v), F.ep_n(h, v), F.geo(h), TGT.prot, hf, B);'));
verifyNotEmpty(tc, strfind(src, 'X.nresp(q, s) = Vn.verdict;'));
end

function test_dqn_deployment_kinds(tc)
% C2 scores every run with and without the escalation and may deploy the DQN without it
% ('dqn'); every reader runs the deployed kind.
Q = struct('agent', struct('k', 1), 'agents', {{struct('k', 2)}}, 'rule_sel', struct());
[kind, ag] = policy_setup('dqn', Q, 1, [], [], [], 1);
verifyEqual(tc, {kind, ag.k}, {'dqn', 1});
verifyNotEmpty(tc, strfind(fileread(which('evaluate_policies')), 'dep = Q.deployed; if strcmp(dep, ''dqn''), dep = POL{iBase}; end'));
verifyNotEmpty(tc, strfind(src_of('edge_map'), '''dqn'', ''DQN'''));
verifyNotEmpty(tc, strfind(fileread(which('measure_latency')), 'kindD = ''dqn_esc''; if strcmp(dep, ''dqn''), kindD = ''dqn''; end'));
for f = {'experiment_unknown_threat', 'experiment_combo_generalization'}
    verifyNotEmpty(tc, strfind(fileread(which(f{1})), 'dqn_eval_batches(DK, PP, K, specs, Q.agent'), f{1});
end
src = fileread(which('train_dqn'));
verifyNotEmpty(tc, strfind(src, 'xe = ev(''dqn_esc'', PPc, ag, struct()); xn = ev(''dqn'', PPc, ag, struct());'));
verifyNotEmpty(tc, strfind(src, ['[deployed, fa_bound_met, ir] = choose_deployed(gate, fa_up(B.fa_w, B.n_w), rr, rb_up, ' ...
    'FA_BOUND, B.held, sel_kind);']));
end

function test_rule_settings_on_validation(tc)
% The rule's settings are chosen on validation in C2 against the setting in force: the
% nulling threshold among mu + 3 sigma (+ 2 dB) of the clean validation frames' predicted
% MMSE gain, 3, 6 and 9 dB, the quiet-slot branch on and off, the dwell, the unknown flag's
% retention and override, the escalation on a drop; stored with the agent (dec, rule_sel).
src = fileread(which('train_dqn'));
verifyNotEmpty(tc, strfind(src, 'TH = [mu_s(1) + 3 * mu_s(2), mu_s(1) + 3 * mu_s(2) + 2, TH];'));
verifyNotEmpty(tc, strfind(src, 'v{end+1} = struct(''unk_mode'', md{1}, ''unk_retain'', rt, ''maha_thr'', unk_threshold(PP.maha_val, rt));'));
verifyNotEmpty(tc, strfind(src, 'for f = fieldnames(Ssel)'', rule_sel.(f{1}) = Ssel.(f{1}); end'));
verifyNotEmpty(tc, strfind(src, '''pools_created'', ''maha_thr'', ''dec'', ''-v7.3'''));
verifyNotEmpty(tc, strfind(src, 'maha_thr = dec.maha_thr;'));
end

%% ---------- revised proposal KPIs ----------
function test_per_metrics_traces(tc)
% PER after onset over the frames that carry a packet (a coded link's gap left out), the
% delivered payload (goodput factor x (1 - packet loss), none in the gap) and the recovery
% time from the detection frame until the packet loss stays restored for the whole window.
T = 12; NE = 4; post = repmat((1:T)' >= 3, 1, NE);
fer = zeros(T, NE); gap = false(T, NE); gpl = ones(T, NE);
fer(3:6, 1) = 1;
fer(3:4, 2) = 1; gap(5:7, 2) = true; gpl(5:T, 2) = 0.5;
fer(3:T, 3) = 1;
rplr = fer == 0 & ~gap;
M = per_metrics(fer, post, gap, rplr, gpl, [1 NaN 0 2], 5);
verifyEqual(tc, M.per_post, [0.4, 2/7, 1, 0], 'AbsTol', 1e-12);
verifyEqual(tc, M.dlv_post, [0.6, 0.25, 0, 1], 'AbsTol', 1e-12);
verifyEqual(tc, M.t_rec_det, [3 NaN NaN 0]);
M = per_metrics(fer, post, gap, rplr, gpl, [1 NaN 0 2], 7);      % episode 1 stays restored 6 cycles only
verifyEqual(tc, M.t_rec_det, [NaN NaN NaN 0]);
M = per_metrics(fer, false(T, NE), gap, rplr, gpl, [1 1 1 1], 5);
verifyTrue(tc, all(isnan([M.per_post, M.dlv_post, M.t_rec_det])));
end


function test_rollout_per_fields(tc)
% rollout_policy.m gives every episode its PER, delivered payload and recovery time from the
% detection: the static link under a jammer loses every packet, a configuration the jammer
% cannot reach loses none and delivers its goodput factor; detection time plus the recovery
% from it is T_rec where BER and packet loss restore together; evaluate_policies.m reports them.
[PP, K] = toy_world(true);
fd = find(strcmp(PP.actions, 'freq_diversity'));
spec = struct('scn', [2 2], 's', [1 1], 'onset', [3 3], 'follow', false(1, 2), 'fdelay', [0 0], 'unk', false(1, 2), ...
    'T', 20, 'r', [1 1]);
R = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', K.na), 4);
verifyEqual(tc, [R.per_post, R.dlv_post], [1 1 0 0]);
verifyTrue(tc, all(isnan(R.t_rec_det)));
R = rollout_policy('fixed', PP, K, spec, 1, [], struct('fixed', fd), 4);
verifyEqual(tc, [R.per_post, R.dlv_post], [0 0 1 1]);
PP.gp(fd) = 0.5; K2 = link_env('tables', PP);
R = rollout_policy('fixed', PP, K2, spec, 1, [], struct('fixed', fd), 4);
verifyEqual(tc, R.dlv_post, [0.5 0.5]);
R = rollout_policy('rule_esc', PP, K, spec, 1, [], struct(), 8);
d = isfinite(R.t_rec_det);
verifyTrue(tc, any(d));
verifyEqual(tc, R.t_conf(d) + R.t_rec_det(d), R.t_rec(d));
src = fileread(which('evaluate_policies'));
verifyNotEmpty(tc, strfind(src, '[LK, lines] = lect_kpis(ALL, POL, LBL, iDQN, PP.scen, payload_bps, C.period_ms, struct(''rr'', true));'));
verifyNotEmpty(tc, strfind(src, '''offset_after'', OFF_AFTER, ''lect'', LK);'));
end

function test_per_reduction(tc)
% PER reduction vs the static link: 1 - sum(PER policy) / sum(PER static) over the same
% episodes (paired), the episodes of one flight geometry resampled together; an episode with
% a NaN under either policy is left out; a reference that loses no packet gives NaN.
ref = [0.5 0.5 0.4 0.4 0.2 NaN]; pol = [0.1 0.1 0.2 0.2 0.1 0];
cl = [1 1 2 2 3 4];
[m, lo, hi] = per_reduction(pol, ref, cl, 500, 3);
verifyEqual(tc, m, 1 - 0.7 / 2, 'AbsTol', 1e-12);
verifyLessThanOrEqual(tc, lo, m); verifyGreaterThanOrEqual(tc, hi, m);
verifyEqual(tc, per_reduction(ref(1:4), ref(1:4), cl(1:4), 100, 1), 0, 'AbsTol', 1e-12);
verifyTrue(tc, isnan(per_reduction([0 0], [0 0], [1 2], 100, 1)));
end

function test_lect_kpis_readings(tc)
% The revised proposal's readings (lect_kpis.m) on the recoverable jamming episodes: the PER
% reduction of rule + escalation and of the escalation without the detector vs the static
% link, per jamming threat, the CNN's share; recovery from detection, the onset-to-detection
% time and T_rec (median, p90, never); goodput in bit/s.
POL = {'none', 'random', 'fixed', 'rule_esc', 'blind_esc', 'table', 'dqn_esc', 'oracle'};
LBL = {'no response', 'random', 'fixed', 'rule + escalation', 'no detector + escalation', 'table', 'DQN + escalation', 'oracle'};
[ALL, scen] = lect_world(POL);
[L, lines] = lect_kpis(ALL, POL, LBL, 4, scen, 5e4, 20);
verifyEqual(tc, {L.per.policy}, {'rule_esc', 'blind_esc'});
verifyEqual(tc, [L.per.n], [4 4]);
verifyEqual(tc, [L.per.red_pct], 100 * [1 - 0.6 / 1.8, 1 - 1.4 / 1.8], 'AbsTol', 1e-9);
verifyEqual(tc, [L.per.met], [true false]);
verifyEqual(tc, L.per(1).per_ref_pct, 45, 'AbsTol', 1e-9);
verifyEqual(tc, {L.per_threat.threat}, {'jamming', 'tone_jamming'});
verifyEqual(tc, {L.per_threat.band}, {'wideband', 'narrowband'});
verifyEqual(tc, [L.per_threat(1).red_pct(1), L.per_threat(2).red_pct(1)], [80 50], 'AbsTol', 1e-9);
verifyEqual(tc, L.cnn.per_red_pct, 100 * (1 - 0.6 / 1.4), 'AbsTol', 1e-9);
verifyEqual(tc, L.cnn.gput_bps, 1e4, 'AbsTol', 1e-6);
sel = @(s, p) L.rec(strcmp({L.rec.set}, s) & strcmp({L.rec.policy}, p));
verifyEqual(tc, unique({L.rec.policy}, 'stable'), {'none', 'blind_esc', 'rule_esc', 'dqn_esc'});
r = sel('recoverable threat episodes', 'rule_esc');
verifyEqual(tc, [r.n, r.det.median, r.det.p90, r.rec_det.median, r.rec_det.p90, r.rec_det.never_pct], [6 1 2 3 5 0]);
verifyEqual(tc, r.det.never_pct, 100 / 6, 'AbsTol', 1e-9);
verifyEqual(tc, [r.t_rec.median, r.t_rec.p90], [4 6]);
r = sel('recoverable jamming episodes', 'rule_esc');
verifyEqual(tc, [r.n, r.det.median, r.det.p90, r.det.never_pct, r.rec_det.median, r.rec_det.p90], [4 1 2 25 3 4]);
r = sel('recoverable threat episodes', 'none');
verifyTrue(tc, isnan(r.rec_det.median)); verifyEqual(tc, r.rec_det.never_pct, 100);
g = L.gput(strcmp({L.gput.policy}, 'rule_esc'));
verifyEqual(tc, [g.bps, g.bps_jam], [5e4 * 5.5 / 7, 42500], 'AbsTol', 1e-6);
verifyTrue(tc, any(strcmp({L.gput.policy}, 'oracle')));
verifyTrue(tc, any(contains(lines, '-> MET')));
verifyEqual(tc, {L.verdict.scenario}, {'narrowband', 'wideband'});
verifyEqual(tc, {L.verdict.threat}, {'tone_jamming', 'jamming'});
verifyEqual(tc, [L.verdict.red_pct], [50 80], 'AbsTol', 1e-9);
verifyEqual(tc, {L.verdict.verdict}, {'MET (not committed)', 'MET (not committed)'});   % one geometry each: no interval
verifyEqual(tc, {L.per.verdict}, {'MET (committed)', 'NOT MET'});
verifyEqual(tc, L.recoverable, 'all36');
L2 = lect_kpis(ALL, POL, LBL, 7, scen, 5e4, 20);                   % a deployed DQN is read too
verifyEqual(tc, {L2.per.policy}, {'rule_esc', 'blind_esc', 'dqn_esc'});
end

function test_lect_kpis_verdict(tc)
% The primary PER verdict per lecturer scenario (lect_kpis.m L.verdict): narrowband =
% tone_jamming, wideband = jamming, rule + escalation's reduction vs the static link; MET
% (committed) when the 95% lower bound clears 30%, MET (not committed) when only the point
% does, NOT MET otherwise or without episodes; the five threats pooled are the extension.
POL = {'none', 'rule_esc', 'blind_esc'}; LBL = {'no response', 'rule + escalation', 'no detector + escalation'};
scen = {'none', 'jamming', 'tone_jamming'};
B = struct('scn', [3 3 3 3 2 2 2 2], 'recoverable', true(1, 8), 'recoverable_core', true(1, 8), ...
    'threat', true(1, 8), 'geom', 1:8, 'ok_post', 0.5 * ones(1, 8), 't_conf', ones(1, 8), 't_rec_det', ones(1, 8), ...
    't_rec', 2 * ones(1, 8), 'dlv_post', 0.5 * ones(1, 8), 'gput_post', 0.5 * ones(1, 8));
ALL = {B, B, B};
for k = 1:3, ALL{k}.per_post = 0.5 * ones(1, 8); end
ALL{2}.per_post = [0 0.5 0.5 0 0.1 0.1 0.1 0.1];        % tone 50%, two of four geometries; jamming 80% on every one
[L, lines] = lect_kpis(ALL, POL, LBL, 2, scen, 5e4, 20);
v = L.verdict;
verifyEqual(tc, {v.scenario}, {'narrowband', 'wideband'});
verifyEqual(tc, [v.n], [4 4]);
verifyEqual(tc, [v.red_pct], [50 80], 'AbsTol', 1e-9);
verifyLessThan(tc, v(1).ci(1), 30);
verifyGreaterThanOrEqual(tc, v(2).ci(1), 30);
verifyEqual(tc, {v.verdict}, {'MET (not committed)', 'MET (committed)'});
verifyEqual(tc, [v.met; v.committed], [true true; false true]);
verifyEqual(tc, {v.policy}, {'rule_esc', 'rule_esc'});
verifyTrue(tc, any(startsWith(lines, '  PRIMARY narrowband (tone_jamming), 4 recoverable episodes, static PER 50.00%: rule + escalation reduction 50.0% [') & ...
    endsWith(lines, '-> MET (not committed)')));
verifyTrue(tc, any(startsWith(lines, '  PRIMARY wideband (jamming), 4 recoverable episodes') & endsWith(lines, '-> MET (committed)')));
i = find(startsWith(lines, '  extension, the five jamming threats pooled (8 recoverable episodes; jamming, noise_burst'));
verifyNumElements(tc, i, 1);
verifyGreaterThan(tc, i, find(startsWith(lines, '  PRIMARY wideband'), 1));
verifyEqual(tc, L.per(1).red_pct, 65, 'AbsTol', 1e-9);
verifyEqual(tc, L.per(1).verdict, ternary_(L.per(1).ci(1) >= 30, 'MET (committed)', 'MET (not committed)'));
ALL{2}.per_post(5:8) = 0.4;                                % jamming 20%
ALL = cellfun(@(R) setfield(R, 'threat', [false(1, 4), true(1, 4)]), ALL, 'UniformOutput', false); %#ok<SFLD>
[L, lines] = lect_kpis(ALL, POL, LBL, 2, scen, 5e4, 20);
verifyEqual(tc, [L.verdict.n], [0 4]);
verifyEqual(tc, {L.verdict.verdict}, {'NOT MET', 'NOT MET'});
verifyTrue(tc, any(strcmp(lines, '  PRIMARY narrowband (tone_jamming): no recoverable episodes -> NOT MET')));
verifyTrue(tc, any(startsWith(lines, '  PRIMARY wideband (jamming), 4 recoverable episodes') & endsWith(lines, 'reduction 20.0% [20.0, 20.0] -> NOT MET')));
end

function [ALL, scen] = lect_world(POL)
% Eight episodes of every policy in POL: jamming (1, 2, 7), tone_jamming (3, 4, 8), path_loss
% (5, 6); episode 7 not recoverable, episode 8 without its threat on the air; episode 2
% recoverable only by a configuration outside the core action set.
% The policies without the detector share one set of readings, every other policy another.
scen = {'none', 'jamming', 'tone_jamming', 'path_loss'};
B = struct('scn', [2 2 3 3 4 4 2 3], 'recoverable', logical([1 1 1 1 1 1 0 1]), ...
    'recoverable_core', logical([1 0 1 1 1 1 0 1]), ...
    'threat', logical([1 1 1 1 1 1 1 0]), 'geom', [1 1 2 2 3 3 4 5], 'ok_post', 0.5 * ones(1, 8));
ALL = cell(1, numel(POL));
for k = 1:numel(POL)
    R = B;
    switch POL{k}
        case 'none'
            R.per_post = [0.5 0.5 0.4 0.4 0.6 0.6 0.9 0.2]; R.dlv_post = [0.5 0.5 0.6 0.6 0.4 0.4 0.1 0.8];
            R.t_conf = [1 1 1 1 1 1 NaN NaN]; R.t_rec_det = nan(1, 8); R.t_rec = nan(1, 8);
        case {'blind_esc', 'blind_core'}
            R.per_post = [0.3 0.3 0.4 0.4 0.3 0.3 0.9 0.2]; R.dlv_post = [0.7 0.7 0.6 0.6 0.7 0.7 0.1 0.8];
            R.t_conf = [2 3 3 2 2 2 NaN NaN]; R.t_rec_det = [5 6 NaN NaN 4 4 NaN NaN]; R.t_rec = [7 9 NaN NaN 6 6 NaN NaN];
        otherwise
            R.per_post = [0.1 0.1 0.2 0.2 0 0 0.9 0.2]; R.dlv_post = [0.9 0.9 0.8 0.8 1 1 0.1 0.8];
            R.t_conf = [1 2 NaN 0 1 1 NaN NaN]; R.t_rec_det = [3 4 NaN 2 0 5 NaN NaN]; R.t_rec = [4 6 NaN 2 1 6 NaN NaN];
            if strcmp(POL{k}, 'oracle'), R.t_conf(:) = NaN; R.t_rec_det(:) = NaN; end
    end
    R.gput_post = R.dlv_post; R.recovered = isfinite(R.t_rec);
    ALL{k} = R;
end
end

function test_three_state_view(tc)
% The detector's confusion matrix as the three link states: the rows of none, tone_jamming
% and jamming only; a frame read as another class is an error of its state (column other),
% precision over the three states' frames.
classes = {'none', 'jamming', 'path_loss', 'tone_jamming', 'spoofing'};
cm = [90 2 3 1 4; 5 80 5 10 0; 10 10 70 5 5; 2 3 0 85 10; 1 1 1 1 96];
V = three_state_view(cm, classes);
verifyEqual(tc, V.cm, [90 1 2 7; 2 85 3 10; 5 10 80 5]);
verifyEqual(tc, V.recall, [0.9 0.85 0.8], 'AbsTol', 1e-12);
p = [90 / 97, 85 / 96, 80 / 85];
verifyEqual(tc, V.precision, p, 'AbsTol', 1e-12);
f1 = 2 * p .* V.recall ./ (p + V.recall);
verifyEqual(tc, V.macro_f1, mean(f1), 'AbsTol', 1e-12);
verifyEqual(tc, V.n, [100 100 100]);
verifyError(tc, @() three_state_view(eye(3), {'none', 'jamming', 'path_loss'}), 'three_state_view:class');
end

function test_lect_kpis_summary(tc)
% measure_all_kpis.m reports the revised proposal's readings beside the KPIs: the three link
% states of the KPI 1 reading (every Eb/N0 and from the threshold, the saved predictions) and
% of the third test set, the PER reduction beside KPI 4, recovery and goodput beside KPI 5;
% saved as LECT.
d = fullfile(tc.TestData.tmp, 'lectkpi'); mkdir(fullfile(d, 'results')); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
classes = {'none', 'jamming', 'path_loss', 'tone_jamming', 'spoofing'};
cm = [90 2 3 1 4; 5 80 5 10 0; 10 10 70 5 5; 2 3 0 85 10; 1 1 1 1 96];
metrics = struct('overall_accuracy_pct', 90, 'macro_f1_pct', 88, 'ci95', struct('macro_f1', [86 90]), ...
    'classes', {classes}, 'class_f1_above_threshold_pct', [90 91 92 93 94]', 'snr_breakdown', ...
    struct('snr_db', {0, 3}, 'macro_f1_pct', {80, 92}), 'macro_f1_above_threshold_pct', 91, 'kpi1_threshold_db', 3, ...
    'conf_mat', cm, 'test_set', 'third test set');
[it, ip] = find(cm > 0); n = cm(cm > 0);
yt = repelem(it, n); yp = repelem(ip, n);
pred = struct('y_true', categorical(classes(yt)', classes), 'y_pred', categorical(classes(yp)', classes), ...
    'ebno', 6 * ones(numel(yt), 1)); %#ok<NASGU>
save('results/eval_detector_metrics_fresh2.mat', 'metrics');
save('results/detector_predictions_fresh2.mat', 'pred');
f = kpi1_file('eval_detector_metrics');
if ~strcmp(f, 'results/eval_detector_metrics_fresh2.mat')
    metrics.test_set = 'fourth test set'; save(f, 'metrics');
    save(kpi1_file('detector_predictions'), 'pred');
end
POL = {'none', 'random', 'fixed', 'rule_esc', 'blind_esc', 'table', 'dqn_esc', 'oracle'};
LBL = {'no response', 'random', 'fixed', 'rule + escalation (deployed)', 'no detector + escalation', 'table', ...
    'DQN + escalation', 'oracle'};
[ALL, scen] = lect_world(POL); iDQN = 4; RES = {}; set_names = {'single'}; %#ok<NASGU>
show = {'none', 'fixed', 'rule_esc', 'blind_esc', 'table', 'dqn_g1', 'dqn_esc', 'oracle'};
KP = struct('threats', {{'jamming', 'tone_jamming', 'path_loss'}}, 'show', {show}, 'per_threat', 95 * ones(3, 8), ...
    'recoverable_share', ones(3, 1), 'sev_names', {{'nominal'}}, 'per_threat_sev', 95 * ones(3, 1, 8), ...
    'far', struct('policy', LBL{4}, 'k', 1, 'n', 700, 'upper', 0.01, 'per_cycle', 1e-4), 'ebno_thr', 3, ...
    'per_speed', 95 * ones(2, 8), 'speed_bins', [0 80 161], 'lect', lect_kpis(ALL, POL, LBL, iDQN, scen, 5e4, 20)); %#ok<NASGU>
save('results/policy_evaluation.mat', 'RES', 'POL', 'LBL', 'set_names', 'iDQN', 'KP', 'ALL');
evalc('measure_all_kpis');
S = load('results/kpi_summary.mat', 'KPI', 'LECT'); K = S.KPI;
k1 = strjoin(K([K.id] == 1).detail, newline);
verifyNotEmpty(tc, strfind(k1, ['three link states (revised proposal; third test set, saved confusion matrix, every ' ...
    'Eb/N0; frames of none / tone_jamming / jamming, another class read is an error): recall narrowband 85.00%, ' ...
    'wideband 80.00% (>= 85% each: not met), clean 90.00%']));
verifyNotEmpty(tc, strfind(k1, 'three link states from 3 dB (the KPI 1 threshold, saved predictions)'));
verifyEqual(tc, S.LECT.three_above.macro_f1, S.LECT.three.macro_f1, 'AbsTol', 1e-12);   % every frame above the threshold
verifyEqual(tc, S.LECT.three.recall, [0.9 0.85 0.8], 'AbsTol', 1e-12);
k4 = strjoin(K([K.id] == 4).detail, newline);
verifyNotEmpty(tc, strfind(k4, 'recoverable jamming episodes (4)'));
verifyNotEmpty(tc, strfind(k4, 'reduction 66.7% ['));
verifyNotEmpty(tc, strfind(k4, '-> MET (committed) (target >= 30%)'));
verifyNotEmpty(tc, strfind(k4, ['PER vs the static link (revised proposal, full action set), PRIMARY per jamming scenario ' ...
    '(lecturer: reduction >= 30%; committed when the 95% lower bound clears it), rule + escalation (deployed): narrowband ' ...
    '(tone_jamming, 2 recoverable episodes) 50.0% [NaN, NaN] -> MET (not committed); wideband (jamming, 2 recoverable ' ...
    'episodes) 80.0% [NaN, NaN] -> MET (not committed)']));
verifyNotEmpty(tc, strfind(k4, 'full action set), extension: the five jamming threats pooled, recoverable jamming episodes (4)'));
verifyLessThan(tc, strfind(k4, 'full action set), PRIMARY'), strfind(k4, 'full action set), extension'));
verifyNotEmpty(tc, strfind(k4, 'tone_jamming (narrowband) 50.0%'));
k5 = strjoin(K([K.id] == 5).detail, newline);
verifyNotEmpty(tc, strfind(k5, ['rule + escalation (deployed): onset->detection 1/2 (never 17%), detection->restored ' ...
    '3/5 (never 0%), T_rec from onset 4/6 (never 17%)']));
verifyNotEmpty(tc, strfind(k5, 'rule + escalation (deployed) 39286 ['));
verifyEqual(tc, S.LECT.pol.payload_bps, 5e4);
verifyNotEmpty(tc, strfind(k1, 'three-state CNN on spectrograms only (deliverable 2): PENDING -> train_core_cnn (B3c)'));
mt = @(mf, rc, fa) struct('macro_f1', mf, 'recall', rc, 'fa', fa);
core = struct('test_set', 'data/splits_fresh3.mat', 'N', 5, 'metrics', {{mt(0.9, [0.95 0.9 0.88], 0.05), ...
    mt(0.93, [0.97 0.92 0.9], 0.03), mt(0.8, [0.9 0.8 0.7], 0.1)}}, 'boot', struct('macro_f1', [0.88 0.91; 0.92 0.94; 0.78 0.82]), ...
    'verdicts', {{'', '', '', ''; 'met (committed)', 'met (committed)', 'met (not committed)', 'met (committed)'; '', '', '', ''}}); %#ok<NASGU>
save('results/core_cnn.mat', 'core');
evalc('measure_all_kpis');
S = load('results/kpi_summary.mat', 'KPI', 'LECT'); K = S.KPI;
k1 = strjoin(K([K.id] == 1).detail, newline);
verifyNotEmpty(tc, strfind(k1, ['three-state CNN on spectrograms only (deliverable 2; data/splits_fresh3.mat, N = 5 cycles; ' ...
    'results/core_cnn.txt): macro-F1 93.00% [92.00, 94.00] met (committed); recall narrowband 92.00% met (committed), ' ...
    'wideband 90.00% met (not committed); false alarms 3.00% met (committed); the hybrid on the same frames: macro-F1 ' ...
    '90.00%, false alarms 5.00%']));
verifyEqual(tc, S.LECT.cnn.N, 5);
core.metrics{1} = []; save('results/core_cnn.mat', 'core');              % read without B3r: no hybrid on the same frames
evalc('measure_all_kpis');
S = load('results/kpi_summary.mat', 'KPI'); K = S.KPI;
k1 = strjoin(K([K.id] == 1).detail, newline);
verifyNotEmpty(tc, strfind(k1, ['false alarms 3.00% met (committed); no hybrid reading of this set before it ' ...
    '(docs/core_cnn_no_b3r.txt)']));
end

function test_lect_kpis_pending(tc)
% A policy evaluation saved before the revised proposal's readings shows them as PENDING
% beside KPI 4 and KPI 5, never as a number.
src = src_of('measure_all_kpis');
verifyNotEmpty(tc, strfind(src, '''beside KPI 4, PER vs the static link (revised proposal): PENDING, '''));
verifyNotEmpty(tc, strfind(src, 'save(''results/kpi_summary.mat'', ''KPI'', ''LECT'');'));
end


function test_profile_skip_stages(tc)
% profile.json's optional skip_stages: absent file, field or names skip nothing; one name or a
% list; a name that is no stage of run_stage.m or a list of other values is an error.
% run_stage.m prints the skipped stage's done marker as the takeover reads it.
d = tempname; mkdir(d); f = fullfile(d, 'profile.json'); known = {'A0', 'OHP', 'GCSA', 'KPI'};
verifyEmpty(tc, profile_skip_stages(f, known));
w = @(t) write_text(f, t);
w('{"profile":"profile 3","n_rx":3}'); verifyEmpty(tc, profile_skip_stages(f, known));
w('{"n_rx":3,"skip_stages":["OHP","GCSA"]}'); verifyEqual(tc, profile_skip_stages(f, known), {'OHP', 'GCSA'});
w('{"skip_stages":["OHP"]}'); verifyEqual(tc, profile_skip_stages(f, known), {'OHP'});
w('{"skip_stages":"GCSA"}'); verifyEqual(tc, profile_skip_stages(f, known), {'GCSA'});
w('{"skip_stages":[]}'); verifyEmpty(tc, profile_skip_stages(f, known));
w('{"skip_stages":["OHP","SURV4"]}'); verifyError(tc, @() profile_skip_stages(f, known), 'profile_skip_stages:unknown');
w('{"skip_stages":[1,2]}'); verifyError(tc, @() profile_skip_stages(f, known), 'profile_skip_stages:type');
src = fileread(which('run_stage'));
verifyNotEmpty(tc, strfind(src, 'skip = profile_skip_stages(''profile.json'', fieldnames(map));'));
fmt = '##### STAGE %s done in 0.0 min (skipped by profile.json) #####\n';
verifyNotEmpty(tc, strfind(src, ['fprintf(''' fmt ''', st);']));
line = sprintf(fmt, 'GCSA');
verifyEqual(tc, regexp(line, '##### STAGE [A-Za-z0-9]* done', 'match', 'once'), '##### STAGE GCSA done');
verifyNotEmpty(tc, regexp(line, '^##### STAGE ([A-Za-z0-9]*) done', 'once'));
end

%% ---------- core action set (revised proposal) ----------
function test_core_actions_exist(tc)
% The core action set is four of the 36 configurations under their exact names, and its
% escalation ladder holds every core configuration but no_action once.
A = policy_actions(); C = decision_config();
verifyEqual(tc, C.core_actions, {'no_action', 'channel_switch', 'rate_reduce', 'channel_switch+rate_reduce'});
verifyTrue(tc, all(ismember(C.core_actions, A)));
verifyEqual(tc, sort(C.ladder_core), sort(setdiff(C.core_actions, {'no_action'})));
verifyEqual(tc, C.ladder_core{1}, 'channel_switch+rate_reduce');
end

function test_rule_core_policy(tc)
% The rule on the core set: interference on our channel leaves it, a jammer a hop does not
% escape and a loss of our signal take the processing gain, a degraded link without a known
% cause both; benign and clean classes on a healthy link do nothing; every answer is core.
C = decision_config();
for c = {'jamming', 'reactive_jamming', 'spoofing', 'tone_jamming'}
    verifyEqual(tc, rule_core_policy(c{1}), 'channel_switch');
end
for c = {'sweeping_jammer', 'noise_burst', 'path_loss', 'antenna_fault', 'airframe_shadowing'}
    verifyEqual(tc, rule_core_policy(c{1}), 'rate_reduce');
end
verifyEqual(tc, rule_core_policy('none'), 'no_action');
verifyEqual(tc, rule_core_policy('benign_interference'), 'no_action');
verifyEqual(tc, rule_core_policy('unknown'), 'no_action');
verifyEqual(tc, rule_core_policy('benign_interference', true), 'channel_switch');
verifyEqual(tc, rule_core_policy('none', true), 'channel_switch+rate_reduce');
verifyEqual(tc, rule_core_policy('unknown', true), 'channel_switch+rate_reduce');
verifyEqual(tc, rule_core_policy('none', true, 10, 5), 'channel_switch');                   % interference in the quiet slot
verifyEqual(tc, rule_core_policy('none', true, 10, 5, false, [], false), 'channel_switch+rate_reduce');   % slot branch off
verifyEqual(tc, rule_core_policy('none', true, 4, 5), 'channel_switch+rate_reduce');
verifyEqual(tc, rule_core_policy('none', true, C.q_alarm_db), 'channel_switch');             % default alarm
verifyEqual(tc, rule_core_policy('none', false, -Inf, 3, true), 'rate_reduce');              % drop alarm, quiet slot
verifyEqual(tc, rule_core_policy('unknown', true, -Inf, 3, true), 'rate_reduce');
verifyEqual(tc, rule_core_policy('none', false, 10, 3, true), 'no_action');                  % interference: no drop answer
verifyEqual(tc, rule_core_policy('benign_interference', false, -Inf, 3, true), 'no_action');
B = @(d, cur, g) struct('drop_db', d, 'current', cur, 'current_db', g);
verifyEqual(tc, rule_core_policy('path_loss', false, -Inf, 3, false, B(5, 'no_action', 0)), 'rate_reduce');
verifyEqual(tc, rule_core_policy('path_loss', false, -Inf, 3, false, B(5, 'channel_switch+rate_reduce', 6)), ...
    'channel_switch+rate_reduce');                                                           % its gain covers the drop
verifyEqual(tc, rule_core_policy('path_loss', false, -Inf, 3, false, B(-0.5, 'no_action', 0)), 'no_action');
verifyEqual(tc, rule_core_policy('none', false, -Inf, 3, true, B(8, 'rate_reduce', 6)), 'rate_reduce');
cls = {'jamming', 'reactive_jamming', 'spoofing', 'tone_jamming', 'sweeping_jammer', 'noise_burst', 'path_loss', ...
    'antenna_fault', 'airframe_shadowing', 'benign_interference', 'none', 'unknown'};
for c = cls
    for deg = [false true]
        for q = [-Inf 10]
            for dr = [false true]
                verifyTrue(tc, ismember(rule_core_policy(c{1}, deg, q, 5, dr), C.core_actions));
                verifyTrue(tc, ismember(rule_core_policy(c{1}, deg, q, 5, dr, B(3, 'no_action', 0)), C.core_actions));
            end
        end
    end
end
end

function test_core_decide_escalation(tc)
% Through the decision cycle the core rule applies channel_switch to a jammer it names, and
% when the link stays degraded escalates along the core ladder, never outside the core set;
% the full rule escalates along its own ladder. The option is the rule's only.
C = decision_config(); A = policy_actions();
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0);
na = find(strcmp(A, 'no_action'));
obs = struct('probs', double(strcmp(cls, 'jamming')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
obs.feat(feature_index('log_ber')) = -1; obs.feat(feature_index('crc_fail')) = 1;
runs = {struct('core', true), struct()};
first = {{'channel_switch', 'channel_switch+rate_reduce'}, {'channel_switch', C.ladder{1}}};
for k = 1:2
    mem = []; cfg = na; ch = {}; esc = [];
    for t = 1:30
        o = obs; o.cfg_link = cfg;
        [a, mem, d] = policy_decide('rule_esc', o, cfg, mem, PP, [], runs{k});
        if a ~= cfg, ch{end+1} = A{a}; esc(end+1) = d.escalated; end %#ok<AGROW>
        cfg = a;
    end
    verifyGreaterThanOrEqual(tc, numel(ch), 2);
    verifyEqual(tc, ch(1:2), first{k});
    verifyEqual(tc, double(esc(1:2)), [0 1]);
    if k == 1, verifyTrue(tc, all(ismember(ch, C.core_actions))); end
end
% without the detector: every cycle reads unknown, the alarm from the degradation; the core
% answer to a degraded link without a known cause holds both core elements
mem = []; cfg = na; ch = {};
for t = 1:30
    o = obs; o.cfg_link = cfg;
    [a, mem] = policy_decide('blind_esc', o, cfg, mem, PP, [], struct('core', true));
    if a ~= cfg, ch{end+1} = A{a}; end %#ok<AGROW>
    cfg = a;
end
verifyNotEmpty(tc, ch);
verifyEqual(tc, ch{1}, 'channel_switch+rate_reduce');
verifyTrue(tc, all(ismember(ch, C.core_actions)));
verifyError(tc, @() policy_decide('table_esc', obs, na, [], PP, [], struct('core', true, 'table', na * ones(1, numel(cls)), ...
    'table_unknown', na)), 'policy_decide:core');
verifyError(tc, @() policy_decide('dqn', obs, na, [], PP, [], struct('core', true)), 'policy_decide:core');
end

function test_core_decide_core_pools(tc)
% On pools that hold only the core action set (CORE_BW's pools), the core rule and blind_core
% escalate without the full ladder's configurations, and choose by name what they choose on
% the full set; the full rule still refuses pools without its ladder.
C = decision_config(); AF = policy_actions(); AC = C.core_actions;
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
obs = struct('probs', double(strcmp(cls, 'jamming')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
obs.feat(feature_index('log_ber')) = -1; obs.feat(feature_index('crc_fail')) = 1;
for kind = {'rule_esc', 'blind_esc'}
    ch = cell(1, 2); esc = cell(1, 2);
    for s = 1:2
        A = {AF, AC}; A = A{s};
        PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0);
        na = find(strcmp(A, 'no_action')); mem = []; cfg = na;
        for t = 1:30
            o = obs; o.cfg_link = cfg;
            [a, mem, d] = policy_decide(kind{1}, o, cfg, mem, PP, [], struct('core', true));
            if a ~= cfg, ch{s}{end+1} = A{a}; esc{s}(end+1) = d.escalated; end
            cfg = a;
        end
    end
    verifyGreaterThanOrEqual(tc, numel(ch{2}), 2);
    verifyEqual(tc, ch{2}, ch{1});
    verifyEqual(tc, esc{2}, esc{1});
    verifyTrue(tc, any(esc{2}));
end
PP = struct('actions', {AC}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0);
na = find(strcmp(AC, 'no_action'));
verifyError(tc, @() policy_decide('rule_esc', obs, na, [], PP, [], struct()), ?MException);
end

function test_rule_dwell_tried(tc)
% On a link that stays degraded (one incident), the consecutive dwell ('run') commits the class
% answer again after an escalation left it, the group dwell never commits a configuration
% tried in the incident; alike for rule_esc and blind_esc, full and core. The dwell is a
% validation choice of train_dqn.m, applied to every reader through decision_settings.m.
A = policy_actions();
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
na = find(strcmp(A, 'no_action'));
obs = struct('probs', double(strcmp(cls, 'jamming')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
obs.feat(feature_index('log_ber')) = -1; obs.feat(feature_index('crc_fail')) = 1;
runs = {'rule_esc', struct(); 'rule_esc', struct('core', true); 'blind_esc', struct(); 'blind_esc', struct('core', true)};
for dw = {'run', 'group'}
    PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'rule_dwell', dw{1});
    for k = 1:size(runs, 1)
        mem = []; cfg = na; ch = {}; esc = [];
        for t = 1:40
            o = obs; o.cfg_link = cfg;
            [a, mem, d] = policy_decide(runs{k, 1}, o, cfg, mem, PP, [], runs{k, 2});
            if a ~= cfg, ch{end+1} = A{a}; esc(end+1) = d.escalated; end %#ok<AGROW>
            cfg = a;
        end
        rep = 0;
        for j = 2:numel(ch)
            if any(strcmp(ch(1:j-1), ch{j})), rep = j; break; end
        end
        verifyGreaterThanOrEqual(tc, numel(ch), 3);
        verifyEqual(tc, double(esc(2)), 1);
        if strcmp(dw{1}, 'run')
            verifyGreaterThan(tc, rep, 0);
            if rep > 0, verifyEqual(tc, double([esc(rep), strcmp(ch{rep}, ch{1})]), [0 1]); end
        else
            verifyEqual(tc, rep, 0);
        end
    end
end
src = fileread(which('train_dqn'));
verifyNotEmpty(tc, strfind(src, ['STEPS(end+1) = struct(''name'', ''proposal dwell'', ''var'', {{struct(''rule_dwell'', ' ...
    '''run''), struct(''rule_dwell'', ''group'')}});']));
for f = {'evaluate_policies', 'experiment_core_bw'}
    verifyNotEmpty(tc, strfind(fileread(which(f{1})), 'PP = decision_settings(PP, Q);'));
end
end

function test_core_policies_rollout(tc)
% rule_core and blind_core (policy_setup.m) run as rule_esc and blind_esc on the core set: on
% a jammer that a hop escapes both recover; on one no configuration escapes they escalate
% and every configuration they request stays in the core set. evaluate_policies.m runs them
% after every other policy, on the same episode sets and seeds.
C = decision_config();
Q = struct('agent', [], 'agents', {{}}, 'rule_sel', []);
[kind, ~, opt] = policy_setup('rule_core', Q, 1, 1, 1, [], 1);
verifyEqual(tc, kind, 'rule_esc'); verifyTrue(tc, opt.core);
[kind, ~, opt] = policy_setup('blind_core', Q, 1, 1, 1, [], 1);
verifyEqual(tc, kind, 'blind_esc'); verifyTrue(tc, opt.core);
[kind, ~, opt] = policy_setup('rule_esc', Q, 1, 1, 1, [], 1);
verifyEqual(tc, kind, 'rule_esc'); verifyFalse(tc, isfield(opt, 'core'));
[PP, K] = toy_world(true);
ic = find(ismember(PP.actions, C.core_actions));
spec = struct('scn', [2 2], 's', [1 1], 'onset', [3 3], 'follow', false(1, 2), 'fdelay', [0 0], 'unk', false(1, 2), ...
    'T', 30, 'r', [1 1]);
for p = {'rule_core', 'blind_core'}
    [kind, ag, opt] = policy_setup(p{1}, Q, 1, 1, 1, [], K.na);
    R = rollout_policy(kind, PP, K, spec, 1, ag, opt, 8);
    verifyTrue(tc, all(R.recovered));
    verifyTrue(tc, all(ismember(R.cfg_trace(:), ic)));
end
for a = 1:numel(PP.actions), PP.pools(2, :, a, 1) = PP.pools(2, :, K.na, 1); end   % no configuration escapes
K = link_env('tables', PP);
for p = {'rule_core', 'blind_core'}
    [kind, ag, opt] = policy_setup(p{1}, Q, 1, 1, 1, [], K.na);
    R = rollout_policy(kind, PP, K, spec, 1, ag, opt, 8);
    verifyTrue(tc, all(R.esc >= 1));
    verifyTrue(tc, all(ismember(R.cfg_trace(:), ic)));
end
src = fileread(which('evaluate_policies'));
verifyNotEmpty(tc, strfind(src, 'POL = [POL, {''rule_core'', ''blind_core''}];'));
verifyNotEmpty(tc, strfind(src, ['RES{si, pk} = policy_run_set(kind, PP, K, sets(si).spec, sets(si).split, ag, opt, ' ...
    '20000 + 1000*si);']));
end

function test_lect_kpis_core(tc)
% lect_kpis.m reads the core action set beside the full one: the PER reduction of the core
% rule with and without the detector vs the same static link, per jamming threat, the CNN's
% share in PER, goodput and recovery time, recovery and goodput; the full set's readings
% and lines are those it gives without the core policies.
POL = {'none', 'random', 'fixed', 'rule_esc', 'blind_esc', 'table', 'dqn_esc', 'oracle'};
LBL = {'no response', 'random', 'fixed', 'rule + escalation', 'no detector + escalation', 'table', 'DQN + escalation', 'oracle'};
[ALL, scen] = lect_world(POL);
[L0, lines0] = lect_kpis(ALL, POL, LBL, 4, scen, 5e4, 20);
verifyEmpty(tc, L0.core);
POLc = [POL, {'rule_core', 'blind_core'}];
LBLc = [LBL, {'core: rule + escalation', 'core: no detector + escalation'}];
[ALLc, scen] = lect_world(POLc);
[L, lines] = lect_kpis(ALLc, POLc, LBLc, 4, scen, 5e4, 20);
for f = {'verdict', 'per', 'per_threat', 'cnn', 'rec', 'gput'}
    verifyEqual(tc, L.(f{1}), L0.(f{1}));
end
verifyEqual(tc, lines(1:numel(lines0)), lines0);
verifyEqual(tc, lines0{3}, 'Full action set (the 36 configurations):');
% Primary: the episodes a core configuration recovers (episode 2 out: jamming 1, tone 3 and 4)
Cc = L.core;
verifyEqual(tc, Cc.actions, decision_config().core_actions);
verifyEqual(tc, Cc.recoverable, 'core');
verifyEqual(tc, {Cc.per.policy}, {'rule_core', 'blind_core'});
verifyEqual(tc, [Cc.per.n], [3 3]);
verifyEqual(tc, [Cc.per.red_pct], 100 * [1 - 0.5 / 1.3, 1 - 1.1 / 1.3], 'AbsTol', 1e-9);
verifyEqual(tc, {Cc.per.verdict}, {'MET (committed)', 'NOT MET'});
verifyEqual(tc, {Cc.per_threat.threat}, {'jamming', 'tone_jamming'});
verifyEqual(tc, [Cc.per_threat.n], [1 2]);
verifyEqual(tc, {Cc.verdict.threat}, {'tone_jamming', 'jamming'});
verifyEqual(tc, [Cc.verdict.n], [2 1]);
verifyEqual(tc, [Cc.verdict.red_pct], [50 80], 'AbsTol', 1e-9);
verifyEqual(tc, {Cc.verdict.policy}, {'rule_core', 'rule_core'});
verifyEqual(tc, Cc.cnn.per_red_pct, 100 * (1 - 0.5 / 1.1), 'AbsTol', 1e-9);
verifyEqual(tc, Cc.cnn.gput_bps, 1e4, 'AbsTol', 1e-6);
verifyEqual(tc, [Cc.cnn.det.median; Cc.cnn.det.p90; Cc.cnn.det.never_pct], [0.5 2; 1 3; 100 / 3 0], 'AbsTol', 1e-9);
verifyEqual(tc, [Cc.cnn.rec_det.median; Cc.cnn.rec_det.p90; Cc.cnn.rec_det.never_pct], [2.5 5; 3 5; 0 200 / 3], 'AbsTol', 1e-9);
sel = @(S, s, p) S.rec(strcmp({S.rec.set}, s) & strcmp({S.rec.policy}, p));
r = sel(Cc, 'recoverable threat episodes', 'rule_core');
verifyEqual(tc, [r.n, r.det.median, r.det.p90, r.det.never_pct, r.rec_det.median, r.rec_det.p90, r.t_rec.median, r.t_rec.p90], ...
    [5 1 1 20 2.5 5 3 6]);
verifyEqual(tc, sel(Cc, 'recoverable jamming episodes', 'rule_core').n, 3);
verifyEqual(tc, unique({Cc.rec.policy}, 'stable'), {'none', 'blind_core', 'rule_core'});
verifyEqual(tc, {Cc.gput.policy}, {'none', 'blind_core', 'rule_core'});
g = Cc.gput(strcmp({Cc.gput.policy}, 'rule_core'));
verifyEqual(tc, [g.bps, g.bps_jam], [5e4 * 5.5 / 7, 5e4 * 2.5 / 3], 'AbsTol', 1e-6);
% Conservative: the episodes any of the 36 recovers
C36 = Cc.all36;
verifyEqual(tc, C36.recoverable, 'all36');
verifyEqual(tc, [C36.per.n], [4 4]);
verifyEqual(tc, [C36.per.red_pct], 100 * [1 - 0.6 / 1.8, 1 - 1.4 / 1.8], 'AbsTol', 1e-9);
verifyEqual(tc, [C36.per.met], [true false]);
verifyEqual(tc, {C36.per_threat.threat}, {'jamming', 'tone_jamming'});
verifyEqual(tc, [C36.verdict.n], [2 2]);
verifyEqual(tc, C36.cnn.per_red_pct, 100 * (1 - 0.6 / 1.4), 'AbsTol', 1e-9);
verifyEqual(tc, C36.cnn.gput_bps, 1e4, 'AbsTol', 1e-6);
verifyEqual(tc, [C36.cnn.det.median; C36.cnn.det.p90; C36.cnn.det.never_pct], [1 2.5; 2 3; 25 0]);
verifyEqual(tc, [C36.cnn.rec_det.median; C36.cnn.rec_det.p90; C36.cnn.rec_det.never_pct], [3 5.5; 4 6; 0 50]);
verifyEqual(tc, [L.cnn.det.median], [1 2.5]);                                        % the full set's alike
g = C36.gput(strcmp({C36.gput.policy}, 'rule_core'));
verifyEqual(tc, [g.bps, g.bps_jam], [5e4 * 5.5 / 7, 42500], 'AbsTol', 1e-6);
r = sel(C36, 'recoverable threat episodes', 'rule_core');
verifyEqual(tc, [r.n, r.det.median, r.rec_det.median, r.t_rec.median], [6 1 3 4]);
lc = lines(numel(lines0) + 1:end);
verifyTrue(tc, startsWith(lc{1}, 'Core action set {no_action, channel_switch, rate_reduce, channel_switch+rate_reduce}'));
verifyTrue(tc, endsWith(lc{1}, 'primary: the episodes a core configuration recovers (5 recoverable threat episodes, 3 jamming):'));
verifyTrue(tc, any(contains(lc, 'core: rule + escalation') & contains(lc, '-> MET')));
verifyTrue(tc, any(startsWith(lc, 'Core action set: Recovery time (lecturer)')));
verifyTrue(tc, any(startsWith(lc, 'Core action set: Goodput after onset in bit/s')));
verifyTrue(tc, any(startsWith(lc, ['Core action set: PER after onset vs the static link (no response), paired by episode, ' ...
    '95% bootstrap over flight geometries; recoverable episodes: some configuration of the core action set restores the geometry.'])));
verifyTrue(tc, any(contains(lc, 'CNN contribution (core rule + escalation vs the same core escalation without the detector')));
i = find(startsWith(lc, 'Core action set, second line: the episodes any of the 36 configurations recovers (6 recoverable threat episodes, 4 jamming'));
verifyNumElements(tc, i, 1);
verifyTrue(tc, any(startsWith(lc(i:end), 'Core action set (recoverable by the 36): PER after onset')));
verifyTrue(tc, any(startsWith(lc(i:end), 'Core action set (recoverable by the 36): Recovery time (lecturer)')));
verifyTrue(tc, any(startsWith(lc(i:end), 'Core action set (recoverable by the 36): Goodput after onset in bit/s')));
A = ALLc; A{1} = rmfield(A{1}, 'recoverable_core');                                   % the flags are required
verifyError(tc, @() lect_kpis(A, POLc, LBLc, 4, scen, 5e4, 20), 'lect_kpis:core_flags');
end

function test_lect_kpis_summary_core(tc)
% measure_all_kpis.m reports the core action set's readings beside KPI 4 and KPI 5, each line
% named by its action set and the episodes it reads, beside the full set's.
d = fullfile(tc.TestData.tmp, 'lectkpi_core'); mkdir(fullfile(d, 'results')); mkdir(fullfile(d, 'data'));
c0 = cd(d); back = onCleanup(@() cd(c0));
POL = {'none', 'random', 'fixed', 'rule_esc', 'blind_esc', 'table', 'dqn_esc', 'oracle', 'rule_core', 'blind_core'};
LBL = {'no response', 'random', 'fixed', 'rule + escalation (deployed)', 'no detector + escalation', 'table', ...
    'DQN + escalation', 'oracle', 'core: rule + escalation', 'core: no detector + escalation'};
[ALL, scen] = lect_world(POL); iDQN = 4; RES = {}; set_names = {'single'}; %#ok<NASGU>
show = {'none', 'fixed', 'rule_esc', 'blind_esc', 'table', 'dqn_g1', 'dqn_esc', 'oracle'};
KP = struct('threats', {{'jamming', 'tone_jamming', 'path_loss'}}, 'show', {show}, 'per_threat', 95 * ones(3, 8), ...
    'recoverable_share', ones(3, 1), 'sev_names', {{'nominal'}}, 'per_threat_sev', 95 * ones(3, 1, 8), ...
    'far', struct('policy', LBL{4}, 'k', 1, 'n', 700, 'upper', 0.01, 'per_cycle', 1e-4), 'ebno_thr', 3, ...
    'per_speed', 95 * ones(2, 8), 'speed_bins', [0 80 161], 'lect', lect_kpis(ALL, POL, LBL, iDQN, scen, 5e4, 20)); %#ok<NASGU>
save('results/policy_evaluation.mat', 'RES', 'POL', 'LBL', 'set_names', 'iDQN', 'KP', 'ALL');
evalc('measure_all_kpis');
S = load('results/kpi_summary.mat', 'KPI', 'LECT'); K = S.KPI;
tag = 'core action set {no_action, channel_switch, rate_reduce, channel_switch+rate_reduce}';
k4 = strjoin(K([K.id] == 4).detail, newline);
prim = [tag ', recoverable by a core configuration'];
cons = [tag ', second line: recoverable by any of the 36 configurations'];
verifyNotEmpty(tc, strfind(k4, 'PER vs the static link (revised proposal, full action set), extension: the five jamming threats pooled, recoverable jamming episodes (4)'));
verifyNotEmpty(tc, strfind(k4, ['PER vs the static link (revised proposal, ' prim '), PRIMARY per jamming scenario (lecturer: ' ...
    'reduction >= 30%; committed when the 95% lower bound clears it), core: rule + escalation: narrowband (tone_jamming, 2 ' ...
    'recoverable episodes) 50.0% [NaN, NaN] -> MET (not committed); wideband (jamming, 1 recoverable episodes) 80.0% ' ...
    '[NaN, NaN] -> MET (not committed)']));
verifyNotEmpty(tc, strfind(k4, ['PER vs the static link (revised proposal, ' prim '), extension: the five jamming threats pooled, ' ...
    'recoverable jamming episodes (3), paired, 95% bootstrap over flight geometries: core: rule + escalation 16.67% vs ' ...
    '43.33% static, reduction 61.5% [']));
verifyNotEmpty(tc, strfind(k4, ['PER vs the static link (revised proposal, ' cons '), extension: the five jamming threats pooled, ' ...
    'recoverable jamming episodes (4), paired, 95% bootstrap over flight geometries: core: rule + escalation 15.00% vs ' ...
    '45.00% static, reduction 66.7% [']));
verifyNotEmpty(tc, strfind(k4, ['PER vs the static link (revised proposal, ' cons '), PRIMARY per jamming scenario']));
verifyNotEmpty(tc, strfind(k4, ['CNN contribution, ' prim ' (core: rule + escalation vs the same escalation without ' ...
    'the detector): PER reduction 54.5% [']));
verifyNotEmpty(tc, strfind(k4, ['onset->detection 0.5/1 (never 33%) vs 2/3 (never 0%), detection->restored 2.5/3 ' ...
    '(never 0%) vs 5/5 (never 67%)']));
verifyNotEmpty(tc, strfind(k4, ['CNN contribution, ' cons ' (core: rule + escalation vs the same escalation without ' ...
    'the detector): PER reduction 57.1% [']));
verifyNotEmpty(tc, strfind(k4, ['onset->detection 1/2 (never 25%) vs 2.5/3 (never 0%), detection->restored 3/4 ' ...
    '(never 0%) vs 5.5/6 (never 50%)']));
verifyEmpty(tc, strfind(k4, 'core action set (revised proposal): PENDING'));
d5 = K([K.id] == 5).detail; k5 = strjoin(d5, newline);
verifyNotEmpty(tc, strfind(k5, ['recovery time (revised proposal, ' prim ': first confirmed alarm']));
l5 = d5(contains(d5, ['recovery time (revised proposal, ' prim ': first']) & contains(d5, 'recoverable threat episodes (5)'));
verifyNumElements(tc, l5, 1);
verifyNotEmpty(tc, strfind(l5{1}, ['core: rule + escalation: onset->detection 1/1 (never 20%), detection->restored 2.5/5 ' ...
    '(never 0%), T_rec from onset 3/6 (never 20%)']));
l5 = d5(contains(d5, ['recovery time (revised proposal, ' cons ': first']) & contains(d5, 'recoverable threat episodes (6)'));
verifyNumElements(tc, l5, 1);
verifyNotEmpty(tc, strfind(l5{1}, ['core: rule + escalation: onset->detection 1/2 (never 17%), detection->restored 3/5 ' ...
    '(never 0%), T_rec from onset 4/6 (never 17%)']));
verifyNotEmpty(tc, strfind(k5, ['goodput after onset in bit/s (' prim '; nominal payload 50000 bit/s)']));
verifyNotEmpty(tc, strfind(k5, ['goodput after onset in bit/s (' cons '; nominal payload 50000 bit/s)']));
verifyNotEmpty(tc, strfind(k5, 'goodput after onset in bit/s (full action set; nominal payload 50000 bit/s)'));
verifyNotEmpty(tc, strfind(k5, ' | 41667 ['));
verifyEqual(tc, {S.LECT.pol.core.per.policy}, {'rule_core', 'blind_core'});
verifyEqual(tc, S.LECT.pol.core.all36.recoverable, 'all36');
end

function test_blind_reads_no_class(tc)
% Without the detector no class reaches the monitor under either unknown mode chosen on
% validation: where the zeroed output (or the fusion) names a hostile class it reads unknown,
% and a healthy link raises no alarm; with the detector the same mode keeps that class.
A = policy_actions(); na = find(strcmp(A, 'no_action'));
cls = {'jamming', 'none'};                            % the zeroed output's argmax is hostile
obs = struct('probs', [1 0], 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
obs.feat(feature_index('log_ber')) = -6;
for md = {'all', 'nonhostile'}
    PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'unk_mode', md{1});
    for op = {struct(), struct('core', true)}
        mem = []; cfg = na;
        for t = 1:10
            o = obs; o.cfg_link = cfg;
            [a, mem, d] = policy_decide('blind_esc', o, cfg, mem, PP, [], op{1});
            verifyEqual(tc, d.cls, {'unknown'});
            verifyFalse(tc, d.confirmed);
            verifyEqual(tc, a, na);
            cfg = a;
        end
    end
end
[~, ~, d] = policy_decide('rule_esc', obs, na, [], PP, [], struct());
verifyEqual(tc, d.cls, {'jamming'});
end

%% ---------- bandwidth study (experiment_core_bw.m, docs/core_bw_protocol.md) ----------
function test_band_plan(tc)
% The plan: 41 channels 2401-2481 MHz in 2 MHz steps, at least our occupied bandwidth (1.25 MHz
% from the link params), inside 2400-2483.5 MHz; 2481 MHz (Mekdad et al.) is channel 40.
B = band_plan(base_params());
verifyEqual(tc, numel(B.f_mhz), 41);
verifyEqual(tc, B.f_mhz([1 end]), [2401 2481]);
verifyEqual(tc, unique(diff(B.f_mhz)), 2);
verifyEqual(tc, B.b_ch, 1.25, 'AbsTol', 1e-12);
verifyGreaterThanOrEqual(tc, B.spacing, B.b_ch);
verifyGreaterThanOrEqual(tc, B.f_mhz(1) - B.b_ch / 2, 2400);
verifyLessThanOrEqual(tc, B.f_mhz(end) + B.b_ch / 2, 2483.5);
verifyEqual(tc, B.k(B.f_mhz == 2481), 40);
verifyEqual(tc, B.f_mhz(B.centre), 2441);
verifyEqual(tc, band_plan(), B);
end

function test_jsr_inband(tc)
% The tone keeps JSR_tot in band; a covering flat jammer loses 10 log10(B_J / 1 MHz); the
% matched filter's integral agrees; the level never exceeds JSR_tot; 'total' inverts it.
verifyEqual(tc, jsr_inband(16, 0), 16);
bj = [4 8 20 70 83.5];
verifyEqual(tc, jsr_inband(0, bj), [-6.02 -9.03 -13.01 -18.45 -19.22], 'AbsTol', 0.01);
for b = bj
    verifyEqual(tc, jsr_inband(10, b, 'numeric'), jsr_inband(10, b), 'AbsTol', 0.05);
    for t = [4 10 16 23 30]
        verifyLessThanOrEqual(tc, jsr_inband(t, b), t);
        verifyEqual(tc, jsr_inband(jsr_inband(t, b), b, 'total'), t, 'AbsTol', 1e-9);
    end
end
verifyEqual(tc, jsr_inband(10, 1.25, 'numeric'), 10 - 10 * log10(1.25), 'AbsTol', 0.01);   % our whole band
verifyEqual(tc, jsr_inband(10, 0.3125, 'numeric'), 10, 'AbsTol', 0.01);                     % inside its flat part
verifyEqual(tc, jsr_inband(10, 0, 'numeric'), 10);
verifyError(tc, @() jsr_inband(10, 4, 'other'), 'jsr_inband:mode');
end

function test_band_cover(tc)
% Coverage against each jammer's span from home channel 2441 MHz: the tone covers only it;
% 4 MHz covers +-2 MHz (partial: counted covered) and leaves +-4; 8 MHz +-4 and +-6; 20 MHz
% +-10 and +-12; the 70 MHz jammer leaves 2401 MHz (below its 2402 MHz edge) and 2473-2481 MHz;
% the whole band leaves none. H1's first-hop escape share from the middle and the lowest
% channel: 1 for CW, 4 and 8 MHz; 30/36 and 35/38 for 20 MHz; 0 for the whole band.
B = band_plan(); f = B.f_mhz; h = B.centre;
cells = band_cells();
J = @(n) cells(strcmp({cells.name}, n)).J;
at = @(n, hh) band_cover(band_cover('span', J(n), f(hh)), f, B.b_ch);
verifyEqual(tc, find(at('cw_tot16', h)), h);
[c, st] = band_cover(band_cover('span', J('cw_tot16'), f(h)), f, B.b_ch);
verifyEqual(tc, st(h), 1); verifyEqual(tc, nnz(c), 1);
[c, st] = band_cover(band_cover('span', J('bw4_tot16'), f(h)), f, B.b_ch);
verifyTrue(tc, all(c(h + (-1:1)))); verifyFalse(tc, any(c(h + [-2 2])));
verifyEqual(tc, st(h + (-1:1)), [2 1 2]);
c = at('bw8_tot16', h);
verifyTrue(tc, all(c(h + (-2:2)))); verifyFalse(tc, any(c(h + [-3 3])));
[c, st, off] = band_cover(band_cover('span', J('bw20_tot16'), f(h)), f, B.b_ch);
verifyTrue(tc, all(c(h + (-5:5)))); verifyEqual(tc, st(h + [-5 5]), [2 2]); verifyFalse(tc, any(c(h + [-6 6])));
verifyEqual(tc, off(h + [0 6]), [0 2], 'AbsTol', 1e-12);
verifyEqual(tc, B.k(~at('bw70_tot16', h)), [0 36:40]);
verifyEqual(tc, B.k(~at('bw70_tot16', 1)), [0 36:40]);           % a fixed span: wherever our channel is
verifyTrue(tc, all(at('bw83.5_tot16', h)));
want = {'cw_tot16', [1 1]; 'bw4_tot16', [1 1]; 'bw8_tot16', [1 1]; 'bw20_tot16', [30/36 35/38]; 'bw83.5_tot16', [0 0]};
for i = 1:size(want, 1)
    e = arrayfun(@(hh) h1_escape(at(want{i, 1}, hh), hh), [h 1]);
    verifyEqual(tc, e, want{i, 2}, 'AbsTol', 1e-12, want{i, 1});
end
end

function e = h1_escape(cv, h)
% Share of H1's targets from home h (at least 6 MHz, 3 channels away) that cv leaves escaped.
k = abs((1:numel(cv)) - h) >= 3;
e = mean(~cv(k));
end

function test_band_reject(tc)
% The residual's effective rejection (band_reject.m): the nRF24L01+'s 2 Mb/s rows (+7 dBc
% co-channel; +3, -17, -21, -40, -48 at 2, 4, 6, >12, >36 MHz) as co-channel minus offset, 42
% dB strictly between the measured points next to 32 MHz, past the measured +-40 MHz the > 36 MHz
% row and 50 dB over 63-65 MHz (the footnote's n x 2 f_xtal rule); a tone at the lowest row
% over its offset range (as before); a wide jammer's whole spectrum counted, so a flat one meets
% less than its nearest row and a raised cosine's thin edge (Liu's 4 MHz, Mekdad's 8 MHz low-pass)
% more; 0 on covered channels, below
% 2 MHz and under 2 dB; H1's first-hop escape share; the study builds each cell's layers on
% both splits; the 70 MHz jammer's home only among the channels it covers by geometry.
B = band_plan(); f = B.f_mhz; h = B.centre;
cells = band_cells();
J = @(n) cells(strcmp({cells.name}, n)).J;
rj = @(n, fh) band_reject(J(n), fh, B);
verifyEqual(tc, 7 - [3 -17 -21 -40 -48], [4 24 28 47 55]);
verifyEqual(tc, band_reject('rows', [0 1.99 2 3.9 4 5.9 6 12 12.01 30.9 31.1 32 32.9 33 36 36.1 40 41 62.9 63 63.5 64 65 80]), ...
    [0 0 4 4 24 24 28 28 47 47 42 42 42 47 47 55 55 55 55 55 50 50 55 55]);
R = rj('cw_tot16', 2401);
m = [0 1 2 3 4 6 7 15 16 17 18 19 32 40];
verifyEqual(tc, R(m + 1), [0 0 4 24 28 28 47 47 42 47 47 55 50 55]);
[R, d] = rj('bw4_tot16', 2441);
[~, ~, off] = band_cover(band_cover('span', J('bw4_tot16'), 2441), f, B.b_ch);
verifyEqual(tc, d, off);
verifyEqual(tc, R(h + [1 2 3 4 5 8]), [0 0 12.6683 21.8040 22.0979 40.9794], 'AbsTol', 1e-3);   % +-4 MHz: 1.4 MHz off
verifyEqual(tc, R(h - [1 2 3 4 5 8]), R(h + [1 2 3 4 5 8]), 'AbsTol', 1e-9);
[R, ~, Rx] = rj('bw20_tot16', 2441);
verifyEqual(tc, R(h + [5 6 7 8 10 12 20 -7]), [0 0 17.5176 20.0928 24.5236 33.1396 36.0158 17.5176], 'AbsTol', 1e-3);
verifyEqual(tc, Rx(h + [5 6]), [0 0.8944], 'AbsTol', 1e-3);    % 12 MHz: 2 MHz of it at 4 dB, counted covered
verifyLessThan(tc, R(h + [7 8 12]), [24 28 42]);               % below its nearest row: the rest of its power counts
R = rj('bw8_tot16', 2441);
verifyEqual(tc, R(h + [3 4 5 8]), [0 12.7463 20.1024 35.2030], 'AbsTol', 1e-3);
R = rj('bw70_tot16', NaN);
verifyEqual(tc, f(R > 0), [2475 2477 2479 2481]);
verifyEqual(tc, R(R > 0), [3.8062 18.4794 20.6384 22.6205], 'AbsTol', 1e-3);
verifyEqual(tc, R(ismember(f, [2401 2473])), [0 0]);          % clear of the span by 1 MHz
verifyTrue(tc, all(rj('bw83.5_tot16', NaN) == 0));
want = {'cw_tot16', [1 1]; 'bw4_tot16', [1 1]; 'bw8_tot16', [34/36 37/38]; 'bw20_tot16', [28/36 34/38]; ...
    'bw83.5_tot16', [0 0]};
for i = 1:size(want, 1)
    e = arrayfun(@(hh) h1_escape(rj(want{i, 1}, f(hh)) == 0, hh), [h 1]);
    verifyEqual(tc, e, want{i, 2}, 'AbsTol', 1e-12, want{i, 1});
end
verifyEqual(tc, h1_escape(rj('bw70_tot16', NaN) == 0, h), 4 / 36, 'AbsTol', 1e-12);
verifyError(tc, @() band_reject('other'), 'band_reject:cmd');
src = fileread(which('experiment_core_bw'));
verifyNotEmpty(tc, strfind(src, '[GRID, ACR] = cell_grids(cells, scen, band_plan(p0));'));
verifyNotEmpty(tc, strfind(src, '''acr'', ACR(v), ''splits'', [1 2], ''actions'', {ACS});'));
verifyNotEmpty(tc, strfind(src, 'q.cm_acr_db = ACR(v);'));
verifyNotEmpty(tc, strfind(src, 'G{c} = band_reject(''grid'', band_reject(''values'', {scen([scen.cell] == c).J}, B));'));
verifyNotEmpty(tc, strfind(src, 'li = band_reject(''layer'', R, g); ce = li == 0;'));
verifyEmpty(tc, strfind(src, 'X.ACR'));
verifyEmpty(tc, strfind(src, 'escapable('));
cv70 = band_cover(band_cover('span', J('bw70_tot16'), NaN), f, B.b_ch);
verifyEqual(tc, f(cv70), 2403:2:2471);                       % covered under both residuals
verifyTrue(tc, all(~cv70(ismember(f, [2401 2473]))));
verifyNotEmpty(tc, strfind(src, ['if strcmp(J.kind, ''fixed''), can = band_cover(band_cover(''span'', J, NaN), ' ...
    'B.f_mhz, B.b_ch); end']));
verifyNotEmpty(tc, strfind(src, 'can = find(band_cover(band_cover(''span'', J, NaN), B.f_mhz, B.b_ch));'));
verifyEmpty(tc, strfind(src, 'can = band_reject('));
verifyEmpty(tc, strfind(src, 'can = find(band_reject('));
end

function test_band_reject_eff(tc)
% R_eff by hand: a flat 20 MHz jammer 14 MHz away (offsets 4-24 MHz: 2 MHz at 24 dB, 6 at 28,
% 12 at 47) and 12 MHz away (2-22 MHz); the 70 MHz jammer at 2477 MHz (5-75 MHz, 31-33 MHz at
% 42 dB, between the measured points next to 32 MHz, and 63-65 at 50, the footnote's n x 2
% f_xtal rule past the measured +-40 MHz); Liu's raised cosine 6 MHz
% away, and Mekdad's 8 MHz low-pass (raised cosine, roll-off 0.125: flat to +-3.5 MHz, half
% density at the 4 MHz cutoff, none from the 4.5 MHz stopband edge) 8 and 10 MHz away, their
% spectra integrated numerically; the flat part of a raised cosine holds its in-band density, so
% the shape integrates to its symbol rate, the B_J of jsr_inband.m.
B = band_plan(); f = B.f_mhz; h = B.centre;
cells = band_cells(); J = @(n) cells(strcmp({cells.name}, n)).J;
db = @(s) -10 * log10(s);
[~, ~, Rx] = band_reject(J('bw20_tot16'), f(h), B);
verifyEqual(tc, Rx(h + 7), db(2 * 10^-2.4 + 6 * 10^-2.8 + 12 * 10^-4.7), 'AbsTol', 1e-9);
verifyEqual(tc, Rx(h + 6), db(2 * 10^-0.4 + 2 * 10^-2.4 + 6 * 10^-2.8 + 10 * 10^-4.7), 'AbsTol', 1e-9);
R70 = band_reject(J('bw70_tot16'), NaN, B);
verifyEqual(tc, R70(f == 2477), db(10^-2.4 + 6 * 10^-2.8 + 22 * 10^-4.7 + 2 * 10^-4.2 + 37 * 10^-5.5 + 2 * 10^-5), ...
    'AbsTol', 1e-9);
verifyEqual(tc, R70(f == 2475), db(10^-0.4 + 2 * 10^-2.4 + 6 * 10^-2.8 + 22 * 10^-4.7 + 2 * 10^-4.2 + 35 * 10^-5.5 + ...
    2 * 10^-5), 'AbsTol', 1e-9);
u = linspace(-2.6, 2.6, 2600001); a = abs(u);
P = double(a <= 1.4); t = a > 1.4; P(t) = 0.5 * (1 + cos(pi / 1.2 * (a(t) - 1.4)));
verifyEqual(tc, trapz(u, P), 4, 'AbsTol', 1e-6);
x = 6 - u; r = 4 * (x < 4) + 24 * (x >= 4 & x < 6) + 28 * (x >= 6);
[~, ~, Rx] = band_reject(J('bw4_tot16'), f(h), B);
verifyEqual(tc, Rx(h + 3), db(trapz(u, P .* 10 .^ (-r / 10))), 'AbsTol', 1e-3);
J8 = J('bw8_tot16');
verifyEqual(tc, [J8.half, J8.rs, J8.ro], [4.5, 8, 0.125]);
u = linspace(-4.5, 4.5, 2700001); a = abs(u);
P = double(a <= 3.5); t = a > 3.5; P(t) = 0.5 * (1 + cos(pi * (a(t) - 3.5)));
verifyEqual(tc, trapz(u, P), 8, 'AbsTol', 1e-6);
verifyEqual(tc, interp1(u, P, [3.5 4 4.5]), [1 0.5 0], 'AbsTol', 1e-6);
[~, ~, Rx] = band_reject(J8, f(h), B);
for k = [4 5]
    x = 2 * k - u; r = 4 * (x < 4) + 24 * (x >= 4 & x < 6) + 28 * (x >= 6 & x <= 12) + 47 * (x > 12);
    verifyEqual(tc, Rx(h + k), db(trapz(u, P .* 10 .^ (-r / 10))), 'AbsTol', 1e-3);
end
verifyEqual(tc, Rx(h + [4 5]), [12.7463 20.1024], 'AbsTol', 1e-3);
Jt = J('cw_tot16');                                          % a tone: its lowest row over +-0.3 MHz
[~, ~, Rx] = band_reject(Jt, f(1), B);
verifyEqual(tc, Rx(1 + [2 3 16 17 32]), [4 24 42 47 50]);
end

function test_band_reject_layers(tc)
% The layers: each opened by the first value more than 2 dB above the last, floored to 0.1 dB,
% so every effective rejection an escaped hop of a cell meets reads the layer at or below it
% within 2 dB (never a milder one) and every layer is used; the per-cell counts of the protocol
% (CW 7, 4 MHz 8, 8 MHz 7, 20 MHz 7, 70 MHz 4, the whole band none; the equal-level cells 13,
% 13, 12 and 8: 211 (cell, layer) pairs, 35 distinct layers; Liu's occupied reading 8 more per
% cell, 251 in all, 42 distinct layers), the CW's the sheet's rows as before.
verifyEqual(tc, band_reject('grid', [4 5.9 6.1 24 27 28 55 1.5]), [4 6.1 24 27 55], 'AbsTol', 1e-12);
verifyEqual(tc, band_reject('layer', [0 4 5.9 6.1 7 30 1], [4 6.1 24 27 55]), [0 1 1 2 2 4 0]);
verifyEqual(tc, band_reject('layer', [0; 5], [4 6.1]), [0; 1]);
verifySize(tc, band_reject('grid', []), [1 0]);
B = band_plan();
[cells, scen] = band_cells();
n = zeros(1, numel(cells)); allg = []; G = cell(1, numel(cells));
for c = 1:numel(cells)
    v = band_reject('values', {scen([scen.cell] == c).J}, B);
    g = band_reject('grid', v); n(c) = numel(g); allg = [allg, g]; G{c} = g; %#ok<AGROW>
    i = band_reject('layer', v, g);
    verifyTrue(tc, all(i > 0), cells(c).name);
    if isempty(v), continue; end
    verifyGreaterThanOrEqual(tc, v - g(i), -1e-9, cells(c).name);
    verifyLessThanOrEqual(tc, v - g(i), 2 + 1e-9, cells(c).name);
    verifyEqual(tc, unique(i), 1:numel(g), cells(c).name);
    verifyEqual(tc, g, floor(10 * g + 1e-6) / 10, 'AbsTol', 1e-9, cells(c).name);
end
N = @(nm) n(strcmp({cells.name}, nm));
verifyEqual(tc, [N('cw_tot4'), N('bw4_tot4'), N('bw8_tot4'), N('bw20_tot4'), N('bw70_tot4'), N('bw83.5_tot4')], ...
    [7 8 7 7 4 0]);
verifyEqual(tc, [N('inb4'), N('inb10'), N('inb16'), N('inb23')], [13 13 12 8]);
occ = [cells.occ];
verifyEqual(tc, n(occ), 8 * ones(1, 5));
verifyEqual(tc, sum(n(~occ)), 211); verifyEqual(tc, sum(n), 251);
verifyEqual(tc, numel(unique(round(10 * allg))), 42);
verifyEqual(tc, numel(unique(round(10 * [G{~occ}]))), 35);
verifyEqual(tc, band_reject('grid', band_reject('values', {cells(strcmp({cells.name}, 'bw8_tot4')).J}, B)), ...
    [12.7 20.1 24.8 35.2 37.9 42.3 44.9], 'AbsTol', 1e-9);
verifyEqual(tc, band_reject('grid', band_reject('values', {cells(find(occ, 1)).J}, B)), ...
    [2 20.6 23.1 26 38.3 40.7 44.4 48.7], 'AbsTol', 1e-9);
verifyEqual(tc, band_reject('grid', band_reject('values', {cells(strcmp({cells.name}, 'cw_tot4')).J}, B)), ...
    [4 24 28 42 47 50 55]);
verifyEqual(tc, band_reject('grid', band_reject('values', {cells(strcmp({cells.name}, 'bw70_tot4')).J}, B)), ...
    [3.8 18.4 20.6 22.6], 'AbsTol', 1e-9);
end

function test_hop_targets(tc)
% H1: every target at least 6 MHz (3 channels) from the channel before it, uniform over those
% (chi-square over 10^4 draws, p > 0.01), the same sequence from the same seed; H3: 13 channels
% toward the middle, inside the plan, coming back across it; H4: 2 channels, reflected at the
% edge; the home channel only among the ones the jammer covers, each of them drawn.
B = band_plan(); nC = numel(B.f_mhz);
c = hop_targets('H1', 5, 500, RandStream('mt19937ar', 'Seed', 4), B);
verifyTrue(tc, all(abs(diff([5 c])) >= 3));
verifyTrue(tc, all(c >= 1 & c <= nC));
verifyEqual(tc, hop_targets('H1', 5, 500, RandStream('mt19937ar', 'Seed', 4), B), c);
rs = RandStream('mt19937ar', 'Seed', 9);
x = arrayfun(@(~) hop_targets('H1', 21, 1, rs, B), 1:1e4);
k = find(abs((1:nC) - 21) >= 3);
verifyTrue(tc, all(ismember(x, k)));
n = histcounts(x, [k - 0.5, k(end) + 0.5]); E = numel(x) / numel(k);
verifyGreaterThan(tc, 1 - chi2cdf(sum((n - E) .^ 2 / E), numel(k) - 1), 0.01);
for h0 = 1:nC
    c3 = hop_targets('H3', h0, 40, [], B);
    verifyTrue(tc, all(c3 >= 1 & c3 <= nC) && all(abs(diff([h0 c3])) == 13), sprintf('H3 from %d', h0));
    c4 = hop_targets('H4', h0, 60, [], B);
    verifyTrue(tc, all(c4 >= 1 & c4 <= nC) && all(abs(diff([h0 c4])) == 2), sprintf('H4 from %d', h0));
end
verifyEqual(tc, hop_targets('H3', 21, 4, [], B), [34 21 34 21]);
verifyEqual(tc, hop_targets('H3', 1, 4, [], B), [14 27 14 27]);
c4 = hop_targets('H4', 3, 21, [], B);
verifyEqual(tc, c4([1 19 20 21]), [5 41 39 37]);
verifyEqual(tc, hop_targets('H4', 39, 2, [], B), [37 35]);
cells = band_cells();
J = cells(strcmp({cells.name}, 'bw70_tot16')).J;
can = band_cover(band_cover('span', J, NaN), B.f_mhz, B.b_ch);
rs = RandStream('mt19937ar', 'Seed', 2);
hh = arrayfun(@(~) hop_targets('home', can, [], rs), 1:2000);
verifyTrue(tc, all(can(hh)));
verifyEqual(tc, unique(hh), find(can));
verifyError(tc, @() hop_targets('H2', 1, 1, [], B), 'hop_targets:rule');
end

function test_band_cells(tc)
% 30 fixed-total cells (6 widths x 5 levels, JSR_tot <= 30 dB), 4 equal-level cells and 5 of
% Liu's occupied reading; every level within the 30 dB in-band cap and in the right field; the
% equal-level scenarios only where JSR_in + 10 log10(B_J) <= 30 dB; the spans of the sources.
[cells, scen] = band_cells(base_params());
verifyEqual(tc, numel(cells), 39); verifyEqual(tc, nnz([cells.slice]), 4); verifyEqual(tc, nnz([cells.occ]), 5);
verifyEqual(tc, numel(scen), 49); verifyEqual(tc, nnz([scen.slice]), 14); verifyEqual(tc, nnz([scen.occ]), 5);
verifyFalse(tc, any([cells.slice] & [cells.occ]));
fx = cells(~[cells.slice]);
verifyTrue(tc, all([fx.jsr_tot] <= 30)); verifyTrue(tc, all([cells.level] <= 30));
verifyEqual(tc, sort(unique([fx.bj])), [0 4 8 20 70 83.5]);
verifyEqual(tc, unique([fx.jsr_tot]), [4 10 16 23 30]);
tone = strcmp({cells.threat}, 'tone_jamming');
verifyEqual(tc, unique({cells(tone).field}), {'tone_jsr_db'}); verifyEqual(tc, unique({cells(~tone).field}), {'jsr_db'});
verifyEqual(tc, [cells(tone).bj], zeros(1, 5));
L = @(n) cells(strcmp({cells.name}, n)).level;
verifyEqual(tc, [L('cw_tot30'), L('bw4_tot4'), L('bw8_tot16'), L('bw70_tot23'), L('bw83.5_tot30')], ...
    [30 -2.02 6.97 4.55 10.78], 'AbsTol', 0.01);
sl = scen([scen.slice]);
pairs = sortrows([[sl.bj]', [sl.jsr_in]']);
verifyEqual(tc, pairs, sortrows([4 4; 4 10; 4 16; 4 23; 8 4; 8 10; 8 16; 20 4; 20 10; 20 16; 70 4; 70 10; 83.5 4; 83.5 10]));
verifyTrue(tc, all([sl.jsr_tot] <= 30 + 1e-9));
verifyEqual(tc, unique({scen([scen.bj] == 0).band}), {'narrowband'}); verifyEqual(tc, unique({scen([scen.bj] > 0).band}), {'wideband'});
J = @(n) cells(strcmp({cells.name}, n)).J;
verifyEqual(tc, [J('bw4_tot4').half, J('bw8_tot4').half, J('bw20_tot4').half, J('cw_tot4').half], [2.6 4.5 10 0.3], ...
    'AbsTol', 1e-12);
rs = 4; ro = 0.3;                                          % Liu et al.'s 4 MHz as the noise bandwidth (symbol rate)
verifyEqual(tc, J('bw4_tot4').half, (1 + ro) * rs / 2, 'AbsTol', 1e-12);
verifyEqual(tc, L('bw4_tot4'), 4 - 10 * log10(rs), 'AbsTol', 1e-12);
verifyGreaterThan(tc, 4 - 10 * log10(rs / (1 + ro)), L('bw4_tot4'));   % the occupied reading: 1.14 dB more in band
B = band_plan(); h = B.centre;                             % but its nearer edge costs an escaped hop rejection
Jo = struct('kind', 'centred', 'half', rs / 2, 'lo', NaN, 'hi', NaN, 'rs', rs / (1 + ro), 'ro', ro);
Ro = band_reject(Jo, B.f_mhz(h), B);
Rn = band_reject(J('bw4_tot4'), B.f_mhz(h), B);
verifyEqual(tc, [Rn(h + [2 3 4]); Ro(h + [2 3 4])], [0 12.6683 21.8040; 2.0859 20.6737 23.1188], 'AbsTol', 1e-3);
verifyEqual(tc, [J('bw4_tot4').rs, J('bw4_tot4').ro], [rs ro]);   % Liu's raised cosine
verifyEqual(tc, [J('bw8_tot4').rs, J('bw8_tot4').ro], [8 0.125]);  % Mekdad's low-pass: -3 dB at the 4 MHz cutoff
verifyEqual(tc, (1 + 0.125) * 8 / 2, J('bw8_tot4').half, 'AbsTol', 1e-12);
verifyEqual(tc, L('bw8_tot16'), 16 - 10 * log10(J('bw8_tot4').rs), 'AbsTol', 1e-12);   % its power B_J
verifyTrue(tc, all(isnan([J('cw_tot4').rs, J('bw20_tot4').rs, J('bw70_tot4').rs, J('bw83.5_tot4').rs])));   % flat
verifyEqual(tc, [J('bw70_tot4').lo, J('bw70_tot4').hi, J('bw83.5_tot4').lo, J('bw83.5_tot4').hi], [2402 2472 2400 2483.5]);
src = fileread(which('experiment_core_bw'));                  % the pools carry the scenarios the episodes read
verifyNotEmpty(tc, regexp(src, 'function stage_pools\(X\)\r?\n\[p0, cells, scen, EBNO\] = study_cells\(X\);', 'once'));
verifyNotEmpty(tc, strfind(src, 'PP.scenarios = scen;'));
end

function test_band_liu_occupied(tc)
% Liu et al.'s 4 MHz as the occupied bandwidth, a pre-registered sensitivity of the 4 MHz cells
% only: symbol rate 4 / 1.3 MHz, occupied +-2 MHz (0.6 MHz inside the noise reading's +-2.6), in
% band JSR_tot - 4.88 dB against - 6.02, the five levels; the residual the link meets, the in-band
% level minus R_eff, is up to 6.87 dB more severe under the noise reading after an escaped hop
% (H1's 6 MHz hop) and up to 0.63 dB more severe under the occupied one (32 and 64 MHz), besides
% its 1.14 dB on every covered channel, so the readings stay unordered; it has
% its own lines and no verdict: out of W, the primary lines, the per-width lines, the other
% sensitivities, set D and the detector analysis.
[cells, scen] = band_cells(base_params());
occ = cells([cells.occ]);
verifyEqual(tc, {occ.name}, {'bw4occ_tot4', 'bw4occ_tot10', 'bw4occ_tot16', 'bw4occ_tot23', 'bw4occ_tot30'});
verifyEqual(tc, [occ.jsr_tot], [4 10 16 23 30]); verifyEqual(tc, [occ.bj], 4 * ones(1, 5));
verifyEqual(tc, [occ.level], [4 10 16 23 30] - 4.88, 'AbsTol', 0.01);
nz = cells(strcmp({cells.threat}, 'jamming') & [cells.bj] == 4 & ~[cells.occ]);
verifyEqual(tc, [occ.level] - [nz.level], 10 * log10(1.3) * ones(1, 5), 'AbsTol', 1e-9);   % 1.14 dB more in band
verifyEqual(tc, unique({occ.threat}), {'jamming'}); verifyEqual(tc, unique({occ.field}), {'jsr_db'});
Jo = occ(1).J; Jn = nz(1).J;
verifyEqual(tc, [Jo.half, Jo.rs, Jo.ro], [2, 4 / 1.3, 0.3], 'AbsTol', 1e-12);
verifyEqual(tc, (1 + Jo.ro) * Jo.rs / 2, Jo.half, 'AbsTol', 1e-12);
verifyEqual(tc, Jn.half - Jo.half, 0.6, 'AbsTol', 1e-12);
verifyEqual(tc, unique({scen([scen.occ]).band}), {'wideband'});
verifyFalse(tc, any([scen([scen.occ]).slice]));
B = band_plan(); f = B.f_mhz; h = B.centre;
Ro = band_reject(Jo, f(h), B);
verifyEqual(tc, Ro(h + [2 3 4 7]), [2.0859 20.6737 23.1188 42.1188], 'AbsTol', 1e-3);
a = zeros(1, 0); both = false(1, 0); off = zeros(1, 0);
for c = 1:numel(f)
    Rn = band_reject(Jn, f(c), B); Ro = band_reject(Jo, f(c), B);
    k = Ro > 0 | Rn > 0;                                     % escaped under either reading
    a = [a, (-10 * log10(4) - Rn(k)) - (-10 * log10(4 / 1.3) - Ro(k))]; %#ok<AGROW>
    both = [both, Ro(k) > 0 & Rn(k) > 0]; off = [off, abs(f(k) - f(c))]; %#ok<AGROW>
end
verifyEqual(tc, max(a), 6.866, 'AbsTol', 0.01);              % noise reading the more severe
verifyEqual(tc, unique(off(abs(a - max(a)) < 1e-6)), 6);
verifyEqual(tc, min(a(both)), -0.629, 'AbsTol', 0.01);      % occupied reading the more severe
verifyEqual(tc, unique(off(abs(a - min(a(both))) < 1e-6)), [32 64]);
verifyEqual(tc, a(off == 4 & ~both), 0.946 * ones(1, nnz(off == 4 & ~both)), 'AbsTol', 0.01);   % H4: covered, 2.1 dB
verifyTrue(tc, any(a > 0.01) && any(a < -0.01));
src = fileread(which('experiment_core_bw'));
verifyNotEmpty(tc, strfind(src, 'wide = find(~EP.slice & ~EP.narrow & ~EP.occ);'));
verifyNotEmpty(tc, strfind(src, 'pm = ~EP.slice & ~EP.occ;'));
verifyNotEmpty(tc, strfind(src, '[blk, KP.primary] = per_lines(get_set(RES, q1, ''primary''), EP, recov(q1) & pm, X0, pay, ...'));
verifyNotEmpty(tc, strfind(src, '[blk, KP.by_bj] = bj_lines(get_set(RES, q1, ''primary''), EP, recov(q1) & pm, X0);'));
verifyNotEmpty(tc, strfind(src, '[blk, KP.liu] = liu_lines(get_set(RES, q1, ''primary''), EP, recov(q1), X0, pay);'));
verifyNotEmpty(tc, strfind(src, 'na = K.na; fixed = find(~EP.slice & ~EP.occ);'));
verifyNotEmpty(tc, strfind(src, 'fixed = find(~[cells.slice] & ~[cells.occ]);'));
verifyEmpty(tc, regexp(src, 'recov\(\w+\) & ~EP\.slice', 'once'));
i = strfind(src, 'function [lines, T] = liu_lines(');
verifyNotEmpty(tc, i);
body = src(i:i + strfind(src(i:end), 'function [lines, T] = bj_lines(') - 2);
verifyEmpty(tc, strfind(body, 'core_bw_rules('));             % no verdict of its own
end

function test_band_seeds_disjoint(tc)
% Geometry family 6 (validation 5, set D 7, test 14, the smoke's 16, 18, 19) shares no flight
% seed with any other pool, clean-link, shadowing, survivability or dataset seed, every seed
% below 2^26; the 'hop' purpose (offset 39) is distinct from every other purpose.
P = {'channel', 'awgn', 'bits', 'threat', 'aoa', 'ds', 'k', 'yaw', 'corr', 'gcsaoa', 'gcs', 'jam', 'alt', 'speed', ...
    'body', 'wobble', 'cal', 'roll', 'idle', 'amb', 'hop'};
off = zeros(1, numel(P));
for i = 1:numel(P)
    [~, n] = seed_stream(12345, P{i});
    off(i) = n - seed_base(12345);
end
verifyEqual(tc, off(end), 39);
verifyEqual(tc, numel(unique(off)), numel(P));
verifyTrue(tc, all(off >= 0 & off < 64));
[s, r, b] = ndgrid(1:6, 1:99, 1:19);
S = arrayfun(@(si, ri, bi) pool_seed(1, si, bi, ri), s(:), r(:), b(:));
[s, r] = ndgrid(1:6, 1:99);
S = [S; arrayfun(@(si, ri) pool_seed(2, si, 10, ri), s(:), r(:))];
[s, b] = ndgrid(1:6, [4 15]);
S = [S; arrayfun(@(si, bi) pool_seed(1, si, bi, 100), s(:), b(:))];
[s, r, b, f] = ndgrid(1:6, 1:100, [4 15], [3 5]);
S = [S; arrayfun(@(si, ri, bi, fi) pool_seed(fi, si, bi, ri), s(:), r(:), b(:), f(:))];
[s, r, f, b] = ndgrid(1:6, 1:100, [7 8 9], [15 18]);    % the fresh clean test set (block 15, P1R) and its smoke build
S = [S; arrayfun(@(si, ri, fi, bi) pool_seed(fi, si, bi, ri), s(:), r(:), f(:), b(:))];
[t, li, s] = ndgrid(1:20, 1:10, 1:6);
S = [S; 900000 + 1000*t(:) + 10*li(:) + s(:); 700000 + (1:5)'];
[t, r] = ndgrid(1:20, 1:5);
S = [S; 900000 + 1000*t(:) + r(:)];
k = (1:99999)';
S = [S; 3000000 + k; 4000000 + k; 5000000 + k; 3500000 + k; 4500000 + k; 5500000 + k; 6500000 + k; 6000000 + k];
[s, r, b] = ndgrid(1:6, 1:99, [5 7 14 16 18 19]);
S6 = arrayfun(@(si, ri, bi) pool_seed(6, si, bi, ri), s(:), r(:), b(:));
verifyEqual(tc, numel(unique(S6)), numel(S6));
verifyEmpty(tc, intersect(S6, S));
verifyLessThan(tc, max(S6), 2^26);
lo = min(arrayfun(@(gi, si, bi) shadow_pool_seed(gi, si, bi, 1), 1:8, ones(1, 8), ones(1, 8)));
verifyLessThan(tc, max(S6), lo);
N = seed_base([S; S6]) + off;
verifyEqual(tc, numel(unique(N(:))), numel(N));
verifyLessThan(tc, max(N(:)), 2^32);
src = fileread(which('experiment_core_bw'));
verifyNotEmpty(tc, strfind(src, 'X.FAM = 6;'));
verifyNotEmpty(tc, strfind(src, 'X.BLOCK = [5 14];'));
verifyNotEmpty(tc, strfind(src, 'X.BLOCK = [18 19]; X.BLOCK_D = 16;'));
end

function test_rule_core_wide(tc)
% The core rule's optional wideband action: without it every answer and reason is the parent
% commit's (lect-kpi 394d4da); each W changes the class jamming only; a non-core W is refused;
% the decision cycle passes PP.core_wide to the core rule only.
d = parent_copy(tc, 'code/decision/rule_core_policy.m');
cls = {'jamming', 'reactive_jamming', 'spoofing', 'tone_jamming', 'sweeping_jammer', 'noise_burst', 'path_loss', ...
    'antenna_fault', 'airframe_shadowing', 'benign_interference', 'none', 'unknown'};
B = struct('drop_db', 3, 'current', 'no_action', 'current_db', 0);
args = {};
for c = cls
    for deg = [false true]
        for q = [-Inf 10]
            for dr = [false true]
                args{end+1} = {c{1}, deg, q, 5, dr, [], true}; %#ok<AGROW>
                args{end+1} = {c{1}, deg, q, 5, dr, B, false}; %#ok<AGROW>
            end
        end
    end
end
addpath(d, '-begin'); clear rule_core_policy
cl0 = onCleanup(@() fixture_off(d, 'rule_core_policy')); %#ok<NASGU>
verifyEqual(tc, which('rule_core_policy'), fullfile(d, 'rule_core_policy.m'));
old = cell(numel(args), 2);
for i = 1:numel(args), [old{i, 1}, old{i, 2}] = rule_core_policy(args{i}{:}); end
fixture_off(d, 'rule_core_policy');
for i = 1:numel(args)
    [a, r] = rule_core_policy(args{i}{:});
    verifyEqual(tc, {a, r}, old(i, :), sprintf('default %d', i));
    [a, r] = rule_core_policy(args{i}{:}, 'channel_switch');
    verifyEqual(tc, {a, r}, old(i, :), sprintf('channel_switch %d', i));
    for W = {'rate_reduce', 'channel_switch+rate_reduce'}
        a = rule_core_policy(args{i}{:}, W{1});
        if strcmp(args{i}{1}, 'jamming'), verifyEqual(tc, a, W{1}); else, verifyEqual(tc, a, old{i, 1}); end
    end
end
verifyError(tc, @() rule_core_policy('jamming', false, -Inf, 5, false, [], true, 'no_action'), 'rule_core_policy:wide');
verifyError(tc, @() rule_core_policy('jamming', false, -Inf, 5, false, [], true, 'freq_diversity'), 'rule_core_policy:wide');
A = policy_actions(); na = find(strcmp(A, 'no_action'));
cl = {'none', 'jamming', 'tone_jamming'};
runs = {'jamming', true, 'rate_reduce'; 'tone_jamming', true, 'channel_switch'; 'jamming', false, 'channel_switch'};
for k = 1:size(runs, 1)
    obs = struct('probs', double(strcmp(cl, runs{k, 1})), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
    obs.feat(feature_index('log_ber')) = -1; obs.feat(feature_index('crc_fail')) = 1;
    PP = struct('actions', {A}, 'classes', {cl}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'core_wide', 'rate_reduce');
    op = struct(); if runs{k, 2}, op.core = true; end
    mem = []; cfg = na; first = '';
    for t = 1:30
        o = obs; o.cfg_link = cfg;
        [a, mem] = policy_decide('rule_esc', o, cfg, mem, PP, [], op);
        if a ~= cfg && isempty(first), first = A{a}; end
        cfg = a;
    end
    verifyEqual(tc, first, runs{k, 3}, sprintf('%s, core %d', runs{k, 1}, runs{k, 2}));
end
end

function test_rule_noise_burst_setting(tc)
% The rule's noise-burst answer (burst_action, PP.rule_nb): without it every answer and reason
% is the parent commit's (lect-kpi 8b396e6) over a grid of classes, degradation, MMSE gain,
% slot, drop and budget; each pair of candidates changes the class noise_burst's answer only,
% on its branch; a name outside the 36, no_action or a single name is refused. The candidates
% are among the 36, cheapest first by the reward's running cost; on D78 pools none is coded,
% on JSI pools the two coded answers join; the reference is the one-argument class mapping.
d = parent_copy(tc, 'code/decision/rule_based_policy.m', '8b396e6');
cls = {'jamming', 'reactive_jamming', 'spoofing', 'tone_jamming', 'sweeping_jammer', 'noise_burst', 'path_loss', ...
    'antenna_fault', 'airframe_shadowing', 'benign_interference', 'none', 'unknown'};
B = struct('drop_db', 3, 'current', 'no_action', 'current_db', 0, ...
    'names', {{'power_control', 'rate_reduce', 'rate_reduce+power_control'}}, 'gain_db', [4 6 10]);
args = {};
for c = cls
    for deg = [false true]
        for g = [0 10]
            for q = [-Inf 10]
                for dr = [false true]
                    args{end+1} = {c{1}, deg, g, q, 5, dr, [], 6, true}; %#ok<AGROW>
                    args{end+1} = {c{1}, deg, g, q, 5, dr, B, 6, false}; %#ok<AGROW>
                end
            end
        end
    end
end
addpath(d, '-begin'); clear rule_based_policy
cl0 = onCleanup(@() fixture_off(d, 'rule_based_policy')); %#ok<NASGU>
verifyEqual(tc, which('rule_based_policy'), fullfile(d, 'rule_based_policy.m'));
old = cell(numel(args), 2);
for i = 1:numel(args), [old{i, 1}, old{i, 2}] = rule_based_policy(args{i}{:}); end
o1 = cellfun(@(c) rule_based_policy(c), cls, 'UniformOutput', false);
fixture_off(d, 'rule_based_policy');
verifyEqual(tc, cellfun(@(c) rule_based_policy(c), cls, 'UniformOutput', false), o1);
BC = burst_candidates(struct('mode', 'd78'));
for i = 1:numel(args)
    [a, r] = rule_based_policy(args{i}{:});
    verifyEqual(tc, {a, r}, old(i, :), sprintf('default %d', i));
    [a, r] = rule_based_policy(args{i}{:}, {});
    verifyEqual(tc, {a, r}, old(i, :), sprintf('empty %d', i));
    for n = BC.ns
        for s = BC.sep
            a = rule_based_policy(args{i}{:}, {n{1}, s{1}});
            if ~strcmp(args{i}{1}, 'noise_burst')
                verifyEqual(tc, a, old{i, 1});
            elseif args{i}{3} >= 6
                verifyEqual(tc, a, s{1});
            else
                verifyEqual(tc, a, n{1});
            end
        end
    end
end
[~, r] = rule_based_policy('noise_burst', false, 0, -Inf, 5, false, [], 6, true, BC.start);
verifyTrue(tc, contains(r, BC.start{1}));
for bad = {{'no_action', 'spatial_diversity'}, {'power_control'}, {'power_control', 'jam'}, 'power_control'}
    verifyError(tc, @() rule_based_policy('noise_burst', false, 0, -Inf, 5, false, [], 6, true, bad{1}), ...
        'rule_based_policy:burst');
end
A = policy_actions();
JC = burst_candidates(struct('mode', 'jsi'));
verifyFalse(tc, any(contains([BC.ns, BC.sep, BC.core], 'fec_interleave')));
verifyEqual(tc, setdiff([JC.ns, JC.sep], [BC.ns, BC.sep]), sort(BC.reference));
verifyEqual(tc, burst_candidates(), BC);
verifyEqual(tc, BC.reference, {rule_based_policy('noise_burst'), rule_based_policy('noise_burst', false, 10)});
verifyTrue(tc, all(ismember([JC.ns, JC.sep, JC.core], A)));
verifyTrue(tc, ismember(BC.start{1}, BC.ns) && ismember(BC.start{2}, BC.sep) && ismember(BC.core_start, BC.core));
verifyTrue(tc, all(ismember(BC.core, decision_config().core_actions)));
p = base_params(); C = decision_config();
for L = {BC.ns, BC.sep, JC.ns, JC.sep}
    v = cellfun(@(a) run_cost(p, C, a), L{1});
    verifyTrue(tc, issorted(v), strjoin(L{1}, ', '));
end
src = fileread(which('threat_gallery'));
verifyNotEmpty(tc, strfind(src, 'act = rule_based_policy(th, [], [], [], [], [], [], [], [], NB);'));
verifyNotEmpty(tc, strfind(src, 'if isfield(dq, ''rule_nb'') && ~isempty(dq.rule_nb), NB = dq.rule_nb; end'));
end

function test_rule_core_burst(tc)
% The core rule's noise-burst action (burst_action, PP.core_nb): without it, and at its default
% rate_reduce, every answer and reason is the parent commit's (lect-kpi 8b396e6), the wideband
% action included; channel_switch+rate_reduce changes the class noise_burst only
% (sweeping_jammer keeps rate_reduce); a non-core action is refused.
d = parent_copy(tc, 'code/decision/rule_core_policy.m', '8b396e6');
cls = {'jamming', 'reactive_jamming', 'spoofing', 'tone_jamming', 'sweeping_jammer', 'noise_burst', 'path_loss', ...
    'antenna_fault', 'airframe_shadowing', 'benign_interference', 'none', 'unknown'};
B = struct('drop_db', 3, 'current', 'no_action', 'current_db', 0);
args = {};
for c = cls
    for deg = [false true]
        for q = [-Inf 10]
            for dr = [false true]
                args{end+1} = {c{1}, deg, q, 5, dr, [], true}; %#ok<AGROW>
                args{end+1} = {c{1}, deg, q, 5, dr, B, false}; %#ok<AGROW>
            end
        end
    end
end
addpath(d, '-begin'); clear rule_core_policy
cl0 = onCleanup(@() fixture_off(d, 'rule_core_policy')); %#ok<NASGU>
verifyEqual(tc, which('rule_core_policy'), fullfile(d, 'rule_core_policy.m'));
old = cell(numel(args), 2); oldw = old;
for i = 1:numel(args)
    [old{i, 1}, old{i, 2}] = rule_core_policy(args{i}{:});
    [oldw{i, 1}, oldw{i, 2}] = rule_core_policy(args{i}{:}, 'rate_reduce');
end
fixture_off(d, 'rule_core_policy');
for i = 1:numel(args)
    [a, r] = rule_core_policy(args{i}{:});
    verifyEqual(tc, {a, r}, old(i, :), sprintf('default %d', i));
    [a, r] = rule_core_policy(args{i}{:}, '', 'rate_reduce');
    verifyEqual(tc, {a, r}, old(i, :), sprintf('rate_reduce %d', i));
    [a, r] = rule_core_policy(args{i}{:}, 'rate_reduce', '');
    verifyEqual(tc, {a, r}, oldw(i, :), sprintf('wide %d', i));
    a = rule_core_policy(args{i}{:}, '', 'channel_switch+rate_reduce');
    if strcmp(args{i}{1}, 'noise_burst'), verifyEqual(tc, a, 'channel_switch+rate_reduce'); else, verifyEqual(tc, a, old{i, 1}); end
end
verifyEqual(tc, rule_core_policy('sweeping_jammer', false, -Inf, 5, false, [], true, '', 'channel_switch+rate_reduce'), ...
    'rate_reduce');
for bad = {'no_action', 'power_control', 'spatial_diversity'}
    verifyError(tc, @() rule_core_policy('noise_burst', false, -Inf, 5, false, [], true, '', bad{1}), 'rule_core_policy:burst');
end
end

function test_settings_noise_burst(tc)
% The noise-burst answers reach the decision cycle through decision_settings.m: the rule takes
% PP.rule_nb and the core rule PP.core_nb, each only its own; without them the class mapping
% acts. The deployed policy's stamp changes with either, and without them it is the parent
% commit's (lect-kpi 8b396e6).
X = decision_settings(struct('drop_db', 4), struct('rule_nb', {{'rate_reduce', 'spatial_diversity'}}, ...
    'core_nb', 'channel_switch+rate_reduce'));
verifyEqual(tc, {X.rule_nb, X.core_nb, X.drop_db}, {{'rate_reduce', 'spatial_diversity'}, 'channel_switch+rate_reduce', 4});
A = policy_actions(); na = find(strcmp(A, 'no_action'));
cl = {'none', 'noise_burst'};
obs = struct('probs', [0 1], 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
obs.feat(feature_index('log_ber')) = -1; obs.feat(feature_index('crc_fail')) = 1;
P0 = struct('actions', {A}, 'classes', {cl}, 'sps', 4, 'bps', 2, 'maha_thr', 0);
P1 = P0; P1.rule_nb = {'rate_reduce', 'spatial_diversity'}; P1.core_nb = 'channel_switch+rate_reduce';
runs = {P0, false, 'power_control+fec_interleave'; P0, true, 'rate_reduce'; P1, false, 'rate_reduce'; ...
    P1, true, 'channel_switch+rate_reduce'};
for k = 1:size(runs, 1)
    op = struct(); if runs{k, 2}, op.core = true; end
    mem = []; cfg = na; first = '';
    for t = 1:30
        o = obs; o.cfg_link = cfg;
        [a, mem] = policy_decide('rule_esc', o, cfg, mem, runs{k, 1}, [], op);
        if a ~= cfg && isempty(first), first = A{a}; end
        cfg = a;
    end
    verifyEqual(tc, first, runs{k, 3}, sprintf('run %d', k));
end
S = struct('rule_mmse_db', 6, 'rule_slot', true, 'rule_dwell', 'run', 'esc_drop', false, 'unk_mode', 'all', ...
    'unk_retain', 0.95, 'confirm_sweep', []);
Q = struct('deployed', 'dqn_esc', 'alarm_mode', 'class_drop', 'confirm', [2 2], 'drop_db', 4, 'det_id', 'x', ...
    'maha_thr', -1, 'dec', S, 'rule_sel', S);
d = parent_copy(tc, 'code/decision/policy_stamp.m', '8b396e6');
addpath(d, '-begin'); clear policy_stamp
cl0 = onCleanup(@() fixture_off(d, 'policy_stamp')); %#ok<NASGU>
verifyEqual(tc, which('policy_stamp'), fullfile(d, 'policy_stamp.m'));
s0 = policy_stamp(Q);
fixture_off(d, 'policy_stamp');
verifyEqual(tc, policy_stamp(Q), s0);
Q1 = Q; Q1.dec.rule_nb = {'rate_reduce', 'spatial_diversity'}; Q1.rule_sel.rule_nb = Q1.dec.rule_nb;
Q2 = Q1; Q2.dec.rule_nb{1} = 'power_control'; Q2.rule_sel.rule_nb{1} = 'power_control';
Q3 = Q1; Q3.dec.core_nb = 'channel_switch+rate_reduce';
verifyEqual(tc, numel(unique({s0, policy_stamp(Q1), policy_stamp(Q2), policy_stamp(Q3)})), 4);
end

function test_nb_pick(tc)
% The noise-burst answer's selection (nb_pick.m): the highest held recovery of the noise-burst
% episodes among the candidates within the false-alarm bound and half a point of the best
% pooled held; within one point the pooled recovered, the return, then the cheaper (the
% setting in force has no preference); fewer than 10 noise-burst episodes skip that reading;
% none within the bound: the three with the lowest bound. C2 runs it on its two steps right
% after the nulling threshold and on the core rule's step (rule_core); the class mapping's
% coded answer is evaluated and reported only.
mk = @(h, r, ret, fa, nb, n) struct('held', h, 'rec', r, 'ret', ret, 'fa_w', fa, 'n_w', 600, 'nb_held', nb, 'nb_n', n);
X = [mk(0.80, 0.85, 1.0, 0, 0.60, 40), mk(0.80, 0.85, 1.0, 0, 0.70, 40), mk(0.80, 0.85, 1.0, 0, 0.65, 40)];
verifyEqual(tc, nb_pick(X, 0.05, [1 2 3]), 2);                         % the primary
X(2).fa_w = 0.2; verifyEqual(tc, nb_pick(X, 0.05, [1 2 3]), 3);        % over the bound
X(2).fa_w = 0; X(2).held = 0.79; verifyEqual(tc, nb_pick(X, 0.05, [1 2 3]), 3);   % the pooled guard
X(2).held = 0.796; verifyEqual(tc, nb_pick(X, 0.05, [1 2 3]), 2);      % within half a point
X(2).fa_w = NaN; verifyEqual(tc, nb_pick(X, 0.05, [1 2 3]), 2);        % not measured: within
X = [mk(0.8, 0.85, 1.0, 0, 0.700, 40), mk(0.8, 0.86, 0.9, 0, 0.695, 40), mk(0.8, 0.86, 1.1, 0, 0.691, 40)];
verifyEqual(tc, nb_pick(X, 0.05, [1 2 3]), 3);                         % within one point: recovered, then return
X(3).ret = 0.9;
verifyEqual(tc, nb_pick(X, 0.05, [1 2 3]), 2);                         % then the cheaper
verifyEqual(tc, nb_pick(X, 0.05, [1 3 2]), 3);
X(1).nb_held = 0.71; verifyEqual(tc, nb_pick(X, 0.05, [3 2 1]), 1);    % the primary before the recovered and the cost
X = [mk(0.8, 0.85, 1, 0, 0.9, 9), mk(0.8, 0.86, 1, 0, 0.1, 9)];
verifyEqual(tc, nb_pick(X, 0.05, [1 2]), 2);                           % fewer than 10: the pooled readings
X = [mk(0.8, 0.8, 1, 0.30, 0.9, 40), mk(0.8, 0.8, 1, 0.20, 0.5, 40), mk(0.8, 0.8, 1, 0.25, 0.6, 40), ...
    mk(0.8, 0.8, 1, 0.22, 0.7, 40)];
verifyEqual(tc, nb_pick(X, 0.05, 1:4), 4);                             % none within: the three lowest bounds
src = fileread(which('train_dqn'));
i0 = strfind(src, 'STEPS(end+1) = struct(''name'', ''nulling threshold and quiet slot''');
i1 = strfind(src, 'STEPS(end+1) = struct(''name'', NBS{1}, ''var'', {v});');
i2 = strfind(src, 'STEPS(end+1) = struct(''name'', NBS{2}, ''var'', {v});');
i3 = strfind(src, 'STEPS(end+1) = struct(''name'', ''proposal dwell''');
verifyEqual(tc, [numel(i0) numel(i1) numel(i2) numel(i3)], [1 1 1 1]);
verifyTrue(tc, i0(1) < i1(1) && i1(1) < i2(1) && i2(1) < i3(1));
verifyNotEmpty(tc, strfind(src, 'BC = burst_candidates(fec_rx_of(PP));'));
verifyNotEmpty(tc, strfind(src, 'S0.rule_nb = BC.start; S0.core_nb = BC.core_start;'));
verifyNotEmpty(tc, strfind(src, 'CSTEP, @(S) ev(''rule_esc'', decision_settings(PPr, S), [], struct(''core'', true))'));
verifyNotEmpty(tc, strfind(src, 'Sref = Ssel; Sref.rule_nb = {};'));
verifyNotEmpty(tc, strfind(src, 'b = nb_pick(X, bound, cellfun(PK(j).rank, V));'));
verifyNotEmpty(tc, strfind(src, 'x.nb_n = sum(nb);'));
verifyEmpty(tc, regexp(src, 'function \[best, why\] = nb_pick', 'once'));
end

function k = run_cost(p, C, a)
% The reward's running cost of configuration a (link_env.m K.cost).
[~, ~, cm] = apply_countermeasure(p, 'none', a);
k = C.w_goodput * (1 - cm.goodput_factor) + C.w_spectrum * (cm.bw_factor - 1) + ...
    C.w_power * log10(cm.power_factor) / log10(4) + C.w_mmse * contains(a, 'spatial_diversity');
end

function test_link_env_cover_default(tc)
% Without the new spec fields link_env.m gives the parent commit's (lect-kpi 394d4da) rewards,
% observations, info and tables bit for bit, follower, comb jammer and an ending threat
% included; with cover all false it is the live channel_switch, with cover all true the follower
% with fdelay 0 (recoverable then only through a configuration without channel_switch).
spec = struct('scn', [2 2 2 2 1 2], 's', [1 2 1 2 1 1], 'onset', [3 5 4 6 3 8], 'follow', logical([0 1 0 1 0 0]), ...
    'fdelay', [0 2 1 3 0 0], 'unk', false(1, 6), 'T', 30, 'r', ones(1, 6), 'comb', logical([0 0 1 0 0 0]), ...
    'offset', [Inf Inf Inf 20 Inf Inf]);
for hop_only = [false true]
    [PP, K] = toy_world(true, hop_only);
    nA = numel(PP.actions);
    acts = repelem(randi(RandStream('mt19937ar', 'Seed', 7), nA, 10, 6), 3, 1);
    d = parent_copy(tc, 'code/decision/link_env.m');
    addpath(d, '-begin'); clear link_env
    cl0 = onCleanup(@() fixture_off(d, 'link_env')); %#ok<NASGU>
    verifyEqual(tc, which('link_env'), fullfile(d, 'link_env.m'));
    Ko = link_env('tables', PP); Oo = env_trace(PP, Ko, spec, acts);
    fixture_off(d, 'link_env');
    Kn = link_env('tables', PP); On = env_trace(PP, Kn, spec, acts);
    Ox = On; Ox.info = cellfun(@(i) rmfield(i, 'recoverable_core'), On.info, 'UniformOutput', false);
    verifyTrue(tc, isequaln(Oo, Ox), sprintf('trace, hop_only %d', hop_only));
    for f = fieldnames(Ko)'
        verifyTrue(tc, isequaln(Ko.(f{1}), Kn.(f{1})), sprintf('K.%s, hop_only %d', f{1}, hop_only));
    end
    s0 = rmfield(spec, {'comb', 'offset'}); s0.follow(:) = false;
    O0 = env_trace(PP, Kn, s0, acts);
    s1 = s0; s1.cover = false(6, 30);
    verifyTrue(tc, isequaln(O0, env_trace(PP, Kn, s1, acts)), 'cover all false');
    s2 = s0; s2.cover = true(6, 30);
    sf = s0; sf.follow(:) = true; sf.fdelay(:) = 0;
    O2 = env_trace(PP, Kn, s2, acts); Of = env_trace(PP, Kn, sf, acts);
    verifyTrue(tc, isequaln(Of.r, O2.r) && isequaln(Of.obs, O2.obs), 'cover all true: rewards and frames');
    for t = 1:30
        rc = {'recoverable', 'recoverable_core'};
        verifyTrue(tc, isequaln(rmfield(Of.info{t}, rc), rmfield(O2.info{t}, rc)));
        ih = sub2ind(size(Kn.healthy), O2.info{t}.sc_eff, s2.s, ones(1, 6), s2.r);
        verifyEqual(tc, O2.info{t}.recoverable, Kn.rec_noch(ih));
        verifyEqual(tc, O2.info{t}.recoverable_core, Kn.rec_core_noch(ih));
    end
end
end

function O = env_trace(PP, K, spec, acts)
% Every output of an episode batch under the actions acts (T x NE), fixed frame draws.
[E, obs] = link_env('reset', PP, K, spec, 1, RandStream('mt19937ar', 'Seed', 3));
O = struct('obs0', obs, 'r', zeros(size(acts)), 'info', {cell(1, size(acts, 1))}, 'obs', {cell(1, size(acts, 1))});
for t = 1:size(acts, 1)
    [E, r, obs, info] = link_env('step', E, PP, K, acts(t, :));
    O.r(t, :) = r; O.info{t} = info; O.obs{t} = obs;
end
end

function test_link_env_cover_recoverable(tc)
% With spec.cover an episode counts as recoverable through channel_switch only when a hop that
% can reach the link after the onset, floor((T - onset - 1) / (delay + 1)) of them counted from
% the hops before it, escapes; channel_switch on a covered channel runs the frames without it
% and on an escaped one its own.
[PP, K] = toy_world(true, true);                         % only channel_switch restores
ics = find(strcmp(PP.actions, 'channel_switch'));
T = 30; base = struct('scn', 2, 's', 1, 'follow', false, 'fdelay', 0, 'unk', false, 'T', T, 'r', 1);
cov = @(k) ~ismember(1:T, k);                            % escaped hops k only
rec = @(spec, a) last_info(PP, K, spec, a).recoverable;
s = base; s.onset = 5;
s.cover = true(1, T); verifyFalse(tc, rec(s, K.na));
s.cover = cov(3); verifyTrue(tc, rec(s, K.na));
s.cover = cov(12); verifyTrue(tc, rec(s, K.na));          % floor(24 / 2) = 12 hops can reach the link
s.cover = cov(13); verifyFalse(tc, rec(s, K.na));
verifyTrue(tc, rec(s, ics));                             % channel_switch from cycle 1: one hop before the onset
s.onset = 10; s.cover = cov(9); verifyTrue(tc, rec(s, K.na));
s.cover = cov(10); verifyFalse(tc, rec(s, K.na));
s = base; s.onset = 3; s.cover = cov(2);                 % hold channel_switch: the first hop covered, a re-hop escapes
[E, ~] = link_env('reset', PP, K, s, 1, RandStream('mt19937ar', 'Seed', 1));
eff = zeros(1, T); ok = false(1, T); nh = zeros(1, T);
for t = 1:T
    [E, ~, ~, info] = link_env('step', E, PP, K, ics);
    eff(t) = info.cfg_eff; ok(t) = info.restored; nh(t) = E.nhop;
end
post = (1:T) >= s.onset;
verifyEqual(tc, eff(post & nh == 1), K.strip(ics) * ones(1, nnz(post & nh == 1)));
verifyEqual(tc, eff(post & nh == 2), ics * ones(1, nnz(post & nh == 2)));
verifyTrue(tc, all(ok(post & nh == 2))); verifyFalse(tc, any(ok(post & nh == 1)));
verifyEqual(tc, max(nh), 2);                             % no re-hop once the frames pass their CRC
end

function info = last_info(PP, K, spec, a)
% The info of an episode's last cycle under configuration a held from the first.
[E, ~] = link_env('reset', PP, K, spec, 1, RandStream('mt19937ar', 'Seed', 1));
for t = 1:spec.T, [E, ~, ~, info] = link_env('step', E, PP, K, a); end
end

function test_link_env_core_recoverable(tc)
% recoverable_core (link_env.m, rollout_policy.m): some configuration of the core action set
% restores the geometry; a jammer only freq_diversity escapes is recoverable but not by the
% core set, one channel_switch escapes is both; under a comb jammer neither; with spec.cover
% channel_switch counts only through an escaped hop, as for recoverable. Fixed by the pools
% and the spec: the same under every policy.
C = decision_config();
[PP, K] = toy_world(true);                               % channel_switch and freq_diversity escape
core = ismember(PP.actions, C.core_actions);
verifyEqual(tc, K.rec_core(2, 1, 1, 1), true); verifyEqual(tc, K.recoverable(2, 1, 1, 1), true);
verifyEqual(tc, K.rec_core_comb(2, 1, 1, 1), false);
verifyEqual(tc, K.rec_core_noch(2, 1, 1, 1), false); verifyEqual(tc, K.rec_core_ch(2, 1, 1, 1), true);
spec = struct('scn', [2 2], 's', [1 1], 'onset', [3 3], 'follow', false(1, 2), 'fdelay', [0 0], 'unk', false(1, 2), ...
    'T', 20, 'r', [1 1], 'comb', logical([0 1]));
i0 = last_info(PP, K, spec, K.na * [1 1]);
verifyEqual(tc, [i0.recoverable; i0.recoverable_core], [true false; true false]);
Pf = PP;                                                 % only freq_diversity escapes
for a = find(contains(PP.actions, 'channel_switch')), Pf.pools(2, :, a, 1) = PP.pools(2, :, K.na, 1); end
Kf = link_env('tables', Pf);
verifyEqual(tc, [Kf.recoverable(2, 1, 1, 1), Kf.rec_core(2, 1, 1, 1)], [true false]);
ok = squeeze(Kf.restored(2, 1, :, 1, 1) & Kf.restored_plr(2, 1, :, 1, 1))';
verifyEqual(tc, Kf.rec_core(2, 1, 1, 1), any(ok(core)));
s1 = rmfield(spec, 'comb');
for p = {{'fixed', struct('fixed', K.na)}, {'rule_esc', struct()}}
    R = rollout_policy(p{1}{1}, Pf, Kf, s1, 1, [], p{1}{2}, 8);
    verifyEqual(tc, [R.recoverable; R.recoverable_core], [true true; false false]);
end
[PP, K] = toy_world(true, true);                         % channel_switch alone escapes
T = 30; base = struct('scn', 2, 's', 1, 'follow', false, 'fdelay', 0, 'unk', false, 'T', T, 'r', 1, 'onset', 5);
s = base; s.cover = true(1, T); i1 = last_info(PP, K, s, K.na);
verifyEqual(tc, [i1.recoverable, i1.recoverable_core], [false false]);
s.cover = ~ismember(1:T, 3); i1 = last_info(PP, K, s, K.na);
verifyEqual(tc, [i1.recoverable, i1.recoverable_core], [true true]);
end

function test_link_env_cover_relative(tc)
% spec.cover_rel: a jammer tuned to our channel takes the channel in use at the onset, so a hop
% before the onset escapes nothing and the k-th hop after it reads column k of cover (and of
% the recoverable rule); without it the hop before the onset counts; cover_rel all false is the
% path without the field bit for bit; the one-step oracle predicts the link's effective
% configuration after a hop made before the onset, at every signalling delay.
[PP, K] = toy_world(true, true);
ics = find(strcmp(PP.actions, 'channel_switch'));
T = 30; cov = @(k) ~ismember(1:T, k);
s = struct('scn', 2, 's', 1, 'onset', 5, 'follow', false, 'fdelay', 0, 'unk', false, 'T', T, 'r', 1, 'cover', cov(1));
post = (1:T) >= s.onset;
for rel = [false true]
    s.cover_rel = rel;
    [E, ~] = link_env('reset', PP, K, s, 1, RandStream('mt19937ar', 'Seed', 1));
    eff = zeros(1, T); ok = false(1, T); nh = zeros(1, T);
    for t = 1:T
        [E, ~, ~, info] = link_env('step', E, PP, K, ics);
        eff(t) = info.cfg_eff; ok(t) = info.restored; nh(t) = E.nhop;
    end
    verifyEqual(tc, nh(s.onset - 1), 1, sprintf('rel %d: one hop before the onset', rel));
    verifyEqual(tc, E.nh_on, 1);
    if rel
        verifyEqual(tc, eff(post & nh == 1), K.strip(ics) * ones(1, nnz(post & nh == 1)));
        verifyNotEmpty(tc, find(post & nh == 1));
        verifyEqual(tc, eff(post & nh == 2), ics * ones(1, nnz(post & nh == 2)));
        verifyTrue(tc, all(ok(post & nh == 2))); verifyFalse(tc, any(ok(post & nh == 1)));
        verifyEqual(tc, max(nh), 2);
    else
        verifyEqual(tc, eff(post), ics * ones(1, nnz(post)));   % the hop before the onset escaped
        verifyTrue(tc, all(ok(post))); verifyEqual(tc, max(nh), 1);
    end
end
rec = @(spec) last_info(PP, K, spec, ics).recoverable;
s.cover = cov(13);
s.cover_rel = false; verifyTrue(tc, rec(s));             % hops 2..13 after the onset
s.cover_rel = true; verifyFalse(tc, rec(s));             % hops 1..12 after the onset
s.cover = cov(12); verifyTrue(tc, rec(s));
acts = repelem(randi(RandStream('mt19937ar', 'Seed', 5), numel(PP.actions), 10, 1), 3, 1);
s0 = rmfield(s, 'cover_rel'); s0.cover = cov([2 5 9]); s1 = s0; s1.cover_rel = false;
verifyTrue(tc, isequaln(env_trace(PP, K, s0, acts), env_trace(PP, K, s1, acts)), 'cover_rel false');
for D = [0 1 2]
    spec = struct('scn', 2, 's', 1, 'onset', 9, 'follow', false, 'fdelay', 0, 'unk', false, 'T', T, 'r', 1, ...
        'delay', D, 'cover', cov(2), 'cover_rel', true);
    [E, ~] = link_env('reset', PP, K, spec, 1, RandStream('mt19937ar', 'Seed', 1));
    pred = zeros(1, T); eff = zeros(1, T);
    for t = 1:T
        [a, pred(t)] = oracle_action(E, K);
        if t == 1, a = ics; end                              % a hop before the onset
        [E, ~, ~, info] = link_env('step', E, PP, K, a);
        eff(t) = info.cfg_eff;
    end
    verifyEqual(tc, E.nh_on, 1, sprintf('D %d: one hop before the onset', D));
    verifyEqual(tc, pred(2:end - D), eff(2 + D:end), sprintf('oracle, D %d', D));
end
end

function test_link_env_residual_layer(tc)
% spec.acr: on an escaped hop the channel_switch configurations read the residual's layer
% PP.acr_pools{v - 1} (its frames and its tables), 1 the pools; a covered hop ignores it. The
% pools' altitudes (PP.alt, build_policy_pools.m) are no layer: the tables stay the same.
[PP, K0] = toy_world(true, true);
ics = find(strcmp(PP.actions, 'channel_switch'));
Pa = PP; Pa.alt = {100 * ones(1, 1)};
Ka = link_env('tables', Pa);
verifyEmpty(tc, Ka.acr_tabs);
verifyTrue(tc, isequaln(rmfield(Ka, 'acr_tabs'), rmfield(K0, 'acr_tabs')));
Q = PP.pools;
for a = find(contains(PP.actions, 'channel_switch')), Q(2, :, a, 1) = PP.pools(2, :, K0.na, 1); end
PP.acr_pools = {Q};
K = link_env('tables', PP);
verifyTrue(tc, K.restored(2, 1, ics, 1, 1)); verifyFalse(tc, K.acr_tabs{1}.restored(2, 1, ics, 1, 1));
s = struct('scn', 2, 's', 1, 'onset', 3, 'follow', false, 'fdelay', 0, 'unk', false, 'T', 12, 'r', 1, ...
    'cover', false(1, 12), 'acr', 2 * ones(1, 12));
[ok, ber, eff] = hold_trace(PP, K, s, ics);
verifyFalse(tc, any(ok(3:end))); verifyEqual(tc, ber(3:end), 0.1 * ones(1, 10)); verifyEqual(tc, eff(3:end), ics * ones(1, 10));
s.acr(:) = 1;
[ok, ber] = hold_trace(PP, K, s, ics);
verifyTrue(tc, all(ok(3:end))); verifyEqual(tc, ber(3:end), zeros(1, 10));
s.cover(:) = true; s.acr(:) = 2;
[ok, ~, eff] = hold_trace(PP, K, s, ics);
verifyFalse(tc, any(ok(3:end))); verifyEqual(tc, eff(3:end), K.na * ones(1, 10));
end

function [ok, ber, eff] = hold_trace(PP, K, spec, a)
% Restored, true BER and effective configuration of each frame under configuration a held.
[E, ~] = link_env('reset', PP, K, spec, 1, RandStream('mt19937ar', 'Seed', 1));
[ok, ber, eff] = deal(zeros(1, spec.T));
for t = 1:spec.T
    [E, ~, obs, info] = link_env('step', E, PP, K, a);
    ok(t) = info.restored; ber(t) = obs.ber_true; eff(t) = info.cfg_eff;
end
end

function test_link_env_residual_recoverable(tc)
% With spec.acr an episode is recoverable through channel_switch only when a reachable escaped
% hop's layer restores the geometry (recoverable and recoverable_core alike); without spec.acr
% the pools decide, as before; the one-step oracle reads the layer's reward on an escaped hop.
[PP, K0] = toy_world(true, true);                         % only channel_switch restores
Q = PP.pools;
for a = find(contains(PP.actions, 'channel_switch')), Q(2, :, a, 1) = PP.pools(2, :, K0.na, 1); end
PP.acr_pools = {Q, PP.pools};                             % layer 2 restores nothing, layer 3 as the pools
K = link_env('tables', PP);
verifyFalse(tc, K.acr_tabs{1}.rec_ch(2, 1, 1, 1)); verifyTrue(tc, K.acr_tabs{2}.rec_ch(2, 1, 1, 1));
verifyFalse(tc, K.acr_tabs{1}.rec_core_ch(2, 1, 1, 1));
T = 30; cov = @(k) ~ismember(1:T, k);
s = struct('scn', 2, 's', 1, 'onset', 5, 'follow', false, 'fdelay', 0, 'unk', false, 'T', T, 'r', 1, 'cover', cov(3));
rec = @(spec) [last_info(PP, K, spec, K.na).recoverable, last_info(PP, K, spec, K.na).recoverable_core];
verifyEqual(tc, rec(s), [true true]);                     % no layers: the pools
s.acr = 2 * ones(1, T); verifyEqual(tc, rec(s), [false false]);
s.acr(3) = 3; verifyEqual(tc, rec(s), [true true]);
s.acr(3) = 1; verifyEqual(tc, rec(s), [true true]);
s.acr(:) = 2; s.cover = cov([3 7]); verifyEqual(tc, rec(s), [false false]);
s.acr(7) = 3; verifyEqual(tc, rec(s), [true true]);
s.acr(7) = 2; s.acr(4) = 3; verifyEqual(tc, rec(s), [false false]);   % a covered hop's layer is never read
on = 9;
for D = [0 1 2]
    spec = struct('scn', 2, 's', 1, 'onset', on, 'follow', false, 'fdelay', 0, 'unk', false, 'T', T, 'r', 1, ...
        'delay', D, 'cover', false(1, T), 'acr', 2 * ones(1, T));
    [~, a] = oracle_run(PP, K, spec);
    verifyEqual(tc, a, K.na * ones(1, T), sprintf('a layer that restores nothing, D %d', D));
    spec.acr(:) = 3;
    [ok, a] = oracle_run(PP, K, spec);
    verifyEqual(tc, find(a ~= K.na, 1), on - D, sprintf('a layer that restores, D %d', D));
    verifyTrue(tc, all(ok(on:end)), sprintf('a layer that restores, D %d', D));
end
end

function test_oracle_cover(tc)
% With spec.cover the one-step oracle predicts the link's effective configuration of the frame
% its choice reaches (a covered channel strips channel_switch), at every signalling delay; with
% every channel covered it never runs channel_switch after the onset.
[PP, K] = toy_world(true, true);
on = 9;
for D = [0 1 2]
    for pat = {[1 2], 3, []}
        spec = struct('scn', 2, 's', 1, 'onset', on, 'follow', false, 'fdelay', 0, 'unk', false, 'T', 30, 'r', 1, ...
            'delay', D, 'cover', ismember(1:30, setdiff(1:30, pat{1} + 2)));
        [~, ~, pred, eff] = oracle_run(PP, K, spec);
        verifyEqual(tc, pred(1:end-D), eff(1+D:end), sprintf('D %d', D));
    end
    spec.cover = true(1, 30);
    [~, a] = oracle_run(PP, K, spec);
    verifyEqual(tc, a, K.na * ones(1, 30), sprintf('all covered, D %d', D));   % no hop pays when none escapes
    spec.cover = false(1, 30);
    [ok, a] = oracle_run(PP, K, spec);
    verifyEqual(tc, find(a ~= K.na, 1), on - D, sprintf('none covered, D %d', D));
    verifyTrue(tc, all(ok(on:end)), sprintf('none covered, D %d', D));
end
end

function test_band_recoverable_scenarios(tc)
% The fixed rules: a scenario is recoverable with >= 90% of its validation episodes recoverable
% and the static link harmed (pooled PER above the pooled threshold); W by the lowest PER with
% equal weight per (B_J, JSR_tot), a tie (interval holding 0) by goodput, then by the median
% recovery from detection, then by the candidates' order; the PER-reduction verdict.
key = [1 1 1 1 2 2 2 2 3 3 3 3];
rec = logical([1 1 1 1 1 1 1 0 1 1 1 1]);
per = [0.5 * ones(1, 8), 0.01 * ones(1, 4)]; thr = 0.1 * ones(1, 12);
T = core_bw_rules('recoverable', key, rec, per, thr, 90);
verifyEqual(tc, T.key, [1 2 3]); verifyEqual(tc, T.rec_pct, [100 75 100]);
verifyEqual(tc, T.harm, [true true false]); verifyEqual(tc, T.ok, [true false false]);
T = core_bw_rules('recoverable', ones(1, 10), [true(1, 9) false], 0.5 * ones(1, 10), 0.1 * ones(1, 10), 90);
verifyTrue(tc, T.ok);                                    % exactly 90% counts
Wn = {'channel_switch', 'channel_switch+rate_reduce', 'rate_reduce'};
bj = [4 * ones(1, 30), 20 * ones(1, 10)]; tot = [10 * ones(1, 30), 16 * ones(1, 10)]; cl = 1:40;
g1 = bj == 4;
gp = ones(3, 40); tr = ones(3, 40);
[~, tab] = core_bw_rules('choose_w', Wn, bj, tot, cl, [0.5 * ~g1; 0.2 * ones(1, 40); 0.9 * ones(1, 40)], gp, tr, 500);
verifyEqual(tc, [tab.per], [0.25 0.2 0.9], 'AbsTol', 1e-12);   % equal weight per (B_J, JSR_tot); per episode 0.125
per = [0.4 * ones(1, 40); 0.2 * ones(1, 40); 0.9 * ones(1, 40)];
verifyEqual(tc, core_bw_rules('choose_w', Wn, bj, tot, cl, per, gp, tr, 500), 'channel_switch+rate_reduce');
per = [0.2 * ones(2, 40); 0.9 * ones(1, 40)];
gp = [ones(1, 40); 0.25 * ones(1, 40); ones(1, 40)];
verifyEqual(tc, core_bw_rules('choose_w', Wn, bj, tot, cl, per, gp, tr, 500), 'channel_switch');
gp = ones(3, 40); tr = [5 * ones(1, 40); 2 * ones(1, 40); ones(1, 40)];
verifyEqual(tc, core_bw_rules('choose_w', Wn, bj, tot, cl, per, gp, tr, 500), 'channel_switch+rate_reduce');
tr(1:2, :) = NaN; tr(2, 1:30) = 3;                         % never recovered counts as the longest
verifyEqual(tc, core_bw_rules('choose_w', Wn, bj, tot, cl, per, gp, tr, 500), 'channel_switch+rate_reduce');
[W, tab] = core_bw_rules('choose_w', Wn, bj, tot, cl, 0.2 * ones(3, 40), ones(3, 40), ones(3, 40), 500);
verifyEqual(tc, W, 'channel_switch'); verifyEqual(tc, [tab.tie_per], true(1, 3));
verifyEqual(tc, core_bw_rules('choose_w', Wn, [], [], [], zeros(3, 0), zeros(3, 0), zeros(3, 0), 500), 'channel_switch');
verifyEqual(tc, core_bw_rules('verdict', 0.35, 0.31, 0.3, 10), 'MET (committed)');
verifyEqual(tc, core_bw_rules('verdict', 0.35, 0.2, 0.3, 10), 'MET (not committed)');
verifyEqual(tc, core_bw_rules('verdict', 0.2, 0.1, 0.3, 10), 'NOT MET');
verifyEqual(tc, core_bw_rules('verdict', 0.3, 0.3, 0.3, 10), 'MET (committed)');           % the line itself clears it
verifyEqual(tc, core_bw_rules('verdict', NaN, NaN, 0.3, 0), 'NOT MET');
verifyEqual(tc, core_bw_rules('verdict', 0.5, 0.4, 0.3, 0), 'NOT MET');                   % no episodes, as in C2e
end

function test_band_per_verdicts(tc)
% The study's primary PER verdict is rule_core's per jamming type (narrowband, then wideband),
% as in C2e; the pooled line follows, labelled the second line; blind_core and a sensitivity
% carry no PRIMARY tag; a type without episodes reads NOT MET; the report's flip check reads
% only the primary entries, a primary type without episodes among them (NOT MET), against a
% sensitivity's entry with episodes of its own.
mk = @(pol, ty, n, r, lo) struct('policy', pol, 'type', ty, 'n', n, 'red', r, 'lo', lo, 'hi', r + 0.1, 'per', 0.1, ...
    'per_ref', 0.2);
P = [mk('rule_core', 'pooled', 30, 0.5, 0.2), mk('rule_core', 'narrowband', 10, 0.5, 0.35), ...
    mk('rule_core', 'wideband', 20, 0.4, 0.1), mk('blind_core', 'pooled', 30, 0.2, 0.1), ...
    mk('blind_core', 'narrowband', 0, NaN, NaN), mk('blind_core', 'wideband', 20, 0.2, 0.1)];
[V, L] = core_bw_rules('per_verdicts', P, 0.3, true);
verifyEqual(tc, {V.verdict}, {'MET (not committed)', 'MET (committed)', 'MET (not committed)', 'NOT MET', 'NOT MET', ...
    'NOT MET'});
verifyEqual(tc, [V.primary], [false true true false false false]);
verifyEqual(tc, numel(L), 6);
verifyTrue(tc, contains(L{1}, 'rule_core') && contains(L{1}, 'PRIMARY narrowband (CW), n=10') && ...
    contains(L{1}, '-> MET (committed)'));
verifyTrue(tc, contains(L{2}, 'rule_core') && contains(L{2}, 'PRIMARY wideband (4-83.5 MHz), n=20') && ...
    contains(L{2}, '-> MET (not committed)'));
verifyTrue(tc, contains(L{3}, 'rule_core') && contains(L{3}, 'second line, both types pooled') && ~contains(L{3}, 'PRIMARY'));
verifyTrue(tc, contains(L{4}, 'blind_core') && contains(L{4}, 'narrowband (CW): no recoverable episodes -> NOT MET'));
verifyFalse(tc, any(contains(L(4:6), 'PRIMARY')));
[V, L] = core_bw_rules('per_verdicts', P, 0.3, false);                 % a sensitivity
verifyFalse(tc, any([V.primary])); verifyFalse(tc, any(contains(L, 'PRIMARY')));
[V, L] = core_bw_rules('per_verdicts', P([]), 0.3, true);
verifyEmpty(tc, V); verifyEmpty(tc, L);
A = core_bw_rules('per_verdicts', [mk('rule_core', 'narrowband', 0, NaN, NaN), mk('rule_core', 'wideband', 20, 0.4, ...
    0.1), mk('rule_core', 'pooled', 20, 0.4, 0.1), mk('blind_core', 'narrowband', 10, 0.5, 0.35)], 0.3, true);
verifyEqual(tc, {A(1:2).verdict}, {'NOT MET', 'MET (not committed)'});
S = @(Pn) core_bw_rules('per_verdicts', Pn, 0.3, false);
verifyTrue(tc, core_bw_rules('flip', A, S([mk('rule_core', 'narrowband', 10, 0.5, 0.35), ...
    mk('rule_core', 'wideband', 20, 0.4, 0.1)])));                    % no primary episodes, MET in the sensitivity
verifyFalse(tc, core_bw_rules('flip', A, S([mk('rule_core', 'narrowband', 0, NaN, NaN), ...
    mk('rule_core', 'wideband', 20, 0.4, 0.1)])));                    % neither has episodes
verifyFalse(tc, core_bw_rules('flip', A, S(mk('rule_core', 'wideband', 20, 0.35, 0.1))));   % same words, a type missing
verifyTrue(tc, core_bw_rules('flip', A, S(mk('rule_core', 'wideband', 20, 0.2, 0.1))));
verifyFalse(tc, core_bw_rules('flip', A, S([mk('rule_core', 'pooled', 20, 0.1, 0.0), ...
    mk('blind_core', 'narrowband', 10, 0.1, 0.0)])));                 % only primary entries count
verifyFalse(tc, core_bw_rules('flip', A, S(mk('rule_core', 'wideband', 0, NaN, NaN))));   % no episodes in the sensitivity
src = fileread(which('experiment_core_bw'));
verifyNotEmpty(tc, strfind(src, '[Kp.per, blk] = core_bw_rules(''per_verdicts'', Kp.per, X.TARGET, ~brief);'));
verifyNotEmpty(tc, strfind(src, 'flip = core_bw_rules(''flip'', KP.primary.per, Ks.per);'));
verifyEmpty(tc, strfind(src, '[a.n] > 0'));
end

function test_band_g3_gap(tc)
% G3's report line: the mean and largest distance from an escaped hop's R_eff to its layer, or
% "no escaped hop" where a cell has none (the whole-band jammer), never NaN or -Inf.
verifyEqual(tc, core_bw_rules('gap_text', 0.8123, 1.9), 'an escaped hop above its layer by 0.81 dB mean, 1.90 max');
verifyEqual(tc, core_bw_rules('gap_text', mean(zeros(0, 1)), max([zeros(0, 1); NaN])), 'no escaped hop');
verifyEqual(tc, max([0.5; 1.2; NaN]), 1.2);
src = fileread(which('experiment_core_bw'));
verifyNotEmpty(tc, strfind(src, '''err_max'', max([er(:); NaN]), ''err_mean'', mean(er));'));
verifyNotEmpty(tc, strfind(src, 'core_bw_rules(''gap_text'', g.err_mean, g.err_max)'));
verifyEmpty(tc, strfind(src, '-Inf]'));
verifyError(tc, @() core_bw_rules('other'), 'core_bw_rules:cmd');
end

function test_band_p1_reading(tc)
% P1 at JSR_tot 30 dB: from a mid-band home 28 of H1's 36 first-hop targets keep >= 42 dB of
% the tone, the other 8 (6-12 MHz) 24 or 28 dB; the reading holds when the interval of the
% median difference holds 0 and the rule's median is the longer on the near episodes; never
% restored counts as the longest; one geometry reads the point; no episode holds.
B = band_plan(); f = B.f_mhz; h = B.centre;
cells = band_cells();
J = cells(strcmp({cells.name}, 'cw_tot30')).J;
R = band_reject(J, f(h), B);
k = abs((1:numel(f)) - h) >= 3;
verifyEqual(tc, nnz(k), 36); verifyEqual(tc, nnz(R(k) >= 42), 28);
verifyEqual(tc, unique(R(k & R < 42)), [24 28]);
verifyEqual(tc, abs(f(k & R < 42) - f(h)), [12 10 8 6 6 8 10 12]);
cl = 1:20; near = [true(1, 4) false(1, 16)];
P = core_bw_rules('p1', 3 * ones(1, 20), 3 * ones(1, 20), false(1, 20), cl, 500);
verifyEqual(tc, [P.med P.ci], [3 3 0 0]); verifyTrue(tc, P.holds);
tr = 3 * ones(1, 20); tr(near) = 6;
P = core_bw_rules('p1', tr, 3 * ones(1, 20), near, cl, 500);
verifyEqual(tc, [P.med P.ci P.near P.n_near], [3 3 0 0 6 3 4]); verifyTrue(tc, P.holds);
tr(near) = 2;
verifyFalse(tc, core_bw_rules('p1', tr, 3 * ones(1, 20), near, cl, 500).holds);   % near: not longer
P = core_bw_rules('p1', 5 * ones(1, 20), 3 * ones(1, 20), false(1, 20), cl, 500);
verifyEqual(tc, P.ci, [2 2]); verifyFalse(tc, P.holds);
P = core_bw_rules('p1', NaN(1, 20), NaN(1, 20), false(1, 20), cl, 500);
verifyEqual(tc, [P.med P.ci], [Inf Inf 0 0]); verifyTrue(tc, P.holds);
verifyFalse(tc, core_bw_rules('p1', NaN(1, 20), 3 * ones(1, 20), false(1, 20), cl, 500).holds);
P = core_bw_rules('p1', 4 * ones(1, 20), 3 * ones(1, 20), false(1, 20), ones(1, 20), 500);
verifyEqual(tc, P.ci, [NaN NaN]); verifyFalse(tc, P.holds);
verifyTrue(tc, core_bw_rules('p1', 3 * ones(1, 20), 3 * ones(1, 20), false(1, 20), ones(1, 20), 500).holds);
P = core_bw_rules('p1', zeros(1, 0), zeros(1, 0), false(1, 0), zeros(1, 0), 500);
verifyEqual(tc, P.n, 0); verifyTrue(tc, P.holds);
src = fileread(which('experiment_core_bw'));
verifyNotEmpty(tc, strfind(src, 'EP.home(i) = h; EP.rej1(i) = R(c1(1));'));
verifyNotEmpty(tc, strfind(src, 'near = EP.rej1(e(m30)) > 0 & EP.rej1(e(m30)) < 42;'));
verifyNotEmpty(tc, strfind(src, 'core_bw_rules(''p1'', Rr.t_rec_det(m30), Rb.t_rec_det(m30), near, EP.geom(e(m30)), X.B);'));
verifyEmpty(tc, strfind(src, 't1 > t2'));
end

function test_band_protocol_guard(tc)
% The test stage refuses without the frozen protocol, when the protocol or the recoverable
% list changed, a second time (marker or readings), without a byte-identical frozen copy, and
% with files not committed; the smoke removes its own marker and passes.
d = tempname; mkdir(d);
X = struct('protocol', fullfile(d, 'proto.md'), 'recov', fullfile(d, 'recoverable.txt'), ...
    'proto_json', fullfile(d, 'protocol.json'), 'marker', fullfile(d, 'marker.txt'), 'test', fullfile(d, 'test.mat'), ...
    'frozen', fullfile(d, 'frozen.json'), 'smoke', false);
write_text(X.protocol, 'protocol'); write_text(X.recov, 'H1 1 1 x 1');
verifyError(tc, @() core_bw_rules('guard', X), 'experiment_core_bw:protocol');
J = struct('protocol_sha256', core_bw_rules('sha', X.protocol), 'recoverable_sha256', core_bw_rules('sha', X.recov), ...
    'w', struct('H1', 'channel_switch'));
write_text(X.proto_json, jsonencode(J));
verifyEqual(tc, core_bw_rules('sha', X.protocol), sha256_of(X.protocol));
write_text(X.protocol, 'protocol changed');
verifyError(tc, @() core_bw_rules('guard', X), 'experiment_core_bw:protocol_changed');
write_text(X.protocol, 'protocol'); write_text(X.recov, 'H1 1 1 x 0');
verifyError(tc, @() core_bw_rules('guard', X), 'experiment_core_bw:recoverable_changed');
write_text(X.recov, 'H1 1 1 x 1');
write_text(X.marker, 'started');
verifyError(tc, @() core_bw_rules('guard', X), 'experiment_core_bw:read');
delete(X.marker); write_text(X.test, 'x');
verifyError(tc, @() core_bw_rules('guard', X), 'experiment_core_bw:read');
delete(X.test);
verifyError(tc, @() core_bw_rules('guard', X), 'experiment_core_bw:frozen');
write_text(X.frozen, 'other');
verifyError(tc, @() core_bw_rules('guard', X), 'experiment_core_bw:frozen');
copyfile(X.proto_json, X.frozen);
verifyError(tc, @() core_bw_rules('guard', X), 'experiment_core_bw:uncommitted');   % not in the repository
X.smoke = true; write_text(X.marker, 'started');
J2 = core_bw_rules('guard', X);
verifyEqual(tc, J2.w.H1, 'channel_switch'); verifyFalse(tc, isfile(X.marker));
rmdir(d, 's');
src = fileread(which('experiment_core_bw'));
verifyNotEmpty(tc, regexp(src, 'function stage_test\(X\)\r?\nJ = core_bw_rules\(''guard'', X\);', 'once'));
i1 = strfind(src, 'marker(X, J.params_id);'); i2 = strfind(src, 'PP = load_pools(X, true);');
verifyNotEmpty(tc, i1); verifyGreaterThan(tc, i2(end), i1(1));   % the marker before the test pools are loaded
v0 = strfind(src, 'function stage_val(X)'); g = strfind(src, 'assert(X.smoke || (~isfile(X.marker) && ~isfile(X.test)');
l = strfind(src, 'PP = load_pools(X, true);');
verifyNumElements(tc, v0, 1); verifyNumElements(tc, g, 1);   % validation refuses once the test was read
verifyTrue(tc, g > v0 && any(l > g) && min(l(l > v0)) > g);
r0 = strfind(src, 'function stage_report(X)'); f = strfind(src, '''experiment_core_bw:frozen'', ''%s is no longer the frozen');
verifyNumElements(tc, f, 1); verifyGreaterThan(tc, f, r0);   % the report only under the frozen copy
end

function test_band_clean_ref_assert(tc)
% The study never runs its monitor on C.deg_floor: decision_inputs (val and test) refuses a clean
% reference at 9 dB that is not finite, as clean_ber_ref gives without data/policy_pools.mat, and
% a true clean BER there outside clean_ref_rebuild.m's pre-registered range 3e-4 to 6e-3 (a
% finite but stale pools file, the C1p flights' 2.4e-5); the val stage freezes the value it read
% and the test stage refuses another before its marker, as it refuses validation choices that
% differ from the frozen ones.
for v = {NaN, Inf, -Inf, [], [1e-5 2e-5]}
    verifyError(tc, @() core_bw_rules('clean_ref', v{1}), 'experiment_core_bw:clean_ref');
end
verifyEqual(tc, core_bw_rules('clean_ref', 2.5e-5), 2.5e-5);
verifyEqual(tc, core_bw_rules('clean_ref', 7.4e-4, 1.45e-3), 7.4e-4);   % profile 1's validation clean pools (results/clean_ref.txt)
for b = [3e-4 6e-3]                                          % the range is closed, as clean_ref_rebuild's verdict
    verifyEqual(tc, core_bw_rules('clean_ref', 7.4e-4, b), 7.4e-4);
end
for b = {2.4e-5, 2.99e-4, 6.01e-3, 0.071, 0, NaN, Inf, [], [1e-3 2e-3], 'x'}
    verifyError(tc, @() core_bw_rules('clean_ref', 7.4e-4, b{1}), 'experiment_core_bw:clean_ref');
end
verifyError(tc, @() core_bw_rules('clean_ref', NaN, 1e-3), 'experiment_core_bw:clean_ref');
% the range is the one clean_ref_rebuild.m pre-registers, not a second copy that can drift
rr = regexp(fileread(which('clean_ref_rebuild')), '''range'', (\[[^\]]*\])', 'tokens', 'once');
rc = regexp(fileread(which('core_bw_rules')), 'RANGE = (\[[^\]]*\]);', 'tokens', 'once');
verifyNotEmpty(tc, rr); verifyEqual(tc, rc, rr);
% a finite but stale pools file: clean_ref of the C1p flights (BER 2.4e-5 at 9 dB) passes the finite test only
d = tempname; mkdir(fullfile(d, 'data')); c0 = cd(d);
clear clean_ber_ref
S = struct('ebno', [0 3 6 9 12 15], 'ber', [7.1e-2 1.9e-2 1.0e-2 2.4e-5 1.2e-5 0], ...
    'ber_est', [2.5e-2 9.3e-3 5.0e-3 3.4e-5 5.6e-6 5.1e-6]);
clean_ref = S; save('data/policy_pools.mat', 'clean_ref');
vb = clean_ber_ref(9, 'ber'); ve = clean_ber_ref(9, 'ber_est');
cd(c0); clear clean_ber_ref; rmdir(d, 's');
verifyEqual(tc, vb, 2.4e-5, 'RelTol', 1e-9);
verifyEqual(tc, core_bw_rules('clean_ref', ve), ve);
verifyError(tc, @() core_bw_rules('clean_ref', ve, vb), 'experiment_core_bw:clean_ref');
d = tempname; mkdir(d); c0 = cd(d);
clear clean_ber_ref
v = clean_ber_ref(9, 'ber_est');                             % no pools in this folder
cd(c0); clear clean_ber_ref; rmdir(d, 's');
verifyTrue(tc, isnan(v));
verifyError(tc, @() core_bw_rules('clean_ref', v), 'experiment_core_bw:clean_ref');
src = fileread(which('experiment_core_bw'));
verifyNotEmpty(tc, regexp(src, ['function \[PP, Q, cref\] = decision_inputs\(PP\)\r?\n(%[^\n]*\n)*' ...
    'cref = core_bw_rules\(''clean_ref'', clean_ber_ref\(9, ''ber_est''\), clean_ber_ref\(9, ''ber''\)\);'], 'once'));
verifyNumElements(tc, strfind(src, 'decision_inputs(PP)'), 3);   % its definition, val and test
v0 = strfind(src, 'function stage_val(X)'); t0 = strfind(src, 'function stage_test(X)');
iv = strfind(src, '[PP, Q, cref] = decision_inputs(PP);'); it = strfind(src, '[PP, ~] = decision_inputs(PP);');
verifyNumElements(tc, iv, 1); verifyNumElements(tc, it, 1);
verifyTrue(tc, iv > v0 && iv < strfind(src, 'G3 = g3_check(PP, K, X, EP, B);'));
verifyTrue(tc, it > t0 && it < strfind(src, 'MON = monitor_states(PP, K, X, EP, fixed);'));
verifyNotEmpty(tc, strfind(src, '''clean_ber_est_9db'', sprintf(''%.17g'', cref)'));
verifyNotEmpty(tc, strfind(src, ['assert(isfield(J, ''clean_ber_est_9db'') && strcmp(J.clean_ber_est_9db, ' ...
    'sprintf(''%.17g'', cref)), ...']));
% a refusal must not spend the single reading: every one of these lies between the guard and the marker
g0 = strfind(src, 'J = core_bw_rules(''guard'', X);'); mk = strfind(src, 'marker(X, J.params_id);');
verifyNumElements(tc, g0, 1); verifyNumElements(tc, mk, 1);
c = strfind(src, 'cref = core_bw_rules(''clean_ref'', clean_ber_ref(9, ''ber_est''), clean_ber_ref(9, ''ber''));');
verifyEqual(tc, nnz(c > g0 & c < mk), 1);
for k = {'V = load(X.val, ''WCH'', ''BCH'');', '''experiment_core_bw:w''', '''experiment_core_bw:blind''', ...
        '''experiment_core_bw:clean_ref_changed'''}
    i = strfind(src, k{1});
    verifyNumElements(tc, i, 1, k{1});
    verifyTrue(tc, all(i > g0 & i < mk), k{1});
end
end

function test_band_blind_first(tc)
% blind_core's first response (docs/core_bw_v2_note.txt): among the three core recovery actions
% in W's order, by W's rule (protocol 6.3, quoted exactly in the note), on the recoverable
% validation episodes of every fixed-total cell, CW included, equal weight per (B_J, JSR_tot);
% frozen with W. Through the decision cycle it is blind_esc's answer to a degraded link and the
% head of its ladder, C.ladder_core's others following; rule_esc and the default are unchanged.
src = fileread(which('experiment_core_bw'));
Bn = {'channel_switch', 'channel_switch+rate_reduce', 'rate_reduce'};
verifyNotEmpty(tc, strfind(src, 'X.BLIND = {''channel_switch'', ''channel_switch+rate_reduce'', ''rate_reduce''};'));
verifyNotEmpty(tc, strfind(src, 'X.W = {''channel_switch'', ''channel_switch+rate_reduce'', ''rate_reduce''};'));
% the rule: CW is a (B_J, JSR_tot) group of its own, weighted as each wideband one
bj = [zeros(1, 10), 4 * ones(1, 30)]; tot = [16 * ones(1, 10), 10 * ones(1, 30)]; cl = 1:40; cw = bj == 0;
o = ones(1, 40);
[~, tab] = core_bw_rules('choose_w', Bn, bj, tot, cl, [0.8 * cw; 0.25 * o; 0.2 * cw + 0.6 * ~cw], o([1 1 1], :), ...
    o([1 1 1], :), 500);
verifyEqual(tc, [tab.per], [0.4 0.25 0.4], 'AbsTol', 1e-12);
pick = @(per, gp, tr) core_bw_rules('choose_w', Bn, bj, tot, cl, per, gp, tr, 500);
verifyEqual(tc, pick([0.4; 0.2; 0.3] * o, o([1 1 1], :), o([1 1 1], :)), 'channel_switch+rate_reduce');
verifyEqual(tc, pick([0.4; 0.3; 0.2] * o, o([1 1 1], :), o([1 1 1], :)), 'rate_reduce');
verifyEqual(tc, pick(0.2 * o([1 1 1], :), [1; 0.25; 0.25] * o, o([1 1 1], :)), 'channel_switch');   % PER tie: goodput
verifyEqual(tc, pick(0.2 * o([1 1 1], :), o([1 1 1], :), [5; 2; 1] * o), 'rate_reduce');            % then recovery time
verifyEqual(tc, pick(0.2 * o([1 1 1], :), o([1 1 1], :), [NaN; 2; NaN] * o), 'channel_switch+rate_reduce');   % never: longest
verifyEqual(tc, pick(0.2 * o([1 1 1], :), o([1 1 1], :), o([1 1 1], :)), 'channel_switch');          % then the order
% the note quotes protocol 6.3's rule exactly
pr = strrep(fileread(fullfile(tc.TestData.root, 'docs', 'core_bw_protocol.md')), sprintf('\r'), '');
nt = strrep(fileread(fullfile(tc.TestData.root, 'docs', 'core_bw_v2_note.txt')), sprintf('\r'), '');
i1 = strfind(pr, '1. the lowest pooled PER after onset;'); i4 = strfind(pr, '4. then the order channel_switch');
verifyNumElements(tc, i1, 1); verifyNumElements(tc, i4, 1);
e = find(pr(i4:end) == newline, 1);
rule = pr(i1:i4 + e - 2);
verifyEqual(tc, numel(strsplit(rule, newline)), 5);
verifyNotEmpty(tc, strfind(nt, [newline rule newline]));
for k = {'P1_INPUTS.sha256', 'data/policy_pools.mat', 'experiment_core_bw:clean_ref', 'blind_core_fixed', ...
        'core_bw_lect_by_link', 'equal weight per (B_J, JSR_tot)', 'CW and the'}
    verifyNotEmpty(tc, strfind(nt, k{1}), k{1});
end
% validation only, every fixed-total cell, frozen with W
v0 = strfind(src, 'function stage_val(X)'); v1 = strfind(src, 'function thr = plr_threshold(');
val = src(v0:v1);
for k = {'fixed = find(~EP.slice & ~EP.occ);', 'rec = Rn.recoverable(ismember(Rn.ep, fixed));', 'ib = fixed(rec);', ...
        'Pb = PP; Pb.core_blind = X.BLIND{w};', ...
        'Rb{w} = run_set(kb, Pb, K, X, EP, ib, q, false, ''sheet'', 1, ob, 53000 + 100*q);', ...
        '[Bf, tab] = core_bw_rules(''choose_w'', X.BLIND, EP.bj(ib), EP.tot(ib), EP.geom(ib), pr, gp, tr, X.B);', ...
        'save(X.val, ''REC'', ''WCH'', ''BCH'', ''G3'', ''meta'', ''X'');', ...
        '''blind_first'', cell2struct({BCH.B}'', {BCH.rule}'', 1)', '''note_sha256'', core_bw_rules(''sha'', X.note)'}
    verifyNotEmpty(tc, strfind(val, k{1}), k{1});
end
verifyEmpty(tc, regexp(val, 'run_set\([^\n]*, 2, ', 'once'));                 % never the test split
verifyNotEmpty(tc, strfind(src, '''experiment_core_bw:blind'''));
verifyNotEmpty(tc, strfind(src, 'Pw.core_blind = J.blind_first.(X.RULES{q});'));
verifyNotEmpty(tc, strfind(src, 'X.note = ''docs/core_bw_v2_note.txt'';'));
% the decision cycle
C = decision_config(); A = policy_actions(); na = find(strcmp(A, 'no_action'));
cls = {'none', 'jamming', 'tone_jamming'};
obs = struct('probs', double(strcmp(cls, 'jamming')), 'unknown', false, 'feat', zeros(1, numel(link_features('names'))));
obs.feat(feature_index('log_ber')) = -1; obs.feat(feature_index('crc_fail')) = 1;
for b = [{''}, Bn]
    PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'core_blind', b{1});
    want = b{1}; if isempty(want), want = 'channel_switch+rate_reduce'; end
    nxt = setdiff(C.ladder_core, {want}, 'stable');
    for kind = {'blind_esc', 'rule_esc'}
        mem = []; cfg = na; ch = {}; esc = [];
        for t = 1:30
            o1 = obs; o1.cfg_link = cfg;
            [a, mem, d] = policy_decide(kind{1}, o1, cfg, mem, PP, [], struct('core', true));
            if a ~= cfg, ch{end+1} = A{a}; esc(end+1) = d.escalated; end %#ok<AGROW>
            cfg = a;
        end
        verifyGreaterThanOrEqual(tc, numel(ch), 2);
        verifyTrue(tc, all(ismember(ch, C.core_actions)));
        if strcmp(kind{1}, 'blind_esc')
            verifyEqual(tc, ch(1:2), {want, nxt{1}}, sprintf('blind, %s', want));
            verifyEqual(tc, double(esc(2)), 1);                    % the ladder's next after it
        else
            verifyEqual(tc, ch(1:2), {'channel_switch', 'channel_switch+rate_reduce'}, sprintf('rule, %s', want));
        end
    end
end
% the rule's answer: unchanged by default and at channel_switch+rate_reduce; another response
% changes only the degraded link without a known cause
d = parent_copy(tc, 'code/decision/rule_core_policy.m', 'd4623ed');
cl3 = {'jamming', 'reactive_jamming', 'spoofing', 'tone_jamming', 'sweeping_jammer', 'noise_burst', 'path_loss', ...
    'antenna_fault', 'airframe_shadowing', 'benign_interference', 'none', 'unknown'};
Bd = struct('drop_db', 3, 'current', 'no_action', 'current_db', 0);
args = {};
for c = cl3
    for deg = [false true]
        for q = [-Inf 10]
            for dr = [false true]
                args{end+1} = {c{1}, deg, q, 5, dr, [], true}; %#ok<AGROW>
                args{end+1} = {c{1}, deg, q, 5, dr, Bd, false}; %#ok<AGROW>
            end
        end
    end
end
addpath(d, '-begin'); clear rule_core_policy
cl0 = onCleanup(@() fixture_off(d, 'rule_core_policy')); %#ok<NASGU>
verifyEqual(tc, which('rule_core_policy'), fullfile(d, 'rule_core_policy.m'));
old = cell(numel(args), 2);
for i = 1:numel(args), [old{i, 1}, old{i, 2}] = rule_core_policy(args{i}{:}); end
fixture_off(d, 'rule_core_policy');
nk = 0;
for i = 1:numel(args)
    [a, r] = rule_core_policy(args{i}{:});
    verifyEqual(tc, {a, r}, old(i, :), sprintf('default %d', i));
    [a, r] = rule_core_policy(args{i}{:}, [], [], 'channel_switch+rate_reduce');
    verifyEqual(tc, {a, r}, old(i, :), sprintf('channel_switch+rate_reduce %d', i));
    unk = strcmp(old{i, 2}, 'link degraded without a known cause: both core actions');
    nk = nk + unk;
    for U = {'channel_switch', 'rate_reduce'}
        a = rule_core_policy(args{i}{:}, [], [], U{1});
        if unk, verifyEqual(tc, a, U{1}); else, verifyEqual(tc, a, old{i, 1}); end
    end
end
verifyGreaterThan(tc, nk, 0);
verifyError(tc, @() rule_core_policy('unknown', true, -Inf, 5, false, [], true, [], [], 'no_action'), ...
    'rule_core_policy:unknown');
verifyError(tc, @() rule_core_policy('unknown', true, -Inf, 5, false, [], true, [], [], 'freq_diversity'), ...
    'rule_core_policy:unknown');
end

function test_band_blind_fixed_row(tc)
% The fixed ladder stays as a secondary row: blind_core without PP.core_blind on the primary set
% of every hop rule, same episodes and seeds; the report prints it after the per-width lines;
% predictions P1 and P5 read it; the readers core_bw_lect_by_link.m copies are the parent
% commit's byte for byte but per_lines, which gives the parent's lines and readings without
% rule_core3 (lect-ebno takes it again before the test stage, docs/core_bw_core3_note.txt 5).
src = fileread(which('experiment_core_bw'));
verifyNotEmpty(tc, strfind(src, 'if si == 1, pols = [pols, {''blind_core_fixed'', ''oracle''}]; end'));
verifyNotEmpty(tc, strfind(src, 'Pp = Pw; if strcmp(pols{pk}, ''blind_core_fixed''), Pp.core_blind = ''''; end'));
verifyNotEmpty(tc, strfind(src, ['R = run_set(kind, Pp, K, X, EP, sets{si, 2}, q, sets{si, 3}, sets{si, 4}, 2, opt, ' ...
    '81000 + 1000*q + 100*si);']));
verifyNotEmpty(tc, strfind(src, 'if strcmp(name, ''blind_core_fixed''), name = ''blind_core''; end'));
i1 = strfind(src, '[blk, KP.by_bj] = bj_lines(');
i2 = strfind(src, '[blk, KP.fixed] = ladder_lines(get_set(RES, q1, ''primary''), EP, recov(q1) & pm, X0, pay);');
verifyNumElements(tc, i2, 1); verifyGreaterThan(tc, i2, i1);
lad = strjoin(fn_text(src, 'ladder_lines'), newline);
verifyNotEmpty(tc, strfind(lad, 'Rf = pol(S, ''blind_core_fixed''); Rb = pol(S, ''blind_core'');'));
verifyNotEmpty(tc, strfind(lad, 'descriptive'));
pl = strjoin(fn_text(src, 'prediction_lines'), newline);
verifyNotEmpty(tc, strfind(pl, 'Rb = pol(S, ''blind_core_fixed'');'));
verifyEmpty(tc, strfind(pl, 'pol(S, ''blind_core'')'));
Q = struct('agent', [], 'agents', {{}}, 'rule_sel', []);
[kind, ~, opt] = policy_setup('blind_core', Q, 1, 1, 1, [], 1);
verifyEqual(tc, kind, 'blind_esc'); verifyTrue(tc, opt.core);
d0 = parent_copy_rev(tc, 'code/decision/experiment_core_bw.m', 'd4623ed'); c0 = onCleanup(@() rmdir(d0, 's')); %#ok<NASGU>
old = fileread(fullfile(d0, 'experiment_core_bw.m'));
for f = {'plr_threshold', 'read_recoverable', 'recoverable_mask', 'get_set', 'pol', 'qstat'}
    verifyNotEmpty(tc, fn_text(src, f{1}), f{1});
    verifyEqual(tc, fn_text(src, f{1}), fn_text(old, f{1}), f{1});
end
f0 = core3_fns(tc, old, 'old', {'per_lines'}); f1 = core3_fns(tc, src, 'new', {'per_lines'});
cl = onCleanup(@() core3_fns_off({f0, f1})); %#ok<NASGU>
[S, EP, X] = core3_report_world({'none', 'blind_core', 'rule_core', 'blind_core_fixed', 'oracle'});
for brief = [false true]
    [L1, K1] = per_lines_new(S, EP, true(1, EP.n), X, 5e4, 'PRIMARY', brief);
    rr = strncmp(L1, '  receiver-robust (U_s, D2c;', 28);    % D121 item 3's side reading (trunk, experiment_core_bw.m), absent at d4623ed
    L1 = L1(~rr); for f = {'cnn', 'cnn_hybrid'}, if isfield(K1, f{1}), for t = fieldnames(K1.(f{1}))', if isfield(K1.(f{1}).(t{1}), 'rr'), K1.(f{1}).(t{1}) = rmfield(K1.(f{1}).(t{1}), 'rr'); end, end, end, end
    [L0, K0] = per_lines_old(S, EP, true(1, EP.n), X, 5e4, 'PRIMARY', brief);
    verifyEqual(tc, L1, L0); verifyTrue(tc, isequaln(K1, K0));
    if ~brief, verifyGreaterThan(tc, numel(L1), 20); end
end
end

function test_band_protocol_pointer(tc)
% The protocol carries the link-limited pointer of 6.5 (lect-ebno eb7ac10) and the rule_core3
% amendment (docs/core_bw_core3_note.txt) before any val stage hashes it, and is the amendment
% commit's file; the test stage refuses a changed deviation note.
pr = strrep(fileread(fullfile(tc.TestData.root, 'docs', 'core_bw_protocol.md')), sprintf('\r'), '');
ptr = strjoin({'- **Link-limited flights (D99, reporting only).** `docs/lect_ebno_protocol.md` section 7 (branch', ...
    '  `lect-ebno`, `core_bw_lect_by_link.m`) gives the primary readings again on the episodes whose', ...
    '  flight''s own restoration threshold is below 1, with recovery time from detection on those as', ...
    '  the headline, once after the test stage. The verdicts above are unchanged. A failed gate of that', ...
    '  reading writes `core_bw_lect_by_link.gatefail.{txt,mat}` and does not spend it (once means after', ...
    '  a PASS); its first attempt is the gated wrapper, the fallback is `lect_ebno_protocol.md` section 6.'}, newline);
i = strfind(pr, ptr);
verifyNumElements(tc, i, 1);
verifyTrue(tc, i > strfind(pr, '**6.5 Readings (test split, read once).**') && ...
    i < strfind(pr, '**6.6 Gates before the test reading.**'));
verifyNotEmpty(tc, strfind(pr, 'verdict per jamming type, as in C2e (`lect_kpis.m`): `rule_core3` on every test episode'));
verifyNotEmpty(tc, strfind(pr, '7c9cccbfe9b7fa000ca462e04812a008584990b3478c60086ea2713a50b41689'));
verifyTrue(tc, isfile(fullfile(tc.TestData.root, 'docs', 'core_bw_core3_note.txt')));
st = system(sprintf('git --no-optional-locks -C "%s" cat-file -e 5d7847fcfc47', tc.TestData.root));
if st == 0
    [~, ref] = system(sprintf('git --no-optional-locks -C "%s" show 5d7847fcfc47:docs/core_bw_protocol.md', tc.TestData.root));
    verifyEqual(tc, pr, strrep(ref, sprintf('\r'), ''));
end
d = tempname; mkdir(d);
X = struct('protocol', fullfile(d, 'proto.md'), 'recov', fullfile(d, 'recoverable.txt'), ...
    'proto_json', fullfile(d, 'protocol.json'), 'marker', fullfile(d, 'marker.txt'), 'test', fullfile(d, 'test.mat'), ...
    'frozen', fullfile(d, 'frozen.json'), 'note', fullfile(d, 'note.txt'), 'smoke', true);
write_text(X.protocol, 'protocol'); write_text(X.recov, 'H1 1 1 x 1'); write_text(X.note, 'note');
J = struct('protocol_sha256', core_bw_rules('sha', X.protocol), 'recoverable_sha256', core_bw_rules('sha', X.recov), ...
    'w', struct('H1', 'channel_switch'), 'blind_first', struct('H1', 'rate_reduce'));
write_text(X.proto_json, jsonencode(J));
verifyError(tc, @() core_bw_rules('guard', X), 'experiment_core_bw:note_changed');   % no note hash frozen
J.note_sha256 = core_bw_rules('sha', X.note);
write_text(X.proto_json, jsonencode(J));
J2 = core_bw_rules('guard', X);
verifyEqual(tc, J2.blind_first.H1, 'rate_reduce');
write_text(X.note, 'note changed');
verifyError(tc, @() core_bw_rules('guard', X), 'experiment_core_bw:note_changed');
rmdir(d, 's');
src = fileread(which('experiment_core_bw'));
verifyNotEmpty(tc, strfind(src, '[X.note '' sha256 '' core_bw_rules(''sha'', X.note)]'));   % the marker records it
end

function test_band_core3_off_identical(tc)
% Without the three-state switch everything is bit for bit as on core-bw-p1 7c5ad4c (before
% rule_core3): pool_cell.m's pools of one simulated flight, the rollouts of link_env.m,
% policy_decide.m and policy_monitor.m (none, blind_core, blind_core_fixed, rule_core and the
% full rule), the monitor's memory and outputs over random cycles, and the report's per-width,
% Liu and detector lines; with probs3 in the pools and the observations every one of them is
% unchanged.
REV = '7c5ad4c';
fns = {'pool_cell', 'link_env', 'policy_monitor', 'policy_decide'};
old = core3_parent(tc, fns, REV);
cl0 = onCleanup(@() core3_off(old, fns)); %#ok<NASGU>
ds = core3_stub();
cl1 = onCleanup(@() core3_off(ds, {'detect_scores'})); %#ok<NASGU>
% pool_cell.m on one flight
p = threat_params(base_params(), 'jamming', 3); p.quiet_build = true;
opt = struct('F_SUB', 6, 'tw', 10, 'delay_bits', 20); geo = {struct('seed', 11, 'speed', 80, 'run', 1)};
nF = numel(link_features('names'));
det = struct('net', [], 'ood', [], 'classes', {{'none', 'jamming'}}, 'mu', zeros(1, nF), 'sd', ones(1, nF), ...
    'fs', p.symbol_rate * p.sps);
addpath(old, '-begin'); clear(fns{:});
verifyEqual(tc, which('pool_cell'), fullfile(old, 'pool_cell.m'));
P0 = pool_cell(p, 'jamming', {'no_action'}, 8, geo, det, opt);
rmpath(old); clear(fns{:});
P1 = pool_cell(p, 'jamming', {'no_action'}, 8, geo, det, opt);
close_system('UAV_GCS_Threat_Link', 0);
verifyGreaterThan(tc, numel(P1{1}.ber), 0);
verifyTrue(tc, isequaln(P1, P0));
verifyFalse(tc, isfield(P1{1}, 'probs3'));
% the decision cycle on the toy world: every policy as before, and unchanged with probs3
Q = struct('agent', [], 'agents', {{}}, 'rule_sel', []);
spec = struct('scn', [2 2 1 2], 's', [1 2 1 1], 'onset', [3 5 2 1], 'follow', [false true false false], ...
    'fdelay', [0 2 0 0], 'unk', [false false false true], 'T', 25, 'r', [1 1 1 1]);
pols = {'none', {}; 'blind_core', {'core_blind', 'rate_reduce'}; 'blind_core', {}; 'rule_core', {'core_wide', 'rate_reduce'}; ...
    'rule_core', {}; 'rule_esc', {}};
R = cell(3, size(pols, 1));
for v = 1:3
    if v == 1, addpath(old, '-begin'); end
    clear(fns{:});
    [PP, K] = toy_world(true);
    if v == 3
        rs = RandStream('mt19937ar', 'Seed', 3);
        for i = find(~cellfun(@isempty, PP.pools(:)))'
            x = rand(rs, numel(PP.pools{i}.ber), 3); PP.pools{i}.probs3 = single(x ./ sum(x, 2));
        end
        verifyTrue(tc, isequaln(link_env('tables', PP), K));
    end
    for k = 1:size(pols, 1)
        [kind, ag, op] = policy_setup(pols{k, 1}, Q, 1, 1, 1, [], K.na);
        Pk = PP; for j = 1:2:numel(pols{k, 2}), Pk.(pols{k, 2}{j}) = pols{k, 2}{j + 1}; end
        R{v, k} = rollout_policy(kind, Pk, K, spec, 1, ag, op, 8);
    end
    if v == 1, rmpath(old); clear(fns{:}); end
end
for k = 1:size(pols, 1)
    verifyTrue(tc, isequaln(R{2, k}, R{1, k}), sprintf('%s as before', pols{k, 1}));
    verifyTrue(tc, isequaln(R{3, k}, R{2, k}), sprintf('%s with probs3', pols{k, 1}));
end
% the monitor over random cycles: memory and outputs as before, and unchanged with probs3
A = policy_actions(); na = find(strcmp(A, 'no_action')); ic = find(ismember(A, decision_config().core_actions));
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
PPm = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0.2, 'alarm_mode', 'class_cusum', ...
    'drop_db', 3, 'confirm_sweep', [2 8], 'unk_mode', 'nonhostile', 'unk_win', 3, 'fuse_N', 3);
NE = 4; T = 30; rs = RandStream('mt19937ar', 'Seed', 11);
obs = cell(1, T); cfg = cell(1, T); c = na * ones(1, NE);
for t = 1:T
    x = rand(rs, NE, numel(cls)); o = struct('probs', x ./ sum(x, 2), 'maha', rand(rs, NE, 1));
    o.unknown = o.maha < 0.2;
    o.feat = randn(rs, NE, nF); o.feat(:, feature_index('log_ber')) = -6 + 5 * (rand(rs, NE, 1) < 0.3);
    o.feat(:, feature_index('crc_fail')) = rand(rs, NE, 1) < 0.3;
    o.feat(:, feature_index('sinr')) = 12 - 10 * (t > 15) + randn(rs, NE, 1);
    o.gant = -10 + randn(rs, NE, 3); if t > 10, o.gant(:, 2) = o.gant(:, 2) - 20; end
    o.cfg_link = c(:);
    if t > 8 && mod(t, 6) == 0, c = ic(randi(rs, numel(ic), 1, NE)); end
    obs{t} = o; cfg{t} = c;
end
M = cell(3, T); mem = cell(1, 3);
for v = 1:3
    if v == 1, addpath(old, '-begin'); end
    clear(fns{:});
    m = policy_monitor('init', NE, numel(A)); prev = na * ones(1, NE);
    for t = 1:T
        o = obs{t}; if v == 3, x = rand(rs, NE, 3); o.probs3 = x ./ sum(x, 2); end
        [m, M{v, t}] = policy_monitor('update', m, o, PPm, prev);
        m = policy_monitor('change', m, cfg{t} ~= prev); prev = cfg{t};
    end
    mem{v} = m;
    if v == 1, rmpath(old); clear(fns{:}); end
end
verifyTrue(tc, isequaln(M(2, :), M(1, :))); verifyTrue(tc, isequaln(mem{2}, mem{1}));
verifyTrue(tc, isequaln(M(3, :), M(2, :))); verifyTrue(tc, isequaln(mem{3}, mem{2}));
mc = cellfun(@(x) x.cls, M(2, :), 'UniformOutput', false); verifyGreaterThan(tc, numel(unique([mc{:}])), 2);
% the report's per-width, Liu and detector lines without rule_core3
d0 = parent_copy_rev(tc, 'code/decision/experiment_core_bw.m', REV); c0 = onCleanup(@() rmdir(d0, 's')); %#ok<NASGU>
src0 = fileread(fullfile(d0, 'experiment_core_bw.m'));
f0 = core3_fns(tc, src0, 'old'); f1 = core3_fns(tc, fileread(which('experiment_core_bw')), 'new');
cl2 = onCleanup(@() core3_fns_off({f0, f1})); %#ok<NASGU>
[S, EP, X] = core3_report_world({'none', 'blind_core', 'rule_core', 'blind_core_fixed', 'oracle'});
verifyTrue(tc, isequaln(nthout(1:2, @bj_lines_new, S, EP, true(1, EP.n), X), nthout(1:2, @bj_lines_old, S, EP, true(1, EP.n), X)));
verifyTrue(tc, isequaln(nthout(1:2, @liu_lines_new, S, EP, true(1, EP.n), X, 5e4), ...
    nthout(1:2, @liu_lines_old, S, EP, true(1, EP.n), X, 5e4)));
MON = core3_mon(EP, false);
verifyTrue(tc, isequaln(nthout(1:2, @monitor_lines_new, MON, EP, struct('ebno', [3 9])), ...
    nthout(1:2, @monitor_lines_old, MON, EP, struct('ebno', [3 9]))));
end

function test_band_core3_probs3(tc)
% The pools stage's three-state scores: pool_cell.m with det.core3 stores probs3 (frames x 3),
% exactly the CPU scores (spec_scores.m 'cpu') of the same images the hybrid reads; every other
% field as without it; the stage loads the model through the registered refusals, puts it in
% the checkpoint key and the pools, and its time per simulation (G2) holds the inference.
ds = core3_stub();
cl1 = onCleanup(@() core3_off(ds, {'detect_scores'})); %#ok<NASGU>
p = threat_params(base_params(), 'jamming', 3); p.quiet_build = true;
opt = struct('F_SUB', 6, 'tw', 10, 'delay_bits', 20); geo = {struct('seed', 11, 'speed', 80, 'run', 1)};
nF = numel(link_features('names'));
det = struct('net', [], 'ood', [], 'classes', {{'none', 'jamming'}}, 'mu', zeros(1, nF), 'sd', ones(1, nF), ...
    'fs', p.symbol_rate * p.sps);
net = core3_net(4);
P1 = pool_cell(p, 'jamming', {'no_action'}, 8, geo, det, opt);
setappdata(0, 'core3_stub_X', []);
det.core3 = struct('net', net);
P2 = pool_cell(p, 'jamming', {'no_action'}, 8, geo, det, opt);
X = getappdata(0, 'core3_stub_X'); setappdata(0, 'core3_stub_X', []);
close_system('UAV_GCS_Threat_Link', 0);
n = numel(P2{1}.ber);
verifyGreaterThan(tc, n, 0);
verifyEqual(tc, size(X, 4), n);
verifyEqual(tc, class(P2{1}.probs3), 'single');
verifyEqual(tc, P2{1}.probs3, single(spec_scores(net, X, 'cpu')));
verifyEqual(tc, sum(double(P2{1}.probs3), 2), ones(n, 1), 'AbsTol', 1e-5);
verifyTrue(tc, isequaln(rmfield(P2{1}, 'probs3'), P1{1}));
s = fileread(which('spec_scores'));                     % the CPU path never asks for a GPU
verifyNotEmpty(tc, regexp(s, 'gpu = false;\r?\nif nargin < 3 \|\| ~strcmp\(device, ''cpu''\)', 'once'));
src = fileread(which('pool_cell'));
verifyNotEmpty(tc, strfind(src, 'p3 = spec_scores(det.core3.net, X, ''cpu'');'));          % the trunk's form: the scores are checked for their size before they join
verifyNotEmpty(tc, strfind(src, 'Q.probs3 = [Q.probs3; single(p3)];'));
src = fileread(which('experiment_core_bw'));
for k = {'Mo = core_bw_rules(''core3_model'', X.core3_model, X.CORE3_SHA, X.CORE3_N);', ...
        'det.core3 = struct(''net'', Mo.net);', 'C3 = {sprintf(''core3 %s N%d'', X.CORE3_SHA, X.CORE3_N)};', ...
        '[{MODEL_TAG, DET_ID, runs, jobs(j), EBNO, geoj(j), X.opt, P{j}}, C3]', ...
        'if X.CORE3, PP.core3_sha256 = X.CORE3_SHA; PP.core3_N = X.CORE3_N; PP.core3_id = C3{1}; end'}
    verifyNumElements(tc, strfind(src, k{1}), 1, k{1});
end
i0 = strfind(src, 'det.core3 = struct(''net'', Mo.net);'); t0 = strfind(src, 'pool_lpt(@(S, j) core_bw_job(''pools'', S, j), S, todo, pl);');
w = strfind(src, 'wall = toc(t0); clear S');
verifyNumElements(tc, t0, 1); verifyTrue(tc, i0 < t0 && w > t0);   % G2's time holds the CNN's inference
verifyEqual(tc, regexp(src, 'X.CORE3_SHA = ''([0-9a-f]{64})''', 'tokens', 'once'), ...
    {'7c9cccbfe9b7fa000ca462e04812a008584990b3478c60086ea2713a50b41689'});
verifyNotEmpty(tc, strfind(src, 'X.CORE3_N = 3;'));
nt = fileread(fullfile(tc.TestData.root, 'docs', 'core_bw_core3_note.txt'));
verifyNotEmpty(tc, strfind(nt, 'SHA-256 7c9cccbfe9b7fa000ca462e04812a008584990b3478c60086ea2713a50b41689'));
verifyNotEmpty(tc, strfind(nt, 'N = 3'));
end

function test_band_core3_window(tc)
% rule_core3's class is the argmax of core_cnn_eval 'logp' with N = 3 over the episode's cycles
% in order, its window values equal, fewer cycles at the start; the window does not restart
% when the configuration changes, only with the episode; the hybrid's output takes no part.
[A, cls, PP] = core3_world();
NE = 5; T = 12; rs = RandStream('mt19937ar', 'Seed', 5);
P = rand(rs, T, NE, 3); P = P ./ sum(P, 3);
na = find(strcmp(A, 'no_action')); cs = find(strcmp(A, 'channel_switch'));
mem = []; L = zeros(T, NE, 3); got = cell(T, NE);
for t = 1:T
    cfg = na * ones(1, NE); if t > 6, cfg(:) = cs; end           % a change reaches the link at cycle 7
    o = core3_obs(cls, NE, 'sweeping_jammer', reshape(P(t, :, :), NE, 3), false);
    o.cfg_link = cfg(:);
    [~, mem, d] = policy_decide('rule_esc', o, cfg, mem, PP, [], struct('core', true, 'core3', true));
    L(t, :, :) = reshape(d.l3, 1, NE, 3); got(t, :) = d.cls;
end
run = kron((1:NE)', ones(T, 1)); pos = repmat((1:T)', NE, 1);
Lr = core_cnn_eval('logp', reshape(P, T * NE, 3), run, pos, PP.core3_N);
verifyEqual(tc, reshape(L, T * NE, 3), Lr, 'AbsTol', 1e-12);
[~, k] = max(Lr, [], 2); s3 = {'none', 'tone_jamming', 'jamming'};
verifyEqual(tc, reshape(got, [], 1), s3(k)');
verifyGreaterThan(tc, numel(unique(got(:))), 1);
verifyEqual(tc, squeeze(L(1, :, :)), log(squeeze(P(1, :, :))), 'AbsTol', 1e-12);      % one cycle at the start
verifyEqual(tc, squeeze(L(2, :, :)), squeeze(mean(log(P(1:2, :, :)), 1)), 'AbsTol', 1e-12);
verifyEqual(tc, squeeze(L(8, :, :)), squeeze(mean(log(P(6:8, :, :)), 1)), 'AbsTol', 1e-12);   % across the change
x = [1e-9 0.5 0.5; 0.2 0.3 0.5];                                  % a new episode starts a new window
o = core3_obs(cls, 2, 'none', x, false); o.cfg_link = cs * ones(2, 1);
[~, ~, d] = policy_decide('rule_esc', o, cs * ones(1, 2), [], PP, [], struct('core', true, 'core3', true));
verifyEqual(tc, d.l3, log(max(x, 1e-6)), 'AbsTol', 1e-12);
src = fileread(which('policy_monitor'));
verifyNotEmpty(tc, strfind(src, 'lp = log(max(double(p3), 1e-6));'));
verifyNotEmpty(tc, strfind(src, 'mem.l3 = cat(3, mem.l3(:, :, 2:end), lp); mem.n3 = min(mem.n3 + 1, N);'));
verifyEmpty(tc, regexp(src, 'mem\.(l3|n3)\([^)]*arr', 'once'));    % never restarted on arrival
end

function test_band_core3_inert(tc)
% In the three-state mode the unknown-threat flag, the lost-branch latch, the fusion model and
% the sweeper's confirmation take no part: an unknown score and a lost branch that turn
% rule_core's class to unknown and start its latch leave rule_core3's class as the CNN reads
% it, its latch memory empty, and its outputs the same with or without a fusion model or a
% sweeper window.
[A, cls] = core3_world();
na = find(strcmp(A, 'no_action')); NE = 2; T = 16;
p3 = [0.9 0.05 0.05; 0.05 0.9 0.05];
mk = @(t) core3_inert_obs(cls, NE, p3, t);
run = @(PP, op) core3_trace(PP, mk, op, T, na * ones(1, NE));
[~, ~, PP] = core3_world('confirm_sweep', [1 8]);
[c0, m0] = run(PP, struct('core', true));
verifyTrue(tc, all(strcmp(c0(:), 'unknown')));
verifyNotEmpty(tc, m0.os);
[c1, m1, D1] = run(PP, struct('core', true, 'core3', true));
verifyEqual(tc, c1, repmat({'none', 'tone_jamming'}, T, 1));
verifyEmpty(tc, m1.os);
verifyFalse(tc, any(m1.sw(:)));
[~, ~, P2] = core3_world('fuse', struct('bogus', 1));
[c2, ~, D2] = run(P2, struct('core', true, 'core3', true));
verifyEqual(tc, c2, c1); verifyTrue(tc, isequaln(D2, D1));
[~, ~, P3] = core3_world();
[c3, ~, D3] = run(P3, struct('core', true, 'core3', true));
verifyEqual(tc, c3, c1); verifyTrue(tc, isequaln(D3, D1));
end

function test_band_core3_mapping(tc)
% rule_core3 shares rule_core's decision layer: clean -> no_action, narrowband ->
% channel_switch, wideband -> W3 (each candidate), the degradation with interference in the
% quiet slot -> channel_switch, without it -> channel_switch+rate_reduce, a drop alarm ->
% rate_reduce; every change sequence equals rule_core's on the hybrid class of the same
% state; no escalation while the class reads clean, and one on a jammer the configuration in
% use does not cure.
A = policy_actions(); na = find(strcmp(A, 'no_action'));
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
I3 = eye(3); s3 = {'none', 'tone_jamming', 'jamming'};
cases = {1, 0, -10, {}, ''; 2, 1, -10, {}, 'channel_switch'; 1, 1, 10, {}, 'channel_switch'; ...
    1, 1, -10, {}, 'channel_switch+rate_reduce'; 3, 1, -10, {}, 'channel_switch'};
for W = {'channel_switch', 'rate_reduce', 'channel_switch+rate_reduce'}
    cases(end+1, :) = {3, 1, -10, {'core_wide', W{1}}, W{1}}; %#ok<AGROW>
end
cases(end+1, :) = {1, 2, -10, {'alarm_mode', 'class_drop', 'drop_db', 3}, 'rate_reduce'};
for i = 1:size(cases, 1)
    [~, ~, PP] = core3_world('q_thr', 5, cases{i, 4}{:});
    mk = @(hyb, t) core3_map_obs(cls, hyb, I3(cases{i, 1}, :), cases{i, 2}, cases{i, 3}, t);
    [c3, e3] = core3_drive(PP, @(t) mk('sweeping_jammer', t), struct('core', true, 'core3', true), 30, na, true);
    P0 = rmfield(PP, 'core3_N');
    [c0, e0] = core3_drive(P0, @(t) rmfield(mk(s3{cases{i, 1}}, t), 'probs3'), struct('core', true), 30, na, true);
    verifyEqual(tc, c3, c0, sprintf('case %d', i)); verifyEqual(tc, e3, e0, sprintf('case %d', i));
    if isempty(cases{i, 5})
        verifyEmpty(tc, c3, sprintf('case %d', i));
    else
        verifyNotEmpty(tc, c3, sprintf('case %d', i));
        if ~isempty(c3), verifyEqual(tc, c3{1}, cases{i, 5}, sprintf('case %d', i)); end
    end
end
% escalation: none while the class reads clean, on a degraded link the rule's answer holds
[~, ~, PP] = core3_world('q_thr', 5);
cb = find(strcmp(A, 'channel_switch+rate_reduce')); cs = find(strcmp(A, 'channel_switch'));
[c, e] = core3_drive(PP, @(t) core3_map_obs(cls, 'sweeping_jammer', I3(1, :), 1, -10, t), ...
    struct('core', true, 'core3', true), 30, cb, false);
verifyEmpty(tc, c); verifyFalse(tc, any(e));
[c, e] = core3_drive(PP, @(t) core3_map_obs(cls, 'sweeping_jammer', I3(2, :), 1, -10, t), ...
    struct('core', true, 'core3', true), 30, cs, false);
verifyNotEmpty(tc, c); verifyTrue(tc, any(e));
verifyTrue(tc, all(ismember(c, decision_config().core_actions)));
end

function test_band_core3_refusals(tc)
% rule_core3 refuses rather than fall back to the hybrid: no probs3, a NaN or a wrong width;
% the three-state option on a blind, DQN or table policy or without the core set; no window N;
% a model file with another SHA-256, window or states; pools without the registered model's
% scores; the stages call the refusals.
[A, cls, PP] = core3_world();
na = find(strcmp(A, 'no_action'));
o = core3_obs(cls, 2, 'none', [0.8 0.1 0.1; 0.1 0.1 0.8], false); o.cfg_link = na * ones(2, 1);
c3 = struct('core', true, 'core3', true); cfg = na * ones(1, 2);
[~, ~, d] = policy_decide('rule_esc', o, cfg, [], PP, [], c3);
verifyEqual(tc, d.cls, {'none', 'jamming'});
verifyError(tc, @() policy_decide('rule_esc', rmfield(o, 'probs3'), cfg, [], PP, [], c3), 'policy_decide:core3_probs3');
b = o; b.probs3(2, 1) = NaN;
verifyError(tc, @() policy_decide('rule_esc', b, cfg, [], PP, [], c3), 'policy_decide:core3_probs3');
b = o; b.probs3 = b.probs3(:, 1:2);
verifyError(tc, @() policy_decide('rule_esc', b, cfg, [], PP, [], c3), 'policy_decide:core3_probs3');
b = o; b.probs3 = b.probs3(1, :);
verifyError(tc, @() policy_decide('rule_esc', b, cfg, [], PP, [], c3), 'policy_decide:core3_probs3');
verifyError(tc, @() policy_decide('blind_esc', o, cfg, [], PP, [], c3), 'policy_decide:core3');
verifyError(tc, @() policy_decide('dqn', o, cfg, [], PP, [], c3), 'policy_decide:core3');
verifyError(tc, @() policy_decide('dqn_esc', o, cfg, [], PP, [], c3), 'policy_decide:core3');
verifyError(tc, @() policy_decide('table_esc', o, cfg, [], PP, [], struct('core', true, 'core3', true, ...
    'table', na * ones(1, numel(cls)), 'table_unknown', na)), 'policy_decide:core3');
verifyError(tc, @() policy_decide('rule_esc', o, cfg, [], PP, [], struct('core3', true)), 'policy_decide:core3');
verifyError(tc, @() policy_decide('rule_esc', o, cfg, [], rmfield(PP, 'core3_N'), [], c3), 'policy_decide:core3_N');
Q = struct('agent', [], 'agents', {{}}, 'rule_sel', []);
[kind, ~, op] = policy_setup('rule_core3', Q, 1, 1, 1, [], na);
verifyEqual(tc, kind, 'rule_esc'); verifyTrue(tc, op.core && op.core3);
% the model file
d = tempname; mkdir(d); cl = onCleanup(@() rmdir(d, 's')); %#ok<NASGU>
f = fullfile(d, 'core_cnn_model.mat');
verifyError(tc, @() core_bw_rules('core3_model', f, 'x', 3), 'experiment_core_bw:core3_model');
net = core3_net(2); N = 3; groups = {'none', 'tone_jamming', 'jamming'}; %#ok<NASGU>
save(f, 'net', 'N', 'groups');
h = core_bw_rules('sha', f);
M = core_bw_rules('core3_model', f, h, 3);
verifyEqual(tc, double(M.N), 3); verifyClass(tc, M.net, 'dlnetwork');
verifyError(tc, @() core_bw_rules('core3_model', f, repmat('0', 1, 64), 3), 'experiment_core_bw:core3_model');
verifyError(tc, @() core_bw_rules('core3_model', f, h, 5), 'experiment_core_bw:core3_N');
groups = {'none', 'jamming', 'tone_jamming'}; save(f, 'net', 'N', 'groups'); %#ok<NASGU>
verifyError(tc, @() core_bw_rules('core3_model', f, core_bw_rules('sha', f), 3), 'experiment_core_bw:core3_states');
% the pools
sha = repmat('a', 1, 64);
Pq = struct('ber', zeros(4, 1), 'probs3', single(repmat([0.2 0.3 0.5], 4, 1)));
PQ = struct('core3_sha256', sha, 'core3_N', 3, 'pools', {{Pq, []; Pq, Pq}}, 'acr_pools', {{{Pq, []}}});
core_bw_rules('core3_pools', PQ, sha, 3);
verifyError(tc, @() core_bw_rules('core3_pools', PQ, repmat('b', 1, 64), 3), 'experiment_core_bw:core3_pools');
verifyError(tc, @() core_bw_rules('core3_pools', PQ, sha, 4), 'experiment_core_bw:core3_pools');
verifyError(tc, @() core_bw_rules('core3_pools', rmfield(PQ, 'core3_sha256'), sha, 3), 'experiment_core_bw:core3_pools');
B = PQ; B.pools{2, 1} = rmfield(Pq, 'probs3');
verifyError(tc, @() core_bw_rules('core3_pools', B, sha, 3), 'experiment_core_bw:core3_pools');
B = PQ; B.acr_pools{1}{1}.probs3(2, 2) = NaN;
verifyError(tc, @() core_bw_rules('core3_pools', B, sha, 3), 'experiment_core_bw:core3_pools');
B = PQ; B.pools{1, 1}.probs3 = B.pools{1, 1}.probs3(1:3, :);
verifyError(tc, @() core_bw_rules('core3_pools', B, sha, 3), 'experiment_core_bw:core3_pools');
src = fileread(which('experiment_core_bw'));
v0 = strfind(src, 'function stage_val(X)'); t0 = strfind(src, 'function stage_test(X)');
iv = strfind(src, 'if X.CORE3, core_bw_rules(''core3_pools'', PP, X.CORE3_SHA, X.CORE3_N); end');
it = strfind(src, 'if X.CORE3, core_bw_rules(''core3_pools'', PP, J.core3_sha256, J.core3_N); end');
verifyNumElements(tc, iv, 1); verifyNumElements(tc, it, 1);
verifyTrue(tc, iv > v0 && iv < t0 && it > t0);
end

function test_band_core3_freeze(tc)
% W3 is chosen on validation by protocol 6.3's rule (core_bw_rules choose_w over X.W) on
% rule_core3's own runs of W's episodes and frame draws, frozen in protocol.json with the model's
% SHA-256, N and the note's hash; the guard refuses a changed or unfrozen note, and the test
% stage, before its marker, refuses a W3, model hash or N other than validation's.
J = struct('w3', struct('H1', 'rate_reduce', 'H3', 'channel_switch'), 'core3_sha256', repmat('c', 1, 64), 'core3_N', 3);
V = struct('WCH3', struct('rule', {'H1', 'H3'}, 'W', {'rate_reduce', 'channel_switch'}, 'table', []));
X = struct('CORE3_SHA', repmat('c', 1, 64), 'CORE3_N', 3);
core_bw_rules('core3_frozen', J, V, X);
V2 = V; V2.WCH3(2).W = 'rate_reduce';
verifyError(tc, @() core_bw_rules('core3_frozen', J, V2, X), 'experiment_core_bw:w3');
verifyError(tc, @() core_bw_rules('core3_frozen', rmfield(J, 'w3'), V, X), 'experiment_core_bw:w3');
verifyError(tc, @() core_bw_rules('core3_frozen', J, struct(), X), 'experiment_core_bw:w3');
X2 = X; X2.CORE3_SHA = repmat('d', 1, 64);
verifyError(tc, @() core_bw_rules('core3_frozen', J, V, X2), 'experiment_core_bw:core3_changed');
X2 = X; X2.CORE3_N = 5;
verifyError(tc, @() core_bw_rules('core3_frozen', J, V, X2), 'experiment_core_bw:core3_changed');
verifyError(tc, @() core_bw_rules('core3_frozen', rmfield(J, 'core3_N'), V, X), 'experiment_core_bw:core3_changed');
% the guard and the note
d = tempname; mkdir(d); cl = onCleanup(@() rmdir(d, 's')); %#ok<NASGU>
G = struct('protocol', fullfile(d, 'proto.md'), 'recov', fullfile(d, 'recoverable.txt'), ...
    'proto_json', fullfile(d, 'protocol.json'), 'marker', fullfile(d, 'marker.txt'), 'test', fullfile(d, 'test.mat'), ...
    'frozen', fullfile(d, 'frozen.json'), 'note', fullfile(d, 'note.txt'), 'note3', fullfile(d, 'note3.txt'), 'smoke', true);
write_text(G.protocol, 'protocol'); write_text(G.recov, 'H1 1 1 x 1'); write_text(G.note, 'note'); write_text(G.note3, 'note3');
P = struct('protocol_sha256', core_bw_rules('sha', G.protocol), 'recoverable_sha256', core_bw_rules('sha', G.recov), ...
    'note_sha256', core_bw_rules('sha', G.note), 'w', struct('H1', 'channel_switch'), 'w3', struct('H1', 'rate_reduce'));
write_text(G.proto_json, jsonencode(P));
verifyError(tc, @() core_bw_rules('guard', G), 'experiment_core_bw:note3_changed');   % no note hash frozen
P.note3_sha256 = core_bw_rules('sha', G.note3); write_text(G.proto_json, jsonencode(P));
Jg = core_bw_rules('guard', G);
verifyEqual(tc, Jg.w3.H1, 'rate_reduce');
write_text(G.note3, 'note3 changed');
verifyError(tc, @() core_bw_rules('guard', G), 'experiment_core_bw:note3_changed');
% the stages
src = fileread(which('experiment_core_bw'));
v0 = strfind(src, 'function stage_val(X)'); v1 = strfind(src, 'function thr = plr_threshold(');
val = src(v0:v1);
for k = {'[kr3, or3] = policy_of(''rule_core3'', na);', 'Pw3 = PP; Pw3.core_wide = X.W{w};', ...
        'Rw3{w} = run_set(kr3, Pw3, K, X, EP, iw, q, false, ''sheet'', 1, or3, 52000 + 100*q);', ...
        'Rw{w} = run_set(kr, Pw, K, X, EP, iw, q, false, ''sheet'', 1, orr, 52000 + 100*q);', ...
        '[W3, tab] = core_bw_rules(''choose_w'', X.W, EP.bj(iw), EP.tot(iw), EP.geom(iw), pr, gp, tr, X.B);', ...
        'if X.CORE3, save(X.val, ''WCH3'', ''-append''); end', 'J.w3 = cell2struct({WCH3.W}'', {WCH3.rule}'', 1);', ...
        'J.core3_sha256 = PP.core3_sha256; J.core3_N = PP.core3_N;', 'J.note3_sha256 = core_bw_rules(''sha'', X.note3);'}
    verifyNumElements(tc, strfind(val, k{1}), 1, k{1});
end
verifyEmpty(tc, regexp(val, 'run_set\([^\n]*, 2, ', 'once'));                 % never the test split
verifyNotEmpty(tc, strfind(src, 'X.note3 = ''docs/core_bw_core3_note.txt'';'));
verifyNotEmpty(tc, strfind(src, 'X.CORE3 = true;'));
g0 = strfind(src, 'J = core_bw_rules(''guard'', X);'); mk = strfind(src, 'marker(X, J.params_id);');
i = strfind(src, 'if X.CORE3, core_bw_rules(''core3_frozen'', J, load(X.val, ''WCH3''), X); end');
verifyNumElements(tc, i, 1); verifyTrue(tc, i > g0 && i < mk);
verifyNotEmpty(tc, strfind(src, 'L3 = {[X.note3 '' sha256 '' core_bw_rules(''sha'', X.note3)]}'));   % the marker records it
end

function test_band_core3_rows(tc)
% rule_core3 runs wherever rule_core runs in the test stage (the primary, pipe30 and follower
% sets of every hop rule, the same episodes and seeds) with W3 as its wideband action, and in the
% detector analysis; the report gives it the primary PER verdicts per jamming type, the
% recovery time, goodput and the CNN contribution against blind_core, rule_core's lines labelled
% hybrid, secondary, rule_core3 - rule_core descriptive, and its lines in the per-width, Liu and
% detector readings; the sensitivities' flip reads rule_core3's verdicts.
src = fileread(which('experiment_core_bw'));
t0 = strfind(src, 'function stage_test(X)'); t1 = strfind(src, 'function MON = monitor_states(');
tst = src(t0:t1);
f = strfind(tst, 'for si = 1:size(sets, 1)'); i3 = strfind(tst, 'if X.CORE3, pols{end+1} = ''rule_core3''; end');
i1 = strfind(tst, 'if si == 1, pols = [pols, {''blind_core_fixed'', ''oracle''}]; end');
verifyNumElements(tc, i3, 1); verifyTrue(tc, f < i3 && i3 < i1);         % every set, before the primary-only rows
verifyNumElements(tc, strfind(tst, 'if strcmp(pols{pk}, ''rule_core3''), Pp.core_wide = J.w3.(X.RULES{q}); end'), 1);
verifyNotEmpty(tc, strfind(tst, 'R = run_set(kind, Pp, K, X, EP, sets{si, 2}, q, sets{si, 3}, sets{si, 4}, 2, opt, 81000 + 1000*q + 100*si);'));
mon = strjoin(fn_text(src, 'monitor_states'), newline);
verifyNotEmpty(tc, strfind(mon, 'policy_decide(''rule_esc'', obs, E.cfg, mem3, PP, [], struct(''core'', true, ''core3'', true));'));
verifyNotEmpty(tc, strfind(mon, 'if X.CORE3, MON.right_core3 = h3''; end'));
verifyNotEmpty(tc, strfind(src, 'ternary(c3, ''rule_core3'', ''rule_core'') '' per jamming type) ---'''));
f1 = core3_fns(tc, src, 'new');
cl = onCleanup(@() core3_fns_off({f1})); %#ok<NASGU>
[S, EP, X] = core3_report_world({'none', 'blind_core', 'rule_core', 'rule_core3', 'blind_core_fixed', 'oracle'});
[L, K] = per_lines_new(S, EP, true(1, EP.n), X, 5e4, 'PRIMARY', false);
P = K.per;
verifyEqual(tc, unique({P([P.primary]).policy}), {'rule_core3'});
verifyEqual(tc, sort({P([P.primary]).type}), {'narrowband', 'wideband'});
verifyEqual(tc, unique({P.policy}, 'stable'), {'rule_core3', 'rule_core', 'blind_core'});
pl = L(startsWith(L, '  PER '));
verifyTrue(tc, all(contains(pl(contains(pl, 'PRIMARY')), 'rule_core3')));
verifyTrue(tc, all(contains(pl(startsWith(pl, '  PER rule_core ')), '(hybrid, secondary)')));
verifyFalse(tc, any(contains(pl(startsWith(pl, '  PER rule_core3')), 'hybrid')));
c = L(startsWith(L, '  CNN contribution'));
verifyNumElements(tc, c, 9);
verifyEqual(tc, nnz(contains(c, ' rule_core3 - blind_core: ')), 3);
verifyEqual(tc, nnz(contains(c, ' rule_core - blind_core: ') & endsWith(c, '(hybrid, secondary)')), 3);
verifyEqual(tc, nnz(contains(c, ' rule_core3 - rule_core: ') & contains(c, 'descriptive, no verdict')), 3);
verifyTrue(tc, all(isfield(K, {'cnn', 'cnn_hybrid', 'cnn_3vs'})));
verifyTrue(tc, all(isfield(K.rec, {'none', 'blind_core', 'rule_core', 'rule_core3'})));
verifyTrue(tc, all(isfield(K.gput, {'none', 'blind_core', 'rule_core', 'rule_core3'})));
r3 = S(strcmp({S.policy}, 'rule_core3')).R; rb = S(strcmp({S.policy}, 'blind_core')).R;
m = EP.narrow;
verifyEqual(tc, K.cnn.narrowband.per(1), mean(r3.per_post(m) - rb.per_post(m)), 'AbsTol', 1e-12);   % KPI 8: rule_core3 - blind_core
verifyTrue(tc, any(contains(L, 'rule_core3 pooled, recoverable episodes only')));
verifyTrue(tc, any(startsWith(L, '  rule_core3 narrowband onset->detection')));
verifyTrue(tc, any(startsWith(L, '  rule_core  wideband   onset->detection') & endsWith(L, '(hybrid, secondary)')));
[~, Ks] = per_lines_new(S, EP, true(1, EP.n), X, 5e4, 'sens', true);           % the flip reads rule_core3's
verifyFalse(tc, core_bw_rules('flip', K.per, Ks.per));
Ks.per(strcmp({Ks.per.policy}, 'rule_core') & strcmp({Ks.per.type}, 'wideband')).verdict = 'other';
verifyFalse(tc, core_bw_rules('flip', K.per, Ks.per));
Ks.per(strcmp({Ks.per.policy}, 'rule_core3') & strcmp({Ks.per.type}, 'wideband')).verdict = 'other';
verifyTrue(tc, core_bw_rules('flip', K.per, Ks.per));
[Lb, Tb] = bj_lines_new(S, EP, true(1, EP.n), X);
verifyTrue(tc, all(contains(Lb(2:end), 'rule_core3') & contains(Lb(2:end), 'rule_core (hybrid, secondary)')));
verifyTrue(tc, all(isfield(Tb, {'rule3', 'cnn3'})));
[Ll, Tl] = liu_lines_new(S, EP, true(1, EP.n), X, 5e4);
verifyEqual(tc, unique({Tl.policy}, 'stable'), {'rule_core3', 'rule_core', 'blind_core'});
verifyTrue(tc, all(endsWith(Ll(startsWith(Ll, '  rule_core ')), '(hybrid, secondary)')));
[Lm, Tm] = monitor_lines_new(core3_mon(EP, true), EP, struct('ebno', [3 9]));
verifyTrue(tc, endsWith(Lm{3}, ' | rule_core3''s three-state class (the CNN''s window in the loop)'));
verifyTrue(tc, isfield(Tm, 'core3'));
verifyEqual(tc, numel(regexp(Lm{4}, '\d+\.\d%', 'match')), 3);
end

function test_band_core3_switch_file(tc)
% rule_core3 cannot be switched after validation: the test stage (before its marker) and the
% report refuse when it is on without W3 in the frozen protocol, or off with it. A pools file
% not made with the registered model is refused before the marker, from its small core3_id
% variable, so a stale pools file never spends the single reading.
J = struct('w', struct('H1', 'channel_switch'), 'w3', struct('H1', 'rate_reduce'));
core_bw_rules('core3_switch', J, true);
core_bw_rules('core3_switch', rmfield(J, 'w3'), false);
verifyError(tc, @() core_bw_rules('core3_switch', J, false), 'experiment_core_bw:core3_switch');
verifyError(tc, @() core_bw_rules('core3_switch', rmfield(J, 'w3'), true), 'experiment_core_bw:core3_switch');
d = tempname; mkdir(d); cl = onCleanup(@() rmdir(d, 's')); %#ok<NASGU>
sha = repmat('e', 1, 64); f = fullfile(d, 'pools.mat');
verifyError(tc, @() core_bw_rules('core3_file', f, sha, 3), 'experiment_core_bw:core3_pools');   % no file
PP = struct('pools', {{struct('ber', zeros(2, 1))}});
pool_checkpoint('commit', f, struct('PP', PP));                     % a stale file: no core3_id
verifyError(tc, @() core_bw_rules('core3_file', f, sha, 3), 'experiment_core_bw:core3_pools');
pool_checkpoint('commit', f, struct('PP', PP, 'core3_id', sprintf('core3 %s N%d', sha, 3)));
core_bw_rules('core3_file', f, sha, 3);
verifyError(tc, @() core_bw_rules('core3_file', f, repmat('f', 1, 64), 3), 'experiment_core_bw:core3_pools');
verifyError(tc, @() core_bw_rules('core3_file', f, sha, 4), 'experiment_core_bw:core3_pools');
L = load(f, 'PP'); verifyTrue(tc, isequal(L.PP, PP));
src = fileread(which('experiment_core_bw'));
verifyNumElements(tc, strfind(src, 'C3 = {sprintf(''core3 %s N%d'', X.CORE3_SHA, X.CORE3_N)};'), 1);   % the id's one format
verifyNotEmpty(tc, strfind(fileread(which('core_bw_rules')), 'id = sprintf(''core3 %s N%d'', sha, N);'));
verifyNumElements(tc, strfind(src, 'SP = struct(''PP'', PP); if X.CORE3, SP.core3_id = C3{1}; end'), 1);
verifyNumElements(tc, strfind(src, 'pool_checkpoint(''commit'', X.pools, SP);'), 1);
g0 = strfind(src, 'J = core_bw_rules(''guard'', X);'); mk = strfind(src, 'marker(X, J.params_id);');
for k = {'core_bw_rules(''core3_switch'', J, X.CORE3);', ...
        'if X.CORE3, core_bw_rules(''core3_file'', X.pools, J.core3_sha256, J.core3_N); end'}
    i = strfind(src, k{1});
    verifyNumElements(tc, i, 1, k{1}); verifyTrue(tc, all(i > g0 & i < mk), k{1});
end
r0 = strfind(src, 'function stage_report(X)'); r1 = strfind(src, 'function REC = read_recoverable(f)');
i = strfind(src, 'core_bw_rules(''core3_switch'', J, c3);');
verifyNumElements(tc, i, 1); verifyTrue(tc, i > r0 && i < r1);
end

%% ---------- rule_core3 test helpers ----------
function [A, cls, PP] = core3_world(varargin)
% Actions, the hybrid's classes and a decision-time PP with the three-state window N = 3;
% name/value pairs set further PP fields.
A = policy_actions();
cls = {'none', 'jamming', 'noise_burst', 'reactive_jamming', 'path_loss', 'spoofing', 'antenna_fault', ...
    'benign_interference', 'sweeping_jammer', 'tone_jamming', 'airframe_shadowing'};
PP = struct('actions', {A}, 'classes', {cls}, 'sps', 4, 'bps', 2, 'maha_thr', 0, 'core3_N', 3);
for k = 1:2:numel(varargin), PP.(varargin{k}) = varargin{k + 1}; end
end

function o = core3_obs(cls, NE, hyb, p3, deg)
% One cycle's observation: the hybrid's one-hot class hyb, the three-state scores p3 (NE x 3),
% a degraded link (BER 0.1, CRC failed) or a healthy one.
o = struct('probs', repmat(double(strcmp(cls, hyb)), NE, 1), 'unknown', false(NE, 1), ...
    'feat', zeros(NE, numel(link_features('names'))));
o.feat(:, feature_index('log_ber')) = -6 + 5 * deg; o.feat(:, feature_index('crc_fail')) = deg;
o.probs3 = p3;
end

function o = core3_inert_obs(cls, NE, p3, t)
% A healthy link whose hybrid reads sweeping_jammer with an unknown score (-Inf) and whose
% second antenna is lost from cycle 6 on.
o = core3_obs(cls, NE, 'sweeping_jammer', p3, false);
o.unknown(:) = true; o.maha = -Inf(NE, 1);
o.gant = repmat([-10 -11 -12], NE, 1) + 0.01 * t; if t >= 6, o.gant(:, 2) = o.gant(:, 2) - 25; end
end

function o = core3_map_obs(cls, hyb, p3, deg, qiot, t)
% One episode's cycle for the mapping test: deg 0 healthy, 1 degraded, 2 healthy with our
% signal 15 dB lower over thermal noise from cycle 11 on; qiot the quiet-slot interference [dB].
o = core3_obs(cls, 1, hyb, p3, deg == 1);
o.feat(feature_index('sinr')) = 20 - 15 * (deg == 2 && t > 10);
o.feat(feature_index('q_iot')) = qiot;
end

function [c, mem, D] = core3_trace(PP, mk, op, T, cfg)
% The monitor class of every cycle (T x NE) of rule_esc on the core set at a held configuration,
% the final memory and the decisions (alarm, confirmation, action) of every cycle.
mem = []; c = cell(T, numel(cfg)); D = cell(T, 1);
for t = 1:T
    o = mk(t); o.cfg_link = cfg(:);
    [a, mem, d] = policy_decide('rule_esc', o, cfg, mem, PP, [], op);
    c(t, :) = d.cls; D{t} = {a, d.confirmed, d.degraded, d.escalated};
end
end

function [ch, esc] = core3_drive(PP, mk, op, T, cfg0, follow)
% The configuration changes and their escalation flags of one episode of rule_esc on the core
% set; follow: the configuration follows each decision, else it is held at cfg0.
A = PP.actions; mem = []; cfg = cfg0; ch = {}; esc = [];
for t = 1:T
    o = mk(t); o.cfg_link = cfg;
    [a, mem, d] = policy_decide('rule_esc', o, cfg, mem, PP, [], op);
    if a ~= cfg, ch{end+1} = A{a}; esc(end+1) = d.escalated; end %#ok<AGROW>
    if follow, cfg = a; end
end
end

function net = core3_net(seed)
% A small three-state network on the detector's 128 x 128 images.
s0 = rng; rng(seed, 'twister'); c = onCleanup(@() rng(s0)); %#ok<NASGU>
net = dlnetwork([imageInputLayer([128 128 1], 'Normalization', 'none'); convolution2dLayer(8, 2, 'Stride', 8); ...
    reluLayer; fullyConnectedLayer(3); softmaxLayer]);
end

function d = core3_stub()
% A detect_scores.m stand-in (no hybrid network): scores from the images' means, every image
% kept in the appdata core3_stub_X.
d = tempname; mkdir(d);
write_text(fullfile(d, 'detect_scores.m'), strjoin({'function [probs, maha] = detect_scores(~, ~, X, ~, ~)', ...
    'mx = reshape(mean(X, [1 2 3]), 1, []);', 'probs = [0.3 + mx; 0.7 + 0 * mx]; probs = probs ./ sum(probs, 1);', ...
    'maha = double(mx);', 'setappdata(0, ''core3_stub_X'', cat(4, getappdata(0, ''core3_stub_X''), X));', 'end'}, newline));
setappdata(0, 'core3_stub_X', []);
addpath(d, '-begin'); clear detect_scores
end

function d = core3_parent(tc, fns, rev)
% The decision files fns as commit rev holds them, in one folder (not on the path).
d = tempname; mkdir(d);
for f = fns
    w = which(f{1}); rel = strrep(w(numel(tc.TestData.root) + 2:end), filesep, '/');
    s = parent_copy_rev(tc, rel, rev);
    movefile(fullfile(s, [f{1} '.m']), fullfile(d, [f{1} '.m'])); rmdir(s, 's');
end
end

function core3_off(d, fns)
% Removes a stand-in folder from the path and the disk.
if contains(path, d), rmpath(d); end
clear(fns{:});
if isfolder(d), rmdir(d, 's'); end
setappdata(0, 'core3_stub_X', []);
end

function d = core3_fns(tc, src, tag, readers)
% The report readers of experiment_core_bw.m's source text src (default per_lines, bj_lines,
% liu_lines, monitor_lines) as function files <reader>_<tag>.m, with the local functions they
% call, in a new folder on the path.
d = tempname; mkdir(d);
sets = {'per_lines', {'pol', 'qstat'}; 'bj_lines', {'pol', 'bj_name'}; 'liu_lines', {'pol', 'qstat', 'ternary'}; ...
    'monitor_lines', {'bj_name', 'ternary'}};
if nargin > 3, sets = sets(ismember(sets(:, 1), readers), :); end
for i = 1:size(sets, 1)
    b = fn_text(src, sets{i, 1});
    assertNotEmpty(tc, b, sets{i, 1});
    b{1} = regexprep(b{1}, ['\<' sets{i, 1} '\('], [sets{i, 1} '_' tag '('], 'once');
    for f = sets{i, 2}, b = [b; {''}; fn_text(src, f{1})]; end %#ok<AGROW>
    write_text(fullfile(d, [sets{i, 1} '_' tag '.m']), strjoin(b, newline));
end
addpath(d, '-begin');
end

function core3_fns_off(D)
% Removes the readers' folders.
for i = 1:numel(D)
    if contains(path, D{i}), rmpath(D{i}); end
    if isfolder(D{i}), rmdir(D{i}, 's'); end
end
clear per_lines_old per_lines_new bj_lines_old bj_lines_new liu_lines_old liu_lines_new monitor_lines_old monitor_lines_new
end

function [S, EP, X] = core3_report_world(pols)
% Readings of the given policies on 48 episodes (16 CW, 16 at 4 MHz of which 8 Liu's occupied
% reading, 16 at 20 MHz; 12 geometries) for the report's readers.
rs = RandStream('mt19937ar', 'Seed', 17);
n = 48;
EP = struct('n', n, 'narrow', [true(1, 16), false(1, 32)], 'geom', repelem(1:12, 4), ...
    'bj', [zeros(1, 16), 4 * ones(1, 16), 20 * ones(1, 16)], 'slice', false(1, n), 'occ', [false(1, 24), true(1, 8), false(1, 16)], ...
    'tot', repmat([10 23], 1, 24), 'inb', repmat([-5 8], 1, 24), 's', repmat([1 1 2 2], 1, 12));
S = struct('policy', {}, 'R', {});
for k = 1:numel(pols)
    lvl = 0.15; if strcmp(pols{k}, 'none'), lvl = 0.6; end
    R = struct('ep', 1:n, 'per_post', lvl * rand(rs, 1, n), 'dlv_post', rand(rs, 1, n), 't_conf', floor(4 * rand(rs, 1, n)), ...
        't_rec_det', floor(8 * rand(rs, 1, n)), 'recoverable', rand(rs, 1, n) > 0.2, 'threat', true(1, n));
    R.t_rec_det(rand(rs, 1, n) < 0.15) = NaN; R.t_conf(rand(rs, 1, n) < 0.1) = NaN;
    S(end+1) = struct('policy', pols{k}, 'R', R); %#ok<AGROW>
end
X = struct('TARGET', 0.3, 'B', 200, 'N_RUN', 5);
end

function MON = core3_mon(EP, c3)
% Monitor-state counts of the report world's episodes (10 frames each), with rule_core3's when c3.
rs = RandStream('mt19937ar', 'Seed', 23);
MON = struct('ep', 1:EP.n, 'right_monitor', randi(rs, 10, 1, EP.n), 'right_frame', randi(rs, 10, 1, EP.n), ...
    'frames', 10 * ones(1, EP.n));
if c3, MON.right_core3 = randi(rs, 10, 1, EP.n); end
end

function d = parent_copy(tc, rel, rev)
% parent_copy_rev with the default rev: this branch's parent, lect-kpi 394d4da.
if nargin < 3, rev = '394d4da'; end
d = parent_copy_rev(tc, rel, rev);
end

function b = fn_text(txt, name)
% The lines of local function name, up to the next function, without trailing empty lines and
% section headers (core_bw_lect_by_link.m's copies are compared so).
L = splitlines(strrep(txt, sprintf('\r'), ''));
s = find(~cellfun(@isempty, regexp(L, ['^function .*\<' name '\('], 'once')), 1);
if isempty(s), b = {}; return; end
e = find(startsWith(L(s + 1:end), 'function '), 1);
if isempty(e), e = numel(L) - s + 1; end
b = L(s:s + e - 1);
while ~isempty(b) && (isempty(strtrim(b{end})) || startsWith(b{end}, '%%')), b(end) = []; end
end

%% ---------- three-state spectrogram CNN (deliverable 2) ----------
function test_core_cnn_frames(tc)
% The three link states are the sub-runs of none, tone_jamming and jamming; a frame whose
% frame-rule or per-cycle label is not its sub-run's class is left out and counted; clean
% frames of another threat's sub-run are no state.
classes = {'none', 'jamming', 'path_loss', 'tone_jamming'};
cr = [1 1 2 2 4 4 3 3 1]';
yf = [1 1 2 1 4 4 1 3 1]';
yc = yf; yc(9) = 2;
S = struct('class_run', cr, 'Y_frame', categorical(yf, 1:4, classes), 'Y', categorical(yc, 1:4, classes));
[m, y, info] = core_cnn_frames(S, classes);
verifyEqual(tc, m', logical([1 1 1 0 1 1 0 0 0]));
verifyEqual(tc, y', [1 1 3 2 2]);
verifyEqual(tc, info.n_sub, [3 2 2]);
verifyEqual(tc, info.n_off, [1 0 1]);
verifyEqual(tc, core_cnn_config().groups, {'none', 'tone_jamming', 'jamming'});
verifyError(tc, @() core_cnn_frames(rmfield(S, 'class_run'), classes), 'core_cnn_frames:field');
verifyError(tc, @() core_cnn_frames(S, classes, {'none', 'spoofing'}), 'core_cnn_frames:class');
verifyError(tc, @() core_cnn_frames(S, classes([2 1 3 4])), 'core_cnn_frames:classes');
end

function test_core_cnn_logp_window(tc)
% The temporal decision: the mean of log(max(p, 1e-6)) over the last N frames of the frame's
% own sub-run in position order, shorter at the sub-run's start, never across sub-runs.
P = [0.5 0.3 0.2; 0.1 0.8 0.1; 0.2 0.2 0.6; 0.7 0.2 0.1; 0.3 0.3 0.4];
run = [1 1 1 2 2]'; pos = [3 1 2 5 4]';
lp = log(P);
[L, rk] = core_cnn_eval('logp', P, run, pos, 2);
verifyEqual(tc, rk', [3 1 2 2 1]);
verifyEqual(tc, L(2, :), lp(2, :), 'AbsTol', 1e-12);
verifyEqual(tc, L(3, :), mean(lp([2 3], :)), 'AbsTol', 1e-12);
verifyEqual(tc, L(1, :), mean(lp([3 1], :)), 'AbsTol', 1e-12);
verifyEqual(tc, L(5, :), lp(5, :), 'AbsTol', 1e-12);
verifyEqual(tc, L(4, :), mean(lp([5 4], :)), 'AbsTol', 1e-12);
L9 = core_cnn_eval('logp', P, run, pos, 9);
verifyEqual(tc, L9(1, :), mean(lp(1:3, :)), 'AbsTol', 1e-12);
P(1, 1) = 0;
L1 = core_cnn_eval('logp', P, run, pos, 1);
verifyEqual(tc, L1(1, 1), log(1e-6), 'AbsTol', 1e-12);
verifyEqual(tc, L1(2:end, :), log(P(2:end, :)), 'AbsTol', 1e-12);
end

function test_core_cnn_metrics(tc)
% Three-state confusion with an 'other' column (another class is an error, never a hit),
% recall, precision over the three states' columns, F1 and macro-F1 as three_state_view.m;
% false alarms: clean frames read as anything else, and the part read as a jamming state.
y  = [1 1 1 1 2 2 2 3 3 3]';
yp = [1 1 2 0 2 2 3 3 3 1]';
M = core_cnn_eval('metrics', y, yp, 3);
verifyEqual(tc, M.cm, [2 1 0 1; 0 2 1 0; 1 0 2 0]);
verifyEqual(tc, M.n, [4 3 3]);
verifyEqual(tc, M.recall, [0.5 2/3 2/3], 'AbsTol', 1e-12);
verifyEqual(tc, M.precision, [2/3 2/3 2/3], 'AbsTol', 1e-12);
f1 = 2 * M.precision .* M.recall ./ (M.precision + M.recall);
verifyEqual(tc, M.f1, f1, 'AbsTol', 1e-12);
verifyEqual(tc, M.macro_f1, mean(f1), 'AbsTol', 1e-12);
verifyEqual(tc, M.fa, 0.5, 'AbsTol', 1e-12);
verifyEqual(tc, M.fa_jam, 0.25, 'AbsTol', 1e-12);
V = three_state_view([2 1 0 1; 0 2 1 0; 1 0 2 0; 0 0 0 5], {'none', 'tone_jamming', 'jamming', 'spoofing'});
verifyEqual(tc, V.cm, M.cm);
verifyEqual(tc, V.macro_f1, M.macro_f1, 'AbsTol', 1e-12);
M2 = core_cnn_eval('metrics', [1 1 2]', [1 3 2]', 3);           % a state without frames is left out of the mean
verifyEqual(tc, M2.macro_f1, mean(M2.f1(1:2)), 'AbsTol', 1e-12);
verifyEqual(tc, M2.f1(3), 0);
verifyTrue(tc, isnan(core_cnn_eval('metrics', [2 3]', [2 3]', 3).fa));
end

function test_core_cnn_choose_window(tc)
% The window N on validation: macro-F1 of the windowed decision on folds of whole sub-runs;
% the shortest N within one standard error of the best. Every third frame leans to a wrong
% state: N = 1 errs there, every window from 3 cycles reads all frames right.
nr = 12; F = 10; P = zeros(nr * F, 3); y = zeros(nr * F, 1); run = y; pos = y;
for r = 1:nr
    s = mod(r - 1, 3) + 1; w = mod(s, 3) + 1; o = 6 - s - w;
    for j = 1:F
        i = (r - 1) * F + j; y(i) = s; run(i) = 100 + r; pos(i) = j;
        if mod(j, 3) == 0, P(i, [s w o]) = [0.3 0.6 0.1]; else, P(i, [s w o]) = [0.5 0.25 0.25]; end
    end
end
[N, T] = core_cnn_eval('choose', P, y, run, pos, [1 3 5 8 12], 5, 61);
verifyEqual(tc, N, 3);
verifyLessThan(tc, T.cv(1), 1);
verifyEqual(tc, T.cv(2:end), ones(1, 4), 'AbsTol', 1e-12);
verifyEqual(tc, size(T.fold), [5 5]);
verifyEqual(tc, T.best, 3);
P = 0.25 * ones(size(P)); P(sub2ind(size(P), (1:numel(y))', y)) = 0.5;   % every frame right: the per-frame decision
verifyEqual(tc, core_cnn_eval('choose', P, y, run, pos, [1 3 5 8 12], 5, 61), 1);
end

function test_core_cnn_boot(tc)
% Bootstrap over whole sub-runs: a perfect reader has a point interval, the paired difference
% of a reader with itself is 0, the intervals hold the point, the Eb/N0 bins are kept, and the
% stream is fixed by its seed.
nr = 12; F = 5;
run = kron((1:nr)', ones(F, 1)); y = mod(run - 1, 3) + 1; eb = 3 * mod(run, 2);
y2 = y; y2(run <= 2) = 0;
B = core_cnn_eval('boot', y, [y, y2, y], run, eb, 3, 200, 7);
verifyEqual(tc, B.macro_f1(1, :), [1 1]);
verifyEqual(tc, B.diff(1, :), [0 0]);
verifyEqual(tc, B.diff(3, :), [0 0]);
verifyLessThan(tc, B.diff(2, 2), 1e-12);
m2 = core_cnn_eval('metrics', y, y2, 3).macro_f1;
verifyLessThanOrEqual(tc, B.macro_f1(2, 1), m2); verifyGreaterThanOrEqual(tc, B.macro_f1(2, 2), m2);
verifyEqual(tc, size(B.recall), [3 3 2]);
verifyEqual(tc, B.ebno, [0 3]);
verifyEqual(tc, size(B.macro_f1_ebno), [3 2 2]);
verifyEqual(tc, B.fa(1, :), [0 0]);
verifyEqual(tc, core_cnn_eval('boot', y, [y, y2], run, eb, 3, 200, 7).macro_f1, B.macro_f1(1:2, :));
B2 = core_cnn_eval('boot', y, [y2, y], run, eb, 3, 200, 7);   % without the first reader: the same resamples
verifyEqual(tc, B2.macro_f1, B.macro_f1(2:3, :)); verifyEqual(tc, B2.recall, B.recall(2:3, :, :));
verifyEqual(tc, B2.fa, B.fa(2:3, :)); verifyEqual(tc, B2.macro_f1_ebno, B.macro_f1_ebno(2:3, :, :));
end

function test_core_cnn_verdict(tc)
% The lecturer's thresholds: met (committed) when the 95% interval clears the threshold, met
% (not committed) when only the point does, not met otherwise.
v = @(p, c, t, d) core_cnn_eval('verdict', p, c, t, d);
verifyEqual(tc, v(0.9, [0.86 0.93], 0.85, '>='), 'met (committed)');
verifyEqual(tc, v(0.87, [0.83 0.9], 0.85, '>='), 'met (not committed)');
verifyEqual(tc, v(0.84, [0.8 0.88], 0.85, '>='), 'not met');
verifyEqual(tc, v(0.03, [0.02 0.045], 0.05, '<='), 'met (committed)');
verifyEqual(tc, v(0.04, [0.02 0.06], 0.05, '<='), 'met (not committed)');
verifyEqual(tc, v(0.06, [0.04 0.08], 0.05, '<='), 'not met');
verifyEqual(tc, v(0.9, [NaN NaN], 0.85, '>='), 'met (not committed)');
verifyEqual(tc, v(NaN, [NaN NaN], 0.85, '>='), 'no frames');
verifyError(tc, @() v(0.9, [0.8 0.9], 0.85, '>'), 'core_cnn_eval:dir');
verifyEqual(tc, core_cnn_config().thr, struct('macro_f1', 0.85, 'recall', 0.85, 'false_alarm', 0.05));
end

function test_core_cnn_delay(tc)
% Detection delay: cycles from a jamming sub-run's first frame to its first frame read as its
% own state (NaN never); clean sub-runs are not counted.
y = [2 2 2 2 3 3 3 3 1 1]'; run = [1 1 1 1 2 2 3 3 4 4]'; pos = [4 3 2 1 1 2 1 2 1 2]';
yp = [2 2 1 0 3 1 2 2 2 2]';                                      % run 1 by position: 0 1 2 2
D = core_cnn_eval('delay', y, yp, run, pos, [2 3]);
verifyEqual(tc, D.n, [1 2]);
verifyEqual(tc, D.median, [2 0]);
verifyEqual(tc, D.p90, [2 0]);
verifyEqual(tc, D.never, [0 0.5]);
verifyEqual(tc, sort(D.state), [2 3 3]);
end

function test_spec_net_trains(tc)
% The image-only network trains on 128 x 128 images, keeps its best validation epoch, weights
% the cross-entropy by the inverse class frequency (mean 1), returns CPU weights and
% probabilities that sum to 1 per image.
assumeTrue(tc, license('test', 'Neural_Network_Toolbox') && ~isempty(ver('nnet')));
rng(3, 'twister');
mk = @(c, n) img_of(c, n);
X = cat(4, mk(1, 16), mk(2, 8), mk(3, 8)); y = [ones(16, 1); 2 * ones(8, 1); 3 * ones(8, 1)];
Xv = cat(4, mk(1, 4), mk(2, 4), mk(3, 4)); yv = kron((1:3)', ones(4, 1));
[net, info] = train_spec_net(X, y, Xv, yv, 3, struct('epochs', 3, 'batch', 8, 'verbose', false));
verifyEqual(tc, info.numEpochs, 3); verifyNumElements(tc, info.valF1, 3);
verifyTrue(tc, info.bestEpoch >= 1 && info.bestEpoch <= 3);
verifyEqual(tc, info.bestValF1, max(info.valF1));
verifyEqual(tc, info.classWeights, 32 ./ (3 * [16 8 8]), 'AbsTol', 1e-6);
verifyFalse(tc, isa(extractdata(net.Learnables.Value{1}), 'gpuArray'));
P = spec_scores(net, Xv);
verifyEqual(tc, size(P), [12 3]);
verifyEqual(tc, sum(P, 2), ones(12, 1), 'AbsTol', 1e-5);
verifyError(tc, @() train_spec_net(X, y + 1, Xv, yv, 3, struct('epochs', 1, 'verbose', false)), 'train_spec_net:labels');
verifyError(tc, @() train_spec_net(X, y(1:end-1), Xv, yv, 3, struct('epochs', 1, 'verbose', false)), 'train_spec_net:size');
end

function X = img_of(c, n)
% Synthetic detector images: thermal noise (clean), one bright frequency row (a tone), the
% whole band raised (a barrage).
X = single(0.28 + 0.03 * randn(128, 128, 1, n));
if c == 2, X(60:62, :, 1, :) = 0.8; end
if c == 3, X = X + 0.3; end
end

function test_core_cnn_stage(tc)
% Stage B3c: in run_stage.m and main.m, not in the chain; its reading checks every input
% before the marker, writes the marker before the fourth test set is loaded, prints no
% outcome before every metric is computed, and never writes the hybrid's frozen files.
verifyNotEmpty(tc, strfind(fileread(which('run_stage')), '''B3c'', ''train_core_cnn'''));
mn = fileread(which('main'));
verifyNotEmpty(tc, strfind(mn, 'RUN.train_core_cnn              = false;'));
verifyNotEmpty(tc, strfind(mn, 'run_own(''train_core_cnn'');'));
verifyNotEmpty(tc, strfind(fileread(which('export_report_numbers')), 'N.core_cnn = take(''results/core_cnn.mat'', ''core'');'));
src = fileread(which('train_core_cnn'));
im = strfind(src, 'cc_marker(CC.marker, pid, CC.model, CC.protocol, IN, nob);'); verifyNumElements(tc, im, 1);
il = strfind(src, 'Sf = load(IN.test, ''splits'');'); verifyNumElements(tc, il, 1);
verifyLessThan(tc, im, il);
for id = {'protocol_changed', 'smoke', 'train_splits', 'kpi1_set', 'hybrid', 'fresh3', 'params', 'no_b3r', 'read', 'started', 'recorded'}
    k = strfind(src, ['''train_core_cnn:' id{1} '''']);
    verifyNotEmpty(tc, k, id{1}); verifyLessThan(tc, k(end), im, id{1});
end
is = strfind(src, 'save(''results/core_cnn.mat'', ''core'');'); verifyNumElements(tc, is, 1);
ip = strfind(src, 'save(''results/core_cnn_predictions.mat'', ''cpred'');'); verifyNumElements(tc, ip, 1);
verifyLessThan(tc, ip, is);
pr = regexp(src(im:is), 'fprintf\(''([^'']*)', 'tokens');          % lines printed between the marker and the results
verifyEqual(tc, cellfun(@(c) c{1}, pr, 'UniformOutput', false), {'B3c: start marker written (%s)\n', ...
    'Loading the fourth test set...\n', 'Running inference on %d frames...\n'});
verifyEmpty(tc, regexp(src, 'save\([^)]*(trained_detector|fusion|ood_thresholds)', 'once'));
verifyEmpty(tc, regexp(src, 'commit_mat\([^)]*(trained_detector|fusion|ood_thresholds)', 'once'));

% The guards, in a folder of their own
d = fullfile(tc.TestData.tmp, 'corecnn'); mkdir(fullfile(d, 'data')); mkdir(fullfile(d, 'results')); mkdir(fullfile(d, 'docs'));
c0 = cd(d); back = onCleanup(@() cd(c0));
CC = core_cnn_config();
write_text(CC.protocol, 'protocol');
x = 1; save('data/splits.mat', 'x');
protocol_sha = 'other'; save(CC.model, 'protocol_sha');
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:protocol_changed');
protocol_sha = sha256_of(CC.protocol); save(CC.model, 'protocol_sha');
verifyEqual(tc, core_stage_error(true).identifier, 'test:none');     % training only: the set is not touched
verifyFalse(tc, isfile(CC.marker));
if ~strcmp(kpi1_set(), 'fresh3')
    verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:kpi1_set');
    return
end
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:hybrid');
save(CC.hybrid_metrics, 'x');
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:hybrid');
save(CC.hybrid_pred, 'x');
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:fresh3');
save(CC.test, 'x');
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:params');
params = struct('a', 1); save('params.mat', 'params');
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:params');
params = struct('a', 2); save(CC.test_params, 'params');
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:params');
params = struct('a', 1); save(CC.test_params, 'params');
pid = params_id(params);
save('results/core_cnn.mat', 'x');
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:read');
delete('results/core_cnn.mat');
write_text(CC.marker, 'x');
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:started');
delete(CC.marker);
write_text('docs/core_cnn_read_p1.txt', sprintf('time x\nparams_id %s\n', pid));
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:recorded');
verifyFalse(tc, isfile(CC.marker));
movefile('docs/core_cnn_read_p1.txt', 'docs/core_cnn_read_p1_aborted_20261022_1200.txt');   % an aborted reading does not count
ex = core_stage_error(false);                                    % passes every guard; the dummy set does not load
verifyNotEqual(tc, ex.identifier, 'test:none');
verifyTrue(tc, isfile(CC.marker));
mk = fileread(CC.marker);
verifyNotEmpty(tc, strfind(mk, ['params_id ' pid]));
verifyNotEmpty(tc, strfind(mk, [CC.model ' sha256 ' sha256_of(CC.model)]));
verifyNotEmpty(tc, strfind(mk, [CC.protocol ' sha256 ' protocol_sha]));
verifyNotEmpty(tc, strfind(mk, ['hybrid_reading ' CC.hybrid_pred]));
verifyNotEmpty(tc, regexp(mk, ['input test ' regexptranslate('escape', CC.test) ' bytes \d+ modified '], 'once'));
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:started');
% A model older than the splits is not retrained once a reading started
f = java.io.File(fullfile(d, CC.model)); f.setLastModified(java.lang.System.currentTimeMillis() - 3600e3);
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:read');
% Nor once an aborted reading of this link model is recorded, nor over a smoke model
delete(CC.marker);
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:read');
smoke = true; save(CC.model, 'protocol_sha', 'smoke');          % newer than the splits, marked smoke
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:read');
verifyEqual(tc, core_stage_error(false, true).identifier, 'test:none');   % a smoke run never reads
verifyFalse(tc, isfile(CC.marker));
end

function ex = core_stage_error(CORE_CNN_TRAIN_ONLY, SMOKE, CORE_CNN_IN) %#ok<INUSD>
% The error train_core_cnn stops with (test:none when it runs through); SMOKE as run_stage
% smoke sets it; CORE_CNN_IN the inputs named elsewhere.
if ~CORE_CNN_TRAIN_ONLY, clear CORE_CNN_TRAIN_ONLY; end
if nargin < 2 || ~SMOKE, clear SMOKE; end
if nargin < 3, clear CORE_CNN_IN; end
ex = MException('test:none', 'no error');
try
    evalc('run(''train_core_cnn'')');
catch ex
end
end

function test_core_cnn_reading(tc)
% Stage B3c end to end on synthetic splits, in a folder of its own: a smoke run trains and marks
% a reduced model and never reads; with the mark taken off, the single reading writes every
% output, its decisions, the hybrid's class on the same frames and the metrics agree with the
% saved predictions, a frame of another label is left out, and neither a second reading nor
% a retraining runs.
assumeTrue(tc, license('test', 'Neural_Network_Toolbox') && ~isempty(ver('nnet')));
assumeTrue(tc, strcmp(kpi1_set(), 'fresh3'));
d = fullfile(tc.TestData.tmp, 'corecnn_read');
for s = {'data', 'results', 'docs'}, mkdir(fullfile(d, s{1})); end
c0 = cd(d); back = onCleanup(@() cd(c0));
CC = core_cnn_config();
write_text(CC.protocol, 'protocol');
classes = {'none', 'jamming', 'path_loss', 'tone_jamming'};
rng(4, 'twister');
splits = struct('classes', {classes'}, 'train', core_synth(classes, [6 6 6], 4, 0), ...
    'val', core_synth(classes, [3 3 3], 4, 1000)); %#ok<NASGU>
save('data/splits.mat', 'splits');
ex = core_stage_error(false, true);
verifyEqual(tc, ex.identifier, 'test:none', ex.message);
verifyTrue(tc, isfile(CC.model) && isfile('results/core_cnn_validation.txt') && isfile('results/core_cnn_training.png'));
verifyFalse(tc, isfile(CC.marker));
Mo = load(CC.model);
verifyTrue(tc, Mo.smoke); verifyEqual(tc, Mo.schedules, 2); verifyTrue(tc, ismember(Mo.N, CC.NS));
verifyEqual(tc, Mo.protocol_sha, sha256_of(CC.protocol));
verifyEqual(tc, Mo.val.n_frames, [12 12 12]);
smoke = false; save(CC.model, 'smoke', '-append');

te = core_synth(classes, [4 4 4], 5, 5000);
i = find(te.class_run == 4, 1); te.Y_frame(i) = 'none';          % one narrowband frame of another label
splits = struct('classes', {classes'}, 'test', te); %#ok<NASGU>
save(CC.test, 'splits');
params = struct('a', 1); save('params.mat', 'params'); save(CC.test_params, 'params');
yp = te.Y; yp(te.run == 5001) = 'path_loss';                      % the hybrid reads the first clean sub-run as path loss
pred = struct('y_true', te.Y, 'y_pred', yp, 'run', te.run, 'pos', te.pos, 'rank', te.pos); %#ok<NASGU>
save(CC.hybrid_pred, 'pred');
metrics = struct('conf_mat', confusionmat(te.Y, yp), 'classes', {classes}, 'fusion_cycles', 2); %#ok<NASGU>
save(CC.hybrid_metrics, 'metrics');

ex = core_stage_error(false);
verifyEqual(tc, ex.identifier, 'test:none', ex.message);
for f = {CC.marker, 'results/core_cnn_predictions.mat', 'results/core_cnn.mat', 'results/core_cnn.txt', ...
        'results/core_cnn_confusion.png', 'results/core_cnn_confusion_frame.png', 'results/core_cnn_ebno.png', ...
        'results/core_cnn_jsr.png'}
    verifyTrue(tc, isfile(f{1}), f{1});
end
P = load('results/core_cnn_predictions.mat').cpred; C = load('results/core_cnn.mat').core;
verifyEqual(tc, accumarray(P.state, 1, [3 1])', [20 19 20]);
verifyEqual(tc, C.left_out, [0 1 0]); verifyEqual(tc, C.n_runs, [4 4 4]);
[~, yF] = max(P.probs, [], 2); verifyEqual(tc, P.core_frame, yF);
[~, yW] = max(core_cnn_eval('logp', P.probs, P.run, P.pos, Mo.N), [], 2); verifyEqual(tc, P.core_window, yW);
yH = P.state; yH(P.run == 5001) = 0; verifyEqual(tc, P.hybrid, yH);
YP = [P.hybrid, P.core_window, P.core_frame];
for r = 1:3
    verifyEqual(tc, C.metrics{r}.cm, core_cnn_eval('metrics', P.state, YP(:, r), 3).cm);
end
verifyEqual(tc, C.metrics{1}.fa, 0.25, 'AbsTol', 1e-12); verifyEqual(tc, C.metrics{1}.fa_jam, 0);
verifyEqual(tc, C.metrics{1}.recall, [0.75 1 1], 'AbsTol', 1e-12);
verifyEqual(tc, C.verdicts{1, 4}, 'not met');
verifyEqual(tc, C.boot.diff(1, :), [0 0]);
verifyEqual(tc, C.N, Mo.N); verifyEqual(tc, C.hybrid_N, 2); verifyEqual(tc, C.hybrid_label_off, 0);
verifyEqual(tc, C.ebno, [0 3]); verifyEqual(tc, C.levels{2}, [0 10]);
txt = fileread('results/core_cnn.txt');
verifyNotEmpty(tc, strfind(txt, 'macro-F1, three states (>= 85%)'));
verifyNotEmpty(tc, strfind(txt, 'Paired difference of macro-F1'));
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:read');
f = java.io.File(fullfile(d, CC.model)); f.setLastModified(java.lang.System.currentTimeMillis() - 3600e3);
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:read');   % never retrained over the reading
end

function test_core_cnn_no_b3r(tc)
% Stage B3c without the hybrid's reading: the fourth test set is read only under a committed
% docs/core_cnn_no_b3r.txt with every line, once, and this link model's params_id; an
% untracked, changed or incomplete declaration, one of another link model, or a part of B3r's
% reading beside it stops the stage before the marker. With B3r's reading the declaration is
% not needed; the marker names the hybrid's reading or the declaration's commit.
assumeTrue(tc, strcmp(kpi1_set(), 'fresh3'));
[st, ~] = system('git --version'); assumeEqual(tc, st, 0, 'git is not on the path');
d = fullfile(tc.TestData.tmp, 'corecnn_nob3r');
for s = {'data', 'results', 'docs'}, mkdir(fullfile(d, s{1})); end
c0 = cd(d); back = onCleanup(@() cd(c0));
g = sprintf('git -C "%s" -c user.name=t -c user.email=t@t -c core.autocrlf=false ', d);
verifyEqual(tc, system([g 'init -q']), 0);
verifyEqual(tc, system([g 'config core.autocrlf false']), 0);
CC = core_cnn_config();
write_text(CC.protocol, 'protocol');
x = 1; save('data/splits.mat', 'x');
protocol_sha = sha256_of(CC.protocol); save(CC.model, 'protocol_sha');
save(CC.test, 'x');
params = struct('a', 1); save('params.mat', 'params'); save(CC.test_params, 'params');
pid = params_id(params);
dec = @(p) sprintf('no B3r before B3c\nprofile p1\ndate 2026-10-23\nreason profile 1 is not stopped\nparams_id %s\n', p);
commit = @() system([g 'add -f docs/core_cnn_no_b3r.txt && ' g 'commit -q -m dec']);
not_read = @(ex) ~any(strcmp(ex.identifier, {'test:none', 'train_core_cnn:hybrid', 'train_core_cnn:no_b3r'}));

verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:hybrid');          % neither
write_text(CC.no_b3r, dec(pid));
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:hybrid');          % untracked
verifyEqual(tc, commit(), 0);
ex = core_stage_error(false);                                                           % declared: past every guard
verifyTrue(tc, not_read(ex), ex.identifier);
verifyTrue(tc, isfile(CC.marker));
[~, h] = system([g 'log -1 --format=%H -- docs/core_cnn_no_b3r.txt']);
mk = fileread(CC.marker);
verifyNotEmpty(tc, strfind(mk, sprintf('hybrid_reading none: %s commit %s sha256 %s date 2026-10-23', CC.no_b3r, ...
    strtrim(h), sha256_of(CC.no_b3r))));
verifyNotEmpty(tc, strfind(mk, ['input hybrid_pred ' CC.hybrid_pred ' none']));
delete(CC.marker);
write_text(CC.no_b3r, [dec(pid) 'x']);
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:hybrid');          % local change
write_text(CC.no_b3r, strrep(dec(pid), 'reason profile 1 is not stopped', 'reason '));
verifyEqual(tc, commit(), 0);
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:hybrid');          % no reason
write_text(CC.no_b3r, [dec(pid) 'date 2026-10-24' newline]);
verifyEqual(tc, commit(), 0);
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:hybrid');          % two dates
write_text(CC.no_b3r, dec(repmat('0', 1, 32)));
verifyEqual(tc, commit(), 0);
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:no_b3r');          % another link model
verifyFalse(tc, isfile(CC.marker));
write_text(CC.no_b3r, dec(pid));
verifyEqual(tc, commit(), 0);
save(CC.hybrid_metrics, 'x');
verifyEqual(tc, core_stage_error(false).identifier, 'train_core_cnn:hybrid');          % a part of B3r's reading
verifyFalse(tc, isfile(CC.marker));
save(CC.hybrid_pred, 'x');
ex = core_stage_error(false);                                                           % B3r's reading: the hybrid is read
verifyTrue(tc, not_read(ex), ex.identifier);
verifyNotEmpty(tc, strfind(fileread(CC.marker), ['hybrid_reading ' CC.hybrid_pred newline]));
delete(CC.marker); delete(CC.no_b3r); verifyEqual(tc, system([g 'commit -q -a -m rm']), 0);
ex = core_stage_error(false);                                                           % B3r alone, no declaration
verifyTrue(tc, not_read(ex), ex.identifier);
verifyTrue(tc, isfile(CC.marker));
end

function test_core_cnn_inputs(tc)
% B3c's inputs: the working folder's own by default; CORE_CNN_IN names them elsewhere (relative
% to the working folder, canonical), and the stage stops when the working folder lies in the
% tree of such an input: its git checkout, else the folder above data/ or results/. The source
% trees are listed once each; a copy inside the working folder adds none.
CC = core_cnn_config();
[IN, T] = core_cnn_inputs(CC);
verifyEmpty(tc, T);
for f = {'splits', 'params', 'test', 'test_params', 'hybrid_pred', 'hybrid_metrics'}
    verifyEqual(tc, IN.(f{1}), CC.(f{1}), f{1});
end
b = fullfile(tc.TestData.tmp, 'corecnn_in');
src = fullfile(b, 'p1'); mkdir(fullfile(src, '.git')); mkdir(fullfile(src, 'data'));
x = 1; save(fullfile(src, 'data', 'splits.mat'), 'x');
out = fullfile(b, 'iso'); mkdir(out);
cn = @(p) char(java.io.File(p).getCanonicalPath());
IN = core_cnn_inputs(CC, struct('splits', fullfile(src, 'data', 'splits.mat')), out);
verifyEqual(tc, IN.splits, cn(fullfile(src, 'data', 'splits.mat')));
verifyEqual(tc, IN.test, CC.test);
IN = core_cnn_inputs(CC, struct('params', string(fullfile('..', 'p1', 'params.mat'))), out);   % relative to the working folder
verifyEqual(tc, IN.params, cn(fullfile(src, 'params.mat')));
in = struct('splits', fullfile(src, 'data', 'splits.mat'));
iso = fullfile(src, 'results', 'b3c'); mkdir(iso);
verifyError(tc, @() core_cnn_inputs(CC, in, iso), 'train_core_cnn:isolation');          % inside the source checkout
verifyError(tc, @() core_cnn_inputs(CC, in, src), 'train_core_cnn:isolation');
if ispc, verifyError(tc, @() core_cnn_inputs(CC, in, upper(iso)), 'train_core_cnn:isolation'); end
s2 = fullfile(b, 'p3'); mkdir(fullfile(s2, 'data')); mkdir(fullfile(s2, 'w'));            % no git: the folder above data/
verifyError(tc, @() core_cnn_inputs(CC, struct('test', fullfile(s2, 'data', 'splits_fresh3.mat')), fullfile(s2, 'w')), ...
    'train_core_cnn:isolation');
IN = core_cnn_inputs(CC, struct('test', fullfile(s2, 'data', 'splits_fresh3.mat')), out);
verifyEqual(tc, IN.test, cn(fullfile(s2, 'data', 'splits_fresh3.mat')));
[~, T] = core_cnn_inputs(CC, struct('splits', fullfile(src, 'data', 'splits.mat'), 'params', fullfile(src, 'params.mat'), ...
    'test', fullfile(s2, 'data', 'splits_fresh3.mat')), out);
verifyEqual(tc, T, {cn(src), cn(s2)});
mkdir(fullfile(out, 'in'));                                                              % a copy inside the working folder
[IN, T] = core_cnn_inputs(CC, struct('splits', fullfile(out, 'in', 'splits.mat')), out);
verifyEqual(tc, IN.splits, cn(fullfile(out, 'in', 'splits.mat')));
verifyEmpty(tc, T);
verifyError(tc, @() core_cnn_inputs(CC, struct('split', 'a.mat'), out), 'train_core_cnn:inputs');
verifyError(tc, @() core_cnn_inputs(CC, struct('splits', 1), out), 'train_core_cnn:inputs');
verifyError(tc, @() core_cnn_inputs(CC, {'a.mat'}, out), 'train_core_cnn:inputs');
end

function test_core_cnn_isolated_reading(tc)
% Stage B3c in a checkout of its own on another tree's inputs, without B3r: it trains and reads
% from the source files given in CORE_CNN_IN and leaves them untouched; every output lands in
% the working folder; the hybrid's slot stays empty (no metrics, NaN intervals, no paired
% difference, no comparison line), the core CNN's figures agree with the saved predictions,
% and the KPI line says that no hybrid reading came first.
assumeTrue(tc, license('test', 'Neural_Network_Toolbox') && ~isempty(ver('nnet')));
assumeTrue(tc, strcmp(kpi1_set(), 'fresh3'));
[st, ~] = system('git --version'); assumeEqual(tc, st, 0, 'git is not on the path');
b = fullfile(tc.TestData.tmp, 'corecnn_iso');
src = fullfile(b, 'p1'); set4 = fullfile(b, 'set4'); w = fullfile(b, 'b3c');
mkdir(fullfile(src, 'data')); mkdir(fullfile(set4, 'data')); mkdir(fullfile(w, 'docs'));
CC = core_cnn_config();
classes = {'none', 'jamming', 'path_loss', 'tone_jamming'};
rng(4, 'twister');
splits = struct('classes', {classes'}, 'train', core_synth(classes, [6 6 6], 4, 0), ...
    'val', core_synth(classes, [3 3 3], 4, 1000)); %#ok<NASGU>
save(fullfile(src, 'data', 'splits.mat'), 'splits');
params = struct('a', 1); save(fullfile(src, 'params.mat'), 'params'); save(fullfile(set4, 'params.mat'), 'params');
splits = struct('classes', {classes'}, 'test', core_synth(classes, [4 4 4], 5, 5000)); %#ok<NASGU>
save(fullfile(set4, 'data', 'splits_fresh3.mat'), 'splits');
in = struct('splits', fullfile(src, 'data', 'splits.mat'), 'params', fullfile(src, 'params.mat'), ...
    'test', fullfile(set4, 'data', 'splits_fresh3.mat'), 'test_params', fullfile(set4, 'params.mat'), ...
    'hybrid_pred', fullfile(src, 'results', 'detector_predictions_fresh3.mat'), ...
    'hybrid_metrics', fullfile(src, 'results', 'eval_detector_metrics_fresh3.mat'));
listing = @() cellfun(@(f) sprintf('%s|%d|%.10f', f, dir(f).bytes, dir(f).datenum), ...
    {in.splits, in.params, in.test, in.test_params}, 'UniformOutput', false);
before = listing();
c0 = cd(w); back = onCleanup(@() cd(c0));
g = sprintf('git -C "%s" -c user.name=t -c user.email=t@t -c core.autocrlf=false ', w);
verifyEqual(tc, system([g 'init -q']), 0);
verifyEqual(tc, system([g 'config core.autocrlf false']), 0);
write_text(CC.protocol, 'protocol');
write_text(CC.no_b3r, sprintf('no B3r before B3c\ndate 2026-10-23\nreason profile 1 is not stopped\nparams_id %s\n', ...
    params_id(params)));
verifyEqual(tc, system([g 'add -f docs && ' g 'commit -q -m dec']), 0);

verifyError(tc, @() core_cnn_inputs(CC, in, fullfile(src, 'data')), 'train_core_cnn:isolation');
ex = core_stage_error(false, true, in);                                  % smoke: trains on the source's splits
verifyEqual(tc, ex.identifier, 'test:none', ex.message);
verifyTrue(tc, isfile(CC.model) && isfile('results/core_cnn_validation.txt'));
verifyNotEmpty(tc, strfind(fileread('results/core_cnn_validation.txt'), ['validation split of ' core_cnn_inputs(CC, in, w).splits]));
smoke = false; save(CC.model, 'smoke', '-append');
verifyEqual(tc, load(CC.model, 'train_splits').train_splits, core_cnn_inputs(CC, in, w).splits);
% B3r's reading in a source tree, not named in CORE_CNN_IN: no reading without B3r
in2 = rmfield(in, {'hybrid_pred', 'hybrid_metrics'});
mkdir(fullfile(src, 'results')); x = 1; save(fullfile(src, 'results', 'eval_detector_metrics_fresh3.mat'), 'x');
verifyEqual(tc, core_stage_error(false, false, in2).identifier, 'train_core_cnn:hybrid');
verifyFalse(tc, isfile(CC.marker));
delete(fullfile(src, 'results', 'eval_detector_metrics_fresh3.mat')); rmdir(fullfile(src, 'results'));
% Another training split than the model's: not read
oth = fullfile(b, 'other', 'data'); mkdir(oth); copyfile(in.splits, oth);
f = java.io.File(fullfile(oth, 'splits.mat')); f.setLastModified(java.lang.System.currentTimeMillis() - 3600e3);
verifyEqual(tc, core_stage_error(false, false, setfield(in, 'splits', fullfile(oth, 'splits.mat'))).identifier, ...
    'train_core_cnn:train_splits'); %#ok<SFLD>
verifyFalse(tc, isfile(CC.marker));
ex = core_stage_error(false, false, in);
verifyEqual(tc, ex.identifier, 'test:none', ex.message);
for f = {CC.marker, 'results/core_cnn_predictions.mat', 'results/core_cnn.mat', 'results/core_cnn.txt', ...
        'results/core_cnn_confusion.png', 'results/core_cnn_confusion_frame.png', 'results/core_cnn_ebno.png', ...
        'results/core_cnn_jsr.png'}
    verifyTrue(tc, isfile(fullfile(w, f{1})), f{1});
end
verifyEqual(tc, listing(), before);                                        % the source files are untouched
verifyEqual(tc, core_files(src), {'params.mat', 'splits.mat'});        % nothing written there
verifyEqual(tc, core_files(set4), {'params.mat', 'splits_fresh3.mat'});
P = load('results/core_cnn_predictions.mat').cpred; C = load('results/core_cnn.mat').core;
verifyFalse(tc, C.hybrid); verifyEmpty(tc, C.metrics{1}); verifyEmpty(tc, C.hybrid_view_all);
verifyTrue(tc, all(isnan(C.boot.macro_f1(1, :)))); verifyTrue(tc, all(isnan(C.boot.diff(:))));
verifyFalse(tc, any(isnan(C.boot.macro_f1(2, :))));
verifyEqual(tc, C.verdicts(1, :), repmat({'no hybrid reading'}, 1, 4));
verifyTrue(tc, all(isnan(P.hybrid)));
verifyEqual(tc, C.metrics{2}.cm, core_cnn_eval('metrics', P.state, P.core_window, 3).cm);
verifyEqual(tc, C.metrics{3}.cm, core_cnn_eval('metrics', P.state, P.core_frame, 3).cm);
IN = core_cnn_inputs(CC, in, w);
verifyEqual(tc, C.test_set, IN.test); verifyEqual(tc, C.inputs, IN);
verifyEqual(tc, C.no_b3r.date, '2026-10-23');
txt = fileread('results/core_cnn.txt');
verifyNotEmpty(tc, strfind(txt, 'Hybrid: no reading of this set before this one (docs/core_cnn_no_b3r.txt, 2026-10-23: profile 1 is not stopped)'));
verifyEmpty(tc, strfind(txt, 'Paired difference'));
verifyEmpty(tc, strfind(txt, 'hybrid (monitor class)'));
mk = fileread(CC.marker);
verifyNotEmpty(tc, strfind(mk, ['input splits ' IN.splits ' bytes ']));
verifyNotEmpty(tc, strfind(mk, 'hybrid_reading none: docs/core_cnn_no_b3r.txt commit '));
verifyEqual(tc, core_stage_error(false, false, in).identifier, 'train_core_cnn:read');
end

function n = core_files(d)
% The names of the files under a folder, sorted.
f = dir(fullfile(d, '**', '*'));
n = sort({f(~[f.isdir]).name});
end

function S = core_synth(classes, nr, F, run0)
% A synthetic split: nr(s) sub-runs of F frames of each state (img_of images; clean none,
% narrowband tone_jamming, wideband jamming), every sub-run with its positions shuffled,
% Eb/N0 0 or 3 dB, JSR 0 or 10 dB, and one path-loss sub-run.
cls = [1 4 2];
X = zeros(128, 128, 1, 0, 'single'); c = []; run = []; pos = []; eb = []; lv = [];
k = run0;
for s = 1:3
    for r = 1:nr(s)
        k = k + 1;
        if s == 1, l = NaN; else, l = 10 * (r > nr(s) / 2); end
        X = cat(4, X, img_of(s, F)); c = [c; cls(s) * ones(F, 1)]; run = [run; k * ones(F, 1)]; %#ok<AGROW>
        pos = [pos; randperm(F)']; eb = [eb; 3 * mod(r, 2) * ones(F, 1)]; lv = [lv; l * ones(F, 1)]; %#ok<AGROW>
    end
end
X = cat(4, X, img_of(1, F)); c = [c; 3 * ones(F, 1)]; run = [run; (k + 1) * ones(F, 1)];
pos = [pos; (1:F)']; eb = [eb; zeros(F, 1)]; lv = [lv; 10 * ones(F, 1)];
S = struct('X', X, 'Y', categorical(c, 1:4, classes), 'Y_frame', categorical(c, 1:4, classes), 'class_run', c, ...
    'run', run, 'pos', pos, 'level', lv, 'ebno', eb);
end

%% ---------- run-level resume and P1R's prerequisites (docs/p1r_protocol.md) ----------
function test_run_cache_restart(tc)
% A stage started again after a stop reads the runs it finished and computes only the rest,
% with the results of an uninterrupted stage; another key (a setting, a seed) computes again;
% a cut-off write (temporary file), an unreadable file or another key's file never counts as
% finished; off ('' folder) nothing is kept.
d = tempname; mkdir(d); cl = onCleanup(@() rmdir(d, 's')); %#ok<NASGU>
dirn = fullfile(d, 'C2'); n = 5;
keys = arrayfun(@(i) run_cache('key', {'train_one', 'class_drop 4/5', 80, 0.5, i, 42 + i}), 1:n, 'UniformOutput', false);
verifyEqual(tc, numel(unique(keys)), n);
verifyMatches(tc, keys{1}, '^[0-9a-f]{16}$');
verifyEqual(tc, run_cache('key', {'train_one', 'class_drop 4/5', 80, 0.5, 1, 43}), keys{1});
cnt = containers.Map({'n'}, {0});
work = @(i) rc_work(i, cnt);
full = cell(1, n);
for i = 1:n, [full{i}, hit] = run_cache('run', '', keys{i}, @() work(i)); verifyFalse(tc, hit); end
verifyFalse(tc, isfolder(dirn));                       % off: nothing kept
verifyEqual(tc, cnt('n'), n);
cnt('n') = 0;
for i = 1:3, run_cache('run', dirn, keys{i}, @() work(i)); end          % a first start, stopped after three runs
verifyEqual(tc, cnt('n'), 3);
verifyEqual(tc, numel(dir(fullfile(dirn, '*.mat'))), 3);
fid = fopen(fullfile(dirn, [keys{4} '.tmp.mat']), 'w'); fwrite(fid, uint8(1:10)); fclose(fid);   % a write cut off
cnt('n') = 0; again = cell(1, n); hits = false(1, n);
for i = 1:n, [again{i}, hits(i)] = run_cache('run', dirn, keys{i}, @() work(i)); end              % started again
verifyEqual(tc, hits, [true true true false false]);
verifyEqual(tc, cnt('n'), 2, 'only the runs not finished are computed');
verifyTrue(tc, isequaln(again, full), 'the results of an uninterrupted stage');
fid = fopen(fullfile(dirn, [keys{5} '.mat']), 'w'); fwrite(fid, uint8(1:10)); fclose(fid);       % unreadable
key = keys{2}; res = 'another run'; save(fullfile(dirn, [keys{3} '.mat']), 'key', 'res');          % another key's
cnt('n') = 0;
[r5, h5] = run_cache('run', dirn, keys{5}, @() work(5)); [r3, h3] = run_cache('run', dirn, keys{3}, @() work(3));
verifyEqual(tc, [h5 h3], [false false]); verifyEqual(tc, cnt('n'), 2);
verifyTrue(tc, isequaln({r5, r3}, full([5 3])));
[~, h] = run_cache('run', dirn, keys{5}, @() work(5)); verifyTrue(tc, h);
k6 = run_cache('key', {'train_one', 'class_drop 4/5', 80, 0.5, 1, 99});                            % another seed
[~, h] = run_cache('run', dirn, k6, @() work(1)); verifyFalse(tc, h);
end

function r = rc_work(i, cnt)
% A run whose result depends only on its inputs, counted.
cnt('n') = cnt('n') + 1;
r = struct('seed', 42 + i, 'agent', {{magic(3) * i}}, 'curve', (1:4)' * i, ...
    'loss', rand(RandStream('mt19937ar', 'Seed', i), 1, 7), 'step', 'grid');
end

function r = rc_entity(i, cnt, bad)
% An entity of C2g / C2u that stops when it is in bad.
if ismember(i, bad), error('test:entity', 'entity %d out of memory', i); end
r = rc_work(i, cnt);
end

function test_run_cache_entities(tc)
% C2g / C2u: every entity kept as it finishes; one that stops is reported, the others still
% run and are kept, and the stage then stops naming it; started again, only it is computed and
% the results are those of an uninterrupted run. Off, the first error stops at once with the
% entity's name and no later entity runs.
d = tempname; mkdir(d); cl = onCleanup(@() rmdir(d, 's')); %#ok<NASGU>
dirn = fullfile(d, 'C2g'); names = {'jamming+path_loss', 'tone_jamming+path_loss', 'jamming+airframe_shadowing', 'spoofing+jamming'};
keys = cellfun(@(c) run_cache('key', {'C2g', c}), names, 'UniformOutput', false);
cnt = containers.Map({'n'}, {0});
full = run_cache('each', '', keys, @(i) rc_entity(i, cnt, []), names);
verifyEqual(tc, cnt('n'), 4);
cnt('n') = 0; err = [];
try, run_cache('each', dirn, keys, @(i) rc_entity(i, cnt, 2), names); catch err, end
assertNotEmpty(tc, err);
verifyEqual(tc, err.identifier, 'run_cache:failed');
verifyEqual(tc, cnt('n'), 3, 'the entities after the failed one still run');
verifyNotEmpty(tc, strfind(err.message, 'tone_jamming+path_loss (entity 2 out of memory)'));
verifyEmpty(tc, strfind(err.message, 'jamming+airframe_shadowing'));
verifyEqual(tc, sort({dir(fullfile(dirn, '*.mat')).name}), sort(strcat(keys([1 3 4]), '.mat')));
cnt('n') = 0;
again = run_cache('each', dirn, keys, @(i) rc_entity(i, cnt, []), names);
verifyEqual(tc, cnt('n'), 1, 'started again: only the failed entity');
verifyTrue(tc, isequaln(again, full));
cnt('n') = 0;
try, run_cache('each', '', keys, @(i) rc_entity(i, cnt, 2), names); catch err, end
verifyEqual(tc, err.identifier, 'run_cache:entity');
verifyNotEmpty(tc, strfind(err.message, 'entity 2 (tone_jamming+path_loss) stopped: entity 2 out of memory'));
verifyEqual(tc, cnt('n'), 1, 'off: no entity after the error runs');
end

function test_run_cache_switch(tc)
% Off without profile.json or its field; "run_cache": true turns it on, CFG.run_cache before
% the file; any other value stops. The inputs' identity follows every file's bytes and tells
% an absent file from an empty one.
d = tempname; mkdir(d); cl = onCleanup(@() rmdir(d, 's')); %#ok<NASGU>
f = fullfile(d, 'profile.json');
verifyFalse(tc, run_cache('on', [], f));
write_json(f, '{"profile": "x"}'); verifyFalse(tc, run_cache('on', [], f));
write_json(f, '{"run_cache": true}'); verifyTrue(tc, run_cache('on', [], f));
verifyFalse(tc, run_cache('on', struct('run_cache', false), f));
verifyTrue(tc, run_cache('on', struct('run_cache', true), fullfile(d, 'none.json')));
verifyTrue(tc, run_cache('on', struct('dqn_seeds', 3), f));
write_json(f, '{"run_cache": "yes"}'); verifyError(tc, @() run_cache('on', [], f), 'run_cache:value');
verifyError(tc, @() run_cache('on', struct('run_cache', 1), f), 'run_cache:value');
verifyEqual(tc, run_cache('dir', true, 'C2'), fullfile('data', 'run_cache', 'C2'));
verifyEqual(tc, run_cache('dir', false, 'C2'), '');
a = fullfile(d, 'a.mat'); b = fullfile(d, 'b.mat');
fid = fopen(a, 'w'); fwrite(fid, uint8(1:100)); fclose(fid);
i1 = run_cache('inputs', {a, b});
verifyEqual(tc, run_cache('inputs', {a, b}), i1);
fid = fopen(b, 'w'); fclose(fid);
i2 = run_cache('inputs', {a, b}); verifyNotEqual(tc, i2, i1, 'absent and empty differ');
fid = fopen(a, 'w'); fwrite(fid, uint8([1:99 7])); fclose(fid);
verifyNotEqual(tc, run_cache('inputs', {a, b}), i2, 'one byte changed');
verifyMatches(tc, i1, '^[0-9a-f]{16}$');
c0 = cd(d); bk = onCleanup(@() cd(c0)); %#ok<NASGU>          % the settings of the current folder
write_json('profile.json', '{"run_cache": true}'); i3 = run_cache('inputs', {a, b});
write_json('profile.json', '{"run_cache": true, "surv_v2": true}');
verifyNotEqual(tc, run_cache('inputs', {a, b}), i3, 'profile.json changed');
params = struct('n_rx', 3); save('params.mat', 'params'); i4 = run_cache('inputs', {a, b});
pause(1.1); save('params.mat', 'params');
verifyEqual(tc, run_cache('inputs', {a, b}), i4, 'the same params saved again');
params.n_rx = 4; save('params.mat', 'params');
verifyNotEqual(tc, run_cache('inputs', {a, b}), i4, 'params changed');
end

function test_run_cache_wiring(tc)
% train_dqn.m keeps every training run (grid and coordinate steps) and the reward-sensitivity
% retrains through the run cache, keyed by the inputs (code, pools, C1d's file, the clean
% validation flights, the KPI 1 threshold), the hyperparameters and the run's settings and
% seed; C2g and C2u keep every entity through run_cache 'each'; nothing calls the training
% outside it. Off by default: no profile.json field, no CFG field.
src = fileread(which('train_dqn'));
verifyEmpty(tc, regexp(src, 'runs\(end\+1\) = train_one\(', 'once'));
verifyNumElements(tc, strfind(src, 'runs(end+1) = cached(RC, {''train_one'''), 2);
verifyNumElements(tc, strfind(src, '@() train_one(H, PPc, K, norm_in, nS,'), 2);
verifyNotEmpty(tc, strfind(src, 'ag = cached(RC, {''sens'', f, Hs, fa_pen_sel, cs_sel, ss_sel, alarm_sel, drop_sel, Sdep, rb.seed'));
verifyEmpty(tc, regexp(src, '\n\s*ag = dqn_train_run\(', 'once'));
verifyNotEmpty(tc, strfind(src, 'RC = struct(''dir'', run_cache(''dir'', run_cache(''on'', cfgc), ''C2''), ''id'', '''');'));
verifyNotEmpty(tc, regexp(src, ['run_cache\(''inputs'', \{''data/policy_pools\.mat'', ''data/drop_threshold\.mat'', \.\.\.\r?\n\s*' ...
    '''data/clean_val_pools\.mat'', ''results/eval_detector_metrics\.mat''\}\)'], 'once'));
i0 = strfind(src, 'val_spec = full_val_spec('); i1 = strfind(src, 'RC.id = run_cache(''key''');
verifyTrue(tc, ~isempty(i0) && ~isempty(i1) && i1(1) > i0(1));
verifyNotEmpty(tc, strfind(src, 'key = run_cache(''key'', [{RC.id}, parts, {pool_settings(PPc, PP)}]);'));
verifyNotEmpty(tc, strfind(src, 'for fn = setdiff(fieldnames(PPc)'', {''pools''})'));
for f = {'experiment_combo_generalization', 'experiment_unknown_threat'}
    s = fileread(which(f{1}));
    verifyNumElements(tc, strfind(s, 'dqn_train_run('), 1, f{1});
    verifyNotEmpty(tc, regexp(s, 'out = run_cache\(''each'', CDIR, keys, @\(\w+\) one_\w+\(', 'once'), f{1});
    verifyNotEmpty(tc, strfind(s, 'run_cache(''inputs'', {''data/policy_pools.mat'', ''data/trained_dqn.mat''})'), f{1});
    verifyNotEmpty(tc, regexp(s, 'run_cache\(''dir'', run_cache\(''on'', cfgc\), ''C2[gu]''\)', 'once'), f{1});
    verifyEmpty(tc, regexp(s, '(?m)^for (ci|ti) = 1:numel\((combos|threats)\)\s*$\s*(c|th) = ', 'once'), f{1});
end
s = fileread(which('experiment_unknown_threat'));
verifyNotEmpty(tc, strfind(s, 'EP(end+1) = out{ti}.EP; res(end+1) = out{ti}.res; agents_loo{ti} = out{ti}.agent;'));
verifyNotEmpty(tc, strfind(s, 'save(''data/unknown_threat_agents.mat'', ''agents_loo'''));
verifyNotEmpty(tc, strfind(fileread(which('experiment_combo_generalization')), 'for ci = 1:numel(combos), res(end+1) = out{ci}; end'));
verifyFalse(tc, run_cache('on', struct(), fullfile(tempdir, 'no_profile_here.json')));
end

function test_kpi6_set_values(tc)
% 'union' (profile 1, profile 3) without profile.json or its field; "kpi6_set": "fresh" (P1R);
% CFG.kpi6_set before the file; any other value stops.
d = tempname; mkdir(d); cl = onCleanup(@() rmdir(d, 's')); %#ok<NASGU>
f = fullfile(d, 'profile.json');
verifyEqual(tc, kpi6_set([], f), 'union');
write_json(f, '{"deg_select": true}'); verifyEqual(tc, kpi6_set([], f), 'union');
write_json(f, '{"kpi6_set": "fresh"}'); verifyEqual(tc, kpi6_set([], f), 'fresh');
write_json(f, '{"kpi6_set": "union"}'); verifyEqual(tc, kpi6_set([], f), 'union');
verifyEqual(tc, kpi6_set(struct('kpi6_set', 'fresh'), f), 'fresh');
verifyEqual(tc, kpi6_set(struct('dqn_seeds', 3), f), 'union');
write_json(f, '{"kpi6_set": "test"}'); verifyError(tc, @() kpi6_set([], f), 'kpi6_set:value');
write_json(f, '{"kpi6_set": true}'); verifyError(tc, @() kpi6_set([], f), 'kpi6_set:value');
verifyError(tc, @() kpi6_set(struct('kpi6_set', 'Fresh'), f), 'kpi6_set:value');
end

function test_kpi6_fresh_marker(tc)
% The fresh clean test set is read once: the marker is written before its first flight with
% the pools' SHA-256, the code and the decision layer; a second start is refused unless the
% marker's last event is a crash before any KPI 6 line of the same pools file; once the KPI 6
% line is reached ("KPI 6 read") every start is refused; a stop that records nothing (a killed
% MATLAB) is refused too.
d = tempname; mkdir(d); cl = onCleanup(@() rmdir(d, 's')); %#ok<NASGU>
p = fullfile(d, 'clean_fresh_pools.mat'); CT = struct('set', 'fresh', 'fams', [7 8 9]); save(p, 'CT');
m = fullfile(d, 'results', 'kpi6_fresh_read_started.txt');
sha = kpi6_fresh_marker('sha', p);
verifyMatches(tc, sha, '^[0-9a-f]{64}$');
if ispc, [st, o] = system(sprintf('certutil -hashfile "%s" SHA256', p)); else, [st, o] = system(sprintf('sha256sum "%s"', p)); end
if st == 0, verifyNotEmpty(tc, strfind(lower(regexprep(o, '\s', '')), sha), 'as sha256sum prints it'); end
verifyEqual(tc, kpi6_fresh_marker('check', m, sha), 'new');
verifyEqual(tc, kpi6_fresh_marker('start', m, sha, struct('pools', 'data/clean_fresh_pools.mat', 'deg_mode', 'win_q', ...
    'deg_adopted', 'win_q:0.01 (candidate 2)', 'det_id', 'abc', 'policy_stamp', 'ffff', 'smoke', false)), 'new');
L = strtrim(regexp(fileread(m), '\r?\n', 'split'));
verifyTrue(tc, startsWith(L{1}, 'P1R: KPI 6 reading of the fresh clean test set started'));
for k = {['pools sha256 ' sha], 'pools data/clean_fresh_pools.mat', 'deg_mode win_q', 'deg_adopted win_q:0.01 (candidate 2)', ...
        'det_id abc', 'policy_stamp ffff', 'smoke false'}
    verifyTrue(tc, any(strcmp(L, k{1})), k{1});
end
verifyTrue(tc, any(startsWith(L, 'commit ')) && any(startsWith(L, 'code_tree ')) && any(startsWith(L, 'time ')));
verifyError(tc, @() kpi6_fresh_marker('check', m, sha), 'kpi6_fresh_marker:started');   % stopped, no crash recorded
kpi6_fresh_marker('crash', m, MException('a:b', 'out of memory in\npolicy_run_set'));
verifyError(tc, @() kpi6_fresh_marker('check', m, repmat('0', 1, 64)), 'kpi6_fresh_marker:pools');
verifyEqual(tc, kpi6_fresh_marker('check', m, sha), 'restart');
verifyEqual(tc, kpi6_fresh_marker('start', m, sha, struct()), 'restart');
verifyError(tc, @() kpi6_fresh_marker('check', m, sha), 'kpi6_fresh_marker:started');   % restarted, then killed
kpi6_fresh_marker('crash', m, MException('a:b', 'again'));
verifyEqual(tc, kpi6_fresh_marker('check', m, sha), 'restart');
kpi6_fresh_marker('start', m, sha, struct());
kpi6_fresh_marker('read', m);
verifyError(tc, @() kpi6_fresh_marker('check', m, sha), 'kpi6_fresh_marker:read');
kpi6_fresh_marker('crash', m, MException('a:b', 'after the line'));
verifyError(tc, @() kpi6_fresh_marker('check', m, sha), 'kpi6_fresh_marker:read');
L = strtrim(regexp(fileread(m), '\r?\n', 'split'));
verifyEqual(tc, sum(startsWith(L, 'crash before any KPI 6 line')), 3);
verifyEqual(tc, sum(startsWith(L, 'restart ')), 2);
verifyTrue(tc, any(contains(L, 'out of memory in\npolicy_run_set')) || any(contains(L, 'out of memory in')));
end

function err = eval_policies_err(cfg) %#ok<INUSD>
% evaluate_policies.m in the current folder, CFG = cfg when cfg is a struct; the error it stops on.
if isstruct(cfg), CFG = cfg; end %#ok<NASGU>
err = [];
w = warning('off', 'MATLAB:load:variableNotFound'); cw = onCleanup(@() warning(w)); %#ok<NASGU>
try
    evalc('evaluate_policies');
catch err
end
end

function test_evaluate_fresh_checks(tc)
% C2e with "kpi6_set": "fresh" runs every check that needs no fresh flight before any episode
% is flown and before the marker is written: the fresh pools file present (never the union
% instead), the agent trained with C1d's degradation test, the fresh pools of these pools'
% detector and built as the fresh set, the marker absent or recording a crash before any KPI 6
% line of the same file. Without the key none of it runs.
d = tempname; mkdir(d); here = pwd; cl = onCleanup(@() cd(here)); cd(d); mkdir('data'); mkdir('results');
cl2 = onCleanup(@() rmdir(d, 's')); %#ok<NASGU>
PP = struct('det_id', 'a'); save('data/policy_pools.mat', 'PP');
det_id = 'a'; dec = struct('deg_mode', 'win_q', 'ber_q', 0.01, 'alarm_mode', 'class_drop', 'confirm', [4 5]); deployed = 'dqn';
save('data/trained_dqn.mat', 'det_id', 'dec', 'deployed');
mk = 'results/kpi6_fresh_read_started.txt'; fr = struct('kpi6_set', 'fresh');
e = eval_policies_err([]);                                  % without the key: past every fresh check
verifyNotEmpty(tc, e); verifyFalse(tc, startsWith(e.identifier, {'evaluate_policies:fresh', 'kpi6_fresh_marker'}));
e = eval_policies_err(fr);
verifyEqual(tc, e.identifier, 'evaluate_policies:fresh'); verifyNotEmpty(tc, strfind(e.message, 'never on the union'));
CT = struct('det_id', 'b', 'set', 'fresh', 'fams', [7 8 9], 'n_geom', 2); save('data/clean_fresh_pools.mat', 'CT');
e = eval_policies_err(fr); verifyEqual(tc, e.identifier, 'check_det_id:mismatch');
CT.det_id = 'a'; CT.set = 'test'; save('data/clean_fresh_pools.mat', 'CT');
e = eval_policies_err(fr); verifyEqual(tc, e.identifier, 'evaluate_policies:fresh');
CT.set = 'fresh'; save('data/clean_fresh_pools.mat', 'CT');
dec0 = dec; dec = rmfield(dec, {'deg_mode', 'ber_q'}); save('data/trained_dqn.mat', 'det_id', 'dec', 'deployed'); dec = dec0;
e = eval_policies_err(fr); verifyEqual(tc, e.identifier, 'evaluate_policies:fresh');
verifyNotEmpty(tc, strfind(e.message, 'degradation test'));
save('data/trained_dqn.mat', 'det_id', 'dec', 'deployed');
e = eval_policies_err(fr);                                  % every check passes: stops later (no pools here)
verifyFalse(tc, startsWith(e.identifier, {'evaluate_policies:fresh', 'kpi6_fresh_marker', 'check_det_id'}), e.identifier);
verifyFalse(tc, isfile(mk), 'no marker before the first fresh flight');
sha = kpi6_fresh_marker('sha', 'data/clean_fresh_pools.mat');
kpi6_fresh_marker('start', mk, sha, struct());
e = eval_policies_err(fr); verifyEqual(tc, e.identifier, 'kpi6_fresh_marker:started');
kpi6_fresh_marker('crash', mk, MException('a:b', 'crash'));
e = eval_policies_err(fr);
verifyFalse(tc, startsWith(e.identifier, {'evaluate_policies:fresh', 'kpi6_fresh_marker'}), e.identifier);
kpi6_fresh_marker('read', mk);
e = eval_policies_err(fr); verifyEqual(tc, e.identifier, 'kpi6_fresh_marker:read');
e = eval_policies_err([]);                                  % without the key the marker is not read
verifyFalse(tc, startsWith(e.identifier, {'evaluate_policies:fresh', 'kpi6_fresh_marker'}));
end

function test_evaluate_fresh_wiring(tc)
% The fresh set is flown after the union, behind the marker: 'start' before the first fresh
% flight, a crash before the KPI 6 line recorded, 'read' before far_report on the fresh flights
% alone; RWf (split id 7) saved and KP.far / KP.far_diag from it, the union kept as
% KP.far_union; the lecturer lines labelled. Without the key every line of the parent commit
% (lect-kpi 316230d) is there in order, the union's heading reads as before (-> KPI 6), and
% the save list and KP fields are the parent's.
src = fileread(which('evaluate_policies'));
pos = @(s) strfind(src, s);
a = pos('if FRESH, F6 = fresh_checks(PP, Q, exist(''SMOKE'', ''var'') && SMOKE); end');
b = pos('%% 1. Episode sets');
s1 = pos('kpi6_fresh_marker(''start'', F6.marker, F6.sha,');
f1 = pos('RWf = fly_clean_set(PP, F6.CT, TEST, NE, T, clean_cell, nS, POL, Q, sel, fixed_best, fixed_mmse, tab, K.na, 40000);');
c1 = pos('kpi6_fresh_marker(''crash'', F6.marker, err);');
r1 = pos('kpi6_fresh_marker(''read'', F6.marker);');
fr = pos('[FAR, FD, lines] = far_report(RWf, POL, LBL, aboveF, T, iDQN, PP.ebno, cls_list, C.period_ms);');
u1 = pos('[FAR, FD, lines] = far_report(RU, POL, LBL, aboveU, T, iDQN, PP.ebno, cls_list, C.period_ms);');
for x = {a, b, s1, f1, c1, r1, fr, u1}, verifyNumElements(tc, x{1}, 1); end
verifyTrue(tc, a < b && u1 < s1 && s1 < f1 && f1 < c1 && c1 < r1 && r1 < fr);
verifyNotEmpty(tc, pos('for pk = 1:numel(POL), RWf{pk}.split(:) = 7; end'));
verifyNotEmpty(tc, pos('if FRESH, save(''results/policy_evaluation.mat'', ''RWf'', ''-append''); end'));
verifyNotEmpty(tc, pos(['KP.far_set = ''fresh''; KP.reading = ''P1R''; KP.far_union = FAR_u; KP.far_diag_union = FD_u; ' ...
    'KP.far_src_union = far_src_u;']));
verifyNotEmpty(tc, pos('if FRESH, lines = p1r_label(lines); end'));
verifyNotEmpty(tc, pos('ternary(FRESH, '': already read in profile 1''''s C2e, second reading, descriptive'', '' -> KPI 6'')'));
verifyNotEmpty(tc, pos('F6.state = kpi6_fresh_marker(''check'', F6.marker, F6.sha);'));
d = parent_copy(tc, 'code/decision/evaluate_policies.m', '316230d');
cl = onCleanup(@() rmdir(d, 's')); %#ok<NASGU>
old = regexp(strrep(strrep(fileread(fullfile(d, 'evaluate_policies.m')), 'opt, 30000 + 100*si);', 'opt, 20000 + 1000*si);'), ...
    'payload_bps, C.period_ms);', 'payload_bps, C.period_ms, struct(''rr'', true));'), '\r?\n', 'split');   % the sets' frame-draw stride (C2e), the lecturer call's option
new = regexp(src, '\r?\n', 'split');
hd = find(contains(old, '%d episodes x %d cycles -> KPI 6'', ...'));
verifyNumElements(tc, hd, 1);
verifyEqual(tc, strtrim(old{hd + 1}), 'far_src, sum(aboveU), T);');
old([hd hd + 1]) = [];                                      % the union's heading: the ternary above
j = 1; miss = {};
for i = 1:numel(old)
    k = find(strcmp(new(j:end), old{i}), 1);
    if isempty(k), miss{end+1} = old{i}; else, j = j + k; end %#ok<AGROW>
end
verifyEmpty(tc, miss, strjoin(miss, newline));
L = p1r_label_copy({'', '  PRIMARY narrowband: MET'});
verifyEqual(tc, L{1}, '');
verifyEqual(tc, L{2}, '  PRIMARY narrowband: MET [P1R: with the fixed monitor, second reading, descriptive]');
end

function L = p1r_label_copy(L)
% evaluate_policies.m's p1r_label (a local function of the script), read from its source.
src = fileread(which('evaluate_policies'));
i0 = strfind(src, 'function L = p1r_label(L)');
lab = regexp(src(i0:end), '\[L\{i\} ''([^'']+)''\]', 'tokens', 'once');
for i = 1:numel(L)
    if ~isempty(strtrim(L{i})), L{i} = [L{i} lab{1}]; end
end
end

function test_p1r_profile(tc)
% P1R's profile.json (tools/p1r/profile.json, the p1r tree's root profile.json): profile 1
% with C1d's degradation test chosen on validation, KPI 6 on the fresh set, finished runs kept;
% no antenna count (init_params keeps n_rx 3) and no decoder of the coded link (P1R builds no
% pools).
f = fullfile(tc.TestData.root, 'tools', 'p1r', 'profile.json');
P = jsondecode(fileread(f));
verifyEqual(tc, sort(fieldnames(P))', sort({'profile', 'deg_select', 'kpi6_set', 'run_cache'}));
verifyEqual(tc, P.profile, 'profile 1, P1R');
O = deg_options(f); verifyTrue(tc, O.on); verifyEqual(tc, O.force, '');
verifyEqual(tc, kpi6_set([], f), 'fresh');
verifyTrue(tc, run_cache('on', [], f));
verifyEmpty(tc, fec_rx_config(f));
verifyFalse(tc, isfield(P, 'n_rx'));
verifyFalse(tc, isfield(P, 'deg_force'), 'never forced outside the smoke');
end

%% ---------- no-threat form of the false-switch penalty (training only) ----------
function test_fa_form_off_identical(tc)
% Without K.fa_form, or with 'all', the environment is the parent commit's (7b03506) bit for
% bit: tables, rewards, observations, info and state on episodes with clean, jammed and covered
% links, onsets and ends, at the standard and at a training penalty; fa_form_train leaves a reward
% unchanged for 'all', '' and a seed_summary without selected_fa_form, and train_one's default
% form is 'all'.
[PP, K] = covered_world();
spec = fa_spec();
Kall = K; Kall.fa_form = 'all';
Kt = K; Kt.FA = 120;
[r1, I1, E1] = fa_episode(PP, K, spec, 11);
[r2, I2, E2] = fa_episode(PP, Kall, spec, 11);
[r3, I3] = fa_episode(PP, Kt, spec, 11);
d = parent_copy(tc, 'code/decision/link_env.m', '7b03506');
addpath(d, '-begin'); clear link_env
cl0 = onCleanup(@() fixture_off(d, 'link_env')); %#ok<NASGU>
verifyEqual(tc, which('link_env'), fullfile(d, 'link_env.m'));
K0 = link_env('tables', PP);
[r0, I0, E0] = fa_episode(PP, K0, spec, 11);
K0t = K0; K0t.FA = 120;
[r0t, I0t] = fa_episode(PP, K0t, spec, 11);
fixture_off(d, 'link_env');
verifyTrue(tc, isequaln(K0, K));
verifyTrue(tc, isequaln(r1, r0) && isequaln(r2, r0));
verifyTrue(tc, isequaln(I1, I0) && isequaln(I2, I0));
verifyTrue(tc, isequaln(rmfield(E1, 'rs'), rmfield(E0, 'rs')) && isequaln(rmfield(E2, 'rs'), rmfield(E0, 'rs')));
verifyTrue(tc, isequaln(r3, r0t) && isequaln(I3, I0t));            % a training penalty without the form
verifyTrue(tc, any(cellfun(@(x) any(x.info.false_switch), I0)));     % the episodes hold false switches
for f = {{}, {'all'}, {''}, {[]}, {struct('selected_fa_pen', 120)}, {struct('selected_fa_form', 'all')}}
    verifyTrue(tc, isequaln(fa_form_train(Kt, K, f{1}{:}), Kt));
end
src = fileread(which('train_dqn'));
verifyNotEmpty(tc, strfind(src, 'if nargin < 19, form = ''all''; end'));
verifyNotEmpty(tc, regexp(src, ['Kt = K; Kt\.FA = fp; Kt\.cost = cs \* K\.cost; Kt\.SW = ss \* K\.SW;   % training reward only' ...
    '\r?\nKt = fa_form_train\(Kt, K, form\);\r?\nHg = H; Hg\.gamma = g;'], 'once'));
end

function test_fa_form_nothreat_split(tc)
% Under 'nothreat' the penalty is split per cycle: the full penalty on a change on a healthy
% link with no threat on the air (before the onset, on the clean flight, after the end), the
% standard w_false on one with a threat on the air (a covered link), none on a release after the
% end; the rest of the reward, the state and the observations are those of the plain training
% reward. Other forms stop.
[PP, K] = covered_world();
C = decision_config(); lam = 120;
verifyEqual(tc, K.FA, C.w_false);
Kp = K; Kp.FA = lam;
Ka = fa_form_train(Kp, K, 'nothreat');
verifyEqual(tc, {Ka.fa_form, Ka.FA_threat, Ka.FA}, {'nothreat', C.w_false, lam});
verifyTrue(tc, isequaln(fa_form_train(Kp, K, struct('selected_fa_form', 'nothreat')), Ka));
verifyTrue(tc, isequaln(fa_form_train(Kp, K, "nothreat"), Ka));
spec = fa_spec();
[ra, Ia, ~, CLa] = fa_episode(PP, Ka, spec, 21);
[rp, Ip] = fa_episode(PP, Kp, spec, 21);
verifyTrue(tc, isequaln(Ia, Ip));                                    % the reward changes nothing else
pay = zeros(size(ra)); [cl, fs, ch, rl, pre, en, cf] = deal(false(size(ra)));
for t = 1:spec.T
    x = Ia{t}.info;
    pay(t, :) = x.q - reshape(K.cost(CLa(t, :)), 1, []) - K.SW * x.changed - 100 * ra(t, :);   % the false-switch term paid
    cl(t, :) = x.sc_eff == K.clean; fs(t, :) = x.false_switch; ch(t, :) = x.changed; rl(t, :) = x.released;
    pre(t, :) = ~x.post; en(t, :) = x.ended; cf(t, :) = spec.scn == K.clean;
end
thr = ~cf;                                                           % threat episodes
verifyEqual(tc, ra(cl), rp(cl));                                     % no threat on the air: the full penalty
verifyEqual(tc, ra(~fs), rp(~fs));
verifyEqual(tc, ra(~cl & fs) - rp(~cl & fs), (lam - C.w_false) / 100 * ones(sum(~cl(:) & fs(:)), 1), 'AbsTol', 1e-12);
cases = {fs & thr & pre, lam, 'a change before the onset'; fs & ~cl, C.w_false, 'a change on a covered link'; ...
    ch & rl, 0, 'a release after the end'; fs & thr & en, lam, 'another change after the end'; fs & cf, lam, ...
    'a change on the clean flight'; ch & ~fs, 0, 'a change on an unhealthy link or a release'};
for k = 1:size(cases, 1)
    m = cases{k, 1};
    verifyTrue(tc, any(m(:)), ['the episodes hold ' cases{k, 3}]);
    verifyEqual(tc, pay(m), cases{k, 2} * ones(sum(m(:)), 1), 'AbsTol', 1e-9, cases{k, 3});
end
verifyTrue(tc, all(cl(fs & thr & pre)) && ~any(cl(fs & thr & ~pre & ~en)));
verifyError(tc, @() fa_form_train(Kp, K, 'Nothreat'), 'fa_form_train:value');
verifyError(tc, @() fa_form_train(Kp, K, 1), 'fa_form_train:value');
verifyError(tc, @() fa_form_train(Kp, K, struct('selected_fa_form', 'clean')), 'fa_form_train:value');
Kb = Kp; Kb.fa_form = 'clean';
verifyError(tc, @() fa_episode(PP, Kb, spec, 21), 'link_env:fa_form');
Kb = Kp; Kb.fa_form = 'nothreat';                                    % without FA_threat
verifyError(tc, @() fa_episode(PP, Kb, spec, 21), 'link_env:fa_form');
end

function test_fa_nothreat_switch(tc)
% The switch: off without profile.json or its field; "fa_nothreat": true or false from the
% file; CFG.fa_nothreat before the file; any other value stops. P1R's profile sets it; C2 reads
% it after the smoke's grid, the smoke's no-threat penalties are its grid's.
d = tempname; mkdir(d); cl = onCleanup(@() rmdir(d, 's')); %#ok<NASGU>
f = fullfile(d, 'profile.json');
verifyFalse(tc, fa_nothreat_on([], f));
verifyFalse(tc, fa_nothreat_on(struct('dqn_seeds', 3), f));
write_json(f, '{"deg_select": true, "kpi6_set": "fresh"}'); verifyFalse(tc, fa_nothreat_on([], f));
write_json(f, '{"fa_nothreat": true}'); verifyTrue(tc, fa_nothreat_on([], f));
verifyFalse(tc, fa_nothreat_on(struct('fa_nothreat', false), f));
write_json(f, '{"fa_nothreat": false}'); verifyFalse(tc, fa_nothreat_on([], f));
verifyTrue(tc, fa_nothreat_on(struct('fa_nothreat', true), f));
write_json(f, '{"fa_nothreat": "yes"}'); verifyError(tc, @() fa_nothreat_on([], f), 'fa_nothreat_on:value');
write_json(f, '{"fa_nothreat": 1}'); verifyError(tc, @() fa_nothreat_on([], f), 'fa_nothreat_on:value');
verifyError(tc, @() fa_nothreat_on(struct('fa_nothreat', [true true]), f), 'fa_nothreat_on:value');
verifyFalse(tc, fa_nothreat_on([], fullfile(tc.TestData.root, 'tools', 'p1r', 'profile.json')));
src = fileread(which('train_dqn'));
verifyNotEmpty(tc, strfind(src, 'FA_NT = struct(''on'', fa_nothreat_on(cfgc), ''pen'', [120 160]);'));
verifyNotEmpty(tc, strfind(src, 'if exist(''SMOKE'', ''var'') && SMOKE, FA_NT.pen = FA_PEN; end'));
i0 = strfind(src, 'cfgc = []; if exist(''CFG'', ''var''), cfgc = CFG; end'); i1 = strfind(src, 'FA_NT = struct(');
i2 = strfind(src, 'N_SEEDS = 1; GAMMAS = 0.5; FA_PEN = 80;');
verifyTrue(tc, isscalar(i0) && isscalar(i1) && isscalar(i2) && i1 > i0 && i1 > i2);
end

function test_fa_nothreat_training_only(tc)
% The form is a training reward only: the tables C2, C2e and every reader evaluate with carry
% no form; no evaluation file reads it; C2 validates on the standard reward; its no-threat runs
% (section 4b) go through the run cache with the form in the key and join the selection only as
% the admitted runs of aprime_admit.m (D107 point 5, test_d107.m), after the plain selection and
% before the gate and the deployed policy; the selected form enters seed_summary and dec only with
% the switch, and the policy stamp carries it only from dec; C2g, C2u and the sensitivity retrain
% carry it.
[PP, K] = covered_world();
verifyFalse(tc, isfield(K, 'fa_form') || isfield(K, 'FA_threat'));
verifyFalse(tc, isfield(link_env('tables', PP, 'flight'), 'fa_form'));
ev = dir(fullfile(tc.TestData.root, 'code', 'evaluation', '*.m'));
files = [{'evaluate_policies', 'rollout_policy', 'dqn_eval_batches', 'policy_decide', ...
    'policy_run_set', 'decision_settings', 'dqn_held', 'dqn_recovered', 'dqn_train_run'}, erase({ev.name}, '.m')];
for f = files
    verifyEmpty(tc, regexp(fileread(which(f{1})), 'fa_form|FA_threat|fa_nothreat|FA_NT', 'once'), f{1});
end
verifyNotEmpty(tc, strfind(fileread(which('dqn_train_run')), ...
    'Re = dqn_eval_batches(''dqn_esc'', PP, Kval, eval_spec, ag, struct(), seed + 700, split_val);'));
src = fileread(which('train_dqn'));
verifyNotEmpty(tc, strfind(src, 'ev = @(kind, PPc, ag, opt) eval_policy(kind, PPc, K, val_spec, ag, opt, CV, H, EBNO_THR, val_thr);'));
verifyNotEmpty(tc, strfind(src, '[ag, curve, lossc, best_ep] = dqn_train_run(Hg, PPc, Kt, K, norm_in, seed, nS, sp_tr, sp_val);'));
verifyNumElements(tc, strfind(src, 'AR(end+1) = cached(RC, {''train_one'', ea, fp,'), 1);
verifyNotEmpty(tc, regexp(src, '''penalty form nothreat'', DROP_MODE, ''nothreat''\}, PPa, PP, @\(\) train_one\(H, PPa, K,', 'once'));
verifyNotEmpty(tc, strfind(src, 'SPLIT_TRAIN, SPLIT_VAL, ''nothreat''), @(r) run_lines(r, DROP_MODE, DU, RC.dir));'));
c = regexp(src, 'select_run\((\w+)', 'tokens');
verifyNotEmpty(tc, c);
verifyTrue(tc, all(cellfun(@(x) any(strcmp(x{1}, {'runs', 'RX'})), c)), 'select_run reads the plain runs or RX');
verifyNumElements(tc, strfind(src, 'select_run(RX, FA_BOUND, n_plain + 1)'), 1);   % the admitted runs only, without the escalation
verifyEmpty(tc, regexp(src, '(choose_deployed|rank_pick)\([^\n]*AR', 'once'));
verifyEmpty(tc, regexp(src, 'runs\s*=\s*\[[^\]]*AR|runs\(end\+1\)\s*=\s*AR', 'once'), 'the A'' runs never join the plain runs');
k7 = regexp(src, 'if FA_NT\.on\r?\n\s*rp = runs\(cand\(best\)\.run\);', 'once');
ks = strfind(src, 'save(''data/trained_dqn.mat''');
kb = strfind(src, 'B = cand(best); rb = RX(B.run);');
kd = strfind(src, '[deployed, fa_bound_met, ir] = choose_deployed(');
verifyNotEmpty(tc, k7); verifyTrue(tc, isscalar(kb) && isscalar(kd));
verifyTrue(tc, k7 < kb && kb < ks(1) && kb < kd);                  % the admitted runs are chosen before the gate and every save
verifyNotEmpty(tc, strfind(src, 'RX = runs; n_plain = numel(runs); APL = {}; rs7 = {};'));
verifyNumElements(tc, strfind(src, 'RX = [runs, AR(adm)];'), 1);
verifyNotEmpty(tc, strfind(src, '[ADM, APL] = aprime_admit(aprime, FA_BOUND);'));
verifyNotEmpty(tc, strfind(src, 'if FA_NT.on, dec.fa_form = fa_form_sel; end'));
verifyGreaterThan(tc, regexp(src, '%% 7\. The no-threat penalty form''s report', 'once'), ks(end));
verifyNumElements(tc, strfind(src, 'seed_summary.selected_fa_form'), 1);
verifyNotEmpty(tc, strfind(src, 'if FA_NT.on, seed_summary.selected_fa_form = fa_form_sel; end'));
verifyNumElements(tc, regexp(src, 'fa_form_sel = ', 'match'), 2);
verifyNotEmpty(tc, strfind(src, 'fa_form_sel = ''all''; if B.run > n_plain, fa_form_sel = ''nothreat''; end'));
i1 = strfind(src, 'Kft = fa_form_train(Kft, Kf, fa_form_sel);'); i2 = strfind(src, 'ag = cached(RC, {''sens''');
verifyTrue(tc, isscalar(i1) && isscalar(i2) && i2 > i1);
verifyNotEmpty(tc, regexp(src, 'rb\.seed, DROP_MODE, \.\.\.\r?\n\s*fa_form_sel\}, PPc, PP,', 'once'));
for f = {'experiment_combo_generalization', 'experiment_unknown_threat'}
    s = fileread(which(f{1}));
    a = strfind(s, 'Kt = Kx; Kt.FA = Q.seed_summary.selected_fa_pen;');
    b = strfind(s, 'Kt = fa_form_train(Kt, Kx, Q.seed_summary);');
    e = strfind(s, 'ag = dqn_train_run(H, PPx, Kt, Kx, Q.norm_in, seed, nS, 1, 2);');
    verifyTrue(tc, isscalar(a) && isscalar(b) && isscalar(e) && a < b && b < e, f{1});
end
end

function [PP, K] = covered_world()
% toy_world with a third cell whose threat is on the air while no response keeps the link
% restored (a covered link): its pools are the clean link's.
[PP, ~] = toy_world(true);
PP.scen{3} = 'antenna_fault';
PP.pools(3, :, :, 1) = PP.pools(1, :, :, 1);
K = link_env('tables', PP);
end

function spec = fa_spec()
% 60 episodes over the clean, jammed and covered cells, onsets 3-8, some threats ending.
n = 60; rs = RandStream('mt19937ar', 'Seed', 5);
scn = repmat([1 2 3], 1, n / 3); on = randi(rs, [3 8], 1, n);
off = inf(1, n); e = scn > 1 & rand(rs, 1, n) < 0.6; off(e) = on(e) + randi(rs, [3 6], 1, sum(e));
spec = struct('scn', scn, 's', randi(rs, 2, 1, n), 'onset', on, 'follow', false(1, n), 'fdelay', zeros(1, n), ...
    'unk', false(1, n), 'T', 18, 'r', ones(1, n), 'delay', 1, 'offset', off);
end

function [rr, I, E, CL] = fa_episode(PP, K, spec, seed)
% One batch of episodes under random choices (half of them no_action): reward, observations
% and info per cycle, the final state, and the configuration the link ran each cycle.
rs = RandStream('mt19937ar', 'Seed', seed); ra = RandStream('mt19937ar', 'Seed', seed + 1);
[E, ~] = link_env('reset', PP, K, spec, 1, rs);
NE = numel(spec.scn); nA = numel(PP.actions);
rr = zeros(spec.T, NE); CL = rr; I = cell(1, spec.T);
for t = 1:spec.T
    a = randi(ra, nA, 1, NE); a(rand(ra, 1, NE) < 0.5) = K.na;
    [E, r, obs, info] = link_env('step', E, PP, K, a);
    rr(t, :) = r; CL(t, :) = E.cfg_link; I{t} = struct('obs', obs, 'info', info);
end
end

function test_deg_mode_suite(tc)
% test_deg_mode.m (the degradation test's candidates, the adoption rule and the smoke's forced
% candidate) runs inside this suite, so the queue's count of test_core includes it: every one
% of its tests ran and passed.
f = fullfile(tc.TestData.root, 'code', 'tests', 'test_deg_mode.m');
n = numel(regexp(fileread(f), '(?m)^function test_\w+\(tc\)', 'match'));
here = pwd; cl = onCleanup(@() cd(here)); %#ok<NASGU>
r = runtests(f);
verifyGreaterThanOrEqual(tc, n, 17);
verifyEqual(tc, numel(r), n, 'every test of test_deg_mode.m ran');
bad = {r(~[r.Passed]).Name};
verifyEmpty(tc, bad, strjoin(bad, ', '));
end

function test_ood_k2_suite(tc)
% test_ood_k2.m (D111's statistic, its guards and K2-1; D116 reading 3) runs inside this suite,
% so the queue's count of test_core includes it: every one of its tests ran and passed.
f = fullfile(tc.TestData.root, 'code', 'tests', 'test_ood_k2.m');
n = numel(regexp(fileread(f), '(?m)^function test_\w+\(tc\)', 'match'));
here = pwd; cl = onCleanup(@() cd(here)); %#ok<NASGU>
r = runtests(f);
verifyGreaterThanOrEqual(tc, n, 24);
verifyEqual(tc, numel(r), n, 'every test of test_ood_k2.m ran');
bad = {r(~[r.Passed]).Name};
verifyEmpty(tc, bad, strjoin(bad, ', '));
end

function test_smoke_all_entities(tc)
% C2g and C2u's smoke runs the first entity unless CFG.smoke_all_entities is true: then every
% combination / threat runs, with the smoke's reduced training and one repetition; outside the
% smoke the switch does nothing.
for f = {{'experiment_combo_generalization', 'combos'}, {'experiment_unknown_threat', 'threats'}}
    src = fileread(which(f{1}{1}));
    v = f{1}{2};
    i0 = strfind(src, 'if exist(''SMOKE'', ''var'') && SMOKE                       % reduced chain check (run_stage smoke)');
    verifyNumElements(tc, i0, 1, f{1}{1});
    j = strfind(src(i0:end), 'H.n_eval = 1;'); blk = src(i0:i0 + j(1) + 12);
    verifyNotEmpty(tc, strfind(blk, ['if ~(exist(''CFG'', ''var'') && isstruct(CFG) && isfield(CFG, ''smoke_all_entities'') ' ...
        '&& isequal(CFG.smoke_all_entities, true))']), f{1}{1});
    verifyNotEmpty(tc, strfind(blk, sprintf('%s = %s(1);', v, v)), f{1}{1});
    verifyNotEmpty(tc, regexp(blk, 'end\r?\n\s+REPS = 1; H\.episodes = 1280;', 'once'), f{1}{1});
    verifyNumElements(tc, strfind(src, 'smoke_all_entities'), 4, f{1}{1});     % the guard twice, the comments twice
end
end

%% ---------- the other test files of the release gate, run inside this suite ----------
function test_d107_suite(tc)
% test_d107.m (D107's paired statistics, the parent-commit equalities of its switches).
nested_suite(tc, 'test_d107', 32);
end

function test_d121_suite(tc)
% test_d121.m (D121's items: drop path, lost-branch acceptance, CFO, P-B, CLT).
nested_suite(tc, 'test_d121', 72);
end

function test_head_suite(tc)
% test_head.m (the fusion head: candidates, pick, deploy state, B2F tail).
nested_suite(tc, 'test_head', 30);
end

function test_lb_suite(tc)
% test_lb.m (the lost-branch monitor and its adoption).
nested_suite(tc, 'test_lb', 28);
end

function test_speed_envelope_suite(tc)
% test_speed_envelope.m (speed options, the speed envelope's readings and seeds).
nested_suite(tc, 'test_speed_envelope', 22);
end

function test_wf_dec_suite(tc)
% test_wf_dec.m (the decision workflow's monitor, confirmation and parity with the base commit).
nested_suite(tc, 'test_wf_dec', 33);
end

function test_smoke_suite(tc)
% test_smoke.m (the deploy smoke's driver, forced cells and release check).
nested_suite(tc, 'test_smoke', 7);
end

function nested_suite(tc, name, floor_n)
% Runs code/tests/<name>.m inside this suite, so the queue's count of test_core includes it:
% at least floor_n tests, every one of them ran and passed.
f = fullfile(tc.TestData.root, 'code', 'tests', [name '.m']);
n = numel(regexp(fileread(f), '(?m)^function test_\w+\(tc\)', 'match'));
here = pwd; cl = onCleanup(@() cd(here)); %#ok<NASGU>
r = runtests(f);
verifyGreaterThanOrEqual(tc, n, floor_n);
verifyEqual(tc, numel(r), n, ['every test of ' name '.m ran']);
bad = {r(~[r.Passed]).Name};
verifyEmpty(tc, bad, strjoin(bad, ', '));
end
