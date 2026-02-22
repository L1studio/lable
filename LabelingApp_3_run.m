% run_labeling.m
% 启动 RF Labeling Studio (LabelingApp_3)

% 清除旧的环境变量，防止冲突
clear; close all; clc;

% 检查类文件是否存在
if exist('LabelingApp_3.m', 'file') ~= 2
    error('未找到 LabelingApp_3.m，请确保该文件在当前路径下。');
end

% 实例化 App
try
    app = LabelingApp_3();
    disp('RF Labeling Studio 启动成功。');
catch ME
    errordlg(['启动失败: ' ME.message], 'Error');
    rethrow(ME);
end