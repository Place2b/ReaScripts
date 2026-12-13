-- @author Place2b
-- Preview files and background jobs. No changes to the active project.
local P={}
local here=debug.getinfo(1,'S').source:sub(2):match('^(.*[/\\])')
local C=dofile(here..'core.lua')
local json=dofile(here..'json.lua')
local Platform=dofile(here..'platform.lua')
function P.read(path)
  local ok,v=pcall(json.decode,C.read(path) or '')
  return ok and type(v)=='table' and v or nil
end
function P.exists(path)
  local f=type(path)=='string' and path~='' and io.open(path,'rb')
  if f then f:close(); return true end
  return false
end
function P.hash(s)
  local n=2166136261
  for i=1,#s do n=((n ~ s:byte(i))*16777619)&0xffffffff end
  return ('%08x'):format(n)
end
function P.signature(it) return P.hash((C.read(it.path) or '')..'\0'..it.path) end
function P.preview(it)
  local path=it.meta.preview or ''
  if not P.exists(path) then return nil,'No audio example. Attach audio or prepare a preview.' end
  return path
end
function P.open(r,it)
  local path,why=P.preview(it); if not path then return false,why end
  if not r.OpenMediaExplorer(path,true) then return false,'Media Explorer could not open this file.' end
  return true,'Preview in Media Explorer. Pitch/tempo changes affect preview audio only.'
end
function P.mx_command(r,cmd)
  if not r.JS_Window_OnCommand then return false,'Install js_ReaScriptAPI to control Media Explorer here. Its own controls still work.' end
  local hwnd=r.OpenMediaExplorer('',false)
  if not hwnd then return false,'Media Explorer unavailable.' end
  r.JS_Window_OnCommand(hwnd,cmd)
  return true
end
function P.tuner(r)
  local sec=r.SectionFromUniqueID(0)
  for i=0,100000 do
    local cmd,name=r.kbd_enumerateActions(sec,i)
    if not cmd or cmd<=0 then break end
    if name and name:match('MX Tuner%.lua$') then
      if r.GetToggleCommandStateEx(0,cmd)~=1 then r.Main_OnCommand(cmd,0) end
      return true,'MX Tuner uses the preview selected in Media Explorer.'
    end
  end
  return false,'MX Tuner is not registered in Main actions. Install it via ReaPack first.'
end
-- Group only explicit metadata; never infer routing variants from similar names.
function P.group_rows(rows)
  local out,groups={},{}
  for _,row in ipairs(rows) do
    local it=row.item
    local group=it.kind=='Track' and it.meta.group or ''
    local folder=(it.rel or ''):match('^(.*)/[^/]+$') or ''
    if not group or group=='' then out[#out+1]=row
    else
      local group_key=folder..'\0'..group
      local g=groups[group_key]
      if not g then g={item=it,score=row.score,group=group,variants={}};groups[group_key]=g;out[#out+1]=g end
      g.variants[#g.variants+1]=it
    end
  end
  return out
end
function P.root(r,settings)
  if settings.preview_root and settings.preview_root~='' then return settings.preview_root end
  local cfg=P.read(r.GetResourcePath()..'/ReaFinder/local-library.json')
  if cfg and type(cfg.manifest)=='string' then
    local parent=Platform.normalize(cfg.manifest):match('^(.*)/[^/]+/[^/]+$')
    if parent then return parent..'/Previews' end
  end
  return r.GetResourcePath()..'/ReaFinder/Previews'
end
function P.stems_root(r,settings)
  if settings.stems_root and settings.stems_root~='' then return settings.stems_root end
  return P.root(r,settings)..'/Stems'
end
-- Comma- or line-separated track names that get no stem file (case-insensitive).
P.default_stems_exclude='s-chain A, s-chain B'
function P.stems_exclude(settings)
  local text=type(settings.stems_exclude)=='string' and settings.stems_exclude or P.default_stems_exclude
  local out={}
  for name in text:gmatch('[^,\r\n]+') do
    name=name:match('^%s*(.-)%s*$')
    if name~='' then out[#out+1]=name end
  end
  return out
end
-- Any Track Template can be split into per-track templates and stems.
function P.stems_eligible(it)
  return it~=nil and it.kind=='Track'
end
function P.file_size(path)
  local f=type(path)=='string' and io.open(path,'rb')
  if not f then return nil end
  local size=f:seek('end');f:close()
  return size
end
local function write(path,text)
  local f,err=io.open(path,'wb'); if not f then return nil,err end
  local ok,why=f:write(text);local closed,cerr=f:close()
  return ok and closed,why or cerr
end
-- ExecProcess parses argv itself: no shell is used. Reject literal quotes/newlines.
function P.quote(s) return Platform.quote(s) end
function P.enqueue(r,data,settings,it,options)
  if P.stems_eligible(it) then return P.enqueue_stems(r,data,settings,it,options) end
  if it.kind=='Action' then return nil,'Actions cannot produce an audio preview.' end
  if not P.exists(it.path) then return nil,'Template file is unavailable.' end
  local root=P.root(r,settings)
  -- Never silently redirect an unavailable external disk to another location.
  if root:match('^/Volumes/') then
    local volume=root:match('^(/Volumes/[^/]+)')
    if r.EnumerateSubdirectories('/Volumes',-1) then end
    local found=false;local n=0
    while true do local v=r.EnumerateSubdirectories('/Volumes',n);if not v then break end
      if '/Volumes/'..v==volume then found=true end;n=n+1 end
    if not found then return nil,'Preview SSD is unavailable: '..volume end
  end
  r.RecursiveCreateDirectory(root,0)
  local id=os.date('%Y%m%d-%H%M%S')..'-'..P.hash(it.key..tostring(r.time_precise()))
  local folder=data..'/jobs/'..id;r.RecursiveCreateDirectory(folder,0)
  local job={id=id,key=it.key,path=it.path,kind=it.kind,name=it.name,signature=P.signature(it),
    output=root..'/'..id..'_'..options.bpm..'bpm.wav',folder=folder,resource=r.GetResourcePath(),
    -- No tail: the preview ends with the last item.
    tail=0,bpm=options.bpm,note=options.note,bars=options.bars,mode=options.mode,source=options.source or ''}
  if job.kind=='FX' and not P.exists(job.source) then return nil,'Select input audio for the FX chain.' end
  assert(write(folder..'/job.json',json.encode(job)))
  return job
end
function P.enqueue_stems(r,data,settings,it,options)
  if not P.stems_eligible(it) then return nil,'Stems are available for Track Templates.' end
  if not P.exists(it.path) then return nil,'Template file is unavailable.' end
  local output=P.stems_folder(r,settings,it)
  r.RecursiveCreateDirectory(output,0)
  local id=os.date('%Y%m%d-%H%M%S')..'-'..P.hash(it.key..tostring(r.time_precise()))
  local folder=data..'/jobs/'..id;r.RecursiveCreateDirectory(folder,0)
  local job={id=id,key=it.key,path=it.path,kind=it.kind,name=it.name,signature=P.signature(it),
    stems=true,combined=true,preview=Platform.join(output,'Preview.wav'),
    output=output,folder=folder,resource=r.GetResourcePath(),
    tail=0,bpm=options.bpm,length=tonumber(options.length),
    note=options.note,bars=options.bars,mode=options.mode,source='',
    stems_exclude=P.stems_exclude(settings),bus_fx=settings.stems_bus_fx~=false,
    -- Files of the previous set that the new one no longer has: deleted or moved to old/.
    delete_old=settings.stems_delete_old==true,
    size=P.file_size(it.source_path or it.path) or 0,
    -- Relative media paths in the split templates are resolved against the original folder.
    template_dir=Platform.parent(it.source_path or it.path)}
  assert(write(folder..'/job.json',json.encode(job)))
  return job
end
-- Paths shared by the persistent worker (see worker.lua W.serve).
function P.worker_paths(job)
  local data=Platform.normalize(job.folder):match('^(.*)/jobs/[^/]+$') or Platform.parent(Platform.parent(job.folder))
  return {data=data,inbox=data..'/worker-inbox.txt',alive=data..'/worker-alive',quit=data..'/worker-quit',
    pid=data..'/worker.pid',script=data..'/worker-run.lua'}
end
-- A running worker beats every 0.5 s; a beat younger than 3 s means it can take the job.
function P.worker_alive(paths)
  local f=io.open(paths.alive,'rb');if not f then return false end
  local stamp=tonumber(f:read('*a'));f:close()
  return stamp~=nil and os.time()-stamp<=3
end
function P.stop_worker(r)
  local f=io.open(r.GetResourcePath()..'/ReaFinder/worker-quit','wb');if f then f:write('quit');f:close() end
end
function P.launch(r,job)
  local paths=P.worker_paths(job)
  job.worker_pid,job.worker_script=paths.pid,paths.script
  -- Hand the job over: tmp + rename, so the worker never reads half a path.
  local function hand_over()
    assert(write(paths.inbox..'.tmp',job.folder..'/job.json'))
    os.remove(paths.inbox)
    assert(os.rename(paths.inbox..'.tmp',paths.inbox))
  end
  if P.worker_alive(paths) then hand_over();return end
  os.remove(paths.quit)
  local resource=r.GetResourcePath()
  local config=resource..'/ReaFinder-worker.ini'
  -- Same resource directory for installed plugins; separate main preference file.
  -- Command-line -new and a generated empty RPP bypass project recovery/templates.
  -- A fresh copy of reaper.ini for every job: the worker looks and behaves like the main
  -- REAPER. An old copy kept the worker's own window layout and stale settings.
  local config_text=C.read(resource..'/reaper.ini') or '[REAPER]\n'
  -- The disposable render instance may have absent media. Keep its load non-modal.
  if config_text:match('[\r\n]pmfol=%d+') then
    config_text=config_text:gsub('([\r\n])pmfol=%d+','%1pmfol=0')
  else
    config_text=config_text:gsub('%[REAPER%]','[REAPER]\npmfol=0',1)
  end
  -- REAPER's render delay is off in the worker (0; -4 showed the Render Queue Delay question).
  -- worker.lua itself waits 4 seconds before the render. The main reaper.ini is not changed.
  for key,value in pairs({renderqdelay='0',projrenderqdelay='0'}) do
    if config_text:match('[\r\n]'..key..'=[%-%.%d]+') then
      config_text=config_text:gsub('([\r\n])'..key..'=[%-%.%d]+','%1'..key..'='..value)
    else config_text=config_text:gsub('%[REAPER%]','[REAPER]\n'..key..'='..value,1) end
  end
  -- -new must give an empty project. With the user's new-project template the worker got a
  -- second project (e.g. MAIN !.rpp with its own mp3 render settings) and rendered that one.
  config_text=config_text:gsub('([\r\n])newprojtmpl=[^\r\n]*','%1newprojtmpl=')
  -- The worker renders offline and needs no sound card. A shared ASIO driver is usually
  -- single-client: the worker took it and the main REAPER went silent. Windows: Dummy Audio.
  if Platform.windows(r) then
    if config_text:match('%[audioconfig%][^%[]-[\r\n]mode=%d+') then
      config_text=config_text:gsub('(%[audioconfig%][^%[]-[\r\n])mode=%d+','%1mode=5',1)
    else
      config_text=config_text..'\n[audioconfig]\nmode=5\n'
    end
  end
  assert(write(config,config_text))
  local script=paths.script
  assert(write(script,('dofile(%q).serve(%q)\n'):format(here..'worker.lua',paths.data)))
  hand_over()
  local exe=Platform.executable(r)
  local args={'-newinst','-noactivate','-nosplash','-new','-cfgfile',config,script}
  local launched,why=Platform.launch(r,exe,args,paths.pid,false)
  if not launched then error(why) end
end
-- A finished job folder (<data>/jobs/<id>) is removed: its files first, then the empty folder.
-- Any other path is refused.
function P.remove_job(r,job)
  local folder=type(job)=='table' and type(job.folder)=='string' and Platform.normalize(job.folder) or ''
  if not folder:match('/jobs/%d%d%d%d%d%d%d%d%-%d%d%d%d%d%d%-%x+$') then return false end
  local files,n={},0
  r.EnumerateFiles(folder,-1)
  while true do
    local file=r.EnumerateFiles(folder,n);if not file then break end
    files[#files+1]=Platform.join(folder,file);n=n+1
  end
  for _,file in ipairs(files) do os.remove(file) end
  return Platform.remove_dir(r,folder)
end
-- Job folders older than max_days that the queue no longer uses (failed jobs are kept that
-- long for their tab.log). At most `limit` folders per call, so a start never stalls.
function P.prune_jobs(r,data,queue,max_days,limit)
  local used={}
  if queue then
    if queue.active and queue.active.folder then used[Platform.normalize(queue.active.folder)]=true end
    for _,job in ipairs(queue.waiting or {}) do if job.folder then used[Platform.normalize(job.folder)]=true end end
  end
  local root=Platform.join(data,'jobs')
  local old,n=os.time()-(max_days or 7)*86400,0
  local doomed={}
  r.EnumerateSubdirectories(root,-1)
  while true do
    local name=r.EnumerateSubdirectories(root,n);if not name then break end
    local y,m,d=name:match('^(%d%d%d%d)(%d%d)(%d%d)%-%d%d%d%d%d%d%-%x+$')
    local folder=Platform.join(root,name)
    if y and not used[folder] and os.time({year=tonumber(y),month=tonumber(m),day=tonumber(d),hour=12})<old then
      doomed[#doomed+1]=folder
    end
    n=n+1
  end
  local removed=0
  for _,folder in ipairs(doomed) do
    if removed>=(limit or 20) then break end
    if P.remove_job(r,{folder=folder}) then removed=removed+1 end
  end
  return removed
end
-- Full arrangement bounds, including gaps. No tail unless one is passed.
function P.bounds(r,tail)
  local first,last=math.huge,-math.huge
  for n=0,r.CountMediaItems(0)-1 do
    local item=r.GetMediaItem(0,n)
    local pos=r.GetMediaItemInfo_Value(item,'D_POSITION')
    local len=r.GetMediaItemInfo_Value(item,'D_LENGTH')
    if len>0 then first=math.min(first,pos);last=math.max(last,pos+len) end
  end
  assert(last>first,'No non-empty media items to render')
  return first,last+math.max(0,math.min(30,tonumber(tail) or 0))
end
-- Transactional stem file operations shared by both platforms.
-- <template folder>/Stems/<template name>/ holds 'NN Track.RTrackTemplate', 'NN Track.wav'
-- and stems.json. The scanner skips Stems folders.
-- Two templates whose names match in the first 60 characters would share one folder: a
-- folder whose stems.json belongs to another template gets a stable suffix from the key.
-- Existing folders of their own template keep the plain name.
function P.stems_folder(r,settings,it)
  local name=Platform.safe_name(it.name)
  local cut=utf8.offset(name,61);if cut then name=name:sub(1,cut-1) end
  local parent=Platform.parent(it.source_path or it.path) or ''
  local folder=Platform.join(Platform.join(parent,'Stems'),name)
  local owner=P.read(Platform.join(folder,'stems.json'))
  if owner and owner.key and owner.key~=it.key then
    folder=folder..' '..P.hash(tostring(it.key))
  end
  return folder
end
function P.stems_manifest(r,settings,it)
  return Platform.join(P.stems_folder(r,settings,it),'stems.json')
end
local function stem_manifest(parent,folder,stems)
  local previous=P.read(Platform.join(folder,'stems.json')) or {}
  if previous.key and previous.key~=parent.key then return false,'Stem manifest belongs to another template' end
  -- Only key, signature and stems change; preview, size, bpm, duration and bounds stay.
  local manifest={}
  for k,v in pairs(previous) do manifest[k]=v end
  manifest.key=parent.key
  manifest.signature=parent.meta.stems_signature or previous.signature or ''
  manifest.stems=stems
  return C.save(Platform.join(folder,'stems.json'),manifest)
end
local function changed_stems(parent,stem,replacement)
  local out,found={},false
  for _,entry in ipairs(parent.meta.stems or {}) do
    if entry==stem or entry.path==stem.path then
      found=true
      if replacement then out[#out+1]=replacement end
    else out[#out+1]=entry end
  end
  return out,found
end
local function move_files(moves)
  local done={}
  for _,move in ipairs(moves) do
    if P.exists(move[2]) then
      for n=#done,1,-1 do os.rename(done[n][2],done[n][1]) end
      return false,'Destination already exists: '..move[2]
    end
    local ok,why=os.rename(move[1],move[2])
    if not ok then
      local rollback=true
      for n=#done,1,-1 do if not os.rename(done[n][2],done[n][1]) then rollback=false end end
      return false,tostring(why)..(rollback and '' or '; rollback incomplete: inspect stem folder')
    end
    done[#done+1]=move
  end
  return true
end
local function rollback(moves)
  local ok=true
  for n=#moves,1,-1 do if not os.rename(moves[n][2],moves[n][1]) then ok=false end end
  return ok and '' or '; rollback incomplete: inspect stem folder'
end
local function with_cache(old,new)
  local moves={{old,new}}
  for _,suffix in ipairs({'.wave.json','.wave.json.bak'}) do
    if P.exists(old..suffix) then moves[#moves+1]={old..suffix,new..suffix} end
  end
  return moves
end
-- Stems from an earlier layout (outside the new folder) are moved to <folder>/old/ or deleted,
-- together with their waveform caches, after a successful new split.
function P.retire_stems(r,stems,folder,delete)
  local old=Platform.join(folder,'old')
  for _,stem in ipairs(stems or {}) do
    local path=type(stem.path)=='string' and stem.path or ''
    if path~='' and Platform.parent(path)~=Platform.normalize(folder) then
      for _,file in ipairs({path,path..'.wave.json',path..'.wave.json.bak',stem.template}) do
        if type(file)=='string' and P.exists(file) then
          if delete then os.remove(file)
          else
            r.RecursiveCreateDirectory(old,0)
            local target=Platform.join(old,Platform.normalize(file):match('[^/]+$'))
            if not P.exists(target) then os.rename(file,target) end
          end
        end
      end
    end
  end
end
function P.rename_stem(parent,stem,name)
  if not Platform.valid_name(name) then return false,'Enter a valid file name for Windows and macOS.' end
  local folder=Platform.parent(stem.path)
  if not folder then return false,'Stem folder unavailable.' end
  local target=Platform.join(folder,name..'.wav')
  if target==stem.path then return true,'Name unchanged.' end
  local replacement={};for key,value in pairs(stem) do replacement[key]=value end
  replacement.name=name;replacement.path=target
  local stems,found=changed_stems(parent,stem,replacement)
  if not found then return false,'Stem is no longer in this template.' end
  local moves=with_cache(stem.path,target)
  if stem.template and P.exists(stem.template) then
    replacement.template=Platform.join(folder,name..'.RTrackTemplate')
    moves[#moves+1]={stem.template,replacement.template}
  end
  local moved,why=move_files(moves);if not moved then return false,'Rename failed: '..tostring(why) end
  local saved,err=stem_manifest(parent,folder,stems)
  if not saved then return false,'Manifest not saved: '..tostring(err)..rollback(moves) end
  parent.meta.stems=stems
  return true,'Renamed stem: '..name
end
function P.remove_stem(r,parent,stem)
  local folder=Platform.parent(stem.path)
  if not folder then return false,'Stem folder unavailable.' end
  local stems,found=changed_stems(parent,stem,nil)
  if not found then return false,'Stem is no longer in this template.' end
  -- Same-volume recovery works on both platforms and never permanently deletes audio.
  local token=os.date('%Y%m%d-%H%M%S')..'-'..P.hash(stem.path..tostring(r.time_precise()))
  local recovery=Platform.join(Platform.join(folder,'.ReaFinder-Removed'),token)
  r.RecursiveCreateDirectory(recovery,0)
  local target=Platform.join(recovery,Platform.normalize(stem.path):match('[^/]+$'))
  local saved,why=C.save(Platform.join(recovery,'restore.json'),{original=stem.path,
    key=parent.key,signature=parent.meta.stems_signature,stem=stem,removed_at=os.time()})
  if not saved then return false,'Cannot prepare recovery folder: '..tostring(why) end
  local moves=with_cache(stem.path,target)
  if stem.template and P.exists(stem.template) then
    moves[#moves+1]={stem.template,Platform.join(recovery,Platform.normalize(stem.template):match('[^/]+$'))}
  end
  local moved,err=move_files(moves);if not moved then return false,'Cannot move stem: '..tostring(err) end
  local updated,message=stem_manifest(parent,folder,stems)
  if not updated then return false,'Manifest not saved: '..tostring(message)..rollback(moves) end
  parent.meta.stems=stems
  return true,'Stem moved to recovery folder: '..recovery
end

return P
