-- Dedicated SWS preview. Never inserts tracks into the user's project.
local M={}
function M.new(r)
  -- repitch: tempo matching changes pitch with speed (B_PPITCH=0) instead of time-stretching.
  local self={pitch=0,rate=1,volume=1,position=0,repitch=false}
  function self:release()
    if self.handle then r.CF_Preview_Stop(self.handle) end
    self.handle=nil
  end
  function self:stop()
    self:release()
    self.item=nil;self.armed=nil;self.paused=false;self.sync=nil;self.position=0
    self.offset=0;self.finish=nil;self.length=nil
  end
  function self:tick()
    if not self.handle then return end
    local ok,pos=r.CF_Preview_GetValue(self.handle,'D_POSITION')
    if not ok then self.handle=nil;return end
    self.position=pos+(self.offset or 0)
  end
  function self:set(name,value)
    if name=='D_PITCH' then self.pitch=value elseif name=='D_PLAYRATE' then self.rate=value
    elseif name=='D_VOLUME' then self.volume=value
    elseif name=='B_PPITCH' then self.repitch=value==0 end
    if self.handle then r.CF_Preview_SetValue(self.handle,name,value) end
  end
  function self:play(it,at,toggle)
    if not r.CF_CreatePreview then return false,'Install SWS for waveform playback; Media Explorer remains available.' end
    self:tick()
    if toggle and self.item==it and self.handle then self:stop();return true,'Stopped.' end
    self:release();self.paused=false
    local src=r.PCM_Source_CreateFromFile(it.meta.preview or '')
    if not src then return false,'Audio is unavailable. Prepare or attach a preview.' end
    local length=r.GetMediaSourceLength(src)
    if length<=0 then r.PCM_Source_Destroy(src);return false,'Empty audio.' end
    local m=it.meta
    local first,last=0,length
    local looping=m.preview_loop==true
    local section_loop=looping and (m.preview_loop_end or 0)>(m.preview_loop_start or 0)+.05
    if section_loop then
      first=math.min(length,m.preview_loop_start or 0)
      last=math.min(length,m.preview_loop_end or length)
      section_loop=last>first+.05
    end
    if section_loop then
      if not r.CF_PCM_Source_SetSectionInfo then r.PCM_Source_Destroy(src);return false,'Update SWS to loop a selected range.' end
      local section=r.PCM_Source_CreateFromType('SECTION')
      if not section then r.PCM_Source_Destroy(src);return false,'Cannot create audio section.' end
      local ok=r.CF_PCM_Source_SetSectionInfo(section,src,first,last-first,false,0)
      r.PCM_Source_Destroy(src)
      if not ok then r.PCM_Source_Destroy(section);return false,'Cannot prepare loop range.' end
      src=section
    else first=0;last=length end
    -- SWS duplicates the supplied source; we retain no native source pointers.
    local handle=r.CF_CreatePreview(src);r.PCM_Source_Destroy(src)
    if not handle then return false,'Cannot create preview player.' end
    local pos=math.max(first,math.min(last-.001,at or m.preview_cue or first))
    r.CF_Preview_SetValue(handle,'D_POSITION',pos-first)
    r.CF_Preview_SetValue(handle,'D_PITCH',self.pitch)
    r.CF_Preview_SetValue(handle,'B_PPITCH',self.repitch and 0 or 1)
    r.CF_Preview_SetValue(handle,'D_PLAYRATE',self.rate)
    r.CF_Preview_SetValue(handle,'B_LOOP',looping and 1 or 0)
    r.CF_Preview_SetValue(handle,'D_VOLUME',self.volume)
    if not r.CF_Preview_Play(handle) then r.CF_Preview_Stop(handle);return false,'Cannot start audio output.' end
    self.handle=handle;self.item=it;self.offset=first;self.position=pos;self.length=length;self.finish=last
    return true,'Preview: '..it.name
  end
  function self:pause()
    if not self.item then return false,'No preview selected.' end
    if self.paused then
      self.paused=false
      if self.sync then self:follow();return true,'Preview resumed.' end
      return self:play(self.item,self.position,false)
    end
    self:tick();self:release();self.paused=true
    return true,'Preview paused.'
  end
  function self:arm(it,at,sync,match_tempo,toggle)
    if toggle and self.item==it and (self.handle or self.armed) then self:stop();return true,'Stopped.' end
    self:stop()
    self.item=it;self.match_tempo=match_tempo~=false
    local bpm=it.meta.preview_bpm or 0
    self.rate=self.match_tempo and bpm>0 and r.Master_GetTempo()/bpm or 1
    self.position=at or it.meta.preview_cue or 0
    local m=it.meta
    if m.preview_loop and (m.preview_loop_end or 0)>(m.preview_loop_start or 0)+.05 then
      self.position=math.max(m.preview_loop_start,math.min(m.preview_loop_end-.001,self.position))
    end
    if not sync then return self:play(it,self.position,false) end
    self.sync=true;self.armed=true
    self.project=r.EnumProjects(-1,'')
    self.anchor_preview=self.position
    self.anchor_project=nil;self.last_playstate=nil
    self:follow()
    return true,self.handle and 'Preview follows Arrange.' or 'Preview armed: waiting for Arrange playback.'
  end
  function self:follow()
    if not self.sync or not self.armed or not self.item then return end
    if r.EnumProjects(-1,'')~=self.project then self:stop();return end
    local state=r.GetPlayState()
    local playing=(state&1)~=0 and (state&2)==0
    local previous=self.last_playstate
    self.last_playstate=state
    if not playing or self.paused then
      self:tick();self:release()
      if state==0 then self.anchor_project=nil;self.position=self.anchor_preview end
      self.last_pos=nil;self.last_time=nil
      return
    end
    local pos=r.GetPlayPosition2 and r.GetPlayPosition2() or r.GetPlayPosition()
    if not self.anchor_project then
      self.anchor_project=pos
      self.anchor_qn=r.TimeMap2_timeToQN and r.TimeMap2_timeToQN(0,pos)
    end
    local bpm=self.item.meta.preview_bpm or 0
    local target
    if self.match_tempo and bpm>0 and self.anchor_qn and r.TimeMap2_timeToQN then
      target=self.anchor_preview+(r.TimeMap2_timeToQN(0,pos)-self.anchor_qn)*60/bpm
    else target=self.anchor_preview+(pos-self.anchor_project)*self.rate end
    local m=self.item.meta
    local section=m.preview_loop and (m.preview_loop_end or 0)>(m.preview_loop_start or 0)+.05
    local first=section and m.preview_loop_start or 0
    local last=section and m.preview_loop_end or self.length or m.preview_duration or 0
    if last<=first then
      local src=r.PCM_Source_CreateFromFile(self.item.meta.preview or '')
      if not src then self:stop();return end
      last=r.GetMediaSourceLength(src);r.PCM_Source_Destroy(src)
    end
    if self.item.meta.preview_loop and last>first then target=first+(target-first)%(last-first)
    elseif target>=last then self:release();self.position=last;return
    else target=math.max(first,target) end
    local project_rate=r.Master_GetPlayRate and r.Master_GetPlayRate(0) or 1
    if self.match_tempo and bpm>0 then
      local rate=r.Master_GetTempo()/bpm*project_rate
      -- Setting the rate every frame makes SWS restart its resampler: change it only on real changes.
      if math.abs(rate-(self.rate or 1))>1e-6 then self:set('D_PLAYRATE',rate) end
    end
    -- Play positions arrive in audio-block steps (2048 samples = 46 ms). Seeking on that
    -- jitter caused audible stutter; resync only on transport changes, jumps or real drift.
    local now=r.time_precise()
    local jumped=false
    if self.last_pos and self.last_time then
      local expected=self.last_pos+(now-self.last_time)*project_rate
      jumped=math.abs(pos-expected)>.5
    end
    self.last_pos,self.last_time=pos,now
    self:tick()
    if not self.handle then
      local ok=self:play(self.item,target,false)
      if not ok then self:stop();return end
      self.last_seek=now
    elseif previous~=state or jumped or
      (math.abs(self.position-target)>.25 and now-(self.last_seek or 0)>1) then
      r.CF_Preview_SetValue(self.handle,'D_POSITION',target-(self.offset or 0))
      self.position=target;self.last_seek=now
    end
  end
  function self:update_loop()
    if not self.item then return end
    local item,pos,paused=self.item,self.position,self.paused
    self:release()
    if not paused and (not self.sync or (r.GetPlayState()&1)~=0) then self:play(item,pos,false) end
    self.paused=paused
  end
  return self
end
return M
