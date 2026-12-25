local active_menu_job = nil
local cancelled_menu_jobs = {}

local function memory_enabled()
  local value = vim.env.CRAPSH_MEMORY or "1"
  return value:match("^[1TtYy]") ~= nil
    or value:lower() == "on"
    or value:lower() == "true"
    or value:lower() == "yes"
end

local function memory_client()
  local python = vim.env.CRAPVIM_PYTHON or "python3"
  local client = vim.env.CRAPSH_PY
  if
    not client
    or client == ""
    or vim.fn.filereadable(client) ~= 1
  then
    return nil
  end
  return { python, client }
end

local function latest_user_text(messages)
  for index = #messages, 1, -1 do
    local message = messages[index]
    if
      message
      and message.role == "user"
      and type(message.content) == "string"
    then
      return message.content
    end
  end
  return ""
end

local function retrieve_memory(messages)
  if not memory_enabled() then
    return ""
  end
  local client = memory_client()
  if not client then
    return ""
  end
  local query = latest_user_text(messages):gsub("[%s]+", " "):sub(1, 800)
  if query == "" then
    return ""
  end
  local command = {
    client[1],
    client[2],
    "memory",
    "search",
    "--workspace",
    vim.fn.getcwd(),
    "--limit",
    vim.env.CRAPSH_MEMORY_MAX_RESULTS or "3",
    query,
  }
  local output = vim.fn.system(command)
  if vim.env.CRAPSH_MEMORY_DEBUG == "1" then
    vim.g.crapsh_memory_debug = {
      query = query,
      command = command,
      shell_error = vim.v.shell_error,
      output_length = #output,
    }
  end
  if vim.v.shell_error ~= 0 then
    return ""
  end
  return output:gsub("%s+$", "")
end

local function compact_message(text)
  if type(text) ~= "string" then
    return ""
  end
  local compact = text
    :gsub("```.-```", " [code omitted] ")
    :gsub("[%s]+", " ")
    :gsub("^%s+", "")
    :gsub("%s+$", "")
  return compact:sub(1, 1200)
end

local function latest_role_text(messages, role)
  for index = #messages, 1, -1 do
    local message = messages[index]
    if
      message
      and message.role == role
      and type(message.content) == "string"
    then
      return compact_message(message.content)
    end
  end
  return ""
end

local function start_memory_capture(command, context_label)
  local stderr = {}
  local job_id = vim.fn.jobstart(command, {
    stdout_buffered = true,
    stderr_buffered = true,
    on_stderr = function(_, data)
      stderr = data or {}
    end,
    on_exit = function(_, code)
      if code ~= 0 then
        local detail = vim.trim(table.concat(stderr, " "):gsub("%s+", " "))
        local suffix = detail ~= "" and (": " .. detail) or (" (exit " .. tostring(code) .. ")")
        vim.schedule(function()
          vim.notify(
            "Crapvim memory capture failed (" .. context_label .. ")" .. suffix,
            vim.log.levels.WARN
          )
        end)
      end
    end,
  })
  if job_id <= 0 then
    vim.notify(
      "Crapvim memory capture failed (" .. context_label .. "): could not start job.",
      vim.log.levels.WARN
    )
  end
end

local function capture_chat_memory(chat, result)
  if not memory_enabled() then
    return
  end
  local client = memory_client()
  if not client then
    return
  end
  local request = latest_role_text(chat.messages or {}, "user")
  if request == "" then
    return
  end
  local outcome = "unknown"
  if result == "success" or result == "complete" then
    outcome = "complete"
  elseif result == "failure" or result == "failed" or result == "error" then
    outcome = "failure"
  elseif result == "cancelled" then
    outcome = "cancelled"
  end
  local summary = "Crapvim request: " .. request .. " Outcome: " .. outcome
  start_memory_capture({
    client[1],
    client[2],
    "memory",
    "capture",
    "--source",
    "crapvim",
    "--feature",
    "chat",
    "--kind",
    "outcome",
    "--workspace",
    vim.fn.getcwd(),
    "--summary",
    summary,
    "--tag",
    "neovim",
    "--tag",
    "chat",
    "--outcome",
    outcome,
    "--session-id",
    tostring(chat.id or vim.fn.getpid()),
    "--model",
    vim.env.CRAPVIM_IKLLAMA_MODEL or "qwen4-swift-iq4-xs",
  }, "chat")
end

local memory_callbacks = {
  on_completed = function(chat, completion)
    capture_chat_memory(
      chat,
      type(completion) == "table" and completion.status or "unknown"
    )
  end,
  on_cancelled = function(chat)
    capture_chat_memory(chat, "cancelled")
  end,
}

local function capture_menu_choice(choice)
  local client = memory_client()
  if not memory_enabled() or not client then
    return
  end
  start_memory_capture({
    client[1],
    client[2],
    "memory",
    "capture",
    "--source",
    "crapvim",
    "--feature",
    "menu",
    "--kind",
    "decision",
    "--workspace",
    vim.fn.getcwd(),
    "--summary",
    "Selected a Crapvim menu action: " .. choice.label,
    "--tag",
    "neovim",
    "--tag",
    "menu",
    "--outcome",
    "complete",
    "--session-id",
    "nvim-" .. tostring(vim.fn.getpid()),
    "--model",
    vim.env.CRAPVIM_IKLLAMA_MODEL or "qwen4-swift-iq4-xs",
  }, "menu")
end

vim.api.nvim_create_user_command("CrapvimMemory", function(opts)
  local client = memory_client()
  if not client then
    vim.notify("Set CRAPSH_PY to the local crapsh.py path.", vim.log.levels.ERROR)
    return
  end
  local query = vim.trim(opts.args or "")
  if query == "" then
    vim.notify("Usage: CrapvimMemory QUERY", vim.log.levels.WARN)
    return
  end
  local output = vim.fn.system({
    client[1],
    client[2],
    "memory",
    "search",
    "--workspace",
    vim.fn.getcwd(),
    "--limit",
    vim.env.CRAPSH_MEMORY_MAX_RESULTS or "3",
    query,
  })
  if vim.v.shell_error ~= 0 or vim.trim(output) == "" then
    vim.notify("No local memory matched the query.", vim.log.levels.INFO)
    return
  end
  vim.api.nvim_echo({ { output, "Normal" } }, false, {})
end, {
  nargs = "+",
  desc = "Search Crapsh private persistent memory",
})

local function clear_menu_status()
  vim.api.nvim_echo({ { "Crapvim menu: ready", "Normal" } }, false, {})
end

local function cancel_crapvim_menu()
  if active_menu_job and active_menu_job > 0 then
    cancelled_menu_jobs[active_menu_job] = true
    vim.fn.jobstop(active_menu_job)
  end
  active_menu_job = nil
  vim.api.nvim_echo({ { "Crapvim menu: cancelled", "WarningMsg" } }, false, {})
end

vim.api.nvim_create_user_command("CrapvimMenuCancel", cancel_crapvim_menu, {
  desc = "Cancel the Crapvim async menu",
})

vim.api.nvim_create_user_command("CrapvimMenu", function()
  if active_menu_job and active_menu_job > 0 then
    vim.notify("Crapvim menu is already generating.", vim.log.levels.WARN)
    return
  end

  local python = vim.env.CRAPVIM_PYTHON or "python3"
  local client = vim.env.CRAPSH_PY
  if not client or client == "" or vim.fn.filereadable(client) ~= 1 then
    vim.notify(
      "Set CRAPSH_PY to the local crapsh.py path.",
      vim.log.levels.ERROR
    )
    return
  end

  local cwd = vim.fn.getcwd()
  local git_status = table.concat(
    vim.fn.systemlist({ "git", "-C", cwd, "status", "-s" }),
    "\n"
  )
  vim.api.nvim_echo(
    { { "Crapvim menu: generating...", "WarningMsg" } },
    false,
    {}
  )

  local stdout = {}
  local stderr = {}
  active_menu_job = vim.fn.jobstart({
    python,
    client,
    "plan",
    "--cwd",
    cwd,
    "--last-cmd",
    "",
    "--exit-code",
    "0",
    "--git-status",
    git_status,
    "--history",
    "",
    "--output-tail",
    "",
  }, {
    stdout_buffered = true,
    stderr_buffered = true,
    on_stdout = function(_, data)
      stdout = data or {}
    end,
    on_stderr = function(_, data)
      stderr = data or {}
    end,
    on_exit = function(job_id, code)
      if cancelled_menu_jobs[job_id] then
        cancelled_menu_jobs[job_id] = nil
        return
      end
      active_menu_job = nil
      if code ~= 0 then
        clear_menu_status()
        vim.notify(
          "Crapvim menu failed: "
            .. table.concat(stderr, " "):gsub("%s+", " "),
          vim.log.levels.ERROR
        )
        return
      end

      local ok, decoded = pcall(
        vim.json.decode,
        table.concat(stdout, "\n")
      )
      if not ok or type(decoded) ~= "table" then
        clear_menu_status()
        vim.notify("Crapvim menu returned invalid JSON.", vim.log.levels.ERROR)
        return
      end

      local candidates = {}
      for _, action in ipairs(decoded.actions or {}) do
        local label = action.label
        local command = action.cmd
        if
          type(label) == "string"
          and type(command) == "string"
          and label ~= ""
          and command ~= ""
          and not command:match("[\r\n]")
          and #candidates < 4
        then
          candidates[#candidates + 1] = {
            label = label,
            cmd = command,
          }
        end
      end

      clear_menu_status()
      if #candidates == 0 then
        vim.notify("Crapvim menu returned no candidates.", vim.log.levels.WARN)
        return
      end

      vim.ui.select(candidates, {
        prompt = "Crapsh menu:",
        format_item = function(candidate)
          return candidate.label .. " :: " .. candidate.cmd
        end,
      }, function(choice)
        if choice then
          capture_menu_choice(choice)
          vim.api.nvim_put({ choice.cmd }, "c", true, true)
        end
      end)
    end,
  })
  if active_menu_job <= 0 then
    active_menu_job = nil
    clear_menu_status()
    vim.notify("Could not start Crapsh menu.", vim.log.levels.ERROR)
  end
end, {
  desc = "Generate and select a local next-action command",
})

vim.keymap.set("n", "<leader>am", "<cmd>CrapvimMenu<cr>", {
  desc = "Crapsh async next-action menu",
})
vim.keymap.set("n", "<leader>amc", "<cmd>CrapvimMenuCancel<cr>", {
  desc = "Cancel Crapsh async next-action menu",
})

return {
  {
    "saghen/blink.cmp",
    version = "*",
    opts = {
      keymap = { preset = "enter" },
      sources = {
        default = { "lsp", "path", "snippets", "buffer", "minuet" },
        providers = {
          minuet = {
            name = "minuet",
            module = "minuet.blink",
            async = true,
            timeout_ms = 30000,
            score_offset = 50,
          },
        },
      },
      completion = {
        trigger = { prefetch_on_insert = false },
      },
    },
  },
  {
    "milanglacier/minuet-ai.nvim",
    config = function()
      local base_url = vim.env.CRAPVIM_IKLLAMA_URL
        or "http://127.0.0.1:8080"
      base_url = base_url:gsub("/+$", "")
      local model = vim.env.CRAPVIM_IKLLAMA_MODEL
        or "qwen4-swift-iq4-xs"

      require("minuet").setup({
        provider = "openai_fim_compatible",
        n_completions = 1,
        context_window = 512,
        request_timeout = 30,
        throttle = 1500,
        debounce = 600,
        provider_options = {
          openai_fim_compatible = {
            api_key = "TERM",
            name = "ik_llama",
            end_point = base_url .. "/v1/completions",
            model = model,
            optional = {
              max_tokens = 56,
              top_p = 0.9,
            },
            template = {
              prompt = function(context_before_cursor, context_after_cursor, _)
                return "<|fim_prefix|>"
                  .. context_before_cursor
                  .. "<|fim_suffix|>"
                  .. context_after_cursor
                  .. "<|fim_middle|>"
              end,
              suffix = false,
            },
          },
        },
        virtualtext = {
          auto_trigger_ft = {
            "lua",
            "python",
            "javascript",
            "typescript",
            "cpp",
            "c",
            "rust",
            "go",
            "sh",
            "bash",
            "toml",
            "yaml",
            "json",
            "markdown",
          },
          keymap = {
            accept = "<Tab>",
            accept_line = "<C-l>",
            accept_word = "<M-w>",
            next = "<M-]>",
            prev = "<M-[>",
            dismiss = "<C-]>",
          },
        },
      })
    end,
  },
  {
    "olimorris/codecompanion.nvim",
    version = "v19.27.0",
    cmd = {
      "CodeCompanion",
      "CodeCompanionChat",
      "CodeCompanionActions",
      "CodeCompanionCmd",
    },
    dependencies = {
      "nvim-lua/plenary.nvim",
      "nvim-treesitter/nvim-treesitter",
    },
    opts = {
      adapters = {
        http = {
          ikllama_local = function()
            local base_url = vim.env.CRAPVIM_IKLLAMA_URL
              or "http://127.0.0.1:8080"
            local model = vim.env.CRAPVIM_IKLLAMA_MODEL
              or "qwen4-swift-iq4-xs"
            local openai = require("codecompanion.adapters.http.openai")
            local adapter_utils = require("codecompanion.adapters.utils")
            return require("codecompanion.adapters").extend("openai_compatible", {
              env = {
                url = base_url:gsub("/+$", ""),
                chat_url = "/v1/chat/completions",
                models_endpoint = "/v1/models",
                api_key = "TERM",
              },
              opts = {
                stream = true,
                tools = false,
                vision = false,
              },
              raw = {
                "--connect-timeout", "3",
                "--max-time", "300",
              },
              handlers = {
                form_messages = function(self, messages)
                  local formatted = openai.handlers.form_messages(
                    self,
                    adapter_utils.merge_system_messages(messages)
                  )
                  local memory_context = retrieve_memory(messages)
                  if memory_context ~= "" then
                    local formatted_messages = formatted.messages or formatted
                    table.insert(formatted_messages, 1, {
                      role = "system",
                      content = memory_context,
                    })
                  end
                  return formatted
                end,
              },
              schema = {
                model = {
                  default = model,
                },
              },
            })
          end,
        },
      },
      interactions = {
        inline = {
          adapter = "ikllama_local",
          callbacks = memory_callbacks,
        },
        chat = {
          adapter = "ikllama_local",
          callbacks = memory_callbacks,
        },
        cmd = {
          adapter = "ikllama_local",
          callbacks = memory_callbacks,
        },
      },
    },
    keys = {
      { "<leader>ai", ":CodeCompanion ", mode = { "n", "v" }, desc = "AI inline edit" },
      { "<leader>ac", "<cmd>CodeCompanionChat Toggle<cr>", mode = { "n", "v" }, desc = "AI chat buffer" },
      { "<leader>aa", "<cmd>CodeCompanionActions<cr>", mode = { "n", "v" }, desc = "AI actions / adapter" },
    },
  },
}
