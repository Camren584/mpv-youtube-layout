-- Start inside a known EIA-608 dialogue line, away from its boundaries.
-- Compare the first paused frame with playing through it from ten seconds
-- earlier. No video, captions or timestamps are written to disk.
local phase="open"
local target,initial
local function finish(ok,message)
    if phase=="done" then return end
    phase="done"
    if ok then print("PASS",message) else mp.msg.error("FAIL",message) end
    mp.commandv("quit",ok and 0 or 1)
end

mp.register_event("playback-restart",function()
    if phase=="open" then
        target=mp.get_property_number("time-pos",0)
        if target<1 or not mp.get_property_native("pause") then
            return finish(false,"Use --pause and a nonzero --start position")
        end
        initial=mp.get_property("sub-text","")
        phase="rewind"
        mp.commandv("seek",math.max(0,target-10),"absolute+exact")
    elseif phase=="rewind" then
        phase="play"
        mp.set_property_native("pause",false)
    end
end)

mp.observe_property("time-pos","number",function(_,time)
    if phase~="play" or not time or time<target-.001 then return end
    local reference=mp.get_property("sub-text","")
    if mp.get_property("current-tracks/sub/codec")~="eia_608" or not reference:find("%S") then
        return finish(false,"Choose a position with active EIA-608 dialogue")
    end
    if initial~=reference then return finish(false,"First caption differs from uninterrupted playback") end
    finish(true,"First caption matches uninterrupted playback")
end)
mp.add_timeout(30,function() finish(false,"Playback timed out") end)
