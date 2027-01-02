-- Run against an isolated, paused test clip as described in README.md.
-- Exercise mpv's real input dispatcher, rather than calling OSC internals.
local failures=0
local originalMax=mp.get_property_number("volume-max")
local function expect(prop,value,tolerance)
    local actual=mp.get_property_native(prop)
    if actual==value or (tolerance and type(actual)=="number" and math.abs(actual-value)<tolerance) then
        print("PASS",prop,actual)
    else
        failures=failures+1
        mp.msg.error("FAIL",prop,"expected",value,"got",actual)
    end
end
local function key(k) mp.commandv("keypress",k) end
local function move(x,y) mp.commandv("mouse",x,y) end
local function down() mp.commandv("keydown","MBTN_LEFT") end
local function up() mp.commandv("keyup","MBTN_LEFT") end
local function click() key("MBTN_LEFT") end
local tasks={
    function()
        local w,h=mp.get_osd_size()
        assert(w==1280 and h==720,"test requires 1280x720 client area")
        mp.set_property_native("chapter-list",{{time=0,title="Intro"},{time=12,title="Chapter two"}})
        key("RIGHT")
    end,
    function() expect("time-pos",5,.25) key("l") end,
    function() expect("time-pos",15,.25) key("j") end,
    function() expect("time-pos",5,.25) key("Ctrl+RIGHT") end,
    function() expect("time-pos",12,.25) key("[") end,
    function() expect("time-pos",0,.25) key("]") end,
    function() expect("time-pos",12,.25) key("Ctrl+LEFT") end,
    function() expect("time-pos",0,.25) key("]") end,
    function()
        expect("time-pos",12,.25)
        mp.set_property_number("audio-delay",1.8)
        key("Ctrl+-")
    end,
    function() expect("audio-delay",1.7,.001) key("Ctrl+0") end,
    function() expect("audio-delay",0,.001) key("Ctrl++") end,
    function() expect("audio-delay",.1,.001) key("Ctrl+0") end,
    function()
        expect("audio-delay",0,.001)
        mp.set_property_number("audio-delay",.5)
        mp.set_property_number("sub-delay",-.375)
        key("Ctrl+9")
    end,
    function()
        expect("sub-delay",0,.001)
        expect("audio-delay",.5,.001)
        mp.set_property_number("sub-delay",.2)
        key("Ctrl+0")
    end,
    function()
        expect("audio-delay",0,.001)
        expect("sub-delay",.2,.001)
        key("Ctrl+9")
    end,
    function() expect("time-pos",12,.25) key("5") end,
    function() expect("time-pos",mp.get_property_number("duration")/2,.25) key("m") end,
    function() expect("mute",true) key("DOWN") end,
    function() expect("volume",55,.5) expect("mute",false) move(84,692) end,
    function() move(116,692) end,
    function() down() end,
    function() expect("volume",25,1) move(140,692) end,
    function() up() end,
    function() expect("volume",75,1) key("WHEEL_UP") end,
    function() expect("volume",80,1) move(326,661) end,
    function() down() end,
    function() move(640,661) end,
    function() move(640,490) end,
    function() move(954,490) end,
    function() up() end,
    function()
        expect("time-pos",mp.get_property_number("duration")*.525,.25)
        expect("pause",true)
        move(1144,692)
    end,
    function() click() end,
    function() move(1100,577) end,
    function() click() end,
    function() move(1100,550) end,
    function() down() end,
    function() move(1206,550) end,
    function() up() end,
    function() expect("speed",3,.01) move(970,550) end,
    function() click() end,
    function() expect("speed",2.95,.01) key("UP") end,
    function() expect("speed",3,.01) key("WHEEL_DOWN") end,
    function() expect("speed",2.95,.01) move(1041,606) end,
    function() click() end,
    function() expect("speed",1.25,.01) move(962,436) end,
    function() click() end,
    -- Audio tracks starts with the delay editor collapsed.
    function() move(1080,434) end,
    function() click() end,
    function() move(1246,630) end,
    function() click() end,
    function() move(1002,606) end,
    function() down() end,
    function() expect("audio-delay",-5,.001) move(1204,606) end,
    function() up() end,
    function() expect("audio-delay",5,.001) key("LEFT") end,
    function() expect("audio-delay",4.9,.001) move(1110,606) end,
    function() click() end,
    function() expect("audio-delay",.3,.001) move(1103,606) end,
    function() click() end,
    function() expect("audio-delay",0,.001) move(1103,556) end,
    function() click() end,
    function() key("-") key("3") key("7") key("4") key("BS") end,
    function() expect("audio-delay",0,.001) key("5") key("ENTER") end,
    function()
        expect("audio-delay",-.375,.001)
        expect("time-pos",mp.get_property_number("duration")*.525,.25)
        key("RIGHT")
    end,
    function() expect("audio-delay",-.275,.001) click() end,
    function() key("9") key("ESC") end,
    function() expect("audio-delay",-.275,.001) move(1190,492) end,
    function() click() end,
    function() expect("audio-delay",0,.001) key("ENTER") end,
    -- Opening Audio delay must leave Subtitle delay collapsed.
    function() move(1090,482) end,
    function() click() end,
    function() move(1246,630) end,
    function() click() end,
    function() move(970,606) end,
    function() click() end,
    function() expect("sub-delay",-.1,.001) key("WHEEL_DOWN") end,
    function() expect("sub-delay",-.2,.001) key("RIGHT") end,
    function() expect("sub-delay",-.1,.001) key("RIGHT") end,
    function() expect("sub-delay",0,.001) move(1103,556) end,
    function() click() end,
    function() key("KP_ADD") key("KP1") key("KP0") key("KP5") move(1203,556) end,
    function() click() end,
    function() expect("sub-delay",.105,.001) expect("audio-delay",0,.001) move(1190,492) end,
    function() click() end,
    function() expect("sub-delay",0,.001) move(962,387) end,
    function() click() key("z") end,
    function() expect("sub-delay",-.1,.001) key("x") key("b") end,
    function() expect("sub-delay",0,.001) expect("deband",true) key("b") move(1220,338) end,
    function() click() end,
    function() expect("volume-max",200) expect("volume",80,1) key("ESC") move(84,692) end,
    function() move(140,692) end,
    function() down() end,
    function() expect("volume",150,1) move(154,692) end,
    function() up() key("WHEEL_UP") end,
    function() expect("volume",200,1) key("g") end,
    function() move(1220,338) end,
    function() click() end,
    function() expect("volume-max",originalMax) expect("volume",100,1) key("ESC") key("UP") end,
    function() expect("volume",100,1) key("r") end,
    function() expect("loop-file","inf") key("r") key("a") end,
    function() expect("keep-open","always") key("a") key("h") end,
    function() expect("video-margin-ratio-right",344/1280,.01) key("ESC") end,
    function() expect("video-margin-ratio-right",0,.01) key("i") end,
    function() expect("ontop",true) print("Mini",mp.get_osd_size()) key("i") end,
    function() expect("ontop",false) print("Window",mp.get_osd_size()) key("k") end,
    function() expect("pause",false) key("SPACE") end,
    function() expect("pause",true) key("?") end,
    function() key("ESC") key("I") end,
    function() key("ESC") move(500,320) end,
    function() click() end,
    function() end,
    function() expect("pause",false) mp.commandv("keydown","SPACE") end,
    function() end,
    function() expect("speed",2,.01) mp.commandv("keyup","SPACE") end,
    function()
        expect("speed",1.25,.01)
        expect("pause",false)
        mp.set_property_native("pause",true)
        mp.commandv("loadfile",mp.get_property("path"),"append")
    end,
    function() expect("playlist-count",2) key("v") end,
    function() expect("video-margin-ratio-right",0,.01) key("RIGHT") end,
    function() key("ENTER") end,
    function() end,
    function() expect("playlist-pos",1) key("p") end,
    function() move(220,330) end,
    function() click() end,
    function() end,
    function() expect("playlist-pos",0) move(136,692) end,
    function() click() end,
    function() end,
    function() expect("playlist-pos",1) move(88,692) end,
    function() click() end,
    function() end,
    function() expect("playlist-pos",0) end,
}
local started=false
mp.register_event("file-loaded",function()
    if started then return end
    started=true
    local i=0
    local function step()
        i=i+1
        if tasks[i] then
            tasks[i]()
            mp.add_timeout(.35,step)
        else
            print("Failures:",failures)
            mp.commandv("quit",failures)
        end
    end
    mp.add_timeout(.6,step)
end)
mp.add_timeout(#tasks*.45+10,function() mp.commandv("quit",99) end)
