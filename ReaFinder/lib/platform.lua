-- @author Place2b
-- Shared filesystem and process operations for macOS and Windows.
local M={}
function M.windows(r) return r.GetOS():match('Win')~=nil end
function M.mac(r) return r.GetOS():match('OSX')~=nil or r.GetOS():match('macOS')~=nil end
function M.normalize(path) return ((path or ''):gsub('\\','/')) end
function M.join(a,b) return M.normalize(a):gsub('/+$','')..'/'..M.normalize(b):gsub('^/+','') end
function M.parent(path) return M.normalize(path):match('^(.*)/[^/]+$') end
function M.exists(path)
  local f=type(path)=='string' and path~='' and io.open(path,'rb')
  if f then f:close();return true end
  return false
end
function M.valid_name(name)
  if type(name)~='string' or name=='' or name:find('[%c<>:"/\\|?*]') or name:find('[%. ]$') then return false end
  local base=(name:match('^[^%.]+') or name):upper()
  return not (base=='CON' or base=='PRN' or base=='AUX' or base=='NUL' or base:match('^COM[1-9]$') or base:match('^LPT[1-9]$'))
end
function M.safe_name(name)
  name=(name or ''):gsub('[%c<>:"/\\|?*]','_'):gsub('^%s+',''):gsub('[%. ]+$','')
  if not M.valid_name(name) then name='_'..name end
  if name=='_' then name='Template' end
  return name
end
function M.quote(value)
  assert(type(value)=='string' and not value:find('["\r\n]'),'Unsupported quote or newline in process argument')
  -- Double trailing backslashes for the Windows command-line argument parser.
  return '"'..value:gsub('(\\+)$','%1%1')..'"'
end
local function shell(value)
  assert(not value:find('[\r\n]'),'Unsupported newline in shell argument')
  return "'"..value:gsub("'","'\\''").."'"
end
local function ps(value) return "'"..value:gsub("'","''").."'" end
local function encoded(script)
  local bytes={}
  for _,code in utf8.codes(script) do
    if code>0xffff then
      code=code-0x10000
      local hi,lo=0xd800+(code>>10),0xdc00+(code&1023)
      bytes[#bytes+1]=string.pack('<I2I2',hi,lo)
    else bytes[#bytes+1]=string.pack('<I2',code) end
  end
  local data=table.concat(bytes)
  local chars='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
  local out={}
  for n=1,#data,3 do
    local a,b,c=data:byte(n,n+2);local value=(a<<16)|((b or 0)<<8)|(c or 0)
    out[#out+1]=chars:sub((value>>18)+1,(value>>18)+1)
    out[#out+1]=chars:sub(((value>>12)&63)+1,((value>>12)&63)+1)
    out[#out+1]=b and chars:sub(((value>>6)&63)+1,((value>>6)&63)+1) or '='
    out[#out+1]=c and chars:sub((value&63)+1,(value&63)+1) or '='
  end
  return table.concat(out)
end
function M.powershell(script)
  return 'powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand '..encoded(script)
end
local function success(reply) return type(reply)=='string' and reply:match('^0[\r\n]')~=nil end
function M.executable(r)
  local base=M.normalize(r.GetExePath())
  local candidates=M.mac(r) and {base..'/REAPER.app/Contents/MacOS/REAPER',base..'/REAPER',base}
    or {base..(M.windows(r) and '/reaper.exe' or '/reaper')}
  for _,candidate in ipairs(candidates) do if M.exists(candidate) then return candidate end end
  error('Cannot locate REAPER executable under '..base)
end
local function arguments(args,quote)
  local out={};for _,arg in ipairs(args) do out[#out+1]=quote(arg) end;return table.concat(out,' ')
end
-- Store a PID for this exact job. Never stop REAPER by process name alone.
function M.launch(r,exe,args,pidfile,wait)
  local command
  if M.windows(r) then
    local script="$ErrorActionPreference='Stop';$p=Start-Process -FilePath "..ps(exe)..
      ' -ArgumentList '..ps(arguments(args,M.quote))..' -WindowStyle Hidden -PassThru;'
    script=script..'[IO.File]::WriteAllText('..ps(pidfile)..",[string]$p.Id,[Text.Encoding]::ASCII);"
    if wait then script=script..'$p.WaitForExit();exit $p.ExitCode' end
    command=M.powershell(script)
  else
    local script='echo $$ > '..shell(pidfile)..'; exec '..shell(exe)..' '..arguments(args,shell)
    if not wait then script='('..script..') >/dev/null 2>&1 &' end
    -- ExecProcess parses quoted arguments, so keep the script in a file to
    -- preserve nested quotes and literal dollar signs without another parser.
    local path=pidfile..'.sh'
    local file=assert(io.open(path,'wb'));assert(file:write('#!/bin/sh\n'..script..'\n'));assert(file:close())
    command='/bin/sh '..M.quote(path)
  end
  local reply=r.ExecProcess(command,wait and 0 or 5000)
  if not success(reply) then return false,'Cannot run background REAPER: '..tostring(reply) end
  return true
end
local function stop_pid(r,pidfile,marker)
  local file=io.open(pidfile,'rb');if not file then return false,'PID file unavailable' end
  local pid=file:read('*a');file:close();pid=pid:match('^%s*(%d+)%s*$')
  if not pid then return false,'Invalid PID file' end
  local reply
  if M.windows(r) then
    local script="$ErrorActionPreference='Stop';$p=Get-CimInstance Win32_Process -Filter "..ps('ProcessId = '..pid)..';'..
      'if($null -eq $p){exit 0};if($p.Name -ine '..ps('reaper.exe')..' -or [string]::IsNullOrEmpty($p.CommandLine) -or '..
      "$p.CommandLine.Replace('\\','/').IndexOf("..ps(M.normalize(marker))..",[StringComparison]::OrdinalIgnoreCase) -lt 0){exit 3};"..
      'Stop-Process -Id '..pid..' -ErrorAction Stop'
    reply=r.ExecProcess(M.powershell(script),5000)
  else
    local inspect=r.ExecProcess('/bin/ps -p '..pid..' -o command=',2000) or ''
    if inspect:match('^1[\r\n]') then return true end
    local command=inspect:match('^0[\r\n]+(.*)')
    if not command or not command:find(marker,1,true) or not command:find('REAPER',1,true) then return false,'Process identity mismatch' end
    reply=r.ExecProcess('/bin/kill -TERM '..pid,2000)
  end
  return success(reply),success(reply) and nil or 'Could not stop verified job process'
end
function M.cancel(r,job)
  local f,why=io.open(M.join(job.folder,'cancel'),'wb');if not f then return false,why end
  f:write('cancel');f:close()
  -- A render in a tab of this REAPER stops on the cancel file; there is no process to stop.
  if job.in_tab then return true end
  local render=M.join(job.folder,'render.pid')
  if M.exists(render) then
    local stopped,err=stop_pid(r,render,M.join(job.folder,'render.rpp'))
    if not stopped then return false,err end
  end
  -- Persistent worker: one PID file and one script for all jobs (preview.lua P.launch).
  if job.worker_pid then return stop_pid(r,job.worker_pid,job.worker_script) end
  return stop_pid(r,M.join(job.folder,'worker.pid'),M.join(job.folder,'run.lua'))
end
function M.created_date(r,path)
  local command
  if M.windows(r) then
    command=M.powershell("$ErrorActionPreference='Stop';(Get-Item -LiteralPath "..ps(path)..").CreationTime.ToString('yyyy-MM-dd')")
  elseif M.mac(r) then command='/usr/bin/stat -f %SB -t %Y-%m-%d '..M.quote(path)
  else return '—' end
  local reply=r.ExecProcess(command,2000) or ''
  return reply:match('^0[\r\n]+(%d%d%d%d%-%d%d%-%d%d)') or '—'
end
-- Removes an empty folder. Lua's os.remove does that on macOS; Windows needs rmdir (never /S).
function M.remove_dir(r,path)
  if os.remove(path) then return true end
  if not M.windows(r) then return false end
  local native=(M.normalize(path):gsub('/+$',''):gsub('/','\\'))
  return success(r.ExecProcess('cmd.exe /C rmdir '..M.quote(native),2000))
end
function M.open_folder(r,path)
  if r.CF_ShellExecute then r.CF_ShellExecute(path);return true,path end
  local command=M.windows(r) and M.powershell("$ErrorActionPreference='Stop';Start-Process -FilePath 'explorer.exe' -ArgumentList "..ps(M.quote(path)))
    or '/usr/bin/open '..M.quote(path)
  local reply=r.ExecProcess(command,2000)
  return success(reply),success(reply) and path or 'Could not open folder'
end
return M
