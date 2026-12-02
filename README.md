# dsh.nvim

Use DSH from the code you're editing. Ask about an unsaved selection in a small Neovim window, preview an edit before touching the buffer, and open the full DSH TUI only when you want interactive chat or tools. Neovim 0.12; developed against DSH 0.2.2-rc.5 and TUI 0.20.2.

```lua
-- lazy.nvim
{
  "tr1v3r/dsh.nvim",
  main = "dsh_nvim",
  cmd = { "DshAsk", "DshEdit", "DshCodeAction", "DshResult", "DshOpen" },
  opts = {},
  keys = {
    { "<leader>aa", function() require("dsh_nvim").ask() end, mode = { "n", "x" }, desc = "Ask about code" },
    { "<leader>ca", function() require("dsh_nvim").code_action() end, mode = { "n", "x" }, desc = "LSP + DSH code actions" },
    { "<leader>aw", function() require("dsh_nvim").open() end, desc = "Open DSH chat" },
  },
}
```

### Editing loop

1. **Ask:** `<leader>aa` captures a named file's current line or exact Visual selection, location and overlapping diagnostics (32 KiB cap). The source need not be saved. In the prompt, Enter inserts a newline, **Ctrl-S runs** and **Esc cancels**. Opening a menu or composer never makes a model request.
2. **Fix:** `<leader>ca` combines attached LSP actions with DSH actions. On a diagnostic choose **DSH: Suggest a fix**; select code to request an edit instead. The editor shows a unified diff against the original snapshot. Edits cover complete lines, including for partial or rectangular selections. All hunks start checked: `x` toggles the hunk under the cursor, `a` accepts the checked hunks, and `q`/Esc rejects the proposal. If you're typing or have moved to another buffer when a result arrives, use `:DshResult` to open it without interrupting your work. Suggestions never write files. Only explicitly accepted edits change the buffer; save with `:write` yourself. A stale source invalidates a suggestion. Native LSP actions retain their normal apply/command semantics.
3. **Chat:** `<leader>aw` opens/focuses one DSH TUI per project (Git root, otherwise the file's directory). Chat opens in a centered, rounded floating window and resizes with the editor (no Telescope dependency). Press **F6** to hide it and return to editing; reopening restores the same terminal. Esc stays available to DSH. To bring an editor request into chat, use **Ctrl-G** in the Ask composer, or **gC** in a result to append the request, context and answer/diff to its editable draft. Check the draft and press Enter in the TUI yourself. The append operation does not clear the existing draft, press Enter, or switch focus. The socket has no application-level acknowledgement; the plugin never retries after a write attempt.

Ex commands: `:DshAsk`, `:DshEdit`, `:DshCodeAction`, `:DshResult`, `:DshOpen`. Use the Lua mappings above for exact Visual ranges. Use `:messages` for request failures.

### Two deliberately different execution paths

- **Editor:** Each confirmed prompt starts a separate `dsh --profile headless --patch …` process with a bundled, invocation-only overlay. Its custom reader calls the configured DSH model service directly, without an agent loop, shell, file tools or a TUI. Input travels over stdin only after the reader announces readiness. The provider receives the attached text. Configure the **headless** model route and its credentials separately if needed: a TUI-only login or `/model` choice does not necessarily carry across. The child starts in the plugin's host directory, not the project, and does not load the project's `.env` as its launch directory. No direct HTTP fallback or separate API endpoint is used.
- **Interactive agent:** The TUI must support `inject/servers.json` and Unix socket `prompt.append`. This is an independent, persistent chat; editor answers are **not automatically part of its history**. The plugin checks the owning PID and canonical project directory. There is no supported atomic submit of an independent prompt to a live TUI draft, so handoff is explicit. The TUI has its own tools and permissions, not the editor's review-only contract.

Optional settings: `executable = "dsh"` (editor host), `cmd = { "dsh", "--profile", "tui" }` (chat), `timeout_ms = 10000` (draft delivery), `inject_dir` (TUI registry override). No persistent DSH profile changes or bundle installation required.

### Tests

From the plugin root run `nvim --clean --headless -l tests/<name>.lua` for `dsh`, `actions`, `backend`, `review`, `session`, and `dsh-transport`. The session and transport tests require a local PTY and Unix sockets respectively. Opt-in `model-live` boots the installed DSH model host with a synthetic answer (no inference); `dsh-live` boots the installed TUI and verifies an unsent draft. No test requires submitting a real prompt to a model.
