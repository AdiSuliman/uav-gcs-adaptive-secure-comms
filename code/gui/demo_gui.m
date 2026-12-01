function demo_gui(profile, dev)
%DEMO_GUI - UAV-GCS Adaptive Secure Comms: operator console.
%   demo_gui           the trained system of this checkout
%   demo_gui('rx4')    the trained system of another antenna profile, from its bundle
%                      profiles/rx<n> (export_gui_bundle.m); the 'UAV antennas' menu in the
%                      header switches between the bundles found there
%   demo_gui('', 'dev') starts outside a bundle (development: the console writes params.mat
%                      into the current folder); without it the folder must hold the
%                      marker that export_gui_bundle writes (gui_bundle.marker)
%
% One application, five tabs:
%   LIVE OPERATIONS  - run the REAL closed loop (Simulink -> CNN -> decision layer
%                      -> real mitigation sim) for any threat x Eb/N0 x UAV speed x
%                      severity. Every frame of the run passes through the detector,
%                      the Mahalanobis unknown-threat score and policy_decide.m (link
%                      monitor, alarm confirmation, shield), exactly as in the
%                      evaluation; the configuration at the end of the run is applied.
%                      Shows detection (with UNKNOWN-threat handling), the DQN
%                      decision side by side with the rule-based policy and the core
%                      rule (channel switching and rate reduction), the link state
%                      read by the three-state CNN (clean / narrowband / wideband
%                      jamming), the BER / RSSI timeline before and after the
%                      countermeasure, the outcome vs the clean channel
%                      (survivability regime) and the goodput trade-off.
%   KPI & RESULTS    - the proposal KPIs, confusion matrix, accuracy vs SNR,
%                      restoration vs SNR, latency, configuration per threat and
%                      robustness vs UAV speed, read from the saved result files
%                      (evaluate_policies, measure_latency, measure_all_kpis), and the
%                      lecturer's KPI lines as the pipeline wrote them (read only).
%   SURVIVABILITY MAP- proposal deliverable #7 (Map A / Map B, per threat) with the
%                      last live run marked on the grid.
%   CONTINUOUS EPISODE - one link streamed cycle by cycle: clean cycles, threat
%                      onset, then detection -> policy_decide.m every cycle
%                      (episode_cycle.m). Every configuration is simulated on the
%                      same seeds, so a change keeps the flight geometry. DQN and
%                      rule-based run on identical frames; T_detect / T_act /
%                      T_recover live.
%   SESSION LOG      - every run of the session, exportable to CSV / MAT.
%
% Speed: any real value of the envelope (init_params.m, hover to 161 km/h). Channel Doppler follows fd = v*fc/c and is
% applied to the Simulink channel of EVERY run (2.4 GHz -> ~2.22 Hz per km/h).
%
% Decision latency = detection path of one frame (CNN forward pass and
% Mahalanobis score) + one policy_decide.m cycle, timed with tic/toc around
% exactly that computation; GUI drawing is outside. measure_latency.m gives the
% full per-component statistics.
%
% ARCHITECTURE: no nested functions anywhere in this file. Static state
% (models, parameters, UI handles, colours) lives in fig.UserData; state that
% changes while a sequence runs (history, video writer, log file, abort flag,
% last run) lives in appdata so a callback can never overwrite it with a stale
% copy of UserData.
%
% Usage: start from an exported bundle: export_gui_bundle after the pipeline, then demo_gui('rx<n>')
% from the project root (same folder as main.m). The console runs the policy that training
% deployed (console_policy.m): the DQN with or without escalation, or the rule fallback.

close all; clc;
if nargin >= 1 && ~isempty(profile)
    pdir = fullfile(project_root(), 'profiles', profile);
    if ~isfolder(pdir), error('demo_gui:profile', 'no bundle %s (run export_gui_bundle)', pdir); end
    cd(pdir);                                   % data/, results/ and params.mat of that profile
else
    profile = '';
end
if nargin < 2, dev = ''; end
devMode = (ischar(dev) || isstring(dev)) && strcmp(char(dev), 'dev');
if ~devMode && ~isfile('gui_bundle.marker')
    error('demo_gui:not_bundle', ['%s is no exported GUI bundle (no gui_bundle.marker): the console writes params.mat ' ...
        'into its folder. Start it from a bundle (export_gui_bundle, then demo_gui(''rx<n>'')), or demo_gui('''', ''dev'') to develop.'], pwd);
end
clean_ber_ref('reset');                         % no table of another folder
if ~isfinite(clean_ber_ref(9, 'ber_est')) || ~cleanTableFinite()
    error('demo_gui:clean_ref', ['no finite clean-link reference in %s (data/policy_pools.mat with clean_ref): the link monitor ' ...
        'would raise degraded alarms on a clean link. Re-export the bundle with export_gui_bundle.'], pwd);
end
refRange = console_ref_range(); ref9 = clean_ber_ref(9, 'ber');     % the mean clean BER, as pre-registered
if ~(ref9 >= refRange(1) && ref9 <= refRange(2))
    error('demo_gui:clean_ref', ['the clean-link reference in %s has a mean BER of %.2e at 9 dB, outside %.0e to %.0e ' ...
        '(docs/clean_ref_protocol.md): the link monitor would misjudge the link. Re-export the bundle with export_gui_bundle.'], ...
        pwd, ref9, refRange(1), refRange(2));
end

%% ---------- Load trained models and simulation parameters once ----------
tBoot = tic;
fprintf('Loading trained models and parameters...\n');
D = load('data/trained_detector.mat', 'net', 'classes', 'ood');
Q = load('data/trained_dqn.mat', 'agent', 'confirm', 'alarm_mode', 'drop_db', 'maha_thr', 'dec');
dep = console_policy('load', 'data/trained_dqn.mat');   % the policy train_dqn.m deployed: what the console runs
[featMean, featStd] = loadNormStats();
p0 = loadInitialParams();
fprintf('  models + parameters loaded (%.1f s)\n', toc(tBoot));
fprintf('  deployed policy: %s\n', deployedText(dep));

env = struct();
env.cnn_net    = D.net;
env.class_list = cellstr(D.classes(:));
env.classes    = D.classes;
env.dqn_agent  = Q.agent;
env.dep        = dep;
env.adopt      = console_policy('adopt', 'profile.json');   % the bundle's adopted settings; off when it names none
if env.adopt.on, fprintf('  %s\n', console_policy('adopt_line', env.adopt)); end
env.feat_mean  = featMean;
env.feat_std   = featStd;
env.p0         = p0;
env.modelName  = 'UAV_GCS_Threat_Link';
env.fs         = p0.symbol_rate * p0.sps;
env.delay_bits = 20;
env.img_size = 128; env.win = 128; env.novlp = 113; env.nfft = 128;
env.db_lo = -25; env.db_hi = 55;   % dB over the thermal floor of a bin, as spec_image.m
env.temporal_window = 10;
env.DC = decision_config();
env.threats = [{'jamming','reactive_jamming','sweeping_jammer','noise_burst','tone_jamming', ...
    'path_loss','spoofing','antenna_fault','airframe_shadowing','benign_interference','none'}, env.DC.combos(:)'];
env.snr_levels = p0.EbNo_dB(:)';
if isfield(p0, 'speed_kmh_min')
    env.speed_range = [p0.speed_kmh_min p0.speed_kmh_max];
else
    env.speed_range = 3.6 * [p0.v_min p0.v_max];
end
env.action_names = env.dqn_agent.action_names;
env.na = find(strcmp(env.action_names, 'no_action'), 1);
env.ood = D.ood;
env.core = console_core('load');               % the three-state CNN; [] when the folder holds none
if strcmp(D.ood.score, 'last_or_if') && ~isfield(D.ood, 'forest_pack')   % a bundle without the packed trees
    env.ood.forest_pack = iforest_pack(D.ood.forest);
end
Tood = ood_thresholds(0.95);                   % Mahalanobis unknown-threat threshold (95% of known kept)
env.maha_val = Tood.maha_val;
FZ = fusion_model();                           % temporal fusion (select_fusion.m), as evaluated
UW = 1; if isfield(D.ood, 'win'), UW = D.ood.win; end                        % unknown-score window (eval_ood_detection.m)
env.PP = struct('actions', {env.action_names}, 'classes', {env.class_list(:)'}, 'sps', p0.sps, ...
    'bps', p0.bits_per_symbol, 'maha_thr', Tood.maha, 'fuse', FZ.FM, 'fuse_N', FZ.N, 'q_thr', FZ.q_thr, ...
    'unk_win', UW, 'cfg_gain_db', config_gain_db(env.action_names, p0));
env.PP = decision_settings(env.PP, Q);         % the agent's monitor and decision-time settings (train_dqn.m)
env.PPdep = console_policy('settings', dep, env.PP, false);   % the deployed policy's own (a rule fallback: its monitor)
env.unk_retain = 95;                           % the deployed policy's retention of the unknown-threat threshold [%], the slider's default
if isfield(env.PPdep, 'unk_retain') && ~isempty(env.PPdep.unk_retain)
    env.unk_retain = 100 * env.PPdep.unk_retain;
elseif isfield(env.PPdep, 'maha_thr') && ~isempty(env.PPdep.maha_thr)
    env.unk_retain = 100 * mean(env.maha_val >= env.PPdep.maha_thr);
end
env.unk_retain = min(99, max(80, round(env.unk_retain)));
env.sev = buildSeverityTable();
[env.surv, survNote] = loadSurvReference();
env.ber_floor = 0.5 / p0.frame_length;      % "zero errors in a frame" plotting floor

fprintf('Warming up CNN, DQN, and spectrogram()...\n');
warmUp(env);
fprintf('  warm-up done (%.1f s total)\n', toc(tBoot));

%% ---------- Look & feel ----------
c = struct();
c.bg      = [0.055 0.066 0.090];
c.panelBg = [0.105 0.120 0.160];
c.axBg    = [0.072 0.086 0.120];
c.termBg  = [0.030 0.040 0.055];
c.txt     = [0.90 0.92 0.96];
c.mut     = [0.62 0.66 0.74];
c.accent  = [0.30 0.62 0.98];
c.green   = [0.22 0.80 0.48];
c.amber   = [0.97 0.72 0.22];
c.red     = [0.93 0.32 0.32];
c.purp    = [0.68 0.44 0.95];
c.pink    = [0.96 0.52 0.74];
c.cyan    = [0.30 0.80 0.85];
c.term    = [0.45 0.95 0.55];
c.font    = 'Segoe UI';
c.mono    = 'Consolas';

fig = uifigure('Name', 'UAV-GCS Adaptive Secure Communications - Operator Console', ...
    'Visible', get(groot, 'DefaultFigureVisible'), 'Position', [20 20 1680 940], 'Color', c.bg);
try, fig.Theme = 'dark'; fig.Color = c.bg; catch, end %#ok<CTCH>   % dark tab strip, table header and menus where MATLAB supports it

root = uigridlayout(fig, [2 1]);
root.RowHeight = {54, '1x'}; root.Padding = [8 8 8 8]; root.RowSpacing = 6;
root.BackgroundColor = c.bg;

%% ---------- Header ----------
hdr = uipanel(root, 'BackgroundColor', c.panelBg, 'BorderType', 'none');
hdr.Layout.Row = 1;
hg = uigridlayout(hdr, [1 5]);
hg.ColumnWidth = {'1x', 640, 200, 30, 270}; hg.Padding = [14 4 14 4]; hg.BackgroundColor = c.panelBg;
place(mkLabel(hg, 'UAV-GCS ADAPTIVE SECURE COMMUNICATIONS', c, 'FontSize', 17, 'FontWeight', 'bold'), 1, 1);
place(mkLabel(hg, sprintf('CNN %d-class | %d configurations | deployed: %s | %d UAV antennas | %s | %.1f GHz', ...
    numel(env.class_list), numel(env.action_names), env.dep.short, p0.n_rx, kText(p0), p0.carrier_freq / 1e9), c, ...
    'FontColor', c.mut, 'FontSize', 11, 'HorizontalAlignment', 'right'), 1, 2);
[pItems, pData] = profileMenu(p0.n_rx, profile, devMode);
pMenu = uidropdown(hg, 'Items', pItems, 'ItemsData', pData, 'Value', profile, 'FontName', c.font, ...
    'BackgroundColor', c.termBg, 'FontColor', c.txt, ...
    'Tooltip', 'UAV antennas: switch to the trained system of another antenna profile', ...
    'ValueChangedFcn', @(s, ~) switchProfile(s, profile, devMode));
pMenu.Layout.Row = 1; pMenu.Layout.Column = 3;
lamp = place(mkLabel(hg, char(9679), c, 'FontSize', 22, 'FontColor', c.mut, 'HorizontalAlignment', 'center'), 1, 4);
lampTxt = place(mkLabel(hg, 'LINK: STANDBY', c, 'FontSize', 14, 'FontWeight', 'bold', 'FontColor', c.mut), 1, 5);

%% ---------- Tabs ----------
tg = uitabgroup(root); tg.Layout.Row = 2;
tabLive = uitab(tg, 'Title', '  LIVE OPERATIONS  ',   'BackgroundColor', c.bg);
tabEp   = uitab(tg, 'Title', '  CONTINUOUS EPISODE  ', 'BackgroundColor', c.bg);
tabKpi  = uitab(tg, 'Title', '  KPI & RESULTS  ',     'BackgroundColor', c.bg);
tabSurv = uitab(tg, 'Title', '  SURVIVABILITY MAP  ', 'BackgroundColor', c.bg);
tabLog  = uitab(tg, 'Title', '  SESSION LOG  ',       'BackgroundColor', c.bg);

ui = buildLiveTab(tabLive, env, c);
ui = mergeStructs(ui, buildEpisodeTab(tabEp, env, c));
ui = mergeStructs(ui, buildKpiTab(tabKpi, env, c));
ui = mergeStructs(ui, buildSurvTab(tabSurv, env, c));
ui = mergeStructs(ui, buildLogTab(tabLog, env, c));
ui.linkLamp = lamp; ui.linkTxt = lampTxt; ui.tabGroup = tg;

fprintf('  UI built (%.1f s total)\n', toc(tBoot));
fig.UserData = struct('env', env, 'ui', ui, 'colors', c);
setappdata(fig, 'history', {});
setappdata(fig, 'videoWriter', []);
setappdata(fig, 'logFid', -1);
setappdata(fig, 'abortFlag', false);
setappdata(fig, 'lastRun', []);
setappdata(fig, 'epPools', containers.Map());
setappdata(fig, 'epAbort', false);

ui.matrixTbl.CellEditCallback    = @matrixEditCallback;
ui.speedSpin.ValueChangedFcn     = @speedChanged;
ui.thrSlider.ValueChangingFcn    = @thrChanging;
ui.thrSlider.ValueChangedFcn     = @thrChanged;
ui.runBtn.ButtonPushedFcn        = @runSequence;
ui.abortBtn.ButtonPushedFcn      = @abortSequence;
ui.exportBtn.ButtonPushedFcn     = @exportHistory;
ui.clearBtn.ButtonPushedFcn      = @clearHistory;
ui.kpiRefreshBtn.ButtonPushedFcn = @refreshKpi;
ui.survMapDD.ValueChangedFcn     = @survChanged;
ui.survThreatDD.ValueChangedFcn  = @survChanged;
ui.epRunBtn.ButtonPushedFcn      = @runEpisode;
ui.epStopBtn.ButtonPushedFcn     = @stopEpisode;
ui.epHystChk.ValueChangedFcn     = @epHystChanged;
ui.epExportBtn.ButtonPushedFcn   = @exportEpisode;
ui.ep3dBtn.ButtonPushedFcn       = @openEpisode3d;
fig.CloseRequestFcn              = @closeApp;

speedChanged(ui.speedSpin, []);
ui.thrSlider.Value = env.unk_retain;                  % the agent's threshold: its share of known frames kept
thrChanged(ui.thrSlider, []);
resetRunViews(fig, 'AWAITING SEQUENCE');
drawLinkDiagram(fig, 'idle', '', '', struct());
setProgress(fig, 0);
loadKpiTab(fig);
updateSurvMap(fig);
updateSessionSummary(fig);
fprintf('System ready (%.1f s total).\n\n', toc(tBoot));
appLog(fig, 'SYSTEM INITIALIZED AND STANDBY.');
if isempty(env.core)
    appLog(fig, 'NOTE: data/core_cnn_model.mat not found - the three-state view is off.');
end
if isempty(env.surv)
    appLog(fig, ['NOTE: data/survivability_boundary.mat ' survNote ' - survivability verdicts disabled.']);
end

end

%% =====================================================================
%% =========================  BUILD: LIVE TAB  ==========================
%% =====================================================================
function ui = buildLiveTab(tab, env, c)
    g = uigridlayout(tab, [1 3]);
    g.ColumnWidth = {392, '1x', 452}; g.Padding = [4 4 4 4]; g.ColumnSpacing = 8;
    g.BackgroundColor = c.bg;

    %% ---------------- LEFT COLUMN ----------------
    gl = uigridlayout(g, [6 1]); gl.Layout.Column = 1;
    gl.RowHeight = {262, 236, 44, 46, 78, '1x'}; gl.Padding = [0 0 0 0];
    gl.RowSpacing = 6; gl.BackgroundColor = c.bg;

    % ---- 1. Test matrix ----
    p1 = mkPanel(gl, '1 - TEST MATRIX  (threat x Eb/N0 dB)', c); p1.Layout.Row = 1;
    g1 = uigridlayout(p1, [1 1]); g1.Padding = [6 4 6 6]; g1.BackgroundColor = c.panelBg;
    nS = numel(env.snr_levels);
    cnames   = [{'ALL','Threat'}, arrayfun(@(x) sprintf('%g', x), env.snr_levels, 'UniformOutput', false)];
    cformats = [{'logical','char'}, repmat({'logical'}, 1, nS)];
    cedit    = [true false true(1, nS)];
    tdata = cell(numel(env.threats), 2 + nS);
    tdata(:,1) = {false};
    tdata(:,2) = cellfun(@threatLabel, env.threats(:), 'UniformOutput', false);
    tdata(:,3:end) = {false};
    k4 = find(env.snr_levels == 4, 1); if isempty(k4), k4 = 1; end
    tdata{1, 2 + k4} = true;                      % default: jamming @ 4 dB
    matrixTbl = uitable(g1, 'Data', tdata, 'ColumnName', cnames, 'ColumnFormat', cformats, ...
        'Tooltip', {'Your test plan: tick which attacks to run, and at which link quality.', ...
        'Eb/N0 = how strong the link is to begin with: 0 dB = weak, far, noisy;', ...
        '10 dB = strong and close. The same attack that is harmless at 10 dB', ...
        'can take the link down at 0-2 dB. One live simulation per ticked cell.', ...
        'The rows below NONE are combined threats: two or three at once.'}, ...
        'ColumnEditable', cedit, 'ColumnWidth', [{36, 124}, repmat({30}, 1, nS)], 'RowName', [], ...
        'FontSize', 10, 'FontName', c.font, 'BackgroundColor', [c.termBg; c.axBg], ...
        'ForegroundColor', c.txt);

    % ---- 2. Flight & threat settings ----
    p2 = mkPanel(gl, '2 - FLIGHT & THREAT SETTINGS', c); p2.Layout.Row = 2;
    g2 = uigridlayout(p2, [7 3]);
    g2.RowHeight = {26, 18, 26, 20, 34, 24, 24}; g2.ColumnWidth = {150, '1x', 16};
    g2.Padding = [8 6 8 6]; g2.RowSpacing = 4; g2.BackgroundColor = c.panelBg;

    place(mkLabel(g2, 'UAV speed (km/h)', c), 1, 1);
    speedSpin = uispinner(g2, 'Limits', env.speed_range, 'Step', 0.5, 'Value', 72, ...
        'ValueDisplayFormat', '%.1f', 'RoundFractionalValues', 'off', ...
        'BackgroundColor', c.termBg, 'FontColor', c.txt, 'FontName', c.font, 'FontSize', 12);
    place(speedSpin, 1, 2);
    speedInfo = place(mkLabel(g2, '', c, 'FontColor', c.cyan, 'FontSize', 10, 'FontName', c.mono), 2, [1 2]);

    place(mkLabel(g2, 'Threat severity', c), 3, 1);
    nLv = numel(env.sev.jamming.levels);
    sevDD = uidropdown(g2, 'Items', [{'Nominal (baseline)', 'Level 1 (lowest)'}, ...
        arrayfun(@(k) sprintf('Level %d', k), 2:nLv-1, 'UniformOutput', false), {sprintf('Level %d (highest)', nLv)}], ...
        'ItemsData', 0:nLv, 'Value', 0, 'BackgroundColor', c.termBg, 'FontColor', c.txt, ...
        'FontName', c.font);
    place(sevDD, 3, 2);

    thrLbl = place(mkLabel(g2, '', c, 'FontSize', 11), 4, [1 2]);
    thrSlider = uislider(g2, 'Limits', [80 99], 'Value', 95, 'MajorTicks', [80 85 90 95 99], ...
        'MinorTicks', [], 'FontColor', c.mut);
    place(thrSlider, 5, [1 2]);

    ruleChk = uicheckbox(g2, 'Text', 'Compare with rule-based policy (extra real sim)', ...
        'Value', true, 'FontColor', c.txt, 'FontName', c.font);
    place(ruleChk, 6, [1 2]);
    recordChk = uicheckbox(g2, 'Text', 'Capture session video (.mp4)', 'Value', false, ...
        'FontColor', c.red, 'FontWeight', 'bold', 'FontName', c.font);
    place(recordChk, 7, [1 2]);

    % ---- hover help: '?' per setting, same text on the control itself ----
    tipSpeed = {'How fast the UAV flies. The radio effect: the received signal strength', ...
        'wobbles as the UAV moves, and speed sets how fast it wobbles.', ...
        'SLOWER flight = long, deep dips in signal - harder, a natural dip can', ...
        'look like an attack. FASTER flight = short, frequent dips that average', ...
        'out. Attack power and link budget do not change with speed.'};
    tipSev = {'How strong the attack is. NOMINAL = the middle of the trained range.', ...
        sprintf('Level 1 = the weakest, Level %d = the most severe value the sources measured', nLv), ...
        '(hard: more corrupted commands, slower recovery, and some cells become', ...
        'impossible for ANY response - see the survivability map).', ...
        'What it scales per threat: jammer power, depth of the range loss,', ...
        'fake-signal power, antenna-fault loss, shadowing depth, neighbor power.', ...
        'A combined threat sets every component to the same level.'};
    tipThr = {'How suspicious the system is of signals it does not recognize.', ...
        'LEFT (80) = very suspicious: reacts earlier to never-seen attacks, but', ...
        'also mistrusts normal frames - UNKNOWN appears more often.', ...
        'RIGHT (99) = almost never says UNKNOWN, trusts its known classes only.', ...
        '95 is the tested production setting: the oddest 5% of frames are', ...
        'flagged, and a flag alone never fires a response - only flag + a', ...
        'link that actually degrades.'};
    tipRule = {'Fly the same attack with the fixed rule policy next to the AI:', ...
        'when they pick different responses, one extra real simulation runs so', ...
        'you see BOTH outcomes side by side. Costs a few seconds per run.'};
    tipRec = {'Saves a snapshot video (3 pictures per run) as MP4. Each snapshot', ...
        'freezes the app for ~1-2 s, so runs get noticeably slower. For a', ...
        'smooth video, leave this OFF and record the screen with Windows', ...
        '(Win+Alt+R) - that costs nothing.'};
    speedSpin.Tooltip = tipSpeed; helpMark(g2, 1, 3, tipSpeed, c);
    sevDD.Tooltip = tipSev;       helpMark(g2, 3, 3, tipSev, c);
    thrSlider.Tooltip = tipThr;   helpMark(g2, 4, 3, tipThr, c);
    ruleChk.Tooltip = tipRule;    helpMark(g2, 6, 3, tipRule, c);
    recordChk.Tooltip = tipRec;   helpMark(g2, 7, 3, tipRec, c);

    % ---- Run / abort ----
    gb = uigridlayout(gl, [1 2]); gb.Layout.Row = 3; gb.ColumnWidth = {'1x', 110};
    gb.Padding = [0 0 0 0]; gb.ColumnSpacing = 6; gb.BackgroundColor = c.bg;
    runBtn = uibutton(gb, 'Text', 'RUN SEQUENCE', 'FontSize', 15, 'FontWeight', 'bold', ...
        'BackgroundColor', c.green, 'FontColor', [0.03 0.10 0.06], 'FontName', c.font);
    place(runBtn, 1, 1);
    abortBtn = uibutton(gb, 'Text', 'ABORT', 'FontSize', 14, 'FontWeight', 'bold', ...
        'BackgroundColor', c.red, 'FontColor', 'white', 'Enable', 'off', 'FontName', c.font);
    place(abortBtn, 1, 2);

    % ---- Progress + timer ----
    p4 = uipanel(gl, 'BackgroundColor', c.panelBg, 'BorderType', 'none'); p4.Layout.Row = 4;
    g4 = uigridlayout(p4, [2 2]); g4.RowHeight = {20, '1x'}; g4.ColumnWidth = {'1x', 130};
    g4.Padding = [8 4 8 6]; g4.RowSpacing = 2; g4.BackgroundColor = c.panelBg;
    progLbl = place(mkLabel(g4, 'PROGRESS  0 / 0', c, 'FontSize', 11, 'FontWeight', 'bold', 'FontColor', c.accent), 1, 1);
    timeLbl = place(mkLabel(g4, '00:00.00', c, 'FontSize', 15, 'FontWeight', 'bold', 'FontColor', c.accent, ...
        'FontName', c.mono, 'HorizontalAlignment', 'right'), 1, 2);
    progAx = place(uiaxes(g4), 2, [1 2]);
    styleAx(progAx, c); progAx.Color = c.termBg;
    progAx.XTick = []; progAx.YTick = []; progAx.XColor = 'none'; progAx.YColor = 'none';
    progAx.XLim = [0 1]; progAx.YLim = [0 1];

    % ---- Queue ----
    p5 = mkPanel(gl, 'UPCOMING QUEUE', c); p5.Layout.Row = 5;
    g5 = uigridlayout(p5, [1 1]); g5.Padding = [6 2 6 6]; g5.BackgroundColor = c.panelBg;
    queueList = uilistbox(g5, 'Items', {'(empty)'}, 'FontSize', 10, 'FontName', c.mono, ...
        'BackgroundColor', c.termBg, 'FontColor', c.mut, ...
        'Tooltip', {'Runs waiting their turn; the top one runs next. ABORT stops after', 'the current run.'});

    % ---- Terminal ----
    p6 = mkPanel(gl, 'EVENT TERMINAL  (newest on top)', c); p6.Layout.Row = 6;
    g6 = uigridlayout(p6, [1 1]); g6.Padding = [6 2 6 6]; g6.BackgroundColor = c.panelBg;
    termArea = uitextarea(g6, 'Value', {''}, 'Editable', 'off', 'FontName', c.mono, 'FontSize', 10, ...
        'BackgroundColor', c.termBg, 'FontColor', c.term, ...
        'Tooltip', {'Everything that happened, newest on top, with timestamps. The same text', ...
        'is saved in time order to a log file per sequence.'});

    %% ---------------- CENTER COLUMN ----------------
    gc = uigridlayout(g, [5 1]); gc.Layout.Column = 2;
    gc.RowHeight = {168, 58, 92, 252, '1x'}; gc.Padding = [0 0 0 0]; gc.RowSpacing = 6;
    gc.BackgroundColor = c.bg;

    pLink = mkPanel(gc, 'UAV <-> GCS LINK', c); pLink.Layout.Row = 1;
    gLink = uigridlayout(pLink, [1 1]); gLink.Padding = [4 2 4 4]; gLink.BackgroundColor = c.panelBg;
    linkAx = uiaxes(gLink); styleAx(linkAx, c); linkAx.Color = c.panelBg;
    linkAx.XTick = []; linkAx.YTick = []; linkAx.XColor = 'none'; linkAx.YColor = 'none';
    linkAx.XLim = [0 16]; linkAx.YLim = [0 3];

    verdictLbl = uilabel(gc, 'Text', 'AWAITING SEQUENCE', 'FontSize', 13, 'FontWeight', 'bold', ...
        'FontName', c.font, 'FontColor', c.mut, 'BackgroundColor', c.panelBg, ...
        'HorizontalAlignment', 'center', 'VerticalAlignment', 'center');
    verdictLbl.Layout.Row = 2;
    verdictLbl.Tooltip = {'The referee''s call for the run, judged exactly like the survivability', ...
        'map (final errors vs a clean link), plus the bottom line for the flight.'};

    pState = mkPanel(gc, 'LINK STATE  (three-state CNN on the spectrogram, windowed over the last N frames)', c); pState.Layout.Row = 3;
    gState = uigridlayout(pState, [1 2]); gState.ColumnWidth = {'1x', 330}; gState.Padding = [6 2 6 4];
    gState.ColumnSpacing = 8; gState.BackgroundColor = c.panelBg;
    stateAx = place(uiaxes(gState), 1, 1); styleAx(stateAx, c);
    stateLbl = place(mkLabel(gState, 'three-state CNN: awaiting a run', c, 'FontSize', 12, 'FontWeight', 'bold', ...
        'FontColor', c.mut, 'WordWrap', 'on', 'VerticalAlignment', 'center', ...
        'Tooltip', {'The proposal''s three link states read from the received spectrogram: clean,', ...
        'narrowband jamming, wideband jamming (the B3c CNN, mean log-probability of its window, N = 3 frames).', ...
        'It reads the spectrogram alone; the decision below uses the 11-class detector.'}), 1, 2);

    pSig = mkPanel(gc, 'RECEIVED SIGNAL', c); pSig.Layout.Row = 4;
    gSig = uigridlayout(pSig, [1 2]); gSig.Padding = [6 2 6 6]; gSig.ColumnSpacing = 8;
    gSig.BackgroundColor = c.panelBg;
    specAx = place(uiaxes(gSig), 1, 1); styleAx(specAx, c);
    iqAx   = place(uiaxes(gSig), 1, 2); styleAx(iqAx, c);

    pTl = mkPanel(gc, 'LINK METRICS TIMELINE  (before / after countermeasure)', c); pTl.Layout.Row = 5;
    gTl = uigridlayout(pTl, [2 1]); gTl.Padding = [6 2 6 6]; gTl.RowSpacing = 6;
    gTl.BackgroundColor = c.panelBg;
    berAx  = place(uiaxes(gTl), 1, 1); styleAx(berAx, c);
    rssiAx = place(uiaxes(gTl), 2, 1); styleAx(rssiAx, c);

    %% ---------------- RIGHT COLUMN ----------------
    gr = uigridlayout(g, [3 1]); gr.Layout.Column = 3;
    gr.RowHeight = {320, 250, '1x'}; gr.Padding = [0 0 0 0]; gr.RowSpacing = 6;
    gr.BackgroundColor = c.bg;

    % ---- Detection ----
    pDet = mkPanel(gr, '3 - DETECTION  (CNN, sliding window)', c); pDet.Layout.Row = 1;
    gDet = uigridlayout(pDet, [4 2]); gDet.RowHeight = {18, 92, 34, '1x'};
    gDet.Padding = [8 4 8 6]; gDet.RowSpacing = 3; gDet.BackgroundColor = c.panelBg;
    tipConfG = {'The detector''s confidence in what it just saw. In the green (90+):', ...
        'trust it. Below 60: treat it as a guess - the UNKNOWN flag and the', ...
        'link monitor then protect the decision.'};
    tipLatG = {'Time from "frame received" to "response chosen" on this computer.', ...
        'Under 10 ms counts as real time for detection systems; one link frame', ...
        'lasts 0.5 ms. The first run of a session is slower (warm-up).'};
    place(mkLabel(gDet, 'HOW SURE IS THE DETECTOR (%)  [?]', c, 'FontSize', 10, 'FontColor', c.mut, 'HorizontalAlignment', 'center', 'Tooltip', tipConfG), 1, 1);
    place(mkLabel(gDet, 'REACTION TIME (ms)  [?]', c, 'FontSize', 10, 'FontColor', c.mut, 'HorizontalAlignment', 'center', 'Tooltip', tipLatG), 1, 2);
    confGauge = place(uigauge(gDet, 'semicircular', 'Limits', [0 100], 'FontColor', c.txt, 'BackgroundColor', c.panelBg), 2, 1);
    confGauge.ScaleColors = {[0.93 0.32 0.32], [0.97 0.72 0.22], [0.22 0.80 0.48]};
    confGauge.ScaleColorLimits = [0 60; 60 90; 90 100];
    latGauge = place(uigauge(gDet, 'semicircular', 'Limits', [0 30], 'FontColor', c.txt, 'BackgroundColor', c.panelBg), 2, 2);
    latGauge.ScaleColors = {[0.22 0.80 0.48], [0.97 0.72 0.22], [0.93 0.32 0.32]};
    latGauge.ScaleColorLimits = [0 8; 8 15; 15 30];
    confGauge.Tooltip = tipConfG; latGauge.Tooltip = tipLatG;
    detLbl = place(mkLabel(gDet, '-', c, 'FontSize', 15, 'FontWeight', 'bold', 'HorizontalAlignment', 'center'), 3, [1 2]);
    probAx = place(uiaxes(gDet), 4, [1 2]); styleAx(probAx, c);

    % ---- Decision ----
    pDec = mkPanel(gr, sprintf('4 - DECISION  (%s, rule-based, core rule)', env.dep.name), c); pDec.Layout.Row = 2;
    adoptTxt = console_policy('adopt_line', env.adopt);
    decRows = {'1x', 68}; if ~isempty(adoptTxt), decRows = {'1x', 16, 68}; end
    gDec = uigridlayout(pDec, [numel(decRows) 1]); gDec.RowHeight = decRows;
    gDec.Padding = [8 4 8 6]; gDec.RowSpacing = 3; gDec.BackgroundColor = c.panelBg;
    qAx = place(uiaxes(gDec), 1, 1); styleAx(qAx, c);
    if ~isempty(adoptTxt)
        place(mkLabel(gDec, adoptTxt, c, 'FontSize', 10, 'FontColor', c.cyan, 'Tooltip', ...
            'Settings adopted for this bundle (profile.json): the console decides with them.'), 2, 1);
    end
    decLbl = place(mkLabel(gDec, {'-'}, c, 'FontSize', 12, 'FontName', c.mono, 'VerticalAlignment', 'top'), numel(decRows), 1);

    % ---- Outcome ----
    pOut = mkPanel(gr, '5 - OUTCOME  (mean BER over all valid frames)', c); pOut.Layout.Row = 3;
    gOut = uigridlayout(pOut, [2 1]); gOut.RowHeight = {'1x', 84};
    gOut.Padding = [8 4 8 6]; gOut.RowSpacing = 3; gOut.BackgroundColor = c.panelBg;
    outAx = place(uiaxes(gOut), 1, 1); styleAx(outAx, c);
    outLbl = place(mkLabel(gOut, {'-'}, c, 'FontSize', 10, 'FontName', c.mono, 'VerticalAlignment', 'top', ...
        'WordWrap', 'on', 'Tooltip', {'Errors before vs after each policy, how much of the damage was', ...
        'undone, and what the response costs while active (data rate, spectrum).'}), 2, 1);

    ui = struct('matrixTbl',matrixTbl,'speedSpin',speedSpin,'speedInfo',speedInfo,'sevDD',sevDD, ...
        'thrLbl',thrLbl,'thrSlider',thrSlider,'ruleChk',ruleChk,'recordChk',recordChk, ...
        'runBtn',runBtn,'abortBtn',abortBtn,'progLbl',progLbl,'timeLbl',timeLbl,'progAx',progAx, ...
        'queueList',queueList,'termArea',termArea,'linkAx',linkAx,'verdictLbl',verdictLbl, ...
        'specAx',specAx,'iqAx',iqAx,'berAx',berAx,'rssiAx',rssiAx,'confGauge',confGauge, ...
        'latGauge',latGauge,'detLbl',detLbl,'probAx',probAx,'qAx',qAx,'decLbl',decLbl, ...
        'stateAx',stateAx,'stateLbl',stateLbl, ...
        'outAx',outAx,'outLbl',outLbl);
end

%% =====================================================================
%% =====================  BUILD: CONTINUOUS EPISODE TAB  ================
%% =====================================================================
function ui = buildEpisodeTab(tab, env, c)
    g = uigridlayout(tab, [1 2]); g.ColumnWidth = {340, '1x'}; g.Padding = [4 4 4 4];
    g.ColumnSpacing = 8; g.BackgroundColor = c.bg;

    pl = mkPanel(g, 'EPISODE SETTINGS', c); pl.Layout.Column = 1;
    gl = uigridlayout(pl, [15 4]);
    gl.RowHeight = {18, 26, 18, 26, 18, 26, 18, 26, 24, 26, 26, 26, 40, 30, '1x'};
    gl.ColumnWidth = {'1x', 14, '1x', 14}; gl.Padding = [10 6 10 10]; gl.RowSpacing = 4; gl.BackgroundColor = c.panelBg;

    % ---- hover help: one '?' per setting, same text on the control ----
    tipThreat = {'Which attack hits the link mid-flight; until the onset the link is', ...
        'clean. Pick NONE for a fully clean flight - then ANY response you see', ...
        'fire is a false alarm, which is exactly what that setting demonstrates.', ...
        'The entries after NONE are combined threats (two or three at once);', ...
        'detecting any one of their components counts as correct.'};
    tipEbno = {'How strong the link is before the attack. 0-2 dB = far, weak link:', ...
        'errors exist even with no attack, and natural signal dips can be', ...
        'mistaken for one. 8-10 dB = strong link: any trouble you see is the', ...
        'attack itself. Same attack, very different difficulty.'};
    tipSevE = {'How strong the attack is. NOMINAL = the middle of the trained range;', ...
        sprintf('Level 1 the weakest, Level %d the most severe value the sources measured', ...
        numel(env.sev.jamming.levels)), '(more corrupted commands, slower recovery, some cells impossible for', ...
        'any response - see the survivability map). A combined threat sets every', 'component to the same level.'};
    tipSpeedE = {'How fast the UAV flies. Slower = long, deep dips in signal strength', ...
        '(harder, a dip can look like an attack); faster = short, frequent dips', ...
        'that average out. Attack power and link budget are unchanged.'};
    tipPolicy = {'Who flies the response. BOTH = the AI and the fixed rules face the', ...
        'exact same signal, frame by frame - a fair head-to-head. A single', ...
        'policy is cleaner for a focused demonstration. The core rule is the', ...
        'proposal''s action set: channel switching and rate reduction only.'};
    tipPre = {'How long the link flies healthy before the attack. This is what the', ...
        'system learns as "normal" - including the signal level it later uses', ...
        'to tell a real range loss from a natural dip. Fewer cycles = weaker', ...
        'reference and more false alarms possible; more = longer wait.'};
    tipPost = {'How long the flight continues under attack. Longer = the full story:', ...
        'detection, the switch, recovery, and whether it stays stable.', ...
        'T_detect / T_act / T_recover are measured over these cycles.'};
    DC = env.DC; cf = confirmOf(env);
    tipHyst = {'Plan B: if the chosen response has not', ...
        sprintf('healed the link within %d cycles, or the policy keeps no response while', DC.esc), ...
        sprintf('the alarm stays confirmed for %d cycles, try the next-best response not', DC.esc), ...
        'used yet in this incident. Rescues wrong first picks, at the price of extra switching.', ...
        ternaryStr(env.dep.esc, 'The deployed policy runs with it (default on).', ...
            'The deployed policy runs WITHOUT it (default off); switching it on shows a variant that is not deployed.')};
    tipConf = {sprintf('Class alarm - trigger discipline: the attack must be seen on %d of the last %d cycles', cf(1), cf(2)), ...
        'before ANY response may fire. One noisy frame never causes a switch -', ...
        sprintf('this is why reactions take at least %d cycles and false alarms are rare.', cf(1))};
    tipDwell = {'The rule policy''s own patience: it commits a new response only', ...
        sprintf('after proposing it %d cycles in a row, and never within %d cycles of', DC.dwell, DC.hold), ...
        'its last change - so it does not flap between responses.'};
    tipPace = {'Screen speed only. Decisions and all measured times are unaffected.', ...
        '"fastest" for getting results; 150-400 ms per cycle for an audience.'};
    tipSeed = {'The dice of the episode. 0 = new random conditions every run. A fixed', ...
        'number = the EXACT same flight again (same dips, same frames) - repeat', ...
        'an interesting case, or show the system is deterministic.'};

    ddArgs = {'BackgroundColor', c.termBg, 'FontColor', c.txt, 'FontName', c.font};
    place(mkLabel(gl, 'Threat', c, 'FontColor', c.mut), 1, 1);
    place(mkLabel(gl, 'Eb/N0 (dB)', c, 'FontColor', c.mut), 1, 3);
    epThreatDD = place(uidropdown(gl, 'Items', cellfun(@threatLabel, env.threats, 'UniformOutput', false), ...
        'ItemsData', env.threats, 'Value', 'jamming', 'Tooltip', tipThreat, ddArgs{:}), 2, 1);
    helpMark(gl, 2, 2, tipThreat, c);
    k4 = find(env.snr_levels == 4, 1); if isempty(k4), k4 = 1; end
    epSnrDD = place(uidropdown(gl, 'Items', arrayfun(@(x) sprintf('%g', x), env.snr_levels, 'UniformOutput', false), ...
        'ItemsData', env.snr_levels, 'Value', env.snr_levels(k4), 'Tooltip', tipEbno, ddArgs{:}), 2, 3);
    helpMark(gl, 2, 4, tipEbno, c);

    place(mkLabel(gl, 'Threat severity', c, 'FontColor', c.mut), 3, 1);
    place(mkLabel(gl, 'UAV speed (km/h)', c, 'FontColor', c.mut), 3, 3);
    nLv = numel(env.sev.jamming.levels);
    epSevDD = place(uidropdown(gl, 'Items', [{'Nominal'}, arrayfun(@(k) sprintf('Level %d', k), 1:nLv, 'UniformOutput', false)], ...
        'ItemsData', 0:nLv, 'Value', 0, 'Tooltip', tipSevE, ddArgs{:}), 4, 1);
    helpMark(gl, 4, 2, tipSevE, c);
    epSpeedSpin = place(uispinner(gl, 'Limits', env.speed_range, 'Step', 0.5, 'Value', 72, ...
        'ValueDisplayFormat', '%.1f', 'RoundFractionalValues', 'off', 'Tooltip', tipSpeedE, ...
        'BackgroundColor', c.termBg, 'FontColor', c.txt, 'FontName', c.font), 4, 3);
    helpMark(gl, 4, 4, tipSpeedE, c);

    place(mkLabel(gl, 'Policy', c, 'FontColor', c.mut), 5, [1 4]);
    epPolicyDD = place(uidropdown(gl, 'Items', {[env.dep.name ' and rule-based (same frames)'], ...
        [env.dep.name ', rule-based and core rule (same frames)'], [env.dep.name ' only'], 'Rule-based only', 'Core rule only'}, ...
        'ItemsData', {'both', 'all', 'dqn', 'rule', 'core'}, 'Value', 'both', 'Tooltip', tipPolicy, ddArgs{:}), 6, [1 3]);
    helpMark(gl, 6, 4, tipPolicy, c);

    place(mkLabel(gl, 'Clean cycles', c, 'FontColor', c.mut), 7, 1);
    place(mkLabel(gl, 'Cycles after onset', c, 'FontColor', c.mut), 7, 3);
    epPreSpin  = place(uispinner(gl, 'Limits', [5 100], 'Step', 5, 'Value', 20, 'Tooltip', tipPre, ...
        'BackgroundColor', c.termBg, 'FontColor', c.txt, 'FontName', c.font), 8, 1);
    helpMark(gl, 8, 2, tipPre, c);
    epPostSpin = place(uispinner(gl, 'Limits', [20 300], 'Step', 10, 'Value', 60, 'Tooltip', tipPost, ...
        'BackgroundColor', c.termBg, 'FontColor', c.txt, 'FontName', c.font), 8, 3);
    helpMark(gl, 8, 4, tipPost, c);

    epHystChk = place(uicheckbox(gl, 'Text', ['Escalation (deployed: ' ternaryStr(env.dep.esc, 'on', 'off') ')'], 'Value', env.dep.esc, ...
        'Tooltip', tipHyst, 'FontColor', c.txt, 'FontName', c.font), 9, [1 3]);
    helpMark(gl, 9, 4, tipHyst, c);
    epDwellSpin = place(mkLabel(gl, sprintf('class alarm %d-of-%d', confirmOf(env)), c, 'FontColor', c.mut, ...
        'FontSize', 10, 'Tooltip', tipConf), 10, 1);
    helpMark(gl, 10, 2, tipConf, c);
    epHoldSpin  = place(mkLabel(gl, sprintf('rule: dwell %d, hold %d', DC.dwell, DC.hold), c, 'FontColor', c.mut, 'FontSize', 10, ...
        'Tooltip', tipDwell), 10, 3);
    helpMark(gl, 10, 4, tipDwell, c);

    place(mkLabel(gl, 'Playback', c, 'FontColor', c.mut), 11, 1);
    epPaceDD = place(uidropdown(gl, 'Items', {'fastest', '50 ms / cycle', '150 ms / cycle', '400 ms / cycle'}, ...
        'ItemsData', [0 0.05 0.15 0.4], 'Value', 0.05, 'Tooltip', tipPace, ddArgs{:}), 11, 3);
    helpMark(gl, 11, 4, tipPace, c);
    place(mkLabel(gl, 'New frame draw each run', c, 'FontColor', c.mut, 'FontSize', 10), 12, 1);
    epSeedFld = place(uieditfield(gl, 'numeric', 'Value', 0, 'Limits', [0 Inf], 'RoundFractionalValues', 'on', ...
        'ValueDisplayFormat', 'seed %d  (0 = new)', 'Tooltip', tipSeed, ...
        'BackgroundColor', c.termBg, 'FontColor', c.txt), 12, 3);
    helpMark(gl, 12, 4, tipSeed, c);

    epRunBtn = place(uibutton(gl, 'Text', 'RUN EPISODE', 'FontSize', 14, 'FontWeight', 'bold', ...
        'BackgroundColor', c.green, 'FontColor', [0.03 0.10 0.06], 'FontName', c.font), 13, [1 2]);
    epStopBtn = place(uibutton(gl, 'Text', 'STOP', 'FontSize', 14, 'FontWeight', 'bold', ...
        'BackgroundColor', c.red, 'FontColor', 'white', 'Enable', 'off', 'FontName', c.font), 13, [3 4]);
    epExportBtn = place(uibutton(gl, 'Text', 'EXPORT SCREEN (PNG)', 'FontWeight', 'bold', 'FontName', c.font, ...
        'BackgroundColor', c.accent, 'FontColor', [0.03 0.06 0.12], 'Enable', 'off'), 14, [1 2]);
    ep3dBtn = place(uibutton(gl, 'Text', '3D VIEW', 'FontWeight', 'bold', 'FontName', c.font, ...
        'BackgroundColor', c.cyan, 'FontColor', [0.03 0.06 0.12], 'Enable', 'off', ...
        'Tooltip', {'Replays the last episode in the Unreal 3D view (viz3d/v3d_live.m): the UAV,', ...
        'the GCS, the interferer in its real direction, the link and the receive pattern', ...
        sprintf('of the %d UAV antennas, the deployed policy (%s) and the rules side by side, cycle by cycle.', env.p0.n_rx, env.dep.text)}), 14, [3 4]);
    epStatus = place(uitextarea(gl, 'Value', {'Frame pools are built per scenario on the first run', ...
        sprintf('(%d Simulink runs: every configuration on two flights) and reused afterwards.', ...
        2 * numel(env.action_names))}, 'Editable', 'off', ...
        'FontName', c.mono, 'FontSize', 10, 'BackgroundColor', c.termBg, 'FontColor', c.txt, ...
        'Tooltip', {'First run of a scenario simulates every configuration to build its', ...
        'frames; every run after that reuses them and starts fast.'}), 15, [1 4]);

    pr = mkPanel(g, 'CONTINUOUS EPISODE  (one cycle = one received frame; decision every cycle)', c);
    pr.Layout.Column = 2;
    gr = uigridlayout(pr, [2 1]); gr.RowHeight = {'1x', 72};
    gr.Padding = [8 4 8 6]; gr.RowSpacing = 6; gr.BackgroundColor = c.panelBg;
    % one tiled layout, so the three time axes share their plot-box edges
    pa = uipanel(gr, 'BackgroundColor', c.panelBg, 'BorderType', 'none'); pa.Layout.Row = 1;
    tl = tiledlayout(pa, 12, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
    epBerAx = nexttile(tl, 1, [4 1]); styleAx(epBerAx, c);
    epDetAx = nexttile(tl, 5, [3 1]); styleAx(epDetAx, c);
    epStateAx = nexttile(tl, 8, [2 1]); styleAx(epStateAx, c);
    epActAx = nexttile(tl, 10, [3 1]); styleAx(epActAx, c);
    linkaxes([epBerAx epDetAx epStateAx epActAx], 'x');
    epCycleLbl = place(mkLabel(gr, 'Idle.', c, 'FontName', c.mono, 'FontSize', 11, 'VerticalAlignment', 'top'), 2, 1);   % one line per policy

    ui = struct('epThreatDD',epThreatDD,'epSnrDD',epSnrDD,'epSevDD',epSevDD,'epSpeedSpin',epSpeedSpin, ...
        'epPolicyDD',epPolicyDD,'epPreSpin',epPreSpin,'epPostSpin',epPostSpin,'epHystChk',epHystChk, ...
        'epDwellSpin',epDwellSpin,'epHoldSpin',epHoldSpin,'epPaceDD',epPaceDD,'epSeedFld',epSeedFld, ...
        'epRunBtn',epRunBtn,'epStopBtn',epStopBtn,'epExportBtn',epExportBtn,'ep3dBtn',ep3dBtn,'epStatus',epStatus, ...
        'epBerAx',epBerAx,'epDetAx',epDetAx,'epStateAx',epStateAx,'epActAx',epActAx,'epCycleLbl',epCycleLbl);
end

%% =====================================================================
%% =========================  BUILD: KPI TAB  ===========================
%% =====================================================================
function ui = buildKpiTab(tab, env, c)
    kpiNote = console_policy('kpi_note', env.adopt, isfile('results/adoption_note.txt'));
    kRows = {112, '1x', '1x', 128}; if ~isempty(kpiNote), kRows{end+1} = 16; end
    g = uigridlayout(tab, [numel(kRows) 1]); g.RowHeight = kRows; g.Padding = [4 4 4 4];
    g.RowSpacing = 8; g.BackgroundColor = c.bg;

    top = uigridlayout(g, [1 7]); top.Layout.Row = 1; top.ColumnWidth = {'1x','1x','1x','1x','1x','1x',110};
    top.Padding = [0 0 0 0]; top.ColumnSpacing = 8; top.BackgroundColor = c.bg;
    titles = {'DETECTION  (KPI 1)','RESTORATION  (KPI 4)','DECISION LATENCY  (KPI 7)', ...
              'FALSE ALARMS  (KPI 6)','DQN vs RULE  (KPI 5)','SPEED ROBUSTNESS  (KPI 7)'};
    tips = { ...
        {'Of all test frames, how often the detector named the exact attack.', 'Target: at least 90% above the SNR threshold.'}, ...
        {'On attacks that CAN be fixed, the share of cycles the link was back', 'to near-clean error rates after the response. Target: 80%.'}, ...
        {'Median reaction time per decision on this computer. Under 10 ms =', 'real time by the bar used for detection systems.'}, ...
        {'How often a response fired on a perfectly healthy link, over 600', 'independent clean flights. Target: statistical bound under 5%.'}, ...
        {'How much better the AI flies the link than the fixed rules, in mean', 'reward per cycle (paired comparison, 95% interval above zero).'}, ...
        {sprintf('Does performance hold from %s to %g km/h. Target: the restored-', ...
        ternaryTxt(env.speed_range(1) == 0, 'hover', sprintf('%g km/h', env.speed_range(1))), env.speed_range(2)), ...
        'cycles spread across speeds stays under 10 points.'}};
    kpiVal = gobjects(1, 6); kpiSub = gobjects(1, 6);
    for k = 1:6
        card = uipanel(top, 'BackgroundColor', c.panelBg, 'BorderType', 'line');
        card.Layout.Row = 1; card.Layout.Column = k;
        cg = uigridlayout(card, [3 1]); cg.RowHeight = {20, '1x', 30}; cg.Padding = [8 4 8 4];
        cg.RowSpacing = 0; cg.BackgroundColor = c.panelBg;
        place(mkLabel(cg, [titles{k} '  [?]'], c, 'FontSize', 10, 'FontWeight', 'bold', 'FontColor', c.mut, ...
            'HorizontalAlignment', 'center', 'Tooltip', tips{k}), 1, 1);
        kpiVal(k) = place(mkLabel(cg, 'N/A', c, 'FontSize', 26, 'FontWeight', 'bold', 'HorizontalAlignment', 'center', ...
            'Tooltip', tips{k}), 2, 1);
        kpiSub(k) = place(mkLabel(cg, '', c, 'FontSize', 9, 'FontColor', c.mut, 'HorizontalAlignment', 'center', 'WordWrap', 'on'), 3, 1);
    end
    kpiRefreshBtn = uibutton(top, 'Text', 'REFRESH', 'FontWeight', 'bold', 'FontName', c.font, ...
        'BackgroundColor', c.accent, 'FontColor', [0.03 0.06 0.12]);
    place(kpiRefreshBtn, 1, 7);
    kpiRefreshBtn.Tooltip = {'Reloads the official numbers from the last full pipeline run on disk.', ...
        'Live-tab runs are demos - they never change these results.'};

    mid = uigridlayout(g, [1 3]); mid.Layout.Row = 2; mid.Padding = [0 0 0 0]; mid.ColumnSpacing = 8;
    mid.BackgroundColor = c.bg;
    kCm  = place(uiaxes(mid), 1, 1); styleAx(kCm, c);
    kAcc = place(uiaxes(mid), 1, 2); styleAx(kAcc, c);
    kRec = place(uiaxes(mid), 1, 3); styleAx(kRec, c);

    bot = uigridlayout(g, [1 3]); bot.Layout.Row = 3; bot.Padding = [0 0 0 0]; bot.ColumnSpacing = 8;
    bot.BackgroundColor = c.bg;
    kLat = place(uiaxes(bot), 1, 1); styleAx(kLat, c);
    kAct = place(uiaxes(bot), 1, 2); styleAx(kAct, c);
    kSpd = place(uiaxes(bot), 1, 3); styleAx(kSpd, c);

    pL = mkPanel(g, 'LECTURER''S KPIs  (read only: results/core_cnn.txt and results/kpi_summary.txt as the pipeline wrote them)', c);
    pL.Layout.Row = 4;
    gL = uigridlayout(pL, [1 1]); gL.Padding = [6 2 6 6]; gL.BackgroundColor = c.panelBg;
    kLect = uitextarea(gL, 'Value', {'-'}, 'Editable', 'off', 'FontName', c.mono, 'FontSize', 10, ...
        'BackgroundColor', c.termBg, 'FontColor', c.txt);

    if ~isempty(kpiNote)
        place(mkLabel(g, kpiNote, c, 'FontSize', 10, 'FontColor', c.mut), 5, 1);
    end

    ui = struct('kpiVal',kpiVal,'kpiSub',kpiSub,'kpiRefreshBtn',kpiRefreshBtn, ...
        'kCm',kCm,'kAcc',kAcc,'kRec',kRec,'kLat',kLat,'kAct',kAct,'kSpd',kSpd,'kLect',kLect);
end

%% =====================================================================
%% ====================  BUILD: SURVIVABILITY TAB  ======================
%% =====================================================================
function ui = buildSurvTab(tab, env, c)
    g = uigridlayout(tab, [1 2]); g.ColumnWidth = {330, '1x'}; g.Padding = [4 4 4 4];
    g.ColumnSpacing = 8; g.BackgroundColor = c.bg;

    pl = mkPanel(g, 'MAP CONTROLS', c); pl.Layout.Column = 1;
    gl = uigridlayout(pl, [8 1]); gl.RowHeight = {20, 28, 20, 28, 22, 22, 22, '1x'};
    gl.Padding = [10 6 10 10]; gl.RowSpacing = 4; gl.BackgroundColor = c.panelBg;
    tipMapDD = {'Map A: only responses that keep the full data rate. Map B: any', ...
        'response, including slowing the link down to survive. B is greener -', ...
        'survival paid for with throughput.'};
    tipMapThr = {'Which attack the map shows. Rows = attack strength (L1-L5), columns', ...
        '= link quality (Eb/N0). Each cell: can SOME response bring the link', ...
        'back there? Your last live run is marked on the grid.'};
    place(mkLabel(gl, 'Map  [?]', c, 'FontColor', c.mut, 'Tooltip', tipMapDD), 1, 1);
    survMapDD = uidropdown(gl, 'Items', {'Map A - without goodput loss','Map B - any action (incl. rate reduction, FEC)'}, ...
        'ItemsData', {'A','B'}, 'Value', 'A', 'Tooltip', tipMapDD, ...
        'BackgroundColor', c.termBg, 'FontColor', c.txt, 'FontName', c.font);
    place(survMapDD, 2, 1);
    place(mkLabel(gl, 'Threat  [?]', c, 'FontColor', c.mut, 'Tooltip', tipMapThr), 3, 1);
    if ~isempty(env.surv)
        tnames = {env.surv.grid_data_A.threat};
    else
        tnames = {'(no data)'};
    end
    survThreatDD = uidropdown(gl, 'Items', tnames, 'Tooltip', tipMapThr, 'BackgroundColor', c.termBg, 'FontColor', c.txt, 'FontName', c.font);
    place(survThreatDD, 4, 1);
    place(mkLabel(gl, [char(9632) '  RECOVERABLE  (BER <= 2x clean)'], c, 'FontColor', c.green, 'FontSize', 11), 5, 1);
    place(mkLabel(gl, [char(9632) '  MARGINAL  (<= 5x clean)'], c, 'FontColor', c.amber, 'FontSize', 11), 6, 1);
    place(mkLabel(gl, [char(9632) '  NON-RECOVERABLE  (> 5x clean)'], c, 'FontColor', c.red, 'FontSize', 11), 7, 1);
    survSummary = uitextarea(gl, 'Value', {''}, 'Editable', 'off', 'FontName', c.mono, 'FontSize', 10, ...
        'BackgroundColor', c.termBg, 'FontColor', c.txt);
    place(survSummary, 8, 1);

    pr = mkPanel(g, 'SURVIVABILITY BOUNDARY  (rows = severity level, columns = Eb/N0 dB, number = BER / clean BER)', c);
    pr.Layout.Column = 2;
    gr = uigridlayout(pr, [1 1]); gr.Padding = [8 4 8 8]; gr.BackgroundColor = c.panelBg;
    survAx = uiaxes(gr); styleAx(survAx, c);

    ui = struct('survMapDD',survMapDD,'survThreatDD',survThreatDD,'survSummary',survSummary,'survAx',survAx);
end

%% =====================================================================
%% =======================  BUILD: LOG TAB  =============================
%% =====================================================================
function ui = buildLogTab(tab, env, c)
    tab.AutoResizeChildren = 'off';     % needed for the tab's SizeChangedFcn below
    g = uigridlayout(tab, [2 1]); g.RowHeight = {'1x', 64}; g.Padding = [4 4 4 4]; g.RowSpacing = 8;
    g.BackgroundColor = c.termBg;       % no white strip below the last row
    dn = env.dep.name;
    hdrNames = {'#','Threat','Eb/N0','Speed','Severity','Detected','Conf',[dn ' action'],'Rule action', ...
                ['Rec ' dn],'Rec Rule','Verdict','Lat (ms)'};
    histTbl = uitable(g, 'Data', cell(0, numel(hdrNames)), 'ColumnName', hdrNames, ...
        'ColumnWidth', {32, 125, 52, 52, 70, 140, 44, 266, 266, 74, 74, 380, 66}, 'RowName', [], ...
        'FontSize', 10, 'FontName', c.font, 'RowStriping', 'off', 'BackgroundColor', c.termBg, 'ForegroundColor', c.txt);
    histTbl.Layout.Row = 1;
    histTbl.UserData = struct('rows', {cell(0, numel(hdrNames))}, 'h', 0);
    histTbl.Tooltip = {'One row per finished run: what attacked, what was detected, what each', ...
        'policy did and how much of the damage it undid. EXPORT saves CSV + MAT.'};
    tab.SizeChangedFcn = @(src, ~) histResize(histTbl, src.Position(3) - g.Padding(1) - g.Padding(3), ...
        src.Position(4) - g.Padding(2) - g.Padding(4) - g.RowSpacing - 64);

    bg = uigridlayout(g, [1 3]); bg.Layout.Row = 2; bg.ColumnWidth = {'1x', 230, 150};
    bg.Padding = [0 0 0 0]; bg.ColumnSpacing = 8; bg.BackgroundColor = c.panelBg;
    sessionLbl = place(mkLabel(bg, {'No runs yet.'}, c, 'FontSize', 12, 'FontName', c.mono), 1, 1);
    exportBtn = uibutton(bg, 'Text', 'EXPORT HISTORY (CSV + MAT)', 'FontWeight', 'bold', 'FontName', c.font, ...
        'BackgroundColor', c.accent, 'FontColor', [0.03 0.06 0.12]);
    place(exportBtn, 1, 2);
    clearBtn = uibutton(bg, 'Text', 'CLEAR HISTORY', 'FontWeight', 'bold', 'FontName', c.font, ...
        'BackgroundColor', [0.30 0.34 0.42], 'FontColor', 'white');
    place(clearBtn, 1, 3);

    ui = struct('histTbl',histTbl,'sessionLbl',sessionLbl,'exportBtn',exportBtn,'clearBtn',clearBtn);
end

function histResize(tbl, availW, availH)
    % Refit the verdict column and the blank padding rows to the table's size.
    fitHistCols(tbl, availW);
    ud = tbl.UserData; ud.h = availH; tbl.UserData = ud;
    histShow(tbl);
end

function histShow(tbl)
    % Real rows (kept in UserData) followed by blank rows that fill the table's height.
    ud = tbl.UserData; rows = ud.rows;
    rowH = 2 * tbl.FontSize; hdrH = rowH + 2;
    nPad = max(0, ceil((ud.h - hdrH) / rowH) - size(rows, 1));
    tbl.Data = [rows; repmat({''}, nPad, size(rows, 2))];
end

function fitHistCols(tbl, avail)
    % The verdict column takes the width the other columns leave of avail (the table's width), so no empty strip is left at the right.
    try
        w = tbl.ColumnWidth; k = numel(w) - 1;
        rest = sum(cell2mat(w([1:k-1, k+1:end])));
        w{k} = max(330, floor(avail) - rest - 24);
        tbl.ColumnWidth = w;
    catch
    end
end

%% =====================================================================
%% ==========================  SMALL BUILDERS  ==========================
%% =====================================================================
function comp = place(comp, row, col)
    comp.Layout.Row = row; comp.Layout.Column = col;
end

function pnl = mkPanel(parent, ttl, c)
    pnl = uipanel(parent, 'Title', ttl, 'BackgroundColor', c.panelBg, 'ForegroundColor', c.accent, ...
        'FontWeight', 'bold', 'FontSize', 11, 'FontName', c.font, 'BorderType', 'line');
end

function h = helpMark(g, row, col, tip, c)
    % Small '?' whose hover tooltip explains the setting next to it.
    h = uilabel(g, 'Text', '?', 'FontWeight', 'bold', 'FontSize', 11, 'FontColor', c.cyan, ...
        'HorizontalAlignment', 'center', 'Tooltip', tip);
    h.Layout.Row = row; h.Layout.Column = col;
end

function lbl = mkLabel(parent, txt, c, varargin)
    lbl = uilabel(parent, 'Text', txt, 'FontColor', c.txt, 'FontName', c.font, 'FontSize', 11);
    for k = 1:2:numel(varargin)
        lbl.(varargin{k}) = varargin{k+1};
    end
end

function styleAx(ax, c)
    ax.Color = c.axBg; ax.XColor = c.mut; ax.YColor = c.mut;
    ax.GridColor = [0.55 0.60 0.70]; ax.GridAlpha = 0.25;
    ax.FontName = c.font; ax.FontSize = 10; ax.Box = 'off';
    try, ax.TickLabelInterpreter = 'none'; catch, end %#ok<CTCH>
    try, ax.BackgroundColor = c.panelBg; catch, end %#ok<CTCH>
    try, ax.Toolbar.Visible = 'off'; catch, end %#ok<CTCH>
    try, disableDefaultInteractivity(ax); catch, end %#ok<CTCH>
end

function setTitle(ax, ttl, c)
    title(ax, ttl, 'Color', c.txt, 'FontSize', 11, 'FontWeight', 'bold', 'FontName', c.font, 'Interpreter', 'none');
end

function s = mergeStructs(a, b)
    s = a; f = fieldnames(b);
    for k = 1:numel(f), s.(f{k}) = b.(f{k}); end
end

function [items, data] = profileMenu(nrx, profile, devMode)
    % This checkout's system and every bundle under profiles/ (export_gui_bundle.m).
    items = {sprintf('%d UAV antennas%s', nrx, ternaryTxt(isempty(profile), ' (this checkout)', ''))}; data = {profile};
    if ~isempty(profile), items{1} = sprintf('%d UAV antennas', nrx); end
    b = dir(fullfile(project_root(), 'profiles', 'rx*'));
    for k = 1:numel(b)
        if b(k).isdir && ~strcmp(b(k).name, profile)
            items{end+1} = sprintf('%s UAV antennas', b(k).name(3:end)); data{end+1} = b(k).name; %#ok<AGROW>
        end
    end
    if ~isempty(profile) && devMode, items{end+1} = 'this checkout'; data{end+1} = ''; end
end

function s = ternaryTxt(c, a, b)
    if c, s = a; else, s = b; end
end

function switchProfile(src, current, devMode)
    % Reopen the console on the selected profile (models, parameters, results).
    v = src.Value;
    if strcmp(v, current), return; end
    close(ancestor(src, 'figure'));                % closeApp: video writer and log closed
    if devMode, dv = 'dev'; else, dv = ''; end
    if isempty(v), cd(project_root()); demo_gui('', dv); else, demo_gui(v, dv); end
end

function ok = cleanTableFinite()
    % Every Eb/N0 of the clean reference is finite: clean_ber_ref.m floors a NaN in the table,
    % so the 9 dB value alone does not show it.
    f = 'data/policy_pools.mat'; ok = false;
    if ~isfile(f) || ~ismember('clean_ref', who('-file', f)), return; end
    L = load(f, 'clean_ref'); R = L.clean_ref;
    if ~isstruct(R) || ~all(isfield(R, {'ebno', 'ber_est'})), return; end
    ok = true;
    for k = {'ebno', 'ber', 'ber_est', 'plr_fec'}         % the exporter's list
        if isfield(R, k{1}), ok = ok && all(isfinite(R.(k{1})(:))); end
    end
end

function [mu, sd] = loadNormStats()
    % splits.mat is several GB; only two small vectors are needed (split_norm.m reads them alone).
    % They are cached in a tiny file and re-extracted only when splits.mat is newer.
    src = 'data/splits.mat'; cache = 'data/gui_norm_stats.mat';
    fresh = isfile(cache) && (~isfile(src) || dir(cache).datenum >= dir(src).datenum);   % a profile bundle has no splits.mat
    if ~fresh
        fprintf('  one-time extraction of normalisation stats from splits.mat (slow, next launches skip this)...\n');
        nm = split_norm(src);
        feat_mean = nm.feat_mean; feat_std = nm.feat_std; %#ok<NASGU>
        save(cache, 'feat_mean', 'feat_std');
    end
    N = load(cache, 'feat_mean', 'feat_std');
    mu = N.feat_mean; sd = N.feat_std;
end

function p = loadInitialParams()
    % init_params.m is a SCRIPT that injects "params" into its caller's workspace.
    % It is called from this plain function (a file with no nested functions), so
    % the workspace stays dynamic and the injection works exactly as elsewhere.
    init_params;
    p = load('params.mat').params;
end

function sev = buildSeverityTable()
    % The severity axes of the detector dataset (dataset_levels.m) and of the map.
    sev = struct();
    DL = dataset_levels();
    for t = 1:numel(DL)
        sev.(DL(t).name) = struct('param', DL(t).param, 'levels', DL(t).levels);
    end
    sev.none = struct('param', '', 'levels', []);
end

function [surv, note] = loadSurvReference()
    % The survivability map's reference; note says why there is none ('' when loaded).
    surv = []; note = 'not found';
    f = 'data/survivability_boundary.mat';
    if ~isfile(f), return; end
    try
        L = load(f);
    catch e
        note = sprintf('could not be read (%s)', e.message);
        return
    end
    need = {'grid_data_A', 'grid_data_B', 'ber_clean'};
    miss = need(~isfield(L, need));
    if isempty(miss)
        surv = L; note = '';
    else
        note = sprintf('lacks %s', strjoin(miss, ', '));
    end
end

function warmUp(env)
    dummy_iq = complex(randn(2064,1), randn(2064,1));
    for w = 1:3
        Sxx_dummy = spectrogram(dummy_iq, hann(env.win), env.novlp, env.nfft, env.fs, 'centered'); %#ok<NASGU>
    end
    dspec = dlarray(single(rand(env.img_size,env.img_size,1,1)), 'SSCB');
    dfeat = dlarray(single(rand(1,numel(env.feat_mean)))', 'CB');
    dstate = dlarray(single(rand(env.dqn_agent.numStates,1)), 'CB');
    if canUseGPU, dspec = gpuArray(dspec); dfeat = gpuArray(dfeat); dstate = gpuArray(dstate); end
    for w = 1:10
        predict(env.cnn_net, dspec, dfeat);
        predict(env.dqn_agent.qNetwork, dstate);
    end
    % the detection call of a live cycle (network + unknown-threat score), so the
    % first timed cycle of a session is not a first call
    Xw = single(rand(env.img_size, env.img_size, 1, 1)); Fw = single(rand(numel(env.feat_mean), 1));
    for w = 1:5, detect_scores(env.cnn_net, env.ood, Xw, Fw); end
    if ~isempty(env.core), for w = 1:3, spec_scores(env.core.net, Xw); end, end
    if canUseGPU, wait(gpuDevice); end
end

function restoreParams(p0)
    saveParams(p0);
end

function saveParams(params) %#ok<INUSD>
    % params.mat for build_threat_model.m; a file just written can be held for a
    % moment by another process (virus scan), so a failed write is retried
    for k = 1:10
        try
            save('params.mat', 'params'); return;
        catch ME
            if k == 10, rethrow(ME); end
            pause(0.2);
        end
    end
end

function s = niceName(x)
    s = upper(strrep(x, '_', ' '));
end

function s = threatLabel(x)
    % Menu label of a threat; a combination by short component names.
    if ~contains(x, '+'), s = niceName(x); return; end
    short = containers.Map({'jamming','reactive_jamming','sweeping_jammer','noise_burst','tone_jamming', ...
        'path_loss','spoofing','antenna_fault','airframe_shadowing','benign_interference'}, ...
        {'JAM','REACTIVE','SWEEP','BURST','TONE','PATH LOSS','SPOOF','ANT FAULT','SHADOW','BENIGN'});
    s = strjoin(cellfun(@(t) short(t), strsplit(x, '+'), 'UniformOutput', false), '+');
end

function s = kText(p)
    % Rician K-factor of the link as init_params.m sets it.
    if isfield(p, 'k_random') && p.k_random && isfield(p, 'k_range_db')
        s = sprintf('Rician K %g to %g dB', p.k_range_db);
    else
        s = sprintf('Rician K = %g dB', p.rician_k);
    end
end

function idx = classIdx(env, threat)
    % Detector classes that count as a correct detection of the threat: its components.
    idx = find(ismember(env.class_list, strsplit(threat, '+')))';
end

function clearAx(ax)
    % Removes every child, also those with hidden handles that cla keeps.
    legend(ax, 'off'); delete(allchild(ax)); hold(ax, 'off');
end

%% =====================================================================
%% ===========================  CALLBACKS  ==============================
%% =====================================================================
function matrixEditCallback(src, event)
    r = event.Indices(1); col = event.Indices(2);
    d = src.Data;
    if col == 1
        for k = 3:size(d, 2), d{r, k} = event.NewData; end
    elseif col >= 3
        d{r, 1} = all(cell2mat(d(r, 3:end)));      % keep ALL in sync with the row
    end
    src.Data = d;
end

function speedChanged(src, ~)
    fig = ancestor(src, 'figure'); env = fig.UserData.env; ui = fig.UserData.ui;
    v = src.Value;
    fd = (v/3.6) * env.p0.carrier_freq / env.p0.c_light;
    ui.speedInfo.Text = sprintf('= %.2f m/s   |   max Doppler fd = %.1f Hz', v/3.6, fd);
end

function thrChanging(src, evt)
    fig = ancestor(src, 'figure'); ui = fig.UserData.ui;
    ui.thrLbl.Text = sprintf('Unknown-threat threshold: keep %.0f%% of known frames', evt.Value);
end

function thrChanged(src, ~)
    fig = ancestor(src, 'figure'); ui = fig.UserData.ui;
    ui.thrLbl.Text = sprintf('Unknown-threat threshold: keep %.0f%% of known frames', src.Value);
end

function abortSequence(btn, ~)
    fig = ancestor(btn, 'figure');
    setappdata(fig, 'abortFlag', true);
    btn.Text = 'ABORTING...'; btn.Enable = 'off';
    appLog(fig, 'ABORT SIGNAL SENT - waiting for the current stage to finish...');
end

function refreshKpi(btn, ~)
    fig = ancestor(btn, 'figure');
    loadKpiTab(fig);
    updateSurvMap(fig);
    appLog(fig, 'KPI / survivability results reloaded from disk.');
end

function survChanged(src, ~)
    fig = ancestor(src, 'figure');
    updateSurvMap(fig);
end

function closeApp(fig, ~)
    try
        vw = getappdata(fig, 'videoWriter');
        if ~isempty(vw), close(vw); end
        fid = getappdata(fig, 'logFid');
        if ~isempty(fid) && fid > 0, fclose(fid); end
    catch
    end
    delete(fig);
end

function checkAbort(fig)
    if getappdata(fig, 'abortFlag')
        error('demoGui:aborted', 'Sequence aborted by operator.');
    end
end

function clearHistory(btn, ~)
    fig = ancestor(btn, 'figure'); ui = fig.UserData.ui;
    setappdata(fig, 'history', {});
    ud = ui.histTbl.UserData; ud.rows = cell(0, size(ud.rows, 2)); ui.histTbl.UserData = ud;
    histShow(ui.histTbl);
    updateSessionSummary(fig);
    appLog(fig, 'Session history cleared.');
end

function exportHistory(btn, ~)
    fig = ancestor(btn, 'figure');
    H = getappdata(fig, 'history');
    if isempty(H)
        appLog(fig, 'Export failed: no run history available.');
        return;
    end
    if ~exist('GUI_Results', 'dir'), mkdir('GUI_Results'); end
    baseName = sprintf('GUI_Results/demo_history_%s', datestr(now, 'yyyymmdd_HHMMSS'));
    T = struct2table([H{:}]);
    writetable(T, [baseName '.csv']);
    history = H; %#ok<NASGU>
    save([baseName '.mat'], 'history');
    appLog(fig, sprintf('Exported %d runs to %s (.csv / .mat). The event log is saved per sequence in GUI_Results/demo_session_*.log', ...
        numel(H), baseName));
    appLog(fig, deployedLine(fig.UserData.env));
end

%% =====================================================================
%% =========================  RUN A SEQUENCE  ===========================
%% =====================================================================
function runSequence(btn, ~)
    fig = ancestor(btn, 'figure');
    env = fig.UserData.env; ui = fig.UserData.ui; c = fig.UserData.colors;

    % ---- read the test matrix into an ordered run queue ----
    tbl = ui.matrixTbl.Data;
    queue = {};
    for r = 1:size(tbl, 1)
        for k = 1:numel(env.snr_levels)
            if tbl{r, 2 + k}
                queue(end+1, :) = {env.threats{r}, env.snr_levels(k)}; %#ok<AGROW>
            end
        end
    end
    nRuns = size(queue, 1);
    if nRuns == 0
        appLog(fig, 'ERROR: the test matrix is empty - tick at least one box.');
        return;
    end
    sevLevel = ui.sevDD.Value;
    sevName = ui.sevDD.Items{sevLevel + 1};

    ui.runBtn.Enable = 'off'; ui.abortBtn.Enable = 'on'; ui.abortBtn.Text = 'ABORT';
    ui.epRunBtn.Enable = 'off';
    setappdata(fig, 'abortFlag', false);
    qItems = cell(1, nRuns);
    for q = 1:nRuns
        qItems{q} = sprintf('%2d. %-20s @ %g dB', q, threatLabel(queue{q,1}), queue{q,2});
    end
    ui.queueList.Items = qItems; ui.queueList.FontColor = c.txt;

    if ~exist('GUI_Results', 'dir'), mkdir('GUI_Results'); end
    stamp = datestr(now, 'yyyymmdd_HHMMSS');
    setappdata(fig, 'logFid', fopen(sprintf('GUI_Results/demo_session_%s.log', stamp), 'w'));

    appLog(fig, '--- NEW SEQUENCE ---');
    appLog(fig, deployedLine(env));
    appLog(fig, sprintf('%d run(s) queued | speed %.1f km/h | severity: %s', nRuns, ui.speedSpin.Value, sevName));
    setProgress(fig, 0); ui.progLbl.Text = sprintf('PROGRESS  0 / %d', nRuns);

    if ui.recordChk.Value
        vname = sprintf('GUI_Results/demo_session_%s.mp4', stamp);
        vw = VideoWriter(vname, 'MPEG-4'); vw.FrameRate = 1; open(vw);  % ~3 captures/run (one per state), so 1 fps keeps playback slideshow-paced rather than a blur
        setappdata(fig, 'videoWriter', vw);
        appLog(fig, ['Recording video to ' vname]);
    end

    tSeq = tic;
    for i = 1:nRuns
        if getappdata(fig, 'abortFlag')
            appLog(fig, 'SEQUENCE ABORTED BY OPERATOR.'); break;
        end
        appLog(fig, sprintf('RUN %d/%d: %s @ %g dB', i, nRuns, threatLabel(queue{i,1}), queue{i,2}));
        try
            runOneRun(fig, queue{i,1}, queue{i,2}, sevLevel, tSeq);
        catch ME
            if strcmp(ME.identifier, 'demoGui:aborted')
                appLog(fig, 'SEQUENCE ABORTED BY OPERATOR.');
            else
                appLog(fig, ['ERROR: ' ME.message]);
            end
            break;
        end
        if i < nRuns, ui.queueList.Items = qItems(i+1:end); else, ui.queueList.Items = {'(empty)'}; end
        setProgress(fig, i / nRuns);
        ui.progLbl.Text = sprintf('PROGRESS  %d / %d', i, nRuns);
    end

    vw = getappdata(fig, 'videoWriter');
    if ~isempty(vw)
        close(vw); setappdata(fig, 'videoWriter', []);
        appLog(fig, 'Video recording saved.');
    end
    appLog(fig, 'SEQUENCE FINISHED - back to standby.');
    fid = getappdata(fig, 'logFid');
    if ~isempty(fid) && fid > 0, fclose(fid); end
    setappdata(fig, 'logFid', -1);
    setappdata(fig, 'abortFlag', false);

    ui.queueList.Items = {'(empty)'}; ui.queueList.FontColor = c.mut;
    ui.runBtn.Enable = 'on'; ui.abortBtn.Enable = 'off'; ui.abortBtn.Text = 'ABORT';
    ui.epRunBtn.Enable = 'on';
    setLinkHeader(fig, 'STANDBY', c.mut);
end

%% =====================================================================
%% ============================  ONE RUN  ===============================
%% =====================================================================
function runOneRun(fig, threat, ebno, sevLevel, tSeq)
    data = fig.UserData; env = data.env; ui = data.ui; c = data.colors;
    guard = onCleanup(@() restoreParams(env.p0)); %#ok<NASGU>   % params.mat is ALWAYS restored

    %% ---- settings for this run ----
    v_kmh   = ui.speedSpin.Value;
    thr_pct = ui.thrSlider.Value;
    doRule  = ui.ruleChk.Value;
    fd_hz   = (v_kmh/3.6) * env.p0.carrier_freq / env.p0.c_light;
    info0   = struct('v_kmh', v_kmh, 'fd', fd_hz);

    [p, sevTxt] = scenarioParams(env, threat, sevLevel, v_kmh);
    snr_dB = ebno + 10*log10(p.bits_per_symbol) - 10*log10(p.sps);
    truth_idx = classIdx(env, threat);
    fl = [];                                                       % airframe shadowing: a rolling-in flight (console_flights.m)
    if contains(threat, 'airframe_shadowing')
        [fl, why] = console_flights(p, ebno, v_kmh, randi(2^25), 1);
        if isempty(fl)
            appLog(fig, sprintf('Skipped %s @ %g dB: %s.', threatLabel(threat), ebno, why));
            return;
        end
    end

    refBer = NaN;                                                  % clean-channel BER at this Eb/N0
    if ~isempty(env.surv)
        kref = find(env.surv.SNR_points == ebno, 1);
        if ~isempty(kref), refBer = survRef(env.surv, kref); end
    end

    resetRunViews(fig, 'RUNNING...');
    drawLinkDiagram(fig, 'scenario', threat, '', info0);
    appLog(fig, sprintf('Scenario: %s | severity %s | %.1f km/h (fd %.0f Hz) | Eb/N0 %g dB', ...
        threatLabel(threat), sevTxt, v_kmh, fd_hz, ebno));

    %% ---- 1a. clean lead-in of the same link (monitor reference) ----
    % The monitor's Eb/N0 reference and the path_loss drop gate need
    % cycles of the healthy link; evaluation episodes start clean, so the live
    % run does too. A rolling-in flight's lead-in is the clean link of the same
    % flight up to the frame the airframe enters the line of sight, as the pools'.
    leadF = []; leadB = []; probsL = []; mahaL = []; leadG = []; leadI = []; leadM = [];
    if ~strcmp(threat, 'none')
        if isempty(fl)
            appLog(fig, 'Simulating a clean lead-in of the same link (monitor reference)...');
        else
            appLog(fig, sprintf(['Simulating the clean link of the same flight while the UAV rolls into its turn ' ...
                '(monitor reference), up to frame %d, where the airframe enters the line of sight...'], fl.k));
        end
        pl = p; pl.active_threat = 'none';
        [~, FL] = simRun(env, pl, snr_dB, fl);
        vl = reshape(find(~isnan(FL.ber)), 1, []);
        if ~isempty(fl), vl = vl(vl < fl.k); end
        XL = zeros(env.img_size, env.img_size, 1, numel(vl), 'single'); leadF = zeros(numel(vl), numel(env.feat_mean));
        for i = 1:numel(vl)
            XL(:, :, 1, i) = spec_image(FL.iq{vl(i)}, env.fs, thermal_nv(pl));
            leadF(i, :) = link_features(FL, vl(i), env.temporal_window);
        end
        leadB = FL.ber(vl); leadG = FL.gain_ant(:, vl)'; leadI = FL.idle(:, vl)';   % the idle time before each frame
        leadM = FL.mmse_pred(vl)';                                                   % the predicted MMSE gain (mmse_predict.m)
        leadC = nan(numel(vl), 0); if isfield(FL, 'bch'), leadC = FL.bch(:, vl)'; end   % the antennas' channel records
        FnL = ((leadF - env.feat_mean) ./ env.feat_std)';
        [probsL, mahaL] = detect_scores(env.cnn_net, env.ood, XL, FnL);
        clear XL FnL FL
        updateTimer(fig, tSeq); checkAbort(fig);
    end

    %% ---- 1. real Simulink run of the attacked link ----
    appLog(fig, 'Building Simulink threat model and simulating the link...');
    [out, F] = simRun(env, p, snr_dB, fl);
    updateTimer(fig, tSeq); checkAbort(fig);

    f0 = 1; if ~isempty(fl), f0 = fl.k; end                       % the run's frames from the threat on
    iq_frames = F.iq; ber_f = F.ber; rssi_f = F.rssi; nf = F.nf - f0 + 1;
    i_last = find(~isnan(ber_f), 1, 'last'); if isempty(i_last), i_last = F.nf; end
    raw_feats = link_features(F, i_last, env.temporal_window);
    plr_win = raw_feats(feature_index('plr'));
    iq_before = iq_frames{i_last};
    z_before = combinerSymbols(out, i_last, p);
    ber_before_mean = mean(ber_f(f0:end), 'omitnan');
    appLog(fig, sprintf('Channel: BER %s (mean of %d frames) | RSSI %.2f dB | packets lost (CRC) %.0f%% | %s', ...
        console_fmt(ber_before_mean, '%.2e'), nf, rssi_f(i_last), 100 * plr_win, bitsTxt(ber_before_mean)));

    % Pre-mitigation views (drawn BEFORE the timed decision block)
    drawIQ(fig, z_before, c.red, 'Receiver symbols - before  (4 tight clusters = clean QPSK)');
    tl = struct('ber_b', ber_f(f0:end), 'rssi_b', rssi_f(f0:end), 'ber_d', [], 'rssi_d', [], ...
        'ber_r', [], 'rssi_r', [], 'ref', refBer);
    drawTimeline(fig, tl);
    smartPause(fig, 0.5, tSeq); checkAbort(fig);

    %% ---- 2. decision layer over the frames of the run (policy_decide.m, as evaluated) ----
    [Sxx, Fq, Tq] = spectrogram(iq_before, hann(env.win), env.novlp, env.nfft, env.fs, 'centered');
    Pw_db = 20*log10(abs(Sxx) + eps) - 10*log10(thermal_nv(p) * sum(hann(env.win).^2));   % over the thermal floor of a bin
    vf = reshape(find(~isnan(ber_f)), 1, []); vf = vf(vf >= f0); nv = numel(vf);
    if nv == 0, error('demoGui:noFrames', 'no complete frame in the run'); end
    X = zeros(env.img_size, env.img_size, 1, nv, 'single'); Fr = zeros(nv, numel(env.feat_mean));
    for i = 1:nv
        X(:, :, 1, i) = spec_image(iq_frames{vf(i)}, env.fs, thermal_nv(p));
        Fr(i, :) = link_features(F, vf(i), env.temporal_window);
    end
    Fn = ((Fr - env.feat_mean) ./ env.feat_std)';
    [probsAll, mahaAll] = detect_scores(env.cnn_net, env.ood, X, Fn);
    PPr = env.PP; PPr.maha_thr = mahaThreshold(env, thr_pct);
    dep = env.dep; kindD = console_policy('kind', dep, dep.esc);     % the deployed policy, as train_dqn.m chose it
    PPd = console_policy('settings', dep, PPr, true);                % a rule fallback: its own monitor, the slider's threshold
    cfgD = env.na; cfgR = env.na; memD = []; memR = []; dqn_ms = NaN;
    cfgC = env.na; memC = [];
    optD = console_policy('opt', dep, env.adopt, 'deployed', struct());   % adopted settings; struct() when off
    optR = console_policy('opt', dep, env.adopt, 'rule', struct());
    coreOpt = console_policy('opt', dep, env.adopt, 'core', console_core('policy_opt'));
    for i = 1:size(leadF, 1)                                    % clean lead-in: reference only
        obs = struct('probs', probsL(:, i)', 'unknown', mahaL(i) < PPr.maha_thr, 'maha', mahaL(i), 'feat', leadF(i, :), ...
            'ber', leadB(i), 'gant', leadG(i, :), 'idle', leadI(i, :), 'bch', leadC(i, :), 'mmse_pred', leadM(i));
        [cfgD, memD] = policy_decide(kindD, obs, cfgD, memD, PPd, env.dqn_agent, optD);
        [cfgR, memR] = policy_decide('rule_esc', obs, cfgR, memR, PPr, [], optR);
        [cfgC, memC] = policy_decide('rule_esc', obs, cfgC, memC, PPr, [], coreOpt);
    end
    if cfgD ~= env.na
        appLog(fig, sprintf('False alarm during the clean lead-in: the %s changed configuration before the threat.', dep.name));
    elseif cfgR ~= env.na
        appLog(fig, sprintf('Rule-policy false alarm during the clean lead-in (the %s held no_action).', dep.name));
    end
    if cfgC ~= env.na
        appLog(fig, 'Core-rule false alarm during the clean lead-in.');
    end
    for i = 1:nv
        obs = struct('probs', probsAll(:, i)', 'unknown', mahaAll(i) < PPr.maha_thr, 'maha', mahaAll(i), 'feat', Fr(i, :), ...
            'ber', ber_f(vf(i)), 'gant', F.gain_ant(:, vf(i))', 'idle', F.idle(:, vf(i))', 'bch', F.bch(:, vf(i))', ...
            'mmse_pred', F.mmse_pred(vf(i)));
        t2 = tic;
        [cfgD, memD, dD] = policy_decide(kindD, obs, cfgD, memD, PPd, env.dqn_agent, optD);
        dqn_ms = toc(t2) * 1000;
        [cfgR, memR] = policy_decide('rule_esc', obs, cfgR, memR, PPr, [], optR);
        [cfgC, memC] = policy_decide('rule_esc', obs, cfgC, memC, PPr, [], coreOpt);
    end
    st3 = [];                                                 % the window's frames of the three-state CNN
    state3 = '-';
    if ~isempty(env.core)
        st3 = console_core('state', env.core, X(:, :, 1, max(1, nv - env.core.N + 1):nv));
        state3 = st3.name;
    end
    % One detection cycle as deployed (one frame): a warm-up call at batch size 1,
    % then the median of 5 timed calls (the first call of a new size is not a cycle).
    Xl = X(:, :, 1, nv);
    detect_scores(env.cnn_net, env.ood, Xl, Fn(:, nv));
    tt = zeros(1, 5);
    for k = 1:5
        t1 = tic;
        detect_scores(env.cnn_net, env.ood, Xl, Fn(:, nv));
        if canUseGPU, wait(gpuDevice); end
        tt(k) = toc(t1) * 1000;
    end
    cnn_ms = median(tt);
    total_ms = cnn_ms + dqn_ms;

    probs = probsAll(:, nv);
    [conf, idx] = max(probs);
    top_class = env.class_list{idx};
    sw = [mahaL(:); mahaAll(:)];                              % the monitor's statistic: the last unk_win cycles
    is_unknown = mean(sw(max(1, end - PPr.unk_win + 1):end)) < PPr.maha_thr;
    if is_unknown, cnn_class = 'unknown'; else, cnn_class = top_class; end
    qv = dD.q(:); qv(~isfinite(qv)) = NaN;                    % empty for the rule fallback: it has no Q-values
    aidx = cfgD; action_name = env.action_names{aidx};
    ridx = cfgR; rule_action = env.action_names{ridx};
    core_action = env.action_names{cfgC};
    if isempty(leadF)
        appLog(fig, sprintf('Decision layer over the %d frames of the run (alarm confirmation %d-of-%d, shield, hysteresis)', ...
            nv, confirmOf(env)));
    else
        appLog(fig, sprintf(['Decision layer: %d clean lead-in frames set the link reference, then the %d frames ' ...
            'of the run (alarm confirmation %d-of-%d, shield, hysteresis)'], size(leadF, 1), nv, confirmOf(env)));
    end

    %% ---- 3. show detection + decision ----
    correct = ismember(cnn_class, strsplit(threat, '+'));      % a combination: any of its components
    drawSpec(fig, Pw_db, Fq, Tq, sprintf('Spectrogram - %s @ %g dB', threatLabel(threat), ebno));
    drawProbs(fig, probs, env.class_list, idx, truth_idx, is_unknown);
    drawState3(fig, st3, threat);
    ui.confGauge.Value = min(100, 100 * conf);
    ui.latGauge.Value = min(30, total_ms);
    if is_unknown
        ui.detLbl.Text = sprintf('UNKNOWN THREAT  (best guess %s, %.0f%%)', niceName(top_class), 100*conf);
        ui.detLbl.FontColor = c.amber;
    elseif correct
        ui.detLbl.Text = sprintf('%s   (%.1f%%)  -  CORRECT', niceName(cnn_class), 100*conf);
        ui.detLbl.FontColor = c.green;
    else
        ui.detLbl.Text = sprintf('%s   (%.1f%%)  -  TRUE: %s', niceName(cnn_class), 100*conf, threatLabel(threat));
        ui.detLbl.FontColor = c.red;
    end
    appLog(fig, sprintf('CNN: %s (%.1f%%) | decision latency %.2f ms (CNN %.2f + %s %.2f)', ...
        niceName(cnn_class), 100*conf, total_ms, cnn_ms, dep.name, dqn_ms));
    drawLinkDiagram(fig, 'detected', threat, cnn_class, ...
        struct('v_kmh', v_kmh, 'fd', fd_hz, 'conf', conf, 'correct', correct, 'unknown', is_unknown));
    drawQ(fig, qv, aidx, ridx);
    agree = strcmp(action_name, rule_action);
    if agree, agTxt = 'AGREE'; else, agTxt = 'DIFFER'; end
    agC = ternaryStr(strcmp(core_action, action_name), 'AGREES WITH', 'DIFFERS FROM');
    dn = upper(dep.name);
    ui.decLbl.Text = {sprintf('%s -> %s', dn, niceName(action_name)), ...
                      sprintf('RULE -> %s   [%s]', niceName(rule_action), agTxt), ...
                      sprintf('CORE -> %s   [%s %s]', niceName(core_action), agC, dn)};
    appLog(fig, sprintf('%s: %s | RULE: %s (%s) | CORE RULE: %s (%s %s)', dn, niceName(action_name), niceName(rule_action), ...
        agTxt, niceName(core_action), agC, dn));
    smartPause(fig, 0.7, tSeq); checkAbort(fig);

    %% ---- 4. real mitigation simulations (deployed policy's choice, and rule choice if different) ----
    drawLinkDiagram(fig, 'mitigating', threat, action_name, struct('v_kmh', v_kmh, 'fd', fd_hz));
    Rd = []; Rr = [];
    dqnNone = strcmp(action_name, 'no_action');
    ruleNone = strcmp(rule_action, 'no_action');
    if ~dqnNone
        appLog(fig, sprintf('Applying %s countermeasure (%s) and re-simulating the link...', dn, niceName(action_name)));
        Rd = applyMitigation(env, p, threat, action_name, snr_dB, fl);
        updateTimer(fig, tSeq); checkAbort(fig);
    else
        appLog(fig, sprintf('%s chose NO ACTION - monitoring the link.', dn));
    end
    if doRule && ~ruleNone
        if strcmp(rule_action, action_name)
            Rr = Rd;
        else
            appLog(fig, sprintf('Re-simulating with the rule-based choice (%s) for comparison...', niceName(rule_action)));
            Rr = applyMitigation(env, p, threat, rule_action, snr_dB, fl);
            updateTimer(fig, tSeq); checkAbort(fig);
        end
    end

    ber_dqn  = ber_before_mean; if ~isempty(Rd), ber_dqn  = Rd.ber_mean; end
    ber_rule = ber_before_mean; if ~isempty(Rr), ber_rule = Rr.ber_mean; end
    if isfinite(refBer)
        recOf = @(b) recovery_vs_clean(ber_before_mean, b, refBer);   % KPI #2: vs the clean link
    else
        recOf = @(b) 100 * (ber_before_mean - b) / max(ber_before_mean, eps);
    end
    if dqnNone && (ruleNone || ~doRule), rec_dqn = NaN; else, rec_dqn = recOf(ber_dqn); end
    if ~doRule || (dqnNone && ruleNone), rec_rule = NaN; else, rec_rule = recOf(ber_rule); end

    %% ---- 5. outcome views ----
    if ~isempty(Rd)
        drawIQ(fig, Rd.z, c.green, sprintf('Receiver symbols - after the %s response', dep.name));
    else
        drawIQ(fig, z_before, c.red, 'Receiver symbols - no response applied');
    end
    if ~isempty(Rd), tl.ber_d = Rd.ber_f; tl.rssi_d = Rd.rssi_f; end
    if ~isempty(Rr) && ~strcmp(rule_action, action_name), tl.ber_r = Rr.ber_f; tl.rssi_r = Rr.rssi_f; end
    drawTimeline(fig, tl);

    [verdict, vcol, vstat, notDeg] = verdictFor(env, c, ebno, ber_dqn, action_name, ber_before_mean);
    names = {'NO ACTION', dn}; vals = [ber_before_mean, ber_dqn]; cols = [c.red; c.green];
    if doRule
        names{end+1} = 'RULE'; vals(end+1) = ber_rule; cols = [cols; c.purp]; %#ok<AGROW>
    end
    drawOutcome(fig, vals, names, cols);

    [~, ~, cmD] = apply_countermeasure(p, threat, action_name);
    goodput = sprintf('%s cost: data rate x%.2f | spectrum x%d', dn, cmD.goodput_factor, cmD.bw_factor);
    lines = {outLine('Errors before', ber_before_mean, NaN), outLine(sprintf('After %-7s', dep.name), ber_dqn, rec_dqn)};
    if doRule, lines{end+1} = outLine('After rule   ', ber_rule, rec_rule); else, lines{end+1} = '(rule comparison off)'; end
    lines{end+1} = goodput;
    ui.outLbl.Text = lines;
    ui.outLbl.Tooltip = {'Errors before vs after each policy, how much of the damage was', ...
        'undone, and what the deployed policy''s response costs while active (data rate, spectrum).', ...
        ['Effect: ' cmD.effect]};
    if ~dqnNone, appLog(fig, [dn ' response effect: ' cmD.effect]); end
    bottom = flightLine(vstat, dqnNone, threat, notDeg);
    ui.verdictLbl.Text = {verdict, bottom}; ui.verdictLbl.FontColor = vcol;
    threatRemains = (vstat == 3) && ~ismember(threat, {'none','benign_interference'});
    drawLinkDiagram(fig, 'resolved', threat, action_name, struct('v_kmh', v_kmh, 'fd', fd_hz, ...
        'verdict', verdict, 'color', vcol, 'threatRemains', threatRemains));
    if isnan(rec_dqn)
        appLog(fig, sprintf('Outcome: no countermeasure applied - %s', verdict));
    else
        appLog(fig, sprintf('Outcome: BER %.2e -> %.2e (%.1f%% recovered) - %s', ber_before_mean, ber_dqn, rec_dqn, verdict));
    end
    appLog(fig, bottom);
    smartPause(fig, 0.9, tSeq);

    %% ---- 6. log the run ----
    if is_unknown, detShown = ['UNKNOWN (' top_class ')']; else, detShown = cnn_class; end
    if correct, ok = 'PASS'; elseif is_unknown, ok = 'UNKNOWN'; else, ok = 'FAIL'; end
    if doRule, ruleShown = rule_action; else, ruleShown = '-'; end
    H = getappdata(fig, 'history');
    n = numel(H) + 1;
    entry = struct('run', n, 'timestamp', datestr(now), 'threat', threat, 'snr_dB', ebno, ...
        'speed_kmh', v_kmh, 'fd_hz', fd_hz, 'severity', sevTxt, ...
        'cnn_detected', cnn_class, 'cnn_top_guess', top_class, 'cnn_confidence', conf, ...
        'cnn_correct', correct, 'unknown', is_unknown, ...
        'dqn_action', action_name, 'rule_action', rule_action, 'agree', agree, 'deployed', dep.kind, ...
        'core_action', core_action, 'state3', state3, ...
        'ber_before', ber_before_mean, 'ber_after_dqn', ber_dqn, 'ber_after_rule', ber_rule, ...
        'ber_clean_ref', refBer, 'rec_dqn', rec_dqn, 'rec_rule', rec_rule, ...
        'verdict', verdict, 'verdict_status', vstat, ...
        'cnn_latency_ms', cnn_ms, 'dqn_latency_ms', dqn_ms, 'decision_latency_ms', total_ms);
    H{end+1} = entry; setappdata(fig, 'history', H);
    ud = ui.histTbl.UserData;
    ud.rows = [ud.rows; { n, threatLabel(threat), sprintf('%g dB', ebno), ...
        sprintf('%.1f', v_kmh), sevTxt, [niceName(detShown) ' [' ok ']'], sprintf('%.0f%%', 100*conf), ...
        niceName(action_name), niceName(ruleShown), pctStr(rec_dqn), pctStr(rec_rule), verdict, ...
        sprintf('%.1f', total_ms) }];
    ui.histTbl.UserData = ud; histShow(ui.histTbl);
    setappdata(fig, 'lastRun', struct('threat', threat, 'level', sevLevel, 'snr', ebno, 'status', vstat));
    updateSessionSummary(fig);
    updateSurvMap(fig);
end

function [p, sevTxt, fd_hz] = scenarioParams(env, threat, sevLevel, v_kmh)
    % Link parameters of one scenario, single or combined threat (console_scenario.m).
    [p, sevTxt, fd_hz] = console_scenario(env.p0, env.sev, threat, sevLevel, v_kmh);
end

function z = combinerSymbols(out, f, p)
    % Symbol-spaced combiner output of frame f, scaled to unit power (QPSK points at +-0.71).
    zc = squeeze(out.get('Rx_Z')); if isvector(zc), zc = zc(:); end
    z = zc(:, min(f, size(zc, 2)));
    if f == 1, z = z(p.filter_span + 1:end); end            % filter transient of the first frame
    z = z / max(sqrt(mean(abs(z).^2)), eps);
end

function s = pctStr(x)
    s = console_fmt(x, '%.1f%%');
end

function s = outLine(lbl, ber, rec)
    if isnan(rec), s = sprintf('%s: %s', lbl, console_fmt(ber, '%.2e'));
    else,          s = sprintf('%s: %s   (%s recovered)', lbl, console_fmt(ber, '%.2e'), console_fmt(rec, '%.1f%%')); end
end

function R = applyMitigation(env, p, threat, action_name, snr_dB, fl)
    % Real second simulation of the link with the countermeasure applied to the
    % TRUE threat (same physics as training and evaluation, apply_countermeasure.m);
    % a rolling-in flight is flown again and read from the frame of its event.
    [p2, g_db] = apply_countermeasure(p, threat, action_name);
    [out2, F2] = simRun(env, p2, snr_dB + g_db, fl);
    f0 = 1; if ~isempty(fl), f0 = fl.k; end
    i2 = find(~isnan(F2.ber), 1, 'last'); if isempty(i2), i2 = F2.nf; end
    R = struct('iq', F2.iq{i2}, 'z', combinerSymbols(out2, i2, p2), 'ber_f', F2.ber(f0:end), 'rssi_f', F2.rssi(f0:end), ...
        'ber_mean', mean(F2.ber(f0:end), 'omitnan'));
end

function [out, F] = simRun(env, p, snr_dB, fl)
    % One simulated run of the scenario's link at snr_dB: a flight of the build's own
    % seed, or the rolling-in flight fl (console_flights.m), the same flight for every
    % build that flies it.
    saveParams(p);
    build_threat_model;
    set_link_snr(env.modelName, snr_dB, p);
    if isempty(fl)
        out = sim(env.modelName);
    else
        link_seed(env.modelName, fl.seed(1), p.fd_max, fl.geo);
        out = sim(env.modelName, 'StopTime', fl.stop);
    end
    F = extract_closed_loop_frames(out, p, env.delay_bits);
    disk_guard;
end

function cf = confirmOf(env)
    % Alarm confirmation m-of-n of the decision layer (policy_monitor.m), as deployed.
    cf = env.DC.confirm; if isfield(env.PPdep, 'confirm') && ~isempty(env.PPdep.confirm), cf = env.PPdep.confirm; end
end

function s = deployedText(dep)
    % The policy the console runs, for the start-up line.
    s = dep.text;
    if ~dep.recorded
        s = [s ' (data/trained_dqn.mat records no deployed policy: assumed)'];
    end
end

function s = deployedLine(env)
    % The deployed policy and, when the bundle adopts settings, the adopted line, for the session log.
    s = sprintf('deployed policy: %s', env.dep.text);
    a = console_policy('adopt_line', env.adopt);
    if ~isempty(a), s = [s ' | ' a]; end
end

function dc = dropConfirmOf(env)
    % The drop alarm's own confirmation [k n] of the deployed policy (policy_monitor.m); [] when none.
    dc = [];
    if isfield(env.PPdep, 'confirm_drop') && ~isempty(env.PPdep.confirm_drop), dc = env.PPdep.confirm_drop; end
end

function s = confirmText(env)
    % The monitor's two confirmations of the deployed policy, named: the class alarm and, when set, the drop alarm's own.
    s = sprintf('class alarm confirmation %d-of-%d', confirmOf(env));
    dc = dropConfirmOf(env);
    if ~isempty(dc), s = sprintf('%s, drop alarm confirmation %d-of-%d', s, dc(1), dc(2)); end
end

function s = polNames(env, p)
    % Display names of the console's policies ('dqn' is the deployed policy); a cell array in, a cell array out.
    if iscell(p), s = cellfun(@(q) polNames(env, q), p, 'UniformOutput', false); return; end
    if strcmp(p, 'dqn'), s = upper(env.dep.name); else, s = upper(p); end
end

function r = survRef(surv, k)
    % Clean-link reference of the survivability map, floored at the smallest BER the runs resolve.
    if isfield(surv, 'ber_ref'), r = surv.ber_ref(k); else, r = max(surv.ber_clean(k), 1e-4); end
end

function t = mahaThreshold(env, retain_pct)
    % Mahalanobis threshold keeping retain_pct % of the known validation frames.
    v = env.maha_val;
    t = v(max(1, ceil((1 - retain_pct / 100) * numel(v))));
end

function [txt, col, status, notDeg] = verdictFor(env, c, ebno, ber_final, action_name, ber_before)
    % Classify the FINAL link state with the same criteria as the survivability
    % map (proposal deliverable #7): BER relative to the clean channel. notDeg: the
    % link was within the restoration bound before any response.
    status = 0; notDeg = false; col = c.mut;
    txt = 'VERDICT N/A (no survivability reference - run map_survivability_boundary)';
    if isempty(env.surv), return; end
    k = find(env.surv.SNR_points == ebno, 1);
    if isempty(k), return; end
    ratio = ber_final / survRef(env.surv, k);
    ratio0 = ber_before / survRef(env.surv, k);
    notDeg = ratio0 <= env.surv.RATIO_RECOVERABLE;
    if ratio <= env.surv.RATIO_RECOVERABLE, status = 1;
    elseif ratio <= env.surv.RATIO_MARGINAL, status = 2;
    else, status = 3; end
    noAct = strcmp(action_name, 'no_action');
    switch status
        case 1
            col = c.green;
            if notDeg && noAct      % no response: the final link is the starting one
                txt = sprintf('NOT DEGRADED - no action needed  (BER = %s clean)', ratioTxt(ratio));
            elseif notDeg
                txt = sprintf('NOT DEGRADED - response not needed  (BER %s -> %s clean)', ratioTxt(ratio0), ratioTxt(ratio));
            else
                txt = sprintf('RECOVERABLE - link restored  (BER %s -> %s clean)', ratioTxt(ratio0), ratioTxt(ratio));
            end
        case 2
            col = c.amber;
            if noAct, txt = sprintf('DEGRADED - no action taken  (BER = %s clean)', ratioTxt(ratio));
            else,     txt = sprintf('MARGINAL - partially restored  (BER %s -> %s clean)', ratioTxt(ratio0), ratioTxt(ratio)); end
        otherwise
            col = c.red;
            if noAct, txt = sprintf('UNMITIGATED - link degraded  (BER = %s clean)', ratioTxt(ratio));
            else,     txt = sprintf('NON-RECOVERABLE - countermeasure insufficient  (BER %s -> %s clean)', ratioTxt(ratio0), ratioTxt(ratio)); end
    end
end

function s = ratioTxt(r)
    % BER over the clean reference, readable for small and large values.
    if r < 10, s = sprintf('%.2gx', r); else, s = sprintf('%.0fx', r); end
end

%% =====================================================================
%% ============================  VIEW HELPERS  ==========================
%% =====================================================================
function resetRunViews(fig, msg)
    data = fig.UserData; ui = data.ui; c = data.colors;
    axs = {ui.specAx, ui.iqAx, ui.berAx, ui.rssiAx, ui.probAx, ui.qAx, ui.outAx};
    for k = 1:numel(axs), clearAx(axs{k}); end
    setTitle(ui.specAx, 'Spectrogram', c); setTitle(ui.iqAx, 'Receiver symbols', c);
    ui.confGauge.Value = 0; ui.latGauge.Value = 0;
    ui.detLbl.Text = '-'; ui.detLbl.FontColor = c.txt;
    ui.decLbl.Text = {'-'}; ui.outLbl.Text = {'-'};
    clearAx(ui.stateAx); ui.stateLbl.Text = 'three-state CNN: awaiting a run'; ui.stateLbl.FontColor = c.mut;
    ui.verdictLbl.Text = msg;
    if strcmp(msg, 'RUNNING...'), ui.verdictLbl.FontColor = c.accent; else, ui.verdictLbl.FontColor = c.mut; end
end

function setProgress(fig, frac)
    data = fig.UserData; ax = data.ui.progAx; c = data.colors;
    cla(ax);
    if frac > 0
        patch(ax, [0 frac frac 0], [0 0 1 1], c.green, 'EdgeColor', 'none');
    end
    ax.XLim = [0 1]; ax.YLim = [0 1];
end

function drawSpec(fig, Pw_db, Fq, Tq, ttl)
    data = fig.UserData; ax = data.ui.specAx; c = data.colors;
    cla(ax);
    imagesc(ax, Tq * 1e3, Fq / 1e6, Pw_db);
    ax.YDir = 'normal'; ax.CLim = [data.env.db_lo data.env.db_hi];
    colormap(ax, 'turbo');
    xlabel(ax, 'Time (ms)', 'Color', c.mut); ylabel(ax, 'Frequency (MHz)', 'Color', c.mut);
    axis(ax, 'tight');
    setTitle(ax, ttl, c);
end

function drawIQ(fig, z, colr, ttl)
    % Combiner output of one frame, one point per symbol, unit power.
    data = fig.UserData; ax = data.ui.iqAx; c = data.colors;
    clearAx(ax);
    scatter(ax, real(z), imag(z), 12, colr, 'filled', 'MarkerFaceAlpha', 0.5);
    L = 2; ax.XLim = [-L L]; ax.YLim = [-L L]; grid(ax, 'on');
    xlabel(ax, 'In-phase', 'Color', c.mut); ylabel(ax, 'Quadrature', 'Color', c.mut);
    setTitle(ax, ttl, c);
end

function txt = flightLine(status, noAct, threat, notDeg)
    % One plain sentence for the operator: what this outcome means for the flight.
    benign = ismember(threat, {'none', 'benign_interference'});
    if nargin < 4, notDeg = false; end
    if status == 1 && notDeg && ~noAct
        txt = 'Bottom line: the link was never degraded - flight continues; the response was a precaution.';
        return;
    end
    switch status
        case 1
            if noAct && benign, txt = 'Bottom line: link healthy - flight continues, nothing was spent.';
            elseif noAct,       txt = 'Bottom line: the link rode it out - flight continues, no response needed.';
            else,               txt = 'Bottom line: commands reach the UAV again - flight continues.'; end
        case 2
            txt = 'Bottom line: commands still get through with less margin - fly conservatively.';
        case 3
            if noAct, txt = 'Bottom line: the UAV may miss commands and no response was applied - operator decision needed.';
            else,     txt = 'Bottom line: the UAV may miss commands even after the response - shorten range or return home.'; end
        otherwise
            txt = '';
    end
end

function t = bitsTxt(ber)
    % Plain meaning of a BER for the operator.
    if ~isfinite(ber), t = 'BER not measured';
    elseif ber <= 0, t = 'no command-bit errors measured';
    elseif ber >= 0.01, t = sprintf('~%.0f%% of command bits corrupted', 100 * ber);
    elseif ber >= 1e-4, t = sprintf('~%.2f%% of command bits corrupted', 100 * ber);
    else, t = 'almost no command-bit errors'; end
end

function drawProbs(fig, probs, classes, idx, truth_idx, isUnknown)
    data = fig.UserData; ax = data.ui.probAx; c = data.colors;
    cla(ax); n = numel(probs);
    b = barh(ax, 1:n, 100 * probs, 'FaceColor', 'flat');
    cd = repmat([0.36 0.40 0.48], n, 1);
    if isUnknown, cd(idx, :) = c.amber; else, cd(idx, :) = c.accent; end
    b.CData = cd;
    ax.YDir = 'reverse'; ax.YTick = 1:n;
    ax.YTickLabel = cellfun(@(x) strrep(x, '_', ' '), classes(:)', 'UniformOutput', false);
    ax.TickLabelInterpreter = 'none'; ax.FontSize = 9;
    ax.XLim = [0 135]; ax.XTick = [0 25 50 75 100];
    for k = 1:n
        isTruth = ismember(k, truth_idx);
        if probs(k) >= 0.005 || isTruth
            lab = sprintf('%.1f%%', 100 * probs(k));
            if isTruth, lab = [lab '  <- truth']; end %#ok<AGROW>
            text(ax, 100 * probs(k) + 2, k, lab, 'Color', c.txt, 'FontSize', 8, 'FontName', c.font);
        end
    end
    setTitle(ax, 'What the detector sees: probability per threat (%)', c);
end

function drawState3(fig, st, threat)
    % The three link states of the B3c CNN over its window; the true state when the threat is one of them.
    data = fig.UserData; ui = data.ui; c = data.colors; env = data.env;
    ax = ui.stateAx; clearAx(ax);
    if isempty(st)
        ui.stateLbl.Text = {'three-state CNN not in this bundle', '(data/core_cnn_model.mat)'};
        ui.stateLbl.FontColor = c.mut;
        return;
    end
    n = numel(st.win);
    b = barh(ax, 1:n, 100 * st.win, 'FaceColor', 'flat');
    cd = repmat([0.36 0.40 0.48], n, 1); cd(st.idx, :) = c.accent; b.CData = cd;
    ax.YDir = 'reverse'; ax.YTick = 1:n; ax.YTickLabel = env.core.names; ax.TickLabelInterpreter = 'none';
    ax.FontSize = 9; ax.XLim = [0 135]; ax.XTick = [0 25 50 75 100];
    for k = 1:n
        text(ax, 100 * st.win(k) + 2, k, sprintf('%.1f%%', 100 * st.win(k)), 'Color', c.txt, 'FontSize', 8, 'FontName', c.font);
    end
    tk = console_core('truth', env.core, threat);
    col = c.txt; tail = '  (threat outside the three states)';
    if tk > 0 && st.idx == tk
        col = c.green; tail = '  -  CORRECT';
    elseif tk > 0
        col = c.red; tail = sprintf('  -  TRUE: %s', env.core.names{tk});
    end
    ui.stateLbl.Text = {sprintf('%s  (%.0f%%)%s', upper(st.name), 100 * st.win(st.idx), tail), ...
        sprintf('last %d frame(s) of the run, window N = %d', st.n, st.N)};
    ui.stateLbl.FontColor = col;
end

function drawQ(fig, qv, aidx, ridx)
    % The best responses the shield allows this cycle, highest on top; masked
    % configurations (NaN) are left out. The rule's choice is added when allowed.
    data = fig.UserData; ax = data.ui.qAx; c = data.colors;
    TOP = 8;
    ok = find(isfinite(qv(:)))';
    if isempty(ok)                                           % the rule fallback is deployed: no Q-values to show
        cla(ax); ax.XLim = [0 1]; ax.YLim = [0 1]; ax.XTick = []; ax.YTick = [];
        text(ax, 0.5, 0.5, {sprintf('The deployed policy is the %s:', data.env.dep.name), 'it has no Q-values.', ...
            ['Choice: ' actionLabel(data.env.action_names{aidx})]}, 'Color', c.txt, 'FontSize', 10, 'FontName', c.font, ...
            'HorizontalAlignment', 'center', 'VerticalAlignment', 'middle', 'Interpreter', 'none');
        setTitle(ax, 'Deployed policy: rule + escalation, no scores', c);
        ax.TitleHorizontalAlignment = 'right';
        return;
    end
    [~, o] = sort(qv(ok), 'descend');
    show = ok(o(1:min(TOP, end)));
    if ridx > 0 && isfinite(qv(ridx)) && ~ismember(ridx, show), show(end+1) = ridx; end
    show = fliplr(show); n = numel(show); v = qv(show); v = v(:)';
    cla(ax); ax.XTickMode = 'auto'; hold(ax, 'on');
    b = barh(ax, 1:n, v, 'FaceColor', 'flat');
    cd = repmat([0.36 0.40 0.48], n, 1); cd(show == aidx, :) = repmat(c.accent, nnz(show == aidx), 1); b.CData = cd;
    span = max(v) - min(v) + 1;
    lo = min(0, min(v) - 0.1 * span);
    for k = 1:n
        text(ax, v(k), k, sprintf(' %.1f', v(k)), 'Color', c.txt, 'FontSize', 8, 'FontName', c.font, ...
            'VerticalAlignment', 'middle');
    end
    kr = find(show == ridx, 1);
    if ~isempty(kr)
        plot(ax, lo + 0.03 * span, kr, '>', 'MarkerSize', 9, 'MarkerFaceColor', c.purp, 'MarkerEdgeColor', 'w');
    end
    hold(ax, 'off');
    names = cellfun(@actionLabel, data.env.action_names, 'UniformOutput', false);
    ax.YTick = 1:n; ax.YTickLabel = names(show); ax.FontSize = 8;
    ax.YLim = [0.4 n + 0.6]; ax.XLim = [lo, max(v) + 0.25 * span];
    grid(ax, 'on');
    setTitle(ax, sprintf('Scores: best %d of %d allowed (blue %s, > rule)', min(TOP, numel(ok)), numel(ok), data.env.dep.name), c);
    ax.TitleHorizontalAlignment = 'right';                   % long tick labels leave the room on the left
end

function drawOutcome(fig, vals, names, cols)
    data = fig.UserData; ax = data.ui.outAx; c = data.colors; fl = data.env.ber_floor;
    cla(ax); hold(ax, 'on');
    n = numel(vals); vp = max(vals, fl);
    b = bar(ax, 1:n, vp, 'FaceColor', 'flat'); b.CData = cols;
    for k = 1:n
        text(ax, k, vp(k), sprintf('%.2e', vals(k)), 'Color', c.txt, 'FontSize', 9, ...
            'HorizontalAlignment', 'center', 'VerticalAlignment', 'bottom', 'FontName', c.font);
    end
    hold(ax, 'off');
    ax.YScale = 'log'; ax.XTick = 1:n; ax.XTickLabel = names; ax.XLim = [0.4 n + 0.6];
    ax.YLim = [fl * 0.6, 3]; grid(ax, 'on');
    setTitle(ax, 'Command-bit errors, before vs after  (log scale, lower = better)', c);
end

function drawTimeline(fig, tl)
    data = fig.UserData; ui = data.ui; c = data.colors; env = data.env;
    fl = env.ber_floor;
    ms_per_frame = env.p0.frame_duration * 1e3;

    % ---------- BER ----------
    ax = ui.berAx; clearAx(ax); hold(ax, 'on');
    nb = numel(tl.ber_b); h = gobjects(0); nm = {};
    h(end+1) = plot(ax, 1:nb, floorBer(tl.ber_b, fl), '-o', 'Color', c.red, 'LineWidth', 1.8, ...
        'MarkerSize', 4, 'MarkerFaceColor', c.red); nm{end+1} = 'Before (no action)'; %#ok<AGROW>
    xmax = nb;
    if ~isempty(tl.ber_d)
        xa = nb + (1:numel(tl.ber_d));
        h(end+1) = plot(ax, xa, floorBer(tl.ber_d, fl), '-o', 'Color', c.green, 'LineWidth', 1.8, ...
            'MarkerSize', 4, 'MarkerFaceColor', c.green); nm{end+1} = ['After - ' env.dep.name]; %#ok<AGROW>
        xmax = max(xmax, xa(end));
    end
    if ~isempty(tl.ber_r)
        xr = nb + (1:numel(tl.ber_r));
        h(end+1) = plot(ax, xr, floorBer(tl.ber_r, fl), '--s', 'Color', c.purp, 'LineWidth', 1.5, ...
            'MarkerSize', 4, 'MarkerFaceColor', c.purp); nm{end+1} = 'After - RULE'; %#ok<AGROW>
        xmax = max(xmax, xr(end));
    end
    if xmax > nb
        xline(ax, nb + 0.5, '--', 'Color', c.amber, 'LineWidth', 1.2);
    end
    if ~isnan(tl.ref) && tl.ref > 0
        rv = max(tl.ref, fl);
        h(end+1) = plot(ax, [0.5, max(xmax, 2) + 0.5], [rv rv], ':', 'Color', c.cyan, 'LineWidth', 1.4); %#ok<AGROW>
        nm{end+1} = 'Clean channel'; %#ok<AGROW>
    end
    hold(ax, 'off');
    ax.YScale = 'log'; ax.YLim = [fl * 0.6, 1]; ax.XLim = [0.5 max(xmax, 2) + 0.5]; grid(ax, 'on');
    xlabel(ax, sprintf('Frame index (1 frame = %.2f ms)', ms_per_frame), 'Color', c.mut);
    ylabel(ax, 'BER', 'Color', c.mut);
    legend(ax, h, nm, 'Location', 'northeast', 'TextColor', c.txt, 'Color', c.panelBg, ...
        'EdgeColor', c.mut, 'FontSize', 9);
    setTitle(ax, 'Bit errors per frame  (amber line = response applied; a drop after it = the response works)', c);

    % ---------- RSSI ----------
    ax = ui.rssiAx; clearAx(ax); hold(ax, 'on');
    plot(ax, 1:nb, tl.rssi_b, '-o', 'Color', c.red, 'LineWidth', 1.6, 'MarkerSize', 3, 'MarkerFaceColor', c.red);
    if ~isempty(tl.rssi_d)
        plot(ax, nb + (1:numel(tl.rssi_d)), tl.rssi_d, '-o', 'Color', c.green, 'LineWidth', 1.6, ...
            'MarkerSize', 3, 'MarkerFaceColor', c.green);
    end
    if ~isempty(tl.rssi_r)
        plot(ax, nb + (1:numel(tl.rssi_r)), tl.rssi_r, '--s', 'Color', c.purp, 'LineWidth', 1.4, 'MarkerSize', 3);
    end
    if xmax > nb, xline(ax, nb + 0.5, '--', 'Color', c.amber, 'LineWidth', 1.2); end
    hold(ax, 'off');
    ax.XLim = [0.5 max(xmax, 2) + 0.5]; grid(ax, 'on');
    xlabel(ax, 'Frame index', 'Color', c.mut); ylabel(ax, 'RSSI (dB)', 'Color', c.mut);
    setTitle(ax, 'Received signal strength per frame (dB)', c);
end

function v = floorBer(v, fl)
    v(v < fl) = fl;          % NaN stays NaN (gap in the plot)
end

%% ---------------------- link diagram ----------------------
function drawLinkDiagram(fig, state, scen, det, info)
    data = fig.UserData; c = data.colors; ax = data.ui.linkAx;
    cla(ax); hold(ax, 'on'); ax.XLim = [0 16]; ax.YLim = [0 3];
    hostile = ~ismember(scen, {'none','benign_interference',''});
    xg = 1.6; yg = 1.95; xu = 13.0; yu = 1.55;
    if ismember('path_loss', strsplit(scen, '+')) && ~strcmp(state, 'idle'), xu = 14.4; end

    % ----- state -> colours / message -----
    hdrState = 'idle';
    switch state
        case 'idle'
            lc = c.mut; ls = ':'; msg = 'STANDBY - AWAITING COMMAND'; mc = c.mut;
        case 'scenario'
            if hostile
                lc = c.red; ls = '--'; hdrState = 'attack';
            elseif strcmp(scen, 'benign_interference')
                lc = c.accent; ls = '-'; hdrState = 'benign';
            else
                lc = c.green; ls = '-'; hdrState = 'nominal';
            end
            mc = lc; msg = ['SCENARIO INJECTED (ground truth): ' threatLabel(scen)];
        case 'detected'
            lc = c.amber; ls = '--'; hdrState = 'attack';
            if strcmp(scen, 'benign_interference')
                lc = c.accent; ls = '-'; hdrState = 'benign';
            elseif strcmp(scen, 'none')
                lc = c.green; ls = '-'; hdrState = 'nominal';
            end
            if isfield(info, 'unknown') && info.unknown
                mc = c.amber; msg = sprintf('CNN: UNKNOWN THREAT  (%.0f%%)', 100*info.conf);
            elseif isfield(info, 'correct') && info.correct
                mc = c.green; msg = sprintf('CNN DETECTED: %s  (%.1f%%)', niceName(det), 100*info.conf);
            else
                mc = c.red; msg = sprintf('CNN DETECTED: %s  (%.1f%%) - MISMATCH', niceName(det), 100*info.conf);
            end
        case 'mitigating'
            lc = c.amber; ls = '--'; hdrState = 'recovering'; mc = c.amber;
            msg = ['DRL COUNTERMEASURE: ' niceName(det)];
        case 'resolved'
            lc = info.color; ls = '-'; mc = info.color; msg = info.verdict;
            hdrState = 'resolved';
        otherwise
            lc = c.mut; ls = ':'; msg = ''; mc = c.mut;
    end

    % ----- endpoints -----
    drawGCS(ax, xg, c);
    comps = strsplit(scen, '+');
    faulty = ismember('antenna_fault', comps) && any(strcmp(state, {'scenario','detected','mitigating'}));
    drawUAV(ax, xu, yu, c, faulty);

    % ----- main link -----
    plot(ax, [xg xu], [yg yu], ls, 'Color', lc, 'LineWidth', 3);
    xm = (xg + xu) / 2; ym = (yg + yu) / 2;

    % ----- threat overlay -----
    showThreat = any(strcmp(state, {'scenario','detected','mitigating'})) || ...
        (strcmp(state, 'resolved') && isfield(info, 'threatRemains') && info.threatRemains);
    if showThreat                                       % a combination: its components side by side
        dx = 3.4 * ((1:numel(comps)) - (numel(comps) + 1) / 2);
        for i = 1:numel(comps), drawThreat(ax, comps{i}, xm + dx(i), ym, xg, yg, xu, yu, c); end
    end

    % ----- countermeasure overlay -----
    if strcmp(state, 'mitigating'), drawCountermeasure(ax, det, xg, yg, xu, yu, c); end

    text(ax, 8, 2.72, msg, 'Color', mc, 'FontWeight', 'bold', 'FontSize', 13, ...
        'HorizontalAlignment', 'center', 'FontName', c.font, 'Interpreter', 'none');
    if isfield(info, 'v_kmh')
        text(ax, 15.85, 0.18, sprintf('v = %.1f km/h  |  fd = %.0f Hz', info.v_kmh, info.fd), ...
            'Color', c.cyan, 'FontSize', 10, 'HorizontalAlignment', 'right', 'FontName', c.mono);
    end
    hold(ax, 'off');

    % ----- header lamp -----
    switch hdrState
        case 'attack',     setLinkHeader(fig, 'UNDER ATTACK', c.red);
        case 'benign',     setLinkHeader(fig, 'BENIGN INTERFERENCE', c.accent);
        case 'nominal',    setLinkHeader(fig, 'NOMINAL', c.green);
        case 'recovering', setLinkHeader(fig, 'RECOVERING', c.amber);
        case 'resolved',   setLinkHeader(fig, 'RESULT READY', info.color);
        otherwise,         setLinkHeader(fig, 'STANDBY', c.mut);
    end
    drawnow;
    if ismember(state, {'scenario','detected','resolved'})
        recordFrame(fig);  % one capture per real state, not per timer tick ('mitigating' dropped)
    end
end

function setLinkHeader(fig, txt, col)
    ui = fig.UserData.ui;
    ui.linkLamp.FontColor = col; ui.linkTxt.FontColor = col; ui.linkTxt.Text = ['LINK: ' txt];
end

function drawGCS(ax, x, c)
    patch(ax, [x-0.9 x+0.9 x+0.7 x-0.7], [0.35 0.35 0.80 0.80], [0.20 0.26 0.34], ...
        'EdgeColor', c.accent, 'LineWidth', 1.5);
    plot(ax, [x x], [0.80 1.90], 'Color', [0.72 0.75 0.80], 'LineWidth', 3);
    scatter(ax, x, 1.95, 90, c.accent, 'filled', 'MarkerEdgeColor', 'w');
    text(ax, x, 0.14, 'GCS', 'Color', c.txt, 'FontWeight', 'bold', 'FontSize', 11, ...
        'HorizontalAlignment', 'center', 'FontName', c.font);
end

function drawUAV(ax, x, y, c, faulty)
    body = [0.30 0.35 0.42];
    patch(ax, [x-0.65 x+0.65 x+0.45 x-0.45], [y-0.14 y-0.14 y+0.14 y+0.14], body, ...
        'EdgeColor', c.accent, 'LineWidth', 1.5);
    plot(ax, [x-0.45 x-1.05], [y+0.10 y+0.32], 'Color', [0.65 0.68 0.75], 'LineWidth', 2.2);
    plot(ax, [x+0.45 x+1.05], [y+0.10 y+0.32], 'Color', [0.65 0.68 0.75], 'LineWidth', 2.2);
    t = linspace(-0.45, 0.45, 24); rr = 0.05 * sqrt(max(0, 1 - (t/0.45).^2));
    for s = [-1.05 1.05]
        patch(ax, x + s + t, y + 0.36 + rr, [0.80 0.88 0.90], 'EdgeColor', 'none');
        patch(ax, x + s + t, y + 0.36 - rr, [0.80 0.88 0.90], 'EdgeColor', 'none');
    end
    plot(ax, [x x], [y+0.14 y+0.50], 'Color', [0.72 0.75 0.80], 'LineWidth', 2);     % antenna
    if faulty
        plot(ax, [x-0.15 x+0.12 x-0.10 x+0.15], [y+0.50 y+0.62 y+0.74 y+0.88], 'Color', c.amber, 'LineWidth', 2);
        scatter(ax, x + 0.28, y + 0.85, 160, c.amber, '*');
    else
        scatter(ax, x, y + 0.52, 55, c.accent, 'filled', 'MarkerEdgeColor', 'w');
    end
    text(ax, x, y - 0.42, 'UAV', 'Color', c.txt, 'FontWeight', 'bold', 'FontSize', 11, ...
        'HorizontalAlignment', 'center', 'FontName', c.font);
end

function drawJammerIcon(ax, x, y, col, label, c)
    patch(ax, [x-0.35 x+0.35 x], [y-0.22 y-0.22 y+0.28], col, 'EdgeColor', 'w', 'LineWidth', 1);
    text(ax, x, y - 0.40, label, 'Color', col, 'FontWeight', 'bold', 'FontSize', 9, ...
        'HorizontalAlignment', 'center', 'FontName', c.font, 'Interpreter', 'none');
end

function drawWaves(ax, x, y, col)
    th = linspace(pi/2 - 0.85, pi/2 + 0.85, 24);
    for r = [0.55 0.95 1.35]
        plot(ax, x + r*cos(th), y + 0.25 + r*sin(th), 'Color', col, 'LineWidth', 1.6);
    end
end

function drawThreat(ax, scen, xm, ym, xg, yg, xu, yu, c)
    jy = 0.50;
    switch scen
        case 'jamming'
            drawJammerIcon(ax, xm, jy, c.red, 'BARRAGE JAMMER', c); drawWaves(ax, xm, jy, c.red);
        case 'noise_burst'
            drawJammerIcon(ax, xm, jy, c.red, 'BURST JAMMER', c); drawWaves(ax, xm, jy, c.red);
            for k = 1:6
                xx = xm - 2.0 + 0.7 * k;
                plot(ax, [xx xx], [ym - 0.18, ym + 0.18 + 0.12 * mod(k, 2)], 'Color', c.red, 'LineWidth', 2.2);
            end
        case 'reactive_jamming'
            drawJammerIcon(ax, xm, jy, c.red, 'REACTIVE JAMMER', c); drawWaves(ax, xm, jy, c.red);
            plot(ax, [xm + 0.5, xm + 2.2], [jy + 0.9, ym - 0.08], ':', 'Color', c.amber, 'LineWidth', 1.6);
            text(ax, xm + 2.3, ym - 0.22, 'senses Tx', 'Color', c.amber, 'FontSize', 8, 'FontName', c.font);
        case 'tone_jamming'
            drawJammerIcon(ax, xm, jy, c.red, 'TONE (CW) JAMMER', c); drawWaves(ax, xm, jy, c.red);
        case 'sweeping_jammer'
            drawJammerIcon(ax, xm, jy, c.red, 'SWEEPING JAMMER', c); drawWaves(ax, xm, jy, c.red);
            plot(ax, xm + [-2.2 -1.5 -1.5 -0.8 -0.8 -0.1], jy + [0.2 0.8 0.2 0.8 0.2 0.8], 'Color', c.red, 'LineWidth', 1.6);
        case 'spoofing'
            fx = xm + 1.6;
            patch(ax, [fx-0.7 fx+0.7 fx+0.5 fx-0.5], [0.25 0.25 0.62 0.62], [0.30 0.20 0.40], ...
                'EdgeColor', c.purp, 'LineWidth', 1.5);
            plot(ax, [fx fx], [0.62 1.10], 'Color', c.purp, 'LineWidth', 2.5);
            scatter(ax, fx, 1.14, 70, c.purp, 'filled', 'MarkerEdgeColor', 'w');
            plot(ax, [fx xu], [1.14, yu + 0.05], '--', 'Color', c.purp, 'LineWidth', 2.5);
            text(ax, fx, 0.08, 'FAKE GCS', 'Color', c.purp, 'FontWeight', 'bold', 'FontSize', 9, ...
                'HorizontalAlignment', 'center', 'FontName', c.font);
        case 'path_loss'
            for k = 1:5
                a = 0.15 + 0.17 * (k - 1);
                plot(ax, xg + (xu - xg) * [a, a + 0.12], yg + (yu - yg) * [a, a + 0.12] - 0.22, ...
                    'Color', c.amber, 'LineWidth', max(0.8, 3.2 - 0.6 * k));
            end
            text(ax, xm, ym - 0.5, 'RANGE / ATTENUATION', 'Color', c.amber, 'FontSize', 9, ...
                'HorizontalAlignment', 'center', 'FontName', c.font);
        case 'antenna_fault'
            text(ax, xu - 2.1, yu + 0.65, 'ANTENNA FAULT', 'Color', c.amber, 'FontWeight', 'bold', ...
                'FontSize', 9, 'HorizontalAlignment', 'center', 'FontName', c.font);
        case 'airframe_shadowing'
            text(ax, xu - 2.1, yu + 0.65, 'BANKING TURN: ONE ANTENNA SHADOWED', 'Color', c.amber, 'FontWeight', 'bold', ...
                'FontSize', 9, 'HorizontalAlignment', 'center', 'FontName', c.font);
        case 'benign_interference'
            patch(ax, [xm-0.3 xm+0.3 xm+0.3 xm-0.3], [jy-0.2 jy-0.2 jy+0.2 jy+0.2], c.accent, ...
                'EdgeColor', 'w', 'LineWidth', 1);
            th = linspace(pi/2 - 0.7, pi/2 + 0.7, 18);
            for r = [0.4 0.7]
                plot(ax, xm + r*cos(th), jy + 0.25 + r*sin(th), ':', 'Color', c.accent, 'LineWidth', 1.3);
            end
            text(ax, xm, jy - 0.42, 'ISM DEVICE (BENIGN)', 'Color', c.accent, 'FontSize', 9, ...
                'HorizontalAlignment', 'center', 'FontName', c.font);
        otherwise
            text(ax, xm, ym - 0.5, 'CLEAN CHANNEL', 'Color', c.green, 'FontSize', 9, ...
                'HorizontalAlignment', 'center', 'FontName', c.font);
    end
end

function drawCountermeasure(ax, action, xg, yg, xu, yu, c)
    if contains(action, '+')                               % two actions: draw both, label both
        parts = strsplit(action, '+');
        drawCountermeasure(ax, parts{1}, xg, yg, xu, yu, c);
        text(ax, (xg + xu)/2, yg + 1.00, ['+ ' actionLabel(parts{2})], 'Color', c.green, 'FontSize', 9, ...
            'FontWeight', 'bold', 'HorizontalAlignment', 'center', 'FontName', c.font);
        return;
    end
    switch action
        case 'channel_switch'
            plot(ax, [xg xu], [yg + 0.40, yu + 0.40], '-', 'Color', c.green, 'LineWidth', 2.5);
            text(ax, (xg + xu)/2, yg + 0.62, 'NEW CHANNEL', 'Color', c.green, 'FontSize', 9, ...
                'HorizontalAlignment', 'center', 'FontName', c.font);
        case 'rate_reduce'
            plot(ax, [xg xu], [yg + 0.40, yu + 0.40], ':', 'Color', c.green, 'LineWidth', 2.5);
            text(ax, (xg + xu)/2, yg + 0.62, 'LOWER RATE  (goodput reduced)', 'Color', c.green, ...
                'FontSize', 9, 'HorizontalAlignment', 'center', 'FontName', c.font);
        case 'freq_diversity'
            plot(ax, [xg xu], [yg + 0.32, yu + 0.32], '-', 'Color', c.green, 'LineWidth', 2);
            plot(ax, [xg xu], [yg + 0.52, yu + 0.52], '-', 'Color', c.green, 'LineWidth', 2);
            text(ax, (xg + xu)/2, yg + 0.74, 'F1 + F2  (frequency diversity)', 'Color', c.green, ...
                'FontSize', 9, 'HorizontalAlignment', 'center', 'FontName', c.font);
        case 'spatial_diversity'
            plot(ax, [xg, xu - 0.6], [yg + 0.38, yu + 0.30], '-', 'Color', c.green, 'LineWidth', 2);
            plot(ax, [xg, xu + 0.6], [yg + 0.58, yu + 0.30], '-', 'Color', c.green, 'LineWidth', 2);
            text(ax, (xg + xu)/2, yg + 0.80, 'ALL ANTENNAS  (spatial diversity)', 'Color', c.green, ...
                'FontSize', 9, 'HorizontalAlignment', 'center', 'FontName', c.font);
        case 'power_control'
            plot(ax, [xg xu], [yg + 0.40, yu + 0.40], '-', 'Color', c.green, 'LineWidth', 4.5);
            text(ax, (xg + xu)/2, yg + 0.66, 'TX POWER UP (to the e.i.r.p. cap)', 'Color', c.green, 'FontSize', 9, ...
                'HorizontalAlignment', 'center', 'FontName', c.font);
        case 'fec_interleave'
            plot(ax, [xg xu], [yg + 0.40, yu + 0.40], '-.', 'Color', c.green, 'LineWidth', 2.5);
            text(ax, (xg + xu)/2, yg + 0.62, 'FEC + INTERLEAVING  (goodput / 2)', 'Color', c.green, ...
                'FontSize', 9, 'HorizontalAlignment', 'center', 'FontName', c.font);
        otherwise
            text(ax, (xg + xu)/2, yg + 0.55, 'NO ACTION - MONITORING', 'Color', c.mut, 'FontSize', 9, ...
                'HorizontalAlignment', 'center', 'FontName', c.font);
    end
end

function s = actionLabel(a)
    names = containers.Map({'no_action','channel_switch','rate_reduce','freq_diversity','spatial_diversity', ...
        'power_control','fec_interleave'}, {'NONE','CH-SW','RATE','FREQ-DIV','SPATIAL','PWR-UP','FEC'});
    parts = strsplit(a, '+');
    s = strjoin(cellfun(@(x) names(x), parts, 'UniformOutput', false), '+');
end

%% =====================================================================
%% ==========================  LOG / TIMER  =============================
%% =====================================================================
function appLog(fig, msg)
    data = fig.UserData; ta = data.ui.termArea;
    line = sprintf('[%s] %s', datestr(now, 'HH:MM:SS'), msg);
    v = ta.Value;
    if ischar(v), v = {v}; end
    if numel(v) == 1 && isempty(v{1}), v = {}; end
    v = [{line}; v(:)];                      % newest on top: visible without scrolling (a scrolled
    if numel(v) > 200, v = v(1:200); end     % text area renders blank in exportapp captures)
    ta.Value = v;
    fid = getappdata(fig, 'logFid');
    if ~isempty(fid) && fid > 0, fprintf(fid, '%s\n', line); end
    drawnow;
end

function updateTimer(fig, tSeq)
    ui = fig.UserData.ui;
    elap = toc(tSeq);
    ui.timeLbl.Text = sprintf('%02d:%05.2f', floor(elap / 60), mod(elap, 60));
    drawnow limitrate;
end

function recordFrame(fig)
    vw = getappdata(fig, 'videoWriter');
    if ~isempty(vw)
        try
            writeVideo(vw, getframe(fig));
        catch
        end
    end
end

function smartPause(fig, secs, tSeq)
    % Drives the on-screen timer only. Video frames are captured once per state
    % change in drawLinkDiagram, because getframe on a uifigure is expensive.
    n = max(1, round(secs * 10));
    for k = 1:n
        updateTimer(fig, tSeq);
        pause(0.1);
    end
end

function updateSessionSummary(fig)
    ui = fig.UserData.ui;
    ui.sessionLbl.Text = console_session_summary(getappdata(fig, 'history'), fig.UserData.env.dep.name);
end

%% =====================================================================
%% ========================  CONTINUOUS EPISODE  ========================
%% =====================================================================
function epHystChanged(~, ~)
    % Escalation is read when the next episode starts.
end

function stopEpisode(btn, ~)
    fig = ancestor(btn, 'figure');
    setappdata(fig, 'epAbort', true);
    btn.Enable = 'off';
end

function epFinish(fig)
    if ~isvalid(fig), return; end
    ui = fig.UserData.ui;
    ui.epRunBtn.Enable = 'on'; ui.epStopBtn.Enable = 'off';
    ui.runBtn.Enable = 'on';
    setappdata(fig, 'epAbort', false);
    restoreParams(fig.UserData.env.p0);
end

function epSay(fig, lines)
    ui = fig.UserData.ui;
    if ischar(lines), lines = {lines}; end
    ui.epStatus.Value = lines;
    drawnow;
end

function runEpisode(btn, ~)
    fig = ancestor(btn, 'figure');
    env = fig.UserData.env; ui = fig.UserData.ui; c = fig.UserData.colors;
    if strcmp(ui.runBtn.Enable, 'off')
        appLog(fig, 'Episode not started: a live sequence is running.');
        return;
    end
    ui.epRunBtn.Enable = 'off'; ui.epStopBtn.Enable = 'on'; ui.runBtn.Enable = 'off';
    ui.epExportBtn.Enable = 'off';
    setappdata(fig, 'epAbort', false);
    guard = onCleanup(@() epFinish(fig)); %#ok<NASGU>

    %% ---- settings ----
    threat = ui.epThreatDD.Value; ebno = ui.epSnrDD.Value; sevLevel = ui.epSevDD.Value;
    v_kmh = ui.epSpeedSpin.Value; mode = ui.epPolicyDD.Value;
    N_PRE = ui.epPreSpin.Value; N_POST = ui.epPostSpin.Value; N = N_PRE + N_POST;
    esc = ui.epHystChk.Value;
    pace = ui.epPaceDD.Value;
    seed = ui.epSeedFld.Value; if seed == 0, seed = randi(2^31 - 1); end
    switch mode
        case 'both', policies = {'dqn', 'rule'};
        case 'all',  policies = {'dqn', 'rule', 'core'};
        otherwise,   policies = {mode};
    end
    nP = numel(policies);
    [p, sevTxt] = scenarioParams(env, threat, sevLevel, v_kmh);
    escTxt = ternaryStr(esc, 'on', 'off');
    if esc ~= env.dep.esc, escTxt = sprintf('%s (not the deployed setting: the deployed policy runs with it %s)', escTxt, ternaryStr(env.dep.esc, 'on', 'off')); end
    escNote = '';
    if env.adopt.on && esc ~= env.dep.esc
        escNote = 'the adopted settings are applied to this escalation variant; it was not evaluated separately';
        appLog(fig, ['EPISODE NOTE: ' escNote]);
    end
    appLog(fig, sprintf('EPISODE: %s @ %g dB | %s | %.1f km/h | %s | escalation %s | seed %d', ...
        threatLabel(threat), ebno, sevTxt, v_kmh, strjoin(polNames(env, policies), ' + '), escTxt, seed));

    %% ---- frame pools (real Simulink runs, cached per scenario) ----
    try
        [Pn, Pt] = epPools(fig, p, threat, ebno, sevLevel, v_kmh);
    catch ME
        if strcmp(ME.identifier, 'demoGui:aborted'), appLog(fig, 'Episode stopped while building frame pools.');
        else, appLog(fig, ['EPISODE ERROR: ' ME.message]); end
        return;
    end
    epSay(fig, sprintf('Running: %d cycles (%d clean, %d under attack)', N_PRE + N_POST, N_PRE, N_POST));
    na = find(strcmp(env.action_names, 'no_action'), 1);
    nA = numel(env.action_names);
    ev = Pt{na}.ev;                                            % a rolling-in flight: the frame its event starts
    if isfinite(ev) && N_PRE > ev - 1
        N_PRE = ev - 1; N = N_PRE + N_POST;
        appLog(fig, sprintf(['Airframe shadowing flies rolling-in flights: %d clean cycles before the airframe ' ...
            'enters the line of sight, as on the evaluated flights.'], N_PRE));
    end
    if isfield(env.PP, 'fuse') && ~isempty(env.PP.fuse) && (isempty(Pn{na}.gant) || isempty(Pt{na}.gant))
        warning('demoGui:noGant', ['episode pools without the antennas'' gains: the fusion''s gain columns and ' ...
            'the cause latch do not run as evaluated']);
        appLog(fig, 'WARNING: episode pools without the antennas'' gains; the fusion and the latch do not run as evaluated.');
    end
    bc = mean(Pn{na}.ber);
    gp_act = ones(1, nA);
    for a = 1:nA
        [~, ~, cm] = apply_countermeasure(env.p0, 'none', env.action_names{a});
        gp_act(a) = cm.goodput_factor;
    end

    %% ---- episode state, one per policy, identical frame draws ----
    base = struct('net', env.cnn_net, 'ood', env.ood, 'feat_mean', env.feat_mean, 'feat_std', env.feat_std, ...
        'fs', env.fs, 'nv', thermal_nv(env.p0), 'agent', env.dqn_agent, 'PP', env.PP, 'na', na, ...
        'tw', env.temporal_window, 'frame_dur', env.p0.frame_duration, 'core', env.core);
    ctx = cell(1, nP); Ep = cell(1, nP);
    for i = 1:nP                                               % the core rule is the rule kind on the core action set
        ctx{i} = base; ctx{i}.policy = [strrep(policies{i}, 'core', 'rule') ternaryStr(esc, '_esc', '')];
        ctx{i}.core_rule = strcmp(policies{i}, 'core');
        if strcmp(policies{i}, 'dqn')                          % the deployed policy: the DQN, or the rule fallback on its own monitor
            ctx{i} = console_policy('ctx', env.dep, esc, ctx{i});
        end
        if ismember(policies{i}, {'dqn', 'rule', 'core'})      % the adopted settings of the bundle, none when off
            ctx{i} = console_policy('adopt_ctx', env.dep, env.adopt, policies{i}, ctx{i});
        end
    end
    rsE = RandStream('mt19937ar', 'Seed', seed);               % same sub-run and frame positions for every policy
    rr = randi(rsE, 2); k0 = randi(rsE, 20) - 1;
    if isfinite(ev), k0 = ev - 2 - N_PRE; end                  % cycle N_PRE + 1 reads the event's frame
    T = struct('ber', nan(nP, N), 'det', nan(nP, N), 'ok', false(nP, N), 'mit', false(nP, N), 'conf', nan(nP, N), ...
        'prop', nan(nP, N), 'cfg', nan(nP, N), 'sw', false(nP, N), 'unk', false(nP, N), 'q', nan(nP, N, nA), ...
        'st', nan(nP, N));
    cls_idx = @(cl) find(strcmp(env.class_list, cl), 1);
    compIdx = classIdx(env, threat);                         % a combination: every component is correct
    truthIdx = [repmat(cls_idx('none'), 1, N_PRE), repmat(compIdx(1), 1, N_POST)];
    stTruth = nan(1, N); tk = 0;                               % the true link state per cycle, where the threat is one
    if ~isempty(env.core)
        tk = console_core('truth', env.core, threat);
        stTruth(1:N_PRE) = console_core('truth', env.core, 'none');
        if tk > 0, stTruth(N_PRE + 1:end) = tk; end
    end
    H = epInitPlots(fig, N_PRE, N_POST, bc, compIdx, policies, stTruth);

    %% ---- stream ----
    tLoop = tic; kDone = 0;
    for k = 1:N
        if getappdata(fig, 'epAbort'), appLog(fig, 'Episode stopped by operator.'); break; end
        onset = k > N_PRE;
        for i = 1:nP
            if isempty(Ep{i}), cfg = na; else, cfg = Ep{i}.cfg; end
            if onset, F = Pt{cfg}; else, F = Pn{cfg}; end
            rows = find(F.run == rr); q = k0 + k; n = numel(rows);
            if isfinite(ev) && q >= n, q = n - 10 + mod(q - n, 10); end   % past the run's end: its last 10 frames (link_env.m)
            j = rows(mod(q, n) + 1);
            fr = struct('iq', double(F.iq{j}), 'ber', F.ber(j), 'feat', F.feat(j, :), 'pkt', floor((k0 + k) / 2));
            if isfield(F, 'gant') && ~isempty(F.gant), fr.gant = F.gant(j, :); end
            if isfield(F, 'idle') && ~isempty(F.idle), fr.idle = F.idle(j, :); end   % the idle time before the frame
            if isfield(F, 'bch') && ~isempty(F.bch), fr.bch = F.bch(j, :); end      % the antennas' channel records
            if isfield(F, 'mmse_pred') && ~isempty(F.mmse_pred), fr.mmse_pred = F.mmse_pred(j); end   % mmse_predict.m
            [Ep{i}, info] = episode_cycle(Ep{i}, k, fr, ctx{i});
            T.ber(i, k) = fr.ber; T.det(i, k) = cls_idx(info.cls);
            if onset, T.ok(i, k) = ismember(T.det(i, k), compIdx); else, T.ok(i, k) = T.det(i, k) == truthIdx(k); end
            T.conf(i, k) = info.conf; T.prop(i, k) = info.prop; T.cfg(i, k) = info.cfg; T.sw(i, k) = info.switched;
            T.unk(i, k) = info.unknown;
            if ~isempty(info.state3), T.st(i, k) = info.state3.idx; end
            if numel(info.qv) == nA, T.q(i, k, :) = info.qv; end
            % countermeasure active and the residual read as not hostile (rule_based_policy: no action)
            T.mit(i, k) = ~T.ok(i, k) && onset && info.cfg ~= na && ismember(info.cls, {'none', 'benign_interference'});
        end
        kDone = k;
        epUpdatePlots(H, T, k, env.ber_floor, env.action_names);
        msg = sprintf('cycle %3d/%d  %s', k, N, ternaryStr(onset, sprintf('(onset + %d)', k - N_PRE), '(clean)'));
        for i = 1:nP
            msg = sprintf('%s\n%s: %s -> %s', msg, polNames(env, policies{i}), niceName(env.class_list{T.det(i, k)}), ...
                niceName(env.action_names{T.cfg(i, k)}));
            if isfinite(T.st(i, k)), msg = sprintf('%s [%s]', msg, env.core.names{T.st(i, k)}); end
        end
        ui.epCycleLbl.Text = msg;
        drawnow limitrate;
        if pace > 0, pause(pace); end
    end
    drawnow;

    %% ---- summary ----
    lines = {sprintf('%s @ %g dB, %s, %.1f km/h | seed %d | %d/%d cycles (%.1f s)', threatLabel(threat), ebno, ...
        sevTxt, v_kmh, seed, kDone, N, toc(tLoop)), sprintf('clean BER %.2e | %s, rule dwell %d / hold %d, escalation %s', ...
        bc, confirmText(env), env.DC.dwell, env.DC.hold, ternaryStr(esc, 'on', 'off'))};
    rows = {};
    truthName = [repmat({'none'}, 1, N_PRE), repmat({threat}, 1, N_POST)];
    for i = 1:nP
        S = epSummary(T, i, N_PRE, kDone, bc, gp_act, env.action_names);
        lines{end+1} = sprintf('%s: T_detect %s | T_act %s | T_recover %s (%s)', polNames(env, policies{i}), ...
            cycTxt(S.T_detect), cycTxt(S.T_act), cycTxt(S.T_recover), S.status); %#ok<AGROW>
        lines{end+1} = sprintf('   switches %d before onset, %d after | final BER %s clean | goodput %s', ...
            S.sw_pre, S.sw_post, console_fmt(S.final_ratio, '%.2fx'), console_fmt(S.goodput, '%.2f')); %#ok<AGROW>
        lines{end+1} = ['   committed: ' S.committed]; %#ok<AGROW>
        if ~isempty(env.core) && kDone > 0
            r = T.st(i, 1:kDone) == stTruth(1:kDone);
            if tk > 0 && kDone > N_PRE
                lines{end+1} = sprintf('   three-state CNN: state read equals the true state in %.0f%% of the clean and %.0f%% of the attacked cycles (a clean read on a mitigated link counts as not equal)', ...
                    100 * mean(r(1:min(N_PRE, kDone))), 100 * mean(r(N_PRE + 1:kDone))); %#ok<AGROW>
            else
                lines{end+1} = sprintf('   three-state CNN: state read equals clean in %.0f%% of the clean cycles (the threat is none of its three states)', ...
                    100 * mean(r(1:min(N_PRE, kDone)))); %#ok<AGROW>
            end
        end
        appLog(fig, sprintf('EPISODE %s: T_detect %s, T_act %s, T_recover %s (%s), switches %d/%d, final %s clean, goodput %s', ...
            polNames(env, policies{i}), cycTxt(S.T_detect), cycTxt(S.T_act), cycTxt(S.T_recover), S.status, ...
            S.sw_pre, S.sw_post, console_fmt(S.final_ratio, '%.2fx'), console_fmt(S.goodput, '%.2f')));
        for k = 1:kDone
            stn = '-'; if isfinite(T.st(i, k)), stn = env.core.names{T.st(i, k)}; end
            rows(end+1, :) = {k, k - N_PRE, policies{i}, truthName{k}, env.class_list{T.det(i, k)}, ...
                T.conf(i, k), env.action_names{T.prop(i, k)}, env.action_names{T.cfg(i, k)}, T.sw(i, k), T.ber(i, k), stn}; %#ok<AGROW>
        end
    end
    lines{end+1} = 'T_* in cycles after onset; recovered = 5-cycle BER mean <= 2x clean for 10 cycles.';
    if ~isempty(escNote), lines{end+1} = ['Note: ' escNote '.']; end
    epSay(fig, lines);

    if ~isempty(rows)
        if ~exist('GUI_Results', 'dir'), mkdir('GUI_Results'); end
        fn = sprintf('GUI_Results/episode_%s_%gdB_%s.csv', threat, ebno, datestr(now, 'yyyymmdd_HHMMSS'));
        writetable(cell2table(rows, 'VariableNames', {'cycle', 'cycle_from_onset', 'policy', 'true_class', ...
            'detected', 'confidence', 'proposed', 'configuration', 'switched', 'ber', 'three_state'}), fn);
        appLog(fig, ['Episode trace saved to ' fn]);
        setappdata(fig, 'epLastFile', fn);
        ui.epExportBtn.Enable = 'on';
        ep3d = episodeRecord(env, p, T, kDone, threat, ebno, sevLevel, sevTxt, v_kmh, seed, Pt{na}.seed(rr), ...
            N_PRE, policies, truthIdx, bc, gp_act, esc);
        fm = strrep(fn, '.csv', '.mat');
        save(fm, 'ep3d');
        setappdata(fig, 'epLastMat', fm);
        ui.ep3dBtn.Enable = 'on';
        appLog(fig, ['Episode record for the 3D view saved to ' fm]);
    end
end

function ep3d = episodeRecord(env, p, T, kDone, threat, ebno, sevLevel, sevTxt, v_kmh, seed, seedGeom, ...
        N_PRE, policies, truthIdx, bc, gp_act, esc)
    % Everything the 3D view (viz3d/v3d_replay.m) needs to replay the episode: the trace of every policy and
    % the flight geometry of the sub-run it used (its seed seedGeom -> interferer directions).
    aoaFixed = fieldOr(p, 'int_aoa_deg', [42 -52.2 61.3]);
    if fieldOr(p, 'int_aoa_random', false)
        aoa = interferer_aoa(seedGeom, fieldOr(p, 'int_aoa_range_deg', [-90 90]), numel(aoaFixed));
    else
        aoa = aoaFixed(:)';
    end
    f = {'ber', 'det', 'conf', 'prop', 'cfg', 'sw', 'unk'};
    for j = 1:numel(f), T.(f{j}) = T.(f{j})(:, 1:kDone); end
    T.q = T.q(:, 1:kDone, :);
    sev = struct('jsr_db', p.jsr_db, 'path_loss_db', p.path_loss_db, 'spoof_sir_db', p.spoof_sir_db, ...
        'benign_int_db', p.benign_int_db, 'fault_atten_db', p.fault_atten_db);
    ep3d = struct('version', 1, 'created', datestr(now), 'threat', threat, 'ebno', ebno, ...
        'sev_level', sevLevel, 'sev_txt', sevTxt, 'sev', sev, 'v_kmh', v_kmh, 'fd_hz', p.fd_max, ...
        'seed', seed, 'seed_geom', seedGeom, 'int_aoa_deg', aoa, 'gcs_aoa_deg', fieldOr(p, 'gcs_aoa_deg', 0), ...
        'n_rx', fieldOr(p, 'n_rx', 3), 'ant_spacing_wl', fieldOr(p, 'ant_spacing_wl', 0.5), 'fc_hz', p.carrier_freq, ...
        'frame_s', p.frame_duration, 'n_pre', N_PRE, 'n', kDone, 'policies', {policies}, 'escalation', esc, ...
        'classes', {env.class_list(:)'}, 'actions', {env.action_names(:)'}, 'truth', truthIdx(1:kDone), ...
        'ber_clean', bc, 'goodput', gp_act, 'T', T);
end

function v = fieldOr(s, name, v)
    if isfield(s, name) && ~isempty(s.(name)), v = s.(name); end
end

function openEpisode3d(btn, ~)
    fig = ancestor(btn, 'figure');
    fm = getappdata(fig, 'epLastMat');
    if isempty(fm) || ~exist(fm, 'file')
        appLog(fig, '3D view: no episode record yet. Run an episode first.');
        return;
    end
    try
        v3d_live('replay', fm);
    catch ME
        appLog(fig, ['3D view failed: ' ME.message]);
    end
end

function exportEpisode(btn, ~)
    % Saves the whole console as shown (settings, summary and plots), next to the episode CSV.
    fig = ancestor(btn, 'figure');
    fn = getappdata(fig, 'epLastFile');
    if isempty(fn), fn = sprintf('GUI_Results/episode_%s.csv', datestr(now, 'yyyymmdd_HHMMSS')); end
    png = strrep(fn, '.csv', '.png');
    try
        exportapp(fig, png);
        appLog(fig, ['Episode screen saved to ' png]);
    catch ME
        appLog(fig, ['Export failed: ' ME.message]);
    end
end

function [Pn, Pt] = epPools(fig, p, threat, ebno, sevLevel, v_kmh)
    % Frames of the scenario's link under every configuration: the clean link
    % (before onset) and the attacked link, each through every action, from
    % real Simulink runs with apply_countermeasure.m. Cached per scenario; a
    % cached pool without the antennas' gains is built again. With airframe
    % shadowing both pools fly two rolling-in flights (console_flights.m): the
    % clean link of the same flights before the airframe enters the line of sight.
    M = getappdata(fig, 'epPools');
    for kk = keys(M)
        P = M(kk{1}); if ~isfield(P{1}, 'gant'), remove(M, kk{1}); end
    end
    keyN = sprintf('none|%g|%.1f', ebno, v_kmh);
    keyT = sprintf('%s|%g|%.1f|%d', threat, ebno, v_kmh, sevLevel);
    pn = p; pn.active_threat = 'none';
    seedBase = 500000 + round(100 * ebno) * 1000 + round(10 * v_kmh);   % clean and attacked pools share fading
    fl = [];
    if contains(threat, 'airframe_shadowing')
        [fl, why] = console_flights(p, ebno, v_kmh, seedBase, 2);
        if isempty(fl), error('demoGui:noShadow', '%s', why); end
        keyN = sprintf('%s|%s', keyN, mat2str(fl.seed));
    end
    if ~isKey(M, keyN), M(keyN) = epBuildPool(fig, pn, 'none', ebno, seedBase, fl); end
    if strcmp(threat, 'none')
        M(keyT) = M(keyN);
    elseif ~isKey(M, keyT)
        M(keyT) = epBuildPool(fig, p, threat, ebno, seedBase, fl);
    end
    Pn = M(keyN); Pt = M(keyT);
end

function P = epBuildPool(fig, p, threat, ebno, seedBase, fl)
    % Every configuration runs on the same two seeds (same fading, geometry and
    % threat waveform), so a change of configuration keeps the flight geometry;
    % the rolling-in flights fl when given (ev: the frame their event starts).
    env = fig.UserData.env;
    nA = numel(env.action_names);
    P = cell(1, nA);
    for a = 1:nA
        if getappdata(fig, 'epAbort'), error('demoGui:aborted', 'stopped'); end
        epSay(fig, sprintf('Building frame pool: %s, action %d/%d (%s)...', threatLabel(threat), a, nA, ...
            niceName(env.action_names{a})));
        [p2, g_db] = apply_countermeasure(p, threat, env.action_names{a});
        saveParams(p2);
        evalc('build_threat_model');
        snr_dB = ebno + 10*log10(p2.bits_per_symbol) - 10*log10(p2.sps);
        set_link_snr(env.modelName, snr_dB + g_db, p2);
        F = struct('iq', {{}}, 'ber', [], 'feat', [], 'run', [], 'idle', [], 'bch', [], 'gant', [], 'mmse_pred', [], ...
            'seed', seedBase + (1:2), 'ev', NaN);                    % link features per frame within its run, as the pools
        if ~isempty(fl), F.seed = fl.seed; F.ev = fl.k; end
        for r = 1:2
            if isempty(fl)
                link_seed(env.modelName, F.seed(r), p2.fd_max);
                Fr = extract_closed_loop_frames(sim(env.modelName), p2, env.delay_bits);
            else
                link_seed(env.modelName, F.seed(r), p2.fd_max, fl.geo);
                Fr = extract_closed_loop_frames(sim(env.modelName, 'StopTime', fl.stop), p2, env.delay_bits);
            end
            disk_guard;
            v = find(~isnan(Fr.ber));
            F.iq   = [F.iq, reshape(cellfun(@single, Fr.iq(v), 'UniformOutput', false), 1, [])];
            F.ber  = [F.ber, Fr.ber(v)];
            F.feat = [F.feat; cell2mat(arrayfun(@(i) link_features(Fr, i, env.temporal_window), v(:), 'UniformOutput', false))];
            F.run  = [F.run, r * ones(1, numel(v))];
            F.idle = [F.idle; Fr.idle(:, v)'];                       % the idle time before each frame
            F.bch = [F.bch; Fr.bch(:, v)'];                          % the antennas' channel records
            F.gant = [F.gant; single(Fr.gain_ant(:, v)')];           % every antenna's mean gain (fusion and latch)
            F.mmse_pred = [F.mmse_pred, Fr.mmse_pred(v)];            % the predicted MMSE gain (mmse_predict.m)
        end
        P{a} = F;
    end
    restoreParams(env.p0);
end

function H = epInitPlots(fig, N_PRE, N_POST, bc, compIdx, policies, stTruth)
    data = fig.UserData; ui = data.ui; c = data.colors; env = data.env;
    N = N_PRE + N_POST; fl = env.ber_floor; nP = numel(policies);
    pc = {c.accent, c.purp, c.pink}; mk = {'o', 's', 'd'}; offs = {0, [-0.15 0.15], [-0.2 0 0.2]}; off = offs{nP};
    nanN = nan(1, N);
    iNone = find(strcmp(env.class_list, 'none'), 1);

    ax = ui.epBerAx; clearAx(ax); hold(ax, 'on');
    patch(ax, [0.5 N_PRE+0.5 N_PRE+0.5 0.5], [fl*0.6 fl*0.6 1 1], c.cyan, 'FaceAlpha', 0.05, 'EdgeColor', 'none', ...
        'HandleVisibility', 'off');
    hh = gobjects(0); nm = {};
    hh(end+1) = plot(ax, [0.5 N+0.5], max(bc, fl) * [1 1], ':', 'Color', c.cyan, 'LineWidth', 1.4); nm{end+1} = 'clean link';
    hh(end+1) = plot(ax, [0.5 N+0.5], max(2*bc, fl) * [1 1], '--', 'Color', c.green, 'LineWidth', 1.1); nm{end+1} = '2x clean (recovered)';
    xline(ax, N_PRE + 0.5, '-', 'threat onset', 'Color', c.amber, 'LineWidth', 1.5, 'LabelVerticalAlignment', 'bottom', ...
        'FontSize', 9, 'HandleVisibility', 'off');
    H.ber = gobjects(1, nP); H.ma = gobjects(1, nP); H.swB = gobjects(1, nP);
    lw = [4.6 2.8 1.4];                                      % the first policy is the thickest, so a line under another stays visible
    for i = 1:nP
        H.ber(i) = plot(ax, 1:N, nanN, '-', 'Color', 0.45*pc{i} + 0.55*c.axBg, 'LineWidth', 0.8, 'HandleVisibility', 'off');
        H.ma(i)  = plot(ax, 1:N, nanN, '-', 'Color', pc{i}, 'LineWidth', lw(i));
        H.swB(i) = plot(ax, 1:N, nanN, 'v', 'MarkerSize', 9, 'MarkerFaceColor', pc{i}, 'MarkerEdgeColor', 'w', ...
            'HandleVisibility', 'off');
        hh(end+1) = H.ma(i); nm{end+1} = [polNames(env, policies{i}) ' (5-cycle mean; v = switch)']; %#ok<AGROW>
    end
    hold(ax, 'off');
    ax.YScale = 'log'; ax.YLim = [fl*0.6 1]; ax.XLim = [0.5 N+0.5]; grid(ax, 'on');
    ylabel(ax, 'BER', 'Color', c.mut);
    legend(ax, hh, nm, 'Location', 'northwest', 'TextColor', c.txt, 'Color', c.panelBg, 'EdgeColor', c.mut, 'FontSize', 9);
    setTitle(ax, 'Link BER per cycle', c);

    ax = ui.epDetAx; clearAx(ax); hold(ax, 'on');
    for t = compIdx                                          % one grey trace per true class
        tr = [repmat(iNone, 1, N_PRE), repmat(t, 1, N_POST)];
        stairs(ax, (1:N+1) - 0.5, [tr tr(end)], '-', 'Color', c.mut, 'LineWidth', 3);
    end
    H.detOk = gobjects(1, nP); H.detBad = gobjects(1, nP); H.detMit = gobjects(1, nP);
    for i = 1:nP
        H.detOk(i)  = plot(ax, 1:N, nanN, mk{i}, 'MarkerSize', 4, 'MarkerFaceColor', c.green, 'MarkerEdgeColor', pc{i});
        H.detBad(i) = plot(ax, 1:N, nanN, mk{i}, 'MarkerSize', 5, 'MarkerFaceColor', c.red, 'MarkerEdgeColor', pc{i});
        H.detMit(i) = plot(ax, 1:N, nanN, mk{i}, 'MarkerSize', 4, 'MarkerFaceColor', c.amber, 'MarkerEdgeColor', pc{i});
    end
    xline(ax, N_PRE + 0.5, '-', 'Color', c.amber, 'LineWidth', 1.5);
    hold(ax, 'off');
    nC = numel(env.class_list);
    ax.YDir = 'reverse'; ax.YTick = 1:nC; ax.YTickLabel = cellfun(@niceName, env.class_list, 'UniformOutput', false);
    ax.YLim = [0.4 nC+0.6]; ax.XLim = [0.5 N+0.5]; ax.FontSize = 8; grid(ax, 'on');
    setTitle(ax, ['Detected class per cycle  (grey = true class, green = correct, amber = NONE / BENIGN ' ...
        'on the mitigated link, red = wrong)'], c);

    ax = ui.epStateAx; clearAx(ax); hold(ax, 'on');
    H.hasState = ~isempty(env.core); H.stTruth = stTruth;
    H.stOk = gobjects(1, nP); H.stBad = gobjects(1, nP); H.stNa = gobjects(1, nP); H.stMit = gobjects(1, nP);
    H.nPre = N_PRE; H.iClean = [];
    if H.hasState
        ns = numel(env.core.names);
        H.iClean = find(strcmpi(env.core.names, 'clean'), 1);
        stairs(ax, (1:N+1) - 0.5, [stTruth stTruth(end)], '-', 'Color', c.mut, 'LineWidth', 3);
        for i = 1:nP
            H.stOk(i)  = plot(ax, 1:N, nanN, mk{i}, 'MarkerSize', 4, 'MarkerFaceColor', c.green, 'MarkerEdgeColor', pc{i});
            H.stBad(i) = plot(ax, 1:N, nanN, mk{i}, 'MarkerSize', 5, 'MarkerFaceColor', c.red, 'MarkerEdgeColor', pc{i});
            H.stNa(i)  = plot(ax, 1:N, nanN, mk{i}, 'MarkerSize', 4, 'MarkerFaceColor', c.mut, 'MarkerEdgeColor', pc{i});
            H.stMit(i) = plot(ax, 1:N, nanN, mk{i}, 'MarkerSize', 4, 'MarkerFaceColor', c.amber, 'MarkerEdgeColor', pc{i});
        end
        xline(ax, N_PRE + 0.5, '-', 'Color', c.amber, 'LineWidth', 1.5);
        ax.YDir = 'reverse'; ax.YTick = 1:ns; ax.YTickLabel = env.core.names; ax.TickLabelInterpreter = 'none';
        ax.YLim = [0.4 ns + 0.6]; setTitle(ax, 'Link state per cycle, three-state CNN  (grey = true state, green = right, amber = clean on the mitigated link, red = wrong)', c);
    else
        text(ax, 0.5, 0.5, 'three-state CNN not in this bundle (data/core_cnn_model.mat)', 'Units', 'normalized', ...
            'HorizontalAlignment', 'center', 'Color', c.mut, 'FontSize', 10, 'Interpreter', 'none');
        ax.YTick = [];
    end
    hold(ax, 'off');
    ax.XLim = [0.5 N+0.5]; ax.FontSize = 8; grid(ax, 'on');

    ax = ui.epActAx; clearAx(ax); hold(ax, 'on');
    H.prop = gobjects(1, nP); H.cfg = gobjects(1, nP);
    hh = gobjects(0); nm = {};
    for i = 1:nP
        H.prop(i) = plot(ax, 1:N, nanN, '.', 'Color', pc{i}, 'MarkerSize', 7, 'HandleVisibility', 'off');
        H.cfg(i)  = stairs(ax, 1:N, nanN, '-', 'Color', pc{i}, 'LineWidth', 2.4);
        hh(end+1) = H.cfg(i); nm{end+1} = [polNames(env, policies{i}) ' configuration (dots = proposed)']; %#ok<AGROW>
    end
    xline(ax, N_PRE + 0.5, '-', 'Color', c.amber, 'LineWidth', 1.5);
    hold(ax, 'off');
    ax.YDir = 'reverse'; ax.XLim = [0.5 N+0.5]; ax.FontSize = 8; ax.TickLabelInterpreter = 'none'; grid(ax, 'on');
    xlabel(ax, sprintf('Decision cycle (1 cycle = 1 frame = %.3f ms of signal)', env.p0.frame_duration * 1e3), 'Color', c.mut);
    legend(ax, hh, nm, 'Location', 'southeast', 'TextColor', c.txt, 'Color', c.panelBg, 'EdgeColor', c.mut, 'FontSize', 9);
    setTitle(ax, 'Policy: proposed action and committed configuration (only those used in the episode)', c);
    H.actAx = ax;
    epActTicks(ax, env.na, env.action_names);

    H.off = off; H.fl = fl; H.na = env.na;
end

function epActTicks(ax, used, actions)
    % Rows of the configuration axis: the configurations used so far, short codes.
    n = numel(used); ax.UserData = used;
    ax.YTick = 1:n; ax.YTickLabel = cellfun(@actionLabel, actions(used), 'UniformOutput', false);
    ax.YLim = [0.4 n+0.6];
end

function epUpdatePlots(H, T, k, fl, actions)
    % The new sample of cycle k is written into each preallocated line; the
    % configuration rows are redrawn when a configuration appears for the first time.
    for i = 1:numel(H.ber)
        b = max(T.ber(i, max(1, k-4):k), fl);
        setY(H.ber(i), k, b(end));
        setY(H.ma(i), k, mean(b));
        if T.sw(i, k), setY(H.swB(i), k, mean(b)); end
        y = T.det(i, k) + H.off(i);
        if T.ok(i, k), setY(H.detOk(i), k, y);
        elseif T.mit(i, k), setY(H.detMit(i), k, y);
        else, setY(H.detBad(i), k, y); end
        if H.hasState && isfinite(T.st(i, k))
            tr = H.stTruth(k); h = H.stBad(i);
            if isnan(tr), h = H.stNa(i); elseif T.st(i, k) == tr, h = H.stOk(i);
            elseif k > H.nPre && T.st(i, k) == H.iClean && T.cfg(i, k) ~= H.na, h = H.stMit(i); end   % clean read on the mitigated link
            setY(h, k, T.st(i, k) + H.off(i));
        end
    end
    a = [T.prop(:, 1:k); T.cfg(:, 1:k)];
    used = unique([H.na; a(isfinite(a))])';
    if ~isequal(used, H.actAx.UserData), epActTicks(H.actAx, used, actions); end
    [~, row] = ismember(1:numel(actions), used);
    for i = 1:numel(H.ber)
        yp = nan(1, numel(H.prop(i).YData)); yc = yp;
        ok = isfinite(T.prop(i, 1:k)); yp(ok) = row(T.prop(i, ok)) + H.off(i);
        ok = isfinite(T.cfg(i, 1:k)); yc(ok) = row(T.cfg(i, ok)) + H.off(i);
        H.prop(i).YData = yp; H.cfg(i).YData = yc;
    end
end

function setY(h, k, v)
    y = h.YData; y(k) = v; h.YData = y;
end

function S = epSummary(T, i, N_PRE, kDone, bc, gp_act, actions)
    % Recovered when the causal 5-cycle BER mean stays <= 2x clean for 10 cycles.
    ber = T.ber(i, 1:kDone);
    post = N_PRE+1:kDone;
    S.T_detect = NaN; S.T_act = NaN; S.T_recover = NaN;
    kd = find(T.ok(i, post), 1); if ~isempty(kd), S.T_detect = kd; end
    sw = find(T.sw(i, 1:kDone));
    S.sw_pre = sum(sw <= N_PRE); S.sw_post = sum(sw > N_PRE);
    ka = sw(sw > N_PRE); if ~isempty(ka), S.T_act = ka(1) - N_PRE; end
    ma = movmean(ber, [4 0]); ok = ma <= 2 * bc;
    for k = N_PRE+1 : kDone-9
        if all(ok(k:k+9)), S.T_recover = k - N_PRE; break; end
    end
    if S.sw_pre > 0
        S.status = 'countermeasure already active at onset';
    elseif ~any(ma(post) > 2 * bc)
        S.status = 'link never degraded';
    elseif isnan(S.T_recover)
        S.status = 'not recovered';
    else
        S.status = 'recovered';
    end
    S.final_ratio = mean(ber(max(N_PRE+1, kDone-19):kDone), 'omitnan') / bc;
    if isempty(post), S.goodput = NaN; else, S.goodput = mean(gp_act(T.cfg(i, post))); end
    if isempty(sw)
        S.committed = 'none';
    else
        S.committed = strjoin(arrayfun(@(k) sprintf('%s @ %+d', actions{T.cfg(i, k)}, k - N_PRE), sw, ...
            'UniformOutput', false), ', ');
    end
end

function s = cycTxt(x)
    if isnan(x), s = '-'; else, s = sprintf('%d', x); end
end

function s = ternaryStr(cond, a, b)
    if cond, s = a; else, s = b; end
end

%% =====================================================================
%% ===========================  KPI TAB LOADER  =========================
%% =====================================================================
function loadKpiTab(fig)
    % KPI tab from the result files of the pipeline: detector metrics,
    % decision-layer evaluation on the test pools, latency, KPI summary.
    data = fig.UserData; ui = data.ui; c = data.colors;
    R = 'results/';
    metrics = []; P = []; Lt = []; Kp = [];
    try
        fk = kpi1_file('eval_detector_metrics');            % the test set KPI 1 is read on
        if isfile(fk)
            M = load(fk, 'metrics'); metrics = M.metrics;
        end
        if isfile([R 'policy_evaluation.mat']), P = load([R 'policy_evaluation.mat']); end
        if isfile([R 'latency.mat']), L = load([R 'latency.mat'], 'LAT'); Lt = L.LAT; end
        if isfile([R 'kpi_summary.mat']), K = load([R 'kpi_summary.mat'], 'KPI'); Kp = K.KPI; end
    catch ME
        appLog(fig, ['KPI load problem: ' ME.message]);
    end

    for k = 1:6, setCard(ui, k, 'N/A', 'result file missing', c.mut); end
    if ~isempty(metrics)
        col = c.amber; if metrics.macro_f1_pct >= 90, col = c.green; end
        sub = sprintf('macro-F1 %.1f%% [%.1f-%.1f]  |  target >= 90%%', metrics.macro_f1_pct, metrics.ci95.macro_f1);
        if isfield(metrics, 'test_set'), sub = sprintf('%s  |  %s', sub, metrics.test_set); end
        setCard(ui, 1, sprintf('%.1f%%', metrics.overall_accuracy_pct), sub, col);
    end
    if ~isempty(P)
        cp = @(p) find(strcmp(P.POL, p));
        S1 = P.RES(1, :); iD = P.iDQN;
        rd = 100 * mean(S1{iD}.restored_post);
        setCard(ui, 2, sprintf('%.1f%%', rd), sprintf('restored cycles, single threats | rule+esc %.1f%%, table %.1f%%', ...
            100 * mean(S1{cp('rule_esc')}.restored_post), 100 * mean(S1{cp('table')}.restored_post)), c.accent);
        fa = P.KP.far(strcmp({P.KP.far.policy}, P.LBL{iD}));
        col = c.green; if fa.upper > 0.05, col = c.amber; end
        setCard(ui, 4, sprintf('%.2f%%', 100 * fa.p), sprintf('%d / %d clean episodes | 95%% upper %.2f%% (bound 5%%)', ...
            fa.k, fa.n, 100 * fa.upper), col);
        A = poolSets(P.RES(P.iThreat, :));
        [dm, dlo, dhi] = stats_ci('t', A{iD}.ret - A{cp('rule_esc')}.ret);
        col = c.red; if dlo > 0, col = c.green; end
        setCard(ui, 5, sprintf('%+.3f', dm), sprintf('return vs rule + escalation [%+.3f, %+.3f], threat sets', dlo, dhi), col);
        pv = P.KP.per_speed(:, strcmp(P.KP.show, P.POL{iD}));
        col = c.amber; if max(pv) - min(pv) <= 10, col = c.green; end
        setCard(ui, 6, sprintf('%.1f%%', min(pv)), sprintf('worst speed band, recovered (best %.1f%%) over %.0f-%.0f km/h', ...
            max(pv), P.KP.speed_bins(1), P.KP.speed_bins(end)), col);
    end
    if ~isempty(Lt)
        H = console_policy('lat_head', Lt);
        setCard(ui, 3, sprintf('%.2f ms', H.med), sprintf('median per cycle, %s | p95 %.2f ms | %s', ...
            H.chain, H.p95, Lt.device), c.accent);
    end
    if ~isempty(Kp)
        appLog(fig, sprintf('KPI summary: %s', strjoin(arrayfun(@(q) sprintf('%d %s', q.id, q.status), Kp, ...
            'UniformOutput', false), ' | ')));
        % KPI 4 and 5 as measured by measure_all_kpis.m (recovered episodes, per threat)
        k1 = Kp([Kp.id] == 1); k4 = Kp([Kp.id] == 4); k5 = Kp([Kp.id] == 5);
        t1 = []; if ~isempty(k1), t1 = console_policy('kpi1_head', k1.value); end
        if ~isempty(t1)                                  % KPI 1's headline: macro-F1 above the threshold chosen on validation
            col = c.green; if ~strcmp(k1.status, 'MET'), col = c.amber; end
            sub = sprintf('macro-F1 from %s | lowest class %s%% | target >= 90%%', t1{3}, t1{2});
            if ~isempty(metrics), sub = sprintf('%s | all frames: accuracy %.1f%%', sub, metrics.overall_accuracy_pct); end
            setCard(ui, 1, sprintf('%s%%', t1{1}), sub, col);
        end
        t4 = regexp(k4.value, 'lowest threat (\S+) ([\d.]+)%, (\d+) of (\d+) threats', 'tokens', 'once');
        if ~isempty(t4)
            col = c.green; if ~strcmp(k4.status, 'MET'), col = c.amber; end
            setCard(ui, 2, sprintf('%s / %s', t4{3}, t4{4}), sprintf('threats >= 90%% recovered | lowest %s %s%%', ...
                strrep(t4{1}, '_', ' '), t4{2}), col);
        end
        t5 = regexp(k5.value, '([+-][\d.]+) points.*\[([+-][\d.]+), ([+-][\d.]+)\]', 'tokens', 'once');
        if ~isempty(t5)
            col = c.green; if ~strcmp(k5.status, 'MET'), col = c.amber; end
            setCard(ui, 5, sprintf('%s pts', t5{1}), sprintf('recovered vs rule + escalation [%s, %s], threat sets', ...
                t5{2}, t5{3}), col);
        end
    end

    lect = console_core('kpi_lines', R);
    if isempty(lect), lect = {'no lecturer KPI lines in this folder (results/core_cnn.txt, results/kpi_summary.txt)'}; end
    ui.kLect.Value = lect;
    guardedPlot(@() plotConfusion(ui.kCm, metrics, c), ui.kCm, 'Confusion matrix', 'eval_detector_metrics.mat', c);
    guardedPlot(@() plotAccSnr(ui.kAcc, metrics, c), ui.kAcc, 'Accuracy vs Eb/N0', 'eval_detector_metrics.mat', c);
    guardedPlot(@() plotRecSnr(ui.kRec, P, c), ui.kRec, 'Restoration vs Eb/N0', 'policy_evaluation.mat', c);
    guardedPlot(@() plotLatency(ui.kLat, Lt, c), ui.kLat, 'Decision latency', 'latency.mat', c);
    guardedPlot(@() plotActions(ui.kAct, P, c), ui.kAct, 'DQN configuration per threat', 'policy_evaluation.mat', c);
    guardedPlot(@() plotSpeed(ui.kSpd, P, metrics, c), ui.kSpd, 'Robustness vs UAV speed', 'policy_evaluation.mat', c);
end

function A = poolSets(RR)
    A = RR(1, :);
    for si = 2:size(RR, 1)
        for pk = 1:size(RR, 2)
            fn = fieldnames(A{pk});
            for i = 1:numel(fn), A{pk}.(fn{i}) = [A{pk}.(fn{i}), RR{si, pk}.(fn{i})]; end
        end
    end
end

function setCard(ui, k, val, sub, col)
    ui.kpiVal(k).Text = val; ui.kpiVal(k).FontColor = col; ui.kpiSub(k).Text = sub;
end

function guardedPlot(fn, ax, ttl, srcName, c)
    legend(ax, 'off'); cla(ax);
    ax.XTickMode = 'auto'; ax.YTickMode = 'auto'; ax.XLimMode = 'auto'; ax.YLimMode = 'auto';
    ax.XTickLabelMode = 'auto'; ax.YTickLabelMode = 'auto';
    try
        ok = fn();
        if ~ok, placeholderAx(ax, ttl, [srcName ' missing'], c); end
    catch ME
        placeholderAx(ax, ttl, ['could not draw: ' ME.message], c);
    end
end

function placeholderAx(ax, ttl, msg, c)
    legend(ax, 'off'); cla(ax);
    ax.XTick = []; ax.YTick = []; ax.XLim = [0 1]; ax.YLim = [0 1];
    text(ax, 0.5, 0.5, msg, 'Color', c.mut, 'HorizontalAlignment', 'center', 'FontSize', 11, ...
        'FontName', c.font, 'Interpreter', 'none');
    setTitle(ax, ttl, c);
end

function ok = plotConfusion(ax, metrics, c)
    ok = ~isempty(metrics) && isfield(metrics, 'conf_mat');
    if ~ok, return; end
    cm = metrics.conf_mat; cmn = cm ./ max(sum(cm, 2), 1); n = size(cm, 1);
    imagesc(ax, cmn, [0 1]);
    colormap(ax, [linspace(0.10, 0.30, 64)', linspace(0.12, 0.75, 64)', linspace(0.17, 1.00, 64)']);
    nm = cellfun(@(x) strrep(x, '_', ' '), metrics.classes(:)', 'UniformOutput', false);
    ax.XTick = 1:n; ax.XTickLabel = nm; ax.XTickLabelRotation = 45;
    ax.YTick = 1:n; ax.YTickLabel = nm; ax.FontSize = 8; ax.YDir = 'reverse';
    for i = 1:n
        for j = 1:n
            if cm(i, j) > 0
                text(ax, j, i, sprintf('%d', cm(i, j)), 'HorizontalAlignment', 'center', ...
                    'FontSize', 7, 'Color', 'w');
            end
        end
    end
    xlabel(ax, 'Predicted', 'Color', c.mut); ylabel(ax, 'True', 'Color', c.mut);
    setTitle(ax, 'Confusion matrix (test set)', c);
end

function ok = plotAccSnr(ax, metrics, c)
    ok = ~isempty(metrics) && isfield(metrics, 'snr_breakdown');
    if ~ok, return; end
    sb = metrics.snr_breakdown; snr = [sb.snr_db]; acc = [sb.accuracy_pct];
    hold(ax, 'on');
    plot(ax, snr, acc, '-o', 'LineWidth', 2, 'Color', c.accent, 'MarkerFaceColor', c.accent);
    yline(ax, 90, '--', 'Color', c.red, 'LineWidth', 1.2);
    hold(ax, 'off');
    ax.XTick = snr; ax.YLim = [max(0, floor(min(acc)/5)*5 - 5) 100]; grid(ax, 'on');
    xlabel(ax, 'Eb/N0 (dB)', 'Color', c.mut); ylabel(ax, 'Accuracy (%)', 'Color', c.mut);
    setTitle(ax, sprintf('Detection accuracy vs Eb/N0  (overall %.1f%%, red = 90%% target)', metrics.overall_accuracy_pct), c);
end

function ok = plotRecSnr(ax, P, c)
    ok = ~isempty(P); if ~ok, return; end
    hold(ax, 'on');
    h = plot(ax, P.KP.ebno, P.KP.per_ebno, '-o', 'LineWidth', 1.5, 'MarkerSize', 4);
    hold(ax, 'off'); ax.XTick = P.KP.ebno; ax.YLim = [0 105]; grid(ax, 'on');
    xlabel(ax, 'Eb/N0 (dB)', 'Color', c.mut); ylabel(ax, 'restored cycles after onset (%)', 'Color', c.mut);
    legend(ax, h, P.KP.show_lbl, 'Location', 'eastoutside', 'TextColor', c.txt, 'Color', c.panelBg, ...
        'EdgeColor', c.mut, 'FontSize', 7, 'Interpreter', 'none');
    setTitle(ax, 'Restoration vs Eb/N0 (single threats, test pools)', c);
end

function ok = plotLatency(ax, Lt, c)
    ok = ~isempty(Lt); if ~ok, return; end
    b = bar(ax, [Lt.median_ms; Lt.p95_ms]'); b(1).FaceColor = c.accent; b(2).FaceColor = c.amber;
    ax.XTick = 1:numel(Lt.names); ax.XTickLabel = Lt.names; ax.XTickLabelRotation = 30;
    ax.FontSize = 8; grid(ax, 'on'); ylabel(ax, 'ms', 'Color', c.mut);
    legend(ax, {'median', 'p95'}, 'TextColor', c.txt, 'Color', c.panelBg, 'EdgeColor', c.mut, 'FontSize', 8);
    H = console_policy('lat_head', Lt);
    setTitle(ax, sprintf('Latency per cycle, %s: %.2f ms median, %.2f ms p95', H.chain, H.med, H.p95), c);
end

function ok = plotActions(ax, P, c)
    % Most frequent configuration of the deployed policy at episode end, per single threat
    ok = ~isempty(P) && isfield(P, 'top_cfg') && ~isempty(P.top_cfg); if ~ok, return; end
    T = P.top_cfg; n = numel(T);
    barh(ax, 100 * [T.share], 0.6, 'FaceColor', c.accent, 'EdgeColor', 'none');
    ax.YTick = 1:n; ax.YDir = 'reverse'; ax.FontSize = 8; ax.XLim = [0 100]; grid(ax, 'on');
    ax.YTickLabel = arrayfun(@(t) sprintf('%s: %s', strrep(t.threat, '_', ' '), actionLabel(t.action)), T, ...
        'UniformOutput', false);
    xlabel(ax, '% of test episodes', 'Color', c.mut);
    setTitle(ax, 'Most frequent configuration at episode end, per threat', c);
end

function ok = plotSpeed(ax, P, metrics, c)
    haveOff = ~isempty(metrics) && isfield(metrics, 'speed_breakdown') && ~isempty(metrics.speed_breakdown);
    ok = ~isempty(P) || haveOff; if ~ok, return; end
    hold(ax, 'on'); h = gobjects(0); nm = {};
    if ~isempty(P)
        b = P.KP.speed_bins; mid = (b(1:end-1) + b(2:end)) / 2;
        pv = P.KP.per_speed(:, strcmp(P.KP.show, P.POL{P.iDQN}));
        h(end+1) = plot(ax, mid, pv, '-s', 'LineWidth', 1.8, 'Color', c.amber, 'MarkerFaceColor', c.amber);
        nm{end+1} = [ternaryStr(strcmp(P.POL{P.iDQN}, 'rule_sel'), 'Deployed rule', 'DQN') ' recovered episodes (%)'];
    end
    if haveOff
        sb = metrics.speed_breakdown; mid = ([sb.speed_lo_kmh] + [sb.speed_hi_kmh]) / 2;
        h(end+1) = plot(ax, mid, [sb.accuracy_pct], '--^', 'LineWidth', 1.6, 'Color', c.green, 'MarkerFaceColor', c.green);
        nm{end+1} = 'detector test accuracy (%)';
    end
    hold(ax, 'off'); grid(ax, 'on'); ax.YLim = [0 105];
    xlabel(ax, 'UAV speed (km/h)', 'Color', c.mut); ylabel(ax, '%', 'Color', c.mut);
    legend(ax, h, nm, 'Location', 'southeast', 'TextColor', c.txt, 'Color', c.panelBg, 'EdgeColor', c.mut, 'FontSize', 8);
    setTitle(ax, 'Robustness vs UAV speed (Doppler)', c);
end

%% =====================================================================
%% ======================  SURVIVABILITY TAB LOADER  ====================
%% =====================================================================
function updateSurvMap(fig)
    data = fig.UserData; env = data.env; ui = data.ui; c = data.colors;
    ax = ui.survAx; legend(ax, 'off'); cla(ax);
    if isempty(env.surv)
        placeholderAx(ax, 'Survivability map', 'data/survivability_boundary.mat missing - run map_survivability_boundary', c);
        ui.survSummary.Value = {'No survivability data.'};
        return;
    end
    ax.XTickMode = 'auto'; ax.YTickMode = 'auto';
    mapKey = ui.survMapDD.Value;
    gd = env.surv.(['grid_data_' mapKey]);
    tname = ui.survThreatDD.Value;
    gi = find(strcmp({gd.threat}, tname), 1);
    if isempty(gi), return; end
    g = gd(gi); snrPts = env.surv.SNR_points;
    nL = numel(g.levels); nS = numel(snrPts);

    pal = [0.10 0.12 0.16; c.green; c.amber; c.red];      % row 1 = no data, rows 2..4 = R / M / X
    img = zeros(nL, nS, 3);
    for i = 1:nL
        for j = 1:nS
            img(i, j, :) = pal(g.status(i, j) + 1, :);
        end
    end
    image(ax, img);
    ax.YDir = 'reverse'; ax.XLim = [0.5 nS + 0.5]; ax.YLim = [0.5 nL + 0.5];
    ax.XTick = 1:nS; ax.XTickLabel = compose('%g', snrPts);
    ax.YTick = 1:nL; ax.YTickLabel = compose('%g', g.levels);
    hold(ax, 'on');
    for i = 1:nL
        for j = 1:nS
            if ~isnan(g.ratio(i, j))
                text(ax, j, i, sprintf('%.2g', g.ratio(i, j)), 'HorizontalAlignment', 'center', ...
                    'Color', [0.05 0.05 0.08], 'FontWeight', 'bold', 'FontSize', 11, 'FontName', c.font);
            else
                text(ax, j, i, '-', 'HorizontalAlignment', 'center', 'Color', c.mut, 'FontSize', 11);
            end
        end
    end
    lr = getappdata(fig, 'lastRun');
    if isfield(g, 'base'), gname = g.base; else, gname = tname; end
    if ~isempty(lr) && strcmp(lr.threat, gname) && lr.level >= 1 && lr.level <= nL
        j = find(snrPts == lr.snr, 1);
        if ~isempty(j)
            plot(ax, j, lr.level, 'p', 'MarkerSize', 22, 'MarkerFaceColor', 'w', 'MarkerEdgeColor', 'k', 'LineWidth', 1.2);
            text(ax, j, lr.level + 0.36, 'last live run', 'Color', 'w', 'FontSize', 9, ...
                'HorizontalAlignment', 'center', 'FontName', c.font);
        end
    end
    hold(ax, 'off');
    xlabel(ax, 'Eb/N0 (dB)', 'Color', c.mut); ylabel(ax, 'Severity level (low -> high)', 'Color', c.mut);
    if strcmp(mapKey, 'A'), mt = 'Map A - without goodput loss'; else, mt = 'Map B - any action (incl. rate reduction, FEC)'; end
    setTitle(ax, [mt ' : ' niceName(tname)], c);

    % ---- summary text ----
    stAll = [];
    for k = 1:numel(gd), stAll = [stAll; gd(k).status(:)]; end %#ok<AGROW>
    stAll = stAll(stAll > 0); st = g.status(g.status > 0);
    L = {sprintf('%s (all threats)', mt), ...
         sprintf('  states mapped : %d', numel(stAll)), ...
         sprintf('  recoverable   : %.1f%%', 100*mean(stAll == 1)), ...
         sprintf('  marginal      : %.1f%%', 100*mean(stAll == 2)), ...
         sprintf('  non-recover.  : %.1f%%', 100*mean(stAll == 3)), '', ...
         sprintf('%s only:', niceName(tname)), ...
         sprintf('  recoverable %d | marginal %d | non-rec. %d', sum(st == 1), sum(st == 2), sum(st == 3)), ''};
    gapLines = {};
    for k = 1:numel(env.surv.grid_data_A)
        a = env.surv.grid_data_A(k).status; b = env.surv.grid_data_B(k).status;
        [ri, ci] = find(a == 3 & (b == 1 | b == 2));
        for m = 1:numel(ri)
            gapLines{end+1} = sprintf('  %s: level %g @ %g dB', env.surv.grid_data_A(k).threat, ... %#ok<AGROW>
                env.surv.grid_data_A(k).levels(ri(m)), snrPts(ci(m)));
        end
    end
    L{end+1} = 'Gap cells (survive via margin/rate,';
    L{end+1} = 'threat NOT neutralized):';
    if isempty(gapLines), L{end+1} = '  none'; else, L = [L gapLines]; end
    ui.survSummary.Value = L(:);
end