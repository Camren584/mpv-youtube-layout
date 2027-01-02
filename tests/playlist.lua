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
-- The hovered card's white border extends three pixels above the image,
-- even when the first row is flush with the viewport.
local function cardBorder(y)
    local f=mp.command_native({"screenshot-raw","window","bgra"})
    if not f or f.format~="bgra" or f.w~=1280 or f.h~=720 then return false end
    for x=470,810,20 do
        local offset=y*f.stride+x*4
        local b,g,r=f.data:byte(offset+1,offset+3)
        if math.min(r,g,b)<220 then return false end
    end
    return true
end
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
    local first,volume
    -- A window capture can block on the video output. Space the next action
    -- from completion so slow captures don't bunch up later wheel events.
    local steps={}
    local function after(d,fn) steps[#steps+1]={d,fn} end
    local function nextStep()
        local step=table.remove(steps,1)
        if step then mp.add_timeout(step[1],function() step[2]() nextStep() end) end
    end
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
        key("ESC")
        volume=mp.get_property_number("volume")
        move(590,320)
    end)
    after(.2,function() key("WHEEL_DOWN") end)
    -- One flick can briefly reverse, then slow down as it coasts.
    local function down() key("WHEEL_DOWN") end
    local function up() key("WHEEL_UP") end
    for i=1,8 do after(.05,(i==2 or i==8) and up or down) end
    for i=1,4 do after(.06+.01*i,down) end
    after(.6,function()
        check("scrolling over video leaves volume unchanged",volume==mp.get_property_number("volume"))
        check("opening burst leaves the first row and its border in place",cardBorder(226))
        key("WHEEL_DOWN")
    end)
    -- One standard step moves the second row from y=573 to y=429.
    after(.5,function() move(590,435) end)
    after(.15,click)
    after(.8,function()
        check("one notch brings the second row into reach",mp.get_property_number("playlist-pos")==4)
        key("v")
    end)
    -- Reopening at the second row and scrolling up reveals part of row one.
    after(.55,function() key("WHEEL_UP") end)
    after(.6,function() move(220,145) end)
    after(.15,click)
    after(.6,function()
        check("clipped part of row is not clickable",mp.get_property_number("playlist-pos")==4)
        key("v")
    end)
    after(.55,function() key("WHEEL_UP") end)
    after(.6,function() move(220,240) end)
    after(.15,click)
    after(.8,function()
        check("partial row click",mp.get_property_number("playlist-pos")==0)
        key("v")
    end)
    after(.55,function() key("WHEEL_UP") end)
    after(.4,function() key("RIGHT") end)
    after(.6,function()
        check("closing playlist leaves volume unchanged",volume==mp.get_property_number("volume"))
        check("scroll up at the top restores normal seek controls",mp.get_property_number("time-pos",0)>4)
        move(590,450)
    end)
    -- Synthetic keypresses have no hardware contact data. Exercise the
    -- wheel-only fallback here. The contact tests live in fontscale.lua.
    local function touch(amount)
        after(.025,function() mp.commandv("keypress","WHEEL_DOWN",amount) end)
    end
    for i=1,20 do touch(.25) end
    for _,amount in ipairs({.2,.15,.1,.06,.03}) do touch(amount) end
    after(.18,function() mp.commandv("keypress","WHEEL_DOWN",.125) end)
    touch(.375)
    touch(.5)
    after(.55,function()
        check("a second wheel burst scrolls one step without contact data",cardBorder(427))
        key("ESC")
    end)
    after(.4,function() move(220,420) end)
    -- Keep the pointer still from opening through the final click.
    -- Separate the opening flick from the continuous browsing gesture.
    for i=1,16 do after(.04,down) end
    -- Keep each burst within mpv's default seven-event input queue.
    local function scrollBurst() for i=1,3 do key("WHEEL_DOWN") end end
    after(.24,scrollBurst)
    local visible=true
    for i=1,6 do
        after(.045,function() visible=coversVisible() and visible end)
        if i==2 or i==4 then after(.015,scrollBurst) end
    end
    after(.65,function()
        check("covers stay visible while scrolling",visible)
    end)
    after(.15,click)
    after(.8,function()
        check("scroll continuously to last row and play without moving the pointer",mp.get_property_number("playlist-pos")==9)
        check("reuse cached cover across files",first~=nil and first==cover())
        mp.commandv("quit",failures)
    end)
    nextStep()
end)
mp.add_timeout(30,function() mp.commandv("quit",99) end)
