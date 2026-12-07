-- 本文件更新时间：2026年12月7日
local MOD_util = {}

local allplayerfn = {}
local allplayerfn_once = {}

---@param fn fun(world: TheWorld, player: ThePlayer): nil 
---@param onlyonce boolean|nil 本局游戏只运行一次？即使换人也不重新触发
function MOD_util:AddPlayerPostInit(fn, onlyonce) -- 好处是不用官方的any接口，其它玩家不会触发PlayerPostInit
    if onlyonce then
        allplayerfn_once[fn] = true
    else
        allplayerfn[fn] = true
    end
end

AddPrefabPostInit("world", function(world)
    local a = true
    world:ListenForEvent("playeractivated", function(self, data)
        if a then
            a = false
            for fn in pairs(allplayerfn_once) do
                fn(self, data)
            end
        end
        for fn in pairs(allplayerfn) do
            fn(self, data)
        end
    end)
end)

---@param modname string 模组ID
---@param config_name string 配置名称
---@param new_config any 新值
---@param client_config boolean|nil 客户端配置
function MOD_util:ChangeModConfig(modname, config_name, new_config, client_config) -- 修改某个模组的某个配置项
    local modconfig = GLOBAL.KnownModIndex:LoadModConfigurationOptions(modname, client_config)
    for _, config_option in pairs (modconfig) do
        if config_option.name == config_name then
            config_option.saved = new_config
        end
    end
    KnownModIndex:SaveConfigurationOptions(function() end, modname, modconfig, client_config)
end

-- 记录需要加载的第三方Assets
local RegisterModAssetsFns = rawget(_G, "BBGoatRegisterModAssetsFns")
if not RegisterModAssetsFns then
    RegisterModAssetsFns = {}
    _G.BBGoatRegisterModAssetsFns = RegisterModAssetsFns -- 设置在全局环境以便从其它地方访问(如果你想复制我的代码，请不要修改这个变量名)

    local OldStart = _G.Start
    _G.Start = function(...)
        for i,v in ipairs(RegisterModAssetsFns) do
            v()
        end
        OldStart(...)
    end

    local OldRegisterPrefabs = _G.ModManager.RegisterPrefabs
    _G.ModManager.RegisterPrefabs = function(...)
        OldRegisterPrefabs(...)
        for i,v in ipairs(RegisterModAssetsFns) do
            v()
        end
    end
end

-- 判断Assets是否有效
local function IsValidAssets(modname, assets)
    if not KnownModIndex:GetModInfo(modname) then
        return false
    end
    for i, asset in ipairs(assets) do
        if not asset or not asset.type or not asset.file then
            return false
        end
        if not kleifileexists(_G.MODS_ROOT .. modname .. "/" .. asset.file) then
            return false
        end
    end
    return true
end

--- @param modname string 模组ID
--- @param assets table 需要加载的资源表
function MOD_util:RegisterOtherModAssets(modname, assets) -- 加载指定模组的指定Assets
    if not IsValidAssets(modname, assets) then
        self:Warning("[MOD_util:RegisterOtherModAssets] 尝试加载的Assets无效，目标modname = " .. tostring(modname), 3)
        return
    end
    table.insert(RegisterModAssetsFns, function()
        -- RegisterSinglePrefab 会改写 asset.file 每次注册都使用新的 Asset 对象
        local prefab_assets = {}
        for i, asset in ipairs(assets) do
            prefab_assets[i] = _G.Asset(asset.type, asset.file, asset.param)
        end
        local pref = _G.Prefab("MOD_"..modname, nil, prefab_assets, {}, true)
        pref.search_asset_first_path = _G.MODS_ROOT .. modname.. "/"
        _G.RegisterSinglePrefab(pref)

        TheSim:LoadPrefabs({pref.name})
        if not table.contains(_G.ModManager.loadedprefabs, pref.name) then -- 防止重复添加
            table.insert(_G.ModManager.loadedprefabs, pref.name)
        end
    end)
end

--- @param str any 需要打印的内容
--- @param level number|nil
function MOD_util:Warning(str, level)
    local info = debug.getinfo(level or 2)
    local filename, line = info.source or "???", info.currentline or "???"
    print("[警告] " .. tostring(str) .. "\n本函数调用于 " .. tostring(filename) .. ":" .. tostring(line))
end

function MOD_util:DoTaskInTime(time, fn)
    self.bbgoat_instance = self.bbgoat_instance or CreateEntity("bbgoat_instance")
    return self.bbgoat_instance:DoTaskInTime(time, fn)
end

---@param widget table 已挂载到 Screen 子树并完成缩放设置的控件
---@param options table position 为可移动区域中 0~1 的位置百分比，bounds 为未缩放的边界表或返回 xmin, ymin, xmax, ymax 的函数，padding 为像素间距，onsave 接收位置百分比
---@return table binding 提供 SetPosition、ClampPosition、Stop 和 Unregister，同一控件注册一次
function MOD_util:RegisterRightMouseDrag(widget, options) -- 使用可移动区域的百分比统一定位和保存
    local binding = {}
    local padding = options.padding or 8
    local screen = widget:GetParentScreen()
    local position_x, position_y = options.position.x, options.position.y
    local movehandler, mousehandler
    local hover_offset
    local old_OnMouseButton = widget.OnMouseButton
    local old_OnGainFocus = widget.OnGainFocus
    local old_OnShow = widget.OnShow
    local old_OnHide = widget.OnHide
    local old_Kill = widget.Kill

    -- 与原版滚动条一样，通过局部位移和屏幕位移取得实际缩放
    local function GetCoordinates(target)
        local pos = target:GetPosition()
        local world_pos = target:GetWorldPosition()
        target:SetPosition(pos.x + 1, pos.y + 1, pos.z)
        local offset_pos = target:GetWorldPosition()
        target:SetPosition(pos)
        local sx, sy = offset_pos.x - world_pos.x, offset_pos.y - world_pos.y
        local local_sx, local_sy = target:GetLooseScale()
        return pos, world_pos, Vector3(sx * local_sx, sy * local_sy, 1), sx, sy
    end

    local function SetScreenPosition(target, x, y)
        local pos, world_pos, _, sx, sy = GetCoordinates(target)
        target:SetPosition(pos.x + (x - world_pos.x) / sx, pos.y + (y - world_pos.y) / sy, pos.z)
    end

    local function GetAxisPosition(value, lower, upper)
        if lower > upper then
            return (lower + upper) / 2 -- 控件大于可用视口时居中
        end
        return lower + value * (upper - lower)
    end

    -- 拖动时从屏幕坐标更新百分比，其余刷新只按百分比重绘
    local function UpdatePosition(mouse_x, mouse_y)
        local xmin, ymin, xmax, ymax
        if type(options.bounds) == "function" then
            xmin, ymin, xmax, ymax = options.bounds(widget)
        else
            xmin, ymin, xmax, ymax = unpack(options.bounds)
        end
        local pos, world_pos, scale, sx, sy = GetCoordinates(widget)
        local width, height = TheSim:GetScreenSize()
        local left, right = padding - xmin * scale.x, width - padding - xmax * scale.x
        local bottom, top = padding - ymin * scale.y, height - padding - ymax * scale.y
        if mouse_x then
            -- 暂时容不下控件的轴保留原比例，窗口放大后恢复
            if right > left then
                position_x = math.clamp((mouse_x - left) / (right - left), 0, 1)
            end
            if top > bottom then
                position_y = math.clamp((mouse_y - bottom) / (top - bottom), 0, 1)
            end
        end
        local world_x = GetAxisPosition(position_x, left, right)
        local world_y = GetAxisPosition(position_y, bottom, top)
        widget:SetPosition(pos.x + (world_x - world_pos.x) / sx, pos.y + (world_y - world_pos.y) / sy, pos.z)
        return { x = position_x, y = position_y }
    end

    ---@param x number 从左到右为 0~1
    ---@param y number 从下到上为 0~1
    function binding:SetPosition(x, y)
        position_x, position_y = math.clamp(x, 0, 1), math.clamp(y, 0, 1)
        return UpdatePosition()
    end

    function binding:ClampPosition()
        return UpdatePosition()
    end

    local function HideHoverText()
        if widget.hovertext_root then
            widget.hovertext_root:Hide()
        end
    end

    local function FinishDrag(released)
        if not movehandler then return end
        movehandler:Remove()
        mousehandler:Remove()
        movehandler, mousehandler = nil, nil

        HideHoverText()
        if released and widget:IsVisible() then
            local position = binding:ClampPosition()
            if widget.focus and widget.hovertext_root and hover_offset then
                local world_pos = widget:GetWorldPosition()
                SetScreenPosition(widget.hovertext_root, world_pos.x + hover_offset.x, world_pos.y + hover_offset.y)
                widget.hovertext_root:Show()
            end
            if options.onsave then
                options.onsave(widget, position)
            end
        end
        hover_offset = nil
    end

    function binding:Stop()
        FinishDrag(false)
    end

    widget.OnMouseButton = function(_self, button, down, x, y)
        if button == MOUSEBUTTON_RIGHT and _self:IsEnabled() and _self:IsVisible() then
            if down and not movehandler then
                binding:ClampPosition()
                local world_pos = _self:GetWorldPosition()
                local grab_x, grab_y = world_pos.x - x, world_pos.y - y
                if _self.hovertext_root then
                    hover_offset = _self.hovertext_root:GetWorldPosition() - world_pos
                end
                HideHoverText()

                movehandler = TheInput:AddMoveHandler(function(mouse_x, mouse_y)
                    if not _self:IsVisible() then
                        binding:Stop()
                        return
                    end
                    UpdatePosition(mouse_x + grab_x, mouse_y + grab_y)
                end)
                -- 鼠标离开被边界挡住的控件后，仍由全局处理器接收右键释放
                mousehandler = TheInput:AddMouseButtonHandler(function(mouse_button, mouse_down, mouse_x, mouse_y)
                    if mouse_button == MOUSEBUTTON_RIGHT and not mouse_down then
                        if _self:IsVisible() then
                            UpdatePosition(mouse_x + grab_x, mouse_y + grab_y)
                        end
                        FinishDrag(true)
                    end
                end)
            end
            return true
        end
        return old_OnMouseButton(_self, button, down, x, y)
    end

    widget.OnGainFocus = function(_self, ...)
        old_OnGainFocus(_self, ...)
        if movehandler then
            HideHoverText()
        end
    end

    widget.OnShow = function(_self, ...)
        old_OnShow(_self, ...)
        binding:ClampPosition()
    end

    widget.OnHide = function(_self, ...)
        binding:Stop()
        HideHoverText()
        return old_OnHide(_self, ...)
    end

    local function RefreshPosition()
        binding:ClampPosition()
    end
    widget.inst:ListenForEvent("refreshhudsize", RefreshPosition, screen.inst)

    function binding:Unregister()
        self:Stop()
        widget.inst:RemoveEventCallback("refreshhudsize", RefreshPosition, screen.inst)
        widget.OnMouseButton = old_OnMouseButton
        widget.OnGainFocus = old_OnGainFocus
        widget.OnShow = old_OnShow
        widget.OnHide = old_OnHide
        widget.Kill = old_Kill
    end

    widget.Kill = function(_self, ...)
        binding:Unregister()
        return old_Kill(_self, ...)
    end

    binding:SetPosition(position_x, position_y)
    return binding
end

-- 添加用户命令
function MOD_util:AddUserCommand(command_string, params_table, client_command_fn, paramsoptional)
    local command_data = {
        menusort = 1,
        name = command_string,
        prettyname = nil,
        desc = nil,
        emote = true,
        permission = COMMAND_PERMISSION.USER,
        slash = true,
        usermenu = false,
        servermenu = false,
        params = params_table,
        paramsoptional = paramsoptional,
        localfn = client_command_fn
    }
    AddUserCommand(command_data.name, command_data)
end

---@param fn function
---@return string
---@return integer
function MOD_util:GetFnInfo(fn) -- 获取函数是在哪里定义的
    if type(fn) ~= "function" then self:Warning("MOD_util:GetFnInfo 输入的参数不是函数，而是" .. type(fn), 3) return end
    local info = debug.getinfo(fn, "S")
    return info.source, info.linedefined
end

-- 检查模组信息..防人之心不可无，希望我永远用不到
--[[
function MOD_util:DoCrash()
	local inst = CreateEntity()
	inst.entity:AddTransform()
	inst.entity:SetParent(inst.entity)
end

function MOD_util:CheckReallyTime(finaltime)
	--示例 20260626 y+m+d
	if finaltime < tonumber(os.date("%Y%m%d")) then
		MOD_util:DoCrash()
	end
end

local wannacheck = true
local authorname = "冰冰羊"
function MOD_util:CheckAuthor(_env)
	local info = _env and _env.modinfo or env and env.modinfo
	local author = info and info.author
	if author ~= authorname and not string.find(author, authorname) then
		local randomtime = math.random(3, 10)
		self:DoTaskInTime(randomtime, self.DoCrash)
	end
end

function MOD_util:CheckModName(checkname, _env)
	local modname = _env and _env.modname or env and env.modname
	if modname ~= checkname and not string.find(modname, checkname) then
		local randomtime = math.random(3, 10)
		self:DoTaskInTime(randomtime, self.DoCrash)
	end
end]]

return MOD_util