function value=digest(data)
bytes=unicode2native(jsonencode(data),'UTF-8');
value=lower(sha256_hex_compat(uint8(bytes)));
end
