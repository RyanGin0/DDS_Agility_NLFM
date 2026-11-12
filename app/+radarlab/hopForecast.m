function codes=hopForecast(mode,seed,sequence,count,pointCount)
% Mirror cw_hop_controller.sv xorshift32/rejection/no-adjacent-repeat.
if nargin<4,count=256;end
if nargin<5,pointCount=256;end
validateattributes(pointCount,{'numeric'},{'scalar','integer','>=',1,'<=',256});
if strcmp(mode,'sequence')
 validateattributes(sequence,{'numeric'},{'vector','nonempty','integer','>=',1,'<=',pointCount});
 assert(numel(sequence)<=256,'Radar:Codes','码流最多256项。');
 codes=reshape(sequence(mod(0:count-1,numel(sequence))+1),1,[]);return
end
assert(strcmp(mode,'random'),'Radar:HopMode','未知捷变频模式');
assert(pointCount>=2,'Radar:Points','随机模式至少需要两个频点');
state=uint32(seed);assert(state~=0,'Radar:Seed','随机种子不能为0');codes=zeros(1,count);previous=-1;
for k=1:count
 limit=pointCount-(previous>=0);mask=2^ceil(log2(limit))-1;
 while true
  state=bitxor(state,bitshift(state,13));state=bitxor(state,bitshift(state,-17));state=bitxor(state,bitshift(state,5));
  candidate=double(bitand(bitshift(state,-24),uint32(mask)));
  if candidate<limit,break,end
 end
 if previous>=0 && candidate>=previous,candidate=candidate+1;end
 codes(k)=candidate+1;previous=candidate;
end
end
