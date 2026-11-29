function varargout = idle_cache(cmd, varargin)
%IDLE_CACHE  The idle time's channel powers of the runs of one pool_cell.m call (idle_rssi.m).
%   M = idle_cache('new')                        an empty cache (a containers.Map, a handle)
%   [ck, V] = idle_cache('get', M, p, ctx, nc)   the run's key and the powers kept under it
%                                                (frames x nc cell, empty where not kept)
%   idle_cache('put', M, ck, V)                  keeps V under the key
%   n = idle_cache('bytes', M)                   bytes of the kept powers
%   The key holds every input of the powers: the run's block values (idle_context.m) but the
%   Level gain, the in-band cap's reference, the calibration errors and the gated jammers'
%   timing, the params idle_rssi.m reads for them and the number of components. Keys are
%   compared byte for byte (class, size and every bit of each value).
switch cmd
    case 'new'
        varargout{1} = containers.Map('KeyType', 'double', 'ValueType', 'any');
    case 'get'
        [M, p, ctx, nc] = varargin{:};
        ck = struct('b', getByteStreamFromArray(run_key(p, ctx, nc)), 'e', 0);
        V = cell(0, nc);
        for e = 1:M.Count
            E = M(e);
            if isequal(E.b, ck.b), ck.e = e; V = E.V; break; end
        end
        varargout = {ck, V};
    case 'put'
        [M, ck, V] = varargin{:};
        e = ck.e; if e == 0, e = M.Count + 1; end
        M(e) = struct('b', ck.b, 'V', {V});
    case 'bytes'
        M = varargin{1}; n = 0;
        for e = 1:M.Count
            V = M(e).V; w = whos('V'); n = n + w.bytes;
        end
        varargout{1} = n;
    otherwise
        error('idle_cache:cmd', 'idle_cache: unknown command %s', cmd);
end
end

function k = run_key(p, ctx, nc)
f = {'active_threat', 'benign_occ', 'chain_amp_db', 'chain_phase_deg', 'tone_offset_hz', 'n_rx', 'tdl', 'tdl_max_ns', ...
    'tdl_step_ns', 'symbol_rate', 'sps', 'cycle_s', 'samples_per_frame', 'idle_rssi_hz', 'carrier_freq', 'c_light', ...
    'wobble_arm_m', 'ant_spacing_wl', 'int_los_doppler'};
on = isfield(p, f); v = cell(size(f));
for i = find(on), v{i} = p.(f{i}); end
k = {rmfield(ctx, {'lev', 'cap', 'cal', 'gate'}), f, on, v, nc};
end
