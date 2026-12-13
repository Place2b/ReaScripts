-- @author Place2b
-- ReaFinder module. Action dispatcher: preview commands queued during a frame, template insertion.
-- Loaded by ReaFinder.lua as dofile(...)(S). S is the shared context: state used by several
-- modules lives in S fields, values that never change are copied into locals below.
return function(S)
local H=S
local I,ctx,r,C,P,Platform,T,Tuner,db,log_error,player=S.I,S.ctx,S.r,S.C,S.P,S.Platform,S.T,S.Tuner,S.db,S.log_error,S.player
local queue_add,queue_add_stems,read_only,render_options=S.queue_add,S.queue_add_stems,S.read_only,S.render_options
local rescan,save,settings,stem_items,tuner_cache=S.rescan,S.save,S.settings,S.stem_items,S.tuner_cache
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
local function request_run(it)
  S.pending=it;S.pending_collapse=(I.GetKeyMods(ctx)&I.Mod_Shift)~=0
end
-- Ask before writing into the user's Documents or Downloads (Windows and macOS).
local function in_user_folder(path)
  local home=Platform.normalize(os.getenv('HOME') or os.getenv('USERPROFILE') or '')
  if home=='' then return false end
  path=Platform.normalize(path):lower();home=home:lower():gsub('/+$','')
  return path:find(home..'/documents/',1,true)==1 or path:find(home..'/downloads/',1,true)==1
end
-- Template, FX chain or action requested by double click, Enter, the menu or a drop.
local function run_pending()
  if S.pending or S.pending_batch then
    local batch=S.pending_batch or {S.pending};S.pending=nil;S.pending_batch=nil
    local drop=S.pending_drop;S.pending_drop=nil
    -- The preview keeps playing through the insert (restarted if REAPER stops it, drag.lua).
    if H.remember_preview then H.remember_preview() end
    local had_drop=drop~=nil
    local completed=true
    for _,it in ipairs(batch) do
      local success,result,message=xpcall(function()
        return C.execute(r,it,{collapse=S.pending_collapse,drop_track=drop and drop.track,drop_position=drop and drop.position})
      end,debug.traceback)
      drop=nil
      if success and result then
        it.meta.usage=it.meta.usage+1;it.meta.last_used=os.time()
        S.status=message or ('Done: '..it.name);S.dirty=true
      else
        if not success then log_error('execute '..tostring(it.path),result) end
        completed=false;S.status='Not completed: '..tostring(success and message or result)
        if had_drop then H.drag_log('insert failed: '..tostring(S.status)) end
        break
      end
    end
    if H.rebase_resume then H.rebase_resume() end
    save()
    if completed and settings.close_after then H.close_window() end
  end
end
-- Preview commands queued by push_action during the frame, in order.
local function run_actions()
  local actions=preview_actions;preview_actions={}
  for _,a in ipairs(actions) do
    if a.op=='insert_audio_range' and H.remember_preview then H.remember_preview() end
    local ok,result,message=xpcall(function()
      if a.op=='browser' then
        local hwnd=r.OpenMediaExplorer('',false)
        if hwnd then r.DockWindowActivate(hwnd);return true,'Media Explorer opened.' end
        return false,'Could not open Media Explorer.'
      elseif a.op=='play' or a.op=='seek' then
        if not P.exists(a.item.meta.preview) then
          S.settings_open=false;S.reveal_preview=true
          return false,T('Right-click the file → Create Preview.')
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
        S.selected_keys={[new_key]=true};S.selection_anchor=new_key
        save();rescan();S.dirty=true
        return true,'Renamed: '..new_name..extension
      elseif a.op=='stems' then
        queue_add_stems(a.item)
        return true,S.status
      elseif a.op=='preview' then
        -- Outside the ImGui frame: an empty template may ask a question.
        -- Track Templates: one render makes the preview and the stems together.
        if P.stems_eligible(a.item) then queue_add_stems(a.item) else queue_add(a.item) end
        return true,S.status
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
        stem_items[old]=nil;S.wave_cache[old]=nil
        save();S.dirty=true
        return true,why
      elseif a.op=='normalize_stem' then
        if read_only then return false,'Restore metadata before changing stems.' end
        local path=a.stem.path
        if r.MB(T('Normalize this stem to -0.1 dBFS peak? The file is overwritten.\n')..path,T('Normalize'),4)~=6 then return true,'Cancelled.' end
        local resume=player.item and player.item.meta.preview==path
        if resume then player:stop() end
        local ok,gain=S.Wave.normalize(path,-.1)
        if not ok then return false,gain end
        -- Peaks of the old file: REAPER's .reapeaks and ReaFinder's waveform cache.
        os.remove(path..'.reapeaks');os.remove(path..'.wave.json')
        H.forget_wave(path)
        return true,('Normalized: %+.1f dB'):format(gain)
      elseif a.op=='delete_stem' then
        if read_only then return false,'Restore metadata before removing stems.' end
        local path=a.stem.path
        local prompt=T('Move this stem and its cache to the adjacent .ReaFinder-Removed recovery folder?\n')
        if r.MB(prompt..path,T('Delete'),4)~=6 then return true,'Cancelled.' end
        if player.item and player.item.meta.preview==path then player:stop() end
        local removed,why=P.remove_stem(r,a.parent,a.stem)
        if not removed then return false,why end
        stem_items[path]=nil;S.wave_cache[path]=nil
        save();S.dirty=true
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
        local it=player.item or (S.results[S.selected] and S.results[S.selected].item)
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
    S.status=ok and result and (message or 'Media Explorer updated.') or ('Preview: '..tostring(ok and message or result))
    if a.op=='insert_audio_range' then
      H.drag_log('audio insert: '..tostring(S.status))
      if H.rebase_resume then H.rebase_resume() end
    end
  end
end
S.push_action,S.request_run,S.run_pending,S.run_actions=push_action,request_run,run_pending,run_actions
end
