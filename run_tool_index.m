%% run_tool_index.m
% 启动脚本：用于运行改名后的 RFLabelingTool_index
% 对应主文件: RFLabelingTool_index.m

% 1. 环境清理
close all force;  % 强制关闭所有窗口
clear;            % 清除变量
clc;              % 清屏

% 2. 检查类定义是否存在
% 注意：MATLAB要求文件名(RFLabelingTool_index.m)必须和文件内的 classdef 名称一致
if exist('RFLabelingTool_index', 'class') ~= 8
    error(['❌ 错误：未找到类 RFLabelingTool_index。\n' ...
           '1. 请检查文件是否名为 RFLabelingTool_index.m\n' ...
           '2. 请检查文件第一行是否为 classdef RFLabelingTool_index < ...']);
end

% 3. 启动 App
try
    fprintf('正在启动 RFLabelingTool_index (Index Mode)...\n');
    
    % 实例化 App 对象 (使用新名字)
    myApp = RFLabelingTool_index(); 
    
    % 将 app 对象保留在 Base 工作区，方便调试
    assignin('base', 'app_instance', myApp);
    
    fprintf('✅ 启动成功！\n');
    
catch ME
    fprintf('❌ 启动失败: %s\n', ME.message);
    fprintf('   请检查 RFLabelingTool_index.m 第一行的类名是否已修改。\n');
    % 显示详细报错栈
    for k = 1:length(ME.stack)
        fprintf('   File: %s (Line: %d)\n', ME.stack(k).name, ME.stack(k).line);
    end
end