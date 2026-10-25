-- Presentation-only dependency rules for native default-order editors.
-- Descriptor copies keep every engine parameter index/value intact. The native
-- renderer skips hasinfinitevalue before drawing both list entries and Add/Remove.
local ffi = require("ffi")
local C = ffi.C
-- Declare what this file calls; one pcall per line so a signature that another
-- GT file already declared cannot abort the rest.
for _, declaration in ipairs({
    "bool GetDefaultOrder(Order* result, uint64_t controllableid);",
    "bool GetPlannedDefaultOrder(Order* result, uint64_t controllableid);",
    "bool IsComponentClass(uint64_t componentid, const char* classname);",
}) do pcall(ffi.cdef, declaration) end
local menu = Helper.getMenu("MapMenu")
local P = Mods and Mods.GalaxyTrader and Mods.GalaxyTrader.OrderSettingsPolicy
local V = Mods and Mods.GalaxyTrader and Mods.GalaxyTrader.OrderSettingsValidation
if not menu or not P or not V then
    DebugError("[GT Order Settings] MapMenu or policy modules unavailable")
    return
end
local supported = P.supported
-- Saved global UI preference is published on load, settings changes and reset.
-- Until the initial publication arrives, use the same enabled default as MD.
local lastHelpSetting
local function settingHelpEnabled()
    local value=GT_PlayerBridge and GetNPCBlackboard(GT_PlayerBridge.GetPlayerBlackboardId(),"$GT_UI_ShowSettingHelp")
    local enabled=value==nil or value==true or value==1
    lastHelpSetting=enabled
    return enabled
end
RegisterEvent("gt.orderSettingsHelpChanged",function(_,value)
    local enabled=value==true or value==1
    if lastHelpSetting==nil or lastHelpSetting==enabled then return end
    lastHelpSetting=enabled
    -- The native refreshInfoFrame also refreshes the right instance.
    if menu.infoSubmenuObject then menu.refreshInfoFrame() end
end)
local lastRequest, requestToken, requestInstance = -100, 0, "left"
local cachedContext
local logged = {}
-- Swallowed failures fall back to "unknown" (fail open) but are logged once each.
local function warn(what, err)
    local line = "[GT Order Settings] " .. what .. ": " .. tostring(err)
    if logged[line] then return end
    logged[line] = true
    DebugError(line)
end
local unpack = table.unpack or unpack
local function pack(...) return {n=select("#", ...), ...} end
local function clone(t) local r={}; for k,v in pairs(t or {}) do r[k]=v end; return r end
-- Resolves numeric-string order-parameter values too (blacklist.lua's id64 only
-- ever sees cdata/number/LuaID), hence the ConvertStringTo64Bit attempt first.
local function id64(value)
    if value == nil or value == false then return 0 end
    if type(value) == "cdata" or type(value) == "number" then return value end
    local ok, id = pcall(ConvertStringTo64Bit, tostring(value))
    if ok and id and id ~= 0 then return id end
    return ConvertIDTo64Bit(value)
end
local function luaId(value) return ConvertStringToLuaID(tostring(id64(value))) end
local function key(value)
    local ok,id=pcall(id64,value)
    if not ok then warn("component key unresolved",id) end
    return ok and tostring(id) or tostring(value)
end
local function station(value)
    if value == nil or value == false or value == 0 or value == "0" then return {valid=false} end
    local ok,result=pcall(function()
        local id=id64(value)
        if not C.IsComponentClass(id,"station") then return {valid=false} end
        local owned,name,sector=GetComponentData(luaId(id),"isplayerowned","name","sectorid")
        return {valid=true,playerOwned=owned,name=name,sector=sector}
    end)
    if not ok then warn("station lookup failed",result) end
    return ok and result or nil
end
local function requestContext(instance)
    if not getElapsedTime or not AddUITriggeredEvent then return end
    local now=getElapsedTime()
    if now-lastRequest < 3 then return end
    lastRequest=now; requestToken=requestToken+1; requestInstance=instance or "left"
    AddUITriggeredEvent("GT_OrderSettings","RequestContext",requestToken)
end
local function contextFingerprint(ctx)
    if not ctx then return "" end
    local parts={tostring(ctx.minimumCargoPercent),tostring(ctx.globalDebugEnabled),tostring(ctx.playerFactionId)}
    for _,faction in ipairs(ctx.factions or {}) do
        parts[#parts+1]=tostring(faction.id).."|"..tostring(faction.name).."|"..tostring(faction.isPlayer)
    end
    return table.concat(parts,"\n")
end
RegisterEvent("gt.orderSettingsContext",function(_,token)
    if tonumber(token) ~= requestToken or not GT_PlayerBridge then return end
    local player=GT_PlayerBridge.GetPlayerBlackboardId()
    local factions=GetNPCBlackboard(player,"$GT_OrderSettingsFactions")
    local playerFaction=GetNPCBlackboard(player,"$GT_OrderSettingsPlayerFaction")
    local ctx={minimumCargoPercent=tonumber(GetNPCBlackboard(player,"$GT_OrderSettingsMinimumCargo")),
        globalDebugEnabled=GetNPCBlackboard(player,"$GT_OrderSettingsDebugEnabled")}
    if type(factions) == "string" and factions ~= "" then
        ctx.factions={}
        for _,entry in ipairs(GT_UI.split(factions,"@@")) do
            local parts=GT_UI.split(entry,"||")
            if parts[1] and parts[1] ~= "" then
                ctx.factions[#ctx.factions+1]={id=parts[1],name=parts[2] or parts[1],
                    eligibleCustomer=true,isPlayer=parts[1]==playerFaction}
            end
        end
        ctx.playerFactionId=playerFaction
    end
    -- Re-render only the requesting instance, and only when the data changed.
    local changed=contextFingerprint(ctx)~=contextFingerprint(cachedContext)
    cachedContext=ctx
    if changed and menu.infoSubmenuObject then
        if requestInstance=="right" then menu.refreshInfoFrame2() else menu.refreshInfoFrame() end
    end
end)
local function context(ship,instance)
    requestContext(instance)
    local ctx=clone(cachedContext)
    ctx.station=station; ctx.componentKey=key
    local ok,capital,capacity=pcall(function()
        local id=id64(ship)
        local capital=C.IsComponentClass(id,"ship_l") or C.IsComponentClass(id,"ship_xl")
        local storage=GetUnitStorageData(id)
        return capital,storage and storage.capacity
    end)
    if ok then ctx.isCapitalMiner=capital; ctx.unitCapacity=capacity
    else warn("ship capacity lookup failed",capital) end
    ctx.wareCategory=function(ware,home)
        if not home then return nil end
        local info=station(home)
        if not info or not info.valid then return nil end
        local ok,resources,pureResources,products,tradewares=pcall(GetComponentData,luaId(home),"allresources","pureresources","products","tradewares")
        if not ok then warn("home station ware lookup failed",resources) end
        if not ok or type(resources)~="table" or type(pureResources)~="table" or type(products)~="table" or type(tradewares)~="table" then return nil end
        local function has(list) for _,v in ipairs(list) do if v==ware then return true end end; return false end
        local resource,pure,product,trade=has(resources),has(pureResources),has(products),has(tradewares)
        return {known=resource or product or trade,resource=pure,intermediate=product or (resource and not pure),tradeware=trade,name=tostring(ware)}
    end
    return ctx
end
local function readOrder(ship,kind)
    local buf=ffi.new("Order")
    local found=kind=="planneddefault" and C.GetPlannedDefaultOrder(buf,id64(ship))
    if kind~="planneddefault" then found=C.GetDefaultOrder(buf,id64(ship)) end
    if not found then return nil end
    return {orderdef=ffi.string(buf.orderdef),params=GetOrderParams(luaId(ship),kind)}
end
local function inheritedOrder(ship,order)
    if order.orderdef~="GalaxyTraderMK3" and order.orderdef~="GalaxyTraderMK4Supply" then return nil end
    local ok,parent=pcall(GetCommander,luaId(ship))
    if not ok then warn("commander lookup failed",parent) end
    if not ok or not parent or id64(parent)==0 or not C.IsComponentClass(id64(parent),"ship") then return nil end
    -- Contract: GENERAL SETTINGS presentation. Runtime inheritance of these
    -- fields is per-field from the immediate commander; walking ancestors or
    -- replacing the whole order loses local fallback values. (The faction filter
    -- deliberately differs: it uses the chain owner, see inheritedOwner in
    -- gt_mk3_faction_blacklist.lua.)
    local candidate=readOrder(parent,"default")
    if candidate and candidate.orderdef==order.orderdef then return candidate,parent end
    return nil,parent
end
local function evaluate(ship,order,instance)
    local ctx=context(ship,instance)
    local presentation=P.evaluate(order,ctx)
    local effective,owner=inheritedOrder(ship,order)
    local findings=V.evaluate(order,ctx)
    if owner then
        local parentPresentation=effective and P.evaluate(effective,ctx)
        -- Keep a dormant local preference repairable when its parent dependency
        -- differs. Hiding is safe only when both displayed and inherited modes agree.
        for name in pairs(presentation.hidden) do
            if not parentPresentation or not parentPresentation.hidden[name] then presentation.hidden[name]=nil end
        end
        local name=GetComponentData(luaId(owner),"name") or tostring(owner)
        presentation.notes[#presentation.notes+1]=P.text(33201,name)
        for _,finding in ipairs(findings) do finding.message=P.text(33202,finding.message) end
    end
    return presentation,findings
end
local function decorate(params,presentation)
    local copies={}
    for i,param in ipairs(params) do
        local copy=clone(param)
        if presentation.hidden[param.name] then copy.hasinfinitevalue=true end
        if presentation.labels[param.name] then copy.text=presentation.labels[param.name] end
        copies[i]=copy
    end
    return copies
end
local function addText(ftable,addRow,titlerow,text,severity)
    local row=addRow(ftable,{"gt_settings_note"},{})
    row[2]:setColSpan(11):createText(text,{wordwrap=true,color=Color[severity=="error" and "text_error" or severity=="warning" and "text_warning" or "text_normal"]})
    titlerow[1].properties.helpOverlayHeight=(titlerow[1].properties.helpOverlayHeight or 0)+row:getHeight()+Helper.borderSize
end
local function helpTooltip(cell, text)
    if not text or text=="" then return end
    local existing=cell.properties.mouseOverText
    local function combine(old)
        return old and old~="" and old~=text and (old.."\n"..text) or text
    end
    cell.properties.mouseOverText=type(existing)=="function" and function(...) return combine(existing(...)) end or combine(existing)
end
-- The faction-filter button tooltip explains local vs inherited editing: it is setting help.
local function applyFactionRowHelp(row, enabled)
    local text=row[5].properties.mouseOverText
    if enabled then
        helpTooltip(row[2],text)
    else
        row[5].properties.mouseOverText=nil
    end
end
-- Assist's faction row is drawn outside render (gt_mk3_faction_blacklist.lua).
Mods.GalaxyTrader.ApplyFactionRowHelp=function(row) applyFactionRowHelp(row,settingHelpEnabled()) end
local function render(original,kind,ftable,mode,titlerow,instance,...)
    local data=menu.infoTableData and menu.infoTableData[instance]
    local order=data and data[kind=="default" and "defaultorder" or "planneddefaultorder"]
    if not order or not supported[order.orderdef] then return original(ftable,mode,titlerow,instance,...) end
    local showSettingHelp=settingHelpEnabled()
    local ship=menu.infoSubmenuObject
    local originalGet,originalAdd=GetOrderParams,ftable.addRow
    local previousRendering=menu.gtOrderSettingsRendering
    local rawParams=order.params
    local presentation,findings
    local rows={}
    local function refresh(params)
        rawParams=params
        local view=clone(order); view.params=params
        presentation,findings=evaluate(ship,view,instance)
        return decorate(params,presentation)
    end
    local decorated=refresh(originalGet(luaId(ship),kind))
    GetOrderParams=function(object,which,...)
        local params=originalGet(object,which,...)
        if key(object)==key(ship) and which==kind then return refresh(params) end
        return params
    end
    menu.gtOrderSettingsRendering=true
    ftable.addRow=function(self,rowdata,...)
        local index=type(rowdata)=="table" and (rowdata[1]==kind and rowdata[2] or rowdata[3]=="new" and rowdata[2])
        if type(rowdata)=="table" and rowdata[1]=="defaultbuttons" then
            if Mods.GalaxyTrader.AddFactionFilterRow then
                local row=Mods.GalaxyTrader.AddFactionFilterRow(ftable,kind,instance,order)
                if row then
                    titlerow[1].properties.helpOverlayHeight=titlerow[1].properties.helpOverlayHeight+row:getHeight()+Helper.borderSize
                    applyFactionRowHelp(row,showSettingHelp)
                end
            end
            for _,note in ipairs(presentation.notes or {}) do addText(ftable,originalAdd,titlerow,note) end
            for _,finding in ipairs(findings or {}) do addText(ftable,originalAdd,titlerow,finding.message,finding.severity) end
        end
        local row=originalAdd(self,rowdata,...)
        if type(rowdata)=="table" then
            if index and rawParams[index] then
                rows[#rows+1]={row=row,name=rawParams[index].name,listIndex=rowdata[1]==kind and rowdata[3] or nil,
                    isListButton=rowdata[3]=="new"}
            end
        end
        return row
    end
    order.params=decorated
    local result=pack(pcall(original,ftable,mode,titlerow,instance,...))
    GetOrderParams=originalGet; ftable.addRow=originalAdd
    order.params=rawParams; menu.gtOrderSettingsRendering=previousRendering
    if not result[1] then error(result[2],0) end
    for _,entry in ipairs(rows) do
        -- Native ware-list buttons use a generic caption regardless of param.text.
        -- Keep the existing widget and handler so editing still follows native planning.
        if order.orderdef=="GalaxyTraderMK3" and entry.name=="prioritywares" and entry.isListButton then
            entry.row[2]:setText("  "..P.text(33041),{halign="center"})
        end
        local tip=showSettingHelp and presentation.tips[entry.name] or nil
        local entryTips=presentation.entryTips and presentation.entryTips[entry.name]
        local entryTip=entryTips and entryTips[entry.listIndex]
        if entryTip then tip=tip and (tip.."\n"..entryTip) or entryTip end
        local conflicts={}
        for _,finding in ipairs(findings) do
            for _,item in ipairs(finding.entries or {}) do
                if item.param==entry.name and item.index==entry.listIndex then
                    conflicts[#conflicts+1]=item.message
                end
            end
        end
        if #conflicts>0 then
            local explanation=table.concat(conflicts,"\n")
            tip=tip and (tip.."\n"..explanation) or explanation
            entry.row[1]:createText("!",{color=Color["text_warning"],mouseOverText=explanation})
        end
        if tip then
            helpTooltip(entry.row[2],tip)
            if not entry.isListButton then helpTooltip(entry.row[5],tip) end
        end
    end
    return unpack(result,2,result.n)
end
local originalDefault,originalPlanned=menu.displayDefaultBehaviour,menu.displayPlannedDefaultBehaviour
function menu.displayDefaultBehaviour(...) return render(originalDefault,"default",...) end
function menu.displayPlannedDefaultBehaviour(...) return render(originalPlanned,"planneddefault",...) end

local function canConfirm(instance)
    local persistent=menu.infoTablePersistentData and menu.infoTablePersistentData[instance]
    if persistent and persistent.planneddefaultorderloop then return true end
    local order=readOrder(menu.infoSubmenuObject,"planneddefault")
    if not order or not supported[order.orderdef] then return true end
    local _,findings=evaluate(menu.infoSubmenuObject,order,instance)
    for _,finding in ipairs(findings) do if finding.severity=="error" then return false end end
    return true
end
local originalActive=menu.buttonConfirmPlannedDefaultOrderActive
function menu.buttonConfirmPlannedDefaultOrderActive(instance,...)
    if not canConfirm(instance) then return false end
    return originalActive(instance,...)
end
local originalConfirm=menu.buttonDefaultOrderConfirm
function menu.buttonDefaultOrderConfirm(instance,...)
    if not canConfirm(instance) then menu.refreshInfoFrame(); return end
    return originalConfirm(instance,...)
end

-- Filter new miner targets in the native object picker. Existing conflicts stay
-- editable and receive an explanation; clearing a selection is always allowed.
local function selectionAllowed(ship,kind,index,value)
    if kind~="default" and kind~="planneddefault" then return true end
    local order=readOrder(ship,kind)
    local param=order and order.params[index]
    if not param or not P.selectionAllowed then return true end
    return P.selectionAllowed(order,param.name,value,{station=station,componentKey=key})
end
local originalCheck=menu.checkForOrderParamObject
if originalCheck then
    function menu.checkForOrderParamObject(component,...)
        if not originalCheck(component,...) then return false end
        local mode=menu.modeparam or {}
        return selectionAllowed(mode[4],mode[5],mode[6],component)
    end
end
local originalSet=menu.setOrderParamFromMode
if originalSet then
    function menu.setOrderParamFromMode(ship,kind,param,index,value,instance,...)
        if not selectionAllowed(ship,kind,param,value) then return end
        return originalSet(ship,kind,param,index,value,instance,...)
    end
end
