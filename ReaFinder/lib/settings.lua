-- @author Place2b
-- ReaFinder module. Settings panel on the left.
-- Loaded by ReaFinder.lua as dofile(...)(S). S is the shared context: state used by several
-- modules lives in S fields, values that never change are copied into locals below.
return function(S)
local H=S
local I,ctx,r,C,P,T,data,key_names,operations,push_action=S.I,S.ctx,S.r,S.C,S.P,S.T,S.data,S.key_names,S.operations,S.push_action
local read_only,render_options,rescan,save,selection_items=S.read_only,S.render_options,S.rescan,S.save,S.selection_items
local settings,tip=S.settings,S.tip
local preview_options_ui
local function settings_ui()
  -- Rescan is a toolbar button next to the gear since 1.12.11 (lib/window.lua).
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
      settings.background_color=S.rgba('col_tracklistbg',0x333333ff);S.next_theme_update=0;save()
    end
    local changed,brightness=I.SliderDouble(ctx,T('Text and icon brightness'),settings.text_brightness,0,2,'%.2f')
    if changed then settings.text_brightness=brightness;S.next_theme_update=0;save() end
    if I.IsItemHovered(ctx) and I.IsMouseDoubleClicked(ctx,0) then
      settings.text_brightness=1;S.next_theme_update=0;save()
    end
    local new_color
    changed,new_color=I.ColorEdit4(ctx,T('Accent colour'),settings.accent_color or S.rgba('col_toolbar_text_on',0xd8fdfdff))
    if changed then settings.accent_color=new_color;S.next_theme_update=0;save() end
    changed,new_color=I.ColorEdit4(ctx,T('Selection colour'),settings.selected_color or S.rgba('genlist_selbg',0x369cffff))
    if changed then settings.selected_color=new_color;S.next_theme_update=0;save() end
    I.TreePop(ctx)
  end
  if I.TreeNode(ctx,T('Docking')) then
    local dock_changed,dock_enabled=I.Checkbox(ctx,T('Join Media Explorer dock on startup'),settings.dock_media~=false)
    if dock_changed then
      settings.dock_media=dock_enabled;S.dock_request=dock_enabled and 'join' or 'float';save()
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
            if conflict then S.status='Key already assigned to '..conflict..'. Choose another key first.'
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
  -- Preview options (test note, FX input) are hidden since 1.12.7; defaults stay in render_options.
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
  if I.Button(ctx,T('Done')) then S.settings_open=false; S.focus=true end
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
-- Left panel: only while Settings is open (the gear sits in the search row).
local function sidebar_ui()
  if S.reveal_preview then I.SetScrollY(ctx,0);S.reveal_preview=false end
  I.PushItemWidth(ctx,125);settings_ui();I.PopItemWidth(ctx)
  H.queue_controls()
end
S.sidebar_ui=sidebar_ui
end
