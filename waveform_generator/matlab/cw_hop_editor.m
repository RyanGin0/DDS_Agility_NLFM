function api=cw_hop_editor(parent,onEdit)
%DDS_CW_EDITOR Shared variable-size CWQ2 parameter editor; no device access.
g=uigridlayout(parent,[3 1]);g.RowHeight={32,'1x',32};g.Padding=[0 0 0 0];
top=uigridlayout(g,[1 7]);top.ColumnWidth={75,115,65,110,70,70,'1x'};
uilabel(top,'Text','选频模式');mode=uidropdown(top,'Items',{'码流','随机'},'ItemsData',{'sequence','random'},'ValueChangedFcn',@changed);
uilabel(top,'Text','随机种子');seed=uieditfield(top,'numeric','Limits',[1 4294967295],'RoundFractionalValues','on','Value',1,'ValueChangedFcn',@changed);
uibutton(top,'Text','新种子','ButtonPushedFcn',@newSeed);uibutton(top,'Text','增加点','ButtonPushedFcn',@addPoint);uibutton(top,'Text','删除末点','ButtonPushedFcn',@removePoint);
freq=uitable(g,'Data',[7 0 1;8 0 1;8.8 0 1;9.8 0 1;11 0 1],'ColumnName',{'RF / GHz','初相位 / °','幅度系数 0–1'}, ...
 'RowName','numbered','ColumnEditable',[true true true],'CellEditCallback',@changed);
bottom=uigridlayout(g,[1 4]);bottom.ColumnWidth={95,'1x',95,85};uilabel(bottom,'Text','循环码流');
codes=uieditfield(bottom,'text','Value','1,4,2,5,3','ValueChangedFcn',@changed);
uilabel(bottom,'Text','公共幅度');amp=uieditfield(bottom,'numeric','Limits',[0 1],'Value',1,'ValueChangedFcn',@changed);
api=struct('Read',@read,'Apply',@apply,'Frequency',freq,'Codes',codes,'Amplitude',amp,'Mode',mode,'Seed',seed);
 function q=read
  q=struct('rf_GHz',freq.Data(:,1)','phase_deg',freq.Data(:,2)','point_gain',freq.Data(:,3)', ...
   'amplitude',amp.Value,'hop_mode',mode.Value,'random_seed',uint32(seed.Value));
  if strcmp(mode.Value,'sequence'),q.codes=str2double(regexp(strtrim(codes.Value),'[,\s]+','split'));end
 end
 function apply(q)
  q=cw_hop_plan(q);freq.Data=[q.rf_GHz(:) q.phase_deg(:) q.point_gain(:)];
  codes.Value=strjoin(string(q.codes),',');amp.Value=q.amplitude;mode.Value=q.hop_mode;seed.Value=double(q.random_seed);changed();
 end
 function changed(varargin)
  codes.Enable=toggle(strcmp(mode.Value,'sequence'));seed.Enable=toggle(strcmp(mode.Value,'random'));onEdit();
 end
 function newSeed(varargin),seed.Value=double(randi([1 4294967295],1,'uint32'));changed();end
 function addPoint(varargin)
  if size(freq.Data,1)>=256,return,end
  used=freq.Data(:,1);f=6.5;
  while any(abs(used-f)<1e-9),f=f+.001;end
  freq.Data(end+1,:)=[f 0 1];changed();
 end
 function removePoint(varargin)
  if size(freq.Data,1)>1,freq.Data(end,:)=[];changed();end
 end
end
function s=toggle(v)
if v,s='on';else,s='off';end
end
