function p = params_checked()
%PARAMS_CHECKED  The link parameters of params.mat, checked against what A0 writes now.
%   p = params_checked() loads params.mat and stops (params_checked:changed) when its params_id
%   differs from the one init_params gives with this folder's profile.json: the file is not what
%   A0 wrote for this checkout. init_params runs in a temporary folder, so params.mat is not
%   rewritten. Without a params.mat (a standalone run) init_params writes it, as A0 does.
if ~isfile('params.mat')
    p = run_init();
    return
end
p = load('params.mat').params;
d = tempname; mkdir(d);
c0 = cd(d); back = onCleanup(@() leave(c0, d));
if isfile(fullfile(c0, 'profile.json')), copyfile(fullfile(c0, 'profile.json'), 'profile.json'); end
q = run_init();
clear back
if ~strcmp(params_id(p), params_id(q))
    error('params_checked:changed', ['params.mat (params_id %s, n_rx %d) is not what init_params gives for this ' ...
        'checkout (params_id %s, n_rx %d): run A0 again, or restore params.mat'], params_id(p), p.n_rx, params_id(q), q.n_rx);
end
end

function params = run_init()
% init_params is a script: it runs here, in a workspace of its own, and writes params.mat to the current folder.
evalc('init_params');
params = load('params.mat').params;
end

function leave(c0, d)
cd(c0);
try, rmdir(d, 's'); catch, end %#ok<NOCOM,CTCH>
end
