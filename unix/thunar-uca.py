#!/usr/bin/env python3
# unix/thunar-uca.py -- the two actions of openinnvim in the custom actions of Thunar (uca.xml), for unix/file-managers.
#
#   thunar-uca.py [--dry-run] install   <uca.xml> <backup dir> <core> <digest new> <digest current>
#   thunar-uca.py [--dry-run] uninstall <uca.xml> <backup dir> <created: 0|1> <digest new> <digest current>
#
# A digest is what the last install printed for the action, `-` for none. Output, one per line, separated by tabs:
# `<id> <status> <digest>`, `file created`, `file removed`, `backup <path>`. Exit 1 with one line on stderr when the
# file is one this script does not touch; nothing is written then.
#
# The file belongs to the user. It is parsed only to find positions; the edit cuts and inserts bytes, so everything
# that is not ours stays byte for byte. An action is ours by its <unique-id>, and unchanged as long as the digest of
# its content fits; the digest ignores layout, because Thunar writes the whole file anew when the user edits an action.
# Needs only the standard library (expat).

import hashlib
import os
import shutil
import stat
import sys
import tempfile
import time
from xml.parsers import expat
from xml.sax.saxutils import escape

ACTIONS = (
    ("openinnvim-new", "Open with Neovim (new instance)", "--new"),
    ("openinnvim-current", "Open with Neovim (current instance)", "--current"),
)
TYPES = ("directories", "audio-files", "image-files", "other-files", "text-files", "video-files")
FLAGS = TYPES + ("startup-notify",)
EMPTY = b'<?xml version="1.0" encoding="UTF-8"?>\n<actions>\n</actions>\n'
MAX_SIZE = 4 * 1024 * 1024


class Refused(Exception):
    pass


class Uca:
    """The positions in a uca.xml: `items` is a list of (start, end, unique-id, digest)."""

    def __init__(self, data):
        self.items = []
        self.root_end = None  # where the closing tag of <actions> starts
        self.root_open = None  # (start, end) of a root written as <actions/>
        self._data = data
        self._stack = []
        self._fields = None
        try:
            data.decode("utf-8")
        except UnicodeDecodeError:
            raise Refused("it is not UTF-8")
        parser = expat.ParserCreate()
        parser.buffer_text = True
        parser.XmlDeclHandler = self._declaration
        parser.EntityDeclHandler = self._entity
        parser.StartElementHandler = self._start
        parser.EndElementHandler = self._end
        parser.CharacterDataHandler = self._text
        self._parser = parser
        try:
            parser.Parse(data, True)
        except expat.ExpatError as err:
            raise Refused("it is not valid XML (%s)" % err)

    def _declaration(self, _version, encoding, _standalone):
        if encoding and encoding.lower() != "utf-8":
            raise Refused("its encoding is %s, not UTF-8" % encoding)

    def _entity(self, *_args):
        raise Refused("it declares XML entities")

    def _start(self, tag, attributes):
        at = self._parser.CurrentByteIndex
        if not self._stack:
            if tag != "actions":
                raise Refused("its root is <%s>, not <actions>" % tag)
            self._root = at
        elif len(self._stack) == 1 and tag == "action":
            self._fields = []
            self._action = at
        elif self._fields is not None:
            self._fields.append([len(self._stack), tag, sorted(attributes.items()), ""])
        self._stack.append(tag)

    def _text(self, text):
        if self._fields and len(self._stack) > 2:
            self._fields[-1][3] += text

    def _end(self, tag):
        self._stack.pop()
        at = self._parser.CurrentByteIndex
        if not self._stack:
            if self._is_empty(self._root, at):
                self.root_open = (self._root, at)
            else:
                self.root_end = at
        elif len(self._stack) == 1 and self._fields is not None:
            ids = [f[3].strip() for f in self._fields if f[0] == 2 and f[1] == "unique-id"]
            end = at if self._is_empty(self._action, at) else tag_end(self._data, at)
            self.items.append((self._action, end, ids[0] if ids else "", digest(self._fields)))
            self._fields = None

    def _is_empty(self, start, at):
        """Whether the element from `start` is written as <x/>: expat then reports its end after the tag, not at it."""
        return self._data[at - 2 : at] == b"/>" and tag_end(self._data, start) == at

    def find(self, unique_id):
        return [item for item in self.items if item[2] == unique_id]


def tag_end(data, at):
    """The position after the tag at `at`; a `>` inside a quoted attribute does not end it."""
    quote = None
    for i in range(at, len(data)):
        c = data[i : i + 1]
        if quote:
            if c == quote:
                quote = None
        elif c in (b'"', b"'"):
            quote = c
        elif c == b">":
            return i + 1
    raise Refused("a tag does not end")


def digest(fields):
    """What an action means, without layout, order and the empty or default elements Thunar adds on its own."""
    kept = []
    for depth, tag, attributes, text in fields:
        if tag not in FLAGS and not attributes and (not text.strip() or (tag == "range" and text == "*")):
            continue
        kept.append((depth, tag, attributes, "" if tag in FLAGS else text))
    return hashlib.sha256(repr(sorted(kept)).encode("utf-8", "surrogateescape")).hexdigest()


def block(unique_id, name, option, core):
    lines = [
        "<action>",
        "\t<icon>nvim</icon>",
        "\t<name>%s</name>" % escape(name),
        "\t<submenu></submenu>",
        "\t<unique-id>%s</unique-id>" % unique_id,
        # Thunar puts each path in as an argument quoted for the shell, so %F stands without quotes of its own.
        "\t<command>%s</command>" % escape('"%s" %s %%F' % (core, option)),
        "\t<description></description>",
        "\t<range>*</range>",
        "\t<patterns>*</patterns>",
    ]
    lines += ["\t<%s/>" % t for t in TYPES]
    return ("\n".join(lines) + "\n</action>\n").encode("utf-8")


def cut(data, item):
    """`data` without the action, and without the line end after it (which came with it)."""
    start, end = item[0], item[1]
    if data[end : end + 1] == b"\n":
        end += 1
    return data[:start] + data[end:]


def insert(data, new):
    uca = Uca(data)
    if uca.root_open:
        start, end = uca.root_open
        tag = data[start:end]
        opened = tag[: tag.rindex(b"/")].rstrip() + b">"
        return data[:start] + opened + b"\n" + new + b"</actions>" + data[end:]
    return data[: uca.root_end] + new + data[uca.root_end :]


def read(path):
    """The bytes of the user's file and its stat, or (None, None) when there is none."""
    if not os.path.lexists(path):
        return None, None
    real = os.path.realpath(path)
    if not os.path.exists(real):
        raise Refused("it is a symlink to a file that does not exist")
    info = os.stat(real)
    if not stat.S_ISREG(info.st_mode):
        raise Refused("it is not a regular file")
    if info.st_size > MAX_SIZE:
        raise Refused("it is larger than %d bytes" % MAX_SIZE)
    with open(real, "rb") as f:
        return f.read(), info


def check_writable(path, info):
    real = os.path.realpath(path)
    if info.st_uid != os.geteuid():
        raise Refused("it belongs to another user")
    if not info.st_mode & stat.S_IWUSR or not os.access(real, os.W_OK):
        raise Refused("it is write-protected")
    if info.st_nlink > 1:
        raise Refused("it has hard links, which a safe write would cut")


def system_file():
    """The actions Thunar shows while the user has no file of their own: a new file starts with them."""
    for folder in (os.environ.get("XDG_CONFIG_DIRS") or "/etc/xdg").split(":"):
        path = os.path.join(folder, "Thunar", "uca.xml")
        if folder.startswith("/") and os.path.isfile(path):
            try:
                with open(path, "rb") as f:
                    data = f.read(MAX_SIZE)
                Uca(data)
                return data
            except (OSError, Refused):
                break
    return EMPTY


def backup(folder, data):
    os.makedirs(folder, mode=0o700, exist_ok=True)
    fd, path = tempfile.mkstemp(prefix=time.strftime("uca.xml.%Y%m%d-%H%M%S."), dir=folder)
    with os.fdopen(fd, "wb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    print("backup\t%s" % path)


def write(path, old, info, new, folder):
    """Replace the file in one step; a symlink stays one, and mode, group and attributes stay as they were."""
    if old is not None:
        check_writable(path, info)
        backup(folder, old)
    real = os.path.realpath(path)
    os.makedirs(os.path.dirname(real), mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".uca.xml.", dir=os.path.dirname(real))
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(new)
            f.flush()
            if info is not None:
                if os.fstat(f.fileno()).st_gid != info.st_gid:
                    os.fchown(f.fileno(), -1, info.st_gid)
                shutil.copystat(real, tmp)
                os.utime(tmp)
            os.fsync(f.fileno())
        if read(path)[0] != old:
            raise Refused("it changed while it was being edited")
        os.replace(tmp, real)
    except BaseException:
        os.unlink(tmp)
        raise


def others(data):
    return [data[i[0] : i[1]] for i in Uca(data).items if i[2] not in [a[0] for a in ACTIONS]]


def install(path, folder, core, *recorded, dry):
    old, info = read(path)
    data = system_file() if old is None else old
    before = others(data)
    report = []
    for (unique_id, name, option), known in zip(ACTIONS, recorded):
        new = block(unique_id, name, option, core)
        want = Uca(b"<actions>" + new + b"</actions>").items[0][3]
        found = Uca(data).find(unique_id)
        if not found:
            status = "create"
            data = insert(data, new)
        elif len(found) == 1 and found[0][3] == want:
            status = "same"
        elif known == "-":
            status = "foreign"
        elif len(found) == 1 and found[0][3] == known:
            status = "update"
            start, end = found[0][:2]
            data = data[:start] + new.rstrip(b"\n") + data[end:]
        else:
            status = "changed"
        report.append((unique_id, status, want))
    if any(status in ("create", "update") for _, status, _ in report):
        if others(data) != before:
            raise Refused("the edit would have changed other actions")
        if old is not None:
            check_writable(path, info)
        if not dry:
            write(path, old, info, data, folder)
            if old is None:
                print("file\tcreated")
    return report


def uninstall(path, folder, created, *recorded, dry):
    old, info = read(path)
    if old is None:
        return [(a[0], "gone", k) for a, k in zip(ACTIONS, recorded) if k != "-"]
    data = old
    before = others(data)
    report = []
    for (unique_id, _, _), known in zip(ACTIONS, recorded):
        if known == "-":
            continue
        found = Uca(data).find(unique_id)
        if not found:
            status = "gone"
        elif len(found) == 1 and found[0][3] == known:
            status = "remove"
            data = cut(data, found[0])
        else:
            status = "changed"
        report.append((unique_id, status, known))
    if data != old:
        if others(data) != before:
            raise Refused("the edit would have changed other actions")
        check_writable(path, info)
        if not dry:
            # A file an install made goes again, but only when nothing is left except what it started with.
            if created == "1" and data in (EMPTY, system_file()) and not os.path.islink(path):
                backup(folder, old)
                os.unlink(path)
                print("file\tremoved")
            else:
                write(path, old, info, data, folder)
    return report


def main(argv):
    dry = argv[:1] == ["--dry-run"]
    argv = argv[1:] if dry else argv
    if len(argv) != 6 or argv[0] not in ("install", "uninstall"):
        print("thunar-uca.py is run by unix/file-managers", file=sys.stderr)
        return 2
    try:
        report = (install if argv[0] == "install" else uninstall)(*argv[1:], dry=dry)
    except (Refused, OSError, UnicodeError) as err:
        print("%s left as it is: %s" % (argv[1], err), file=sys.stderr)
        return 1
    for line in report:
        print("\t".join(line))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
