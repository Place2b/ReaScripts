-- @author Place2b
-- ReaFinder module. Waveforms: peak analysis in the background, drawing, clicks in the row and large wave.
-- Loaded by ReaFinder.lua as dofile(...)(S). S is the shared context: state used by several
-- modules lives in S fields, values that never change are copied into locals below.
return function(S)
local H=S
local I,ctx,r,C,P,T,Wave,exists,player,push_action=S.I,S.ctx,S.r,S.C,S.P,S.T,S.Wave,S.exists,S.player,S.push_action
local read_only,save,settings,theme,tip=S.read_only,S.save,S.settings,S.theme,S.tip
local wave_cache={}
local wave_jobs,wave_enqueued={},{}
local function wave_tick()
  if not S.wave_job and #wave_jobs>0 then
    local path=table.remove(wave_jobs,1)
    S.wave_job={path=path,state=Wave.analyzer(r,path)}
  end
  if not S.wave_job then return end
  local deadline=r.time_precise()+.003
  repeat
    local state=S.wave_job.state
    local ok,err=coroutine.resume(state.co)
    if not ok then state:cancel();S.status='Wave analysis: '..tostring(err);S.wave_job=nil;return end
    if coroutine.status(state.co)=='dead' then
      if state.output then
        wave_cache[S.wave_job.path]=state.output
        if not read_only then C.save(S.wave_job.path..'.wave.json',state.output) end
      end
      S.wave_job=nil;return
    end
  until r.time_precise()>deadline
end
-- A finished render replaces the file: drop the cached waveform (or a cached 'no file').
function H.forget_wave(path)
  if path then wave_cache[path]=nil;wave_enqueued[path]=nil end
end
local wave_drag
-- Use one captured gesture even when peak analysis finishes between press and release.
local function begin_small_wave_press(it,time)
  if it.kind=='Stem' then H.select_stem(it) end
  local x,y=r.GetMousePosition()
  local left,top=I.GetItemRectMin(ctx)
  local right,bottom=I.GetItemRectMax(ctx)
  S.small_wave_press={item=it,time=time,x=x,y=y,left=left,top=top,right=right,bottom=bottom}
end
local function finish_small_wave_press()
  local press=S.small_wave_press
  if not press or not I.IsMouseReleased(ctx,0) then return end
  S.small_wave_press=nil
  -- Release is decided from ImGui's buffered input, never the live native mouse state.
  local x,y=I.GetMousePos(ctx)
  if I.IsMouseDragging(ctx,0,6) then return end
  if x>=press.left and x<press.right and y>=press.top and y<press.bottom then
    local m=press.item.meta
    m.preview_loop=false;m.preview_loop_start=0;m.preview_loop_end=0
    push_action{op='play',item=press.item,toggle=false,sync=false,position=press.time}
  end
end
local wave_zoom,wave_view_start,wave_view_key=1,0,nil
local function snap_transient(wave,time,radius_seconds)
  local peaks=wave.peaks or {}
  local radius=math.max(1,math.floor(#peaks*radius_seconds/wave.duration))
  local center=math.max(1,math.min(#peaks,math.floor(time/wave.duration*#peaks)+1))
  local best,distance=nil,math.huge
  for n=math.max(2,center-radius),math.min(#peaks-1,center+radius) do
    local value=peaks[n] or 0
    if value>(peaks[n-1] or 0) and value>=(peaks[n+1] or 0) and math.abs(n-center)<distance then
      best,distance=n,math.abs(n-center)
    end
  end
  if not best then return time end
  return time*.6+((best-1)/#peaks*wave.duration)*.4
end
-- Per-pixel column heights and colours, rebuilt only when width, height, zoom, scroll
-- or colour mode change. Weak keys drop the cache together with the wave data.
local wave_geom=setmetatable({},{__mode='k'})
local function wave_columns(wave,width,height,first_time,span,large)
  local mode=settings.wave_color_mode
  local slots=wave_geom[wave]
  if not slots then slots={};wave_geom[wave]=slots end
  local slot=large and 'large' or 'small'
  local g=slots[slot]
  if g and g.width==width and g.height==height and g.first==first_time and g.span==span and g.mode==mode then return g end
  g={width=width,height=height,first=first_time,span=span,mode=mode,count=math.floor(width),half={},color={}}
  local bins=#wave.peaks
  for px=0,g.count-1 do
    local v,best=0,1
    local start_bin=math.max(1,math.floor((first_time+px/width*span)/wave.duration*bins)+1)
    local end_bin=math.min(bins,math.max(start_bin,math.ceil((first_time+(px+1)/width*span)/wave.duration*bins)))
    for j=start_bin,end_bin do
      if (wave.peaks[j] or 0)>v then v=wave.peaks[j];best=j end
    end
    g.half[px]=math.max(.5,math.min(1,v)*height*.46)
    g.color[px]=mode=='spectral' and wave.colors and wave.colors[best] or Wave.amplitude_color(v)
  end
  slots[slot]=g
  return g
end
local function waveform(it,width,height,large)
  local path=it.meta.preview or ''
  local wave=wave_cache[path]
  if wave==nil then
    wave=P.read(path..'.wave.json') or false
    if wave and (type(wave.peaks)~='table' or #wave.peaks==0) then wave=false end
    if wave and (wave.version or 0)<3 then
      local audible=false
      for _,peak in ipairs(wave.peaks) do if peak>.00001 then audible=true;break end end
      if not audible then wave=false end
    end
    wave_cache[path]=wave
  end
  -- Older caches (version<4) keep showing until the new analysis replaces them.
  if (not wave or not wave.colors or (wave.version or 0)<Wave.VERSION) and exists(path) and not wave_enqueued[path] then
    wave_enqueued[path]=true;wave_jobs[#wave_jobs+1]=path
  end
  if not wave or type(wave.peaks)~='table' or not wave.duration or wave.duration<=0 then
    if not large and exists(path) then
      I.InvisibleButton(ctx,'##wave',math.max(1,width),height)
      local x,y=I.GetItemRectMin(ctx)
      I.DrawList_AddText(I.GetWindowDrawList(ctx),x+4,y+3,theme.muted,'…')
      if I.IsItemHovered(ctx) and I.IsMouseClicked(ctx,0) and r.GetMousePosition then
        begin_small_wave_press(it,0)
      end
      if I.IsItemHovered(ctx) and I.IsMouseClicked(ctx,1) then push_action{op='stop'} end
    elseif large then I.TextDisabled(ctx,T('Waveform appears after a full render')) end
    return
  end
  local x,y=I.GetCursorScreenPos(ctx)
  width=math.max(large and 40 or 1,width)
  I.InvisibleButton(ctx,large and '##large_wave' or '##wave',width,height)
  local hovered=I.IsItemHovered(ctx)
  if large and wave_view_key~=it.key then wave_zoom=1;wave_view_start=0;wave_view_key=it.key end
  local mx=I.GetMousePos(ctx)
  if large and hovered and (I.GetKeyMods(ctx)&I.Mod_Alt)~=0 then
    local wheel=I.GetMouseWheel(ctx)
    if wheel~=0 then
      local old_span=wave.duration/wave_zoom
      local fraction=math.max(0,math.min(1,(mx-x)/width))
      local anchor=wave_view_start+fraction*old_span
      wave_zoom=math.max(1,math.min(16,wave_zoom*(wheel>0 and 1.25 or .8)^math.abs(wheel)))
      local new_span=wave.duration/wave_zoom
      wave_view_start=math.max(0,math.min(wave.duration-new_span,anchor-fraction*new_span))
    end
  end
  local span=wave.duration/(large and wave_zoom or 1)
  local first_time=large and wave_view_start or 0
  local function time_to_x(t) return x+(t-first_time)/span*width end
  local function x_to_time(px) return math.max(0,math.min(wave.duration,first_time+(px-x)/width*span)) end
  local draw=I.GetWindowDrawList(ctx)
  local m=it.meta
  -- No loop ranges on waveforms: an old saved loop is switched off.
  if m.preview_loop then
    m.preview_loop=false;m.preview_loop_start=0;m.preview_loop_end=0
    if player.item==it then player:update_loop() end
  end
  local a,b=0,0
  if large and wave_drag and wave_drag.key==it.key and wave_drag.mode~='new' and I.IsMouseDown(ctx,0) then
    local current=x_to_time(mx)
    if wave_drag.mode~='new' and (I.GetKeyMods(ctx)&I.Mod_Shift)~=0 then
      current=snap_transient(wave,current,10/width*span)
    end
    if wave_drag.mode=='start' then a=math.min(current,b-.01)
    elseif wave_drag.mode=='end' then b=math.max(current,a+.01)
    else a,b=math.min(current,wave_drag.start),math.max(current,wave_drag.start) end
    wave_drag.draft_a,wave_drag.draft_b=a,b
  end
  if b>a and b>=first_time and a<=first_time+span then
    I.DrawList_AddRectFilled(draw,math.max(x,time_to_x(a)),y,math.min(x+width,time_to_x(b)),y+height,0x60907055)
  end
  if large and b>a then
    for _,edge in ipairs({a,b}) do
      local hx=time_to_x(edge)
      if hx>=x and hx<=x+width then I.DrawList_AddCircleFilled(draw,hx,y+height/2,4,theme.accent,12) end
    end
  end
  local g=wave_columns(wave,width,height,first_time,span,large)
  local half,color,mid=g.half,g.color,y+height/2
  for px=0,g.count-1 do
    I.DrawList_AddLine(draw,x+px,mid-half[px],x+px,mid+half[px],color[px])
  end
  -- 1.12.8: the orange cue line is hidden; Shift+click still sets the cue.
  --[==[
  local cue=math.min(wave.duration,m.preview_cue or 0)
  if cue>=first_time and cue<=first_time+span then
    local cx=time_to_x(cue);I.DrawList_AddLine(draw,cx,y,cx,y+height,0xffc266ff,2)
  end
  ]==]
  if player.item==it then
    local pos=math.min(wave.duration,player.position)
    if pos>=first_time and pos<=first_time+span then
      local px=time_to_x(pos);I.DrawList_AddLine(draw,px,y,px,y+height,0xffffffff,2)
    end
  end
  if large and b>a then
    local center_x=time_to_x((a+b)/2)
    if center_x>=x and center_x<=x+width then
      I.DrawList_AddCircleFilled(draw,center_x,y+height-5,5,theme.accent,12)
      I.DrawList_AddCircle(draw,center_x,y+height-5,5,theme.bg,12,1)
    end
  end
  local time=math.max(0,math.min(wave.duration-.001,x_to_time(mx)))
  -- Row waveforms: the first 30 px (the tag column width) start from the beginning.
  if not large and mx-x<30 then time=0 end
  if hovered then
    H.mouse_tip()
    if I.IsMouseClicked(ctx,1) then push_action{op='stop'} end
    if I.IsMouseClicked(ctx,0) then
      local center_x=large and b>a and time_to_x((a+b)/2) or -1000
      local mouse_y=select(2,I.GetMousePos(ctx))
      local near_transfer=large and b>a and math.abs(mx-center_x)<=9 and math.abs(mouse_y-(y+height-5))<=10
      local near_start=large and b>a and math.abs(mx-time_to_x(a))<=8
      local near_end=large and b>a and math.abs(mx-time_to_x(b))<=8
      if near_transfer then
        local screen_x,screen_y=r.GetMousePosition()
        S.loop_transfer={item=it,x=screen_x,y=screen_y}
      elseif near_start or near_end then wave_drag={key=it.key,mode=near_start and 'start' or 'end',start=time,x=mx,draft_a=a,draft_b=b}
      elseif (I.GetKeyMods(ctx)&I.Mod_Shift)~=0 then m.preview_cue=time;save()
      elseif large then wave_drag={key=it.key,mode='new',start=time,x=mx,draft_a=a,draft_b=b}
      else
        begin_small_wave_press(it,time)
      end
    end
  end
  if large and wave_drag and wave_drag.key==it.key and I.IsMouseReleased(ctx,0) then
    if math.abs(mx-wave_drag.x)>4 then
      -- A drag on the large waveform does nothing: loop ranges are gone.
    elseif wave_drag.mode=='new' then
      -- A click without drag plays from the clicked point.
      push_action{op='play',item=it,toggle=false,sync=false,position=wave_drag.start}
    end
    wave_drag=nil
  end
end
local function wave_cell(it,row_height,inset)
  local pad_x,pad_y=I.GetStyleVar(ctx,I.StyleVar_CellPadding)
  local x,y=I.GetCursorScreenPos(ctx)
  -- inset: space on the left, so sub-level rows (stems) start further right.
  local w=I.GetContentRegionAvail(ctx)+2*pad_x-(inset or 0)
  I.SetCursorScreenPos(ctx,x-pad_x+(inset or 0),y-pad_y)
  waveform(it,w,row_height-pad_y,false)
end
S.wave_cache,S.wave_tick,S.finish_small_wave_press=wave_cache,wave_tick,finish_small_wave_press
S.waveform,S.wave_cell=waveform,wave_cell
end
