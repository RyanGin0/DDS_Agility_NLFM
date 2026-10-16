function result = save_dpd_image(path, image, metadata)
%SAVE_DPD_IMAGE Write validated bytes and a canonical .dpdimg.json sidecar.
if nargin < 3, metadata = struct(); end
if ~isstruct(metadata) || ~isscalar(metadata)
    error('WP8A:Validation', 'manifest metadata must be a scalar struct');
end
if isfield(metadata, 'model_kind'), modelKind = metadata.model_kind; else, modelKind = 'manual'; end
if isfield(metadata, 'generator_git_commit'), generatorCommit = metadata.generator_git_commit; else, generatorCommit = 'UNKNOWN'; end
bytes = uint8(image(:));
manifest = correction_image.build_manifest(bytes, modelKind, generatorCommit);
path = char(path);
parent = fileparts(path);
if ~isempty(parent) && ~isfolder(parent), mkdir(parent); end
write_binary(path, bytes);
manifestPath = [path '.json'];
write_text(manifestPath, [jsonencode(manifest) newline]);
result.image_path = path;
result.manifest_path = manifestPath;
result.manifest = manifest;
end

function write_binary(path, bytes)
file = fopen(path, 'wb');
if file < 0, error('WP8A:FileOpen', 'cannot open %s', path); end
cleanup = onCleanup(@() fclose(file));
count = fwrite(file, bytes, 'uint8');
if count ~= numel(bytes), error('WP8A:FileWrite', 'short write to %s', path); end
end

function write_text(path, text)
file = fopen(path, 'wt');
if file < 0, error('WP8A:FileOpen', 'cannot open %s', path); end
cleanup = onCleanup(@() fclose(file));
count = fprintf(file, '%s', text);
if count ~= numel(text), error('WP8A:FileWrite', 'short write to %s', path); end
end
