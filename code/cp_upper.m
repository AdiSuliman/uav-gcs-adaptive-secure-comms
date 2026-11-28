function u = cp_upper(k, n, nan_empty)
%CP_UPPER  One-sided 95% Clopper-Pearson upper bound of a binomial proportion.
%   u = cp_upper(k, n)         1 when k >= n, no trials included
%   u = cp_upper(k, n, true)   NaN without trials (n == 0)
if nargin > 2 && nan_empty
    if n == 0, u = NaN; elseif k >= n, u = 1; else, u = betaincinv(0.95, k + 1, n - k); end
else
    if k >= n, u = 1; else, u = betaincinv(0.95, k + 1, n - k); end
end
end
