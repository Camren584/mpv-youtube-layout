-- Use a clip without embedded subtitles and --slang=eng, as in README.md.
-- Add real SRT tracks in memory before mpv makes its initial selection.
local cases={
    {"auto","Signs/Songs","English Subtitles",2},
    {"auto","Forced","English Commentary",1},
    {"auto","English Full Dialogue","English Subtitles",1},
    {"1","Signs/Songs","English Subtitles",1},
    {"no","Signs/Songs","English Subtitles","no"},
}
local i,failures=0,0
local function sub(title)
    local srt="1\n00:00:00,000 --> 00:00:03,000\n"..title.."\n\n"
    mp.commandv("sub-add","memory://"..srt,"auto",title,"eng")
end
mp.add_hook("on_preloaded",50,function()
    i=i+1
    local c=cases[i]
    mp.set_property("file-local-options/sid",c[1])
    sub(c[2])
    sub(c[3])
end)
mp.register_event("file-loaded",function()
    mp.add_timeout(.25,function()
        local actual=mp.get_property("sid")
        local expected=tostring(cases[i][4])
        if actual==expected then
            print("PASS",i,"sid",actual)
        else
            failures=failures+1
            mp.msg.error("FAIL",i,"expected",expected,"got",actual)
        end
        if cases[i+1] then mp.commandv("loadfile",mp.get_property("path"),"replace")
        else mp.commandv("quit",failures) end
    end)
end)
mp.add_timeout(15,function() mp.commandv("quit",99) end)
