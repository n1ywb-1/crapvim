-- lua/plugins/vibe-editor.lua
-- Two-pane hunk-streaming Vibe Editor for local ik_llama.cpp / Qwen4.

local M = {}

-- Expose internal functions for vibe-plan.lua
M._make_session = nil  -- will be set after make_session definition

local ns_status = vim.api.nvim_create_namespace("crapvim_vibe_status")

local EXT_TO_TARGET = {
  md = "Markdown document",
  markdown = "Markdown document",
  py = "Python source code",
  js = "JavaScript source code",
  ts = "TypeScript source code",
  lua = "Lua source code",
  c = "C source code",
  h = "C header file",
  cpp = "C++ source code",
  rs = "Rust source code",
  sh = "POSIX shell script",
  zsh = "Zsh script",
  sql = "SQL script",
  html = "HTML document",
  json = "JSON document",
  yaml = "YAML configuration",
  yml = "YAML configuration",
  toml = "TOML configuration",
}

local function endpoint_url()
  local base = vim.env.CRAPVIM_IKLLAMA_URL or "http://127.0.0.1:8080"
  return base:gsub("/+$", "") .. "/v1/chat/completions"
end

local function model_name()
  return vim.env.CRAPSH_VIBE_MODEL
    or vim.env.CRAPVIM_IKLLAMA_MODEL
    or "qwen4-swift-iq4-xs"
end

-- 1) hash_text: no raw content fallback, no bit-module dance
local function hash_text(str)
  if type(vim.fn.sha256) == "function" then
    return vim.fn.sha256(str)
  end
  local h = 2166136261
  for i = 1, #str do
    h = (h * 31 + str:byte(i)) % 4294967296
  end
  return string.format("len:%d:h%08x", #str, h)
end

local function infer_target_from_path(path)
  if not path or path == "" then
    return nil
  end
  local ext = path:match("%.([^.]+)$")
  if not ext then
    return nil
  end
  return EXT_TO_TARGET[ext:lower()] or (ext:upper() .. " artifact")
end

local function parse_directive_line(line)
  local trimmed = vim.trim(line or "")
  if trimmed == "" then
    return nil
  end
  local _, target = trimmed:match("^(#%s*vibe:%s*)(.+)$")
  if target then
    return vim.trim(target), "#"
  end
  _, target = trimmed:match("^(//%s*vibe:%s*)(.+)$")
  if target then
    return vim.trim(target), "//"
  end
  _, target = trimmed:match("^(%-%-%s*vibe:%s*)(.+)$")
  if target then
    return vim.trim(target), "--"
  end
  _, target = trimmed:match("^(;%s*vibe:%s*)(.+)$")
  if target then
    return vim.trim(target), ";"
  end
  target = trimmed:match("^<!%-%-%s*vibe:%s*(.-)%s*%-%->$")
  if target and target ~= "" then
    return vim.trim(target), "<!--"
  end
  return nil
end

M._parse_outline = parse_outline
local function parse_outline(lines, fallback_target)
  local directive_target = nil
  local directive_prefix = "#"
  local hunks = {}
  local current = nil

  local function flush()
    if current and #current.lines > 0 then
      local text = table.concat(current.lines, "\n")
      current.text = text
      current.hash = hash_text(text)
      hunks[#hunks + 1] = current
    end
    current = nil
  end

  local seen_nonempty = false
  for idx, line in ipairs(lines) do
    local is_blank = vim.trim(line) == ""
    if not seen_nonempty and not is_blank then
      seen_nonempty = true
      local target, prefix = parse_directive_line(line)
      if target then
        directive_target = target
        directive_prefix = prefix
        goto continue
      end
    end

    if is_blank then
      flush()
    else
      if not current then
        current = {
          start_line = idx,
          lines = {},
        }
      end
      current.lines[#current.lines + 1] = line
    end
    ::continue::
  end
  flush()

  local target = directive_target or fallback_target
  return target, directive_prefix, hunks
end

local function is_normal_window(win)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return false
  end
  local cfg = vim.api.nvim_win_get_config(win)
  if cfg and cfg.relative and cfg.relative ~= "" then
    return false
  end
  local buf = vim.api.nvim_win_get_buf(win)
  return vim.bo[buf].buftype == ""
end

local function make_session(opts)
  local session = {
    target = opts.target,
    output_path = opts.output_path,
    debounce_ms = opts.debounce_ms or 650,
    render_throttle_ms = opts.render_throttle_ms or 120,
    think_budget = tonumber(vim.env.CRAPSH_VIBE_THINK_TOKENS or "1024") or 1024,
    max_tokens = tonumber(vim.env.CRAPSH_VIBE_MAX_TOKENS or "2048") or 2048,
    timer = vim.uv.new_timer(),
    render_timer = vim.uv.new_timer(),
    render_pending = false,
    slots = {},
    order = {},
    rev_counter = 0,
    closed = false,
  }

  local left_buf = vim.api.nvim_create_buf(false, true)
  local right_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[left_buf].buftype = "nofile"
  vim.bo[left_buf].bufhidden = "wipe"
  vim.bo[left_buf].swapfile = false
  vim.bo[left_buf].filetype = "markdown"

  vim.bo[right_buf].buftype = "nofile"
  vim.bo[right_buf].bufhidden = "wipe"
  vim.bo[right_buf].swapfile = false
  vim.bo[right_buf].modifiable = false

  local seed_lines = opts.seed_lines
  if not seed_lines or #seed_lines == 0 then
    local target_label = session.target or "Markdown document"
    seed_lines = {
      "# vibe: " .. target_label,
      "",
      "Write first hunk of prose here.",
    }
  end
  vim.api.nvim_buf_set_lines(left_buf, 0, -1, false, seed_lines)

  -- 2) make_session: clean tabnew fallback when not in a normal window
  local created_scratch_buf = nil
  local left_win

  if not is_normal_window(vim.api.nvim_get_current_win()) then
    created_scratch_buf = vim.api.nvim_get_current_buf()
    vim.cmd("tabnew")
    left_win = vim.api.nvim_get_current_win()
  else
    left_win = vim.api.nvim_get_current_win()
  end
  vim.api.nvim_win_set_buf(left_win, left_buf)
  if created_scratch_buf
    and vim.api.nvim_buf_is_valid(created_scratch_buf)
    and vim.bo[created_scratch_buf].buftype == ""
    and not vim.bo[created_scratch_buf].modified
    and vim.api.nvim_buf_get_name(created_scratch_buf) == ""
  then
    pcall(vim.api.nvim_buf_delete, created_scratch_buf, { unload = false })
  end

  vim.cmd("botright vsplit")
  local right_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(right_win, right_buf)
  vim.wo[right_win].wrap = true
  vim.wo[right_win].number = false
  vim.wo[right_win].relativenumber = false

  session.left_buf = left_buf
  session.right_buf = right_buf
  session.left_win = left_win
  session.right_win = right_win

  return session
end

M._make_session = make_session
M._parse_outline = parse_outline
M._build_ledger = build_ledger
M._render_right_pane = render_right_pane
M._start_hunk_stream = start_hunk_stream
M._cancel_slot_job = cancel_slot_job
M._close_session = close_session

local function cancel_slot_job(slot)
  if slot and slot.job_id and slot.job_id > 0 then
    local jid = slot.job_id
    slot.job_id = nil
    pcall(vim.fn.jobstop, jid)
  end
end

M._cancel_slot_job = cancel_slot_job

M._render_right_pane = render_right_pane
local function render_right_pane(session)
  if session.closed or not vim.api.nvim_buf_is_valid(session.right_buf) then
    return
  end

  local out_lines = {}
  local status_marks = {}
  local active_count = 0

  for i, h in ipairs(session.order) do
    local slot = session.slots[h]
    if slot then
      if slot.status == "translating" or slot.status == "waiting" then
        active_count = active_count + 1
      end
      local start_row = #out_lines
      local body = slot.content
      if not body or body == "" then
        body = (slot.status == "translating")
            and ("/* thinking (" .. tostring(slot.reasoning_chars or 0) .. " chars)... */")
          or ("/* [" .. slot.status .. "] */")
      end
      local split_body = vim.split(body, "\n", { plain = true })
      for _, l in ipairs(split_body) do
        out_lines[#out_lines + 1] = l
      end
      local badge = string.format(
        "hunk %d [%s]%s",
        i,
        slot.status,
        slot.pinned and " PINNED" or ""
      )
      status_marks[#status_marks + 1] = { row = start_row, text = badge }
      if i < #session.order then
        out_lines[#out_lines + 1] = ""
      end
    end
  end

  vim.bo[session.right_buf].modifiable = true
  vim.api.nvim_buf_set_lines(session.right_buf, 0, -1, false, out_lines)
  vim.bo[session.right_buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(session.right_buf, ns_status, 0, -1)
  for _, m in ipairs(status_marks) do
    if m.row < vim.api.nvim_buf_line_count(session.right_buf) then
      vim.api.nvim_buf_set_extmark(session.right_buf, ns_status, m.row, 0, {
        virt_text = { { m.text, "Comment" } },
        virt_text_pos = "eol",
      })
    end
  end

  if vim.api.nvim_win_is_valid(session.right_win) then
    local mode_label = active_count > 0
        and ("Vibe Output (" .. tostring(active_count) .. " streaming)")
      or "Vibe Output (idle)"
    vim.wo[session.right_win].winbar = mode_label
  end
end

-- 3) schedule_render: re-check session.closed inside scheduled callback
local function schedule_render(session)
  if session.closed or session.render_pending or not session.render_timer then
    return
  end
  session.render_pending = true
  session.render_timer:start(session.render_throttle_ms, 0, vim.schedule_wrap(function()
    session.render_pending = false
    if session.closed then
      return
    end
    render_right_pane(session)
  end))
end

M._start_hunk_stream = start_hunk_stream
local function start_hunk_stream(session, hunk, ledger)
  if session.closed or not session.target or session.target == "" then
    return
  end

  local slot = session.slots[hunk.hash]
  if not slot then
    slot = {
      hash = hunk.hash,
      status = "waiting",
      content = "",
      reasoning_chars = 0,
      pinned = false,
      rev = 0,
    }
    session.slots[hunk.hash] = slot
  end

  if slot.pinned then
    return
  end

  cancel_slot_job(slot)
  session.rev_counter = session.rev_counter + 1
  local rev = session.rev_counter
  slot.rev = rev
  slot.status = "translating"
  slot.content = ""
  slot.reasoning_chars = 0
  slot.truncated = false

  local payload = {
    model = model_name(),
    stream = true,
    max_tokens = session.max_tokens,
    chat_template_kwargs = {
      enable_thinking = session.think_budget > 0,
      thinking_budget = session.think_budget,
    },
    messages = {
      {
        role = "system",
        content = table.concat({
          "You translate one prose hunk into its target artifact.",
          "Target: " .. session.target .. ".",
          "Return ONLY the artifact text for this hunk. No markdown fences unless the target itself is Markdown.",
          "Do not explain or execute anything.",
        }, " "),
      },
      {
        role = "user",
        content = table.concat({
          "Prior context ledger (names/headings only): " .. (ledger ~= "" and ledger or "none"),
          "Prose hunk:",
          hunk.text,
        }, "\n"),
      },
    },
  }

  local payload_json = vim.json.encode(payload)
  local sse_buf = ""
  local finished = false

  local function handle_sse_line(raw_line)
    local line = raw_line:gsub("\r$", "")
    if not line:match("^data:%s*") then
      return
    end
    local data = line:gsub("^data:%s*", "")
    if data == "[DONE]" then
      finished = true
      return
    end
    local ok, obj = pcall(vim.json.decode, data)
    if not ok or type(obj) ~= "table" then
      return
    end
    local choice = (obj.choices or {})[1]
    local delta = choice and choice.delta or {}
    if type(delta.reasoning_content) == "string" and delta.reasoning_content ~= "" then
      slot.reasoning_chars = (slot.reasoning_chars or 0) + #delta.reasoning_content
    end
    if type(delta.content) == "string" and delta.content ~= "" then
      slot.content = (slot.content or "") .. delta.content
    end
    if choice and choice.finish_reason == "length" then
      slot.truncated = true
    end
  end

  local stderr_lines = {}
  local job_id = vim.fn.jobstart({
    "curl",
    "-sS",
    "-N",
    "--connect-timeout", "3",
    "--max-time", "180",
    "-H", "Content-Type: application/json",
    "-d", payload_json,
    endpoint_url(),
  }, {
    on_stdout = function(_, data)
      if session.closed or slot.rev ~= rev or not data then
        return
      end
      sse_buf = sse_buf .. table.concat(data, "\n")
      while true do
        local nl = sse_buf:find("\n", 1, true)
        if not nl then
          break
        end
        local line = sse_buf:sub(1, nl - 1)
        sse_buf = sse_buf:sub(nl + 1)
        handle_sse_line(line)
      end
      vim.schedule(function()
        if not session.closed and slot.rev == rev then
          schedule_render(session)
        end
      end)
    end,
    on_stderr = function(_, data)
      for _, l in ipairs(data or {}) do
        if l ~= "" then
          stderr_lines[#stderr_lines + 1] = l
        end
      end
    end,
    on_exit = function(_, code)
      if sse_buf ~= "" then
        handle_sse_line(sse_buf)
        sse_buf = ""
      end
      vim.schedule(function()
        if session.closed or slot.rev ~= rev then
          return
        end
        slot.job_id = nil
        if code ~= 0 then
          slot.status = "failed"
          vim.notify(
            "Vibe hunk failed (exit " .. tostring(code) .. "): " .. table.concat(stderr_lines, " "),
            vim.log.levels.WARN
          )
        elseif slot.truncated then
          slot.status = "partial"
        elseif finished or (slot.content and slot.content ~= "") then
          slot.status = "settled"
        else
          slot.status = "failed"
        end
        render_right_pane(session)
      end)
    end,
  })

  if job_id <= 0 then
    slot.status = "failed"
    render_right_pane(session)
  else
    slot.job_id = job_id
  end
end

-- Plan-specific hunk stream with custom system prompt
local function start_hunk_stream_plan(session, prompt, system_prompt)
  if session.closed then
    return
  end

  local hunk = { text = prompt, hash = "plan-" .. vim.uv.hrtime() }
  local slot = {
    hash = hunk.hash,
    status = "waiting",
    content = "",
    reasoning_chars = 0,
    pinned = false,
    rev = 0,
  }
  session.slots[hunk.hash] = slot

  cancel_slot_job(slot)
  session.rev_counter = session.rev_counter + 1
  local rev = session.rev_counter
  slot.rev = rev
  slot.status = "translating"
  slot.content = ""
  slot.reasoning_chars = 0
  slot.truncated = false

  local payload = {
    model = model_name(),
    stream = true,
    max_tokens = session.max_tokens,
    chat_template_kwargs = {
      enable_thinking = session.think_budget > 0,
      thinking_budget = session.think_budget,
    },
    messages = {
      {
        role = "system",
        content = system_prompt,
      },
      {
        role = "user",
        content = prompt,
      },
    },
  }

  local payload_json = vim.json.encode(payload)
  local sse_buf = ""
  local finished = false

  local function handle_sse_line(raw_line)
    local line = raw_line:gsub("
$", "")
    if not line:match("^data:%s*") then
      return
    end
    local data = line:gsub("^data:%s*", "")
    if data == "[DONE]" then
      finished = true
      return
    end
    local ok, obj = pcall(vim.json.decode, data)
    if not ok or type(obj) ~= "table" then
      return
    end
    local choice = (obj.choices or {})[1]
    local delta = choice and choice.delta or {}
    if type(delta.reasoning_content) == "string" and delta.reasoning_content ~= "" then
      slot.reasoning_chars = (slot.reasoning_chars or 0) + #delta.reasoning_content
    end
    if type(delta.content) == "string" and delta.content ~= "" then
      slot.content = (slot.content or "") .. delta.content
    end
    if choice and choice.finish_reason == "length" then
      slot.truncated = true
    end
  end

  local stderr_lines = {}
  local job_id = vim.fn.jobstart({
    "curl",
    "-sS",
    "-N",
    "--connect-timeout", "3",
    "--max-time", "180",
    "-H", "Content-Type: application/json",
    "-d", payload_json,
    endpoint_url(),
  }, {
    on_stdout = function(_, data)
      if session.closed or slot.rev ~= rev or not data then
        return
      end
      sse_buf = sse_buf .. table.concat(data, "\n")
      while true do
        local nl = sse_buf:find("\n", 1, true)
        if not nl then
          break
        end
        local line = sse_buf:sub(1, nl - 1)
        sse_buf = sse_buf:sub(nl + 1)
        handle_sse_line(line)
      end
      vim.schedule(function()
        if not session.closed and slot.rev == rev then
          schedule_render(session)
        end
      end)
    end,
    on_stderr = function(_, data)
      for _, l in ipairs(data or {}) do
        if l ~= "" then
          stderr_lines[#stderr_lines + 1] = l
        end
      end
    end,
    on_exit = function(_, code)
      if sse_buf ~= "" then
        handle_sse_line(sse_buf)
        sse_buf = ""
      end
      vim.schedule(function()
        if session.closed or slot.rev ~= rev then
          return
        end
        slot.job_id = nil
        if code ~= 0 then
          slot.status = "failed"
          vim.notify(
            "Vibe hunk failed (exit " .. tostring(code) .. "): " .. table.concat(stderr_lines, " "),
            vim.log.levels.WARN
          )
        elseif slot.truncated then
          slot.status = "partial"
        elseif finished or (slot.content and slot.content ~= "") then
          slot.status = "settled"
        else
          slot.status = "failed"
        end
        render_right_pane(session)
      end)
    end,
  })

  if job_id <= 0 then
    slot.status = "failed"
    render_right_pane(session)
  else
    slot.job_id = job_id
  end
end

M._start_hunk_stream_plan = start_hunk_stream_plan

local function build_ledger(hunks)
  local items = {}
  for _, h in ipairs(hunks) do
    local first = vim.trim(h.lines[1] or "")
    if first ~= "" then
      items[#items + 1] = first:sub(1, 80)
    end
  end
  return table.concat(items, " | ")
end

M._build_ledger = build_ledger

M._reconcile_session = reconcile_session
local function reconcile_session(session)
  if session.closed or not vim.api.nvim_buf_is_valid(session.left_buf) then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(session.left_buf, 0, -1, false)
  local target, _, hunks = parse_outline(lines, session.target)
  session.target = target

  local new_order = {}
  local active_hashes = {}
  for _, h in ipairs(hunks) do
    new_order[#new_order + 1] = h.hash
    active_hashes[h.hash] = true
  end
  session.order = new_order

  -- 4) reconcile_session: two-pass slot pruning
  local stale_hashes = {}
  for h in pairs(session.slots) do
    if not active_hashes[h] then
      stale_hashes[#stale_hashes + 1] = h
    end
  end
  for _, h in ipairs(stale_hashes) do
    local slot = session.slots[h]
    cancel_slot_job(slot)
    session.slots[h] = nil
  end

  if not session.target or session.target == "" then
    render_right_pane(session)
    return
  end

  local ledger = build_ledger(hunks)
  for _, h in ipairs(hunks) do
    local existing = session.slots[h.hash]
    if not existing then
      start_hunk_stream(session, h, ledger)
    end
  end

  render_right_pane(session)
end

local function save_right_pane(session)
  if not vim.api.nvim_buf_is_valid(session.right_buf) then
    return
  end
  local default_path = session.output_path or (vim.fn.getcwd() .. "/vibe-output.md")
  vim.ui.input({ prompt = "Save vibe output to: ", default = default_path }, function(dest)
    if not dest or vim.trim(dest) == "" then
      return
    end
    local lines = vim.api.nvim_buf_get_lines(session.right_buf, 0, -1, false)
    local ok, err = pcall(vim.fn.writefile, lines, dest)
    if not ok then
      vim.notify("Failed to save vibe output: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    session.output_path = dest
    vim.notify("Saved vibe output to " .. dest, vim.log.levels.INFO)
  end)
end

local function close_session(session)
  if session.closed then
    return
  end
  session.closed = true
  for _, tname in ipairs({ "timer", "render_timer" }) do
    if session[tname] then
      pcall(function()
        session[tname]:stop()
        session[tname]:close()
      end)
      session[tname] = nil
    end
  end
  for _, slot in pairs(session.slots) do
    cancel_slot_job(slot)
  end
end

M._close_session = close_session

function M.open(args_str)
  local raw = vim.trim(args_str or "")
  local output_path = raw ~= "" and vim.fn.fnamemodify(raw, ":p") or nil
  local target = infer_target_from_path(output_path) or "Markdown document"

  local seed_lines = nil
  if output_path and vim.fn.filereadable(output_path) == 1 then
    local existing = vim.fn.readfile(output_path)
    seed_lines = {
      "# vibe: " .. target,
      "",
    }
    for _, l in ipairs(existing) do
      seed_lines[#seed_lines + 1] = l
    end
  end

  local session = make_session({
    target = target,
    output_path = output_path,
    seed_lines = seed_lines,
  })

  local function schedule_reconcile()
    if session.closed or not session.timer then
      return
    end
    session.timer:stop()
    session.timer:start(session.debounce_ms, 0, vim.schedule_wrap(function()
      reconcile_session(session)
    end))
  end

  local aug = vim.api.nvim_create_augroup("CrapvimVibe_" .. tostring(session.left_buf), { clear = true })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = aug,
    buffer = session.left_buf,
    callback = schedule_reconcile,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = aug,
    buffer = session.left_buf,
    callback = function()
      close_session(session)
    end,
  })

  vim.keymap.set("n", "<C-s>", function()
    save_right_pane(session)
  end, { buffer = session.left_buf, desc = "Save vibe output pane" })

  vim.keymap.set("n", "<leader>vc", function()
    for _, slot in pairs(session.slots) do
      if slot.job_id then
        cancel_slot_job(slot)
        slot.status = "cancelled"
      end
    end
    render_right_pane(session)
  end, { buffer = session.left_buf, desc = "Cancel active vibe hunk jobs" })

  vim.keymap.set("n", "<leader>vl", function()
    local lines = vim.api.nvim_buf_get_lines(session.left_buf, 0, -1, false)
    local _, _, hunks = parse_outline(lines, session.target)
    local cur = vim.api.nvim_win_get_cursor(session.left_win)[1]
    for _, h in ipairs(hunks) do
      if cur >= h.start_line and cur <= (h.start_line + #h.lines - 1) then
        local slot = session.slots[h.hash]
        if slot then
          slot.pinned = not slot.pinned
          render_right_pane(session)
        end
        break
      end
    end
  end, { buffer = session.left_buf, desc = "Toggle pin/lock on current vibe hunk" })

  render_right_pane(session)
end

vim.api.nvim_create_user_command("CrapvimVibe", function(opts)
  M.open(opts.args)
end, {
  nargs = "?",
  complete = "file",
  desc = "Open two-pane async hunk-streaming Vibe Editor",
})

if vim.fn.maparg("<leader>av", "n") == "" then
  vim.keymap.set("n", "<leader>av", "<cmd>CrapvimVibe<cr>", {
    desc = "Open Crapsh Vibe Editor",
  })
end

return M
