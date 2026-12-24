local active_menu_job = nil
local cancelled_menu_jobs = {}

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
                  return openai.handlers.form_messages(
                    self,
                    adapter_utils.merge_system_messages(messages)
                  )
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
        inline = { adapter = "ikllama_local" },
        chat = { adapter = "ikllama_local" },
        cmd = { adapter = "ikllama_local" },
      },
    },
    keys = {
      { "<leader>ai", ":CodeCompanion ", mode = { "n", "v" }, desc = "AI inline edit" },
      { "<leader>ac", "<cmd>CodeCompanionChat Toggle<cr>", mode = { "n", "v" }, desc = "AI chat buffer" },
      { "<leader>aa", "<cmd>CodeCompanionActions<cr>", mode = { "n", "v" }, desc = "AI actions / adapter" },
    },
  },
}
