function out = ternary(c, a, b)
%TERNARY  a when c holds, else b (both are evaluated by the caller).
if c, out = a; else, out = b; end
end
