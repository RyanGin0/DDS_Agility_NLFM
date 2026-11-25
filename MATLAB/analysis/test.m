clc
clear
close all
%%
[result1, metrics] = analyze_lfm();
disp(metrics);
%%
[result2, metrics] = analyze_nlfm();
disp(metrics);