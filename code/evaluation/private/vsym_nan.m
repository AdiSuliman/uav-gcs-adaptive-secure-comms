function s = vsym_nan(v)
%VSYM_NAN  Verdict of edge_verdict.m as a letter: N NOT COMMITTED, U UNDETERMINED, C COMMITTED;
%   '-' for NaN (no verdict).
if isnan(v), s = '-'; else, s = {'N', 'U', 'C'}; s = s{v + 2}; end
end
