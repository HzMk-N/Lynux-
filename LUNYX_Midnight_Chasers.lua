--[[
    LUNYX | Midnight Chasers Edition
    Rebuilt from the user-provided Midnight Chasers v2.lua source.

    Notes:
    - Uses the official WindUI library loader.
    - Gameplay logic is kept in this file; no extra remote script is downloaded.
    - Intended for the Midnight Chasers experience matching the source structure.
    - Some game-side RemoteEvents/attributes can change; if so, Auto Race may need updating.
]]

--// Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer

--// WindUI (official repository)
local WindUI
local loaded, result = pcall(function()
    return loadstring(game:HttpGet(
        "https://raw.githubusercontent.com/Footagesus/WindUI/main/dist/main.lua"
    ))()
end)

if not loaded or not result then
    warn("[LUNYX] WindUI could not be loaded:", result)
    return
end
WindUI = result

--// State
local State = {
    AutoRace = false,
    AutoFarm = false,
    VehicleNoclip = false,
    PlayerNoclip = false,
    Fly = false,
    WalkSpeed = 16,
    RaceSpeed = 240,
    FlySpeed = 5,
}

local Connections = {}
local VehicleCollision = {}
local PlayerCollision = {}
local FlyObjects = nil
local FlyConnection = nil
local RaceToken = 0
local FarmToken = 0

local function notify(title, content)
    pcall(function()
        WindUI:Notify({
            Title = title,
            Content = content,
            Duration = 3,
        })
    end)
end

local function getCharacter()
    return LocalPlayer.Character
end

local function getHumanoid()
    local character = getCharacter()
    return character and character:FindFirstChildOfClass("Humanoid")
end

local function getRoot()
    local character = getCharacter()
    return character and character:FindFirstChild("HumanoidRootPart")
end

local function getSeatedVehicle()
    local humanoid = getHumanoid()
    if not humanoid or not humanoid.SeatPart then
        return nil
    end
    return humanoid.SeatPart:FindFirstAncestorWhichIsA("Model")
end

local function getVehicleRoot(vehicle)
    if not vehicle then return nil end
    return vehicle.PrimaryPart
        or vehicle:FindFirstChild("Body")
        or vehicle:FindFirstChildWhichIsA("BasePart", true)
end

local function restoreCollision(bucket)
    for part, oldValue in pairs(bucket) do
        if part and part.Parent then
            pcall(function()
                part.CanCollide = oldValue
            end)
        end
        bucket[part] = nil
    end
end

local function setNoCollision(part, bucket)
    if not part or not part:IsA("BasePart") then return end
    if bucket[part] == nil then
        bucket[part] = part.CanCollide
    end
    part.CanCollide = false
end

--// Collision helper: disable nearby barriers and parts in front of the vehicle.
local function updateVehicleNoclip()
    if not State.VehicleNoclip then
        restoreCollision(VehicleCollision)
        return
    end

    local vehicle = getSeatedVehicle()
    local root = getVehicleRoot(vehicle)
    if not root then return end

    local barriers = Workspace:FindFirstChild("Barriers")
    if barriers then
        local container = barriers:FindFirstChild("BARRIERS") or barriers
        for _, part in ipairs(container:GetDescendants()) do
            if part:IsA("BasePart")
                and (part.Position - root.Position).Magnitude <= 160 then
                setNoCollision(part, VehicleCollision)
            end
        end
    end

    local boxSize = Vector3.new(18, 10, 25)
    local boxCFrame = root.CFrame * CFrame.new(0, 1.5, -10)
    local params = OverlapParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { vehicle, getCharacter() }

    for _, part in ipairs(Workspace:GetPartBoundsInBox(boxCFrame, boxSize, params)) do
        if part:IsA("BasePart") then
            setNoCollision(part, VehicleCollision)
        end
    end
end

RunService.Heartbeat:Connect(function()
    if State.VehicleNoclip then
        updateVehicleNoclip()
    elseif next(VehicleCollision) ~= nil then
        restoreCollision(VehicleCollision)
    end
end)

--// Player noclip
local function setPlayerNoclip(enabled)
    State.PlayerNoclip = enabled
    local character = getCharacter()
    if not character then return end

    for _, item in ipairs(character:GetDescendants()) do
        if item:IsA("BasePart") then
            if enabled then
                setNoCollision(item, PlayerCollision)
            elseif PlayerCollision[item] ~= nil then
                item.CanCollide = PlayerCollision[item]
                PlayerCollision[item] = nil
            end
        end
    end
end

--// Fly
local function stopFly()
    State.Fly = false

    if FlyConnection then
        FlyConnection:Disconnect()
        FlyConnection = nil
    end

    if FlyObjects then
        for _, object in ipairs(FlyObjects) do
            if object and object.Parent then
                object:Destroy()
            end
        end
        FlyObjects = nil
    end

    local humanoid = getHumanoid()
    if humanoid then
        humanoid.PlatformStand = false
    end
end

local function startFly()
    local character = getCharacter()
    local humanoid = getHumanoid()
    local root = getRoot()

    if not character or not humanoid or not root then
        notify("LUNYX", "Không tìm thấy nhân vật.")
        return
    end

    stopFly()
    State.Fly = true
    humanoid.PlatformStand = true

    local velocity = Instance.new("BodyVelocity")
    velocity.Name = "LUNYX_FlyVelocity"
    velocity.MaxForce = Vector3.new(math.huge, math.huge, math.huge)
    velocity.Velocity = Vector3.zero
    velocity.Parent = root

    local gyro = Instance.new("BodyGyro")
    gyro.Name = "LUNYX_FlyGyro"
    gyro.MaxTorque = Vector3.new(math.huge, math.huge, math.huge)
    gyro.P = 15000
    gyro.CFrame = root.CFrame
    gyro.Parent = root

    FlyObjects = { velocity, gyro }

    FlyConnection = RunService.RenderStepped:Connect(function()
        if not State.Fly or not root.Parent then
            stopFly()
            return
        end

        local camera = Workspace.CurrentCamera
        local move = humanoid.MoveDirection
        local cameraLook = camera.CFrame.LookVector

        if move.Magnitude > 0 then
            local speed = State.FlySpeed * 5
            local direction = Vector3.new(move.X, 0, move.Z)
            local vertical = cameraLook.Y * speed
            velocity.Velocity = direction * speed + Vector3.new(0, vertical, 0)
        else
            velocity.Velocity = Vector3.zero
        end

        gyro.CFrame = CFrame.new(root.Position, root.Position + cameraLook)
    end)

    notify("LUNYX", "Fly đã bật. Dùng joystick và hướng camera để bay.")
end

--// WalkSpeed
local function applyWalkSpeed()
    local humanoid = getHumanoid()
    if humanoid then
        humanoid.WalkSpeed = State.WalkSpeed
    end
end

LocalPlayer.CharacterAdded:Connect(function()
    task.wait(0.5)
    if State.Fly then
        stopFly()
    end
    if State.PlayerNoclip then
        setPlayerNoclip(true)
    end
    applyWalkSpeed()
end)

--// Race helpers (adapted from the supplied source)
local function detectNearestRace(vehicle)
    local racesFolder = Workspace:FindFirstChild("Races")
    local root = getVehicleRoot(vehicle)
    if not racesFolder or not root then return nil end

    local nearestName, nearestDistance = nil, math.huge
    for _, race in ipairs(racesFolder:GetChildren()) do
        local part = race:FindFirstChildWhichIsA("BasePart", true)
        if part then
            local distance = (root.Position - part.Position).Magnitude
            if distance < nearestDistance then
                nearestDistance = distance
                nearestName = race.Name
            end
        end
    end
    return nearestName
end

local function getRaceData(raceFolder)
    if not raceFolder then return nil end

    local races = raceFolder:FindFirstChild("Races")
    if not races then return nil end

    for _, race in ipairs(races:GetChildren()) do
        local racers = race:FindFirstChild("Racers")
        local racer = racers and racers:FindFirstChild(LocalPlayer.Name)
        local checkpoints = race:FindFirstChild("CheckpointModels")
        if racer and checkpoints then
            return race, racer, checkpoints
        end
    end
    return nil
end

local function moveVehicleTo(vehicle, targetPart)
    local root = getVehicleRoot(vehicle)
    if not root or not targetPart then return false end

    local bodyVelocity = root:FindFirstChild("LUNYX_RaceVelocity")
    if not bodyVelocity then
        bodyVelocity = Instance.new("BodyVelocity")
        bodyVelocity.Name = "LUNYX_RaceVelocity"
        bodyVelocity.MaxForce = Vector3.new(math.huge, math.huge, math.huge)
        bodyVelocity.Parent = root
    end

    local bodyGyro = root:FindFirstChild("LUNYX_RaceGyro")
    if not bodyGyro then
        bodyGyro = Instance.new("BodyGyro")
        bodyGyro.Name = "LUNYX_RaceGyro"
        bodyGyro.MaxTorque = Vector3.new(math.huge, math.huge, math.huge)
        bodyGyro.P = 150000
        bodyGyro.D = 1000
        bodyGyro.Parent = root
    end

    local deadline = os.clock() + 25
    while State.AutoRace and os.clock() < deadline do
        if not vehicle.Parent or not root.Parent then break end

        local offset = targetPart.Position - root.Position
        if offset.Magnitude < 18 then
            break
        end

        bodyVelocity.Velocity = offset.Unit * State.RaceSpeed
        bodyGyro.CFrame = CFrame.new(root.Position, targetPart.Position)
        RunService.Heartbeat:Wait()
    end

    bodyVelocity.Velocity = Vector3.zero
    return State.AutoRace
end

local function clearRaceMovers(vehicle)
    local root = getVehicleRoot(vehicle)
    if not root then return end
    for _, name in ipairs({ "LUNYX_RaceVelocity", "LUNYX_RaceGyro" }) do
        local object = root:FindFirstChild(name)
        if object then object:Destroy() end
    end
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
end

local function runAutoRace()
    RaceToken += 1
    local myToken = RaceToken

    task.spawn(function()
        local vehicle = getSeatedVehicle()
        if not vehicle then
            State.AutoRace = false
            notify("Auto Race", "Hãy ngồi vào xe trước khi bật.")
            return
        end

        local network
        local ok, result = pcall(function()
            return require(ReplicatedStorage.Modules.Modules.Network)
        end)
        if ok then network = result end

        if not network then
            State.AutoRace = false
            notify("Auto Race", "Không tìm thấy Network module của game.")
            return
        end

        local raceName = detectNearestRace(vehicle) or "Race3"

        pcall(function()
            network.InvokeServer("RequestContent", "RaceProps", raceName)
        end)
        task.wait(0.3)
        pcall(function()
            network.FireServer("StartSoloRace", raceName)
        end)

        local racesFolder = Workspace:FindFirstChild("Races")
        local raceInstance, racer, checkpoints

        for _ = 1, 30 do
            if not State.AutoRace or myToken ~= RaceToken then break end

            local candidate = racesFolder and racesFolder:FindFirstChild(raceName)
            raceInstance, racer, checkpoints = getRaceData(candidate)

            if not racer and racesFolder then
                for _, candidateRace in ipairs(racesFolder:GetChildren()) do
                    raceInstance, racer, checkpoints = getRaceData(candidateRace)
                    if racer then break end
                end
            end

            if racer and checkpoints then break end
            task.wait(0.35)
        end

        if not racer or not checkpoints then
            State.AutoRace = false
            clearRaceMovers(vehicle)
            notify("Auto Race", "Không tìm thấy dữ liệu cuộc đua/checkpoint.")
            return
        end

        local total = 0
        local totalValue = raceInstance:FindFirstChild("Checkpoints")
        if totalValue and tonumber(totalValue.Value) then
            total = tonumber(totalValue.Value)
        end

        local failures = 0
        while State.AutoRace and myToken == RaceToken do
            local current = tonumber(racer:GetAttribute("Checkpoint")) or 0
            if racer:GetAttribute("Finished") == true then break end

            local nextIndex = current + 1
            if total > 0 and nextIndex > total then break end

            local checkpoint = (total > 0 and nextIndex == total)
                and checkpoints:FindFirstChild("Finish")
                or checkpoints:FindFirstChild(tostring(nextIndex))

            if not checkpoint or not checkpoint:IsA("BasePart") then
                task.wait(0.2)
                failures += 1
                if failures >= 20 then break end
                continue
            end

            moveVehicleTo(vehicle, checkpoint)
            if not State.AutoRace then break end

            if firetouchinterest then
                pcall(function()
                    firetouchinterest(getVehicleRoot(vehicle), checkpoint, 0)
                    task.wait(0.03)
                    firetouchinterest(getVehicleRoot(vehicle), checkpoint, 1)
                end)
            end

            local confirmed = false
            local deadline = os.clock() + 3
            repeat
                task.wait(0.05)
                local updated = tonumber(racer:GetAttribute("Checkpoint")) or 0
                if updated >= nextIndex or racer:GetAttribute("Finished") == true then
                    confirmed = true
                    break
                end
            until os.clock() >= deadline or not State.AutoRace

            if confirmed then
                failures = 0
            else
                failures += 1
                if failures >= 5 then
                    notify("Auto Race", "Checkpoint không xác nhận. Đã dừng để tránh lặp vô hạn.")
                    break
                end
            end
        end

        clearRaceMovers(vehicle)
        State.AutoRace = false
        notify("Auto Race", "Đã dừng Auto Race.")
    end)
end

local function stopAutoRace()
    State.AutoRace = false
    RaceToken += 1
    clearRaceMovers(getSeatedVehicle())
end

--// Auto Farm waypoints from the supplied source
local IsTargetPlace = game.PlaceId == 139048751758942
local FarmWaypoints = IsTargetPlace and {
    Vector3.new(3338, -9, 6035),
    Vector3.new(3397, -6, 6105),
    Vector3.new(2781, -6, 5214),
    Vector3.new(599, 5, 1451),
    Vector3.new(-1313, 5, -1092),
    Vector3.new(-1893, 5, -1692),
    Vector3.new(-15069, 5, -14868),
    Vector3.new(-38681, 5, -38500),
} or {
    Vector3.new(-67850, -14, 10051),
    Vector3.new(-12121, -16, -2788),
}

local function runAutoFarm()
    FarmToken += 1
    local myToken = FarmToken

    task.spawn(function()
        local vehicle = getSeatedVehicle()
        local root = getVehicleRoot(vehicle)
        if not vehicle or not root then
            State.AutoFarm = false
            notify("Auto Farm", "Hãy ngồi vào xe trước khi bật.")
            return
        end

        if #FarmWaypoints < 2 then
            State.AutoFarm = false
            return
        end

        local originalPrimary = vehicle.PrimaryPart
        if not vehicle.PrimaryPart then
            vehicle.PrimaryPart = root
        end

        pcall(function()
            vehicle.PrimaryPart.Anchored = true
            vehicle:PivotTo(CFrame.new(FarmWaypoints[1]))
            task.wait(0.15)
            vehicle.PrimaryPart.Anchored = false
        end)

        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero

        for index = 2, #FarmWaypoints do
            if not State.AutoFarm or myToken ~= FarmToken then break end
            if not vehicle.Parent or not getSeatedVehicle() then break end

            local target = FarmWaypoints[index]
            local startTime = os.clock()
            local speed = 200

            while State.AutoFarm and myToken == FarmToken do
                root = getVehicleRoot(vehicle)
                if not root then break end

                local delta = target - root.Position
                if delta.Magnitude < 50 then break end
                if os.clock() - startTime > 90 then break end

                local direction = delta.Unit
                local currentSpeed = math.min(speed, State.RaceSpeed * 2)
                root.AssemblyLinearVelocity =
                    root.AssemblyLinearVelocity:Lerp(direction * currentSpeed, 0.1)

                local flat = Vector3.new(direction.X, 0, direction.Z)
                if flat.Magnitude > 0.05 then
                    local look = root.CFrame.LookVector:Lerp(flat.Unit, 0.12)
                    root.CFrame = root.CFrame:Lerp(
                        CFrame.new(root.Position, root.Position + look), 0.25
                    )
                end

                RunService.Heartbeat:Wait()
            end
        end

        root = getVehicleRoot(vehicle)
        if root then
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
        end
        if originalPrimary and vehicle.Parent then
            vehicle.PrimaryPart = originalPrimary
        end

        State.AutoFarm = false
        notify("Auto Farm", "Đã dừng waypoint farm.")
    end)
end

local function stopAutoFarm()
    State.AutoFarm = false
    FarmToken += 1
    local vehicle = getSeatedVehicle()
    local root = getVehicleRoot(vehicle)
    if root then
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
    end
end

--// UI
local Window = WindUI:CreateWindow({
    Title = "LUNYX",
    Author = "Midnight Chasers",
    Icon = "car",
    Theme = "Dark",
    ToggleKey = Enum.KeyCode.RightControl,
    Folder = "LUNYX",
})

local RaceTab = Window:Tab({ Title = "Race", Icon = "flag" })
local FarmTab = Window:Tab({ Title = "Farm", Icon = "route" })
local PlayerTab = Window:Tab({ Title = "Player", Icon = "user" })
local MiscTab = Window:Tab({ Title = "Misc", Icon = "settings" })

RaceTab:Toggle({
    Title = "Auto Race",
    Desc = "Tự nhận diện race và chạy qua checkpoint",
    Value = false,
    Callback = function(value)
        State.AutoRace = value
        if value then
            runAutoRace()
        else
            stopAutoRace()
        end
    end,
})

RaceTab:Slider({
    Title = "Race Speed",
    Desc = "Tốc độ di chuyển tới checkpoint",
    Value = 240,
    Min = 180,
    Max = 300,
    Step = 1,
    Callback = function(value)
        State.RaceSpeed = math.clamp(math.floor(value), 180, 300)
    end,
})

FarmTab:Toggle({
    Title = "Auto Farm Waypoints",
    Desc = "Chạy theo waypoint có sẵn trong source",
    Value = false,
    Callback = function(value)
        State.AutoFarm = value
        if value then
            runAutoFarm()
        else
            stopAutoFarm()
        end
    end,
})

FarmTab:Paragraph({
    Title = "Waypoint mode",
    Desc = IsTargetPlace
        and "Đã chọn bộ waypoint cho PlaceId được nhận diện."
        or "Đang dùng bộ waypoint dự phòng trong source.",
})

PlayerTab:Button({
    Title = "Start Fly",
    Desc = "Bay theo joystick và hướng camera",
    Callback = startFly,
})

PlayerTab:Button({
    Title = "Stop Fly",
    Desc = "Tắt lực bay và khôi phục nhân vật",
    Callback = stopFly,
})

PlayerTab:Slider({
    Title = "Fly Speed",
    Value = 5,
    Min = 1,
    Max = 20,
    Step = 1,
    Callback = function(value)
        State.FlySpeed = value
    end,
})

PlayerTab:Slider({
    Title = "WalkSpeed",
    Value = 16,
    Min = 16,
    Max = 50,
    Step = 1,
    Callback = function(value)
        State.WalkSpeed = value
    end,
})

PlayerTab:Button({
    Title = "Apply WalkSpeed",
    Desc = "Áp dụng tốc độ chạy",
    Callback = function()
        applyWalkSpeed()
        notify("WalkSpeed", "Đã áp dụng tốc độ " .. tostring(State.WalkSpeed))
    end,
})

MiscTab:Toggle({
    Title = "Vehicle Noclip",
    Desc = "Tắt va chạm vật cản gần xe; tự khôi phục khi tắt",
    Value = false,
    Callback = function(value)
        State.VehicleNoclip = value
        if not value then restoreCollision(VehicleCollision) end
    end,
})

MiscTab:Toggle({
    Title = "Player Noclip",
    Desc = "Tắt va chạm nhân vật; tự khôi phục khi tắt",
    Value = false,
    Callback = function(value)
        State.PlayerNoclip = value
        setPlayerNoclip(value)
    end,
})

MiscTab:Button({
    Title = "Stop All",
    Desc = "Dừng Auto Race, Farm, Fly và khôi phục va chạm",
    Callback = function()
        stopAutoRace()
        stopAutoFarm()
        stopFly()
        State.VehicleNoclip = false
        State.PlayerNoclip = false
        setPlayerNoclip(false)
        restoreCollision(VehicleCollision)
        restoreCollision(PlayerCollision)
        notify("LUNYX", "Đã dừng toàn bộ chức năng.")
    end,
})

notify("LUNYX", "Midnight Chasers Edition đã tải.")
