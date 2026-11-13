function rows = channelUnits(rows,direction)
%CHANNELUNITS Convert only frequency columns of the 2-by-11 channel table.
assert(iscell(rows) && isequal(size(rows),[2 11]), ...
    'Radar:UIChannels','通道表必须是 2×11 cell。');
switch direction
    case 'display',factor=1/1000; % MHz -> GHz
    case 'internal',factor=1000; % GHz -> MHz
    otherwise,error('Radar:UIUnits','未知通道表单位方向。');
end
for column=2:3
    rows(:,column)=num2cell(cell2mat(rows(:,column))*factor);
end
end
