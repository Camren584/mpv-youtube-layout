-- Use the long, low-frame-rate sample from README.md. The chapter starts
-- sit just past real frames, which used to trap repeated presses on pause.
local function key(k) mp.commandv("keypress",k) end
local function move(x,y) mp.commandv("mouse",x,y) end
local function click() key("MBTN_LEFT") end
local function setup()
    local chapters,subs={},{}
    local function stamp(sec)
        return string.format("00:%02d:%02d,000",math.floor(sec/60),sec%60)
    end
    for i=0,29 do
        chapters[i+1]={time=i==0 and 0 or i*10+.0005,title="Chapter "..(i+1)}
        subs[i+1]=string.format("%d\n%s --> %s\nLine %d\n\n",i+1,stamp(i*5),stamp(i*5+3),i+1)
    end
    mp.set_property_native("chapter-list",chapters)
    mp.commandv("sub-add","memory://"..table.concat(subs),"select","Test transcript")
end
local steps={}
local function after(wait,fn) steps[#steps+1]={wait,fn} end
local function run()
    local step=table.remove(steps,1)
    if step then mp.add_timeout(step[1],function() step[2]() run() end) end
end
after(.6,setup)
local failures=0
local function check(name,ok)
    if ok then print("PASS",name)
    else failures=failures+1 mp.msg.error("FAIL",name) end
end
local function position(name,seconds,chapter)
    local t=mp.get_property_number("time-pos",-1)
    local i=mp.get_property_number("chapter")
    local ok=mp.get_property_native("pause") and math.abs(t-seconds)<.55
        and (not chapter or i==chapter-1)
    check(name,ok)
    if not ok then mp.msg.error("Expected",seconds,"got",t,"chapter index",i) end
end
after(.5,function()
    local w,h=mp.get_osd_size()
    check("1280x720 window",w==1280 and h==720)
    check("30 transcript lines",#mp.get_property_native("sub-lines",{})==30)
    key("]")
end)
after(.4,function() position("first jump while paused",10,2) key("]") end)
after(.4,function() position("second jump while paused",20,3) key("HOME") end)
after(.4,function() for i=1,4 do key("Ctrl+RIGHT") end end)
after(.5,function()
    position("four rapid presses from the start",40,5)
    key("Ctrl+LEFT") key("[") key("]")
end)
after(.5,function()
    position("reverse direction during a burst",30,4)
    mp.commandv("seek",86,"absolute+exact")
end)
after(.4,function() key("[") end)
after(.4,function()
    position("previous after an unrelated seek",70,8)
    key("HOME")
end)
after(.4,function() key("h") end)

-- A 144-unit wheel step moves two chapter rows or three compact rows.
-- Click just above and below the first visible row's lower edge.
local function tab(name,x,pitch,firstTime,secondTime)
    after(.45,function() move(x,98) end)
    after(.1,click)
    after(.25,function() move(1020,123+pitch-5) end)
    after(.1,function() key("WHEEL_DOWN") end)
    after(.45,click)
    after(.4,function()
        position(name.." first visible row",firstTime)
        move(1020,123+pitch+5)
    end)
    after(.1,click)
    after(.45,function() position(name.." second visible row",secondTime) end)
end
tab("Chapters",1100,72,20,30)
after(.1,function() key("]") end)
after(.4,function() position("next after a chapter click",40,5) end)
tab("Timeline",1005,48,90,120)
tab("Transcript",1205,48,15,20)
after(.2,function() move(1258,199) end)
after(.1,function() mp.commandv("keydown","MBTN_LEFT") end)
after(.15,function() move(1258,699) end)
after(.15,function() mp.commandv("keyup","MBTN_LEFT") end)
after(.15,function() move(1020,672) end)
after(.1,click)
after(.4,function()
    position("scrollbar reaches final line",145)
    mp.commandv("sub-add","tests/timing.lrc","select")
    mp.set_property_number("sub-delay",.5)
end)
after(.45,function()
    -- The first lines can be missing from sub-lines after resuming late.
    mp.commandv("seek",160,"absolute+exact")
    move(1020,147)
end)
after(.35,click)
after(.45,function()
    position("first LRC cue plus subtitle delay",2.7)
    move(1020,147+48*3)
end)
after(.15,click)
after(.45,function()
    position("repeated LRC timestamp after blank and unsorted cues",14)
    mp.set_property_number("sub-delay",0)
    mp.set_property_number("sid",1)
    move(1020,147+48)
end)
after(.45,click)
after(.45,function()
    position("switch back to native transcript",5)
    mp.commandv("quit",failures)
end)
run()
mp.add_timeout(40,function() mp.commandv("quit",99) end)
