function hash = inputDigest(samples,model,profile)
%INPUTDIGEST SHA-256 provenance of the exact trajectories/model/profile.
% Canonical encoding: named vectors, NUL delimiter, LE uint64 element count,
% LE IEEE754 doubles, then sorted-field UTF8 metadata/profile JSON and kind.
useJava=usejava('jvm');
if useJava
    digest=java.security.MessageDigest.getInstance('SHA-256');
else
    assert(NET.isNETSupported,'WP8B:SHA256Runtime', ...
        'Neither MATLAB JVM nor Windows .NET SHA-256 is available.');
    digest=System.Security.Cryptography.SHA256.Create();
end
names={'baseline_phase_rad','target_phase_rad','frequency_hz','model_freq_hz','H_real','H_imag'};
values={samples.baseline_phase_rad,samples.target_phase_rad,samples.frequency_hz, ...
    model.freq_hz,real(model.response),imag(model.response)};
[~,~,endian]=computer;
for index=1:numel(names)
    append(digest,[uint8(names{index}) uint8(0)],useJava);
    value=double(values{index}(:));count=uint64(numel(value));
    if endian=='B', value=swapbytes(value);count=swapbytes(count);end
    append(digest,typecast(count,'uint8'),useJava);
    append(digest,typecast(value,'uint8'),useJava);
end
append(digest,unicode2native(jsonencode(orderfields(model.metadata)),'UTF-8'),useJava);
append(digest,uint8(0),useJava);
append(digest,unicode2native(jsonencode(orderfields(profile)),'UTF-8'),useJava);
append(digest,uint8(0),useJava);append(digest,unicode2native(samples.kind,'UTF-8'),useJava);
if useJava
    digestBytes=typecast(digest.digest(),'uint8');
else
    digest.TransformFinalBlock(uint8([]),0,0);
    digestBytes=uint8(digest.Hash);
end
hash=upper(reshape(dec2hex(digestBytes,2).',1,[]));
end
function append(digest,bytes,useJava)
raw=uint8(bytes(:));
if isempty(raw),return,end
if useJava
    buffer=javaMethod('wrap','java.nio.ByteBuffer',typecast(raw.','int8'));
    javaMethod('update',digest,buffer);
else
    digest.TransformBlock(raw,0,numel(raw),raw,0);
end
end
