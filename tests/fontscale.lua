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
    local function step(n)
        for _=1,(n or 1) do now=now+.08 render() end
    end
    step(1)
    local function move(x,y)
        mx,my=x,y
        keyHandlers.move()
    end
    fn({overlay=overlay,step=step,props=props,keys=keyHandlers,move=move})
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
    end)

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
        for y in ctx.overlay.data:gmatch("\\pos%([%-%d%.]+,([%-%d%.]+)%)\\q2\\fnLexend\\fs24%.19") do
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
