-- @author Place2b
-- ReaFinder module. Template list: search row, table of templates, folders and stems, tags, context menus.
-- Loaded by ReaFinder.lua as dofile(...)(S). S is the shared context: state used by several
-- modules lives in S fields, values that never change are copied into locals below.
return function(S)
local H=S
local I,ctx,r,Browser,C,ICON_CELL,ICON_TREE,P,Platform=S.I,S.ctx,S.r,S.Browser,S.C,S.ICON_CELL,S.ICON_TREE,S.P,S.Platform
local T,Tuner,VERSION,api,blend,cell_button,clipper=S.T,S.Tuner,S.VERSION,S.api,S.blend,S.cell_button,S.clipper
local draw_strip,exists,favorite,icon_button,icon_strip=S.draw_strip,S.exists,S.favorite,S.icon_button,S.icon_strip
local icons,inform,pressed,push_action,rebuild,remember_query=S.icons,S.inform,S.pressed,S.push_action,S.rebuild,S.remember_query
local request_run,save,select_row,selection_items,settings=S.request_run,S.save,S.select_row,S.selection_items,S.settings
local stem_items,stems_open,stems_outdated,theme,themed_button=S.stem_items,S.stems_open,S.stems_outdated,S.theme,S.themed_button
local tip,tip_ready,toggle_favorite,tree_open,tuner_cache=S.tip,S.tip_ready,S.toggle_favorite,S.tree_open,S.tuner_cache
local wave_cell,waveform=S.wave_cell,S.waveform
local descriptions={Track='Insert as new tracks',Project='Open template in NEW tab',FX='Append FX to ONE selected track',Action='Run Main action'}
local action_hints={
  Track='Insert this template as new tracks in the current project',
  Project='Open this project template in a new project tab',
  FX='Append this FX chain to the selected track',
  Action='Run this REAPER action',
}
local function context_single(targets,op)
  if #targets~=1 then inform(T('Select one file for this action.'));return end
  push_action{op=op,item=targets[1]}
end
-- Closes the track rows of every template; tree folders stay open.
function H.collapse_all_templates()
  for key in pairs(stems_open) do stems_open[key]=nil end
  if S.selected_stem_item then
    local parent
    for _,row in ipairs(S.visible_rows or {}) do
      if row.stem and row.stem.path==S.selected_stem then parent=row.parent;break end
    end
    S.selected_stem=nil;S.selected_stem_item=nil
    if parent then for n,row in ipairs(S.results) do if row.item==parent then select_row(n,false);break end end end
  end
  S.rows_dirty=true
end
local function file_context()
  if I.BeginPopupContextItem(ctx,'file_context') then
    local targets=selection_items()
    local can_preview=false
    local missing_preview=false
    local has_preview=false
    for _,it in ipairs(targets) do
      if it.kind~='Action' then can_preview=true;if not exists(it.meta.preview) then missing_preview=true end end
      if exists(it.meta.preview) then has_preview=true end
    end
    if I.MenuItem(ctx,T('Create Preview'),nil,false,missing_preview) then
      for _,it in ipairs(targets) do if it.kind~='Action' and not P.exists(it.meta.preview) then push_action{op='preview',item=it} end end
    end
    if I.MenuItem(ctx,T('Recreate Preview'),nil,false,has_preview) then
      for _,it in ipairs(targets) do if it.kind~='Action' and P.exists(it.meta.preview) then push_action{op='preview',item=it} end end
    end
    I.Separator(ctx)
    if I.MenuItem(ctx,T('Add to Favorites')) then
      for _,it in ipairs(targets) do it.meta.favorite=true end;S.dirty=true;save()
    end
    if I.MenuItem(ctx,T('Remove Favorites')) then
      for _,it in ipairs(targets) do it.meta.favorite=false end;S.dirty=true;save()
    end
    -- Collapse: hides the track rows (stems) of templates; folders stay as they are.
    local any_open=false
    for _,it in ipairs(targets) do if stems_open[it.key] then any_open=true end end
    if I.MenuItem(ctx,T('Collapse'),nil,false,any_open) then
      for _,it in ipairs(targets) do stems_open[it.key]=nil end
      S.rows_dirty=true
    end
    if I.MenuItem(ctx,T('Collapse all templates')) then H.collapse_all_templates() end
    I.Separator(ctx)
    if I.MenuItem(ctx,T('Add to Arrangement')) then
      local supported=#targets>0
      if #targets>1 then for _,it in ipairs(targets) do if it.kind~='Track' and it.kind~='FX' then supported=false end end end
      if supported then S.pending_batch=targets;S.pending_collapse=false
      else inform(T('Select one file for this action.')) end
    end
    I.Separator(ctx)
    if I.MenuItem(ctx,T('Attach File...'),nil,false,can_preview) then context_single(targets,'attach') end
    if I.MenuItem(ctx,T('Open Containing Folder'),nil,false,can_preview) then context_single(targets,'folder') end
    if I.MenuItem(ctx,T('Open Preview in Media Explorer'),nil,false,can_preview) then context_single(targets,'external') end
    if I.MenuItem(ctx,T('Copy path / ID')) then context_single(targets,'copy') end
    if I.MenuItem(ctx,T('Rename...'),nil,false,#targets==1 and targets[1].kind~='Action') then context_single(targets,'rename') end
    if I.MenuItem(ctx,T('Insert selected audio range'),nil,false,has_preview) then
      context_single(targets,'insert_audio_range')
    end
    I.EndPopup(ctx)
  end
end
-- Table columns in display order. label: header text and settings.columns key (do not rename);
-- id: ImGui user id, kept stable for sorting; sort: C.sort_rows key; hidden: off by default.
-- A new column is one entry here plus an `if col('key') then ... end` block in the row code.
local COLUMNS={
  {key='name',    label='Name',              id=1, width=0,   stretch=true,no_hide=true,sort='name'},
  {key='ssd',     label='SSD',               id=2, width=52,  hidden=true,sort='ssd'},
  {key='add',     label='Add to Arrangement',id=3, width=46,  hidden=true},
  {key='split',   label='Stems',             id=13,width=20,  fixed=true,header='+',icon='stems',header_icon='Stems Colomn'},
  {key='favorite',label='★',                 id=4, width=20,  fixed=true,sort='favorite',icon='star',tip='Favorites',header=''},
  {key='used',    label='Used',              id=5, width=40,  fixed=true,sort='usage',icon='used',header=''},
  {key='recent',  label='Recent',            id=6, width=112, sort='recent'},
  {key='wave',    label='Waveform',          id=8, width=145},
  {key='tone',    label='Key',               id=9, width=48,  hidden=true},
  {key='duration',label='Duration',          id=10,width=75,  hidden=true},
  {key='tags',    label='Custom Tags',       id=11,width=130, hidden=true},
  {key='date',    label='Date Added',        id=12,width=110, hidden=true},
}
local column_index,column_by_id={},{}
for n,c in ipairs(COLUMNS) do column_index[c.key]=n-1;column_by_id[c.id]=c end
local function col(key) return I.TableSetColumnIndex(ctx,column_index[key]) end
local function column_enabled(c)
  local explicit=settings.columns[c.label]
  return explicit==nil and not c.hidden or explicit==true
end
local function header_menu()
    if I.MenuItem(ctx,T('Reset Order')) then
      settings.table_revision=settings.table_revision+1;S.columns_apply=true;save()
    end
    if I.BeginMenu(ctx,T('Columns')) then
      for n,c in ipairs(COLUMNS) do
        if not c.no_hide then
          local enabled=column_enabled(c)
          if I.MenuItem(ctx,T(c.label)..'##column_'..n,nil,enabled) then
            settings.columns[c.label]=not enabled
            settings.table_revision=settings.table_revision+1
            S.columns_apply=true
            save()
          end
        end
      end
      I.EndMenu(ctx)
    end
end
local function build_visible_rows()
  local tree=Browser.tree(S.results,tree_open)
  local rows={}
  for _,row in ipairs(tree) do
    rows[#rows+1]=row
    if row.index then
      local it=S.results[row.index].item
      if stems_open[it.key] then
        for n,stem in ipairs(it.meta.stems or {}) do
          if exists(stem.path) then rows[#rows+1]={stem=stem,parent=it,stem_index=n,depth=(row.depth or 0)+1} end
        end
      end
    end
  end
  return rows
end
-- Gap between the table edge and the tree icons, and between icon and label.
local TREE_PAD,TREE_GAP=6,6
-- h: row height. Returns the space the icon takes, so the label starts after it.
-- Every icon gets the same slot: folder and template labels start at one x.
local function draw_tree_icon(x,y,depth,folder,is_open,h,has_stems,hovered)
  local slot=TREE_PAD+ICON_TREE+TREE_GAP
  x=math.floor(x+TREE_PAD+.5)
  local cy=math.floor(y+(h or 26)/2+.5)
  local draw=I.GetWindowDrawList(ctx)
  local color=theme.muted
  if folder then
    -- No arrow: the folder icon itself opens and closes the folder.
    -- RF_tree_folder.png: frame 1 closed, frame 2 hover and press, frame 3 open.
    local strip=icon_strip('tree_folder')
    if strip then
      draw_strip(draw,strip,x+ICON_TREE/2,cy,is_open and 2 or hovered and 1 or 0,nil,ICON_TREE)
      return slot
    end
    if icons.folder then
      I.DrawList_AddImage(draw,icons.folder,x,cy-7,x+18,cy+8,.16,.22,.84,.75,0xffffffff)
      return slot
    end
    I.DrawList_AddRectFilled(draw,x+2,y+9,x+10,y+12,blend(color,theme.bg,.24),2)
    I.DrawList_AddRectFilled(draw,x+1,y+12,x+18,y+22,blend(color,theme.bg,.55),2)
    I.DrawList_AddRect(draw,x+1,y+12,x+18,y+22,color,2,0,1.2)
    if is_open then I.DrawList_AddLine(draw,x+4,y+17,x+15,y+17,color,1.1) end
    return slot
  else
    -- Template strip: first frame no stems, second stems collapsed, third stems expanded.
    local strip=icon_strip('tree_file')
    if strip then
      local frame=has_stems and (is_open and 2 or 1) or 0
      draw_strip(draw,strip,x+ICON_TREE/2,cy,frame,nil,ICON_TREE)
      return slot
    end
    I.DrawList_AddRect(draw,x+2,y+4,x+14,y+19,color,2,0,1.2)
    I.DrawList_AddTriangleFilled(draw,x+9,y+4,x+14,y+4,x+14,y+9,blend(color,theme.bg,.35))
    I.DrawList_AddLine(draw,x+5,y+13,x+11,y+13,color,1.1)
    return slot
  end
end
local file_dates,fx_details={},{}
S.slow_call_used=false
local function created_date(path)
  if file_dates[path]~=nil then return file_dates[path] end
  -- js_ReaScriptAPI reads the date in-process; the shell fallback blocks the UI for ~0.3 s,
  -- so it runs for at most one file per frame.
  local date='—'
  if r.JS_File_Stat then
    local ok,_,_,_,_,created=pcall(r.JS_File_Stat,path) -- retval,size,accessed,modified,created
    local y,m,d=tostring(created or ''):match('^(%d%d%d%d)[%.%-](%d%d)[%.%-](%d%d)')
    if ok and y then date=y..'-'..m..'-'..d end
  elseif not S.slow_call_used then
    S.slow_call_used=true
    date=Platform.created_date(r,path)
  else return '…' end
  file_dates[path]=date
  return date
end
local function fx_plugins(path)
  if fx_details[path]~=nil then return fx_details[path] or T('No plugins found') end
  local names,seen={},{}
  local file=io.open(path,'rb')
  if file then
    local bytes=0
    for line in file:lines() do
      bytes=bytes+#line
      local kind,plugin=line:match('^%s*<([%u]+)%s+"([^"]+)"')
      if (kind=='VST' or kind=='AU' or kind=='JS' or kind=='CLAP') and plugin and not seen[plugin] then
        names[#names+1]=plugin;seen[plugin]=true
      end
      if #names>=30 or bytes>2*1024*1024 then break end
    end
    file:close()
  end
  fx_details[path]=#names>0 and table.concat(names,'\n') or false
  return fx_details[path] or T('No plugins found')
end
-- Small waveform fills its table cell edge to edge: the cell padding is skipped on the left,
-- right and top. The bottom keeps one padding so the row stays row_height tall.
-- Wide enough for the FOLDER tag in the small font.
local STEM_WAVE_INSET=44
-- Ctrl (Cmd) + wheel over the list: taller or lower rows. The row under the mouse stays in
-- place; SetScrollY here also overrides the normal wheel scroll of this frame.
function H.row_zoom_wheel(row_height)
  local mods=I.GetKeyMods(ctx)
  if not (mods==I.Mod_Ctrl or (I.Mod_Super and mods==I.Mod_Super)) then return end
  if not I.IsWindowHovered(ctx) then return end
  local wheel=I.GetMouseWheel(ctx)
  if wheel==0 then return end
  local zoom=math.max(1,math.min(3,settings.row_zoom*(wheel>0 and 1.15 or 1/1.15)^math.abs(wheel)))
  if math.abs(zoom-1)<.02 then zoom=1 end
  if zoom==settings.row_zoom then I.SetScrollY(ctx,I.GetScrollY(ctx));return end
  local _,wy=I.GetWindowPos(ctx)
  local _,my=I.GetMousePos(ctx)
  local offset=math.max(0,my-wy)
  local new_height=math.floor(30*zoom+.5)
  I.SetScrollY(ctx,math.max(0,(I.GetScrollY(ctx)+offset)*new_height/row_height-offset))
  settings.row_zoom=zoom;save()
end
-- Row state of the name cell (H.row_active, H.row_hovered), read at the end of the row by H.row_bg.
-- Whole-row background. Called at the end of a row: TableSetBgColor for the row applies to
-- every column, and the state is final there (a click in the waveform cell selects too).
function H.row_bg(chosen,active,hovered)
  if chosen or active then I.TableSetBgColor(ctx,I.TableBgTarget_RowBg1,theme.row_selection)
  elseif hovered then I.TableSetBgColor(ctx,I.TableBgTarget_RowBg1,theme.hover) end
end
-- Two-letter drum tag drawn left of a stem's waveform. First matching rule wins; words are
-- matched in the lower-case track name. No match: the first two letters of the name.
local DRUM_TAGS={
  -- Shorts and Kontakt tracks get no tag; ♥ and ★ mark plugin tracks (Phase Plant, Serum).
  {'',{'short','kontakt','контакт','Контакт'}},
  {'PP',{'♥'}},
  {'SRM',{'★','☆','⭐'}},
  {'DB',{'drum buzz','drumbuzz','buzz'}},
  {'BR',{'break','brk'}},
  {'KD',{'kick','%f[%w]kd%f[%W]','%f[%w]bd%f[%W]','bassdrum','bass drum'}},
  {'SD',{'snare','%f[%w]sd%f[%W]','%f[%w]snr%f[%W]'}},
  {'HH',{'%f[%w]hh%f[%W]','hihat','hi%-hat','hi hat','%f[%w]hats?%f[%W]'}},
  {'CL',{'clap'}},
  {'RD',{'%f[%w]ride'}},
  {'CM',{'cymbal','%f[%w]cym','crash','china','splash','%f[%w]oh%f[%W]','overhead'}},
  {'TM',{'tambourine','tamburine','tamb'}},
  {'TT',{'%f[%w]toms?%f[%W]'}},
  {'SH',{'shaker'}},
  {'PC',{'perc','%f[%w]prc'}},
  -- Cyrillic letters are not lower-cased by Lua: both cases are listed.
  {'SB',{'%f[%w]sub','саб','Саб','САБ'}},
  {'BS',{'bass','бас','Бас','БАС'}},
}
-- Folder stem: stems.json 'folder' (1.11.9+), else the first ISBUS of its track template.
function H.stem_is_folder(stem)
  if stem.folder~=nil then return stem.folder end
  H.folder_cache=H.folder_cache or {}
  local key=stem.template or stem.path
  if H.folder_cache[key]==nil then
    local value=false
    local f=stem.template and io.open(stem.template,'rb')
    if f then
      local head=f:read(16384) or '';f:close()
      value=head:match('ISBUS%s+1%s+1')~=nil and head:find('ISBUS',1,true)==head:find('ISBUS 1 1',1,true)
    end
    H.folder_cache[key]=value
  end
  return H.folder_cache[key]
end
function H.drum_tag(name,folder)
  if folder then return 'FOLDER' end
  local text=(name or ''):lower():gsub('^%d+[%s%.%-_]*','')
  -- A default name ('Track', 'Track 5', 'Трек') gets no tag.
  if text:match('^%s*track%s*%d*%s*$') or text:match('^%s*трек%s*%d*%s*$') or text:match('^%s*$') then return '' end
  for _,rule in ipairs(DRUM_TAGS) do
    for _,pattern in ipairs(rule[2]) do
      if text:find(pattern) then return rule[1] end
    end
  end
  local letters=text:gsub('[^%a]','')
  return letters:sub(1,2):upper()
end
local function main_ui()
  I.PushStyleVar(ctx,I.StyleVar_FramePadding,4,4)
  local control_size=I.GetFrameHeight(ctx)
  -- Settings: the left panel opens only with it. While it is open the gear and Rescan are
  -- drawn above the panel by lib/window.lua, so the gear does not move.
  if not S.settings_open then
    if icon_button('settings','settings',control_size,false) then S.settings_open=true end
    tip(T('Settings')..' · ReaFinder '..VERSION)
    I.SameLine(ctx,0,4)
  end
  if icon_button('search_history','down',control_size) then I.OpenPopup(ctx,'recent_searches') end
  tip(T('Recent searches'))
  -- The list opens under the button and leaves it visible.
  local hx1=I.GetItemRectMin(ctx)
  local _,hy2=I.GetItemRectMax(ctx)
  I.SetNextWindowPos(ctx,hx1,hy2+4,I.Cond_Appearing)
  if I.BeginPopup(ctx,'recent_searches') then
    for _,old in ipairs(settings.search_history) do
      if I.Selectable(ctx,old) then S.query=old;S.dirty=true;S.scroll_to=true;S.focus=true end
    end
    I.EndPopup(ctx)
  end
  -- Search field right after its Recent searches arrow, up to the right edge.
  I.SameLine(ctx,0,4)
  if S.focus then I.SetKeyboardFocusHere(ctx);S.focus=false end
  I.SetNextItemWidth(ctx,math.max(80,I.GetContentRegionAvail(ctx)))
  local changed
  local previous_query=S.query
  -- The left end of the field holds the clear button (circle with a cross): text starts after it.
  I.PushStyleVar(ctx,I.StyleVar_FramePadding,control_size,4)
  if I.SetNextItemAllowOverlap then I.SetNextItemAllowOverlap(ctx) end
  changed,S.query=I.InputTextWithHint(ctx,'##search'..S.search_gen,T('Search name, folder or tags...'),S.query)
  I.PopStyleVar(ctx)
  local search_active=I.IsItemActive(ctx)
  if S.query~='' then
    local fx1,fy1=I.GetItemRectMin(ctx)
    local _,fy2=I.GetItemRectMax(ctx)
    local after_x,after_y=I.GetCursorScreenPos(ctx)
    I.SetCursorScreenPos(ctx,fx1,fy1)
    local clear=I.InvisibleButton(ctx,'##clear_search',control_size,fy2-fy1)
    local hovered,held=I.IsItemHovered(ctx),I.IsItemActive(ctx)
    local cx,cy=fx1+control_size/2,(fy1+fy2)/2
    local draw=I.GetWindowDrawList(ctx)
    -- Images/RF_search.png: strip normal / hover / pressed (1.12.16). Without it, a drawn circle.
    local search_icon=icon_strip('search')
    if search_icon then
      draw_strip(draw,search_icon,cx,cy,held and 2 or hovered and 1 or 0,nil,ICON_CELL)
    else
      I.DrawList_AddCircleFilled(draw,cx,cy,6.5,hovered and theme.text or theme.muted,20)
      I.DrawList_AddLine(draw,cx-2.6,cy-2.6,cx+2.6,cy+2.6,theme.bg,1.6)
      I.DrawList_AddLine(draw,cx+2.6,cy-2.6,cx-2.6,cy+2.6,theme.bg,1.6)
    end
    tip(T('Clear search'))
    I.SetCursorScreenPos(ctx,after_x,after_y)
    if clear then
      S.query='';changed=true;search_active=false;S.search_gen=S.search_gen+1;S.focus=true
    end
  end
  local shift_space=I.GetKeyMods(ctx)==I.Mod_Shift and I.IsKeyPressed(ctx,I.Key_Space,false)
  local space_consumed=false
  if shift_space and search_active then
    space_consumed=true
    -- Shift+Space is the preview shortcut: drop the typed space and leave the field.
    S.query=previous_query;changed=false;search_active=false;S.search_gen=S.search_gen+1
  end
  if search_active and I.IsKeyPressed(ctx,I.Key_Enter,false) then remember_query() end
  if I.IsItemDeactivatedAfterEdit(ctx) then remember_query() end
  if changed then S.dirty=true;S.scroll_to=true end
  rebuild()
  if S.rows_dirty then S.visible_rows=build_visible_rows();S.rows_dirty=false end
  local focused=I.IsWindowFocused(ctx,I.FocusedFlags_RootAndChildWindows)
  -- Keep Shift+key chords inside ReaFinder: REAPER's own Shift+Space would start Arrange.
  if focused and (I.GetKeyMods(ctx)&I.Mod_Shift)~=0 and api('SetNextFrameWantCaptureKeyboard') then
    I.SetNextFrameWantCaptureKeyboard(ctx,true)
  end
  if focused and shift_space and (space_consumed or not I.IsAnyItemActive(ctx)) then
    local targets=selection_items()
    if #targets==1 and targets[1].kind~='Action' then
      push_action{op='play',item=targets[1],toggle=true,sync=false}
    end
  end
  if focused and (search_active or not I.IsAnyItemActive(ctx)) then
    local direction=pressed('up',true) and -1 or pressed('down',true) and 1 or 0
    if direction~=0 then
      local indexes={};local current=0
      for _,v in ipairs(S.visible_rows) do if v.index then indexes[#indexes+1]=v.index;if v.index==S.selected then current=#indexes end end end
      local at=math.max(1,math.min(#indexes,current+direction))
      if indexes[at] and indexes[at]~=S.selected then
        select_row(indexes[at],false);S.scroll_to=true
        -- Up/Down plays the newly selected template from its cue point, if it has a preview.
        local it=S.results[indexes[at]].item
        if it.kind~='Action' and exists(it.meta.preview) then
          it.meta.preview_loop=false
          push_action{op='play',item=it,toggle=false,sync=false}
        end
      elseif indexes[at] then select_row(indexes[at],false);S.scroll_to=true end
    end
    if pressed('search') then S.focus=true end
    -- Ctrl+A (Cmd+A): select every template in the list, e.g. to create previews for all.
    if not search_active and (I.GetKeyMods(ctx)==I.Mod_Ctrl or (I.Mod_Super and I.GetKeyMods(ctx)==I.Mod_Super))
      and I.IsKeyPressed(ctx,I.Key_A,false) then
      S.selected_keys={};H.selected_stem=nil;H.selected_stem_item=nil
      for _,row in ipairs(S.results) do if row.item.kind~='Action' then S.selected_keys[row.item.key]=true end end
    end
    if pressed('favorite') then favorite() end
    if pressed('close') then
      -- First Escape clears the search, the next one closes ReaFinder.
      if S.query~='' then S.query='';S.dirty=true;S.search_gen=S.search_gen+1 else H.close_window() end
    end
    if (I.GetKeyMods(ctx)==0 or I.GetKeyMods(ctx)==I.Mod_Shift) and
      (I.IsKeyPressed(ctx,I['Key_'..settings.keys.run],false) or
      (settings.keys.run=='Enter' and I.IsKeyPressed(ctx,I.Key_KeypadEnter,false))) then
      local targets=selection_items()
      if #targets==1 then request_run(targets[1]) end
    end
  end
  -- ReaFinder lists Track Templates only for now: no type and mode switches.
  I.PopStyleVar(ctx)
  local targets=selection_items()
  local detail=#targets==1 and targets[1] or (#targets==0 and H.selected_stem_item) or nil
  -- 1.12.8 (test): the bottom panel (large wave, volume, tuner, pitch, tags) is switched off,
  -- the list takes the whole window. Set panel_height back to 80 and restore the block at the
  -- end of main_ui to bring it back.
  local panel_height=0
  local result_height=math.max(80,I.GetWindowHeight(ctx)-I.GetCursorPosY(ctx)-panel_height-8)
  I.PushStyleVar(ctx,I.StyleVar_WindowPadding,0,0)
  I.PushStyleColor(ctx,I.Col_ChildBg,theme.list)
  local results_visible=I.BeginChild(ctx,'results',0,result_height,0)
  -- Zero padding is only for the child itself; popups and tooltips opened inside need normal padding.
  I.PopStyleVar(ctx)
  if results_visible then
    -- Ctrl + wheel changes settings.row_zoom: 30 px (minimum) up to 90 px rows.
    local row_height=math.floor(30*settings.row_zoom+.5)
    if S.scroll_to and S.selected>0 then
      local display_index
      for n,row in ipairs(S.visible_rows) do if row.index==S.selected then display_index=n;break end end
      if display_index then
        local y=(display_index-1)*row_height;local top=I.GetScrollY(ctx)
        local _,h=I.GetContentRegionAvail(ctx)
        if y<top then I.SetScrollY(ctx,y) elseif y+row_height>top+h then I.SetScrollY(ctx,math.max(0,y+row_height-h)) end
      end
      S.scroll_to=false
    end
    local flags=I.TableFlags_RowBg | I.TableFlags_SizingStretchProp | I.TableFlags_Sortable |
      I.TableFlags_SortTristate | I.TableFlags_Reorderable | I.TableFlags_Resizable | I.TableFlags_Hideable |
      I.TableFlags_BordersInnerV | I.TableFlags_ScrollY
    local _,table_h=I.GetContentRegionAvail(ctx)
    if I.BeginTable(ctx,'template_rows_v20_'..settings.table_revision,#COLUMNS,flags,0,table_h) then
      H.row_zoom_wheel(row_height)
      for n,c in ipairs(COLUMNS) do
        local f=c.stretch and I.TableColumnFlags_WidthStretch or I.TableColumnFlags_WidthFixed
        f=f | (c.sort and I.TableColumnFlags_PreferSortDescending or I.TableColumnFlags_NoSort)
        if c.no_hide then f=f|I.TableColumnFlags_NoHide end
        if c.fixed then f=f|I.TableColumnFlags_NoResize end
        I.TableSetupColumn(ctx,T(c.label),f,c.width,c.id)
        if S.columns_apply and not c.no_hide then I.TableSetColumnEnabled(ctx,n-1,column_enabled(c)) end
      end
      S.columns_apply=false
      I.TableSetupScrollFreeze(ctx,0,1)
      I.TableNextRow(ctx,I.TableRowFlags_Headers)
      for n,c in ipairs(COLUMNS) do
        if I.TableSetColumnIndex(ctx,n-1) then
          if c.fixed then
            -- Short columns: label centred over the cell.
            I.TableHeader(ctx,'##header_'..c.key)
            local x1,y1=I.GetItemRectMin(ctx)
            local x2,y2=I.GetItemRectMax(ctx)
            -- Header icon: Images/RF_<header_icon>.png, else the cells' Images/RF_<icon>.png.
            local strip=(c.header_icon and icon_strip(c.header_icon)) or (c.icon and icon_strip(c.icon))
            if strip then draw_strip(I.GetWindowDrawList(ctx),strip,(x1+x2)/2,(y1+y2)/2,0,nil,ICON_CELL)
            else
              local label=c.header or T(c.label)
              local tw,th=I.CalcTextSize(ctx,label)
              I.DrawList_AddText(I.GetWindowDrawList(ctx),(x1+x2-tw)/2,(y1+y2-th)/2,theme.text,label)
            end
            if c.header or c.icon then tip(T(c.tip or c.label)) end
          else I.TableHeader(ctx,T(c.label)) end
          if I.BeginPopupContextItem(ctx,'column_menu_'..n) then
            header_menu()
            I.EndPopup(ctx)
          end
        end
      end
      local sort_changed,has_sort=I.TableNeedSort(ctx)
      if has_sort and (sort_changed or S.results_need_sort) then
        local ok,_,column_id,direction=I.TableGetColumnSortSpecs(ctx,0)
        local sort_column=ok and column_by_id[column_id]
        if sort_column and sort_column.sort then
          local key=S.results[S.selected] and S.results[S.selected].item.key
          C.sort_rows(S.results,sort_column.sort,direction==I.SortDirection_Ascending)
          if key then for n,row in ipairs(S.results) do if row.item.key==key then S.selected=n;break end end end
        end
      end
      if S.results_need_sort or sort_changed then S.rows_dirty=true end
      S.results_need_sort=false
      if S.rows_dirty then S.visible_rows=build_visible_rows();S.rows_dirty=false end
      I.ListClipper_Begin(clipper,#S.visible_rows,row_height)
      while I.ListClipper_Step(clipper) do
        local first,last=I.ListClipper_GetDisplayRange(clipper)
        for n=first+1,last do
          local visible=S.visible_rows[n];local folder=visible.folder
          if visible.stem then
            local stem,parent=visible.stem,visible.parent
            local stem_it=stem_items[stem.path]
            if not stem_it then
              stem_it={key='stem:'..stem.path,kind='Stem',name=stem.name,path=stem.path,
                meta={}}
              stem_items[stem.path]=stem_it
            end
            -- Refreshed every frame: a split again replaces stems under the same paths, and a
            -- cached row must not keep the old tempo or miss the new track template.
            stem_it.name=stem.name
            stem_it.meta.preview=stem.path
            stem_it.meta.preview_bpm=tonumber(stem.bpm) or parent.meta.preview_bpm or 0
            stem_it.meta.preview_duration=parent.meta.preview_duration or 0
            -- The per-track template inserts the track itself, without render.
            if stem.template and exists(stem.template) then
              if not stem_it.template_item or stem_it.template_item.path~=stem.template then
                stem_it.template_item={key='stemtpl:'..stem.template,kind='Track',name=stem.name,path=stem.template,
                  meta={usage=0,last_used=0}}
              end
            else stem_it.template_item=nil end
            I.PushID(ctx,stem.path);I.TableNextRow(ctx,0,row_height)
            H.row_active,H.row_hovered=false,false
            if col('name') then
              I.SetCursorPosX(ctx,I.GetCursorPosX(ctx)+(visible.depth or 0)*15+19+TREE_PAD)
              local stem_name=(stem.index and ('%02d '):format(stem.index) or '')..(stem.name or stem.path:match('[^/]+$'))
              I.PushStyleVar(ctx,I.StyleVar_SelectableTextAlign,0,.5)
              -- Images/RF_tree_stem.png replaces the note sign when present.
              local stem_icon=icon_strip('tree_stem')
              local stem_chosen=H.selected_stem_item==stem_it or (H.selected_stem~=nil and H.selected_stem==stem_it.path)
              -- Same look as a template row: selection colour on the whole row, the name drawn
              -- by hand on top in the selected text colour.
              -- The Selectable draws nothing itself: the whole row is coloured by H.row_bg below,
              -- so a press never shows a short highlight over the name cell only.
              I.PushStyleColor(ctx,I.Col_Header,0)
              I.PushStyleColor(ctx,I.Col_HeaderHovered,0)
              I.PushStyleColor(ctx,I.Col_HeaderActive,0)
              local name_x,name_y=I.GetCursorScreenPos(ctx)
              local stem_clicked=I.Selectable(ctx,'##stem',stem_chosen,I.SelectableFlags_AllowDoubleClick,0,row_height-4)
              I.PopStyleColor(ctx,3)
              H.row_active,H.row_hovered=I.IsItemActive(ctx),I.IsItemHovered(ctx)
              I.PopStyleVar(ctx)
              -- Select before drawing the name, and draw it in the selected colour while the
              -- button is held: the row background is the selection colour from the press on.
              if stem_clicked then H.select_stem(stem_it);stem_chosen=true end
              I.DrawList_AddText(I.GetWindowDrawList(ctx),name_x+(stem_icon and ICON_TREE+TREE_GAP or 0),
                name_y+(row_height-4-I.GetTextLineHeight(ctx))/2,(stem_chosen or I.IsItemActive(ctx)) and theme.selected_text or theme.text,
                (stem_icon and '' or '♪ ')..stem_name)
              -- Right click selects the row first, so the menu belongs to a visible selection.
              if I.IsItemHovered(ctx,I.HoveredFlags_AllowWhenBlockedByPopup) and I.IsMouseClicked(ctx,1) then H.select_stem(stem_it) end
              if stem_icon then
                local sx,sy=I.GetItemRectMin(ctx)
                local _,sy2=I.GetItemRectMax(ctx)
                draw_strip(I.GetWindowDrawList(ctx),stem_icon,sx+ICON_TREE/2,(sy+sy2)/2,0,nil,ICON_TREE)
              end
              if stem_clicked and I.IsMouseDoubleClicked(ctx,0) then
                if stem_it.template_item then request_run(stem_it.template_item)
                else push_action{op='insert_audio_range',item=stem_it} end
              end
              if I.IsItemHovered(ctx) and I.IsMouseClicked(ctx,0) and r.GetMousePosition then
                local mx,my=r.GetMousePosition();S.stem_press={item=stem_it,x=mx,y=my,template_drag=true}
              end
              if I.BeginPopupContextItem(ctx,'stem_context') then
                if stem_it.template_item and I.MenuItem(ctx,T('Insert track (no render)')) then request_run(stem_it.template_item) end
                if I.MenuItem(ctx,T('Insert audio')) then push_action{op='insert_audio_range',item=stem_it} end
                I.Separator(ctx)
                if I.MenuItem(ctx,T('Rename...')) then push_action{op='rename_stem',stem=stem,parent=parent} end
                if I.MenuItem(ctx,T('Open in Media Explorer')) then push_action{op='external',item=stem_it} end
                if I.MenuItem(ctx,T('Normalize')) then push_action{op='normalize_stem',stem=stem,parent=parent} end
                if I.MenuItem(ctx,T('Delete')) then push_action{op='delete_stem',stem=stem,parent=parent} end
                I.Separator(ctx)
                if I.MenuItem(ctx,T('Collapse')) then
                  stems_open[parent.key]=nil;S.rows_dirty=true
                  -- The stem row disappears: its parent template becomes the selection.
                  for n,row in ipairs(S.results) do if row.item==parent then select_row(n,false);break end end
                end
                if I.MenuItem(ctx,T('Collapse all templates')) then H.collapse_all_templates() end
                I.EndPopup(ctx)
              end
            end
            if col('wave') then
              -- Track rows start further right than the template row, as a sub-level; the
              -- inset holds the two-letter drum tag (KD, SD, HH...).
              local tx,ty=I.GetCursorScreenPos(ctx)
              local pad_x=I.GetStyleVar(ctx,I.StyleVar_CellPadding)
              local tag=H.drum_tag(stem.name or stem.path:match('[^/\\]+$'),H.stem_is_folder(stem))
              local folder_icon=tag=='FOLDER' and icon_strip('tree_folder_open')
              if folder_icon then
                -- Folder track: Images/RF_tree_folder_open.png, first frame, instead of the word.
                draw_strip(I.GetWindowDrawList(ctx),folder_icon,math.floor(tx-pad_x+4+ICON_TREE/2),math.floor(ty+row_height/2-2),0,nil,ICON_TREE)
              elseif #tag>2 then
                -- Long tags (SRM, FOLDER without its icon) in a smaller font, to fit the tag column.
                local size=math.max(8,math.floor(I.GetFontSize(ctx)*.75))
                I.DrawList_AddTextEx(I.GetWindowDrawList(ctx),I.GetFont(ctx),size,math.floor(tx-pad_x+4),math.floor(ty+(row_height-size)/2-2),theme.muted,tag)
              else
                local _,th=I.CalcTextSize(ctx,tag)
                I.DrawList_AddText(I.GetWindowDrawList(ctx),math.floor(tx-pad_x+6),math.floor(ty+(row_height-th)/2-2),theme.muted,tag)
              end
              -- The tag column: click plays this stem from the start.
              local _,pad_y=I.GetStyleVar(ctx,I.StyleVar_CellPadding)
              I.SetCursorScreenPos(ctx,tx-pad_x,ty-pad_y)
              if I.InvisibleButton(ctx,'##stem_start',STEM_WAVE_INSET,row_height-pad_y) then
                H.select_stem(stem_it)
                local sm=stem_it.meta
                sm.preview_loop=false;sm.preview_loop_start=0;sm.preview_loop_end=0
                push_action{op='play',item=stem_it,toggle=false,sync=false,position=0}
              end
              tip(T('Play from the start'))
              I.SetCursorScreenPos(ctx,tx,ty)
              wave_cell(stem_it,row_height,STEM_WAVE_INSET)
            end
            H.row_bg(H.selected_stem_item==stem_it or (H.selected_stem~=nil and H.selected_stem==stem_it.path),H.row_active,H.row_hovered)
            I.PopID(ctx)
          elseif folder then
            I.PushID(ctx,folder.key);I.TableNextRow(ctx,0,row_height)
            if col('name') then
              local label=({Track=T('Templates'),FX='FX',Project=T('Projects'),Action=T('Actions')})[folder.kind]
              if folder.key~=folder.kind then label=T(folder.name) end -- only a root row shows its kind
              I.SetCursorPosX(ctx,I.GetCursorPosX(ctx)+visible.depth*15)
              local x,y=I.GetCursorScreenPos(ctx)
              -- Opens and closes on double click or on the arrow; middle click opens it on disk.
              I.PushStyleColor(ctx,I.Col_Header,0)
              I.PushStyleColor(ctx,I.Col_HeaderHovered,0)
              I.PushStyleColor(ctx,I.Col_HeaderActive,0)
              local folder_clicked=I.Selectable(ctx,'##folder',false,I.SelectableFlags_AllowDoubleClick,0,row_height-4)
              I.PopStyleColor(ctx,3)
              -- Hover colours the whole row, like the selection of template rows.
              H.row_bg(false,false,I.IsItemHovered(ctx) or I.IsItemActive(ctx))
              if folder_clicked then
                local on_icon=I.GetMousePos(ctx)<x+TREE_PAD+ICON_TREE+TREE_GAP
                if on_icon or I.IsMouseDoubleClicked(ctx,0) then
                  tree_open[folder.key]=not tree_open[folder.key];S.rows_dirty=true
                  S.selected_keys={};S.selected=0
                  if folder.key==folder.kind then S.filter=folder.kind end
                end
              end
              local folder_hovered=I.IsItemHovered(ctx) or I.IsItemActive(ctx)
              if folder.dir and I.IsItemHovered(ctx) and I.IsMouseClicked(ctx,2) then
                push_action{op='open_dir',path=folder.dir}
              end
              if folder.dir then tip(T('Icon or double click: open or close. Middle click: open in Explorer.')) end
              if I.BeginPopupContextItem(ctx,'folder_context') then
                local prefix=folder.key..'/'
                local function set_open(match,value)
                  for key in pairs(tree_open) do
                    if key:find('/',1,true) and match(key) then tree_open[key]=value end
                  end
                  S.rows_dirty=true
                end
                if folder.dir then
                  if I.MenuItem(ctx,T('Open in Explorer')) then push_action{op='open_dir',path=folder.dir} end
                  I.Separator(ctx)
                end
                if I.MenuItem(ctx,T('Collapse all')) then set_open(function() return true end,false) end
                if I.MenuItem(ctx,T('Collapse subfolders')) then
                  set_open(function(key) return key:sub(1,#prefix)==prefix end,false)
                end
                if I.MenuItem(ctx,T('Expand subfolders')) then
                  tree_open[folder.key]=true
                  set_open(function(key) return key:sub(1,#prefix)==prefix end,true)
                end
                I.EndPopup(ctx)
              end
              local icon_w=draw_tree_icon(x,y,visible.depth,true,tree_open[folder.key],row_height-4,nil,folder_hovered)
              I.DrawList_AddText(I.GetWindowDrawList(ctx),x+icon_w,y+(row_height-4-I.GetTextLineHeight(ctx))/2,theme.text,label)
            end
            I.PopID(ctx)
          else
            local index=visible.index;local it=S.results[index].item
            I.PushID(ctx,it.key);I.TableNextRow(ctx,0,row_height)
            H.row_active,H.row_hovered=false,false
            if col('name') then
              I.SetCursorPosX(ctx,I.GetCursorPosX(ctx)+visible.depth*15)
              local x,y=I.GetCursorScreenPos(ctx)
              local label=S.results[index].group or it.name
              local chosen=S.selected_keys[it.key]==true
              -- Selection, press and hover colour the whole row (H.row_bg), not the name cell only.
              I.PushStyleColor(ctx,I.Col_Header,0)
              I.PushStyleColor(ctx,I.Col_HeaderHovered,0)
              I.PushStyleColor(ctx,I.Col_HeaderActive,0)
              I.PushStyleColor(ctx,I.Col_Text,chosen and theme.selected_text or theme.text)
              -- A template with split tracks opens like a folder: click on its file icon.
              local has_tracks=P.stems_eligible(it) and #(it.meta.stems or {})>0
              local mx,my=I.GetMousePos(ctx)
              if I.Selectable(ctx,'##row',chosen,I.SelectableFlags_AllowDoubleClick,0,row_height-4) then
                if has_tracks and mx<x+TREE_PAD+ICON_TREE+TREE_GAP then stems_open[it.key]=not stems_open[it.key];S.rows_dirty=true
                else
                  local mods=I.GetKeyMods(ctx)
                  select_row(index,(mods&I.Mod_Shift)~=0,(mods&(I.Mod_Ctrl|(I.Mod_Super or 0)))~=0)
                  if I.IsMouseDoubleClicked(ctx,0) then request_run(it) end
                end
              end
              chosen=S.selected_keys[it.key]==true or I.IsItemActive(ctx)
              H.row_active,H.row_hovered=I.IsItemActive(ctx),I.IsItemHovered(ctx)
              if it.kind~='Action' and I.IsItemHovered(ctx) and I.IsMouseClicked(ctx,0) and r.GetMousePosition then
                local mx,my=r.GetMousePosition();S.row_press={item=it,x=mx,y=my}
              end
              I.PopStyleColor(ctx,4)
              -- Templates always use the file strip; only expansion selects the third frame.
              local icon_w=draw_tree_icon(x,y,visible.depth,false,has_tracks and stems_open[it.key],row_height-4,has_tracks)
              I.DrawList_AddText(I.GetWindowDrawList(ctx),x+icon_w,y+(row_height-4-I.GetTextLineHeight(ctx))/2,chosen and theme.selected_text or theme.text,label)
              -- Right click selects the row (also while another context menu is still open), so
              -- the menu always belongs to the highlighted row.
              if I.IsItemHovered(ctx,I.HoveredFlags_AllowWhenBlockedByPopup) and I.IsMouseClicked(ctx,1)
                and (not S.selected_keys[it.key] or H.selected_stem_item) then select_row(index,false) end
              file_context()
              if tip_ready() and I.BeginTooltip(ctx) then
                local details=it.kind=='FX' and ('\n'..fx_plugins(it.source_path or it.path)) or ''
                I.PushTextWrapPos(ctx,I.GetFontSize(ctx)*32)
                I.Text(ctx,T(it.kind)..' · '..T('Double-click to use. Shift: collapse inserted folders.')..details)
                I.PopTextWrapPos(ctx)
                I.EndTooltip(ctx)
              end
            end
            if col('ssd') then
              themed_button(it.cached and 'SSD##status' or '--##status',42,24,it.cached)
              tip(T(it.cached and 'Ready on PROD SSD' or 'Using original template; no SSD copy'))
            end
            if col('split') and P.stems_eligible(it) then
              -- + no split yet, ♪ tracks and stems ready, ! the template changed since the split.
              local count=#(it.meta.stems or {})
              local outdated=stems_outdated(it)
              local label=count==0 and '+' or outdated and '!' or '♪'
              if cell_button('split',label,row_height-4,outdated and theme.accent or theme.muted,count==0 and 'stems' or nil) then
                select_row(index,false);push_action{op='stems',item=it}
              end
              tip(T(count==0 and 'Split into track templates and render a stem for each track' or
                outdated and 'Template changed after the split. Click to split again.' or
                'Split again: track templates and stems are replaced'))
            end
            if col('add') then
              if themed_button('+##insert',30,24) then select_row(index,false);request_run(it) end
              tip(T(action_hints[it.kind]))
            end
            if col('favorite') then
              -- Row height minus the 4 px of the name Selectable: the star sits on the name's centre line.
              if cell_button('favorite','',row_height-4,nil,'star',it.meta.favorite) then
                select_row(index,false);toggle_favorite(it)
              end
            end
            if col('used') then
              local text=tostring(it.meta.usage)
              local tw=I.CalcTextSize(ctx,text)
              I.SetCursorPosX(ctx,I.GetCursorPosX(ctx)+math.max(0,(I.GetContentRegionAvail(ctx)-tw)/2))
              I.AlignTextToFramePadding(ctx);I.TextDisabled(ctx,text)
            end
            if col('recent') then I.TextDisabled(ctx,it.meta.last_used>0 and os.date('%Y-%m-%d',it.meta.last_used) or '—') end
            if col('wave') then
              wave_cell(it,row_height)
              if I.IsItemHovered(ctx) and I.IsMouseClicked(ctx,0) then select_row(index,false) end
            end
            if col('tone') then
              local path=it.meta.preview or ''
              if not S.slow_call_used and not tuner_cache[path] and exists(path) then
                S.slow_call_used=true
                local note,method=Tuner.detect(r,path);tuner_cache[path]={note=note,method=method}
              end
              I.TextDisabled(ctx,tuner_cache[path] and tuner_cache[path].note or '—')
            end
            if col('duration') then
              local duration=it.meta.preview_duration or 0
              I.TextDisabled(ctx,duration>0 and ('%.1f s'):format(duration) or '—')
            end
            if col('tags') then I.TextDisabled(ctx,it.meta.tags~='' and it.meta.tags or '—') end
            if col('date') then
              I.TextDisabled(ctx,it.kind=='Action' and '—' or created_date(it.source_path or it.path))
            end
            H.row_bg(S.selected_keys[it.key]==true,H.row_active,H.row_hovered)
            I.PopID(ctx)
          end
        end
      end
      I.EndTable(ctx)
    end
    if #S.results==0 then I.TextWrapped(ctx,T(S.scan and 'Building index...' or 'No matches. Try another name, filter or Rescan.')) end
    -- ReaImGui already ends a child when BeginChild returns false.
    I.EndChild(ctx)
  end
  I.PopStyleColor(ctx)
  --[==[ 1.12.8: bottom panel off for testing. Volume needs a new place.
  -- The bottom panel takes all the height left under the list: waveform and volume fill it.
  local _,panel_avail_h=I.GetContentRegionAvail(ctx)
  local wave_h=math.max(24,math.floor(panel_avail_h))
  local volume_w=control_size
  local avail=I.GetContentRegionAvail(ctx)
  local x0,y0=I.GetCursorScreenPos(ctx)
  -- The tuner (keys, pitch, tags) takes the right part; the waveform is narrower for it.
  local tools_w=math.floor(math.max(250,math.min(400,avail*.28)))
  local wave_w=math.max(40,avail-volume_w-6-tools_w-10)
  I.SetCursorScreenPos(ctx,x0+volume_w+6,y0)
  if detail and detail.kind~='Action' then
    waveform(detail,wave_w,wave_h,true)
  else
    I.Dummy(ctx,wave_w,wave_h)
  end
  I.SetCursorScreenPos(ctx,x0,y0)
  H.volume_fader(x0,y0,volume_w,wave_h)
  H.bottom_tools(x0+avail-tools_w,y0,tools_w,wave_h)
  ]==]
end
S.main_ui=main_ui
end
