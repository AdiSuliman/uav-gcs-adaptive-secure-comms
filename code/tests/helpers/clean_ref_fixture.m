function clean_ref_fixture()
% Saves the tests' clean-link table as data/policy_pools.mat in the current folder, the file
% clean_ber_ref.m reads (past bug 16: the reference comes from the working folder). Clears
% clean_ber_ref's cache before and after a check that the table reads finite.
mkdir('data');
clean_ref = struct('ebno', 0:3:15, 'ber_est', [4e-2 1.2e-2 3e-3 8e-4 2e-4 5e-5], ...
    'plr_fec', [0.3 0.1 0.03 0.01 0.003 0.001]);
save('data/policy_pools.mat', 'clean_ref');
clear('clean_ber_ref');
assert(all(isfinite(clean_ber_ref(clean_ref.ebno, 'ber_est'))) && all(isfinite(clean_ber_ref(clean_ref.ebno, 'plr_fec'))), ...
    'clean_ref_fixture: the clean reference in data/policy_pools.mat is not finite');
clear('clean_ber_ref');
end
