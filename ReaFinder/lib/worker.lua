-- @author Place2b
-- Runs only in a dedicated REAPER instance using ReaFinder-worker.ini.
local W={}
local here=debug.getinfo(1,'S').source:sub(2):match('^(.*[/\\])')
local P=dofile(here..'preview.lua')
local Wave=dofile(here..'wave.lua')
local C=dofile(here..'core.lua')
local json=dofile(here..'json.lua')
local Platform=dofile(here..'platform.lua')
local Fix=dofile(here..'template_fix.lua')
-- Writes 'NN Name.RTrackTemplate' for every track that is not excluded. A folder track takes
-- its children along. Folder depth is closed at the end, sends from tracks outside the new
-- template are dropped, relative media paths become absolute. Files are written under a
-- 'stem_<job id>_tpl_NN' scratch name and published together with the stems.
-- Returns {index -> final path}, {index -> scratch path}.
local function split_templates(r,job,excluded)
  local count=r.CountTracks(0)
  local depth,chunk={},{}
  for n=0,count-1 do
    local tr=r.GetTrack(0,n)
    depth[n]=math.floor(r.GetMediaTrackInfo_Value(tr,'I_FOLDERDEPTH'))
    local _,text=r.GetTrackStateChunk(tr,'',false)
    chunk[n]=text or ''
  end
  local base=job.template_dir or Platform.parent(job.path) or ''
  local function absolute(media)
    if media:match('^/') or media:match('^%a:[/\\]') or media:match('^\\\\') then return media end
    local candidate=Platform.join(base,media)
    return P.exists(candidate) and candidate or media
  end
  local written,staged={},{}
  for n=0,count-1 do
    if not excluded[n] then
      local last=n
      if depth[n]==1 then
        local level=1
        while level>0 and last<count-1 do last=last+1;level=level+depth[last] end
      end
      local parts,level={},0
      for k=n,last do
        local d=depth[k]
        if k==last then d=-level elseif d<0 then d=math.max(d,-level) end
        level=level+d
        local isbus=d==1 and 'ISBUS 1 1' or d<0 and ('ISBUS 2 '..d) or 'ISBUS 0 0'
        local text=chunk[k]:gsub('(\n%s*)ISBUS [%-%d]+ [%-%d]+','%1'..isbus,1)
        text=text:gsub('\n(%s*)AUXRECV (%d+)([^\n]*)',function(space,src,rest)
          local s=tonumber(src)
          if s and s>=n and s<=last then return '\n'..space..'AUXRECV '..(s-n)..rest end
          return ''
        end)
        text=Fix.restore(text,job.fixes)
        text=text:gsub('FILE "([^"\r\n]+)"',function(media) return 'FILE "'..absolute(media)..'"' end)
        parts[#parts+1]=text
      end
      local _,name=r.GetTrackName(r.GetTrack(0,n))
      local file=Platform.join(job.output,('%02d %s.RTrackTemplate'):format(n+1,Platform.safe_name(name)))
      local scratch=Platform.join(job.output,('stem_%s_tpl_%02d.RTrackTemplate'):format(job.id,n+1))
      local f=assert(io.open(scratch,'wb'))
      assert(f:write(table.concat(parts,'\n')));assert(f:close())
      written[n+1]=file;staged[n+1]=scratch
    end
  end
  return written,staged
end
-- All files of one job in the output folder carry 'stem_<id>' until they are published.
-- Stems whose peak stays below this (-60 dBFS) are not kept (1.12.7).
local SILENT_PEAK=.001
local function job_files(r,folder,id)
  local out,n={},0
  r.EnumerateFiles(folder,-1)
  while true do
    local file=r.EnumerateFiles(folder,n);if not file then break end
    if file:find('stem_'..id,1,true) then out[#out+1]=Platform.join(folder,file) end
    n=n+1
  end
  return out
end
-- Publishes {scratch, final} pairs as one set. A final file that exists is first renamed to
-- 'rfbak_<id>_N'; if any step fails, everything done so far is undone in reverse order.
-- Backups are removed only after the whole set is in place.
local function publish(folder,id,moves)
  local undo,backups={},{}
  local function rollback()
    local clean=true
    for n=#undo,1,-1 do if not os.rename(undo[n][2],undo[n][1]) then clean=false end end
    return clean
  end
  for n,move in ipairs(moves) do
    local scratch,final=move[1],move[2]
    if P.exists(final) then
      local backup=Platform.join(folder,('rfbak_%s_%d'):format(id,n))
      local ok,why=os.rename(final,backup)
      if not ok then
        local clean=rollback()
        error('Publish failed: '..tostring(why)..(clean and '' or '; rollback incomplete: inspect stem folder'),0)
      end
      undo[#undo+1]={final,backup};backups[#backups+1]=backup
    end
    local ok,why=os.rename(scratch,final)
    if not ok then
      local clean=rollback()
      error('Publish failed: '..tostring(why)..(clean and '' or '; rollback incomplete: inspect stem folder'),0)
    end
    undo[#undo+1]={scratch,final}
  end
  for _,backup in ipairs(backups) do os.remove(backup) end
end
-- Files of the previous set that the new one no longer has: only paths from the previous
-- stems.json, only inside this folder. Moved to old/ or deleted (Settings: Delete old stems).
local function retire_previous(r,folder,previous,keep,delete)
  local root=Platform.normalize(folder)
  local old=Platform.join(root,'old')
  for _,stem in ipairs(type(previous)=='table' and type(previous.stems)=='table' and previous.stems or {}) do
    local path=type(stem.path)=='string' and Platform.normalize(stem.path) or ''
    -- A stem whose audio is part of the new set keeps its files (caches are rewritten).
    if path~='' and not keep[path] then
      local files={path,path..'.wave.json',path..'.wave.json.bak'}
      if type(stem.template)=='string' then files[#files+1]=Platform.normalize(stem.template) end
      for _,file in ipairs(files) do
        if Platform.parent(file)==root and not keep[file] and P.exists(file) then
          if delete then os.remove(file)
          else
            r.RecursiveCreateDirectory(old,0)
            local target=Platform.join(old,file:match('[^/]+$'))
            if not P.exists(target) then os.rename(file,target) end
          end
        end
      end
    end
  end
end
-- done: called when the job is over (persistent worker); without it the instance quits.
-- opts.in_tab: render in a new project tab of the main REAPER (no second instance). The tab
-- is closed after the job and the project that was active before is selected again.
function W.run(path,done,opts)
  local r=reaper
  opts=opts or {}
  local job=assert(P.read(path),'Unreadable preview job')
  if not opts.in_tab then
    assert(r.get_ini_file():gsub('\\','/'):match('/ReaFinder%-worker%.ini$'),
      'Preview worker cannot run in the main REAPER instance')
  end
  local own,previous,empty_path
  local function result(value)
    local f=assert(io.open(job.folder..'/result.json.tmp','wb'));f:write(json.encode(value));f:close()
    assert(os.rename(job.folder..'/result.json.tmp',job.folder..'/result.json'))
  end
  local function cancelled() return P.exists(job.folder..'/cancel') end
  -- Stage of the job for the status bar of ReaFinder: <job>/progress.json.
  local function progress(stage,done,total,name)
    C.save(job.folder..'/progress.json',{stage=stage,done=done,total=total,name=name})
  end
  local offline_fx={}
  -- Waveform of a rendered file. The native peak analysis runs on the root stack in step()
  -- (yield {analyze=path}); a pure-Lua fallback yields between blocks. REAPER keeps drawing
  -- between files and blocks instead of freezing until every stem is analysed.
  local function analyse(path,what)
    assert(not cancelled(),'Cancelled')
    local state=coroutine.yield({analyze=path})
    assert(type(state)=='table' and state.co,'Cannot analyze '..what..': '..tostring(type(state)=='table' and state.error))
    while coroutine.status(state.co)~='dead' do
      assert(not cancelled(),'Cancelled')
      local analysed,why=coroutine.resume(state.co)
      assert(analysed,'Cannot analyze '..what..': '..tostring(why))
      if coroutine.status(state.co)~='dead' then coroutine.yield(0) end
    end
    return state.output
  end
  -- Save only the job's own project to its scratch file. Before the render project exists
  -- (early cancel or changed template) nothing is saved: project 0 is the user's project.
  local function save_own()
    if own and r.ValidatePtr(own,'ReaProject*') and (not opts.in_tab or (own~=previous and r.EnumProjects(-1)==own)) then
      r.Main_SaveProjectEx(own,job.folder..'/worker-final.rpp',8)
    end
  end
  local function tab_log(text)
    local f=io.open(job.folder..'/tab.log','ab');if f then f:write(os.date('%H:%M:%S ')..text..'\n');f:close() end
  end
  -- Tab mode: unload the render project (an empty one is clean, so no save question), close its
  -- tab, go back to the user's project. The close runs only when the active tab is ours, it is
  -- not the tab that was active before, and it has no unsaved changes; otherwise the tab stays
  -- open. The user's tabs are never closed. Runs once: right after a stem render (1.12.13,
  -- peaks are analysed from the files with the tab already closed) or in finish().
  local tab_handled=false
  local function close_render_tab()
    if tab_handled then return end
    tab_handled=true
    save_own()
    local closed=false
    if own and own~=previous and r.ValidatePtr(own,'ReaProject*') then
      r.SelectProjectInstance(own)
      -- The empty project replaces only our own tab: checked before, never after.
      if empty_path and r.EnumProjects(-1)==own then r.Main_openProject('noprompt:'..empty_path) end
      local active=r.EnumProjects(-1)
      local dirty=r.IsProjectDirty and r.IsProjectDirty(own) or 0
      local close_name=r.kbd_getTextFromCmd and r.kbd_getTextFromCmd(40860,0) or ''
      local is_close=close_name:lower():find('close',1,true) and close_name:lower():find('tab',1,true)
        and not close_name:lower():find('all',1,true)
      tab_log(('close check: active_is_own=%s dirty=%s action=%q'):format(tostring(active==own),tostring(dirty),close_name))
      if active==own and dirty==0 and is_close then
        r.Main_OnCommand(40860,0) -- Close current project tab
        closed=not r.ValidatePtr(own,'ReaProject*')
      end
    end
    tab_log('tab closed: '..tostring(closed))
    if previous and r.ValidatePtr(previous,'ReaProject*') then r.SelectProjectInstance(previous) end
  end
  -- The job body runs in a coroutine: it yields once after start, so REAPER finishes its own
  -- startup first. No render delay and no waiting before the render.
  local function body()
    assert(not cancelled(),'Cancelled')
    assert(P.signature(job)==job.signature,'Template changed while queued. Prepare it again.')
    local previous_manifest
    if job.stems then
      -- The folder may hold the stems of another template (same name in the first 60 characters).
      previous_manifest=P.read(Platform.join(job.output,'stems.json'))
      if previous_manifest and previous_manifest.key and previous_manifest.key~=job.key then
        error('Stem folder belongs to another template. Prepare stems again.',0)
      end
      -- Scratch files of an earlier, interrupted run of this job.
      for _,file in ipairs(job_files(r,job.output,job.id)) do os.remove(file) end
    end
    -- One defer cycle: REAPER finishes its own startup, so no late startup project replaces ours.
    coroutine.yield(0)
    local empty=job.folder..'/empty.rpp'
    local f=assert(io.open(empty,'w'));f:write('<REAPER_PROJECT 0.1 7.0 1\n>\n');f:close()
    empty_path=empty
    if opts.in_tab then
      previous=r.EnumProjects(-1)
      -- 41929 is checked by its name first; otherwise the plain New project tab (40859).
      local name=r.kbd_getTextFromCmd and r.kbd_getTextFromCmd(41929,0) or ''
      local plain=name:lower():find('new project tab',1,true) and name:lower():find('ignore default template',1,true)
      r.Main_OnCommand(plain and 41929 or 40859,0)
      assert(r.EnumProjects(-1)~=previous,'Cannot open a project tab for the render')
    end
    -- noprompt: the previous job's project is changed; no 'Save changes?' question.
    -- In the main REAPER only into the new tab, never into the user's project.
    assert(not opts.in_tab or r.EnumProjects(-1)~=previous,'Render tab is not active')
    r.Main_openProject('noprompt:'..empty)
    own=r.EnumProjects(-1)
    -- Worker instance only: other tabs (e.g. a startup project) are closed, the render must
    -- see only this project. In the main REAPER the user's tabs are never touched.
    for _=1,(opts.in_tab and 0 or 16) do
      if not r.EnumProjects(1) then break end
      local i=0
      while true do
        local other=r.EnumProjects(i);if not other then break end
        if other~=own then r.SelectProjectInstance(other);r.Main_OnCommand(40860,0);break end -- Close current project tab
        i=i+1
      end
      r.SelectProjectInstance(own)
      if r.EnumProjects(-1)~=own then break end
    end
    if job.kind=='FX' then
      r.InsertTrackAtIndex(0,false)
      local tr=r.GetTrack(0,0);r.SetOnlyTrackSelected(tr)
      r.SetEditCurPos(0,false,false);r.InsertMedia(job.source,0)
      assert(r.CountMediaItems(0)>0,'Cannot read input audio')
      assert(r.TrackFX_AddByName(tr,job.path,false,-1)>=0,'Cannot load FX chain')
    else
      -- Imported Windows templates often point to media that exists at the same
      -- TrackTemplates-relative path on this Mac. Rewrite only the scratch copy.
      local source=job.path
      local original=C.read(source)
      if original then
        -- Media is relinked where possible; missing media, plugins and track icons are
        -- replaced in the scratch copy, so REAPER asks nothing while loading (template_fix).
        local function resolve_media(media)
          if P.exists(media) then return media end
          local relative=not media:match('^/') and not media:match('^%a:[/\\]')
          if relative then
            local parent=job.path:match('^(.*[/\\])')
            local candidate=parent and parent..media:gsub('\\','/')
            if candidate and P.exists(candidate) then return candidate end
          end
          local suffix=media:gsub('\\','/'):match('/TrackTemplates/(.+)$')
          local candidate=suffix and job.resource..'/TrackTemplates/'..suffix
          if candidate and P.exists(candidate) then return candidate end
          return nil
        end
        local resource=r.GetResourcePath()
        local icon_source=here..'../Images/RF_tree_file.png'
        -- 1.12.10: REAPER asks about missing media and plugins again (the user wants to see
        -- them); only missing track icons are replaced silently. Set both to true for no questions.
        local prepared,fixes=Fix.prepare(original,{
          fix_media=false,fix_fx=false,
          resolve_media=resolve_media,
          icon_exists=function(path)
            if P.exists(path) then return true end
            return P.exists(Platform.join(resource,'Data/track_icons/'..path))
          end,
          installed=Fix.installed_fx(r),
          js_exists=function(path)
            local base=Platform.join(resource,'Effects/'..path)
            return P.exists(base) or P.exists(base..'.jsfx')
          end,
          placeholder_media=function(n)
            local path=Platform.join(job.folder,('missing_media_%d.wav'):format(n))
            Fix.write_silence(path)
            return path
          end,
          placeholder_icon=function(n)
            local path=Platform.join(job.folder,('missing_icon_%d.png'):format(n))
            local from=io.open(icon_source,'rb')
            local bytes=from and from:read('a');if from then from:close() end
            local to=bytes and io.open(path,'wb');if to then to:write(bytes);to:close() end
            return path
          end})
        job.fixes=fixes
        if prepared~=original then
          source=job.folder..'/source-prepared.RTrackTemplate'
          local copy=assert(io.open(source,'wb'));copy:write(prepared);copy:close()
        end
      end
      progress('load',0,0)
      r.Main_openProject(source)
    end
    assert(r.CountTracks(0)>0,'Template contains no tracks')
    -- Tracks listed in stems_exclude (e.g. sidechain sources) get no stem and no template.
    local excluded_index={}
    if job.stems then
      local excluded={}
      for _,value in ipairs(type(job.stems_exclude)=='table' and job.stems_exclude or {'s-chain a','s-chain b'}) do
        excluded[C.fold(tostring(value):match('^%s*(.-)%s*$'))]=true
      end
      for n=0,r.CountTracks(0)-1 do
        local _,track_name=r.GetTrackName(r.GetTrack(0,n))
        if excluded[C.fold(track_name:match('^%s*(.-)%s*$'))] then excluded_index[n]=true end
      end
      -- A first folder that holds every other track is the whole template: its sound is the
      -- template preview itself, so it gets no stem and no track template.
      local count=r.CountTracks(0)
      if count>1 and r.GetMediaTrackInfo_Value(r.GetTrack(0,0),'I_FOLDERDEPTH')==1 then
        local level,closed=0,count-1
        for n=0,count-1 do
          level=level+r.GetMediaTrackInfo_Value(r.GetTrack(0,n),'I_FOLDERDEPTH')
          if level<=0 then closed=n;break end
        end
        if closed==count-1 then excluded_index[0]=true end
      end
      -- Templates are taken from the untouched project, before render changes below.
      job.templates,job.staged_templates=split_templates(r,job,excluded_index)
      if job.bus_fx==false and not job.combined then
        -- Bus processing off: folder tracks keep volume and pan, their FX are bypassed.
        for n=0,r.CountTracks(0)-1 do
          local tr=r.GetTrack(0,n)
          if r.GetMediaTrackInfo_Value(tr,'I_FOLDERDEPTH')==1 then r.SetMediaTrackInfo_Value(tr,'I_FXEN',0) end
        end
      end
    end
    -- Stems use the same tempo as the template preview, so both play in sync with Match BPM.
    r.SetCurrentBPM(0,job.bpm,true)
    local duration=job.bars*4*60/job.bpm
    if r.CountMediaItems(0)==0 and job.kind=='Track' and job.mode=='note' then
      local added=0
      for n=0,r.CountTracks(0)-1 do
        local tr=r.GetTrack(0,n)
        if r.TrackFX_GetInstrument(tr)>=0 then
          local item=r.CreateNewMIDIItemInProj(tr,0,duration,false)
          local take=r.GetActiveTake(item)
          r.MIDI_InsertNote(take,false,false,0,r.MIDI_GetPPQPosFromProjTime(take,duration*.9),0,job.note,90,false)
          added=added+1
        end
      end
      assert(added>0,'No MIDI instrument found. Use a template containing MIDI/audio or attach a ready example.')
    end
    assert(r.CountMediaItems(0)>0,'No audio/MIDI in template. Choose Test note for an instrument template.')
    local start,finish=P.bounds(r,job.tail)
    -- Stems end where the trimmed template preview ends, so every stem lines up with it
    -- and has no silent tail.
    if job.stems and not job.combined and (job.length or 0)>0 then finish=start+job.length end
    for n=0,r.CountTracks(0)-1 do
      local tr=r.GetTrack(0,n);r.SetMediaTrackInfo_Value(tr,'I_RECARM',0)
      for send=r.GetTrackNumSends(tr,1)-1,0,-1 do r.RemoveTrackSend(tr,1,send) end
      -- A plugin that failed to load is reported after the batch; the render goes on.
      for fx=0,r.TrackFX_GetCount(tr)-1 do
        local available,name=r.TrackFX_GetNamedConfigParm(tr,fx,'fx_name')
        if available and name:find('!!!',1,true) then offline_fx[#offline_fx+1]=(name:gsub('!!!',''):match('^%s*(.-)%s*$')) end
      end
    end
    -- One native master+selected-stems job; master and stems share bounds and sample rate.
    local source=job.combined and 1 or (job.stems and 128 or 0)
    local values={RENDER_SETTINGS=source|512,RENDER_DELAY=0,RENDER_BOUNDSFLAG=0,
      RENDER_STARTPOS=start,RENDER_ENDPOS=finish,RENDER_TAILFLAG=0,
      RENDER_CHANNELS=2,RENDER_SRATE=44100,RENDER_ADDTOPROJ=0,RENDER_DITHER=0,
      -- No normalization. 32768: trim silence at the end of every file (master and stems),
      -- so stems have no long silent tail; starts stay aligned.
      RENDER_NORMALIZE=32768,
      RENDER_TRIMEND=.0001,PROJECT_SRATE=44100,PROJECT_SRATE_USE=1}
    for k,v in pairs(values) do r.GetSetProjectInfo(0,k,v,true) end
    local folder,name
    local track_names,track_index={},{}
    if job.stems then
      folder,name=job.output,'stem_'..job.id..(job.combined and '_$tracknumber' or '')
      for n=0,r.CountTracks(0)-1 do
        local tr=r.GetTrack(0,n)
        local _,track_name=r.GetTrackName(tr)
        local skip=excluded_index[n]==true
        r.SetTrackSelected(tr,not skip)
        if not skip then
          track_names[#track_names+1]=track_name~='' and track_name or ('Track '..(n+1))
          track_index[#track_index+1]=n+1
        end
      end
      assert(job.combined or #track_names>0,'All tracks are excluded from stems')
    else folder,name=job.output:match('^(.*)/([^/]+)%.wav$') end
    r.GetSetProjectInfo_String(0,'RENDER_FILE',folder,true)
    r.GetSetProjectInfo_String(0,'RENDER_PATTERN',name,true)
    r.GetSetProjectInfo_String(0,'RENDER_FORMAT','evaw',true)
    r.GetSetProjectInfo_String(0,'RENDER_FORMAT2','',true)
    local _,tags=r.GetSetProjectInfo_String(0,'RENDER_METADATA','',false)
    for tag in tags:gmatch('[^;]+') do r.GetSetProjectInfo_String(0,'RENDER_METADATA',tag..'|',true) end
    if r.CountTempoTimeSigMarkers(0)==0 then
      r.GetSetProjectInfo_String(0,'RENDER_METADATA','ID3:TBPM|'..job.bpm,true)
    end
    assert(not cancelled(),'Cancelled')
    -- Render once in this disposable worker. Do not reload instruments in a second instance.
    r.Main_SaveProjectEx(own or 0,job.folder..'/render.rpp',8)
    -- Render exactly this project, even if REAPER switched the active tab meanwhile.
    r.SelectProjectInstance(own)
    assert(r.EnumProjects(-1)==own,'Worker project is not active')
    progress('render',0,0)
    r.Main_OnCommand(42230,0) -- File: Render project with recent settings, auto-close.
    if job.stems then
      -- The render project is needed no more: folder flags are read now, the tab closes, and
      -- the peaks are analysed from the rendered files.
      local is_folder={}
      for n=1,#track_names do
        local stem_track=r.GetTrack(0,track_index[n]-1)
        is_folder[n]=stem_track~=nil and r.GetMediaTrackInfo_Value(stem_track,'I_FOLDERDEPTH')==1
      end
      if opts.in_tab then
        close_render_tab()
        -- 1.12.14: ReaFinder starts the next job now; this one goes on with its peaks.
        C.save(job.folder..'/rendered.json',{rendered=os.time()})
      end
      assert(not cancelled(),'Cancelled')
      local stems={}
      local silent_count=0
      local produced={}
      local file_index=0
      r.EnumerateFiles(job.output,-1) -- drop REAPER's cached listing from before the render
      while true do
        local file=r.EnumerateFiles(job.output,file_index)
        if not file then break end
        if file:find('stem_'..job.id,1,true) and file:lower():match('%.wav$') then
          -- REAPER numbers stem files as name_1.wav or name-001.wav depending on version.
          local n=file:lower()==('stem_'..job.id..'.wav'):lower() and 1 or tonumber(file:match('[%-_ ](%d+)%.[wW][aA][vV]$'))
          if n then produced[n]=job.output..'/'..file end
        end
        file_index=file_index+1
      end
      -- Map files to rendered tracks by order: REAPER may number them sequentially or by track index.
      local numbers={}
      for number in pairs(produced) do numbers[#numbers+1]=number end
      table.sort(numbers)
      local preview_source
      if job.combined then
        -- $tracknumber is 00 for master, then the original 1-based track number.
        preview_source=assert(produced[0],'Combined render produced no master preview')
        produced[0]=nil
        numbers={}
        for number in pairs(produced) do numbers[#numbers+1]=number end
        table.sort(numbers)
      end
      assert(#numbers==#track_names,('Native stem render produced %d files for %d tracks'):format(#numbers,#track_names))
      -- Everything is rendered, analysed and written under 'stem_<id>' scratch names first.
      -- The previous set stays untouched until the whole new set has passed validation.
      local moves={}
      for n=1,#track_names do
        local rendered=assert(produced[job.combined and track_index[n] or numbers[n]],'Missing rendered stem for track '..track_index[n])
        local target=Platform.join(job.output,('%02d %s.wav'):format(track_index[n],Platform.safe_name(track_names[n])))
        local src=r.PCM_Source_CreateFromFile(rendered)
        assert(src,('Stem %d/%d produced no audio file: %s'):format(n,#track_names,target))
        local length=r.GetMediaSourceLength(src);r.PCM_Source_Destroy(src)
        assert(length>0,('Stem %d/%d is empty: %s'):format(n,#track_names,target))
        progress('peaks',n-1,#track_names+(job.combined and 1 or 0),track_names[n])
        local shape=assert(analyse(rendered,'stem '..n),'No waveform from stem '..n)
        local peak=0
        for _,value in ipairs(shape.peaks) do peak=math.max(peak,value) end
        -- A track that stays below -60 dBFS in the rendered range is treated as silent: no stem,
        -- no track template. Its scratch files carry 'stem_<id>' and are removed below.
        if peak<SILENT_PEAK then
          silent_count=silent_count+1
        else
          assert(C.save(rendered..'.wave.json',shape))
          moves[#moves+1]={rendered,target}
          moves[#moves+1]={rendered..'.wave.json',target..'.wave.json'}
          local template=job.templates and job.templates[track_index[n]]
          local staged=job.staged_templates and job.staged_templates[track_index[n]]
          if template and staged then moves[#moves+1]={staged,template} end
          stems[#stems+1]={name=track_names[n],path=target,peak=peak,
            folder=is_folder[n],
            index=track_index[n],bpm=job.bpm,template=template}
        end
      end
      local preview,duration,preview_peak
      if job.combined then
        local src=assert(r.PCM_Source_CreateFromFile(preview_source),'No readable master preview')
        duration=r.GetMediaSourceLength(src);r.PCM_Source_Destroy(src)
        assert(duration>0,'Rendered preview is empty')
        progress('peaks',#track_names,#track_names+1,'Preview')
        local shape=assert(analyse(preview_source,'preview'),'No waveform from preview')
        preview_peak=0
        for _,value in ipairs(shape.peaks) do preview_peak=math.max(preview_peak,value) end
        assert(preview_peak>0.00001,'Rendered silence. Check MIDI notes, routing, missing media and plugins.')
        preview=job.preview or Platform.join(job.output,'Preview.wav')
        assert(C.save(preview_source..'.wave.json',shape))
        moves[#moves+1]={preview_source,preview}
        moves[#moves+1]={preview_source..'.wave.json',preview..'.wave.json'}
      end
      local manifest=Platform.join(job.output,'stem_'..job.id..'_stems.json')
      assert(C.save(manifest,{key=job.key,signature=job.signature,size=job.size,
        stems=stems,preview=preview,bpm=job.bpm,note=job.note,duration=duration,
        start=start,finish=finish}))
      -- stems.json goes last: it describes the new set only once every file is in place.
      moves[#moves+1]={manifest,Platform.join(job.output,'stems.json')}
      assert(not cancelled(),'Cancelled')
      publish(job.output,job.id,moves)
      -- Leftovers under the scratch name (e.g. REAPER's .reapeaks of the scratch WAVs).
      for _,file in ipairs(job_files(r,job.output,job.id)) do os.remove(file) end
      -- Stale caches of the replaced files.
      for _,stem in ipairs(stems) do
        if P.exists(stem.path..'.wave.json.bak') then os.remove(stem.path..'.wave.json.bak') end
      end
      local keep={}
      for _,stem in ipairs(stems) do
        keep[Platform.normalize(stem.path)]=true;keep[Platform.normalize(stem.path)..'.wave.json']=true
        if stem.template then keep[Platform.normalize(stem.template)]=true end
      end
      retire_previous(r,job.output,previous_manifest,keep,job.delete_old==true)
      result({ok=true,stems=stems,output=job.output,signature=job.signature,size=job.size,
        preview=preview,bpm=job.bpm,note=job.note,peak=preview_peak,full=job.combined==true,
        duration=duration or finish-start,start=start,finish=finish,silent_count=silent_count,
        issues=Fix.describe(job.fixes,offline_fx)})
      return
    end
    assert(not cancelled(),'Cancelled')
    local src=r.PCM_Source_CreateFromFile(job.output)
    assert(src,'Render produced no readable audio')
    local length=r.GetMediaSourceLength(src);r.PCM_Source_Destroy(src)
    assert(length>0,'Rendered audio is empty')
    -- Detect silent renders instead of presenting them as successful examples.
    r.InsertTrackAtIndex(r.CountTracks(0),false)
    local track=r.GetTrack(0,r.CountTracks(0)-1)
    r.SetOnlyTrackSelected(track);r.SetEditCurPos(0,false,false);r.InsertMedia(job.output,0)
    local take=r.GetActiveTake(r.GetTrackMediaItem(track,0))
    local aa=r.CreateTakeAudioAccessor(take)
    assert(aa,'Cannot validate preview audio')
    local buffer=r.new_array(4096*2);local peak=0
    local bins=1600;local accumulator=Wave.accumulator(44100,length,bins)
    for pos=0,length,4096/44100 do
      buffer.clear()
      if r.GetAudioAccessorSamples(aa,44100,2,pos,4096,buffer)==1 then
        local samples=buffer.table()
        for i,v in ipairs(samples) do
          local value=math.abs(v);peak=math.max(peak,value)
          local t=pos+math.floor((i-1)/2)/44100
          if i%2==1 then
            local right=samples[i+1] or v
            accumulator:add(math.abs(v)>=math.abs(right) and v or right,t,math.max(math.abs(v),math.abs(right)))
          end
        end
      end
    end
    r.DestroyAudioAccessor(aa)
    assert(peak>0.00001,'Rendered silence. Check MIDI notes, routing, missing media and plugins.')
    assert(C.save(job.output..'.wave.json',accumulator:finish()))
    result({ok=true,output=job.output,signature=job.signature,bpm=job.bpm,note=job.note,
      peak=peak,full=true,duration=length,start=start,finish=finish,issues=Fix.describe(job.fixes,offline_fx)})
  end
  local function finish(ok,err)
  if not ok then
    -- Scratch files of a failed stem job go; published files were never touched or are
    -- restored by publish(). 'rfbak_' backups are never removed here.
    if job.stems and type(job.output)=='string' then
      for _,path in ipairs(job_files(r,job.output,job.id)) do os.remove(path) end
    end
    result({ok=false,error=tostring(err)})
  end
  if opts.in_tab then close_render_tab() else save_own() end
  if done then r.defer(done)
  elseif opts.in_tab then
    -- Main REAPER: never quit and never open anything in the user's project.
  else
    -- Worker instance only (checked by its ini): quit with a clean empty project, so REAPER
    -- asks nothing on exit.
    if r.get_ini_file():gsub('\\','/'):match('/ReaFinder%-worker%.ini$') then
      if empty_path then r.Main_openProject('noprompt:'..empty_path) end
      r.defer(function() r.Main_OnCommand(40004,0) end)
    end
  end
  end
  local co=coroutine.create(function() return xpcall(body,debug.traceback) end)
  local resume_value
  local function step()
    local value=resume_value;resume_value=nil
    local alive,a,b=coroutine.resume(co,value)
    if not alive then finish(false,a);return end
    if coroutine.status(co)=='suspended' and type(a)=='table' and a.analyze then
      -- Peak analysis on the root stack (GetPeaks fails inside a yielded coroutine), one file
      -- per defer cycle.
      r.defer(function()
        local ok,state=pcall(Wave.analyzer,r,a.analyze)
        resume_value=ok and state or {error=tostring(state)}
        step()
      end)
      return
    end
    if coroutine.status(co)=='suspended' then
      local deadline=r.time_precise()+(tonumber(a) or 4)
      local function wait()
        if r.time_precise()<deadline then r.defer(wait) else step() end
      end
      r.defer(wait)
      return
    end
    finish(a,b)
  end
  step()
end
-- Persistent worker: REAPER starts once (about 15 s with all extensions and plugins) and then
-- takes jobs from <data>/worker-inbox.txt without a restart. It writes a heartbeat to
-- <data>/worker-alive and quits after 10 minutes without jobs or when worker-quit appears.
function W.serve(data)
  local r=reaper
  local inbox,alive,quit=data..'/worker-inbox.txt',data..'/worker-alive',data..'/worker-quit'
  local IDLE=600
  local busy,last_job,last_beat=false,r.time_precise(),0
  local function beat()
    local f=io.open(alive,'wb');if f then f:write(tostring(os.time()));f:close() end
    last_beat=r.time_precise()
  end
  local function poll()
    local now=r.time_precise()
    if now-last_beat>.5 then beat() end
    if not busy then
      if P.exists(quit) or now-last_job>IDLE then
        os.remove(alive);os.remove(quit)
        -- A clean empty project first: quitting must not ask 'Save unsaved project'.
        local empty=data..'/worker-empty.rpp'
        local f=io.open(empty,'w');if f then f:write('<REAPER_PROJECT 0.1 7.0 1\n>\n');f:close() end
        if r.get_ini_file():gsub('\\','/'):match('/ReaFinder%-worker%.ini$') then
          r.Main_openProject('noprompt:'..empty)
          r.Main_OnCommand(40004,0)
        end
        return
      end
      local f=io.open(inbox,'rb')
      if f then
        local path=(f:read('*a') or ''):match('^%s*(.-)%s*$');f:close();os.remove(inbox)
        if path~='' then
          busy=true
          local ok,err=pcall(W.run,path,function() busy=false;last_job=r.time_precise() end)
          if not ok then busy=false;last_job=r.time_precise() end
        end
      end
    end
    r.defer(poll)
  end
  beat();poll()
end
return W
