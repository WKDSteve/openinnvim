#!/usr/bin/env python3
# tests/unix/click.py -- does what a file manager does with an entry of unix/file-managers when it is clicked: read the
# entry, put the selected paths into its command, run it. A stand-in after the sources named in docs/unix.md, not the
# file manager itself.
#
#   click.py dolphin|dolphin-sh|nemo6|nemo5|thunar|open-with <entry file> <new|current> <path>...

import configparser
import re
import shlex
import subprocess
import sys
import xml.etree.ElementTree as ET


def nemo6(path):  # eel_str_escape_shell_characters
    return re.sub(r"([ \t'\"\\#])", r"\\\1", path).replace("\n", "'\n'")


def nemo5(path):  # eel_str_escape_quotes, then eel_str_escape_spaces
    return re.sub(r"(['\" ])", r"\\\1", path)


def main(kind, entry, which, *paths):
    if kind == "thunar":
        items = [a for a in ET.parse(entry).getroot() if a.findtext("unique-id") == "openinnvim-" + which]
        command = items[0].findtext("command")
    else:
        keys = configparser.RawConfigParser(comment_prefixes="#")
        keys.optionxform = str
        with open(entry, encoding="utf-8") as f:
            keys.read_file(f)
        group = {"nemo6": "Nemo Action", "nemo5": "Nemo Action", "open-with": "Desktop Entry"}
        command = keys[group.get(kind, "Desktop Action openinnvim-" + which)]["Exec"]
    assert command.count("%") == 1 and command.endswith(" %F"), command
    quote = {"nemo6": nemo6, "nemo5": nemo5}.get(kind, shlex.quote)
    line = command[: -len("%F")] + " ".join(quote(p) for p in paths)
    # Thunar always runs a shell, KIO one when it finds shell syntax; GLib and Nemo split the line themselves.
    argv = ["/bin/sh", "-c", line] if kind in ("thunar", "dolphin-sh") else shlex.split(line)
    return subprocess.run(argv).returncode


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
