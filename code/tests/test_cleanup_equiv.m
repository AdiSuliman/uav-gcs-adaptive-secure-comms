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

%% ---------- helpers ----------
function ternary_vs(tc, rels, name)
% ternary equals the local copy name of each file on logical, numeric, char, cell, struct and
% empty conditions and values; a condition if cannot read fails with the same error.
C = {true, false, 1, 0, [1 1], [1 0], [], logical([]), zeros(0, 3), 'abc', '', {1}, {}, struct('a', 1), ...
    struct([]), NaN, int8(2), single(0)};
V = {'x', '', 3, [], {1, 'b'}, {}, struct('q', 2), struct([]), 1:3, true};
for r = 1:numel(rels)
    old = old_fn(tc, rels{r}, {name}, sprintf('ter%d', r));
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
