-- @author Place2b
-- ReaFinder 1.0. Core evolved from the MVP: scanning, metadata, search, dispatch.
local C = {}
local here = debug.getinfo(1, 'S').source:sub(2):match('^(.*[/\\])')
local json = dofile(here .. 'json.lua')
C.defaults = {close_after=false, keys={up='UpArrow', down='DownArrow', run='Enter',
  favorite='F2', search='F3', close='Escape'}}
function C.fold(s)
  -- Lua's lower() is ASCII-only. Also cover Russian and Latin-1 names.
  local ok, value = pcall(function()
    local out = {}
    for _, n in utf8.codes(s or '') do
      if n >= 65 and n <= 90 or n >= 0x410 and n <= 0x42f or
        n >= 0xc0 and n <= 0xde and n ~= 0xd7 then n = n + 32
      elseif n == 0x401 then n = 0x451 end
      out[#out+1] = utf8.char(n)
    end
    return table.concat(out)
  end)
  return ok and value or (s or ''):lower()
end
function C.key(path, windows)
  path = path:gsub('\\', '/')
  return windows and C.fold(path) or path
end
function C.read(path)
  local f = io.open(path, 'rb'); if not f then return nil end
  local data = f:read('*a'); f:close(); return data
end
local function number(n, max)
  n=tonumber(n)
  if not n or n~=n or n==math.huge or n==-math.huge then return 0 end
  return math.floor(math.min(max,math.max(0,n)))
end
local function seconds(n)
  n=tonumber(n)
  return n and n==n and n<864000 and n>=0 and n or 0
end
local function clean(m)
  m = type(m) == 'table' and m or {}
  return {favorite=m.favorite == true, usage=number(m.usage,1000000000),
    last_used=number(m.last_used,32503680000), tags=type(m.tags)=='string' and m.tags or '',
    group=type(m.group)=='string' and m.group or '',
    variant=type(m.variant)=='string' and m.variant or '',
    preview=type(m.preview)=='string' and m.preview or '',
    preview_signature=type(m.preview_signature)=='string' and m.preview_signature or '',
    preview_full=m.preview_full==true, preview_duration=seconds(m.preview_duration),
    template_duration=seconds(m.template_duration),
    preview_cue=seconds(m.preview_cue), preview_loop_start=seconds(m.preview_loop_start),
    preview_loop_end=seconds(m.preview_loop_end), preview_loop=m.preview_loop==true,
    preview_bpm=number(m.preview_bpm,400), preview_note=number(m.preview_note,127),
    stems_signature=type(m.stems_signature)=='string' and m.stems_signature or nil,
    stems_size=number(m.stems_size,1e12),
    stems=type(m.stems)=='table' and m.stems or {}}
end
local function decode(text)
  local ok, db = pcall(json.decode, text or '')
  if not ok or type(db) ~= 'table' or db.version ~= 1 or type(db.items) ~= 'table' then return nil end
  local result = {version=1, items={}, settings={close_after=false, keys={}}}
  for k,v in pairs(db.items) do if type(k)=='string' then result.items[k]=clean(v) end end
  if type(db.settings)=='table' then
    result.settings.close_after = db.settings.close_after == true
    result.settings.use_local = db.settings.use_local ~= false
    result.settings.dock_media = db.settings.dock_media ~= false
    result.settings.preview_root=type(db.settings.preview_root)=='string' and db.settings.preview_root or ''
    result.settings.stems_root=type(db.settings.stems_root)=='string' and db.settings.stems_root or ''
    result.settings.stems_exclude=type(db.settings.stems_exclude)=='string' and db.settings.stems_exclude or nil
    -- English by default; Russian only after an explicit choice in Settings (language_set).
    result.settings.language_set=db.settings.language_set==true
    result.settings.language=(result.settings.language_set and db.settings.language=='ru') and 'ru' or 'en'
    result.settings.match_tempo=db.settings.match_tempo~=false
    result.settings.stems_bus_fx=db.settings.stems_bus_fx~=false
    result.settings.stems_delete_old=db.settings.stems_delete_old==true
    result.settings.sync_preview=db.settings.sync_preview~=false
    -- Saved by Settings; an explicit false must survive a restart.
    result.settings.render_in_tab=db.settings.render_in_tab~=false
    result.settings.open_with_reaper=db.settings.open_with_reaper~=false
    result.settings.background_color=type(db.settings.background_color)=='number' and db.settings.background_color or nil
    result.settings.text_brightness=type(db.settings.text_brightness)=='number' and math.max(0,math.min(2,db.settings.text_brightness)) or 1
    result.settings.accent_color=type(db.settings.accent_color)=='number' and db.settings.accent_color or nil
    result.settings.selected_color=type(db.settings.selected_color)=='number' and db.settings.selected_color or nil
    result.settings.custom_roots={}
    if type(db.settings.custom_roots)=='table' then
      for _,kind in ipairs({'Track','FX','Project'}) do
        local value=db.settings.custom_roots[kind]
        if type(value)=='string' then result.settings.custom_roots[kind]=value end
      end
    end
    result.settings.wave_color_mode=db.settings.wave_color_mode=='amplitude' and 'amplitude' or 'spectral'
    result.settings.row_zoom=type(db.settings.row_zoom)=='number' and math.max(1,math.min(3,db.settings.row_zoom)) or 1
    result.settings.table_revision=number(db.settings.table_revision,1000000)
    result.settings.columns={}
    if type(db.settings.columns)=='table' then
      for k,v in pairs(db.settings.columns) do if type(k)=='string' and type(v)=='boolean' then result.settings.columns[k]=v end end
    end
    result.settings.search_history={}
    if type(db.settings.search_history)=='table' then
      for _,query in ipairs(db.settings.search_history) do
        if type(query)=='string' and query~='' and #result.settings.search_history<30 then
          result.settings.search_history[#result.settings.search_history+1]=query
        end
      end
    end
    if type(db.settings.keys)=='table' then result.settings.keys=db.settings.keys end
  end
  return result
end
function C.load(path, legacy)
  local data = C.read(path)
  if data then
    local db = decode(data)
    if db then return db end
    local backup = decode(C.read(path .. '.bak'))
    if backup then return backup, 'Recovered metadata from .bak; damaged JSON was left untouched.', true end
    return {version=1, items={}, settings={}}, 'Invalid metadata JSON. Saving is disabled; restore metadata.json or .bak, then restart.', true
  end
  local backup = decode(C.read(path .. '.bak'))
  if backup then return backup, 'Recovered interrupted save from .bak.' end
  local db = {version=1, items={}, settings={}}
  local tsv = C.read(legacy or '')
  if tsv then
    for line in tsv:gmatch('[^\r\n]+') do
      local k,f,u,t,tags=line:match('([^\t]+)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t?(.*)')
      if k then db.items[k]=clean({favorite=f=='1',usage=u,last_used=t,tags=tags}) end
    end
  end
  return db
end
-- Session-only fields of db.items[*] that must not reach the disk.
-- Untouched Action entries (no usage, favorite or tags) are not written: there are thousands
-- of them, and parsing them made every start and every save slow.
local function idle_action(key, meta)
  return key:sub(1,7)=='action:' and not meta.favorite and (tonumber(meta.usage) or 0)==0 and
    (meta.tags or '')==''
end
-- Fields equal to what clean() fills in are not written: most entries are all defaults,
-- and parsing them was most of the start time. An entry with nothing left is not written.
local DEFAULT_META = {favorite=false, usage=0, last_used=0, tags='', group='', variant='',
  preview='', preview_signature='', preview_full=false, preview_duration=0,
  template_duration=0, preview_cue=0, preview_loop_start=0, preview_loop_end=0,
  preview_loop=false, preview_bpm=0, preview_note=0, stems_size=0}
local function strip_transient(db, transient)
  if type(db.items)~='table' then return db end
  transient=transient or {}
  local copy={}
  for k,v in pairs(db) do copy[k]=v end
  local items={}
  for key,meta in pairs(db.items) do
    if not idle_action(key,meta) then
      local m,any={},false
      for k,v in pairs(meta) do
        if not transient[k] and DEFAULT_META[k]~=v and not (k=='stems' and type(v)=='table' and next(v)==nil) then
          m[k]=v;any=true
        end
      end
      if any then items[key]=m end
    end
  end
  copy.items=items
  return copy
end
function C.save(path, db, transient)
  local ok, text = pcall(json.encode, strip_transient(db, transient))
  if not ok then return false, text end
  local f, err=io.open(path..'.tmp','wb'); if not f then return false, err end
  local wrote, why=f:write(text .. '\n'); local closed, cerr=f:close()
  if not wrote or not closed then return false, why or cerr end
  -- Never truncate the last good file; Windows rename cannot replace a target.
  if C.read(path) then
    os.remove(path..'.bak')
    local moved, merr=os.rename(path,path..'.bak')
    if not moved then return false,merr end
  end
  local moved,merr=os.rename(path..'.tmp',path)
  if not moved then os.rename(path..'.bak',path); return false,merr end
  return true
end
function C.fuzzy(text, query)
  if query=='' then return 0 end
  local at=text:find(query,1,true)
  if at then return 1000 - math.min(at,100)*2 - math.min(#text-#query,200) end
  local pos,score,last=1,0,0
  for ch in query:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
    local found=text:find(ch,pos,true); if not found then return nil end
    score=score+10+(found==last+1 and 12 or 0)-math.min(found-pos,20)
    last=found; pos=found+#ch
  end
  return score
end
function C.search(items, query, kind, mode)
  local words={}; for w in C.fold(query):gmatch('%S+') do words[#words+1]=w end
  local rows={}
  for _,it in ipairs(items) do
    local m=it.meta
    if (kind=='All' or kind==it.kind) and (mode~='Favorites' or m.favorite) and
        (mode~='Recent' or m.last_used>0) then
      local score=0
      for _,w in ipairs(words) do
        local a=C.fuzzy(it.name_fold,w)
        local b=C.fuzzy(it.blob,w)
        if not a and not b then score=nil; break end
        score=score+math.max(a and a+150 or -math.huge,b or -math.huge)
      end
      if score then rows[#rows+1]={item=it,score=score} end
    end
  end
  table.sort(rows,function(a,b)
    if #words>0 and a.score~=b.score then return a.score>b.score end
    local x,y=a.item.meta,b.item.meta
    if mode=='Recent' and x.last_used~=y.last_used then return x.last_used>y.last_used end
    if x.favorite~=y.favorite then return x.favorite end
    if x.usage~=y.usage then return x.usage>y.usage end
    if x.last_used~=y.last_used then return x.last_used>y.last_used end
    if a.item.name_fold~=b.item.name_fold then return a.item.name_fold<b.item.name_fold end
    return a.item.key<b.item.key
  end)
  return rows
end
function C.sort_rows(rows,key,ascending)
  local function value(row)
    local it=row.item
    if key=='name' then return it.name_fold end
    if key=='ssd' then return it.cached and 1 or 0 end
    if key=='favorite' then return it.meta.favorite and 1 or 0 end
    if key=='usage' then return it.meta.usage end
    if key=='recent' then return it.meta.last_used end
    return nil
  end
  table.sort(rows,function(a,b)
    local av,bv=value(a),value(b)
    if av~=nil and av~=bv then
      if ascending then return av<bv else return av>bv end
    end
    if a.score~=b.score then return a.score>b.score end
    if a.item.name_fold~=b.item.name_fold then return a.item.name_fold<b.item.name_fold end
    return a.item.key<b.item.key
  end)
  return rows
end
function C.refresh(it)
  it.name_fold=C.fold(it.name)
  it.blob=C.fold(it.name .. ' ' .. it.kind .. ' ' .. it.rel .. ' ' .. it.meta.tags .. ' ' .. (it.meta.group or '') .. ' ' .. (it.meta.variant or ''))
end
-- kinds: set of kinds to index, e.g. {Track=true}; nil indexes everything.
function C.scanner(r,db,self_command,kinds)
  local items, warnings={},{}
  local resource=r.GetResourcePath()
  local windows=r.GetOS():match('Win')~=nil
  local library
  if not db.settings or db.settings.use_local ~= false then
    local config_text=C.read(resource..'/ReaFinder/local-library.json')
    if config_text then
      local ok,config=pcall(json.decode,config_text)
      if ok and type(config)=='table' and type(config.manifest)=='string' then
        local good,value=pcall(json.decode,C.read(config.manifest) or '')
        if good and type(value)=='table' and value.version==1 and type(value.templates)=='table' then library=value
        else warnings[#warnings+1]='SSD library unavailable. Original templates are shown; reconnect the SSD and Rescan.' end
      else warnings[#warnings+1]='Invalid local-library.json; original templates are shown.' end
    end
  end
  local function add(kind, path, rel, command)
    local key=command and 'action:0:'..path or C.key(path,windows)
    local m=db.items[key]
    -- The original TSV used lowercase paths, even on macOS.
    if not m and not command then m=db.items[path:gsub('\\','/'):lower()] end
    m=m or clean({}); db.items[key]=m
    local name=command and rel or rel:match('([^/]+)$'):gsub('%.[^.]+$','')
    local it={key=key,kind=kind,path=path,rel=rel,name=name,command=command,meta=m}
    if kind=='Action' and r.JS_Actions_CountShortcuts then
      local ok,count=pcall(r.JS_Actions_CountShortcuts,0,command)
      it.hotkey=ok and count and count>0 or false
    end
    if kind=='Track' and library then
      local cached=library.templates[path]
      if type(cached)=='table' and type(cached.path)=='string' then
        local f=io.open(cached.path,'rb')
        if f then
          f:close(); it.source_path=path; it.path=cached.path; it.cached=true
          it.cache_date=library.created_at; it.media_files=cached.media_files or 0
        end
      end
    end
    C.refresh(it); items[#items+1]=it
    if #items%100==0 then coroutine.yield() end
  end
  local function walk(root,dir,kind,ext,depth)
    if depth>24 then warnings[#warnings+1]='Skipped folders deeper than 24 levels: '..dir; return end
    -- Reset REAPER's enumeration caches before a manual rescan.
    r.EnumerateFiles(dir,-1); r.EnumerateSubdirectories(dir,-1)
    local i=0
    while true do
      local name=r.EnumerateFiles(dir,i); if not name then break end
      if name:lower():sub(-#ext)==ext then
        local p=dir..'/'..name; add(kind,p,p:sub(#root+2))
      end
      i=i+1
      if i%100==0 then coroutine.yield() end
    end
    i=0
    while true do
      local name=r.EnumerateSubdirectories(dir,i); if not name then break end
      -- A Track folder named Stems holds per-track templates and audio made by ReaFinder;
      -- they are shown inside their template, not as separate rows.
      if name~='.' and name~='..' and not (kind=='Track' and name:lower()=='stems') then
        walk(root,dir..'/'..name,kind,ext,depth+1)
      end
      i=i+1; coroutine.yield()
    end
  end
  local co=coroutine.create(function()
    for _,root in ipairs({{'Track','TrackTemplates','.rtracktemplate'},
      {'Project','ProjectTemplates','.rpp'},{'FX','FXChains','.rfxchain'}}) do
      if not kinds or kinds[root[1]] then
        local path=resource..'/'..root[2]; walk(path,path,root[1],root[3],0)
      end
    end
    local extensions={Track='.rtracktemplate',Project='.rpp',FX='.rfxchain'}
    for _,kind in ipairs({'Track','Project','FX'}) do
      local configured=kinds and not kinds[kind] and '' or db.settings and db.settings.custom_roots and db.settings.custom_roots[kind] or ''
      for entry in configured:gmatch('[^\r\n]+') do
        local path=entry:match('^%s*(.-)%s*$'):gsub('\\','/')
        if path~='' and path~=resource..'/'..({Track='TrackTemplates',Project='ProjectTemplates',FX='FXChains'})[kind] then
          local parent=path:match('^(.*)[/\\][^/\\]+$') or path
          walk(parent,path,kind,extensions[kind],0)
        end
      end
    end
    if kinds and not kinds.Action then return end
    local section=r.SectionFromUniqueID and r.SectionFromUniqueID(0)
    if not ((r.kbd_enumerateActions and section) or r.CF_EnumerateActions) then
      warnings[#warnings+1]='Actions unavailable: update REAPER or install SWS.'; return
    end
    local i=0
    while true do
      local cmd,name
      if r.kbd_enumerateActions and section then cmd,name=r.kbd_enumerateActions(section,i)
      else cmd,name=r.CF_EnumerateActions(0,i) end
      if not cmd or cmd<=0 then break end
      if cmd~=self_command and name and name~='' then
        local named=r.ReverseNamedCommandLookup(cmd)
        local id=named and named~='' and ('_'..named:gsub('^_','')) or tostring(cmd)
        add('Action',id,name,cmd)
      end
      i=i+1; if i%100==0 then coroutine.yield() end
    end
  end)
  return {co=co,items=items,warnings=warnings}
end
local function undo(r,label,fn)
  r.Undo_BeginBlock2(0)
  local ok,result,why=xpcall(fn,debug.traceback)
  r.Undo_EndBlock2(0,'ReaFinder: '..label,-1)
  r.UpdateArrange()
  if not ok then return false,result end
  return result,why
end
function C.execute(r,it,options)
  if it.kind=='Action' then
    local cmd=it.path:sub(1,1)=='_' and r.NamedCommandLookup(it.path) or tonumber(it.path)
    local section=r.SectionFromUniqueID and r.SectionFromUniqueID(0)
    local name=section and r.kbd_getTextFromCmd and r.kbd_getTextFromCmd(cmd or 0,section)
    if not cmd or cmd<=0 or name=='' then return false,'Action no longer available. Rescan.' end
    r.Main_OnCommand(cmd,0)
    return true,'Action dispatched (completion depends on the action).'
  end
  local file=io.open(it.path,'rb')
  if not file then return false,'File is missing or unreadable. Rescan: '..it.path end
  file:close()
  if it.kind=='Track' then
    return undo(r,'insert track template',function()
      local before=r.CountTracks(0)
      local existing={}
      local locate_added=options and (options.collapse or options.drop_track or options.drop_position)
      if locate_added then for n=0,before-1 do existing[r.GetTrack(0,n)]=true end end
      -- Drop on a track: the new tracks go after the whole top-level block (outermost folder)
      -- that holds it. Placing them before the track put them inside its folder, and in a
      -- collapsed folder they were invisible.
      local anchor
      if options and options.drop_track then
        local target=math.floor(r.GetMediaTrackInfo_Value(options.drop_track,'IP_TRACKNUMBER') or 0)-1
        if target>=0 then
          local depth=0
          for n=0,before-1 do
            depth=depth+r.GetMediaTrackInfo_Value(r.GetTrack(0,n),'I_FOLDERDEPTH')
            if n>=target and depth<=0 then anchor=r.GetTrack(0,n);break end
          end
          anchor=anchor or r.GetTrack(0,before-1)
        end
      end
      r.Main_openProject(it.path)
      if r.CountTracks(0)>before then
        local added={}
        if locate_added then
          for n=0,r.CountTracks(0)-1 do
            local track=r.GetTrack(0,n)
            if not existing[track] then added[#added+1]=track end
          end
        end
        if options and options.collapse then
          for _,track in ipairs(added) do
            if r.GetMediaTrackInfo_Value(track,'I_FOLDERDEPTH')==1 then
              r.SetMediaTrackInfo_Value(track,'I_FOLDERCOMPACT',2)
            end
          end
        end
        if options and options.drop_position and #added>0 then
          local first=math.huge
          for _,track in ipairs(added) do
            for n=0,r.CountTrackMediaItems(track)-1 do
              local item=r.GetTrackMediaItem(track,n)
              first=math.min(first,r.GetMediaItemInfo_Value(item,'D_POSITION'))
            end
          end
          if first<math.huge then
            local delta=options.drop_position-first
            for _,track in ipairs(added) do
              for n=0,r.CountTrackMediaItems(track)-1 do
                local item=r.GetTrackMediaItem(track,n)
                r.SetMediaItemInfo_Value(item,'D_POSITION',r.GetMediaItemInfo_Value(item,'D_POSITION')+delta)
              end
            end
          end
        end
        if anchor and #added>0 and r.ReorderSelectedTracks then
          -- IP_TRACKNUMBER is 1-based, so it is the 0-based index of the track after anchor.
          local number=r.GetMediaTrackInfo_Value(anchor,'IP_TRACKNUMBER')
          if number and number>0 then
            for n=0,r.CountTracks(0)-1 do r.SetTrackSelected(r.GetTrack(0,n),false) end
            for _,track in ipairs(added) do r.SetTrackSelected(track,true) end
            r.ReorderSelectedTracks(math.floor(number),0)
          end
        end
        if locate_added then r.TrackList_AdjustWindows(false) end
        return true
      end
      return false,'Track template did not add tracks.'
    end)
  elseif it.kind=='Project' then
    -- Isolate the new template; never replace the user's unsaved project.
    local previous=r.EnumProjects(-1,'')
    r.Main_OnCommand(40859,0) -- New project tab (documented in Action list).
    if r.EnumProjects(-1,'')==previous then return false,'Could not create a project tab.' end
    r.Main_openProject('template:'..it.path)
    return true,'Template load requested in a new tab (REAPER does not return load status).'
  elseif it.kind=='FX' then
    if r.CountSelectedTracks(0)~=1 then return false,'Select exactly one track for the FX chain.' end
    local track=r.GetSelectedTrack(0,0)
    return undo(r,'append FX chain',function()
      local before=r.TrackFX_GetCount(track)
      local index=r.TrackFX_AddByName(track,it.path,false,-1)
      local after=r.TrackFX_GetCount(track)
      if index>=0 and after>before then return true end
      if after>before then return false,'FX count changed but REAPER reported failure. Inspect FX or Undo before retrying.' end
      return false,'Could not load FX chain automatically. Use Copy path, open track FX, then FX > Add FX Chain and select this file.'
    end)
  end
  return false,'Unknown item type.'
end
return C
