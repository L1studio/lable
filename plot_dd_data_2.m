clear; close all; clc;
clear; close all; clc; 
% 用plot_dd_data_2.m生成合并后的文件。
% plot_dd_data_3.m仅仅为plot_dd_data_2.m的注释版本


%% --- 路径配置 ---
inputDir = 'D:\SHENDU_data\检测数据\检测数据-1.26\101-校内\88-500MHz_0task20260126_111624\specdata';
% inputDir = 'D:\SHENDU_data\检测数据\检测数据-1.26\101-校内\500-1000MHz_0task20260126_140721\specdata';
% inputDir = 'D:\SHENDU_data\检测数据\检测数据-1.26\101-校内\1500-2000MHz_0task20260126_150825\specdata';


% inputDir = 'D:\SHENDU_data\检测数据\检测数据-1.26\105-校内\88-500MHz_0task20260126_135357\specdata';
% inputDir = 'D:\SHENDU_data\检测数据\检测数据-1.26\105-校内\500-1000MHz_0task20260126_143030\specdata';
% inputDir = 'D:\SHENDU_data\检测数据\检测数据-1.26\105-校内\1500-2000MHz_0task20260126_153525\specdata';
% inputDir = 'D:\SHENDU_data\检测数据\检测数据-1.26\105-校内\2000-2500MHz_0task20260126_155450\specdata';

% inputDir = 'D:\SHENDU_data\检测数据\检测数据-11.30\101\0task20251027_103739\specdata';
% inputDir = 'D:\SHENDU_data\检测数据\检测数据-11.30\101\0task20251027_104612\specdata';

% inputDir = 'D:\SHENDU_data\检测数据\检测数据-11.30\102\0task20251027_100402\specdata';
% inputDir = 'D:\SHENDU_data\检测数据\检测数据-11.30\102\0task20251027_102116\specdata';


% inputDir = 'D:\SHENDU_data\检测数据\检测数据-11.30\103\0task20251030_092548\specdata';
% inputDir = 'D:\SHENDU_data\检测数据\检测数据-11.30\103\0task20251030_100904\specdata';

% inputDir = 'D:\SHENDU_data\检测数据\检测数据-11.30\104\0task20251028_121154\specdata';
% inputDir = 'D:\SHENDU_data\检测数据\检测数据-11.30\104\0task20251028_154040\specdata';

% inputDir = 'D:\SHENDU_data\检测数据\检测数据-11.30\105\0task20251030_095233\specdata';
% inputDir = 'D:\SHENDU_data\检测数据\检测数据-11.30\105\0task20251030_100648\specdata';

parentDir = fileparts(inputDir);
outputDir = fullfile(parentDir, 'Processed_Groups');

if ~exist(outputDir, 'dir')
    mkdir(outputDir);
end

%% --- 获取并严格排序文件列表 ---
binFiles = dir(fullfile(inputDir, '*.bin')); % 获取文件夹下所有 bin 文件的信息
if isempty(binFiles) % 如果没找到文件则终止
    error('未找到 bin 文件，请检查路径。'); 
end
% --- 自然排序逻辑实现 ---
filenames = {binFiles.name}; % 提取所有文件名到元胞数组中
% 使用正则表达式提取文件名最开头的数字（如 "10"），并将其从字符串转为数值
% 这一步是关键：转为数值后，9 就会排在 10 前面，实现你要求的 1, 2, 3...10, 11 顺序
fileNums = cellfun(@(x) str2double(regexp(x, '^\d+', 'match', 'once')), filenames); 
[~, sortIdx] = sort(fileNums); % 对纯数字数组进行升序排列，获取索引
sortedFiles = binFiles(sortIdx); % 根据数字顺序重新排列文件列表

%% --- 参数解析 (基于第一个文件) ---
params = regexp(sortedFiles(1).name, '\d+', 'match');
f_start     = str2double(params{2});
f_end       = str2double(params{3});
f_step      = str2double(params{4});
cols        = str2double(params{5});
single_rows = str2double(params{6}); 

groupSize = 3; 
totalFiles = length(sortedFiles);
f_ = f_start + (0:cols-1) * f_step; % 生成频率轴

%% --- 分组循环处理 ---
for i = 1:groupSize:totalFiles
    
    % 确定当前组的文件范围
    endIdx = i + groupSize - 1;
    if endIdx > totalFiles
        break; % 如果剩余不足3个，则跳出循环（保证每组都是120行）
    end
    
    currentGroupFiles = sortedFiles(i:endIdx);
    matrix11 = []; % 初始化组矩阵
    
    % 依次读取并纵向拼接（第1个文件在最上方/最靠前）
    for j = 1:groupSize
        currentPath = fullfile(inputDir, currentGroupFiles(j).name);
        currentGroupFiles(j).name
        fid = fopen(currentPath, 'rb');
        data = fread(fid, single_rows * cols, 'double'); % 按双精度读取所有数据
        fclose(fid);
        
        % 转换为 rows x cols 矩阵并堆叠
        matrix = reshape(data, cols, single_rows)';
        matrix11 = [matrix11; matrix]; 
    end
    
    %% --- 绘图部分 (保留原始逻辑) ---
    figure('Name', sprintf('Group Processing: Files %d-%d', i, endIdx));
    
    % --- 第一个子图：时频图 ---
    ax1 = subplot(211); 
    imagesc(f_, 1:size(matrix11,1), matrix11);
    axis xy; 
    title(['时频图 (文件 ', num2str(i), '至', num2str(endIdx), ')']);
    xlabel('频率'); ylabel('时间');
    
    % --- 第二个子图：均值谱 ---
    ax2 = subplot(212); 
    % 能量域平均计算
    data_mean = 10*log10(mean(10.^((matrix11)/10))); 
    plot(f_, data_mean);
    title('均值谱');
    xlabel('频率'); ylabel('幅度 (dB)');
    grid on;
    
    % --- 关键步骤：链接坐标轴 ---
    linkaxes([ax1, ax2], 'x');
    
    %% --- 数据保存 ---
    fft_mat = single(matrix11); % 转换为单精度
    
    % 构造保存文件名，反映起始文件编号及总行数 (120)
    save_filename = sprintf('%d_%d_%d_%d_%d_%d_SpecSave1.mat', ...
        fileNums(sortIdx(i)), f_start, f_end, f_step, cols, size(fft_mat,1));
    
    savePath = fullfile(outputDir, save_filename);
    save(savePath, 'fft_mat', '-v7.3');
    
    fprintf('成功处理组 [%d-%d]，保存至: %s\n', i, endIdx, save_filename);
end

fprintf('\n所有完整分组已处理完毕。\n');