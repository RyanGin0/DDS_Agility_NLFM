function [first,last]=sampleRange(time_s,start_s,finish_s)
%SAMPLERANGE Half-open time window in a verified monotonic capture axis.
% Binary search avoids an N-element logical mask for a large scope record.
assert(isnumeric(time_s) && isreal(time_s) && isvector(time_s), ...
 'Radar:AnalysisWindow','时间轴须为实数向量');
assert(isnumeric(start_s) && isscalar(start_s) && isfinite(start_s) && ...
 isnumeric(finish_s) && isscalar(finish_s) && isfinite(finish_s) && finish_s>start_s, ...
 'Radar:AnalysisWindow','分析窗口须为递增有限时间范围');
first=lowerBound(time_s,start_s);last=lowerBound(time_s,finish_s)-1;
end
function index=lowerBound(t,value)
left=1;right=numel(t)+1;
while left<right
 middle=floor((left+right)/2);
 if middle<=numel(t) && double(t(middle))<value,left=middle+1;else,right=middle;end
end
index=left;
end
