function text=formatMetric(value)
% Display formatting only; analysis and saved numeric precision are unchanged.
if isnumeric(value)
 if isempty(value),text='[]';return,end
 parts=arrayfun(@(x)sprintf('%.3e',x),value,'UniformOutput',false);
 if isscalar(value),text=parts{1};
 elseif ismatrix(value)
  rows=cell(size(value,1),1);for k=1:size(value,1),rows{k}=strjoin(parts(k,:),', ');end
  text=['[' strjoin(rows,'; ') ']'];
 else,text=['[' strjoin(parts(:).',', ') ']'];end
elseif ischar(value),text=value;
elseif isstring(value),text=char(strjoin(value(:).',', '));
else,text=jsonencode(value);
end
end
