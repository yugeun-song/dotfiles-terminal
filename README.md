# dotfiles-terminal

Shell, prompt, terminal and debugger configuration: zsh, bash, kitty, Ghostty, tmux,
gdb, git, the settings and status lines of Claude Code, Antigravity CLI, Codex and OpenCode,
and number-base helpers for the node, IEx, irb and LuaJIT REPLs. The desktop (Hyprland, the bar, the session) lives in
[dotfiles-desktop](https://github.com/yugeun-song/dotfiles-desktop); no file
is installed by both.

## Premise

Linux only: a recognised distribution with GNU coreutils, zsh with Oh My Zsh,
powerlevel10k and its two plugins, kitty, nvim and git. In WSL everything but
kitty, whose place Windows Terminal takes. `distro.sh` tells the
distribution from `os-release` (`ID`, then `ID_LIKE` for a derivative).

| Family | Packages | Tested |
| --- | --- | --- |
| Arch | installed | daily use |
| Debian/Ubuntu, Fedora/RHEL, openSUSE | installed | `tests/distributions.sh`, in containers |
| Alpine | named, with the command | the same |
| any of these in WSL | installed, less what Windows provides | the same on Ubuntu, with a stand-in for WSL's kernel and PATH; not on Windows itself |
| Void, Gentoo | named, with the command | no |

What differs from one to the next:

| Feature | Where | What happens |
| --- | --- | --- |
| kitty, its theme watcher, search and ssh | WSL | not installed; the status lines read the terminal's colours as each tool starts |
| Nerd Font | all but Arch | no package; install it by hand, in WSL into Windows |
| yanks to the clipboard | WSL, ssh | the terminal sets it (OSC 52) |
| Windows' programs on PATH | WSL | come after Linux' and yours |
| `lastcore` | where systemd-coredump is not installed (Debian, Ubuntu, WSL) or not there (Alpine) | says what is missing |
| `perfstat` | Ubuntu, WSL | says which package has perf for the kernel |
| the dynamic linker's log of `debugmax` | Alpine | none: it is glibc's |
| kitty's cursor trail | kitty before 0.37 (Debian, Ubuntu, RHEL) | none |
| Ghostty | 1.4 or later | installed on Arch outside WSL; elsewhere the files are copied if a supported version is present |
| fastfetch's configuration | all but Arch | not installed: it paints Arch's logo |
| CapsLock in the prompt | WSL, containers | no segment: there is no LED to read |

`install.sh` checks the premise first and writes nothing when it is not met, an
unrecognised distribution included. Within it, the files adapt: fzf's two
scripts come from the distribution's files, or from `fzf --zsh` where those
are incomplete; pwndbg from `~/pwndbg` or `/usr/share/pwndbg`. The closing doctor
line names the optional tools that are missing; each feature does without its
tool. [docs/dependencies.md](docs/dependencies.md) lists what is needed, what is
optional, and every license.

## Layout

```text
zsh/          zshrc, zshenv, zprofile, p10k.zsh (the prompt), config/caps-lock.zsh
bash/         bashrc, for rescue shells and containers
shell/        path.sh (PATH order), man.sh, ssh.sh (ssh in kitty), palette.sh, debug.sh, history.sh, for both shells
bin/          el: eza's long listing as a script sudo can run
cnum/         cnum.rkt: a calculator in Racket with C's syntax and C's numbers
kitty/        kitty.conf, ssh.conf, the spaceduck palette, the search kitten, the palette watcher
ghostty/      config.ghostty and the cursor trail shader
claude/       Claude Code: settings.json, the spaceduck theme, the status line
agy/          Antigravity CLI: settings.json, the same status line
codex/        Codex: config.toml, the same status line and the items of its own
opencode/     OpenCode: cli.json, a plugin that shows the same values in its footer and sidebar
settings.py   adds those settings to the files of the four tools
tmux/ npm/ fastfetch/ yazi/ git/ gdb/ node/ iex/ irb/ luajit/
docs/         status-line-colors.md, dependencies.md, repl/ (each case replayed by tests/repl.sh)
install.sh    places the files (below)
bootstrap.sh  clones what is not a file here, sets the login shell
packages.txt  what install.sh installs first (packages.sh); packages-names.txt: its names elsewhere
distro.sh     tells the distribution, for both
report.sh     how the three scripts report
tests/        run.sh runs them all but the two that need a login or a network (Checks)
```

## Install

```sh
./install.sh            # new machine: installs the packages, then asks for bootstrap.sh
./bootstrap.sh          # once: Oh My Zsh and the rest, the nvim config, zsh as login shell
./install.sh            # places the files; from then on it also updates them
./install.sh --offline  # the same with this checkout as it is
./install.sh --check    # what is behind or conflicting; writes nothing
./install.sh --force    # overwrite conflicts without asking
```

One script installs and updates. Run again, it first fast-forwards this checkout to
its upstream and goes on as the newer version. With changes or commits of your own
here, or without a network, it says so and installs what is here. `bootstrap.sh`, run
again, updates Oh My Zsh, its theme and plugins, and the nvim configuration.

`install.sh` then installs what `packages.txt` names and the system lacks
(`packages.sh`, from the official
repositories, with pacman, apt, dnf or zypper, in a terminal), since that is what
meets the premise. It never reinstalls or upgrades anything, names what no enabled
repository has, and installs nothing on an image-based system (Fedora Atomic,
openSUSE MicroOS, SteamOS). dotfiles-desktop's `install.sh` runs this one as well.

Each step ends in one line with its status, as in systemd's boot log, and what it
did below it: `+` written, `-` removed, `!` worth a look, `✗` failed.

| Status | Meaning |
| --- | --- |
| `OK` | done, or already so |
| `TODO` | left to you, with the command where there is one |
| `WARN` | done, but look at it |
| `SKIP` | not done, and nothing needs it |
| `FAILED` | not done; the run goes on where it can, and exits 1 |

The last line sums up, and says that everything is in place only when it is.
Colour is for a terminal, unless `NO_COLOR` is set. `bootstrap.sh` sets the login
shell with `chsh`, or `usermod` where `chsh` is missing (Fedora and RHEL ship
it in `util-linux-user`).

Files are copied, never linked. **Mirrored** files are overwritten on every
run: the shell files into `~`, `bin/el` and `cnum` into `~/.local/bin`, the
Claude Code status line into `~/.claude`, the rest under
`$XDG_CONFIG_HOME` (default `~/.config`). A mirrored directory loses the files
the repository dropped and keeps the ones it never had (kitty's
`current-theme.conf`, say). `zsh/p10k.zsh` is **seeded**: copied once, since
`p10k configure` rewrites it; copy a change back here to keep it. The init
file gdb reads gets a **managed block** at its top (pwndbg's location and
`presets.py`), with a `.bak-STAMP` of the previous file. `git/gitconfig` is
**included** from the global git config by its absolute path, so a moved
checkout needs `install.sh` again. rdoc files the irb helpers' documentation
in ri's home store (`~/.local/share/rdoc`), beside whatever is there.

A target holding content this repository did not install (another tool's
edit, or a file that was there first) is a **conflict**: the diff is shown,
line-numbered, and the answer decides: `y` overwrites, `n` keeps the file and
stops there, `a` overwrites it and every later conflict. Without a terminal
to ask on, the install stops; `--force` answers `a` up front. Ours means: the
same as the repository, any version committed here, or what the last run
recorded in `~/.local/state/dotfiles-terminal/installed`.

The install also stops, before writing anything, when the premise is not met,
when `ZDOTDIR` would make zsh ignore `~/.zshrc`, when `XDG_CONFIG_HOME` differs
between this shell and the systemd user manager, or when
`KITTY_CONFIG_DIRECTORY` points elsewhere. Exit status: 0 everything applied
and current, 1 stopped or a step left undone (named in the summary), 2 usage.

`sudo el` needs a root-owned copy in sudo's `secure_path`; the script never
runs sudo, so it prints the command, and exits 1, while that copy is missing
or stale:

```sh
sudo install -m 0755 -o root -g root bin/el /usr/local/bin/el
```

RHEL's default `secure_path` lacks `/usr/local/bin`; there, add it or call
`sudo /usr/local/bin/el`. As root, `el` runs only the system's eza.

## Ghostty

Run `./install.sh --offline` and open a new Ghostty window. If Ghostty already
created a template, review the diff and answer `y` to replace it. The kitty
configuration stays as it is.

Use CaskaydiaCove Nerd Font Mono (Regular, Italic, SemiBold and SemiBold Italic)
and Pretendard Regular for Hangul. Both terminals use 11 pt, 90% cell width
and the spaceduck colours. Ghostty uses linear blending and adds one pixel
to the row height. At 96 dpi a 2540 × 1383 px window fits 310 × 73 cells
of 8 × 18 px, with 30 px on each side, 34 above and 35 below. Ghostty takes
whole points for padding, so 22 pt replaces kitty's 21.75 pt. Both centre
the grid. Rounding and glyph placement can differ at other sizes.

In Ghostty, zsh keeps Powerlevel10k's instant prompt visible while it draws
the first interactive prompt using synchronized output. The shader skips
trails for cursor moves that start in the first 250 ms. Neither change
delays keyboard input.

At 150% scale, `ghostty --gtk-single-instance=false --adjust-cell-height=0 --adjust-cursor-height=0`
keeps the native 12 × 26 px cells. The correction does not switch automatically
when a window moves between monitors.

The cursor trail uses a critically damped spring with a trail size of 0.8.
The animation length falls from 150 ms to 65 ms as the jump grows from
2 to 24 cells. Short horizontal moves use 40 ms. Each corner drops its
velocity when it points away from the new destination. Ghostty draws the
cursor at its destination immediately; the shader animates only the trail.
The shader samples each trail pixel 16 times to smooth diagonal edges and
converts the cursor colour to linear RGB before blending.
The cursor is steady by default. Applications can still select a blinking style.
The trail stops when the input method hides the bar cursor. It also skips
forward moves of up to three cells on the same row for a wide character
followed by a space.

Ghostty has no shader API for keeping the trail between frames. The shader
stores it in the unused end of a buffer of Ghostty's OpenGL renderer.
This was tested with Ghostty 1.4.0 and may stop working with a later version. If
colours look wrong after an update, set `custom-shader =`. Where the buffer has no
room, each move starts a new, shorter trail. The shader redraws while the window
is focused; the same setting saves that power.

`Ctrl+Tab` and `Ctrl+Shift+Tab` switch terminal tabs. `Ctrl+F` opens Ghostty's
search. The ssh and search kittens, Neovim scrollback pager and live palette
watcher belong to kitty.

`Ctrl+Enter` goes to the program in the terminal instead of toggling Ghostty's
fullscreen, so a slip from `Super+Enter` does not resize the window.

## Shell notes

- `shell/path.sh` (from `zshenv`, `bashrc`, and `zprofile` again after a
  login shell's `/etc/profile`) puts `~/.local/bin`, `~/.cargo/bin`,
  `~/.elan/bin` and `~/.ghcup/bin` last in PATH, so the distribution's
  binaries win over user-installed duplicates; `~/.cargo/env` and
  `~/.ghcup/env` prepend and are not sourced. It drops empty entries (the
  current directory). Debian's and Ubuntu's `~/.profile` puts `~/.local/bin`
  in front again after reading `bashrc`, so a login bash there keeps it first.
- `bashrc` reads `/etc/bashrc` where it exists: Fedora and RHEL leave their
  system bashrc to the user's file.
- Both shells source the `~/.config/profile.d/*.sh` files this user owns and
  others cannot write; `node/node.sh` and `luajit/luajit.sh` go there.
- History holds 500000 entries in both shells; bash appends, so concurrent
  sessions do not overwrite each other. A line that carries a secret is never
  saved: an assignment to a name like `*_TOKEN`, `password` or `API_KEY`, an
  `Authorization:` header, and in zsh a URL with a password in it; a leading
  space keeps any line out.
- REPL, database-shell and pager histories (node, python, psql, sqlite,
  mysql, redis-cli, less, rdbg) live in `$XDG_RUNTIME_DIR` (`shell/history.sh`, read
  by `zshenv` and `bashrc`; irb's through `~/.irbrc`), so they last the session; what is already in `~/.node_repl_history`,
  `~/.python_history`, `~/.irb_history` or `~/.local/state/lesshst` stays until removed.
- `el` is `eza --icons -al`. Root runs only root-owned files: it reads nothing
  from the invoking user's home, except `~/.dircolors` when that is a regular
  file owned by the user running it. An eza that fails to start is passed
  over for `/usr/local/bin/eza` or `/usr/bin/eza`, then `ls -lAh`.
- Vi-mode yanks in zsh also reach the first clipboard that works: wl-copy,
  xclip, xsel, tmux, or OSC 52 on a terminal known to accept it.
- `caps-lock.zsh` adds a CAPS LOCK segment to the right prompt, polling
  `/sys/class/leds/*::capslock/brightness` every 200 ms
  (`CAPSLOCK_LED_PATHS`, `CAPSLOCK_POLL_CS`); without LED nodes or p10k it
  stays off.
- `shell/debug.sh` (both shells) holds the debugging helpers: `debugmax`,
  `straceall`, `ltraceall`, `lddebug`, `perfstat`, `norand`, `lastcore`,
  `elfinfo` (`debughelp` lists them). It keeps cores on (`ulimit -c
  unlimited`) for what runs from a terminal and points `DEBUGINFOD_URLS` at
  the servers the distribution lists in `/etc/debuginfod`. It replaces `~/.config/debug-max/debug-max.sh`, which no
  repository owned; `install.sh` removes that copy.
- kitty's scrollback pager (ctrl+shift+h, ctrl+shift+g) is nvim on a file in
  nvim's private temporary directory, removed when it exits, and without
  shada, so nothing searched or yanked there reaches nvim's history file.
- Inside kitty, interactive `ssh` runs kitty's ssh kitten (remote shell
  integration, `kitten`, terminfo); `command ssh` bypasses it. `kitty/ssh.conf`
  turns connection sharing off and sends loopback hosts (kbuildlab's guests
  cannot unpack the kitten's archive) to plain ssh as `xterm-256color`.

## AI tool settings

`claude/settings.json`, `agy/settings.json`, `codex/config.toml` and
`opencode/cli.json` hold the settings of Claude Code, Antigravity CLI, Codex and
OpenCode that are worth having on every machine. The tools write to their settings files themselves, so `install.sh` only
adds the keys a file lacks and never changes a value that is there; it names the
ones that differ. To take a value from here, remove that key from the tool's file
and run `./install.sh`. The previous file stays as `.bak-STAMP`.

These stay out, and `tests/settings.sh` fails when one gets in:

- Credentials, tokens and anything else that must not be public.
- What holds on one machine only: paths under a home directory, trusted projects,
  approved commands, plugins and hooks installed from a local directory.
- What [ai-global-config](https://github.com/yugeun-song/ai-global-config) sets:
  the approval settings, `includeGitInstructions` and the global instructions.

TOML needs Python's tomlkit (`python-tomlkit` on Arch, `python3-tomlkit` on
Debian and Fedora); without it, `install.sh` leaves Codex's file alone.

## Claude Code status line

`claude/statusline-command.sh` prints the line Claude Code shows below its
input box, laid out as Neovim's lualine. The parts up to the pull request
have Nerd Font icons, left out here, and the line is broken to fit this page:

```text
 Opus 5.5 > main 1 2 > ~/dotfiles-terminal ╱ status line design
    context ━━──────── 18% used, 184k of 1M tokens ╱ 5-hour limit ━───────── 9% used, resets in 3h 54m
        ╱ weekly limit ━━━━━━━━── 79% used, resets in 2d 0h < effort medium
```

`install.sh` copies the script and `statusline-colors.sh` to `~/.claude`, and
`claude/settings.json` holds the `statusLine` key that turns it on.
`refreshInterval` runs the script every 2 seconds, so a change in the working
tree shows without a message to Claude. Keep it above `git_timeout` in the
script.

To turn the status line off, give `statusLine` the command `true`, which
prints nothing; a key that is gone comes back with the next `./install.sh`. To change it, edit the script
here, not the installed copy, and run `./install.sh`.

- At the left: the model; in a git repository the branch and, each with its
  icon and count, the commits behind (arrow down) and ahead (arrow up),
  stashes (tray), conflicts (warning sign), staged (plus), unstaged (pencil)
  and untracked files (question mark); the directory; an open pull request
  with its review state; and the session's name, once it has one: a title
  Claude Code gives it, or the name from `/rename` or `--name`.
- At the right, in words:
  - `context`: how full the conversation's context is, in tokens out of the
    model's capacity.
  - `5-hour limit` and `weekly limit`: how much of the plan's allowance is
    used, and when the count starts again.
  - `effort`: the reasoning effort, with `fast` in fast mode.
- The bar before a percentage shows the same value. It shortens to keep the line
  whole (`bar_width` and `narrow_bar_width` in the script).
- A percentage and its bar turn red at 80% (`alert_percent` in the script).
- A terminal too narrow for one line gets two. Where even that is not enough,
  the parent directories and the details after each percentage go, and last the
  bars.
- The git part changes colour as the prompt does: green when nothing tracked
  has changed, the theme's third colour (yellow in most, purple in spaceduck)
  with staged or unstaged changes. Conflicts turn it red.
- The script uses only the terminal's own colours and has no theme of its own.
  Each part has a role, and the script gives the roles colours that can be read on
  the background and told apart, whatever the theme.
  [docs/status-line-colors.md](docs/status-line-colors.md) explains how, and what
  to keep in mind when changing a colour. In kitty the line follows a new theme at
  once; in other terminals, at the tool's next start.
- Only the model, the git part and the reasoning effort have a background.
  Elsewhere each part has text of its own colour, bold where the value is.
- Claude Code leaves out what it does not know, and so does the status line.
  The limits appear after a session's first response, and only with a
  claude.ai subscription, not with an API key.
- The script needs `jq` and bash 5. The icons need a Nerd Font in the terminal;
  without one they show as boxes.

`tests/statusline.sh` runs the script on sample input. The
[Claude Code documentation](https://code.claude.com/docs/en/statusline) lists
every field the script can read.

## Antigravity CLI status line

`agy/statusline-command.sh` shows the Claude Code status line in Antigravity
CLI (`agy`). It rewrites the JSON `agy` sends as the JSON Claude Code sends and
runs `~/.claude/statusline-command.sh` on it, so a change to that script shows
in both. `install.sh` copies it to `~/.gemini/antigravity-cli/`, and
`agy/settings.json` turns it on.

- A second line names the mode (`accept edits`, `auto` or `plan`), because a
  custom status line replaces the one where `agy` shows it.
- The limits are those of the model's group: one for Gemini models, one for
  the others.
- `agy` runs the script when its own state changes, not on a timer, so a
  change in the working tree shows at the next such change.
- `context` counts against the model's capacity. The percentage in `agy`'s
  `/context` counts against the size at which it compacts the conversation, so
  it is higher.

The [Antigravity CLI documentation](https://antigravity.google/docs/cli/statusline)
lists every field.

## Codex status line

`codex/statusline.py` shows the Claude Code status line in Codex, with a second
line for the items chosen in Codex's `/statusline` that the first one does not
show, such as the permissions, the run state and the host. Codex draws a custom
footer only from an MCP server, so the script is one: it runs
`~/.claude/statusline-command.sh` and answers with its text and colours.
`install.sh` copies it to `~/.codex/`, and `codex/config.toml` registers and
selects it.

- `/statusline`, then **Choose a status line provider**, switches between this
  and Codex's own footer. Choosing it again also restarts it after an error.
- Codex reads it about once a second. The git items on the second line are up
  to 5 seconds old, and the pull request, which `gh` looks up, up to 5 minutes.
- Codex does not tell the script how wide the terminal is, so a narrow one
  breaks the line between its parts instead of leaving out details.
- Codex does not pass on `task-progress`, so that item never shows.

The [guide that comes with Codex](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/skills/src/assets/samples/create-statusline/SKILL.md)
describes what the server receives and may answer.

## OpenCode

`opencode/plugins/terminal-status/` adds the values of the Claude Code status
line to OpenCode's own footer and sidebar. `install.sh` copies the plugin to
`~/.config/opencode/plugins/`, where OpenCode finds it, and
`opencode/cli.json` selects the theme `system` and turns off the context section that
the plugin's own replaces.

`Ctrl+G` opens the prompt in the same terminal with `$VISUAL` or `$EDITOR`
(Neovim in this repository's zsh setup). Save and quit with `:wq` to return the
draft to OpenCode. `Ctrl+X`, then `E`, also opens the editor. `Home` and
`Alt+Home` still jump to the first message.

`Alt+Tab` and `Alt+Shift+Tab` switch between OpenCode session tabs when the
desktop passes those keys through. `Alt+Down` and `Alt+Up` also work. In kitty,
`Ctrl+Tab` and `Ctrl+Shift+Tab` still switch kitty's own tabs.

```text
 ~/dotfiles-terminal:main   +1 ~2  5-hour 9%  weekly 79%  ━━────────  184K (18%)  ctrl+p commands
```

- The files added (`+`), changed (`~`) and deleted (`-`) are up to 5 seconds old, or
  older in a repository where git is slow.
- The sidebar shows the selected model and its reasoning variant when set. OpenCode
  already shows the session title, working directory and branch.
- The 5-hour and weekly limits show with Claude Agent and with OpenAI models on a
  ChatGPT plan, once a response reports them. The plugin reads Codex's HTTP
  headers or WebSocket updates from the current session and omits expired windows.
- When an OpenAI OAuth connection reports no limits, the TUI can query the signed-in
  local Codex CLI once a minute through its read-only App Server rate-limit method.
  OpenCode labels those values `local Codex` because that login may use another
  account. Set `codexFallback` to `false` in the plugin's `cli.json` options to turn
  off the local lookup.
- On a wide terminal the footer adds short limit bars, then the time to reset.
  The sidebar puts each limit's reset time above its full bar.
- Nerd Font icons mark the model, reasoning effort, context, limits and file counts.
  The example leaves them out. To use text alone, add
  `{"package":"./plugins/terminal-status","options":{"icons":false}}`
  to `plugins` in `cli.json`.
- A narrow terminal leaves out the 5-hour limit, then the weekly one, then the bar.
- At 80% or more, the limit's number and bar, or the context bar, turn red.
- The colours are the terminal's. In kitty all of OpenCode follows a new theme within
  about a second; in other terminals, when the window gets the focus.
- It needs OpenCode 2 and was tested with 2.6.7.

## Git

`git/gitconfig` carries no identity; set `user.name` and `user.email` by hand
in `~/.gitconfig`. GitHub credentials come only from `gh auth git-credential`.

## gdb

`presets.py` decides inside gdb what it loads, so the terminal, kbuildlab,
nvim and VS Code get the same rule:

- **stock**: pwndbg, or plain gdb with one line saying why when its
  `gdbinit.py` or virtualenv is missing (pwndbg's own loader would end gdb),
  or when an IDE such as Visual Studio or VS Code runs gdb through the MI
  interpreter, where pwndbg ends gdb while it loads.
- **linux_kernel**: stock plus `debug-max.gdb` (limits lifted, history kept,
  `maxfork`, `logon`, `syscatch`), when `GDBTOOLS_AUTO` is set or a Linux
  Kernel image or module is loaded (`.gnu.linkonce.this_module`, or
  `.init.text` with `__ksymtab` or `__param`).
- `GDB_PRESET=stock|linux_kernel` overrides; `gdb -nx` reads no init file.
- History goes to one file, `~/.local/state/gdb/history` (`XDG_STATE_HOME`),
  not to `.gdb_history` in whatever directory gdb started in, where a commit
  could carry it; `GDBHISTFILE` still names another.

pwndbg sets `auto-load safe-path` to `/`, which would run any `.gdbinit` in
the working directory and any `*-gdb.py` beside a loaded file; `presets.py`
puts back the value in force before it. `kbuildlab attach` adds the kernel
tree with `-iex`, which gdb runs after the init file, so `lx-*` still loads
there. pwndbg is sourced before anything imports gdb's Python package, so an
Arch cross gdb whose package lags gdb-common still starts it.

## node, IEx, irb and LuaJIT

`bin`, `oct`, `dec` and `hex` return their number, so they nest in arithmetic,
and the result line shows the statement's value once, in the base called
last. Numbers follow C on x86-64 Linux (GCC, LP64): with no type a value is a
`u64`, and a type after it converts as a cast does, `hex(x, u16)`, or a C
name such as `"unsigned long"`: `u8` to `u64`, `s8` to `s64`, `f32`, `f64`,
and `big` for no width. IEx and irb take an option with a colon only,
`hex(x, :u16)`. Those names are functions too, beside `cast(type, x)` and
`sizeof`. In irb and LuaJIT a converted value keeps its type and computes by
C's rules (promotion, wrapping, truncating division); IEx and node cannot
change their operators, so there it is a plain number, cut where it was
converted. `byte`, `kb`, `mb`, `gb` and `tb` convert sizes in steps of 1024:
`gb(x)` from bytes, `gb(512, mb)`, `mb_to_gb(512)`.

`cnum` is a calculator of its own, written in Racket (it needs `racket`): the
same helpers under C's own syntax, where `-7 / 2` is -3, `(unsigned char)300`
is a cast, `1u` and `1.5f` are typed constants, and `f(a, b) = a * b` defines
a function. `cnum` starts a prompt and `cnum 'hex(4, gb)'` answers at once.

[docs/repl](docs/repl/overview.md) has the whole toolbox, one page per REPL and
one for cnum, with each call and what it prints; look there for what you
need. `tests/repl.sh` runs every row of those pages.

A node or LuaJIT number is exact up to 2^53 and its bit operations are
32-bit; BigInt and `ULL` literals carry 64 bits. LuaJIT shows a value only
for `=expression` and has no `big`. In both, the helpers exist only in an
interactive REPL, never under `-e`, a script or a worker; `LUA_INIT` reaches
every `lua` as well and does nothing there. A project's own `.iex.exs`
replaces this one unless it calls `import_file("~/.iex.exs")`. In irb they
belong to the top-level object only, the completion dialog, `show_doc` and
`ri` show their documentation, and irb also runs a `.irbrc` in the directory
it starts in, after this one.

## Checks

```sh
tests/run.sh                       # everything below that needs no network or login
tests/kitty.sh claude agy codex    # the real tools' status lines, under six themes
tests/distributions.sh [IMAGE...]  # a first install on other distributions
tests/kitty_themes.py --show gruvbox  # the status line in each theme of that name
```

Each file is kept as its formatter writes it, under `.editorconfig`, so
formatting from the editor changes nothing: shfmt, stylua, oxfmt, rubocop,
ruff, taplo, `mix format` and rumdl. A formatter that is not installed is
skipped; the zsh files have none and are only parsed.

`tests/run.sh` runs shellcheck, the syntax checks, the formatters and these suites:

| Suite | Checks |
| --- | --- |
| `private.sh` | no key, and nothing of this user or machine, in the files or in unpushed commits |
| `path.sh`, `history.sh`, `ssh.sh`, `fzf.sh` | the shell files |
| `repl.sh` | every example in `docs/repl/` |
| `statusline.sh` | the three status lines, on sample input and hostile palettes |
| `kitty_themes.py` | the status line in every theme of kitty's collection |
| `kitty.sh` | a hidden kitty whose theme changes: the colours follow |
| `settings.sh` | the AI tool settings: nothing private, and only added |
| `configs.sh` | the installed programs read their configuration here without a complaint, however old they are |
| `packages.sh`, `bootstrap.sh`, `install.sh` | the installers: failures reported as such, updates, WSL |

`tests/kitty.sh` with the names of tools starts the installed ones with your login
and sends no message. `tests/distributions.sh` needs podman or docker, a network and
5 to 15 minutes; it runs the steps under Install as an ordinary user and then
`tests/run.sh`, on Arch, Ubuntu, Ubuntu as in WSL, Debian, Fedora, Rocky, openSUSE
and Alpine.

The installer suite never touches the real HOME: each case runs on its own
temporary home and a copy of this checkout, with stand-ins for systemctl,
gdb and fc-list and an os-release per recognised distribution, and answers
conflicts through a pty. `tests/fzf.sh` runs zshrc's fzf block on a fake
root laid out as each distribution does.

Third-party files (the p10k configuration, the spaceduck palette, the search
kitten, the cursor trail) keep their own licenses; see `THIRD-PARTY-NOTICES`
and `docs/dependencies.md`.
