if TheNet:IsDedicated() then return end

-- 给冰冰羊添加彩色昵称！RGB可以提升50%的实力(雾)
local Widget = require "widgets/widget"
local Text = require "widgets/text"
local UIAnim = require "widgets/uianim"
local FONT_SIZE = 36

table.insert(Assets, Asset("ANIM", "anim/bbgoatnickname_soft.zip"))
table.insert(Assets, Asset("ANIM", "anim/bbgoatnickname_soft_tail.zip"))

local BBGoatNickname = Class(Widget, function(self, target)
    Widget._ctor(self, "BBGoatNickname")
    self.target = target
    self:SetScaleMode(SCALEMODE_NONE)
    self:SetClickable(false)

    local measure = self:AddChild(Text(CHATFONT, FONT_SIZE, "冰冰羊"))
    local width = measure:GetRegionSize()
    measure:Kill()

    for _, build in ipairs({ "bbgoatnickname_soft", "bbgoatnickname_soft_tail" }) do
        local animation = self:AddChild(UIAnim())
        animation:SetClickable(false)
        animation:SetScale(width / 171)
        local animstate = animation:GetAnimState()
        animstate:SetBank(build)
        animstate:SetBuild(build)
        animstate:PlayAnimation("loop", true)
    end

    self:StartUpdating()
    self:OnUpdate()
end)

function BBGoatNickname:OnUpdate()
    local target = self.target

    -- 隐藏其它显示昵称模组添加的文字
    if target.Label ~= nil then
        target.Label:Enable(false)
    end
    if target.mmdx_randomcolor_task ~= nil then
        target.mmdx_randomcolor_task:Cancel()
    end
    if target.ShowNickname ~= nil and target.ShowNickname.shown then
        target.ShowNickname:Hide()
        target.ShowNickname.shown = false
    end

    if not target.entity:IsVisible() then
        self:Hide()
        return
    end
    self:Show()

    local x, y, z = target.Transform:GetWorldPosition()
    local screen_x, screen_y = TheSim:GetScreenPos(x, y + 2.4, z) -- 保持原昵称离地 2.4 米的高度
    self:SetPosition(screen_x, screen_y)
end

AddClassPostConstruct("widgets/controls", function(self)
    local nickname
    local function AddNickname(_, player)
        if player.userid ~= "KU_pvwb-aTV" then return end
        if nickname ~= nil then
            -- 玩家先加入 AllPlayers，playerentered 在后续 tick 才发送
            -- HUD 初次扫描可能已为该实体创建昵称，收到入场事件时无需重建
            if nickname.target == player then return end
            nickname:Kill()
        end
        nickname = self:AddChild(BBGoatNickname(player))
        nickname:MoveToBack()
    end

    self.inst:ListenForEvent("playerentered", AddNickname, TheWorld)
    self.inst:ListenForEvent("playerexited", function(_, player)
        if nickname ~= nil and nickname.target == player then
            nickname:Kill()
            nickname = nil
        end
    end, TheWorld)
    -- 兼顾 HUD 创建前已在视野内的玩家和之后进入视野的玩家
    for _, player in ipairs(AllPlayers) do
        AddNickname(nil, player)
    end
end)