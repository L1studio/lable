classdef RFLabelingTool_index < matlab.apps.AppBase
    % RFLabelingTool (Index Mode) - Fixed Layout & Interaction
    % 1. 界面布局完全保持原样。
    % 2. 修复了 updateToggleButton 缺失导致的报错。
    % 3. 新增：左键双击红点跳转表格。
    % 4. 新增：点击表格高亮红点。
    % 5. 新增：右键菜单包含跳转功能。

    properties (Access = public)
        UIFigure             matlab.ui.Figure
        MainLayout           matlab.ui.container.GridLayout
        % --- 左侧 ---
        LeftPanel            matlab.ui.container.Panel
        LeftGrid             matlab.ui.container.GridLayout
        BtnSetSpecDir        matlab.ui.control.Button
        LblSpecPath          matlab.ui.control.Label
        ListSpec             matlab.ui.control.ListBox
        BtnSetFFTDir         matlab.ui.control.Button
        LblFFTPath           matlab.ui.control.Label
        ListFFT              matlab.ui.control.ListBox
        % 参数
        ParamPanel           matlab.ui.container.Panel
        ParamGrid            matlab.ui.container.GridLayout
        EditPointCount       matlab.ui.control.NumericEditField
        EditStepPct          matlab.ui.control.NumericEditField
        BtnReload            matlab.ui.control.Button
        % --- 中间 ---
        CenterPanel          matlab.ui.container.Panel
        ToolbarGrid          matlab.ui.container.GridLayout
        BtnZoom              matlab.ui.control.Button
        BtnPan               matlab.ui.control.Button
        BtnRestore           matlab.ui.control.Button
        BtnPrev              matlab.ui.control.Button
        BtnNext              matlab.ui.control.Button
        BtnDraw              matlab.ui.control.Button
        BtnToggleNodes       matlab.ui.control.Button 
        BtnClearAll          matlab.ui.control.Button
        BtnSave              matlab.ui.control.Button
        LblStatus            matlab.ui.control.Label
        UIAxes_Line          matlab.ui.control.UIAxes 
        UIAxes_Image         matlab.ui.control.UIAxes 
        % --- 右侧 ---
        RightPanel           matlab.ui.container.Panel
        NodeTable            matlab.ui.control.Table
        BtnDeleteSelected    matlab.ui.control.Button 
        
        % --- [新增] 交互组件 ---
        SharedContextMenu    matlab.ui.container.ContextMenu
    end
    properties (Access = private)
        PathSpec = ''
        PathFFT = ''
        CurrentSpecFile = ''
        CurrentFFTFile = ''
        % 数据缓存
        DataSpecLine         
        DataFFTMat           
        DataXAxis            
        % 视图
        StartIdx = 1         
        ViewWidth = 0        
        % 标注
        AllNodesData = []    
        % 对象
        PolylineObjs = images.roi.Polyline.empty 
        StaticLines  = matlab.graphics.chart.primitive.Line.empty
        
        % [新增] 高亮对象
        HighlightObj = matlab.graphics.chart.primitive.Line.empty 
        
        IsFullView = true 
        IsDrawing = false 
        XLimListener
    end
    methods (Access = public)
        function app = RFLabelingTool_index
            createUI(app);
        end
    end
    methods (Access = private)
        
        % =========================================================
        % [新增] 交互功能核心逻辑
        % =========================================================
        
        % 1. 强制重置鼠标模式 (防止右键菜单不显示)
        function resetMode(app)
            try zoom(app.UIFigure, 'off'); pan(app.UIFigure, 'off'); catch; end
        end

        % 2. 点击/双击 标注点 -> 跳转表格
        function onPolylineClick(app, ~, ~)
            % 获取点击类型
            clickType = app.UIFigure.SelectionType;
            
            % 如果是右键(alt)，直接返回，让右键菜单处理
            if strcmp(clickType, 'alt')
                return;
            end
            
            % 如果是双击(open)，执行跳转
            if strcmp(clickType, 'open')
                cp = app.UIAxes_Line.CurrentPoint;
                clickX = cp(1, 1);
                
                tData = app.NodeTable.Data;
                if isempty(tData), return; end
                
                [minDist, idx] = min(abs(tData.Index - clickX));
                
                if minDist < 10
                    app.NodeTable.Selection = idx;
                    scroll(app.NodeTable, 'row', idx);
                    app.highlightPointOnPlot(idx);
                    app.LblStatus.Text = sprintf('双击定位: Index %d', tData.Index(idx));
                end
            end
        end

        % 3. 表格选中 -> 高亮图片点
        function onTableSelectionChanged(app, ~, ~)
            selectedRows = app.NodeTable.Selection;
            if isempty(selectedRows)
                delete(app.HighlightObj);
                return;
            end
            app.highlightPointOnPlot(selectedRows);
        end
        
        % 4. 辅助：绘制高亮绿圈
        function highlightPointOnPlot(app, rowIndices)
            delete(app.HighlightObj); 
            if isempty(rowIndices) || isempty(app.NodeTable.Data), return; end
            
            rowIndices = rowIndices(rowIndices <= height(app.NodeTable.Data));
            if isempty(rowIndices), return; end
            
            highX = app.NodeTable.Data.Index(rowIndices);
            highY = app.NodeTable.Data.Amp(rowIndices);
            
            hold(app.UIAxes_Line, 'on');
            app.HighlightObj = plot(app.UIAxes_Line, highX, highY, 'go', ...
                'MarkerSize', 12, 'LineWidth', 2, 'PickableParts', 'none'); 
        end

        % 5. 右键菜单打开逻辑
        function onMenuOpening(app, src, ~)
            delete(src.Children); % 清空默认菜单
            
            cp = app.UIAxes_Line.CurrentPoint;
            clickX = cp(1,1);
            tData = app.NodeTable.Data;
            isHitVertex = false; targetIdx = [];
            
            if ~isempty(tData)
                [minDist, row] = min(abs(tData.Index - clickX));
                if minDist < 20
                    isHitVertex = true;
                    targetIdx = row;
                end
            end
            
            % 构建菜单
            if isHitVertex
                uimenu(src, 'Text', '❌ 删除此顶点', ...
                    'MenuSelectedFcn', @(s,e) app.onMenuDeleteVertex(targetIdx));
            end
            
            uimenu(src, 'Text', '🗑️ 删除整条折线', ...
                'MenuSelectedFcn', @app.onBtnDeleteSelected);
            
            % 跳转功能
            jm = uimenu(src, 'Text', '📍 定位到表格', 'Separator', 'on');
            if isHitVertex
                jm.Text = sprintf('📍 定位到表格 (Index: %d)', tData.Index(targetIdx));
                jm.MenuSelectedFcn = @(s,e) app.onMenuJumpExec(targetIdx);
            else
                jm.Enable = 'off';
            end
        end
        
        function onMenuDeleteVertex(app, idx)
            vis = app.getVisibleNodes();
            if size(vis,1)<=1, app.LblStatus.Text='无法删除: 至少保留一点'; return; end
            mask = true(size(vis,1),1); mask(idx)=false;
            app.updateAllNodesData(vis(mask,:));
            app.updatePlots();
        end
        
        function onMenuJumpExec(app, idx)
            app.NodeTable.Selection = idx;
            scroll(app.NodeTable, 'row', idx);
            app.highlightPointOnPlot(idx);
        end

        % =========================================================
        % 原有逻辑 (保持布局和功能)
        % =========================================================
        function onXLimChanged(app, ~, ~)
            if isempty(app.DataSpecLine) || isempty(app.DataXAxis), return; end
            try
                xl = app.UIAxes_Line.XLim;
                mask = app.DataXAxis >= xl(1) & app.DataXAxis <= xl(2);
                yVisible = app.DataSpecLine(mask);
                if isempty(yVisible), return; end
                yMin = min(yVisible); yMax = max(yVisible);
                rangeVal = yMax - yMin; if rangeVal < 1e-6, rangeVal = 1; end 
                app.UIAxes_Line.YLim = [yMin - rangeVal*0.1, yMax + rangeVal*0.1];
            catch
            end
        end
        
        function onSetSpecDir(app, ~, ~)
            d = uigetdir(app.PathSpec, '选择 Spec 文件夹');
            if d == 0, return; end
            app.PathSpec = d; app.LblSpecPath.Text = app.shortPath(d);
            files = dir(fullfile(d, '*.mat')); app.ListSpec.Items = {files.name};
            if ~isempty(files), app.ListSpec.Value = files(1).name; app.onSpecListSelected(); end
        end
        function onSetFFTDir(app, ~, ~)
            d = uigetdir(app.PathFFT, '选择 FFTMat 文件夹');
            if d == 0, return; end
            app.PathFFT = d; app.LblFFTPath.Text = app.shortPath(d);
            files = dir(fullfile(d, '*.mat')); app.ListFFT.Items = {files.name};
            if ~isempty(app.ListSpec.Value), app.autoMatchFFT(app.ListSpec.Value); end
        end
        function onSpecListSelected(app, ~, ~)
            val = app.ListSpec.Value; if isempty(val), return; end
            app.CurrentSpecFile = fullfile(app.PathSpec, val);
            app.autoMatchFFT(val); app.loadData();
        end
        function onFFTListSelected(app, ~, ~)
            val = app.ListFFT.Value; if isempty(val), return; end
            app.CurrentFFTFile = fullfile(app.PathFFT, val); app.loadData();
        end
        function autoMatchFFT(app, specName)
            if isempty(app.PathFFT) || isempty(app.ListFFT.Items), return; end
            tokens = regexp(specName, '^(\d+)_', 'tokens'); if isempty(tokens), return; end
            targetID = tokens{1}{1};
            allItems = app.ListFFT.Items;
            matchIdx = find(startsWith(allItems, [targetID '_']), 1);
            if ~isempty(matchIdx)
                app.ListFFT.Value = allItems{matchIdx};
                app.CurrentFFTFile = fullfile(app.PathFFT, allItems{matchIdx});
            end
        end
        function loadData(app)
            if isempty(app.CurrentSpecFile), return; end
            app.LblStatus.Text = '正在加载(Index模式)...'; drawnow;
            try
                fi = whos('-file', app.CurrentSpecFile); vn = {fi.name};
                if ismember('spec_line', vn), tmp=load(app.CurrentSpecFile,'spec_line'); app.DataSpecLine=tmp.spec_line;
                elseif ismember('spec', vn), tmp=load(app.CurrentSpecFile,'spec'); app.DataSpecLine=tmp.spec;
                else, error('未找到 spec 或 spec_line 变量'); end
                
                app.DataXAxis = 1:length(app.DataSpecLine);
                app.EditPointCount.Value = length(app.DataSpecLine);
                app.ViewWidth = length(app.DataSpecLine); app.StartIdx = 1;
                
                app.AllNodesData = [];
                if ismember('annotation', vn)
                    tmp = load(app.CurrentSpecFile, 'annotation');
                    if ~isempty(tmp.annotation)
                        raw = tmp.annotation;
                        if iscell(raw), for k=1:length(raw), app.AllNodesData=[app.AllNodesData; raw{k}]; end
                        else, app.AllNodesData=raw; end
                        [~,I] = sort(app.AllNodesData(:,1)); app.AllNodesData=app.AllNodesData(I,:);
                    end
                end
                
                app.DataFFTMat = [];
                if ~isempty(app.CurrentFFTFile) && exist(app.CurrentFFTFile, 'file')
                    try
                        fi = whos('-file', app.CurrentFFTFile); best=''; maxB=0;
                        for i=1:length(fi), if fi(i).bytes>maxB && ~strcmp(fi(i).name,'app'), maxB=fi(i).bytes; best=fi(i).name; end; end
                        if ~isempty(best), tmp=load(app.CurrentFFTFile, best); app.DataFFTMat=tmp.(best); end
                    catch; end
                end
                app.updatePlots(); app.LblStatus.Text = sprintf('就绪 [Total Points: %d]', length(app.DataSpecLine));
            catch ME
                uialert(app.UIFigure, ['文件读取错误: ' ME.message], 'Error'); app.LblStatus.Text='加载失败';
            end
        end
        
        function updatePlots(app)
            % [关键] 强制重置模式，确保右键菜单可用
            app.resetMode();
            
            if isempty(app.DataSpecLine) || isempty(app.DataXAxis), return; end
            
            % 清除高亮
            delete(app.HighlightObj); app.HighlightObj=matlab.graphics.chart.primitive.Line.empty;
            
            sIdx = round(app.StartIdx); winSize = round(app.EditPointCount.Value);
            if sIdx < 1, sIdx = 1; end
            if winSize > length(app.DataSpecLine), winSize = length(app.DataSpecLine); end
            eIdx = min(sIdx + winSize - 1, length(app.DataSpecLine));
            idxRange = sIdx:eIdx;
            if isempty(idxRange), return; end
            xData = app.DataXAxis(idxRange); yLine = app.DataSpecLine(idxRange);
            
            ax1 = app.UIAxes_Line; cla(ax1); 
            plot(ax1, xData, yLine, 'Color', [0 0.45 0.74], 'LineWidth', 0.6);
            hold(ax1, 'on'); grid(ax1, 'on');
            title(ax1, '数据波形 (双击跳转 | 右键菜单)'); ylabel(ax1, '幅度'); xlabel(ax1, 'Point Index'); 
            
            app.PolylineObjs = images.roi.Polyline.empty;
            app.StaticLines = matlab.graphics.chart.primitive.Line.empty;
            
            if ~isempty(app.AllNodesData)
                if app.IsFullView
                    h = drawpolyline(ax1, 'Position', app.AllNodesData, 'Color', 'r', 'LineWidth', 1.0, 'MarkerSize', 3, 'Label', '');
                    addlistener(h, 'ROIMoved', @app.onPolylineInteract);
                    addlistener(h, 'ROIClicked', @app.onPolylineClick); % 双击
                    h.ContextMenu = app.SharedContextMenu;              % 右键菜单
                    app.PolylineObjs(end+1) = h;
                else
                    nT = size(app.AllNodesData,1); nA=10;
                    if nT <= nA
                        h = drawpolyline(ax1, 'Position', app.AllNodesData, 'Color', 'r', 'MarkerSize', 3, 'Label', '');
                        addlistener(h, 'ROIMoved', @app.onPolylineInteract);
                        addlistener(h, 'ROIClicked', @app.onPolylineClick);
                        h.ContextMenu = app.SharedContextMenu;
                        app.PolylineObjs(end+1) = h;
                    else
                        cut = nT - nA + 1;
                        stPts = app.AllNodesData(1:cut, :);
                        hL = plot(ax1, stPts(:,1), stPts(:,2), 'r-', 'LineWidth', 1.2, 'Color', [1 0 0 0.6]);
                        hL.ContextMenu = app.SharedContextMenu;
                        app.StaticLines(end+1) = hL;
                        
                        acPts = app.AllNodesData(cut:end, :);
                        hP = drawpolyline(ax1, 'Position', acPts, 'Color', 'r', 'MarkerSize', 3, 'Label', '');
                        addlistener(hP, 'ROIMoved', @app.onPolylineInteract);
                        addlistener(hP, 'ROIClicked', @app.onPolylineClick);
                        hP.ContextMenu = app.SharedContextMenu;
                        app.PolylineObjs(end+1) = hP;
                    end
                end
            end
            
            app.updateTable();
            app.updateToggleButton(); % [修复] 调用恢复的方法
            
            ax2 = app.UIAxes_Image; cla(ax2);
            idxStart = xData(1); idxEnd = xData(end);
            if ~isempty(app.DataFFTMat)
                F = app.DataFFTMat; [r,c] = size(F);
                if c ~= length(app.DataXAxis) && r == length(app.DataXAxis), F=F'; end
                valid = idxRange(idxRange <= size(F,2));
                if ~isempty(valid)
                    subF = F(:, valid);
                    iS = app.DataXAxis(valid(1)); iE = app.DataXAxis(valid(end)); if iS==iE, iE=iS+0.5; end
                    imagesc(ax2, [iS, iE], [1, size(subF,1)], subF);
                    colormap(ax2, 'parula'); ax2.YDir='reverse'; axis(ax2,'xy');
                    try clim(ax2, [prctile(subF(:),5), prctile(subF(:),99.5)]); catch; end
                end
                title(ax2, '时频参考 (Index aligned)');
            else
                text(ax2, 0.5, 0.5, '无时频数据', 'HorizontalAlignment','center'); title(ax2, 'No FFT');
            end
            xlabel(ax2, 'Point Index'); ylabel(ax2, '时间');
            linkaxes([ax1, ax2], 'x'); xlim(ax1, [idxStart, idxEnd]);
        end
        
        % [修复] 恢复丢失的 updateToggleButton 方法
        function updateToggleButton(app)
            if app.IsFullView
                app.BtnToggleNodes.Text = '👀 隐藏节点'; % 保持原界面文字
                app.BtnToggleNodes.BackgroundColor = [0.96 0.96 0.96];
                app.BtnDeleteSelected.Enable = 'on';
            else
                app.BtnToggleNodes.Text = '🔒 显示全部';
                app.BtnToggleNodes.BackgroundColor = [1 0.9 0.9];
                app.BtnDeleteSelected.Enable = 'on'; 
            end
        end
        
        function onParamChanged(app, ~, ~), app.saveStateToMemory(); app.updatePlots(); end
        function onBtnToggleNodes(app, ~, ~), app.saveStateToMemory(); app.IsFullView = ~app.IsFullView; app.updatePlots(); end
        
        function saveStateToMemory(app)
            if isempty(app.PolylineObjs) && isempty(app.StaticLines) && isempty(app.AllNodesData), return; end
            % 获取当前编辑对象的点
            pts = [];
            valid = isvalid(app.PolylineObjs);
            for k=1:length(valid), if valid(k), pts=[pts; app.PolylineObjs(k).Position]; end; end
            
            % 如果当前没有Polyline（例如都被删了），但有静态线，或者都空
            if isempty(pts) && isempty(app.StaticLines) && isempty(app.AllNodesData)
               return; 
            end
            
            app.updateAllNodesData(pts);
            [~,I]=sort(app.AllNodesData(:,1)); app.AllNodesData=app.AllNodesData(I,:);
        end
        
        function updateAllNodesData(app, newVisibleData)
            if app.IsFullView, app.AllNodesData = newVisibleData;
            else
                nTotal = size(app.AllNodesData,1); nActive = 10;
                if nTotal > nActive
                    cut = nTotal - nActive + 1;
                    app.AllNodesData = [app.AllNodesData(1:cut-1,:); newVisibleData];
                else, app.AllNodesData = newVisibleData; end
            end
        end

        function onBtnDraw(app, ~, ~)
            if isempty(app.DataSpecLine), return; end
            app.resetMode();
            app.LblStatus.Text = '绘制中...';
            h = drawpolyline(app.UIAxes_Line, 'Color', 'r', 'LineWidth', 1.0, 'MarkerSize', 3, 'Label', '');
            if ~isvalid(h), app.LblStatus.Text='取消'; return; end
            newPts = h.Position; delete(h);
            app.saveStateToMemory();
            app.AllNodesData = [app.AllNodesData; newPts];
            [~,I] = sort(app.AllNodesData(:,1)); app.AllNodesData = app.AllNodesData(I,:);
            app.updatePlots(); app.LblStatus.Text = '标注已添加';
        end
        
        function onBtnDeleteSelected(app, ~, ~)
            app.saveStateToMemory();
            sel = app.NodeTable.Selection;
            if isempty(sel), uialert(app.UIFigure, '请先在表格选中要删除的行', '提示'); return; end
            
            vis = app.getVisibleNodes();
            mask = true(size(vis,1),1); mask(sel)=false;
            app.updateAllNodesData(vis(mask,:));
            app.updatePlots(); app.LblStatus.Text = '已删除选中';
        end
        
        function onTableKeyPress(app, ~, event)
            if strcmp(event.Key, 'delete') || strcmp(event.Key, 'backspace'), app.onBtnDeleteSelected(); end
        end
        
        function onBtnClearAll(app, ~, ~)
            if strcmp(uiconfirm(app.UIFigure, '确定清空所有？', '警告', 'Icon', 'warning'), 'OK')
                app.AllNodesData = []; app.updatePlots(); app.LblStatus.Text = '已清空';
            end
        end
        
        function onPolylineInteract(app, ~, ~)
            app.saveStateToMemory(); app.updateTable();
        end
        
        function nodes = getVisibleNodes(app)
            nodes = []; v = isvalid(app.PolylineObjs);
            for k=1:length(v), if v(k), nodes=[nodes; app.PolylineObjs(k).Position]; end; end
        end
        
        function updateTable(app)
            nodes = app.getVisibleNodes();
            if isempty(nodes), app.NodeTable.Data = {}; return; end
            t = table(round(nodes(:,1)), nodes(:,2), 'VariableNames', {'Index', 'Amp'});
            app.NodeTable.Data = t;
        end
        
        function onPrev(app, ~, ~)
            if isempty(app.DataSpecLine), return; end
            app.saveStateToMemory();
            step = round(app.EditPointCount.Value * (app.EditStepPct.Value/100));
            app.StartIdx = max(1, app.StartIdx - step); app.updatePlots();
        end
        function onNext(app, ~, ~)
            if isempty(app.DataSpecLine), return; end
            app.saveStateToMemory();
            step = round(app.EditPointCount.Value * (app.EditStepPct.Value/100));
            app.StartIdx = min(length(app.DataSpecLine)-app.EditPointCount.Value+1, app.StartIdx + step); app.updatePlots();
        end
        function onBtnSave(app, ~, ~)
            if isempty(app.CurrentSpecFile), return; end
            app.saveStateToMemory(); app.LblStatus.Text = '保存中...'; drawnow;
            try
                annotation = app.AllNodesData;
                save(app.CurrentSpecFile, 'annotation', '-append');
                app.LblStatus.Text = '保存成功'; uialert(app.UIFigure, '保存成功', 'OK');
            catch ME
                uialert(app.UIFigure, ME.message, '保存失败');
            end
        end
        function onZoom(app,~,~), zoom(app.UIFigure,'on'); pan(app.UIFigure,'off'); end
        function onPan(app,~,~), zoom(app.UIFigure,'off'); pan(app.UIFigure,'on'); end
        function onRestore(app,~,~), zoom(app.UIFigure,'off'); pan(app.UIFigure,'off'); axis(app.UIAxes_Line,'auto'); app.updatePlots(); end
        function s = shortPath(~, p), [~,n,e] = fileparts(p); s = ['...' filesep n e]; end
    end
    
    methods (Access = private)
        function createUI(app)
            app.UIFigure = uifigure('Name', 'RF Labeling Tool (Index Mode)', 'Position', [100 100 1300 800]);
            app.MainLayout = uigridlayout(app.UIFigure, [1 3]);
            app.MainLayout.ColumnWidth = {260, '1x', 250};
            
            % [新增] 共用右键菜单
            app.SharedContextMenu = uicontextmenu(app.UIFigure);
            app.SharedContextMenu.ContextMenuOpeningFcn = @app.onMenuOpening;

            % --- 左侧 ---
            app.LeftPanel = uipanel(app.MainLayout, 'Title', '数据源');
            app.LeftGrid = uigridlayout(app.LeftPanel, [8 1]);
            app.LeftGrid.RowHeight = {30, 20, 150, 30, 20, 150, 120, 10}; 
            
            app.BtnSetSpecDir = uibutton(app.LeftGrid, 'Text', '📂 1. Spec 文件夹', 'ButtonPushedFcn', @app.onSetSpecDir);
            app.LblSpecPath = uilabel(app.LeftGrid, 'Text', '未选择', 'FontColor', [0.5 0.5 0.5]);
            app.ListSpec = uilistbox(app.LeftGrid, 'ValueChangedFcn', @app.onSpecListSelected);
            
            app.BtnSetFFTDir = uibutton(app.LeftGrid, 'Text', '📂 2. FFTMat 文件夹', 'ButtonPushedFcn', @app.onSetFFTDir);
            app.LblFFTPath = uilabel(app.LeftGrid, 'Text', '未选择', 'FontColor', [0.5 0.5 0.5]);
            app.ListFFT = uilistbox(app.LeftGrid, 'ValueChangedFcn', @app.onFFTListSelected);
            
            % 参数
            app.ParamPanel = uipanel(app.LeftGrid, 'Title', '视图参数');
            app.ParamGrid = uigridlayout(app.ParamPanel, [3 2]);
            app.ParamGrid.RowHeight = {'1x', '1x', '1x'}; 
            uilabel(app.ParamGrid, 'Text', '窗口点数:');
            app.EditPointCount = uieditfield(app.ParamGrid, 'numeric', 'Value', 4096, 'ValueChangedFcn', @app.onParamChanged);
            uilabel(app.ParamGrid, 'Text', '翻页步进%:');
            app.EditStepPct = uieditfield(app.ParamGrid, 'numeric', 'Value', 50, 'ValueChangedFcn', @app.onParamChanged);
            app.BtnReload = uibutton(app.ParamGrid, 'Text', '刷新视图', 'ButtonPushedFcn', @(s,e) app.updatePlots());
            app.BtnReload.Layout.Column = [1 2];
            
            % --- 中间 ---
            app.CenterPanel = uipanel(app.MainLayout, 'BorderType', 'none');
            cgrid = uigridlayout(app.CenterPanel, [3 1]);
            cgrid.RowHeight = {40, '2x', '1x'};
            
            app.ToolbarGrid = uigridlayout(cgrid, [1 11]);
            app.ToolbarGrid.Layout.Row = 1;
            app.ToolbarGrid.ColumnWidth = {35,35,35, 10, 40,40, 10, 70, 100, 60, '1x'};
            
            app.BtnZoom = uibutton(app.ToolbarGrid, 'Text', '🔍', 'ButtonPushedFcn', @app.onZoom);
            app.BtnPan = uibutton(app.ToolbarGrid, 'Text', '✋', 'ButtonPushedFcn', @app.onPan);
            app.BtnRestore = uibutton(app.ToolbarGrid, 'Text', '🏠', 'ButtonPushedFcn', @app.onRestore);
            uilabel(app.ToolbarGrid, 'Text', '|', 'HorizontalAlignment','center');
            app.BtnPrev = uibutton(app.ToolbarGrid, 'Text', '< P', 'ButtonPushedFcn', @app.onPrev);
            app.BtnNext = uibutton(app.ToolbarGrid, 'Text', 'N >', 'ButtonPushedFcn', @app.onNext);
            uilabel(app.ToolbarGrid, 'Text', '|', 'HorizontalAlignment','center');
            
            app.BtnDraw = uibutton(app.ToolbarGrid, 'Text', '✏️ 标注', 'BackgroundColor', [1 0.9 0.6], 'ButtonPushedFcn', @app.onBtnDraw);
            app.BtnToggleNodes = uibutton(app.ToolbarGrid, 'Text', '👀 隐藏节点', 'ButtonPushedFcn', @app.onBtnToggleNodes);
            
            app.BtnClearAll = uibutton(app.ToolbarGrid, 'Text', '清空', 'ButtonPushedFcn', @app.onBtnClearAll);
            app.BtnSave = uibutton(app.ToolbarGrid, 'Text', '💾 保存', 'BackgroundColor', [0.6 0.8 1], 'ButtonPushedFcn', @app.onBtnSave);
            
            app.UIAxes_Line = uiaxes(cgrid); app.UIAxes_Line.Layout.Row = 2;
            app.UIAxes_Image = uiaxes(cgrid); app.UIAxes_Image.Layout.Row = 3;
            
            app.XLimListener = addlistener(app.UIAxes_Line, 'XLim', 'PostSet', @app.onXLimChanged);
            
            % --- 右侧 ---
            app.RightPanel = uipanel(app.MainLayout, 'Title', '节点信息');
            rgrid = uigridlayout(app.RightPanel, [3 1]);
            rgrid.RowHeight = {'1x', 35, 20};
            
            % [MODIFICATION] 添加 SelectionChangedFcn
            app.NodeTable = uitable(rgrid, 'ColumnName', {'Index', 'Amp'}, ...
                'RowName', 'numbered', ...
                'SelectionType', 'row', ...
                'Multiselect', 'on', ...
                'KeyPressFcn', @app.onTableKeyPress, ...
                'SelectionChangedFcn', @app.onTableSelectionChanged);
            
            app.BtnDeleteSelected = uibutton(rgrid, 'Text', '[删除选中节点]', 'FontColor', 'r', 'ButtonPushedFcn', @app.onBtnDeleteSelected);
            app.LblStatus = uilabel(rgrid, 'Text', '等待数据...', 'FontColor', 'b');
        end
    end
end










% classdef RFLabelingTool_index < matlab.apps.AppBase
%     % RFLabelingTool (Index Mode)   可正常运行版本，缺少联动功能。
%     % 1. [Mode Change] X轴完全基于点数(Index)，不再使用频率(MHz) 
%     % 2. [Save Format] 保存的标签第一列为坐标Index
%     % 3. [Logic] 移除了频率推断逻辑
% 
%     properties (Access = public)
%         UIFigure             matlab.ui.Figure
%         MainLayout           matlab.ui.container.GridLayout
% 
%         % --- 左侧 ---
%         LeftPanel            matlab.ui.container.Panel
%         LeftGrid             matlab.ui.container.GridLayout
% 
%         BtnSetSpecDir        matlab.ui.control.Button
%         LblSpecPath          matlab.ui.control.Label
%         ListSpec             matlab.ui.control.ListBox
% 
%         BtnSetFFTDir         matlab.ui.control.Button
%         LblFFTPath           matlab.ui.control.Label
%         ListFFT              matlab.ui.control.ListBox
% 
%         % 参数
%         ParamPanel           matlab.ui.container.Panel
%         ParamGrid            matlab.ui.container.GridLayout
%         EditPointCount       matlab.ui.control.NumericEditField
%         EditStepPct          matlab.ui.control.NumericEditField
%         BtnReload            matlab.ui.control.Button
% 
%         % --- 中间 ---
%         CenterPanel          matlab.ui.container.Panel
%         ToolbarGrid          matlab.ui.container.GridLayout
% 
%         BtnZoom              matlab.ui.control.Button
%         BtnPan               matlab.ui.control.Button
%         BtnRestore           matlab.ui.control.Button
%         BtnPrev              matlab.ui.control.Button
%         BtnNext              matlab.ui.control.Button
% 
%         BtnDraw              matlab.ui.control.Button
%         BtnToggleNodes       matlab.ui.control.Button 
%         BtnClearAll          matlab.ui.control.Button
%         BtnSave              matlab.ui.control.Button
% 
%         LblStatus            matlab.ui.control.Label
% 
%         UIAxes_Line          matlab.ui.control.UIAxes 
%         UIAxes_Image         matlab.ui.control.UIAxes 
% 
%         % --- 右侧 ---
%         RightPanel           matlab.ui.container.Panel
%         NodeTable            matlab.ui.control.Table
%         BtnDeleteSelected    matlab.ui.control.Button 
%     end
% 
%     properties (Access = private)
%         PathSpec = ''
%         PathFFT = ''
%         CurrentSpecFile = ''
%         CurrentFFTFile = ''
% 
%         % 数据缓存
%         DataSpecLine         
%         DataFFTMat           
%         DataXAxis            % 变量名逻辑上改为 XAxis (Index)
% 
%         % 视图
%         StartIdx = 1         
%         ViewWidth = 0        
% 
%         % 标注
%         AllNodesData = []    
% 
%         % 对象
%         PolylineObjs = images.roi.Polyline.empty 
%         StaticLines  = matlab.graphics.chart.primitive.Line.empty
% 
%         IsFullView = true 
%         IsDrawing = false 
% 
%         XLimListener
%     end
% 
%     methods (Access = public)
%         function app = RFLabelingTool_index
%             createUI(app);
%         end
%     end
% 
%     methods (Access = private)
% 
%         % =========================================================
%         % 1. 核心：自适应 Y 轴缩放
%         % =========================================================
%         function onXLimChanged(app, ~, ~)
%             if isempty(app.DataSpecLine) || isempty(app.DataXAxis), return; end
% 
%             xl = app.UIAxes_Line.XLim;
%             % 这里 xl(1) 和 xl(2) 现在是 Index 范围
%             mask = app.DataXAxis >= xl(1) & app.DataXAxis <= xl(2);
%             yVisible = app.DataSpecLine(mask);
% 
%             if isempty(yVisible), return; end
% 
%             yMin = min(yVisible);
%             yMax = max(yVisible);
%             rangeVal = yMax - yMin;
% 
%             if rangeVal < 1e-6, rangeVal = 1; end 
%             padding = rangeVal * 0.1; 
% 
%             app.UIAxes_Line.YLim = [yMin - padding, yMax + padding];
%         end
% 
%         % =========================================================
%         % 2. 文件与数据加载 (Modified for Index Mode)
%         % =========================================================
% 
%         function onSetSpecDir(app, ~, ~)
%             d = uigetdir(app.PathSpec, '选择 Spec 文件夹');
%             if d == 0, return; end
%             app.PathSpec = d;
%             app.LblSpecPath.Text = app.shortPath(d);
% 
%             files = dir(fullfile(d, '*.mat'));
%             app.ListSpec.Items = {files.name};
%             if ~isempty(files)
%                 app.ListSpec.Value = files(1).name;
%                 app.onSpecListSelected();
%             end
%         end
% 
%         function onSetFFTDir(app, ~, ~)
%             d = uigetdir(app.PathFFT, '选择 FFTMat 文件夹');
%             if d == 0, return; end
%             app.PathFFT = d;
%             app.LblFFTPath.Text = app.shortPath(d);
% 
%             files = dir(fullfile(d, '*.mat'));
%             app.ListFFT.Items = {files.name};
%             if ~isempty(app.ListSpec.Value)
%                 app.autoMatchFFT(app.ListSpec.Value);
%             end
%         end
% 
%         function onSpecListSelected(app, ~, ~)
%             val = app.ListSpec.Value;
%             if isempty(val), return; end
%             app.CurrentSpecFile = fullfile(app.PathSpec, val);
%             app.autoMatchFFT(val);
%             app.loadData();
%         end
% 
%         function onFFTListSelected(app, ~, ~)
%             val = app.ListFFT.Value;
%             if isempty(val), return; end
%             app.CurrentFFTFile = fullfile(app.PathFFT, val);
%             app.loadData();
%         end
% 
%         function autoMatchFFT(app, specName)
%             if isempty(app.PathFFT) || isempty(app.ListFFT.Items), return; end
%             tokens = regexp(specName, '^(\d+)_', 'tokens');
%             if isempty(tokens), return; end
%             targetID = tokens{1}{1};
% 
%             allItems = app.ListFFT.Items;
%             matchIdx = find(startsWith(allItems, [targetID '_']), 1);
%             if ~isempty(matchIdx)
%                 app.ListFFT.Value = allItems{matchIdx};
%                 app.CurrentFFTFile = fullfile(app.PathFFT, allItems{matchIdx});
%             end
%         end
% 
%         function loadData(app)
%             if isempty(app.CurrentSpecFile), return; end
%             app.LblStatus.Text = '正在加载(Index模式)...'; drawnow;
% 
%             try
%                 % --- A. Load Spec ---
%                 fileInfo = whos('-file', app.CurrentSpecFile);
%                 varNames = {fileInfo.name};
% 
%                 specData = struct();
% 
%                 if ismember('spec_line', varNames)
%                     tmp = load(app.CurrentSpecFile, 'spec_line');
%                     app.DataSpecLine = tmp.spec_line;
%                 elseif ismember('spec', varNames)
%                     tmp = load(app.CurrentSpecFile, 'spec');
%                     app.DataSpecLine = tmp.spec;
%                 else
%                     error('未找到 spec 或 spec_line 变量');
%                 end
% 
%                 % [MODIFICATION HERE] 强制使用索引作为 X 轴
%                 len = length(app.DataSpecLine);
%                 app.DataXAxis = 1:len; % 生成 1 到 N 的序列
% 
%                 totalPts = len;
%                 app.EditPointCount.Value = totalPts; 
%                 app.ViewWidth = totalPts; 
%                 app.StartIdx = 1;
% 
%                 % 4. 加载标签
%                 app.AllNodesData = [];
%                 if ismember('annotation', varNames)
%                     tmp = load(app.CurrentSpecFile, 'annotation');
%                     if ~isempty(tmp.annotation)
%                         rawAnno = tmp.annotation;
%                         if iscell(rawAnno)
%                             for k=1:length(rawAnno)
%                                 app.AllNodesData = [app.AllNodesData; rawAnno{k}]; 
%                             end
%                         else
%                             app.AllNodesData = rawAnno;
%                         end
%                         % 排序
%                         if ~isempty(app.AllNodesData)
%                             [~, sortI] = sort(app.AllNodesData(:,1));
%                             app.AllNodesData = app.AllNodesData(sortI, :);
%                         end
%                     end
%                 end
% 
%                 % --- B. Load FFT ---
%                 app.DataFFTMat = [];
%                 if ~isempty(app.CurrentFFTFile) && exist(app.CurrentFFTFile, 'file')
%                     try
%                         fftInfo = whos('-file', app.CurrentFFTFile);
%                         bestVar = '';
%                         maxSize = 0;
%                         for i=1:length(fftInfo)
%                             if fftInfo(i).bytes > maxSize && ~strcmp(fftInfo(i).name, 'app')
%                                 maxSize = fftInfo(i).bytes;
%                                 bestVar = fftInfo(i).name;
%                             end
%                         end
%                         if ~isempty(bestVar)
%                             tmp = load(app.CurrentFFTFile, bestVar);
%                             app.DataFFTMat = tmp.(bestVar);
%                         end
%                     catch
%                         fprintf('提示: FFT读取跳过。\n');
%                     end
%                 end
% 
%                 % --- C. Draw ---
%                 app.updatePlots();
% 
%                 app.LblStatus.Text = sprintf('就绪 [Total Points: %d]', len);
% 
%             catch ME
%                 uialert(app.UIFigure, ['文件读取错误: ' ME.message], 'Error');
%                 app.LblStatus.Text = '加载失败';
%             end
%         end
% 
%         % =========================================================
%         % 3. 绘图 (Index Mode)
%         % =========================================================
%         function updatePlots(app)
%             if isempty(app.DataSpecLine) || isempty(app.DataXAxis)
%                 return;
%             end
% 
%             sIdx = round(app.StartIdx);
%             winSize = round(app.EditPointCount.Value);
% 
%             if sIdx < 1, sIdx = 1; end
%             if winSize > length(app.DataSpecLine), winSize = length(app.DataSpecLine); end
%             eIdx = min(sIdx + winSize - 1, length(app.DataSpecLine));
%             idxRange = sIdx:eIdx;
% 
%             if isempty(idxRange), return; end
% 
%             xData = app.DataXAxis(idxRange); % 这里的 xData 就是 Index
%             yLine = app.DataSpecLine(idxRange);
% 
%             % --- 上图 ---
%             ax1 = app.UIAxes_Line;
%             cla(ax1); 
%             plot(ax1, xData, yLine, 'Color', [0 0.45 0.74], 'LineWidth', 0.6);
%             hold(ax1, 'on'); grid(ax1, 'on');
%             title(ax1, '数据波形 (点击 "标注" 开始)');
%             ylabel(ax1, '幅度');
%             % [MODIFICATION] Label改为 Index
%             xlabel(ax1, 'Point Index'); 
% 
%             % --- 标签 ---
%             app.PolylineObjs = images.roi.Polyline.empty;
%             app.StaticLines = matlab.graphics.chart.primitive.Line.empty;
%             allPoints = app.AllNodesData;
% 
%             if ~isempty(allPoints)
%                 if app.IsFullView
%                     h = drawpolyline(ax1, 'Position', allPoints, ...
%                         'Color', 'r', 'LineWidth', 1.0, 'MarkerSize', 3, 'Label', '');
%                     addlistener(h, 'ROIMoved', @app.onPolylineInteract);
%                     app.PolylineObjs(end+1) = h;
%                 else
%                     % 专注模式
%                     nTotal = size(allPoints, 1);
%                     nActive = 10;
%                     if nTotal <= nActive
%                         h = drawpolyline(ax1, 'Position', allPoints, ...
%                             'Color', 'r', 'LineWidth', 1.0, 'MarkerSize', 3, 'Label', '');
%                         addlistener(h, 'ROIMoved', @app.onPolylineInteract);
%                         app.PolylineObjs(end+1) = h;
%                     else
%                         cutIdx = nTotal - nActive + 1;
%                         staticPts = allPoints(1:cutIdx, :); 
%                         hL = plot(ax1, staticPts(:,1), staticPts(:,2), 'r-', 'LineWidth', 1.2);
%                         hL.Color = [1 0 0 0.6]; 
%                         app.StaticLines(end+1) = hL;
% 
%                         activePts = allPoints(cutIdx:end, :);
%                         hP = drawpolyline(ax1, 'Position', activePts, ...
%                             'Color', 'r', 'LineWidth', 1.0, 'MarkerSize', 3, 'Label', '');
%                         addlistener(hP, 'ROIMoved', @app.onPolylineInteract);
%                         app.PolylineObjs(end+1) = hP;
%                     end
%                 end
%             end
% 
%             app.updateTable();
%             app.updateToggleButton();
% 
%             % --- 下图 ---
%             ax2 = app.UIAxes_Image;
%             cla(ax2);
%             % [MODIFICATION] 范围是 Index
%             idxStart = xData(1); 
%             idxEnd = xData(end);
% 
%             if ~isempty(app.DataFFTMat)
%                 fftFull = app.DataFFTMat;
%                 [r, c] = size(fftFull);
%                 % 保证列数对应点数
%                 if c ~= length(app.DataXAxis) && r == length(app.DataXAxis)
%                     fftFull = fftFull';
%                 end
% 
%                 validIdx = idxRange(idxRange <= size(fftFull, 2));
%                 if ~isempty(validIdx)
%                     fftChunk = fftFull(:, validIdx);
%                     timeRows = size(fftChunk, 1);
% 
%                     % 单点保护
%                     iS = app.DataXAxis(validIdx(1));
%                     iE = app.DataXAxis(validIdx(end));
%                     if iS == iE, iE = iS + 0.5; end
% 
%                     % [MODIFICATION] imagesc 的 X 范围使用 Index
%                     imagesc(ax2, [iS, iE], [1, timeRows], fftChunk);
%                     colormap(ax2, 'parula'); ax2.YDir = 'reverse'; axis(ax2, 'xy'); 
%                     try clim(ax2, [prctile(fftChunk(:), 5), prctile(fftChunk(:), 99.5)]); catch; end
%                 end
%                 title(ax2, '时频参考 (Index aligned)');
%             else
%                 text(ax2, 0.5, 0.5, '无时频数据', 'HorizontalAlignment','center');
%                 title(ax2, 'No FFT');
%             end
% 
%             xlabel(ax2, 'Point Index'); ylabel(ax2, '时间');
% 
%             linkaxes([ax1, ax2], 'x');
%             xlim(ax1, [idxStart, idxEnd]);
%         end
% 
%         % =========================================================
%         % 4. 交互
%         % =========================================================
% 
%         function onParamChanged(app, ~, ~)
%             app.saveStateToMemory(); 
%             app.updatePlots();
%         end
% 
%         function onBtnToggleNodes(app, ~, ~)
%             app.saveStateToMemory();
%             app.IsFullView = ~app.IsFullView;
%             app.updatePlots();
%         end
% 
%         function updateToggleButton(app)
%             if app.IsFullView
%                 app.BtnToggleNodes.Text = '👀 专注模式 (隐藏旧点)';
%                 app.BtnToggleNodes.BackgroundColor = [0.96 0.96 0.96];
%                 app.BtnDeleteSelected.Enable = 'on';
%             else
%                 app.BtnToggleNodes.Text = '🔒 显示全部 (编辑模式)';
%                 app.BtnToggleNodes.BackgroundColor = [1 0.9 0.9];
%                 app.BtnDeleteSelected.Enable = 'on'; 
%             end
%         end
% 
%         function saveStateToMemory(app)
%             if isempty(app.PolylineObjs) && isempty(app.StaticLines) && isempty(app.AllNodesData)
%                 return;
%             end
% 
%             validMask = isvalid(app.PolylineObjs);
%             activeObjs = app.PolylineObjs(validMask);
% 
%             currentActivePts = [];
%             for k=1:length(activeObjs)
%                 currentActivePts = [currentActivePts; activeObjs(k).Position];
%             end
% 
%             if isempty(currentActivePts) && ~app.IsFullView && isempty(app.StaticLines)
%                return; 
%             end
% 
%             if app.IsFullView
%                 if ~isempty(activeObjs) || (isempty(activeObjs) && ~isempty(app.AllNodesData)) 
%                      app.AllNodesData = currentActivePts;
%                 end
%             else
%                 nTotal = size(app.AllNodesData, 1);
%                 nActive = 10;
%                 if nTotal > nActive
%                     cutIdx = nTotal - nActive + 1;
%                     staticPart = app.AllNodesData(1 : cutIdx-1, :);
%                     app.AllNodesData = [staticPart; currentActivePts];
%                 else
%                     app.AllNodesData = currentActivePts;
%                 end
%             end
% 
%             if ~isempty(app.AllNodesData)
%                 [~, sortI] = sort(app.AllNodesData(:,1));
%                 app.AllNodesData = app.AllNodesData(sortI, :);
%             end
%         end
% 
%         function onBtnDraw(app, ~, ~)
%             if isempty(app.DataSpecLine), return; end
% 
%             app.LblStatus.Text = '绘制中... (双击结束，Esc取消)';
%             h = drawpolyline(app.UIAxes_Line, 'Color', 'r', 'LineWidth', 1.0, 'MarkerSize', 3, 'Label', '');
% 
%             if ~isvalid(h)
%                 app.LblStatus.Text = '绘制取消'; return;
%             end
% 
%             newPts = h.Position;
%             % 这里的 newPts 第一列已经是 Index，因为 Axes 的 X 轴是 Index
%             delete(h);
% 
%             app.saveStateToMemory();
%             app.AllNodesData = [app.AllNodesData; newPts];
%             [~, sortI] = sort(app.AllNodesData(:,1));
%             app.AllNodesData = app.AllNodesData(sortI, :);
% 
%             app.updatePlots();
%             app.LblStatus.Text = '标注已添加';
%         end
% 
%         function onBtnDeleteSelected(app, ~, ~)
%             app.saveStateToMemory();
% 
%             visibleNodes = app.getVisibleNodes();
%             if isempty(visibleNodes), return; end
% 
%             selectedRows = app.NodeTable.Selection;
%             if isempty(selectedRows)
%                 uialert(app.UIFigure, '请先在表格选中要删除的行', '提示'); return;
%             end
% 
%             keepMask = true(size(visibleNodes, 1), 1);
%             keepMask(selectedRows) = false;
%             remainingVisible = visibleNodes(keepMask, :);
% 
%             if app.IsFullView
%                 app.AllNodesData = remainingVisible;
%             else
%                 nTotal = size(app.AllNodesData, 1);
%                 nActive = 10;
%                 if nTotal > nActive
%                     cutIdx = nTotal - nActive + 1;
%                     staticPart = app.AllNodesData(1 : cutIdx-1, :);
%                     app.AllNodesData = [staticPart; remainingVisible];
%                 else
%                     app.AllNodesData = remainingVisible;
%                 end
%             end
% 
%             app.updatePlots();
%             app.LblStatus.Text = sprintf('已删除 %d 个节点', length(selectedRows));
%         end
% 
%         function onTableKeyPress(app, ~, event)
%             if strcmp(event.Key, 'delete') || strcmp(event.Key, 'backspace')
%                 app.onBtnDeleteSelected();
%             end
%         end
% 
%         function onBtnClearAll(app, ~, ~)
%             if strcmp(uiconfirm(app.UIFigure, '确定清空所有？', '警告', 'Icon', 'warning'), 'OK')
%                 app.AllNodesData = [];
%                 app.updatePlots();
%                 app.LblStatus.Text = '已清空';
%             end
%         end
% 
%         function onPolylineInteract(app, ~, ~)
%             app.saveStateToMemory();
%             app.updateTable();
%         end
% 
%         function nodes = getVisibleNodes(app)
%             validMask = isvalid(app.PolylineObjs);
%             objs = app.PolylineObjs(validMask);
%             nodes = [];
%             for k=1:length(objs)
%                 nodes = [nodes; objs(k).Position];
%             end
%         end
% 
%         function updateTable(app)
%             nodes = app.getVisibleNodes();
%             if isempty(nodes)
%                 app.NodeTable.Data = {}; return;
%             end
% 
%             % [MODIFICATION] 直接使用节点的第一列作为 Index
%             % 为了显示美观，四舍五入到整数
%             idxs = round(nodes(:,1)); 
% 
%             t = table(idxs, nodes(:,2), 'VariableNames', {'Index', 'Amp'});
%             app.NodeTable.Data = t;
%         end
% 
%         function onPrev(app, ~, ~)
%             if isempty(app.DataSpecLine), return; end
%             app.saveStateToMemory();
%             step = round(app.EditPointCount.Value * (app.EditStepPct.Value/100));
%             app.StartIdx = max(1, app.StartIdx - step);
%             app.updatePlots();
%         end
% 
%         function onNext(app, ~, ~)
%             if isempty(app.DataSpecLine), return; end
%             app.saveStateToMemory();
%             step = round(app.EditPointCount.Value * (app.EditStepPct.Value/100));
%             app.StartIdx = min(length(app.DataSpecLine)-app.EditPointCount.Value+1, app.StartIdx + step);
%             app.updatePlots();
%         end
% 
%         function onBtnSave(app, ~, ~)
%             if isempty(app.CurrentSpecFile), return; end
%             app.saveStateToMemory();
% 
%             app.LblStatus.Text = '保存中...'; drawnow;
%             try
%                 % 只保存 annotation
%                 % [MODIFICATION] app.AllNodesData 第一列已经是 Index
%                 annotation = app.AllNodesData;
%                 save(app.CurrentSpecFile, 'annotation', '-append');
%                 app.LblStatus.Text = '保存成功';
%                 uialert(app.UIFigure, sprintf('已保存 %d 个节点 (Index格式)', size(annotation,1)), '成功');
%             catch ME
%                 uialert(app.UIFigure, ME.message, '保存失败');
%             end
%         end
% 
%         function onZoom(app,~,~), zoom(app.UIFigure,'on'); pan(app.UIFigure,'off'); end
%         function onPan(app,~,~), zoom(app.UIFigure,'off'); pan(app.UIFigure,'on'); end
%         function onRestore(app,~,~), zoom(app.UIFigure,'off'); pan(app.UIFigure,'off'); axis(app.UIAxes_Line,'auto'); app.updatePlots(); end
%         function s = shortPath(~, p), [~,n,e] = fileparts(p); s = ['...' filesep n e]; end
%     end
% 
%     % =========================================================
%     % 5. UI 布局
%     % =========================================================
%     methods (Access = private)
%         function createUI(app)
%             app.UIFigure = uifigure('Name', 'RF Labeling Tool (Index Mode)', 'Position', [100 100 1300 800]);
%             app.MainLayout = uigridlayout(app.UIFigure, [1 3]);
%             app.MainLayout.ColumnWidth = {260, '1x', 250};
% 
%             % --- 左侧 ---
%             app.LeftPanel = uipanel(app.MainLayout, 'Title', '数据源');
%             app.LeftGrid = uigridlayout(app.LeftPanel, [8 1]);
%             app.LeftGrid.RowHeight = {30, 20, 150, 30, 20, 150, 120, 10}; 
% 
%             app.BtnSetSpecDir = uibutton(app.LeftGrid, 'Text', '📂 1. Spec 文件夹', 'ButtonPushedFcn', @app.onSetSpecDir);
%             app.LblSpecPath = uilabel(app.LeftGrid, 'Text', '未选择', 'FontColor', [0.5 0.5 0.5]);
%             app.ListSpec = uilistbox(app.LeftGrid, 'ValueChangedFcn', @app.onSpecListSelected);
% 
%             app.BtnSetFFTDir = uibutton(app.LeftGrid, 'Text', '📂 2. FFTMat 文件夹', 'ButtonPushedFcn', @app.onSetFFTDir);
%             app.LblFFTPath = uilabel(app.LeftGrid, 'Text', '未选择', 'FontColor', [0.5 0.5 0.5]);
%             app.ListFFT = uilistbox(app.LeftGrid, 'ValueChangedFcn', @app.onFFTListSelected);
% 
%             % 参数
%             app.ParamPanel = uipanel(app.LeftGrid, 'Title', '视图参数');
%             app.ParamGrid = uigridlayout(app.ParamPanel, [3 2]);
%             app.ParamGrid.RowHeight = {'1x', '1x', '1x'}; 
%             uilabel(app.ParamGrid, 'Text', '窗口点数:');
%             app.EditPointCount = uieditfield(app.ParamGrid, 'numeric', 'Value', 4096, 'ValueChangedFcn', @app.onParamChanged);
%             uilabel(app.ParamGrid, 'Text', '翻页步进%:');
%             app.EditStepPct = uieditfield(app.ParamGrid, 'numeric', 'Value', 50, 'ValueChangedFcn', @app.onParamChanged);
%             app.BtnReload = uibutton(app.ParamGrid, 'Text', '刷新视图', 'ButtonPushedFcn', @(s,e) app.updatePlots());
%             app.BtnReload.Layout.Column = [1 2];
% 
%             % --- 中间 ---
%             app.CenterPanel = uipanel(app.MainLayout, 'BorderType', 'none');
%             cgrid = uigridlayout(app.CenterPanel, [3 1]);
%             cgrid.RowHeight = {40, '2x', '1x'};
% 
%             app.ToolbarGrid = uigridlayout(cgrid, [1 11]);
%             app.ToolbarGrid.Layout.Row = 1;
%             app.ToolbarGrid.ColumnWidth = {35,35,35, 10, 40,40, 10, 70, 100, 60, '1x'};
% 
%             app.BtnZoom = uibutton(app.ToolbarGrid, 'Text', '🔍', 'ButtonPushedFcn', @app.onZoom);
%             app.BtnPan = uibutton(app.ToolbarGrid, 'Text', '✋', 'ButtonPushedFcn', @app.onPan);
%             app.BtnRestore = uibutton(app.ToolbarGrid, 'Text', '🏠', 'ButtonPushedFcn', @app.onRestore);
%             uilabel(app.ToolbarGrid, 'Text', '|', 'HorizontalAlignment','center');
%             app.BtnPrev = uibutton(app.ToolbarGrid, 'Text', '< P', 'ButtonPushedFcn', @app.onPrev);
%             app.BtnNext = uibutton(app.ToolbarGrid, 'Text', 'N >', 'ButtonPushedFcn', @app.onNext);
%             uilabel(app.ToolbarGrid, 'Text', '|', 'HorizontalAlignment','center');
% 
%             app.BtnDraw = uibutton(app.ToolbarGrid, 'Text', '✏️ 标注', 'BackgroundColor', [1 0.9 0.6], 'ButtonPushedFcn', @app.onBtnDraw);
%             app.BtnToggleNodes = uibutton(app.ToolbarGrid, 'Text', '👀 隐藏节点', 'ButtonPushedFcn', @app.onBtnToggleNodes);
% 
%             app.BtnClearAll = uibutton(app.ToolbarGrid, 'Text', '清空', 'ButtonPushedFcn', @app.onBtnClearAll);
%             app.BtnSave = uibutton(app.ToolbarGrid, 'Text', '💾 保存', 'BackgroundColor', [0.6 0.8 1], 'ButtonPushedFcn', @app.onBtnSave);
% 
%             app.UIAxes_Line = uiaxes(cgrid); app.UIAxes_Line.Layout.Row = 2;
%             app.UIAxes_Image = uiaxes(cgrid); app.UIAxes_Image.Layout.Row = 3;
% 
%             app.XLimListener = addlistener(app.UIAxes_Line, 'XLim', 'PostSet', @app.onXLimChanged);
% 
%             % --- 右侧 ---
%             app.RightPanel = uipanel(app.MainLayout, 'Title', '节点信息');
%             rgrid = uigridlayout(app.RightPanel, [3 1]);
%             rgrid.RowHeight = {'1x', 35, 20};
% 
%             % [MODIFICATION] 修改表头
%             app.NodeTable = uitable(rgrid, 'ColumnName', {'Index', 'Amp'}, 'RowName', 'numbered', 'SelectionType', 'row', 'Multiselect', 'on', 'KeyPressFcn', @app.onTableKeyPress);
%             app.BtnDeleteSelected = uibutton(rgrid, 'Text', '[删除选中节点]', 'FontColor', 'r', 'ButtonPushedFcn', @app.onBtnDeleteSelected);
%             app.LblStatus = uilabel(rgrid, 'Text', '等待数据...', 'FontColor', 'b');
%         end
%     end
% end