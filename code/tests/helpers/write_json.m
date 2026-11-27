function write_json(f, s)
% Writes the JSON text s to the file f.
fid = fopen(f, 'w'); fprintf(fid, '%s', s); fclose(fid);
end
