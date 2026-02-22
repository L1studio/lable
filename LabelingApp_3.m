classdef LabelingApp_3 < matlab.apps.AppBase
    % LabelingApp_3 射频信号标注工具 (Final Bug-Fix Version)
    % 1. 布局修复：参数输入框不再重叠 (修复了ParamGrid行列配置)
    % 2. 逻辑修复：翻页/Home/改参数 -> 强制复位视图
    % 3. 逻辑修复：添加/删除/修改框 -> 保持当前缩放视图
    % 4. 性能修复：消除放大模式下的交互冲突和卡顿
    % 5. 功能增强：参数修改即时生效，支持列表Delete键删除

    % =============================================================
    % 1. 属性定义
    % =============================================================
    properties (Access = public)
        UIFigure             matlab.ui.Figure
        MainLayout           matlab.ui.container.GridLayout

        % --- 左侧组件 ---
        LeftPanel            matlab.ui.container.Panel
        LeftGrid             matlab.ui.container.GridLayout
        SelectFolderBtn      matlab.ui.control.Button
        FileList             matlab.ui.control.ListBox
        ParamPanel           matlab.ui.container.Panel
        ParamGrid            matlab.ui.container.GridLayout
        ChunkSizeLabel       matlab.ui.control.Label
        ChunkSizeEdit        matlab.ui.control.NumericEditField
        StepLabel            matlab.ui.control.Label
        StepEdit             matlab.ui.control.NumericEditField
        LoadBtn              matlab.ui.control.Button
        HelpLabel            matlab.ui.control.Label

        % --- 中间组件 ---
        CenterPanel          matlab.ui.container.Panel
        ZoomBtn              matlab.ui.control.Button
        PanBtn               matlab.ui.control.Button
        RestoreBtn           matlab.ui.control.Button
        PrevBtn              matlab.ui.control.Button 
        NextBtn              matlab.ui.control.Button
        ReuseBtn             matlab.ui.control.Button 
        DrawBtn              matlab.ui.control.Button
        CancelBtn            matlab.ui.control.Button 
        SaveBtn              matlab.ui.control.Button
        InfoLabel            matlab.ui.control.Label 
        UIAxes_Spec          matlab.ui.control.UIAxes
        UIAxes_Mean          matlab.ui.control.UIAxes

        % --- 右侧组件 ---
        RightPanel           matlab.ui.container.Panel
        AnnoTable            matlab.ui.control.Table
    end

    properties (Access = private)
        % 数据状态
        CurrentData          % 信号矩阵
        CurrentMeta          % 元数据
        CurrentFilePath      % 文件路径
        CurrentStartIdx      % 起始点 (索引)

        % 标注对象
        Rectangles = {}      % UI上的框句柄
        Patches = {}         % UI上的均值谱色块句柄
        AllAnnotations = []  % 内存中的总标注数据
        
        % 交互状态
        IsDrawing (1,1) logical = false 
        OldInteractions      
        
        % 颜色管理
        LabelColors          
        ColorPalette         
        PaletteIdx = 0       
    end

    % =============================================================
    % 2. 构造函数
    % =============================================================
    methods (Access = public)
        function app = LabelingApp_3
            createUI(app);
        end
    end

    % =============================================================
    % 3. 核心业务逻辑
    % =============================================================
    methods (Access = private)
        
        % --- A. 颜色管理 ---
        function color = getColorForLabel(app, label)
            if isempty(app.LabelColors)
                app.LabelColors = containers.Map('KeyType','char','ValueType','any');
                basePalette = [1 0 0; 0 0.8 0; 1 0 1; 0.9 0.6 0; 0 1 1; 0.6 0 0.8; 0.7 0.1 0.1; 0.7 0.7 0.7];
                app.ColorPalette = repmat(basePalette, 5, 1);
            end
            if isKey(app.LabelColors, label)
                color = app.LabelColors(label);
            else
                app.PaletteIdx = mod(app.PaletteIdx, size(app.ColorPalette, 1)) + 1;
                color = app.ColorPalette(app.PaletteIdx, :);
                app.LabelColors(label) = color;
            end
        end

        % --- B. 文件加载 ---
        function parseFile(app, filePath)
            [~, name, ~] = fileparts(filePath);
            parts = split(name, '_');
            
            app.CurrentMeta = struct('startFreq', 88.0, 'res', 0.00625, 'width', 160000, 'height', 120);
            try
                if length(parts) >= 6
                    app.CurrentMeta.startFreq = str2double(parts{2}) / 1e6;
                    app.CurrentMeta.res = str2double(parts{4}) / 1e6;
                    app.CurrentMeta.width = str2double(parts{5});
                    app.CurrentMeta.height = str2double(parts{6});
                end
            catch
                app.InfoLabel.Text = '元数据解析异常，使用默认值';
            end
            
            app.InfoLabel.Text = '正在读取数据...'; drawnow;

            try
                raw = load(filePath);
                
                vars = fieldnames(raw);
                maxSize = 0; dataVar = '';
                for i=1:numel(vars)
                    if strcmp(vars{i}, 'annotation'), continue; end
                    if numel(raw.(vars{i})) > maxSize
                        maxSize = numel(raw.(vars{i}));
                        dataVar = vars{i};
                    end
                end

                if isempty(dataVar), error('未找到信号变量'); end
                app.CurrentData = raw.(dataVar);

                [~, w] = size(app.CurrentData);
                if w ~= app.CurrentMeta.width, app.CurrentData = app.CurrentData'; end

                app.CurrentFilePath = filePath;
                app.AllAnnotations = [];
                
                if isfield(raw, 'annotation') && isstruct(raw.annotation)
                    app.AllAnnotations = raw.annotation;
                    for k=1:length(app.AllAnnotations)
                        app.AllAnnotations(k).y_min = max(1, min(app.CurrentMeta.height, app.AllAnnotations(k).y_min));
                        app.AllAnnotations(k).y_max = max(1, min(app.CurrentMeta.height, app.AllAnnotations(k).y_max));
                    end
                end
                
                app.CurrentStartIdx = 1;
                % 加载新文件视为“重置场景”，传递 true 强制复位视图
                app.updatePlot(true); 

            catch ME
                uialert(app.UIFigure, ME.message, '加载错误');
            end
        end

        % --- C. 绘图刷新 (核心逻辑：区分复位与保持) ---
        function updatePlot(app, resetView)
            % resetView: 
            %   true  -> 强制复位 (翻页、Home、改参数)
            %   false -> 保持视图 (画框、删框、改名)
            if nargin < 2, resetView = false; end 

            if isempty(app.CurrentData), return; end
            
            % 1. 记录旧视图范围
            oldXLim = app.UIAxes_Spec.XLim;
            
            sIdx = round(app.CurrentStartIdx);
            cSize = round(app.ChunkSizeEdit.Value);
            eIdx = min(sIdx + cSize - 1, size(app.CurrentData, 2));

            if sIdx > size(app.CurrentData, 2), sIdx = size(app.CurrentData, 2) - cSize; end

            chunk = app.CurrentData(:, sIdx:eIdx);
            fStart = app.CurrentMeta.startFreq + (sIdx-1)*app.CurrentMeta.res;
            fEnd = app.CurrentMeta.startFreq + (eIdx-1)*app.CurrentMeta.res;
            freqAxis = linspace(fStart, fEnd, size(chunk, 2));

            % 2. 检查旧视图是否在当前数据范围内 (用于辅助判断)
            shouldPreserve = (oldXLim(1) >= fStart - 1e-5) && (oldXLim(2) <= fEnd + 1e-5);

            % --- 绘图 ---
            cla(app.UIAxes_Spec);
            imagesc(app.UIAxes_Spec, [fStart, fEnd], [1, app.CurrentMeta.height], chunk);
            app.UIAxes_Spec.YDir = 'reverse';
            title(app.UIAxes_Spec, sprintf('Spectrogram (%.2f - %.2f MHz)', fStart, fEnd));
            
            % 先默认设为全景 (防止空数据时的坐标轴异常)
            xlim(app.UIAxes_Spec, [fStart, fEnd]); 
            try clim(app.UIAxes_Spec, [prctile(chunk(:), 5), prctile(chunk(:), 99.5)]); catch, end

            cla(app.UIAxes_Mean);
            meanPwr = mean(10.^(chunk./10), 1);
            plot(app.UIAxes_Mean, freqAxis, 10*log10(meanPwr+eps), 'Color', [0.3 0.3 0.3], 'LineWidth', 1);
            hold(app.UIAxes_Mean, 'on'); 
            xlim(app.UIAxes_Mean, [fStart, fEnd]); 
            grid(app.UIAxes_Mean, 'on');

            app.Rectangles = {};
            app.Patches = {}; 

            if ~isempty(app.AllAnnotations)
                for i = 1:length(app.AllAnnotations)
                    a = app.AllAnnotations(i);
                    % 视野外优化
                    if a.freq_max < fStart || a.freq_min > fEnd, continue; end

                    c = app.getColorForLabel(a.label);

                    hRect = drawrectangle(app.UIAxes_Spec, ...
                        'Position', [a.freq_min, a.y_min, a.freq_max-a.freq_min, a.y_max-a.y_min], ...
                        'Color', c, 'Label', a.label, 'InteractionsAllowed', 'all');
                    
                    hRect.UserData = i; 

                    yL = ylim(app.UIAxes_Mean);
                    hPatch = patch(app.UIAxes_Mean, ...
                        [a.freq_min, a.freq_max, a.freq_max, a.freq_min], ...
                        [yL(1), yL(1), yL(2), yL(2)], c, ...
                        'FaceAlpha', 0.3, 'EdgeColor', c);

                    app.Patches{end+1} = hPatch; 
                    app.Rectangles{end+1} = hRect;
                    
                    app.setupRectCallback(hRect, hPatch); 
                end
            end
            hold(app.UIAxes_Mean, 'off');
            
            % --- 视图控制 (关键逻辑) ---
            if resetView
                % 强制复位：设置为当前数据块的全宽
                xlim(app.UIAxes_Spec, [fStart, fEnd]);
                xlim(app.UIAxes_Mean, [fStart, fEnd]);
            else
                % 尝试保持：如果未翻页，恢复用户之前的缩放
                if shouldPreserve
                    xlim(app.UIAxes_Spec, oldXLim);
                    xlim(app.UIAxes_Mean, oldXLim);
                end
            end
            
            linkaxes([app.UIAxes_Spec, app.UIAxes_Mean], 'x');
            app.updateRightTable(); 
            app.InfoLabel.Text = 'Ready';
        end

        % --- D. 视图与标注操作 ---

        function onZoomBtnPushed(app, ~, ~), if app.IsDrawing, app.onCancelBtnPushed(); end; zoom(app.UIFigure, 'on'); pan(app.UIFigure, 'off'); app.InfoLabel.Text = '模式: 放大'; end
        function onPanBtnPushed(app, ~, ~), if app.IsDrawing, app.onCancelBtnPushed(); end; zoom(app.UIFigure, 'off'); pan(app.UIFigure, 'on'); app.InfoLabel.Text = '模式: 平移'; end
        
        % [Logic Fix] Home键强制复位
        function onRestoreBtnPushed(app, ~, ~), zoom(app.UIFigure, 'off'); pan(app.UIFigure, 'off'); app.updatePlot(true); app.InfoLabel.Text = '视图已复位'; end

        function onDrawBtnPushed(app, ~, ~)
            if isempty(app.CurrentData) || app.IsDrawing, return; end
            
            % [Critical Fix] 强制清理交互模式，防止与Zoom冲突导致的卡顿/残影
            zoom(app.UIFigure, 'off'); 
            pan(app.UIFigure, 'off');
            
            % 保存旧交互设置并清空，防止底层冲突
            app.OldInteractions = app.UIAxes_Spec.Interactions;
            app.UIAxes_Spec.Interactions = []; 
            
            drawnow; % 强制刷新，确保Zoom图标消失
            
            app.IsDrawing = true;
            app.DrawBtn.Enable = 'off'; app.CancelBtn.Enable = 'on';
            app.InfoLabel.Text = '请绘制... (Esc撤销)'; drawnow;

            try
                hRect = drawrectangle(app.UIAxes_Spec, 'Color', 'y', 'Label', 'New...', 'InteractionsAllowed', 'all');
                
                if ~isvalid(hRect)
                    app.resetDrawingState('已撤销'); return; 
                end

                curPos = hRect.Position;
                newH = max(1, app.CurrentMeta.height - 1);
                hRect.Position = [curPos(1), 1, curPos(3), newH];

                app.handleNewRect(hRect); 
            catch
                if exist('hRect', 'var') && isvalid(hRect), delete(hRect); end
                app.resetDrawingState('操作已取消');
            end
        end

        function onCancelBtnPushed(app, ~, ~)
            app.resetDrawingState('手动取消');
            zoom(app.UIFigure, 'off'); 
        end

        function resetDrawingState(app, msg)
            app.IsDrawing = false;
            app.DrawBtn.Enable = 'on'; app.CancelBtn.Enable = 'off';
            % 恢复旧的交互设置
            app.UIAxes_Spec.Interactions = app.OldInteractions;
            
            app.DrawBtn.Text = '✏️ 新建';
            app.DrawBtn.BackgroundColor = [1 0.9 0.6];
            app.InfoLabel.Text = msg;
        end

        function handleNewRect(app, hRect)
            [lblStr, isConfirmed] = app.askUserForLabel(); 

            if ~isConfirmed
                delete(hRect);
                app.resetDrawingState('已放弃标注');
            else
                c = app.getColorForLabel(lblStr);
                hRect.Label = lblStr; 
                hRect.Color = c;

                newItem = struct('label', lblStr, ...
                    'freq_min', hRect.Position(1), 'freq_max', hRect.Position(1)+hRect.Position(3), ...
                    'y_min', hRect.Position(2), 'y_max', hRect.Position(2)+hRect.Position(4), ...
                    'timestamp', '');

                if isempty(app.AllAnnotations)
                    app.AllAnnotations = newItem;
                else
                    app.AllAnnotations(end+1) = newItem;
                end

                app.updatePlot(false); % [Logic Fix] 添加后保持视图，不跳动
                app.resetDrawingState(['已添加: ' lblStr]);
            end
        end

        % --- [Logic Fix] 分离 Moving 和 Moved 回调，提升流畅度 ---
        function setupRectCallback(app, hRect, hPatch)
            cmenu = uicontextmenu(app.UIFigure);
            uimenu(cmenu, 'Text', '🖊️ 修改标签', 'MenuSelectedFcn', @(s,e)app.editLabel(hRect));
            uimenu(cmenu, 'Text', '🗑️ 删除此框', 'MenuSelectedFcn', @(s,e)app.deleteRect(hRect));
            hRect.ContextMenu = cmenu;

            addlistener(hRect, 'MovingROI', @(src,evt) app.onRectMoving(src, evt, hPatch));
            addlistener(hRect, 'ROIMoved',  @(src,evt) app.onRectFinalized(src, evt));
        end

        function onRectMoving(app, src, ~, hPatch)
            pos = src.Position; 
            if isvalid(hPatch)
                yL = ylim(app.UIAxes_Mean);
                hPatch.XData = [pos(1), pos(1)+pos(3), pos(1)+pos(3), pos(1)];
                hPatch.YData = [yL(1), yL(1), yL(2), yL(2)];
            end
        end

        function onRectFinalized(app, src, ~)
            pos = src.Position; 
            if ~isempty(src.UserData) && src.UserData <= length(app.AllAnnotations)
                idx = src.UserData;
                app.AllAnnotations(idx).freq_min = pos(1);
                app.AllAnnotations(idx).freq_max = pos(1) + pos(3);
                app.AllAnnotations(idx).y_min = pos(2);
                app.AllAnnotations(idx).y_max = pos(2) + pos(4);
            end
            app.updateRightTable(); 
            
            % 交互优化：滚动并选中移动的行
            sortIdx = app.AnnoTable.UserData;
            if ~isempty(src.UserData) && ~isempty(sortIdx)
                rowInTable = find(sortIdx == src.UserData);
                if ~isempty(rowInTable)
                    scroll(app.AnnoTable, 'row', rowInTable);
                    app.AnnoTable.Selection = rowInTable;
                end
            end
        end

        function deleteRect(app, hRect)
            if ~isvalid(hRect), return; end
            idxToDelete = hRect.UserData;
            delete(hRect); 
            if ~isempty(app.AllAnnotations) && idxToDelete <= length(app.AllAnnotations)
                app.AllAnnotations(idxToDelete) = [];
                app.updatePlot(false); % [Logic Fix] 删除后保持视图
            end
        end

        function editLabel(app, hRect)
            [newLbl, isConfirmed] = app.askUserForLabel(); 
            if ~isConfirmed, return; end
            idx = hRect.UserData;
            if ~isempty(idx) && idx <= length(app.AllAnnotations)
                app.AllAnnotations(idx).label = newLbl;
                app.updatePlot(false); % [Logic Fix] 修改后保持视图
            end
        end

        % --- 辅助回调 ---
        function onSelectFolder(app, ~, ~)
            d = uigetdir(); if d==0, return; end
            f = dir(fullfile(d, '*.mat'));
            app.FileList.Items = {f.name};
            app.FileList.ItemsData = fullfile(d, {f.name});
            if ~isempty(f), app.FileList.Value = app.FileList.ItemsData{1}; app.onLoadBtnPushed(); end
        end

        function onLoadBtnPushed(app, ~, ~)
            if ~isempty(app.FileList.Value), app.parseFile(app.FileList.Value); end
        end

        % [Logic Fix] 翻页 -> 强制复位 (true)
        function onPrevBtnPushed(app, ~, ~)
            step = round(app.ChunkSizeEdit.Value * (app.StepEdit.Value / 100)); 
            app.CurrentStartIdx = max(1, app.CurrentStartIdx - step); 
            app.updatePlot(true); 
        end

        % [Logic Fix] 翻页 -> 强制复位 (true)
        function onNextBtnPushed(app, ~, ~)
            step = round(app.ChunkSizeEdit.Value * (app.StepEdit.Value / 100)); 
            app.CurrentStartIdx = min(app.CurrentMeta.width - app.ChunkSizeEdit.Value, app.CurrentStartIdx + step); 
            app.updatePlot(true); 
        end
        
        % [New] 参数修改 -> 强制复位 (true)
        function onParamChanged(app, ~, ~)
            app.updatePlot(true);
        end

        function onReuseBtnPushed(app, ~, ~)
            TargetPassword = '123456'; 
            prompt = {'请输入延用标签框密码:'};
            answer = inputdlg(prompt, '安全验证', [1 40], {''});
            if isempty(answer) || ~strcmp(answer{1}, TargetPassword)
                uialert(app.UIFigure, '验证失败', '禁止延用'); return; 
            end
            [file, path] = uigetfile('*.mat', '选择模版文件');
            if isequal(file, 0), return; end
            try
                loadedData = load(fullfile(path, file), 'annotation');
                if isfield(loadedData, 'annotation') && ~isempty(loadedData.annotation)
                    app.AllAnnotations = loadedData.annotation;
                    for k = 1:length(app.AllAnnotations)
                        app.AllAnnotations(k).y_min = max(1, min(app.CurrentMeta.height, app.AllAnnotations(k).y_min));
                        app.AllAnnotations(k).y_max = max(1, min(app.CurrentMeta.height, app.AllAnnotations(k).y_max));
                    end
                    app.updatePlot(true); % 延用重置
                    uialert(app.UIFigure, sprintf('已加载 %d 个标签', length(app.AllAnnotations)), '成功');
                else
                    uialert(app.UIFigure, '模版为空', '提示');
                end
            catch ME
                uialert(app.UIFigure, ME.message, '错误');
            end
        end

        % --- 自定义弹窗 ---
        function [labelStr, isConfirmed] = askUserForLabel(app)
            d = uifigure('Name', '选择类型', 'Position', [0 0 320 460], 'WindowStyle', 'modal', 'Visible', 'off'); 
            g = uigridlayout(d, [4, 1]); g.RowHeight = {30, '1x', 40, 50}; g.Padding = [15 15 15 15];
            uilabel(g, 'Text', '选择或输入标签:', 'FontWeight', 'bold');

            btnGrid = uigridlayout(g, [5, 2]); 
            presets = {'FM','Hopping'; 'Narrow','Broad'; 'Burst_NB','Burst_BB'; 'Comb','Concentrated_NB'; 'Error',''};
            displayNames = {'FM 调频','Hopping 跳频'; 'Narrow 窄带','Broad 宽带'; 'Burst_NB 突发窄带','Burst_BB 突发宽带'; 'Comb 梳状谱','Concentrated 集中窄带'; 'Error 未知/噪声',''};
            presets=presets'; displayNames=displayNames';

            for i = 1:numel(presets)
                if isempty(presets{i}), continue; end
                uibutton(btnGrid, 'Text', displayNames{i}, 'BackgroundColor', [0.96 0.96 0.96], ...
                    'ButtonPushedFcn', @(btn,~) onPresetClick(presets{i})); 
            end

            inputField = uieditfield(g, 'text', 'Placeholder', '或手动输入...');
            ag = uigridlayout(g, [1 2]);
            uibutton(ag, 'Text', '确定', 'BackgroundColor', [0.3 0.6 1], 'FontColor','w', 'ButtonPushedFcn', @(~,~) closeDialog(true));
            uibutton(ag, 'Text', '取消', 'ButtonPushedFcn', @(~,~) closeDialog(false));

            movegui(d, 'center'); d.Visible = 'on';
            labelStr = ''; isConfirmed = false;

            function onPresetClick(val), inputField.Value = val; end
            function closeDialog(status)
                if status
                    if isempty(inputField.Value), uialert(d,'不能为空','提示'); return; end
                    labelStr = inputField.Value; isConfirmed = true;
                end
                delete(d);
            end
            uiwait(d); 
        end

        % =============================================================
        % 表格逻辑与批量删除
        % =============================================================
        
        function updateRightTable(app)
            if isempty(app.AllAnnotations)
                app.AnnoTable.Data = {}; app.AnnoTable.UserData = []; return;
            end
            annos = app.AllAnnotations;
            centers = zeros(length(annos), 1);
            for k=1:length(annos), centers(k) = (annos(k).freq_min + annos(k).freq_max) / 2; end
            [~, sortIdx] = sort(centers);
            sortedAnnos = annos(sortIdx);

            data = cell(length(sortedAnnos), 4);
            for i = 1:length(sortedAnnos)
                a = sortedAnnos(i);
                data{i, 1} = a.label;
                data{i, 2} = sprintf('%.3f', (a.freq_min + a.freq_max)/2);
                data{i, 3} = sprintf('%d', round(a.y_min)); 
                data{i, 4} = sprintf('%d', round(a.y_max));
            end
            app.AnnoTable.Data = data;
            app.AnnoTable.UserData = sortIdx;
        end

        function onTableCellSelect(app, src, event)
            if isempty(event.Indices), return; end
            row = event.Indices(1, 1); 
            if isempty(src.UserData) || row > length(src.UserData), return; end

            realIdx = src.UserData(row);
            targetAnno = app.AllAnnotations(realIdx);
            targetCenterFreq = (targetAnno.freq_min + targetAnno.freq_max) / 2;

            idx = (targetCenterFreq - app.CurrentMeta.startFreq) / app.CurrentMeta.res;
            newStart = round(idx - app.ChunkSizeEdit.Value/2);
            newStart = max(1, min(app.CurrentMeta.width - app.ChunkSizeEdit.Value, newStart));

            app.CurrentStartIdx = newStart;
            app.updatePlot(true); % 跳转时重置视图
            
            for i = 1:length(app.Rectangles)
                hRect = app.Rectangles{i};
                if ~isvalid(hRect), continue; end
                if hRect.UserData == realIdx
                    hRect.LineWidth = 3; hRect.Color = [1 1 1]; 
                    if i <= length(app.Patches) && isvalid(app.Patches{i})
                         app.Patches{i}.FaceAlpha = 0.8;
                         app.Patches{i}.EdgeColor = 'r';
                    end
                    break;
                end
            end
        end
        
        % [New] 按 Delete 键触发批量删除
        function onTableKeyPress(app, ~, event)
            if strcmp(event.Key, 'delete')
                selectedRows = app.AnnoTable.Selection;
                if isempty(selectedRows), return; end
                
                msg = sprintf('确定删除选中的 %d 个标注吗？', length(selectedRows));
                choice = uiconfirm(app.UIFigure, msg, '确认删除', 'Icon','warning');
                if ~strcmp(choice, 'OK'), return; end
                
                sortIdx = app.AnnoTable.UserData;
                if isempty(sortIdx), return; end
                
                originalIndices = sortIdx(selectedRows);
                mask = false(1, length(app.AllAnnotations));
                mask(originalIndices) = true;
                app.AllAnnotations(mask) = [];
                
                app.updatePlot(false); % 删除保持视图
                app.InfoLabel.Text = sprintf('已删除 %d 个标注', length(selectedRows));
            end
        end

        function onSaveBtnPushed(app, ~, ~)
            if isempty(app.CurrentFilePath), return; end
            app.InfoLabel.Text = '保存中...'; drawnow;
            try
                annotation = app.AllAnnotations;
                save(app.CurrentFilePath, 'annotation', '-append');
                app.InfoLabel.Text = sprintf('保存成功 (%d)', length(annotation));
            catch ME
                uialert(app.UIFigure, ME.message, '保存错误');
            end
        end

        % =============================================================
        % 4. UI 初始化 (保持排版完全不变，仅修复ParamGrid内部属性)
        % =============================================================
        function createUI(app)
            app.UIFigure = uifigure('Name', 'RF Labeling Studio', 'Position', [100 100 1400 800]);
            app.MainLayout = uigridlayout(app.UIFigure, [1 3]);
            app.MainLayout.ColumnWidth = {220, '1x', 280};

            % --- 左侧：文件与设置 ---
            app.LeftPanel = uipanel(app.MainLayout, 'Title', '文件与设置');
            app.LeftGrid = uigridlayout(app.LeftPanel, [5 1]); 
            app.LeftGrid.RowHeight = {'1x', 110, 40, 30, '1x'};

            fileGrid = uigridlayout(app.LeftGrid, [2 1]);
            fileGrid.RowHeight = {40, '1x'}; fileGrid.Layout.Row = 1; fileGrid.Padding = [0 0 0 0];
            app.SelectFolderBtn = uibutton(fileGrid, 'Text', '📂 选择文件夹', 'ButtonPushedFcn', @app.onSelectFolder);
            app.FileList = uilistbox(fileGrid, 'ValueChangedFcn', @app.onLoadBtnPushed);

            % [Fix] 修复布局重叠 (添加行列坐标)
            app.ParamPanel = uipanel(app.LeftGrid, 'Title', '浏览参数');
            app.ParamPanel.Layout.Row = 2;
            app.ParamGrid = uigridlayout(app.ParamPanel, [2 2]);
            app.ParamGrid.RowHeight = {'1x', '1x'}; 
            app.ParamGrid.ColumnWidth = {'fit', '1x'}; 
            
            app.ChunkSizeLabel = uilabel(app.ParamGrid, 'Text', '块大小:');
            app.ChunkSizeLabel.Layout.Row = 1; app.ChunkSizeLabel.Layout.Column = 1;
            
            app.ChunkSizeEdit = uieditfield(app.ParamGrid, 'numeric', 'Value', 4096, ...
                'ValueChangedFcn', @app.onParamChanged); % [New]
            app.ChunkSizeEdit.Layout.Row = 1; app.ChunkSizeEdit.Layout.Column = 2;
            
            app.StepLabel = uilabel(app.ParamGrid, 'Text', '步进(%):');
            app.StepLabel.Layout.Row = 2; app.StepLabel.Layout.Column = 1;
            
            app.StepEdit = uieditfield(app.ParamGrid, 'numeric', 'Value', 50, 'Limits', [1 100], ...
                'ValueChangedFcn', @app.onParamChanged); % [New]
            app.StepEdit.Layout.Row = 2; app.StepEdit.Layout.Column = 2;

            app.LoadBtn = uibutton(app.LeftGrid, 'Text', '🔄 刷新重载', 'ButtonPushedFcn', @app.onLoadBtnPushed);
            app.LoadBtn.Layout.Row = 3;

            app.HelpLabel = uilabel(app.LeftGrid, 'Text', '提示: 右侧列表按Delete可删', 'HorizontalAlignment', 'center', 'FontColor', [0.5 0.5 0.5]);
            app.HelpLabel.Layout.Row = 4;

            % --- 中间 ---
            app.CenterPanel = uipanel(app.MainLayout, 'BorderType', 'none');
            cb = uigridlayout(app.CenterPanel, [4 1]);
            cb.RowHeight = {40, 30, '1.5x', '1x'}; cb.Padding = [5 5 5 5];

            % 顶部工具栏
            tb = uigridlayout(cb, [1 14]); 
            tb.Layout.Row = 1; tb.Padding = [0 0 0 0];
            tb.ColumnWidth = {50, 50, 50, 10, 60, 60, 10, 80, 80, 80, 80, '1x'}; 

            app.ZoomBtn = uibutton(tb, 'Text', '🔍', 'Tooltip', '放大', 'ButtonPushedFcn', @app.onZoomBtnPushed);
            app.PanBtn = uibutton(tb, 'Text', '✋', 'Tooltip', '平移', 'ButtonPushedFcn', @app.onPanBtnPushed);
            app.RestoreBtn = uibutton(tb, 'Text', '🏠', 'Tooltip', '复位', 'ButtonPushedFcn', @app.onRestoreBtnPushed);

            uilabel(tb, 'Text', '|', 'HorizontalAlignment', 'center');

            app.PrevBtn = uibutton(tb, 'Text', '< 前页', 'ButtonPushedFcn', @app.onPrevBtnPushed);
            app.NextBtn = uibutton(tb, 'Text', '后页 >', 'ButtonPushedFcn', @app.onNextBtnPushed);

            uilabel(tb, 'Text', '|', 'HorizontalAlignment', 'center');

            app.ReuseBtn = uibutton(tb, 'Text', '📂 延用', 'BackgroundColor', [0.8 0.9 1], 'ButtonPushedFcn', @app.onReuseBtnPushed);
            app.DrawBtn = uibutton(tb, 'Text', '✏️ 新建', 'BackgroundColor', [1 0.9 0.6], 'ButtonPushedFcn', @app.onDrawBtnPushed);
            app.CancelBtn = uibutton(tb, 'Text', '❌ 取消', 'BackgroundColor', [1 0.8 0.8], 'Enable', 'off', 'ButtonPushedFcn', @app.onCancelBtnPushed);
            app.SaveBtn = uibutton(tb, 'Text', '💾 保存', 'BackgroundColor', [0.6 0.8 1], 'ButtonPushedFcn', @app.onSaveBtnPushed);

            app.InfoLabel = uilabel(cb, 'Text', 'Ready', 'HorizontalAlignment', 'center', ...
                'BackgroundColor', [0.94 0.94 0.94], 'FontWeight', 'bold');
            app.InfoLabel.Layout.Row = 2;

            app.UIAxes_Spec = uiaxes(cb); app.UIAxes_Spec.Layout.Row = 3;
            app.UIAxes_Mean = uiaxes(cb); app.UIAxes_Mean.Layout.Row = 4;

            % --- 右侧 ---
            app.RightPanel = uipanel(app.MainLayout, 'Title', '标注列表');
            rb = uigridlayout(app.RightPanel, [1 1]);
            app.AnnoTable = uitable(rb, ...
                'ColumnName', {'Label', 'Center', 'Y-Start', 'Y-End'}, ...
                'ColumnWidth', {60, 80, 50, 50}, ...
                'RowName', 'numbered', ...
                'SelectionType', 'row', ... % [Fix]
                'CellSelectionCallback', @app.onTableCellSelect, ...
                'KeyPressFcn', @app.onTableKeyPress); % [New] 绑定删除键
        end
    end
end



% classdef LabelingApp_3 < matlab.apps.AppBase
%     % LabelingApp_3 射频信号标注工具 (Final Fixed Version)
%     增加批量删除功能，存在删除标签框尺寸变化的问题。
%     % 修复：输入框布局重叠、关闭窗口死循环、列表报错、性能卡顿
% 
%     % =============================================================
%     % 1. 属性定义
%     % =============================================================
%     properties (Access = public)
%         UIFigure             matlab.ui.Figure
%         MainLayout           matlab.ui.container.GridLayout
% 
%         % --- 左侧组件 ---
%         LeftPanel            matlab.ui.container.Panel
%         LeftGrid             matlab.ui.container.GridLayout
%         SelectFolderBtn      matlab.ui.control.Button
%         FileList             matlab.ui.control.ListBox
%         ParamPanel           matlab.ui.container.Panel
%         ParamGrid            matlab.ui.container.GridLayout
%         ChunkSizeLabel       matlab.ui.control.Label
%         ChunkSizeEdit        matlab.ui.control.NumericEditField
%         StepLabel            matlab.ui.control.Label
%         StepEdit             matlab.ui.control.NumericEditField
%         LoadBtn              matlab.ui.control.Button
%         HelpLabel            matlab.ui.control.Label
% 
%         % --- 中间组件 ---
%         CenterPanel          matlab.ui.container.Panel
%         ZoomBtn              matlab.ui.control.Button
%         PanBtn               matlab.ui.control.Button
%         RestoreBtn           matlab.ui.control.Button
%         PrevBtn              matlab.ui.control.Button 
%         NextBtn              matlab.ui.control.Button
%         ReuseBtn             matlab.ui.control.Button 
%         DrawBtn              matlab.ui.control.Button
%         CancelBtn            matlab.ui.control.Button 
%         SaveBtn              matlab.ui.control.Button
%         InfoLabel            matlab.ui.control.Label 
%         UIAxes_Spec          matlab.ui.control.UIAxes
%         UIAxes_Mean          matlab.ui.control.UIAxes
% 
%         % --- 右侧组件 ---
%         RightPanel           matlab.ui.container.Panel
%         AnnoTable            matlab.ui.control.Table
%         DeleteBatchBtn       matlab.ui.control.Button 
%     end
% 
%     properties (Access = private)
%         % 数据状态
%         CurrentData          % 信号矩阵
%         CurrentMeta          % 元数据
%         CurrentFilePath      % 文件路径
%         CurrentStartIdx      % 起始点 (索引)
% 
%         % 标注对象
%         Rectangles = {}      % UI上的框句柄
%         Patches = {}         % UI上的均值谱色块句柄
%         AllAnnotations = []  % 内存中的总标注数据
% 
%         % 交互状态
%         IsDrawing (1,1) logical = false 
%         OldInteractions      
% 
%         % 颜色管理
%         LabelColors          
%         ColorPalette         
%         PaletteIdx = 0       
%     end
% 
%     % =============================================================
%     % 2. 构造函数 (已移除 delete 方法以防止关闭时死循环)
%     % =============================================================
%     methods (Access = public)
%         function app = LabelingApp_3
%             createUI(app);
%         end
%     end
% 
%     % =============================================================
%     % 3. 核心业务逻辑
%     % =============================================================
%     methods (Access = private)
% 
%         % --- A. 颜色管理 ---
%         function color = getColorForLabel(app, label)
%             if isempty(app.LabelColors)
%                 app.LabelColors = containers.Map('KeyType','char','ValueType','any');
%                 basePalette = [1 0 0; 0 0.8 0; 1 0 1; 0.9 0.6 0; 0 1 1; 0.6 0 0.8; 0.7 0.1 0.1; 0.7 0.7 0.7];
%                 app.ColorPalette = repmat(basePalette, 5, 1);
%             end
%             if isKey(app.LabelColors, label)
%                 color = app.LabelColors(label);
%             else
%                 app.PaletteIdx = mod(app.PaletteIdx, size(app.ColorPalette, 1)) + 1;
%                 color = app.ColorPalette(app.PaletteIdx, :);
%                 app.LabelColors(label) = color;
%             end
%         end
% 
%         % --- B. 文件加载 ---
%         function parseFile(app, filePath)
%             [~, name, ~] = fileparts(filePath);
%             parts = split(name, '_');
% 
%             app.CurrentMeta = struct('startFreq', 88.0, 'res', 0.00625, 'width', 160000, 'height', 120);
%             try
%                 if length(parts) >= 6
%                     app.CurrentMeta.startFreq = str2double(parts{2}) / 1e6;
%                     app.CurrentMeta.res = str2double(parts{4}) / 1e6;
%                     app.CurrentMeta.width = str2double(parts{5});
%                     app.CurrentMeta.height = str2double(parts{6});
%                 end
%             catch
%                 app.InfoLabel.Text = '元数据解析异常，使用默认值';
%             end
% 
%             app.InfoLabel.Text = '正在读取数据...'; drawnow;
% 
%             try
%                 raw = load(filePath);
% 
%                 vars = fieldnames(raw);
%                 maxSize = 0; dataVar = '';
%                 for i=1:numel(vars)
%                     if strcmp(vars{i}, 'annotation'), continue; end
%                     if numel(raw.(vars{i})) > maxSize
%                         maxSize = numel(raw.(vars{i}));
%                         dataVar = vars{i};
%                     end
%                 end
% 
%                 if isempty(dataVar), error('未找到信号变量'); end
%                 app.CurrentData = raw.(dataVar);
% 
%                 [~, w] = size(app.CurrentData);
%                 if w ~= app.CurrentMeta.width, app.CurrentData = app.CurrentData'; end
% 
%                 app.CurrentFilePath = filePath;
%                 app.AllAnnotations = [];
% 
%                 if isfield(raw, 'annotation') && isstruct(raw.annotation)
%                     app.AllAnnotations = raw.annotation;
%                     for k=1:length(app.AllAnnotations)
%                         app.AllAnnotations(k).y_min = max(1, min(app.CurrentMeta.height, app.AllAnnotations(k).y_min));
%                         app.AllAnnotations(k).y_max = max(1, min(app.CurrentMeta.height, app.AllAnnotations(k).y_max));
%                     end
%                 end
% 
%                 app.CurrentStartIdx = 1;
%                 app.updatePlot();
% 
%             catch ME
%                 uialert(app.UIFigure, ME.message, '加载错误');
%             end
%         end
% 
%         % --- C. 绘图刷新 ---
%         function updatePlot(app)
%             if isempty(app.CurrentData), return; end
%             sIdx = round(app.CurrentStartIdx);
%             cSize = round(app.ChunkSizeEdit.Value);
%             eIdx = min(sIdx + cSize - 1, size(app.CurrentData, 2));
% 
%             if sIdx > size(app.CurrentData, 2), sIdx = size(app.CurrentData, 2) - cSize; end
% 
%             chunk = app.CurrentData(:, sIdx:eIdx);
%             fStart = app.CurrentMeta.startFreq + (sIdx-1)*app.CurrentMeta.res;
%             fEnd = app.CurrentMeta.startFreq + (eIdx-1)*app.CurrentMeta.res;
%             freqAxis = linspace(fStart, fEnd, size(chunk, 2));
% 
%             % 1. 绘制瀑布图
%             cla(app.UIAxes_Spec);
%             imagesc(app.UIAxes_Spec, [fStart, fEnd], [1, app.CurrentMeta.height], chunk);
%             app.UIAxes_Spec.YDir = 'reverse';
%             title(app.UIAxes_Spec, sprintf('Spectrogram (%.2f - %.2f MHz)', fStart, fEnd));
%             xlim(app.UIAxes_Spec, [fStart, fEnd]); 
%             try clim(app.UIAxes_Spec, [prctile(chunk(:), 5), prctile(chunk(:), 99.5)]); catch, end
% 
%             % 2. 绘制均值谱
%             cla(app.UIAxes_Mean);
%             meanPwr = mean(10.^(chunk./10), 1);
%             plot(app.UIAxes_Mean, freqAxis, 10*log10(meanPwr+eps), 'Color', [0.3 0.3 0.3], 'LineWidth', 1);
%             hold(app.UIAxes_Mean, 'on'); 
%             xlim(app.UIAxes_Mean, [fStart, fEnd]); 
%             grid(app.UIAxes_Mean, 'on');
% 
%             % 3. 恢复标注框
%             app.Rectangles = {};
%             app.Patches = {}; 
% 
%             if ~isempty(app.AllAnnotations)
%                 for i = 1:length(app.AllAnnotations)
%                     a = app.AllAnnotations(i);
%                     if a.freq_max < fStart || a.freq_min > fEnd, continue; end
% 
%                     c = app.getColorForLabel(a.label);
% 
%                     hRect = drawrectangle(app.UIAxes_Spec, ...
%                         'Position', [a.freq_min, a.y_min, a.freq_max-a.freq_min, a.y_max-a.y_min], ...
%                         'Color', c, 'Label', a.label, 'InteractionsAllowed', 'all');
% 
%                     hRect.UserData = i; 
% 
%                     yL = ylim(app.UIAxes_Mean);
%                     hPatch = patch(app.UIAxes_Mean, ...
%                         [a.freq_min, a.freq_max, a.freq_max, a.freq_min], ...
%                         [yL(1), yL(1), yL(2), yL(2)], c, ...
%                         'FaceAlpha', 0.3, 'EdgeColor', c);
% 
%                     app.Patches{end+1} = hPatch; 
%                     app.Rectangles{end+1} = hRect;
% 
%                     app.setupRectCallback(hRect, hPatch); 
%                 end
%             end
%             hold(app.UIAxes_Mean, 'off');
%             linkaxes([app.UIAxes_Spec, app.UIAxes_Mean], 'x');
% 
%             app.updateRightTable(); 
%             app.InfoLabel.Text = 'Ready';
%         end
% 
%         % --- D. 视图与标注操作 ---
% 
%         function onZoomBtnPushed(app, ~, ~), if app.IsDrawing, app.onCancelBtnPushed(); end; zoom(app.UIFigure, 'on'); pan(app.UIFigure, 'off'); app.InfoLabel.Text = '模式: 放大'; end
%         function onPanBtnPushed(app, ~, ~), if app.IsDrawing, app.onCancelBtnPushed(); end; zoom(app.UIFigure, 'off'); pan(app.UIFigure, 'on'); app.InfoLabel.Text = '模式: 平移'; end
%         function onRestoreBtnPushed(app, ~, ~), zoom(app.UIFigure, 'off'); pan(app.UIFigure, 'off'); app.updatePlot(); app.InfoLabel.Text = '视图复位'; end
% 
%         function onDrawBtnPushed(app, ~, ~)
%             if isempty(app.CurrentData) || app.IsDrawing, return; end
%             zoom(app.UIFigure, 'off'); pan(app.UIFigure, 'off');
% 
%             app.IsDrawing = true;
%             app.DrawBtn.Enable = 'off'; app.CancelBtn.Enable = 'on';
%             app.OldInteractions = app.UIAxes_Spec.Interactions; app.UIAxes_Spec.Interactions = []; 
%             app.InfoLabel.Text = '请绘制... (Esc撤销)'; drawnow;
% 
%             try
%                 hRect = drawrectangle(app.UIAxes_Spec, 'Color', 'y', 'Label', 'New...', 'InteractionsAllowed', 'all');
% 
%                 if ~isvalid(hRect)
%                     app.resetDrawingState('已撤销'); return; 
%                 end
% 
%                 curPos = hRect.Position;
%                 newH = max(1, app.CurrentMeta.height - 1);
%                 hRect.Position = [curPos(1), 1, curPos(3), newH];
% 
%                 app.handleNewRect(hRect); 
%             catch
%                 if exist('hRect', 'var') && isvalid(hRect), delete(hRect); end
%                 app.resetDrawingState('操作已取消');
%             end
%         end
% 
%         function onCancelBtnPushed(app, ~, ~)
%             app.resetDrawingState('手动取消');
%             zoom(app.UIFigure, 'off'); 
%         end
% 
%         function resetDrawingState(app, msg)
%             app.IsDrawing = false;
%             app.DrawBtn.Enable = 'on'; app.CancelBtn.Enable = 'off';
%             app.UIAxes_Spec.Interactions = app.OldInteractions;
%             app.InfoLabel.Text = msg;
%         end
% 
%         function handleNewRect(app, hRect)
%             [lblStr, isConfirmed] = app.askUserForLabel(); 
% 
%             if ~isConfirmed
%                 delete(hRect);
%                 app.resetDrawingState('已放弃标注');
%             else
%                 c = app.getColorForLabel(lblStr);
%                 hRect.Label = lblStr; 
%                 hRect.Color = c;
% 
%                 newItem = struct('label', lblStr, ...
%                     'freq_min', hRect.Position(1), 'freq_max', hRect.Position(1)+hRect.Position(3), ...
%                     'y_min', hRect.Position(2), 'y_max', hRect.Position(2)+hRect.Position(4), ...
%                     'timestamp', '');
% 
%                 if isempty(app.AllAnnotations)
%                     app.AllAnnotations = newItem;
%                 else
%                     app.AllAnnotations(end+1) = newItem;
%                 end
% 
%                 app.updatePlot(); 
%                 app.resetDrawingState(['已添加: ' lblStr]);
%             end
%         end
% 
%         % --- [核心] 回调绑定逻辑 (分离视觉与数据，防卡顿) ---
%         function setupRectCallback(app, hRect, hPatch)
%             cmenu = uicontextmenu(app.UIFigure);
%             uimenu(cmenu, 'Text', '🖊️ 修改标签', 'MenuSelectedFcn', @(s,e)app.editLabel(hRect));
%             uimenu(cmenu, 'Text', '🗑️ 删除此框', 'MenuSelectedFcn', @(s,e)app.deleteRect(hRect));
%             hRect.ContextMenu = cmenu;
% 
%             % 1. [高性能] 拖拽过程中，只更新视觉 Patch
%             addlistener(hRect, 'MovingROI', @(src,evt) app.onRectMoving(src, evt, hPatch));
% 
%             % 2. [数据同步] 松手后，才更新数据和表格
%             addlistener(hRect, 'ROIMoved',  @(src,evt) app.onRectFinalized(src, evt));
%         end
% 
%         % --- 仅处理拖拽时的视觉效果 ---
%         function onRectMoving(app, src, ~, hPatch)
%             pos = src.Position; % [x, y, w, h]
%             if isvalid(hPatch)
%                 yL = ylim(app.UIAxes_Mean);
%                 hPatch.XData = [pos(1), pos(1)+pos(3), pos(1)+pos(3), pos(1)];
%                 hPatch.YData = [yL(1), yL(1), yL(2), yL(2)];
%             end
%         end
% 
%         % --- 处理松手后的数据 ---
%         function onRectFinalized(app, src, ~)
%             pos = src.Position; 
% 
%             % 更新内存中的数据
%             if ~isempty(src.UserData) && src.UserData <= length(app.AllAnnotations)
%                 idx = src.UserData;
%                 app.AllAnnotations(idx).freq_min = pos(1);
%                 app.AllAnnotations(idx).freq_max = pos(1) + pos(3);
%                 app.AllAnnotations(idx).y_min = pos(2);
%                 app.AllAnnotations(idx).y_max = pos(2) + pos(4);
%             end
% 
%             app.updateRightTable(); 
% 
%             % 交互优化：滚动并高亮
%             sortIdx = app.AnnoTable.UserData;
%             if ~isempty(src.UserData) && ~isempty(sortIdx)
%                 rowInTable = find(sortIdx == src.UserData);
%                 if ~isempty(rowInTable)
%                     scroll(app.AnnoTable, 'row', rowInTable);
%                     app.AnnoTable.Selection = rowInTable;
%                 end
%             end
%         end
% 
%         % --- 修改与删除 ---
%         function deleteRect(app, hRect)
%             if ~isvalid(hRect), return; end
%             idxToDelete = hRect.UserData;
%             delete(hRect); 
% 
%             if ~isempty(app.AllAnnotations) && idxToDelete <= length(app.AllAnnotations)
%                 app.AllAnnotations(idxToDelete) = [];
%                 app.updatePlot(); 
%             end
%         end
% 
%         function editLabel(app, hRect)
%             [newLbl, isConfirmed] = app.askUserForLabel(); 
%             if ~isConfirmed, return; end
%             idx = hRect.UserData;
%             if ~isempty(idx) && idx <= length(app.AllAnnotations)
%                 app.AllAnnotations(idx).label = newLbl;
%                 app.updatePlot();
%             end
%         end
% 
%         % --- 辅助回调 ---
%         function onSelectFolder(app, ~, ~)
%             d = uigetdir(); if d==0, return; end
%             f = dir(fullfile(d, '*.mat'));
%             app.FileList.Items = {f.name};
%             app.FileList.ItemsData = fullfile(d, {f.name});
%             if ~isempty(f), app.FileList.Value = app.FileList.ItemsData{1}; app.onLoadBtnPushed(); end
%         end
% 
%         function onLoadBtnPushed(app, ~, ~)
%             if ~isempty(app.FileList.Value), app.parseFile(app.FileList.Value); end
%         end
% 
%         function onPrevBtnPushed(app, ~, ~)
%             step = round(app.ChunkSizeEdit.Value * (app.StepEdit.Value / 100)); 
%             app.CurrentStartIdx = max(1, app.CurrentStartIdx - step); 
%             app.updatePlot(); 
%         end
% 
%         function onNextBtnPushed(app, ~, ~)
%             step = round(app.ChunkSizeEdit.Value * (app.StepEdit.Value / 100)); 
%             app.CurrentStartIdx = min(app.CurrentMeta.width - app.ChunkSizeEdit.Value, app.CurrentStartIdx + step); 
%             app.updatePlot(); 
%         end
% 
%         function onReuseBtnPushed(app, ~, ~)
%             TargetPassword = '123456'; 
%             prompt = {'请输入延用标签框密码:'};
%             answer = inputdlg(prompt, '安全验证', [1 40], {''});
%             if isempty(answer) || ~strcmp(answer{1}, TargetPassword)
%                 uialert(app.UIFigure, '验证失败', '禁止延用'); return; 
%             end
% 
%             [file, path] = uigetfile('*.mat', '选择模版文件');
%             if isequal(file, 0), return; end
% 
%             try
%                 loadedData = load(fullfile(path, file), 'annotation');
%                 if isfield(loadedData, 'annotation') && ~isempty(loadedData.annotation)
%                     app.AllAnnotations = loadedData.annotation;
%                     for k = 1:length(app.AllAnnotations)
%                         app.AllAnnotations(k).y_min = max(1, min(app.CurrentMeta.height, app.AllAnnotations(k).y_min));
%                         app.AllAnnotations(k).y_max = max(1, min(app.CurrentMeta.height, app.AllAnnotations(k).y_max));
%                     end
%                     app.updatePlot();
%                     uialert(app.UIFigure, sprintf('已加载 %d 个标签', length(app.AllAnnotations)), '成功');
%                 else
%                     uialert(app.UIFigure, '模版为空', '提示');
%                 end
%             catch ME
%                 uialert(app.UIFigure, ME.message, '错误');
%             end
%         end
% 
%         % --- 自定义弹窗 ---
%         function [labelStr, isConfirmed] = askUserForLabel(app)
%             d = uifigure('Name', '选择类型', 'Position', [0 0 320 460], 'WindowStyle', 'modal', 'Visible', 'off'); 
%             g = uigridlayout(d, [4, 1]); g.RowHeight = {30, '1x', 40, 50}; g.Padding = [15 15 15 15];
%             uilabel(g, 'Text', '选择或输入标签:', 'FontWeight', 'bold');
% 
%             btnGrid = uigridlayout(g, [5, 2]); 
%             presets = {'FM','Hopping'; 'Narrow','Broad'; 'Burst_NB','Burst_BB'; 'Comb','Concentrated_NB'; 'Error',''};
%             displayNames = {'FM 调频','Hopping 跳频'; 'Narrow 窄带','Broad 宽带'; 'Burst_NB 突发窄带','Burst_BB 突发宽带'; 'Comb 梳状谱','Concentrated 集中窄带'; 'Error 未知/噪声',''};
%             presets=presets'; displayNames=displayNames';
% 
%             for i = 1:numel(presets)
%                 if isempty(presets{i}), continue; end
%                 uibutton(btnGrid, 'Text', displayNames{i}, 'BackgroundColor', [0.96 0.96 0.96], ...
%                     'ButtonPushedFcn', @(btn,~) onPresetClick(presets{i})); 
%             end
% 
%             inputField = uieditfield(g, 'text', 'Placeholder', '或手动输入...');
%             ag = uigridlayout(g, [1 2]);
%             uibutton(ag, 'Text', '确定', 'BackgroundColor', [0.3 0.6 1], 'FontColor','w', 'ButtonPushedFcn', @(~,~) closeDialog(true));
%             uibutton(ag, 'Text', '取消', 'ButtonPushedFcn', @(~,~) closeDialog(false));
% 
%             movegui(d, 'center'); d.Visible = 'on';
%             labelStr = ''; isConfirmed = false;
% 
%             function onPresetClick(val), inputField.Value = val; end
%             function closeDialog(status)
%                 if status
%                     if isempty(inputField.Value), uialert(d,'不能为空','提示'); return; end
%                     labelStr = inputField.Value; isConfirmed = true;
%                 end
%                 delete(d);
%             end
%             uiwait(d); 
%         end
% 
%         % =============================================================
%         % 表格逻辑与批量删除
%         % =============================================================
% 
%         function updateRightTable(app)
%             if isempty(app.AllAnnotations)
%                 app.AnnoTable.Data = {}; 
%                 app.AnnoTable.UserData = []; 
%                 return;
%             end
% 
%             annos = app.AllAnnotations;
%             centers = zeros(length(annos), 1);
%             for k=1:length(annos), centers(k) = (annos(k).freq_min + annos(k).freq_max) / 2; end
% 
%             [~, sortIdx] = sort(centers);
%             sortedAnnos = annos(sortIdx);
% 
%             data = cell(length(sortedAnnos), 4);
%             for i = 1:length(sortedAnnos)
%                 a = sortedAnnos(i);
%                 data{i, 1} = a.label;
%                 data{i, 2} = sprintf('%.3f', (a.freq_min + a.freq_max)/2);
%                 data{i, 3} = sprintf('%d', round(a.y_min)); 
%                 data{i, 4} = sprintf('%d', round(a.y_max));
%             end
%             app.AnnoTable.Data = data;
% 
%             app.AnnoTable.UserData = sortIdx;
%         end
% 
%         function onTableCellSelect(app, ~, event)
%             if isempty(event.Indices), return; end
% 
%             row = event.Indices(1, 1); 
%             sortIdx = app.AnnoTable.UserData;
% 
%             if isempty(sortIdx) || row > length(sortIdx), return; end
% 
%             realIdx = sortIdx(row);
%             targetAnno = app.AllAnnotations(realIdx);
% 
%             targetCenterFreq = (targetAnno.freq_min + targetAnno.freq_max) / 2;
%             idx = (targetCenterFreq - app.CurrentMeta.startFreq) / app.CurrentMeta.res;
% 
%             newStart = round(idx - app.ChunkSizeEdit.Value/2);
%             newStart = max(1, min(app.CurrentMeta.width - app.ChunkSizeEdit.Value, newStart));
% 
%             app.CurrentStartIdx = newStart;
%             app.updatePlot(); 
% 
%             for i = 1:length(app.Rectangles)
%                 hRect = app.Rectangles{i};
%                 if ~isvalid(hRect), continue; end
%                 if hRect.UserData == realIdx
%                     hRect.LineWidth = 3; 
%                     hRect.Color = [1 1 1]; 
%                     if i <= length(app.Patches) && isvalid(app.Patches{i})
%                          app.Patches{i}.FaceAlpha = 0.8;
%                          app.Patches{i}.EdgeColor = 'r';
%                     end
%                     break;
%                 end
%             end
%         end
% 
%         function onDeleteBatchBtnPushed(app, ~, ~)
%             selectedRows = app.AnnoTable.Selection;
%             if isempty(selectedRows)
%                 uialert(app.UIFigure, '请先在列表中选择要删除的行！', '提示'); return;
%             end
% 
%             msg = sprintf('确定要删除选中的 %d 个标注吗？', length(selectedRows));
%             selection = uiconfirm(app.UIFigure, msg, '确认删除', 'Icon', 'warning');
%             if ~strcmp(selection, 'OK'), return; end
% 
%             sortIdx = app.AnnoTable.UserData;
%             if isempty(sortIdx), return; end
% 
%             originalIndices = sortIdx(selectedRows);
% 
%             mask = false(1, length(app.AllAnnotations));
%             mask(originalIndices) = true;
%             app.AllAnnotations(mask) = [];
% 
%             app.updatePlot(); 
%             app.InfoLabel.Text = sprintf('已批量删除 %d 个标注', length(selectedRows));
%         end
% 
%         function onSaveBtnPushed(app, ~, ~)
%             if isempty(app.CurrentFilePath), return; end
%             app.InfoLabel.Text = '保存中...'; drawnow;
%             try
%                 annotation = app.AllAnnotations;
%                 save(app.CurrentFilePath, 'annotation', '-append');
%                 app.InfoLabel.Text = sprintf('保存成功 (%d)', length(annotation));
%             catch ME
%                 uialert(app.UIFigure, ME.message, '保存错误');
%             end
%         end
% 
%         % =============================================================
%         % 4. UI 初始化 (已完全修复布局坐标问题)
%         % =============================================================
%         function createUI(app)
%             app.UIFigure = uifigure('Name', 'RF Labeling Studio', 'Position', [100 100 1400 800]);
%             app.MainLayout = uigridlayout(app.UIFigure, [1 3]);
%             app.MainLayout.ColumnWidth = {220, '1x', 280};
% 
%             % --- 左侧 ---
%             app.LeftPanel = uipanel(app.MainLayout, 'Title', '设置');
%             app.LeftGrid = uigridlayout(app.LeftPanel, [5 1]); 
%             app.LeftGrid.RowHeight = {'1x', 110, 40, 30, '1x'};
% 
%             fg = uigridlayout(app.LeftGrid, [2 1]); fg.Layout.Row=1; fg.RowHeight={40,'1x'};
%             app.SelectFolderBtn = uibutton(fg, 'Text', '📂 文件夹', 'ButtonPushedFcn', @app.onSelectFolder);
%             app.FileList = uilistbox(fg, 'ValueChangedFcn', @app.onLoadBtnPushed);
% 
%             app.ParamPanel = uipanel(app.LeftGrid, 'Title', '参数'); app.ParamPanel.Layout.Row=2;
% 
%             % [修复] 必须指定列宽模式，否则可能挤压
%             pg = uigridlayout(app.ParamPanel, [2 2]); 
%             pg.RowHeight = {'1x', '1x'};
%             pg.ColumnWidth = {'fit', '1x'}; 
% 
%             % [致命错误修复] 显式指定行和列，防止重叠！
%             app.ChunkSizeLabel = uilabel(pg, 'Text', 'Window:'); 
%             app.ChunkSizeLabel.Layout.Row = 1; 
%             app.ChunkSizeLabel.Layout.Column = 1;
% 
%             app.ChunkSizeEdit = uieditfield(pg, 'numeric', 'Value', 4096);
%             app.ChunkSizeEdit.Layout.Row = 1; 
%             app.ChunkSizeEdit.Layout.Column = 2;
% 
%             app.StepLabel = uilabel(pg, 'Text', 'Step%:'); 
%             app.StepLabel.Layout.Row = 2; 
%             app.StepLabel.Layout.Column = 1;
% 
%             app.StepEdit = uieditfield(pg, 'numeric', 'Value', 50);
%             app.StepEdit.Layout.Row = 2; 
%             app.StepEdit.Layout.Column = 2;
% 
%             app.LoadBtn = uibutton(app.LeftGrid, 'Text', '🔄 刷新', 'ButtonPushedFcn', @app.onLoadBtnPushed); app.LoadBtn.Layout.Row=3;
%             app.HelpLabel = uilabel(app.LeftGrid, 'Text', '支持多选删除 (Ctrl/Shift)', 'HorizontalAlignment','center'); app.HelpLabel.Layout.Row=4;
% 
%             % --- 中间 ---
%             app.CenterPanel = uipanel(app.MainLayout, 'BorderType', 'none');
%             cb = uigridlayout(app.CenterPanel, [4 1]); cb.RowHeight = {40, 30, '1.5x', '1x'};
% 
%             tb = uigridlayout(cb, [1 10]); tb.Layout.Row=1; tb.ColumnWidth={40,40,40,60,60,10,60,60,60,60};
%             app.ZoomBtn=uibutton(tb,'Text','🔍','ButtonPushedFcn',@app.onZoomBtnPushed);
%             app.PanBtn=uibutton(tb,'Text','✋','ButtonPushedFcn',@app.onPanBtnPushed);
%             app.RestoreBtn=uibutton(tb,'Text','🏠','ButtonPushedFcn',@app.onRestoreBtnPushed);
%             app.PrevBtn=uibutton(tb,'Text','<','ButtonPushedFcn',@app.onPrevBtnPushed);
%             app.NextBtn=uibutton(tb,'Text','>','ButtonPushedFcn',@app.onNextBtnPushed);
%             app.ReuseBtn=uibutton(tb,'Text','📂','ButtonPushedFcn',@app.onReuseBtnPushed);
%             app.DrawBtn=uibutton(tb,'Text','✏️','ButtonPushedFcn',@app.onDrawBtnPushed);
%             app.CancelBtn=uibutton(tb,'Text','❌','Enable','off','ButtonPushedFcn',@app.onCancelBtnPushed);
%             app.SaveBtn=uibutton(tb,'Text','💾','BackgroundColor',[0.6 0.8 1],'ButtonPushedFcn',@app.onSaveBtnPushed);
% 
%             app.InfoLabel = uilabel(cb, 'Text', 'Ready', 'HorizontalAlignment','center'); app.InfoLabel.Layout.Row=2;
%             app.UIAxes_Spec = uiaxes(cb); app.UIAxes_Spec.Layout.Row=3;
%             app.UIAxes_Mean = uiaxes(cb); app.UIAxes_Mean.Layout.Row=4;
% 
%             % --- 右侧 ---
%             app.RightPanel = uipanel(app.MainLayout, 'Title', '标注列表');
%             rb = uigridlayout(app.RightPanel, [2 1]); 
%             rb.RowHeight = {'1x', 40}; rb.Padding = [5 5 5 5];
% 
%             % [错误修复] SelectionType='row' 防止 N x 2 报错
%             app.AnnoTable = uitable(rb, ...
%                 'ColumnName', {'Label', 'Freq', 'Y1', 'Y2'}, ...
%                 'ColumnWidth', {60, 70, 40, 40}, ...
%                 'RowName', 'numbered', ...
%                 'SelectionType', 'row', ... 
%                 'CellSelectionCallback', @app.onTableCellSelect);
% 
%             app.DeleteBatchBtn = uibutton(rb, 'Text', '🗑️ 批量删除选中项', ...
%                 'BackgroundColor', [1 0.8 0.8], 'FontWeight', 'bold', ...
%                 'ButtonPushedFcn', @app.onDeleteBatchBtnPushed);
%         end
%     end
% end


% classdef LabelingApp_3 < matlab.apps.AppBase
%     %LabelingApp_3 射频信号标注工具最终版
% 
%     % =============================================================
%     % 1. 属性定义
%     % =============================================================
%     properties (Access = public)
%         UIFigure             matlab.ui.Figure
%         MainLayout           matlab.ui.container.GridLayout
% 
%         % --- 左侧组件 (仅保留文件列表与参数设置) ---
%         LeftPanel            matlab.ui.container.Panel
%         LeftGrid             matlab.ui.container.GridLayout
% 
%         SelectFolderBtn      matlab.ui.control.Button
%         FileList             matlab.ui.control.ListBox
% 
%         ParamPanel           matlab.ui.container.Panel
%         ParamGrid            matlab.ui.container.GridLayout
% 
%         ChunkSizeLabel       matlab.ui.control.Label
%         ChunkSizeEdit        matlab.ui.control.NumericEditField
%         StepLabel            matlab.ui.control.Label
%         StepEdit             matlab.ui.control.NumericEditField
% 
%         LoadBtn              matlab.ui.control.Button
%         HelpLabel            matlab.ui.control.Label
% 
%         % --- 中间组件 (顶部工具栏 + 绘图) ---
%         CenterPanel          matlab.ui.container.Panel
% 
%         % 顶部工具栏按钮
%         ZoomBtn              matlab.ui.control.Button
%         PanBtn               matlab.ui.control.Button
%         RestoreBtn           matlab.ui.control.Button
%         PrevBtn              matlab.ui.control.Button 
%         NextBtn              matlab.ui.control.Button
%         ReuseBtn             matlab.ui.control.Button 
%         DrawBtn              matlab.ui.control.Button
%         CancelBtn            matlab.ui.control.Button 
%         SaveBtn              matlab.ui.control.Button
% 
%         InfoLabel            matlab.ui.control.Label 
%         UIAxes_Spec          matlab.ui.control.UIAxes
%         UIAxes_Mean          matlab.ui.control.UIAxes
% 
%         % --- 右侧组件 ---
%         RightPanel           matlab.ui.container.Panel
%         AnnoTable            matlab.ui.control.Table
%     end
% 
%     properties (Access = private)
%         % 数据状态
%         CurrentData          % 信号矩阵
%         CurrentMeta          % 元数据
%         CurrentFilePath      % 文件路径
%         CurrentStartIdx      % 起始点 (索引)
% 
%         % 标注对象
%         Rectangles = {}      % UI上的框句柄 (当前视野)
%         Patches = {}         % UI上的均值谱色块句柄
%         AllAnnotations = []  % 内存中的总标注数据 (Struct Array)
%         % 交互状态
%         IsDrawing (1,1) logical = false 
%         OldInteractions      % 暂存交互设置
% 
%         % 颜色管理
%         LabelColors          % Map: Label -> Color
%         ColorPalette         % 预设颜色池
%         PaletteIdx = 0       % 颜色索引
%     end
% 
%     % =============================================================
%     % 2. 构造与析构
%     % =============================================================
%     methods (Access = public)
%         function app = LabelingApp_3
%             createUI(app);
%         end
%         function delete(app)
%             delete(app.UIFigure);
%         end
%     end
% 
%     % =============================================================
%     % 3. 核心业务逻辑
%     % =============================================================
%     methods (Access = private)
%         % --- A. 颜色管理 ---
%         function color = getColorForLabel(app, label)
%             if isempty(app.LabelColors)
%                 app.LabelColors = containers.Map('KeyType','char','ValueType','any');
%                 basePalette = [
%                     1 0 0; 0 0.8 0; 1 0 1; 0.9 0.6 0; 
%                     0 1 1; 0.6 0 0.8; 0.7 0.1 0.1; 0.7 0.7 0.7
%                 ];
%                 app.ColorPalette = repmat(basePalette, 5, 1);
%             end
%             if isKey(app.LabelColors, label)
%                 color = app.LabelColors(label);
%             else
%                 app.PaletteIdx = mod(app.PaletteIdx, size(app.ColorPalette, 1)) + 1;
%                 color = app.ColorPalette(app.PaletteIdx, :);
%                 app.LabelColors(label) = color;
%             end
%         end
% 
%         % --- B. 文件加载 ---
%         function parseFile(app, filePath)
%             [~, name, ~] = fileparts(filePath);
%             parts = split(name, '_');
% 
%             app.CurrentMeta = struct('startFreq', 88.0, 'res', 0.00625, 'width', 160000, 'height', 120);
%             try
%                 if length(parts) >= 6
%                     app.CurrentMeta.startFreq = str2double(parts{2}) / 1e6;
%                     app.CurrentMeta.res = str2double(parts{4}) / 1e6;
%                     app.CurrentMeta.width = str2double(parts{5});
%                     app.CurrentMeta.height = str2double(parts{6});
%                 end
%             catch
%                 app.InfoLabel.Text = '元数据解析异常，使用默认值';
%             end
%             app.InfoLabel.Text = '正在读取数据...'; drawnow;
% 
%             try
%                 raw = load(filePath);
% 
%                 vars = fieldnames(raw);
%                 maxSize = 0; dataVar = '';
%                 for i=1:numel(vars)
%                     if strcmp(vars{i}, 'annotation'), continue; end
%                     if numel(raw.(vars{i})) > maxSize
%                         maxSize = numel(raw.(vars{i}));
%                         dataVar = vars{i};
%                     end
%                 end
% 
%                 if isempty(dataVar), error('未找到信号变量'); end
%                 app.CurrentData = raw.(dataVar);
% 
%                 [~, w] = size(app.CurrentData);
%                 if w ~= app.CurrentMeta.width, app.CurrentData = app.CurrentData'; end
% 
%                 app.CurrentFilePath = filePath;
% 
%                 app.AllAnnotations = [];
%                 if isfield(raw, 'annotation') && isstruct(raw.annotation)
%                     app.AllAnnotations = raw.annotation;
%                     % 边界清洗
%                     for k=1:length(app.AllAnnotations)
%                         app.AllAnnotations(k).y_min = max(1, min(app.CurrentMeta.height, app.AllAnnotations(k).y_min));
%                         app.AllAnnotations(k).y_max = max(1, min(app.CurrentMeta.height, app.AllAnnotations(k).y_max));
%                     end
%                 end
%                 app.CurrentStartIdx = 1;
%                 app.updatePlot();
% 
%             catch ME
%                 uialert(app.UIFigure, ME.message, '加载错误');
%             end
%         end
% 
%         % --- C. 绘图刷新 ---
%         function updatePlot(app)
%             if isempty(app.CurrentData), return; end
%             sIdx = round(app.CurrentStartIdx);
%             cSize = round(app.ChunkSizeEdit.Value);
%             eIdx = min(sIdx + cSize - 1, size(app.CurrentData, 2));
% 
%             if sIdx > size(app.CurrentData, 2), sIdx = size(app.CurrentData, 2) - cSize; end
% 
%             chunk = app.CurrentData(:, sIdx:eIdx);
%             fStart = app.CurrentMeta.startFreq + (sIdx-1)*app.CurrentMeta.res;
%             fEnd = app.CurrentMeta.startFreq + (eIdx-1)*app.CurrentMeta.res;
%             freqAxis = linspace(fStart, fEnd, size(chunk, 2));
% 
%             % 1. 绘制瀑布图
%             cla(app.UIAxes_Spec);
%             imagesc(app.UIAxes_Spec, [fStart, fEnd], [1, app.CurrentMeta.height], chunk);
%             app.UIAxes_Spec.YDir = 'reverse';
%             title(app.UIAxes_Spec, sprintf('Spectrogram (%.2f - %.2f MHz)', fStart, fEnd));
%             xlim(app.UIAxes_Spec, [fStart, fEnd]); 
%             try clim(app.UIAxes_Spec, [prctile(chunk(:), 5), prctile(chunk(:), 99.5)]); catch, end
% 
%             % 2. 绘制均值谱
%             cla(app.UIAxes_Mean);
%             meanPwr = mean(10.^(chunk./10), 1);
%             plot(app.UIAxes_Mean, freqAxis, 10*log10(meanPwr+eps), 'Color', [0.3 0.3 0.3], 'LineWidth', 1);
%             hold(app.UIAxes_Mean, 'on'); 
%             xlim(app.UIAxes_Mean, [fStart, fEnd]); 
%             grid(app.UIAxes_Mean, 'on');
% 
%             % 3. 恢复标注框
%             app.Rectangles = {};
%             app.Patches = {}; 
% 
%             if ~isempty(app.AllAnnotations)
%                 for i = 1:length(app.AllAnnotations)
%                     a = app.AllAnnotations(i);
%                     % 如果不在当前视野范围内，跳过
%                     if a.freq_max < fStart || a.freq_min > fEnd, continue; end
% 
%                     c = app.getColorForLabel(a.label);
% 
%                     % 绘制矩形
%                     hRect = drawrectangle(app.UIAxes_Spec, ...
%                         'Position', [a.freq_min, a.y_min, a.freq_max-a.freq_min, a.y_max-a.y_min], ...
%                         'Color', c, 'Label', a.label, 'InteractionsAllowed', 'all');
% 
%                     % 将数据索引存入 UserData，方便后续同步
%                     hRect.UserData = i; 
% 
%                     % 绘制均值谱色块
%                     yL = ylim(app.UIAxes_Mean);
%                     hPatch = patch(app.UIAxes_Mean, ...
%                         [a.freq_min, a.freq_max, a.freq_max, a.freq_min], ...
%                         [yL(1), yL(1), yL(2), yL(2)], c, ...
%                         'FaceAlpha', 0.3, 'EdgeColor', c);
% 
%                     app.Patches{end+1} = hPatch; 
%                     app.setupRectCallback(hRect, hPatch); 
%                     app.Rectangles{end+1} = hRect;
%                 end
%             end
%             hold(app.UIAxes_Mean, 'off');
%             linkaxes([app.UIAxes_Spec, app.UIAxes_Mean], 'x');
%             app.updateRightTable(); 
%             app.InfoLabel.Text = 'Ready';
%         end
% 
%         % --- D. 视图与标注操作 ---
% 
%         function onZoomBtnPushed(app, ~, ~)
%             if app.IsDrawing, app.onCancelBtnPushed(); end
%             zoom(app.UIFigure, 'on');
%             pan(app.UIFigure, 'off');
%             app.InfoLabel.Text = '模式: 放大 (滚轮/拖拽)';
%         end
%         function onPanBtnPushed(app, ~, ~)
%             if app.IsDrawing, app.onCancelBtnPushed(); end
%             zoom(app.UIFigure, 'off');
%             pan(app.UIFigure, 'on');
%             app.InfoLabel.Text = '模式: 平移 (左键拖拽)';
%         end
%         function onRestoreBtnPushed(app, ~, ~)
%             zoom(app.UIFigure, 'off');
%             pan(app.UIFigure, 'off');
%             if ~isempty(app.CurrentData)
%                 sIdx = app.CurrentStartIdx;
%                 cSize = app.ChunkSizeEdit.Value;
%                 fStart = app.CurrentMeta.startFreq + (sIdx-1)*app.CurrentMeta.res;
%                 fEnd = app.CurrentMeta.startFreq + (sIdx+cSize-2)*app.CurrentMeta.res;
%                 xlim(app.UIAxes_Spec, [fStart, fEnd]);
%                 xlim(app.UIAxes_Mean, [fStart, fEnd]);
%             end
%             app.InfoLabel.Text = '视图已复位';
%         end
% 
%         function onDrawBtnPushed(app, ~, ~)
%             if isempty(app.CurrentData) || app.IsDrawing, return; end
% 
%             zoom(app.UIFigure, 'off');
%             pan(app.UIFigure, 'off');
% 
%             app.IsDrawing = true;
%             app.ZoomBtn.Enable = 'off';
%             app.PanBtn.Enable = 'off';
%             app.ReuseBtn.Enable = 'off'; 
% 
%             app.OldInteractions = app.UIAxes_Spec.Interactions;
%             app.UIAxes_Spec.Interactions = []; 
% 
%             app.DrawBtn.Enable = 'off';
%             app.CancelBtn.Enable = 'on';
%             app.InfoLabel.Text = '请绘制... (Esc撤销)'; drawnow;
% 
%             try
%                 hRect = drawrectangle(app.UIAxes_Spec, 'Color', 'y', 'Label', 'New...', 'InteractionsAllowed', 'all');
% 
%                 if ~isvalid(hRect)
%                     app.resetDrawingState('已撤销');
%                     return;
%                 end
% 
%                 curPos = hRect.Position;
%                 newH = max(1, app.CurrentMeta.height - 1);
%                 hRect.Position = [curPos(1), 1, curPos(3), newH];
% 
%                 app.handleNewRect(hRect); 
%             catch
%                 if exist('hRect', 'var') && isvalid(hRect), delete(hRect); end
%                 app.resetDrawingState('操作已取消');
%             end
%         end
% 
%         function onCancelBtnPushed(app, ~, ~)
%             app.resetDrawingState('手动取消');
%             zoom(app.UIFigure, 'off'); 
%         end
% 
%         function resetDrawingState(app, msg)
%             app.IsDrawing = false;
%             app.DrawBtn.Enable = 'on';
%             app.CancelBtn.Enable = 'off';
%             app.ZoomBtn.Enable = 'on'; 
%             app.PanBtn.Enable = 'on';  
%             app.ReuseBtn.Enable = 'on'; 
% 
%             app.DrawBtn.Text = '✏️ 新建';
%             app.DrawBtn.BackgroundColor = [1 0.9 0.6];
%             app.UIAxes_Spec.Interactions = app.OldInteractions;
%             app.InfoLabel.Text = msg;
%         end
% 
%         function handleNewRect(app, hRect)
%             [lblStr, isConfirmed] = app.askUserForLabel(); 
% 
%             if ~isConfirmed
%                 delete(hRect);
%                 app.resetDrawingState('已放弃标注');
%             else
%                 c = app.getColorForLabel(lblStr);
%                 hRect.Label = lblStr; 
%                 hRect.Color = c;
% 
%                 newItem = struct('label', lblStr, 'freq_min', hRect.Position(1), 'freq_max', hRect.Position(1)+hRect.Position(3), 'y_min', hRect.Position(2), 'y_max', hRect.Position(2)+hRect.Position(4), 'timestamp', '');
% 
%                 if isempty(app.AllAnnotations)
%                     app.AllAnnotations = newItem;
%                     idx = 1;
%                 else
%                     app.AllAnnotations(end+1) = newItem;
%                     idx = length(app.AllAnnotations);
%                 end
% 
%                 hRect.UserData = idx;
% 
%                 yL = ylim(app.UIAxes_Mean);
%                 hold(app.UIAxes_Mean, 'on');
%                 hPatch = patch(app.UIAxes_Mean, [newItem.freq_min, newItem.freq_max, newItem.freq_max, newItem.freq_min], [yL(1), yL(1), yL(2), yL(2)], c, 'FaceAlpha', 0.3, 'EdgeColor', c);
%                 hold(app.UIAxes_Mean, 'off');
% 
%                 app.Patches{end+1} = hPatch;
%                 app.setupRectCallback(hRect, hPatch);
%                 app.Rectangles{end+1} = hRect;
% 
%                 app.updateRightTable(); 
%                 app.resetDrawingState(['已添加: ' lblStr]);
%             end
%         end
% 
%         function deleteRect(app, hRect)
%             currentPos = hRect.Position;
%             currentLbl = hRect.Label;
%             delete(hRect); 
% 
%             if ~isempty(app.AllAnnotations)
%                 tol = 1e-4;
%                 idx = false(1, length(app.AllAnnotations));
%                 for k=1:length(app.AllAnnotations)
%                     a = app.AllAnnotations(k);
%                     if strcmp(a.label, currentLbl) && ...
%                        abs(a.freq_min - currentPos(1)) < tol && ...
%                        abs(a.y_min - currentPos(2)) < tol
%                        idx(k) = true;
%                     end
%                 end
%                 app.AllAnnotations(idx) = []; 
%             end
%             app.updatePlot(); 
%         end
% 
%         function editLabel(app, hRect, hPatch)
%             [newLbl, isConfirmed] = app.askUserForLabel(); 
%             if ~isConfirmed, return; end
% 
%             foundIdx = 0;
%             if ~isempty(hRect.UserData) && hRect.UserData <= length(app.AllAnnotations)
%                 a = app.AllAnnotations(hRect.UserData);
%                 currentPos = hRect.Position;
%                 tol = 1e-4;
%                 if abs(a.freq_min - currentPos(1)) < tol
%                     foundIdx = hRect.UserData;
%                 end
%             end
% 
%             if foundIdx == 0
%                 currentPos = hRect.Position;
%                 tol = 1e-4;
%                 for k = 1:length(app.AllAnnotations)
%                     a = app.AllAnnotations(k);
%                     if abs(a.freq_min - currentPos(1)) < tol && ...
%                        abs(a.y_min - currentPos(2)) < tol
%                         foundIdx = k;
%                         break;
%                     end
%                 end
%             end
% 
%             if foundIdx == 0, return; end 
% 
%             app.AllAnnotations(foundIdx).label = newLbl;
%             newColor = app.getColorForLabel(newLbl);
%             hRect.Label = newLbl;
%             hRect.Color = newColor;
% 
%             if isvalid(hPatch)
%                 hPatch.EdgeColor = newColor;
%                 hPatch.FaceColor = newColor;
%             end
% 
%             app.updateRightTable();
%             app.InfoLabel.Text = ['标签已修改为: ' newLbl];
%         end
% 
%         function setupRectCallback(app, hRect, hPatch)
%             cmenu = uicontextmenu(app.UIFigure);
%             uimenu(cmenu, 'Text', '🖊️ 修改标签', 'MenuSelectedFcn', @(s,e)app.editLabel(hRect, hPatch));
%             uimenu(cmenu, 'Text', '🗑️ 删除此框', 'MenuSelectedFcn', @(s,e)app.deleteRect(hRect));
%             hRect.ContextMenu = cmenu;
% 
%             addlistener(hRect, 'MovingROI', @(src,evt) app.onROIMoved(src, evt, hPatch));
%             addlistener(hRect, 'ROIMoved',  @(src,evt) app.onROIMoved(src, evt, hPatch));
%         end
% 
%         function onROIMoved(app, src, ~, hPatch)
%             pos = src.Position; % [x, y, w, h]
% 
%             if isvalid(hPatch)
%                 hPatch.XData = [pos(1), pos(1)+pos(3), pos(1)+pos(3), pos(1)];
%             end
% 
%             if ~isempty(src.UserData) && src.UserData <= length(app.AllAnnotations)
%                 idx = src.UserData;
%                 app.AllAnnotations(idx).freq_min = pos(1);
%                 app.AllAnnotations(idx).freq_max = pos(1) + pos(3);
%                 app.AllAnnotations(idx).y_min = pos(2);
%                 app.AllAnnotations(idx).y_max = pos(2) + pos(4);
%             end
%             app.updateRightTable();
%         end
% 
%         % --- E. 辅助回调函数 ---
%         function onSelectFolder(app, ~, ~)
%             d = uigetdir(); if d==0, return; end
%             f = dir(fullfile(d, '*.mat'));
%             app.FileList.Items = {f.name};
%             app.FileList.ItemsData = fullfile(d, {f.name});
%             if ~isempty(f), app.FileList.Value = app.FileList.ItemsData{1}; app.onLoadBtnPushed(); end
%         end
% 
%         function onLoadBtnPushed(app, ~, ~)
%             if ~isempty(app.FileList.Value), app.parseFile(app.FileList.Value); end
%         end
% 
%         function onPrevBtnPushed(app, ~, ~)
%             stepPct = app.StepEdit.Value;
%             step = round(app.ChunkSizeEdit.Value * (stepPct / 100)); 
%             app.CurrentStartIdx = max(1, app.CurrentStartIdx - step); 
%             app.updatePlot(); 
%         end
% 
%         function onNextBtnPushed(app, ~, ~)
%             stepPct = app.StepEdit.Value;
%             step = round(app.ChunkSizeEdit.Value * (stepPct / 100)); 
%             app.CurrentStartIdx = min(app.CurrentMeta.width - app.ChunkSizeEdit.Value, app.CurrentStartIdx + step); 
%             app.updatePlot(); 
%         end
% 
%         % 【延用标签功能 - 修复变量检查】
%         function onReuseBtnPushed(app, ~, ~)
%             TargetPassword = '123456'; 
% 
%             prompt = {'请输入延用标签框密码 (防止误触):'};
%             dlgtitle = '安全验证';
%             dims = [1 40];
%             definput = {''};
%             answer = inputdlg(prompt, dlgtitle, dims, definput);
% 
%             if isempty(answer) || ~strcmp(answer{1}, TargetPassword)
%                 uialert(app.UIFigure, '验证失败：密码错误或取消操作', '禁止延用');
%                 return; 
%             end
% 
%             [file, path] = uigetfile('*.mat', '选择模版文件 (延用其标签)');
%             if isequal(file, 0), return; end
% 
%             templatePath = fullfile(path, file);
%             app.InfoLabel.Text = '正在读取模版...'; drawnow;
% 
%             try
%                 % 【修复】先检查文件是否包含 annotation 变量
%                 fileVars = who('-file', templatePath);
%                 if ~ismember('annotation', fileVars)
%                     uialert(app.UIFigure, '选中的文件不包含标注数据！', '无效模版');
%                     app.InfoLabel.Text = '模版无效';
%                     return;
%                 end
% 
%                 loadedData = load(templatePath, 'annotation');
% 
%                 if isempty(loadedData.annotation)
%                     uialert(app.UIFigure, '模版文件中的标注数据为空！', '空模版');
%                     app.InfoLabel.Text = '空模版';
%                     return;
%                 end
% 
%                 newAnnos = loadedData.annotation;
%                 currentH = app.CurrentMeta.height;
%                 for k = 1:length(newAnnos)
%                     newAnnos(k).y_min = max(1, min(currentH, newAnnos(k).y_min));
%                     newAnnos(k).y_max = max(1, min(currentH, newAnnos(k).y_max));
%                 end
% 
%                 app.AllAnnotations = newAnnos;
%                 app.updatePlot();
%                 app.InfoLabel.Text = sprintf('已延用模版，加载 %d 个标签', length(newAnnos));
%                 uialert(app.UIFigure, '标签框延用成功！', '操作成功');
% 
%             catch ME
%                 uialert(app.UIFigure, ['读取模版失败: ' ME.message], '错误');
%                 app.InfoLabel.Text = '延用失败';
%             end
%         end
% 
%         % --- F. 自定义弹窗 ---
%         function [labelStr, isConfirmed] = askUserForLabel(app)
%             d = uifigure('Name', '选择信号类型', 'Position', [0 0 320 460], ...
%                 'WindowStyle', 'modal', 'Resize', 'off', 'Visible', 'off'); 
% 
%             g = uigridlayout(d, [4, 1]); 
%             g.RowHeight = {30, '1x', 40, 50}; 
%             g.Padding = [15 15 15 15];
% 
%             uilabel(g, 'Text', '请点击预设或手动输入:', 'FontWeight', 'bold', 'FontSize', 14);
% 
%             btnGrid = uigridlayout(g, [5, 2]); 
%             btnGrid.RowHeight = {'1x', '1x', '1x', '1x', '1x'};
%             btnGrid.ColumnWidth = {'1x', '1x'};
%             btnGrid.RowSpacing = 8;
%             btnGrid.ColumnSpacing = 8;
% 
%             presets = {'FM','Hopping'; 'Narrow','Broad'; 'Burst_NB','Burst_BB'; 'Comb','Concentrated_NB'; 'Error',''};
%             displayNames = {'FM 调频','Hopping 跳频'; 'Narrow 窄带','Broad 宽带'; 'Burst_NB 突发窄带','Burst_BB 突发宽带'; 'Comb 梳状谱','Concentrated 集中窄带'; 'Error 未知/噪声',''};
%             presets = presets'; displayNames = displayNames';
% 
%             for i = 1:numel(presets)
%                 if isempty(presets{i}), continue; end
%                 uibutton(btnGrid, 'Text', displayNames{i}, 'BackgroundColor', [0.96 0.96 0.96], ...
%                     'ButtonPushedFcn', @(btn,~) onPresetClick(presets{i})); 
%             end
% 
%             inputField = uieditfield(g, 'text', 'Placeholder', '或在此手动输入...', 'BackgroundColor', [1 1 1], 'FontSize', 14);
% 
%             actionGrid = uigridlayout(g, [1, 2]);
%             uibutton(actionGrid, 'Text', '确定', 'BackgroundColor', [0.3 0.6 1], 'FontColor', 'w', 'FontSize', 14, 'FontWeight', 'bold', 'ButtonPushedFcn', @(~,~) closeDialog(true));
%             uibutton(actionGrid, 'Text', '取消', 'FontSize', 14, 'ButtonPushedFcn', @(~,~) closeDialog(false));
% 
%             movegui(d, 'center'); d.Visible = 'on';
%             labelStr = ''; isConfirmed = false;
% 
%             function onPresetClick(val), inputField.Value = val; end
%             function closeDialog(status)
%                 if status
%                     if isempty(inputField.Value), uialert(d, '请输入类型', '提示'); return; end
%                     labelStr = inputField.Value; isConfirmed = true;
%                 end
%                 delete(d);
%             end
%             uiwait(d); 
%         end
% 
%         % --- G. 全量列表与跳转 ---
%         function updateRightTable(app)
%             if isempty(app.AllAnnotations)
%                 app.AnnoTable.Data = {}; return;
%             end
%             annos = app.AllAnnotations;
%             centers = zeros(length(annos), 1);
%             for k=1:length(annos), centers(k) = (annos(k).freq_min + annos(k).freq_max) / 2; end
%             [~, sortIdx] = sort(centers);
%             sortedAnnos = annos(sortIdx);
% 
%             data = cell(length(sortedAnnos), 4);
%             for i = 1:length(sortedAnnos)
%                 a = sortedAnnos(i);
%                 data{i, 1} = a.label;
%                 data{i, 2} = sprintf('%.3f', (a.freq_min + a.freq_max)/2);
%                 data{i, 3} = sprintf('%d', round(a.y_min)); 
%                 data{i, 4} = sprintf('%d', round(a.y_max));
%             end
%             app.AnnoTable.Data = data;
%             app.AnnoTable.UserData = sortedAnnos;
%         end
% 
%         function onTableCellSelect(app, src, event)
%             if isempty(event.Indices), return; end
%             row = event.Indices(1);
%             if isempty(src.UserData) || row > length(src.UserData), return; end
% 
%             targetAnno = src.UserData(row);
%             targetCenterFreq = (targetAnno.freq_min + targetAnno.freq_max) / 2;
% 
%             idx = (targetCenterFreq - app.CurrentMeta.startFreq) / app.CurrentMeta.res;
%             newStart = round(idx - app.ChunkSizeEdit.Value/2);
%             newStart = max(1, min(app.CurrentMeta.width - app.ChunkSizeEdit.Value, newStart));
% 
%             app.CurrentStartIdx = newStart;
%             app.updatePlot(); 
%             app.InfoLabel.Text = sprintf('已定位: %.3f MHz', targetCenterFreq);
% 
%             found = false; tol = 1e-4;
%             for i = 1:length(app.Rectangles)
%                 hRect = app.Rectangles{i};
%                 if ~isvalid(hRect), continue; end
%                 pos = hRect.Position;
%                 if strcmp(hRect.Label, targetAnno.label) && abs(pos(1) - targetAnno.freq_min) < tol
%                     hRect.LineWidth = 3; hRect.Color = [1 1 1];
%                     currentWidth = diff(app.UIAxes_Spec.XLim);
%                     newXMin = targetAnno.freq_min - currentWidth/2 + (pos(3)/2);
%                     newXMax = newXMin + currentWidth;
%                     xlim(app.UIAxes_Spec, [newXMin, newXMax]);
%                     linkaxes([app.UIAxes_Spec, app.UIAxes_Mean], 'x');
%                     if i <= length(app.Patches)
%                         hPatch = app.Patches{i};
%                         if isvalid(hPatch)
%                             hPatch.LineWidth = 2; 
%                             hPatch.EdgeColor = [1 0 0]; 
%                             hPatch.FaceAlpha = 0.8; 
%                         end
%                     end
%                     found = true; break;
%                 end
%             end
%             if ~found, app.InfoLabel.Text = '定位完成'; end
%         end
% 
%         % --- H. 保存 (直接存回源文件，无弹窗) ---
%         function onSaveBtnPushed(app, ~, ~)
%             if isempty(app.CurrentFilePath), return; end
%             app.InfoLabel.Text = '正在保存...'; drawnow;
%             try
%                 annotation = app.AllAnnotations;
%                 save(app.CurrentFilePath, 'annotation', '-append');
%                 count = length(annotation);
%                 app.InfoLabel.Text = sprintf('保存成功 (共 %d 个标注)', count);
%                 fprintf('已更新文件: %s\n', app.CurrentFilePath);
%             catch ME
%                 uialert(app.UIFigure, ME.message, '保存失败');
%                 app.InfoLabel.Text = '保存失败';
%             end
%         end
% 
%         % =============================================================
%         % 4. UI 初始化 (全新布局: 顶部工具栏)
%         % =============================================================
%         function createUI(app)
%             app.UIFigure = uifigure('Name', 'RF Labeling Studio', 'Position', [100 100 1400 800]);
%             app.MainLayout = uigridlayout(app.UIFigure, [1 3]);
%             app.MainLayout.ColumnWidth = {220, '1x', 280}; % 调整左侧宽度
% 
%             % --- 左侧：文件与设置 ---
%             app.LeftPanel = uipanel(app.MainLayout, 'Title', '文件与设置');
%             app.LeftGrid = uigridlayout(app.LeftPanel, [5 1]); 
%             app.LeftGrid.RowHeight = {'1x', 110, 40, 30, '1x'}; 
% 
%             % 1. 文件区
%             fileGrid = uigridlayout(app.LeftGrid, [2 1]);
%             fileGrid.RowHeight = {40, '1x'};
%             fileGrid.Layout.Row = 1;
%             fileGrid.Padding = [0 0 0 0];
%             app.SelectFolderBtn = uibutton(fileGrid, 'Text', '📂 选择文件夹', 'ButtonPushedFcn', @app.onSelectFolder);
%             app.FileList = uilistbox(fileGrid, 'ValueChangedFcn', @app.onLoadBtnPushed);
% 
%             % 2. 参数设置区
%             app.ParamPanel = uipanel(app.LeftGrid, 'Title', '浏览参数');
%             app.ParamPanel.Layout.Row = 2;
%             app.ParamGrid = uigridlayout(app.ParamPanel, [2 2]);
%             app.ParamGrid.RowHeight = {30, 30}; 
%             app.ChunkSizeLabel = uilabel(app.ParamGrid, 'Text', '块大小:');
%             app.ChunkSizeEdit = uieditfield(app.ParamGrid, 'numeric', 'Value', 4096);
%             app.StepLabel = uilabel(app.ParamGrid, 'Text', '步进(%):');
%             app.StepEdit = uieditfield(app.ParamGrid, 'numeric', 'Value', 50, 'Limits', [1 100]);
% 
%             app.LoadBtn = uibutton(app.LeftGrid, 'Text', '🔄 刷新重载', 'ButtonPushedFcn', @app.onLoadBtnPushed);
%             app.LoadBtn.Layout.Row = 3;
% 
%             app.HelpLabel = uilabel(app.LeftGrid, 'Text', '提示: 右键框可修改/删除', 'HorizontalAlignment', 'center', 'FontColor', [0.5 0.5 0.5]);
%             app.HelpLabel.Layout.Row = 4;
% 
%             % --- 中间：图表区 + 顶部工具栏 ---
%             app.CenterPanel = uipanel(app.MainLayout, 'BorderType', 'none');
%             cb = uigridlayout(app.CenterPanel, [4 1]);
%             % [工具栏, 状态栏, 时频图(大), 均值谱(小)]
%             cb.RowHeight = {40, 30, '1.5x', '1x'}; 
%             cb.Padding = [5 5 5 5];
% 
%             % 1. 顶部工具栏 (关键修改: 按钮全部移到这里)
%             tb = uigridlayout(cb, [1 14]); 
%             tb.Layout.Row = 1; 
%             tb.ColumnWidth = {50, 50, 50, 10, 60, 60, 10, 80, 80, 80, 80, '1x'}; 
%             tb.Padding = [0 0 0 0];
% 
%             % 视图工具
%             app.ZoomBtn = uibutton(tb, 'Text', '🔍', 'Tooltip', '放大', 'ButtonPushedFcn', @app.onZoomBtnPushed);
%             app.PanBtn = uibutton(tb, 'Text', '✋', 'Tooltip', '平移', 'ButtonPushedFcn', @app.onPanBtnPushed);
%             app.RestoreBtn = uibutton(tb, 'Text', '🏠', 'Tooltip', '复位', 'ButtonPushedFcn', @app.onRestoreBtnPushed);
% 
%             uilabel(tb, 'Text', '|', 'HorizontalAlignment', 'center');
% 
%             % 导航工具
%             app.PrevBtn = uibutton(tb, 'Text', '< 前页', 'ButtonPushedFcn', @app.onPrevBtnPushed);
%             app.NextBtn = uibutton(tb, 'Text', '后页 >', 'ButtonPushedFcn', @app.onNextBtnPushed);
% 
%             uilabel(tb, 'Text', '|', 'HorizontalAlignment', 'center');
% 
%             % 标注操作
%             app.ReuseBtn = uibutton(tb, 'Text', '📂 延用', 'BackgroundColor', [0.8 0.9 1], 'ButtonPushedFcn', @app.onReuseBtnPushed);
%             app.DrawBtn = uibutton(tb, 'Text', '✏️ 新建', 'BackgroundColor', [1 0.9 0.6], 'ButtonPushedFcn', @app.onDrawBtnPushed);
%             app.CancelBtn = uibutton(tb, 'Text', '❌ 取消', 'BackgroundColor', [1 0.8 0.8], 'Enable', 'off', 'ButtonPushedFcn', @app.onCancelBtnPushed);
%             app.SaveBtn = uibutton(tb, 'Text', '💾 保存', 'BackgroundColor', [0.6 0.8 1], 'ButtonPushedFcn', @app.onSaveBtnPushed);
% 
%             % 2. 状态栏
%             app.InfoLabel = uilabel(cb, 'Text', 'Ready', 'HorizontalAlignment', 'center', ...
%                 'BackgroundColor', [0.94 0.94 0.94], 'FontWeight', 'bold');
%             app.InfoLabel.Layout.Row = 2;
% 
%             % 3. 图表
%             app.UIAxes_Spec = uiaxes(cb); 
%             app.UIAxes_Spec.Layout.Row = 3;
% 
%             app.UIAxes_Mean = uiaxes(cb); 
%             app.UIAxes_Mean.Layout.Row = 4;
% 
%             % --- 右侧：列表区 ---
%             app.RightPanel = uipanel(app.MainLayout, 'Title', '标注列表');
%             rb = uigridlayout(app.RightPanel, [1 1]);
%             app.AnnoTable = uitable(rb, ...
%                 'ColumnName', {'Label', 'Center', 'Y-Start', 'Y-End'}, ...
%                 'ColumnWidth', {60, 80, 50, 50}, ...
%                 'RowName', 'numbered', ...
%                 'CellSelectionCallback', @app.onTableCellSelect);
%         end
%     end
% end