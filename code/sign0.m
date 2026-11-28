function y = sign0(x)
%SIGN0  sign(x) with 1 for x == 0.
y = sign(x); y(y == 0) = 1;
end
