-- @author Place2b
-- ReaFinder module. Drag and drop from the list onto Arrange or the track panel.
-- Loaded by ReaFinder.lua as dofile(...)(S). S is the shared context: state used by several
-- modules lives in S fields, values that never change are copied into locals below.
return function(S)
local H=S
local I,ctx,r,T,api,finish_small_wave_press,log_error=S.I,S.ctx,S.r,S.T,S.api,S.finish_small_wave_press,S.log_error
local player,push_action,theme=S.player,S.push_action,S.theme
local dragged_template
local dragged_stem
local function mouse_held()
  -- js_ReaScriptAPI sees the button anywhere on screen; ImGui keeps it while the drag is captured.
  if r.JS_Mouse_GetState then return (r.JS_Mouse_GetState(1)&1)~=0 end
  return I.IsMouseDown(ctx,0)
end
-- Arrange lane or track panel under the mouse; nil elsewhere.
-- Point in Arrange or in the track panel left of it: {where,track,position}, nil elsewhere.
-- Screen coordinates as r.GetMousePosition gives them; needs js_ReaScriptAPI.
function H.arrange_point(x,y)
  if not (r.JS_Window_FindChildByID and r.JS_Window_GetClientRect) then return nil end
  local arrange=r.JS_Window_FindChildByID(r.GetMainHwnd(),1000)
  if not arrange then return nil end
  local ok,left,top,right,bottom=r.JS_Window_GetClientRect(arrange)
  if not ok then return nil end
  top,bottom=math.min(top,bottom),math.max(top,bottom)
  if y<top or y>=bottom or x>=right then return nil end
  local where='arrange'
  if x<left then
    -- The track panel sits left of Arrange in the main window.
    local mok,mleft=r.JS_Window_GetClientRect(r.GetMainHwnd())
    if not mok or x<mleft then return nil end
    where='tcp'
  end
  local track
  local cy=y-top
  for n=0,r.CountTracks(0)-1 do
    local tr=r.GetTrack(0,n)
    if r.IsTrackVisible(tr,false) then
      local ty=r.GetMediaTrackInfo_Value(tr,'I_TCPY')
      local th=r.GetMediaTrackInfo_Value(tr,'I_WNDH')
      if cy>=ty and cy<ty+th then track=tr;break end
    end
  end
  local position=r.GetCursorPosition()
  if where=='arrange' then
    local start_time,end_time=r.GetSet_ArrangeView2(0,false,0,0,0,0)
    if end_time and end_time>start_time and right>left then
      position=math.max(0,start_time+(x-left)/(right-left)*(end_time-start_time))
    end
  end
  return {where=where,track=track,position=position}
end
-- Inserting tracks or audio (drop, double click, Enter, +) can stop the SWS preview. The
-- playing preview is remembered before the insert; H.rebase_resume after the insert starts a
-- 1.5 s window, so a slow template load (plugins) no longer uses it up. In that window
-- H.resume_preview (every frame after player:tick) restarts the preview at its running position
-- when its handle died or stopped moving (1.12.15).
function H.remember_preview()
  player:tick()
  if player.handle and player.item and not player.paused then
    H.resume={item=player.item,position=player.position,time=r.time_precise(),rate=player.rate or 1,
      looping=player.item.meta.preview_loop==true,finish=player.finish}
  else H.resume=nil end
end
function H.rebase_resume()
  local snap=H.resume
  if not snap then return end
  local now=r.time_precise()
  snap.position=snap.position+(now-snap.time)*snap.rate;snap.time=now;snap.check=nil
end
function H.resume_preview()
  local snap=H.resume
  if not snap then return end
  local now=r.time_precise()
  if now-snap.time>1.5 then H.resume=nil;return end
  -- The user paused it or chose another preview meanwhile: nothing to restore.
  if player.paused or (player.item and player.item~=snap.item) then H.resume=nil;return end
  if player.handle then
    -- A handle that lives but no longer moves is stopped as well.
    if not snap.check then snap.check={position=player.position,time=now};return end
    if now-snap.check.time<.3 then return end
    if math.abs(player.position-snap.check.position)>.01 then H.resume=nil;return end
    player:release()
  end
  H.resume=nil
  local position=snap.position+(now-snap.time)*snap.rate
  -- A one-shot preview that reached its end meanwhile stays stopped.
  if not snap.looping and snap.finish and position>=snap.finish-.05 then return end
  local ok,why=player:play(snap.item,position,false)
  H.drag_log('preview stopped after insert, resumed at '..('%.2f'):format(position)..': '..tostring(ok and 'ok' or why))
end
-- Drag diagnostics in ReaFinder.log: start, what is under the mouse on release, result.
function H.drag_log(text) log_error('drag',text) end
local function drop_target()
  if not r.GetThingFromPoint then H.drag_log('no GetThingFromPoint');return nil end
  local x,y=r.GetMousePosition()
  local track,location=r.GetThingFromPoint(x,y)
  location=location or ''
  H.drag_log(('release at %d,%d: location=%q track=%s'):format(x,y,location,tostring(track)))
  -- GetThingFromPoint returned '' over Arrange on the user's system (ReaFinder.log, 1.11.8).
  -- Fallback by geometry: the Arrange window rect, track by its TCP Y, time by the view.
  if location=='' then
    local geo=H.arrange_point(x,y)
    H.drag_log('geometry: '..(geo and (('%s track=%s pos=%.3f'):format(geo.where,tostring(geo.track),geo.position)) or 'outside Arrange'))
    if geo then return {track=geo.track,position=geo.position} end
    return nil
  end
  local arrange=location:find('arrange',1,true)==1
  if not arrange and location:find('tcp',1,true)~=1 then return nil end
  local position=r.GetCursorPosition()
  if arrange and r.BR_GetMouseCursorContext and r.BR_GetMouseCursorContext_Position then
    r.BR_GetMouseCursorContext()
    local at=r.BR_GetMouseCursorContext_Position()
    if at and at>=0 then position=at end
  end
  return {track=track,position=position}
end
-- Small label next to the cursor. A separate ImGui window stays visible over Arrange.
local ghost_flags
local function drag_ghost(label,kind)
  if not ghost_flags then
    ghost_flags=I.WindowFlags_NoDecoration|I.WindowFlags_NoInputs|I.WindowFlags_AlwaysAutoResize|
      I.WindowFlags_NoSavedSettings|I.WindowFlags_NoFocusOnAppearing|I.WindowFlags_NoNav|
      (api('WindowFlags_NoDocking') or 0)|(api('WindowFlags_TopMost') or 0)
  end
  local x,y=r.GetMousePosition()
  if api('PointConvertNative') then x,y=I.PointConvertNative(ctx,x,y,false) end
  I.SetNextWindowPos(ctx,x+16,y+14,I.Cond_Always)
  I.PushStyleColor(ctx,I.Col_WindowBg,theme.button or 0x333333ff)
  I.PushStyleColor(ctx,I.Col_Border,theme.accent or 0x369cffff)
  I.PushStyleColor(ctx,I.Col_Text,theme.text or 0xddddddff)
  I.PushStyleVar(ctx,I.StyleVar_WindowPadding,6,3)
  I.PushStyleVar(ctx,I.StyleVar_WindowBorderSize,1)
  if I.Begin(ctx,'##reafinder_drag',nil,ghost_flags) then
    local draw=I.GetWindowDrawList(ctx)
    local cx,cy=I.GetCursorScreenPos(ctx)
    local h=I.GetTextLineHeight(ctx)
    if kind=='Stem' then
      I.DrawList_AddRectFilled(draw,cx,cy+h*.35,cx+2,cy+h*.8,theme.accent)
      I.DrawList_AddRectFilled(draw,cx+4,cy+h*.15,cx+6,cy+h*.9,theme.accent)
      I.DrawList_AddRectFilled(draw,cx+8,cy+h*.45,cx+10,cy+h*.75,theme.accent)
    else
      I.DrawList_AddRect(draw,cx+1,cy+h*.12,cx+10,cy+h*.92,theme.accent,1,0,1.2)
    end
    I.Dummy(ctx,13,h);I.SameLine(ctx,0,4)
    I.Text(ctx,label)
    I.End(ctx)
  end
  I.PopStyleVar(ctx,2)
  I.PopStyleColor(ctx,3)
end
-- Drag tracking after the window is drawn: small waveform press, row and stem presses, the
-- label at the cursor. Returns whether the mouse button is held.
local function drag_track()
  -- Finish clicks before drag/drop cleanup; native release may precede ImGui by a frame.
  finish_small_wave_press()
  local held=mouse_held()
  if S.small_wave_press and I.IsMouseDown(ctx,0) and I.IsMouseDragging(ctx,0,6) then
    if S.small_wave_press.item.kind=='Stem' then dragged_stem=S.small_wave_press.item
    else S.loop_transfer={item=S.small_wave_press.item,x=S.small_wave_press.x,y=S.small_wave_press.y} end
    S.small_wave_press=nil
  end
  do
    local mx,my=r.GetMousePosition()
    local function moved(press) return math.abs(mx-press.x)+math.abs(my-press.y)>4 end
    if held then
      if S.row_press and moved(S.row_press) then dragged_template=S.row_press.item;S.row_press=nil end
      if S.stem_press and moved(S.stem_press) then
        -- Dragging a track row inserts its template; dragging its waveform inserts audio.
        if S.stem_press.template_drag and S.stem_press.item.template_item then dragged_template=S.stem_press.item.template_item
        else dragged_stem=S.stem_press.item end
        S.stem_press=nil
      end
    else S.row_press=nil;S.stem_press=nil end
  end
  if held and (dragged_template or dragged_stem or S.loop_transfer) then
    local dragged=dragged_template or dragged_stem or S.loop_transfer.item
    if H.drag_logged~=dragged then
      H.drag_logged=dragged
      H.drag_log(('start: %s %q'):format(dragged_template and 'template' or dragged_stem and 'stem' or 'range',tostring(dragged.name)))
    end
    local label=dragged.name or ''
    if S.loop_transfer and not dragged_template and not dragged_stem then
      label=T('Range: ')..label
    end
    drag_ghost(label,dragged_template and dragged_template.kind or 'Stem')
  end
  return held
end
-- Drops on Arrange, outside all ImGui Begin/End scopes.
local function drag_drop(held)
  if not held then H.drag_logged=nil end
  if not held and (dragged_template or dragged_stem or S.loop_transfer) then H.remember_preview() end
  if dragged_template and not held then
    local target=drop_target()
    if target and (target.track or dragged_template.kind~='FX') then
      if target.track and (dragged_template.kind=='FX' or dragged_template.kind=='Track') then r.SetOnlyTrackSelected(target.track) end
      S.pending_drop={track=target.track,position=target.position}
      S.pending=dragged_template;S.pending_collapse=false
    elseif target then S.status='Drop an FX chain on a track.' end
    dragged_template=nil
  end
  if dragged_stem and not held then
    local target=drop_target()
    if target then
      push_action{op='insert_audio_range',item=dragged_stem,track=target.track,position=target.position,new_track=not target.track}
    end
    dragged_stem=nil
  end
  if S.loop_transfer and not held then
    local target=drop_target()
    local x,y=r.GetMousePosition()
    if target and math.abs(x-S.loop_transfer.x)+math.abs(y-S.loop_transfer.y)>12 then
      push_action{op='insert_audio_range',item=S.loop_transfer.item,track=target.track,position=target.position,new_track=not target.track}
    end
    S.loop_transfer=nil
  end
end
S.drag_track,S.drag_drop=drag_track,drag_drop
end
