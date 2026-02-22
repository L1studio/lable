close all force;  % 强制关闭所有窗口
clear;            % 清除变量
clc;              % 清屏

% 设置目标文件夹路径
% '.' 表示当前文件夹，您也可以修改为绝对路径，例如 'D:\Data\MyMatFiles'
folder_path = 'D:\SHENDU_data\检测数据\检测数据-1.26\105-校内\88-500MHz_0task20260126_135357\Processed_Groups\spec'; 

% 获取该路径下所有的 .mat 文件
files = dir(fullfile(folder_path, '*.mat'));

% 循环处理每一个文件
for k = 1:length(files)
    file_name = files(k).name;
    full_file_path = fullfile(folder_path, file_name);
    
    try
        % 1. 加载数据到结构体中
        data = load(full_file_path);
        
        % 2. 检查是否存在 'spec_line' 变量
        if isfield(data, 'spec_line')
            fprintf('正在处理文件: %s ... ', file_name);
            
            % 3. 重命名操作
            % 将数据赋值给新变量名 'spec'
            data.spec = data.spec_line;
            % 删除旧变量名 'spec_line'
            data = rmfield(data, 'spec_line');
            
            % 4. 保存回原文件
            % 使用 '-struct' 选项是关键，它确保变量以独立形式保存，而不是作为一个结构体保存
            save(full_file_path, '-struct', 'data');
            
            fprintf('完成 (变量名已修改)\n');
        else
            fprintf('跳过文件: %s (未找到 spec_line 变量)\n', file_name);
        end
        
    catch ME
        % 捕捉并显示错误，防止单个文件问题中断整个循环
        fprintf('\n处理文件 %s 时出错: %s\n', file_name, ME.message);
    end
end

fprintf('所有操作已完成。\n');