-- @description ReaFinder — searchable track templates, FX chains, projects and actions
-- @version 1.12.16-beta1
-- @author Place2b
-- @link https://github.com/Place2b/ReaScripts
-- @about
--   Browser for track templates, FX chains, projects and actions with audio previews and stems.
--   Requires ReaImGui 0.10+ and SWS Extension (both available through ReaPack). js_ReaScriptAPI is optional.
--   Keep the lib and Images folders alongside this file.
-- @provides
--   [main] p2b_ReaFinder_toggle.lua
--   lib/*.lua
--   Images/*.png
-- @changelog
--   Stem batches: the render tab closes right after the render, the next template starts at once, peaks are analysed in parallel; REAPER asks about missing media and plugins, report at the end.
--   Preview keeps playing when a template or audio is dragged or double-clicked in. Full-row selection, Ctrl+wheel row height, Up/Down plays, Normalize stem, clear-search button, Rescan next to the gear, new icons.
--   Start-up errors go to ReaFinder.log; code split into modules in lib/. Match BPM, Arrange sync, Repitch and the bottom panel removed for now.
--[[ TODO (полный список в ROADMAP.md)
  [~] 1.12.15: проверить в REAPER звезду по центру строки, звук при перетаскивании и двойном клике.
  [~] 1.12.14: проверить в REAPER пачку stems: следующий шаблон стартует сразу, пики предыдущих идут параллельно, отмена, отчёт.
  [~] 1.12.13: проверить в REAPER, что вкладка stems закрывается сразу после рендера, пики считаются после.
  [~] 1.12.12: проверить в REAPER обычный запуск (модули грузятся через loadfile/xpcall), тексты зависшего рендера во вкладке.
  [~] 1.12.9: проверить в REAPER пачку stems с недостающими сэмплами, плагинами и иконками (нет диалогов, отчёт в конце), отзывчивость после рендера, полосу «Пики N/M».
  [~] 1.12.8: проверить в REAPER яркость выделения, тултип с мышью, анимацию шестерёнки, Normalize stem, окно без нижней панели. Громкости нужно новое место.
  [~] 1.12.7-beta2: код разбит на модули lib/, проверить в REAPER, что всё работает как в beta1.
  [~] 1.12.7: проверить в REAPER полнострочное выделение, Ctrl+колесо, автоплей по стрелкам, звук после drop (лог 'resumed'), пропуск тихих stems.
  [~] 1.12.6: проверить в REAPER скрытую загрузку при старте, F5, цвета волны после переанализа, выделение без мигания.
  [~] 1.12.5: проверить в REAPER пересоздание stems (старые на месте при ошибке/отмене), old/, папку jobs, сохранение двух настроек.
  [~] 1.12.4: рендер во вкладке не закрывает REAPER и не трогает вкладку пользователя; правый клик выделяет строку; выделение stem.
  [~] 1.12.3: после рендера во вкладке прочитать tab.log задания (close check / tab closed).
  [~] 1.12.2: проверить, что ширины и порядок колонок сохраняются после перезапуска и при открытии Settings; автооткрытие с REAPER.
  [~] 1.12.1: проверить тюнер справа внизу, левую панель только с Settings, шестерёнку в строке поиска.
  [~] 1.12.0: проверить рендер во вкладке: вкладка открывается, рендер, вкладка закрывается, возврат в свой проект без вопросов о сохранении.
  [~] 1.11.9: проверить drop по геометрии Arrange (лог 'geometry:'), постоянный worker (второй рендер без запуска REAPER), цифры на фейдере, теги FOLDER/RD.
  [~] 1.11.7: проверить, что Render Queue Delay не появляется, превью видно сразу после рендера, звук стопится.
  [~] 1.11.5: проверить Dummy audio в worker (основной REAPER не теряет звук), рендер без MAIN !.rpp, фейдер громкости.
  [~] 1.11.4: проверить громкость в дБ и тумблеры у правого края строки поиска.
  [~] 1.11.3: проверить теги stems (KD, SD...) и раскладку строки поиска.
  [~] 1.11.2: проверить в REAPER вопрос для пустого шаблона, обрезку хвоста stems, паузу 4 s в worker.
  [~] 1.11.1: проверить в REAPER F5 (один нажим открыть/закрыть), отступ и выравнивание иконок дерева.
  [~] 1.11.0: проверить совместный master+stems рендер и задержку 4 s в REAPER на Windows/macOS.
  [ ] Контекстное меню: «Открыть проект темплейта», если исходный .rpp существует.
      Продумать, откуда брать путь к .rpp, из которого шаблон сохранён.
  [~] Достать отдельную дорожку из темплейта без рендера (1.9.7: проверить в REAPER): раскрыть состав шаблона
      в браузере и вставить одну дорожку (например, только бочку) как трек темплейт.
  [~] Починить «плывущие» настройки в левой панели (1.9.3: проверить в REAPER).
]]
local VERSION='1.12.16'
local r=reaper
local dir=debug.getinfo(1,'S').source:sub(2):match('^(.*[/\\])')
-- Script errors go to ReaFinder.log next to this file (newest at the end, trimmed at 1 MB).
local log_path=dir..'ReaFinder.log'
local function log_error(where,err)
  local f=io.open(log_path,'rb')
  local size=f and f:seek('end') or 0
  if f then f:close() end
  f=io.open(log_path,size>1024*1024 and 'wb' or 'ab')
  if not f then return end
  f:write(('[%s] ReaFinder %s | %s\n%s\n\n'):format(os.date('%Y-%m-%d %H:%M:%S'),VERSION,where,tostring(err)))
  f:close()
end
-- Start-up failure: written to the log, the message says whether a file is missing or broken.
local function start_failed(name,err)
  local path=dir..'lib/'..name..'.lua'
  log_error('start lib/'..name..'.lua',err)
  local f=io.open(path,'rb')
  if f then f:close() end
  local head=f and ('ReaFinder could not start: error in lib/'..name..'.lua.\n') or 'Extract the complete ReaFinder folder, including lib.\n'
  r.MB(head..tostring(err)..'\n\nLog: '..log_path,'ReaFinder',0)
end
-- Runs lib/<name>.lua and returns its value, nil after start_failed.
local function load_lib(name)
  local chunk,err=loadfile(dir..'lib/'..name..'.lua')
  if not chunk then start_failed(name,err);return nil end
  local ok,value=xpcall(chunk,debug.traceback)
  if not ok then start_failed(name,value);return nil end
  return value
end
if not r.ImGui_GetBuiltinPath then
  r.MB('Install ReaImGui through ReaPack and restart REAPER. See README.md.','ReaFinder',0); return
end
local ok,I=pcall(function() return dofile(r.ImGui_GetBuiltinPath()..'/imgui.lua')('0.10') end)
if not ok then r.MB('ReaFinder needs ReaImGui 0.10 or newer.\n'..tostring(I),'ReaFinder',0); return end
local L={}
for _,name in ipairs({'core','platform','preview','tuner','browser','wave','player'}) do
  L[name]=load_lib(name)
  if not L[name] then return end
end
local C,Platform,P,Tuner,Browser,Wave=L.core,L.platform,L.preview,L.tuner,L.browser,L.wave
local player=L.player.new(r)
if r.set_action_options then r.set_action_options(1) end
local data=r.GetResourcePath()..'/ReaFinder'
r.RecursiveCreateDirectory(data,0)
local db,notice,read_only=C.load(data..'/metadata.json',data..'/metadata.tsv')
local settings=db.settings
local _,_,section,command=r.get_action_context()
-- The ImGui shim raises on unknown names; probe optional API safely.
local function api(name)
  local ok,value=pcall(function() return I[name] end)
  return ok and value or nil
end
local ctx=I.CreateContext('ReaFinder',I.ConfigFlags_DockingEnable)
local clipper=I.CreateListClipper(ctx); I.Attach(ctx,clipper)
-- A missing file must never reach CreateImage: ReaImGui reports the error outside pcall
-- and the context becomes invalid ("expected a valid ImGui_Context*" on the next frame).
local function load_image(path)
  local f=io.open(path,'rb')
  if not f then return nil end
  f:close()
  local ok,image=pcall(I.CreateImage,path)
  if ok and image then I.Attach(ctx,image);return image end
end
local icons={}
for name,file in pairs({folder='folder-reafinder.png',media='folder-media-explorer.png'}) do
  icons[name]=load_image(dir..'Images/'..file)
end
-- S: context shared by the modules in lib/ (state used by several of them, helpers, the
-- values above). H is the same table under its older name, for the H.* helpers.
local S={}
local H=S
S.VERSION,S.r,S.dir,S.I,S.C,S.Platform,S.P,S.Tuner,S.Browser,S.log_error=VERSION,r,dir,I,C,Platform,P,Tuner,Browser,log_error
S.Wave,S.player,S.data,S.db,S.notice,S.read_only,S.settings=Wave,player,data,db,notice,read_only,settings
S.section,S.command,S.api,S.ctx,S.clipper,S.load_image,S.icons=section,command,api,ctx,clipper,load_image,icons
-- Order matters: a module copies into locals only what the modules before it exported.
for _,name in ipairs({'i18n','library','theme','queue','actions','waveview','list','panel','settings','drag','window'}) do
  local module=load_lib(name)
  if not module then return end
  local started,err=xpcall(module,debug.traceback,S)
  if not started then start_failed(name,err);return end
end
S.loop=function()
  local success,err=xpcall(function() player:tick();H.resume_preview();player:follow();S.frame() end,debug.traceback)
  if not success then
    log_error('frame',err)
    r.MB('ReaFinder error:\n'..tostring(err)..'\n\nLog: '..log_path,'ReaFinder',0)
  end
end
if section and command and command>0 then
  r.SetToggleCommandState(section,command,S.window_hidden and 0 or 1); r.RefreshToolbar2(section,command)
  r.atexit(function() H.remember_open();S.stop_render_queue_on_exit();r.DeleteExtState('ReaFinder','alive',false);player:stop();if S.wave_job then S.wave_job.state:cancel() end;S.save(); r.SetToggleCommandState(section,command,0); r.RefreshToolbar2(section,command) end)
else r.atexit(function() H.remember_open();S.stop_render_queue_on_exit();r.DeleteExtState('ReaFinder','alive',false);player:stop();if S.wave_job then S.wave_job.state:cancel() end;S.save() end) end
r.defer(S.loop)
