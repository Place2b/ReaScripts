local B={}
function B.tree(rows,open)
  local roots={}
  for _,kind in ipairs({'Track','FX','Project','Action'}) do
    roots[kind]={kind=kind,key=kind,children={},names={},entries={}}
  end
  for n,row in ipairs(rows) do
    local it=row.item
    local node=roots[it.kind]
    if node then
      if it.kind=='Action' and it.hotkey then
        if not node.children.Hotkeys then
          local key='Action/Hotkeys'
          node.children.Hotkeys={kind='Action',key=key,name='Hotkeys',children={},names={},entries={}}
          node.names[#node.names+1]='Hotkeys'
          if open[key]==nil then open[key]=false end
        end
        node=node.children.Hotkeys
      elseif it.kind~='Action' then
        -- Disk folder of each node (for "Open folder"): item path minus its relative path.
        local path=tostring(it.path or ''):gsub('\\','/')
        local rel=tostring(it.rel or ''):gsub('\\','/')
        local base=rel~='' and path:sub(-#rel)==rel and path:sub(1,#path-#rel) or nil
        if base and not node.dir then node.dir=base:gsub('/$','') end
        local prefix=base
        for part in (it.rel or ''):gmatch('([^/]+)/') do
          if prefix then prefix=prefix..part..'/' end
          if not node.children[part] then
            local key=node.key..'/'..part
            node.children[part]={kind=it.kind,key=key,name=part,children={},names={},entries={},
              dir=prefix and prefix:gsub('/$','') or nil}
            node.names[#node.names+1]=part
            if open[key]==nil then open[key]=false end
          end
          node=node.children[part]
        end
      end
      node.entries[#node.entries+1]=n
    end
  end
  local out={}
  local append
  local function children(node,depth)
    table.sort(node.names,function(a,b)return a:lower()<b:lower() end)
    for _,name in ipairs(node.names) do append(node.children[name],depth) end
    for _,n in ipairs(node.entries) do out[#out+1]={index=n,depth=depth} end
  end
  append=function(node,depth)
    out[#out+1]={folder=node,depth=depth}
    if open[node.key] then children(node,depth+1) end
  end
  for _,kind in ipairs({'Track','FX','Project','Action'}) do
    local root=roots[kind]
    -- Track Templates have no root row: their folders start at the top level.
    if kind=='Track' then children(root,0)
    elseif #root.names+#root.entries>0 then append(root,0) end
  end
  return out
end
function B.range(rows,visible,anchor,key)
  local a,b
  for n,row in ipairs(visible) do
    if row.index then
      local k=rows[row.index].item.key
      if k==anchor then a=n end
      if k==key then b=n end
    end
  end
  local selected={}
  if not a or not b then selected[key]=true;return selected end
  for n=math.min(a,b),math.max(a,b) do
    local index=visible[n].index
    if index then selected[rows[index].item.key]=true end
  end
  return selected
end
return B
