% =========================================================================
% 脚本名称: SafeRename_ZeroPadding.m
% 功能: 批量复制并重命名 .mat 文件，编号强制补零至3位 (如 1 -> 001)
% =========================================================================

clc; clear; close all;

% ---------------- 1. 参数配置 ----------------
sourceDir = 'D:\SHENDU_data\检测数据\real_20250812\1\新建文件夹\'; 

% 新文件夹名称
outputFolderName = 'rename';

% 【安全开关】 
% true  = 预览模式 (请先运行一次检查效果)
% false = 执行模式 (确认无误后改为 false)
isDryRun = false; 

% ---------------- 2. 准备输出路径 ----------------
outputDir = fullfile(sourceDir, outputFolderName);

% 检查是否存在，不存在则创建
if ~exist(outputDir, 'dir')
    if ~isDryRun
        mkdir(outputDir);
        fprintf('已创建输出文件夹: %s\n', outputDir);
    else
        fprintf('[预览] 将会创建文件夹: %s\n', outputDir);
    end
end

% ---------------- 3. 获取文件列表 ----------------
fileList = dir(fullfile(sourceDir, '*.mat'));
fileList = fileList(~startsWith({fileList.name}, '.')); % 排除隐藏文件

nFiles = length(fileList);
fprintf('共加载 %d 个文件。准备处理...\n', nFiles);

if isDryRun
    fprintf('>>> 当前为预览模式，请检查编号是否变成了 001, 002... <<<\n\n');
end

% ---------------- 4. 循环处理 ----------------
countSuccess = 0;
countSkip = 0;

for k = 1:nFiles
    oldName = fileList(k).name;
    sourcePath = fullfile(sourceDir, oldName);
    
    % --- 步骤 A: 提取真实编号 ---
    [~, nameNoExt, ~] = fileparts(oldName);
    nameParts = strsplit(nameNoExt, '_');
    lastPart = nameParts{end}; % 取最后一个 "_" 后的部分
    fileIdx = str2double(lastPart); % 转换为数字
    
    if isnan(fileIdx)
        fprintf('跳过: %s (无法提取编号)\n', oldName);
        countSkip = countSkip + 1;
        continue;
    end
    
    % --- 步骤 B: 读取数据长度 ---
    try
        mObj = matfile(sourcePath);
        varInfo = whos(mObj);
        if isempty(varInfo), continue; end
        [~, maxIdx] = max([varInfo.bytes]);
        dataLen = max(varInfo(maxIdx).size); 
    catch
        fprintf('错误: 无法读取 %s\n', oldName);
        continue;
    end
    
    % --- 步骤 C: 确定参数 ---
    if dataLen == 3201
        startFreq_MHz = 88.0; stopFreq_MHz = 108.0;
    elseif dataLen == 160001
        startFreq_MHz = 20.0; stopFreq_MHz = 1020.0;
    elseif dataLen == 158400
        startFreq_MHz = 1020.0; stopFreq_MHz = 2000.0;
    else
        startFreq_MHz = 20.0; stopFreq_MHz = 1020.0;
        warning('文件 %s 点数(%d)异常，按默认处理', oldName, dataLen);
    end
    
    startFreq_Hz = startFreq_MHz * 1e6;
    stopFreq_Hz  = stopFreq_MHz * 1e6;
    bw_Hz = stopFreq_Hz - startFreq_Hz;
    freqRes = 0;
    if dataLen > 1, freqRes = round(bw_Hz / (dataLen - 1)); end
    
    % --- 步骤 D: 构造新文件名 (核心修改点) ---
    % 格式: 001_起始_终止_分辨率_点数_realEnv.mat
    % %03d 表示: 整数至少占用3位，不足补0
    newName = sprintf('%03d_%d_%d_%d_%d_realEnv.mat', ...
        int32(fileIdx), int64(startFreq_Hz), int64(stopFreq_Hz), int32(freqRes), dataLen);
    
    destPath = fullfile(outputDir, newName);
    
    % --- 步骤 E: 执行或预览 ---
    if isDryRun
        % 打印完整文件名进行对比
        fprintf('[预览复制] 原文件: %-45s  -->  保存至: rename\\%s\n', ...
            oldName, newName); 
    else
        try
            copyfile(sourcePath, destPath);
            countSuccess = countSuccess + 1;
            
            if mod(countSuccess, 50) == 0
                fprintf('已处理 %d / %d 个文件...\n', countSuccess, nFiles);
            end
        catch ME
            fprintf('[失败] 无法复制 %s. 原因: %s\n', oldName, ME.message);
        end
    end
end

if isDryRun
    fprintf('\n>>> 预览结束。确认编号格式 (如 001_) 无误后，将 isDryRun 改为 false 执行。 <<<\n');
else
    fprintf('\n全部完成！共生成 %d 个新文件，保存在: %s\n', countSuccess, outputDir);
end