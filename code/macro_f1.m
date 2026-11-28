function m = macro_f1(y, yh, C)
%MACRO_F1  Macro-F1 of integer labels 1..C (y true, yh predicted); a class with no true and no
%   predicted frame counts 0. eval_unseen_snr.m keeps its own string-label macro_f1.
f = zeros(1, C);
for c = 1:C
    tp = sum(yh == c & y == c); fp = sum(yh == c & y ~= c); fn = sum(yh ~= c & y == c);
    f(c) = 2 * tp / max(2 * tp + fp + fn, 1);
end
m = mean(f);
end
