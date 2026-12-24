#!/bin/sh
# tests/unix/open-in-nvim.test.sh -- the core of Linux and macOS (unix/open-in-nvim) with a fake nvim and a fake
# terminal that write down their arguments, one per line: which Neovim is asked, that the files reach it as arguments
# of their own (spaces, quotes, `$`, backticks, a leading dash), and the new Neovim in a terminal when none answers.
# Runs in any POSIX shell (Linux, macOS, Git Bash on Windows); no real Neovim, terminal or socket is touched.
#
#   sh tests/unix/open-in-nvim.test.sh

set -u
here=$(cd "$(dirname "$0")" && pwd)
core="$here/../../unix/open-in-nvim"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
passed=0

check() { # name, expected file, actual file
  if cmp -s "$2" "$3"; then
    passed=$((passed + 1))
    echo "ok   $1"
  else
    failed=$((failed + 1))
    echo "FAIL $1"
    echo "  expected:"; sed 's/^/    /' "$2"
    echo "  got:"; sed 's/^/    /' "$3"
  fi
}

# The fake nvim: `--remote-expr` answers only on the address in $FAKE_LIVE; every other call writes its arguments.
cat >"$work/nvim" <<'EOF'
#!/bin/sh
if [ "${3:-}" = "--remote-expr" ]; then
  [ "$2" = "${FAKE_LIVE:-}" ] && exit 0
  exit 1
fi
for a in "$@"; do printf '%s\n' "$a"; done >"$FAKE_LOG"
EOF
# The fake terminal: writes its arguments.
cat >"$work/term" <<'EOF'
#!/bin/sh
for a in "$@"; do printf '%s\n' "$a"; done >"$FAKE_LOG"
EOF
chmod +x "$work/nvim" "$work/term"

# shellcheck disable=SC2016 # the $ and the backticks are the point: they must reach Neovim unexpanded
nasty='a file with "double" and '"'single'"' quotes, $HOME, `touch pwned1` and $(touch pwned2).txt'
dash='-x'
# The core makes every path absolute against the directory it runs in (`pwd -P`, as here).
abs_nasty="$(pwd -P)/$nasty"
abs_dash="$(pwd -P)/$dash"
run() { # the environment is given by the caller
  rm -f "$work/log"
  FAKE_LOG="$work/log" OPENINNVIM_NVIM="$work/nvim" XDG_RUNTIME_DIR="$work/none" TMPDIR="$work/none" \
    sh "$core" "$nasty" "$dash" >"$work/out" 2>&1
  echo $? >"$work/code"
}

# 1. The address the user names, when Neovim answers on it.
OPENINNVIM_SERVER=/run/user/1/my.sock NVIM=/run/user/1/other.sock FAKE_LIVE=/run/user/1/my.sock \
  OPENINNVIM_TERMINAL="$work/term" run
printf '%s\n' --server /run/user/1/my.sock --remote "$abs_nasty" "$abs_dash" >"$work/want"
check "OPENINNVIM_SERVER first; every path absolute and an argument of its own, no --" "$work/want" "$work/log"

# 2. $NVIM (a terminal inside Neovim) when the named address does not answer.
OPENINNVIM_SERVER=/dead NVIM=/run/user/1/inner.sock FAKE_LIVE=/run/user/1/inner.sock \
  OPENINNVIM_TERMINAL="$work/term" run
printf '%s\n' --server /run/user/1/inner.sock --remote "$abs_nasty" "$abs_dash" >"$work/want"
check "\$NVIM when the named address is dead" "$work/want" "$work/log"

# 3. No Neovim answers: a new one in the terminal the user names.
OPENINNVIM_SERVER=/dead NVIM="" FAKE_LIVE=/nowhere OPENINNVIM_TERMINAL="$work/term" run
printf '%s\n' -e "$work/nvim" -- "$abs_nasty" "$abs_dash" >"$work/want"
check "no Neovim: a new one in OPENINNVIM_TERMINAL" "$work/want" "$work/log"

# 3b. The two entries of the menus: --new asks no running Neovim, --current is the default; only the first argument
# is read as one of them.
run_mode() { # arguments of the core; the environment is given by the caller
  rm -f "$work/log"
  FAKE_LOG="$work/log" OPENINNVIM_NVIM="$work/nvim" OPENINNVIM_TERMINAL="$work/term" OPENINNVIM_SERVER=/live \
    FAKE_LIVE=/live XDG_RUNTIME_DIR="$work/none" TMPDIR="$work/none" sh "$core" "$@" >"$work/out" 2>&1
}
run_mode --new "$nasty"
printf '%s\n' -e "$work/nvim" -- "$abs_nasty" >"$work/want"
check "--new starts a new Neovim although one runs" "$work/want" "$work/log"
run_mode --current "$nasty" --new
printf '%s\n' --server /live --remote "$abs_nasty" "$(pwd -P)/--new" >"$work/want"
check "--current uses the running one; a later --new is a file" "$work/want" "$work/log"

# 3c. A line break in a name: --remote would open another file, so nothing is opened; a new Neovim takes the name.
broken='line
break'
run_mode --current "$nasty" "$broken"
code=$?
if [ "$code" -eq 1 ] && [ ! -e "$work/log" ] && grep -q "line break" "$work/out"; then
  passed=$((passed + 1)); echo "ok   a line break in a name: the running Neovim gets nothing, the reason is named"
else
  failed=$((failed + 1)); echo "FAIL a line break in a name with a running Neovim: exit $code"
fi
run_mode --new "$broken"
printf '%s\n' -e "$work/nvim" -- "$(pwd -P)/$broken" >"$work/want"
check "a line break in a name: --new passes it on" "$work/want" "$work/log"

# 3d. xfce4-terminal takes the rest of the line as the command only after -x (-e wants it as one string).
mkdir "$work/xfce"
shell=$(command -v sh)
sed "1s|.*|#!$shell|" "$work/term" >"$work/xfce/xfce4-terminal"
chmod +x "$work/xfce/xfce4-terminal"
rm -f "$work/log"
FAKE_LOG="$work/log" OPENINNVIM_NVIM="$work/nvim" OPENINNVIM_TERMINAL="" PATH="$work/xfce" "$shell" "$core" --new "$nasty"
printf '%s\n' -x "$work/nvim" -- "$abs_nasty" >"$work/want"
check "xfce4-terminal gets the command after -x" "$work/want" "$work/log"

# 4. No file: a usage error, nothing started.
rm -f "$work/log"
OPENINNVIM_NVIM="$work/nvim" sh "$core" >/dev/null 2>&1
code=$?
OPENINNVIM_NVIM="$work/nvim" sh "$core" --new >/dev/null 2>&1
code_new=$?
if [ "$code" -eq 2 ] && [ "$code_new" -eq 2 ] && [ ! -e "$work/log" ]; then
  passed=$((passed + 1)); echo "ok   no file: exit 2, nothing started"
else
  failed=$((failed + 1)); echo "FAIL no file: exit $code, with --new $code_new"
fi

# 5. Nothing of the path reached a shell: the commands in it made no file (here or in the working directory).
if [ ! -e "$work/pwned1" ] && [ ! -e "$work/pwned2" ] && [ ! -e pwned1 ] && [ ! -e pwned2 ]; then
  passed=$((passed + 1)); echo "ok   nothing of the path was run"
else
  failed=$((failed + 1)); echo "FAIL a command in the path ran"
fi

# 6. A real Neovim on a socket where Neovim puts its own (Linux, macOS; skipped where there is no nvim or no Unix
# socket, as in Git Bash on Windows): the core finds it without being told, and the file opens there.
case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) real="" ;;
  *) real=$(command -v nvim || true) ;;
esac
if [ -n "$real" ]; then
  runtime="$work/rt"
  sock="$runtime/nvim.test/abc123/nvim.4242.0"
  mkdir -p "$(dirname "$sock")"
  nvim --headless --clean --listen "$sock" >/dev/null 2>&1 &
  pid=$!
  i=0
  while [ ! -S "$sock" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  target="$work/real file 'x'.txt"
  printf 'hello\n' >"$target"
  # A relative name, from the folder of the file: the running Neovim has another working directory.
  (cd "$work" && OPENINNVIM_SERVER="" NVIM="" XDG_RUNTIME_DIR="$runtime" TMPDIR="$work/none" \
    OPENINNVIM_TERMINAL=false sh "$core" "real file 'x'.txt" >/dev/null 2>&1)
  i=0
  got=""
  while [ $i -lt 50 ]; do
    got=$(nvim --server "$sock" --remote-expr 'expand("%:p")' 2>/dev/null)
    [ -n "$got" ] && break
    sleep 0.1
    i=$((i + 1))
  done
  buffers=$(nvim --server "$sock" --remote-expr 'join(map(getbufinfo({"buflisted": 1}), "v:val.name"), "|")' 2>/dev/null)
  kill "$pid" 2>/dev/null
  # macOS: the temp folder is reached through /private
  case "$got" in
    *"/real file 'x'.txt")
      case "|$buffers|" in
        *"/--|"*) failed=$((failed + 1)); echo "FAIL the real Neovim got a buffer named --: $buffers" ;;
        *) passed=$((passed + 1)); echo "ok   a real Neovim on its own socket gets the file (relative name)" ;;
      esac
      ;;
    *) failed=$((failed + 1)); echo "FAIL the real Neovim shows '$got', wanted $target" ;;
  esac
else
  echo "skip a real Neovim on its own socket: no nvim with Unix sockets here"
fi

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
