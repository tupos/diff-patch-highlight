local M = {}
local ranges = require('diff_patch_highlight.syntax_ranges')

-- Predicate helpers and spelling/conceal controls carry metadata, not colors.
-- Applying them as foregrounds would erase an overlapping comment or property.
local function is_color_capture(name)
  return name:sub(1, 1) ~= '_'
    and name ~= 'spell'
    and name ~= 'nospell'
    and name ~= 'noconceal'
end

-- Return source highlight ranges from Tree-sitter's captures. Parsing the
-- reconstructed source keeps patch markers out of the tree; byte columns are
-- used only as editor coordinates, never as individual color-array entries.
-- Missing parsers, highlight queries, or unavailable injected languages fall
-- back to Vim syntax. This module never downloads parsers or attaches to buffers.
---@param lines string[] Source lines with patch markers removed
---@param filetype string Vim filetype, mapped to a Tree-sitter language
---@param needed integer[] One for source rows that will actually be displayed
---@return integer[][][]|false Per-line {start, end, id} ranges, or fallback
function M.highlight(lines, filetype, needed)
  local ts = vim.treesitter
  local language = ts.language.get_lang(filetype) or filetype
  local source = table.concat(lines, '\n') .. '\n'
  local ok, parser = pcall(ts.get_string_parser, source, language)
  if not ok then
    return false
  end

  local captures = {}
  for row in ipairs(lines) do
    captures[row] = {}
  end

  local found_query = false
  local order = 0
  local success = pcall(function()
    parser:parse()
    parser:for_each_tree(function(tree, language_tree)
      local lang = language_tree:lang()
      local query = ts.query.get(lang, 'highlights')
      if not query then
        return
      end
      found_query = true
      -- Queries can overlap and adjust capture ranges. Respect their priorities
      -- and offsets, using language-specific groups with Neovim's normal fallback.
      for capture, node, metadata in query:iter_captures(tree:root(), source, 0, -1) do
        local capture_name = query.captures[capture]
        if is_color_capture(capture_name) then
          local details = metadata[capture] or {}
          local range = ts.get_range(node, source, details)
          local first_row, first_col, last_row, last_col = range[1], range[2], range[4], range[5]
          local priority = tonumber(details.priority or metadata.priority) or 100
          local name = '@' .. capture_name .. '.' .. lang
          local id = vim.api.nvim_get_hl_id_by_name(name)
          order = order + 1
          for row = math.max(0, first_row), math.min(last_row, #lines - 1) do
            if needed[row + 1] == 1 then
              local start = row == first_row and math.max(0, first_col) or 0
              local finish = row == last_row and last_col or #lines[row + 1]
              finish = math.min(finish, #lines[row + 1])
              if start < finish then
                table.insert(captures[row + 1], { start, finish, id, priority, order })
              end
            end
          end
        end
      end
    end)
  end)
  if not success or not found_query then
    return false
  end
  local result = {}
  for row, line_captures in ipairs(captures) do
    result[row] = ranges.resolve(line_captures)
  end
  return result
end

return M
