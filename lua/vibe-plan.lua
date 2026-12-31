local M = {}

local vibe_editor = require("vibe-editor")

local STAGES = {
  {
    name = "requirements",
    file = "01-requirements.md",
    prev = nil,
    next = "spec",
    prompt = "Refine the draft on the left into numbered, testable requirements (R1..Rn). Flag ambiguities inline as [Q1], [Q2] directly under the requirement they block.",
  },
  {
    name = "spec",
    file = "02-spec.md",
    prev = "requirements",
    next = "plan",
    prompt = "Write a concrete technical specification (S1..Sn) from the requirements on the left. Every item must include (covers: R*). Flag any remaining gaps as [Q*].",
  },
  {
    name = "plan",
    file = "03-plan.md",
    prev = "spec",
    next = nil,
    prompt = "Break the spec on the left into atomic, dumb-agent-ready steps (P1..Pn). Every step must include (implements: S*), exact file/symbol, action, and a verification command.",
  },
}

local function find_stage(name)
  for _, s in ipairs(STAGES) do
    if s.name == name then return s end
  end
  return nil
end

local function extract_ids(text)
  local ids = {}
  for id in (text or ""):gmatch("%f[%w](R%d+)%f[%W]") do
    ids[id] = true
  end
  for id in (text or ""):gmatch("%f[%w](S%d+)%f[%W]") do
    ids[id] = true
  end
  for id in (text or ""):gmatch("%f[%w](P%d+)%f[%W]") do
    ids[id] = true
  end
  for id in (text or ""):gmatch("%f[%w](Q%d+)%f[%W]") do
    ids[id] = true
  end
  return ids
end

local PLAN_MODE = {
  name = "plan",
  needs_llm_check = false,
  parse = function(lines, fallback_target)
    return vibe_editor._parse_outline(lines, fallback_target)
  end,
  build_messages = function(session, hunk, _)
    return {
      {
        role = "system",
        content = "You are a precise planning assistant. Follow the user's instructions exactly. Output only the requested content without fences, commentary, or meta-text.",
      },
      {
        role = "user",
        content = session.stage.prompt .. "\n\nINPUT:\n" .. hunk.text,
      },
    }
  end,
  extract_keys = function(hunk, slot)
    return extract_ids(hunk.text .. "\n" .. (slot and slot.content or ""))
  end,
  find_candidates = function(changed_indices, hunks, term_index)
    local changed_ids = {}
    for _, idx in ipairs(changed_indices) do
      for id in pairs(extract_ids(hunks[idx].text)) do
        changed_ids[id] = true
      end
    end
    local candidates = {}
    for idx, h in ipairs(hunks) do
      if not changed_indices[idx] then
        local slot_key = h.hash
        if term_index then
          for id in pairs(changed_ids) do
            if term_index[id] and term_index[id][slot_key] then
              candidates[#candidates + 1] = idx
              break
            end
          end
        end
      end
    end
    return candidates
  end,
}

local function load_state(plan_dir)
  local state_file = plan_dir .. "/state.json"
  local f = io.open(state_file, "r")
  if not f then return nil end
  local content = f:read("*a")
  f:close()
  return vim.json.decode(content)
end

local function save_state(plan_dir, state)
  local state_file = plan_dir .. "/state.json"
  local f = io.open(state_file, "w")
  if not f then return false end
  f:write(vim.json.encode(state))
  f:close()
  return true
end

local function sha256_file(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local content = f:read("*a")
  f:close()
  return vim.fn.sha256(content)
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return "" end
  local content = f:read("*a")
  f:close()
  return content
end

local function write_file(path, content)
  local f = io.open(path, "w")
  if not f then return false end
  f:write(content)
  f:close()
  return true
end

local function update_statusline(state)
  local parts = {}
  for _, stage in ipairs(STAGES) do
    local s = state.stages[stage.name]
    local status = s.gate
    if status == "pass" then status = "OK"
    elseif status == "pending" then status = "PENDING"
    elseif status == "stale" then status = "STALE" end
    table.insert(parts, "[" .. stage.name:sub(1,3) .. ": " .. status .. "]")
  end
  vim.g.vibe_plan_status = table.concat(parts, " -> ")
  vim.cmd("redrawstatus")
end

function M.open(plan_dir)
  local state = load_state(plan_dir)
  if not state then
    vim.notify("[vibe-plan] Failed to load state.json from " .. plan_dir, vim.log.levels.ERROR)
    return
  end

  local active_stage_name = state.active_stage or "requirements"
  local stage = find_stage(active_stage_name)
  if not stage then
    vim.notify("[vibe-plan] Unknown stage: " .. active_stage_name, vim.log.levels.ERROR)
    return
  end

  -- Determine left pane content
  local left_content = ""
  if stage.prev then
    local prev_file = plan_dir .. "/" .. find_stage(stage.prev).file
    left_content = read_file(prev_file)
  else
    local req_file = plan_dir .. "/" .. stage.file
    left_content = read_file(req_file)
  end

  -- Determine right pane content (existing output or empty)
  local right_file = plan_dir .. "/" .. stage.file
  local right_content = read_file(right_file)

  -- Create the two-pane session using vibe-editor internals
  local session = vibe_editor._make_session({
    left_content = left_content,
    right_content = right_content,
    left_label = "Input: " .. (stage.prev and (stage.prev .. " (locked)") or "Draft"),
    right_label = "Output: " .. stage.name,
    plan_dir = plan_dir,
    stage = stage,
    state = state,
    mode = PLAN_MODE,
  })

  -- Store session globally for commands
  vim.g.vibe_plan_session = session
  vim.g.vibe_plan_plan_dir = plan_dir

  -- Start generation if right pane is empty
  if right_content == "" then
    M.generate()
  end

  update_statusline(state)
end

function M.generate()
  local session = vim.g.vibe_plan_session
  if not session then
    vim.notify("[vibe-plan] No active session", vim.log.levels.WARN)
    return
  end

  local stage = session.stage
  local left_content = session.left_buf and vim.api.nvim_buf_get_lines(session.left_buf, 0, -1, false) or {}
  left_content = table.concat(left_content, "\n")

  -- Build the prompt with stage-specific instructions
  local prompt = stage.prompt .. "\n\nINPUT:\n" .. left_content

  -- Use the shared _start_hunk_stream with the plan hunk built from left content
  vibe_editor._start_hunk_stream(session, { text = left_content, hash = "plan-" .. vim.uv.hrtime() }, "")
end

function M.check()
  local session = vim.g.vibe_plan_session
  if not session then
    vim.notify("[vibe-plan] No active session", vim.log.levels.WARN)
    return
  end

  local plan_dir = vim.g.vibe_plan_plan_dir
  local stage = session.stage

  -- Write right pane content to stage file for checking
  local right_lines = vim.api.nvim_buf_get_lines(session.right_buf, 0, -1, false)
  local right_content = table.concat(right_lines, "\n")
  local stage_file = plan_dir .. "/" .. stage.file
  write_file(stage_file, right_content)

  -- Run plan-check script
  local cmd = "python3 -m crapsh.scripts.plan_check " .. stage.name .. " " .. plan_dir .. " --json"
  local output = vim.fn.system(cmd)
  local exit_code = vim.v.shell_error

  if exit_code ~= 0 then
    -- Parse JSONL output for quickfix
    local qf_list = {}
    for line in output:gmatch("[^\r\n]+") do
      local ok, parsed = pcall(vim.json.decode, line)
      if ok and parsed.file and parsed.line then
        table.insert(qf_list, {
          filename = parsed.file,
          lnum = parsed.line,
          col = parsed.col or 1,
          text = parsed.message or "FAIL",
          type = "E",
        })
      end
    end

    if #qf_list > 0 then
      vim.fn.setqflist(qf_list)
      vim.cmd("copen")
      vim.notify("[vibe-plan] Gate check failed for " .. stage.name, vim.log.levels.ERROR)
    else
      vim.notify("[vibe-plan] Gate check failed: " .. output, vim.log.levels.ERROR)
    end
    return false
  end

  vim.notify("[vibe-plan] Gate check passed for " .. stage.name, vim.log.levels.INFO)
  return true
end

function M.promote()
  local session = vim.g.vibe_plan_session
  if not session then
    vim.notify("[vibe-plan] No active session", vim.log.levels.WARN)
    return
  end

  local plan_dir = vim.g.vibe_plan_plan_dir
  local stage = session.stage
  local state = session.state

  -- Run check first
  if not M.check() then
    return
  end

  -- Write right pane to stage file
  local right_lines = vim.api.nvim_buf_get_lines(session.right_buf, 0, -1, false)
  local right_content = table.concat(right_lines, "\n")
  local stage_file = plan_dir .. "/" .. stage.file
  write_file(stage_file, right_content)

  -- Compute sha256
  local sha = sha256_file(stage_file)

  -- Update state
  state.stages[stage.name].output_sha256 = sha
  state.stages[stage.name].gate = "pass"

  if stage.next then
    local next_stage = find_stage(stage.next)
    state.stages[next_stage.name].input_sha256 = sha
    state.active_stage = next_stage.name
  else
    -- Stage 3 complete
    state.active_stage = "done"
    vim.notify("[vibe-plan] Plan complete! All 3 stages promoted.", vim.log.levels.INFO)
  end

  save_state(plan_dir, state)
  session.state = state

  -- If there's a next stage, load it
  if stage.next then
    local next_stage = find_stage(stage.next)
    local prev_file = plan_dir .. "/" .. stage.file
    local left_content = read_file(prev_file)

    -- Update left pane (locked previous stage)
    if session.left_buf and vim.api.nvim_buf_is_valid(session.left_buf) then
      vim.api.nvim_buf_set_lines(session.left_buf, 0, -1, false, vim.split(left_content, "\n"))
      vim.api.nvim_buf_set_option(session.left_buf, "modifiable", false)
      vim.api.nvim_buf_set_option(session.left_buf, "readonly", true)
    end

    -- Clear/load right pane for next stage
    local next_file = plan_dir .. "/" .. next_stage.file
    local next_content = read_file(next_file)
    if session.right_buf and vim.api.nvim_buf_is_valid(session.right_buf) then
      vim.api.nvim_buf_set_lines(session.right_buf, 0, -1, false, vim.split(next_content, "\n"))
      vim.api.nvim_buf_set_option(session.right_buf, "modifiable", true)
      vim.api.nvim_buf_set_option(session.right_buf, "readonly", false)
    end

    session.stage = next_stage
    session.left_label = "Input: " .. stage.name .. " (locked)"
    session.right_label = "Output: " .. next_stage.name

    update_statusline(state)

    -- Auto-generate if empty
    if next_content == "" then
      M.generate()
    end
  else
    update_statusline(state)
  end
end

-- Neovim command wrappers
vim.api.nvim_create_user_command("PlanCheck", function() M.check() end, {})
vim.api.nvim_create_user_command("PlanNext", function() M.promote() end, {})
vim.api.nvim_create_user_command("PlanGenerate", function() M.generate() end, {})

return M