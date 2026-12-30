-- Market Sniper Autoexec loader for Delta
-- Place this loader and Market_Sniper_Modified.lua in Delta's Autoexec folder.
local fileName = "Market_Sniper_Modified.lua"
if type(isfile) == "function" and type(readfile) == "function" and isfile(fileName) then
    local source = readfile(fileName)
    local run, err = loadstring(source)
    if run then
        run()
    else
        warn("Market Sniper compile error: " .. tostring(err))
    end
else
    warn("Market Sniper file not found in Delta Autoexec: " .. fileName)
end