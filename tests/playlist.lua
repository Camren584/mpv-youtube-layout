-- Use the generated sample and --external-file as described in README.md.
-- Repeated paths should have one cached cover, even after changing videos.
local utils=require "mp.utils"
local tmp=package.config:sub(1,1)=="\\" and (os.getenv("TEMP") or os.getenv("TMP"))
    or (os.getenv("TMPDIR") or "/tmp")
local function cover()
    local prefix="mpv-youtube-layout-"..utils.getpid().."-"
    local found
    for _,name in ipairs(utils.readdir(tmp,"files") or {}) do
        if name:sub(1,#prefix)==prefix and name:match("%.bgra$") then
            if found then return "duplicate" end
            found=name
        end
    end
    return found
end
local failures=0
local function check(name,ok)
    if ok then print("PASS",name)
    else failures=failures+1 mp.msg.error("FAIL",name) end
end
local function key(k) mp.commandv("keypress",k) end
local function move(x,y) mp.commandv("mouse",x,y) end
local function click() key("MBTN_LEFT") end
-- The generated test pattern has bright color bars in every thumbnail.
-- At this window size at least one card height remains in each column
-- below the header, even when both ends of the grid are clipped.
local function coversVisible()
    local f=mp.command_native({"screenshot-raw","window","bgra"})
    if not f or f.format~="bgra" or f.w~=1280 or f.h~=720 then return false end
    for _,x in ipairs({170,586,1002}) do
        local lit=0
        for y=235,716,3 do
            local offset=y*f.stride+x*4
            local b,g,r=f.data:byte(offset+1,offset+3)
            if math.max(r,g,b)>62 then lit=lit+1 end
        end
        if lit<55 then return false end
    end
    return true
end
local started=false
mp.register_event("file-loaded",function()
    if started then return end
    started=true
    for i=2,12 do mp.commandv("loadfile",mp.get_property("path"),"append") end
    local first
    local t=0
    local function after(d,fn) t=t+d mp.add_timeout(t,fn) end
    after(1.8,function()
        local w,h=mp.get_osd_size()
        check("window size",w==1280 and h==720)
        move(510,120)
        first=cover()
        check("preloaded once before opening",first and first~="duplicate")
        key("g")
    end)
    after(.4,function() move(1060,626) end)
    after(.15,click)
    after(.3,function() key("DOWN") key("DOWN") end)
    after(.15,function() key("ENTER") end)
    after(.5,function()
        check("select second video track",mp.get_property_number("vid")==2)
        click()
    end)
    after(.35,function() key("UP") end)
    after(.15,function() key("ENTER") end)
    after(.5,function()
        check("auto track selection",mp.get_property("file-local-options/vid")=="auto"
            and mp.get_property_number("vid")==1)
        key("ESC") key("v")
    end)
    after(.55,function() key("WHEEL_DOWN") end)
    after(.5,function() move(220,145) end)
    after(.15,click)
    after(.5,function()
        check("partial row click",mp.get_property_number("playlist-pos")==0)
        key("v")
    end)
    after(.55,function() for i=1,9 do key("WHEEL_DOWN") end end)
    local visible=true
    for i=1,6 do
        after(.045,function() visible=coversVisible() and visible end)
    end
    after(.28,function()
        check("covers stay visible while scrolling",visible)
        move(220,420)
    end)
    after(.15,click)
    after(.8,function()
        check("scroll to last row and play",mp.get_property_number("playlist-pos")==9)
        check("reuse cached cover across files",first~=nil and first==cover())
        mp.commandv("quit",failures)
    end)
end)
mp.add_timeout(20,function() mp.commandv("quit",99) end)
