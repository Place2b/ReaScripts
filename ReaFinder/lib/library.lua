-- @author Place2b
-- ReaFinder module. Library state: settings defaults, index scan, search results, selection, metadata save.
-- Loaded by ReaFinder.lua as dofile(...)(S). S is the shared context: state used by several
-- modules lives in S fields, values that never change are copied into locals below.
return function(S)
local H=S
local I,ctx,r,Browser,C,P,command,data,db,notice,player=S.I,S.ctx,S.r,S.Browser,S.C,S.P,S.command,S.data,S.db,S.notice,S.player
local read_only,settings=S.read_only,S.settings
for _,meta in pairs(db.items) do
  meta.preview_loop=false;meta.preview_loop_start=0;meta.preview_loop_end=0
end
settings.keys=type(settings.keys)=='table' and settings.keys or {}
local key_names={'UpArrow','DownArrow','Enter','Escape','F1','F2','F3','F4','F7','F8','F9','F10','F11','F12'}
local allowed={}; for _,k in ipairs(key_names) do allowed[k]=true end
local operations={'up','down','run','favorite','search','close'}
settings.keys.rescan=nil -- Refresh uses the Rescan button; F6 belongs to Media Explorer.
local used,valid={},true
for _,op in ipairs(operations) do
  local k=settings.keys[op] or C.defaults.keys[op]
  if not allowed[k] or used[k] then valid=false end
  settings.keys[op]=k; used[k]=true
end
if not valid then for op,k in pairs(C.defaults.keys) do settings.keys[op]=k end end
S.query,S.filter='','Track'
local mode='All'
settings.search_history=type(settings.search_history)=='table' and settings.search_history or {}
settings.language=settings.language=='ru' and 'ru' or 'en'
-- 1.12.7: Match BPM, Arrange sync and Repitch are removed from the UI and always off.
settings.match_tempo=false
settings.repitch=nil
settings.sync_preview=false
-- Row height zoom of the list (Ctrl + wheel): 1 = 30 px, 3 = 90 px.
settings.row_zoom=math.max(1,math.min(3,tonumber(settings.row_zoom) or 1))
settings.columns=type(settings.columns)=='table' and settings.columns or {}
settings.table_revision=tonumber(settings.table_revision) or 0
settings.wave_color_mode=settings.wave_color_mode=='amplitude' and 'amplitude' or 'spectral'
settings.custom_roots=type(settings.custom_roots)=='table' and settings.custom_roots or {}
settings.text_brightness=tonumber(settings.text_brightness) or 1
S.selected,S.items,S.results=0,{},{}
S.selected_keys,S.selection_anchor={},nil
S.columns_apply=true
S.scan,S.dirty,S.focus,S.scroll_to=true,true,true,true
S.results_need_sort=true
local tree_open={Track=true,FX=false,Project=false,Action=false}
S.visible_rows={}
S.rows_dirty=true
-- File existence is polled by many rows every frame; keep a short-lived cache.
local exists_cache={}
local function exists(path)
  if type(path)~='string' or path=='' then return false end
  local now=r.time_precise()
  local hit=exists_cache[path]
  if hit and now-hit[2]<1.5 then return hit[1] end
  local value=P.exists(path)
  exists_cache[path]={value,now}
  return value
end
local function forget_exists() exists_cache={} end
S.search_gen=0
S.running,S.settings_open=true,false
S.window_docked=false
S.status=notice or 'Type a name or folder. Track templates add new tracks.'
S.startup_dock_check_at=r.time_precise()+.35
local stems_open,stem_items={},{}
local tuner_cache={}
local selected_variants={}
-- Loop selection lives only for the session; C.save drops these keys from the file.
local TRANSIENT_META={preview_loop=true,preview_loop_start=true,preview_loop_end=true}
local function save()
  if read_only then return end
  local saved,err=C.save(data..'/metadata.json',db,TRANSIENT_META)
  if not saved then S.status='Metadata NOT saved: '..tostring(err) end
end
-- Template file size at split time vs now; read once per file per session (cleared on Rescan).
S.template_sizes={}
local function stems_outdated(it)
  local stored=it.meta.stems_size or 0
  if stored<=0 or #(it.meta.stems or {})==0 then return false end
  local path=it.source_path or it.path
  local size=S.template_sizes[path]
  if size==nil then size=P.file_size(path) or false;S.template_sizes[path]=size end
  return size~=false and size~=stored
end
local function rescan()
  -- Track Templates only for now: FX chains, projects and actions are not indexed.
  S.scan=C.scanner(r,db,command,{Track=true}); S.status='Scanning templates...'
  S.template_sizes={}
end
-- Picks up stems.json from <template folder>/Stems/<name>/ for templates without stems in
-- metadata (new install, moved metadata). A changed template is marked outdated, not dropped.
local function recover_stems()
  local recovered=false
  for _,it in ipairs(S.items) do
    if P.stems_eligible(it) and #(it.meta.stems or {})==0 then
      local path=P.stems_manifest(r,settings,it)
      if P.exists(path) then
        local manifest=P.read(path)
        if manifest and manifest.key==it.key and type(manifest.stems)=='table' and #manifest.stems>0 then
          local valid=true
          for _,stem in ipairs(manifest.stems) do
            if type(stem.path)~='string' or not P.exists(stem.path) then valid=false;break end
          end
          if valid then
            it.meta.stems=manifest.stems;it.meta.stems_signature=manifest.signature
            it.meta.stems_size=tonumber(manifest.size) or 0
            if manifest.preview and P.exists(manifest.preview) then
              it.meta.preview=manifest.preview;it.meta.preview_signature=manifest.signature
              it.meta.preview_bpm=manifest.bpm or 0;it.meta.preview_note=manifest.note
              it.meta.preview_duration=manifest.duration or 0;it.meta.preview_full=true
            end
            recovered=true;S.rows_dirty=true
          end
        end
      end
    end
  end
  if recovered then save() end
end
rescan()
local function toggle_favorite(item)
  if not item then return end
  item.meta.favorite=not item.meta.favorite; S.dirty=true; save()
end
local function favorite()
  local count=0
  for _ in pairs(S.selected_keys) do count=count+1 end
  if count==1 then
    local row=S.results[S.selected]
    toggle_favorite(row and row.item)
  end
end
local function rebuild()
  if not S.dirty then return end
  S.results=P.group_rows(C.search(S.items,S.query,'Track',mode))
  for _,row in ipairs(S.results) do
    if row.variants then
      for _,it in ipairs(row.variants) do if it.key==selected_variants[row.group] then row.item=it end end
    end
  end
  local found={}
  for n,row in ipairs(S.results) do
    if S.selected_keys[row.item.key] then found[row.item.key]=true;S.selected=n end
  end
  S.selected_keys=found
  if not next(found) then S.selected=0 end
  S.dirty=false;S.results_need_sort=true;S.rows_dirty=true
end
local function remember_query()
  local q=S.query:match('^%s*(.-)%s*$')
  if q=='' then return end
  local history=settings.search_history
  for n=#history,1,-1 do if history[n]==q then table.remove(history,n) end end
  table.insert(history,1,q)
  while #history>30 do table.remove(history) end
  save()
end
local function pressed(op,repeat_key)
  return I.GetKeyMods(ctx)==0 and I.IsKeyPressed(ctx,I['Key_'..settings.keys[op]],repeat_key or false)
end
local function selection_items()
  local out={}
  for _,row in ipairs(S.results) do if S.selected_keys[row.item.key] then out[#out+1]=row.item end end
  return out
end
-- A stem row is selected on its own: template selection is cleared, the bottom panel shows it.
function H.select_stem(stem_it)
  H.selected_stem=stem_it.path or (stem_it.meta and stem_it.meta.preview);H.selected_stem_item=stem_it
  S.selected_keys={};S.selected=0
end
local function select_row(n,extend,toggle)
  local it=S.results[n] and S.results[n].item
  if not it then return end
  H.selected_stem=nil;H.selected_stem_item=nil
  -- Ctrl-click adds or removes one template, the anchor moves to it.
  if toggle then
    if S.selected_keys[it.key] then S.selected_keys[it.key]=nil else S.selected_keys[it.key]=true end
    S.selection_anchor=it.key;S.selected=n
    return
  end
  local old=S.results[S.selected] and S.results[S.selected].item
  if old and old.key~=it.key then
    old.meta.preview_loop=false;old.meta.preview_loop_start=0;old.meta.preview_loop_end=0
    if player.item==old then player:update_loop() end
  end
  if extend and S.selection_anchor then S.selected_keys=Browser.range(S.results,S.visible_rows,S.selection_anchor,it.key)
  else S.selected_keys={[it.key]=true};S.selection_anchor=it.key end
  S.selected=n
end
S.key_names,S.operations,S.tree_open,S.exists,S.forget_exists=key_names,operations,tree_open,exists,forget_exists
S.stems_open,S.stem_items,S.tuner_cache,S.save,S.stems_outdated=stems_open,stem_items,tuner_cache,save,stems_outdated
S.rescan,S.recover_stems,S.toggle_favorite,S.favorite=rescan,recover_stems,toggle_favorite,favorite
S.rebuild,S.remember_query,S.pressed,S.selection_items=rebuild,remember_query,pressed,selection_items
S.select_row=select_row
end
