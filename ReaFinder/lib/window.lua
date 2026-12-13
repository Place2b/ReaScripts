-- @author Place2b
-- ReaFinder module. Main window, status bar, show/hide (F5, toggle script), Load with REAPER, frame().
-- Loaded by ReaFinder.lua as dofile(...)(S). S is the shared context: state used by several
-- modules lives in S fields, values that never change are copied into locals below.
return function(S)
local H=S
local I,ctx,r,C,P,Platform,T,TS,command,dir,drag_drop=S.I,S.ctx,S.r,S.C,S.P,S.Platform,S.T,S.TS,S.command,S.dir,S.drag_drop
local drag_track,log_error,main_ui,notice_ui,queue=S.drag_track,S.log_error,S.main_ui,S.notice_ui,S.queue
local queue_tick,rebuild,recover_stems,run_actions=S.queue_tick,S.rebuild,S.recover_stems,S.run_actions
local run_pending,save,section,settings,sidebar_ui=S.run_pending,S.save,S.section,S.settings,S.sidebar_ui
local theme_push,tip,wave_tick=S.theme_push,S.tip,S.wave_tick
local function media_dock()
  local hwnd=r.OpenMediaExplorer('',false)
  if not hwnd then return nil,'Could not open Media Explorer.' end
  local dock=r.DockIsChildOfDock(hwnd)
  if dock<0 and r.JS_Window_OnCommand then
    r.JS_Window_OnCommand(hwnd,40008) -- Media Explorer: Dock in Docker.
    dock=r.DockIsChildOfDock(hwnd)
  end
  if dock<0 then
    return nil,'Dock Media Explorer first using its Dock media explorer action, then click Join Media Explorer.'
  end
  return ~dock
end
local status_cache={}
-- F5 hides the window and keeps ReaFinder running. p2b_ReaFinder_toggle.lua (the action for F5)
-- sets ExtState 'toggle' while the 'alive' heartbeat is fresh; F5 inside the window works too.
-- Loaded by Scripts/__startup.lua with 'start_hidden' (its time): ReaFinder starts in the
-- background. A stale key (the start failed) must not hide a later manual launch.
S.window_hidden=r.time_precise()-(tonumber(r.GetExtState('ReaFinder','start_hidden')) or -100)<30
r.DeleteExtState('ReaFinder','start_hidden',false)
-- Running ReaFinder.lua again (F5 on this script): visible window, the script ends; hidden
-- window, the script ends and starts again visible (flag 2), so one press always shows it.
-- p2b_ReaFinder_toggle.lua shows the hidden window at once, without a restart.
function H.action_options()
  if r.set_action_options then r.set_action_options(S.window_hidden and 3 or 1) end
end
H.action_options()
local last_toggle,next_alive=0,0
local function toggle_window()
  local now=r.time_precise()
  if now-last_toggle<.3 then return end -- the action and the in-window key may both fire
  last_toggle=now
  S.window_hidden=not S.window_hidden
  H.action_options()
  if not S.window_hidden then I.SetNextWindowFocus(ctx);S.focus=true end
  if section and command and command>0 then
    r.SetToggleCommandState(section,command,S.window_hidden and 0 or 1);r.RefreshToolbar2(section,command)
  end
end
-- With "Load with REAPER" on, closing (X, Escape, close after insert) only hides the window:
-- the index stays loaded and the next show is instant. Off: closing ends the script.
function H.close_window()
  if settings.open_with_reaper==false then S.running=false;return end
  if S.window_hidden then return end
  S.window_hidden=true;last_toggle=r.time_precise()
  H.action_options()
  if section and command and command>0 then
    r.SetToggleCommandState(section,command,0);r.RefreshToolbar2(section,command)
  end
end
-- F5 assigned to ReaFinder.lua itself: REAPER terminates the running script on the next F5.
-- A hidden window would then need two presses (the first only kills it), so in-window F5
-- closes ReaFinder instead of hiding it. F5 on p2b_ReaFinder_toggle.lua keeps hide/show.
local own_key_cache,own_key_checked=nil,0
local function f5_launches_main_script()
  local now=r.time_precise()
  if own_key_cache~=nil and now-own_key_checked<5 then return own_key_cache end
  own_key_checked=now;own_key_cache=false
  if not (section and command and command>0 and r.CountActionShortcuts and r.GetActionShortcutDesc) then return false end
  local info=r.SectionFromUniqueID and r.SectionFromUniqueID(section)
  if not info then return false end
  local ok,count=pcall(r.CountActionShortcuts,info,command)
  for n=0,(ok and count or 0)-1 do
    local called,got,desc=pcall(r.GetActionShortcutDesc,info,command,n)
    if called and got and desc=='F5' then own_key_cache=true;break end
  end
  return own_key_cache
end
local function window_toggle_poll()
  local now=r.time_precise()
  if now>=next_alive then r.SetExtState('ReaFinder','alive',tostring(now),false);next_alive=now+.5 end
  if r.GetExtState('ReaFinder','toggle')~='' then r.DeleteExtState('ReaFinder','toggle',false);toggle_window() end
end
if command and command>0 then
  r.SetExtState('ReaFinder','command',r.ReverseNamedCommandLookup(command) or '',true)
end
-- Register the toggle script in Actions so F5 can be assigned to it.
if r.AddRemoveReaScript and P.exists(dir..'p2b_ReaFinder_toggle.lua') then
  r.AddRemoveReaScript(true,0,dir..'p2b_ReaFinder_toggle.lua',true)
end
local function frame()
  S.slow_call_used=false
  queue_tick()
  wave_tick()
  if S.scan then
    local deadline=r.time_precise()+0.010
    repeat
      local success,err=coroutine.resume(S.scan.co)
      if not success then S.status='Scan error: '..tostring(err); S.scan=nil; break end
      if coroutine.status(S.scan.co)=='dead' then
        S.items=S.scan.items; S.status=#S.scan.warnings>0 and table.concat(S.scan.warnings,'\n') or 'Ready. Search by name, folder or tags.'
        recover_stems()
        save() -- also drops untouched action entries from older metadata files
        S.scan=nil; S.dirty=true; break
      end
    until r.time_precise()>deadline
  end
  if S.dock_request then
    local id,why
    if S.dock_request=='float' then id=0 else id,why=media_dock() end
    if id then I.SetNextWindowDockID(ctx,id);I.SetNextWindowFocus(ctx)
    elseif why then S.status=why end
    S.dock_request=nil
  end
  window_toggle_poll()
  local visible,open=false,true
  if not S.window_hidden then
  I.SetNextWindowSize(ctx,900,820,I.Cond_FirstUseEver)
  I.SetNextWindowSizeConstraints(ctx,400,240,2400,1600)
  -- WindowBg is captured by Begin. Pop the one-frame override immediately inside the window.
  I.PushStyleColor(ctx,I.Col_WindowBg,settings.background_color or S.rgba('col_tracklistbg',0x333333ff))
  visible,open=I.Begin(ctx,'ReaFinder — Template search',true,I.WindowFlags_NoCollapse | (S.settings_open and 0 or I.WindowFlags_NoNavInputs))
  I.PopStyleColor(ctx)
  local theme_colors=theme_push()
  if visible then
    S.window_docked=I.IsWindowDocked(ctx)
    if S.startup_dock_check_at and r.time_precise()>=S.startup_dock_check_at then
      if settings.dock_media~=false and not S.window_docked and not S.dock_request then S.dock_request='join' end
      S.startup_dock_check_at=nil
    end
    rebuild()
    local _,available_h=I.GetContentRegionAvail(ctx)
    -- The status line below takes one text line: separator, spacing and the text itself.
    local _,spacing_y=I.GetStyleVar(ctx,I.StyleVar_ItemSpacing)
    local height=math.max(80,available_h-math.ceil(I.GetTextLineHeight(ctx)+spacing_y*2+3))
    -- Settings panel on the left only while Settings is open. No layout table: the list child
    -- and its column table keep one ImGui ID in both modes, so column widths, order and
    -- visibility saved by ReaImGui are not lost when the layout changes.
    if S.settings_open then
      -- The gear stays where it is with Settings closed (left end of the search row); Rescan
      -- appears to its right, the panel opens below both. The list starts at the top again.
      local x0,y0=I.GetCursorScreenPos(ctx)
      I.PushStyleVar(ctx,I.StyleVar_FramePadding,4,4)
      local control=I.GetFrameHeight(ctx)
      if S.icon_button('settings','settings',control,true) then S.settings_open=false end
      tip(T('Settings')..' · ReaFinder '..S.VERSION)
      I.SameLine(ctx,0,4)
      if S.icon_button('rescan','rescan',control) then S.rescan() end
      tip(T('Rescan'))
      I.PopStyleVar(ctx)
      I.SetCursorScreenPos(ctx,x0,y0+control+4)
      local sidebar_visible=I.BeginChild(ctx,'sidebar',255,height-control-4,0,I.WindowFlags_AlwaysVerticalScrollbar)
      if sidebar_visible then
        sidebar_ui()
        I.EndChild(ctx)
      end
      local x1,y1=I.GetItemRectMin(ctx)
      local x2,y2=I.GetItemRectMax(ctx)
      I.DrawList_AddRect(I.GetWindowDrawList(ctx),x1,y1,x2,y2,0x369cffff,2,0,2)
      I.SetCursorScreenPos(ctx,x0+255+6,y0)
    end
    if I.BeginChild(ctx,'library',0,height,0) then
      main_ui()
      I.EndChild(ctx)
    end
    I.Separator(ctx)
    -- Long errors stay accessible without taking rows away from the list.
    local short=TS(S.status):gsub('[\r\n]+',' ')
    local templates=0
    for _,row in ipairs(S.results) do if row.item.kind~='Action' then templates=templates+1 end end
    local count_text=T('%d templates / %d indexed%s',templates,#S.items,S.scan and T(' / scanning...') or '')
    local count_width=I.CalcTextSize(ctx,count_text)
    local remaining_width=I.GetContentRegionAvail(ctx)
    -- The render bar (see below) takes its width from the status text.
    local rendering=queue.active or #queue.waiting>0 or #(queue.finishing or {})>0
    local bar_w=rendering and math.min(360,math.max(160,remaining_width*.3)) or 0
    local status_width=math.max(0,remaining_width-count_width-32-(rendering and bar_w+8 or 0))
    if status_cache.text==short and status_cache.width==status_width then short=status_cache.short
    else
      local text=short
      if I.CalcTextSize(ctx,short)>status_width then
        -- Binary search on UTF-8 boundaries instead of trimming one character per measurement.
        local low,high=0,utf8.len(short) or #short
        while low<high do
          local mid=(low+high+1)//2
          local cut=utf8.offset(short,mid+1)
          if I.CalcTextSize(ctx,cut and short:sub(1,cut-1) or short)<=status_width then low=mid else high=mid-1 end
        end
        local cut=utf8.offset(short,low+1)
        short=cut and short:sub(1,cut-1) or short
      end
      status_cache={text=text,width=status_width,short=short}
    end
    -- Render queue: a bar right away after Create Preview, until the worker returns.
    if rendering then
      -- No render running: the first job whose peaks are still analysed (1.12.14).
      local analysing=not queue.active and (queue.finishing or {})[1]
      local job=queue.active or analysing or queue.waiting[1]
      local elapsed=queue.active and math.max(0,os.time()-(job.started or os.time())) or 0
      local expected=math.max(5,H.last_render_seconds or 15)
      local fraction=queue.active and math.min(.95,elapsed/expected) or 0
      local stage=(queue.active or analysing) and S.job_progress
      local word=queue.active and T('Rendering') or analysing and T('Peaks') or queue.paused and T('Paused') or T('Queued')
      if stage and stage.stage=='peaks' and (stage.total or 0)>0 then
        -- Peaks of the rendered files: the bar shows the real share of analysed files.
        fraction=math.min(1,(stage.done or 0)/stage.total)
        word=T('Peaks')..' '..math.floor(stage.done or 0)..'/'..math.floor(stage.total)
      elseif stage and stage.stage=='load' then word=T('Loading')
      end
      local batch=S.batch and S.batch.total>1 and (' ['..math.min(S.batch.total,S.batch.done+1)..'/'..S.batch.total..']') or ''
      local label=word..batch..': '..tostring(job.name or '')..
        (queue.active and (' · '..elapsed..' s') or '')
      I.ProgressBar(ctx,fraction,bar_w,I.GetTextLineHeight(ctx),label)
      if I.IsItemClicked(ctx,1) then I.OpenPopup(ctx,'queue_menu') end
      tip(T('Right click: pause, resume or cancel'))
      if I.BeginPopup(ctx,'queue_menu') then H.queue_controls();I.EndPopup(ctx) end
      I.SameLine(ctx)
    end
    I.TextDisabled(ctx,short)
    tip(TS(S.status))
    I.SameLine(ctx)
    I.SetCursorPosX(ctx,math.max(I.GetCursorPosX(ctx),I.GetWindowWidth(ctx)-count_width-15))
    I.TextDisabled(ctx,count_text)
  end
  I.PopStyleColor(ctx,theme_colors)
  if visible then I.End(ctx) end
  else
    -- ReaImGui frees a context that no function touches for a defer cycle; keep it alive.
    I.GetFrameCount(ctx)
  end -- not window_hidden
  if not S.window_hidden and I.IsKeyPressed(ctx,I.Key_F5,false) then
    if f5_launches_main_script() then S.running=false else toggle_window() end
  end
  local held=drag_track()
  if not S.window_hidden then notice_ui();H.report_ui() end
  if not open then H.close_window() end
  -- Dispatch outside all ImGui Begin/End scopes; actions may open modal dialogs.
  drag_drop(held)
  run_pending()
  run_actions()
  if S.running then r.defer(S.loop) end
end
-- Stop this panel's batch on normal script/REAPER exit. Pending jobs need explicit Resume.
-- At exit: still running means REAPER is quitting with ReaFinder open; reopen it next time.
function H.remember_open()
  r.SetExtState('ReaFinder','open_at_start',settings.open_with_reaper~=false and '1' or '0',true)
end
-- Load with REAPER: Scripts/__startup.lua starts ReaFinder hidden at every REAPER start while
-- the setting is on. The block is added to __startup.lua once (a copy of the old file goes to
-- __startup.lua.reafinder.bak); an older auto-open block is replaced, the rest is not touched.
function H.startup_hook()
  local startup=r.GetResourcePath()..'/Scripts/__startup.lua'
  local text=C.read(startup) or ''
  if text:find('ReaFinder preload',1,true) then return end
  if text~='' and not P.exists(startup..'.reafinder.bak') then
    local b=io.open(startup..'.reafinder.bak','wb');if b then b:write(text);b:close() end
  end
  local script=Platform.normalize(dir..'ReaFinder.lua')
  local block=('-- ReaFinder auto-open (Place2b), ReaFinder preload: loads ReaFinder hidden at REAPER start.\n'..
    'do\n  local path=%q\n'..
    "  if reaper.GetExtState('ReaFinder','open_at_start')~='0' and reaper.file_exists(path) then\n"..
    '    local id=reaper.AddRemoveReaScript(true,0,path,true)\n'..
    "    if id and id>0 then reaper.SetExtState('ReaFinder','start_hidden',tostring(reaper.time_precise()),false);reaper.Main_OnCommand(id,0) end\n"..
    '  end\nend\n-- ReaFinder auto-open end\n'):format(script)
  local first=text:find('-- ReaFinder auto-open (Place2b)',1,true)
  local _,last=text:find('-- ReaFinder auto-open end',first or 1,true)
  if last then last=last+#(text:match('^\r?\n?',last+1)) end
  if first and last and last>first then
    text=text:sub(1,first-1)..block..text:sub(last+1)
    local f=io.open(startup..'.tmp','wb')
    if not f then return end
    f:write(text);f:close()
    os.remove(startup)
    if not os.rename(startup..'.tmp',startup) then error('Could not update __startup.lua') end
  else
    local f=io.open(startup,'ab');if f then f:write('\n'..block);f:close() end
  end
end
if settings.open_with_reaper~=false then
  r.SetExtState('ReaFinder','open_at_start','1',true)
  local ok,why=pcall(H.startup_hook)
  if not ok then log_error('startup hook',why) end
end
-- Batch report: templates that rendered with missing media, plugins or icons, and failed ones.
function H.report_ui()
  if not H.report_open or not S.batch or #S.batch.report==0 then return end
  I.SetNextWindowSize(ctx,560,320,I.Cond_FirstUseEver)
  local visible,open=I.Begin(ctx,T('ReaFinder: stems report')..'###ReaFinder_report',true,I.WindowFlags_NoCollapse)
  if visible then
    I.TextWrapped(ctx,T('Templates with problems found during the batch. Missing track icons were replaced; track templates keep the original references.'))
    I.Separator(ctx)
    local text={}
    if I.BeginChild(ctx,'report_list',0,-I.GetFrameHeightWithSpacing(ctx)-4,0) then
      for _,entry in ipairs(S.batch.report) do
        I.Text(ctx,entry.name)
        text[#text+1]=entry.name
        if entry.error then
          I.TextColored(ctx,0xff6060ff,'  '..T('Failed: ')..TS(entry.error))
          text[#text+1]='  failed: '..entry.error
        end
        for _,issue in ipairs(entry.issues or {}) do
          local kind,what=issue:match('^(%a+): (.*)$')
          local label=kind and (T(kind=='media' and 'Missing media: ' or kind=='plugin' and 'Missing plugin: ' or 'Missing icon: ')..what) or issue
          I.TextDisabled(ctx,'  '..label)
          text[#text+1]='  '..issue
        end
        I.Spacing(ctx)
      end
      I.EndChild(ctx)
    end
    if I.Button(ctx,T('Copy')) then I.SetClipboardText(ctx,table.concat(text,'\n')) end
    I.SameLine(ctx)
    if I.Button(ctx,T('Close')) then open=false end
    I.End(ctx)
  end
  if not open then H.report_open=false end
end
S.frame=frame
end
