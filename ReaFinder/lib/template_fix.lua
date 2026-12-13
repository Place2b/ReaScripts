-- @author Place2b
-- ReaFinder: prepares a track template for an unattended render. REAPER asks about missing
-- media, missing plugins and missing track icons while it loads a template; in a batch every
-- question stops the queue. M.prepare rewrites the scratch copy so nothing is asked:
--   missing media   -> the innermost <SOURCE block points to a short silent placeholder WAV;
--   missing plugin  -> the FX is loaded offline (BYPASS second field = 1);
--   missing icon    -> TRACKIMGFN points to a placeholder PNG.
-- Every change is listed in fixes, and M.restore puts the original text back into the
-- per-track templates written from the loaded project, so they keep the user's references.
-- Pure Lua: file checks and the installed plugin list come in through opts.
-- opts.fix_media=false / opts.fix_fx=false keep REAPER's own questions for media and plugins.
local M={}

local function trim(s) return (s:match('^%s*(.-)%s*$')) end
local function basename(s) return (s:gsub('\\','/'):match('([^/]*)$') or s) end

-- Installed plugins from REAPER (EnumInstalledFX, REAPER 6.37+): display names and file names.
-- nil when the list is unavailable: then no plugin is treated as missing.
function M.installed_fx(r)
  if not (r and r.EnumInstalledFX) then return nil end
  local set={names={},files={}}
  local n=0
  while true do
    local ok,name,ident=r.EnumInstalledFX(n)
    if not ok then break end
    if name then set.names[name:lower()]=true end
    if ident and ident~='' then
      local id=ident:lower():gsub('<.*$','')
      set.files[id]=true;set.files[basename(id)]=true
    end
    n=n+1
  end
  if n==0 then return nil end
  return set
end

-- Name and file of an FX line: <VST "VSTi: Serum (Xfer Records)" Serum_x64.dll 0 "" ...
local function fx_header(line)
  local kind,rest=line:match('^%s*<(%u+)%s+(.*)$')
  if not kind then return nil end
  local known={VST=true,AU=true,CLAP=true,JS=true,LV2=true,DX=true}
  if not known[kind] then return nil end
  local name,after=rest:match('^"([^"]*)"%s*(.*)$')
  if not name then name,after=rest:match('^(%S+)%s*(.*)$') end
  local file=after and (after:match('^"([^"]*)"') or after:match('^(%S+)')) or ''
  return kind,name or '',file or ''
end

local function fx_missing(kind,name,file,opts)
  if kind=='JS' then
    -- JS: the first field is the effect path under <resource>/Effects.
    if opts.js_exists then return not opts.js_exists(name) end
    return false
  end
  local set=opts.installed
  if not set then return false end
  if set.names[name:lower()] then return false end
  local f=file:lower():gsub('<.*$','')
  if f~='' and (set.files[f] or set.files[basename(f)]) then return false end
  return true
end

-- text: template text. opts: resolve_media(path)->path or nil, icon_exists(path)->bool,
-- installed (M.installed_fx), js_exists(path)->bool,
-- placeholder_media(n)->path, placeholder_icon(n)->path.
-- Returns new text and fixes {media={}, icons={}, fx={}, bypass={}}.
function M.prepare(text,opts)
  local lines={}
  local eol=text:find('\r\n',1,true) and '\r\n' or '\n'
  for line in (text..'\n'):gmatch('([^\n]*)\n') do lines[#lines+1]=line:gsub('\r$','') end
  if lines[#lines]=='' then lines[#lines]=nil end
  local fixes={media={},icons={},fx={},bypass={},unresolved={}}
  local stack={}
  local replace={} -- start index -> {finish=..., lines={...}}
  local last_bypass
  local pending_fx -- {bypass=index, original=line, name=...} until its FXID is seen
  local i=1
  while i<=#lines do
    local line=lines[i]
    local t=trim(line)
    if t:sub(1,1)=='<' then
      local tag=t:match('^<(%S+)') or ''
      local entry={start=i,tag=tag}
      local kind,name,file=fx_header(line)
      if kind and opts.fix_fx~=false and fx_missing(kind,name,file,opts) then
        fixes.fx[#fixes.fx+1]=name
        if last_bypass then
          local original=lines[last_bypass]
          local a,b,c=original:match('BYPASS%s+(%S+)%s+(%S+)%s*(%S*)')
          if a then
            lines[last_bypass]=original:gsub('BYPASS.*$','BYPASS '..a..' 1 '..(c~='' and c or '0'))
            pending_fx={bypass=last_bypass,original=original}
          end
        end
      end
      stack[#stack+1]=entry
    elseif t=='>' then
      local entry=table.remove(stack)
      if entry and entry.missing then
        local indent=lines[entry.start]:match('^(%s*)') or ''
        local original={}
        for k=entry.start,i do original[#original+1]=lines[k] end
        local n=#fixes.media+1
        local path=opts.placeholder_media(n)
        fixes.media[n]={path=entry.missing,placeholder=path,block=table.concat(original,'\n')}
        replace[entry.start]={finish=i,lines={indent..'<SOURCE WAVE',indent..'  FILE "'..path..'"',indent..'>'}}
      end
    else
      local media=t:match('^FILE "([^"]*)"')
      if media then
        local top=stack[#stack]
        local resolved=opts.resolve_media and opts.resolve_media(media)
        if resolved then
          if resolved~=media then lines[i]=line:gsub('FILE "[^"]*"',function() return 'FILE "'..resolved..'"' end,1) end
        elseif opts.fix_media~=false and top and top.tag=='SOURCE' and media~='' then
          top.missing=media
        elseif media~='' then
          -- Left for REAPER to ask about; still listed in the batch report.
          fixes.unresolved[#fixes.unresolved+1]=media
        end
      end
      local icon=t:match('^TRACKIMGFN "([^"]*)"')
      if icon and icon~='' and opts.icon_exists and not opts.icon_exists(icon) then
        local n=#fixes.icons+1
        local path=opts.placeholder_icon(n)
        fixes.icons[n]={path=icon,placeholder=path,line=line}
        lines[i]=line:gsub('TRACKIMGFN "[^"]*"',function() return 'TRACKIMGFN "'..path..'"' end,1)
      end
      if t:match('^BYPASS%s') then last_bypass=i end
      local guid=t:match('^FXID%s+(%b{})')
      if guid and pending_fx then
        fixes.bypass[guid]=pending_fx.original
        pending_fx=nil
      end
    end
    i=i+1
  end
  local out={}
  i=1
  while i<=#lines do
    local r=replace[i]
    if r then
      for _,l in ipairs(r.lines) do out[#out+1]=l end
      i=r.finish+1
    else out[#out+1]=lines[i];i=i+1 end
  end
  return table.concat(out,eol)..eol,fixes
end

local function escape(s) return (s:gsub('[%^%$%(%)%%%.%[%]%*%+%-%?]','%%%0')) end

-- Puts the user's references back into a track chunk taken from the loaded project.
function M.restore(text,fixes)
  if not fixes then return text end
  -- Placeholder source blocks -> original source blocks.
  for _,m in ipairs(fixes.media or {}) do
    local name=escape(basename(m.placeholder))
    text=text:gsub('(\n[ \t]*)<SOURCE WAVE[^\n]*\n[ \t]*FILE "[^"\n]*'..name..'"[^\n]*\n[ \t]*>',function(lead)
      return lead..(m.block:gsub('^%s*',''))
    end)
  end
  for _,icon in ipairs(fixes.icons or {}) do
    local name=escape(basename(icon.placeholder))
    text=text:gsub('TRACKIMGFN "[^"\n]*'..name..'"',function() return 'TRACKIMGFN "'..icon.path..'"' end)
  end
  if next(fixes.bypass or {}) then
    local lines={}
    for line in (text..'\n'):gmatch('([^\n]*)\n') do lines[#lines+1]=line end
    if lines[#lines]=='' then lines[#lines]=nil end
    local last
    for n,line in ipairs(lines) do
      local t=trim(line)
      if t:match('^BYPASS%s') then last=n end
      local guid=t:match('^FXID%s+(%b{})')
      if guid and last and fixes.bypass[guid] then
        local indent=lines[last]:match('^(%s*)') or ''
        lines[last]=indent..trim(fixes.bypass[guid])
      end
    end
    text=table.concat(lines,'\n')..(text:sub(-1)=='\n' and '\n' or '')
  end
  return text
end

-- Short silent mono WAV (0.1 s, 16 bit, 44.1 kHz) for missing media.
function M.write_silence(path)
  local frames=4410
  local data=string.rep('\0\0',frames)
  local header='RIFF'..string.pack('<I4',36+#data)..'WAVE'..
    'fmt '..string.pack('<I4I2I2I4I4I2I2',16,1,1,44100,88200,2,16)..
    'data'..string.pack('<I4',#data)
  local f=io.open(path,'wb');if not f then return false end
  f:write(header,data);f:close()
  return true
end

-- Human-readable lines for the batch report.
function M.describe(fixes,extra_fx)
  local out={}
  local seen={}
  for _,m in ipairs(fixes and fixes.media or {}) do out[#out+1]='media: '..m.path end
  for _,path in ipairs(fixes and fixes.unresolved or {}) do out[#out+1]='media: '..path end
  for _,name in ipairs(fixes and fixes.fx or {}) do
    if not seen[name] then out[#out+1]='plugin: '..name;seen[name]=true end
  end
  for _,name in ipairs(extra_fx or {}) do
    if not seen[name] then out[#out+1]='plugin: '..name;seen[name]=true end
  end
  for _,icon in ipairs(fixes and fixes.icons or {}) do out[#out+1]='icon: '..icon.path end
  return out
end

return M
