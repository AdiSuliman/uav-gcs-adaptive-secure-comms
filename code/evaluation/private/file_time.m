function t = file_time(f)
%FILE_TIME  Modification time of f as a datenum, -Inf when there is no such file.
if isfile(f), t = dir(f).datenum; else, t = -inf; end
end
