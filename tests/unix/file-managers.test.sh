#!/bin/sh
# tests/unix/file-managers.test.sh -- the installer of the file-manager entries (unix/file-managers) against a throw-away
# profile: what it writes, what it leaves alone, and what a click on an entry hands to the core (tests/unix/click.py;
# for the Quick Actions of the Finder the script in them is run, on macOS also through `automator`).
# No file manager is started, and the profile of the user is never the target: the test stops before a run whose
# HOME or XDG folder is not inside its own temporary folder.
#
#   sh tests/unix/file-managers.test.sh

set -u
here=$(cd "$(dirname "$0")" && pwd)
source_dir=$(cd "$here/../../unix" && pwd)
work=$(mktemp -d) || exit 1
work=$(cd "$work" && pwd -P)
trap 'rm -rf "$work"' EXIT
failed=0
passed=0

ok() {
  passed=$((passed + 1))
  echo "ok   $1"
}
fail() {
  failed=$((failed + 1))
  echo "FAIL $1"
  [ ! -s "$work/out" ] || sed 's/^/    /' "$work/out"
}
# name, then a command that has to succeed
check() {
  name=$1
  shift
  if "$@"; then ok "$name"; else fail "$name"; fi
}
has() { grep -F -q -e "$1" "$work/out"; }
code() { [ "$(cat "$work/code")" = "$1" ]; }

# The programs the installer may use, and nothing else: no file manager of this machine is found by accident.
bin="$work/bin"
mkdir "$bin"
for tool in sh awk cat chmod cksum cmp dirname grep iconv mkdir mktemp mv rm rmdir sed tr python3; do
  found=$(command -v "$tool") || continue
  case $found in /*) ;; *) found="/usr/bin/$tool" ;; esac # a shell that has it built in names no path
  ln -s "$found" "$bin/$tool"
done
cat >"$bin/uname" <<'FAKE'
#!/bin/sh
echo "${FAKE_UNAME:-Linux}"
FAKE
chmod +x "$bin/uname"

real_home=$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f6)
real_state() {
  for home in "$real_home" "${HOME:-}"; do
    [ -n "$home" ] || continue
    ls -ld "$home/.config/Thunar/uca.xml" "$home/.local/state/openinnvim" "$home/.local/share/kio/servicemenus/openinnvim.desktop" \
      "$home/.local/share/nemo/actions/"openinnvim* "$home/.local/share/applications/"openinnvim* \
      "$home/.local/share/nautilus/scripts/Open with Neovim"* "$home/Library/Services/Open with Neovim"* 2>/dev/null
  done
  true
}
real_state >"$work/real-before"

# A new throw-away profile.
fresh() {
  profile="$work/profile $1"
  mkdir "$profile" "$profile/tmp"
  xdg_data="$profile/data"
  xdg_config="$profile/config"
  xdg_state="$profile/state"
  xdg_system="$profile/system"
  uca="$xdg_config/Thunar/uca.xml"
  record="$xdg_state/openinnvim/file-managers"
}
guard() {
  for folder in "$profile" "$xdg_data" "$xdg_config" "$xdg_state"; do
    case $folder in
      "$work"/*) ;;
      *) echo "STOP: $folder is not inside the temporary folder"; exit 1 ;;
    esac
    if [ "$folder" = "$real_home" ] || [ "$folder" = "${HOME:-}" ]; then
      echo "STOP: $folder is the real profile"
      exit 1
    fi
  done
}
in_profile() { # a command with the environment of the throw-away profile only
  guard
  env -i PATH="$bin" HOME="$profile" TMPDIR="$profile/tmp" LC_ALL="${LC_ALL:-C.UTF-8}" XDG_DATA_HOME="$xdg_data" \
    XDG_CONFIG_HOME="$xdg_config" XDG_STATE_HOME="$xdg_state" XDG_CACHE_HOME="$profile/cache" \
    XDG_RUNTIME_DIR="$profile/tmp" XDG_CONFIG_DIRS="$xdg_system" XDG_DATA_DIRS="$profile/share" \
    FAKE_UNAME="${FAKE_UNAME:-Linux}" FAKE_LOG="$work/log" FAKE_LIVE=/live OPENINNVIM_SERVER=/live \
    OPENINNVIM_NVIM="$work/nvim" OPENINNVIM_TERMINAL="$work/term" "$@"
}
run() { # arguments of the installer
  in_profile "$tool_dir/file-managers" "$@" >"$work/out" 2>&1 </dev/null
  echo $? >"$work/code"
}
# Everything in the profile, with content, mode and time.
snapshot() {
  (cd "$profile" && find . ! -path './tmp*' -exec ls -ld {} \; && find . -type f -exec cksum {} \;) | sort
}

cat >"$work/nvim" <<'FAKE'
#!/bin/sh
if [ "${3:-}" = "--remote-expr" ]; then exit 0; fi
printf '%s\0' "$@" >"$FAKE_LOG.part"
mv "$FAKE_LOG.part" "$FAKE_LOG"
FAKE
cat >"$work/term" <<'FAKE'
#!/bin/sh
printf '%s\0' "$@" >"$FAKE_LOG.part"
mv "$FAKE_LOG.part" "$FAKE_LOG"
FAKE
chmod +x "$work/nvim" "$work/term"

# The Quick Actions of the Finder: macOS only for the installer, so `uname` is faked on Linux. The clone lies in a
# folder with spaces, an umlaut, an apostrophe and characters of XML and of a shell.
tool_dir="$work/finder <it's> & (odd); ü/unix"
mkdir -p "$tool_dir/finder/openinnvim.workflow/Contents"
cp "$source_dir/open-in-nvim" "$source_dir/file-managers" "$tool_dir"
cp "$source_dir/finder/openinnvim.workflow/Contents/Info.plist" \
  "$source_dir/finder/openinnvim.workflow/Contents/document.wflow" "$tool_dir/finder/openinnvim.workflow/Contents"

bundle() { echo "$profile/Library/Services/Open with Neovim ($1 instance).workflow"; }
plist_value() { # file, then the keys and indexes down to the value
  python3 -I -c 'import plistlib, sys
value = plistlib.load(open(sys.argv[1], "rb"))
for key in sys.argv[2:]:
    value = value[int(key)] if isinstance(value, list) else value[key]
sys.stdout.write(str(value))' "$@"
}

FAKE_UNAME=Linux
fresh "finder on linux"
run install --yes finder
check "Linux: the target finder is refused" code 2
FAKE_UNAME=Darwin
fresh finder
snapshot >"$work/before"
run install --yes nemo
check "macOS: a target of Linux is refused" code 2
run install --dry-run
check "Finder: --dry-run names both files of both entries" [ "$(grep -c '^would create' "$work/out")" -eq 4 ]
run install
check "Finder: no terminal, no --yes: exit 2" code 2
snapshot >"$work/after"
check "Finder: none of these changed anything" cmp -s "$work/before" "$work/after"

run install --yes
check "Finder: install, exit 0" code 0
check "Finder: four lines in the record" [ "$(grep -c '^finder-' "$record")" -eq 4 ]
for mode in new current; do
  check "Finder, $mode: the name of the menu" \
    [ "$(plist_value "$(bundle $mode)/Contents/Info.plist" NSServices 0 NSMenuItem default)" = "Open with Neovim ($mode instance)" ]
  check "Finder, $mode: the selection comes as arguments" \
    [ "$(plist_value "$(bundle $mode)/Contents/document.wflow" actions 0 action ActionParameters inputMethod)" = 1 ]
done
snapshot >"$work/before"
run install --yes finder
snapshot >"$work/after"
check "Finder: install again changes nothing" cmp -s "$work/before" "$work/after"

# What a click runs: the script of the workflow, with the selected paths as its arguments.
files="$work/finder files"
mkdir "$files"
newline='line
break'
# shellcheck disable=SC2016 # not to be expanded
set -- "$files/with space" "$files/it's" "$files/double \"quoted\"" "$files/<a & b>" "$files/@CORE@" \
  "$files/\$HOME \`touch pwned\` \$(touch pwned)" "$files/back\\slash" "$files/*" "$files/-x"
for mode in new current; do
  script=$(plist_value "$(bundle $mode)/Contents/document.wflow" actions 0 action ActionParameters COMMAND_STRING)
  rm -f "$work/log"
  (cd "$files" && in_profile sh -c "$script" - "$@") >"$work/out" 2>&1
  if [ "$mode" = new ]; then
    printf '%s\0' -e "$work/nvim" -- "$@" >"$work/want"
  else
    printf '%s\0' --server /live --remote "$@" >"$work/want"
  fi
  check "Finder, $mode: every name reaches Neovim as it is" cmp -s "$work/want" "$work/log"
done
script=$(plist_value "$(bundle new)/Contents/document.wflow" actions 0 action ActionParameters COMMAND_STRING)
rm -f "$work/log"
in_profile sh -c "$script" - "$files/$newline" >"$work/out" 2>&1
printf '%s\0' -e "$work/nvim" -- "$files/$newline" >"$work/want"
check "Finder, new: a line break in a name" cmp -s "$work/want" "$work/log"
check "Finder: nothing of a name was run" [ -z "$(find "$work" -name 'pwned')" ]

# A Quick Action the user changed stays whole, with both its files.
echo "<!-- mine -->" >>"$(bundle new)/Contents/document.wflow"
snapshot >"$work/before"
run install --yes
check "Finder: a changed one is not overwritten" code 1
check "Finder: and it is named" has "it was changed since it was installed"
run uninstall --yes
check "Finder: a changed one is not removed" code 1
check "Finder: both its files stay" \
  [ -f "$(bundle new)/Contents/Info.plist" -a -f "$(bundle new)/Contents/document.wflow" ]
check "Finder: the other one is gone, with its folders" [ ! -e "$(bundle current)" ]

# A Quick Action of the same name that is not ours gets nothing, not even the file it lacks.
fresh "finder foreign"
mkdir -p "$(bundle new)/Contents"
echo mine >"$(bundle new)/Contents/document.wflow"
run install --yes
check "Finder: a foreign one is left alone" code 1
check "Finder: nothing was added to it" [ "$(ls "$(bundle new)/Contents")" = document.wflow ]
check "Finder: nor changed" [ "$(cat "$(bundle new)/Contents/document.wflow")" = mine ]
check "Finder: the other one is installed" [ -f "$(bundle current)/Contents/document.wflow" ]
: >"$(bundle current)/Contents/added"
: >"$profile/Library/Services/other"
run uninstall --yes
check "Finder: uninstall leaves what was added" [ -f "$(bundle current)/Contents/added" ]
check "Finder: and removes its own files" [ ! -e "$(bundle current)/Contents/document.wflow" ]
check "Finder: and leaves other files" [ -f "$profile/Library/Services/other" -a -f "$(bundle new)/Contents/document.wflow" ]
check "Finder: the record is gone" [ ! -e "$record" ]

# A link in the place of a bundle is not followed.
fresh "finder link"
mkdir -p "$profile/Library/Services" "$profile/elsewhere"
ln -s "$profile/elsewhere" "$(bundle new)"
run install --yes
check "Finder: a link is left alone" [ "$(ls -A "$profile/elsewhere")" = "" ]

# A folder of the clone that menu entries cannot hold.
fresh "finder clone"
good_dir=$tool_dir
# shellcheck disable=SC2016 # not to be expanded
tool_dir="$work/"'clone $(touch pwned)/unix'
mkdir -p "$tool_dir"
cp "$source_dir/open-in-nvim" "$source_dir/file-managers" "$tool_dir"
run install --yes
check "Finder: a folder of the clone with a \$ is refused" code 1
check "Finder: nothing was written for it" [ ! -e "$profile/Library" ]
tool_dir=$good_dir

# On a Mac itself: the files pass plutil, and Automator runs the Quick Action. The core of this copy only writes down
# what it got, so no Neovim and no terminal is involved.
if [ "$(uname -s)" = Darwin ]; then
  fresh "finder automator"
  tool_dir="$work/automator it's & <co>/unix"
  mkdir -p "$tool_dir"
  cp -R "$source_dir/file-managers" "$source_dir/finder" "$tool_dir"
  cat >"$tool_dir/open-in-nvim" <<'LOGGER'
#!/bin/sh
printf '%s\0' "$@" >"$(dirname "$0")/log"
LOGGER
  chmod +x "$tool_dir/open-in-nvim"
  run install --yes
  for mode in new current; do
    check "Finder, $mode: plutil accepts both files" \
      plutil -lint -s "$(bundle $mode)/Contents/Info.plist" "$(bundle $mode)/Contents/document.wflow"
    selected="$files/a file, it's \$HOME"
    : >"$selected"
    rm -f "$tool_dir/log"
    automator -i "$selected" "$(bundle $mode)" >"$work/out" 2>&1
    printf '%s\0' "--$mode" "$selected" >"$work/want"
    check "Finder, $mode: Automator hands the selected file to the core" cmp -s "$work/want" "$tool_dir/log"
  done
fi

real_state >"$work/real-after"
check "the real profile was not touched (Finder)" cmp -s "$work/real-before" "$work/real-after"

FAKE_UNAME=Linux
if [ "$(uname -s)" != Linux ]; then
  echo "skip the rest: those entries are for Linux"
  echo "$passed passed, $failed failed"
  [ "$failed" -eq 0 ]
  exit
fi

# The installer from a folder with spaces, an umlaut, an apostrophe and shell characters in its name.
tool_dir="$work/it's (an) ünusual & odd; folder/unix"
mkdir -p "$tool_dir"
cp "$source_dir/open-in-nvim" "$source_dir/file-managers" "$source_dir/thunar-uca.py" "$tool_dir"

dolphin_entry() { echo "$xdg_data/kio/servicemenus/openinnvim.desktop"; }
nemo_entry() { echo "$xdg_data/nemo/actions/openinnvim-$1.nemo_action"; }
nautilus_entry() { echo "$xdg_data/nautilus/scripts/Open with Neovim ($1 instance)"; }
desktop_entry() { echo "$xdg_data/applications/openinnvim-$1.desktop"; }
all="dolphin nemo thunar nautilus open-with"

# 1. Without a terminal, and the preview.
fresh none
snapshot >"$work/before"
run install dolphin
check "no terminal, no --yes: exit 2" code 2
run install --dry-run dolphin nemo thunar nautilus open-with
check "--dry-run: exit 0" code 0
check "--dry-run names every file" [ "$(grep -c '^would create' "$work/out")" -eq 9 ]
snapshot >"$work/after"
check "neither changed anything" cmp -s "$work/before" "$work/after"
run install --yes konqueror
check "an unknown target: exit 2" code 2
run
check "no action: exit 2" code 2
snapshot >"$work/after"
check "nor did these" cmp -s "$work/before" "$work/after"

# 2. Which file managers are there.
run install --yes --dry-run
check "none found: Open with" [ "$(grep -c 'would create.*/applications/' "$work/out")" -eq 2 ]
ln -s /bin/true "$bin/nemo"
ln -s /bin/true "$bin/thunar"
run install --dry-run
check "found: only those" [ "$(grep -c '^would create' "$work/out")" -eq 4 ]
check "found: Nemo and Thunar" has "found: nemo thunar"
rm "$bin/nemo" "$bin/thunar"

# 3. Questions on a terminal: y for Dolphin, Enter (no) for Nemo.
cat >"$work/ask.py" <<'ASK'
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execv(sys.argv[2], sys.argv[2:])
text = b""
answers = list(sys.argv[1].encode())
while True:
    try:
        part = os.read(fd, 4096)
    except OSError:
        break
    if not part:
        break
    text += part
    if text.endswith(b"[y/N] ") and answers:
        os.write(fd, bytes([answers.pop(0)]).replace(b"-", b"") + b"\n")
sys.stdout.write(text.decode())
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
ASK
fresh ask
in_profile python3 "$work/ask.py" y- "$tool_dir/file-managers" install dolphin nemo >"$work/out" 2>&1
check "asked: yes installs" [ -f "$(dolphin_entry)" ]
check "asked: Enter does not" [ ! -e "$xdg_data/nemo" ]
in_profile python3 "$work/ask.py" - "$tool_dir/file-managers" uninstall >"$work/out" 2>&1
check "asked before removing, too" [ -f "$(dolphin_entry)" ]

# 4. Install everything, twice; the files and their modes.
fresh all
# shellcheck disable=SC2086 # a list of words
run install --yes $all
check "install: exit 0" code 0
check "install: nine lines in the record" [ "$(grep -c -v thunar-file "$record")" -eq 9 ]
check "Dolphin: executable" [ -x "$(dolphin_entry)" ]
check "Nautilus: both executable" [ -x "$(nautilus_entry new)" -a -x "$(nautilus_entry current)" ]
check "Nemo and Open with: not executable" [ ! -x "$(nemo_entry new)" -a ! -x "$(desktop_entry new)" ]
check "no temporary file is left" [ -z "$(find "$profile" -name '.*')" ]
check "no default is set, no cache is built" [ -z "$(find "$profile" -name 'mime*')" ]
if command -v desktop-file-validate >/dev/null 2>&1; then
  check "the .desktop files are valid" desktop-file-validate "$(desktop_entry new)" "$(desktop_entry current)"
else
  echo "skip desktop-file-validate: not here"
fi
if command -v shellcheck >/dev/null 2>&1; then
  check "the Nautilus scripts pass shellcheck" shellcheck -s sh "$(nautilus_entry new)" "$(nautilus_entry current)"
else
  echo "skip shellcheck of the Nautilus scripts: not here"
fi
snapshot >"$work/before"
# shellcheck disable=SC2086
run install --yes $all
snapshot >"$work/after"
check "install again: exit 0" code 0
check "install again: nothing changes" cmp -s "$work/before" "$work/after"

# 5. Clicks. Every path has to reach Neovim as one argument, unchanged.
files="$work/files"
mkdir "$files" "$files/a folder"
newline='line
break'
# shellcheck disable=SC2016 # not to be expanded
set -- "with space" "ümläut ß" "it's" 'double "quoted"' "-x" "--new" "%f %F %% 100%" "a;b & c|d" '$HOME `touch pwned` $(touch pwned)' \
  'back\slash' '#hash' '~' '*' "tab${tab:-	}tab" "$newline"
for name in "$@"; do : >"$files/$name"; done
expect() { # mode, then the paths
  if [ "$1" = new ]; then set -- -e "$work/nvim" -- "$@"; else set -- --server /live --remote "$@"; fi
  case $1 in
    -e) printf '%s\0' "$1" "$2" "$3"; shift 4 ;;
    *) printf '%s\0' "$1" "$2" "$3"; shift 4 ;;
  esac
  printf '%s\0' "$@"
}
reached() { # name of the check; the paths were given to `expect`
  i=0
  while [ ! -e "$work/log" ] && [ $i -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
  if cmp -s "$work/want" "$work/log"; then ok "$1"; else
    fail "$1"
    tr '\0' '|' <"$work/want"; echo
    [ ! -e "$work/log" ] || tr '\0' '|' <"$work/log"; echo
  fi
}
click() { # kind, entry, mode, paths
  rm -f "$work/log"
  (cd "$files" && in_profile python3 "$here/click.py" "$@") >"$work/out" 2>&1
}
abs_all() { # sets the arguments of the caller through `eval`: each name with its folder
  for name in "$@"; do printf "'%s' " "$(printf '%s/%s' "$files" "$name" | sed "s/'/'\\\\''/g")"; done
}
eval "set -- $(abs_all "$@") '$files/a folder'"
for mode in new current; do
  if [ "$mode" = current ]; then
    # The core refuses a line break for a running Neovim (open-in-nvim.test.sh): the rest goes without that name.
    click thunar "$uca" current "$@"
    check "current: with a line break in a name nothing is opened" [ ! -e "$work/log" ]
    check "current: and the reason is named" has "line break"
    count=$#
    while [ "$count" -gt 0 ]; do
      [ "$1" = "$files/$newline" ] || set -- "$@" "$1"
      shift
      count=$((count - 1))
    done
  fi
  expect "$mode" "$@" >"$work/want"
  for kind in dolphin dolphin-sh; do
    click "$kind" "$(dolphin_entry)" "$mode" "$@"
    reached "$kind, $mode: all names and a folder at once"
  done
  click nemo6 "$(nemo_entry "$mode")" "$mode" "$@"
  reached "nemo6, $mode: all names and a folder at once"
  click thunar "$uca" "$mode" "$@"
  reached "thunar, $mode: all names and a folder at once"
  click open-with "$(desktop_entry "$mode")" "$mode" "$@"
  reached "open-with, $mode: all names and a folder at once"
  if command -v gio >/dev/null 2>&1 && gio help launch >/dev/null 2>&1; then
    rm -f "$work/log"
    in_profile "$(command -v gio)" launch "$(desktop_entry "$mode")" "$@" >"$work/out" 2>&1
    reached "open-with, $mode: the same through the real GLib (gio launch)"
  else
    echo "skip gio launch: not here"
  fi
  # Nautilus: names relative to its working directory, as arguments.
  rm -f "$work/log"
  last=$newline
  [ "$mode" = new ] || last="with space"
  (cd "$files" && in_profile "$(nautilus_entry "$mode")" "it's" "-x" "--new" "a folder" "$last") >"$work/out" 2>&1
  expect "$mode" "$files/it's" "$files/-x" "$files/--new" "$files/a folder" "$files/$last" >"$work/want"
  reached "nautilus, $mode: arguments"
  expect "$mode" "$files/with space" "$files/it's" >"$work/want"
  click nemo5 "$(nemo_entry "$mode")" "$mode" "$files/with space" "$files/it's"
  reached "nemo5, $mode: spaces and quotes"
done
rm -f "$work/log"
(cd "$files" && in_profile NAUTILUS_SCRIPT_SELECTED_FILE_PATHS="$files/with space
$files/*
" NAUTILUS_SCRIPT_SELECTED_URIS="file:///1
file:///2
" "$(nautilus_entry new)") >"$work/out" 2>&1
expect new "$files/with space" "$files/*" >"$work/want"
reached "nautilus: the list of paths when there are no arguments"
rm -f "$work/log"
(cd "$files" && in_profile NAUTILUS_SCRIPT_SELECTED_FILE_PATHS="$files/$newline
" NAUTILUS_SCRIPT_SELECTED_URIS="file:///line%0Abreak
" "$(nautilus_entry new)") >"$work/out" 2>&1
check "nautilus: a line break in that list opens nothing" [ ! -e "$work/log" ]
check "nautilus: and says so" has "line break"
rm -f "$work/log"
in_profile "$(nautilus_entry new)" >"$work/out" 2>&1
check "nautilus: no local file opens nothing" [ ! -e "$work/log" ]
check "nothing of a name was run" [ -z "$(find "$work" -name 'pwned')" ]

# 6. Uninstall, twice; what other programs put there stays.
: >"$xdg_data/kio/servicemenus/other.desktop"
run uninstall --dry-run
check "uninstall --dry-run keeps the files" [ -f "$(dolphin_entry)" -a -f "$record" ]
run uninstall --yes
check "uninstall: exit 0" code 0
check "uninstall: only the file of another program is left" \
  [ "$(find "$xdg_data" "$xdg_config" -type f)" = "$xdg_data/kio/servicemenus/other.desktop" ]
check "uninstall: the record is gone" [ ! -e "$record" ]
snapshot >"$work/before"
run uninstall --yes
snapshot >"$work/after"
check "uninstall again: exit 0" code 0
check "uninstall again: nothing changes" cmp -s "$work/before" "$work/after"

# 7. A foreign file, a changed file, a symlink, a moved folder.
fresh foreign
mkdir -p "$xdg_data/nemo/actions" "$xdg_data/applications"
echo mine >"$(nemo_entry new)"
echo target >"$profile/target"
ln -s "$profile/target" "$(nemo_entry current)"
run install --yes nemo open-with
check "foreign files: exit 1" code 1
check "foreign file: named" has "openinnvim-new.nemo_action left as it is"
check "foreign file and symlink: untouched" [ "$(cat "$(nemo_entry new)" "$(nemo_entry current)")" = "mine
target" ]
check "the others are installed all the same" [ -f "$(desktop_entry new)" ]
echo "# my note" >>"$(desktop_entry new)"
run install --yes open-with
check "a changed file: install keeps and names it" has "openinnvim-new.desktop left as it is"
run uninstall --yes
check "a changed file: uninstall exits 1" code 1
check "a changed file: uninstall names it" has "openinnvim-new.desktop left as it is"
check "a changed file: it stays" grep -q "my note" "$(desktop_entry new)"
check "the unchanged one is gone" [ ! -e "$(desktop_entry current)" ]
fresh moved
run install --yes dolphin thunar
old_dir=$tool_dir
tool_dir="$work/moved/unix"
mkdir "$work/moved"
cp -R "$old_dir" "$tool_dir"
run install --yes dolphin thunar
check "folder moved: install again exits 0" code 0
check "folder moved: Dolphin names the new one" grep -F -q "$tool_dir/open-in-nvim" "$(dolphin_entry)"
check "folder moved: Thunar names only the new one" [ "$(grep -c "$tool_dir/open-in-nvim" "$uca")" -eq 2 -a "$(grep -c '<action>' "$uca")" -eq 2 ]
run uninstall --yes
check "folder moved: uninstall takes all" [ -z "$(find "$xdg_data" "$xdg_config" -type f)" ]
rm "$tool_dir/file-managers"
mkdir "$work/100% odd"
cp -R "$old_dir" "$work/100% odd/unix"
tool_dir="$work/100% odd/unix"
run install --yes dolphin
check "a % in the folder: refused" [ "$(cat "$work/code")" = 1 -a ! -e "$(dolphin_entry)" ]
tool_dir=$old_dir

# A folder that cannot be written to: said, nothing recorded, no half file.
if [ "$(id -u)" -ne 0 ]; then
  fresh readonly
  mkdir -p "$xdg_data/nemo/actions"
  chmod 500 "$xdg_data/nemo/actions"
  run install --yes nemo
  check "a write-protected folder: exit 1, no record" [ "$(cat "$work/code")" = 1 -a ! -e "$record" ]
  check "a write-protected folder: named" has "was not written"
  chmod 700 "$xdg_data/nemo/actions"
else
  echo "skip a write-protected folder: root writes everywhere"
fi

# 8. A damaged or forged record never leads to anything else.
fresh record
run install --yes dolphin nemo
echo precious >"$profile/precious"
sum=$(cksum <"$profile/precious" | awk '{ print $1 "-" $2 }')
tab=$(printf '\t')
printf 'dolphin\t%s\t%s\n' "$sum" "$profile/precious" >"$record"
printf '../../precious\t%s\t%s\n' "$sum" "$profile/precious" >>"$record"
printf 'nemo-new\tgarbage\n\001\377 no line\n' >>"$record"
run uninstall --yes
check "forged record: exit 1" code 1
check "forged record: the file it names stays" [ -f "$profile/precious" ]
check "forged record: our own files stay too" [ -f "$(dolphin_entry)" -a -f "$(nemo_entry new)" ]
check "forged record: it is said" has "damaged or names another path"
# A foreign file under our name, with a record that claims it with the right checksum.
echo "[Nemo Action] of the user" >"$(nemo_entry new)"
printf 'nemo-new\t%s\t%s\n' "$(cksum <"$(nemo_entry new)" | awk '{ print $1 "-" $2 }')" "$(nemo_entry new)" >"$record"
run uninstall --yes
check "forged record: a file without our mark stays" [ -f "$(nemo_entry new)" ]
rm "$record"
mkdir "$record"
run uninstall --yes
check "a record that is a folder: exit 1" code 1
rmdir "$record"
run install --yes dolphin
check "a lost record: our unchanged file is taken up again" grep -q "^dolphin$tab" "$record"
run uninstall --yes
check "a lost record: and can be removed" [ ! -e "$(dolphin_entry)" ]

# 9. Thunar: the file of the user.
user_uca() {
  mkdir -p "$xdg_config/Thunar"
  # shellcheck disable=SC2016
  printf '%s\r\n' '<?xml version="1.0" encoding="UTF-8"?>' '<!DOCTYPE actions [ <!ELEMENT actions (action)+> ]>' \
    '<!-- mine: <action> ü -->' '<actions>' '<action a="x>y"><name xml:lang="de">Prüfen &amp; so</name>' \
    '	<unique-id>1-1</unique-id><command>echo "$x" %f</command><patterns>*</patterns><directories/></action>' \
    '  <action/>' '  </actions>' '<!-- end -->' >"$uca"
}
fresh thunar
user_uca
chmod 640 "$uca"
mv "$uca" "$profile/dotfile.xml"
ln -s ../../dotfile.xml "$uca"
cp "$profile/dotfile.xml" "$work/uca-before"
run install --yes thunar
check "Thunar: exit 0" code 0
check "Thunar: the symlink stays" [ -L "$uca" ]
check "Thunar: the mode stays" [ "$(stat -c %a "$profile/dotfile.xml")" = 640 ]
check "Thunar: the backup is the old file" cmp -s "$work/uca-before" "$(find "$xdg_state/openinnvim/backup" -type f)"
# shellcheck disable=SC2016
without_ours='import re, sys
d = open(sys.argv[1], "rb").read()
sys.stdout.buffer.write(re.sub(rb"<action>\n\t<icon>nvim</icon>.*?</action>\n", b"", d, flags=re.S))'
python3 -c "$without_ours" "$uca" >"$work/uca-rest"
check "Thunar: everything else stays byte for byte" cmp -s "$work/uca-before" "$work/uca-rest"
cp "$uca" "$work/uca-installed"
run install --yes thunar
check "Thunar: install again changes nothing" cmp -s "$work/uca-installed" "$uca"
check "Thunar: and makes no second backup" [ "$(find "$xdg_state/openinnvim/backup" -type f | wc -l)" -eq 1 ]
run uninstall --yes
check "Thunar: uninstall gives the old file back" cmp -s "$work/uca-before" "$uca"
check "Thunar: still a symlink with its mode" [ -L "$uca" -a "$(stat -c %a "$profile/dotfile.xml")" = 640 ]

# Thunar writes the file anew when the user edits an action: other layout, empty elements, order.
run install --yes thunar
cat >"$work/rewrite.py" <<'REWRITE'
import sys, xml.etree.ElementTree as ET
from xml.sax.saxutils import escape
out = '<?xml version="1.0" encoding="UTF-8"?>\n<actions>\n'
for a in ET.parse(sys.argv[1]).getroot():
    out += "<action>\n"
    for t in ("icon", "name", "submenu", "unique-id", "command", "description", "range", "patterns"):
        out += "\t<%s>%s</%s>\n" % (t, escape(a.findtext(t) or "", {'"': "&quot;", "'": "&apos;"}), t)
    for t in ("startup-notify", "directories", "audio-files", "image-files", "other-files", "text-files", "video-files"):
        if a.find(t) is not None:
            out += "\t<%s/>\n" % t
    out += "</action>\n"
open(sys.argv[1], "w", encoding="utf-8").write(out + "</actions>\n")
REWRITE
python3 "$work/rewrite.py" "$uca"
run install --yes thunar
check "Thunar rewrote the file: ours are still known" [ "$(grep -c '^unchanged' "$work/out")" -eq 2 ]
sed 's/Open with Neovim (new instance)/My name/' "$profile/dotfile.xml" >"$work/edited" && cat "$work/edited" >"$profile/dotfile.xml"
run uninstall --yes
check "Thunar: an action the user changed stays and is named" has "(Open with Neovim (new instance)) left as it is"
check "Thunar: the other one is gone" [ "$(grep -c 'openinnvim-' "$uca")" -eq 1 ]

# Files it does not touch.
untouched() { # name; the file is $uca
  cp "$uca" "$work/uca-before"
  run install --yes thunar
  if cmp -s "$work/uca-before" "$uca" && code 1 && has "left as it is" && [ ! -e "$record" ]; then ok "$1"; else fail "$1"; fi
}
fresh broken
mkdir -p "$xdg_config/Thunar"
printf '<actions><action></actions>' >"$uca"
untouched "Thunar: broken XML is left alone"
: >"$uca"
untouched "Thunar: an empty file is left alone"
printf '<other/>' >"$uca"
untouched "Thunar: another root is left alone"
printf '<?xml version="1.0" encoding="ISO-8859-1"?><actions><action><name>\374</name></action></actions>' >"$uca"
untouched "Thunar: another encoding is left alone"
printf '<!DOCTYPE actions [<!ENTITY a "b">]><actions>&a;</actions>' >"$uca"
untouched "Thunar: entities are left alone"
printf '<actions><action><unique-id>openinnvim-new</unique-id></action><action><unique-id>openinnvim-current</unique-id></action></actions>' >"$uca"
untouched "Thunar: foreign actions with our id are left alone"
printf '<actions></actions>' >"$uca"
ln "$uca" "$profile/hard"
untouched "Thunar: a file with hard links is left alone"
rm "$profile/hard"
chmod 400 "$uca"
untouched "Thunar: a write-protected file is left alone"
chmod 600 "$uca"
rm "$bin/python3"
untouched "Thunar: without python3 nothing is touched"
check "Thunar: and python3 is named" has "needs python3"
ln -s "$(command -v python3)" "$bin/python3"
printf '<actions/>' >"$uca"
run install --yes thunar
check "Thunar: <actions/> is opened" [ "$(grep -c '<unique-id>' "$uca")" -eq 2 ]
rm "$uca"
ln -s nowhere "$uca"
rm -f "$record"
run install --yes thunar
check "Thunar: a dangling symlink is left alone" [ "$(readlink "$uca")" = nowhere -a ! -e "$xdg_config/Thunar/nowhere" ]

# No file yet: Thunar shows the actions of the system until there is one, so they come along.
fresh system
mkdir -p "$xdg_system/Thunar"
printf '<actions>\n<action><name>Terminal</name><unique-id>t</unique-id></action>\n</actions>\n' >"$xdg_system/Thunar/uca.xml"
run install --yes thunar
check "Thunar, no file: the actions of the system come along" grep -q "<name>Terminal</name>" "$uca"
run uninstall --yes
check "Thunar, no file: it is gone again" [ ! -e "$uca" ]
run install --yes thunar
sed 's/<name>Terminal</<name>Mine</' "$uca" >"$work/edited" && cat "$work/edited" >"$uca"
run uninstall --yes
check "Thunar, no file: with an edit of the user it stays" grep -q "<name>Mine</name>" "$uca"
check "Thunar, no file: ours are gone from it" [ "$(grep -c openinnvim "$uca")" -eq 0 ]

real_state >"$work/real-after"
check "the real profile was not touched" cmp -s "$work/real-before" "$work/real-after"

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
