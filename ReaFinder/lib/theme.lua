-- @author Place2b
-- ReaFinder module. Colours from the REAPER theme, toolbar icons, buttons, tooltips and the toast notice.
-- Loaded by ReaFinder.lua as dofile(...)(S). S is the shared context: state used by several
-- modules lives in S fields, values that never change are copied into locals below.
return function(S)
local I,ctx,r,TS,dir,icons,load_image,save,settings=S.I,S.ctx,S.r,S.TS,S.dir,S.icons,S.load_image,S.save,S.settings
-- Tooltips appear after the mouse rests on the same item, like Windows (about 0.5 s).
local TOOLTIP_DELAY=.5
local tip_key,tip_since,tip_seen=nil,0,0
local function tip_ready()
  if not I.IsItemHovered(ctx) then return false end
  local x,y=I.GetItemRectMin(ctx)
  local key=math.floor(x)..':'..math.floor(y)
  local now=r.time_precise()
  if key~=tip_key or now-tip_seen>.2 then tip_key=key;tip_since=now end
  tip_seen=now
  return now-tip_since>=TOOLTIP_DELAY
end
local function tip(text) if tip_ready() then I.SetTooltip(ctx,text) end end
local theme={}
S.next_theme_update=0
S.rgba=function(key,fallback)
  local native=r.GetThemeColor(key,0)
  if native==-1 then return fallback end
  local red,green,blue=r.ColorFromNative(native)
  return (red<<24)|(green<<16)|(blue<<8)|255
end
local function blend(a,b,t)
  local out=255
  for _,shift in ipairs({24,16,8}) do
    local x=(a>>shift)&255;local y=(b>>shift)&255
    out=out|(math.floor(x+(y-x)*t+.5)<<shift)
  end
  return out
end
local function theme_push()
  if r.time_precise()>=S.next_theme_update then
    if not settings.background_color then
      settings.background_color=S.rgba('col_tracklistbg',0x333333ff)
      save()
    end
    theme.bg=settings.background_color
    theme.list=blend(S.rgba('genlist_bg',theme.bg),0xFFFFFFFF,.075)
    local original_text=S.rgba('genlist_fg',0xC0C0C0FF)
    local brightness=math.max(0,math.min(2,settings.text_brightness or 1))
    theme.text=brightness<=1 and blend(theme.bg,original_text,brightness) or blend(original_text,0xffffffff,brightness-1)
    theme.selection=settings.selected_color or S.rgba('genlist_selbg',0xEBEBEBFF)
    -- Row selection is dimmer than the theme colour: 40% towards the list background.
    theme.row_selection=blend(theme.selection,theme.list,.4)
    theme.selected_text=S.rgba('genlist_selfg',0x494949FF)
    theme.accent=settings.accent_color or S.rgba('col_toolbar_text_on',theme.text)
    theme.button=blend(theme.bg,theme.text,.11)
    theme.hover=blend(theme.bg,theme.text,.23)
    theme.active=blend(theme.bg,theme.text,.32)
    theme.muted=blend(theme.bg,theme.text,.67)
    theme.border=blend(theme.bg,theme.text,.16)
    S.next_theme_update=r.time_precise()+1
  end
  local colors={WindowBg=theme.bg,ChildBg=theme.bg,PopupBg=theme.bg,
    Text=theme.text,TextDisabled=theme.muted,Border=theme.border,
    FrameBg=blend(theme.bg,0x000000FF,.16),FrameBgHovered=theme.button,FrameBgActive=theme.hover,
    Button=theme.button,ButtonHovered=theme.hover,ButtonActive=theme.active,
    Header=theme.hover,HeaderHovered=theme.button,HeaderActive=theme.active,
    CheckMark=theme.accent,SliderGrab=theme.muted,SliderGrabActive=theme.accent,
    Separator=theme.border,SeparatorHovered=theme.accent,SeparatorActive=theme.accent,
    ResizeGrip=theme.border,ResizeGripHovered=theme.muted,ResizeGripActive=theme.accent,
    ScrollbarBg=theme.bg,ScrollbarGrab=theme.button,ScrollbarGrabHovered=theme.hover,ScrollbarGrabActive=theme.active,
    TableHeaderBg=theme.bg,TableBorderStrong=theme.border,TableBorderLight=theme.border,
    TableRowBg=theme.list,TableRowBgAlt=blend(theme.list,theme.text,.025),
    TextSelectedBg=theme.hover,TitleBg=theme.bg,TitleBgActive=theme.button}
  local count=0
  for name,color in pairs(colors) do I.PushStyleColor(ctx,I['Col_'..name],color);count=count+1 end
  return count
end
local function themed_button(label,w,h,highlight)
  local accent=highlight==true or label:match('^SSD')
  I.PushStyleColor(ctx,I.Col_Text,accent and theme.accent or theme.text)
  local clicked=I.Button(ctx,label,w,h)
  I.PopStyleColor(ctx)
  return clicked
end
-- Toolbar images: Images/RF_<icon>.png, a strip of three square frames like a classic REAPER
-- toolbar (90x30): normal, mouse-over, pressed/on. No file: the built-in vector icon is drawn.
local strips={}
local function icon_strip(icon)
  local s=strips[icon]
  if s==nil then
    s=false
    -- RF_stop.png or RF_Stop.png: macOS file names are case-sensitive.
    s=load_image(dir..'Images/RF_'..icon..'.png') or
      load_image(dir..'Images/RF_'..icon:gsub('^%l',string.upper)..'.png') or false
    strips[icon]=s
  end
  return s or nil
end
-- Icon places. A frame of exactly this size is drawn 1:1: tree and table cells 16 px
-- (strip 48x16), toolbar buttons Play, Stop, Settings, Media Explorer 20 px (strip 60x20).
-- 90x30 strips (30 px frames) are drawn at exactly half size, 15 px, everywhere.
local ICON_TREE,ICON_CELL,ICON_TOOL=16,16,20
-- Strips are drawn 1:1 at whole-pixel positions. Any other size goes through linear
-- filtering on the GPU and blurs pixel art (24 px drawn at 18 px, or at x.5).
local strip_dims={}
local function strip_frame_size(strip)
  local d=strip_dims[strip]
  if not d then
    local ok,w,h=pcall(I.Image_GetSize,strip)
    d=ok and w and {math.floor(w/3),math.floor(h)} or {24,24}
    strip_dims[strip]=d
  end
  return d[1],d[2]
end
-- Draws frame 0..2 centred on (cx,cy) inside a square of box px; returns the drawn width.
-- A frame that fits the box is drawn 1:1. A larger one is divided by a whole number (1/2,
-- 1/3...): every screen pixel then averages an exact block of source pixels. A fractional
-- ratio (30 -> 16) smears pixel art, and ReaImGui has no nearest-neighbour filter.
local function draw_strip(draw,strip,cx,cy,frame,tint,box)
  local w,h=strip_frame_size(strip)
  if box and (w>box or h>box) then
    local n=math.ceil(math.max(w,h)/box)
    w,h=math.floor(w/n),math.floor(h/n)
  end
  local x,y=math.floor(cx-w/2+.5),math.floor(cy-h/2+.5)
  I.DrawList_AddImage(draw,strip,x,y,x+w,y+h,frame/3,0,(frame+1)/3,1,tint or 0xffffffff)
  return w
end
-- Short table cells: the whole cell is the button, no background, content centred.
-- Images/RF_<icon>.png (90x30 strip) replaces the text when present.
local function cell_button(id,text,h,color,icon,toggled)
  local w=I.GetContentRegionAvail(ctx)
  local x,y=I.GetCursorScreenPos(ctx)
  local clicked=I.InvisibleButton(ctx,'##'..id,math.max(1,w),h)
  local hovered,active=I.IsItemHovered(ctx),I.IsItemActive(ctx)
  local draw=I.GetWindowDrawList(ctx)
  local strip=icon and icon_strip(icon)
  if strip then
    draw_strip(draw,strip,x+w/2,y+h/2,(toggled or active) and 2 or hovered and 1 or 0,nil,ICON_CELL)
  else
    local tw,th=I.CalcTextSize(ctx,text)
    I.DrawList_AddText(draw,x+(w-tw)/2,y+(h-th)/2,hovered and theme.text or color or theme.muted,text)
  end
  return clicked
end
local function icon_button(id,icon,size,active,enabled)
  size=size or 28
  local x,y=I.GetCursorScreenPos(ctx)
  local strip=icon_strip(icon)
  if strip then
    local clicked=I.InvisibleButton(ctx,'##'..id,size,size)
    local frame=(active or I.IsItemActive(ctx)) and 2 or I.IsItemHovered(ctx) and 1 or 0
    if enabled==false then frame=0 end
    -- Settings gear turns: RF_settings.png, 'RF_settings frame 2.png', 'RF_settings frame 3.png'
    -- are three rotation steps, each a strip normal/hover/open. Hover turns the hover column,
    -- open Settings turns the open column, 10 steps per second. At rest: first step, normal.
    if icon=='settings' and frame>0 then
      local steps={strip,icon_strip('settings frame 2'),icon_strip('settings frame 3')}
      strip=steps[math.floor(r.time_precise()*10)%3+1] or strip
    end
    draw_strip(I.GetWindowDrawList(ctx),strip,x+size/2,y+size/2,frame,enabled==false and 0xffffff60 or nil,size)
    return clicked
  end
  local clicked=I.Button(ctx,'##'..id,size,size)
  local draw=I.GetWindowDrawList(ctx)
  local color=enabled==false and blend(theme.bg,theme.text,.30) or active and theme.accent or theme.muted
  local cx,cy=x+size/2,y+size/2
  local half=size*.25
  if (icon=='settings' or icon=='folder_open') and icons[icon=='settings' and 'settings' or 'media'] then
    local image=icons[icon=='settings' and 'settings' or 'media']
    local w,h,u1,v1,u2,v2
    if icon=='folder_open' then
      w,h=size*.72,size*.545;u1,v1,u2,v2=.167,.226,.833,.73
    else
      w,h=size*.70,size*.74;u1,v1,u2,v2=0,0,.947,1
    end
    I.DrawList_AddImage(draw,image,cx-w/2,cy-h/2,cx+w/2,cy+h/2,u1,v1,u2,v2,0xffffffff)
    if icon=='settings' and active then
      local alpha=math.floor(105+90*(1+math.sin(r.time_precise()*4.5))/2)
      local glow=(0x369cff00 | alpha)
      I.DrawList_AddRect(draw,x+1,y+1,x+size-1,y+size-1,glow,3,0,1.8)
    end
    return clicked
  end
  if icon=='play' then
    I.DrawList_AddTriangleFilled(draw,cx-half*.65,cy-half*1.12,cx-half*.65,cy+half*1.12,cx+half*1.08,cy,color)
  elseif icon=='loop' or icon=='rescan' then
    for n=0,19 do
      local a=-math.pi*.28+n*math.pi*1.65/20
      local b=-math.pi*.28+(n+1)*math.pi*1.65/20
      I.DrawList_AddLine(draw,cx+math.cos(a)*half,cy+math.sin(a)*half,
        cx+math.cos(b)*half,cy+math.sin(b)*half,color,2)
    end
    I.DrawList_AddTriangleFilled(draw,cx+half*.52,cy-half*.98,cx+half*1.30,cy-half*.73,cx+half*.56,cy-half*.29,color)
  elseif icon=='settings' then
    I.DrawList_AddCircleFilled(draw,cx,cy,half*.88,color,24)
    for n=0,7 do
      local a=n*math.pi/4
      I.DrawList_AddLine(draw,cx+math.cos(a)*half*.72,cy+math.sin(a)*half*.72,
        cx+math.cos(a)*half*1.23,cy+math.sin(a)*half*1.23,color,2.8)
    end
    I.DrawList_AddCircleFilled(draw,cx,cy,half*.33,theme.button,16)
  elseif icon=='clear' then
    I.DrawList_AddLine(draw,cx-half,cy-half,cx+half,cy+half,color,2)
    I.DrawList_AddLine(draw,cx+half,cy-half,cx-half,cy+half,color,2)
  elseif icon=='reset' then
    I.DrawList_AddLine(draw,cx-half,cy+half*.8,cx-half,cy-half*.8,color,2)
    I.DrawList_AddTriangleFilled(draw,cx+half,cy-half,cx+half,cy+half,cx-half*.55,cy,color)
  elseif icon=='stop' then I.DrawList_AddRectFilled(draw,cx-half,cy-half,cx+half,cy+half,color)
  elseif icon=='pause' then
    I.DrawList_AddRectFilled(draw,cx-half,cy-half,cx-half*.2,cy+half,color)
    I.DrawList_AddRectFilled(draw,cx+half*.2,cy-half,cx+half,cy+half,color)
  elseif icon=='recent' then
    I.DrawList_AddCircle(draw,cx,cy,half+1,color,24,1.5)
    I.DrawList_AddLine(draw,cx,cy,cx,cy-half*.7,color,1.5)
    I.DrawList_AddLine(draw,cx,cy,cx+half*.7,cy+half*.3,color,1.5)
  elseif icon=='all' then
    for a=0,1 do for b=0,1 do
      local px,py=cx-half+a*(half+2),cy-half+b*(half+2)
      I.DrawList_AddRect(draw,px,py,px+half-1,py+half-1,color)
    end end
  elseif icon=='favorite' then
    for n=0,9 do
      local a=-math.pi/2+n*math.pi/5
      local b=-math.pi/2+(n+1)*math.pi/5
      local ra=n%2==0 and half+1 or half*.45
      local rb=(n+1)%2==0 and half+1 or half*.45
      I.DrawList_AddLine(draw,cx+math.cos(a)*ra,cy+math.sin(a)*ra,cx+math.cos(b)*rb,cy+math.sin(b)*rb,color,1.5)
    end
  elseif icon=='down' then
    I.DrawList_AddTriangleFilled(draw,cx-half,cy-half*.4,cx+half,cy-half*.4,cx,cy+half*.6,color)
  elseif icon=='folder_open' then
    I.DrawList_AddRectFilled(draw,cx-half*1.25,cy-half*.82,cx-half*.42,cy-half*.48,color,1)
    I.DrawList_AddRectFilled(draw,cx-half*1.25,cy-half*.57,cx+half*1.18,cy+half*.68,color,2)
    I.DrawList_AddLine(draw,cx-half*.92,cy-half*.17,cx+half*.80,cy-half*.17,theme.button,1.2)
  end
  return clicked
end
-- Waveform help: RF_Mouse.png (first frame) with 'Play' over its left button and 'Stop' on the right.
local function mouse_tip()
  if not tip_ready() then return end
  if not I.BeginTooltip(ctx) then return end
  local strip=icon_strip('mouse')
  local play,stop=S.T('Play'),S.T('Stop')
  local pw,th=I.CalcTextSize(ctx,play)
  local sw=I.CalcTextSize(ctx,stop)
  local icon,gap=16,4
  local x,y=I.GetCursorScreenPos(ctx)
  local h=math.max(icon,th)
  I.Dummy(ctx,pw+gap+icon+gap+sw,h)
  local draw=I.GetWindowDrawList(ctx)
  -- Labels at the height of the mouse buttons (upper half of the icon).
  local ty=y+math.max(0,(icon/2-th)/2)
  I.DrawList_AddText(draw,x,ty,theme.text,play)
  if strip then draw_strip(draw,strip,x+pw+gap+icon/2,y+h/2,0,nil,icon)
  else I.DrawList_AddRect(draw,x+pw+gap+3,y,x+pw+gap+icon-3,y+icon,theme.text,5) end
  I.DrawList_AddText(draw,x+pw+gap+icon+gap,ty,theme.text,stop)
  I.EndTooltip(ctx)
end
local function inform(message)
  local x,y=I.GetMousePos(ctx)
  S.toast={message=message,until_time=r.time_precise()+3,x=x+14,y=y+14}
  S.status=message
end
local function notice_ui()
  if not S.toast then return end
  if r.time_precise()>S.toast.until_time or I.IsMouseClicked(ctx,0) or I.IsMouseClicked(ctx,1) then S.toast=nil;return end
  I.SetNextWindowPos(ctx,S.toast.x,S.toast.y,I.Cond_Always)
  I.SetNextWindowSizeConstraints(ctx,100,0,420,200)
  local shown=I.Begin(ctx,'##ReaFinder_notice',nil,I.WindowFlags_NoDecoration | I.WindowFlags_AlwaysAutoResize |
    I.WindowFlags_NoSavedSettings | I.WindowFlags_NoFocusOnAppearing | I.WindowFlags_NoNav)
  if shown then
    I.TextWrapped(ctx,TS(S.toast.message))
    I.End(ctx)
  end
end
S.tip_ready,S.tip,S.theme,S.blend,S.theme_push,S.themed_button=tip_ready,tip,theme,blend,theme_push,themed_button
S.icon_strip,S.ICON_TREE,S.ICON_CELL,S.draw_strip,S.cell_button=icon_strip,ICON_TREE,ICON_CELL,draw_strip,cell_button
S.icon_button,S.inform,S.notice_ui,S.mouse_tip=icon_button,inform,notice_ui,mouse_tip
end
