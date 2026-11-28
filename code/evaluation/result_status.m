function S = result_status()
%RESULT_STATUS  Whether the result files the KPIs and the exports read belong to the
%   current detector, decision layer and link model. Run from the repository root.
%   S: struct array, one entry per file: file, present, stale (it belongs to another
%   detector or deployed policy, or is older than an input it reads), why.
%     results/latency.mat           LAT.det_id and LAT.policy_stamp (measure_latency.m) are
%                                   the current detector's (detector_id.m of
%                                   data/trained_detector.mat with the fusion and the
%                                   unknown-threat threshold) and the current deployed
%                                   policy's (policy_stamp.m of data/trained_dqn.mat); newer
%                                   than data/trained_dqn.mat
%     results/policy_evaluation.mat KP.policy_stamp the current one; newer than
%                                   data/trained_dqn.mat
%     results/edge_map.mat          EM.det_id and EM.policy_stamp the current ones; newer
%                                   than results/policy_evaluation.mat
%     results/phy_validation.txt    run on the parameters of params.mat (params_id.m; its time
%                                   when the report carries no identity)
%     results/eval_detector_metrics.mat  newer than the detector's training and than the
%                                   fusion (data/fusion.mat: the monitor's class); the same
%                                   for the third and fourth test sets' readings (_fresh2,
%                                   _fresh3) when present; the fourth set's reading cannot
%                                   be rerun, so data/trained_detector.mat, ood_thresholds.mat
%                                   and fusion.mat stay as they were from B3r on, but for D111's
%                                   FM.unk (unk_write.m 'base_ok': the class path is unchanged)
%   A file without its identity fields counts as stale, and so does a file that carries the
%   detector's identity when that identity cannot be computed.
cur_det = ''; cur_pol = ''; t_det = -inf; det_err = '';
if all(isfile({'data/trained_detector.mat', 'data/ood_thresholds.mat'}))
    D = load('data/trained_detector.mat', 'trained_at', 'ood');
    if isfield(D, 'trained_at'), t_det = D.trained_at; end
    try
        cur_det = detector_id(D.trained_at, D.ood, fusion_model());
    catch e
        det_err = sprintf('detector identity not computable (%s)', e.message);
    end
end
if isfile('data/trained_dqn.mat')
    Q = load('data/trained_dqn.mat', 'agent', 'confirm', 'alarm_mode', 'drop_db', 'deployed', 'rule_sel', 'det_id', 'maha_thr', 'dec');
    cur_pol = policy_stamp(Q);
end
t = @(f) file_time(f);
S = struct('file', {}, 'present', {}, 'stale', {}, 'why', {});
f = 'results/latency.mat'; why = {};
if isfile(f)
    L = load(f, 'LAT'); L = L.LAT;
    why = [why, det_check(L, cur_det, det_err), id_check(L, 'policy_stamp', cur_pol, 'another deployed policy')];
    if t(f) < t('data/trained_dqn.mat'), why{end+1} = 'older than data/trained_dqn.mat'; end
end
S(end+1) = entry(f, why);
f = 'results/policy_evaluation.mat'; why = {};
if isfile(f)
    P = load(f, 'KP'); P = P.KP;
    why = id_check(P, 'policy_stamp', cur_pol, 'another deployed policy');
    if t(f) < t('data/trained_dqn.mat'), why{end+1} = 'older than data/trained_dqn.mat'; end
end
S(end+1) = entry(f, why);
f = 'results/edge_map.mat'; why = {};
if isfile(f)
    E = load(f, 'EM'); E = E.EM;
    why = [det_check(E, cur_det, det_err), id_check(E, 'policy_stamp', cur_pol, 'another deployed policy')];
    if t(f) < t('results/policy_evaluation.mat'), why{end+1} = 'older than results/policy_evaluation.mat'; end
end
S(end+1) = entry(f, why);
f = 'results/phy_validation.txt'; why = {};
if isfile(f)
    tk = regexp(fileread(f), 'params_id (\w+)', 'tokens', 'once');
    if isempty(tk) && t(f) < t('params.mat'), why = {'older than params.mat (the link model)'};
    elseif ~isempty(tk) && isfile('params.mat') && ~strcmp(tk{1}, params_id(load('params.mat').params))
        why = {'run on other link-model parameters'};
    end
end
S(end+1) = entry(f, why);
for f = {'results/eval_detector_metrics.mat', 'results/eval_detector_metrics_fresh2.mat', 'results/eval_detector_metrics_fresh3.mat'}
    if contains(f{1}, '_fresh') && ~isfile(f{1}), continue; end
    why = {};
    if isfile(f{1}) && t(f{1}) < t_det
        if contains(f{1}, '_fresh3')                    % B3r reads its set once
            why{end+1} = ['older than the detector''s training: the fourth set was read once with an earlier detector; ' ...
                'cannot be reread, see docs/d91_set4.md']; %#ok<AGROW>
        else
            why{end+1} = 'older than the detector''s training'; %#ok<AGROW>
        end
    end
    if isfile(f{1}) && t(f{1}) < t('data/fusion.mat')
        if contains(f{1}, '_fresh3') && unk_write('base_ok', 'data/fusion.mat', 'results/fresh3_read_started.txt')
            % the fusion differs from the one B3r read only by FM.unk (D111): its class is the same
        elseif contains(f{1}, '_fresh3')                % B3r reads its set once
            why{end+1} = ['older than data/fusion.mat: the fourth set was read once with an earlier fusion; ' ...
                'cannot be reread, see docs/d91_set4.md']; %#ok<AGROW>
        else
            why{end+1} = 'older than data/fusion.mat (rerun its reading, B3 or B3m)'; %#ok<AGROW>
        end
    end
    S(end+1) = entry(f{1}, why); %#ok<AGROW>
end
end

function why = id_check(X, field, cur, what)
% Reason the identity field of X is not the current one ({} when it is).
why = {};
if isempty(cur), return; end
if ~isfield(X, field) || isempty(X.(field)), why = {sprintf('no %s', field)};
elseif ~strcmp(X.(field), cur), why = {sprintf('%s of %s', field, what)};
end
end

function why = det_check(X, cur, err)
% Reason the detector identity of X is not the current one; err when that cannot be computed.
if ~isempty(err), why = {err}; else, why = id_check(X, 'det_id', cur, 'another detector'); end
end

function e = entry(f, why)
e = struct('file', f, 'present', isfile(f), 'stale', isfile(f) && ~isempty(why), 'why', strjoin(why, '; '));
end

function t = file_time(f)
if isfile(f), t = dir(f).datenum; else, t = -inf; end
end
