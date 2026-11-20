function tests=test_fixed_canvas
tests=functiontests(localfunctions);
end

function setupOnce(testCase)
repo=fileparts(fileparts(mfilename('fullpath')));
previous=path;
addpath(fullfile(repo,'MATLAB','app'));
testCase.addTeardown(@()path(previous));
end

function testMainAndInstrumentWindowsAreFixed(testCase)
main=uifigure('Visible','off','Resize','on');
testCase.addTeardown(@()delete(main));
mainCanvas=radarlab.ui.fixedCanvas(main,[1440 760]);
verifyCanvas(testCase,main,mainCanvas,[1440 760]);

dialog=uifigure('WindowStyle','modal','Visible','off','Resize','on');
testCase.addTeardown(@()delete(dialog));
dialogCanvas=radarlab.ui.fixedCanvas(dialog,[1040 700],main);
verifyCanvas(testCase,dialog,dialogCanvas,[1040 700]);
verifyEqual(testCase,dialog.WindowStyle,'modal');
end

function testSmallViewportKeepsCanvasDimensions(testCase)
monitors=get(groot,'MonitorPositions');
canvasSize=max(monitors(:,3:4),[],1)+[200 200];
window=uifigure('Visible','off');
testCase.addTeardown(@()delete(window));
canvas=radarlab.ui.fixedCanvas(window,canvasSize);
verifyCanvas(testCase,window,canvas,canvasSize);
verifyLessThan(testCase,window.Position(3:4),canvasSize);
end

function verifyCanvas(testCase,window,canvas,canvasSize)
viewport=canvas.Parent;
verifyEqual(testCase,window.Resize,matlab.lang.OnOffSwitchState.off);
verifyEqual(testCase,window.WindowState,'normal');
verifyLessThanOrEqual(testCase,window.Position(3:4),canvasSize);
verifyEqual(testCase,viewport.ColumnWidth,{canvasSize(1)});
verifyEqual(testCase,viewport.RowHeight,{canvasSize(2)});
verifyEqual(testCase,viewport.Scrollable,matlab.lang.OnOffSwitchState.on);
end
