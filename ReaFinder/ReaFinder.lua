-- @description ReaFinder — searchable track templates, FX chains, projects and actions
-- @version 1.12.6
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
--   Hidden loading at REAPER startup, faster metadata, waveform colors on the REAPER spectral scale.
--[[ TODO (полный список в ROADMAP.md)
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
local VERSION='1.12.6'
local r=reaper
local dir=debug.getinfo(1,'S').source:sub(2):match('^(.*[/\\])')
if not r.ImGui_GetBuiltinPath then
  r.MB('Install ReaImGui through ReaPack and restart REAPER. See README.md.','ReaFinder',0); return
end
local ok,I=pcall(function() return dofile(r.ImGui_GetBuiltinPath()..'/imgui.lua')('0.10') end)
if not ok then r.MB('ReaFinder needs ReaImGui 0.10 or newer.\n'..tostring(I),'ReaFinder',0); return end
local loaded,C=pcall(dofile,dir..'lib/core.lua')
if not loaded then r.MB('Extract the complete ReaFinder folder, including lib.\n'..tostring(C),'ReaFinder',0); return end
local Platform=dofile(dir..'lib/platform.lua')
local P=dofile(dir..'lib/preview.lua')
local Tuner=dofile(dir..'lib/tuner.lua')
local Browser=dofile(dir..'lib/browser.lua')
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
local Wave=dofile(dir..'lib/wave.lua')
local player=dofile(dir..'lib/player.lua').new(r)
if r.set_action_options then r.set_action_options(1) end
local data=r.GetResourcePath()..'/ReaFinder'
r.RecursiveCreateDirectory(data,0)
local db,notice,read_only=C.load(data..'/metadata.json',data..'/metadata.tsv')
for _,meta in pairs(db.items) do
  meta.preview_loop=false;meta.preview_loop_start=0;meta.preview_loop_end=0
end
local settings=db.settings
settings.keys=type(settings.keys)=='table' and settings.keys or {}
local key_names={'UpArrow','DownArrow','Enter','Escape','F1','F2','F3','F4','F7','F8','F9','F10','F11','F12'}
local allowed={}; for _,k in ipairs(key_names) do allowed[k]=true end
local operations={'up','down','run','favorite','search','close'}
settings.keys.rescan=nil -- Refresh uses the Rescan button; F6 belongs to Media Explorer.
local used,valid={},true
for _,op in ipairs(operations) do
  local k=settings.keys[op] or C.defaults.keys[op]
  if not allowed[k] or used[k] then valid=false end
  settings.keys[op]=k; used[k]=true
end
if not valid then for op,k in pairs(C.defaults.keys) do settings.keys[op]=k end end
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
local takes_icon=load_image(dir..'Images/p2b_Takes.png')
local query,filter,mode='', 'Track','All'
settings.search_history=type(settings.search_history)=='table' and settings.search_history or {}
settings.language=settings.language=='ru' and 'ru' or 'en'
if settings.match_tempo==nil then settings.match_tempo=true end
player.repitch=settings.repitch==true
if settings.sync_preview==nil then settings.sync_preview=true end
settings.columns=type(settings.columns)=='table' and settings.columns or {}
settings.table_revision=tonumber(settings.table_revision) or 0
settings.wave_color_mode=settings.wave_color_mode=='amplitude' and 'amplitude' or 'spectral'
settings.custom_roots=type(settings.custom_roots)=='table' and settings.custom_roots or {}
settings.text_brightness=tonumber(settings.text_brightness) or 1
local translations={
  ['Search name, folder or tags...']='Поиск по имени, папке или тегам...',
  ['Templates']='Шаблоны',['Projects']='Проекты',['Actions']='Действия',
  ['Media Explorer']='Медиа браузер',['Float window']='Отсоединить окно',
  ['Join Media Explorer']='Рядом с медиа браузером',['Rescan']='Обновить индекс',
  ['Interface']='Интерфейс',
  ['Docking']='Докинг',
  ['Keyboard shortcuts']='Клавиши',
  ['Preview and stems']='Превью и стемы',
  ['Storage']='Хранение',
  ['FX preview folder']='Папка превью FX',
  ['Create Preview also renders stems. Both commands produce the same files.']='Создание превью также создаёт стемы. Обе команды создают одинаковый набор файлов.',
  ['Preview.wav is saved beside the stems. Normalization: off. Render delay: 4 seconds.']='Preview.wav сохраняется рядом со стемами. Нормализация выключена. Задержка рендера — 4 секунды.',
  ['Stems are rendered before parent-folder and master FX; Preview.wav contains the full master mix.']='Стемы снимаются до эффектов родительских папок и мастера; Preview.wav содержит полный мастер-микс.',
  ['Track template previews are saved in their Stems folder.']='Превью трек-темплейта сохраняется в его папке Stems.',
  ['Settings']='Настройки',['Library']='Библиотека',['Languages']='Языки',
  ['English']='Английский',['Russian']='Русский',['Done']='Готово',
  ['TYPE']='ТИП',['SELECTED TEMPLATE']='ВЫБРАННЫЙ ШАБЛОН',
  ['Copy path / ID']='Копировать путь / ID',
  ['Rename...']='Переименовать...',
  ['Open in Media Explorer']='Открыть в Media Explorer',
  ['Open Template Folder']='Открыть папку шаблона',
  ['Attach audio...']='Прикрепить аудио...',
  ['Match preview tempo to project']='Подстроить темп прослушки под проект',
  ['Preview BPM is unknown']='Темп аудиопрослушки неизвестен',
  ['No matches. Try another name, filter or Rescan.']='Нет совпадений. Измените запрос или обновите индекс.',
  ['Building index...']='Создаётся индекс...',
  ['Play / stop preview']='Запустить / остановить прослушку',
  ['Remove from favorites']='Убрать из избранного',
  ['Add to favorites']='Добавить в избранное',
  ['Track']='Треки',['Project']='Проекты',['FX']='FX',
  ['Recent searches']='Недавние запросы',
  ['All']='Все',['Favorites']='Избранное',['Recent']='Недавние',
  ['Name']='Имя',['Used']='Использовано',['Wave']='Волна',
  ['Preview']='Прослушка',['Listen / Stop']='Слушать / Стоп',
  ['Create Preview']='Создать прослушку',['Recreate Preview']='Пересоздать прослушку',
  ['Preview unavailable']='Аудиопример ещё не создан',
  ['Old or external preview: recreate for full duration.']='Старый или внешний пример: пересоздайте для полной длины.',
  ['Preparing in background REAPER...']='Подготавливается в фоновом REAPER...',
  ['Waiting to prepare']='В очереди на подготовку',
  ['Preview options']='Параметры прослушки',
  ['Empty template']='Пустой шаблон',['Ask']='Спросить',['Test note']='Тестовая нота',['Skip']='Пропустить',
  ['Used: %d']='Использован: %d',
  ['Template is empty: no MIDI, audio or instruments.']='Шаблон пуст: нет MIDI, аудио и инструментов.',
  ['Empty template skipped.']='Пустой шаблон пропущен.',
  ['Template without MIDI or audio but with instruments (VSTi, VST3i, AUi, CLAPi).']='Шаблон без MIDI и аудио, но с инструментами (VSTi, VST3i, AUi, CLAPi).',
  ['%s has no MIDI or audio.\nRender a test MIDI note %s on its instruments?']='В %s нет MIDI и аудио.\nОтрендерить тестовую MIDI-ноту %s на его инструментах?',
  ['FX tail, sec']='Хвост FX, сек',['Test note bars']='Такты тестовой ноты',
  ['All items in full, including gaps.']='Все айтемы целиком, включая паузы между ними.',
  ['MIDI / audio from template']='MIDI / аудио из шаблона',
  ['Test note if template is empty']='Нота, если шаблон пуст',
  ['Attach prepared audio...']='Прикрепить готовое аудио...',
  ['Wave / cue / loop']='Волна / точка старта / петля',
  ['Loop']='Петля',['Clear range']='Сбросить диапазон',
  ['Start at beginning']='Старт с начала',
  ['Waveform appears after a full render']='Волна появится после полного рендера',
  ['Variant']='Вариант',['Variants / details']='Варианты / детали',
  ['Group name']='Имя группы',['Variant name']='Имя варианта',
  ['Check example freshness']='Проверить актуальность прослушки',
  ['Tags: genre, instrument, BPM, notes...']='Теги: жанр, инструмент, BPM, заметки...',
  ['Queue visible templates']='Добавить видимые шаблоны в очередь',
  ['Choose FX input audio...']='Выбрать входное аудио для FX...',
  ['FX chains need an input sound.']='Для FX нужен входной звук.',
  ['Resume queue']='Продолжить очередь',['Pause queue']='Приостановить очередь',
  ['Cancel queue']='Отменить очередь',
  ['Play / stop in ReaFinder']='Слушать / остановить в ReaFinder',
  ['Preview missing. Create it in the left panel.']='Аудиопример не создан. Подготовьте его слева.',
  ['Ready on PROD SSD']='Готово на PROD SSD',
  ['Using original template; no SSD copy']='Используется исходный шаблон; копии на SSD нет',
  ['Double-click to use. Shift: collapse inserted folders.']='Двойной клик: применить. Shift: свернуть добавленные папки.',
  ['ReaFinder and Media Explorer share one REAPER dock as tabs. Audio previews play here; Media Explorer remains an alternative.']='ReaFinder и Media Explorer открываются вкладками в одном доке. Прослушка работает здесь; Media Explorer тоже доступен.',
  ['Panel keys work only while ReaFinder has focus. To assign the shortcut that opens this panel, use REAPER Actions > Show action list > ReaFinder > Add shortcut.']='Клавиши панели работают при фокусе ReaFinder. Клавишу открытия назначьте в REAPER Actions → Show action list → ReaFinder → Add shortcut.',
  ['SSD copies are snapshots. Originals and iCloud files stay intact. Rescan reloads the index; it does not copy new media.']='Копии на SSD являются снимками. Исходные и iCloud файлы сохраняются. Обновление индекса не копирует новые медиа.',
  ['Metadata is read-only because the saved JSON is damaged. Restore the file and restart.']='Метаданные только для чтения из-за повреждённого JSON. Восстановите файл и перезапустите.',
  ['Give related templates the same group name. Leave it blank to show each separately.']='Дайте связанным шаблонам одинаковое имя группы. Пустое имя показывает их отдельно.',
  ['Tags: instrument, genre, BPM, notes. Search includes this field.']='Теги: инструмент, жанр, BPM, заметки. Поиск учитывает это поле.',
  ['A plugin may be waiting for input in the background REAPER. Close its dialog or stop that instance first.']='Плагин может ждать ввода в фоновом REAPER. Закройте его диалог или остановите тот экземпляр.',
  ['Forget job after stopping its worker']='Забыть задание после остановки фонового REAPER',
  ['Example: ']='Аудиопример: ',['Audio previews: ']='Аудиопрослушки: ',
  ['Used %d times | Last: %s']='Использовано %d раз | Последнее: %s',
  ['Previews: %d waiting | %s%s']='Прослушки: %d в очереди | %s%s',
  ['Join Media Explorer dock on startup']='Стыковать с Media Explorer при запуске',
  ['Close after successful action']='Закрывать после успешного действия',
  ['Use verified SSD copies when available']='Использовать проверенные копии с SSD',
  ['Preview folder']='Папка аудиопрослушек',
  ['Restore default keys']='Восстановить сочетания клавиш',
  ['Play']='Воспроизвести',['Stop']='Остановить',['Pause']='Пауза',
  ['Sync with Arrange']='Следовать транспорту Arrange',
  ['Reset Order']='Сбросить порядок',['Columns']='Колонки',
  ['Add to Arrangement']='Добавить в проект',
  ['Add to Favorites']='Добавить в избранное',['Remove Favorites']='Убрать из избранного',
  ['Open Containing Folder']='Открыть папку шаблона',
  ['Open Preview in Media Explorer']='Открыть прослушку в Media Explorer',
  ['Attach File...']='Прикрепить аудиофайл...',
  ['Select one file for this action.']='Для этого действия выберите один файл.',
  ['Template grouping / preview details']='Группы и сведения',
  ['Clear loop selection']='Снять выделение петли',
  ['Reset preview cue']='Сбросить точку старта прослушки',
  ['Selected: %d files']='Выбрано файлов: %d',
  ['Preview output folder']='Папка созданных прослушек',
  ['Open MX Tuner']='Открыть MX Tuner',
  ['Volume']='Громкость',
  ['Peak colours']='Цвета волны',['Spectral peaks']='По частотам',['Amplitude peaks']='По амплитуде',
  ['Background']='Фон',['Reset Background']='Сбросить фон',
  ['Text and icon brightness']='Яркость текста и значков',
  ['Accent colour']='Цвет подсветки',['Selection colour']='Цвет выделения',
  ['Template folders']='Папки шаблонов',['Custom track folders']='Дополнительные папки Track',
  ['Custom FX folders']='Дополнительные папки FX',['Custom project folders']='Дополнительные папки проектов',
  ['Duration']='Длительность',['Custom Tags']='Свои теги',['Date Added']='Дата создания',
  ['Waveform']='Волна',['Hotkeys']='Горячие клавиши',
  ['Insert selected audio range']='Добавить выделенный аудиофрагмент',
  ['Create Stems (experimental)']='Создать Stems (эксперимент)',
  ['Stems folder']='Папка Stems',
  ['Exclude from stems']='Без stem-файла',
  ['Track names separated by commas. These tracks get no stem file.']='Имена треков через запятую. Для этих треков stem-файл не создаётся.',
  ['%.1f / %.1f sec · Click: listen · Shift-click: cue%s']='%.1f / %.1f сек · Клик: слушать · Shift+клик: точка старта%s',
  [' · Drag: loop range']=' · Перетянуть: диапазон',
  ['No plugins found']='Плагины не найдены',
  ['Show or hide waveform-loop']='Скрыть или открыть waveform-loop',
  ['Clears the loop range and stops the preview. The audio file stays intact.']='Удаляет выделенный диапазон и останавливает прослушку. Аудиофайл сохраняется целиком.',
  ['The next preview starts at the beginning. Current playback stops.']='Следующий запуск начнётся с начала аудиопревью. Текущее воспроизведение останавливается.',
  ['Preview key including Pitch']='Тональность аудиопревью с учётом Pitch',
  ['Ctrl + drag: cents. Double-click: reset to 0.']='Ctrl + перетаскивание: центы. Двойной клик: сброс в 0.',
  ['Groups variants in the same folder under a common name and shows preview information.']='Группирует варианты в одной папке под общим именем и показывает сведения об аудиопревью.',
  ['Group and variant names; preview path and freshness.']='Имена групп и вариантов; путь и актуальность аудиопревью.',
  ['Select a template.']='Выберите шаблон.',
  ['Loop the selected range, or the entire audio preview when no range is selected.']='Повтор выделенного диапазона; без выделения повторяется всё аудиопревью.',
  ['Preview follows Arrange transport and position. Play arms the preview; a stopped project waits for Arrange playback. This panel controls preview playback only.']='Превью следует транспорту Arrange и его позиции. Play подготавливает превью; при остановленном проекте оно ждёт запуска Arrange. Кнопки этой панели управляют только превью.',
  ['Preview rate = project BPM / preview BPM. Project tempo stays unchanged.']='Скорость аудиопревью = BPM проекта / BPM превью. Темп проекта сохраняется.',
  ['Range: ']='Фрагмент: ',
  ['Right-click the file → Create Preview. For an empty instrument, choose a test note in Preview options.']='Нажмите правой кнопкой по файлу → Создать прослушку. Для пустого инструмента выберите тестовую ноту в параметрах.',
  ['Move this stem and its cache to the adjacent .ReaFinder-Removed recovery folder?\n']='Переместить stem и кэш в папку восстановления .ReaFinder-Removed рядом с файлом?\n',
  -- Stems layout 1.9.7
  ['Create stems for %s?\n']='Создать stems для %s?\n',
  ['Play from the start']='Играть с начала',['Load with REAPER (hidden)']='Загружать вместе с REAPER (скрыто)',['ReaFinder loads in the background when REAPER starts (Scripts/__startup.lua), so it opens at once. Show it with p2b_ReaFinder_toggle.lua. Closing the window only hides it.']='ReaFinder загружается в фоне при старте REAPER (Scripts/__startup.lua) и потом открывается сразу. Показать: p2b_ReaFinder_toggle.lua. Закрытие окна только прячет его.',['Paused']='Пауза',['Right click: pause, resume or cancel']='Правый клик: пауза, продолжить или отмена',['Render in a tab of this REAPER']='Рендер во вкладке этого REAPER',['On: a new project tab, the render starts at once. Off: a separate background REAPER (about 15 s to start, then it stays for 10 minutes).']='Вкл: новая вкладка проекта, рендер начинается сразу. Выкл: отдельный фоновый REAPER (около 15 s на запуск, потом он остаётся на 10 минут).',['Preview.wav is saved beside the stems. Normalization: off. No render delay, no tail.']='Preview.wav сохраняется рядом со stems. Нормализация выключена. Без задержки рендера и без хвоста.',['Rendering']='Рендер',['Queued']='В очереди',['Volume %s dB. Drag: slow, Shift: fine. Double click: 0 dB.']='Громкость %s дБ. Тянуть: плавно, Shift: точнее. Двойной клик: 0 дБ.',
  ['Click: play from here · Right click: stop · Drag: loop range']='Клик: играть отсюда · Правый клик: стоп · Перетаскивание: диапазон петли',
  ['Click: play from here · Right click: stop']='Клик: играть отсюда · Правый клик: стоп',
  ['Open in Explorer']='Открыть в проводнике',
  ['Icon or double click: open or close. Middle click: open in Explorer.']='Иконка или двойной клик: открыть или закрыть. Средняя кнопка: открыть в проводнике.',
  ['Stems']='Стемы',['Stems failed: ']='Ошибка stems: ',
  ['Stem folder belongs to another template. Prepare stems again.']='Папка stems принадлежит другому шаблону. Создайте stems заново.',
  ['Publish failed: ']='Не удалось опубликовать: ',
  ['Stems are available for Track Templates.']='Stems доступны для трек темплейтов.',
  ['Stems: Stems folder next to each template.']='Stems: папка Stems рядом с каждым шаблоном.',
  ['Stems through folder FX']='Stems через FX папки',
  ['On: a track inside a folder is rendered through the folder FX. Off: folder FX are bypassed while rendering stems.']='Вкл: дорожка внутри папки рендерится через FX папки. Выкл: FX папок отключаются на время рендера stems.',
  ['Delete old stems']='Удалять старые stems',
  ['Stems made before the new layout: off moves them to the old subfolder, on deletes them after a new split.']='Stems старого формата: выкл переносит их в подпапку old, вкл удаляет после нового разбора.',
  ['Insert track (no render)']='Вставить дорожку (без рендера)',['Insert audio']='Вставить аудио',
  ['Split into track templates and render a stem for each track']='Разобрать на трек темплейты и отрендерить stem каждой дорожки',
  ['Template changed after the split. Click to split again.']='Шаблон изменился после разбора. Нажмите, чтобы разобрать заново.',
  ['Split again: track templates and stems are replaced']='Разобрать заново: трек темплейты и stems будут заменены',
  -- UI added in 1.9.3
  ['Match BPM changes pitch together with speed, like a turntable. Off: time-stretch keeps the pitch.']='Match BPM меняет высоту вместе со скоростью, как на виниле. Выключено: тайм-стретч сохраняет высоту.',
  ['Click: listen · Shift-click: cue']='Клик: слушать · Shift+клик: точка старта',
  ['Click: listen · Shift-click: cue · Drag: loop range']='Клик: слушать · Shift+клик: точка старта · Перетянуть: диапазон',
  ['Language']='Язык',['Collapse all']='Свернуть всё',['Collapse subfolders']='Свернуть вложенные папки',
  ['Expand subfolders']='Раскрыть вложенные папки',['Delete']='Удалить',
  ['Action']='Экшен',['Stem']='Stem',['Key']='Тональность',['MIDI note']='MIDI-нота',['Metadata: ']='Метаданные: ',
  ['up']='Вверх',['down']='Вниз',['run']='Запуск',['favorite']='Избранное',['search']='Поиск',['close']='Закрыть',
  ['Insert this template as new tracks in the current project']='Вставить шаблон новыми треками в текущий проект',
  ['Open this project template in a new project tab']='Открыть шаблон проекта в новой вкладке',
  ['Append this FX chain to the selected track']='Добавить FX-цепочку на выбранный трек',
  ['Run this REAPER action']='Запустить этот экшен REAPER',
  ['%d templates / %d indexed%s']='%d шаблонов / %d в индексе%s',[' / scanning...']=' / сканирование...',
  ['Preparing ']='Подготовка ',[' | paused: check background REAPER']=' | пауза: проверьте фоновый REAPER',
  ['Name (without extension):']='Имя (без расширения):',['Stem name:']='Имя stem:',
  ['Rename this file?\n']='Переименовать файл?\n',
  ['Choose audio for FX preview']='Выберите аудио для прослушки FX',['Attach an audio example']='Прикрепить аудиопример',
  ['Create or replace files in this folder?\n']='Создать или заменить файлы в этой папке?\n',
  ['Replace existing stems for %s?\n']='Заменить существующие stems для %s?\n',
  -- Status bar messages. Messages built as 'Prefix: detail' are translated by prefix in TS().
  ['A file with this name already exists.']='Файл с таким именем уже существует.',
  ['Action dispatched (completion depends on the action).']='Экшен запущен (результат зависит от самого экшена).',
  ['Action no longer available. Rescan.']='Экшен больше недоступен. Обновите индекс.',
  ['Actions cannot produce an audio preview.']='Для экшенов прослушка не создаётся.',
  ['Already queued.']='Уже в очереди.',
  ['Audio is unavailable. Prepare or attach a preview.']='Аудио недоступно. Создайте или прикрепите прослушку.',
  ['Audio selected.']='Аудио выбрано.',
  ['Cancellation requested: ']='Запрошена отмена: ',
  ['Cancelled.']='Отменено.',
  ['Cannot create audio section.']='Не удалось создать аудиофрагмент.',
  ['Cannot create preview player.']='Не удалось создать плеер прослушки.',
  ['Cannot move stem: ']='Не удалось переместить stem: ',
  ['Cannot prepare loop range.']='Не удалось подготовить диапазон loop.',
  ['Cannot prepare preview: ']='Не удалось подготовить прослушку: ',
  ['Cannot prepare recovery folder: ']='Не удалось подготовить папку восстановления: ',
  ['Cannot prepare stems: ']='Не удалось подготовить stems: ',
  ['Cannot run background REAPER: ']='Не удалось запустить фоновый REAPER: ',
  ['Cannot save queue: ']='Не удалось сохранить очередь: ',
  ['Cannot start audio output.']='Не удалось запустить вывод звука.',
  ['Choose WAV, AIFF, FLAC, OGG or MP3 audio.']='Выберите аудио WAV, AIFF, FLAC, OGG или MP3.',
  ['Copied: ']='Скопировано: ',
  ['Could not create a project tab.']='Не удалось создать вкладку проекта.',
  ['Could not load FX chain automatically. Use Copy path, open track FX, then FX > Add FX Chain and select this file.']='Не удалось загрузить FX-цепочку автоматически. Скопируйте путь, откройте FX трека, затем FX > Add FX Chain и выберите этот файл.',
  ['Could not open Media Explorer.']='Не удалось открыть медиа браузер.',
  ['Could not open folder']='Не удалось открыть папку',
  ['Could not stop verified job process']='Не удалось остановить фоновый процесс',
  ['Destination already exists: ']='Файл назначения уже существует: ',
  ['Dock Media Explorer first using its Dock media explorer action, then click Join Media Explorer.']='Сначала закрепите медиа браузер его экшеном Dock media explorer, затем нажмите «Рядом с медиа браузером».',
  ['Done: ']='Готово: ',
  ['Drop an FX chain on a track.']='Перетащите FX-цепочку на трек.',
  ['Empty audio.']='Пустое аудио.',
  ['Enter a valid file name for Windows and macOS.']='Введите имя файла, допустимое в Windows и macOS.',
  ['Enter a valid file name.']='Введите допустимое имя файла.',
  ['FX count changed but REAPER reported failure. Inspect FX or Undo before retrying.']='Число FX изменилось, но REAPER сообщил об ошибке. Проверьте FX или сделайте Undo перед повтором.',
  ['File is missing or unreadable. Rescan: ']='Файл отсутствует или не читается. Обновите индекс: ',
  ['Install SWS for waveform playback; Media Explorer remains available.']='Установите SWS для воспроизведения волны; медиа браузер остаётся доступен.',
  ['Install js_ReaScriptAPI to control Media Explorer here. Its own controls still work.']='Установите js_ReaScriptAPI, чтобы управлять медиа браузером отсюда. Его собственные кнопки работают.',
  ['Invalid PID file']='Неверный PID-файл',['PID file unavailable']='PID-файл недоступен',
  ['Process identity mismatch']='Процесс не совпадает с задачей',
  ['Job detached. Queue remains paused; resume after closing the stalled worker.']='Задача отсоединена. Очередь на паузе; продолжите после закрытия зависшего процесса.',
  ['Key already assigned to ']='Клавиша уже назначена на ',
  ['MX Tuner is not registered in Main actions. Install it via ReaPack first.']='MX Tuner не зарегистрирован в Main actions. Сначала установите его через ReaPack.',
  ['MX Tuner uses the preview selected in Media Explorer.']='MX Tuner использует прослушку, выбранную в медиа браузере.',
  ['MX Tuner: key unknown.']='MX Tuner: тональность не определена.',
  ['Manifest not saved: ']='Манифест не сохранён: ',
  ['Media Explorer could not open this file.']='Медиа браузер не смог открыть этот файл.',
  ['Media Explorer opened.']='Медиа браузер открыт.',
  ['Media Explorer unavailable.']='Медиа браузер недоступен.',
  ['Media Explorer updated.']='Медиа браузер обновлён.',
  ['Metadata NOT saved: ']='Метаданные НЕ сохранены: ',
  ['Name unchanged.']='Имя не изменилось.',
  ['No audio example. Attach audio or prepare a preview.']='Нет аудиопримера. Прикрепите аудио или создайте прослушку.',
  ['No preview selected.']='Прослушка не выбрана.',
  ['Not completed: ']='Не выполнено: ',
  ['Preview SSD is unavailable: ']='SSD для прослушек недоступен: ',
  ['Preview armed: waiting for Arrange playback.']='Прослушка готова: ждёт запуска Arrange.',
  ['Preview audio is unavailable.']='Аудио прослушки недоступно.',
  ['Preview failed: ']='Ошибка прослушки: ',
  ['Preview in Media Explorer. Pitch/tempo changes affect preview audio only.']='Прослушка в медиа браузере. Pitch и темп меняют только аудио прослушки.',
  ['Preview launch failed: ']='Не удалось запустить прослушку: ',
  ['Preview loop updated.']='Loop прослушки обновлён.',
  ['Preview paused.']='Прослушка на паузе.',
  ['Preview pitch updated.']='Pitch прослушки обновлён.',
  ['Preview ready: ']='Прослушка готова: ',
  ['Preview resumed.']='Прослушка продолжена.',
  ['Preview tempo preference updated.']='Настройка темпа прослушки обновлена.',
  ['Preview: ']='Прослушка: ',
  ['Queue cancelled.']='Очередь отменена.',
  ['Queued: ']='В очереди: ',
  ['REAPER cannot read this audio file.']='REAPER не может прочитать этот аудиофайл.',
  ['Ready']='Готово',
  ['Rename failed: ']='Не удалось переименовать: ',
  ['Renamed stem: ']='Stem переименован: ',
  ['Renamed: ']='Переименовано: ',
  ['Render stopped.']='Рендер остановлен.',
  ['Restore metadata before preparing previews.']='Восстановите метаданные перед созданием прослушек.',
  ['Restore metadata before preparing stems.']='Восстановите метаданные перед созданием stems.',
  ['Restore metadata before removing stems.']='Восстановите метаданные перед удалением stems.',
  ['Restore metadata before renaming stems.']='Восстановите метаданные перед переименованием stems.',
  ['Scan error: ']='Ошибка сканирования: ',
  ['Scanning templates and Main actions...']='Сканирование шаблонов и Main actions...',
  ['Scanning templates...']='Сканирование шаблонов...',
  ['Select a longer audio range.']='Выделите более длинный фрагмент.',
  ['Select a track in Arrange first.']='Сначала выберите трек в Arrange.',
  ['Select exactly one track for the FX chain.']='Выберите ровно один трек для FX-цепочки.',
  ['Select input audio for the FX chain.']='Выберите входное аудио для FX-цепочки.',
  ['Stem folder unavailable.']='Папка stem недоступна.',
  ['Stem is no longer in this template.']='Этого stem больше нет в шаблоне.',
  ['Stem manifest belongs to another template']='Манифест stems относится к другому шаблону',
  ['Stem moved to recovery folder: ']='Stem перемещён в папку восстановления: ',
  ['Stem path unavailable.']='Путь stem недоступен.',
  ['Stems SSD is unavailable: ']='SSD для stems недоступен: ',
  ['Stems are available for Track Templates in the LOOPS folder.']='Stems доступны для трек темплейтов в папке LOOPS.',
  ['Stems queued: ']='Stems в очереди: ',
  ['Stems ready: ']='Stems готовы: ',
  ['Stems: select a Track Template in LOOPS.']='Stems: выберите трек темплейт в LOOPS.',
  ['Stopped.']='Остановлено.',
  ['Template changed or example attached manually. Consider preparing again.']='Шаблон изменился или пример прикреплён вручную. Прослушку стоит создать заново.',
  ['Template file is unavailable.']='Файл шаблона недоступен.',
  ['Template folder unavailable.']='Папка шаблона недоступна.',
  ['Template load requested in a new tab (REAPER does not return load status).']='Шаблон открывается в новой вкладке (REAPER не сообщает результат загрузки).',
  ['Template no longer indexed']='Шаблон больше не в индексе',
  ['Template path unavailable.']='Путь шаблона недоступен.',
  ['This template is already rendering.']='Этот шаблон уже рендерится.',
  ['Track template did not add tracks.']='Трек темплейт не добавил треков.',
  ['Unknown item type.']='Неизвестный тип элемента.',
  ['Update SWS to loop a selected range.']='Обновите SWS, чтобы зациклить выделенный фрагмент.',
  ['Wave analysis: ']='Анализ волны: ',
}
-- T(key) returns the Russian string when the UI is Russian, otherwise the key itself.
-- Extra arguments go through string.format.
local function T(s,...)
  local text=settings.language=='ru' and (translations[s] or s) or s
  if select('#',...)>0 then return text:format(...) end
  return text
end
-- Status text from the core and the libs: exact match, a known pattern,
-- or a known 'Prefix: ' with the rest translated the same way.
local status_patterns={
  {'^Inserted ([%d%.]+) s of preview audio%.$','Вставлено %1 с аудио прослушки.'},
}
local status_prefixes
local function TS(msg)
  if settings.language~='ru' or type(msg)~='string' then return msg end
  if translations[msg] then return translations[msg] end
  for _,p in ipairs(status_patterns) do
    local out,n=msg:gsub(p[1],p[2])
    if n>0 then return out end
  end
  if not status_prefixes then
    status_prefixes={}
    for k in pairs(translations) do if k:match(': $') then status_prefixes[#status_prefixes+1]=k end end
    table.sort(status_prefixes,function(a,b) return #a>#b end)
  end
  for _,k in ipairs(status_prefixes) do
    if msg:sub(1,#k)==k then return translations[k]..TS(msg:sub(#k+1)) end
  end
  return msg
end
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
local selected,items,results=0,{},{}
local selected_keys,selection_anchor={},nil
local pending_batch
local toast
local columns_apply=true
local scan,dirty,focus,scroll_to=true,true,true,true
local results_need_sort=true
local tree_open={Track=true,FX=false,Project=false,Action=false}
local visible_rows={}
local rows_dirty=true
-- File existence is polled by many rows every frame; keep a short-lived cache.
local exists_cache={}
local function exists(path)
  if type(path)~='string' or path=='' then return false end
  local now=r.time_precise()
  local hit=exists_cache[path]
  if hit and now-hit[2]<1.5 then return hit[1] end
  local value=P.exists(path)
  exists_cache[path]={value,now}
  return value
end
local function forget_exists() exists_cache={} end
local search_gen=0
local running,settings_open=true,false
local window_docked=false
local status=notice or 'Type a name or folder. Track templates add new tracks.'
local dock_request
local startup_dock_check_at=r.time_precise()+.35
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
local pending,pending_collapse
-- Preview commands queue up and run in order at the end of the frame, so two clicks in one
-- frame no longer overwrite each other. Ops that only carry the latest value are coalesced.
local preview_actions={}
local coalesced_ops={pitch=true,tempo=true,seek=true,loop=true}
local function push_action(a)
  if coalesced_ops[a.op] then
    for i=#preview_actions,1,-1 do
      if preview_actions[i].op==a.op then table.remove(preview_actions,i) end
    end
  end
  preview_actions[#preview_actions+1]=a
end
local pending_drop
local dragged_template
local dragged_stem
local stems_open,stem_items={},{}
local queue=P.read(data..'/preview-queue.json') or P.read(data..'/preview-queue.json.bak') or {waiting={}}
queue.waiting=queue.waiting or {}
queue.next_start=0
-- A job without a result whose renderer is gone (a tab of the previous run, or a background
-- REAPER that no longer beats) goes back to the queue. A live background worker keeps it.
if queue.active and not P.exists(queue.active.folder..'/result.json')
  and (queue.active.in_tab or not P.worker_alive(P.worker_paths(queue.active))) then
  queue.active.in_tab=nil;table.insert(queue.waiting,1,queue.active);queue.active=nil
end
-- Finished job folders stay 7 days (tab.log of failed jobs), then they are removed.
pcall(P.prune_jobs,r,data,queue,7,20)
-- A saved batch never restarts itself when the panel/REAPER is reopened.
if queue.active or #queue.waiting>0 then queue.paused=true end
-- bpm: always the project tempo at the moment the job is queued. mode: 'existing', or 'note' after
-- the user agreed to a test note for a template without MIDI or audio (H.empty_template_mode).
local render_options={bpm=math.floor(r.Master_GetTempo()+.5),note=28,bars=2,tail=0,mode='existing',source=''}
-- Helpers in one table: the main chunk is close to Lua's limit of 200 locals.
local H={}
function H.note_name(n)
  local names={'C','C#','D','D#','E','F','F#','G','G#','A','A#','B'}
  return names[n%12+1]..(math.floor(n/12)-1)
end
local preview_pitch=0
local selected_tuner_note
local selected_tuner_item_key
local tuner_cache={}
local reveal_preview=false
local selected_variants={}
local function queue_save() return C.save(data..'/preview-queue.json',queue) end
local function request_run(it)
  pending=it;pending_collapse=(I.GetKeyMods(ctx)&I.Mod_Shift)~=0
end
local loop
-- Loop selection lives only for the session; C.save drops these keys from the file.
local TRANSIENT_META={preview_loop=true,preview_loop_start=true,preview_loop_end=true}
local function save()
  if read_only then return end
  local saved,err=C.save(data..'/metadata.json',db,TRANSIENT_META)
  if not saved then status='Metadata NOT saved: '..tostring(err) end
end
-- Template file size at split time vs now; read once per file per session (cleared on Rescan).
local template_sizes={}
local function stems_outdated(it)
  local stored=it.meta.stems_size or 0
  if stored<=0 or #(it.meta.stems or {})==0 then return false end
  local path=it.source_path or it.path
  local size=template_sizes[path]
  if size==nil then size=P.file_size(path) or false;template_sizes[path]=size end
  return size~=false and size~=stored
end
local function rescan()
  -- Track Templates only for now: FX chains, projects and actions are not indexed.
  scan=C.scanner(r,db,command,{Track=true}); status='Scanning templates...'
  template_sizes={}
end
-- Picks up stems.json from <template folder>/Stems/<name>/ for templates without stems in
-- metadata (new install, moved metadata). A changed template is marked outdated, not dropped.
local function recover_stems()
  local recovered=false
  for _,it in ipairs(items) do
    if P.stems_eligible(it) and #(it.meta.stems or {})==0 then
      local path=P.stems_manifest(r,settings,it)
      if P.exists(path) then
        local manifest=P.read(path)
        if manifest and manifest.key==it.key and type(manifest.stems)=='table' and #manifest.stems>0 then
          local valid=true
          for _,stem in ipairs(manifest.stems) do
            if type(stem.path)~='string' or not P.exists(stem.path) then valid=false;break end
          end
          if valid then
            it.meta.stems=manifest.stems;it.meta.stems_signature=manifest.signature
            it.meta.stems_size=tonumber(manifest.size) or 0
            if manifest.preview and P.exists(manifest.preview) then
              it.meta.preview=manifest.preview;it.meta.preview_signature=manifest.signature
              it.meta.preview_bpm=manifest.bpm or 0;it.meta.preview_note=manifest.note
              it.meta.preview_duration=manifest.duration or 0;it.meta.preview_full=true
            end
            recovered=true;rows_dirty=true
          end
        end
      end
    end
  end
  if recovered then save() end
end
rescan()
local function toggle_favorite(item)
  if not item then return end
  item.meta.favorite=not item.meta.favorite; dirty=true; save()
end
local function favorite()
  local count=0
  for _ in pairs(selected_keys) do count=count+1 end
  if count==1 then
    local row=results[selected]
    toggle_favorite(row and row.item)
  end
end
local function rebuild()
  if not dirty then return end
  results=P.group_rows(C.search(items,query,'Track',mode))
  for _,row in ipairs(results) do
    if row.variants then
      for _,it in ipairs(row.variants) do if it.key==selected_variants[row.group] then row.item=it end end
    end
  end
  local found={}
  for n,row in ipairs(results) do
    if selected_keys[row.item.key] then found[row.item.key]=true;selected=n end
  end
  selected_keys=found
  if not next(found) then selected=0 end
  dirty=false;results_need_sort=true;rows_dirty=true
end
local function remember_query()
  local q=query:match('^%s*(.-)%s*$')
  if q=='' then return end
  local history=settings.search_history
  for n=#history,1,-1 do if history[n]==q then table.remove(history,n) end end
  table.insert(history,1,q)
  while #history>30 do table.remove(history) end
  save()
end
local function pressed(op,repeat_key)
  return I.GetKeyMods(ctx)==0 and I.IsKeyPressed(ctx,I['Key_'..settings.keys[op]],repeat_key or false)
end
-- Only a new explicit request may clear an idle pause; never resume an old batch.
local function queue_append_requested(job)
  local old_paused,old_next=queue.paused,queue.next_start
  local idle=not queue.active and #queue.waiting==0
  queue.waiting[#queue.waiting+1]=job
  if idle then queue.paused=false;queue.next_start=0 end
  local ok,why=queue_save()
  if not ok then
    table.remove(queue.waiting);queue.paused=old_paused;queue.next_start=old_next
  end
  return ok,why
end
local function queue_resume_requested(job)
  if queue.active or not queue.paused or #queue.waiting~=1 then return false end
  local old_next=queue.next_start
  queue.paused=false;queue.next_start=0
  local ok,why=queue_save()
  if not ok then
    queue.paused=true;queue.next_start=old_next
    status='Cannot save queue: '..tostring(why)
  else status=(job.stems and 'Stems queued: ' or 'Queued: ')..job.name end
  return true
end
-- Track template without media items: 'existing' when it has MIDI or audio, 'note' to render a
-- test note on its instruments, nil + reason to skip. Asks when the panel option is Ask.
function H.empty_template_mode(it)
  if it.kind~='Track' then return 'existing' end
  local text=C.read(it.source_path or it.path) or ''
  if text:find('<ITEM',1,true) then return 'existing' end
  local instrument=false
  for _,tag in ipairs({'<VST "VSTi:','<VST "VST3i:','<AU "AUi:','<CLAP "CLAPi:','<LV2 "LV2i:'}) do
    if text:find(tag,1,true) then instrument=true;break end
  end
  if not instrument then return nil,'Template is empty: no MIDI, audio or instruments.' end
  local question=T('%s has no MIDI or audio.\nRender a test MIDI note %s on its instruments?',it.name,H.note_name(render_options.note))
  if r.MB(question,T('Create Preview'),4)==6 then return 'note' end
  return nil,'Empty template skipped.'
end
local function queue_add(it)
  player:stop()
  if read_only then status='Restore metadata before preparing previews.';return end
  if queue.active and queue.active.key==it.key then status='This template is already rendering.';return end
  for _,job in ipairs(queue.waiting) do
    if job.key==it.key then
      if not queue_resume_requested(job) then status='Already queued.' end
      return
    end
  end
  local mode,why=H.empty_template_mode(it)
  if not mode then status=why;return end
  local options={}
  for k,v in pairs(render_options) do options[k]=v end
  options.mode=mode;options.bpm=math.floor(r.Master_GetTempo()+.5)
  local success,job,err=pcall(P.enqueue,r,data,settings,it,options)
  if not success then status='Cannot prepare preview: '..tostring(job);return end
  if not job then status=err;return end
  local ok,why=queue_append_requested(job)
  if not ok then status='Cannot save queue: '..tostring(why);return end
  status='Queued: '..it.name
end
-- Ask before writing into the user's Documents or Downloads (Windows and macOS).
local function in_user_folder(path)
  local home=Platform.normalize(os.getenv('HOME') or os.getenv('USERPROFILE') or '')
  if home=='' then return false end
  path=Platform.normalize(path):lower();home=home:lower():gsub('/+$','')
  return path:find(home..'/documents/',1,true)==1 or path:find(home..'/downloads/',1,true)==1
end
local function queue_add_stems(it)
  player:stop()
  if read_only then status='Restore metadata before preparing stems.';return end
  if not P.stems_eligible(it) then status='Stems are available for Track Templates.';return end
  if queue.active and queue.active.key==it.key then status='This template is already rendering.';return end
  for _,job in ipairs(queue.waiting) do
    if job.key==it.key then
      if not queue_resume_requested(job) then status='Already queued.' end
      return
    end
  end
  local output=P.stems_folder(r,settings,it)
  -- No question: old stems go to old/ or are deleted after a successful render (Settings).
  local mode,why=H.empty_template_mode(it)
  if not mode then status=why;return end
  -- Render stems at the tempo of the existing template preview, so they line up with it.
  local options={}
  for k,v in pairs(render_options) do options[k]=v end
  options.mode=mode;options.bpm=math.floor(r.Master_GetTempo()+.5)
  if (it.meta.preview_bpm or 0)>0 then options.bpm=it.meta.preview_bpm end
  if (it.meta.preview_duration or 0)>0 then options.length=it.meta.preview_duration end
  local success,job,err=pcall(P.enqueue_stems,r,data,settings,it,options)
  if not success then status='Cannot prepare stems: '..tostring(job);return end
  if not job then status=err;return end
  local ok,why=queue_append_requested(job)
  if not ok then status='Cannot save queue: '..tostring(why);return end
  status='Stems queued: '..it.name
end
local function queue_tick()
  if read_only then return end
  if queue.active then
    local job=queue.active
    local result=P.read(job.folder..'/result.json')
    if result then
      forget_exists()
      local m=db.items[job.key]
      if result.ok and m and job.stems then
        -- Stems of an earlier layout go to <folder>/old/ or are deleted (Settings).
        P.retire_stems(r,m.stems,result.output,settings.stems_delete_old==true)
        m.stems=result.stems or {};m.stems_signature=result.signature;m.stems_size=tonumber(result.size) or 0
        if result.preview and P.exists(result.preview) then
          m.preview=result.preview;m.preview_signature=result.signature
          m.preview_bpm=result.bpm;m.preview_note=result.note
          m.preview_full=true;m.preview_duration=result.duration or 0
          m.template_duration=math.max(0,(result.finish or 0)-(result.start or 0)-(job.tail or 0))
          m.preview_cue=0;m.preview_loop=false;m.preview_loop_start=0;m.preview_loop_end=0
        end
        H.forget_wave(result.preview)
        for _,stem in ipairs(m.stems) do H.forget_wave(stem.path) end
        template_sizes={}
        stems_open[job.key]=true;rows_dirty=true
        save();status='Stems ready: '..job.name..((result.silent_count or 0)>0 and ('; silent tracks: '..result.silent_count) or '');dirty=true
      elseif result.ok and m then
        m.preview=result.output;m.preview_signature=result.signature
        H.forget_wave(result.output)
        m.preview_bpm=result.bpm;m.preview_note=result.note
        m.preview_full=result.full==true;m.preview_duration=result.duration or 0
        m.template_duration=math.max(0,(result.finish or 0)-(result.start or 0)-(job.tail or 0))
        m.preview_cue=0;m.preview_loop=false;m.preview_loop_start=0;m.preview_loop_end=0
        save();status='Preview ready: '..job.name
      else
        local why=tostring(result.error or 'Template no longer indexed'):match('^[^\n]*'):gsub('^.-:%d+: ','')
        queue.paused=true
        status=(job.stems and 'Stems failed: ' or 'Preview failed: ')..why
      end
      if result.ok and job.started then H.last_render_seconds=math.max(1,os.time()-job.started) end
      queue.active=nil;queue_save()
      -- A successful job needs its folder no more; a failed one stays for its tab.log.
      if result.ok then pcall(P.remove_job,r,job) end
      -- Give the finished worker time to close before starting another instance.
      queue.next_start=r.time_precise()+(job.in_tab and .2 or 2)
    elseif os.time()-(job.started or os.time())>1800 then
      queue.paused=true
    end
  elseif not queue.paused and #queue.waiting>0 and r.time_precise()>(queue.next_start or 0) then
    local job=table.remove(queue.waiting,1);job.started=os.time();queue.active=job
    -- The render mode is stored before the queue is saved: after a crash the restore above
    -- must know whether the job ran in a tab of this REAPER.
    local in_tab=settings.render_in_tab~=false
    job.in_tab=in_tab or nil
    local saved,why=queue_save()
    if not saved then
      queue.active=nil;table.insert(queue.waiting,1,job);queue.paused=true
      status='Cannot save queue: '..tostring(why);return
    end
    local ok,err
    if in_tab then
      -- Default: render in a new tab of this REAPER, no second instance to start.
      H.worker=H.worker or dofile(dir..'lib/worker.lua')
      ok,err=pcall(H.worker.run,job.folder..'/job.json',function() end,{in_tab=true})
    else ok,err=pcall(P.launch,r,job) end
    if not ok then queue.active=nil;queue.paused=true;queue_save();status='Preview launch failed: '..tostring(err) end
  end
end
local rgba,next_theme_update
local preview_options_ui
local function settings_ui()
  if I.Button(ctx,T('Rescan')) then rescan() end
  I.Separator(ctx)
  if I.TreeNode(ctx,T('Interface')) then
    local languages={{'en','English'},{'ru','Русский'}}
    if I.BeginCombo(ctx,T('Language')..'##language',settings.language=='ru' and 'Русский' or 'English') then
      for _,lang in ipairs(languages) do
        if I.Selectable(ctx,lang[2],settings.language==lang[1]) then
          settings.language=lang[1];settings.language_set=true;save()
        end
      end
      I.EndCombo(ctx)
    end
    if I.BeginCombo(ctx,T('Peak colours'),T(settings.wave_color_mode=='spectral' and 'Spectral peaks' or 'Amplitude peaks')) then
      for _,opt in ipairs({'spectral','amplitude'}) do
        if I.Selectable(ctx,T(opt=='spectral' and 'Spectral peaks' or 'Amplitude peaks'),settings.wave_color_mode==opt) then settings.wave_color_mode=opt;save() end
      end
      I.EndCombo(ctx)
    end
    I.TextDisabled(ctx,T('Background'))
    if I.Button(ctx,T('Reset Background')) then
      settings.background_color=rgba('col_tracklistbg',0x333333ff);next_theme_update=0;save()
    end
    local changed,brightness=I.SliderDouble(ctx,T('Text and icon brightness'),settings.text_brightness,0,2,'%.2f')
    if changed then settings.text_brightness=brightness;next_theme_update=0;save() end
    if I.IsItemHovered(ctx) and I.IsMouseDoubleClicked(ctx,0) then
      settings.text_brightness=1;next_theme_update=0;save()
    end
    local new_color
    changed,new_color=I.ColorEdit4(ctx,T('Accent colour'),settings.accent_color or rgba('col_toolbar_text_on',0xd8fdfdff))
    if changed then settings.accent_color=new_color;next_theme_update=0;save() end
    changed,new_color=I.ColorEdit4(ctx,T('Selection colour'),settings.selected_color or rgba('genlist_selbg',0x369cffff))
    if changed then settings.selected_color=new_color;next_theme_update=0;save() end
    I.TreePop(ctx)
  end
  if I.TreeNode(ctx,T('Docking')) then
    local dock_changed,dock_enabled=I.Checkbox(ctx,T('Join Media Explorer dock on startup'),settings.dock_media~=false)
    if dock_changed then
      settings.dock_media=dock_enabled;dock_request=dock_enabled and 'join' or 'float';save()
    end
    I.TextWrapped(ctx,T('ReaFinder and Media Explorer share one REAPER dock as tabs. Audio previews play here; Media Explorer remains an alternative.'))
    I.TreePop(ctx)
  end
  if I.TreeNode(ctx,T('Keyboard shortcuts')) then
    I.TextWrapped(ctx,T('Panel keys work only while ReaFinder has focus. To assign the shortcut that opens this panel, use REAPER Actions > Show action list > ReaFinder > Add shortcut.'))
    for _,op in ipairs(operations) do
      if I.BeginCombo(ctx,T(op)..'##key_'..op,settings.keys[op]) then
        for _,key in ipairs(key_names) do
          if I.Selectable(ctx,key,settings.keys[op]==key) then
            local conflict
            for other,k in pairs(settings.keys) do if other~=op and k==key then conflict=other end end
            if conflict then status='Key already assigned to '..conflict..'. Choose another key first.'
            else settings.keys[op]=key; save() end
          end
        end
        I.EndCombo(ctx)
      end
    end
    if I.Button(ctx,T('Restore default keys')) then
      for op,key in pairs(C.defaults.keys) do settings.keys[op]=key end
      save()
    end
    I.TreePop(ctx)
  end
  if I.TreeNode(ctx,T('Library')) then
    local changed
    changed,settings.close_after=I.Checkbox(ctx,T('Close after successful action'),settings.close_after==true)
    if changed then save() end
    changed,settings.use_local=I.Checkbox(ctx,T('Use verified SSD copies when available'),settings.use_local~=false)
    if changed then save(); rescan() end
      for _,entry in ipairs({{'Track','Custom track folders'},{'FX','Custom FX folders'},{'Project','Custom project folders'}}) do
        local kind,label=entry[1],entry[2]
        local edited,value=I.InputTextMultiline(ctx,T(label),settings.custom_roots[kind] or '',-1,55)
        if edited then settings.custom_roots[kind]=value end
        if I.IsItemDeactivatedAfterEdit(ctx) then save();rescan() end
      end
    I.TextWrapped(ctx,T('SSD copies are snapshots. Originals and iCloud files stay intact. Rescan reloads the index; it does not copy new media.'))
    I.TreePop(ctx)
  end
  preview_options_ui()
  if I.TreeNode(ctx,T('Preview and stems')) then
    I.TextWrapped(ctx,T('Create Preview also renders stems. Both commands produce the same files.'))
    I.TextWrapped(ctx,T('Preview.wav is saved beside the stems. Normalization: off. No render delay, no tail.'))
    I.TextWrapped(ctx,T('Stems are rendered before parent-folder and master FX; Preview.wav contains the full master mix.'))
    local open_changed,open_with=I.Checkbox(ctx,T('Load with REAPER (hidden)'),settings.open_with_reaper~=false)
    if open_changed then
      settings.open_with_reaper=open_with;save()
      r.SetExtState('ReaFinder','open_at_start',open_with and '1' or '0',true)
      if open_with then pcall(H.startup_hook) end
    end
    tip(T('ReaFinder loads in the background when REAPER starts (Scripts/__startup.lua), so it opens at once. Show it with p2b_ReaFinder_toggle.lua. Closing the window only hides it.'))
    local tab_changed,in_tab=I.Checkbox(ctx,T('Render in a tab of this REAPER'),settings.render_in_tab~=false)
    if tab_changed then settings.render_in_tab=in_tab;save() end
    tip(T('On: a new project tab, the render starts at once. Off: a separate background REAPER (about 15 s to start, then it stays for 10 minutes).'))
    local old_changed,delete_old=I.Checkbox(ctx,T('Delete old stems'),settings.stems_delete_old==true)
    if old_changed then settings.stems_delete_old=delete_old;save() end
    tip(T('Stems made before the new layout: off moves them to the old subfolder, on deletes them after a new split.'))
    local exclude_changed,exclude=I.InputText(ctx,T('Exclude from stems'),settings.stems_exclude or P.default_stems_exclude)
    if exclude_changed then settings.stems_exclude=exclude end
    if I.IsItemDeactivatedAfterEdit(ctx) then save() end
    tip(T('Track names separated by commas. These tracks get no stem file.'))
    I.TreePop(ctx)
  end
  if I.TreeNode(ctx,T('Storage')) then
      local changed_root,new_root=I.InputText(ctx,T('FX preview folder'),settings.preview_root or '')
      if changed_root then settings.preview_root=new_root end
      if I.IsItemDeactivatedAfterEdit(ctx) then save() end
    I.TextWrapped(ctx,T('Metadata: ')..data..'/metadata.json')
    if read_only then I.TextWrapped(ctx,T('Metadata is read-only because the saved JSON is damaged. Restore the file and restart.')) end
    I.TreePop(ctx)
  end
  I.Separator(ctx)
  if I.Button(ctx,T('Done')) then settings_open=false; focus=true end
end
local descriptions={Track='Insert as new tracks',Project='Open template in NEW tab',FX='Append FX to ONE selected track',Action='Run Main action'}
local action_hints={
  Track='Insert this template as new tracks in the current project',
  Project='Open this project template in a new project tab',
  FX='Append this FX chain to the selected track',
  Action='Run this REAPER action',
}
local theme={}
next_theme_update=0
rgba=function(key,fallback)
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
  if r.time_precise()>=next_theme_update then
    if not settings.background_color then
      settings.background_color=rgba('col_tracklistbg',0x333333ff)
      save()
    end
    theme.bg=settings.background_color
    theme.list=blend(rgba('genlist_bg',theme.bg),0xFFFFFFFF,.075)
    local original_text=rgba('genlist_fg',0xC0C0C0FF)
    local brightness=math.max(0,math.min(2,settings.text_brightness or 1))
    theme.text=brightness<=1 and blend(theme.bg,original_text,brightness) or blend(original_text,0xffffffff,brightness-1)
    theme.selection=settings.selected_color or rgba('genlist_selbg',0xEBEBEBFF)
    theme.selected_text=rgba('genlist_selfg',0x494949FF)
    theme.accent=settings.accent_color or rgba('col_toolbar_text_on',theme.text)
    theme.button=blend(theme.bg,theme.text,.11)
    theme.hover=blend(theme.bg,theme.text,.23)
    theme.active=blend(theme.bg,theme.text,.32)
    theme.muted=blend(theme.bg,theme.text,.67)
    theme.border=blend(theme.bg,theme.text,.16)
    next_theme_update=r.time_precise()+1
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
  elseif icon=='loop' then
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
local function inform(message)
  local x,y=I.GetMousePos(ctx)
  toast={message=message,until_time=r.time_precise()+3,x=x+14,y=y+14}
  status=message
end
local function selection_items()
  local out={}
  for _,row in ipairs(results) do if selected_keys[row.item.key] then out[#out+1]=row.item end end
  return out
end
-- A stem row is selected on its own: template selection is cleared, the bottom panel shows it.
function H.select_stem(stem_it)
  H.selected_stem=stem_it.path or (stem_it.meta and stem_it.meta.preview);H.selected_stem_item=stem_it
  selected_keys={};selected=0
end
local function select_row(n,extend,toggle)
  local it=results[n] and results[n].item
  if not it then return end
  H.selected_stem=nil;H.selected_stem_item=nil
  -- Ctrl-click adds or removes one template, the anchor moves to it.
  if toggle then
    if selected_keys[it.key] then selected_keys[it.key]=nil else selected_keys[it.key]=true end
    selection_anchor=it.key;selected=n
    return
  end
  local old=results[selected] and results[selected].item
  if old and old.key~=it.key then
    old.meta.preview_loop=false;old.meta.preview_loop_start=0;old.meta.preview_loop_end=0
    if player.item==old then player:update_loop() end
  end
  if extend and selection_anchor then selected_keys=Browser.range(results,visible_rows,selection_anchor,it.key)
  else selected_keys={[it.key]=true};selection_anchor=it.key end
  selected=n
end
local function context_single(targets,op)
  if #targets~=1 then inform(T('Select one file for this action.'));return end
  push_action{op=op,item=targets[1]}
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
      for _,it in ipairs(targets) do it.meta.favorite=true end;dirty=true;save()
    end
    if I.MenuItem(ctx,T('Remove Favorites')) then
      for _,it in ipairs(targets) do it.meta.favorite=false end;dirty=true;save()
    end
    if I.MenuItem(ctx,T('Add to Arrangement')) then
      local supported=#targets>0
      if #targets>1 then for _,it in ipairs(targets) do if it.kind~='Track' and it.kind~='FX' then supported=false end end end
      if supported then pending_batch=targets;pending_collapse=false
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
      settings.table_revision=settings.table_revision+1;columns_apply=true;save()
    end
    if I.BeginMenu(ctx,T('Columns')) then
      for n,c in ipairs(COLUMNS) do
        if not c.no_hide then
          local enabled=column_enabled(c)
          if I.MenuItem(ctx,T(c.label)..'##column_'..n,nil,enabled) then
            settings.columns[c.label]=not enabled
            settings.table_revision=settings.table_revision+1
            columns_apply=true
            save()
          end
        end
      end
      I.EndMenu(ctx)
    end
end
local wave_cache={}
local wave_jobs,wave_enqueued={},{}
local wave_job
local function wave_tick()
  if not wave_job and #wave_jobs>0 then
    local path=table.remove(wave_jobs,1)
    wave_job={path=path,state=Wave.analyzer(r,path)}
  end
  if not wave_job then return end
  local deadline=r.time_precise()+.003
  repeat
    local state=wave_job.state
    local ok,err=coroutine.resume(state.co)
    if not ok then state:cancel();status='Wave analysis: '..tostring(err);wave_job=nil;return end
    if coroutine.status(state.co)=='dead' then
      if state.output then
        wave_cache[wave_job.path]=state.output
        if not read_only then C.save(wave_job.path..'.wave.json',state.output) end
      end
      wave_job=nil;return
    end
  until r.time_precise()>deadline
end
-- A finished render replaces the file: drop the cached waveform (or a cached 'no file').
function H.forget_wave(path)
  if path then wave_cache[path]=nil;wave_enqueued[path]=nil end
end
local wave_drag
local loop_transfer
local small_wave_press
-- Use one captured gesture even when peak analysis finishes between press and release.
local function begin_small_wave_press(it,time)
  if it.kind=='Stem' then H.select_stem(it) end
  local x,y=r.GetMousePosition()
  local left,top=I.GetItemRectMin(ctx)
  local right,bottom=I.GetItemRectMax(ctx)
  small_wave_press={item=it,time=time,x=x,y=y,left=left,top=top,right=right,bottom=bottom}
end
local function finish_small_wave_press()
  local press=small_wave_press
  if not press or not I.IsMouseReleased(ctx,0) then return end
  small_wave_press=nil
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
  local cue=math.min(wave.duration,m.preview_cue or 0)
  if cue>=first_time and cue<=first_time+span then
    local cx=time_to_x(cue);I.DrawList_AddLine(draw,cx,y,cx,y+height,0xffc266ff,2)
  end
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
    tip(T('Click: play from here · Right click: stop'))
    if I.IsMouseClicked(ctx,1) then push_action{op='stop'} end
    if I.IsMouseClicked(ctx,0) then
      local center_x=large and b>a and time_to_x((a+b)/2) or -1000
      local mouse_y=select(2,I.GetMousePos(ctx))
      local near_transfer=large and b>a and math.abs(mx-center_x)<=9 and math.abs(mouse_y-(y+height-5))<=10
      local near_start=large and b>a and math.abs(mx-time_to_x(a))<=8
      local near_end=large and b>a and math.abs(mx-time_to_x(b))<=8
      if near_transfer then
        local screen_x,screen_y=r.GetMousePosition()
        loop_transfer={item=it,x=screen_x,y=screen_y}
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
local function build_visible_rows()
  local tree=Browser.tree(results,tree_open)
  local rows={}
  for _,row in ipairs(tree) do
    rows[#rows+1]=row
    if row.index then
      local it=results[row.index].item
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
local slow_call_used=false
local function created_date(path)
  if file_dates[path]~=nil then return file_dates[path] end
  -- js_ReaScriptAPI reads the date in-process; the shell fallback blocks the UI for ~0.3 s,
  -- so it runs for at most one file per frame.
  local date='—'
  if r.JS_File_Stat then
    local ok,_,_,_,_,created=pcall(r.JS_File_Stat,path) -- retval,size,accessed,modified,created
    local y,m,d=tostring(created or ''):match('^(%d%d%d%d)[%.%-](%d%d)[%.%-](%d%d)')
    if ok and y then date=y..'-'..m..'-'..d end
  elseif not slow_call_used then
    slow_call_used=true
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
local row_press,stem_press
local pitch_reset_latch,volume_reset_latch=false,false
-- Small waveform fills its table cell edge to edge: the cell padding is skipped on the left,
-- right and top. The bottom keeps one padding so the row stays row_height tall.
-- Wide enough for the FOLDER tag in the small font.
local STEM_WAVE_INSET=44
-- Two-letter drum tag drawn left of a stem's waveform. First matching rule wins; words are
-- matched in the lower-case track name. No match: the first two letters of the name.
local DRUM_TAGS={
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
local function wave_cell(it,row_height,inset)
  local pad_x,pad_y=I.GetStyleVar(ctx,I.StyleVar_CellPadding)
  local x,y=I.GetCursorScreenPos(ctx)
  -- inset: space on the left, so sub-level rows (stems) start further right.
  local w=I.GetContentRegionAvail(ctx)+2*pad_x-(inset or 0)
  I.SetCursorScreenPos(ctx,x-pad_x+(inset or 0),y-pad_y)
  waveform(it,w,row_height-pad_y,false)
end
local function main_ui()
  I.PushStyleVar(ctx,I.StyleVar_FramePadding,4,4)
  local control_size=I.GetFrameHeight(ctx)
  -- Settings: the left panel opens only with it.
  if icon_button('settings','settings',control_size,settings_open) then settings_open=not settings_open end
  tip(T('Settings')..' · ReaFinder '..VERSION)
  I.SameLine(ctx,0,4)
  if icon_button('search_history','down',control_size) then I.OpenPopup(ctx,'recent_searches') end
  tip(T('Recent searches'))
  -- The list opens under the button and leaves it visible.
  local hx1=I.GetItemRectMin(ctx)
  local _,hy2=I.GetItemRectMax(ctx)
  I.SetNextWindowPos(ctx,hx1,hy2+4,I.Cond_Appearing)
  if I.BeginPopup(ctx,'recent_searches') then
    for _,old in ipairs(settings.search_history) do
      if I.Selectable(ctx,old) then query=old;dirty=true;scroll_to=true;focus=true end
    end
    I.EndPopup(ctx)
  end
  -- Search field right after its Recent searches arrow; Arrange, Match BPM, Repitch at the right edge.
  I.SameLine(ctx,0,4)
  if focus then I.SetKeyboardFocusHere(ctx);focus=false end
  local toggles_w=H.preview_toggles_width()
  I.SetNextItemWidth(ctx,math.max(80,I.GetContentRegionAvail(ctx)-toggles_w-9))
  local changed
  local previous_query=query
  changed,query=I.InputTextWithHint(ctx,'##search'..search_gen,T('Search name, folder or tags...'),query)
  local search_active=I.IsItemActive(ctx)
  local shift_space=I.GetKeyMods(ctx)==I.Mod_Shift and I.IsKeyPressed(ctx,I.Key_Space,false)
  local space_consumed=false
  if shift_space and search_active then
    space_consumed=true
    -- Shift+Space is the preview shortcut: drop the typed space and leave the field.
    query=previous_query;changed=false;search_active=false;search_gen=search_gen+1
  end
  if search_active and I.IsKeyPressed(ctx,I.Key_Enter,false) then remember_query() end
  if I.IsItemDeactivatedAfterEdit(ctx) then remember_query() end
  I.SameLine(ctx,0,9)
  I.SetCursorPosX(ctx,math.max(I.GetCursorPosX(ctx),I.GetCursorPosX(ctx)+I.GetContentRegionAvail(ctx)-toggles_w))
  H.preview_toggles()
  if changed then dirty=true;scroll_to=true end
  rebuild()
  if rows_dirty then visible_rows=build_visible_rows();rows_dirty=false end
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
      for _,v in ipairs(visible_rows) do if v.index then indexes[#indexes+1]=v.index;if v.index==selected then current=#indexes end end end
      local at=math.max(1,math.min(#indexes,current+direction))
      if indexes[at] then select_row(indexes[at],false);scroll_to=true end
    end
    if pressed('search') then focus=true end
    -- Ctrl+A (Cmd+A): select every template in the list, e.g. to create previews for all.
    if not search_active and (I.GetKeyMods(ctx)==I.Mod_Ctrl or (I.Mod_Super and I.GetKeyMods(ctx)==I.Mod_Super))
      and I.IsKeyPressed(ctx,I.Key_A,false) then
      selected_keys={};H.selected_stem=nil;H.selected_stem_item=nil
      for _,row in ipairs(results) do if row.item.kind~='Action' then selected_keys[row.item.key]=true end end
    end
    if pressed('favorite') then favorite() end
    if pressed('close') then
      -- First Escape clears the search, the next one closes ReaFinder.
      if query~='' then query='';dirty=true;search_gen=search_gen+1 else H.close_window() end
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
  local panel_height=80
  local result_height=math.max(80,I.GetWindowHeight(ctx)-I.GetCursorPosY(ctx)-panel_height-8)
  I.PushStyleVar(ctx,I.StyleVar_WindowPadding,0,0)
  I.PushStyleColor(ctx,I.Col_ChildBg,theme.list)
  local results_visible=I.BeginChild(ctx,'results',0,result_height,0)
  -- Zero padding is only for the child itself; popups and tooltips opened inside need normal padding.
  I.PopStyleVar(ctx)
  if results_visible then
    local row_height=30
    if scroll_to and selected>0 then
      local display_index
      for n,row in ipairs(visible_rows) do if row.index==selected then display_index=n;break end end
      if display_index then
        local y=(display_index-1)*row_height;local top=I.GetScrollY(ctx)
        local _,h=I.GetContentRegionAvail(ctx)
        if y<top then I.SetScrollY(ctx,y) elseif y+row_height>top+h then I.SetScrollY(ctx,math.max(0,y+row_height-h)) end
      end
      scroll_to=false
    end
    local flags=I.TableFlags_RowBg | I.TableFlags_SizingStretchProp | I.TableFlags_Sortable |
      I.TableFlags_SortTristate | I.TableFlags_Reorderable | I.TableFlags_Resizable | I.TableFlags_Hideable |
      I.TableFlags_BordersInnerV | I.TableFlags_ScrollY
    local _,table_h=I.GetContentRegionAvail(ctx)
    if I.BeginTable(ctx,'template_rows_v20_'..settings.table_revision,#COLUMNS,flags,0,table_h) then
      for n,c in ipairs(COLUMNS) do
        local f=c.stretch and I.TableColumnFlags_WidthStretch or I.TableColumnFlags_WidthFixed
        f=f | (c.sort and I.TableColumnFlags_PreferSortDescending or I.TableColumnFlags_NoSort)
        if c.no_hide then f=f|I.TableColumnFlags_NoHide end
        if c.fixed then f=f|I.TableColumnFlags_NoResize end
        I.TableSetupColumn(ctx,T(c.label),f,c.width,c.id)
        if columns_apply and not c.no_hide then I.TableSetColumnEnabled(ctx,n-1,column_enabled(c)) end
      end
      columns_apply=false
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
      if has_sort and (sort_changed or results_need_sort) then
        local ok,_,column_id,direction=I.TableGetColumnSortSpecs(ctx,0)
        local sort_column=ok and column_by_id[column_id]
        if sort_column and sort_column.sort then
          local key=results[selected] and results[selected].item.key
          C.sort_rows(results,sort_column.sort,direction==I.SortDirection_Ascending)
          if key then for n,row in ipairs(results) do if row.item.key==key then selected=n;break end end end
        end
      end
      if results_need_sort or sort_changed then rows_dirty=true end
      results_need_sort=false
      if rows_dirty then visible_rows=build_visible_rows();rows_dirty=false end
      I.ListClipper_Begin(clipper,#visible_rows,row_height)
      while I.ListClipper_Step(clipper) do
        local first,last=I.ListClipper_GetDisplayRange(clipper)
        for n=first+1,last do
          local visible=visible_rows[n];local folder=visible.folder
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
            if col('name') then
              I.SetCursorPosX(ctx,I.GetCursorPosX(ctx)+(visible.depth or 0)*15+19+TREE_PAD)
              local stem_name=(stem.index and ('%02d '):format(stem.index) or '')..(stem.name or stem.path:match('[^/]+$'))
              I.PushStyleVar(ctx,I.StyleVar_SelectableTextAlign,0,.5)
              -- Images/RF_tree_stem.png replaces the note sign when present.
              local stem_icon=icon_strip('tree_stem')
              local stem_chosen=H.selected_stem_item==stem_it or (H.selected_stem~=nil and H.selected_stem==stem_it.path)
              -- Same look as a template row: selection colour on the whole row, the name drawn
              -- by hand on top in the selected text colour.
              if stem_chosen then I.TableSetBgColor(ctx,I.TableBgTarget_RowBg1,theme.selection) end
              I.PushStyleColor(ctx,I.Col_Header,theme.selection)
              I.PushStyleColor(ctx,I.Col_HeaderHovered,stem_chosen and theme.selection or theme.hover)
              I.PushStyleColor(ctx,I.Col_HeaderActive,theme.selection)
              local name_x,name_y=I.GetCursorScreenPos(ctx)
              local stem_clicked=I.Selectable(ctx,'##stem',stem_chosen,I.SelectableFlags_AllowDoubleClick,0,row_height-4)
              I.PopStyleColor(ctx,3)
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
                local mx,my=r.GetMousePosition();stem_press={item=stem_it,x=mx,y=my,template_drag=true}
              end
              if I.BeginPopupContextItem(ctx,'stem_context') then
                if stem_it.template_item and I.MenuItem(ctx,T('Insert track (no render)')) then request_run(stem_it.template_item) end
                if I.MenuItem(ctx,T('Insert audio')) then push_action{op='insert_audio_range',item=stem_it} end
                I.Separator(ctx)
                if I.MenuItem(ctx,T('Rename...')) then push_action{op='rename_stem',stem=stem,parent=parent} end
                if I.MenuItem(ctx,T('Open in Media Explorer')) then push_action{op='external',item=stem_it} end
                if I.MenuItem(ctx,T('Delete')) then push_action{op='delete_stem',stem=stem,parent=parent} end
                I.EndPopup(ctx)
              end
            end
            if col('wave') then
              -- Track rows start further right than the template row, as a sub-level; the
              -- inset holds the two-letter drum tag (KD, SD, HH...).
              local tx,ty=I.GetCursorScreenPos(ctx)
              local pad_x=I.GetStyleVar(ctx,I.StyleVar_CellPadding)
              local tag=H.drum_tag(stem.name or stem.path:match('[^/\\]+$'),H.stem_is_folder(stem))
              if #tag>2 then
                -- Long tags (FOLDER) in a smaller font, to fit the tag column.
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
            I.PopID(ctx)
          elseif folder then
            I.PushID(ctx,folder.key);I.TableNextRow(ctx,0,row_height)
            if col('name') then
              local label=({Track=T('Templates'),FX='FX',Project=T('Projects'),Action=T('Actions')})[folder.kind]
              if folder.key~=folder.kind then label=T(folder.name) end -- only a root row shows its kind
              I.SetCursorPosX(ctx,I.GetCursorPosX(ctx)+visible.depth*15)
              local x,y=I.GetCursorScreenPos(ctx)
              -- Opens and closes on double click or on the arrow; middle click opens it on disk.
              if I.Selectable(ctx,'##folder',false,I.SelectableFlags_AllowDoubleClick,0,row_height-4) then
                local on_icon=I.GetMousePos(ctx)<x+TREE_PAD+ICON_TREE+TREE_GAP
                if on_icon or I.IsMouseDoubleClicked(ctx,0) then
                  tree_open[folder.key]=not tree_open[folder.key];rows_dirty=true
                  selected_keys={};selected=0
                  if folder.key==folder.kind then filter=folder.kind end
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
                  rows_dirty=true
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
            local index=visible.index;local it=results[index].item
            I.PushID(ctx,it.key);I.TableNextRow(ctx,0,row_height)
            if col('name') then
              I.SetCursorPosX(ctx,I.GetCursorPosX(ctx)+visible.depth*15)
              local x,y=I.GetCursorScreenPos(ctx)
              local label=results[index].group or it.name
              local chosen=selected_keys[it.key]==true
              I.PushStyleColor(ctx,I.Col_Header,theme.selection)
              I.PushStyleColor(ctx,I.Col_HeaderHovered,chosen and theme.selection or theme.hover)
              -- Pressed row: the selection colour at once, not the lighter theme 'active' grey.
              I.PushStyleColor(ctx,I.Col_HeaderActive,theme.selection)
              I.PushStyleColor(ctx,I.Col_Text,chosen and theme.selected_text or theme.text)
              -- A template with split tracks opens like a folder: click on its file icon.
              local has_tracks=P.stems_eligible(it) and #(it.meta.stems or {})>0
              local mx,my=I.GetMousePos(ctx)
              if I.Selectable(ctx,'##row',chosen,I.SelectableFlags_AllowDoubleClick,0,row_height-4) then
                if has_tracks and mx<x+TREE_PAD+ICON_TREE+TREE_GAP then stems_open[it.key]=not stems_open[it.key];rows_dirty=true
                else
                  local mods=I.GetKeyMods(ctx)
                  select_row(index,(mods&I.Mod_Shift)~=0,(mods&(I.Mod_Ctrl|(I.Mod_Super or 0)))~=0)
                  if I.IsMouseDoubleClicked(ctx,0) then request_run(it) end
                end
              end
              chosen=selected_keys[it.key]==true or I.IsItemActive(ctx)
              if it.kind~='Action' and I.IsItemHovered(ctx) and I.IsMouseClicked(ctx,0) and r.GetMousePosition then
                local mx,my=r.GetMousePosition();row_press={item=it,x=mx,y=my}
              end
              I.PopStyleColor(ctx,4)
              -- Templates always use the file strip; only expansion selects the third frame.
              local icon_w=draw_tree_icon(x,y,visible.depth,false,has_tracks and stems_open[it.key],row_height-4,has_tracks)
              I.DrawList_AddText(I.GetWindowDrawList(ctx),x+icon_w,y+(row_height-4-I.GetTextLineHeight(ctx))/2,chosen and theme.selected_text or theme.text,label)
              -- Right click selects the row (also while another context menu is still open), so
              -- the menu always belongs to the highlighted row.
              if I.IsItemHovered(ctx,I.HoveredFlags_AllowWhenBlockedByPopup) and I.IsMouseClicked(ctx,1)
                and (not selected_keys[it.key] or H.selected_stem_item) then select_row(index,false) end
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
              if cell_button('split',label,24,outdated and theme.accent or theme.muted,count==0 and 'stems' or nil) then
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
              if cell_button('favorite','',24,nil,'star',it.meta.favorite) then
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
              if not slow_call_used and not tuner_cache[path] and exists(path) then
                slow_call_used=true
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
            I.PopID(ctx)
          end
        end
      end
      I.EndTable(ctx)
    end
    if #results==0 then I.TextWrapped(ctx,T(scan and 'Building index...' or 'No matches. Try another name, filter or Rescan.')) end
    -- ReaImGui already ends a child when BeginChild returns false.
    I.EndChild(ctx)
  end
  I.PopStyleColor(ctx)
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
end
-- Preview volume fader in dB, drawn by hand. Relative drag: a click does not move it, the
-- value follows the mouse movement slowly, above 0 dB even slower. Shift: fine. Wheel: steps.
-- Double click: 0 dB. Bottom: -inf.
-- Constants live inside the function: the main chunk is at Lua's limit of 200 locals.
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
preview_options_ui=function(expanded)
  if expanded or I.TreeNode(ctx,T('Preview options')) then
    I.SetNextItemWidth(ctx,100)
    local ch;ch,render_options.bars=I.SliderInt(ctx,T('Test note bars'),render_options.bars,1,8)
    -- Test note for a template without MIDI or audio; ReaFinder asks before using it.
    I.SetNextItemWidth(ctx,100)
    ch,render_options.note=I.SliderInt(ctx,T('MIDI note')..'##midi_note',render_options.note,0,127,
      render_options.note..' ('..H.note_name(render_options.note)..')')
    local targets=selection_items()
    if #targets==1 and targets[1].kind=='FX' then
      if I.Button(ctx,T('Choose FX input audio...')) then push_action{op='input'} end
      I.TextWrapped(ctx,render_options.source~='' and render_options.source or T('FX chains need an input sound.'))
    end
    if not expanded then I.TreePop(ctx) end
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
-- Queue state and buttons: in the Settings panel and in the right-click menu of the render bar.
function H.queue_controls()
    if queue.active or #queue.waiting>0 then
      I.TextWrapped(ctx,T('Previews: %d waiting | %s%s'):format(#queue.waiting,queue.active and (T('Preparing ')..queue.active.name) or T('Ready'),queue.paused and T(' | paused: check background REAPER') or ''))
      if I.Button(ctx,T(queue.paused and 'Resume queue' or 'Pause queue')) then queue.paused=not queue.paused;queue_save() end
      I.SameLine(ctx)
      if I.Button(ctx,T('Cancel queue')) then
        queue.waiting={};queue.paused=true
        local stopped=false
        if queue.active then
          local why
          stopped,why=Platform.cancel(r,queue.active)
          if not stopped and why then status='Cancellation requested: '..why end
          if stopped then queue.active=nil end
        end
        queue_save();if stopped then status='Render stopped.' elseif not queue.active then status='Queue cancelled.' end
      end
      if queue.active and os.time()-(queue.active.started or os.time())>1800 then
        I.TextWrapped(ctx,T('A plugin may be waiting for input in the background REAPER. Close its dialog or stop that instance first.'))
        if I.Button(ctx,T('Forget job after stopping its worker')) then
          queue.active=nil;queue.paused=true;queue_save()
          status='Job detached. Queue remains paused; resume after closing the stalled worker.'
        end
      end
    end
end
-- Left panel: only while Settings is open (the gear sits in the search row).
local function sidebar_ui()
  if reveal_preview then I.SetScrollY(ctx,0);reveal_preview=false end
  I.PushItemWidth(ctx,125);settings_ui();I.PopItemWidth(ctx)
  H.queue_controls()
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
  if edited and it then it.meta.tags=tags;C.refresh(it);dirty=true end
  if I.IsItemDeactivatedAfterEdit(ctx) then save() end
  if I.IsItemActive(ctx) then pending=nil end
  tip(T('Tags: instrument, genre, BPM, notes. Search includes this field.'))
  I.EndDisabled(ctx)
end
-- Width of the three checkboxes below, to keep them at the right edge of the search row.
function H.preview_toggles_width()
  local box=I.GetFrameHeight(ctx)
  local inner=I.GetStyleVar(ctx,I.StyleVar_ItemInnerSpacing)
  local w=0
  for _,label in ipairs{'Arrange','Match BPM','Repitch'} do
    w=w+box+inner+I.CalcTextSize(ctx,label)
  end
  return w+9*2
end
-- Arrange, Match BPM, Repitch: in the search row, at its right edge.
function H.preview_toggles()
  local targets=selection_items()
  local it=#targets==1 and targets[1] or nil
  local enabled=it and it.kind~='Action'
  local changed,value=I.Checkbox(ctx,'Arrange##sync_preview',settings.sync_preview~=false)
  if changed then
    settings.sync_preview=value;save()
    if enabled and player.item==it and (player.handle or player.armed) then push_action{op='play',item=it,position=player.position,toggle=false} end
  end
  tip(T('Preview follows Arrange transport and position. Play arms the preview; a stopped project waits for Arrange playback. This panel controls preview playback only.'))
  I.SameLine(ctx,0,9)
  changed,value=I.Checkbox(ctx,'Match BPM##match_preview',settings.match_tempo~=false)
  if changed then settings.match_tempo=value;save();push_action{op='tempo'} end
  tip(T('Preview rate = project BPM / preview BPM. Project tempo stays unchanged.'))
  I.SameLine(ctx,0,9)
  changed,value=I.Checkbox(ctx,'Repitch##repitch_preview',settings.repitch==true)
  if changed then settings.repitch=value;save();player:set('B_PPITCH',value and 0 or 1) end
  tip(T('Match BPM changes pitch together with speed, like a turntable. Off: time-stretch keeps the pitch.'))
end
local function notice_ui()
  if not toast then return end
  if r.time_precise()>toast.until_time or I.IsMouseClicked(ctx,0) or I.IsMouseClicked(ctx,1) then toast=nil;return end
  I.SetNextWindowPos(ctx,toast.x,toast.y,I.Cond_Always)
  I.SetNextWindowSizeConstraints(ctx,100,0,420,200)
  local shown=I.Begin(ctx,'##ReaFinder_notice',nil,I.WindowFlags_NoDecoration | I.WindowFlags_AlwaysAutoResize |
    I.WindowFlags_NoSavedSettings | I.WindowFlags_NoFocusOnAppearing | I.WindowFlags_NoNav)
  if shown then
    I.TextWrapped(ctx,TS(toast.message))
    I.End(ctx)
  end
end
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
local status_cache={}
-- F5 hides the window and keeps ReaFinder running. p2b_ReaFinder_toggle.lua (the action for F5)
-- sets ExtState 'toggle' while the 'alive' heartbeat is fresh; F5 inside the window works too.
-- Loaded by Scripts/__startup.lua with 'start_hidden' (its time): ReaFinder starts in the
-- background. A stale key (the start failed) must not hide a later manual launch.
local window_hidden=r.time_precise()-(tonumber(r.GetExtState('ReaFinder','start_hidden')) or -100)<30
r.DeleteExtState('ReaFinder','start_hidden',false)
-- Running ReaFinder.lua again (F5 on this script): visible window, the script ends; hidden
-- window, the script ends and starts again visible (flag 2), so one press always shows it.
-- p2b_ReaFinder_toggle.lua shows the hidden window at once, without a restart.
function H.action_options()
  if r.set_action_options then r.set_action_options(window_hidden and 3 or 1) end
end
H.action_options()
local last_toggle,next_alive=0,0
local function toggle_window()
  local now=r.time_precise()
  if now-last_toggle<.3 then return end -- the action and the in-window key may both fire
  last_toggle=now
  window_hidden=not window_hidden
  H.action_options()
  if not window_hidden then I.SetNextWindowFocus(ctx);focus=true end
  if section and command and command>0 then
    r.SetToggleCommandState(section,command,window_hidden and 0 or 1);r.RefreshToolbar2(section,command)
  end
end
-- With "Load with REAPER" on, closing (X, Escape, close after insert) only hides the window:
-- the index stays loaded and the next show is instant. Off: closing ends the script.
function H.close_window()
  if settings.open_with_reaper==false then running=false;return end
  if window_hidden then return end
  window_hidden=true;last_toggle=r.time_precise()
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
  slow_call_used=false
  queue_tick()
  wave_tick()
  if scan then
    local deadline=r.time_precise()+0.010
    repeat
      local success,err=coroutine.resume(scan.co)
      if not success then status='Scan error: '..tostring(err); scan=nil; break end
      if coroutine.status(scan.co)=='dead' then
        items=scan.items; status=#scan.warnings>0 and table.concat(scan.warnings,'\n') or 'Ready. Search by name, folder or tags.'
        recover_stems()
        save() -- also drops untouched action entries from older metadata files
        scan=nil; dirty=true; break
      end
    until r.time_precise()>deadline
  end
  if dock_request then
    local id,why
    if dock_request=='float' then id=0 else id,why=media_dock() end
    if id then I.SetNextWindowDockID(ctx,id);I.SetNextWindowFocus(ctx)
    elseif why then status=why end
    dock_request=nil
  end
  window_toggle_poll()
  local visible,open=false,true
  if not window_hidden then
  I.SetNextWindowSize(ctx,900,820,I.Cond_FirstUseEver)
  I.SetNextWindowSizeConstraints(ctx,400,240,2400,1600)
  -- WindowBg is captured by Begin. Pop the one-frame override immediately inside the window.
  I.PushStyleColor(ctx,I.Col_WindowBg,settings.background_color or rgba('col_tracklistbg',0x333333ff))
  visible,open=I.Begin(ctx,'ReaFinder — Template search',true,I.WindowFlags_NoCollapse | (settings_open and 0 or I.WindowFlags_NoNavInputs))
  I.PopStyleColor(ctx)
  local theme_colors=theme_push()
  if visible then
    window_docked=I.IsWindowDocked(ctx)
    if startup_dock_check_at and r.time_precise()>=startup_dock_check_at then
      if settings.dock_media~=false and not window_docked and not dock_request then dock_request='join' end
      startup_dock_check_at=nil
    end
    rebuild()
    local _,available_h=I.GetContentRegionAvail(ctx)
    -- The status line below takes one text line: separator, spacing and the text itself.
    local _,spacing_y=I.GetStyleVar(ctx,I.StyleVar_ItemSpacing)
    local height=math.max(80,available_h-math.ceil(I.GetTextLineHeight(ctx)+spacing_y*2+3))
    -- Settings panel on the left only while Settings is open. No layout table: the list child
    -- and its column table keep one ImGui ID in both modes, so column widths, order and
    -- visibility saved by ReaImGui are not lost when the layout changes.
    if settings_open then
      local sidebar_visible=I.BeginChild(ctx,'sidebar',255,height,0,I.WindowFlags_AlwaysVerticalScrollbar)
      if sidebar_visible then
        sidebar_ui()
        I.EndChild(ctx)
      end
      local x1,y1=I.GetItemRectMin(ctx)
      local x2,y2=I.GetItemRectMax(ctx)
      I.DrawList_AddRect(I.GetWindowDrawList(ctx),x1,y1,x2,y2,0x369cffff,2,0,2)
      I.SameLine(ctx,0,6)
    end
    if I.BeginChild(ctx,'library',0,height,0) then
      main_ui()
      I.EndChild(ctx)
    end
    I.Separator(ctx)
    -- Long errors stay accessible without taking rows away from the list.
    local short=TS(status):gsub('[\r\n]+',' ')
    local templates=0
    for _,row in ipairs(results) do if row.item.kind~='Action' then templates=templates+1 end end
    local count_text=T('%d templates / %d indexed%s',templates,#items,scan and T(' / scanning...') or '')
    local count_width=I.CalcTextSize(ctx,count_text)
    local remaining_width=I.GetContentRegionAvail(ctx)
    -- The render bar (see below) takes its width from the status text.
    local rendering=queue.active or #queue.waiting>0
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
      local job=queue.active or queue.waiting[1]
      local elapsed=queue.active and math.max(0,os.time()-(job.started or os.time())) or 0
      local expected=math.max(5,H.last_render_seconds or 15)
      local fraction=queue.active and math.min(.95,elapsed/expected) or 0
      local label=(queue.active and T('Rendering') or queue.paused and T('Paused') or T('Queued'))..': '..tostring(job.name or '')..
        (queue.active and (' · '..elapsed..' s') or '')..(#queue.waiting>0 and (' · +'..#queue.waiting) or '')
      I.ProgressBar(ctx,fraction,bar_w,I.GetTextLineHeight(ctx),label)
      if I.IsItemClicked(ctx,1) then I.OpenPopup(ctx,'queue_menu') end
      tip(T('Right click: pause, resume or cancel'))
      if I.BeginPopup(ctx,'queue_menu') then H.queue_controls();I.EndPopup(ctx) end
      I.SameLine(ctx)
    end
    I.TextDisabled(ctx,short)
    tip(TS(status))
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
  if not window_hidden and I.IsKeyPressed(ctx,I.Key_F5,false) then
    if f5_launches_main_script() then running=false else toggle_window() end
  end
  -- Finish clicks before drag/drop cleanup; native release may precede ImGui by a frame.
  finish_small_wave_press()
  local held=mouse_held()
  if small_wave_press and I.IsMouseDown(ctx,0) and I.IsMouseDragging(ctx,0,6) then
    if small_wave_press.item.kind=='Stem' then dragged_stem=small_wave_press.item
    else loop_transfer={item=small_wave_press.item,x=small_wave_press.x,y=small_wave_press.y} end
    small_wave_press=nil
  end
  do
    local mx,my=r.GetMousePosition()
    local function moved(press) return math.abs(mx-press.x)+math.abs(my-press.y)>4 end
    if held then
      if row_press and moved(row_press) then dragged_template=row_press.item;row_press=nil end
      if stem_press and moved(stem_press) then
        -- Dragging a track row inserts its template; dragging its waveform inserts audio.
        if stem_press.template_drag and stem_press.item.template_item then dragged_template=stem_press.item.template_item
        else dragged_stem=stem_press.item end
        stem_press=nil
      end
    else row_press=nil;stem_press=nil end
  end
  if held and (dragged_template or dragged_stem or loop_transfer) then
    local dragged=dragged_template or dragged_stem or loop_transfer.item
    if H.drag_logged~=dragged then
      H.drag_logged=dragged
      H.drag_log(('start: %s %q'):format(dragged_template and 'template' or dragged_stem and 'stem' or 'range',tostring(dragged.name)))
    end
    local label=dragged.name or ''
    if loop_transfer and not dragged_template and not dragged_stem then
      label=T('Range: ')..label
    end
    drag_ghost(label,dragged_template and dragged_template.kind or 'Stem')
  end
  if not window_hidden then notice_ui() end
  if not open then H.close_window() end
  -- Dispatch outside all ImGui Begin/End scopes; actions may open modal dialogs.
  if not held then H.drag_logged=nil end
  if dragged_template and not held then
    local target=drop_target()
    if target and (target.track or dragged_template.kind~='FX') then
      if target.track and (dragged_template.kind=='FX' or dragged_template.kind=='Track') then r.SetOnlyTrackSelected(target.track) end
      pending_drop={track=target.track,position=target.position}
      pending=dragged_template;pending_collapse=false
    elseif target then status='Drop an FX chain on a track.' end
    dragged_template=nil
  end
  if dragged_stem and not held then
    local target=drop_target()
    if target then
      push_action{op='insert_audio_range',item=dragged_stem,track=target.track,position=target.position,new_track=not target.track}
    end
    dragged_stem=nil
  end
  if loop_transfer and not held then
    local target=drop_target()
    local x,y=r.GetMousePosition()
    if target and math.abs(x-loop_transfer.x)+math.abs(y-loop_transfer.y)>12 then
      push_action{op='insert_audio_range',item=loop_transfer.item,track=target.track,position=target.position,new_track=not target.track}
    end
    loop_transfer=nil
  end
  if pending or pending_batch then
    local batch=pending_batch or {pending};pending=nil;pending_batch=nil
    local drop=pending_drop;pending_drop=nil
    local had_drop=drop~=nil
    local completed=true
    for _,it in ipairs(batch) do
      local success,result,message=xpcall(function()
        return C.execute(r,it,{collapse=pending_collapse,drop_track=drop and drop.track,drop_position=drop and drop.position})
      end,debug.traceback)
      drop=nil
      if success and result then
        it.meta.usage=it.meta.usage+1;it.meta.last_used=os.time()
        status=message or ('Done: '..it.name);dirty=true
      else
        if not success then log_error('execute '..tostring(it.path),result) end
        completed=false;status='Not completed: '..tostring(success and message or result)
        if had_drop then H.drag_log('insert failed: '..tostring(status)) end
        break
      end
    end
    save()
    if completed and settings.close_after then H.close_window() end
  end
  local actions=preview_actions;preview_actions={}
  for _,a in ipairs(actions) do
    local ok,result,message=xpcall(function()
      if a.op=='browser' then
        local hwnd=r.OpenMediaExplorer('',false)
        if hwnd then r.DockWindowActivate(hwnd);return true,'Media Explorer opened.' end
        return false,'Could not open Media Explorer.'
      elseif a.op=='play' or a.op=='seek' then
        if not P.exists(a.item.meta.preview) then
          settings_open=false;reveal_preview=true
          return false,T('Right-click the file → Create Preview. For an empty instrument, choose a test note in Preview options.')
        end
        -- Follow Arrange only while it is playing; otherwise Play starts the preview at once.
        local arrange_playing=(r.GetPlayState()&1)~=0
        return player:arm(a.item,a.position,a.op~='seek' and a.sync~=false and settings.sync_preview~=false and arrange_playing,
          settings.match_tempo,a.op=='play' and a.toggle~=false)
      elseif a.op=='external' then player:stop();return P.open(r,a.item)
      elseif a.op=='tuner' then return P.tuner(r)
      elseif a.op=='tuner_detect' then
        local note,method=Tuner.detect(r,a.path)
        tuner_cache[a.path]={note=note,method=method}
        return true,note and ('MX Tuner: '..note..' ('..method..')') or 'MX Tuner: key unknown.'
      elseif a.op=='open_dir' then
        local path=Platform.windows(r) and a.path:gsub('/','\\') or a.path
        return Platform.open_folder(r,path)
      elseif a.op=='folder' then
        local path=a.item.source_path or a.item.path
        local folder=path:match('^(.*)[/\\][^/\\]+$')
        if not folder then return false,'Template folder unavailable.' end
        return Platform.open_folder(r,folder)
      elseif a.op=='copy' then
        local path=a.item.source_path or a.item.path
        I.SetClipboardText(ctx,path)
        return true,'Copied: '..path
      elseif a.op=='rename' then
        local old_path=a.item.source_path or a.item.path
        local folder,old_file=old_path:match('^(.*[/\\])([^/\\]+)$')
        if not folder then return false,'Template path unavailable.' end
        local extension=old_file:match('(%.[^%.]+)$') or ''
        local chosen,new_name=r.GetUserInputs(T('Rename...'),1,T('Name (without extension):')..',extrawidth=200',a.item.name)
        if not chosen then return true,'Cancelled.' end
        new_name=(new_name or ''):match('^%s*(.-)%s*$')
        if not Platform.valid_name(new_name) then
          return false,'Enter a valid file name.'
        end
        if extension~='' and new_name:lower():sub(-#extension)==extension:lower() then
          new_name=new_name:sub(1,-#extension-1)
        end
        local new_path=folder..new_name..extension
        if new_path==old_path then return true,'Name unchanged.' end
        if P.exists(new_path) then return false,'A file with this name already exists.' end
        if in_user_folder(old_path) then
          local approved=r.MB(T('Rename this file?\n')..old_path..'\n→\n'..new_path,T('Rename...'),4)
          if approved~=6 then return true,'Cancelled.' end
        end
        local renamed,why=os.rename(old_path,new_path)
        if not renamed then return false,'Rename failed: '..tostring(why) end
        local new_key=C.key(new_path,r.GetOS():match('Win')~=nil)
        db.items[new_key]=a.item.meta;db.items[a.item.key]=nil
        selected_keys={[new_key]=true};selection_anchor=new_key
        save();rescan();dirty=true
        return true,'Renamed: '..new_name..extension
      elseif a.op=='stems' then
        queue_add_stems(a.item)
        return true,status
      elseif a.op=='preview' then
        -- Outside the ImGui frame: an empty template may ask a question.
        -- Track Templates: one render makes the preview and the stems together.
        if P.stems_eligible(a.item) then queue_add_stems(a.item) else queue_add(a.item) end
        return true,status
      elseif a.op=='rename_stem' then
        local old=a.stem.path
        local folder=old:match('^(.*[/\\])[^/\\]+$')
        if not folder then return false,'Stem path unavailable.' end
        local accepted,name=r.GetUserInputs(T('Rename...'),1,T('Stem name:')..',extrawidth=200',a.stem.name)
        if not accepted then return true,'Cancelled.' end
        name=(name or ''):match('^%s*(.-)%s*$')
        if read_only then return false,'Restore metadata before renaming stems.' end
        if player.item and player.item.meta.preview==old then player:stop() end
        local renamed,why=P.rename_stem(a.parent,a.stem,name)
        if not renamed then return false,why end
        stem_items[old]=nil;wave_cache[old]=nil
        save();dirty=true
        return true,why
      elseif a.op=='delete_stem' then
        if read_only then return false,'Restore metadata before removing stems.' end
        local path=a.stem.path
        local prompt=T('Move this stem and its cache to the adjacent .ReaFinder-Removed recovery folder?\n')
        if r.MB(prompt..path,T('Delete'),4)~=6 then return true,'Cancelled.' end
        if player.item and player.item.meta.preview==path then player:stop() end
        local removed,why=P.remove_stem(r,a.parent,a.stem)
        if not removed then return false,why end
        stem_items[path]=nil;wave_cache[path]=nil
        save();dirty=true
        return true,why
      elseif a.op=='insert_audio_range' then
        local track=a.track or r.GetSelectedTrack(0,0)
        if not track and not a.new_track then return false,'Select a track in Arrange first.' end
        local source=r.PCM_Source_CreateFromFile(a.item.meta.preview or '')
        if not source then return false,'Preview audio is unavailable.' end
        local length=r.GetMediaSourceLength(source)
        local meta=a.item.meta
        local first,last=0,length
        if (meta.preview_loop_end or 0)>(meta.preview_loop_start or 0)+.01 then
          first=math.max(0,math.min(length,meta.preview_loop_start))
          last=math.max(first,math.min(length,meta.preview_loop_end))
        end
        if last-first<.01 then r.PCM_Source_Destroy(source);return false,'Select a longer audio range.' end
        r.Undo_BeginBlock2(0)
        if a.new_track then
          local index=r.CountTracks(0)
          r.InsertTrackAtIndex(index,false)
          track=r.GetTrack(0,index)
          r.SetOnlyTrackSelected(track)
        end
        local media=r.AddMediaItemToTrack(track)
        local take=r.AddTakeToMediaItem(media)
        r.SetMediaItemTake_Source(take,source)
        r.SetMediaItemTakeInfo_Value(take,'D_STARTOFFS',first)
        r.SetMediaItemInfo_Value(media,'D_POSITION',a.position or r.GetCursorPosition())
        r.SetMediaItemInfo_Value(media,'D_LENGTH',last-first)
        r.UpdateItemInProject(media)
        r.Undo_EndBlock2(0,'Insert ReaFinder preview audio range',-1)
        r.UpdateArrange()
        return true,('Inserted %.2f s of preview audio.'):format(last-first)
      elseif a.op=='stop' then player:stop();return true,'Stopped.'
      elseif a.op=='pause' then return player:pause()
      elseif a.op=='loop' then
        if player.item==a.item then player:update_loop() end
        return true,'Preview loop updated.'
      elseif a.op=='tempo' then
        player.match_tempo=settings.match_tempo~=false
        local it=player.item or (results[selected] and results[selected].item)
        local bpm=it and it.meta.preview_bpm or 0
        player:set('D_PLAYRATE',settings.match_tempo~=false and bpm>0 and r.Master_GetTempo()/bpm or 1)
        return true,settings.match_tempo~=false and bpm<=0 and T('Preview BPM is unknown') or 'Preview tempo preference updated.'
      elseif a.op=='pitch' then player:set('D_PITCH',a.value);return true,'Preview pitch updated.'
      elseif a.op=='attach' or a.op=='input' then
        local chosen,path=r.GetUserFileNameForRead('',T(a.op=='input' and 'Choose audio for FX preview' or 'Attach an audio example'),'')
        if not chosen then return true,'Cancelled.' end
        local ext=path:lower():match('%.([^%.]+)$')
        if not ({wav=true,wave=true,aif=true,aiff=true,flac=true,ogg=true,mp3=true})[ext] then return false,'Choose WAV, AIFF, FLAC, OGG or MP3 audio.' end
        local src=r.PCM_Source_CreateFromFile(path)
        if not src then return false,'REAPER cannot read this audio file.' end
        r.PCM_Source_Destroy(src)
        if a.op=='input' then render_options.source=path
        else
          player:stop();local m=a.item.meta
          m.preview=path;m.preview_signature='';m.preview_full=false;m.preview_bpm=0
          m.preview_cue=0;m.preview_loop=false;m.preview_loop_start=0;m.preview_loop_end=0;save()
        end
        return true,'Audio selected.'
      end
    end,debug.traceback)
    if not ok then log_error('action '..tostring(a.op),result) end
    status=ok and result and (message or 'Media Explorer updated.') or ('Preview: '..tostring(ok and message or result))
    if a.op=='insert_audio_range' then H.drag_log('audio insert: '..tostring(status)) end
  end
  if running then r.defer(loop) end
end
loop=function()
  local success,err=xpcall(function() player:tick();player:follow();frame() end,debug.traceback)
  if not success then
    log_error('frame',err)
    r.MB('ReaFinder error:\n'..tostring(err)..'\n\nLog: '..log_path,'ReaFinder',0)
  end
end
-- Stop this panel's batch on normal script/REAPER exit. Pending jobs need explicit Resume.
-- At exit: still running means REAPER is quitting with ReaFinder open; reopen it next time.
function H.remember_open()
  r.SetExtState('ReaFinder','open_at_start',settings.open_with_reaper~=false and '1' or '0',true)
end
local function stop_render_queue_on_exit()
  -- The idle persistent worker quits together with ReaFinder.
  pcall(P.stop_worker,r)
  if read_only or (not queue.active and #queue.waiting==0) then return end
  queue.paused=true
  queue_save()
  if queue.active then
    local called,stopped,why=pcall(Platform.cancel,r,queue.active)
    if called and stopped then queue.active=nil
    else log_error('cancel queue on exit',tostring(called and why or stopped)) end
  end
  queue_save()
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
if section and command and command>0 then
  r.SetToggleCommandState(section,command,window_hidden and 0 or 1); r.RefreshToolbar2(section,command)
  r.atexit(function() H.remember_open();stop_render_queue_on_exit();r.DeleteExtState('ReaFinder','alive',false);player:stop();if wave_job then wave_job.state:cancel() end;save(); r.SetToggleCommandState(section,command,0); r.RefreshToolbar2(section,command) end)
else r.atexit(function() H.remember_open();stop_render_queue_on_exit();r.DeleteExtState('ReaFinder','alive',false);player:stop();if wave_job then wave_job.state:cancel() end;save() end) end
r.defer(loop)
