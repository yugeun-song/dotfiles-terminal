# dotfiles-terminal

Shell, prompt, terminal and debugger configuration: zsh, bash, kitty, tmux,
gdb, git, the status lines of Claude Code, Antigravity CLI and Codex, and
number-base helpers for the node, IEx, irb and LuaJIT REPLs.

- `README.md` covers the layout, how `install.sh` places each
  file (mirrored, seeded, managed block or included), and the checks.
  `docs/repl/` holds one page per REPL and one for `cnum`, with each helper
  call and what it prints.
- Check a change with `tests/run.sh`. It never touches the installed
  configuration, and a missing tool skips its check. `README.md` lists the
  suites.
- After a change to `install.sh`, `packages.sh`, `bootstrap.sh` or `distro.sh`,
  run `tests/distributions.sh`. After one to a status line or the watcher, run
  `tests/kitty.sh claude agy codex`.
- The three scripts report through `report.sh`. A step that failed MUST say
  `FAILED` and make the run exit 1, never end as a note under a success.
- This repository is for Linux only, WSL included. A feature that a distribution
  or an old version of its tool cannot have MUST say so or stay out there, and
  goes in the table under Premise in `README.md`.
- `tests/run.sh` names most files it checks one by one. Add a new file to
  each check there that should cover it.
- Keep each file as its formatter writes it, under the settings in
  `.editorconfig`; `README.md` names the formatters. Files from other
  projects stay byte for byte (`.editorconfig`, `THIRD-PARTY-NOTICES`).
- A change to a REPL helper (`irb/irbrc`, `iex/iex.exs`, `node/repl.js`,
  `luajit/repl.lua`, `cnum/cnum.rkt`) needs the same change in its page
  under `docs/repl/`. `tests/repl.sh` runs every row of those pages, so a
  page that falls behind the code fails the checks.
- `claude/statusline-command.sh` is the Claude Code status line. Edit it here,
  never the copy in `~/.claude`.
- `claude/settings.json`, `agy/settings.json`, `codex/config.toml` and
  `opencode/cli.json` are public.
  NEVER add a credential, a path of one machine, or a key that ai-global-config
  sets. `README.md` lists what stays out, and `tests/settings.sh` checks it.
- `agy/statusline-command.sh` and `codex/statusline.py` show the same line in
  Antigravity CLI and Codex. They only translate the input and call the
  installed Claude Code script, so a change of layout or colour belongs in
  `claude/statusline-command.sh`.
- `opencode/plugins/terminal-status/tui.tsx` shows the same values in OpenCode, drawn
  by OpenCode itself, so a change to the status line does not reach it. Take its
  colours from `context.theme` only.
- Read `docs/status-line-colors.md` before changing a colour of the status lines.
  They must stay readable in every terminal theme, so never add a colour value or
  a case for one theme.
- This repository is public. NEVER commit a credential, personal data, or a value
  of one machine or person: a host name, a path under a home directory, an account
  name, a history or session file. Read the whole diff for these before a commit.
- `packages.txt` holds only names from official repositories, one a line, because
  dotfiles-desktop reads it too. Other distributions' names go in
  `packages-names.txt`.
- `docs/dependencies.md` lists every dependency with its license. Update it with
  `packages.txt`, and follow its last section before copying anything from another
  project.
- Arch is not the only target. Name no path, package or server that only one
  distribution has without a fallback for the others.
- Test a change by running the real program on a temporary home, not only its
  syntax check: kitty with its own `KITTY_CONFIG_DIRECTORY`, a shell with its own
  `HOME`, another distribution in a container.
- Files are copied, never linked, so a change takes effect only after
  `./install.sh` runs again. No file is installed by both this repository
  and dotfiles-desktop.
