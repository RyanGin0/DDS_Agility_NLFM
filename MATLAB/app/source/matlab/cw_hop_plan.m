function q=cw_hop_plan(q)
%CW_HOP_PLAN Validate and normalize a CWQ2 frequency table and sequence.
if ~isfield(q,'hop_mode'),q.hop_mode='sequence';end
q.hop_mode=char(string(q.hop_mode));
assert(ismember(q.hop_mode,{'sequence','random'}),'CWSequence:Mode','模式必须为 sequence 或 random。');
q.rf_GHz=double(q.rf_GHz(:)');n=numel(q.rf_GHz);
validateattributes(q.rf_GHz,{'double'},{'nonempty','finite','real','>=',6.5,'<=',11.5});
assert(n<=256 && numel(unique(q.rf_GHz))==n,'CWSequence:Points','需要 1–256 个不同频点。');
if ~isfield(q,'amplitude'),q.amplitude=1;end
validateattributes(q.amplitude,{'numeric'},{'scalar','real','finite','>=',0,'<=',1});
if ~isfield(q,'point_gain'),q.point_gain=ones(1,n);end
if ~isfield(q,'phase_deg'),q.phase_deg=zeros(1,n);end
q.point_gain=double(q.point_gain(:)');q.phase_deg=double(q.phase_deg(:)');
validateattributes(q.point_gain,{'double'},{'numel',n,'finite','real','>=',0,'<=',1});
validateattributes(q.phase_deg,{'double'},{'numel',n,'finite','real'});
if ~isfield(q,'random_seed'),q.random_seed=uint32(1);end
validateattributes(q.random_seed,{'numeric'},{'scalar','real','finite','integer','>=',1,'<=',4294967295});
q.random_seed=uint32(q.random_seed);
if strcmp(q.hop_mode,'sequence')
 assert(isfield(q,'codes'),'CWSequence:Codes','码流模式需要 codes。');
 q.codes=double(q.codes(:)');
 validateattributes(q.codes,{'double'},{'nonempty','real','finite','integer','>=',1,'<=',n});
 assert(numel(q.codes)<=256,'CWSequence:Codes','码流最多 256 项。');
else
 assert(n>=2,'CWSequence:Points','不相邻重复的随机模式至少需要两个频点。');
 q.codes=[];
end
end
