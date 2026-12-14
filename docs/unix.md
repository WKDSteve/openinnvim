# Linux and macOS: the core

On Windows the Explorer entries run `OpenInNvim.exe`. On Linux and macOS the same job is a small POSIX script,
[`unix/open-in-nvim`](../unix/open-in-nvim): the entries of a file manager (Dolphin, Nemo, Thunar, Nautilus, the Quick
Action of the Finder) will only call it with the selected paths. Those entries are not part of the repository yet.

```sh
unix/open-in-nvim <file>...
```

1. **The running Neovim.** Asked in this order, and taken only when Neovim answers on it (`nvim --server <address>
   --remote-expr 1`): `$OPENINNVIM_SERVER` (an address you name, e.g. the one you start Neovim with: `nvim --listen
   /tmp/main.sock`), `$NVIM` (set inside a terminal of Neovim), then the sockets Neovim makes by itself in
   `$XDG_RUNTIME_DIR` and `${TMPDIR:-/tmp}`, the newest first. The files go there with `nvim --server <address> --remote`.
2. **Else a new Neovim** in `$OPENINNVIM_TERMINAL` (a terminal that takes the command after `-e`), else in the first
   of `x-terminal-emulator`, kitty, alacritty, wezterm, foot, konsole, gnome-terminal, xfce4-terminal, xterm; on macOS
   without any of them in Terminal.app.

Every path is an argument of its own, never part of a command line a shell reads: a file name with spaces, quotes,
`$` or backticks reaches Neovim as it is. Every path is made absolute first: the running Neovim would read a relative
one against its own working directory, and an absolute path never starts with `-`, so a name like `-x` stays a file
(`--remote` takes no `--`: it would open a buffer named `--`). Terminal.app is the one exception that
only takes text; there AppleScript quotes each path itself (`quoted form of`).

`OPENINNVIM_NVIM` names the `nvim` program (default `nvim` on `PATH`).

Tests: `sh tests/unix/open-in-nvim.test.sh` (a fake `nvim` and terminal, and on Linux and macOS a real Neovim on its
own socket); CI: `.github/workflows/unix-core.yml` on Ubuntu and macOS.
