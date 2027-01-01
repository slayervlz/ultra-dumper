
-- ---------------------------------------------------------------- init + destroy

local API = {
    Version = SCRIPT_VERSION,
    Config = Config,
    Scan = Scan,
    Scripts = Scripts,
    Remotes = Remotes,
    Spy = Spy,
    Dump = Dump,
    Maker = Maker,
    Cap = Cap,
    Explorer = Explorer,
}

local function destroy()
    if not ALIVE then return end
    ALIVE = false
    pcall(Scan.cancel)
    pcall(function() Scripts.state.watchEnabled = false end)
    pcall(Spy.stop)
    for _, conn in ipairs(UI.connections) do
        pcall(function()
            conn:Disconnect()
        end)
    end
    UI.connections = {}
    if UI.screen then
        pcall(function()
            UI.screen:Destroy()
        end)
        UI.screen = nil
    end
    UI.main = nil
    UI.shadow = nil
    UI.floatBtn = nil
    UI.toastHolder = nil
    UI.logBox = nil
    if type(getgenv) == "function" then
        pcall(function()
            if getgenv().UltraDumper == API then
                getgenv().UltraDumper = nil
            end
        end)
    end
end

API.Destroy = destroy
API.Open = function(tab)
    if tab and UI.pages and UI.pages[tab] then
        UI.toggle(true)
        UI.showPage(tab)
    end
end

if type(getgenv) == "function" then
    pcall(function()
        local old = getgenv().UltraDumper
        if type(old) == "table" and type(old.Destroy) == "function" then
            old.Destroy()
        end
    end)
end

-- Breadcrumb on disk: the console is not always visible, so last_load.txt
-- records whether the script actually reached init and whether the UI mounted.
local function bootNote(status)
    local mounted = UI.screen ~= nil
    local line = string.format("Ultra Dumper v%s | %s | place %s | %s | %s | ui=%s\n",
        SCRIPT_VERSION, tostring(status), tostring(T.placeId()), tostring(T.executorName()),
        tostring(T.timestamp()), tostring(mounted))
    pcall(FS.writeFile, OUTPUT_ROOT .. "/last_load.txt", line)
end

bootNote("init reached")
local okBuild, errBuild = pcall(UI.build)
if not okBuild then
    bootNote("UI build failed: " .. tostring(errBuild))
    warn("[UltraDumper] UI build failed: " .. tostring(errBuild))
    pcall(destroy)
else
    UI.onClose = destroy

    UI.pageHooks["Settings"] = function()
        if UI.capsView then
            UI.capsView.set(Cap.text())
        end
    end

    UI.track(UserInputService.InputBegan:Connect(function(input, gameProcessed)
        if gameProcessed then return end
        if input.KeyCode == TOGGLE_KEY then
            UI.toggle()
        end
    end))

    Dump.logLine(string.format("Ultra Dumper v%s ready - place %s - %s", SCRIPT_VERSION, T.placeId(), T.executorName()))
    UI.setStatus("Ready - RightShift toggles the window")

    if type(getgenv) == "function" then
        pcall(function()
            getgenv().UltraDumper = API
        end)
    end
    bootNote("ready")
end
