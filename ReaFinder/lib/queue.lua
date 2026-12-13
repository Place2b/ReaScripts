-- @author Place2b
-- ReaFinder module. Render queue of previews and stems: adding jobs, polling results, pause and cancel.
-- Loaded by ReaFinder.lua as dofile(...)(S). S is the shared context: state used by several
-- modules lives in S fields, values that never change are copied into locals below.
return function(S)
local H=S
local I,ctx,r,C,P,Platform,T,data,db,dir,forget_exists=S.I,S.ctx,S.r,S.C,S.P,S.Platform,S.T,S.data,S.db,S.dir,S.forget_exists
local log_error,player,read_only,save,settings,stems_open=S.log_error,S.player,S.read_only,S.save,S.settings,S.stems_open
local queue=P.read(data..'/preview-queue.json') or P.read(data..'/preview-queue.json.bak') or {waiting={}}
-- A damaged queue file must not stop the start: jobs without a folder are dropped and logged.
local function valid_job(job) return type(job)=='table' and type(job.folder)=='string' and job.folder~='' end
local waiting,dropped={},0
for _,job in ipairs(type(queue.waiting)=='table' and queue.waiting or {}) do
  if valid_job(job) then waiting[#waiting+1]=job else dropped=dropped+1 end
end
queue.waiting=waiting
if queue.active~=nil and not valid_job(queue.active) then queue.active=nil;dropped=dropped+1 end
-- finishing: jobs rendered in a tab whose peaks are still analysed (1.12.14). The next job
-- starts without waiting for them.
local finishing={}
for _,job in ipairs(type(queue.finishing)=='table' and queue.finishing or {}) do
  if valid_job(job) then finishing[#finishing+1]=job else dropped=dropped+1 end
end
queue.finishing=finishing
if dropped>0 then log_error('queue','Damaged jobs dropped from preview-queue.json: '..dropped) end
queue.next_start=0
-- A job without a result whose renderer is gone (a tab of the previous run, or a background
-- REAPER that no longer beats) goes back to the queue. A live background worker keeps it.
if queue.active and not P.exists(queue.active.folder..'/result.json')
  and (queue.active.in_tab or not P.worker_alive(P.worker_paths(queue.active))) then
  queue.active.in_tab=nil;table.insert(queue.waiting,1,queue.active);queue.active=nil
end
-- Their analysis ran in the previous session and stopped with it: render them again.
for n=#queue.finishing,1,-1 do
  local job=queue.finishing[n]
  if not P.exists(job.folder..'/result.json') then
    table.remove(queue.finishing,n);job.in_tab=nil;table.insert(queue.waiting,1,job)
  end
end
-- Finished job folders stay 7 days (tab.log of failed jobs), then they are removed.
pcall(P.prune_jobs,r,data,queue,7,20)
-- A saved batch never restarts itself when the panel/REAPER is reopened.
if queue.active or #queue.waiting>0 then queue.paused=true end
-- bpm: always the project tempo at the moment the job is queued. mode: 'existing', or 'note' after
-- the user agreed to a test note for a template without MIDI or audio (H.empty_template_mode).
local render_options={bpm=math.floor(r.Master_GetTempo()+.5),note=28,bars=2,tail=0,mode='existing',source=''}
function H.note_name(n)
  local names={'C','C#','D','D#','E','F','F#','G','G#','A','A#','B'}
  return names[n%12+1]..(math.floor(n/12)-1)
end
local function queue_save() return C.save(data..'/preview-queue.json',queue) end
-- Only a new explicit request may clear an idle pause; never resume an old batch.
-- One batch: jobs added while the queue is busy. S.batch counts them for the status bar and
-- collects problems (missing media, plugins, icons, failed jobs) for the report at its end.
S.batch={total=0,done=0,report={}}
local function queue_append_requested(job)
  local old_paused,old_next=queue.paused,queue.next_start
  local idle=not queue.active and #queue.waiting==0 and #queue.finishing==0
  if idle then S.batch={total=0,done=0,report={}} end
  S.batch.total=S.batch.total+1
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
    S.status='Cannot save queue: '..tostring(why)
  else S.status=(job.stems and 'Stems queued: ' or 'Queued: ')..job.name end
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
  if read_only then S.status='Restore metadata before preparing previews.';return end
  if queue.active and queue.active.key==it.key then S.status='This template is already rendering.';return end
  for _,job in ipairs(queue.finishing) do
    if job.key==it.key then S.status='This template is already rendering.';return end
  end
  for _,job in ipairs(queue.waiting) do
    if job.key==it.key then
      if not queue_resume_requested(job) then S.status='Already queued.' end
      return
    end
  end
  local mode,why=H.empty_template_mode(it)
  if not mode then S.status=why;return end
  local options={}
  for k,v in pairs(render_options) do options[k]=v end
  options.mode=mode;options.bpm=math.floor(r.Master_GetTempo()+.5)
  local success,job,err=pcall(P.enqueue,r,data,settings,it,options)
  if not success then S.status='Cannot prepare preview: '..tostring(job);return end
  if not job then S.status=err;return end
  local ok,why=queue_append_requested(job)
  if not ok then S.status='Cannot save queue: '..tostring(why);return end
  S.status='Queued: '..it.name
end
local function queue_add_stems(it)
  player:stop()
  if read_only then S.status='Restore metadata before preparing stems.';return end
  if not P.stems_eligible(it) then S.status='Stems are available for Track Templates.';return end
  if queue.active and queue.active.key==it.key then S.status='This template is already rendering.';return end
  for _,job in ipairs(queue.finishing) do
    if job.key==it.key then S.status='This template is already rendering.';return end
  end
  for _,job in ipairs(queue.waiting) do
    if job.key==it.key then
      if not queue_resume_requested(job) then S.status='Already queued.' end
      return
    end
  end
  local output=P.stems_folder(r,settings,it)
  -- No question: old stems go to old/ or are deleted after a successful render (Settings).
  local mode,why=H.empty_template_mode(it)
  if not mode then S.status=why;return end
  -- Render stems at the tempo of the existing template preview, so they line up with it.
  local options={}
  for k,v in pairs(render_options) do options[k]=v end
  options.mode=mode;options.bpm=math.floor(r.Master_GetTempo()+.5)
  if (it.meta.preview_bpm or 0)>0 then options.bpm=it.meta.preview_bpm end
  if (it.meta.preview_duration or 0)>0 then options.length=it.meta.preview_duration end
  local success,job,err=pcall(P.enqueue_stems,r,data,settings,it,options)
  if not success then S.status='Cannot prepare stems: '..tostring(job);return end
  if not job then S.status=err;return end
  local ok,why=queue_append_requested(job)
  if not ok then S.status='Cannot save queue: '..tostring(why);return end
  S.status='Stems queued: '..it.name
end
-- Result of a finished job (active or finishing): metadata, status, batch report.
local function apply_result(job,result)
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
    S.template_sizes={}
    stems_open[job.key]=true;S.rows_dirty=true
    save();S.status='Stems ready: '..job.name..((result.silent_count or 0)>0 and ('; silent tracks skipped: '..result.silent_count) or '');S.dirty=true
  elseif result.ok and m then
    m.preview=result.output;m.preview_signature=result.signature
    H.forget_wave(result.output)
    m.preview_bpm=result.bpm;m.preview_note=result.note
    m.preview_full=result.full==true;m.preview_duration=result.duration or 0
    m.template_duration=math.max(0,(result.finish or 0)-(result.start or 0)-(job.tail or 0))
    m.preview_cue=0;m.preview_loop=false;m.preview_loop_start=0;m.preview_loop_end=0
    save();S.status='Preview ready: '..job.name
  else
    local why=tostring(result.error or 'Template no longer indexed'):match('^[^\n]*'):gsub('^.-:%d+: ','')
    -- A batch goes on after a failed template; it is listed in the report. Cancel stops it.
    if why:find('Cancelled',1,true) then queue.paused=true end
    S.status=(job.stems and 'Stems failed: ' or 'Preview failed: ')..why
  end
  S.batch.done=S.batch.done+1
  if not result.ok then
    local why=tostring(result.error or 'Template no longer indexed'):match('^[^\n]*'):gsub('^.-:%d+: ','')
    S.batch.report[#S.batch.report+1]={name=job.name,error=why}
  elseif type(result.issues)=='table' and #result.issues>0 then
    S.batch.report[#S.batch.report+1]={name=job.name,issues=result.issues}
  end
  -- A successful job needs its folder no more; a failed one stays for its tab.log.
  if result.ok then pcall(P.remove_job,r,job) end
end
-- End of the batch (nothing waiting, rendering or analysing): problems in one window, also in ReaFinder.log.
local function batch_finished()
  if queue.active or #queue.waiting>0 or #queue.finishing>0 or #S.batch.report==0 then return end
  H.report_open=true
  local lines={}
  for _,entry in ipairs(S.batch.report) do
    lines[#lines+1]=entry.name..': '..(entry.error or table.concat(entry.issues,'; '))
  end
  log_error('batch report',table.concat(lines,'\n'))
end
local function queue_tick()
  if read_only then return end
  -- Stage of the running job (worker writes <job>/progress.json), read 4 times a second. With no
  -- render running, the stage of the first job whose peaks are analysed.
  local shown=queue.active or queue.finishing[1]
  if shown and r.time_precise()>(S.progress_read_at or 0) then
    S.progress_read_at=r.time_precise()+.25
    S.job_progress=P.read(shown.folder..'/progress.json')
  elseif not shown then S.job_progress=nil end
  for n=#queue.finishing,1,-1 do
    local job=queue.finishing[n]
    local result=P.read(job.folder..'/result.json')
    if result then
      table.remove(queue.finishing,n);queue_save()
      apply_result(job,result)
      batch_finished()
    end
  end
  if queue.active then
    local job=queue.active
    local result=P.read(job.folder..'/result.json')
    if result then
      if result.ok and job.started then H.last_render_seconds=math.max(1,os.time()-job.started) end
      queue.active=nil;queue_save()
      apply_result(job,result)
      -- Give the finished worker time to close before starting another instance.
      queue.next_start=r.time_precise()+(job.in_tab and .2 or 2)
      batch_finished()
    elseif job.in_tab and P.exists(job.folder..'/rendered.json') then
      -- Rendered and its tab closed: the peaks go on in the background, the next job starts.
      if job.started then H.last_render_seconds=math.max(1,os.time()-job.started) end
      queue.finishing[#queue.finishing+1]=job;queue.active=nil;queue_save()
      queue.next_start=r.time_precise()+.2
    elseif os.time()-(job.started or os.time())>1800 then
      queue.paused=true
    end
  elseif not queue.paused and #queue.waiting>0 and r.time_precise()>(queue.next_start or 0) then
    local job=table.remove(queue.waiting,1);job.started=os.time();queue.active=job
    -- A signal left by an earlier run of this job would hand it over before its render.
    os.remove(job.folder..'/rendered.json')
    -- The render mode is stored before the queue is saved: after a crash the restore above
    -- must know whether the job ran in a tab of this REAPER.
    local in_tab=settings.render_in_tab~=false
    job.in_tab=in_tab or nil
    local saved,why=queue_save()
    if not saved then
      queue.active=nil;table.insert(queue.waiting,1,job);queue.paused=true
      S.status='Cannot save queue: '..tostring(why);return
    end
    local ok,err
    if in_tab then
      -- Default: render in a new tab of this REAPER, no second instance to start.
      H.worker=H.worker or dofile(dir..'lib/worker.lua')
      ok,err=pcall(H.worker.run,job.folder..'/job.json',function() end,{in_tab=true})
    else ok,err=pcall(P.launch,r,job) end
    if not ok then queue.active=nil;queue.paused=true;queue_save();S.status='Preview launch failed: '..tostring(err) end
  end
end
-- Queue state and buttons: in the Settings panel and in the right-click menu of the render bar.
function H.queue_controls()
    if queue.active or #queue.waiting>0 or #queue.finishing>0 then
      -- The default render runs in a tab of this REAPER: the background REAPER hint is only for the other mode.
      local in_tab=queue.active and queue.active.in_tab
      local paused=queue.paused and (queue.active and not in_tab and T(' | paused: check background REAPER') or T(' | paused')) or ''
      I.TextWrapped(ctx,T('Previews: %d waiting | %s%s'):format(#queue.waiting,queue.active and (T('Preparing ')..queue.active.name) or T('Ready'),paused))
      if I.Button(ctx,T(queue.paused and 'Resume queue' or 'Pause queue')) then queue.paused=not queue.paused;queue_save() end
      I.SameLine(ctx)
      if I.Button(ctx,T('Cancel queue')) then
        queue.waiting={};queue.paused=true
        -- Jobs analysing their peaks stop on their cancel file and report back as cancelled.
        for _,job in ipairs(queue.finishing) do pcall(Platform.cancel,r,job) end
        local stopped=false
        if queue.active then
          local why
          stopped,why=Platform.cancel(r,queue.active)
          if not stopped and why then S.status='Cancellation requested: '..why end
          if stopped then queue.active=nil end
        end
        queue_save();if stopped then S.status='Render stopped.' elseif not queue.active then S.status='Queue cancelled.' end
      end
      if queue.active and os.time()-(queue.active.started or os.time())>1800 then
        if in_tab then
          I.TextWrapped(ctx,T('A plugin may be waiting for input in the render tab. Close its dialog or close that tab first.'))
        else
          I.TextWrapped(ctx,T('A plugin may be waiting for input in the background REAPER. Close its dialog or stop that instance first.'))
        end
        if I.Button(ctx,T(in_tab and 'Forget job after closing the render tab' or 'Forget job after stopping its worker')) then
          queue.active=nil;queue.paused=true;queue_save()
          S.status='Job detached. Queue remains paused; resume after closing the stalled worker.'
        end
      end
    end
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
S.queue,S.render_options,S.queue_add,S.queue_add_stems=queue,render_options,queue_add,queue_add_stems
S.queue_tick,S.stop_render_queue_on_exit=queue_tick,stop_render_queue_on_exit
end
