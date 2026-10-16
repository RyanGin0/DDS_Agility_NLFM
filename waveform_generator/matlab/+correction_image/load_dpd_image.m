function result = load_dpd_image(path)
%LOAD_DPD_IMAGE Bound allocations, validate CRCs, and verify sidecar fields.
path = char(path);
image = read_bounded(path, 524416, 'image');
decoded = correction_image.unpack_dpd_image(image);
if ~decoded.ok
    error('WP8A:Validation', '%s at byte %u', decoded.status_name, decoded.error.offset);
end
manifestPath = [path '.json'];
manifestBytes = read_bounded(manifestPath, 1048576, 'manifest');
try
    manifest = jsondecode(native2unicode(manifestBytes.', 'UTF-8'));
catch exception
    error('WP8A:Validation', 'invalid JSON manifest: %s', exception.message);
end
if ~isstruct(manifest) || ~isscalar(manifest)
    error('WP8A:Validation', 'manifest root must be an object');
end
if ~isfield(manifest, 'model_kind') || ~isfield(manifest, 'generator_git_commit')
    error('WP8A:Validation', 'manifest missing model/commit');
end
expected = correction_image.build_manifest(image, manifest.model_kind, manifest.generator_git_commit);
required = {'schema_version','wire_protocol','endianness','image_sha256', ...
    'image_bytes','model_kind','generator_git_commit','transaction_id', ...
    'pri_max','dpd_enable','lut_format','entry_format','payload_bytes', ...
    'payload_crc32','header_crc32','channels'};
normalizedExpected = jsondecode(jsonencode(expected));
for index = 1:numel(required)
    name = required{index};
    if ~isfield(manifest, name) || ~semantic_equal(manifest.(name), normalizedExpected.(name))
        error('WP8A:Validation', 'manifest field mismatch: %s', name);
    end
end
result.image = image;
result.manifest = manifest;
result.config = decoded.config;
result.frame = decoded.frame;
end

function bytes = read_bounded(path, maximum, label)
info = dir(path);
if isempty(info) || info.isdir
    error('WP8A:FileOpen', 'cannot stat %s', label);
end
if info.bytes > maximum
    error('WP8A:Validation', '%s exceeds size limit', label);
end
file = fopen(path, 'rb');
if file < 0, error('WP8A:FileOpen', 'cannot open %s', path); end
cleanup = onCleanup(@() fclose(file));
bytes = fread(file, Inf, '*uint8');
if numel(bytes) ~= info.bytes
    error('WP8A:FileRead', '%s changed during read', label);
end
end

function equal = semantic_equal(left, right)
if isstruct(left) && isstruct(right)
    if ~isequal(size(left), size(right)), equal = false; return; end
    leftFields = sort(fieldnames(left));
    rightFields = sort(fieldnames(right));
    if ~isequal(leftFields, rightFields), equal = false; return; end
    equal = true;
    for element = 1:numel(left)
        for index = 1:numel(leftFields)
            name = leftFields{index};
            if ~semantic_equal(left(element).(name), right(element).(name))
                equal = false; return;
            end
        end
    end
elseif isnumeric(left) && isnumeric(right)
    equal = isequal(size(left), size(right)) && all(double(left(:)) == double(right(:)));
elseif (ischar(left) || isstring(left)) && (ischar(right) || isstring(right))
    equal = strcmp(char(left), char(right));
elseif iscell(left) && iscell(right)
    if ~isequal(size(left), size(right)), equal = false; return; end
    equal = true;
    for index = 1:numel(left)
        if ~semantic_equal(left{index}, right{index}), equal = false; return; end
    end
else
    equal = isequal(left, right);
end
end
