function tmp_workdir(tc)
% Keeps the current folder in tc.TestData.cwd, makes a new temporary folder tc.TestData.tmp
% and moves into it (teardownOnce moves back to tc.TestData.cwd).
tc.TestData.cwd = pwd;
tc.TestData.tmp = tempname; mkdir(tc.TestData.tmp); cd(tc.TestData.tmp);
end
