function cf = monitor_cf(name)
%MONITOR_CF  The confirmation m/n of a monitor name: 'class_drop 3/3' -> [3 3].
tk = strsplit(name);
cf = sscanf(tk{2}, '%d/%d')';
end
