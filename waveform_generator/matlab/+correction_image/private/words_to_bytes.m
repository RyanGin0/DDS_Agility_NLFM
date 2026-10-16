function bytes = words_to_bytes(words)
%WORDS_TO_BYTES Serialize uint32 codewords little-endian.
words = uint32(words(:));
bytes = zeros(numel(words) * 4, 1, 'uint8');
for index = 1:numel(words)
    bytes = put_u32le(bytes, (index - 1) * 4, words(index));
end
end
