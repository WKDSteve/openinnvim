# Linux and macOS: the core

On Windows the Explorer entries run `OpenInNvim.exe`. On Linux and macOS the same job is a small POSIX script,
[`unix/open-in-nvim`](../unix/open-in-nvim): the entries of a file manager only call it with the selected paths.
[`unix/file-managers`](#the-entries-of-the-file-managers) puts them in, on Linux and for the
[Finder](#the-finder-of-macos).

```sh
unix/open-in-nvim [--current|--new] <file>...
```

`--current` (the default) is the entry "Open with Neovim (current instance)": step 1, and step 2 when no Neovim runs.
`--new` is "Open with Neovim (new instance)": always step 2. Both are read only as the first argument.

1. **The running Neovim.** Asked in this order: `$OPENINNVIM_SERVER` (an address you name, e.g. the one you start
   Neovim with: `nvim --listen /tmp/main.sock`), `$NVIM` (set inside a terminal of Neovim), then the sockets Neovim
   makes by itself in `$XDG_RUNTIME_DIR` and `${TMPDIR:-/tmp}`, the newest first. A named address is taken when Neovim
   answers on it (`nvim --server <address> --remote-expr 1`); a socket found by itself only when a UI is attached too,
   so a headless job of a plugin or a test run does not swallow the file. Such a socket is given two seconds to answer
   where there is a `timeout` program (Linux; not a plain macOS): a Neovim that is busy or waits at a prompt is passed
   over. The files go there with `nvim --server <address> --remote`.
2. **Else a new Neovim** in `$OPENINNVIM_TERMINAL` (a terminal that takes the command after `-e`), else in the first
   of `x-terminal-emulator`, kitty, alacritty, wezterm, foot, konsole, gnome-terminal, xfce4-terminal, xterm; on macOS
   without any of them in Terminal.app.

Every path is an argument of its own, never part of a command line a shell reads: a file name with spaces, quotes,
`$` or backticks reaches Neovim as it is. Every path is made absolute first: the running Neovim would read a relative
one against its own working directory, and an absolute path never starts with `-`, so a name like `-x` stays a file
(`--remote` takes no `--`: it would open a buffer named `--`). Terminal.app is the one exception that
only takes text; there AppleScript quotes each path itself (`quoted form of`).

A name with a line break cannot go to a running Neovim: `nvim --remote` would open the part before the break, another
file (seen with 0.12.2). When a running one takes the files and a name has a line break in it, none of them is opened,
the reason goes to stderr and the exit code is 1. `--new` opens such a file.

`OPENINNVIM_NVIM` names the `nvim` program (default `nvim` on `PATH`).

## The entries of the file managers

```sh
unix/file-managers install --dry-run    # shows what it would write
unix/file-managers install              # asks for each file manager it finds
unix/file-managers uninstall
```

Two entries as on Windows, *Open with Neovim (new instance)* and *Open with Neovim (current instance)*, each a small
file of the user that runs `unix/open-in-nvim` **in this folder**: after moving the clone, run `install` again. Targets
can be named (`install nemo thunar`); without one it takes what it finds on `PATH`, or `open-with` when it finds none.
Without a terminal nothing changes unless `--yes` is given. On macOS the only target is `finder` (below).

| Target | Written | Where it shows |
| --- | --- | --- |
| `dolphin` | `~/.local/share/kio/servicemenus/openinnvim.desktop`, executable | context menu; files and folders |
| `nemo` | `~/.local/share/nemo/actions/openinnvim-{new,current}.nemo_action` | context menu; files and folders |
| `thunar` | two actions in `~/.config/Thunar/uca.xml` | context menu; files and folders; local ones only |
| `nautilus` | two scripts in `~/.local/share/nautilus/scripts` | context menu, *Scripts*; files and folders |
| `open-with` | `~/.local/share/applications/openinnvim-{new,current}.desktop` | "Open with"; text files, no folders |

`XDG_DATA_HOME`, `XDG_CONFIG_HOME` and `XDG_STATE_HOME` are respected.

**What it leaves alone.** Every entry is recorded with its checksum in `~/.local/state/openinnvim/file-managers`.
`uninstall` removes exactly the recorded entries. A file you changed since stays and is named, and so does a file of the
same name that is not from openinnvim. Which file an entry is stands in the script, not in the record, so a damaged
record cannot make it delete anything else. Exit codes: 0 done, 1 something was left alone or failed, 2 wrong usage or
no terminal and no `--yes`.

**Thunar** keeps all actions in one file, which is yours. It is edited with `python3` (standard library only; without
it Thunar is skipped with a message): the two actions are inserted, everything else stays byte for byte, a symlink and
the file mode stay, and the old file is copied to `~/.local/state/openinnvim/backup` before every change. A file that is
not valid UTF-8 XML, declares entities, is write-protected or has hard links is not touched. If you have no `uca.xml`
yet, the new one starts with the actions of `/etc/xdg/Thunar/uca.xml`, because Thunar no longer reads that one then.

**Open with** never makes itself the default: it writes no `mimeapps.list` and does not run
`update-desktop-database`. GLib programs (GNOME, Xfce) list it for text files only once that cache is built, by you or
by the next program that installs a menu entry for you; until then it can only be found among all applications. The files name only
`text/plain`, no other type and no folders: the folder of the user is searched first, so for a type without a default
on the system the entry would become one. If your system has no default for `text/plain`, set one yourself.

### The Finder of macOS

```sh
unix/file-managers install --dry-run    # shows the four files it would write
unix/file-managers install
unix/file-managers uninstall
```

Two Quick Actions, *Open with Neovim (new instance)* and *Open with Neovim (current instance)*, for files and folders.
Each is a folder `~/Library/Services/<name>.workflow` with two files, made from
[`unix/finder/openinnvim.workflow`](../unix/finder/openinnvim.workflow) with the path of **this folder** in it: after
moving the clone, run `install` again. They show in the context menu of the Finder under *Quick Actions* (or
*Services*); macOS may want them switched on in *System Settings > Keyboard > Keyboard Shortcuts > Services*.

A Quick Action is recorded and removed like the Linux entries, but as a whole: one of the same name that is not from
openinnvim gets no file added, and one you changed (in Automator, say) keeps both its files. Folders go only when they
are empty. `install` refuses the same characters in the path of the clone as on Linux.

A Quick Action runs with a short `PATH`, so the usual folders of Homebrew, MacPorts, Nix and pip are added to it. If
your `nvim` or terminal is elsewhere, it is not found; link it into one of those. Variables of your shell, such as
`OPENINNVIM_SERVER` or `OPENINNVIM_TERMINAL`, do not reach a Quick Action unless set with `launchctl setenv`.

**Not tried on a desktop.** The files are checked by the tests (on macOS with `plutil` and `automator`), but nobody has
clicked them in a Finder yet. To check on a Mac: both entries appear for a file, a folder and several of them; *new*
opens a terminal (Terminal.app may first ask to be controlled); *current* finds a Neovim started in a terminal; a name
like `it's 100% ä $HOME.txt` opens that file; with kitty, Alacritty or WezTerm the Quick Action may show as running
until that window is closed; `uninstall` takes both out of the menu.

### What reaches Neovim

Every file manager makes one argument of each path, so spaces, umlauts, quotes, `%`, `$`, a leading `-`, a line break,
several files and folders arrive as they are. The exceptions:

- **A line break** in a name: *current instance* opens nothing when a Neovim runs (above), and most file managers do not
  show the reason. *New instance* opens the file.
- **Nemo before 6** (seen in the source of 5.2) escapes only quotes and spaces: a name with a backslash, a tab or a line
  break arrives wrong.
- **Nautilus** gives no arguments in a view that is no folder; the script then reads
  `NAUTILUS_SCRIPT_SELECTED_FILE_PATHS`, one path per line. If a name has a line break in it, it opens nothing.
- **Files that are not local** (a server, a phone): Nautilus gives a script no path for them, and Thunar does not show
  the actions. What Dolphin and Nemo do with them was not tried.
- **The folder of the clone** must not have `"`, `` ` ``, `$`, `\`, `%`, `=` or a control character in its path;
  `install` refuses it. The programs that read the entries disagree on these.

Where this comes from: [KDE: service menus](https://develop.kde.org/docs/apps/dolphin/service-menus/) and the sources of
KIO (`desktopexecparser.cpp`, `kfileitemactions.cpp`); the
[desktop entry specification](https://specifications.freedesktop.org/desktop-entry/latest/exec-variables.html) and
GLib (`gdesktopappinfo.c`);
[Nemo's sample action](https://github.com/linuxmint/nemo/blob/master/files/usr/share/nemo/actions/sample.nemo_action)
and `nemo-action.c`; [Thunar: custom actions](https://docs.xfce.org/xfce/thunar/custom-actions) and
`thunar-uca-model.c` (4.18); [Nautilus scripts](https://wiki.ubuntu.com/NautilusScriptsHowto) and
`nautilus-files-view.c`.

### Check by hand

The tests imitate the file managers; none of them was started. The sheet with status columns for Linux is
[LIVE-TESTS.md, part L](LIVE-TESTS.md#teil-l-linux-dateimanager) (German). For each one you use:

1. `unix/file-managers install --dry-run`, then `install`. Open a new window; Thunar reads its actions only at the start
   (`thunar -q`, then open it again), Nautilus may want its scripts folder opened once.
2. Right-click a file: both entries are there. *New instance* opens a terminal with a new Neovim.
3. With a Neovim running, *current instance* opens the file there; without one, in a new Neovim.
4. The same with a file named `it's 100% ä.txt`, with two files at once, and with a folder.
5. Thunar: your own actions are still there. Change one in *Configure custom actions*, then `uninstall`: yours stay.
6. Open with: a double-click on a text file still opens the program it opened before.
7. `unix/file-managers uninstall`: the entries are gone after a new window.

Tests: `sh tests/unix/open-in-nvim.test.sh` (a fake `nvim` and terminal, and on Linux and macOS a real Neovim on its
own socket); `sh
tests/unix/file-managers.test.sh` (the installer against a throw-away profile; what a click hands over is imitated by
`tests/unix/click.py`, "Open with" also runs through the real GLib where `gio` is there, and the Quick Actions of
the Finder through `automator` on macOS); CI: `.github/workflows/unix-core.yml` on Ubuntu and macOS.
