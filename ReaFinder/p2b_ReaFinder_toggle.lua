-- @description ReaFinder: show/hide window (assign F5 here). Starts ReaFinder if it is not running.
-- @version 1.0
-- @author Place2b
-- @about Hiding keeps ReaFinder running in the background: index, queue and preview stay loaded.
local r=reaper
local alive=tonumber(r.GetExtState('ReaFinder','alive'))
if alive and r.time_precise()-alive<2 then
  -- ReaFinder polls this key every frame and shows or hides its window.
  r.SetExtState('ReaFinder','toggle','1',false)
  return
end
local cmd=0
local id=r.GetExtState('ReaFinder','command')
if id~='' then cmd=r.NamedCommandLookup('_'..id) end
if cmd==0 then
  local section=r.SectionFromUniqueID(0)
  for i=0,200000 do
    local c,name=r.kbd_enumerateActions(section,i)
    if not c or c<=0 then break end
    if name and name:match('ReaFinder%.lua$') then cmd=c;break end
  end
end
if cmd>0 then r.Main_OnCommand(cmd,0)
else r.MB('Add ReaFinder.lua to the Actions list first.','ReaFinder',0) end
