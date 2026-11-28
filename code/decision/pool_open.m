function turn = pool_open(n, rh)
%POOL_OPEN  Takes the parallel turn, opens a process pool of n workers and starts each worker in its
%   own folder (pool_worker_init.m).
%   turn = pool_open(n)         turn gives the turn back (and closes the pool) when cleared: hold
%                               it to the stage end; clear the caller's old turn first
%   turn = pool_open(n, true)   also rehash on each worker (a pool kept from an earlier stage)
assert(nargout == 1, 'pool_open:nargout', 'hold the returned turn to the stage end');
if nargin < 2, rh = false; end
parallel_turn('take'); turn = onCleanup(@() parallel_turn('give'));   % one heavy parallel stage at a time on this computer
pl = gcp('nocreate');
if isempty(pl) || pl.NumWorkers ~= n
    delete(pl); pl = parpool('Processes', n); %#ok<NASGU>
end
repo = pwd;
spmd
    pool_worker_init(repo);
    if rh, rehash; end
end
end
