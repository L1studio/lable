clear
close all
clc
% 获取融合结果矩形
fileID = fopen('E:\m_pro\博二\宽带信号检测\宽带检测\data_zy\102\0task20251027_100402\specdata\1_88000000_1088000000_6250_160000_40_SpecSave1.bin', 'rb');

rows = 40; % 行数
cols = 160000; % 列数
f_s = 6250;
f_start = 88e6;
data = fread(fileID, rows * cols, 'double');
% 关闭文件
step_ = 6250;
fclose(fileID);
f_ = f_start + (0:cols-1)*step_;
matrix = reshape(data, cols, rows)';

matrix11 = matrix;

fileID = fopen('E:\m_pro\博二\宽带信号检测\宽带检测\data_zy\102\0task20251027_100402\specdata\2_88000000_1088000000_6250_160000_40_SpecSave1.bin', 'rb');

rows = 40; % 行数
cols = 160000; % 列数
f_s = 6250;
f_start = 88e6;
data = fread(fileID, rows * cols, 'double');
% 关闭文件
step_ = 6250;
fclose(fileID);
f_ = f_start + (0:cols-1)*step_;
matrix = reshape(data, cols, rows)';

matrix11 = [matrix11;matrix];


fileID = fopen('E:\m_pro\博二\宽带信号检测\宽带检测\data_zy\102\0task20251027_100402\specdata\3_88000000_1088000000_6250_160000_40_SpecSave1.bin', 'rb');

rows = 40; % 行数
cols = 160000; % 列数
f_s = 6250;
f_start = 88e6;
data = fread(fileID, rows * cols, 'double');
% 关闭文件
step_ = 6250;
fclose(fileID);
f_ = f_start + (0:cols-1)*step_;
matrix = reshape(data, cols, rows)';

matrix11 = [matrix11;matrix];


figure;

% --- 第一个子图 ---
ax1 = subplot(211); % 获取第一个子图的句柄 ax1
imagesc(f_, 1:size(matrix11,1), matrix11);
axis xy; % 可选：通常时频图习惯将低频/低时间放在底部
title('时频图');
xlabel('频率'); ylabel('时间');

% --- 第二个子图 ---
ax2 = subplot(212); % 获取第二个子图的句柄 ax2
% 注意：mean默认对第一维求均值，确保结果是一个与 f_ 长度相同的向量
data_mean = 10*log10(mean(10.^((matrix11)/10))); 
plot(f_, data_mean);
title('均值谱');
xlabel('频率'); ylabel('幅度 (dB)');
grid on;

% --- 关键步骤：链接两个坐标轴 ---
% 'x' 表示只同步 X 轴
% [ax1, ax2] 是需要同步的坐标轴句柄数组
linkaxes([ax1, ax2], 'x');


fft_mat = single(matrix11);


% 2. 构造文件名
save_filename = '1_88000000_1088000000_6250_160000_120_SpecSave1.mat';

% 3. 保存变量到当前文件夹
% 使用 -v7.3 是为了应对可能超过 2GB 的大矩阵（120 * 160000 * 4 bytes ≈ 73MB，其实 -v7 也可以，但 -v7.3 更稳健）
save(save_filename, 'fft_mat', '-v7.3');

fprintf('文件已成功保存为: %s\n', save_filename);
fprintf('变量类型已转换为: %s\n', class(fft_mat));