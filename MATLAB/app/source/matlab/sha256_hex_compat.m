function hash = sha256_hex_compat(bytes)
%SHA256_HEX_COMPAT Upper-case SHA-256 without requiring the MATLAB JVM.
raw = uint8(bytes(:));
if usejava('jvm')
    digest = java.security.MessageDigest.getInstance('SHA-256');
    signed = typecast(raw.', 'int8');
    if ~isempty(signed)
        buffer = javaMethod('wrap', 'java.nio.ByteBuffer', signed);
        javaMethod('update', digest, buffer);
    end
    digestBytes = typecast(digest.digest(), 'uint8');
else
    if ~NET.isNETSupported
        error('SHA256:Runtime', ...
            'Neither MATLAB JVM nor Windows .NET SHA-256 is available.');
    end
    digest = System.Security.Cryptography.SHA256.Create();
    digestBytes = uint8(digest.ComputeHash(raw));
end
hash = upper(reshape(dec2hex(digestBytes, 2).', 1, []));
end
