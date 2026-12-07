local M = {}

-- Ranges are {start_column, end_column, highlight_id}, with zero-based UTF-8
-- byte columns and an exclusive end. Only actual syntax runs are retained;
-- unhighlighted gaps are implicit. No array entry is allocated per source byte.
local function append(result, start_col, end_col, id)
  if id == 0 or start_col == end_col then
    return
  end
  local previous = result[#result]
  if previous and previous[2] == start_col and previous[3] == id then
    previous[2] = end_col
  else
    result[#result + 1] = { start_col, end_col, id }
  end
end

-- Vim exposes point queries, not syntax ranges. Scan complete Unicode
-- characters in the disposable source buffer and retain only color changes.
function M.vim_highlight(lines, needed)
  local result = {}
  for row, line in ipairs(lines) do
    local spans = {}
    result[row] = spans
    if needed[row] == 1 then
      local column, start_col, previous, raw_previous = 0, 0, 0, -1
      for _, character in ipairs(vim.fn.split(line, [[\zs]])) do
        local raw = vim.fn.synID(row, column + 1, 1)
        if raw ~= raw_previous then
          local id = vim.fn.synIDtrans(raw)
          if id ~= previous then
            append(spans, start_col, column, previous)
            start_col, previous = column, id
          end
          raw_previous = raw
        end
        column = column + #character
      end
      append(spans, start_col, column, previous)
    end
  end
  return result
end

-- A max heap chooses the highest-priority capture; later captures win ties,
-- matching query order. Ended captures are removed lazily from the heap.
local function higher(a, b)
  return a[2] > b[2] or (a[2] == b[2] and a[3] > b[3])
end

local function push(heap, value)
  local index = #heap + 1
  heap[index] = value
  while index > 1 do
    local parent = math.floor(index / 2)
    if not higher(heap[index], heap[parent]) then
      break
    end
    heap[index], heap[parent] = heap[parent], heap[index]
    index = parent
  end
end

local function pop(heap)
  local last = table.remove(heap)
  if #heap == 0 then
    return
  end
  heap[1] = last
  local index = 1
  while index * 2 <= #heap do
    local child = index * 2
    if child < #heap and higher(heap[child + 1], heap[child]) then
      child = child + 1
    end
    if not higher(heap[child], heap[index]) then
      break
    end
    heap[index], heap[child] = heap[child], heap[index]
    index = child
  end
end

-- Resolve overlapping captures by sweeping their endpoints, not painting every
-- covered byte. Each input is {start, end, id, priority, query_order}.
-- Sorting and heap operations cost O(captures * log(captures)).
function M.resolve(captures)
  local events = {}
  for index, capture in ipairs(captures) do
    events[#events + 1] = { capture[1], index, true }
    events[#events + 1] = { capture[2], index, false }
  end
  table.sort(events, function(a, b)
    return a[1] < b[1]
  end)
  local result, active, heap = {}, {}, {}
  local index, previous_col = 1, 0
  while index <= #events do
    local column = events[index][1]
    while heap[1] and not active[heap[1][1]] do
      pop(heap)
    end
    if heap[1] then
      append(result, previous_col, column, heap[1][4])
    end
    -- Process every endpoint at this column before selecting the next range.
    repeat
      local event = events[index]
      active[event[2]] = event[3]
      if event[3] then
        local capture = captures[event[2]]
        push(heap, { event[2], capture[4], capture[5], capture[3] })
      end
      index = index + 1
    until index > #events or events[index][1] ~= column
    previous_col = column
  end
  return result
end

return M
