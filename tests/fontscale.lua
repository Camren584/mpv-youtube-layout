-- Run with --vo=null as described in README.md.
-- Loads mpv-youtube-layout.lua inside this VM with an overlay spy so we can
-- verify fontScale clamping, \fs values, tightened fit() estimates, and
-- container sizing across every UI view without needing a 1280x720 window.
mp.add_timeout(15,function() mp.commandv("quit",99) end)

local failures=0
local function check(name,ok,detail)
    if ok then print("PASS",name)
    else
        failures=failures+1
        mp.msg.error("FAIL",name,detail or "")
    end
end

local function runCase(scriptOpts,fn)
    local overlay={res_x=0,res_y=0,data="",z=0,update=function() end,remove=function(self) self.data="" end}
    local now=10
    local timers,events,observers,keyHandlers,props={},{},{},{},{}
    props["duration"]=15574 -- 4:19:34
    props["time-pos"]=85
    props["pause"]=true
    props["volume"]=60
    props["volume-max"]=100
    props["mute"]=false
    props["height"]=1080
    props["media-title"]="Sample Video"
    props["keep-open"]="yes"
    props["loop-file"]="no"
    props["vid"]=1
    props["sid"]=1
    props["sub-visibility"]=true
    props["path"]=""
    props["chapter-list"]={
        {time=0,title="Intro"},
        {time=15500,title="Late chapter"},
    }
    props["playlist"]={
        {filename="One.mp4",title="A very long playlist item title that wraps across two lines",duration=125},
        {filename="Two.mp4",title="Second item",duration=240},
    }
    props["playlist-pos"]=0
    props["track-list"]={
        {id=1,type="video",selected=true,default=true,["demux-h"]=1080,["demux-fps"]=60},
        {id=2,type="video",selected=false,default=false,["demux-h"]=720,["demux-fps"]=30},
    }
    props["sub-lines"]={
        {start=80,["end"]=90,text="A subtitle line that should wrap cleanly inside the transcript side panel"},
    }
    props["input-bindings"]={
        {cmd="script-binding mpv_youtube_layout/share-1",key="Ctrl+c",priority=0,is_weak=false},
    }

    local mx,my=-1,-1
    local mockMp={}
    for k,v in pairs(mp) do mockMp[k]=v end
    mockMp.get_script_name=function() return "mpv_youtube_layout" end
    mockMp.get_opt=function(key)
        if key=="mpv-youtube-layout-worker" then return nil end
        return scriptOpts[key]
    end
    mockMp.get_property=function(k,d)
        local v=props[k]
        if v==nil then return d end
        return type(v)=="string" and v or tostring(v)
    end
    mockMp.get_property_number=function(k,d)
        local v=props[k]
        return type(v)=="number" and v or d
    end
    mockMp.get_property_osd=mockMp.get_property
    mockMp.get_property_native=function(k,d)
        local v=props[k]
        if v==nil then return d end
        return v
    end
    mockMp.set_property_native=function(k,v) props[k]=v return true end
    mockMp.set_property=function(k,v) props[k]=v return true end
    mockMp.commandv=function() end
    mockMp.command_native=function(arg)
        if type(arg)=="table" and arg[1]=="escape-ass" then return arg[2] end
        if type(arg)=="table" and arg[1]=="expand-path" then return arg[2] end
        return nil
    end
    mockMp.command_native_async=function() return 1 end
    mockMp.abort_async_command=function() end
    local created=false
    mockMp.create_osd_overlay=function(fmt)
        if fmt=="ass-events" and not created then created=true return overlay end
        return {res_x=0,res_y=0,data="",z=0,update=function() end,remove=function() end}
    end
    mockMp.get_osd_size=function() return 1280,720 end
    mockMp.get_mouse_pos=function() return mx,my end
    mockMp.get_time=function() return now end
    mockMp.register_event=function(name,cb) events[name]=cb end
    mockMp.observe_property=function(name,_,cb) observers[name]=cb end
    mockMp.add_hook=function() end
    mockMp.register_script_message=function() end
    mockMp.add_key_binding=function(_,name,cb) keyHandlers[name]=cb end
    mockMp.add_forced_key_binding=function(_,name,cb) keyHandlers[name]=cb end
    mockMp.remove_key_binding=function() end
    mockMp.add_periodic_timer=function(interval,cb)
        timers[#timers+1]={interval=interval,cb=cb}
        return {kill=function() end}
    end
    mockMp.add_timeout=function() return {kill=function() end} end

    local mockOptions={
        read_options=function(tbl)
            tbl.useSystemScroll=false
            for k,v in pairs(scriptOpts) do
                if tbl[k]~=nil then tbl[k]=v end
            end
        end
    }
    local savedMp=package.loaded["mp"]
    local savedOpts=package.loaded["mp.options"]
    package.loaded["mp"]=mockMp
    package.loaded["mp.options"]=mockOptions
    local chunk,err=loadfile("mpv-youtube-layout.lua")
    assert(chunk,err)
    local ok,runErr=pcall(chunk)
    package.loaded["mp"]=savedMp
    package.loaded["mp.options"]=savedOpts
    assert(ok,runErr)

    if events["file-loaded"] then events["file-loaded"]() end
    for name,cb in pairs(observers) do cb(name,props[name]) end
    local render=timers[#timers].cb
    local function step(n,seconds)
        for _=1,(n or 1) do now=now+(seconds or .08) render() end
    end
    step(1)
    local function move(x,y)
        mx,my=x,y
        keyHandlers.move()
    end
    -- Feed contact changes into the same state transition as Windows.
    local function contact(active)
        local _,scroll=debug.getupvalue(observers.focused,1)
        scroll.pad=scroll.pad or {id=0,poll=function() end,close=function() end}
        scroll.contact(scroll.pad,active)
    end
    fn({overlay=overlay,step=step,props=props,keys=keyHandlers,move=move,contact=contact})
end

local function escapePat(s)
    return s:gsub("([%(%)%.%%%+%-%*%?%[%^%$])","%%%1")
end

local function fontSizesFor(data,text)
    local sizes={}
    for fs in data:gmatch("\\fs([%d%.]+)\\b%d[^}]*}"..escapePat(text)) do
        sizes[#sizes+1]=tonumber(fs)
    end
    return sizes
end

-- Parse ASS drawing shapes (rect_cw / round_rect_cw) anchored at \pos(x,y).
local function shapesAt(data,targetX,targetY,colorHex)
    local out={}
    for line in data:gmatch("[^\n]+") do
        local x,y=line:match("\\pos%(([%-%d%.]+),([%-%d%.]+)%)")
        local plev,body=line:match("\\p(%d+)%}(.-)\\p0")
        if x and plev and (not targetX or math.abs(tonumber(x)-targetX)<2) and math.abs(tonumber(y)-targetY)<2 then
            if not colorHex or line:find("\\1c&H"..colorHex.."&",1,true) then
                local div=2^(tonumber(plev)-1)
                local maxX,maxY=0,0
                local nums={}
                for num in body:gmatch("[%-%d%.]+") do nums[#nums+1]=tonumber(num) end
                for i=1,#nums-1,2 do
                    if nums[i]>maxX then maxX=nums[i] end
                    if nums[i+1]>maxY then maxY=nums[i+1] end
                end
                out[#out+1]={w=maxX/div,h=maxY/div}
            end
        end
    end
    return out
end

local ok,err=pcall(function()
    -- 1. Default fontScale=1 preserves exact baseline \fs and container geometry.
    runCase({scale=1,fontScale=1,font="Arial"},function(ctx)
        local data=ctx.overlay.data
        local titleFs=fontSizesFor(data,"Sample Video")
        check("default title fs",titleFs[1] and math.abs(titleFs[1]-22.4)<.05,tostring(titleFs[1]))
        local hdFs=fontSizesFor(data,"HD")
        check("default HD badge fs",hdFs[1] and math.abs(hdFs[1]-7.84)<.05,tostring(hdFs[1]))
        local tcFs=fontSizesFor(data,"1:25 / 4:19:34")
        check("default timecode fs",tcFs[1] and math.abs(tcFs[1]-15.68)<.05,tostring(tcFs[1]))

        ctx.keys["stats-1"]()
        ctx.step(1)
        local sbox=shapesAt(ctx.overlay.data,10,10,"101010")
        check("default stats panel width",sbox[1] and math.abs(sbox[1].w-502)<1,sbox[1] and tostring(sbox[1].w) or "missing")
        local tab1=shapesAt(ctx.overlay.data,18,16)
        check("default stats tab width",tab1[1] and math.abs(tab1[1].w-116)<1,tab1[1] and tostring(tab1[1].w) or "missing")

        ctx.keys["stats-1"]()
        ctx.keys["settings-1"]()
        ctx.step(2)
        check("default settings menu renders",ctx.overlay.data:find("Playback speed",1,true)~=nil)
        check("Audio tracks in settings",ctx.overlay.data:find("}Audio tracks",1,true)~=nil)
        check("delays are nested",not ctx.overlay.data:find("delay",1,true))
    end)

    -- The wave threshold refers to actual volume even with 200% enabled.
    runCase({},function(ctx)
        ctx.props["volume-max"]=200
        local function speaker(percent,muted)
            ctx.props.volume,ctx.props.mute=percent,muted or false
            ctx.step(2)
            return ctx.overlay.data:match("\\pos%(185%.00,681%.00%)[^\n]-\\p1%}(.-){\\p0}")
        end
        local zero,low,high=speaker(0),speaker(50),speaker(51)
        check("mute and zero share an icon",zero and zero==speaker(75,true))
        check("one wave through 50%",low and low~=zero and low==speaker(1))
        check("second wave above 50%",high and low and #high>#low and high:sub(1,#low)==low)
        check("same two waves at normal and boosted volume",high and high==speaker(100) and high==speaker(200))
    end)

    -- Simulate a touchpad and a notched wheel with a controlled clock.
    -- At rest the second card's title is at y=472 on the 720p canvas.
    runCase({thumbnails=false},function(ctx)
        for i=3,12 do ctx.props.playlist[i]={filename=i..".mp4"} end
        ctx.move(480,320)
        local function down(amount)
            ctx.keys["wheel-down"]({event="press",scale=amount})
        end
        local function up(amount)
            ctx.keys["wheel-up"]({event="press",scale=amount})
        end
        local function titleY()
            return tonumber((ctx.overlay.data:match("\\pos%(440%.00,([%d%.]+)%)\\q2[^\n]-}Second item\n")))
        end
        local function close()
            ctx.keys["escape-1"]()
            ctx.contact(false)
            ctx.step(5)
        end
        local function sample(amount)
            down(amount)
            ctx.step(6,.02)
            local y=assert(titleY(),"missing card during opening")
            close()
            return y
        end
        local slow,normal,fast=sample(.25),sample(1),sample(4)
        check("wheel strength changes reveal speed",slow>normal and normal>fast)
        for i=1,6 do down(1) ctx.step(1,.02) end
        check("fast wheel ticks accelerate reveal",titleY()<normal)
        for i=1,14 do down(.25) ctx.step(1,.04) end
        check("opening momentum keeps the first row still",titleY()==472)
        ctx.step(4,.05)
        down(1)
        ctx.step(22,.03)
        check("next gesture scrolls one normal step",titleY()==328)
        close()

        -- The first gesture owns all of its ticks, regardless of when
        -- the panel lands. Leave the pointer still for the next gesture.
        for i=1,5 do down(1) ctx.step(2,.05) end
        ctx.step(3,.05)
        check("spaced ticks from the first flick do not browse after landing",titleY()==472)
        down(1)
        ctx.step(20,.03)
        check("a normal notch after landing works with a stationary cursor",titleY()==328)
        close()

        -- A touchpad may start the next swipe before inertial wheel events
        -- stop. Use a stationary pointer and no 160 ms gap in these cases.
        local function swipe()
            ctx.contact(true)
            for i=1,26 do down(.25) ctx.step(1,.016) end
            ctx.contact(false)
            for _,a in ipairs({.2,.15,.1,.06,.03}) do down(a) ctx.step(1,.016) end
        end
        swipe()
        check("the first touchpad swipe leaves the row in place",titleY()==472)
        ctx.contact(true)
        for _,a in ipairs({.125,.375,.5}) do down(a) ctx.step(1,.016) end
        ctx.step(20,.03)
        check("a second swipe during momentum preserves its first delta",titleY()==328)
        close()

        swipe()
        ctx.step(2,.04)
        ctx.contact(true)
        for i=1,8 do down(.125) ctx.step(1,.016) end
        ctx.step(20,.03)
        check("quick touchpad restart works without moving the pointer",titleY()==328)
        close()

        swipe()
        ctx.step(2,.04)
        ctx.contact(true)
        for i=1,10 do down(i/120) ctx.step(1,.012) end
        ctx.step(20,.03)
        check("a gentle restart retains subpixel input",titleY()==406)
        close()

        swipe()
        ctx.contact(true)
        for _,a in ipairs({.035,.04,.048,.055,.065,.08,.11,.15}) do
            down(a)
            ctx.step(1,.016)
        end
        ctx.step(20,.03)
        check("gradual reacceleration during coast starts browsing",titleY() and titleY()<440)
        close()

        for i=1,110 do down(.7*.97^i) ctx.step(1,.012) end
        ctx.step(20,.03)
        check("a long decelerating swipe does not drag the list",titleY()==472)
        close()

        swipe()
        down(.5)
        ctx.step(1,.016)
        down(.02)
        ctx.step(20,.03)
        check("an isolated spike during coast is ignored",titleY()==472)
        close()

        swipe()
        ctx.contact(true)
        up(.15)
        ctx.step(1,.016)
        up(.3)
        ctx.step(6)
        check("a deliberate reverse swipe closes after landing",not titleY())
        if titleY() then close() end

        ctx.contact(true)
        for i=1,100 do down(i<=30 and .125 or .5) ctx.step(1,.016) end
        ctx.contact(false)
        for _,a in ipairs({.25,.12,.05,.02,.125,.375,.5}) do down(a) ctx.step(1,.016) end
        check("one sustained touchpad swipe only opens the playlist",titleY()==472)
        ctx.contact(true)
        for _,a in ipairs({.125,.375,.5}) do down(a) ctx.step(1,.016) end
        ctx.step(20,.03)
        check("the next swipe moves one step with the pointer still",titleY()==328)
        close()

        -- Some touchpads report equal deltas on both sides of a finger lift.
        ctx.contact(true)
        for i=1,90 do down(i<=28 and .125 or .25) ctx.step(1,.016) end
        ctx.contact(false)
        ctx.step(2,.04)
        check("one long accelerating swipe keeps the first row still",titleY()==472)
        ctx.contact(true)
        for i=1,4 do down(.25) ctx.step(1,.016) end
        ctx.step(20,.03)
        check("equal-strength second swipe is counted from its first delta",titleY()==328)
        close()

        for i=1,20 do down(1) ctx.step(1,.04) end
        ctx.step(6,.04)
        check("a long wheel flick stays on the initial row",titleY()==472)
        for i=1,20 do down(1) ctx.step(1,.04) end
        ctx.step(20,.03)
        check("continuous fast wheel input reaches later rows",ctx.overlay.data:find("}Now playing",1,true)==nil
            and ctx.overlay.data:find("}11.mp4",1,true))
        close()

        for i=1,40 do down(.2) ctx.step(1,.04) end
        ctx.step(6,.04)
        check("long touchpad momentum stays on the initial row",titleY()==472)
        for i=1,40 do down(.2) ctx.step(1,.04) end
        ctx.step(20,.03)
        check("continuous fractional scrolling also reaches the list",ctx.overlay.data:find("}8.mp4",1,true))
        close()

        down(3)
        for _,amount in ipairs({2,1,.7,.5,.3,.15,.08,.03}) do
            ctx.step(2,.06)
            down(amount)
        end
        ctx.step(6,.04)
        check("slowly fading wheel deltas never move the cards",titleY()==472)
        up(1)
        ctx.step(5)
        check("a new upward scroll can close after a long flick",not titleY())
        if titleY() then close() end

        down(1)
        ctx.step(7,.08)
        ctx.keys.leave()
        ctx.step(16,.08)
        down(1)
        ctx.step(22,.03)
        check("scrolling works even after the cursor hides",titleY()==328)
        close()

        down(.25)
        ctx.step(5,.04)
        down(1)
        ctx.step(6,.04)
        check("a new gesture waits for the slow reveal",titleY()>=472)
        ctx.step(26,.03)
        check("an early second gesture is retained",titleY()==328)
        close()

        -- Some wheels and touchpads emit reverse ticks during a single flick.
        down(1)
        up(.05)
        ctx.step(3,.04)
        down(1)
        ctx.step(20,.04)
        check("a reversal before the first frame keeps the opening gesture intact",titleY()==472)
        close()

        down(.25)
        ctx.step(5,.04)
        local before=titleY()
        up(1)
        ctx.step(1,.04)
        check("a reverse tick mid-reveal never sends the cards back down",
            before and titleY() and titleY()<before)
        for i=1,10 do
            down(.5)
            ctx.step(1,.04)
            up(.05)
            ctx.step(1,.04)
        end
        check("mixed momentum after landing keeps the first row steady",titleY()==472)
        ctx.step(4,.05)
        up(1)
        ctx.step(5)
        check("a fresh upward gesture still dismisses More videos",not titleY())
        if titleY() then close() end

        ctx.keys["playlist-1"]()
        ctx.step(2,.02)
        down(1)
        ctx.step(25,.03)
        check("opening with V leaves the first wheel step available",titleY()==328)
    end)

    -- Touchpads can leave a subpixel remainder after matching wheel gestures.
    runCase({thumbnails=false},function(ctx)
        for i=3,12 do ctx.props.playlist[i]={filename=i..".mp4"} end
        local function wheel(dir,amount)
            ctx.keys["wheel-"..dir]({event="press",scale=amount})
        end
        local function open() return ctx.overlay.data:find("Second item",1,true) end
        ctx.keys["playlist-1"]()
        ctx.step(6)
        wheel("down",.2)
        wheel("down",.5)
        ctx.step(18)
        check("scrolling clips cards at their original top edge",ctx.overlay.data:find("\\clip(0,228,1280,720)",1,true))
        wheel("up",.2)
        wheel("up",.5)
        ctx.step(18)
        check("returning to top keeps playlist open",open())
        wheel("up",.2)
        wheel("up",.2)
        ctx.step(6)
        check("scrolling past top closes playlist",not open())
        check("closing gesture leaves volume alone",ctx.props.volume==60)
    end)

    -- Track rows scroll above a fixed delay editor in both branches.
    for _,kind in ipairs({"audio","sub"}) do
        runCase({fontScale=1.35},function(ctx)
            local sub=kind=="sub"
            local name=sub and "Subtitle" or "Audio"
            local tracks=ctx.props["track-list"]
            tracks[#tracks+1]={id=2,type=kind,title="Alternative"}
            local function press(key)
                ctx.keys[key.."-1"]()
                ctx.step(3)
            end
            local function has(label) return ctx.overlay.data:find("}"..label,1,true)~=nil end
            press("settings")
            for i=1,sub and 5 or 4 do press("down") end
            press("enter")
            check(name.." menu",has(name.." tracks") and has(name.." delay"))
            check(name.." track list",has("Alternative") and (not sub or has("Off")))
            check(name.." delay initially folded",not has("Reset") and has("0 ms"))
            ctx.move(1246,630)
            ctx.keys.left({event="press"})
            ctx.step(3)
            check(name.." reset and value shown",has("Reset") and has("0 ms"))
            local function headerX(suffix)
                return ctx.overlay.data:match("\\pos%(([%d%.]+),[^\n]-}"..name.." "..suffix)
            end
            check(name.." section labels align",headerX("tracks") and headerX("tracks")==headerX("delay"))
            press("up")
            press("enter")
            check(name.." track selected",ctx.props[sub and "sid" or "aid"]==2 and has(name.." delay"))
            press("skipRIGHT")
            check(name.." updated in place",has("Alternative") and has("+100 ms"))
            for i=3,30 do tracks[#tracks+1]={id=i,type=kind,title="Track "..i} end
            ctx.step(3)
            ctx.move(1100,210)
            for i=1,3 do ctx.keys["wheel-down"]({event="press",scale=1}) ctx.step() end
            check(name.." list scrolls without changing delay",not has("Alternative") and has("Track ") and has("+100 ms"))
            ctx.move(1100,600)
            ctx.keys["wheel-down"]({event="press",scale=1})
            ctx.step()
            check(name.." slider adjusts independently",has("Track ") and has("0 ms"))
        end)
    end

    -- Long menus have a fixed header and editor with a moving window of
    -- rows. Check the spring in flight as well as the final hit targets.
    for _,kind in ipairs({"audio","sub"}) do
        runCase({},function(ctx)
            local sub=kind=="sub"
            local tracks=ctx.props["track-list"]
            for i=1,18 do tracks[#tracks+1]={id=i,type=kind,title="Stream "..i} end
            local key=sub and "Ctrl+9" or "Ctrl+0"
            local id=sub and "sub-sync" or "sync"
            table.insert(ctx.props["input-bindings"],{
                key=key,cmd="script-binding mpv_youtube_layout/"..id.."-1",priority=1})
            local function click(x,y)
                ctx.move(x,y)
                ctx.keys.left({event="press"})
                ctx.step(3)
            end
            local function row(i)
                local pat="\\pos%(986%.00,([%d%.]+)%)\\q2[^\n]-}Stream "..i.." "
                return tonumber((ctx.overlay.data:match(pat)))
            end
            local function wheel(dir,amount)
                ctx.keys["wheel-"..dir]({event="press",scale=amount or 1})
                ctx.step()
            end
            ctx.keys["settings-1"]()
            ctx.step(3)
            click(1050,sub and 482 or 434)
            click(1246,630)
            ctx.move(1100,180)
            local start=assert(row(5),"missing fifth track")
            wheel("down",.5)
            check(kind.." tracks animate",row(5)<start and row(5)>start-72)
            check(kind.." partial tracks clipped",ctx.overlay.data:find("\\clip(0,128,1280,464)",1,true))
            wheel("down",.5)
            ctx.step(5)
            check(kind.." subtle spring",row(5)<start-144 and row(5)>start-154)
            ctx.step(20)
            check(kind.." track scroll settles",row(5)==start-144)
            click(1100,152)
            check(kind.." click after scroll",ctx.props[sub and "sid" or "aid"]==(sub and 3 or 4))
            wheel("up")
            ctx.step(20)
            wheel("up")
            check(kind.." upper edge gives",row(5)>start and row(5)<=start+12)
            ctx.step(20)
            check(kind.." upper edge returns",row(5)==start)
            ctx.move(1262,165)
            ctx.keys.left({event="down"})
            ctx.move(1262,461)
            ctx.step()
            ctx.keys.left({event="up"})
            check(kind.." drag to last track",row(18)==440)
            wheel("down")
            check(kind.." lower edge gives",row(18)<440 and row(18)>=428)
            ctx.step(20)
            check(kind.." lower edge returns",row(18)==440)
            ctx.move(1190,492)
            ctx.step(6)
            local data=ctx.overlay.data
            check(kind.." reset shortcut tooltip",data:find("}Reset "..(sub and "subtitle" or "audio").." delay",1,true)
                and data:find("}"..key,1,true))
        end)
    end

    -- Track lists reopen expanded. Each delay remembers its own disclosure.
    for _,kind in ipairs({"audio","sub"}) do
        runCase({},function(ctx)
            local sub=kind=="sub"
            local tracks=ctx.props["track-list"]
            tracks[#tracks+1]={id=1,type=kind,title="First",selected=true}
            tracks[#tracks+1]={id=2,type=kind,title="Second"}
            ctx.props[kind.."-delay"]=-.375
            local function click(x,y)
                ctx.move(x,y)
                ctx.keys.left({event="press"})
                ctx.step(3)
            end
            local function open()
                ctx.keys["settings-1"]()
                ctx.step(3)
                click(1050,sub and 482 or 434)
            end
            local function has(str) return ctx.overlay.data:find("}"..str,1,true)~=nil end
            open()
            check(kind.." folded delay shows offset",has("Second") and not has("Reset") and has("-375 ms"))
            click(1246,630)
            click(1246,sub and 291 or 339)
            check(kind.." tracks folded",has("First") and not has("Second") and has("Reset"))
            click(1246,492)
            check(kind.." both folded",not has("Second") and not has("Reset") and has("-375 ms"))
            click(1246,575)
            check(kind.." delay stays folded",has("Second") and not has("Reset"))
            click(1246,630)
            check(kind.." both expanded",has("Second") and has("Reset") and has("-375 ms"))
            click(1246,sub and 291 or 339)
            ctx.keys["escape-1"]()
            ctx.keys["settings-1"]()
            ctx.step(3)
            click(1050,sub and 434 or 482)
            check(kind.." leaves the other delay folded",not has("Reset") and has("0 ms"))
            ctx.keys["escape-1"]()
            open()
            check(kind.." remembers expanded delay",has("Second") and has("Reset") and has("-375 ms"))
            click(1246,492)
            ctx.keys["escape-1"]()
            open()
            check(kind.." remembers folded delay",has("Second") and not has("Reset") and has("-375 ms"))
        end)
    end

    -- 2. fontScale=1.35 scales text, keeps HD badge inside 14x9 box, expands containers.
    runCase({scale=1,fontScale=1.35,font="Lexend"},function(ctx)
        local data=ctx.overlay.data
        local titleFs=fontSizesFor(data,"Sample Video")
        check("1.35x title fs",titleFs[1] and math.abs(titleFs[1]-22.4*1.35)<.05,tostring(titleFs[1]))
        local hdFs=fontSizesFor(data,"HD")
        check("HD badge stays unscaled at 1.35x",hdFs[1] and math.abs(hdFs[1]-7.84)<.05,tostring(hdFs[1]))
        local tcFs=fontSizesFor(data,"1:25 / 4:19:34")
        check("1.35x timecode fs",tcFs[1] and math.abs(tcFs[1]-15.68*1.35)<.05,tostring(tcFs[1]))

        ctx.keys["stats-1"]()
        ctx.step(1)
        local sbox=shapesAt(ctx.overlay.data,10,10,"101010")
        check("1.35x stats panel width",sbox[1] and math.abs(sbox[1].w-678)<1,sbox[1] and tostring(sbox[1].w) or "missing")
        local tab1=shapesAt(ctx.overlay.data,18,16)
        check("1.35x stats tab width",tab1[1] and tab1[1].w>=156,tab1[1] and tostring(tab1[1].w) or "missing")

        -- Close stats, open playlist grid and verify wrapped title line step grew.
        ctx.keys["stats-1"]()
        ctx.keys["playlist-1"]()
        ctx.step(12)
        local ys={}
        -- Measure the white foreground, excluding each label's offset shadow.
        for y in ctx.overlay.data:gmatch("\\pos%([%-%d%.]+,([%-%d%.]+)%)\\q2\\fnLexend\\fs24%.19[^}]*\\1c&HFFFFFF&") do
            ys[#ys+1]=tonumber(y)
        end
        check("1.35x grid wrapped line step",#ys>=2 and math.abs((ys[2]-ys[1])-27)<1,#ys>=2 and tostring(ys[2]-ys[1]) or "count="..#ys)

        -- Close playlist, open chapters panel and check late timestamp pill widens beyond 62px.
        ctx.keys["playlist-1"]()
        ctx.keys["chapters-1"]()
        ctx.step(12)
        local cpw,cph=0,0
        for line in ctx.overlay.data:gmatch("[^\n]+") do
            if line:find("\\1c&H613B20&",1,true) then
                local plev,body=line:match("\\p(%d+)%}(.-)\\p0")
                if plev and body then
                    local div=2^(tonumber(plev)-1)
                    local nums={}
                    for num in body:gmatch("[%-%d%.]+") do nums[#nums+1]=tonumber(num) end
                    for i=1,#nums-1,2 do
                        if nums[i]/div>cpw then cpw=nums[i]/div end
                        if nums[i+1]/div>cph then cph=nums[i+1]/div end
                    end
                end
            end
        end
        check("1.35x chapter timestamp pill widens",cpw>70 and cph>=24,cpw.."x"..cph)
    end)

    -- 3. Extreme values clamp cleanly to [0.5, 2.0].
    runCase({scale=1,fontScale=0.1,font="Arial"},function(ctx)
        local titleFs=fontSizesFor(ctx.overlay.data,"Sample Video")
        check("fontScale lower clamp 0.5",titleFs[1] and math.abs(titleFs[1]-22.4*.5)<.05,tostring(titleFs[1]))
    end)
    runCase({scale=1,fontScale=5.0,font="Arial"},function(ctx)
        local titleFs=fontSizesFor(ctx.overlay.data,"Sample Video")
        check("fontScale upper clamp 2.0",titleFs[1] and math.abs(titleFs[1]-22.4*2)<.05,tostring(titleFs[1]))
    end)

    -- Measure the rendered tooltip and keycap using the real controller.
    runCase({},function(ctx)
        ctx.move(1096,620)
        ctx.step(8)
        local tip=assert(shapesAt(ctx.overlay.data,nil,566,"000000")[1],"missing copy tooltip")
        local cap=assert(shapesAt(ctx.overlay.data,nil,571,"FFFFFF")[1],"missing keycap")
        local wTip,wKey=tip.w-cap.w-20,cap.w-12
        check("Copy link or path width",wTip>104 and wTip<109,wTip)
        check("Ctrl+C width",wKey>35 and wKey<41,wKey)
        local function chapterWidth(title)
            ctx.props["chapter-list"][1].title=title
            ctx.move(500,400)
            ctx.step(2)
            local x=ctx.overlay.data:match("\\pos%(([%d%.]+),692%.?0*%)\\q2[^}]*}"..title)
            local pill=shapesAt(ctx.overlay.data,assert(tonumber(x))-16,672,"000000")[1]
            return pill.w-47
        end
        local narrow,wide=chapterWidth("ffffffffffff"),chapterWidth("oooooooooooo")
        check("narrow chapter title takes less space",narrow>0 and narrow<wide*.75,narrow.." vs "..wide)
    end)

    -- The shortcut list should animate through clipped partial rows, keep
    -- fractional wheel input, and settle on the same three-row distance.
    runCase({},function(ctx)
        for i=1,60 do
            table.insert(ctx.props["input-bindings"],{cmd="test",key="F"..i,priority=1,
                comment=string.format("Command %02d",i)})
        end
        ctx.keys["keys-1"]()
        ctx.step()
        ctx.move(200,180)
        local function y()
            return tonumber((ctx.overlay.data:match("\\pos%(27%.00,([%d%.]+)%)\\q2[^\n]-}Command 02\n")))
        end
        local origin=assert(y(),"missing shortcut")
        ctx.keys["wheel-down"]({event="press",scale=.5})
        ctx.step()
        check("shortcut list animates",y()<origin and y()>origin-39)
        check("shortcut rows clip beneath header",ctx.overlay.data:find("\\clip(0,49,",1,true))
        ctx.keys["wheel-down"]({event="press",scale=.5})
        ctx.step(25)
        check("fractional wheel deltas accumulate",y()==origin-78)
        ctx.keys["up-1"]()
        ctx.step()
        check("arrow navigation animates",y()>origin-78 and y()<origin-52)
        ctx.step(25)
        check("arrow settles on one row",y()==origin-52)
    end)

    runCase({},function(ctx)
        ctx.props.sid=false
        ctx.props.path="tests/timing.wav"
        ctx.props["sub-lines"]={}
        ctx.keys["transcript-1"]()
        ctx.step(8)
        local data=ctx.overlay.data
        local _,count=data:gsub("Repeated cue","")
        check("standalone LRC repeats",count==2)
        check("LRC inline timestamps removed",data:find("Enhanced cue",1,true) and not data:find("<00:",1,true))
        check("LRC offset and sorting",data:find("}0:01",1,true) and
            data:find("Out of order",1,true)<data:find("Enhanced cue",1,true))
    end)

    runCase({},function(ctx)
        ctx.props["video-params"]={w=1280,h=720,["max-cll"]=800}
        ctx.props["vo-passes"]={fresh={{desc="Test pass",last=1600,avg=1300,peak=5000,samples={1000,1600}}}}
        ctx.props["demuxer-cache-state"]={["reader-pts"]=1,["cache-end"]=6,
            ["seekable-ranges"]={{start=1,["end"]=6}}}
        ctx.props["perf-info"]={{name="Test counter",value=5}}
        ctx.props.avsync=.012
        ctx.keys["stats-1"]()
        for i,text in ipairs({"Buffer health","800 cd/m²","Test pass","Range 1","Video 1","12.0000","Test counter","Buffer health"}) do
            ctx.step(2)
            check("stats page "..i,ctx.overlay.data:find(text,1,true))
            ctx.keys["skipRIGHT-1"]()
        end
    end)

    -- At 2x, one notch near the expanded panel's left edge moves three
    -- 80-unit transcript rows or two 120-unit chapter rows.
    runCase({fontScale=2},function(ctx)
        ctx.props["time-pos"]=0
        for i=1,20 do
            ctx.props["chapter-list"][i]={time=(i-1)*30,title="Chapter "..i}
            ctx.props["sub-lines"][i]={start=(i-1)*30,text="Cue "..i}
        end
        for _,test in ipairs({{"chapters-1","Chapter ",3},{"transcript-1","Cue ",4}}) do
            ctx.keys[test[1]]()
            ctx.step(10)
            ctx.move(780,180)
            ctx.keys["wheel-down"]({event="press",scale=1})
            ctx.step(24)
            local first=ctx.overlay.data:match("}"..test[2].."(%d+)")
            check("scaled wheel distance for "..test[1],tonumber(first)==test[3],first)
        end
    end)
end)

if not ok then
    failures=failures+1
    mp.msg.error("FAIL","test error",tostring(err))
end
print("Failures:",failures)
mp.commandv("quit",failures)
