function export_gui_bundle(target, root, adopt)
%EXPORT_GUI_BUNDLE  Copy what the operator console needs from this checkout's trained
%   system into target/rx<n_rx> (default: profiles/ under the project root), so one
%   console switches between the antenna profiles (demo_gui.m, 'UAV antennas' menu).
%   export_gui_bundle                  into profiles/ of this checkout
%   export_gui_bundle(target)          into another folder (the launcher collects the
%                                      three profiles in the main checkout)
%   export_gui_bundle(target, root)    from the checkout at root
%   export_gui_bundle(target, root, adopt)   with the adopted settings of the manifest(s) adopt
%                                      (a path or a cell of paths of adoption.json, adopt_reading.m)
%                                      in profile.json (field adopt, adopt_options.m), which the
%                                      console reads at its start; none by default: the registered chain
%   The bundle mirrors the repository layout (params.mat, profile.json, data/, results/),
%   without the multi-GB dataset files: the normalisation statistics come as
%   data/gui_norm_stats.mat, and the clean-link reference of the decision layer as a small
%   data/policy_pools.mat holding clean_ref alone (clean_ber_ref.m reads nothing else): the
%   export stops when the pools hold none, its table has a missing or non-finite value, or
%   the bundle's reference is not finite, or its mean clean BER at 9 dB (clean_ref.ber) is
%   outside 3e-4 to 6e-3 (console_ref_range.m), because the link monitor would fall back to its
%   floor and alarm on a clean link, or judge the link on a stale table. The three-state
%   CNN (data/core_cnn_model.mat, not a reduced chain check) and its report
%   (results/core_cnn.txt) come along when present, and so does results/adoption_note.txt of an
%   adopted checkout (the console's KPI tab names it as the source of the KPI numbers). A result of another detector or deployed
%   policy, or older than its inputs (result_status.m), is not exported, and a KPI summary
%   older than the evaluation or the latency it reads neither; an optional file not exported
%   is removed from the bundle as well: the console shows no stale number. The checkout at
%   root is only read: statistics newer than its cache are written into the bundle alone.
if nargin < 2 || isempty(root), root = project_root(); end
if nargin < 3, adopt = {}; end
ad = adopt_of(adopt);
if nargin < 1 || isempty(target), target = fullfile(root, 'profiles'); end
S = load(fullfile(root, 'params.mat')); n = S.params.n_rx;
dst = fullfile(target, sprintf('rx%d', n));
for d = {'', 'data', 'results'}
    if ~isfolder(fullfile(dst, d{1})), mkdir(fullfile(dst, d{1})); end
end
nc = fullfile(root, 'data', 'gui_norm_stats.mat'); sp = fullfile(root, 'data', 'splits.mat');
norm_new = isfile(sp) && (~isfile(nc) || dir(nc).datenum < dir(sp).datenum);
if norm_new                                              % into the bundle only: the checkout is read, never written
    nm = split_norm(sp);
    feat_mean = nm.feat_mean; feat_std = nm.feat_std; %#ok<NASGU>
    save(fullfile(dst, 'data', 'gui_norm_stats.mat'), 'feat_mean', 'feat_std');
end
need = {'params.mat', 'data/trained_detector.mat', 'data/trained_dqn.mat', 'data/ood_thresholds.mat'};
if ~norm_new, need{end+1} = 'data/gui_norm_stats.mat'; end
opt = {'data/fusion.mat', 'data/drop_threshold.mat', 'data/survivability_boundary.mat', ...
    'results/eval_detector_metrics.mat', 'results/eval_detector_metrics_fresh2.mat', 'results/eval_detector_metrics_fresh3.mat', ...
    'results/policy_evaluation.mat', ...
    'results/latency.mat', 'results/kpi_summary.mat', 'results/kpi_summary.txt', ...
    'data/core_cnn_model.mat', 'results/core_cnn.txt'};
for f = need
    src = fullfile(root, f{1});
    if ~isfile(src), error('export_gui_bundle:missing', 'missing %s: run the pipeline first', f{1}); end
    copyfile(src, fullfile(dst, f{1}));
end
export_clean_ref(root, dst);
c0 = cd(root); back = onCleanup(@() cd(c0)); RS = result_status(); clear back
bad = {RS([RS.stale]).file};
kp = fullfile(root, 'results', 'kpi_summary.mat');
if isfile(kp) && any(cellfun(@(f) isfile(fullfile(root, f)) && dir(fullfile(root, f)).datenum > dir(kp).datenum, ...
        {'results/policy_evaluation.mat', 'results/latency.mat', 'results/edge_map.mat'}))
    bad{end+1} = 'results/kpi_summary.mat';
end
if ismember('results/kpi_summary.mat', bad), bad{end+1} = 'results/kpi_summary.txt'; end
cm = fullfile(root, 'data', 'core_cnn_model.mat');
if isfile(cm) && ismember('smoke', who('-file', cm)) && isequal(load(cm, 'smoke').smoke, true)
    bad{end+1} = 'data/core_cnn_model.mat';              % a reduced chain check is no model to show
end
miss = {}; stale = {};
for f = opt
    src = fullfile(root, f{1}); out = fullfile(dst, f{1});
    if ~ismember(f{1}, bad) && isfile(src), copyfile(src, out); continue; end
    if isfile(out), delete(out); end                     % no older copy stays in the bundle
    if ismember(f{1}, bad), stale{end+1} = f{1}; else, miss{end+1} = f{1}; end %#ok<AGROW>
end
nt = fullfile(root, 'results', 'adoption_note.txt'); nto = fullfile(dst, 'results', 'adoption_note.txt');
if isfile(nt), copyfile(nt, nto); elseif isfile(nto), delete(nto); end      % the reading the KPI tab states
fid = fopen(fullfile(dst, 'profile.json'), 'w');
if isempty(fieldnames(ad))
    fprintf(fid, '{"profile":"%d UAV antennas","n_rx":%d}\n', n, n);
else
    fprintf(fid, '%s\n', jsonencode(struct('profile', sprintf('%d UAV antennas', n), 'n_rx', n, 'adopt', ad)));
end
fclose(fid);
fid = fopen(fullfile(dst, 'gui_bundle.marker'), 'w');                  % demo_gui starts only where this file is
fprintf(fid, 'GUI bundle of %d UAV antennas written by export_gui_bundle\n', n);
fclose(fid);
fprintf('GUI bundle: %d UAV antennas -> %s\n', n, dst);
if ~isempty(miss), fprintf('  not exported (not produced yet; none in the bundle): %s\n', strjoin(miss, ', ')); end
if ~isempty(stale)
    warning('export_gui_bundle:stale', 'not exported (stale, result_status.m; none in the bundle): %s', strjoin(stale, ', '));
end
end

function ad = adopt_of(adopt)
% CFG.adopt of the manifests, checked by adopt_options.m; a name in two manifests needs the same setting.
if ischar(adopt) || isstring(adopt), adopt = cellstr(adopt); end
ad = struct();
for k = 1:numel(adopt)
    if ~isfile(adopt{k}), error('export_gui_bundle:adopt', 'no adoption manifest %s', adopt{k}); end
    a = adopt_reading('cfg', jsondecode(fileread(adopt{k}))).adopt;
    for f = fieldnames(a)'
        if isfield(ad, f{1}) && ~strcmp(ad.(f{1}), a.(f{1}))
            error('export_gui_bundle:adopt', 'adoption %s is %s in one manifest and %s in another', f{1}, ad.(f{1}), a.(f{1}));
        end
        ad.(f{1}) = a.(f{1});
    end
end
if ~isempty(fieldnames(ad)), adopt_options(struct('adopt', ad)); end
end

function export_clean_ref(root, dst)
% The clean-link reference of the pools into the bundle, then read back through clean_ber_ref.m
% from the bundle's own folder: a bundle whose reference is not finite is not left behind.
pp = fullfile(root, 'data', 'policy_pools.mat');
if ~isfile(pp) || ~ismember('clean_ref', who('-file', pp))
    error('export_gui_bundle:clean_ref', ['%s holds no clean_ref (build_policy_pools.m, clean_ref_rebuild.m): ' ...
        'the console cannot judge a link without the clean reference'], pp);
end
L = load(pp, 'clean_ref'); clean_ref = L.clean_ref;
ok = all(isfield(clean_ref, {'ebno', 'ber', 'ber_est'})) && numel(clean_ref.ebno) >= 2;
for f = {'ebno', 'ber', 'ber_est', 'plr_fec'}               % clean_ber_ref.m floors a NaN in the table, so it is checked here
    if ok && isfield(clean_ref, f{1}), ok = all(isfinite(clean_ref.(f{1})(:))); end
end
if ~ok
    error('export_gui_bundle:clean_ref', 'the clean_ref in %s lacks ebno, ber or ber_est, or holds a value that is not finite: not exported', pp);
end
out = fullfile(dst, 'data', 'policy_pools.mat');
save(out, 'clean_ref');
c0 = cd(dst); back = onCleanup(@() cd(c0));
clean_ber_ref('reset');
b = clean_ber_ref(9, 'ber_est');
t = clean_ber_ref(9, 'ber');                                 % the mean clean BER, the pre-registered value
clean_ber_ref('reset');
clear back
r = console_ref_range();
if ~isfinite(b)
    delete(out);
    error('export_gui_bundle:clean_ref', 'the clean reference in %s is not finite at 9 dB: not exported', pp);
elseif ~(t >= r(1) && t <= r(2))
    delete(out);
    error('export_gui_bundle:clean_ref', ['the clean reference in %s has a mean BER of %.2e at 9 dB, outside %.0e to %.0e ' ...
        '(docs/clean_ref_protocol.md): not exported'], pp, t, r(1), r(2));
end
end
