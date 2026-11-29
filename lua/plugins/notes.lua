return {
  -- Reclaim <leader>n namespace for notes/wiki.
  -- LazyVim binds solo <leader>n → Snacks notification history (ui.lua:286 +
  -- extras/editor/snacks_picker.lua:63), which fires after timeoutlen and
  -- shadows our <leader>n* chord (notes keymaps in keymaps.lua §9).
  -- Move notification history to <leader>fn (find namespace).
  {
    "folke/snacks.nvim",
    keys = {
      { "<leader>n",  false },
      { "<leader>fn", function() Snacks.picker.notifications() end, desc = "Notifications history" },
    },
  },

  {
    "epwalsh/obsidian.nvim",
    version = "*",
    ft = "markdown",
    cmd = {
      "ObsidianNew", "ObsidianToday", "ObsidianYesterday", "ObsidianQuickSwitch",
      "ObsidianSearch", "ObsidianTags", "ObsidianBacklinks",
      "ObsidianLink", "ObsidianToggleCheckbox", "ObsidianOpen",
    },
    dependencies = { "nvim-lua/plenary.nvim" },
    -- obsidian v3 的 workspace 解析是 strict 的：库目录不存在时，client 构造会直接
    -- 抛 FileNotFoundError（打开任意 .md 就会炸在 setup 里）。这里在加载前兜底建库，
    -- 目录被移动/删除也只会自动重建，不会再抛错。
    init = function()
      local vault = vim.fn.expand("~/notes")
      if vim.fn.isdirectory(vault) == 0 then
        vim.fn.mkdir(vault .. "/daily", "p")
        vim.notify_once(
          ("[notes] 笔记库 %s 不存在，已创建空目录"):format(vault),
          vim.log.levels.WARN
        )
      end
    end,
    opts = {
      workspaces = {
        -- 绝对路径：避免 `~` 的展开时机依赖 cwd/env
        { name = "personal", path = vim.fn.expand("~/notes") },
      },
      daily_notes = {
        folder = "daily",
        date_format = "%Y-%m-%d",
        default_tags = { "daily" },
      },
      completion = {
        nvim_cmp = false,
        blink = true,
        min_chars = 2,
      },
      mappings = {},
      new_notes_location = "current_dir",
      preferred_link_style = "wiki",
      picker = { name = "telescope.nvim" },
      ui = {
        enable = false, -- markview handles rendering instead
      },
    },
  },

  -- markview.nvim — primary markdown renderer for .md files.
  -- Switched from render-markdown.nvim because markview's `tables.use_virt_lines`
  -- redraws wide tables as virtual lines (independent of vim's `wrap`), so long
  -- cell content stays inside aligned borders instead of tearing. render-markdown
  -- is kept (scoped to Avante chat only) so Avante's chat UI keeps its renderer.
  {
    "OXY2DEV/markview.nvim",
    ft = { "markdown" },
    cmd = { "Markview" },
    dependencies = { "nvim-tree/nvim-web-devicons" },
    keys = {
      { "<leader>mt", "<cmd>Markview toggle<cr>",  desc = "Markdown: toggle render",  ft = "markdown" },
      { "<leader>me", "<cmd>Markview enable<cr>",  desc = "Markdown: enable render",  ft = "markdown" },
      { "<leader>md", "<cmd>Markview disable<cr>", desc = "Markdown: disable render (raw)", ft = "markdown" },
    },
    opts = {
      preview = {
        modes = { "n", "no", "c" },          -- render in normal/operator/cmdline modes
        hybrid_modes = { "i" },              -- in insert: show raw markup at cursor line only
        linewise_hybrid_mode = true,         -- only the line being edited reveals raw syntax
        debounce = 25,                       -- snappier reactivity
        max_buf_lines = 1000,                -- skip rendering on huge files
        callbacks = {
          on_enable = function(_, win)
            vim.wo[win].conceallevel = 3     -- HIDE all markup characters
            vim.wo[win].concealcursor = "nc" -- keep concealed in normal/cmdline (Typora-style)
          end,
        },
      },

      markdown = {
        headings = {
          enable    = true,
          shift_width = 0,
          heading_1 = { style = "label", icon = "█ ", padding_left = " ", padding_right = " " },
          heading_2 = { style = "label", icon = "▌ ", padding_left = " ", padding_right = " " },
          heading_3 = { style = "label", icon = "▎ ", padding_left = " ", padding_right = " " },
          heading_4 = { style = "label", icon = "▏ ", padding_left = " ", padding_right = " " },
          heading_5 = { style = "label", icon = "▏ ", padding_left = " ", padding_right = " " },
          heading_6 = { style = "label", icon = "▏ ", padding_left = " ", padding_right = " " },
        },
        horizontal_rules = { enable = true },
        list_items = {
          enable = true,
          shift_width = 2,
          marker_minus = { add_padding = true, conceal = "•" },
          marker_plus  = { add_padding = true, conceal = "◆" },
          marker_star  = { add_padding = true, conceal = "★" },
        },
        block_quotes = { enable = true },
        code_blocks  = {
          style = "language",
          language_direction = "right",
          min_width = 70,
          pad_amount = 2,
          sign = false,
        },
        tables = { use_virt_lines = true },
      },

      markdown_inline = {
        checkboxes  = { enable = true },
        hyperlinks  = { enable = true },
        images      = { enable = true },
        emails      = { enable = true },
        inline_codes = { hl = "@text.literal" },
      },

      latex = { enable = true },
    },
  },

  -- (Snacks.image config removed — it was conflicting with lua/plugins/image.lua's
  --  `image = { enabled = false }` and producing the empty white frame around
  --  mermaid blocks. The single source of truth for image config is image.lua now.)

  -- Browser-based markdown preview — rock-solid mermaid / math / table rendering
  -- via the browser's native mermaid.js. Use this when Neovide's inline image
  -- pipeline misbehaves on a particular file, or for full-fidelity preview.
  --
  --   <leader>mp  → toggle preview (browser opens at localhost:8080-ish)
  --   <leader>mP  → stop preview server
  --
  -- Auto-refreshes on save; mermaid blocks render natively in the browser.
  {
    "iamcco/markdown-preview.nvim",
    cmd = { "MarkdownPreviewToggle", "MarkdownPreview", "MarkdownPreviewStop" },
    ft = { "markdown" },
    build = function() vim.fn["mkdp#util#install"]() end,
    init = function()
      vim.g.mkdp_filetypes        = { "markdown" }
      vim.g.mkdp_auto_close       = 0       -- don't close the tab when leaving md
      vim.g.mkdp_refresh_slow     = 0       -- update on every keystroke
      vim.g.mkdp_combine_preview  = 1       -- one tab for all md files
      vim.g.mkdp_theme            = "dark"  -- match our nvim theme
      vim.g.mkdp_preview_options  = {
        mkit = {},
        katex = {},
        uml = {},
        maid = {},                          -- mermaid (default cdn)
        disable_sync_scroll = 0,
        sync_scroll_type = "middle",
        hide_yaml_meta = 1,
        sequence_diagrams = {},
        flowchart_diagrams = {},
        content_editable = false,
        disable_filename = 0,
      }
    end,
    keys = {
      { "<leader>mp", "<cmd>MarkdownPreviewToggle<cr>", desc = "Markdown: browser preview toggle", ft = "markdown" },
      { "<leader>mP", "<cmd>MarkdownPreviewStop<cr>",   desc = "Markdown: stop preview server",    ft = "markdown" },
    },
  },

  -- glow.nvim — TUI markdown preview via charmbracelet/glow in a floating
  -- window. Unlike render-markdown.nvim (extmark-based, suffers from wrap
  -- misalignment on wide tables), glow re-formats tables and wraps long cell
  -- content INSIDE the borders, so wide tables stay readable without flipping
  -- nowrap. Read-only — use it as a "viewer" pass for table-heavy docs.
  --   <leader>mg → open Glow preview in float (q to close)
  -- Requires glow on PATH (`brew install glow`).
  {
    "ellisonleao/glow.nvim",
    cmd = "Glow",
    ft = "markdown",
    opts = {
      style        = "dark",
      border       = "rounded",
      width_ratio  = 0.9,
      height_ratio = 0.9,
      pager        = false,
    },
    keys = {
      { "<leader>mg", "<cmd>Glow<cr>", desc = "Markdown: glow TUI preview", ft = "markdown" },
    },
  },

  -- render-markdown.nvim — scoped to Avante chat only. Markdown files are
  -- rendered by markview.nvim above (better wide-table handling). Keeping
  -- render-markdown loaded for Avante because it ships as an Avante dep and
  -- powers Avante's chat-message rendering.
  {
    "MeanderingProgrammer/render-markdown.nvim",
    ft = { "Avante" },
    opts = {
      file_types = { "Avante" },

      -- Mode-aware rendering: render in normal/cmdline; reveal raw in insert.
      render_modes = { "n", "c", "t" },
      anti_conceal = { enabled = true },

      heading = {
        enabled = true,
        sign = false,                          -- no gutter sign (cleaner left margin)
        position = "overlay",
        icons = { "󰉫 ", "󰉬 ", "󰉭 ", "󰉮 ", "󰉯 ", "󰉰 " },  -- subtle bullet icons
        signs = { "󰫎 " },
        width = "block",                       -- background fill the line
        left_pad = 0,
        right_pad = 4,                         -- tail breathing room
        min_width = 0,
        border = false,
        above = " ",
        below = " ",
        backgrounds = {
          "RenderMarkdownH1Bg",
          "RenderMarkdownH2Bg",
          "RenderMarkdownH3Bg",
          "RenderMarkdownH4Bg",
          "RenderMarkdownH5Bg",
          "RenderMarkdownH6Bg",
        },
      },

      paragraph = { enabled = true, left_margin = 0 },

      code = {
        enabled = true,
        sign = false,
        -- `language` = just show language tag, no fake "preview frame" around the
        -- block. Border / min_width / pad were creating a visually empty box
        -- around mermaid blocks on Ghostty (since image render fails silently
        -- on the kitty graphics path) — easy to mistake for a broken popup.
        style = "language",
        position = "right",
        language_name = true,
        width = "block",
        left_pad = 0,
        right_pad = 0,
        min_width = 0,
        border = "none",
        highlight_inline = "RenderMarkdownCodeInline",
      },

      dash = { enabled = true, icon = "─", width = "full" },

      bullet = {
        enabled = true,
        icons = { "●", "○", "◆", "◇" },
        -- ordered_icons left at default — function signature varies between
        -- render-markdown versions; defaults render "1." "2." etc. cleanly.
        left_pad = 0,
        right_pad = 1,
      },

      checkbox = {
        enabled = true,
        position = "overlay",
        unchecked = { icon = "󰄱 ", highlight = "RenderMarkdownUnchecked" },
        checked   = { icon = "󰱒 ", highlight = "RenderMarkdownChecked" },
        custom = {
          todo = { raw = "[-]", rendered = "󰥔 ", highlight = "DiagnosticInfo" },
          important = { raw = "[!]", rendered = " ", highlight = "DiagnosticWarn" },
        },
      },

      quote = {
        enabled = true,
        icon = "▎",
        repeat_linebreak = true,                -- continue bar across paragraph wraps
        highlight = "RenderMarkdownQuote",
      },

      pipe_table = {
        enabled = true,
        preset = "round",                       -- rounded corner cells
        style  = "full",
        -- 'trimmed' (vs 'padded') drops trailing padding when a cell would
        -- overflow the window width — keeps borders aligned on wide tables
        -- where one column has long content. wrap=true on markdown buffers
        -- still bites for genuinely long content; flip wrap off if tables
        -- still tear.
        cell   = "trimmed",
      },

      link = {
        enabled = true,
        image = "󰥶 ",                            -- ![]() prefix
        email = "󰀓 ",
        hyperlink = " ",
        highlight = "RenderMarkdownLink",
        wiki = { icon = "󱗖 ", body = function() return nil end, highlight = "RenderMarkdownWikiLink" },
      },

      sign = { enabled = false },               -- no left-margin sign noise
    },

    keys = {
      -- Avante-scoped — markdown buffers use markview keymaps above.
      { "<leader>mT", "<cmd>RenderMarkdown toggle<cr>",  desc = "Avante: toggle chat render",  ft = "Avante" },
    },
  },

  -- cspell.nvim DISABLED — it depends on none-ls.nvim, but LazyVim has
  -- moved formatting/linting to conform.nvim + nvim-lint and warns when
  -- none-ls is loaded without the lazyvim.plugins.extras.lsp.none-ls extra.
  -- We weren't getting much value from cspell (already off for markdown/wiki).
  -- Remove this block entirely to clean up.
  { "davidmh/cspell.nvim",  enabled = false },
  { "nvimtools/none-ls.nvim", enabled = false },

  -- Silence markdown linters & LSP diagnostics on markdown / wiki files.
  -- Keeps marksman LSP attached for navigation/completion, just hides its diagnostics.
  {
    "mfussenegger/nvim-lint",
    opts = function(_, opts)
      opts.linters_by_ft = opts.linters_by_ft or {}
      opts.linters_by_ft.markdown = {} -- empty list = no markdownlint / vale / etc.
      return opts
    end,
  },

  -- (markdown spell + diagnostic muting moved to lua/config/autocmds.lua so it
  --  reliably runs after LazyVim's defaults — see that file.)
}
