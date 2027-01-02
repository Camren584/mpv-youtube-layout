-- mpv YouTube Layout. All drawing, input regions and pointer coordinates share
-- one logical canvas. Keep this file self contained for drop-in installs.
local mp = require "mp"
local utils = require "mp.utils"
local assdraw = require "mp.assdraw"
local opts = {
    scale = 1, fontScale = 1, hideDelay = 2.6, pauseHideDelay = 3, skipBy = 5, skipByMore = 10, volumeStep = 5,
    showShortcutTooltip = true, showChapterTooltip = true, thumbnails = true, preloadThumbnails = true,
    thumbnailSize = 360, networkPreviews = false, showPictureInPictureButton = true,
    useSystemScroll = true, playlistScrollStep = 0, -- positive row fractions override system scrolling
    pipGeometry = "30%+-18+-18", pipAllWorkspaces = true, shortcuts = true,
    font = "Arial", seekbarFgColor = "3300FF",
    preferEnglishDialogue = true, repairClosedCaptions = true,
}
local layout="mpv-youtube-layout"
local workerOption=layout.."-worker"
local normalizer=layout.."-norm"
local get, num, native = mp.get_property, mp.get_property_number, mp.get_property_native
local set, cmd, clock = mp.set_property_native, mp.commandv, mp.get_time
local fmt, min, max, floor, abs = string.format, math.min, math.max, math.floor, math.abs
local function clamp(x, a, b) return max(a, min(x, b)) end
local function round(x) return floor(x + .5) end
local windows=package.config:sub(1,1)=="\\"
local tmp=windows and (os.getenv("TEMP") or os.getenv("TMP")) or (os.getenv("TMPDIR") or "/tmp")
local function tempBase(token) return utils.join_path(tmp,layout.."-"..token) end

-- The same file runs in a private, paused mpv for local scrubbing. Keep the
-- demuxer and decoder open across seeks. Only one numeric request can be in
-- flight, and a rename publishes each complete frame to the parent.
local function previewWorker(base)
    local ready,busy=false,false
    local last=clock()
    mp.register_event("playback-restart",function()
        ready=true
        if not busy then return end
        local frame=mp.command_native({"screenshot-raw","video","bgra"})
        if not frame or frame.format~="bgra" then return cmd("quit",1) end
        local file=io.open(base..".part","wb")
        if not file then return cmd("quit",1) end
        local bytes=frame.w*4
        if frame.stride==bytes then file:write(frame.data)
        else
            for row=0,frame.h-1 do
                local off=row*frame.stride
                file:write(frame.data:sub(off+1,off+bytes))
            end
        end
        file:close()
        if not os.rename(base..".part",base..".ready") then return cmd("quit",1) end
        busy=false
        last=clock()
    end)
    mp.add_periodic_timer(.008,function()
        if clock()-last>20 then return cmd("quit") end
        if busy or not ready then return end
        local req=io.open(base..".req","r")
        if not req then return end
        local t=tonumber(req:read("*l"))
        local mode=req:read("*l")
        req:close()
        if not t or not os.remove(base..".req") then return end
        last,busy=clock(),true
        cmd("seek",t,mode=="quick" and "absolute+keyframes" or "absolute+exact")
    end)
end
local token=mp.get_opt(workerOption)
if token and token:match("^%d+%-%d+%-%d+$") then
    previewWorker(tempBase(token))
    return
end
require("mp.options").read_options(opts,layout)
local function fontScale() return clamp(opts.fontScale,.5,2) end

local function timecode(t)
    t = max(0, floor(t or 0))
    if t >= 3600 then return fmt("%d:%02d:%02d", floor(t/3600), floor(t/60)%60, t%60) end
    return fmt("%d:%02d", floor(t/60), t%60)
end
local function clean(s) return tostring(s or ""):gsub("[%c]+"," "):gsub("^%s+",""):gsub("%s+$","") end
-- Measure in ems, without splitting UTF-8 characters when shortening a title.
local function fit(s, size, limit, bold)
    size = size * fontScale()
    s = clean(s)
    local w = 0
    local mul = bold and 1.08 or 1
    for i,c in s:gmatch("()([%z\1-\127\194-\244][\128-\191]*)") do
        local em = c:match("[iljI'.,:;!| ]") and .28
            or c:match("[ft()%-%/%[%]]") and .34
            or c=="r" and .38
            or c:match("[mwMW@%%]") and .88
            or #c >= 3 and 1
            or c:match("%u") and .67
            or (c:match("%d") or c=="+") and .56
            or .53
        w = w + em*size*mul
        if limit and w > limit - size then return s:sub(1,i-1).."…",limit end
    end
    return s,w
end
local W,H,scale,X,Y,now,opacity,events,hits,hot
local red,white,black = opts.seekbarFgColor, "FFFFFF","000000"
local overlay = mp.create_osd_overlay("ass-events")
overlay.z = 1000
local s = {playlist={},fade=1, last=clock(), frame=0, chapters={}, tracks={}, mx=-1, my=-1,
    spin=0, vol=0, seek=0, dock=0, grid=0, stats=false, offset=0, actions={}, keys={}}
local scroll={}
local function wake() s.last=clock() s.refresh=0 end
local function flash(label, icon)
    s.flash={text=label,icon=icon,at=clock()}
end
local function chapterAt(t)
    local a,b = 0,#s.chapters
    while a<b do
        local i = math.ceil((a+b)/2)
        if s.chapters[i].time<=t then a=i else b=i-1 end
    end
    return a,s.chapters[a]
end
-- The frame on screen can be just before a chapter's timestamp. mpv
-- remembers the selected chapter even while paused or still seeking.
local function currentChapter()
    local index=num("chapter")
    if not index then return chapterAt(num("time-pos",s.time or 0)) end
    return index+1,s.chapters[index+1]
end
local function title(c,i) return c.title and c.title~="" and c.title or "Chapter "..i end
local function inside(x,y,w,h) return X>=x and X<x+w and Y>=y and Y<y+h end
local function region(id,x,y,w,h,fn,tip,action)
    local item={id=id,x=x,y=y,w=w,h=h,fn=fn,tip=tip,action=action}
    hits[#hits+1]=item
    if inside(x,y,w,h) then hot=item return true end
end
local function color(c,a)
    return fmt("\\1c&H%s&\\alpha&H%02X&",c or white,round(255*(1-clamp((a or 1)*opacity,0,1))))
end
local function box(x,y,w,h,r,c,a)
    if w<=0 or h<=0 or opacity<=0 then return end
    local p=assdraw.ass_new()
    p:an(7)
    p:pos(x,y)
    p:append("{\\bord0\\shad0"..color(c,a).."}")
    p:draw_start()
    r = min(r or 0,w/2,h/2)
    if r>0 then p:round_rect_cw(0,0,w,h,r) else p:rect_cw(0,0,w,h) end
    p:draw_stop()
    events[#events+1]=p.text
end
local function dot(x,y,r,c,a) box(x-r,y-r,r*2,r*2,r,c,a) end
local escaped,escapeCount={},0
local function label(x,y,str,size,align,bold,c,a,shadow)
    if opacity<=0 then return end
    str=clean(str)
    if str=="" then return end
    if not escaped[str] then
        if escapeCount>600 then escaped,escapeCount={},0 end
        escaped[str]=mp.command_native({"escape-ass",str})
        escapeCount=escapeCount+1
    end
    -- With mpv's boxed native OSD, ASS \shad shadows the whole rectangle.
    -- Draw the glyphs themselves behind the title and preview labels.
    if shadow then label(x+1,y+1,str,size,align,bold,black,(a or 1)*.5) end
    events[#events+1]=fmt("{\\an%d\\pos(%.2f,%.2f)\\q2\\fn%s\\fs%.2f\\b%d\\bord0\\shad0%s}%s",
        align or 5,x,y,opts.font,size*1.12*fontScale(),bold and 1 or 0,color(c,a),escaped[str])
end

-- Original vector icons. Coordinates are local to a 24 by 24 view box.
local paths={
    play="m 5 4 b 5 2 6 2 8 3 l 21 11 b 22 12 22 12 21 13 l 8 21 b 6 22 5 22 5 20",
    pause="m 5 3 l 10 3 10 21 5 21 m 14 3 l 19 3 19 21 14 21",
    next="m 4 4 l 16 12 4 20 m 17 4 l 20 4 20 20 17 20",
    prev="m 20 4 l 8 12 20 20 m 4 4 l 7 4 7 20 4 20",
    close="m 3 5 l 5 3 12 10 19 3 21 5 14 12 21 19 19 21 12 14 5 21 3 19 10 12",
    up="m 3 15 l 12 6 21 15 19 17 12 10 5 17",
    right="m 8 4 l 10 2 20 12 10 22 8 20 16 12",
    back="m 16 4 l 14 2 4 12 14 22 16 20 8 12",
    full="m 2 2 l 11 2 11 4 6 4 11 9 9 11 4 6 4 11 2 11 m 22 22 l 13 22 13 20 18 20 13 15 15 13 20 18 20 13 22 13",
    down="m 3 9 l 5 7 12 14 19 7 21 9 12 18",
    exit="m 2 3 l 3 2 9 7 9 4 11 4 11 11 4 11 4 9 7 9 m 22 21 l 21 22 15 17 15 20 13 20 13 13 20 13 20 15 17 15",
    gear="m 9 1 l 15 1 16 4 18 5 21 5 23 10 21 12 21 14 23 16 20 21 17 20 15 21 14 23 9 23 8 20 6 19 3 20 1 15 3 13 3 11 1 9 4 4 7 5 9 4 m 11 3 l 10 6 7 7 5 6 3 9 5 10 5 14 3 15 5 18 7 17 10 19 11 21 13 21 14 19 17 18 19 19 21 16 19 15 19 11 21 9 20 7 17 7 14 5 13 3 m 12 7 b 19 7 19 17 12 17 5 17 5 7 12 7 m 12 9 b 8 9 8 15 12 15 16 15 16 9 12 9",
    check="m 2 12 l 4 10 9 15 20 4 22 6 9 19",
    loop="m 3 6 l 16 6 16 2 22 7 16 12 16 8 5 8 5 13 3 13 m 21 18 l 8 18 8 22 2 17 8 12 8 16 19 16 19 11 21 11",
    list="m 2 4 l 21 4 21 6 2 6 m 2 11 l 13 11 13 13 2 13 m 2 18 l 13 18 13 20 2 20 m 16 10 l 23 15 16 20",
    share="m 1 21 b 2 12 5 7 12 7 l 12 1 24 11 12 22 12 16 b 6 16 4 19 1 21 m 4 17 b 7 14 10 14 14 14 l 14 18 21 11 14 5 14 9 b 9 9 6 11 4 17",
    text="m 1 4 l 23 4 23 19 13 19 8 23 8 19 1 19 m 3 6 l 3 17 10 17 10 19 12 17 21 17 21 6 m 6 9 l 18 9 18 11 6 11 m 6 13 l 14 13 14 15 6 15",
    moon="m 12 1 b 6 1 1 6 1 12 1 18 6 23 12 23 17 23 20 20 22 16 l 21 15 b 14 16 10 9 13 2 l 12 1 m 10 3 b 8 11 13 16 19 17 17 20 15 21 12 21 7 21 3 17 3 12 3 8 6 4 10 3 m 16 2 l 20 5 19 6 15 4 m 22 8 l 23 13 21 13 20 9",
    speed="m 18 3 l 17 5 b 11 1 3 5 3 12 3 17 7 21 12 21 18 21 22 16 21 10 l 23 10 b 24 17 19 23 12 23 6 23 1 18 1 12 1 3 11 -2 18 3 m 11 10 l 21 5 22 6 14 14 b 11 16 8 12 11 10",
    quality="m 1 6 l 5 6 b 6 2 12 2 13 6 l 23 6 23 8 13 8 b 12 12 6 12 5 8 l 1 8 m 9 5 b 6 5 6 9 9 9 12 9 12 5 9 5 m 1 16 l 11 16 b 12 12 18 12 19 16 l 23 16 23 18 19 18 b 18 22 12 22 11 18 l 1 18 m 15 15 b 12 15 12 19 15 19 18 19 18 15 15 15",
    replay="m 4 2 l 7 5 b 19 -3 30 15 18 21 10 26 2 20 2 13 l 5 13 b 6 21 18 23 20 14 21 8 15 3 9 7 l 12 10 4 10",
}
do
    local frame="m 3 3 l 21 3 b 23 3 24 4 24 6 l 24 18 b 24 20 23 21 21 21 l 3 21 b 1 21 0 20 0 18 l 0 6 b 0 4 1 3 3 3 m 3 5 b 2 5 2 5 2 6 l 2 18 b 2 19 2 19 3 19 l 21 19 b 22 19 22 19 22 18 l 22 6 b 22 5 22 5 21 5"
    paths.pip=frame.." m 12 11 l 20 11 20 17 12 17"
    paths.screen=frame
    paths.theater=frame.." m 2 15 l 22 15 22 17 2 17 m 10 6 l 7 10 10 13 9 14 4 10 9 5 m 14 6 l 15 5 20 10 15 14 14 13 17 10"
    paths.camera="m 1 6 l 6 6 8 3 16 3 18 6 23 6 23 21 1 21 m 3 8 l 3 19 21 19 21 8 17 8 15 5 9 5 7 8 m 12 8 b 19 8 19 18 12 18 5 18 5 8 12 8 m 12 10 b 8 10 8 16 12 16 16 16 16 10 12 10"
    paths.cc=frame.." m 11 10 b 10 6 4 7 4 12 4 17 10 18 11 14 l 9 13 b 8 16 6 15 6 12 6 9 8 8 9 11 m 20 10 b 19 6 13 7 13 12 13 17 19 18 20 14 l 18 13 b 17 16 15 15 15 12 15 9 17 8 18 11"
    local ring="m 12 1 b 27 1 27 23 12 23 -3 23 -3 1 12 1 m 12 3 b 0 3 0 21 12 21 24 21 24 3 12 3"
    paths.info=ring.." m 11 6 l 13 6 13 8 11 8 m 11 10 l 13 10 13 18 11 18"
    paths.clock="m 12 0 b 28 0 28 24 12 24 -4 24 -4 0 12 0 m 12 3 b 0 3 0 21 12 21 24 21 24 3 12 3 m 11 5 l 14 5 14 11 18 14 16 16 11 13"
    paths.pencil="m 3 16 l 15 4 20 9 8 21 2 22 m 17 2 l 18 1 b 19 0 20 0 21 1 l 23 3 b 24 4 24 5 23 6 l 22 7"
    paths.sound=ring.." m 6 10 l 8 10 8 14 6 14 m 11 6 l 13 6 13 18 11 18 m 16 9 l 18 9 18 15 16 15"
    local speaker="m 0 12 b 0 9 2 7 4 6 l 11 2 b 12 1 13 1 13 3 l 13 21 b 13 23 12 23 11 22 l 4 18 b 2 17 0 15 0 12"
    local outline=speaker.." m 11 4 l 5 8 b 1 10 1 14 5 16 l 11 20"
    local inner=" m 16 6 b 20 9 20 15 16 18 15 18 15 17 15 16 18 14 18 10 15 8 15 7 15 6 16 6"
    local outer=" m 19 3 b 26 8 26 16 19 21 18 21 18 20 18 19 23 15 23 9 18 5 18 4 18 3 19 3"
    paths.lowVolume=speaker..inner
    paths.volume=paths.lowVolume..outer
    paths.boost=outline..inner..outer
    paths.muted=outline.." m 16 8 b 15 7 14 9 15 10 l 17 12 15 14 b 14 15 15 17 16 16 l 19 13 22 16 b 23 17 24 15 23 14 l 21 12 23 10 b 24 9 23 7 22 8 l 19 11"
    paths.audioTracks="m 10 2 b 17 2 17 12 10 12 3 12 3 2 10 2 m 10 4 b 6 4 6 10 10 10 14 10 14 4 10 4"
        .." m 1 22 b 1 10 19 10 19 22 19 23 17 23 17 22 17 13 3 13 3 22 3 23 1 23 1 22"
        .." m 17 2 b 21 5 21 9 17 12 16 12 15 11 16 10 18 8 18 6 16 4 15 3 16 2 17 2"
        .." m 20 0 b 25 4 25 10 20 14 19 14 18 13 19 12 23 9 23 5 19 2 18 1 19 0 20 0"
end
local function volumeIcon(level)
    return level<=0 and "muted" or level<=50 and "lowVolume" or "volume"
end
local function icon(name,x,y,d,c,a,angle)
    if name=="audio-delay" or name=="sub-delay" then
        local audio=name=="audio-delay"
        icon(audio and "audioTracks" or "cc",x-d*.05,y-d*.08,d*.92,c,a)
        local cx,cy=x+d*.28,y+d*.27
        dot(cx,cy,d*.32,"151515",a)
        icon("clock",cx,cy,d*.54,c,a)
        return
    elseif name=="more" then
        for i=-1,1 do dot(x+i*d*.3,y,d*.085,c,a) end
        return
    end
    if not paths[name] then return end
    events[#events+1]=fmt("{\\an7\\pos(%.2f,%.2f)\\org(%.2f,%.2f)\\frz%.2f\\bord0\\shad0\\fscx%.2f\\fscy%.2f%s\\p1}%s{\\p0}",
        x-d/2,y-d/2,x,y,angle or 0,d*100/24,d*100/24,color(c,a),paths[name])
end


-- Seek frames use numeric keys. Playlist covers use normalized file paths.
local thumbs={cache={},active={},wanted={},failed={},serial=0}
local coverW,coverH=480,270
local decoder=windows and mp.command_native({"expand-path","~~exe_dir/mpv.exe"}) or "mpv"
local script=debug and debug.getinfo(1,"S").source:match("^@(.+)$")
if script then script=mp.command_native({"normalize-path",script}) end
local function ticket()
    thumbs.serial=thumbs.serial+1
    return fmt("%d-%d-%d",utils.getpid(),floor(clock()*1000),thumbs.serial)
end
local function stopWorker()
    local worker=thumbs.worker
    thumbs.worker=nil
    if worker then mp.abort_async_command(worker.job) end
end
local function removeThumb(t)
    if t.path then os.remove(t.path) end
end
local function clearOverlay(id)
    cmd("overlay-remove",id)
    local previous=thumbs.active[id]
    if previous.sheet then removeThumb(previous.sheet) end
    thumbs.active[id]=nil
end
local function flushThumbs(keepCovers)
    for id in pairs(thumbs.active) do clearOverlay(id) end
    thumbs.active,thumbs.wanted={},{}
    stopWorker()
    if thumbs.job then mp.abort_async_command(thumbs.job.id) thumbs.job=nil end
    local retained={}
    for key,t in pairs(thumbs.cache) do
        if keepCovers and type(key)=="string" then retained[key]=t else removeThumb(t) end
    end
    thumbs.cache,thumbs.queue=retained,nil
    thumbs.hoverKey,thumbs.warmed=nil,nil
    thumbs.failed,thumbs.cold={},nil
end
-- mpv composites BGRA above ASS. Cut out a small rounded window for the
-- time label as well as the corners, once per decoded cover.
local function roundTile(path,w,h,badge,badgeH)
    local file=io.open(path,"r+b")
    if not file then return end
    local r=round(min(w,h)*.06)
    local clear=string.rep("\0",r*4)
    for j=0,r-1 do
        local cut=round(r-math.sqrt(r*r-(r-j-.5)^2))
        if cut>0 then
            for _,row in ipairs({j,h-1-j}) do
                file:seek("set",row*w*4)
                file:write(clear:sub(1,cut*4))
                file:seek("set",((row+1)*w-cut)*4)
                file:write(clear:sub(1,cut*4))
            end
        end
    end
    local plainOffset=0
    if badge then
        -- The small Previous/Next tooltip needs the same cover without
        -- the badge. Keep it at a second offset to avoid decoding twice.
        file:seek("set",0)
        local plain=file:read(w*h*4)
        if plain and #plain==w*h*4 then
            file:seek("set",w*h*4)
            if file:write(plain) then plainOffset=w*h*4 end
        end
        local line=string.rep("\0",badge*4)
        for j=0,badgeH-1 do
            local d=max(0,3.5-min(j,badgeH-1-j))
            local cut=round(4-math.sqrt(16-d*d))
            file:seek("set",((h-8-badgeH+j)*w+w-8-badge+cut)*4)
            file:write(line:sub(1,(badge-2*cut)*4))
        end
    end
    file:close()
    return plainOffset
end
local function frameKey(time)
    return clamp(round(time*2)/2,0,max(0,s.duration-.15))
end
local function preview(id,time,x,y,w,h,source)
    if not opts.thumbnails or not tmp or not (source or s.source) then return end
    local key=source or frameKey(time)
    if id==40 and not source and key~=thumbs.hoverKey then
        thumbs.hoverKey,thumbs.hoverSince=key,now
    end
    local display=key
    if id==40 and not source and not thumbs.cache[key] then
        local dist=clamp(s.duration/25,2,15)
        for k in pairs(thumbs.cache) do
            if type(k)=="number" and abs(k-key)<dist then display,dist=k,abs(k-key) end
        end
        -- Bridge short gaps while scrubbing, but never hold an unrelated
        -- picture indefinitely when the pointer stops.
        local last=thumbs.active[40]
        if display==key and last and type(last.key)=="number" and now-thumbs.hoverSince<.75 then
            display=last.key
        end
    end
    local t=thumbs.cache[display]
    thumbs.wanted[id]={key=display,target=key,x=round(x*scale),y=round(y*scale),w=round(w*scale),h=round(h*scale)}
    if t then t.used=now return true end
end
local function chapterPreview(time)
    if not opts.thumbnails or not tmp or not s.source then return end
    local key=frameKey(time)
    local tile=thumbs.cache[key]
    if tile then tile.used=now end
    if (not tile or tile.quick) and not thumbs.failed[key] and not thumbs.chapterRequest then
        thumbs.chapterRequest=key
    end
    return tile
end
local function coverKey(item)
    local path=item and item.filename
    if not opts.thumbnails or not tmp or not path or item.cover==false then return end
    if item.cover==nil then
        -- Never probe URLs, pipes or network shares to populate the playlist.
        if path:find("://",1,true) or path:match("^[/\\][/\\]") or path=="-" then
            item.cover=false
            return
        end
        local info=utils.file_info(path)
        if not info or not info.is_file then item.cover=false return end
        item.cover=mp.command_native({"normalize-path",path})
    end
    return item.cover
end
local function storeFrame(key,path,w,h,duration,quick)
    local file=utils.file_info(path)
    if not file or file.size~=w*h*4 then os.remove(path) return false end
    local count,oldest=0,nil
    for k,t in pairs(thumbs.cache) do
        -- Background covers must not evict recently scrubbed timeline frames.
        if type(k)==type(key) then
            count=count+1
            if not oldest or t.used<thumbs.cache[oldest].used then oldest=k end
        end
    end
    if thumbs.cache[key] then
        removeThumb(thumbs.cache[key])
    elseif count>=32 then
        removeThumb(thumbs.cache[oldest])
        thumbs.cache[oldest]=nil
    end
    local stamp=duration and duration>0 and timecode(duration)
    local badge=stamp and round(select(2,fit(stamp,16,nil,true)))+14
    local badgeH=stamp and max(24,round(20*fontScale()))
    local plainOffset=roundTile(path,w,h,badge,badgeH)
    thumbs.cache[key]={path=path,w=w,h=h,used=clock(),stamp=stamp,badge=badge,badgeH=badgeH,
        plainOffset=plainOffset,quick=quick}
    s.refresh=0
    return true
end
local function previewSize()
    local w=round(clamp(opts.thumbnailSize,100,640))
    return w,round(w/clamp(num("video-out-params/aspect",16/9),.55,3))
end
local function decoderArgs()
    return {decoder,"--no-config","--no-load-scripts","--no-ytdl","--no-terminal","--no-osc",
        "--no-audio","--no-sub","--sub-auto=no","--audio-file-auto=no","--vd-lavc-threads=2",
        "--network-timeout=5"}
end
local function startWorker()
    if thumbs.worker or thumbs.cold or not script or not s.source or s.source:find("://",1,true) then return end
    local w,h=previewSize()
    local id=ticket()
    local worker={base=tempBase(id),w=w,h=h,last=now}
    thumbs.worker=worker
    local args=decoderArgs()
    for _,v in ipairs({"--vo=null","--pause","--keep-open=yes","--script="..script,
        "--vd-lavc-skiploopfilter=all","--vd-lavc-fast=yes",
        "--script-opts="..workerOption.."="..id,"--vf=scale="..w..":"..h..":flags=fast_bilinear,format=bgra","--",s.source}) do
        args[#args+1]=v
    end
    worker.job=mp.command_native_async({name="subprocess",args=args,playback_only=true},function()
        for _,ext in ipairs({".pending",".req",".part",".ready"}) do os.remove(worker.base..ext) end
        if thumbs.worker==worker then
            thumbs.worker=nil
            thumbs.cold=true
            mp.msg.verbose("Preview worker exited. Using single-frame decoder.")
        end
    end)
end
local function pollWorker()
    local worker=thumbs.worker
    if not worker then return end
    if not worker.key then
        if now-worker.last>10 then stopWorker() end
        return
    end
    local ready=worker.base..".ready"
    if utils.file_info(ready) then
        local path=tempBase(ticket())..".bgra"
        if os.rename(ready,path) and storeFrame(worker.key,path,worker.w,worker.h,nil,worker.quick) then
            worker.key,worker.last=nil,now
            return
        end
    elseif now-worker.last<3 then return end
    -- A slow or incompatible worker must not block future requests.
    thumbs.cold=true
    stopWorker()
end
local function requestFrame(key,quick)
    local worker=thumbs.worker
    if worker.key then return end
    local pending=worker.base..".pending"
    local req=io.open(pending,"w")
    if req then
        local written=req:write(tostring(key),"\n",quick and "quick" or "exact","\n")
        if not req:close() or not written then req=nil end
    end
    if req and os.rename(pending,worker.base..".req") then
        worker.key,worker.quick,worker.last=key,quick,now
    else
        thumbs.cold=true
        stopWorker()
    end
end
-- One-shot decodes are used for other playlist files, direct HTTP(S) URLs
-- and builds without screenshot-raw support. Failure is isolated per key.
local function decode(key,background)
    local cover=type(key)=="string"
    local path=tempBase(ticket())..".bgra"
    local w,h=previewSize()
    if cover then w,h=coverW,coverH end
    local cache=thumbs.cache
    local args=decoderArgs()
    if cover then
        args[#args+1]="--terminal=yes"
        args[#args+1]="--no-input-terminal"
        args[#args+1]="--no-msg-color"
        args[#args+1]="--term-playing-msg=layout-duration=${=duration}"
    end
    local filter=cover and fmt("lavfi=[scale=%d:%d:force_original_aspect_ratio=increase,crop=%d:%d,format=bgra]",w,h,w,h)
        or "scale="..w..":"..h..",format=bgra"
    for _,v in ipairs({"--frames=1",cover and "--hr-seek=no" or "--hr-seek=yes",
        "--start="..(cover and "10%" or key),"--vf="..filter,"--of=rawvideo","--ovc=rawvideo",
        "--o="..path,"--",cover and key or s.source}) do args[#args+1]=v end
    local job={key=key,background=background}
    thumbs.job=job
    job.id=mp.command_native_async({name="subprocess",args=args,playback_only=true,
        capture_stdout=cover,capture_stderr=cover},function(ok,res)
        if job.timeout then job.timeout:kill() end
        if thumbs.job==job then thumbs.job=nil end
        if cache~=thumbs.cache or job.cancelled then os.remove(path) return end
        local log=ok and cover and ((res.stdout or "")..(res.stderr or ""))
        local duration=log and tonumber(log:match("layout%-duration=([%d%.]+)") or "")
        if not ok or res.status~=0 or not storeFrame(key,path,w,h,duration) then
            os.remove(path)
            thumbs.failed[key]=true
            mp.msg.verbose("No preview for "..tostring(key))
        elseif cover then
            mp.msg.verbose("Playlist thumbnail cached")
        end
    end)
    if cover then
        job.timeout=mp.add_timeout(8,function()
            if thumbs.job==job then mp.abort_async_command(job.id) end
        end)
    end
end
local function gridColumns()
    return W>=880 and 3 or W>=545 and 2 or 1
end

-- Start with the current row, then look ahead and behind. Keep the
-- preload window smaller than the cache to allow for manual jumps.
local function preloadCovers()
    if not opts.preloadThumbnails or not opts.thumbnails or not tmp or #s.playlist<2
        or thumbs.job or (thumbs.worker and thumbs.worker.key) or native("seeking") then return end
    local cols=gridColumns()
    local row=s.panel=="playlist" and floor(s.offset) or floor(num("playlist-pos",0)/cols)
    local anchor=clamp(row*cols+1,1,#s.playlist)
    local q=thumbs.queue
    if not q or q.anchor~=anchor then
        q={anchor=anchor,next=1}
        local first=clamp(anchor-6,1,max(1,#s.playlist-23))
        for i=anchor,min(#s.playlist,first+23) do q[#q+1]=i end
        for i=anchor-1,first,-1 do q[#q+1]=i end
        -- Protect the overlap before inserting any new covers. Otherwise
        -- returning to an earlier row can evict the very next item in line.
        for _,i in ipairs(q) do
            local item=s.playlist[i]
            local tile=thumbs.cache[item.cover or item.filename]
            if tile then tile.used=now end
        end
        thumbs.queue=q
    end
    while q[q.next] do
        local key=coverKey(s.playlist[q[q.next]])
        q.next=q.next+1
        if key and not thumbs.cache[key] and not thumbs.failed[key] then
            decode(key,true)
            break
        end
    end
end
-- Keep the playlist grid or the strip of chapter previews in one bitmap.
-- Only changed rows need writing, and a single column can be copied as-is.
local function writeRow(sheet,slot,cells,first)
    local stride=sheet.tileW*4
    local size=stride*sheet.tileH
    local tiles={}
    for col=1,sheet.cols do
        local path=cells[first+col]
        if path then
            local file=io.open(path,"rb")
            if not file then return false end
            local pixels=file:read(size)
            file:close()
            if not pixels or #pixels~=size then return false end
            tiles[col]=pixels
        end
    end
    local out=io.open(sheet.path,sheet.version==0 and "wb" or "r+b")
    if not out then return false end
    out:setvbuf("full",262144)
    local ok=out:seek("set",slot*sheet.pitch*sheet.w*4)
    if sheet.cols==1 then
        ok=ok and out:write(tiles[1] or string.rep("\0",size))
    else
        local blank=string.rep("\0",stride)
        local space=string.rep("\0",sheet.gap*4)
        local line={}
        for y=0,sheet.tileH-1 do
            local offset=y*stride
            for col=1,sheet.cols do
                local tile=tiles[col]
                line[col]=tile and tile:sub(offset+1,offset+stride) or blank
            end
            if not ok or not out:write(table.concat(line,space)) then ok=false break end
        end
    end
    if not out:close() or not ok then return false end
    for col=1,sheet.cols do
        sheet.cells[slot*sheet.cols+col]=cells[first+col] or false
    end
    return true
end
-- Use idle frames to interleave one nearby row of already decoded covers.
-- No extra decodes or bitmap uploads are needed to warm the grid.
local function warmRow(sheet,slot,rows)
    local cols=sheet.cols
    local capacity=floor(32/cols)
    for distance=1,capacity do
        for _,index in ipairs({slot+rows-1+distance,slot-distance}) do
            local first=(sheet.base+index)*cols
            if index>=0 and index<capacity and first<#s.playlist and sheet.cells[index*cols+1]==nil then
                local cells={}
                for col=1,cols do
                    local item=s.playlist[first+col]
                    if not item then break end
                    local tile=thumbs.cache[item.cover or item.filename]
                    if not tile then break end
                    cells[col]=tile.path
                end
                if #cells==min(cols,#s.playlist-first) then
                    writeRow(sheet,index,cells,0)
                    return
                end
            end
        end
    end
end
local function queueSheet(cells,row,x,y,clipY,bottom,layout)
    local cols,w,h,gap,pitch=layout.cols,layout.w,layout.h,layout.gap,layout.pitch
    local tileW,tileH=layout.tileW,layout.tileH
    local dx,dy=round(gap*tileW/w),round(pitch*tileH/h)
    local rows=math.ceil(#cells/cols)
    -- Crop at both edges before sending the bitmap to mpv. A clipped row
    -- must move by the same number of screen pixels as its title and hitbox.
    local top=round(y*scale)
    local height=round(((rows-1)*pitch+h)*scale)
    local from=max(0,round(clipY*scale)-top)
    local to=min(height,round(bottom*scale)-top)
    if to<=from then return end
    local last=thumbs.active[41]
    local sheet=last and last.sheet
    -- Leave room for reverse scrolling and cap the file at 32 tiles plus
    -- gutters, regardless of the length of the playlist.
    if not sheet or sheet.tileW~=tileW or sheet.tileH~=tileH
        or sheet.cols~=cols or sheet.gap~=dx or sheet.pitch~=dy
        or row<sheet.base or (row+rows-sheet.base)*cols>32 then
        local base=max(0,min(row-3,math.ceil(layout.count/cols)-floor(32/cols)))
        sheet={path=tempBase(ticket())..".grid",base=base,cells={},version=0,
            tileW=tileW,tileH=tileH,cols=cols,w=cols*tileW+(cols-1)*dx,gap=dx,pitch=dy}
    end
    local slot=row-sheet.base
    for r=0,rows-1 do
        for col=1,cols do
            if sheet.cells[(slot+r)*cols+col]~=(cells[r*cols+col] or false) then
                if not writeRow(sheet,slot+r,cells,r*cols) then
                    if not last or last.sheet~=sheet then removeThumb(sheet) end
                    return
                end
                sheet.version=sheet.version+1
                break
            end
        end
    end
    if opts.preloadThumbnails and s.grid==1 and s.scrollPos==s.offset and not s.drag
        and last and last.sheet==sheet and last.version==sheet.version then
        warmRow(sheet,slot,rows)
    end
    local pixels=(rows-1)*dy+tileH
    local cut=min(pixels-1,round(from*pixels/height))
    thumbs.wanted[41]={sheet=sheet,version=sheet.version,x=round(x*scale),y=top+from,
        offset=(slot*dy+cut)*sheet.w*4,lines=max(1,round(to*pixels/height)-cut),
        w=round((cols*w+(cols-1)*gap)*scale),h=to-from}
end
local function syncThumbs()
    for id=40,41 do
        local req=thumbs.wanted[id]
        local t=req and (req.sheet or thumbs.cache[req.key])
        local last=thumbs.active[id]
        if t then
            if not last or last.path~=t.path or last.x~=req.x or last.y~=req.y
                or last.w~=req.w or last.h~=req.h or last.offset~=req.offset
                or last.lines~=req.lines or last.version~=req.version then
                local offset=req.offset or (id==40 and t.plainOffset) or 0
                if cmd("overlay-add",id,req.x,req.y,t.path,offset,"bgra",
                    t.w,req.lines or t.h,t.w*4,req.w,req.h) then
                    if last and last.sheet and last.sheet~=req.sheet then removeThumb(last.sheet) end
                    req.path=t.path
                    thumbs.active[id]=req
                elseif req.sheet and (not last or last.sheet~=req.sheet) then
                    removeThumb(req.sheet)
                end
            end
        elseif last then clearOverlay(id) end
        local target=id==41 and thumbs.chapterRequest or (req and req.target)
        if target then
            local cached=thumbs.cache[target]
            local refine=cached and cached.quick and now-thumbs.hoverSince>=.14
            if (not cached or refine) and not thumbs.failed[target] then
                if type(target)=="number" then startWorker() end
                if type(target)=="number" and thumbs.worker then
                    requestFrame(target,id==40 and not cached)
                elseif not thumbs.job then
                    decode(target)
                elseif id==40 and thumbs.job.background and thumbs.job.key~=target and not thumbs.job.cancelled then
                    -- Hover previews take priority over speculative work.
                    thumbs.job.cancelled=true
                    mp.abort_async_command(thumbs.job.id)
                    thumbs.queue=nil
                end
            end
        end
    end
end

local stats={pages={"Overview","Media","Timings","Cache","Tracks","Sync","Perf"}}
function stats.select(mode,page)
    s.stats,s.statPage=mode,page or 1
    s.statsList={offset=0,scrollPos=0,scrollVelocity=0}
    s.nextSample,s.history=0,{}
end
local function statsRows()
    local video=native("video-params",{})
    local cache=native("demuxer-cache-state",{})
    local decoder=get("hwdec-current","no")
    local sync=num("avsync")
    return {
        {"Viewport / Frames",fmt("%d × %d   /   %d dropped of %d",round(W*scale),round(H*scale),
            num("frame-drop-count",0),num("estimated-frame-number",0))},
        {"Current resolution",fmt("%d × %d  @ %.2f fps",video.w or 0,video.h or 0,num("container-fps",0))},
        {"Volume / Speed",fmt("%d%%  /  %g×",round(num("volume",0)),num("speed",1))},
        {"Codecs",get("video-format","—").."  /  "..get("audio-codec-name","—")},
        {"Color",(video.primaries or "—").."  /  "..(video.gamma or "—")},
        {"Decoder / Output",(decoder=="no" and "Software" or decoder).."  /  "..get("current-vo","—")},
        {"A/V sync",sync and fmt("%+.1f ms",sync*1000) or "—"},
        {"Read speed",fmt("%.0f kbps",num("cache-speed",0)*.008)},
        {"Cache size",fmt("%.2f MB",(cache["fw-bytes"] or 0)/1048576)},
        {"Buffer health",fmt("%.2f s",num("demuxer-cache-duration",0))},
        {"Player",get("mpv-version","mpv")},
        {"Date",os.date("%Y-%m-%d   %H:%M:%S")},
    }
end
local function copy(value)
    local ok=mp.set_property("clipboard/text",value)
    flash(ok and "Copied to clipboard" or "Clipboard unavailable")
end
local function share(when)
    local path=get("path","")
    if not path:find("://",1,true) then path=mp.command_native({"normalize-path",path}) end
    if when then
        if path:match("^https?://") then
            path=path:gsub("#.*$","")
            path=path..(path:find("?",1,true) and "&" or "?").."t="..floor(when).."s"
        else path=path.."  "..timecode(when) end
    end
    copy(path)
end
local captionLead,captionStartupLead=5,8
local prepareCaptionSeek
local function cancelSkip()
    if s.pendingSkip then s.pendingSkip:kill() s.pendingSkip=nil end
    s.skip=nil
end
local function protectEarlySeek()
    -- A user can skip immediately, before the first in-band caption arrives.
    if s.loaded and s.time<captionLead and not s.ccOptions then prepareCaptionSeek() end
end
local function exactSeek(t,mode)
    protectEarlySeek()
    cmd("seek",t,mode)
end
local function seek(t)
    cancelSkip()
    if s.duration>0 then exactSeek(clamp(t,0,s.duration),"absolute+exact") end
end
local function skip(delta)
    if not s.loaded or not native("seekable") then return flash("Seeking unavailable") end
    local t=clock()
    local prev=s.skip
    local n=prev and prev.amount*delta>0 and t-prev.at<.65 and prev.amount or 0
    -- Send the first skip immediately. During a burst, avoid restarting a
    -- costly caption rebuild for each key repeat. Bound the wait for holds.
    local combine=prev and (s.pendingSkip or
        (s.ccOptions and t-prev.at<.18 and s.duration>0 and native("seeking")))
    local base=combine and prev.target or num("time-pos",s.time)
    local target=clamp(base+delta,0,s.duration)
    local since=combine and prev.since or t
    cancelSkip()
    s.skip={amount=n+delta,at=t,target=target,since=since}
    if combine and t-since<.45 then
        s.pendingSkip=mp.add_timeout(.065,function()
            s.pendingSkip=nil
            exactSeek(target,"absolute+exact")
        end)
    else
        s.skip.since=t
        if combine then exactSeek(target,"absolute+exact")
        else exactSeek(delta,"relative+exact") end
    end
end
local function volumeLimit()
    return min(s.previousMax and 200 or 100,num("volume-max",100))
end
local function boost()
    if s.previousMax then
        local cap=s.previousMax
        if num("volume",0)>min(100,cap) then set("volume",min(100,cap)) end
        set("volume-max",cap)
        s.previousMax=nil
        flash("Volume boost off")
    else
        local cap=num("volume-max",100)
        if not set("volume-max",200) then return flash("Volume boost unavailable") end
        s.previousMax=cap
        flash("Volume unlocked up to 200%")
    end
end
local function volume(v)
    v=round(clamp(v,0,volumeLimit()))
    set("volume",v)
    set("mute",false)
    flash(v.."%",volumeIcon(v))
end
local function adjustVolume(dir) volume(num("volume",0)+dir*opts.volumeStep) end
local function togglePlay()
    if native("eof-reached") then seek(0) set("pause",false)
    else set("pause",not native("pause")) end
    flash("",native("pause") and "pause" or "play")
end
local function word(title, name)
    return title:find("%f[%a]"..name.."%f[%A]") ~= nil
end

-- Only replace an automatically chosen partial track. Leave explicit choices,
-- disabled subtitles, other languages and the user's secondary track alone.
local function dialogueTrack(tracks, selected)
    if not opts.preferEnglishDialogue then return selected end
    local replace, best, score = false, nil, 0
    local secondary=num("secondary-sid")
    for _,track in ipairs(tracks) do
        if track.type=="sub" and track.id~=secondary then
            local name=(track.title or ""):lower()
            local lang=(track.lang or ""):lower():match("^%a+")
            local english=lang=="eng" or lang=="en" or word(name,"english")
            local full=word(name,"full") or word(name,"dialogue") or word(name,"dialog")
            local partial=not full and (track.forced or word(name,"forced") or word(name,"signs")
                or word(name,"songs") or word(name,"lyrics"))
            if track.id==selected then
                replace=partial and (english or not lang or lang=="und" or lang=="zxx")
            elseif english and not partial and not track.commentary and not word(name,"commentary") then
                local rank=full and 3 or word(name,"english") and 2 or 1
                if rank>score then best,score=track.id,rank end
            end
        end
    end
    return replace and best or selected
end

-- EIA-608 transmits a caption over many video frames. Preserve those frames
-- during exact seeks and discard events from the previous playback position.
local function applyCaptionOption(key,value)
    local current=native(key)
    local saved=s.ccOptions[key]
    if current==nil or current==value or (saved and current~=saved.applied) then return end
    if set("file-local-options/"..key,value) then
        saved=saved or {old=current}
        saved.applied=value
        s.ccOptions[key]=saved
    end
end
local function captionProtection(enabled)
    if enabled then
        s.ccOptions=s.ccOptions or {}
        applyCaptionOption("sub-clear-on-seek",true)
        applyCaptionOption("hr-seek-framedrop",false)
        -- Discovering the track costs some of the initial lead-in. Once the
        -- decoder is ready, shorten subsequent seeks to the normal minimum.
        local key="hr-seek-demuxer-offset"
        local saved=s.ccOptions[key]
        local baseline=saved and saved.old or num(key,0)
        applyCaptionOption(key,max(baseline,s.ccPending or captionLead))
    elseif s.ccOptions then
        for key,value in pairs(s.ccOptions) do
            if native(key)==value.applied then set("file-local-options/"..key,value.old) end
        end
        s.ccOptions=nil
    end
end

-- Check a bounded sample of a local MP4 before mpv creates its tracks.
-- A positive ATSC identifier lets mpv select the CC decoder from frame one.
-- Never infer the absence of captions from a missing marker.
local function hasCaptionPackets(file)
    for i=1,12 do
        local header=file:read(8)
        if not header or #header<8 then return false end
        local box=header:sub(5)
        if i==1 and box~="ftyp" then return false end
        local a,b,c,d=header:byte(1,4)
        local size=((a*256+b)*256+c)*256+d
        if size<8 then return false end
        if box=="mdat" then
            local data=file:read(min(size-8,65536))
            return data and data:find("\181\000\049GA94\003",1,true)
        end
        if not file:seek("cur",size-8) then return false end
    end
end
local function resuming()
    local start=get("start","none")
    return start~="none" and tonumber(start)~=0
end
mp.add_hook("on_load",50,function()
    if not opts.repairClosedCaptions or not resuming()
        or native("sub-create-cc-track")~=false or native("option-info/sub-create-cc-track/set-from-commandline")
        or native("option-info/sub-create-cc-track/set-locally")
        or get("file-local-options/sid")=="no" or get("file-local-options/vid")=="no" then return end
    local path=get("path","")
    if not path:lower():match("%.mp4$") or path:find("://",1,true) or path:match("^[/\\][/\\]") then return end
    local info=utils.file_info(path)
    if not info or not info.is_file then return end
    local file=io.open(path,"rb")
    if not file then return end
    local found=hasCaptionPackets(file)
    file:close()
    if found then set("file-local-options/sub-create-cc-track",true) end
end)

-- mpv can discover EIA-608 inside decoded video frames, after the initial
-- seek has already started. Protect that seek before selecting the tracks.
-- Only speculate for seekable local video without a separate subtitle track.
prepareCaptionSeek=function()
    if not opts.repairClosedCaptions or not native("seekable") or native("demuxer-via-network")
        or get("file-local-options/sid")=="no" or get("file-local-options/vid")=="no" then return end
    local video,cc,other=false,false,false
    for _,t in ipairs(native("track-list",{})) do
        if t.type=="video" and not t.image and not t.albumart then video=true end
        if t.type=="sub" then
            if t.codec=="eia_608" then cc=true else other=true end
        end
    end
    if video and (cc or not other) then
        s.ccPending=cc and captionLead or captionStartupLead
        captionProtection(true)
    end
end
local function captionCodecChanged()
    if not s.loaded or not opts.repairClosedCaptions then return end
    local codec=get("current-tracks/sub/codec")
    if s.ccPending and not codec then return end
    captionProtection(codec=="eia_608")
end
mp.add_hook("on_preloaded",50,function()
    if resuming() then prepareCaptionSeek() end
end)
mp.register_event("playback-restart",function()
    if not s.ccPending then return end
    s.ccPending=nil
    captionCodecChanged()
end)

local function selectSubtitle(id)
    local changed=num("sid")~=id
    if not set("sid",id) then return end
    -- Selecting a new in-band decoder mid-line misses the earlier packets.
    -- Rebuild at the current frame only when switching into local EIA-608.
    if changed and opts.repairClosedCaptions and get("current-tracks/sub/codec")=="eia_608"
        and native("seekable") and not native("demuxer-via-network")
        and not native("eof-reached") and num("time-pos",0)>0 then
        captionProtection(true)
        cmd("seek",0,"relative+exact")
    end
end
local function captions()
    local first
    for _,t in ipairs(s.tracks) do if t.type=="sub" then first=t.id break end end
    if not first then return flash("No subtitles available") end
    local active=native("sub-visibility") and num("sid")
    if not num("sid") then selectSubtitle(dialogueTrack(s.tracks,first)) end
    set("sub-visibility",not active)
    flash(active and "Captions off" or "Captions on","cc")
end
local function speed(v)
    local target=clamp(round(v*20)/20,.25,3)
    if num("speed")~=target then set("speed",target) end
    if s.menu~="speed" then flash(fmt("%g×",num("speed",1)),"speed") end
end
local delays={
    ["audio-delay"]={kind="audio",heading="Audio tracks",name="Audio delay",icon="audioTracks",reset="sync",key="Ctrl+0"},
    ["sub-delay"]={kind="sub",heading="Subtitle tracks",name="Subtitle delay",icon="cc",reset="sub-sync",key="Ctrl+9"},
}
local delayStep=100 -- milliseconds
local function delayText(prop)
    local ms=round(num(prop,0)*1000)
    return ms==0 and "0 ms" or fmt("%+d ms",ms)
end
local delayEdit={}
-- Save only the two disclosure choices. Keep --no-config sessions in memory
-- and never write sync offsets, media paths or settings to the user's .conf.
do
    local dir=native("config") and mp.command_native({"expand-path","~~home/"})
    local path=dir and dir~="" and utils.join_path(dir,layout..".state")
    local function readState()
        local file=path and io.open(path,"r")
        if not file then return end
        local state=file:read(128) or ""
        file:close()
        for key,value in state:gmatch("([%a%-]+)=(%a+)") do
            if delays[key] then delays[key].expanded=value=="open" end
        end
    end
    readState()
    function delayEdit.fold(folded)
        if s.delayFolded==folded then return end
        s.delayFolded=folded
        readState() -- another player may have changed the other section
        delays[s.menu].expanded=not folded
        if not path then return end
        local file,err=io.open(path,"w")
        if not file then
            mp.msg.warn("Cannot save delay panel preferences: "..tostring(err))
            path=nil
            return
        end
        for _,key in ipairs({"audio-delay","sub-delay"}) do
            file:write(key,"=",delays[key].expanded and "open" or "closed","\n")
        end
        file:close()
    end
end
-- Keep a draft separate from playback. A temporary input section takes
-- priority over mpv's number-to-seek bindings only while the field has focus.
do
    local section=mp.get_script_name().."-delay-input"
    local defined=false
    function delayEdit.cancel()
        if not s.edit then return end
        mp.disable_key_bindings(section)
        s.edit=nil
        s.readKeys=0
    end
    function delayEdit.apply()
        local e=s.edit
        local ms=e and tonumber(e.text)
        if ms and e.prop==s.menu and set(e.prop,ms/1000) then delayEdit.cancel() end
    end
    local function input(key)
        local e=s.edit
        if not e then return end
        local text,pos=e.text,e.pos
        if key=="Ctrl+a" then e.selected=true return end
        if key=="LEFT" then pos=e.selected and 0 or max(0,pos-1)
        elseif key=="RIGHT" then pos=e.selected and #text or min(#text,pos+1)
        elseif key=="HOME" then pos=0
        elseif key=="END" then pos=#text
        elseif key=="UP" or key=="DOWN" then
            text=tostring((tonumber(text) or 0)+(key=="UP" and delayStep or -delayStep))
            pos=#text
        elseif key=="Ctrl+v" then
            local value=get("clipboard/text",""):match("^%s*([+-]?%d+)%s*$")
            if not value then return end
            text,pos=value,#value
        else
            if e.selected then text,pos="",0 end
            if key=="BS" then
                if pos>0 then text,pos=text:sub(1,pos-1)..text:sub(pos+1),pos-1 end
            elseif key=="DEL" then text=text:sub(1,pos)..text:sub(pos+2)
            elseif key=="-" or key=="+" then
                local digits=text:gsub("^[+-]","")
                text,pos=key..digits,max(1,pos+1+#digits-#text)
            else text,pos=text:sub(1,pos)..key..text:sub(pos+1),pos+1 end
        end
        if text:match("^[+-]?%d*$") and #text<=10 then
            e.text,e.pos,e.selected=text,pos,false
        end
    end
    local function defineKeys()
        local bindings={{"ENTER",delayEdit.apply},{"KP_ENTER",delayEdit.apply},{"ESC",delayEdit.cancel}}
        local function bind(key,value)
            bindings[#bindings+1]={key,function() input(value or key) end}
        end
        for n=0,9 do bind(tostring(n)) bind("KP"..n,tostring(n)) end
        for _,key in ipairs({"-","+","LEFT","RIGHT","HOME","END","UP","DOWN","BS","DEL","Ctrl+a","Ctrl+v"}) do
            bind(key)
        end
        bind("KP_SUBTRACT","-")
        bind("KP_ADD","+")
        -- Suppress printable playback shortcuts, including quit and frame-step.
        for key in ("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.,<>?[]="):gmatch(".") do
            bindings[#bindings+1]={key,"ignore"}
        end
        bindings[#bindings+1]={"SPACE","ignore"}
        mp.set_key_bindings(bindings,section,"force")
        defined=true
    end
    function delayEdit.begin()
        if not delays[s.menu] then return end
        s.focus=nil
        if s.edit then s.edit.selected=true return end
        if not defined then defineKeys() end
        local text=tostring(round(num(s.menu,0)*1000))
        s.edit={prop=s.menu,text=text,pos=#text,selected=true}
        mp.enable_key_bindings(section)
    end
end
local function stepSlider(dir)
    if s.menu=="speed" then
        speed(num("speed",1)+dir*.05)
    elseif delays[s.menu] then
        delayEdit.cancel()
        delayEdit.fold(false)
        s.focus=nil
        -- Keep any existing fine offset, even if it came from outside the OSC.
        set(s.menu,(round(num(s.menu,0)*1000)+dir*delayStep)/1000)
    end
end
local function pip()
    if s.pip then
        local p=s.pip
        set("ontop",p.ontop)
        set("on-all-workspaces",p.all)
        set("border",p.border)
        mp.set_property("geometry",p.geometry)
        set("window-maximized",p.max)
        set("fullscreen",p.full)
        s.pip=nil
    else
        local geometry=get("geometry","")
        if geometry=="" then
            local w,h=mp.get_osd_size()
            geometry=fmt("%dx%d",w,h)
        end
        s.pip={ontop=native("ontop"),all=native("on-all-workspaces"),full=native("fullscreen"),
            max=native("window-maximized"),border=native("border"),geometry=geometry}
        set("fullscreen",false)
        set("window-maximized",false)
        set("border",false)
        mp.set_property("geometry",opts.pipGeometry)
        set("ontop",true)
        if opts.pipAllWorkspaces then set("on-all-workspaces",true) end
    end
    set("user-data/pictureinpicture",s.pip~=nil)
end
local function toggleLoop()
    local on=get("loop-file","no")=="no"
    mp.set_property("loop-file",on and "inf" or "no")
    flash(on and "Loop on" or "Loop off","loop")
end
local function autoplay()
    local on=get("keep-open")=="always"
    mp.set_property("keep-open",on and "yes" or "always")
    flash(on and "Autoplay on" or "Autoplay off")
end
local function seekChapter(index)
    cancelSkip()
    protectEarlySeek()
    return set("chapter",index-1)
end
local function jumpChapter(dir)
    if #s.chapters==0 then return flash("No chapters available") end
    local index=currentChapter()+dir
    local c=s.chapters[index]
    if c then
        if seekChapter(index) then flash(title(c,index)) end
    elseif dir<0 then seek(0)
    else flash("Last chapter") end
end
-- A bitmap cover would obscure an ASS menu or the shortcut list.
local function closeGrid()
    if s.panel=="playlist" then s.panel=nil end
    s.grid,s.gridOpen=0,nil
end
local function menu(which,x,y)
    delayEdit.cancel()
    if which then closeGrid() end
    s.rows,s.delayY=nil,nil
    s.tracksFolded=false
    s.delayFolded=delays[which] and not delays[which].expanded or false
    s.menu=which
    s.menuX,s.menuY=x,y
    s.menuList=which and {offset=0,scrollPos=0,scrollVelocity=0}
    s.focus,s.opened=nil,clock()
    wake()
end
local function menuBack() menu("settings") end
local function panel(which)
    menu(nil)
    s.panel,s.gridOpen=which,nil
    if which then s.offset=0 end
    if which=="chapters" then s.offset=max(0,currentChapter()-2)
    elseif which=="playlist" then
        s.stats=false
        s.gridFocus=num("playlist-pos",0)+1
        s.gridCols=nil
        s.gridKeyboard=false
    elseif which=="transcript" then s.linesAt,s.lrc=0,nil end
    if which then
        scroll.snap(s,s.offset)
        s.scrollLimit,s.scrollPage,s.pitch=nil,nil,nil
    end
end
local function showStats(mode)
    closeGrid()
    menu(nil)
    stats.select(s.stats~=mode and mode or false)
    s.readKeys=0
end
local function dismiss()
    if s.menu then menu(nil)
    elseif s.stats then s.stats=false
    elseif s.panel then panel(nil)
    elseif s.pip then pip()
    elseif native("fullscreen") then set("fullscreen",false)
    else s.last=0 end
end
local function screenshot(mode)
    local shot,err=mp.command_native({"no-osd","screenshot",mode or "subtitles"})
    flash(err and "Screenshot failed" or shot and shot.filename and
        ("Saved  "..select(2,utils.split_path(shot.filename))) or "Screenshot saved","camera")
end
local function togglePanel(name) if s.panel==name then panel(nil) else panel(name) end end
local function toggleMenu(name) if s.menu==name then menu(nil) else menu(name) end end
local function gridMove(dx,dy)
    wake()
    local cols=s.gridCols or 1
    s.gridFocus=clamp(s.gridFocus+dx+dy*cols,1,#s.playlist)
    s.gridKeyboard=true
    local row=floor((s.gridFocus-1)/cols)
    scroll.to(s,clamp(s.offset,row-(s.gridRows or 1)+1,row))
end
local function playCard(index)
    panel(nil)
    if index~=num("playlist-pos",0)+1 then cmd("playlist-play-index",index-1) end
end
local function nav(dir)
    if s.menu=="speed" then stepSlider(-dir)
    elseif s.tracksFolded and s.menu then s.tracksFolded=false
    elseif s.menu and s.rows then
        local count=#s.rows
        s.focus=((s.focus or (dir>0 and 0 or 1))+dir-1)%max(1,count)+1
        scroll.to(s.menuList,clamp(s.menuList.offset,s.focus-s.visibleRows,s.focus-1))
    elseif s.stats then
        scroll.by(s.statsList,dir)
    elseif s.panel=="playlist" then gridMove(0,dir)
    elseif s.panel then scroll.by(s,dir)
    else adjustVolume(-dir) end
end
local function activate()
    if s.menu=="speed" or (delays[s.menu] and not s.focus) then menuBack()
    elseif s.menu and s.rows then
        local row=s.rows[s.focus or (floor(s.menuList.offset)+1)]
        if row then row.fn() end
    elseif s.panel=="playlist" then playCard(s.gridFocus)
    else set("fullscreen",not native("fullscreen")) end
end

local function space(e)
    if e.event=="press" then togglePlay()
    elseif e.event=="down" then
        s.hold=mp.add_timeout(.45,function()
            if not native("pause") and not s.drag then
                s.fast=num("speed",1)
                set("speed",2)
            end
        end)
    elseif e.event=="up" and s.hold then
        s.hold:kill()
        s.hold=nil
        if s.fast then set("speed",s.fast) s.fast=nil
        elseif not e.canceled then togglePlay() end
    end
end
local function run(id) return s.actions[id].fn end
local nativeBindings={}
-- The same action IDs drive buttons, the shortcut reference and hover hints.
local controllerKeys={}
local function action(id,description,keys,fn,repeated)
    s.actions[id]={name=description,fn=fn}
    if opts.shortcuts then
        for i,key in ipairs(keys) do
            controllerKeys[key]=true
            local name=id.."-"..i
            s.keys["script-binding "..mp.get_script_name().."/"..name]=id
            if key=="SPACE" then mp.add_forced_key_binding(key,name,space,{complex=true})
            else mp.add_forced_key_binding(key,name,fn,{repeatable=repeated or false}) end
        end
    end
end
action("play","Play / pause",{"k","SPACE"},togglePlay)
action("mute","Mute / unmute",{"m"},function()
    set("mute",not native("mute"))
    flash("",volumeIcon(native("mute") and 0 or num("volume",0)))
end)
action("up","Volume up / navigate up",{"UP"},function() nav(-1) end,true)
action("down","Volume down / navigate down",{"DOWN"},function() nav(1) end,true)
action("volume","Adjust volume",{},function() end)
for prop,group in pairs(delays) do
    action(group.reset,"Reset "..group.name:lower(),{group.key},function()
        if s.menu==prop then
            delayEdit.cancel()
            s.focus=nil
        end
        if set(prop,0) then flash(group.name.."  0 ms",prop) end
    end)
end
action("full","Toggle fullscreen",{"f"},function() set("fullscreen",not native("fullscreen")) end)
action("pip","Miniplayer",{"i"},pip)
action("theater","Toggle theater mode",{"t"},function()
    set("fullscreen",false)
    set("window-maximized",not native("window-maximized"))
end)
action("cc","Toggle captions",{"c"},captions)
action("loop","Loop video",{"r"},toggleLoop)
action("auto","Toggle autoplay",{"a"},autoplay)
action("settings","Playback settings",{"g"},function() toggleMenu("settings") end)
action("context","More options",{"MENU"},function() toggleMenu("context") end)
action("chapters","In this video",{"h"},function() togglePanel("chapters") end)
action("transcript","Transcript",{"V"},function() togglePanel("transcript") end)
action("playlist","More videos",{"v","p"},function() togglePanel("playlist") end)
action("stats","Stats for nerds",{"I"},function() showStats("stats") end)
action("keys","Keyboard shortcuts",{"?"},function() showStats("keys") end)
action("share","Copy URL or path",{"Ctrl+c"},function() share() end)
action("copytime","Copy at current time",{"Ctrl+Shift+c"},function() share(s.time) end)
action("shot","Save screenshot",{"s"},screenshot)
action("quit","Quit player",{"q"},function() cmd("quit") end)
action("escape","Close / exit fullscreen",{"ESC"},dismiss)
action("enter","Select / toggle fullscreen",{"ENTER"},activate)
action("prev","Previous video",{"P"},function()
    if num("playlist-pos",0)>0 then cmd("playlist-prev","weak") else seek(0) end
end)
action("next","Next video",{"N"},function() cmd("playlist-next","weak") end)
action("prior","Previous chapter",{"Ctrl+LEFT","["},function() jumpChapter(-1) end,true)
action("following","Next chapter",{"Ctrl+RIGHT","]"},function() jumpChapter(1) end,true)
action("slower","Decrease playback speed",{"<"},function() speed(num("speed",1)-.25) end,true)
action("faster","Increase playback speed",{">"},function() speed(num("speed",1)+.25) end,true)
action("frame","Next frame",{"."},function() cmd("frame-step") end,true)
action("unframe","Previous frame",{","},function() cmd("frame-back-step") end,true)
action("start","Beginning",{"HOME"},function() seek(0) end)
action("end","End",{"END"},function() seek(s.duration) end)
for _,pair in ipairs({{"LEFT",-opts.skipBy},{"RIGHT",opts.skipBy},{"j",-opts.skipByMore},{"l",opts.skipByMore}}) do
    local delta=pair[2]
    local arrow=pair[1]=="LEFT" or pair[1]=="RIGHT"
    action("skip"..pair[1],fmt("Seek %+g seconds",delta),{pair[1]},function()
        if arrow and delays[s.menu] then stepSlider(delta>0 and 1 or -1)
        elseif arrow and s.stats=="stats" and not s.menu then
            stats.select("stats",(s.statPage-1+(delta>0 and 1 or -1))%#stats.pages+1)
        elseif s.panel=="playlist" and arrow and not s.menu then gridMove(delta>0 and 1 or -1,0)
        else skip(delta) end
    end,true)
end
for i=0,9 do
    local fraction=i/10
    action("percent"..i,"Jump to "..i*10 .."%",{tostring(i)},function() seek(s.duration*fraction) end)
end

-- mpv doesn't publish the current OSD string as a property. Replay its stock
-- adjustment shortcuts silently and read back the actual result. Weak bindings
-- leave input.conf and other scripts' explicit shortcuts in control.
do
    local settings={
        ["sub-pos"]="Subtitle position", ["sub-scale"]="Subtitle size",
        ["sub-ass-override"]="Subtitle styling", ["sub-ass-use-video-data"]="Subtitle video data",
        ["sub-visibility"]="Captions", ["secondary-sub-visibility"]="Secondary captions",
        sub="Subtitles", audio="Audio track", video="Video track", edition="Edition",
        ["video-zoom"]="Zoom", ["window-scale"]="Window scale", ["video-rotate"]="Rotation",
        ["video-aspect-override"]="Aspect ratio", ["video-pan-x"]="Pan X", ["video-pan-y"]="Pan Y",
        ["video-align-x"]="Align X", ["video-align-y"]="Align Y",
        ["video-scale-x"]="Scale X", ["video-scale-y"]="Scale Y",
        contrast="Contrast", brightness="Brightness", gamma="Gamma", saturation="Saturation",
        panscan="Pan and scan", deband="Deband", deinterlace="Deinterlace", hwdec="Hardware decoding",
        ["loop-file"]="Loop", volume="Volume", mute="Mute", speed="Speed", chapter="Chapter",
        ontop="Always on top", pause="Pause", fullscreen="Fullscreen",
    }
    local function notify(prop)
        if delays[prop] then
            flash(delays[prop].name.."  "..delayText(prop),prop)
        elseif prop=="volume" or prop=="mute" then
            local v=num("volume",0)
            local muted=native("mute")
            flash(muted and "Muted" or round(v).."%",volumeIcon(muted and 0 or v))
        elseif prop=="speed" then flash(fmt("%g×",num("speed",1)),"speed")
        elseif prop=="pause" then flash("",native("pause") and "pause" or "play")
        elseif prop=="chapter" then
            local i,c=currentChapter()
            flash(c and title(c,i) or "No chapter","list")
        else
            local value=mp.get_property_osd(prop,"")
            if value=="yes" then value="On" elseif value=="no" then value="Off"
            elseif value=="" then value="Unavailable" end
            local ic=prop:match("^sub") and "cc" or prop=="audio" and "audioTracks" or "quality"
            flash(settings[prop].."  "..value,ic)
        end
    end
    local function wrap(b,i)
        if b.section~="default" or b.owner or not b.is_weak or b.priority<0 or controllerKeys[b.key] then return end
        local command=b.cmd:gsub("^repeatable ","")
        local function bind(fn,repeated)
            local id="setting-"..i
            nativeBindings["script-binding "..mp.get_script_name().."/"..id]=b
            mp.add_key_binding(b.key,id,fn,{repeatable=repeated or false})
        end
        if command=="show-progress" then
            return bind(function()
                wake()
                flash(timecode(num("time-pos",0)).." / "..timecode(num("duration",0)),"play")
            end)
        end
        if command=="screenshot video" or command=="screenshot window" then
            return bind(function() screenshot(command:match("%S+$")) end)
        end
        local verb,prop=command:match("^(%S+)%s+([%w%-]+)")
        if verb=="sub-step" then prop="sub-delay"
        elseif verb~="add" and verb~="cycle" and verb~="cycle-values" and verb~="set" and verb~="multiply" then return end
        if not (settings[prop] or delays[prop]) then return end
        -- The keypad has compound reset and diagonal-pan commands.
        local silent="no-osd "..command:gsub(";%s*no%-osd ","; "):gsub(";%s*","; no-osd ")
        bind(function()
            if mp.command(silent) then notify(prop) else flash("Setting unavailable","info") end
        end,verb=="add" or verb=="sub-step" or verb=="multiply")
    end
    if opts.shortcuts then
        for i,b in ipairs(native("input-bindings",{})) do wrap(b,i) end
    end
end
local function keyName(k)
    if k:match("%+%u$") then return (k:gsub("%+(%u)$","+Shift+%1")) end
    if #k==1 and k:match("%u") then return "Shift+"..k end
    return (k:gsub("^(%l)$",string.upper):gsub("%+(%l)$",function(c) return "+"..c:upper() end):gsub("^SPACE$","Space"):gsub("RIGHT$","→"):gsub("LEFT$","←"):gsub("^UP$","↑"):gsub("^DOWN$","↓"))
end
local aliases={["cycle pause"]="play",["cycle fullscreen"]="full",["cycle mute"]="mute",
    ["cycle sub-visibility"]="cc",["quit"]="quit",["screenshot"]="shot",["cycle window-maximized"]="theater",
    ["cycle window-minimized"]="minimize",["playlist-next"]="next",["playlist-prev"]="prev",
    ["set audio-delay 0"]="sync",["set sub-delay 0"]="sub-sync"}
local function readBindings()
    s.readKeys=now+2
    local active={}
    for _,b in ipairs(native("input-bindings",{})) do
        local old=active[b.key]
        if b.priority>=0 and (not old or (old.is_weak and not b.is_weak)
            or (old.is_weak==b.is_weak and old.priority<b.priority)) then active[b.key]=b end
    end
    s.help,s.hints={
        {key="Click",desc="Play / pause",group=1},
        {key="Double-click",desc="Toggle fullscreen",group=1},
        {key="Right-click",desc="More options",group=1},
        {key="Hold click / Space",desc="Play at 2×",group=1},
        {key="Drag upward",desc="Precise seeking on the timeline",group=1},
        {key="Scroll down",desc="Open More videos",group=1},
        {key="Scroll up at top",desc="Close More videos",group=1},
        {key="Mouse wheel",desc="Volume on speaker / seek on timeline",group=1},
    },{}
    local preferred,delayKeys={},{}
    for key,b in pairs(active) do
        local command=b.cmd:gsub("^nonscalable ","")
        local id=s.keys[command] or aliases[command]
        local ours=b.owner==mp.get_script_name()
        local source=nativeBindings[command] or b
        if id or source~=b or (not ours and b.cmd~="ignore") then
            local name=keyName(key)
            local prop,amount=source.cmd:match("^add ([%w%-]+)%s+([%+%-%.%d]+)$")
            if delays[prop] and tonumber(amount) then
                local keys=delayKeys[prop] or {}
                local n=tonumber(amount)<0 and 1 or 2
                if not keys[n] or #name<#keys[n] then keys[n]=name end
                delayKeys[prop]=keys
            end
            if id and not key:find("MBTN") then
                -- Prefer the controller's keyboard binding over media keys
                -- such as NEXT, even when the latter has a shorter name.
                local rank=(s.keys[command] and 0 or 100)+#name
                if id=="playlist" and key=="v" then rank=0 end
                if rank<(preferred[id] or math.huge) then s.hints[id],preferred[id]=name,rank end
            end
            local desc=s.actions[id] and s.actions[id].name or source.comment or source.cmd
            s.help[#s.help+1]={key=name,desc=desc,group=id and 1 or 2}
        end
    end
    table.sort(s.help,function(a,b)
        if a.group~=b.group then return a.group<b.group end
        return a.desc==b.desc and a.key<b.key or a.desc<b.desc
    end)
    if s.hints.up and s.hints.down then s.hints.volume=s.hints.up.." "..s.hints.down end
    if s.hints.faster and s.hints.slower then s.hints.speed=s.hints.slower.." "..s.hints.faster end
    for prop,keys in pairs(delayKeys) do
        if keys[1] and keys[2] then s.hints[prop]=table.concat(keys,"  ") end
    end
end


local function switch(x,y,on,auto)
    box(x-19,y-11,38,22,11,on and white or black,on and .96 or .5)
    local pos=x+(on and 8 or -8)
    dot(pos,y,9,on and black or white)
    if auto then icon(on and "play" or "pause",pos,y,11,on and white or black) end
end
local function clipRow(begin,top,bottom)
    local clip=fmt("{\\clip(0,%d,%d,%d)}",round(top),W,round(bottom))
    for n=begin,#events do events[n]=clip..events[n] end
end
local function scrollBar(x,y,height,list,visible,total)
    if visible>=total then return end
    local offset=clamp(list.scrollPos,0,total-visible)
    local h=max(min(22,height*.75),height*visible/total)
    local pos=y+(height-h)*offset/(total-visible)
    box(x-2,y,4,height,2,white,.09)
    box(x-2,pos,4,h,2,white,.65)
    region("scroll",x-6,y,12,height)
    hits[#hits].scroll={list=list,y=y,h=h,top=pos,range=height-h,count=total-visible}
end
local function filterEnabled(name)
    for _,f in ipairs(native("af",{})) do if f.label==name then return true end end
    return false
end
local function stableVolume()
    local on=filterEnabled(normalizer)
    if on then cmd("af","remove","@"..normalizer)
    elseif not num("aid") then return flash("Select an audio track first")
    else cmd("af","add","@"..normalizer..":lavfi=[dynaudnorm=f=150:g=9]") end
    if on==filterEnabled(normalizer) then return flash("Stable volume unavailable") end
    flash(on and "Stable volume off" or "Stable volume on")
end
local function trackName(t)
    return t.title or t.lang or (t["demux-h"] and t["demux-h"].."p") or t.codec or "Track "..t.id
end

-- Only offer video streams the player can actually select. A file may
-- contain several camera angles at the same resolution, or just cover art.
local function videoQualities()
    local list,current={},nil
    for _,t in ipairs(s.tracks) do
        if t.type=="video" and not t.albumart and not t.image then
            local h=tonumber(t["demux-h"]) or (t.selected and num("height")) or 0
            local fps=round(tonumber(t["demux-fps"]) or (t.selected and num("container-fps")) or 0)
            local name=h>0 and h.."p"..(fps>=50 and fps or "") or trackName(t)
            local badge=h>=4320 and "8K" or h>=2160 and "4K" or h>=720 and "HD" or nil
            local q={id=t.id,name=name,h=h,fps=fps,badge=badge,title=t.title}
            list[#list+1]=q
            if t.selected then current=q end
        end
    end
    table.sort(list,function(a,b)
        if a.h~=b.h then return a.h>b.h end
        if a.fps~=b.fps then return a.fps>b.fps end
        return a.id<b.id
    end)
    return list,current,#list>1 and get("file-local-options/vid")=="auto"
end

local headings={sleep="Sleep timer",video="Quality"}
local function menuRows()
    local rows={}
    local function add(name,ico,fn,id,value,sub)
        rows[#rows+1]={name=name,ico=ico,fn=fn,id=id,value=value,sub=sub}
    end
    local function go(name,ico,page,value,id)
        add(name,ico,function() menu(page) end,id,value or "",true)
    end
    local function trackRow(name,page)
        local group=delays[page]
        local value="Off"
        for _,t in ipairs(s.tracks) do
            if t.type==group.kind and t.selected and (group.kind~="sub" or native("sub-visibility")) then
                value=trackName(t)
                break
            end
        end
        go(name,group.icon,page,value,group.kind=="sub" and "cc" or nil)
    end
    local function once(name,ico,id,fn)
        add(name,ico,function() local f=fn or run(id) menu(nil) f() end,id)
    end
    local function choice(name,selected,fn)
        add(name,selected and "check",function() fn() menuBack() end)
    end
    local m=s.menu
    if m=="context" then
        add("Loop","loop",run("loop"),"loop",get("loop-file")~="no")
        local web=get("path",""):match("^https?://")
        once(web and "Copy video URL" or "Copy file path","share","share")
        once(web and "Copy URL at current time" or "Copy path with timestamp","share","copytime")
        once("Save screenshot","camera","shot")
        once("Copy debug info","list",nil,function()
            local out={}
            for _,row in ipairs(statsRows()) do out[#out+1]=table.concat(row,"    ") end
            copy(table.concat(out,"\n"))
        end)
        once("Keyboard shortcuts","text","keys")
        once("Stats for nerds","info","stats")
    elseif m=="settings" then
        add("Stable volume","sound",stableVolume,nil,filterEnabled(normalizer))
        add("Volume boost","boost",boost,nil,s.previousMax~=nil)
        add("Miniplayer","pip",run("pip"),"pip",s.pip~=nil)
        trackRow("Audio tracks","audio-delay")
        trackRow("Subtitles/CC","sub-delay")
        go("Sleep timer","moon","sleep",s.sleep and timecode(s.sleep-now) or "Off")
        local v=num("speed",1)
        go("Playback speed","speed","speed",v==1 and "Normal" or fmt("%g×",v),"speed")
        local list,video,auto=videoQualities()
        go("Quality","quality","video",video and video.name or (#list>0 and "Off" or "Unavailable"))
        rows[#rows].badge=video and video.badge
        rows[#rows].auto=auto and video~=nil
    elseif m=="video" then
        local list,current,auto=videoQualities()
        for i,q in ipairs(list) do
            choice(q.name,not auto and q==current,function()
                if #list>1 or q~=current then set("file-local-options/vid",q.id) end
            end)
            local r=rows[#rows]
            r.badge=q.badge
            if #list==1 then
                r.detail="Only quality available"
            elseif (list[i-1] and list[i-1].name==q.name) or (list[i+1] and list[i+1].name==q.name) then
                r.detail=(q.title and q.title.."  ·  " or "").."Track "..q.id
            end
        end
        if #list>1 then
            choice("Auto",auto,function() mp.set_property("file-local-options/vid","auto") end)
        elseif #list==0 then
            add("No video tracks",nil,function() menu("settings") end)
        end
    elseif m=="sleep" then
        for _,v in ipairs({0,10,15,20,30,45,60}) do
            choice(v==0 and "Off" or v.." minutes",v==(s.minutes or 0),function()
                s.minutes=v
                s.sleep=v>0 and clock()+v*60 or nil
            end)
        end
    elseif delays[m] then
        local kind=delays[m].kind
        local function track(name,selected,fn)
            add(name,selected and "check",function()
                delayEdit.cancel()
                s.focus=nil
                fn()
            end)
        end
        local sub=kind=="sub"
        if sub then track("Off",not native("sub-visibility") or not num("sid"),function() set("sub-visibility",false) end) end
        for _,t in ipairs(s.tracks) do
            if t.type==kind then
                track(trackName(t).."   ·   "..t.id,t.selected and (not sub or native("sub-visibility")),function()
                    if sub then
                        selectSubtitle(t.id)
                        set("sub-visibility",true)
                    else set("aid",t.id) end
                end)
            end
        end
        if #rows==0 then add("No tracks available",nil,function() end) end
    end
    return rows
end
-- Give slow motion a little more travel. Both mappings meet at 1x.
local normal=3/7
local function speedFraction(v)
    return v<=1 and (v-.25)/.75*normal or normal+(v-1)/2*(1-normal)
end
local function sliderSpeed(f)
    return f<=normal and .25+.75*f/normal or 1+2*(f-normal)/(1-normal)
end
function delayEdit.draw(cx,cy,w,unit)
    local e=s.edit
    local fw=min(w-112,max(148,140*fontScale()))
    local h=38*unit
    local left,top=cx-fw/2,cy-h/2
    local over=region("rowValue",left,top,fw,h,delayEdit.begin)
    local size=min(18,26*unit/fontScale())
    if not e then
        box(left,top,fw,h,9,white,over and .2 or .09)
        local value=delayText(s.menu)
        local _,width=fit(value,size,nil,true)
        label(cx-9,cy,value,size*min(1,(fw-42)/width),5,true)
        icon("pencil",left+fw-18,cy,13,white,over and 1 or .68)
        return
    end
    -- The unit stays outside the editable text. Select the existing number
    -- on the first click so a new signed value can be typed immediately.
    local unitSize=min(13,18*unit/fontScale())
    local _,suffix=fit("ms",unitSize)
    local _,width=fit(e.text,size,nil,true)
    size=size*min(1,(fw-suffix-36)/max(1,width))
    local x=left+14
    box(left,top,fw,h,9,white,.9)
    box(left+1.5,top+1.5,fw-3,h-3,8,"191919")
    if e.selected then
        box(x-3,top+5,select(2,fit(e.text,size,nil,true))+6,h-10,3,"BC6225")
    elseif now%1<.6 then
        box(x+select(2,fit(e.text:sub(1,e.pos),size,nil,true)),top+7,1.5,h-14,0,white)
    end
    label(x,cy,e.text,size,4,true)
    label(left+fw-12,cy,"ms",unitSize,6,false,white,.75)
    local function button(id,bx,ico,fn,enabled)
        local hover=region(id,bx-20,cy-h/2,40,h,fn)
        dot(bx,cy,min(16,h/2),white,hover and enabled and .32 or .15)
        icon(ico,bx,cy,min(17,h*.6),white,enabled and 1 or .35)
    end
    button("rowCancel",left-26,"close",delayEdit.cancel,true)
    button("rowApply",left+fw+26,"check",delayEdit.apply,tonumber(e.text)~=nil)
end
-- The track list and delay controls can be folded independently. Keep the
-- selected track and current offset readable even when both are closed.
local function sectionHeader(x,y,w,h,tracks,summary)
    local group=delays[s.menu]
    local folded=s[tracks and "tracksFolded" or "delayFolded"]
    local name=tracks and group.heading or group.name
    local function toggle()
        if tracks then s.tracksFolded=not folded
        else
            delayEdit.cancel()
            delayEdit.fold(not folded)
        end
        s.focus=nil
    end
    local hover=region(tracks and "rowTracks" or "rowDelay",x,y,w,h,toggle)
    if hover then box(x+3,y+3,w-6,h-6,9,white,.1) end
    -- Reserve the same space as the back arrow without shrinking the hit area.
    if not tracks then
        x,w=x+40,w-40
        region("rowDelayIcon",x,y,40,h,toggle,name,s.menu)
    end
    local cy=y+h/2
    icon(tracks and group.icon or s.menu,x+21,cy,min(23,h*.65))
    icon(folded and "down" or "up",x+w-22,cy,15)
    local padding=39
    local room=w-padding-54
    local size=min(tracks and 15 or 13,h*.47/fontScale())
    local _,tw=fit(name,size,nil,true)
    local reserve=tracks and min(80,room*.32) or max(68,52*fontScale())
    size=size*min(1,(room-reserve)/tw)
    label(x+padding,cy,name,size,4,true)
    if folded and summary then
        local space=room-select(2,fit(name,size,nil,true))
        local font=min(13,h*.46/fontScale())
        if not tracks then font=font*min(1,space/select(2,fit(summary,font))) end
        label(x+w-44,cy,tracks and fit(summary,font,space) or summary,font,6,false,white,.8)
    end
end
local function drawSlider(x,y,w,h)
    local delay=delays[s.menu]
    local unit=h/(delay and (s.delayFolded and 56 or 194) or 250)
    local v=num(s.menu,delay and 0 or 1)
    if delay then
        s.delayY=nil
        box(x,y,w,1,0,white,.19)
        sectionHeader(x,y,w,56*unit,false,delayText(s.menu))
        if s.delayFolded then return end
        s.delayY=y
        local resetWidth=max(68,52*fontScale())
        local rx,ry=x+w-44-resetWidth,y+13*unit
        local reset=s.actions[delay.reset]
        local over=region("rowReset",rx,ry,resetWidth,30*unit,reset.fn,reset.name,delay.reset)
        box(rx,ry,resetWidth,30*unit,15*unit,white,over and .28 or .14)
        label(rx+resetWidth/2,ry+15*unit,"Reset",min(12,17*unit/fontScale()),5,true)
        delayEdit.draw(x+w/2,y+92*unit,w,unit)
    else
        if region("back",x,y,w,56*unit,menuBack,"Back") then
            box(x+3,y+3,w-6,56*unit-6,10,white,.1)
        end
        icon("back",x+24,y+28*unit,15)
        label(x+48,y+28*unit,"Playback speed",13,4,true)
        box(x,y+56*unit,w,1,0,white,.18)
        label(x+w/2,y+92*unit,fmt("%.2fx",v),min(18,26*unit),5,true)
    end
    local cy=y+142*unit
    for _,direction in ipairs({-1,1}) do
        local cx=x+(direction<0 and 32 or w-32)
        local r=min(16,22*unit)
        local over=region("rowStep"..direction,cx-20,cy-r,40,2*r,function() stepSlider(direction) end)
        dot(cx,cy,r,white,over and .27 or .12)
        box(cx-5,cy-1.2,10,2.4,1,white)
        if direction>0 then box(cx-1.2,cy-5,2.4,10,1,white) end
    end
    local start,width=x+64,w-128
    -- Freeze the range while dragging, even when moving a large saved offset
    -- back through zero. The center of the bipolar track always means sync.
    local range=delay and (s.drag and s.drag.range or max(5,math.ceil(abs(v))))
    local amount=width*clamp(delay and (.5+v/(2*range)) or speedFraction(v),0,1)
    local hitHeight=min(32,44*unit)
    local over=region("rowSlider",start-10,cy-hitHeight/2,width+20,hitHeight)
    hits[#hits].prop,hits[#hits].range=s.menu,range
    box(start,cy-2,width,4,2,white,.42)
    local origin=delay and width/2 or 0
    box(start+min(origin,amount),cy-2,abs(amount-origin),4,2,white)
    if delay then box(start+origin-1,cy-6,2,12,1,white,.85) end
    dot(start+amount,cy,(over or s.drag and s.drag.id=="rowSlider") and 9 or 8,white)
    if delay then
        local size=min(11,14*unit/fontScale())
        label(start,y+171*unit,"Earlier",size,4,false,white,.75)
        label(start+width,y+171*unit,"Later",size,6,false,white,.75)
        return
    end
    local pw=(w-64)/5
    for i,preset in ipairs({1,1.25,1.5,2,3}) do
        local left=x+16+(i-1)*(pw+8)
        local top=y+183*unit
        local hover=region("rowPreset"..i,left,top,pw,32*unit,function() speed(preset) end)
        box(left,top,pw,32*unit,16,white,hover and .3 or v==preset and .21 or .11)
        local factor=min(fontScale(),pw/32,unit*1.45)/fontScale()
        label(left+pw/2,top+16*unit,fmt(preset==1.25 and "%.2f" or "%.1f",preset),12*factor,5,true)
        if i==1 then label(left+pw/2,y+226*unit,"Normal",10*factor,5,true,white,.74) end
    end
end
local function qualityLabel(x,y,value,badge,auto,right,limit)
    local fk=max(1,fontScale())
    local main,width=fit((auto and "Auto (" or "")..value,14,limit)
    local endWidth=auto and round(6*fk) or 0
    if right then
        x=x-(badge and round(18*fk) or 0)-endWidth
        label(x,y,main,14,6)
    else
        label(x,y,main,14,4)
        x=x+width
    end
    if badge then
        label(x+2,y-round(5*fk),badge,10,4,true,white,.8)
        x=x+round(18*fk)
    end
    if auto then label(x,y,")",14,4) end
end
local function drawMenu(dt)
    local fk=max(1,fontScale())
    local context=s.menu=="context"
    local delay=delays[s.menu]
    local heading=delay and delay.heading or headings[s.menu]
    local rows=menuRows()
    local rh=context and max(40,round(32*fk)) or max(48,round(40*fk))
    local top=heading and max(53,round(44*fk)) or 8
    local baseW=context and 356 or s.menu=="video" and 262 or s.menu=="settings" and 342 or 306
    local w=min(W-24,round(baseW*(fk>1.1 and fk/1.1 or 1)))
    -- Keep long menus below the title and window controls when space allows.
    local available=H-(H>=360 and 112 or 76)
    local footer=8
    if delay or s.menu=="speed" then
        w=min(max(330,round(230*fk)),W-24)
        if delay then
            -- Keep one track and the entire editor visible even in the miniplayer.
            top=min(top,floor(available*.22))
            rh=min(rh,floor(available*.19))
            footer=min(max(194,round(132*fk)),available-top-rh)
            if s.delayFolded then footer=round(footer*56/194) end
        else
            top=0
            footer=min(max(250,round(170*fk)),available)
        end
    end
    local count=s.tracksFolded and 0 or min(#rows,max(1,floor((available-top-footer)/rh)))
    local h=count*rh+top+footer
    local x=clamp(s.menuX or W-12-w,12,W-w-12)
    local y=clamp(s.menuY or H-62-h,8,H-h-62)
    local list=s.menuList
    if delay and count>0 and (not s.rows or s.visibleRows==0) and #rows>count then
        for i,row in ipairs(rows) do
            if row.ico=="check" then
                scroll.snap(list,clamp(i-1-floor(count/2),0,#rows-count))
                break
            end
        end
    end
    s.rows,s.visibleRows=rows,count
    opacity=clamp((now-s.opened)*8,0,1)
    y=y+8*(1-opacity)
    region("menu",x,y,w,h)
    box(x,y,w,h,13,black,.65)
    if heading then
        local bh=s.tracksFolded and top or top-5
        local bw=delay and 40 or w
        if region("back",x,y,bw,bh,menuBack,"Back") then box(x+3,y+3,bw-6,bh-6,10,white,.12) end
        icon("back",x+23,y+bh/2,15)
        if delay then
            local active
            if s.tracksFolded then
                for _,r in ipairs(rows) do if r.ico=="check" then active=r.name break end end
            end
            sectionHeader(x+bw,y,w-bw,bh,true,active)
        else label(x+44,y+bh/2,heading,15,4,true) end
        if not s.tracksFolded then box(x,y+bh,w,1,0,white,.19) end
    end
    -- Only the list moves. Keep both the track heading and delay editor
    -- stationary, and clip the mouse targets along with the partial rows.
    local firstY,lastY=y+top,y+top+count*rh
    local shift=count>0 and scroll.update(dt,rh,#rows,count,list) or 0
    for j=max(1,floor(shift/rh)+1),min(#rows,count+math.ceil(shift/rh)) do
        local begin=#events+1
        local r=rows[j]
        local cy=firstY+rh*(j-.5)-shift
        local a,b=max(firstY,cy-rh/2),min(lastY,cy+rh/2)
        local hovered=region("row"..j,x+3,a,w-6,b-a,r.fn,r.name,r.id)
        if hovered or s.focus==j then box(x+5,cy-rh/2+1,w-10,rh-2,8,white,.13) end
        icon(r.ico,x+28,cy,r.ico=="check" and 16 or 23)
        local hint=r.id and s.hints[r.id]
        local value=type(r.value)=="string" and r.value or ""
        local start=s.menu=="settings" and 64 or 48
        local reserved=r.sub and 90 or r.value~=nil and 70 or hint and select(2,fit(hint,12))+30 or 16
        local size=delay and min(14,rh*.55/fk) or 14
        local text,nameW=fit(r.name,size,w-start-reserved)
        if s.menu=="video" then
            qualityLabel(x+44,cy-(r.detail and round(8*fk) or 0),r.name,r.badge,false,false,w-84)
            if r.detail then label(x+44,cy+round(9*fk),fit(r.detail,12,w-68),12,4,false,white,.76) end
        else
            label(x+start,cy,text,size,4)
        end
        if r.sub then
            local room=w-start-nameW-50
            if r.ico=="quality" then
                qualityLabel(x+w-36,cy,value,r.badge,r.auto,true,room-(r.badge and 18*fk or 0)-(r.auto and 6*fk or 0))
            else
                label(x+w-35,cy,fit(value,14,room),14,6,false,white,.78)
            end
            icon("right",x+w-22,cy,11,white,.78)
        elseif type(r.value)=="boolean" then switch(x+w-38,cy,r.value)
        elseif hint then label(x+w-18,cy,hint,12,6,false,white,.72) end
        if cy-rh/2<firstY or cy+rh/2>lastY then clipRow(begin,firstY,lastY) end
    end
    if count>0 then scrollBar(x+w-6,firstY,count*rh,list,count,#rows) end
    if delay or s.menu=="speed" then drawSlider(x,lastY,w,footer) end
    opacity=1
end

-- Only query the visible page. GPU passes and perf-info can be expensive
-- and are unavailable on some output drivers.
do
    local function sorted(t)
        local names={}
        for name in pairs(t) do names[#names+1]=name end
        table.sort(names)
        return names
    end
    local labels={
        ["current-vo"]="Video output",["current-ao"]="Audio output",["current-gpu-context"]="GPU context",
        ["current-window-scale"]="Window scale",["display-names"]="Displays",["display-fps"]="Display Hz",
        ["estimated-display-fps"]="Estimated Hz",["container-fps"]="Video FPS",["estimated-vf-fps"]="Filtered FPS",
        ["hwdec-current"]="HW decoder",["deinterlace-active"]="Deinterlacing",
        ["estimated-frame-number"]="Frame number",["estimated-frame-count"]="Total frames",
        ["video-speed-correction"]="Video correction",["audio-speed-correction"]="Audio correction",
        ["decoder-frame-drop-count"]="Decoder drops",["frame-drop-count"]="Output drops",
        ["vo-delayed-frame-count"]="Delayed frames",["mistimed-frame-count"]="Mistimed frames",
        ["vo-presentation-delay"]="Presentation",["display-sync-active"]="Display sync",
        ["vsync-jitter"]="VSync jitter",["vsync-ratio"]="VSync ratio",avsync="A/V sync",
        ["ao-volume"]="Output volume",["ao-mute"]="Output muted",vf="Video filters",af="Audio filters",
        ["ff-index"]="FFmpeg index",["src-id"]="Demuxer ID",["program-id"]="Program ID",
        ["codec-desc"]="Codec details",["decoder-desc"]="Decoder details",["external-filename"]="File",
        ["max-cll"]="MaxCLL",["max-fall"]="MaxFALL",["max-pq-y"]="Max PQ (Y)",["avg-pq-y"]="Avg PQ (Y)",
        w="Width",h="Height",dw="Display width",dh="Display height",par="Pixel aspect",sar="Storage aspect",
        gamma="Transfer",colormatrix="Color matrix",colorlevels="Color levels",pixelformat="Pixel format",
        ["hw-pixelformat"]="HW pixel format",samplerate="Sample rate",fps="FPS",id="ID",sub="Subtitles",
    }
    local function pretty(key)
        key=key:gsub("^demux%-","")
        return labels[key] or (key:gsub("[-_]"," "):gsub("^%l",string.upper))
    end
    local function valueOf(key,v)
        if type(v)=="boolean" then return v and "Yes" or "No" end
        if type(v)~="number" then return tostring(v) end
        if v~=v then return "—" end
        if key:match("bitrate$") then return fmt("%.2f kbps",v/1000) end
        if key:match("samplerate$") then return v.." Hz" end
        if key=="demux-duration" then return fmt("%.3f s",v) end
        if key:match("fps$") then return fmt("%.3f fps",v) end
        if key:match("^replaygain.*gain$") then return fmt("%+.2f dB",v) end
        if key:match("luma$") or key=="max-cll" or key=="max-fall" or key:match("^scene%-") then
            return fmt("%g cd/m²",v)
        end
        if key:match("%-pq%-y$") and v>=0 and v<=1 then
            local p=v^(32/2523)
            local nits=10000*(max(p-3424/4096,0)/(2413/128-2392/128*p))^(16384/2610)
            return fmt("%.2f%% PQ   /   %.2f cd/m²",100*v,nits)
        end
        return fmt("%.7g",v)
    end
    -- Include new fields added by mpv, including crop, HDR and track flags.
    local function fields(add,title,t,base)
        local first=true
        local flags={}
        for _,key in ipairs(sorted(t)) do
            local v=t[key]
            if t.type and type(v)=="boolean" then
                if v and key~="selected" then flags[#flags+1]=pretty(key) end
            elseif type(v)~="table" and (not base or v~=base[key]) and v==v then
                if first then add(title) first=false end
                add(pretty(key),valueOf(key,v))
            end
        end
        if #flags>0 then add("Flags",table.concat(flags,", ")) end
    end
    local function properties(add,names)
        for key in names:gmatch("%S+") do
            local v=mp.get_property_osd(key,"")
            if v~="" then add(pretty(key),v=="yes" and "Yes" or v=="no" and "No" or v) end
        end
    end
    local function media(add)
        add("File")
        properties(add,"filename media-title duration file-size file-format")
        for _,tag in ipairs(native("display-tags",{})) do
            local value=get("metadata/by-key/"..tag)
            if value and tag:lower()~="title" then add(pretty(tag),value) end
        end
        for _,key in ipairs({"chapter","edition"}) do
            local index=num(key=="edition" and "current-edition" or key)
            if index and index>=0 then
                local list=key.."-list/"
                add(pretty(key),fmt("%d / %d   %s",index+1,num(list.."count",0),get(list..index.."/title","")))
            end
        end
        add("Display")
        properties(add,"current-vo display-names current-gpu-context current-window-scale display-fps estimated-display-fps deinterlace deinterlace-active")
        local dim=native("osd-dimensions",{})
        if dim.w and dim.h then
            add("Video area",fmt("%d × %d   at %d, %d",dim.w-(dim.ml or 0)-(dim.mr or 0),
                dim.h-(dim.mt or 0)-(dim.mb or 0),dim.ml or 0,dim.mt or 0))
        end
        fields(add,"Display target",native("video-target-params",{}))
        for _,kind in ipairs({"video","audio"}) do
            local track=native("current-tracks/"..kind)
            local input=native(kind.."-params",{})
            local output=native(kind.."-out-params",{})
            if track or next(input) or next(output) then
                add(pretty(kind))
                if track then
                    add("Codec",track["codec-desc"] or track.codec or "—")
                    if track["codec-profile"] then add("Profile",track["codec-profile"]) end
                    if track.decoder then add("Decoder",track.decoder) end
                end
                if kind=="video" then
                    properties(add,"hwdec-current container-fps estimated-vf-fps video-bitrate estimated-frame-number estimated-frame-count vf")
                    fields(add,"Frame",native("video-frame-info",{}))
                else
                    properties(add,"current-ao audio-device ao-volume ao-mute audio-delay audio-bitrate af")
                end
                fields(add,pretty(kind).." input",input)
                fields(add,pretty(kind).." output changes",output,input)
            end
        end
    end
    local function timings(add)
        local frames=native("vo-passes",{})
        for _,name in ipairs(sorted(frames)) do
            local passes=frames[name]
            local last,avg,peak=0,0,0
            for _,p in ipairs(passes) do
                last,avg,peak=last+p.last,avg+p.avg,peak+p.peak
            end
            local function times(a,b,c) return fmt("%.1f / %.1f / %.1f µs",a/1000,b/1000,c/1000) end
            add(pretty(name).."   ·   Last / average / peak")
            add("Total",times(last,avg,peak))
            for i,p in ipairs(passes) do
                add(fmt("Pass %d   ·   %.1f%%",i,last>0 and 100*p.last/last or 0),p.desc or "—")
                add("Time",times(p.last,p.avg,p.peak),p.samples)
            end
        end
    end
    local function cacheInfo(add)
        local c=native("demuxer-cache-state")
        if not c then return end
        local function bytes(n) return fmt("%.2f MiB",(n or 0)/1048576) end
        local a,b=c["reader-pts"],c["cache-end"]
        local function stamp(t) return t and fmt("%.3f s",t) or "—" end
        add("Packet queue",stamp(a).."  –  "..stamp(b))
        local ahead=a and b and b-a or c["cache-duration"]
        add("Read ahead",stamp(ahead),ahead)
        add("State",c["debug-seeking"] and "Seeking to "..stamp(c["debug-seeking"]) or c.eof and "End of file"
            or c.underrun and "Underrun" or c.idle and "Idle" or "Reading")
        add("Input rate",bytes(c["raw-input-rate"]).."/s",c["raw-input-rate"])
        add("Total RAM",bytes(c["total-bytes"]))
        add("Forward RAM",bytes(c["fw-bytes"]),c["fw-bytes"])
        add("Disk cache",c["file-cache-bytes"] and bytes(c["file-cache-bytes"]) or "Disabled")
        add("Media seeks",c["debug-low-level-seeks"] or "—")
        add("Stream seeks",c["debug-byte-level-seeks"] or "—")
        add("Start cached",c["bof-cached"] and "Yes" or "No")
        add("End cached",c["eof-cached"] and "Yes" or "No")
        for i,r in ipairs(c["seekable-ranges"] or {}) do
            add("Range "..i,stamp(r.start).."  –  "..stamp(r["end"]))
        end
    end
    local function syncInfo(add)
        properties(add,"video-sync display-sync-active display-fps estimated-display-fps container-fps estimated-vf-fps")
        add("Frame counts")
        for _,key in ipairs({"decoder-frame-drop-count","frame-drop-count","vo-delayed-frame-count","mistimed-frame-count"}) do
            local v=num(key)
            if v then add(pretty(key),v,v) end
        end
        add("Current   /   mean ± standard deviation")
        for _,key in ipairs({"avsync","vo-presentation-delay","video-speed-correction","audio-speed-correction","vsync-ratio","vsync-jitter"}) do
            local v=num(key)
            if v then
                local unit=""
                if key=="avsync" or key=="vo-presentation-delay" then v,unit=v*1000," ms"
                elseif key:find("correction") then v,unit=(v-1)*100,"%" end
                local row=add(pretty(key),fmt("%.4f",v),v)
                local sum,sum2=0,0
                for _,x in ipairs(row.graph) do sum,sum2=sum+x,sum2+x*x end
                local mean=sum/#row.graph
                row[2]=fmt("%.4f / %.4f ± %.4f%s",v,mean,math.sqrt(max(0,sum2/#row.graph-mean^2)),unit)
            end
        end
    end
    local function tracks(add)
        for _,t in ipairs(s.tracks) do
            local title=fmt("%s %d%s",pretty(t.type),t.id,t.selected and "   ·   Selected" or "")
            fields(add,title,t)
        end
    end
    local function performance(add)
        for i,p in ipairs(native("perf-info",{})) do
            add(i.."   "..p.name)
            add("Value",p.text or p.value or "—",p.value,p.name)
        end
    end
    local pages={Media=media,Timings=timings,Cache=cacheInfo,Tracks=tracks,Sync=syncInfo,Perf=performance}
    function stats.sample()
        if now<(s.nextSample or 0) then return end
        local page=stats.pages[s.statPage]
        s.nextSample=now+(page=="Sync" and .1 or .5)
        local rows={}
        local function add(name,value,sample,seriesKey)
            local row={name,value~=nil and tostring(value) or nil}
            rows[#rows+1]=row
            if type(sample)=="number" and sample==sample then
                local key=seriesKey or name
                local series=s.history[key] or {}
                series[#series+1]=sample
                if #series>40 then table.remove(series,1) end
                s.history[key]=series
                row.graph=series
            elseif type(sample)=="table" then row.graph=sample end
            return row
        end
        if page=="Overview" then
            local graphs={["Read speed"]=num("cache-speed",0),["Cache size"]=num("demuxer-cache-state/fw-bytes",0),
                ["Buffer health"]=num("demuxer-cache-duration",0)}
            for _,row in ipairs(statsRows()) do add(row[1],row[2],graphs[row[1]]) end
        else pages[page](add) end
        if #rows==0 then add("No "..page:lower().." data reported by mpv") end
        s.statRows=rows
    end
end
function stats.graph(series,x,y,width,height,c)
    local low,high=0,0
    local first=max(1,#series-39)
    for i=first,#series do low,high=min(low,series[i]),max(high,series[i]) end
    box(x,y,width,height,1,black,.4)
    local step=width/40
    local k=height/max(1e-9,high-low)
    local p=assdraw.ass_new()
    p:an(7)
    p:pos(x,y)
    p:append("{\\bord0\\shad0"..color(c).."}")
    p:draw_start()
    for i=first,#series do
        local value=series[i]*k
        local top=clamp(high*k-max(0,value),0,height-1)
        local left=(i-first)*step
        p:rect_cw(left,top,left+step,min(height,top+max(1,abs(value))))
    end
    p:draw_stop()
    if #series>0 then events[#events+1]=p.text end
end

-- Wrap diagnostic values at sample time, never on each animation frame.
-- Keep the complete text accessible, including file names and GPU passes.
function stats.layout(w,fk)
    if s.layoutSource==s.statRows and s.layoutWidth==w then return s.layoutRows end
    local rows={}
    local col=min(round(135*fk),round(w*.38))
    local size=min(11.5,w/(27*fk))
    local function wrap(text,width,bold)
        local lines={}
        text=clean(text)
        while text~="" do
            local part=fit(text,size,width,bold)
            if part==text then lines[#lines+1]=text break end
            local cut=part:sub(1,-4)
            local len=cut:match("^.*%s()") or #cut+1
            if len<=1 then break end
            lines[#lines+1]=cut:sub(1,len-1)
            text=text:sub(len):gsub("^%s+","")
        end
        return lines
    end
    for i,row in ipairs(s.statRows) do
        local section=not row[2]
        local left=wrap(row[1],section and w-32 or col-14,true)
        local right=wrap(row[2],w-col-28,false)
        for j=1,max(#left,#right) do
            rows[#rows+1]={name=left[j],value=right[j],section=section,col=col,size=size,
                graph=j==1 and row.graph,color=i%2==0 and "CC9638" or "BABA42"}
        end
    end
    s.layoutSource,s.layoutWidth,s.layoutRows=s.statRows,w,rows
    return rows
end

local function drawStats(dt)
    local keys=s.stats=="keys"
    local fk=max(1,fontScale())
    local w=min(W-20,round((keys and 560 or 502)*fk))
    s.statsWidth=w
    if not keys then stats.sample() end
    local rows=keys and s.help or stats.layout(w,fk)
    local tabH=max(29,round(22*fk))
    local navH=keys and 0 or round(31*fk)
    local header=20+tabH+navH
    local rh=round((keys and 26 or 16)*fk)
    local visible=min(#rows,max(1,floor((H-header-61)/rh)))
    local h=visible*rh+header
    region("statsbox",10,10,w,h)
    box(10,10,w,h,6,"101010",.77)
    local tabScale=min(fk,(w-52)/276)
    local tab1,tab2=round(116*tabScale),round(160*tabScale)
    for i,v in ipairs({{"stats","Stats for nerds"},{"keys","Keyboard shortcuts  ?"}}) do
        local x=i==1 and 18 or 18+tab1+6
        local len=i==1 and tab1 or tab2
        local over=region("tab"..i,x,15,len,tabH,function() stats.select(v[1]) end,v[2],v[1])
        if over or s.stats==v[1] then box(x,16,len,tabH-2,6,white,.16) end
        label(x+len/2,15+tabH/2,v[2],12*tabScale/fk,5,true)
    end
    region("xstats",w-24,10,34,36,function() s.stats=false end,"Close","escape")
    icon("close",w-8,28,14)
    if not keys then
        local width=(w-14)/#stats.pages
        local top=header-navH
        box(18,header-5,w-16,1,0,white,.13)
        for i,name in ipairs(stats.pages) do
            local x=17+(i-1)*width
            local selected=i==s.statPage
            local over=region("statsPage"..i,x,top,width,navH,function() stats.select("stats",i) end)
            if over then box(x,top,width,navH-5,5,white,.10) end
            if selected then box(x+6,header-6,width-12,2,1,red) end
            label(x+width/2,top+(navH-5)/2,name,min(11,width/(5.8*fk)),5,true,white,selected and 1 or .76)
        end
    end
    local list=s.statsList
    list.height=h
    local shift=scroll.update(dt,rh,#rows,visible,list)
    local first=max(0,floor(shift/rh))
    for i=first+1,min(#rows,visible+math.ceil(shift/rh)) do
        local row=rows[i]
        local y=header+rh*(i-.5)-shift
        local begin=#events+1
        if keys then
            if i%2==0 then box(17,y-rh/2,w-15,rh,3,white,.06) end
            local key,keyW=fit(row.key,12,min(round(127*fk),w*.45),true)
            label(27,y,fit(row.desc,13,w-keyW-51),13,4)
            label(w-12,y,key,12,6,true,"FFDEAC")
        elseif row.section then
            box(17,y-rh/2,w-15,rh,2,white,.09)
            label(23,y,row.name,row.size,4,true,"FFDEAC")
        else
            label(row.col,y,row.name,row.size,6,true)
            local x=row.col+10
            local room=w-10-x
            local width=row.graph and floor(room-select(2,fit(row.value,row.size))-12) or 0
            if width>=40 then
                stats.graph(row.graph,x,y-rh*.33,min(width,round(170*fk)),rh*.66,row.color)
                label(w-10,y,row.value,row.size,6)
            else label(x,y,row.value,row.size,4) end
        end
        if y-rh/2<header or y+rh/2>h then clipRow(begin,header,h) end
    end
    scrollBar(w+3,header,rh*visible,list,visible,#rows)
end

local function chapterLoop(index,t,stop)
    if s.loop==index then
        mp.set_property("ab-loop-a","no")
        mp.set_property("ab-loop-b","no")
        s.loop=nil
    elseif stop>t then
        set("ab-loop-a",t)
        set("ab-loop-b",stop)
        s.loop=index
        seekChapter(index)
    end
end
-- Read the current preference on each wheel event without polling or spawning
-- a process. Keep the library and result buffer alive for the lifetime of mpv.
local function windowsWheelReader()
    if not windows or not opts.useSystemScroll or opts.playlistScrollStep>0 then return end
    local ok,reader=pcall(function()
        local ffi=require "ffi"
        ffi.cdef[[int __stdcall SystemParametersInfoW(unsigned int, unsigned int, void *, unsigned int);]]
        local user32=ffi.load("user32")
        local lines=ffi.new("unsigned int[1]")
        local function read()
            if user32.SystemParametersInfoW(0x0068,0,lines,0)~=0 then -- SPI_GETWHEELSCROLLLINES
                return tonumber(lines[0])
            end
        end
        if read() then return read end
    end)
    if ok and reader then return reader end

    -- Plain Lua builds lack FFI. Refresh asynchronously on startup and refocus.
    local cached,pending
    local reg=utils.join_path(os.getenv("SystemRoot") or "C:\\Windows","System32\\reg.exe")
    local function refresh()
        if pending then return end
        pending=true
        mp.command_native_async({name="subprocess",playback_only=false,capture_stdout=true,
            capture_stderr=true,args={reg,"query",[[HKCU\Control Panel\Desktop]],"/v","WheelScrollLines"}},
            function(success,res)
                pending=false
                if not success or not res or res.status~=0 then return end
                local lines=tonumber((res.stdout or ""):match("WheelScrollLines%s+REG_SZ%s+(%S+)"))
                if lines and lines>=-1 and lines<=0xffffffff and lines==floor(lines) then
                    cached=lines==-1 and 0xffffffff or lines
                end
            end)
    end
    refresh()
    mp.observe_property("focused","bool",function(_,focused) if focused then refresh() end end)
    return function() return cached end
end
local readWheelLines=windowsWheelReader()
-- Wheel events include inertia and have no finger-up marker. On Windows
-- read just contact count and tip state from the foreground touchpad. Use
-- a private message-only window on this Lua thread; never take an existing
-- registration from another input handler or subscribe to background input.
function scroll.contact(pad,active)
    if active and not pad.active then pad.id=pad.id+1 end
    pad.active=active
    if active then pad.last=clock() end
end

function scroll.windowsTouchpad()
    local ffi=require "ffi"
    if not ffi.abi("64bit") then return end
    if not pcall(ffi.typeof,"yt_device") then ffi.cdef[[
        typedef struct { unsigned short page, usage; unsigned flags; void *window; } yt_device;
        typedef struct { unsigned kind, bytes; void *device; uintptr_t param;
                         unsigned length, count; } yt_report;
        unsigned GetRegisteredRawInputDevices(yt_device *, unsigned *, unsigned);
        int RegisterRawInputDevices(yt_device *, unsigned, unsigned);
        unsigned GetRawInputBuffer(void *, unsigned *, unsigned);
        unsigned GetRawInputDeviceInfoW(void *, unsigned, void *, unsigned *);
        void *CreateWindowExA(unsigned, const char *, const char *, unsigned,
            int, int, int, int, void *, void *, void *, void *);
        int DestroyWindow(void *);
        int HidP_GetUsageValue(int, unsigned short, unsigned short, unsigned short,
            unsigned *, void *, void *, unsigned);
        int HidP_GetUsages(int, unsigned short, unsigned short, unsigned short *,
            unsigned *, void *, void *, unsigned);
    ]] end
    local win,hid=ffi.load("user32"),ffi.load("hid")
    local devices=ffi.new("yt_device[32]")
    local size=ffi.new("unsigned[1]")
    local stride=ffi.sizeof("yt_device")
    local function available(owner)
        size[0]=32
        local n=win.GetRegisteredRawInputDevices(devices,size,stride)
        if n>32 then return false end
        for i=0,n-1 do
            local d=devices[i]
            if d.page==13 and (d.usage==5 or d.usage==0) then
                return owner~=nil and d.window==owner
            end
        end
        return owner==nil
    end
    if not available() then return end
    local raw=ffi.new("uint8_t[65536]")
    local usages=ffi.new("unsigned short[64]")
    local count=ffi.new("unsigned[1]")
    local device,descriptor
    local window=win.CreateWindowExA(0,"STATIC",nil,0,0,0,0,0,ffi.cast("void *",-3),nil,nil,nil)
    if window==nil then return end
    local reg=ffi.new("yt_device[1]",{{13,5,0,window}})
    if win.RegisterRawInputDevices(reg,1,stride)==0 then win.DestroyWindow(window) return end
    local pad={id=0}
    function pad.close()
        if available(window) then
            reg[0].window,reg[0].flags=nil,1 -- RIDEV_REMOVE
            win.RegisterRawInputDevices(reg,1,stride)
        end
        win.DestroyWindow(window)
    end
    local function read(r,bytes)
        if device~=r.device then
            size[0]=0
            if win.GetRawInputDeviceInfoW(r.device,0x20000005,nil,size)~=0
                or size[0]==0 or size[0]>65536 then return end
            local data=ffi.new("uint8_t[?]",size[0])
            if win.GetRawInputDeviceInfoW(r.device,0x20000005,data,size)~=size[0] then return end
            device,descriptor=r.device,data
        end
        for i=0,r.count-1 do
            local p=bytes+i*r.length
            size[0]=64
            -- A zero count can be a continuation of a hybrid HID frame.
            if hid.HidP_GetUsageValue(0,13,0,0x54,count,descriptor,p,r.length)==0x110000
                and count[0]>0 and hid.HidP_GetUsages(0,13,0,usages,size,descriptor,p,r.length)==0x110000 then
                local touching=false
                for j=0,size[0]-1 do
                    if usages[j]==0x42 then touching=true break end
                end
                scroll.contact(pad,touching and count[0]>=2)
            end
        end
    end
    function pad.poll()
        size[0]=ffi.sizeof(raw)
        local n=win.GetRawInputBuffer(raw,size,24) -- sizeof(RAWINPUTHEADER) on Win64
        local offset=0
        if n>2048 then return end
        for i=1,n do
            if offset+32>ffi.sizeof(raw) then break end
            local r=ffi.cast("yt_report *",raw+offset)
            if r.bytes<32 or offset+r.bytes>ffi.sizeof(raw) then break end
            if r.kind==2 and r.length>0 and r.count<=(r.bytes-32)/r.length then
                read(r,raw+offset+32)
            end
            offset=math.ceil((offset+r.bytes)/8)*8
        end
    end
    return pad
end
function scroll.focus(_,focused)
    if focused and not scroll.pad and windows then
        local ok,pad=pcall(scroll.windowsTouchpad)
        if ok then scroll.pad=pad end
    elseif not focused and scroll.pad then
        scroll.pad.close()
        scroll.pad=nil
    end
end
mp.observe_property("focused","bool",scroll.focus)
local compactRow=max(48,round(40*fontScale()))
local function listWheelStep(pitch,visible,lineHeight)
    if opts.playlistScrollStep>0 then return clamp(opts.playlistScrollStep,.01,1) end
    local lines=readWheelLines and readWheelLines() or 3
    -- Panels use a compact transcript row as a line. The shortcut reference
    -- uses its own smaller line height. Cap page scrolling at one viewport.
    return min(visible,lines*(lineHeight or compactRow)/pitch)
end
local function panelPitch()
    return s.panel=="chapters" and max(72,round(60*fontScale())) or compactRow
end
local function panelWidth()
    return min(W-24,max(316,round(260*fontScale())))
end
-- The target always stays inside the list. Only its drawn position can
-- spring past an edge, so the thumb, focus and selected row remain valid.
function scroll.snap(list,pos)
    list.offset,list.scrollPos,list.scrollVelocity=pos,pos,0
end
function scroll.to(list,target)
    target=clamp(target,0,list.scrollLimit or math.huge)
    if (target-list.offset)*list.scrollVelocity<0 then list.scrollVelocity=0 end
    list.offset=target
end
function scroll.by(list,delta)
    if delta==0 then return end
    local old=list.offset
    scroll.to(list,old+delta)
    if old==list.offset and list.scrollLimit and list.scrollLimit>0
        and abs(list.scrollPos-old)*list.pitch<.5 then
        -- A wheel tick against a settled edge produces a short, bounded tug.
        list.scrollVelocity=clamp(delta*list.pitch*10,-440,440)/list.pitch
    end
end
function scroll.update(dt,pitch,total,visible,list)
    local limit=max(0,total-visible)
    if list.scrollLimit~=limit or list.pitch~=pitch then
        list.offset=clamp(list.offset,0,limit)
        list.scrollPos=clamp(list.scrollPos,0,limit)
        list.scrollVelocity=0
    end
    list.scrollLimit,list.scrollPage,list.pitch=limit,visible,pitch
    local distance=list.offset-list.scrollPos
    local speed=list.scrollVelocity
    local pixels=pitch*scale
    if limit==0 or (s.drag and s.drag.scroll and s.drag.scroll.list==list)
        or (abs(distance)*pixels<.4 and abs(speed)*pixels<6) then
        scroll.snap(list,list.offset)
    else
        -- Exact damped spring. A normal step overshoots by about 3% and
        -- settles in under half a second, independent of the frame rate.
        dt=min(dt,1/30)
        local damping,frequency=18,16
        local decay=math.exp(-damping*dt)
        local c,k=math.cos(frequency*dt),math.sin(frequency*dt)/frequency
        local cap=4*compactRow/pitch
        local travel=clamp(distance,-cap,cap)
        local remaining=decay*((c+damping*k)*travel-k*speed)
        local pos=list.scrollPos+travel-remaining
        local stretch=min(12/pitch,.3,visible*.15)
        list.scrollPos=clamp(pos,-stretch,limit+stretch)
        local velocity=decay*((c-damping*k)*speed+(damping^2+frequency^2)*k*travel)
        list.scrollVelocity=pos==list.scrollPos and velocity or 0
    end
    return round(list.scrollPos*pixels)/scale
end
-- Use the whole video as the backdrop. Rows scroll independently of the
-- opening animation, so the selected card stays in view after a resize.
local function drawGrid(dt)
    local count=#s.playlist
    local cols=gridColumns()
    local compact=H<340
    local pad,gap=W>=880 and 24 or 14,16
    local fk=max(1,fontScale())
    local w=min((W-2*pad-(cols-1)*gap)/cols,(H-(compact and 108 or 145))*16/9)
    local h=round(w*9/16)
    local captionH=clamp(round(w*.3+(fk-1)*44),round(72*fk),round(121*fk))
    local pitch=h+(compact and round(66*fk) or captionH)
    local top=min(round(H*.317),H-h-(compact and 55 or 78))
    local start=(W-cols*w-(cols-1)*gap)/2
    local rows=math.ceil(count/cols)
    local visible=max(1,(H-top-12)/pitch)
    s.gridFocus=clamp(s.gridFocus or 1,1,max(1,count))
    if s.gridCols~=cols or s.gridRows~=visible then
        s.gridCols,s.gridRows=cols,visible
        scroll.snap(s,clamp(floor((s.gridFocus-1)/cols),0,max(0,rows-visible)))
    end
    -- A distinct second gesture can set a target during the reveal. Keep
    -- the cards together until the panel lands, then animate to that target.
    local shift=scroll.update(s.gridOpen and s.grid<1 and 0 or dt,pitch,rows,visible,s)
    local progress=1-(1-s.grid)^3
    local slide=round((H+65)*(1-progress))
    -- Only opening and closing move the viewport and its chevron. Scroll
    -- the cards behind a shared edge for bitmaps, text and pointer input.
    local y0=top+slide
    local origin=y0-shift
    local open=s.panel=="playlist"
    opacity=progress
    -- A single feathered edge avoids seams between bands at fractional DPI.
    box(0,0,W,H,0,black,.09)
    local blur=round(H*.17)
    local bleed=blur*3
    events[#events+1]=fmt("{\\an7\\pos(%d,%d)\\bord0\\shad0\\blur%d%s\\p1}m 0 0 l %d 0 %d %d 0 %d",
        -bleed,round(H*.36),blur,color(black,.925),W+2*bleed,W+2*bleed,H+bleed,H+bleed)
    local cy=y0-(compact and 26 or 40)
    local close=open and region("gridClose",W/2-22,cy-22,44,44,function() panel(nil) end,"Close","escape")
    dot(W/2,cy,compact and 16 or 20,black,close and .72 or .45)
    icon("down",W/2,cy,17)
    if count==0 then label(W/2,y0+26,"Playlist is empty",16,5,true) end
    local first=max(0,floor((y0-origin)/pitch))*cols
    local last=min(count,math.ceil((H-origin)/pitch)*cols,first+19)
    local cells,hasCovers={},false
    local current=num("playlist-pos",-1)+1
    for j=first+1,last do
        local slot=j-1-first
        local x=round(start+(slot%cols)*(w+gap))
        local y=origin+floor((j-1)/cols)*pitch
        local begin=#events+1
        local item=s.playlist[j]
        local active=j==current
        local hitTop=max(y,y0)
        local hitBottom=min(H,y+pitch-10)
        local over=open and hitTop<hitBottom and region("entry"..j,x,hitTop,w,hitBottom-hitTop,function() playCard(j) end)
        local focus=s.gridKeyboard and s.gridFocus==j or (not s.gridKeyboard and over)
        if focus then box(x-3,y-3,w+6,h+6,11,white,.97) end
        box(x,y,w,h,8,"191919")
        local key=coverKey(item)
        local tile=thumbs.cache[key]
        cells[slot+1]=tile and tile.path or false
        if tile then
            tile.used,hasCovers=now,true
        else
            icon("play",x+w/2,y+h/2,32,white,.55)
            if key and not thumbs.failed[key] and not thumbs.coverRequest then thumbs.coverRequest=key end
        end
        local duration=active and s.duration or item.duration
        if tile and tile.stamp then
            local k=w/tile.w
            local cx,cy=x+w-(8+tile.badge/2)*k,y+h-(8+tile.badgeH/2)*k
            box(cx-tile.badge*k/2,cy-tile.badgeH*k/2,tile.badge*k,tile.badgeH*k,4*k,black,.82)
            label(cx,cy,tile.stamp,16*k,5,true)
        elseif not tile and duration and duration>0 then
            local stamp=timecode(duration)
            local tw=select(2,fit(stamp,13,nil,true))+12
            local sh=max(20,round(16*fk))
            box(x+w-tw-7,y+h-sh-6,tw,sh,4,black,.82)
            label(x+w-tw/2-7,y+h-sh/2-6,stamp,13,5,true)
        end
        local name=clean(item.title or select(2,utils.split_path(item.filename)))
        local size=compact and 13 or 16
        local first=fit(name,size,w-6,true)
        local ty=y+h+(compact and round(12*fk) or round(19*fk))
        if not compact and first~=name then
            local split=first:sub(1,-4):match("^.*%s()") or #first-2
            label(x,ty,name:sub(1,split-1),size,4,true,white,1,true)
            ty=ty+round(20*fk)
            first=fit(name:sub(split),size,w-6,true)
        end
        label(x,ty,first,size,4,true,white,1,true)
        local meta=fmt("%d of %d",j,count)
        local my=ty+round(21*fk)
        if active then
            box(x,my-3,6,6,3,red)
            label(x+12,my,"Now playing  ·  "..meta,13,4,true)
        else
            label(x,my,meta,13,4,false,white,.72)
        end
        -- A whole card has a 3-unit focus ring outside its thumbnail.
        -- Allow half a physical pixel for rounding at fractional scales.
        if y<y0-.5/scale then clipRow(begin,y0,H) end
    end
    if hasCovers then
        queueSheet(cells,first/cols,start,origin+first/cols*pitch,y0,H,
            {cols=cols,w=w,h=h,gap=gap,pitch=pitch,count=count,tileW=coverW,tileH=coverH})
    end
    if open and s.grid==1 then scrollBar(W-6,top,H-top-14,s,visible,rows) end
    opacity=1
end

-- mpv's sub-lines can start at the last seek or be empty on older builds.
-- Read the selected local LRC once per open. If mpv didn't load a subtitle,
-- also try a same-name lyrics file without changing the selected track.
local function transcriptLines()
    if s.lrc~=nil then return s.lrc or native("sub-lines",{}) end
    s.lrc=false
    local function fallback() return native("sub-lines",{}) end
    local track=native("current-tracks/sub")
    local sid=num("sid")
    if not track and sid then
        for _,t in ipairs(s.tracks) do
            if t.type=="sub" and t.id==sid then track=t break end
        end
    end
    local path=track and track["external-filename"]
    if not track and not sid then
        local media=get("path","")
        if media=="" or media:find("://",1,true) then return fallback() end
        local dir,file=utils.split_path(media)
        path=utils.join_path(dir,(file:gsub("%.[^.]+$",""))..".lrc")
    end
    if not path or not path:lower():match("%.lrc$") or path:find("://",1,true)
        or path:match("^[/\\][/\\]") then return fallback() end
    local info=utils.file_info(path)
    local limit=2*1024*1024
    if not info or not info.is_file or (info.size or 0)>limit then return fallback() end
    local file=io.open(path,"rb")
    if not file then return fallback() end
    local data=file:read(limit+1)
    file:close()
    if not data or #data>limit or data:find("%z") then return fallback() end

    local cues,offset={},0
    data=data:gsub("^\239\187\191","")
    for line in data:gmatch("[^\r\n]+") do
        local value=line:match("^%s*%[[Oo][Ff][Ff][Ss][Ee][Tt]:%s*([+-]?%d+)%s*%]")
        if value and #value<=10 then offset=tonumber(value)/1000 end
        local pos,first=1,#cues+1
        while true do
            local m,sec,frac,nextPos=line:match("^%s*%[(%d+):(%d%d?)([%.:,]?%d*)%]()",pos)
            if not m or #m>6 or tonumber(sec)>=60 or (frac~="" and not frac:match("^[.:,]%d+$")) then break end
            if #cues>=20000 then return fallback() end
            local start=tonumber(m)*60+tonumber(sec)+(tonumber("0."..frac:sub(2)) or 0)
            cues[#cues+1]={start=start,order=#cues+1}
            pos=nextPos
        end
        if first<=#cues then
            local text=clean(line:sub(pos):gsub("<%d+:%d%d[%.:,]?%d*>",""))
            for i=first,#cues do cues[i].text=text end
        end
    end
    table.sort(cues,function(a,b)
        return a.start<b.start or (a.start==b.start and a.order<b.order)
    end)
    -- mpv's text decoder ignores the LRC offset tag. Match the displayed
    -- lyrics for an active track, and honor the tag for standalone lyrics.
    if track then offset=0 end
    local lines,finish={},s.duration>0 and s.duration or nil
    for _,cue in ipairs(cues) do cue.start=cue.start-offset end
    for i=#cues,1,-1 do
        local cue=cues[i]
        if cues[i+1] and cue.start<cues[i+1].start then finish=cues[i+1].start end
        cue["end"]=finish
    end
    -- An empty timestamp clears the previous line but isn't a clickable row.
    for _,cue in ipairs(cues) do
        if cue.text~="" then lines[#lines+1]=cue end
    end
    if #lines==0 then return fallback() end
    s.lrc=lines
    return lines
end

local function drawPanel(dt)
    local fk=max(1,fontScale())
    local w=panelWidth()
    local x=W+12-(w+28)*s.dock
    local y=16
    local transcript=s.panel=="transcript"
    local chapters=s.panel=="chapters"
    local header=107
    local rh=panelPitch()
    local h=H-32
    region("dock",x,y,w,h)
    box(x,y,w,h,14,"222222",.99)
    label(x+17,y+28,"In this video",19,4,true)
    region("xdock",x+w-44,y,44,55,function() panel(nil) end,"Close","escape")
    icon("close",x+w-22,y+28,19)
    box(x,y+56,w,1,0,white,.15)
    do
        for i,t in ipairs({{"timeline","Timeline"},{"chapters","Chapters"},{"transcript","Transcript"}}) do
            local width=(w-40)/3
            local left=x+12+(i-1)*(width+8)
            local over=region("pane"..i,left,y+66,width,32,function() panel(t[1]) end,t[2],t[1])
            local selected=s.panel==t[1]
            box(left,y+66,width,32,8,white,selected and .95 or over and .2 or .11)
            local size=min(13,(width-10)/(5.6*fk))
            label(left+width/2,y+82,t[2],size,5,true,selected and black or white)
        end
    end
    if transcript and now>=(s.linesAt or 0) then
        s.lines=transcriptLines()
        s.linesAt=now+1
    end
    local list=transcript and s.lines or s.chapters
    local count=#list
    if s.panel=="timeline" then count=min(100,max(1,math.ceil(s.duration/30))) end
    local top=y+header
    local height=min(h-header-4,19*rh)
    local bottom=top+height
    local visible=height/rh
    local shift=scroll.update(dt,rh,count,visible,s)
    local current=currentChapter()
    local delay=transcript and num("sub-delay",0) or 0
    local function rowRegion(id,left,ty,width,th,fn,tip)
        local start=max(top,ty)
        local stop=min(bottom,ty+th)
        if stop>start then return region(id,left,start,width,stop-start,fn,tip) end
    end
    if count==0 then
        local factor=min(fk,w/245,(height-4)/88)/fk
        label(x+w/2,top+32*factor*fk,transcript and "No text captions loaded" or "No chapters available",14*factor,5,true)
        if transcript then
            label(x+w/2,top+58*factor*fk,"Select a text track in Subtitles/CC",13*factor,5,false,white,.78)
            label(x+w/2,top+76*factor*fk,"or drop an SRT or LRC file onto mpv.",13*factor,5,false,white,.78)
        end
    end
    -- Use integer item indices, but move the content by the animated
    -- distance. Draw the partial rows at both edges under the fixed tabs.
    local firstRow=max(0,floor(shift/rh))
    local cells,frame={},nil
    for j=firstRow+1,min(count,math.ceil((shift+height)/rh)) do
        local begin=#events+1
        local item=list[j]
        local cy=top+rh*(j-.5)-shift
        local text,time,active
        if transcript then
            time=(item.start or 0)+delay
            text=item.text
            active=time<=s.time and s.time<(item["end"] and item["end"]+delay or time+3)
        elseif chapters then
            time,text,active=item.time,title(item,j),current==j
        else
            local step=s.duration/count
            time=(j-1)*step
            local k,c=chapterAt(time)
            text=c and title(c,k) or "Timeline"
            active=time<=s.time and s.time<time+step
        end
        local over=rowRegion("entry"..j,x,cy-rh/2,w-10,rh,function()
            if chapters then seekChapter(j) else seek(time) end
        end)
        if active or over then box(x,cy-rh/2,w-11,rh,0,white,over and .15 or .1) end
        if chapters then
            box(x+16,cy-28,100,56,6,"141414")
            local tile=s.dock==1 and chapterPreview(time)
            frame=frame or tile
            cells[j-firstRow]=tile and tile.path or false
            if not tile then icon("play",x+66,cy,16,white,.5) end
            label(x+130,cy-round(13*fk),fit(text,13,w-145,true),13,4,true)
            local stamp=timecode(time)
            local pw=max(62,round(select(2,fit(stamp,12,nil,true))+16))
            local ph=max(22,round(18*fk))
            box(x+130,cy+3,pw,ph,3,"613B20",.98)
            label(x+130+pw/2,cy+3+ph/2,stamp,12,5,true,"FFB34C")
            if over or active or s.loop==j then
                rowRegion("share"..j,x+w-94,cy,38,32,function() share(time) end,"Copy chapter time")
                icon("share",x+w-75,cy+13,18)
                rowRegion("loop"..j,x+w-55,cy,38,32,function()
                    chapterLoop(j,time,list[j+1] and list[j+1].time or s.duration)
                end,"Loop chapter")
                icon("loop",x+w-36,cy+13,20,s.loop==j and red or white)
            end
        else
            local stamp=timecode(time)
            label(x+13,cy,stamp,12,4,true,"FFB34C")
            local tx=79+max(0,round(select(2,fit("0:00:00",12,nil,true))-56))
            local first=fit(text,13,w-tx-15,active)
            if transcript and first~=clean(text) then
                local split=first:sub(1,-4):match("^.*%s()") or #first-2
                label(x+tx,cy-round(8*fk),clean(text):sub(1,split-1),13,4,active)
                label(x+tx,cy+round(8*fk),fit(clean(text):sub(split),13,w-tx-15,active),13,4,active)
            else label(x+tx,cy,first,13,4,active) end
        end
        if cy-rh/2<top or cy+rh/2>bottom then clipRow(begin,top,bottom) end
    end
    if frame then
        queueSheet(cells,firstRow,x+16,top+firstRow*rh-shift+(rh-56)/2,top,bottom,
            {cols=1,w=100,h=56,gap=0,pitch=rh,count=count,tileW=frame.w,tileH=frame.h})
    end
    scrollBar(x+w-6,top,height,s,visible,count)
end


local function button(id,ico,x,y,size,tip,fn,actionId)
    local hover=region(id,x-size/2,y-size/2,size,size,fn or run(id),tip,actionId or id)
    local down=s.drag and s.drag.id==id
    if hover and not s.menu then dot(x,y,size*.45,white,down and .22 or .12) end
    local d=(down and .47 or hover and .59 or .55)*size
    if ico=="gear" then icon(ico,x,y,d,nil,nil,-45*s.spin)
    elseif ico=="auto" then switch(x,y,get("keep-open")~="always",true)
    else icon(ico,x,y,d) end
end
local pillOpacity=.3
local function drawControls()
    local y=H-28
    local fs=native("fullscreen")
    local wc=not fs and not native("border")
    local topRight=W-30
    if wc then
        button("quit","close",W-21,21,34,"Close")
        button("theater","screen",W-59,21,31,native("window-maximized") and "Restore" or "Maximize")
        button("minimize",nil,W-97,21,34,"Minimize",function() set("window-minimized",true) end)
        box(W-104,21,14,2,1,white)
        topRight=W-140
    end
    if W>465 or fs then button("stats","info",topRight,26,38,"Stats for nerds") end
    if not s.stats then
        local size=W<700 and 16 or 20
        label(24,32,fit(get("media-title",""),size,topRight-63,true),size,4,true,white,1,true)
    end

    local playing=not native("pause")
    local ended=native("eof-reached")
    dot(32,y,20,black,pillOpacity)
    button("play",ended and "replay" or playing and "pause" or "play",32,y,40,ended and "Replay" or playing and "Pause" or "Play")
    local x=84
    if #s.playlist>1 and W>=545 then
        box(60,y-20,104,40,20,black,pillOpacity)
        button("prev","prev",88,y,40,num("playlist-pos",0)==0 and "Restart video" or "Previous video")
        button("next","next",136,y,40,"Next video")
        x=196
    end
    s.volLeft=x-20
    local ext=72*s.vol
    local muted=native("mute")
    local level=muted and 0 or num("volume",0)
    local value=clamp(level/volumeLimit(),0,1)
    box(x-20,y-20,40+ext,40,20,black,pillOpacity)
    button("mute",volumeIcon(level),x,y,40,muted and "Unmute" or "Mute")
    s.slider=x+20
    if ext>2 then
        local length=ext*2/3
        box(s.slider,y-1,length,2,1,white,.4)
        box(s.slider,y-1,length*value,2,1,white)
        if s.previousMax then
            box(s.slider+length/2,y-1,length*(value-.5),2,1,red)
            box(s.slider+length/2-1,y-3,2,6,1,white)
        end
        dot(s.slider+length*value,y,6*s.vol,white)
        region("volume",s.slider,y-20,ext,40,nil,round(level).."%","volume")
    end
    local right={"full"}
    if not fs and W>=680 then right[#right+1]="theater" end
    right[#right+1]="settings"
    if W>420 then right[#right+1]="cc" end
    if W>565 then right[#right+1]="auto" end
    -- Keep 28 units at both ends, including when the 38-wide toggle is first.
    local first=W-40-48*(#right-1)
    local left=first-28
    box(left,y-20,W-left-12,40,20,black,pillOpacity)
    for i,id in ipairs(right) do
        local cx=W-40-(i-1)*48
        local ico=({full=fs and "exit" or "full",settings="gear"})[id] or id
        local tip=({full=fs and "Exit full screen" or "Full screen",settings="Settings",
            theater=native("window-maximized") and "Exit theater mode" or "Theater mode",
            cc="Subtitles/CC",auto="Autoplay is "..(get("keep-open")=="always" and "off" or "on")})[id]
        button(id,ico,cx,y,40,tip)
        if id=="settings" and num("height",0)>=720 then
            box(cx+6,y-12,14,9,2,red)
            label(cx+13,y-7.5,num("height",0)>=2160 and "4K" or "HD",7/fontScale(),5,true)
        end
        if id=="cc" and num("sid") and native("sub-visibility") then box(cx-10,y+12,20,2,1,red) end
    end
    x=x+28+ext
    local tc=s.duration>0 and ((s.remaining and "−"..timecode(s.duration-s.time) or timecode(s.time)).." / "..timecode(s.duration)) or timecode(s.time)
    local _,tw=fit(tc,14,nil,true)
    tw=tw+30
    if x+tw>left-8 then
        tc=timecode(s.time)
        tw=max(78,select(2,fit(tc,14,nil,true))+24)
    end
    if x+tw<=left-8 then
        box(x,y-20,tw,40,20,black,pillOpacity)
        label(x+tw/2,y,tc,14,5,true)
        region("time",x,y-20,tw,40,function() s.remaining=not s.remaining end,"Toggle remaining time")
        x=x+tw+8
    end
    local mid=W/2
    local i,c=currentChapter()
    if #s.chapters>0 and left-x>87 then
        local text,len=fit(c and title(c,i) or "Chapters",13,min(215,left-x-55),true)
        box(x,y-20,len+47,40,20,black,pillOpacity)
        label(x+16,y,text,13,4,true)
        icon("right",x+len+31,y,13)
        region("chapters",x,y-20,len+47,40,run("chapters"),"Chapters","chapters")
        x=x+len+55
    end
    if x<mid-20 and mid+20<left then
        dot(mid,y,20,black,.27)
        button("playlist","up",mid,y,38,"More videos")
    end
    if not s.menu and s.seek<.2 and H>=325 then
        local tools={{"loop","loop","Loop video"},{"shot","camera","Save screenshot"},{"transcript","text","Transcript"},
            {"share","share","Copy link or path"},{"chapters","list","In this video"},{"pip","pip",s.pip and "Exit miniplayer" or "Miniplayer"},{"context","more","More options"}}
        local cx=W-40
        local n=opts.showPictureInPictureButton and #tools or #tools-1
        box(W-12-(n*48+8),H-120,n*48+8,40,20,black,pillOpacity)
        for j=#tools,1,-1 do
            local t=tools[j]
            if t[1]~="pip" or opts.showPictureInPictureButton then
                button(t[1],t[2],cx,H-100,38,t[3])
                if t[1]=="loop" and get("loop-file")~="no" then box(cx-9,H-87,18,2,1,red) end
                cx=cx-48
            end
        end
    end
end
local function drawTooltip()
    if not hot or not hot.tip or s.drag or now-s.hoverAt<.22 then return end
    local key=opts.showShortcutTooltip and s.hints[hot.action]
    local panelTab=hot.id:match("^pane%d+$")
    if (s.menu or panelTab) and not key then return end
    local fk=max(1,fontScale())
    local _,kw=fit(key,12,nil,true)
    kw=key and kw+12 or 0
    local text,w=fit(hot.tip,13,W-kw-36,true)
    if opts.thumbnails and not s.menu and (hot.id=="prev" or hot.id=="next") then
        local j=num("playlist-pos",0)+(hot.id=="next" and 2 or 0)
        local item=s.playlist[j]
        if item and item.filename then
            local pw=min(W-24,round(306*max(1,fk/1.1)))
            local left=clamp(hot.x-42,12,W-pw-12)
            local top=H-151
            box(left,top,pw,72,10,black,.73)
            local cover=coverKey(item)
            if not cover or not preview(40,nil,left+8,top+8,100,56,cover) then icon("play",left+58,top+36,18,white,.6) end
            label(left+120,top+22,fit(text,13,pw-132-kw,true),13,4,true)
            if key then label(left+pw-12,top+22,key,12,6,false,white,.8) end
            local name=item.title or select(2,utils.split_path(item.filename))
            label(left+120,top+47,fit(name,13,pw-128),13,4)
            return
        end
    end
    local th=max(28,round(22*fk))
    local kh=max(18,round(16*fk))
    local width=w+kw+20
    local x=clamp(hot.x+hot.w/2-width/2,6,W-width-6)
    local y=hot.y<45 and hot.y+hot.h+20 or hot.y-21
    -- Keep tab shortcuts beside the panel, clear of its title and thumbnails.
    if panelTab and W-panelWidth()-width>=32 then
        x,y=W-panelWidth()-width-24,hot.y+hot.h/2
    end
    if hot.y>=H-49 then
        y=H-83-(th-28)/2
        if H>=325 and x+width>W-356 and not s.menu then y=H-141-(th-28)/2 end
    end
    if s.menu and key then y=clamp(y,th/2+6,H-th/2-6) end
    box(x,y-th/2,width,th,7,black,.62)
    label(x+8,y,text,13,4,true)
    if key then
        box(x+width-kw-6,y-kh/2,kw,kh,4,white,.34)
        box(x+width-kw-5,y-kh/2+1,kw-2,kh-2,3,"191919",.93)
        label(x+width-kw/2-6,y,key,12,5,true)
    end
end
local function scrubTime()
    if s.drag and s.drag.id=="seek" then return s.drag.t end
    return clamp((X-12)/(W-24),0,1)*s.duration
end
local function drawPreview(t)
    local fine=s.drag and s.drag.fine
    local w=min(240,W-40,(H-160)*1.6)
    local h=min(w/clamp(num("video-out-params/aspect",16/9),.55,3),H-166,185)
    local x=clamp(X,w/2+12,W-w/2-12)
    local y=H-113
    local i,c=chapterAt(t)
    local text=timecode(t)..(opts.showChapterTooltip and c and "   "..title(c,i) or "")
    local fk=max(1,fontScale())
    local str,len=fit(text,13,W-52,true)
    local cx=clamp(x,len/2+19,W-len/2-19)
    local ph=max(32,round(26*fk))
    box(cx-len/2-15,y-ph/2,len+30,ph,ph/2,black,.67)
    label(cx,y,str,13,5,true)
    local top=y-h-25-(ph-32)/2
    if h>35 and s.source and opts.thumbnails and not thumbs.failed[frameKey(t)] then
        local ready=preview(40,t,x-w/2,top,w,h)
        if ready then
            box(x-w/2-1.5,top-1.5,w+3,h+3,min(w,h)*.06+1.5,white)
        else
            box(x-w/2,top,w,h,8,black,.68)
            icon("more",x,y-h/2-25,22)
        end
    else top=y-ph/2 end
    local hint=fine and "Precise seeking   ·   10× finer" or "⌃  Pull up for precise seeking"
    local hintW=select(2,fit(hint,12,nil,true))
    local hintX=clamp(x,hintW/2+6,W-hintW/2-6)
    label(hintX,top-7-7*fk,hint,12,5,true,white,1,true)
end
local function drawTimeline(skipOnly)
    local y=H-59
    local width=W-24
    if s.duration<=0 then box(12,y-2,width,4,2,white,.24) return end
    local function pos(t) return 12+width*clamp(t/s.duration,0,1) end
    local over=not skipOnly and region("seek",6,y-13,W-12,24)
    local dragging=s.drag and s.drag.id=="seek"
    local previewing=(over or dragging) and not s.menu and not s.panel and (not s.drag or dragging)
    local t=scrubTime()
    local played=pos(dragging and t or (s.pendingSkip and s.skip.target) or s.time)
    local hover=previewing and pos(t) or 0
    local function segment(a,b)
        local h=4+s.seek*((hover>=a and hover<=b+4) and 6 or 2)
        local function bar(l,r,c,alpha)
            l,r=max(a,l),min(b,r)
            if l<r then box(l,y-h/2,r-l,h,min(2,h/2),c,alpha) end
        end
        bar(a,b,"272727",.65)
        for _,range in ipairs(s.ranges or {}) do bar(pos(range.start),pos(range["end"]),white,.31) end
        bar(a,hover,white,.37)
        bar(a,played,red,1)
    end
    local prev=12
    for _,c in ipairs(s.chapters) do
        local x=pos(c.time)
        if x-prev>8 and x<W-17 then segment(prev,x-2) prev=x+2 end
    end
    segment(prev,W-12)
    local age=s.skip and now-s.skip.at or 1
    if age<.8 then
        local save=opacity
        opacity=opacity*min(1,(.8-age)*5)
        local value=fmt("%+g",s.skip.amount)
        local w=max(36,16+select(2,fit(value,13,nil,true)))
        local cx=clamp(played,6+w/2,W-6-w/2)
        local r=16+3*math.sin(min(1,age*5)*math.pi)
        box(cx-w/2,y-r,w,2*r,r,red)
        label(cx,y,value,13,5,true)
        opacity=save
    else dot(played,y,6+s.seek*4,red) end
    if previewing then drawPreview(t) end
end
local function drawFlash()
    local f=s.flash
    if not f then return end
    local age=now-f.at
    if age>.8 then s.flash=nil return end
    opacity=min(1,(.8-age)*3)
    if f.text=="" then
        local r=33+min(1,age*2)*13
        dot(W/2,H/2,r,black,.57)
        icon(f.icon,W/2,H/2,r)
    else
        local fk=max(1,fontScale())
        local str,w=fit(f.text,15,W-85,true)
        w=w+(f.icon and 65 or 34)
        local bh=max(39,round(30*fk))
        local cy=bh==39 and 73 or 54+bh/2
        box((W-w)/2,54,w,bh,bh/2,black,.73)
        if f.icon then icon(f.icon,(W-w)/2+23,cy,21) end
        label(W/2+(f.icon and 13 or 0),cy,str,15,5,true)
    end
    opacity=1
end


-- mpv otherwise cancels the left button as soon as a slider drag crosses
-- the window drag threshold. Start native dragging only on empty video.
local builtinDrag=native("input-builtin-dragging")
if builtinDrag then set("input-builtin-dragging",false) end
-- Pointer capture is kept until release, even when leaving a slider.
local function pointer()
    X,Y=s.mx/scale,s.my/scale
    for j=#hits,1,-1 do
        local r=hits[j]
        if inside(r.x,r.y,r.w,r.h) then return r end
    end
end
local function dragMove(r)
    if r.id=="volume" then
        volume(volumeLimit()*(X-s.slider)/48)
    elseif r.id=="rowSlider" and r.prop==s.menu then
        delayEdit.cancel()
        s.focus=nil
        local f=clamp((X-r.x-10)/(r.w-20),0,1)
        if r.range then
            local steps=round(r.range*1000/delayStep)
            local v=abs(X-r.x-r.w/2)<.75 and 0 or round((2*f-1)*steps)*delayStep/1000
            if num(r.prop)~=v then set(r.prop,v) end
        else speed(sliderSpeed(f)) end
    elseif r.id=="seek" then
        local fine=Y<H-108
        if fine~=r.fine then r.fine,r.anchor,r.anchorTime=fine,X,r.t end
        if fine then
            r.t=clamp(r.anchorTime+(X-r.anchor)*s.duration/(10*(W-24)),0,s.duration)
        else r.t=clamp((X-12)/(W-24),0,1)*s.duration end
    elseif r.scroll then
        local b=r.scroll
        -- Keep the grab point under the pointer, including on track lists.
        if not b.grab then b.grab=Y>=b.top and Y<=b.top+b.h and Y-b.top or b.h/2 end
        local pos=clamp((Y-b.y-b.grab)/max(1,b.range),0,1)*b.count
        scroll.snap(b.list,pos)
        if b.list==s.menuList then s.focus=nil end
        if b.list==s and s.panel=="playlist" then s.gridFocus=round(pos)*s.gridCols+1 end
    elseif r.id=="video" and not r.fast and (abs(X-r.x)>5 or abs(Y-r.y)>5) then
        s.drag=nil
        if builtinDrag and not native("fullscreen") and native("window-dragging") then cmd("begin-vo-dragging") end
    end
end
local function move()
    s.mx,s.my=mp.get_mouse_pos()
    s.mouseMoved=true
    s.gridKeyboard=false
    wake()
    if not W then return end
    pointer()
    if s.drag then dragMove(s.drag) end
end
local function leave()
    s.mx,s.my=-100,-100
    if not native("pause") then s.last=0 end
end
local function cancelClick()
    if s.click then s.click:kill() s.click=nil end
end
local function release(cancel)
    local r=s.drag
    s.drag=nil
    if not r then return end
    if r.fast then set("speed",r.fast) s.flash=nil return end
    if r.id=="seek" then
        if not cancel then seek(r.t) end
        set("pause",r.paused)
    elseif cancel then return
    elseif r.id=="video" then
        cancelClick()
        s.click=mp.add_timeout(max(.2,num("input-doubleclick-time",300)/1000+.025),function() s.click=nil togglePlay() end)
    elseif r.fn and inside(r.x,r.y,r.w,r.h) then r.fn() end
end
local function left(e)
    if not W or not s.loaded then return end
    local r=pointer()
    wake()
    if e.event=="up" then release(e.canceled) return end
    if e.event~="down" and e.event~="press" then return end
    if s.menu and (not r or not (r.id:match("^row") or r.id=="menu" or r.id=="back" or r.id=="scroll")) then
        menu(nil)
        return
    end
    if not r and s.panel then panel(nil) return end
    if not r then r={id="video",x=X,y=Y,start=clock()} end
    if r.id=="seek" then
        r.paused=native("pause")
        r.fine=false
        set("pause",true)
    end
    s.drag=r
    dragMove(r)
    if e.event=="press" then release() end
end
local function doubleClick()
    if not W then return end
    cancelClick()
    local r=pointer()
    if s.drag then release(true) end
    if not r and not s.menu and not s.panel then run("full")() end
end
-- A touchpad contact group owns the entire opening swipe, including
-- inertia. The next two-finger contact releases the first new delta.
-- Without contact events, only a quiet interval separates wheel bursts.
local wheelQuiet=.16
function scroll.openingWheel(g,dir,amount)
    if not g.last then return amount end
    local t=clock()
    local gap=t-g.last
    local pad=scroll.pad
    local contact=pad and pad.last and t-pad.last<wheelQuiet and pad.id
    if not g.contact and gap<wheelQuiet then g.contact=contact end
    local nextSwipe=contact and g.contact and contact~=g.contact
    local stillDown=contact and contact==g.contact and pad.active
    if nextSwipe or (not stillDown and gap>=wheelQuiet and (dir<0 or s.grid==1)) then
        g.last=nil
        return amount
    end
    if s.grid<1 and dir<0 then
        g.strength=g.strength*math.exp(-gap/.09)+amount
        g.duration=clamp(.42/math.sqrt(g.strength),.16,g.duration)
    end
    g.last=t
end
local function wheel(dir,amount)
    amount=amount or 1
    if not W or amount<=0 or (s.grid>0 and not s.panel) then return end
    local r=pointer()
    wake()
    local list
    if s.menu=="speed" or (s.delayY and Y>=s.delayY and r and (r.id=="menu" or r.id:match("^row"))) then stepSlider(dir)
    elseif s.menu then
        if s.tracksFolded or (s.delayFolded and r and r.id:match("^rowDelay")) then return end
        s.focus=nil
        list=s.menuList
    elseif s.stats and inside(10,10,s.statsWidth or 560,s.statsList.height or H-35) then
        list=s.statsList
    elseif s.panel and (s.panel=="playlist" or X>W-panelWidth()-28) then
        list=s
    elseif r and r.id=="seek" then skip(dir*opts.skipBy)
    elseif r and (r.id=="volume" or r.id=="mute") then adjustVolume(dir)
    elseif dir<0 and not s.stats and not s.panel and listWheelStep(compactRow,1)>0 then
        panel("playlist")
        s.gridOpen={last=clock(),strength=0,duration=.56}
        list=s
    end
    if list==s and s.gridOpen then
        if scroll.pad then scroll.pad.poll() end
        amount=scroll.openingWheel(s.gridOpen,dir,amount)
        if not amount then return end
    end
    if not list or not list.pitch then return end
    local step=listWheelStep(list.pitch,list.scrollPage,list~=s and list.pitch or nil)
    if step<=0 then return end
    if list==s and s.panel=="playlist" then
        -- A separate upward gesture at the top closes More videos.
        if dir>0 and round(max(s.offset,s.scrollPos)*s.pitch*scale)<=0 then
            panel(nil)
            return
        end
        s.gridKeyboard=false
    end
    scroll.by(list,-dir*step*amount)
    if list==s and s.panel=="playlist" then s.gridFocus=round(s.offset)*s.gridCols+1 end
end
local function rightClick()
    if not W then return end
    pointer()
    if s.menu then menu(nil) else menu("context",X,Y) end
end
mp.add_forced_key_binding("MOUSE_MOVE","move",move)
mp.add_forced_key_binding("MOUSE_LEAVE","leave",leave)
mp.add_forced_key_binding("MBTN_LEFT","left",left,{complex=true})
mp.add_forced_key_binding("MBTN_LEFT_DBL","double",doubleClick)
mp.add_forced_key_binding("MBTN_RIGHT","context-menu",rightClick)
local function wheelHandler(dir)
    return function(e)
        if e.event=="press" or e.event=="down" then wheel(dir,e.scale) end
    end
end
mp.add_forced_key_binding("WHEEL_UP","wheel-up",wheelHandler(1),{complex=true,scalable=true})
mp.add_forced_key_binding("WHEEL_DOWN","wheel-down",wheelHandler(-1),{complex=true,scalable=true})

local function animate(n,on,dt,duration)
    return clamp(n+(on and dt or -dt)/duration,0,1)
end
local function setMargin(v)
    if v~=s.margin then
        if not s.margin then s.baseMargin=num("video-margin-ratio-right",0) end
        set("video-margin-ratio-right",max(v,s.baseMargin))
        s.margin=v
    end
end
-- Use the offset rather than sub-pos so saved positions and styled ASS
-- subtitles retain the user's original alignment.
local function liftCaptions(visible)
    local offset=visible and num("sid") and native("sub-visibility") and round(720*84/H) or 0
    if offset==(s.lift or 0) then return end
    local base=num("sub-margin-y-offset",0)-(s.lift or 0)
    if set("sub-margin-y-offset",base+offset) then s.lift=offset end
end
local function render()
    now=clock()
    if scroll.pad then scroll.pad.poll() end
    if s.sleep and now>=s.sleep then
        s.sleep,s.minutes=nil,nil
        set("pause",true)
        flash("Sleep timer ended","moon")
    end
    local w,h=mp.get_osd_size()
    if not w or w<1 or h<1 or not s.loaded then return end
    local dt=min(.1,now-s.frame)
    s.frame=now
    scale=min(w/355,h/213,clamp(min(w/1280,h/720),.84,3.5)*clamp(opts.scale,.5,2))
    W,H=round(w/scale),round(h/scale)
    if H~=s.osdHeight then
        s.osdHeight=H
        -- Native text uses a 720-high canvas, even in the miniplayer.
        local center=54+max(39,round(30*fontScale()))/2
        set("file-local-options/osd-margin-y",max(0,round(center*720/H-8.5*fontScale())))
    end
    X,Y=s.mx/scale,s.my/scale
    s.duration=num("duration",0)
    s.time=num("time-pos",0)
    local drag=s.drag and s.drag.id
    if drag=="video" and not s.fast and not s.drag.fast and not native("pause") and now-s.drag.start>.5 then
        s.drag.fast=num("speed",1)
        set("speed",2)
    end
    if s.fast or (s.drag and s.drag.fast) then flash("2×","next") end
    local lower=Y>H-127 and X>=0 and X<=W
    pollWorker()
    -- Give playback priority over speculative preview decoding during seeks.
    if opts.thumbnails and s.source and not s.panel and not s.menu and not native("seeking") and
        ((opts.preloadThumbnails and ((not thumbs.warmed and s.duration>0) or s.mouseMoved))
        or (lower and not s.wasLower)) then
        startWorker()
        thumbs.warmed=true
    end
    s.mouseMoved=false
    s.wasLower=lower
    local paused=native("pause")
    local visible=not s.panel and (s.menu or drag or now-s.last<(paused and opts.pauseHideDelay or opts.hideDelay)
        or (not paused and (lower or (Y>=0 and Y<54))))
    -- A finished cover sets refresh to zero even while the UI is idle.
    local restingGrid=s.panel=="playlist" and s.grid==1 and s.scrollPos==s.offset
    local idle=restingGrid or (not s.panel and ((not visible and s.fade==0) or (s.fade==1 and visible and paused)))
    if idle and not drag and not s.menu and not s.stats and not s.flash
        and not s.skip and not s.margin and not (thumbs.worker and thumbs.worker.key) and now-s.last>.55
        and now<(s.refresh or 0) and W==overlay.res_x and H==overlay.res_y then return end
    events,hits,hot,thumbs.wanted={},{},nil,{}
    thumbs.coverRequest,thumbs.chapterRequest=nil,nil
    s.refresh=now+.12
    s.fade=animate(s.fade,visible,dt,.18)
    liftCaptions(s.fade>.4 and not s.panel)
    local side=s.panel and s.panel~="playlist"
    local duration=s.gridOpen and s.gridOpen.duration or (s.panel and .32 or .23)
    s.grid=side and 0 or animate(s.grid,s.panel=="playlist",dt,duration)
    if s.grid==1 and s.gridOpen and not s.gridOpen.last then
        s.gridOpen=nil
    end
    s.dock=animate(s.dock,side,dt,.2)
    -- Reconfiguring the video scaler every animation frame can block the
    -- VO on high-quality profiles. Slide the panel over one stable resize.
    if side then setMargin(min(.66,(panelWidth()+28)/W))
    elseif s.margin then setMargin(0) s.margin=nil end
    s.spin=animate(s.spin,s.menu=="settings",dt,.2)
    s.seek=animate(s.seek,(inside(6,H-72,W-12,24) and not s.menu) or drag=="seek",dt,.12)
    s.vol=animate(s.vol,drag=="volume" or (not s.menu and inside(s.volLeft or 64,H-52,43+72*s.vol,48)),dt,.15)
    if not s.edit and (s.fade>0 or s.stats or s.panel) and now>=(s.readKeys or 0) then readBindings() end
    if s.skip and not s.pendingSkip and now-s.skip.at>=.8 then s.skip=nil end
    local skipping=s.skip~=nil
    if s.fade>0 and not s.panel and s.grid==0 then
        opacity=s.fade
        for i=0,15 do
            box(0,H-(i+1)*9,W,9,0,black,.10*(1-i/16)^2)
            box(0,i*6,W,6,0,black,.08*(1-i/16)^2)
        end
        drawControls()
        if now>=(s.readCache or 0) then
            s.ranges=native("demuxer-cache-state/seekable-ranges",{})
            s.readCache=now+.35
        end
        if skipping then opacity=1 end
        drawTimeline(false)
    elseif skipping and not s.panel then opacity=1 drawTimeline(true) end
    opacity=1
    if s.grid>0 then drawGrid(dt) elseif side then drawPanel(dt) end
    if s.stats then drawStats(dt) end
    if s.menu then drawMenu(dt) end
    local id=hot and hot.id
    if id~=s.hover then s.hover,s.hoverAt=id,now end
    drawTooltip()
    drawFlash()
    local data=table.concat(events,"\n")
    -- Submit the bitmap and labels back to back. Starting a decoder between
    -- them can leave the titles one frame behind the moving covers.
    syncThumbs()
    if overlay.data~=data or overlay.res_x~=W or overlay.res_y~=H then
        overlay.res_x,overlay.res_y,overlay.data=W,H,data
        overlay:update()
    end
    if thumbs.coverRequest and not thumbs.job then decode(thumbs.coverRequest) end
    preloadCovers()
end

local function cleanup(keepCovers)
    delayEdit.cancel()
    cancelSkip()
    space({event="up",canceled=true})
    cancelClick()
    release(true)
    flushThumbs(keepCovers)
    liftCaptions(false)
    if s.margin then setMargin(0) s.margin=nil end
    s.loaded,s.menu,s.panel,s.loop,s.skip,s.flash,s.lines,s.source=nil,nil,nil,nil,nil,nil,nil,nil
    s.lrc,s.osdHeight=nil,nil
    s.ranges,s.readCache={},0
    s.wasLower=nil
    s.grid,s.dock,s.gridOpen=0,0,nil
    s.ccOptions,s.ccPending=nil,nil -- mpv resets file-local options at end-file.
    overlay:remove()
    overlay.data=""
    hits={}
end
mp.register_event("file-loaded",function()
    s.loaded=true
    -- Native lists, user-defined commands and third-party show-text messages
    -- cannot be captured by Lua. Give them a centered translucent fallback.
    for key,value in pairs({
        ["osd-align-x"]="center",["osd-align-y"]="top",
        ["osd-font"]=opts.font,["osd-font-size"]=round(17*fontScale()),["osd-bold"]=true,
        ["osd-border-style"]="opaque-box",["osd-outline-color"]="#BA000000",
        ["osd-outline-size"]=round(10*fontScale()),["osd-bar"]=false,
    }) do set("file-local-options/"..key,value) end
    local sid=num("sid")
    if sid and get("file-local-options/sid")=="auto" then
        local preferred=dialogueTrack(native("track-list",{}),sid)
        if preferred~=sid then set("file-local-options/sid",preferred) end
    end
    captionCodecChanged()
    s.history,s.nextSample={},0
    s.duration,s.time=num("duration",0),num("time-pos",0)
    local path=get("path","")
    if num("vid") and not native("current-tracks/video/image") then
        if not path:find("://",1,true) and utils.file_info(path) then
            s.source=mp.command_native({"normalize-path",path})
        elseif opts.networkPreviews and path:match("^https?://") then s.source=path end
    end
    wake()
end)
mp.register_event("end-file",function() cleanup(true) end)
mp.observe_property("idle-active","bool",function(_,idle) if idle then flushThumbs() end end)
mp.register_event("shutdown",function()
    scroll.focus(nil,false)
    if s.previousMax then set("volume-max",s.previousMax) end
    if builtinDrag then set("input-builtin-dragging",true) end
    cleanup()
end)
mp.observe_property("pause","bool",wake)
mp.observe_property("current-tracks/sub/codec","string",captionCodecChanged)
mp.observe_property("sid","string",function()
    s.linesAt,s.lrc=0,nil
    if s.panel=="transcript" then scroll.snap(s,0) end
end)
mp.observe_property("current-tracks/sub/external-filename","string",function() s.linesAt,s.lrc=0,nil end)
mp.observe_property("chapter-list","native",function(_,v) s.chapters=v or {} end)
mp.observe_property("playlist","native",function(_,v)
    s.playlist=v or {}
    thumbs.queue=nil
    s.refresh=0
end)
mp.observe_property("track-list","native",function(_,v) s.tracks=v or {} end)
mp.register_script_message("osc-chapterlist",run("chapters"))
mp.register_script_message("osc-playlist",run("playlist"))
mp.register_script_message("osc-tracklist",run("settings"))
mp.register_script_message("osc-message",function(text) flash(text) end)
mp.register_script_message("osc-show",wake)
mp.register_script_message("osc-hide",function() s.last=0 end)
mp.add_periodic_timer(1/60,render)
