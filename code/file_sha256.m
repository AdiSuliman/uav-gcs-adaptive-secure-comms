function h = file_sha256(f, id)
%FILE_SHA256  SHA-256 of a file's bytes, lower-case hex as sha256sum prints it.
%   h = file_sha256(f)       a file that cannot be opened fails in fread
%   h = file_sha256(f, id)   a file that cannot be opened fails with the error id id
md = java.security.MessageDigest.getInstance('SHA-256');
fid = fopen(f, 'r');
if nargin > 1, assert(fid > 0, id, 'cannot read %s', f); end
if fid > 0, c = onCleanup(@() fclose(fid)); end
while true
    b = fread(fid, 2^24, '*uint8');
    if isempty(b), break; end
    md.update(b);
end
h = lower(reshape(dec2hex(typecast(md.digest(), 'uint8'), 2)', 1, []));
end
