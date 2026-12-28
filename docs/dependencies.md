# Dependencies and licenses

What this repository contains from others, what it runs, and what each license asks
for. The repository's own files are under 0BSD (`LICENSE`), which asks nothing.

## In the repository

Only these files are distributed here, so only their licenses put a duty on this
repository.

| File | From | License | What it asks for | Where that is met |
| --- | --- | --- | --- | --- |
| `zsh/p10k.zsh` | [powerlevel10k](https://github.com/romkatv/powerlevel10k) | MIT | keep the copyright and license text | `THIRD-PARTY-NOTICES` |
| `kitty/spaceduck.conf`, `ghostty/config.ghostty`, `claude/themes/spaceduck.json` | [spaceduck](https://github.com/pineapplegiant/spaceduck) | MIT | the same | `THIRD-PARTY-NOTICES` |
| `kitty/search.py`, `kitty/scroll_mark.py` | [kitty-kitten-search](https://github.com/trygveaa/kitty-kitten-search) | GPL-3.0 | include the license, name the source, mark and date changes, keep the files under GPL-3.0 | the head of each file, `LICENSES/GPL-3.0.txt`, `THIRD-PARTY-NOTICES` |
| `ghostty/cursor-trail.glsl` | [kitty](https://github.com/kovidgoyal/kitty) | GPL-3.0 | the same | the same |

The three GPL files are separate programs that kitty or Ghostty runs. The rest of the repository
is not derived from them and stays under 0BSD. Do not copy code from them into
another file: that file would then have to be GPL-3.0 as well.

`kitty/palette_watcher.py` and `gdb/presets.py` run inside kitty and gdb, which are under
the GPL. 0BSD is compatible with it.

## Needed

`install.sh` stops without these, because the shell setup would not work.
`packages.txt` holds only what the distribution's official repositories have, and
`packages-names.txt` the names and gaps outside Arch. RHEL and its rebuilds have
kitty and neovim in EPEL, which Fedora maintains.

| Program | Used for | License |
| --- | --- | --- |
| zsh | the shell | MIT-like (its own) |
| kitty | the terminal | GPL-3.0 |
| neovim | editor, man and scrollback pager | Apache-2.0, Vim |
| git | the git configuration, and the installer | GPL-2.0 |
| bash, GNU coreutils, findutils, sed, grep, awk, diffutils | the scripts | GPL-3.0 or later |
| flock (util-linux) | one installer at a time | GPL-2.0 or later |

No distribution packages the next four in a form Oh My Zsh loads, so `bootstrap.sh`
clones them from their own repositories.

| Program | Used for | License |
| --- | --- | --- |
| [Oh My Zsh](https://github.com/ohmyzsh/ohmyzsh) | zsh framework, cloned by `bootstrap.sh` | MIT |
| [powerlevel10k](https://github.com/romkatv/powerlevel10k) | the prompt, cloned | MIT |
| [zsh-autosuggestions](https://github.com/zsh-users/zsh-autosuggestions) | cloned | MIT |
| [zsh-syntax-highlighting](https://github.com/zsh-users/zsh-syntax-highlighting) | cloned | BSD-3-Clause |

## Optional

Everything else works without these. `install.sh` names those that are missing.

From the official repositories, in `packages.txt` except where noted:

| Program | Without it | Not packaged by | License |
| --- | --- | --- | --- |
| Ghostty 1.4 or later | only kitty is configured | automatic install on Arch only | MIT |
| python3 (not listed; comes with others) | no AI tool settings, no Codex status line | | PSF-2.0 |
| tomlkit | Codex's settings are left alone | | MIT |
| jq | no status line in the AI tools | | MIT |
| eza | `el` uses `ls` | RHEL | EUPL-1.2 |
| fzf | no fuzzy Ctrl-R and Ctrl-T | | MIT |
| tmux | its configuration lies unused | | ISC |
| wl-clipboard | zsh yanks use xclip, xsel, tmux or the terminal | | GPL-3.0 or later |
| gdb | no debugger presets | | GPL-3.0 or later |
| pwndbg | gdb runs plain | all but Arch | MIT |
| Node.js, npm | no node helpers | | MIT, Artistic-2.0 |
| Elixir | no IEx helpers | RHEL | Apache-2.0 |
| Ruby, irb | no irb helpers | | BSD-2-Clause, Ruby |
| LuaJIT | no LuaJIT helpers | | MIT |
| Racket (not listed) | no `cnum` | | MIT, Apache-2.0 |
| fastfetch | nothing; its configuration is installed on Arch only | Ubuntu 24.04 | MIT |
| yazi | the same | Debian, Ubuntu, Fedora, RHEL | MIT |
| glow | its alias lies unused | Ubuntu, Fedora, RHEL | MIT |
| gh | git asks for GitHub credentials itself | | MIT |
| strace, ltrace, perf | those helpers of `shell/debug.sh` fail | perf: Ubuntu, whose package belongs to one kernel | LGPL-2.1, GPL-2.0, GPL-2.0 |
| elfutils or binutils (not listed) | no `elfinfo` | | GPL-3.0 or later |
| man-db | no man pages | | GPL-2.0 or later |
| CaskaydiaCove Nerd Font | icons show as boxes | all but Arch | OFL-1.1 |

From their makers, never installed by this repository:

| Program | Without it | License |
| --- | --- | --- |
| Claude Code, Antigravity CLI | their settings lie unused | proprietary |
| Codex | the same | Apache-2.0 |
| [chrome-devtools-mcp](https://github.com/ChromeDevTools/chrome-devtools-mcp) | Codex cannot drive Chrome; npx fetches it when Codex starts it | BSD-3-Clause |
| [Pretendard](https://github.com/orioncactus/pretendard) | Hangul in the terminal's fallback font | OFL-1.1 |

The tests also use shellcheck (GPL-3.0), shfmt, stylua, oxfmt, rubocop, ruff, taplo
and rumdl (BSD, MPL-2.0 or MIT), and skip a check whose tool is missing.
`tests/distributions.sh` needs podman (Apache-2.0) or docker (Apache-2.0), and
installs Xvfb and Mesa (MIT) in its containers.

None of these programs is copied or linked here. They come from the distribution or
from their own repositories, so their licenses bind whoever distributes them.

## When adding something

1. A program that is only run: add it to a table above and, if a distribution
   has it in its official repositories, to `packages.txt` and `packages-names.txt`.
   No license duty arises.
2. A file copied or adapted from elsewhere: check the license first. Without one,
   nothing may be copied.
   - **MIT, BSD, ISC**: put the copyright and license text into
     `THIRD-PARTY-NOTICES`.
   - **Apache-2.0**: the same, keep its `NOTICE` file, and mark what was changed.
   - **MPL-2.0**: keep the file under MPL-2.0 and say so at its head.
   - **GPL**: keep it as a file of its own under the GPL, name the source and the
     license at its head, date the changes, and have the license's text in
     `LICENSES/`.
   - **OFL-1.1** (fonts): do not add the font. Name it as a dependency.
3. Add a row to the first table.
