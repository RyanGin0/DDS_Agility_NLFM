function conflict = is_duplicate_conflict(first, second)
%IS_DUPLICATE_CONFLICT Compare two individually valid DPD_UPDATE results.
conflict = false;
if ~(isstruct(first) && isstruct(second) && first.ok && second.ok)
    return;
end
a = first.frame;
b = second.frame;
if a.message_type ~= hex2dec('10') || b.message_type ~= hex2dec('10')
    return;
end
conflict = a.transaction_id == b.transaction_id && ...
    (a.header_crc32 ~= b.header_crc32 || a.payload_crc32 ~= b.payload_crc32);
end
