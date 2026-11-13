function [field,label] = numericField(parent,config,key,text,scale,changed)
%NUMERICFIELD Keep display-unit conversion and field tags consistent.
label=uilabel(parent,'Text',text);
field=uieditfield(parent,'numeric','Tag',['RadarField_' key], ...
    'Value',config.(key)/scale,'ValueChangedFcn',changed);
end
