-- Peak envelope and spectral colours. No project items or audio accessors.
-- Colour = the main frequency of each slice on REAPER's spectral peaks scale (Peaks Display
-- Settings): 14 Hz blue, 116 Hz violet, 312 Hz red, 685 Hz yellow, 1398 Hz green, 2758 Hz
-- cyan, 5355 Hz blue. The hue moves smoothly between these points on a log frequency axis.
local W={}
W.VERSION=4
local hue_stops={{14,240},{116,290},{312,360},{685,415},{1398,470},{2758,540},{5355,600},{16000,640}}
local function hsv(h,s,v)
  h=(h%360)/60
  local i=math.floor(h);local f=h-i
  local p,q,t=v*(1-s),v*(1-s*f),v*(1-s*(1-f))
  local rr,gg,bb
  if i==0 then rr,gg,bb=v,t,p elseif i==1 then rr,gg,bb=q,v,p elseif i==2 then rr,gg,bb=p,v,t
  elseif i==3 then rr,gg,bb=p,q,v elseif i==4 then rr,gg,bb=t,p,v else rr,gg,bb=v,p,q end
  return (math.floor(rr*255+.5)<<24)|(math.floor(gg*255+.5)<<16)|(math.floor(bb*255+.5)<<8)|0xff
end
function W.frequency_hue(hz)
  if not hz or hz<=hue_stops[1][1] then return hue_stops[1][2] end
  for n=2,#hue_stops do
    local a,b=hue_stops[n-1],hue_stops[n]
    if hz<b[1] then
      local t=(math.log(hz)-math.log(a[1]))/(math.log(b[1])-math.log(a[1]))
      return a[2]+(b[2]-a[2])*t
    end
  end
  return hue_stops[#hue_stops][2]
end
function W.frequency_color(hz)
  return hsv(W.frequency_hue(hz),.78,1)
end
-- Band split for WAV files read directly (no REAPER spectral peaks). Each band is the
-- difference of two one-pole low-passes; a slice gets the mean of the band centres on a log
-- axis, weighted by squared band energy. One-pole bands overlap and pull that mean towards
-- the middle, so it is mapped back with a table measured on sine tones at 22 kHz
-- (estimate -> tone): a 60 Hz tone gives about 60 Hz, 8 kHz about 8 kHz.
local cutoffs={40,192,470,999,2013,3960,7900}
local centres={25,88,300,687,1418,2800,5600,11000}
local calibration={{26,20},{35,40},{71,80},{100,160},{197,320},{490,640},{1088,1280},
  {2118,2560},{3629,5120},{4332,7000},{4756,9000},{4860,10000}}
local function calibrate(est)
  if est<=calibration[1][1] then return est*calibration[1][2]/calibration[1][1] end
  for n=2,#calibration do
    local a,b=calibration[n-1],calibration[n]
    if est<b[1] then
      local t=(math.log(est)-math.log(a[1]))/(math.log(b[1])-math.log(a[1]))
      return math.exp(math.log(a[2])+(math.log(b[2])-math.log(a[2]))*t)
    end
  end
  return calibration[#calibration][2]
end
function W.accumulator(rate,duration,bins)
  local out={version=W.VERSION,duration=duration,peaks={},colors={},freqs={},spectral=true}
  local filters,alphas,energy={},{},{}
  for n,f in ipairs(cutoffs) do filters[n]=0;alphas[n]=1-math.exp(-2*math.pi*math.min(f,rate*.45)/rate) end
  for n=1,bins do out.peaks[n]=0;energy[n]={0,0,0,0,0,0,0,0} end
  local a={output=out}
  function a:add(value,time,peak)
    local bin=math.max(1,math.min(bins,math.floor(time/duration*bins)+1))
    out.peaks[bin]=math.max(out.peaks[bin],peak or math.abs(value))
    local previous=0
    local e=energy[bin]
    for n=1,7 do
      local y=filters[n]+alphas[n]*(value-filters[n])
      filters[n]=y
      local band=y-previous
      e[n]=e[n]+band*band
      previous=y
    end
    local hi=value-previous;e[8]=e[8]+hi*hi
  end
  function a:finish()
    for bin,e in ipairs(energy) do
      local total,sum=0,0
      for n=1,8 do local w=e[n]*e[n];total=total+w;sum=sum+w*math.log(centres[n]) end
      local hz=total>0 and calibrate(math.exp(sum/total)) or 0
      out.freqs[bin]=math.floor(hz+.5)
      out.colors[bin]=W.frequency_color(hz)
    end
    return out
  end
  return a
end
-- Amplitude peaks: shades of grey, quiet parts dark, loud parts light (1.12.7).
function W.amplitude_color(value)
  local v=math.max(0,math.min(1,value or 0))
  local g=math.floor(80+170*math.sqrt(v)+.5)
  return (g<<24)|(g<<16)|(g<<8)|0xff
end
-- Peak normalization of a WAV file in place (PCM 16/24/32 bit or 32-bit float, any channel
-- count). Two passes over the data chunk; everything outside it is copied unchanged, so the
-- header stays valid. Writes <path>.rfnorm first and replaces the file only after success.
-- Returns true,gain_db or nil,reason.
function W.normalize(path,peak_db)
  local file=io.open(path,'rb');if not file then return nil,'Cannot open the stem file.' end
  local head=file:read(12)
  if not head or head:sub(1,4)~='RIFF' or head:sub(9,12)~='WAVE' then file:close();return nil,'Only WAV stems can be normalized.' end
  local tag_format,bits,align,data_at,data_size
  while true do
    local header=file:read(8);if not header or #header<8 then break end
    local tag=header:sub(1,4);local size=string.unpack('<I4',header,5)
    if tag=='fmt ' then
      local fmt=file:read(size)
      tag_format,align,bits=string.unpack('<I2',fmt,1),string.unpack('<I2',fmt,13),string.unpack('<I2',fmt,15)
      -- WAVE_FORMAT_EXTENSIBLE: the real format is the first two bytes of the subformat GUID.
      if tag_format==0xFFFE and #fmt>=26 then tag_format=string.unpack('<I2',fmt,25) end
      if size%2==1 then file:read(1) end
    elseif tag=='data' then data_at=file:seek();data_size=size;break
    else file:seek('cur',size+size%2) end
  end
  local code=tag_format==1 and ({[16]='i2',[24]='i3',[32]='i4'})[bits] or tag_format==3 and bits==32 and 'f' or nil
  if not code or not data_at then file:close();return nil,'Unsupported WAV format.' end
  local bytes=bits//8
  local full=tag_format==3 and 1 or 2^(bits-1)
  local block_values=1024
  local block=block_values*bytes
  local unpack_fmt='<'..code:rep(block_values)
  data_size=data_size-data_size%align
  -- Pass 1: peak.
  local peak=0
  file:seek('set',data_at)
  local left=data_size
  while left>0 do
    local chunk=file:read(math.min(block,left));if not chunk or #chunk==0 then break end
    left=left-#chunk
    local values={string.unpack(#chunk==block and unpack_fmt or '<'..code:rep(#chunk//bytes),chunk)}
    for n=1,#values-1 do local v=values[n];if v<0 then v=-v end;if v>peak then peak=v end end
  end
  peak=peak/full
  if peak<=0 then file:close();return nil,'The stem is silent.' end
  local gain=10^((peak_db or 0)/20)/peak
  if math.abs(20*math.log(gain,10))<.05 then file:close();return true,0 end
  -- Pass 2: copy the header, scale the data, copy the rest.
  local temp=path..'.rfnorm'
  local out=io.open(temp,'wb');if not out then file:close();return nil,'Cannot write next to the stem.' end
  file:seek('set',0)
  out:write(file:read(data_at))
  local limit=full-1
  left=data_size
  while left>0 do
    local chunk=file:read(math.min(block,left));if not chunk or #chunk==0 then break end
    left=left-#chunk
    local count=#chunk//bytes
    local fmt=#chunk==block and unpack_fmt or '<'..code:rep(count)
    local values={string.unpack(fmt,chunk)}
    values[#values]=nil
    if code=='f' then
      for n=1,count do values[n]=values[n]*gain end
    else
      for n=1,count do
        local v=math.floor(values[n]*gain+.5)
        if v>limit then v=limit elseif v< -full then v=-full end
        values[n]=math.tointeger(v) or 0
      end
    end
    out:write(string.pack(fmt,table.unpack(values,1,count)))
  end
  out:write(file:read('a') or '')
  file:close();out:close()
  local backup=path..'.rfnorm_old'
  os.remove(backup)
  if not os.rename(path,backup) then os.remove(temp);return nil,'The stem file is in use.' end
  if not os.rename(temp,path) then os.rename(backup,path);os.remove(temp);return nil,'Cannot replace the stem file.' end
  os.remove(backup)
  return true,20*math.log(gain,10)
end
-- Read PCM WAV stems directly: newly rendered files often have no REAPER peak cache.
local function pcm_wave(path)
  if not path:lower():match('%.wav$') then return nil end
  local file=io.open(path,'rb');if not file then return nil end
  local head=file:read(12)
  if not head or head:sub(1,4)~='RIFF' or head:sub(9,12)~='WAVE' then file:close();return nil end
  local format,channels,rate,bits,data_size
  while true do
    local header=file:read(8);if not header or #header<8 then break end
    local tag=header:sub(1,4);local size=string.unpack('<I4',header,5)
    if tag=='fmt ' then
      local fmt=file:read(size)
      if fmt and #fmt>=16 then format,channels,rate=string.unpack('<I2I2I4',fmt,1);bits=string.unpack('<I2',fmt,15) end
    elseif tag=='data' then data_size=size;break
    else file:seek('cur',size) end
    if size%2==1 then file:seek('cur',1) end
  end
  local sample_bytes=bits and bits//8 or 0
  local stride=sample_bytes*(channels or 0)
  if not data_size or stride<=0 or rate<=0 or channels<1 or
    not ((format==1 and (bits==8 or bits==16 or bits==24 or bits==32)) or (format==3 and bits==32)) then
    file:close();return nil
  end
  local frames=data_size//stride
  if frames==0 then file:close();return nil end
  local duration=frames/rate
  local state={}
  -- Spectral colour from a mono mix decimated to about 22 kHz (mean of `step` frames): enough
  -- for the bands up to 8 kHz (hats and cymbals), and the analysis stays cheaper.
  local step=math.max(1,math.floor(rate/22050))
  state.co=coroutine.create(function()
    local acc=W.accumulator(rate/step,duration,1600)
    local mix,mixed=0,0
    local offset=0
    while offset<frames do
      local want=math.min(16384,frames-offset)
      local raw=file:read(want*stride)
      if not raw or #raw<want*stride then break end
      local pos=1
      for n=1,want do
        local loud,sum=0,0
        for channel=1,channels do
          local sample
          if format==3 then sample=string.unpack('<f',raw,pos)
          elseif bits==32 then sample=string.unpack('<i4',raw,pos)/2147483648
          elseif bits==16 then sample=string.unpack('<i2',raw,pos)/32768
          elseif bits==24 then
            local a,b,c=raw:byte(pos,pos+2);local num=a+b*256+c*65536
            sample=(num>=8388608 and num-16777216 or num)/8388608
          else sample=(raw:byte(pos)-128)/128 end
          pos=pos+sample_bytes
          sum=sum+sample
          if math.abs(sample)>loud then loud=math.abs(sample) end
        end
        local frame=offset+n-1
        local bin=math.max(1,math.min(1600,math.floor(frame/frames*1600)+1))
        acc.output.peaks[bin]=math.max(acc.output.peaks[bin],loud)
        -- Full-resolution peaks; spectral colour works on the decimated mix.
        mix=mix+sum/channels;mixed=mixed+1
        if mixed==step then acc:add(mix/step,frame/rate,loud);mix,mixed=0,0 end
      end
      offset=offset+want
      coroutine.yield()
    end
    file:close()
    state.output=acc:finish()
  end)
  function state:cancel() file:close() end
  return state
end
function W.analyzer(r,path)
  -- GetPeaks returns nil from a yielded Lua coroutine in REAPER. Call it here,
  -- on the root script stack, where its native peak cache is fast and reliable.
  if r and r.PCM_Source_GetPeaks then
    local src=r.PCM_Source_CreateFromFile(path)
    if src then
      local duration=r.GetMediaSourceLength(src)
      local out
      if duration>0 then
        local build=r.PCM_Source_BuildPeaks(src,0)
        if build and build~=0 then
          while r.PCM_Source_BuildPeaks(src,1)>0 do end
          r.PCM_Source_BuildPeaks(src,2)
        end
        local bins=1600
        local buffer=r.new_array(bins*3);buffer.clear()
        local result=r.PCM_Source_GetPeaks(src,bins/duration,0,1,bins,115,buffer)
        local count=result and (result&0xfffff) or 0
        if count>0 then
          local samples=buffer.table()
          local spectral=(result&0x1000000)~=0
          out={version=W.VERSION,duration=duration,peaks={},colors={},freqs={},spectral=spectral}
          for n=1,bins do
            local peak=n<=count and math.max(math.abs(samples[n] or 0),math.abs(samples[bins+n] or 0)) or 0
            out.peaks[n]=peak
            if spectral and n<=count then
              local encoded=math.floor(samples[bins*2+n] or 0)
              local hz=encoded&0x7fff
              out.freqs[n]=hz
              out.colors[n]=W.frequency_color(hz)
            else out.colors[n]=W.amplitude_color(peak) end
          end
        end
      end
      r.PCM_Source_Destroy(src)
      if out then
        local state={output=out,co=coroutine.create(function() end)}
        function state:cancel() end
        return state
      end
    end
  end
  local direct=pcm_wave(path)
  if direct then return direct end
  local state={error='Audio unavailable',co=coroutine.create(function() end)}
  function state:cancel() end
  return state
end
return W
