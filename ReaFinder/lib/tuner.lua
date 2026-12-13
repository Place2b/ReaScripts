-- Embedded preview tuner. Pitch detection follows the FFT approach in
-- FeedTheCat's MIT-licensed MX Tuner; its full Media Explorer UI stays available.
local M={}
local notes={'C','C#','D','D#','E','F','F#','G','G#','A','A#','B'}
M.notes=notes
local index={}
for n,name in ipairs(notes) do index[name]=n end
index.Db=index['C#'];index.Eb=index['D#'];index.Gb=index['F#'];index.Ab=index['G#'];index.Bb=index['A#']
function M.from_name(path)
  local basename=(path or ''):match('([^/\\]+)$') or ''
  for token in basename:gmatch('[^%s_()%[%]%.%-]+') do
    if index[token] then return token end
  end
end
function M.from_frequency(hz)
  if not hz or hz<=0 then return nil end
  local midi=math.floor(69+12*math.log(hz/440,2)+.5)
  return notes[midi%12+1]
end
function M.detect(r,path)
  local named=M.from_name(path)
  if named then return notes[index[named]],'filename' end
  if not (r.PCM_Source_CreateFromFileEx and r.new_array) then return nil,'unavailable' end
  local source=r.PCM_Source_CreateFromFileEx(path,true)
  if not source then return nil,'unavailable' end
  local length=r.GetMediaSourceLength(source)
  local rate=r.GetMediaSourceSampleRate(source)
  if not length or length<=0 or not rate or rate<=0 then r.PCM_Source_Destroy(source);return nil,'empty' end
  local window=32768
  local count=math.min(window,math.floor(math.min(length,1)*rate))
  local buffer=r.new_array(window*2)
  local ok=r.PCM_Source_GetPeaks(source,rate,0,1,count,0,buffer)
  r.PCM_Source_Destroy(source)
  if not ok then return nil,'unavailable' end
  local returned=ok & 0xfffff
  if returned<=0 then return nil,'empty' end
  buffer.clear(0,returned-1)
  buffer.fft(window,true)
  local samples=buffer.table()
  local bins={}
  local max_value,max_bin=0,nil
  for n=2,window//2 do
    local re=samples[n] or 0
    local im=samples[window*2-n] or 0
    local power=re*re+im*im
    bins[n]=power
    if power>max_value then max_value=power;max_bin=n end
  end
  if not max_bin then return nil,'silent' end
  for harmonic=7,2,-1 do
    local candidate=max_bin//harmonic
    if candidate>1 and (bins[candidate] or 0)>.05*harmonic*max_value then max_bin=candidate end
  end
  return M.from_frequency(max_bin*rate/window/4),'FFT'
end
function M.offset(from,to)
  local a,b=index[from],index[to]
  if not a or not b then return nil end
  local delta=(b-a+12)%12
  if delta>6 then delta=delta-12 end
  return delta
end
return M
