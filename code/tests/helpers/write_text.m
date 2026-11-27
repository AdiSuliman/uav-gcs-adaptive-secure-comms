function write_text(f, s)
% Writes the text s to the file f.
fid = fopen(f, 'w'); fprintf(fid, '%s', s); fclose(fid);
end
