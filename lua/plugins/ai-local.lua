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
