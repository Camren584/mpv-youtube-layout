-- Start inside a known EIA-608 dialogue line, away from its boundaries.
-- Compare the first paused frame with playing through it from ten seconds
-- earlier. Then check an exact seek and late track selection from the OSC.
-- No video, captions or timestamps are written to disk.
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
    elseif phase=="seek" then
        if mp.get_property("sub-text","")~=initial then
            return finish(false,"Exact seek differs from uninterrupted playback")
        end
        -- C selects the first track when none is selected. Only exercise
        -- that shortcut if it will reselect the same embedded captions.
        for _,track in ipairs(mp.get_property_native("track-list",{})) do
            if track.type=="sub" then
                if not track.selected then return finish(true,"Resume and exact seek match (multiple tracks)") end
                break
            end
        end
        phase="off"
        mp.set_property("sid","no")
        mp.add_timeout(.15,function()
            if mp.get_property("sid")~="no" then return finish(false,"Could not deselect captions") end
            phase="reselect"
            mp.commandv("keypress","c")
        end)
    elseif phase=="reselect" then
        if not mp.get_property_native("pause") or math.abs(mp.get_property_number("time-pos",0)-target)>.05 then
            return finish(false,"Enabling captions moved playback")
        end
        if mp.get_property("sub-text","")~=initial then
            return finish(false,"Reselected caption differs from uninterrupted playback")
        end
        if target<6 then return finish(true,"Resume, exact seek and late selection match") end
        -- Reverse direction during a skip. Ignore an intermediate restart
        -- and verify the final position and complete caption after settling.
        phase="burst"
        mp.commandv("keypress","LEFT")
        mp.add_timeout(.04,function() mp.commandv("keypress","RIGHT") end)
        local function checkBurst()
            if mp.get_property_native("seeking") then return mp.add_timeout(.1,checkBurst) end
            if math.abs(mp.get_property_number("time-pos",0)-target)>.1 then
                return finish(false,"Repeated skips lost the requested position")
            end
            if mp.get_property("sub-text","")~=initial then
                return finish(false,"Repeated skips changed the caption")
            end
            finish(true,"Resume, exact seek, late selection and repeated skips match uninterrupted playback")
        end
        mp.add_timeout(.55,checkBurst)
    end
end)

mp.observe_property("time-pos","number",function(_,time)
    if phase~="play" or not time or time<target-.001 then return end
    local reference=mp.get_property("sub-text","")
    if mp.get_property("current-tracks/sub/codec")~="eia_608" or not reference:find("%S") then
        return finish(false,"Choose a position with active EIA-608 dialogue")
    end
    if initial~=reference then return finish(false,"First caption differs from uninterrupted playback") end
    phase="seek"
    mp.set_property_native("pause",true)
    mp.commandv("seek",target,"absolute+exact")
end)
mp.add_timeout(30,function() finish(false,"Playback timed out") end)
