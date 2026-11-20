function canvas = fixedCanvas(window, canvasSize, owner)
%FIXEDCANVAS Keep readable design pixels; scroll on smaller/DPI-scaled screens.
% MATLAB reports monitor and pointer coordinates in its logical pixel units.
% The viewport can be smaller than the design canvas on a scaled desktop.
monitors = get(groot, 'MonitorPositions');
anchor = get(groot, 'PointerLocation');
if nargin >= 3 && ~isempty(owner) && isvalid(owner)
    position = owner.Position;
    anchor = position(1:2) + position(3:4)/2;
end
inside = anchor(1) >= monitors(:,1) & anchor(1) < monitors(:,1)+monitors(:,3) & ...
    anchor(2) >= monitors(:,2) & anchor(2) < monitors(:,2)+monitors(:,4);
index = find(inside, 1);
if isempty(index), index = 1; end
monitor = monitors(index,:);
% Leave space for the window frame, title bar and desktop taskbar.
available = max([1 1], monitor(3:4)-[32 100]);
windowSize = min(canvasSize, available);
origin = monitor(1:2) + (monitor(3:4)-windowSize)/2;
window.WindowState = 'normal';
window.Position = [round(origin) floor(windowSize)];
window.Resize = 'off';
viewport = uigridlayout(window, [1 1]);
viewport.Tag = 'RadarLabFixedViewport';
viewport.Padding = [0 0 0 0];
viewport.RowSpacing = 0;
viewport.ColumnSpacing = 0;
viewport.RowHeight = {canvasSize(2)};
viewport.ColumnWidth = {canvasSize(1)};
viewport.Scrollable = 'on';
viewport.BackgroundColor = window.Color;
% Keep charts in a nonscrollable panel inside the scrolling viewport.
canvas = uipanel(viewport, 'BorderType', 'none', 'Scrollable', 'off', ...
    'BackgroundColor', window.Color, 'Tag', 'RadarLabFixedCanvas');
end
