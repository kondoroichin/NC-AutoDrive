local autopilot = {
    active = false,
    vehicle = nil,
    dest = nil,
    waypointBlip = nil
}

local radialMenuActive = false

-- ============================================================
-- ユーティリティ
-- ============================================================

local function Notify(msg, msgType, time)
    msgType = msgType or 'inform'
    time = time or 5000

    lib.notify({
        title = '自動運転',
        description = msg,
        type = msgType,
        duration = time
    })
end

local function DrawText3D(x, y, z, text)
    local onScreen, _x, _y = World3dToScreen2d(x, y, z)

    if onScreen then
        SetTextScale(0.35, 0.35)
        SetTextFont(0)
        SetTextProportional(1)
        SetTextColour(255, 255, 255, 215)
        SetTextEntry("STRING")
        SetTextCentre(1)
        AddTextComponentString(text)
        DrawText(_x, _y)

        local factor = (string.len(text)) / 280
        DrawRect(_x, _y + 0.015, 0.015 + factor, 0.03, 0, 0, 0, 120)
    end
end

local function GetWaypointCoords()
    local blip = GetFirstBlipInfoId(8)
    if not DoesBlipExist(blip) then
        return nil, nil
    end

    local coord = GetBlipInfoIdCoord(blip)
    return vector3(coord.x, coord.y, coord.z), blip
end

-- ============================================================
-- ラジアルメニュー管理
-- ============================================================

local function UpdateRadialMenu()
    lib.removeRadialItem('nc_autodrive')

    if autopilot.active then
        lib.addRadialItem({
            id = 'nc_autodrive',
            icon = 'circle-stop',
            label = '自動運転停止',
            onSelect = function()
                StopAutopilot('cancel')
            end
        })
    else
        lib.addRadialItem({
            id = 'nc_autodrive',
            icon = 'car',
            label = '自動運転',
            onSelect = function()
                StartAutopilot()
            end
        })
    end
end

local function ShowRadialMenu()
    if radialMenuActive then return end
    radialMenuActive = true
    UpdateRadialMenu()
end

local function HideRadialMenu()
    if not radialMenuActive then return end
    radialMenuActive = false
    lib.removeRadialItem('nc_autodrive')
end

-- ============================================================
-- 自動運転コア
-- ============================================================

function StopAutopilot(reason)
    if not autopilot.active then return end

    local ped = PlayerPedId()
    ClearPedTasks(ped)
    autopilot.active = false
    autopilot.vehicle = nil
    autopilot.dest = nil
    autopilot.waypointBlip = nil

    if reason == 'cancel' then
        Notify('自動運転をキャンセルしました。', 'error')
    elseif reason == 'arrived' then
        Notify('目的地付近に到着しました。自動運転を終了します。', 'success')
    elseif reason == 'invalid' then
        Notify('自動運転を停止しました。', 'error')
    end

    -- ラジアルメニューを更新（まだ車両内なら「開始」に戻す）
    local p = PlayerPedId()
    if IsPedInAnyVehicle(p, false) and GetPedInVehicleSeat(GetVehiclePedIsIn(p, false), -1) == p then
        UpdateRadialMenu()
    end
end

function StartAutopilot()
    if autopilot.active then
        Notify('すでに自動運転中です。Xキーでキャンセルできます。', 'error')
        return
    end

    local ped = PlayerPedId()
    if not IsPedInAnyVehicle(ped, false) then
        Notify('自動運転を使うには車両に乗ってください。', 'error')
        return
    end

    local veh = GetVehiclePedIsIn(ped, false)
    if GetPedInVehicleSeat(veh, -1) ~= ped then
        Notify('運転席に乗っている必要があります。', 'error')
        return
    end

    local dest, blip = GetWaypointCoords()
    if not dest then
        Notify('マップに目的地のマーカー（ウェイポイント）を設置してください。', 'error')
        return
    end

    local found, groundZ = GetGroundZFor_3dCoord(dest.x, dest.y, dest.z + 10.0, false)
    if found then
        dest = vector3(dest.x, dest.y, groundZ)
    end

    autopilot.active = true
    autopilot.vehicle = veh
    autopilot.dest = dest
    autopilot.waypointBlip = blip

    local speed = 150.0 / 3.6
    local drivingStyle = 1074528293 -- 赤信号無視

    TaskVehicleDriveToCoordLongrange(
        ped,
        veh,
        dest.x, dest.y, dest.z,
        speed,
        drivingStyle,
        5.0
    )

    SetDriveTaskDrivingStyle(ped, drivingStyle)
    SetDriveTaskMaxCruiseSpeed(ped, speed)
    Notify('自動運転を開始しました。Xキーでキャンセルできます。', 'success')

    -- ラジアルメニューを「停止」に切り替え
    UpdateRadialMenu()
end

-- ============================================================
-- コマンド登録
-- ============================================================

RegisterCommand('drive', function()
    StartAutopilot()
end, false)

-- ============================================================
-- 車両乗降検知 → ラジアルメニュー表示/非表示
-- ============================================================

CreateThread(function()
    local wasInDriverSeat = false

    while true do
        local ped = PlayerPedId()
        local inVehicle = IsPedInAnyVehicle(ped, false)
        local isDriver = false

        if inVehicle then
            local veh = GetVehiclePedIsIn(ped, false)
            isDriver = (GetPedInVehicleSeat(veh, -1) == ped)
        end

        if isDriver and not wasInDriverSeat then
            ShowRadialMenu()
        elseif not isDriver and wasInDriverSeat then
            HideRadialMenu()
        end

        wasInDriverSeat = isDriver
        Wait(500)
    end
end)

-- ============================================================
-- Xキーでキャンセル監視
-- ============================================================

CreateThread(function()
    while true do
        Wait(0)
        if autopilot.active then
            if IsControlJustPressed(0, 73) then
                StopAutopilot('cancel')
            end
        else
            Wait(250)
        end
    end
end)

-- ============================================================
-- 到着判定・状態監視
-- ============================================================

CreateThread(function()
    while true do
        if autopilot.active and autopilot.vehicle ~= nil and autopilot.dest ~= nil then
            local ped = PlayerPedId()

            if not IsPedInAnyVehicle(ped, false) or not DoesEntityExist(autopilot.vehicle)
                or GetPedInVehicleSeat(autopilot.vehicle, -1) ~= ped then
                StopAutopilot('invalid')
            else
                local vehCoords = GetEntityCoords(autopilot.vehicle)
                local dist = #(vehCoords - autopilot.dest)

                if dist < 15.0 or (autopilot.waypointBlip and not DoesBlipExist(autopilot.waypointBlip)) then
                    StopAutopilot('arrived')
                else
                    DrawText3D(vehCoords.x, vehCoords.y, vehCoords.z + 1.0, "~b~自動運転 ~w~中 (Xで停止)")
                end
            end
            Wait(0)
        else
            Wait(500)
        end
    end
end)
