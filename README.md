# fude.nvim

![fude.nvim](fude.nvim.jpg)

PR code review inside Neovim. Review GitHub pull requests without leaving your editor.

## Features

- **Command palette** - `:FudeCommandPalette` lists every command usable right now with your own key mappings shown; fuzzy search by description with Telescope, snacks, or a picker-backed `vim.ui.select` provider (the built-in `vim.ui.select` offers numbered selection)
- **Base branch preview** - Toggle side-by-side diff view showing the base branch version
- **Follow code jumps** - Preview updates when navigating to other files via LSP
- **PR comments** - Create, view, reply, edit, and delete review comments on specific lines
- **Suggest changes** - Post GitHub suggestion blocks with pre-filled code for one-click apply
- **Virtual text** - Comment and pending indicators on lines with existing comments
- **Resolved labels** - Threads resolved on GitHub are labeled `[resolved]` in the comment browser, comment viewer, and editor indicators
- **Reactions** - Reactions (👍 2  ❤️ 1) are shown under each comment in the comment viewer, reply/edit window, comment browser and PR overview, and under the PR body in the overview; press `+` on a comment (comment viewer, comment browser thread pane, PR overview) or on the PR body in the overview, or run `:FudeReviewReact` (also on a source line with comments), to open a reaction picker where `<Tab>` adds or removes one of your reactions in place (each row shows who reacted and what `<Tab>` does, and its mark turns into a spinner while GitHub is being updated); `<CR>` on a row lists who reacted with it, where `<CR>` copies a username and `<Esc>` returns to the reactions
- **Resolve threads** - Resolve or unresolve the thread on the current line with `:FudeReviewResolve`, or with `R` in the comment viewer
- **Pending review or single comment** - On submit, choose between adding the comment to a GitHub pending review (visible on PR page) or posting it immediately as a single comment
- **Review submission** - Submit pending comments as a GitHub review with Comment/Approve/Request Changes
- **Comment navigation** - Jump between comments with `]c` / `[c` in the current file, or with `]C` / `[C` across the changed files
- **Review scope** - Review the entire PR or focus on a specific commit, navigate scopes with next/prev, mark commits as reviewed, statusline integration
- **Changed files** - Browse PR changed files with Telescope (diff preview) or quickfix
- **PR overview** - Split-pane view (its data is prefetched in the background when a GitHub review starts and on every reload, so it usually opens at once; `R` refetches; a `Loading PR overview…` placeholder with a spinner in both panes is shown while the PR is still being fetched; `q` cancels; the overview opens as soon as the PR body is in, and the reviewers, comments and CI checks fill in with their own spinners as they arrive) with YAML frontmatter (state, author, branches, URL, PR-wide `commit_count: 6`, `file_changed: 10` and `line_changed: "+70 -6"` counts), PR title, body, and comments (left), and reviewers, assignees, labels (side by side, each as a rounded pill filled with the label's GitHub colour), CI status (right). With `images.overview = true` (off by default) and snacks.nvim image support the avatars of the PR author, reviewers (in the reviewer picker too), assignees, and PR comment authors are drawn inline, cut into circles with ImageMagick like the GitHub web UI; `images.comment = true` does the same for the comment authors in the comment viewer, the reply/edit window and the comment browser's thread pane (`images = true` turns on both), and an approving review summary gets a green check icon before its `[approved]` badge. Commit and file counts, additions, and deletions are highlighted blue, green, and red respectively. Markdown headings are foldable with standard Neovim fold commands. Press `C` to write a new PR comment, request or remove reviewers, or add or remove labels: Reviewer and Label open a picker where `<Tab>` requests or removes a reviewer and adds or removes a label in place (the row's mark turns into a spinner while GitHub is being updated), and `<C-e>` re-requests a review from a reviewer who already reviewed. Copilot code review is listed as `@copilot`. Press `S` to hide the right pane so the PR body takes the whole width (`S` again shows it). Press `r` to re-request a review from a reviewer who has already reviewed
- **GitHub references** - `#123` and URLs are highlighted and openable with `gx`
- **GitHub completion** - `@user`, `#issue`, and `_commit` completion in comment windows and PR bodies (blink.cmp / nvim-cmp)
- **Viewed files** - Mark/unmark files as viewed (synced with GitHub), and jump between the ones still unviewed with `]F` / `[F`
- **Create PR** - Create draft PRs from templates with a two-pane float (title + body), picking the base branch from a fuzzy finder (default branch preselected)
- **Open in browser** - Open the PR in your browser, or press `o` on a comment (comment viewer, comment browser, PR overview) to open it, on the PR overview body to open the PR, or on a side panel commit row to open the commit in the PR
- **AI chat panel** - `:FudeReviewChat` opens a chat with [Claude Code](https://claude.com/claude-code) (`claude`) in a split at the editor edge: the conversation on top, your input below. Each review target (PR, or local branch) keeps its own conversation across review stops and Neovim restarts, `:FudeReviewChatAdd` pastes the selected lines with their path and line range into the input, and claude can read the repository with a small set of tools by default (`Read`, `Grep`, `Glob`, a few `git` / `gh` commands; see [AI chat panel](#ai-chat-panel))
- **Gitsigns integration** - Automatically switches gitsigns diff base to the review base (PR base branch, or the local scope's base)

## Requirements

- Neovim >= 0.10
- [GitHub CLI](https://cli.github.com/) (`gh`) installed and authenticated (gh >= 2.99.0 for PR body attachments via `--attach`)
  - GitHub Enterprise works too: log in with `gh auth login --hostname <host>`. fude.nvim sends every request to the host of the repository you are in, also when you are logged in to github.com at the same time
- Optional: [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim) for picker UI (changed files and review scope)
- Optional: [snacks.nvim](https://github.com/folke/snacks.nvim) for picker UI (alternative to telescope, used when `file_list_mode = "snacks"` for changed files, review scope, and the PR stack picker)
- Optional: snacks.nvim's image module (kitty graphics protocol: kitty, ghostty, wezterm; tmux with passthrough) plus `curl` for the avatars in the PR overview and comment windows (`images`), and [ImageMagick](https://imagemagick.org/) (`magick` or `convert`) to cut them into circles
- Optional: [Claude Code](https://claude.com/claude-code) CLI (`claude`), installed and logged in, for the AI chat panel (`:FudeReviewChat`). Without it only the chat is unavailable
- Optional: [gitsigns.nvim](https://github.com/lewis6991/gitsigns.nvim) for diff base switching
- Optional: [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) and a Nerd Font for side panel file and folder icons
- Optional: [blink.cmp](https://github.com/saghen/blink.cmp) or [nvim-cmp](https://github.com/hrsh7th/nvim-cmp) for `@user` / `#issue` / `_commit` completion

## Installation

### lazy.nvim

```lua
{
  "flexphere/fude.nvim",
  opts = {},
  cmd = {
    "FudeCommandPalette", "FudeCommandRepeat",
    "FudeReviewStart", "FudeReviewStop", "FudeReviewToggle", "FudeReviewDiff",
    "FudeReviewLocal", "FudeReviewLocalToggle", "FudeReviewLocalScope", "FudeReviewLocalBase",
    "FudeReviewResolve", "FudeReviewReact",
    "FudeReviewComment", "FudeReviewSuggest", "FudeReviewViewComment", "FudeReviewListComments",
    "FudeReviewFiles", "FudeReviewNextFile", "FudeReviewPrevFile",
    "FudeReviewNextUnviewedFile", "FudeReviewPrevUnviewedFile",
    "FudeReviewScope", "FudeReviewScopeNext", "FudeReviewScopePrev", "FudeReviewStackSwitch",
    "FudeReviewOverview", "FudeReviewSubmit", "FudeOpenPRURL", "FudeCopyPRURL",
    "FudeReviewViewed", "FudeReviewUnviewed", "FudeReviewReload", "FudeReviewPanel",
    "FudeReviewChat", "FudeReviewChatAdd", "FudeReviewChatNew",
    "FudeReviewToggleFileTree", "FudeReviewToggleCommentStyle", "FudeReviewToggleResolved",
    "FudeReviewToggleGitsigns", "FudeCreatePR", "FudeEditPR", "FudeEditReviewers", "FudeEditLabels",
    "FudeChangePRState",
  },
  keys = {
    { "<leader>et", "<cmd>FudeReviewToggle<cr>", desc = "Review: Toggle" },
    { "<leader>es", "<cmd>FudeReviewStart<cr>", desc = "Review: Start" },
    { "<leader>eq", "<cmd>FudeReviewStop<cr>", desc = "Review: Stop" },
    { "<leader>ec", "<cmd>FudeReviewComment<cr>", desc = "Review: Comment", mode = { "n" } },
    { "<leader>ec", ":FudeReviewComment<cr>", desc = "Review: Comment (selection)", mode = { "v" } },
    { "<leader>eS", "<cmd>FudeReviewSuggest<cr>", desc = "Review: Suggest change", mode = { "n" } },
    { "<leader>eS", ":FudeReviewSuggest<cr>", desc = "Review: Suggest change (selection)", mode = { "v" } },
    { "<leader>ev", "<cmd>FudeReviewViewComment<cr>", desc = "Review: View comments" },
    { "<leader>ef", "<cmd>FudeReviewFiles<cr>", desc = "Review: Changed files" },
    { "]f", "<cmd>FudeReviewNextFile<cr>", desc = "Review: Next file" },
    { "[f", "<cmd>FudeReviewPrevFile<cr>", desc = "Review: Prev file" },
    { "<leader>eo", "<cmd>FudeReviewOverview<cr>", desc = "Review: PR Overview" },
    { "<leader>ed", "<cmd>FudeReviewDiff<cr>", desc = "Review: Toggle diff" },
    { "<leader>eb", "<cmd>FudeOpenPRURL<cr>", desc = "Open PR in browser" },
    { "<leader>ey", "<cmd>FudeCopyPRURL<cr>", desc = "Copy PR URL" },
    { "<leader>eC", "<cmd>FudeReviewScope<cr>", desc = "Review: Select scope" },
    { "<leader>e]", "<cmd>FudeReviewScopeNext<cr>", desc = "Review: Next scope" },
    { "<leader>e[", "<cmd>FudeReviewScopePrev<cr>", desc = "Review: Prev scope" },
    { "<leader>el", "<cmd>FudeReviewListComments<cr>", desc = "Review: List comments" },
    {
      "<leader>er",
      function() require("fude.comments").reply_to_comment() end,
      desc = "Review: Reply",
    },
    { "<leader>eR", "<cmd>FudeReviewReload<cr>", desc = "Review: Reload data" },
    { "<leader>em", "<cmd>FudeReviewViewed<cr>", desc = "Review: Mark viewed" },
    { "<leader>eM", "<cmd>FudeReviewUnviewed<cr>", desc = "Review: Unmark viewed" },
    -- ]c / [c, ]C / [C (comments) and ]F / [F (unviewed files) are set automatically as
    -- buffer-local keymaps during review mode; change them under `keymaps`
    -- <Tab> toggles viewed state in FudeReviewFiles / reviewed state in FudeReviewScope
  },
}
```

## Usage

1. Checkout a PR branch: `gh pr checkout <number>`
2. Start review mode: `:FudeReviewStart` (detects PR, fetches comments, sets up extmarks)
3. Optionally open diff preview: `:FudeReviewDiff` (toggle side-by-side diff view)
4. Navigate code normally - the preview follows your movements when open
5. Create comments with `:FudeReviewComment` (`<CR>` asks whether to start a pending review or post a single comment)
6. View existing comments with `:FudeReviewViewComment`
7. Submit pending comments as a review: `:FudeReviewSubmit` (select Comment/Approve/Request Changes)
8. Browse changed files with `:FudeReviewFiles`
9. View PR overview with `:FudeReviewOverview`
10. Stop review mode: `:FudeReviewStop`

Not sure which command you need? `:FudeCommandPalette` opens a command palette listing every command usable in the current state. With Telescope, snacks, or a picker-backed `vim.ui.select` provider (dressing.nvim, telescope-ui-select, ...) you can fuzzy search by description and command name; the built-in `vim.ui.select` falls back to numbered selection. Opened from visual mode (`:'<,'>FudeCommandPalette` or a `<Cmd>FudeCommandPalette<CR>` mapping), it forwards the selection to line/selection commands such as `:FudeReviewComment`. `:FudeCommandRepeat` runs the last fude command again (also one picked from the palette).

## Commands

| Command | Description |
|---------|-------------|
| `:FudeCommandPalette` | Open the command palette (commands usable in the current state; fuzzy search with Telescope / snacks / a picker-backed `vim.ui.select` provider; shows your key mappings; from visual mode the selection is forwarded to range commands) |
| `:FudeCommandRepeat` | Run the last fude command again with the same arguments (a range command acts on the cursor line, or on the range given to the repeat: `:'<,'>FudeCommandRepeat`) |
| `:FudeReviewStart` | Start review session (PR detection, comments, extmarks) |
| `:FudeReviewStop` | Stop review session |
| `:FudeReviewToggle` | Toggle review session |
| `:FudeReviewDiff` | Toggle diff preview window (renamed files diff against their old path) |
| `:FudeReviewAllDiffs` | Show every changed file's diff in a new tab, base left / head right with syntax and changed-word highlights and the current file's header kept in the winbar; both sides scroll together (`<C-e>`/`<C-y>`), `<CR>` opens the line in the review tab, `R` rebuilds, `q` closes |
| `:FudeReviewComment` | Create pending comment on current line/selection |
| `:FudeReviewSuggest` | Create pending suggestion on current line/selection |
| `:FudeReviewViewComment` | View comments on current line (`r` reply, `e` edit, `d` delete, `R` resolve/unresolve the thread, `+` add/remove a reaction) |
| `:FudeReviewResolve` | Toggle resolved status of the thread on the current line (GitHub "Resolve conversation" in PR review mode, JSONL in local mode) |
| `:FudeReviewReact` | Add/remove a reaction on the comment under the cursor: on a source line its comment (a choice when it has several), in the comment viewer / comment browser thread pane / PR overview what `+` reacts to there |
| `:FudeReviewNextComment` | Move to the next comment across the changed files, opening the next file with comments after the current file's last one (`]C`, wraps around) |
| `:FudeReviewPrevComment` | Move to the previous comment across the changed files (`[C`, wraps around) |
| `:FudeReviewFiles` | List changed files with review thread counts (Telescope/quickfix) |
| `:FudeReviewNextFile` | Open the next changed file, following the side panel file list order (wraps around) |
| `:FudeReviewPrevFile` | Open the previous changed file, following the side panel file list order (wraps around) |
| `:FudeReviewNextUnviewedFile` | Open the next changed file not yet marked as viewed (`]F`, wraps around) |
| `:FudeReviewPrevUnviewedFile` | Open the previous changed file not yet marked as viewed (`[F`, wraps around) |
| `:FudeReviewScope` | Select review scope (entire PR or specific commit; in local mode, opens the `:FudeReviewLocalScope` picker) |
| `:FudeReviewScopeNext` | Move to next review scope and open its first file (local mode: `base` → `unpushed` → `uncommitted` → commits, wraps around) |
| `:FudeReviewScopePrev` | Move to previous review scope and open its first file (local mode: the same order in reverse, wraps around) |
| `:FudeReviewStackSwitch` | Switch the review to another open PR of the current PR's GitHub stack (checks out the branch here, or `:cd`s to the worktree that already has it) |
| `:FudeReviewOverview` | Show PR overview and PR-level comments (issue comments plus submitted review bodies such as Approve / Request changes summaries) |
| `:FudeReviewListComments` | Browse all review and PR-level comments (including submitted review bodies) in 3-pane floating window; each review thread starts with the file path and line range (`lua/foo.lua:L10-L12`) and the code it comments on (outdated threads too), with line numbers, diff colours and syntax highlighting |
| `:FudeReviewSubmit` | Submit pending comments as a review (Comment/Approve/Request Changes) |
| `:FudeReviewViewed` | Mark current file as viewed (synced to GitHub in PR review mode; an open side panel updates immediately) |
| `:FudeReviewUnviewed` | Unmark current file as viewed (synced to GitHub in PR review mode; an open side panel updates immediately) |
| `:FudeOpenPRURL` | Open PR in browser |
| `:FudeCopyPRURL` | Copy PR URL to clipboard |
| `:FudeReviewReload` | Reload review data (GitHub API in PR review mode, git state + JSONL in local mode) |
| `:FudeReviewToggleCommentStyle` | Toggle comment display style (virtualText/inline) |
| `:FudeReviewToggleResolved` | Toggle visibility of resolved comments in the editor |
| `:FudeReviewToggleGitsigns` | Toggle gitsigns between the review base and HEAD |
| `:FudeReviewPanel` | Toggle review side panel (focus it when open, close it when focused) |
| `:FudeReviewToggleFileTree` | Toggle side panel files between flat list and tree |
| `:FudeReviewChat` | Toggle the AI chat panel (focus its input when open, close it when focused). Needs the `claude` command |
| `:FudeReviewChatAdd` | Append the current line / selection to the chat input as `<path>:L<start>-L<end>` plus a code fence (opens the panel when closed) |
| `:FudeReviewChatNew` | Discard this review target's claude session and conversation; the next question starts a new session (an answer in progress is stopped first) |
| `:FudeCreatePR` | Create draft PR from template. Picks the base branch first (default branch preselected, `<CR>` accepts it; gh-stack parent and `git log` ancestor branches listed right after it; picking a non-default base asks whether to create a stacked PR via `gh stack link`, which joins the base PR's stack or starts a new one; failed preflight checks abort creation, and a later link failure shows an error float with the PR URL and `q close | c copy | o open PR` without closing the PR; body `file://` images/videos are uploaded via `gh --attach`; a branch whose HEAD is not on the remote yet is pushed with `git push --set-upstream` first when `pr.push_before_create = true`, and a failed push shows the error in a float and keeps the input as a draft) |
| `:FudeEditPR` | Edit the current PR's title and body (supports `file://` attachments as well) |
| `:FudeEditReviewers` | Request or remove reviewers of the current PR in the same `<Tab>`-toggle picker as the overview's `C` → Reviewer (`<C-e>` re-requests) |
| `:FudeEditLabels` | Add or remove labels of the current PR in the same `<Tab>`-toggle picker as the overview's `C` → Label |
| `:FudeChangePRState` | Change the current PR's state from a picker that lists only the transitions available now (ready for review / convert to draft / close / reopen) |
| `:FudeReviewLocal [base]` | Start local (pre-PR) review mode against a base ref |
| `:FudeReviewLocalToggle [base]` | Toggle local review mode on/off |
| `:FudeReviewLocalScope [scope]` | Switch local review scope (`base` / `unpushed` / `uncommitted` / `commit`) |
| `:FudeReviewLocalBase [ref]` | Change the local review's base branch without restarting it (no argument: pick from `origin` branches, default branch first and the branches HEAD was built on (`(ancestor)`) right after it; `b` in the side panel does the same) |

### File opening position

Opening a file with the side panel, next/previous-file commands, or the
Telescope, snacks, or quickfix Enter action centers the first changed line only
when the file has no existing buffer. This also applies to the first file
opened after a scope switch, in both GitHub and local reviews.
Buffers registered by fude's quickfix list are also treated as new until their
first read; existing unloaded buffers outside this exception are not.
Leading context lines are skipped. For deletions, the cursor uses the
corresponding surviving boundary, clamped to the buffer.
Existing buffers outside this quickfix exception are not re-centered;
positions saved during the review (including scrolling) are restored. A
missing patch or hunk does not prevent opening the file. Comment and draft
jumps still go to their specified line.

## Configuration

```lua
require("fude").setup({
  -- Picker mode for changed files and review scope: "telescope", "quickfix", or "snacks"
  file_list_mode = "telescope",
  -- Diff filler character (nil to keep user's default)
  diff_filler_char = nil,
  -- Additional diffopt values applied during review ({} to apply none and keep your own diffopt)
  diffopt = { "linematch:0", "indent-heuristic", "followwrap" },
  -- Another diff viewer for the preview (nil keeps the built-in :diffthis view); see :h fude-diff-provider
  diff_provider = nil,
  signs = {
    comment = "#",
    comment_hl = "DiagnosticInfo",
    pending = "⏳ pending",
    pending_hl = "DiagnosticHint",
    viewed = "✓",
    viewed_hl = "DiagnosticOk",
    unviewed = "○",         -- Unreviewed files in the side panel
    unviewed_hl = "Comment",
    draft = "✎ draft",       -- Indicator for lines with an unsaved local draft
    draft_hl = "DiagnosticWarn",
  },
  float = {
    border = "single",
    -- Width/height as percentage of screen (1-100)
    width = 50,
    height = 50,
  },
  overview = {
    -- Width/height as percentage of screen (1-100)
    width = 80,
    height = 80,
    -- Right pane width as percentage of total overview width
    right_width = 30,
    keymaps = {
      -- Hide/show the right pane (false to leave it unmapped)
      toggle_right_pane = "S",
    },
  },
  -- Avatar images (snacks.nvim image support, curl, ImageMagick).
  -- `images = true` / `false` sets every place at once.
  images = {
    -- PR overview: author, reviewers (also the reviewer picker), assignees, PR comment authors
    overview = false,
    -- Comment authors in the comment viewer, reply/edit window and comment browser thread pane
    comment = false,
  },
  -- Flash highlight when navigating to a comment line (]c/[c)
  flash = {
    duration = 200, -- ms
    hl_group = "Visual",
  },
  -- Auto-open comment viewer when navigating to a comment line (]c/[c/FudeReviewListComments)
  auto_view_comment = true,
  -- Comment display style: "virtualText" or "inline"
  comment_style = "virtualText",
  -- Inline display options (used when comment_style = "inline")
  inline = {
    show_author = true,
    show_timestamp = true,
    hl_group = "Comment",
    author_hl = "Title",
    timestamp_hl = "NonText",
    border_hl = "DiagnosticInfo",
    -- Markdown syntax highlighting (requires tree-sitter markdown_inline)
    markdown_highlight = true,
    markdown_hl = {
      bold = "@markup.strong",
      italic = "@markup.italic",
      code = "@markup.raw",
      link = "@markup.link",
      link_url = "@markup.link.url",
    },
  },
  -- Format file paths for display in UI (comment browser, file list, etc.)
  -- Function receives repo-relative path, returns formatted string.
  -- nil = display repo-relative path as-is (default).
  format_path = nil,
  -- strftime format for timestamps (system timezone)
  date_format = "%Y/%m/%d %H:%M",
  -- Auto-reload review data from GitHub
  auto_reload = {
    enabled = false,       -- Disabled by default
    interval = 30,         -- Seconds (minimum 10)
    notify = false,        -- Notify after auto-reload (true to show)
  },
  -- Outdated comment display options
  outdated = {
    show = true,           -- Show outdated comments
    label = "[outdated]",  -- Label string for outdated comments
    hl_group = "Comment",  -- Highlight group for outdated label in comment browser
  },
  -- Resolved comment display options
  -- Threads resolved on GitHub ("Resolve conversation") are labeled in the
  -- comment browser, comment viewer, and virtual text with `label`. Inline
  -- comment boxes instead show a fixed "[resolved thread]" on the thread's
  -- head (oldest) comment only.
  -- :FudeReviewToggleResolved hides resolved comments' inline boxes at runtime;
  -- hidden ones fall back to the virtual text indicator (e.g. "[resolved] #1").
  -- Set show = false to hide all resolved labels. (The review-threads fetch
  -- is shared with outdated detection; it is skipped only when outdated.show
  -- is also false and no pending review exists.)
  resolved = {
    show = true,               -- Label resolved threads
    label = "[resolved]",      -- Label string (comment browser / viewer / virtual text)
    hl_group = "DiagnosticOk", -- Highlight group for resolved labels
  },
  -- Multi-line comment range display. A multi-line comment is shown on its
  -- last line; inline boxes are titled with the range (e.g. "Comment L20-L29").
  -- No background or sign column is used. Set a field to false to disable it.
  comment_range = {
    number_hl = "DiagnosticInfo",        -- Line number highlight on the range (needs 'number' or 'relativenumber')
    -- While the cursor is on the comment line:
    cursor_number_hl = "DiagnosticWarn", -- replaces number_hl on the range
    start_marker_hl = "DiagnosticHint",  -- "↓ comment L20-L29" at the end of the first line
  },
  -- Side panel options
  sidepanel = {
    width = 40,          -- Panel width in columns (left/right)
    height = 15,         -- Panel height in lines (top/bottom)
    position = "left",   -- "left", "right", "top", or "bottom"
    file_tree = "flat",  -- "flat" or "tree"
    icons = true,       -- Use nvim-web-devicons when available; false hides icons
    comment_icon = "\u{f41f}", -- Icon before each file's review thread count ("" bare number, false hides)
    nowait = true,      -- Panel keys run without waiting for longer mappings; false keeps those usable
    commit_message = {
      max_lines = 8,    -- Commit Message section rows before the rest is folded
    },
    keymaps = {
      select = "<CR>",           -- scope: switch / directory: fold / file: open
      toggle_reviewed = "<Tab>", -- Commit reviewed / other local scope switch / file viewed
      toggle_file_tree = "t",
      reload = "R",
      close = "q",
      next_entry = "j",          -- jump to next entry (directories, commit message rows)
      prev_entry = "k",          -- jump to previous selectable entry
      change_base = "b",         -- local review only: pick a new base branch
      toggle_commit_message = "m", -- expand/collapse a folded commit message
      copy_path = "y",           -- copy a file name / path, a commit hash / message, a branch, or the PR number / URL / title
      open_in_browser = "o",     -- GitHub review only: open the commit (Entire PR: the PR) on GitHub
      help = "?",                -- show configured panel keymaps
    },
  },
  -- Callback after review start completes (all data fetched)
  -- Receives: { pr_number, base_ref, head_ref, pr_url }
  on_review_start = nil,
  -- Callback once the PR overview data is ready (usually before on_review_start),
  -- e.g. to open the overview first: require("fude.overview").show()
  -- Receives: { pr_number, pr_url }
  on_overview_ready = nil,
  -- Local on-disk drafts for in-progress (unsubmitted) comment input
  drafts = {
    enabled = true,        -- Save/restore drafts when closing a dirty comment buffer
    retention_days = 30,   -- Prune drafts older than this on load (<=0 keeps forever)
  },
  pr = {
    push_before_create = false, -- Push an unpushed branch before :FudeCreatePR creates the PR
  },
  -- AI chat panel (:FudeReviewChat). Needs the claude CLI
  chat = {
    cmd = "claude",     -- Name or path of the claude command
    width = 60,         -- Panel width in columns (at most half the editor)
    position = "right", -- "right" or "left"
    -- Tools claude may use (claude's --allowedTools form). A list given here replaces this one
    allowed_tools = {
      "Read", "Grep", "Glob",
      "Bash(git diff:*)", "Bash(git log:*)", "Bash(git show:*)",
      "Bash(git status:*)", "Bash(git blame:*)",
      "Bash(gh pr view:*)", "Bash(gh pr diff:*)",
    },
    args = {},          -- Extra arguments appended to the claude command line
    keymaps = {         -- Normal mode, in the panel; set one to false to leave it unmapped
      submit = "<CR>",  -- Send the input (input pane)
      cancel = "<C-c>", -- Stop the answer in progress (both panes)
      close = "q",      -- Close the panel (both panes)
    },
  },
})
```

## Side panel file layout

Press `?` in the side panel to open a floating keymap reference, then `q` to
close only the help and return to the panel without moving its cursor or
changing directory folds. The `? Help` hint appears below the file list.
Both the hint and the reference honor `sidepanel.keymaps` overrides;
disabled mappings and mappings shadowed by an earlier action are omitted.
Set `sidepanel.keymaps.help` to change the help key, or `false` to hide the
hint and disable the mapping. Inside the help, `q` always closes it,
independently of the panel's close key.

Files are ordered as in the GitHub PR file tree: by path in byte order
(`CLAUDE.md` before `lua/`, `ui.lua` before `ui/`). Tree mode places each
directory where its first file appears, so flat and tree modes list files in
the same order.

The side panel uses fixed columns for the current file (`▶`), review state
(`✓` / `○`), and change status (`M` modified, `A` added, `D` deleted,
`R` renamed, `C` copied). Status letters use foreground colors from the
colorscheme: `DiagnosticWarn` for M, `DiagnosticOk` for A, `DiagnosticError`
for D, and `DiagnosticInfo` for R/C. Only fold indicators,
icons, and names are indented in tree mode.
Additions and deletions appear at the right edge in both flat and tree layouts,
and realign when the panel is resized. Column widths use every file in the
current scope, including hidden descendants, so folding does not shift other rows.
Long names are shortened with `…`;
the original path is still used when opening a file.

Review marks and colors are configurable with `signs.viewed`,
`signs.viewed_hl`, `signs.unviewed`, and `signs.unviewed_hl`.
Press `<CR>` on a directory to fold (`▸`) or expand (`▾`) it.
Each directory row, folded or expanded, shows the number of changed files below
it at any depth after its name (`lua/fude (3)`, in the `Comment` color). When the
row is too narrow, the name is shortened and the count is kept; when the count
would leave no room for the start of the name, the count is left out entirely.
Expanded directories do not show review marks. A collapsed directory containing
files shows the done mark only when every descendant file is reviewed;
otherwise it shows the undone mark. `j` / `k` also stop on directory rows.
Folds survive refreshes and flat/tree switches while the panel stays open.
File-to-file navigation (`]f` / `[f` in the example mappings) includes files
inside collapsed directories and expands their parents to reveal the target.
The unviewed settings apply to the side panel, not the file pickers.
File and folder icons use the optional nvim-web-devicons integration;
folders use open/closed icons to match their fold state.
Set `sidepanel.icons = false` to hide them; fold arrows remain visible.
A file with review threads shows their count right before its diff counts
(`<icon> 3`, the icon from `sidepanel.comment_icon`; a comment and its replies
count once), and a collapsed directory
shows the total of its files there. Set `sidepanel.comment_icon = false` to hide
the counts, or `""` to show only the number.
Press `y` on a file or directory to pick its file name, path relative to the
repository root, or absolute path and copy it. On a commit row in Review Scope,
`y` picks the full hash, short hash, subject (the first line of the message), or
full commit message instead. In local review, `y` on the Base branch or Unpushed
row picks that branch name (e.g. `master`, or `feat/x` for `origin/feat/x`).
On every line, the picker also offers the head branch, PR number, PR URL and
PR title after these, or alone on a line with nothing else to copy such as
Entire PR (local review offers only the reviewed branch).

While a single commit is the review scope, a Commit Message section between
Review Scope and Files shows the commit's full message, wrapped to the panel
width. Messages longer than `sidepanel.commit_message.max_lines` rows (default 8)
are folded into a `… N more lines` hint; press `m` to expand or collapse them.
`j` / `k` also stop on the message rows.

## AI chat panel

`:FudeReviewChat` opens a chat with Claude Code next to your review: a vertical
split at the editor edge (`chat.position`, `chat.width`) with the conversation
on top (read-only, markdown) and an input pane below. It works in both GitHub
and local review mode and needs the `claude` command (`chat.cmd`); without it
the three chat commands only show a warning and are not listed in
`:FudeCommandPalette`. The command toggles like `:FudeReviewPanel`: it opens the
panel, focuses its input when the panel is open but another window is focused,
and closes it when you are in one of its panes. The side panel and the chat
panel can be open together.

The chat commands put you in the input pane in insert mode (like the comment
inputs). Write your question, leave insert mode and press `<CR>`. The
question moves to the conversation, and the answer is appended as it streams
in; a spinner at the end of the conversation shows what claude is doing (for
example `Read lua/fude/foo.lua`). The conversation scrolls along while its
cursor is on the last line and stays where it is while you read earlier
output. Only one question is answered at a time.

| Key (normal mode) | Pane | Action |
|-------------------|------|--------|
| `<CR>` (`chat.keymaps.submit`) | input | Send the input |
| `<C-c>` (`chat.keymaps.cancel`) | both | Stop the answer in progress; what arrived stays, marked `*(interrupted)*` |
| `q` (`chat.keymaps.close`) | both | Close the panel |

- **Selections** - `:'<,'>FudeReviewChatAdd` (the current line without a range)
  appends `<path>:L<start>-L<end>` (`:L<line>` for one line) and
  the lines in a code fence tagged with the filetype to the input, opening the
  panel when needed. Existing input is kept. The path is relative to the root
  claude runs in (the review's root, not Neovim's current directory); a file
  outside it is written with its full path. Lines taken from the diff
  preview's base pane are written as `<path> (base version):L…`, an unnamed
  ordinary buffer as `[No Name]`, and other special buffers, named or not
  (side panel, comment browser, comment input, overview, terminal, …), are
  refused. Use `:FudeReviewChatAdd<CR>` (not `<cmd>`) in a visual-mode
  mapping so the range is passed.
- **One conversation per review target** - GitHub: repository + PR number;
  local review: worktree + branch (the unit [comment drafts](#comment-drafts)
  use; on a detached HEAD the unit is the review session itself, so that
  conversation is not continued after `:FudeReviewStop` and its file stays
  on disk). The first question starts a claude session (`--session-id`), later ones
  continue it (`--resume`), also after `:FudeReviewStop` or a Neovim restart.
  The conversation shown in the panel is stored by fude under
  `stdpath("state")/fude/chat/` and is never pruned; `:FudeReviewChatNew`
  discards the target's session and conversation. claude runs in the
  root of the review in progress — the repository root the GitHub review was
  started in, or the local review's worktree — whatever Neovim's current
  directory is. claude keeps its sessions per directory, so when you review
  the same target from another worktree or clone, the stored conversation is
  still shown but claude starts a new session there (the conversation says so).
- **What claude knows** - the PR number, URL and base/head branches (GitHub),
  or the branch (local review), are appended to its system prompt. What can
  change during a conversation is sent in front of every question instead:
  the base branch and the current scope in local review, and in a GitHub
  review the commit that is checked out while a commit scope is active
  (nothing for the whole PR). That line is not shown in the conversation. Diffs and files are not attached:
  claude reads them itself, or you paste lines with `:FudeReviewChatAdd`.
- **Closing and stopping** - closing the panel does not stop an answer (the
  cancel key does): it keeps running, is stored when it ends — a message tells
  you when it is ready — and is shown when you open the panel again. Unsent
  input is also kept while the panel is closed, however it was closed (the
  close key, `:q` in a pane, `:only`, …). An answer is
  stopped by `<C-c>`, when the review stops (`:FudeReviewStop`, a stack
  switch) — the panel closes then — and when Neovim exits; what had arrived
  is stored as an interrupted answer. `:FudeReviewChatNew` stops it too, but
  stores nothing of it. A question sent right after a stop starts once the
  stopped claude process has exited (one that has not after 3 seconds is
  killed).
- **Failures** - when claude fails, the error is shown after whatever text had
  arrived. A failure before claude opened the session (not logged in, command
  not found, …) stores nothing and puts your question back in the input pane.
  A failure after that (e.g. the turn limit) is stored with the question and
  the error, and the question is not put back: claude's session already holds
  it, so sending it again would ask twice. The error is followed by a line
  saying so — send your next question to continue. When the stored session no longer
  exists on claude's side, the question is sent once more in a new session
  and the conversation says so (the note is stored with the answer). Warnings
  claude prints while it answers successfully are not errors. When the
  conversation cannot be written to disk, a warning says so with every answer.
- **Windows** - the two panes keep their buffers (`'winfixbuf'`): you cannot
  open a file from a chat pane (`:edit` or another plugin's picker fails with
  E1513) — move to an editor window first. Files opened by fude from a pane
  (file pickers, the comment browser, next/previous file) open in an editor
  window. Moving a pane to another tabpage (`<C-w>T`) closes the panel. When the panes are the only windows left in their tabpage, an
  editor window opens beside them, as for the side panel.

### Tools and permissions

claude runs non-interactively (`claude -p`) in the repository root with
`--permission-mode dontAsk`, `--tools` limited to the built-in tools named in
`chat.allowed_tools`, `--allowedTools` set to that list, and — in a GitHub
review — `--setting-sources user` (see below). With the default
list that means `Read`, `Grep`, `Glob` and `Bash` restricted to
`git diff/log/show/status/blame` and `gh pr view/diff`: there is no `Edit` or
`Write` tool in the session.

The default is not strictly read-only, though. `git diff`, `git log`,
`git show` and `git blame` write their output to a file when given
`--output=<path>`, and the default list allows those commands with any
arguments. If claude follows an instruction hidden in a PR description or in
the diff it reads, a file on your machine can be overwritten. Such an
instruction can come from anywhere in what is under review — the PR
description, the diff, a `CLAUDE.md` of the checkout — so for a PR you do not
trust, use the setup without git (2). Two ways to close this:

```lua
-- 1. Refuse git commands containing --output. Checked with claude 2.1.332:
--    eight ways of writing --output= (plain, quoted, split by quotes or
--    escapes, built from a variable or a command substitution, …) were all
--    refused. The guarantee depends on claude's permission check.
chat = { args = { "--disallowedTools", "Bash(git *--output*)" } }

-- 2. Give claude no git at all (the most robust)
chat = {
  allowed_tools = { "Read", "Grep", "Glob", "Bash(gh pr view:*)", "Bash(gh pr diff:*)" },
}
```

**Settings files.** In a GitHub review the checkout is the pull request's, so
its `.claude/settings.json` is not yours: a PR could add hooks or
`permissions.allow` rules there that would take effect on your first question
(`claude -p` skips the workspace trust dialog). fude therefore passes
`--setting-sources user` in a GitHub review: the project's and the local
settings files (their hooks and allow rules) are not read. (Checked with
claude 2.1.332: `SessionStart` and `UserPromptSubmit` hooks of a project
`.claude/settings.json` did not run with that flag, and an MCP server
declared in the checkout's `.mcp.json` was not started with it — so the MCP
servers a PR brings along do not start in a GitHub review — while without
the flag it was. How the flag treats the project's `CLAUDE.md` was not
checked.) To read them again —
for repositories you trust — set the option yourself; fude then leaves it to
you:

```lua
chat = { args = { "--setting-sources", "user,project,local" } }
```

In a local review the code is your own, and the project's settings are read
as in any `claude` session there.

This is not a sandbox either. fude does not override your own Claude Code
configuration, so anything you allowed in your user `settings.json` (and, in a
local review, in the project's) — `permissions.allow` rules, MCP servers and
the MCP tools you allowed — still works in the chat. To close that too, pass
claude's own flags through `chat.args` (see `claude --help` for their exact
meaning in your version):

```lua
chat = {
  -- Ignore user/project/local settings files (and so their allow rules),
  -- and load no MCP server
  args = { "--restricted", "--strict-mcp-config" },
}
```

`--strict-mcp-config` alone only skips the MCP servers. A `--setting-sources`
given in `chat.args` replaces fude's own in every review mode, e.g.
`--setting-sources project,local` skips your user `settings.json` while
keeping the project's.

claude starts with your usual configuration (MCP servers, skills, plugins,
hooks, `CLAUDE.md`), so depending on your setup every question can be slow and
use many tokens before claude reads a single file. The flags above make it
lighter as a side effect; `args = { "--safe-mode" }` starts claude with those
customizations disabled while permissions keep working as usual, and
`args = { "--model", "sonnet" }` picks a faster model.

## Comment drafts

When you close a comment input with unsaved changes (`q` / `<Esc>`), fude.nvim
offers to **save the text as a local draft** instead of losing it — a 3-way
choice of *Save draft & close* / *Discard & close* / *Keep editing*. Drafts are
stored locally (not sent to GitHub) at `stdpath("state")/fude/drafts.json` and
restored the next time you open input for the same target, surviving PR switches
and Neovim restarts. They cover line/range comments, suggestions, PR-level
comments, replies, edits, and the `:FudeReviewSubmit` review body, keyed per
repo + PR + target so different locations and PRs never collide. Saving the
review body as a draft does not submit the review; it is restored on the next
`:FudeReviewSubmit`. In local review mode, drafts work for line/range comments,
suggestions, replies, and edits, keyed per worktree + branch instead of a PR so
they survive `:FudeReviewStop`. Lines with a saved draft show a `draft`
indicator in the diff (like `pending`); reply/edit drafts mark the targeted
comment's line. Drafts also appear in the comment browser
(`:FudeReviewListComments`) — existing entries gain a `✎draft` marker and new
drafts show as `[draft]` rows you can jump to. Disable with
`drafts.enabled = false`.

Cancelling `:FudeEditPR` with unsaved title/body changes offers the same 3-way
choice; the draft is stored per repo + PR and restored the next time you edit
that PR (removed after a successful update). `:FudeCreatePR` stores its draft in
the same file, keyed per repository + branch, together with the chosen base
branch, both when you cancel with *Save draft & close* and when creating the PR
fails (e.g. the branch is not pushed yet). The next `:FudeCreatePR` from that
branch, also after restarting Neovim, first asks whether to resume the draft
with its saved base (straight into the float), resume it with another base
(base picker first), or discard it and start a new PR; the draft is removed
once the PR is created. On a detached HEAD or with `drafts.enabled = false` it
is kept in memory for the current Neovim session instead. Pressing `q` on a
restored draft you have not edited offers Keep draft & close / Discard draft &
close / Keep editing, so a restored draft can be thrown away without editing it
first (this also applies to `:FudeEditPR` drafts).

## Local review mode (pre-PR)

`:FudeReviewLocal [base]` reviews your working tree **before a PR exists** —
typically to review AI-agent-generated code locally. No GitHub interaction
happens in this mode:

- Changed files come from the local git diff, plus untracked files. The diff
  base depends on the **scope** (switch with `:FudeReviewLocalScope`, or step
  through the scopes in the order below with `:FudeReviewScopeNext` /
  `:FudeReviewScopePrev`). The first three compare the working tree against a
  ref, so comments stay anchored:
  - `base` — merge-base with `base` (default: the remote default branch, else
    a local `main`/`master`): the whole branch diff, including committed work.
    Shown only on a branch that differs from its base ref. To compare against
    another branch (e.g. a release branch) mid-review, run
    `:FudeReviewLocalBase [ref]` or press `b` in the side panel; comments are
    kept and the new base is remembered on resume.
  - `unpushed` — the upstream tracking ref (`@{upstream}`): changes not yet
    pushed. Shown only when the branch has an upstream.
  - `uncommitted` — `HEAD`: only staged + unstaged working-tree changes. Always
    available.
  - `commit` — one entry per commit on the branch (`base..branch`; on the base
    branch itself the unpushed commits; in a remote-less repo the newest 100),
    showing that commit alone (`<sha>^` vs `<sha>`; a commit whose parent is
    not in the clone, as at a shallow clone's boundary, cannot be selected). It
    checks the commit out,
    so every switch needs a clean working tree (no staged/unstaged changes, no
    untracked or ignored file where the target would write, no unsaved
    buffers, no comment
    input with unsent text) — leaving it too, so
    an edit made on the checked-out commit is not carried onto the branch by a
    scope switch or `:FudeReviewLocalStop` — and leaves HEAD detached until you
    switch back; fude restores the branch on scope switch,
    `:FudeReviewLocalStop`, and quit. Quitting is the one exception: rather
    than leave HEAD detached it restores the branch anyway, letting git carry
    non-conflicting changes along and warning about it. Committing on the
    detached HEAD blocks every restore until a branch holds that commit
    (`git branch <name> <sha>`); the restore then proceeds on the next switch.
    Because the working tree is then a past snapshot rather than your work,
    comments are read-only in this scope: none are shown (no boxes, no
    per-file counts) and none can be created, including from the comment
    browser. If Neovim exits without restoring the branch (a crash), the next
    `:FudeReviewLocal` on that detached HEAD returns to the branch first.
  The side panel / picker lists only the scopes valid for the current git
  state, and the statusline shows the active one. When no base branch can be
  found (a fresh, remote-less repo), the session starts in `uncommitted`; in a
  repo with no commits, the diff base is the empty tree so staged and untracked
  files are all reviewable.
- Comments are stored in `.fude/reviews/<session-id>.jsonl` inside the
  worktree as an **append-only event log** (add `.fude/` to your
  `.gitignore`). `.fude/current.json` is a per-branch pointer map (so reviewing
  several branches in the same worktree keeps separate sessions), so the
  session survives Neovim restarts until `:FudeReviewStop`.
- The usual review UI works as-is: comments (`:FudeReviewComment`),
  suggestions, replies, edits, the comment browser, side panel, and diff
  preview. There is no submit step — comments are saved immediately.
- `:FudeReviewResolve` toggles a thread's resolved state (shown as a
  `[resolved]` badge).
- Viewed state works locally (`:FudeReviewViewed` / the configured
  `sidepanel.keymaps.toggle_reviewed` mapping / `<Tab>` in the picker),
  persisted in the JSONL instead of GitHub.
- Comment positions follow your edits via extmarks and are re-anchored in the
  JSONL on save. On reload, comments whose line drifted while the buffer was
  closed (e.g. an external agent edit) are re-anchored by matching their saved
  context. Comments whose file/line disappeared and can't be re-anchored are
  shown as `[outdated]` in the comment browser.

### AI agent integration

The JSONL file is the only contract: an agent reads the events and appends
its replies (`author_type: "agent"`, shown with an `[agent]` badge). Enable
`auto_reload` to pick up agent replies automatically:

```lua
require("fude").setup({ auto_reload = { enabled = true, interval = 15 } })
```

Each line of `.fude/reviews/<session-id>.jsonl` is one JSON event:

```jsonl
{"event":"session","session_id":"...","base_ref":"main","base_sha":"...","branch":"feat/x","worktree_root":"/path/to/repo","created_at":"..."}
{"event":"comment","id":"<uuid>","thread_id":"<uuid>","path":"lua/mod.lua","start_line":10,"end_line":12,"body":"...","author":"you","author_type":"human","created_at":"...","context":"..."}
{"event":"reply","id":"<uuid>","thread_id":"<root-id>","in_reply_to":"<root-id>","body":"...","author":"claude","author_type":"agent","created_at":"..."}
{"event":"resolve","id":"<uuid>","thread_id":"<root-id>","author":"you","created_at":"..."}
```

Other event kinds: `edit` (body replacement), `move` (line re-anchor),
`reopen`, `delete` (hides the comment; the log line remains as an audit
trail), and `viewed` (per-file viewed state). Every action event —
`comment`/`reply`/`edit`/`move`/`resolve`/`reopen`/`delete`/`viewed` —
carries `author_type` (`"human"` or `"agent"`, default `"human"`), so a
watcher can mechanically filter events by who wrote them; the `session`
header is metadata, not a user action, and has no `author_type`. Agents
should **append only** — never rewrite existing lines.

### Set up fude-watch for Claude Code

The `fude-watch` skill lets a resident Claude Code session watch local review
comments, make code changes for actionable requests, and reply to questions.
It uses Claude Code's Monitor and TaskStop tools; the two bundled shell
scripts require `bash`, `jq`, and `uuidgen` on `PATH`.

Choose the [English](contrib/skills/fude-watch/SKILL.md) or
[Japanese](contrib/skills/fude-watch/SKILL.ja.md) instructions. From the root
of the project you want to review, run the following commands, replacing
`/path/to/fude.nvim` with your local fude.nvim checkout or installation path:

```bash
fude_skill_dir=/path/to/fude.nvim/contrib/skills/fude-watch
mkdir -p .claude/skills/fude-watch

# Choose ONE: English or Japanese. Both are installed as SKILL.md.
cp "$fude_skill_dir/SKILL.md" .claude/skills/fude-watch/SKILL.md
# cp "$fude_skill_dir/SKILL.ja.md" .claude/skills/fude-watch/SKILL.md

# Both languages use the same helper scripts.
cp "$fude_skill_dir/fude-watch-filter.sh" "$fude_skill_dir/fude-watch-reply.sh" \
  .claude/skills/fude-watch/
```

For Japanese, use the commented-out `SKILL.ja.md` command instead of the
English command. The destination filename must be `SKILL.md` in either
case so Claude Code can discover the skill. These commands overwrite any
existing copies; preserve project-specific adjustments before copying again.
Add `.fude/` to the target project's `.gitignore` to keep review logs local.

1. In Neovim, run `:FudeReviewLocal main` (replace `main` with your base
   branch). Optionally use `:FudeReviewLocalScope uncommitted` to review only
   uncommitted changes. The `commit` scope does not allow comments.
2. Start Claude Code in the same repository and worktree, then ask it to
   "Use fude-watch to watch my local review comments". It also checks existing
   unresolved comments when starting.
3. In Neovim, use `:FudeReviewComment` on a line or selection, write a
   question or change request, and press `<CR>` in normal mode to save it.
   No GitHub review submission is needed.
4. Read replies with `:FudeReviewListComments`. Use `:FudeReviewReload` if
   needed, or enable `auto_reload` as shown above. Check the response and
   use `:FudeReviewResolve` on the thread's line when it is resolved.
5. Ask Claude Code to stop watching, then run `:FudeReviewStop` in Neovim.

Restart the watcher after switching branches, since each branch has its
own review session. To send a follow-up request, add a reply or a new
comment: edits to existing comment bodies do not trigger the watcher.

### Set up fude-guide for Claude Code

The `fude-guide` skill reads the PR description (or the commit messages when
there is no PR) and the branch diff, then adds local review comments that
start with `[guide 1/N]` on the changed lines. Read them from 1 to N to follow
the change in order, e.g. definitions, then their callers, then tests. The
bundled shell script requires `bash`, `jq`, and `uuidgen` on `PATH`; the skill
uses `gh` to read the PR.

Choose the [English](contrib/skills/fude-guide/SKILL.md) or
[Japanese](contrib/skills/fude-guide/SKILL.ja.md) instructions and install
them the same way as fude-watch:

```bash
fude_skill_dir=/path/to/fude.nvim/contrib/skills/fude-guide
mkdir -p .claude/skills/fude-guide

# Choose ONE: English or Japanese. Both are installed as SKILL.md.
cp "$fude_skill_dir/SKILL.md" .claude/skills/fude-guide/SKILL.md
# cp "$fude_skill_dir/SKILL.ja.md" .claude/skills/fude-guide/SKILL.md

cp "$fude_skill_dir/fude-guide-comment.sh" .claude/skills/fude-guide/
```

1. In Neovim, check out the branch to review and run `:FudeReviewLocal main`
   (replace `main` with the PR's base branch). The `commit` scope does not
   allow comments, so the skill refuses while it is active.
2. Start Claude Code in the same repository and worktree, then ask it to
   "Use fude-guide to add reading-order guide comments" (or the same request
   in your own language).
3. In Neovim, run `:FudeReviewReload` (or wait for `auto_reload`). The guide
   comments appear with an `[agent]` badge; `:FudeReviewListComments` lists
   them from the top in the order guide 1, 2, and so on.

Running the skill again first deletes the guide comments it wrote before,
so the guide is replaced. Comments and replies written by people stay. A
guide comment that someone replied to is also kept, since deleting it would
hide the reply; the skill tells you which ones it kept. A guide comment
without such a reply is deleted even if you edited or resolved it.

## Completion

Comment input windows and the body pane of `:FudeCreatePR` / `:FudeEditPR` support `@user`, `#issue/PR`, and `_commit` completion. PR body completion works without starting a review session; the title pane does not offer these candidates.

| Trigger | Completes | Source |
|---------|-----------|--------|
| `@` | GitHub collaborators | GitHub API (cached 5 min) |
| `#` | Issues and PRs (the 100 most recently updated, listed by number, newest first) | GitHub API (cached 5 min) |
| `_` | Commit hashes | Review cache, target PR, or local git (see below) |

Commit completion shows entries in `[n/m] <sha> <message> (<author>)` format, matching the scope picker display. Selecting a commit inserts its short SHA.

- Comment inputs use the review session's cached PR commits, with no additional API call.
- PR editing fetches the edited PR's commits asynchronously, independently of the active review.
- PR creation reads the selected base branch's `base..HEAD` range from local git, including unpushed commits. HEAD is captured when the editor opens. A remote-only base is retried as `origin/<base>`; without a base, the newest 100 commits are offered.

PR body caches belong to that editor and are discarded when it closes. Commit candidates are fetched on the first `_` request and retained while the editor is open; failed requests can be retried. The captured working directory keeps all three completion types on the same repository after `:cd`.

### blink.cmp

Add the provider to your blink.cmp config:

```lua
sources = {
  default = { "lsp", "path", "buffer", "snippets", "fude" },
  providers = {
    fude = {
      name = "fude",
      module = "fude.completion.blink",
      score_offset = 50,
      async = true,
    },
  },
},
```

### nvim-cmp

Register the source in your config:

```lua
require("cmp").register_source("fude", require("fude.completion.cmp").new())
```

Then add `{ name = "fude" }` to your nvim-cmp sources.

## Known Issues

- **nvim-cmp: `_commit` completion order** — nvim-cmp sorts candidates by its own algorithm, so `_commit` completion may not display in date-descending order as intended. blink.cmp preserves the intended order. ([#98](https://github.com/flexphere/fude.nvim/issues/98))

## Contributing

Bug reports, feature requests, and questions are welcome via issues. Pull requests from outside contributors are not accepted. See [CONTRIBUTING.md](./CONTRIBUTING.md) for details.

## License

MIT
