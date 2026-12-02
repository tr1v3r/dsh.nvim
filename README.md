# dsh.nvim

A Neovim 0.12 plugin for the interactive DSH TUI. `:DshOpen` opens or focuses one terminal per project. `:DshAsk` appends the current line, file location and overlapping diagnostics to its editable draft. A Visual-mode mapping calling `ask()` captures the actual selection, including unsaved edits. No request is submitted to the model.

Install with lazy.nvim (adjust the profile name to match your DSH installation):

```lua
{
  "tr1v3r/dsh.nvim",
  main = "dsh_nvim",
  opts = { cmd = { "dsh", "--profile", "tui" } },
  keys = {
    { "<leader>aw", function() require("dsh_nvim").open() end, desc = "Open DSH" },
    { "<leader>aa", function() require("dsh_nvim").ask() end, mode = { "n", "x" }, desc = "Attach code to DSH" },
  },
}
```

Alternatively, place the plugin on your runtime path and configure it directly:

```lua
require("dsh_nvim").setup({
  cmd = { "dsh", "--profile", "tui" },
  timeout_ms = 10000,
  -- inject_dir = "/path/to/inject", -- override the TUI registry directory
})
vim.keymap.set({ "n", "x" }, "<leader>aa", require("dsh_nvim").ask)
vim.keymap.set("n", "<leader>aw", require("dsh_nvim").open)
```

Requires a TUI with `inject-channel` enabled. The plugin uses `inject/servers.json` and local socket `prompt.append`; it does not type into a terminal, search for the newest session, or attach to an unrelated TUI. If delivery fails, check `:messages`, ensure a DSH session is open in the split and retry from the file. There is no application-level delivery acknowledgement: check the draft before pressing Enter. Closing the split with `:hide` keeps its terminal alive.

## Tests

From the checkout, run `nvim --clean --headless -l tests/dsh.lua` and `nvim --clean --headless -l tests/dsh-transport.lua`. These use a harmless local PTY and an isolated socket fixture; no DSH credentials are needed. `tests/dsh-live.lua` is a separate, opt-in check that starts your installed DSH TUI and looks for an unsent synthetic draft.
