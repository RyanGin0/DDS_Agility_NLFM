function validateHopIndices(codes,n)
validateattributes(codes,{'numeric'},{'vector','nonempty','finite','integer','>=',1,'<=',256});
assert(numel(codes)<=256,'Radar:Codes','码流最多256项');
assert(n>=1 && n<=256,'Radar:Points','自定义频点表需要1–256个频点');
assert(max(codes)==n,'Radar:HopIndexCount','码流索引最大值为 %d，自定义频点数为 %d，两者必须一致。请调整码流索引或频点表。',max(codes),n);
end
