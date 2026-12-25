#!/usr/bin/python3 -I
"""Asks Writer and Calc what is open and not saved. Runs in their box, because it listens to a program that has read
strangers' files. One line of JSON comes out. Before that comes an empty line, as soon as the person can type again.

   unsaved.py count        how many
   unsaved.py keep FOLDER  puts a copy of each into this folder. The document itself stays as it is, open and unsaved
"""
import json
import os
import re
import shutil
import sys

sys.path.append('/usr/lib/python3/dist-packages')
import uno                                            # noqa: E402
import unohelper                                      # noqa: E402
from com.sun.star.beans import PropertyValue          # noqa: E402
from com.sun.star.connection import NoConnectException  # noqa: E402
from com.sun.star.datatransfer import DataFlavor      # noqa: E402
from com.sun.star.frame import XStatusListener        # noqa: E402
from com.sun.star.util import URL                     # noqa: E402

PLAIN = DataFlavor('text/plain;charset=utf-16', 'Unicode-Text', uno.getTypeByName('string'))
RESCUED = os.path.expanduser('~/.config/libreoffice/4/user/backup')
KINDS = (  # what it is, how it is written, and the format of its own that can hold all of it
    ('com.sun.star.sheet.SpreadsheetDocument', 'Calc MS Excel 2007 XML', '.xlsx', 'calc8', '.ods'),
    ('com.sun.star.text.WebDocument', 'HTML', '.html', 'writerweb8_writer', '.odt'),
    ('com.sun.star.text.GlobalDocument', 'writerglobal8', '.odm', 'writerglobal8_writer', '.odt'),
    ('com.sun.star.text.GenericTextDocument', 'MS Word 2007 XML', '.docx', 'writer8', '.odt'))


def program():
    """The running program: a way to make its objects, and every document that is open in it."""
    near = uno.getComponentContext()
    ask = near.ServiceManager.createInstanceWithContext('com.sun.star.bridge.UnoUrlResolver', near)
    far = ask.resolve('uno:pipe,name=cifer;urp;StarOffice.ComponentContext')
    new = lambda what: far.ServiceManager.createInstanceWithContext('com.sun.star.' + what, far)
    found, all_ = [], new('frame.Desktop').Components.createEnumeration()
    while all_.hasMoreElements():
        d = all_.nextElement()
        if hasattr(d, 'storeToURL') and hasattr(d, 'isModified') and d not in found:        # it comes once for each window
            found.append(d)
            turn(new, d)
    return new, found


def rescued():
    """After a crash, what LibreOffice wrote down for itself every few minutes, until the person has said what to do with it.
    Its .bak files are something else: the saved file as it was before."""
    return sorted(f for f in os.listdir(RESCUED) if not f.endswith('.bak')) if os.path.isdir(RESCUED) else []


class Sign(unohelper.Base, XStatusListener):
    """Whether an order can be given right now."""
    on = None

    def statusChanged(self, e):
        self.on = e.IsEnabled

    def disposing(self, e):
        pass


def can(new, d, order):
    at, sign = URL(), Sign()
    at.Complete = '.uno:' + order
    at = new('util.URLTransformer').parseStrict(at)[1]
    way = d.CurrentController.Frame.queryDispatch(at, '', 0)
    if way:
        way.addStatusListener(sign, at)
        way.removeStatusListener(sign, at)
    return sign.on


def writing(new, d):
    """Whether somebody is in the middle of a cell. Until Enter, the table does not know about it."""
    return hasattr(d, 'Sheets') and d.CurrentController and can(new, d, 'InsertMode')


def noting(new, d):
    """The same for a comment on a cell, or a text box."""
    return hasattr(d, 'Sheets') and d.CurrentController and can(new, d, 'SpacePara1')


def turn(new, d):
    """With a table in two windows, a formula can wait in the one behind. Then that is the window to ask."""
    now, some = d.CurrentController, []
    all_ = d.getControllers() if hasattr(d, 'Sheets') else None
    while all_ and all_.hasMoreElements():
        some.append(all_.nextElement())
    for c in some if len(some) > 1 and not writing(new, d) else []:
        d.CurrentController = c
        if writing(new, d):
            return
        d.CurrentController = now


def settle(new, d):
    """What is typed into a cell, a comment or the title of a chart belongs to the document only once the person is done with
    it, and people leave without that. This puts it in for as long as the copy takes, and gives back what takes it out again.
    What they have open stays open, with the caret where it is. Text boxes need nothing: they tell what is typed by themselves."""
    if d.supportsService('com.sun.star.chart2.ChartDocument'):
        return title(d) if d.CurrentController else None
    if writing(new, d):
        return cell(new, d)
    return note(d) if noting(new, d) else None


class Unfinished(Exception):
    """A formula in a book with several sheets. While it is written, people turn to another sheet to point at a cell there, and
    LibreOffice does not say which one it belongs to."""


def quietly(d, *steps):
    """Does it without an entry in the list of what the person can undo. Each step on its own, because LibreOffice opens the
    list again after the first."""
    log = d.UndoManager             # a name of its own: when nobody holds it any more, it is unlocked
    for do in steps:
        log.lock()
        try:
            do()
        finally:
            log.unlock()
    return True


def cell(new, d):
    c, log = d.CurrentController, d.UndoManager
    typed, at, sheet = typing(new, d), cursor(c), c.ActiveSheet
    if typed == at.FormulaLocal or '{%s}' % typed == at.FormulaLocal:
        return None
    if d.Sheets.Count > 1 and re.match(r'=|[+-]($|.*([-+*/^&(]|[.!]\$?[a-z]))', typed, re.I):
        raise Unfinished
    if at.String and typed[:1] != '=' and not plain(at):
        log.enterUndoContext('sealing')
        try:
            change(at, typed)
        finally:
            log.leaveUndoContext()

        def undo():                 # only this brings all the colours back
            if log.isUndoPossible() and log.getCurrentUndoActionTitle() == 'sealing':       # and never what the person did
                log.undo()
                log.clearRedo()
                return True
        return undo
    was, kind, number, look = at.Formula, at.Type.value, at.Value, at.NumberFormat
    area = sheet.createCursorByRange(at)
    area.collapseToCurrentArray()
    many = area.ArrayFormula.strip('{}')            # one formula for several cells
    write = lambda name, what, where=at: lambda: setattr(where, name, what)

    def take():
        if many:
            quietly(d, write('ArrayFormula', '', area), write('ArrayFormula', many, area))
        else:
            quietly(d, write('Value', number) if kind == 'VALUE' else write('Formula', was))
        if at.NumberFormat != look:                 # a date brings its own
            quietly(d, write('NumberFormat', look))
        return True
    if many:
        quietly(d, write('ArrayFormula', '', area))
    quietly(d, write('FormulaLocal', typed))
    if at.Error in HALF:
        quietly(d, write('String', typed))
    elif many:
        quietly(d, write('ArrayFormula', at.Formula, area))
    mine, steps = at.Formula, len(log.getAllUndoActionTitles())
    # Unless the person finished it meanwhile. Then what is there now is theirs.
    return lambda: (at.Formula, len(log.getAllUndoActionTitles())) == (mine, steps) and take()


# How LibreOffice counts what is wrong with a formula that just stops, and with a name that nobody knows. In =5x3 it is not even
# a name, and then the copy could not be opened.
HALF = (501, 507, 508, 509, 510, 511, 512, 520, 525)


def typing(new, d):
    """All that stands in the cell that is open, as far as somebody typed it. The table does not know, and to read it all of it
    has to be marked. So a sign that nobody can see goes in where the caret is. Taking it back brings the caret back as well."""
    c = d.CurrentController
    marked = words(c.getTransferable())
    say(new, d, 'InsertZWSP')
    say(new, d, 'SelectAll')
    before, _, after = words(c.getTransferable()).partition('\u200b')
    say(new, d, 'Undo')
    if not marked:
        return before + after
    if not before + after:
        say(new, d, 'SelectAll')
        return marked
    keys = keyboard(new, d)
    if not after and completed(c, before + marked):             # by the table. Nobody typed that
        if keys:
            say(new, d, 'SelectAll')
            say(new, d, 'Delete')
            keys(TEXT=before)
        return before
    if before.startswith(('=', '+', '-')) and re.fullmatch(r"(.*[.!])?\$?[A-Z]{1,3}\$?\d+(:.*)?", marked, re.I):
        for _ in range(8):          # the cell it points at. After eight turns it is what it was, and marked like before
            say(new, d, 'ToggleRelative')
    else:
        for _ in marked if keys and len(marked) < 500 else '':
            if len(words(c.getTransferable())) < len(marked):
                keys(KEYCODE='SHIFT+LEFT')
    return before + marked + after


def completed(c, all_):
    at = cursor(c)
    column = c.ActiveSheet.Columns.getByIndex(at.CellAddress.Column)
    same = column.createSearchDescriptor()
    same.SearchString, same.SearchWords = all_, True
    return at.Type.value == 'EMPTY' and column.findFirst(same) is not None


def keyboard(new, d):
    """Types into the table, if it is the one in front."""
    try:
        if new('frame.Desktop').getCurrentFrame() != d.CurrentController.Frame:
            return None
        grid = new('ui.test.UITest').getTopFocusWindow().getChild('grid_window')
    except Exception:  # noqa: BLE001  the caret stands right without it. Only a mark is lost
        return None
    return lambda **how: grid.executeAction('TYPE', tuple(PropertyValue(k, 0, v, 0) for k, v in how.items()))


def cursor(c):
    """The cell that is being typed in. When several are marked, only the view knows which of them it is."""
    front, sheets = (lambda v: (int(v[1]), v[3:]))(c.getViewData().split(';'))
    x, y = re.split(r'[/+]', sheets[front])[:2]
    return c.ActiveSheet.getCellByPosition(int(x), int(y))


def words(some):
    return some.getTransferData(PLAIN) or ''


def pieces(at):
    """What is in a cell, step by step as the caret goes through it. A link is one step."""
    lines, out = at.createEnumeration(), []
    while lines.hasMoreElements():
        out += ['\n'] if out else []
        parts = lines.nextElement().createEnumeration()
        while parts.hasMoreElements():
            p = parts.nextElement()
            out.append((p.String,) if p.TextPortionType == 'TextField' else p.String)
    return out


def plain(at):
    """Whether a cell looks the same all over."""
    return len(pieces(at)) < 2 and not any(isinstance(p, tuple) for p in pieces(at))


def change(at, typed):
    """Writes only what differs, so that the rest keeps its colours and its links."""
    steps = [x for p in pieces(at) for x in p]
    a, b = 0, len(steps)
    while a < b and typed.startswith(steps[a]):
        typed = typed[len(steps[a]):]
        a += 1
    while a < b and typed.endswith(steps[b - 1]):
        typed = typed[:len(typed) - len(steps[b - 1])]
        b -= 1
    wide = lambda some: sum(2 if len(x) == 1 and x > '\uffff' else 1 for x in some)
    here = at.createTextCursor()
    here.gotoStart(False)
    here.goRight(wide(steps[:a]), False)
    here.goRight(wide(steps[a:b]), True)
    here.String = typed


def note(d):
    c = d.CurrentController
    here, all_ = cursor(c).CellAddress, c.ActiveSheet.Annotations
    for n in [all_.getByIndex(i) for i in range(all_.Count)]:
        if n.IsVisible or (n.Position.Column, n.Position.Row) == (here.Column, here.Row):
            now, was = n.AnnotationShape.String, n.String       # its box knows what is typed
            if now != was:
                quietly(d, lambda: setattr(n, 'String', now))
                return lambda: quietly(d, lambda: setattr(n, 'String', was))
    return None


def title(d):
    """While a title is typed, the chart shows it, and the title itself does not know."""
    shown, name, diagram = {}, d.CurrentController.getSelection(), d.getFirstDiagram()

    def look(group):
        for x in (group.getByIndex(i) for i in range(group.Count)):
            if getattr(x, 'Name', '').endswith('Title='):
                shown[x.Name] = x.String
            elif hasattr(x, 'getByIndex'):
                look(x)
    look(d.DrawPage)
    if not isinstance(name, str) or name not in shown:
        return None
    axis = re.search(r'CS=(\d+):Axis=(\d+),(\d+)', name)         # the names say whose title it is
    mine = d if ':' not in name else diagram
    if axis:
        which, n, i = map(int, axis.groups())
        mine = diagram.getCoordinateSystems()[which].getAxisByDimension(n, i)
    mine = mine.getTitleObject()
    was = mine.getText()
    if ''.join(p.String for p in was) == shown[name]:
        return None
    new = was[0].createClone()
    new.String = shown[name]
    quietly(d, lambda: mine.setText((new,)))
    return lambda: quietly(d, lambda: mine.setText(was))


def top(d):
    while hasattr(d, 'getParent') and d.getParent():
        d = d.getParent()
    return d


def say(new, d, order, **how):
    new('frame.DispatchHelper').executeDispatch(d.CurrentController.Frame, '.uno:' + order, '', 0, tuple(PropertyValue(k, 0, v, 0) for k, v in how.items()))


def copy(d, where):
    kind = next((k for k in KINDS if d.supportsService(k[0])), None)
    if not kind:
        return None
    name, end = os.path.splitext(uno.fileUrlToSystemPath(d.URL).rsplit('/', 1)[-1]) if d.URL.startswith('file:') else ('', kind[2])
    about = {a.Name: a.Value for a in d.Args}
    # As what it was. But plain text holds one sheet and no colours, and a kind it can read but not write is no use here.
    own = about.get('FilterName', '') if name else ''
    ways = [(kind[1], kind[2]), (kind[3], kind[4])]
    if own and not own.startswith('Text'):
        ways = [(own, end), ways[1]]
    for way, end in ways:
        how = [PropertyValue('FilterName', 0, way, 0)]
        if way.startswith('HTML'):          # with its pictures inside, because only one file is kept
            how.append(PropertyValue('FilterOptions', 0, 'EmbedImages', 0))
        if about.get('EncryptionData'):     # what had a password keeps it. A copy that anyone can open would be worse than none
            how.append(PropertyValue('EncryptionData', 0, uno.Any('[]com.sun.star.beans.NamedValue', about['EncryptionData']), 0))
        try:
            d.storeToURL(uno.systemPathToFileUrl(where + end), tuple(how))
        except Exception:  # noqa: BLE001  LibreOffice has many names for "I cannot write this"
            continue
        return {'file': os.path.basename(where) + end, 'name': name[:400], 'first': '' if name or not hasattr(d, 'Text') else d.Text.String[:400], 'end': end}
    return None


def main(verb, folder=None):
    try:
        new, found = program()
    except NoConnectException:
        new, found = None, []
    if not found:
        left = rescued()
        if verb == 'count':
            return {'found': len(left), 'failed': 0}
        for f in left:
            shutil.copyfile(os.path.join(RESCUED, f), os.path.join(folder, f), follow_symlinks=False)
        # "contract.docx_001.odt" was contract.docx, and "untitled_001.odt" had no name.
        names = {f: re.sub(r'(\.\w{1,5})?_\d+$', '', os.path.splitext(f)[0]) for f in left}
        return {'found': [{'file': f, 'name': '' if n == 'untitled' else n, 'first': '', 'end': os.path.splitext(f)[1]} for f, n in names.items()], 'failed': 0}
    # A chart that is being edited, or a table inside a letter, is a document as well. It is kept with the one it is part of.
    whole = [d for d in found if top(d) == d]
    busy = lambda *more: [top(d) for d in found if d.isModified() or any(is_(new, d) for is_ in (noting, *more))]
    if verb == 'count':
        at_work = busy(writing)
        return {'found': sum(1 for d in whole if d in at_work), 'failed': 0}
    back, lost = [], 0
    try:
        for d in found:
            changed = d.isModified()
            try:
                back.append((d, changed, settle(new, d)))
            except Unfinished:
                lost += 1
                d.setModified(changed)
        print(flush=True)
        kept = busy()
        out = [copy(d, '%s/%d' % (folder, n)) for n, d in enumerate(whole) if d in kept]
    finally:
        for d, changed, undo in back:
            try:
                if undo and undo() and not changed:             # it is as it was, so closing it needs no question
                    d.setModified(False)
            except Exception:  # noqa: BLE001  the copies are made, and the next one wants its own back too
                pass
    return {'found': [o for o in out if o], 'failed': out.count(None) + lost}


print(json.dumps(main(*sys.argv[1:])))
