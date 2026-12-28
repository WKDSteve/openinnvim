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

# 6. Real Neovims on the sockets they make by themselves (Linux, macOS; skipped where there is no nvim or no Unix
# socket, as in Git Bash on Windows): the core finds the one with a UI without being told, and the file opens there. A
# newer one without a UI (a headless job of a plugin or a test run) is passed over, and so is one that does not answer.
case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) real="" ;;
  *) real=$(command -v nvim || true) ;;
esac
if [ -n "$real" ]; then
  runtime="$work/rt"
  other="$work/other" # where the helpers listen: the core does not look there
  mkdir -p "$runtime" "$other"
  pids=""
  # shellcheck disable=SC2154 # p is set by the loop in the trap
  trap 'for p in $pids; do kill -9 "$p" 2>/dev/null; done; rm -rf "$work"' EXIT

  # Starts a headless Neovim that listens where Neovim itself decides ($XDG_RUNTIME_DIR/nvim.<pid>.0) and sets `sock`.
  start_nvim() { # commands for it
    XDG_RUNTIME_DIR="$runtime" NVIM="" nvim --headless --clean "$@" >/dev/null 2>&1 &
    pid=$!
    pids="$pids $pid"
    i=0
    sock=""
    while [ $i -lt 50 ]; do
      for s in "$runtime/nvim.$pid".*; do
        [ ! -S "$s" ] || sock=$s
      done
      [ -z "$sock" ] || break
      sleep 0.1
      i=$((i + 1))
    done
  }
  ask() { # address, expression
    nvim --server "$1" --remote-expr "$2" 2>/dev/null
  }
  open_current() { # a relative name, from the folder of the file: the running Neovim has another working directory
    rm -f "$work/log"
    (cd "$work" && FAKE_LOG="$work/log" OPENINNVIM_SERVER="" NVIM="" XDG_RUNTIME_DIR="$runtime" \
      TMPDIR="$work/none" OPENINNVIM_TERMINAL="$work/term" sh "$core" "$1" >"$work/out" 2>&1)
  }
  shown() { # address, name: whether that Neovim shows the file within 5 s
    i=0
    while [ $i -lt 50 ]; do
      case "$(ask "$1" 'expand("%:p")')" in
        *"/$2") return 0 ;;
      esac
      sleep 0.1
      i=$((i + 1))
    done
    return 1
  }
  result() { # name, then a command
    name=$1
    shift
    if "$@"; then passed=$((passed + 1)); echo "ok   $name"; else failed=$((failed + 1)); echo "FAIL $name"; fi
  }

  start_nvim
  ui_sock=$sock
  # A UI for it: a second Neovim attaches as one and stays.
  XDG_RUNTIME_DIR="$other" NVIM="" OI_SOCK="$ui_sock" nvim --headless --clean -c \
    'lua local c = vim.fn.sockconnect("pipe", vim.env.OI_SOCK, { rpc = true }); vim.rpcrequest(c, "nvim_ui_attach", 80, 24, {})' \
    >/dev/null 2>&1 &
  pids="$pids $!"
  i=0
  while [ "$(ask "$ui_sock" 'len(nvim_list_uis())')" != 1 ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done

  : >"$work/real file 'x'.txt"
  open_current "real file 'x'.txt"
  result "a real Neovim on its own socket gets the file (relative name)" shown "$ui_sock" "real file 'x'.txt"
  buffers=$(ask "$ui_sock" 'join(map(getbufinfo({"buflisted": 1}), "v:val.name"), "|")')
  case "|$buffers|" in
    *"/--|"*) result "no buffer named --" false ;;
    *) result "no buffer named --" true ;;
  esac

  sleep 1.1 # `ls -t` of some systems compares whole seconds
  start_nvim
  headless_sock=$sock
  : >"$work/second.txt"
  open_current second.txt
  result "a newer headless Neovim is passed over" shown "$ui_sock" second.txt
  result "and gets nothing" [ "$(ask "$headless_sock" 'expand("%:p")')" = "" ]

  if command -v timeout >/dev/null 2>&1; then
    sleep 1.1
    start_nvim -c 'lua vim.defer_fn(function() vim.uv.sleep(60000) end, 300)'
    sleep 0.6
    : >"$work/third.txt"
    started=$(date +%s)
    open_current third.txt
    result "a newer Neovim that does not answer does not hold the click" [ "$(($(date +%s) - started))" -lt 20 ]
    result "and the file reaches the one with a UI" shown "$ui_sock" third.txt
  else
    echo "n/a  a Neovim that does not answer: no timeout program here"
  fi

  # Only headless ones: a new Neovim.
  only="$work/only"
  mkdir "$only"
  runtime=$only
  start_nvim
  : >"$work/fourth.txt"
  open_current fourth.txt
  printf '%s\n' -e nvim -- "$(cd "$work" && pwd -P)/fourth.txt" >"$work/want"
  # the core is given the fake terminal and the real nvim by name
  sed 's|^.*/nvim$|nvim|' "$work/log" >"$work/got" 2>/dev/null
  check "only headless ones: a new Neovim" "$work/want" "$work/got"
else
  echo "skip a real Neovim on its own socket: no nvim with Unix sockets here"
fi

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
