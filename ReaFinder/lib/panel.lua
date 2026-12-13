-- @author Place2b
-- ReaFinder module. Bottom panel: volume fader, tuner keys, pitch and tags.
-- Loaded by ReaFinder.lua as dofile(...)(S). S is the shared context: state used by several
-- modules lives in S fields, values that never change are copied into locals below.
return function(S)
local H=S
local I,ctx,r,C,T,Tuner,blend,exists,player,push_action=S.I,S.ctx,S.r,S.C,S.T,S.Tuner,S.blend,S.exists,S.player,S.push_action
local save,selection_items,theme,tip,tuner_cache=S.save,S.selection_items,S.theme,S.tip,S.tuner_cache
local preview_pitch=0
local selected_tuner_note
local selected_tuner_item_key
S.reveal_preview=false
local pitch_reset_latch,volume_reset_latch=false,false
-- Preview volume fader in dB, drawn by hand. Relative drag: a click does not move it, the
-- value follows the mouse movement slowly, above 0 dB even slower. Shift: fine. Wheel: steps.
-- Double click: 0 dB. Bottom: -inf.
function H.volume_fader(x0,y0,w,h)
  local VOL_DB_MIN,VOL_DB_MAX,VOL_ZERO_AT=-60,6,.8
  local function volume_pos(db)
    if db<=0 then return VOL_ZERO_AT*(db-VOL_DB_MIN)/(0-VOL_DB_MIN) end
    return VOL_ZERO_AT+(1-VOL_ZERO_AT)*db/VOL_DB_MAX
  end
  local gain=player.volume or 1
  local db=gain>0 and math.max(VOL_DB_MIN,math.min(VOL_DB_MAX,20*math.log(gain,10))) or VOL_DB_MIN
  -- Float noise around unity gain would keep the fader stuck at the 0 dB border.
  if math.abs(db)<1e-6 then db=0 end
  I.InvisibleButton(ctx,'##preview_volume',w,h)
  local hovered,active=I.IsItemHovered(ctx),I.IsItemActive(ctx)
  local new_db=db
  if hovered and I.IsMouseDoubleClicked(ctx,0) then
    volume_reset_latch=true;new_db=0
  elseif active and not volume_reset_latch then
    local _,dy=I.GetMouseDelta(ctx)
    if dy~=0 then
      -- dB per pixel: 0.25 below 0 dB, 0.05 above; Shift divides by 4.
      local speed=(db>0 or (db==0 and dy<0)) and .05 or .25
      if (I.GetKeyMods(ctx)&I.Mod_Shift)~=0 then speed=speed/4 end
      local moved=db-dy*speed
      -- Crossing 0 dB stops at 0 for this frame, so the slower zone starts exactly there.
      if (db<0 and moved>0) or (db>0 and moved<0) then moved=0 end
      new_db=moved
    end
  elseif hovered then
    local wheel=I.GetMouseWheel(ctx)
    if wheel~=0 then new_db=db+wheel*((db>0 or (db==0 and wheel>0)) and .1 or .5) end
  end
  if not I.IsMouseDown(ctx,0) then volume_reset_latch=false end
  new_db=math.max(VOL_DB_MIN,math.min(VOL_DB_MAX,new_db))
  if new_db~=db then
    player:set('D_VOLUME',new_db<=VOL_DB_MIN+.05 and 0 or 10^(new_db/20))
    db=new_db;gain=player.volume
  end
  -- Drawing: track, fill up to the value, grab, 0 dB mark.
  local dl=I.GetWindowDrawList(ctx)
  local frame=I.GetStyleColor(ctx,active and I.Col_FrameBgActive or hovered and I.Col_FrameBgHovered or I.Col_FrameBg)
  local grab=I.GetStyleColor(ctx,active and I.Col_SliderGrabActive or I.Col_SliderGrab)
  I.DrawList_AddRectFilled(dl,x0,y0,x0+w,y0+h,frame,2)
  local gy=y0+h-volume_pos(db)*h
  gy=math.max(y0+3,math.min(y0+h-3,gy))
  I.DrawList_AddRectFilled(dl,x0,gy,x0+w,y0+h,(grab&0xffffff00)|0x40,2)
  I.DrawList_AddRectFilled(dl,x0,gy-3,x0+w,gy+3,grab,2)
  local zero_y=y0+h-VOL_ZERO_AT*h
  I.DrawList_AddLine(dl,x0+w,zero_y,x0+w+3,zero_y,theme.muted,1)
  local db_text
  if gain<=0 or db<=VOL_DB_MIN+.05 then db_text='-inf'
  elseif math.abs(db)<.05 then db_text='0.0'
  else db_text=string.format('%+.1f',db) end
  -- While the value changes, the tooltip shows it at once; otherwise the usual delayed help.
  tip(T('Volume %s dB. Drag: slow, Shift: fine. Double click: 0 dB.',db_text))
  -- The value in small digits at the bottom of the fader: always when it is not 0 dB,
  -- for one second after it returned to 0 dB.
  if new_db~=H.volume_last_db then H.volume_last_db=new_db;H.volume_changed_at=r.time_precise() end
  local at_zero=db_text=='0.0'
  if not at_zero or (r.time_precise()-(H.volume_changed_at or -10))<1 then
    local small=db_text=='-inf' and '-inf' or math.abs(db)>=9.95 and string.format('%+d',math.floor(db+.5)) or db_text
    local size=math.max(8,math.floor(I.GetFontSize(ctx)*.75))
    local font=I.GetFont(ctx)
    local tw=I.CalcTextSize(ctx,small)*size/I.GetFontSize(ctx)
    I.DrawList_AddTextEx(dl,font,size,x0+math.max(0,(w-tw)/2),y0+h-size-2,theme.text,small)
  end
end
local function tuner_ui(it,enabled,total_width,key_h)
  if selected_tuner_item_key~=(it and it.key) then selected_tuner_note=nil;selected_tuner_item_key=it and it.key end
  local path=it and it.meta.preview or ''
  if enabled and exists(path) and tuner_cache[path]==nil then
    tuner_cache[path]={pending=true};push_action{op='tuner_detect',path=path}
  end
  local detected=enabled and tuner_cache[path] and tuner_cache[path].note
  local key='—'
  if detected then
    for n,note in ipairs(Tuner.notes) do if note==detected then key=Tuner.notes[(n-1+preview_pitch)%12+1];break end end
  end
  total_width=total_width or I.GetContentRegionAvail(ctx)
  local note_width=math.max(15,(total_width-34-13)/12)
  local key_height=key_h or math.max(60,math.min(78,note_width*3))
  I.PushStyleVar(ctx,I.StyleVar_ItemSpacing,1,4)
  I.BeginDisabled(ctx,not enabled)
  I.PushStyleVar(ctx,I.StyleVar_FrameBorderSize,1)
  I.PushStyleColor(ctx,I.Col_Border,0x369cffff)
  I.Button(ctx,key:gsub('#','')..'##detected_key',34,key_height)
  I.PopStyleColor(ctx);I.PopStyleVar(ctx)
  tip(T('Preview key including Pitch'))
  for _,note in ipairs(Tuner.notes) do
    I.SameLine(ctx)
    local x,y=I.GetCursorScreenPos(ctx)
    local black=note:find('#',1,true)~=nil
    I.PushStyleColor(ctx,I.Col_Button,black and blend(theme.bg,0x000000ff,.30) or 0xd9dedfff)
    I.PushStyleColor(ctx,I.Col_ButtonHovered,black and theme.hover or 0xf1f3f3ff)
    I.PushStyleColor(ctx,I.Col_ButtonActive,black and theme.active or 0xc4ccccff)
    local clicked=I.Button(ctx,'##tuner_'..note,note_width,key_height)
    I.PopStyleColor(ctx,3)
    local draw=I.GetWindowDrawList(ctx)
    local color=not enabled and blend(theme.bg,theme.text,.30) or
      black and theme.text or 0x353b3dff
    local label=note:gsub('#','')
    local tw=I.CalcTextSize(ctx,label)
    I.DrawList_AddText(draw,x+(note_width-tw)/2,y+(key_height-I.GetTextLineHeight(ctx))/2,color,label)
    if clicked then
      local reset=note==selected_tuner_note
      local offset=reset and 0 or (Tuner.offset(detected,note) or 0)
      preview_pitch=offset;selected_tuner_note=reset and nil or note
      push_action{op='pitch',value=offset}
    end
    if enabled and note==selected_tuner_note then
      local pulse=.58+.22*(1+math.sin(r.time_precise()*4))/2
      I.DrawList_AddRect(draw,x+1,y+1,x+note_width-1,y+key_height-1,blend(theme.bg,0xff4058ff,pulse),2,0,2)
    end
  end
  I.EndDisabled(ctx);I.PopStyleVar(ctx)
end
-- Right part of the bottom panel: tuner keys on top; pitch and tags in one row below.
function H.bottom_tools(x,y,w,h)
  local targets=selection_items();local single=#targets==1
  local it=single and targets[1] or nil
  local row_h=I.GetFrameHeight(ctx)
  I.SetCursorScreenPos(ctx,x,y)
  tuner_ui(it,single and it.kind~='Action',w,math.max(20,h-row_h-4))
  I.SetCursorScreenPos(ctx,x,y+h-row_h)
  I.PushItemWidth(ctx,math.floor(w*.4))
    I.BeginDisabled(ctx,not it or it.kind=='Action')
    local pitch_changed,pitch_value
    if (I.GetKeyMods(ctx)&I.Mod_Ctrl)~=0 then
      pitch_changed,pitch_value=I.DragDouble(ctx,'##preview_pitch',preview_pitch,.01,-12,12,'%.2f',I.SliderFlags_NoInput or 0)
    else
      pitch_changed,pitch_value=I.SliderInt(ctx,'##preview_pitch',math.floor(preview_pitch+.5),-12,12,'%d',I.SliderFlags_NoInput or 0)
    end
    local px1,py1=I.GetItemRectMin(ctx)
    local px2,py2=I.GetItemRectMax(ctx)
    local pmx,pmy=I.GetMousePos(ctx)
    local reset_pitch=I.IsMouseDoubleClicked(ctx,0) and pmx>=px1 and pmx<=px2 and pmy>=py1 and pmy<=py2
    if reset_pitch then
      pitch_reset_latch=true
      preview_pitch=0;selected_tuner_note=nil;push_action{op='pitch',value=0}
    elseif pitch_changed and not pitch_reset_latch then
      preview_pitch=pitch_value;selected_tuner_note=nil;push_action{op='pitch',value=preview_pitch}
    end
    if not I.IsMouseDown(ctx,0) then pitch_reset_latch=false end
    tip(T('Ctrl + drag: cents. Double-click: reset to 0.'))
    I.EndDisabled(ctx)
  I.PopItemWidth(ctx)
  I.SameLine(ctx,0,4)
  I.SetNextItemWidth(ctx,math.max(40,x+w-I.GetCursorScreenPos(ctx)))
  I.BeginDisabled(ctx,not it)
  local edited,tags=I.InputTextWithHint(ctx,'##tags',T('Tags: genre, instrument, BPM, notes...'),it and it.meta.tags or '')
  if edited and it then it.meta.tags=tags;C.refresh(it);S.dirty=true end
  if I.IsItemDeactivatedAfterEdit(ctx) then save() end
  if I.IsItemActive(ctx) then S.pending=nil end
  tip(T('Tags: instrument, genre, BPM, notes. Search includes this field.'))
  I.EndDisabled(ctx)
end
end
