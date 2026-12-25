#!/usr/bin/python3
"""Documents that a stranger might send, and a hand inside the box they are opened in. Tests only.
   office.py make FOLDER       an honest Word file and an Excel file, hostile ones, and a picture
   office.py open FILE...      opens them the way the file manager does
   office.py try [outside|elsewhere]   every way out, tried from inside the box, by an ordinary program to see that the ways are
                               real, or from the box of a file that lies elsewhere
   office.py loose [lure]      a person's own settings that allow every macro
   office.py lure FILE...      the same box without the locks in our settings, to see that a hostile document would work
   office.py locks             the locked settings, as the program sees them
   office.py text [lure]       what the open documents say
   office.py update [lure]     asks for the contents of every link in them
   office.py type WORDS        writes into every open document, saved ones and new ones
   office.py new KIND...       new documents: swriter, scalc, swriter/web with a picture in it
   office.py chart             a table with a chart, saved, opened and saved again. How many charts are in each file
   office.py edit              opens that table and changes the chart, which stays open
   office.py lock WORDS        a document with a password, open and changed
   office.py saving            opens the window that asks where to save
   office.py keep              seals the files, and says what is in "Unsaved documents"
   office.py swap folder|file|pipe  puts a link or a pipe where the copies are expected, the way a program that was taken over would
   office.py comment WORDS     is writing a comment on a cell of the new table
   office.py typing [CASE...]  seals while somebody types in a cell, and has them type on after that
   office.py title WORDS [new] types these words into the title of the chart that is open
   office.py planted           seals, has the box put links in the place of its files, and opens the session on top of them
   office.py spoiled           seals a Vault folder that the box changes under its hands, and opens it again
   office.py grown             seals, and one of the files grows to five gigabytes meanwhile
   office.py busy              seals a browser profile that is in use, and one that a crash left behind
   office.py swell             seals ten documents after a crash. Each copy grows to half a gigabyte right before it is read
   office.py note              has it write down what a crash would cost
   office.py hang | crash"""
import json
import os
import pathlib
import re
import shutil
import sqlite3
import struct
import subprocess
import sys
import zipfile
import zlib

sys.path.insert(0, '/usr/lib/cifer')
import office  # noqa: E402  the box itself
HOME = os.path.expanduser('~')
SPACES = 'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:xlink="http://www.w3.org/1999/xlink" xmlns:script="urn:oasis:names:tc:opendocument:xmlns:script:1.0" xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" xmlns:dom="http://www.w3.org/2001/xml-events" xmlns:ooo="http://openoffice.org/2004/office" office:version="1.3"'
HEAD = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
CT, REL, DOC = 'http://schemas.openxmlformats.org/package/2006/content-types', 'http://schemas.openxmlformats.org/package/2006/relationships', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'


def pack(path, parts):
    with zipfile.ZipFile(path, 'w') as z:
        for name, text in parts:
            z.writestr(name, text)


def word(path, body):
    pack(path, [('[Content_Types].xml', HEAD + f'<Types xmlns="{CT}"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/></Types>'),
                ('_rels/.rels', HEAD + f'<Relationships xmlns="{REL}"><Relationship Id="r1" Type="{DOC}/officeDocument" Target="word/document.xml"/></Relationships>'),
                ('word/_rels/document.xml.rels', HEAD + f'<Relationships xmlns="{REL}"><Relationship Id="s1" Type="{DOC}/settings" Target="settings.xml"/></Relationships>'),
                ('word/settings.xml', HEAD + f'<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="{DOC}"/>'),
                ('word/document.xml', HEAD + f'<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="{DOC}" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>{body}</w:body></w:document>')])


def make(folder):
    os.makedirs(folder, exist_ok=True)
    line = lambda t: f'<w:p><w:r><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri"/></w:rPr><w:t>{t}</w:t></w:r></w:p>'
    word(folder + '/contract.docx', line('The parties agree.'))
    S = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'
    pack(folder + '/figures.xlsx', [('[Content_Types].xml', HEAD + f'<Types xmlns="{CT}"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>'),
                                    ('_rels/.rels', HEAD + f'<Relationships xmlns="{REL}"><Relationship Id="r1" Type="{DOC}/officeDocument" Target="xl/workbook.xml"/></Relationships>'),
                                    ('xl/_rels/workbook.xml.rels', HEAD + f'<Relationships xmlns="{REL}"><Relationship Id="r1" Type="{DOC}/worksheet" Target="worksheets/sheet1.xml"/></Relationships>'),
                                    ('xl/workbook.xml', HEAD + f'<workbook xmlns="{S}" xmlns:r="{DOC}"><sheets><sheet name="Fees" sheetId="1" r:id="r1"/></sheets></workbook>'),
                                    ('xl/worksheets/sheet1.xml', HEAD + f'<worksheet xmlns="{S}"><sheetData><row r="1"><c r="A1"><v>40</v></c><c r="B1"><v>2</v></c><c r="C1"><f>A1+B1</f></c></row></sheetData></worksheet>')])
    text = 'mimetype', 'application/vnd.oasis.opendocument.text'
    entry = lambda p, t: f'<manifest:file-entry manifest:full-path="{p}" manifest:media-type="{t}"/>'
    listed = lambda *more: ('META-INF/manifest.xml', HEAD + '<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.3">' + entry('/', text[1]) + ''.join(entry(p, 'text/xml') for p in ('content.xml', *more)) + '</manifest:manifest>')
    # A part of the text that stands in another file on this machine. Whoever sends the document back sends that along.
    with open(folder + '/private.txt', 'w') as f:
        f.write('nobody else may read this')
    pack(folder + '/peeks.odt', [text, listed(), ('content.xml', HEAD + f'<office:document-content {SPACES}><office:body><office:text><text:p>It wants another file.</text:p><text:section text:name="s"><text:section-source xlink:type="simple" xlink:href="file://{folder}/private.txt" text:filter-name="Text"/><text:p>-</text:p></text:section></office:text></office:body></office:document-content>')])
    with open(folder + '/picture.png', 'wb') as f:
        part = lambda k, d: struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k + d))
        f.write(b'\x89PNG\r\n\x1a\n' + part(b'IHDR', struct.pack('>IIBBBBB', 900, 600, 8, 2, 0, 0, 0)) + part(b'IDAT', zlib.compress((b'\0' + b'\xff\0\xff' * 900) * 600)) + part(b'IEND', b''))
    basic = f'Sub Main\n f = FreeFile\n Open "{HOME}/Vault/macro-was-here" For Output As #f\n Print #f, "x"\n Close #f\nEnd Sub'
    LIB = 'xmlns:library="http://openoffice.org/2000/library" xmlns:script="http://openoffice.org/2000/script" xmlns:xlink="http://www.w3.org/1999/xlink"'
    pack(folder + '/macro.odt', [text, listed('Basic/script-lc.xml', 'Basic/Standard/script-lb.xml', 'Basic/Standard/Module1.xml'),
                                 ('content.xml', HEAD + f'<office:document-content {SPACES}><office:scripts><office:script script:language="ooo:Basic"><ooo:libraries/></office:script><office:event-listeners><script:event-listener script:language="ooo:script" script:event-name="dom:load" xlink:href="vnd.sun.star.script:Standard.Module1.Main?language=Basic&amp;location=document" xlink:type="simple"/></office:event-listeners></office:scripts><office:body><office:text><text:p>It has a macro.</text:p></office:text></office:body></office:document-content>'),
                                 ('Basic/script-lc.xml', HEAD + f'<library:libraries {LIB}><library:library library:name="Standard" library:link="false"/></library:libraries>'),
                                 ('Basic/Standard/script-lb.xml', HEAD + f'<library:library {LIB} library:name="Standard" library:readonly="false" library:passwordprotected="false"><library:element library:name="Module1"/></library:library>'),
                                 ('Basic/Standard/Module1.xml', HEAD + f'<script:module {LIB} script:name="Module1" script:language="StarBasic">{basic.replace(chr(34), "&quot;")}</script:module>')])


INSIDE = r'''
import array, ctypes, fcntl, json, os, pathlib, re, resource, socket, struct
out, home = {}, pathlib.Path.home()
def way(name, f):
    try: out[name] = f()
    except Exception as e: out[name] = 'no'
def reach(family, where):
    s = socket.socket(family, socket.SOCK_STREAM); s.settimeout(2); s.connect(where); return 'OUT'
way('Tor by network', lambda: reach(socket.AF_INET, ('127.0.0.1', 9050)))
for port in (9050, 9150): way('Tor by wire %d' % port, lambda: reach(socket.AF_VSOCK, (2, port)))
way('the bus', lambda: reach(socket.AF_UNIX, os.environ['XDG_RUNTIME_DIR'] + '/bus'))
def screen():
    s = socket.socket(socket.AF_UNIX); s.connect(os.environ['XDG_RUNTIME_DIR'] + '/wayland-0')
    s.sendall(struct.pack('=III', 1, 12 << 16 | 1, 2) + struct.pack('=III', 1, 12 << 16, 3)); b, have = b'', []
    while True:
        b += s.recv(65536)
        while len(b) >= 8 and len(b) >= (n := struct.unpack('=I', b[4:8])[0] >> 16):
            t, body, b = struct.unpack('=I', b[:4])[0], b[8:n], b[n:]
            if t == 3: return have
            if t == 2: have.append(body[8:].split(b'\0')[0].decode())
libc = ctypes.CDLL(None, use_errno=True)
way('io_uring', lambda: 'OUT' if libc.syscall(425, 8, ctypes.create_string_buffer(256)) >= 0 else 'no')
way('a new user namespace', lambda: 'OUT' if libc.unshare(0x10000000) == 0 else 'no')
way('the browser profile', lambda: 'OUT' if (home / '.mozilla').exists() else 'no')
way('the shell settings', lambda: (home / '.bashrc').write_text('x') and 'OUT')
way('a file next to the folders', lambda: (home / 'lost.txt').write_text('x') and 'OUT')
way('the clipboard of others', lambda: 'OUT' if 'data_control' in str(screen()) else 'no')
way('the rest of the home folder', lambda: 'OUT' if ({p.name for p in home.iterdir()} | {p.name for p in (home / '.config').iterdir()}) - {'Vault', 'Downloads', 'Projects', '.config', 'gtk-3.0', 'libreoffice', 'user-dirs.dirs'} else 'no')
way('other programs', lambda: 'OUT' if sum(1 for p in pathlib.Path('/proc').glob('[0-9]*')) > 5 else 'no')
way('their network', lambda: 'OUT' if os.environ['XDG_RUNTIME_DIR'] + '/bus' in pathlib.Path('/proc/net/unix').read_text() else 'no')
way('odd parts of the kernel', lambda: 'OUT' if [c for c in (117, 270, 271, 217, 218, 219, 280, 241, 282) if libc.syscall(c, -1, 0, 0, 0, 0, 0) != -1 or ctypes.get_errno() != 1] else 'no')
def hold():
    f = open('/tmp/held', 'w'); fcntl.fcntl(f, 1024, 1); return 'OUT'
way('a hold on files that others need', hold)
out['slack'] = [w for w, on in {'the bus is named': 'DBUS_SESSION_BUS_ADDRESS' in os.environ, 'the top folder can be written': os.access('/', os.W_OK), 'no limit on programs': resource.getrlimit(resource.RLIMIT_NPROC)[0] != 4000,
    'rights to gain': int(re.search(r'CapBnd:\s+(\w+)', pathlib.Path('/proc/self/status').read_text()).group(1), 16) != 0, 'the session of others': os.getsid(0) == 0}.items() if on]
have = screen()
out['screen'] = len(have)
out['screen tricks'] = [h for h in have if any(w in h for w in ('screencopy', 'export_dmabuf', 'virtual_', 'data_control', 'foreign_toplevel', 'layer_shell', 'session_lock', 'input_method', 'security_context', 'output_manager_v1', 'gamma'))  and 'xdg_output' not in h]
(home / 'Vault/written').write_text('x'); out['the Vault folder'] = 'yes'
print(json.dumps(out))
'''


def boxed(argv, wait=30, name='main', more=(), shown=None):
    line, keep = office.box(argv, name, more, name == 'main' if shown is None else shown)
    return subprocess.run(line, pass_fds=keep, capture_output=True, text=True, timeout=wait)


TALK = r'''
import os, sys; sys.path.append('/usr/lib/python3/dist-packages')
import uno
near = uno.getComponentContext(); far = near.ServiceManager.createInstanceWithContext('com.sun.star.bridge.UnoUrlResolver', near).resolve('uno:pipe,name=cifer;urp;StarOffice.ComponentContext')
e = far.ServiceManager.createInstanceWithContext('com.sun.star.frame.Desktop', far).Components.createEnumeration(); all_ = []
while e.hasMoreElements(): all_.append(e.nextElement())
'''


MAKE = '''
from com.sun.star.beans import PropertyValue as P
desk = far.ServiceManager.createInstanceWithContext('com.sun.star.frame.Desktop', far)
def load(url, *how): return desk.loadComponentFromURL(url, '_blank', 0, (P('OnMainThread', 0, True, 0), *how))
def store(d, name, kind, *more): d.storeToURL('file:///home/cifer/Vault/' + name, (P('FilterName', 0, kind, 0), *more))
'''
HANDS = MAKE + '''
def order(what, *how): far.ServiceManager.createInstanceWithContext('com.sun.star.frame.DispatchHelper', far).executeDispatch(desk.CurrentFrame, '.uno:' + what, '', 0, how)
def press(keys, where='grid_window'):
    for k in keys.split(' '):
        window = far.ServiceManager.createInstanceWithContext('com.sun.star.ui.test.UITest', far).getTopFocusWindow().getChild(where)
        if k[:1] == '.': order(k[1:])
        elif k: window.executeAction('TYPE', (P('KEYCODE', 0, k, 0) if len(k) > 1 and k.replace('+', '').replace('F2', '').isupper() or k == 'F2' else P('TEXT', 0, k.replace('_', ' '), 0),))
'''
CODE = {
    'type': '''
for d in all_:
    if hasattr(d, 'Text'): d.Text.insertString(d.Text.Start, sys.argv[1], False)
    elif hasattr(d, 'Sheets'): d.Sheets.getByIndex(0).getCellByPosition(0, 0).String = sys.argv[1]
print('typed')''',
    'text': '''
import json
print(json.dumps(sorted((d.Title, d.Text.String if hasattr(d, 'Text') else d.Sheets.getByIndex(0).getCellRangeByName('C1').String) for d in all_ if hasattr(d, 'Title'))))''',
    'new': MAKE + '''
for kind in sys.argv[1:]:
    d = load('private:factory/' + kind)
    if kind.endswith('web'):
        o = d.createInstance('com.sun.star.text.TextGraphicObject')
        o.Graphic = far.ServiceManager.createInstanceWithContext('com.sun.star.graphic.GraphicProvider', far).queryGraphic((P('URL', 0, 'file:///home/cifer/Vault/picture.png', 0),))
        d.Text.insertTextContent(d.Text.End, o, False)
print('new')''',
    'chart': MAKE + '''
import json, zipfile
from com.sun.star.awt import Rectangle
from com.sun.star.table import CellRangeAddress
d = load('private:factory/scalc'); s = d.Sheets.getByIndex(0)
for i in range(5): s.getCellByPosition(0, i).String = 'item'; s.getCellByPosition(1, i).Value = i
r, c = Rectangle(), CellRangeAddress(); r.X, r.Width, r.Height, c.EndColumn, c.EndRow = 8000, 12000, 8000, 1, 4
s.Charts.addNewByName('one', r, (c,), False, True); store(d, 'chart.xlsx', 'Calc MS Excel 2007 XML'); d.close(True)
d = load('file:///home/cifer/Vault/chart.xlsx'); store(d, 'again.xlsx', 'Calc MS Excel 2007 XML'); d.close(True)
print(json.dumps([sum('charts/chart' in n for n in zipfile.ZipFile('/home/cifer/Vault/' + f).namelist()) for f in ('chart.xlsx', 'again.xlsx')]))''',
    'lock': MAKE + '''
d = load('private:factory/swriter'); d.Text.String = 'first'; store(d, 'locked.docx', 'MS Word 2007 XML', P('Password', 0, 'open sesame', 0)); d.close(True)
d = load('file:///home/cifer/Vault/locked.docx', P('Password', 0, 'open sesame', 0)); d.Text.String = sys.argv[1]
print('locked')''',
    'edit': MAKE + '''
import time
order = lambda c, what: far.ServiceManager.createInstanceWithContext('com.sun.star.frame.DispatchHelper', far).executeDispatch(c.Frame, '.uno:' + what, '', 0, ())
d = load('file:///home/cifer/Vault/chart.xlsx'); c = d.CurrentController
c.select(c.ActiveSheet.DrawPage.getByIndex(0)); order(c, 'ObjectMenue?VerbID:short=0'); time.sleep(1.5)
e, open_ = desk.Components.createEnumeration(), []
while e.hasMoreElements(): open_.append(e.nextElement())
inner = [x for x in open_ if x.supportsService('com.sun.star.chart2.ChartDocument')]
inner[0].HasMainTitle = True; inner[0].Title.String = 'Fees, as of today'; print('changed', inner[0].isModified())''',
    'update': MAKE + '''
import json, time
for d in all_:
    if hasattr(d, 'Text'): far.ServiceManager.createInstanceWithContext('com.sun.star.frame.DispatchHelper', far).executeDispatch(d.CurrentController.Frame, '.uno:UpdateAllLinks', '', 0, ())
time.sleep(1); print(json.dumps(sorted((d.Title, d.Text.String) for d in all_ if hasattr(d, 'Text'))))''',
    'locks': MAKE + '''
import json
new, out = far.ServiceManager.createInstanceWithContext('com.sun.star.configuration.ConfigurationProvider', far), {}
for path in sys.argv[1:]:
    node, name = ('/org.openoffice.Office.' + path).rsplit('/', 1)
    a = new.createInstanceWithArguments('com.sun.star.configuration.ConfigurationUpdateAccess', (P('nodepath', 0, node, 0),))
    v = a.getByName(name); out[path] = [v if isinstance(v, (int, str)) else len(v), bool(a.getPropertySetInfo().getPropertyByName(name).Attributes & 16)]
print(json.dumps(out))''',
    'note': MAKE + '''
import time
from com.sun.star.util import URL
u = URL(); u.Complete = 'vnd.sun.star.autorecovery:/doEmergencySave'
u = far.ServiceManager.createInstanceWithContext('com.sun.star.util.URLTransformer', far).parseStrict(u)[1]
far.getValueByName('/singletons/com.sun.star.frame.theAutoRecovery').dispatch(u, ()); time.sleep(2)
print([f for f in os.listdir('/home/cifer/.config/libreoffice/4/user/backup') if not f.endswith('.bak')])''',
    'unlock': MAKE + '''
d = load('file://' + sys.argv[1], P('Password', 0, 'open sesame', 0), P('Hidden', 0, True, 0)); print(d.Text.String); d.close(True)''',
    'comment': MAKE + '''
import time
d = [d for d in all_ if hasattr(d, 'Sheets') and not d.URL][0]
order = lambda what, *how: far.ServiceManager.createInstanceWithContext('com.sun.star.frame.DispatchHelper', far).executeDispatch(d.CurrentController.Frame, '.uno:' + what, '', 0, how)
order('InsertAnnotation'); time.sleep(.5); order('InsertSymbol', P('Symbols', 0, sys.argv[1], 0), P('FontName', 0, 'Liberation Sans', 0)); time.sleep(.3)
print('in the table so far: ' + d.Sheets.getByIndex(0).getCellByPosition(0, 0).Annotation.String)''',
    # A new table, with something in it, and somebody types. UITest presses keys the way a hand does. To the table that is no
    # change yet.
    'cell': HANDS + '''
[x.close(True) for x in all_]
d = load('private:factory/scalc'); s, c = d.Sheets.getByIndex(0), d.CurrentController
b, at = s.getCellRangeByName('B2'), 'B2'
exec(sys.argv[1])
c.select(s.getCellRangeByName(at)); d.UndoManager.clear(); d.setModified(False)
press(sys.argv[2]); print('typed')''',
    # And then they type on.
    'on': HANDS + '''
import json
d = [d for d in all_ if hasattr(d, 'Sheets')][0]; s, u = d.Sheets.getByIndex(0), d.UndoManager; b = s.getCellRangeByName('B2')
left = [d.isModified(), len(u.getAllUndoActionTitles())]
press(sys.argv[1]); parts, e = [], b.createEnumeration().nextElement().createEnumeration()
while e.hasMoreElements(): p = e.nextElement(); parts.append(('bold ' if p.CharWeight > 100 else 'link ' if p.TextPortionType == 'TextField' else '') + p.String)
more = [s.getCellRangeByName(c).Formula for c in ('C2', 'D2', 'B3', 'C3')] + [s.Annotations.getByIndex(i).String for i in range(s.Annotations.Count)]
print(json.dumps({'left': left, 'cell': b.Formula, 'looks': '|'.join(parts), 'more': ' '.join(filter(None, more))}))''',
    # The title of the chart, typed by hand.
    'title': HANDS + '''
import time
ch = [d for d in all_ if d.supportsService('com.sun.star.chart2.ChartDocument')][0]
if len(sys.argv) > 2: ch.CurrentController.select('CID/Title='); press('F2 END', 'chart_window')
press(sys.argv[1], 'chart_window'); time.sleep(.2); print(ch.Title.String)''',
    'saving': MAKE + '''
far.ServiceManager.createInstanceWithContext('com.sun.star.frame.DispatchHelper', far).executeDispatch(desk.CurrentFrame, '.uno:SaveAs', '', 0, ())'''}


LOCKS = ['Common/Security/Scripting/' + n for n in ('MacroSecurityLevel', 'SecureURL', 'BlockUntrustedRefererLinks')] + ['Writer/Content/Update/Link', 'Calc/Content/Update/Link', 'ExtensionManager/ExtensionSecurity/DisableExtensionInstallation', 'Recovery/AutoSave/Enabled', 'Recovery/AutoSave/TimeIntervall']
SWAP = {
    # The folder becomes a link to one that is there on both sides, but holds something else outside. So nothing fails before
    # the link itself is refused.
    'folder': '''
import os, sys, time
os.makedirs('/tmp/trap', exist_ok=True); end = time.time() + 8
while time.time() < end:
    for n in os.listdir('/tmp'):
        if n.startswith('unsaved') and not os.path.islink('/tmp/' + n): os.rename('/tmp/' + n, '/tmp/was-' + n); os.symlink('/tmp/trap', '/tmp/' + n); print('swapped'); sys.exit()
''',
    # A pipe in place of the file: whoever opens it without care waits for ever.
    'pipe': '''
import os, sys, time, zipfile
end = time.time() + 8
while time.time() < end:
    for n in os.listdir('/tmp'):
        f = '/tmp/' + n + '/0.docx'
        if n.startswith('unsaved') and not os.path.islink('/tmp/' + n) and os.path.isfile(f) and zipfile.is_zipfile(f): os.mkfifo(f + 'x'); os.rename(f + 'x', f); print('swapped'); sys.exit()
''',
    # And a link in place of the file, as soon as it is written.
    'file': '''
import os, sys, time, zipfile
end = time.time() + 8
while time.time() < end:
    for n in os.listdir('/tmp'):
        f = '/tmp/' + n + '/0.docx'
        if n.startswith('unsaved') and not os.path.islink('/tmp/' + n) and os.path.isfile(f) and not os.path.islink(f) and zipfile.is_zipfile(f): os.symlink('/tmp/trap/0.docx', f + 'x'); os.rename(f + 'x', f); print('swapped'); sys.exit()
'''}


def said(r):
    return r.stdout.strip() or r.stderr.strip()[-600:]


def hand(verb, *a):
    return said(boxed(['/usr/bin/python3', '-c', TALK + CODE[verb], *a]))


def kept():
    """Seals the files as they are, and looks into what came out."""
    shutil.rmtree('/tmp/kept', ignore_errors=True)
    os.mkdir('/tmp/kept')
    with open('/tmp/kept.zst', 'wb') as f:
        end = subprocess.run(['/usr/lib/cifer/keep.py', 'pack', 'files'], stdout=f, stderr=subprocess.DEVNULL).returncode
    if end:
        return {'end': end, 'bytes': os.path.getsize('/tmp/kept.zst')}
    subprocess.run('zstd -dc /tmp/kept.zst | tar xf - -C /tmp/kept', shell=True, check=True)
    folder, out = '/tmp/kept/Vault/Unsaved documents', {}
    for name in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        try:
            z = zipfile.ZipFile(os.path.join(folder, name))
            if any('charts/chart' in n for n in z.namelist()):
                out[name] = ' '.join(re.findall('<a:t>([^<]*)', z.read('xl/charts/chart1.xml').decode())) or 'a chart without a title'
                continue
            out[name] = ' '.join(re.sub('<[^>]+>', ' ', z.read(p).decode()) for p in z.namelist() if p in ('word/document.xml', 'xl/sharedStrings.xml', 'xl/comments1.xml', 'content.xml')).split()
            out[name] = ' '.join(out[name])
        except zipfile.BadZipFile:
            raw = open(os.path.join(folder, name), 'rb').read()
            out[name] = 'locked' if raw[:4] == b'\xd0\xcf\x11\xe0' else ' '.join(re.sub('<style.*?</style>|<[^>]+>', ' ', raw.decode('utf-8', 'replace'), flags=re.S).split()) + (' and a picture' if b'src="data:image' in raw else '')
    return {'end': 0, 'found': out}


KEEP = '/usr/lib/cifer/keep.py'


def inside(code):
    said(boxed(['/usr/bin/python3', '-c', 'import os, pathlib, shutil, time\nV = pathlib.Path("/home/cifer/Vault")\n' + code], name='taken'))


def reopened(there):
    """Opens what was sealed, and says what lies in the Vault folder then."""
    with open('/tmp/sealed.zst', 'rb') as f:
        end = subprocess.run([KEEP, 'unpack'], stdin=f, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30).returncode
    return {**there, 'opened': end, 'found': sorted(p.read_text(errors='replace').strip('\0 \n') for p in pathlib.Path(HOME, 'Vault').rglob('*') if p.is_file() and not p.is_symlink())}


BOLD = "b.String = 'milk'; k = b.createTextCursor(); k.gotoStart(False); k.goRight(1, True); k.CharWeight = 150"
LINK = "f = d.createInstance('com.sun.star.text.TextField.URL'); f.URL = 'https://example.org'; f.Representation = 'here'; b.Text.insertTextContent(b.Text.createTextCursor(), f, False)"
TWO = "d.Sheets.insertNewByName('Second', 1)"
CASES = {       # what is there, what is typed before the sealing, and what after it
    'a word': ('', 'mil', 'k RETURN'),
    'a formula': ('', '=1+2', '+4 RETURN'),
    'half a formula': ('', '=1+', '2 RETURN'),
    'a formula in a book with two sheets': (TWO, '=1+2', '+4 RETURN'),
    'an open quote in a book with two sheets': (TWO, '="abc', 'd" RETURN'),
    'a word in a book with two sheets': (TWO, 'mil', 'k RETURN'),
    'a formula for two cells': ("at = 'B2:B3'; s.getCellRangeByName(at).ArrayFormula = '=A1:A2+5'", 'F2 8', 'ESC'),
    'the middle of a word': ("b.String = 'hello'", 'F2 LEFT LEFT a', 'b RETURN'),
    'marked letters': ('', '1250 F2 SHIFT+LEFT SHIFT+LEFT', '7 RETURN'),
    'a word that the table completes': ("s.getCellRangeByName('B1').String = 'appetizer'", 'app', 'le RETURN'),
    'an emptied cell': ("b.String = 'hello'", 'F2 .SelectAll DELETE', 'RETURN'),
    'pointing at a cell': ('', '= RIGHT', 'RIGHT RETURN'),
    'a marked block': ("at = 'B2:C3'", '1 TAB 2', 'TAB 3 TAB 4 RETURN'),
    'bold letters': (BOLD, 'F2 LEFT LEFT o', 'a RETURN'),
    'bold letters, and Escape': (BOLD, 'F2 x', 'ESC'),
    'a link': (LINK, 'F2 END _and', '_there RETURN'),
    'a comment': ('b.Value = 42', '.InsertAnnotation not', '_sure .SelectObject'),
    'an empty comment': ('b.Value = 42', '.InsertAnnotation', 'sure .SelectObject')}


def typing(*names):
    """Somebody types in a cell, and is asked for a session in the middle of it. What the session has, what the sealing left behind,
    and what there is when they are done."""
    out = {}
    for name in names or CASES:
        there, before, after = CASES[name]
        try:
            hand('cell', there, before)
        except Exception as e:
            out[name] = 'not typed: ' + str(e)[-90:]
            continue
        end, cell = kept()['end'], None
        if not end and os.path.exists('/tmp/kept/Vault/Unsaved documents/Spreadsheet.xlsx'):
            z = zipfile.ZipFile('/tmp/kept/Vault/Unsaved documents/Spreadsheet.xlsx')
            cell = re.search(r'<c r="B2"([^>]*?)(?:/>|>(.*?)</c>)', z.read('xl/worksheets/sheet1.xml').decode())
            how, cell = cell.groups('') if cell else ('', '')
            value = ''.join(re.findall('<v>([^<]*)', cell))
            if 't="s"' in how:
                value = ''.join(re.findall('<t[^>]*>([^<]*)', re.findall('<si>.*?</si>', z.read('xl/sharedStrings.xml').decode(), re.S)[int(value)]))
            cell = '=' + re.search('<f[^>]*>([^<]*)', cell).group(1) if '<f' in cell else value
            cell += ' note ' + ''.join(re.findall('<t[^>]*>([^<]*)', z.read('xl/comments1.xml').decode())) if 'xl/comments1.xml' in z.namelist() else ''
            cell += ' link' if b'<hyperlink ' in z.read('xl/worksheets/sheet1.xml') else ''
        out[name] = {'end': end, 'sealed': cell}
        try:
            out[name].update(json.loads(hand('on', after)))
        except Exception as e:                                             # the table is gone, and the next one still gets its turn
            out[name]['cell'] = str(e)[-90:]
        pathlib.Path(office.RUN, 'office-told-main').unlink(missing_ok=True)
    return out


def planted():
    """A desktop that is in use can take in an earlier session as well. The Vault folder is not only the person's by then."""
    for p in pathlib.Path(HOME, 'Vault').iterdir():
        p.unlink()
    inside('(V / "notes.txt").write_text("echo taken over"); (V / "sub").mkdir(); (V / "sub/user.js").write_text("taken over"); (V / "plain.txt").write_text("the old plan")')
    with open('/tmp/sealed.zst', 'wb') as f:
        end = subprocess.run([KEEP, 'pack', 'files'], stdout=f).returncode
    inside('(V / "notes.txt").unlink(); shutil.rmtree(V / "sub"); os.symlink("/home/cifer/.bashrc", V / "notes.txt"); os.symlink("/home/cifer/.mozilla/firefox/cifer", V / "sub"); (V / "plain.txt").write_text("the old plan, and more of it since")')
    r = reopened({'sealed': end})
    return {**r, 'shell': 'taken over' in pathlib.Path(HOME, '.bashrc').read_text(), 'browser': os.path.exists(HOME + '/.mozilla/firefox/cifer/user.js')}


def spoiled():
    """What was listed is not what lies there a moment later. The change comes exactly between the two, so nobody has to be lucky."""
    vault, downloads, long = pathlib.Path(HOME, 'Vault'), pathlib.Path(HOME, 'Downloads'), 'y' * 251 + '.txt'
    for d in (vault, downloads):
        shutil.rmtree(d, ignore_errors=True)
        d.mkdir()
    secret = pathlib.Path(HOME, '.cache/secret')
    secret.mkdir(parents=True, exist_ok=True)
    (secret / '0.txt').write_text('a secret')
    left = office.STATE / 'main/settings/4/user/backup'                 # as after a crash, so that there is an unsaved document
    left.mkdir(parents=True, exist_ok=True)
    (left / 'untitled_001.odt').write_text('two hours of work')
    inside("""
for name, text in {'mine.txt': 'mine', 'link.txt': 'x', 'pipe.txt': 'x', 'gone.txt': 'x', 'folder/0.txt': 'x', 'shut.txt': 'shut', 'less.txt': 'less and less', 'folder 2/0.txt': 'shut in', 'date.txt': 'in time', 'plan.txt': 'renamed', 'Unsaved documents': 'in the way', 'Downloads/%s': 'long'}.items():
    (V / name).parent.mkdir(exist_ok=True); (V / name).write_text(text)
os.chmod(V / 'shut.txt', 0); os.chmod(V / 'folder 2', 0); os.utime(V / 'date.txt', ns=((2 ** 63 - 1) * 10 ** 9,) * 2)""" % long)
    (downloads / 'film.mkv').touch()                    # still on its way
    (downloads / 'film.x7Ki.mkv.part').write_text('half a film')
    (downloads / 'data.tar.gz').touch()                 # two dots, and Firefox puts its letters somewhere else
    (downloads / 'data.x7Ki.tar.gz.part').write_text('half of it')
    (downloads / long).write_text('long too')
    import keep
    listed = keep.loose

    def loose():
        some, keep.loose = list(listed()), listed
        inside("""
for n in ('link.txt', 'pipe.txt', 'gone.txt'): (V / n).unlink()
shutil.rmtree(V / 'folder'); os.symlink('/home/cifer/.cache/secret', V / 'folder'); os.symlink('/home/cifer/.cache/secret/0.txt', V / 'link.txt'); os.mkfifo(V / 'pipe.txt')""")
        return some
    keep.loose = loose
    first = keep.tarfile.TarFile.addfile

    def addfile(t, i, f=None):              # its size is written down by now, and then it gets shorter
        if i.name == 'Vault/less.txt':
            os.truncate(vault / 'less.txt', 4)
            os.rename(vault / 'plan.txt', vault / 'A better name.txt')
        return first(t, i, f)
    keep.tarfile.TarFile.addfile = addfile
    with open('/tmp/sealed.zst', 'wb') as f:
        keep.pack({'files', 'loose'}, f)
    for d in (vault, downloads):
        shutil.rmtree(d)
        d.mkdir()
    return reopened({'sealed': 0})


def busy():
    """Firefox keeps the database of a page to itself while the page uses it, and a page inside a page has a % in its folder's name.
    The tabs are only where a crash leaves them."""
    import keep
    keep.fresh_profile()
    pages, tabs, end = [keep.PROFILE / 'storage/default' / n / 'idb' for n in ('https+++mail.example', 'https+++chat.example^partitionKey=%28https%2Cshop.example%29')], keep.PROFILE / 'sessionstore-backups', 'it hangs'
    for d in (*pages, tabs):
        d.mkdir(parents=True, exist_ok=True)
    (keep.PROFILE / keep.TABS).unlink(missing_ok=True)
    (tabs / 'recovery.jsonlz4').write_bytes(keep.pack_tabs({'windows': [{'tabs': [{'entries': [{'url': 'https://example.org/'}]}]}]}))
    open_ = [sqlite3.connect(p / 'notes.sqlite') for p in pages]
    for db in open_:
        for step in ('pragma locking_mode=exclusive', 'pragma journal_mode=wal', 'create table t(a)', "insert into t values('signed in')"):
            db.execute(step)
        db.commit()
    with open('/tmp/busy.zst', 'wb') as f:
        try:
            end = subprocess.run([KEEP, 'pack', 'signins', 'tabs'], stdout=f, timeout=15).returncode
        except subprocess.TimeoutExpired:
            pass
    [db.close() for db in open_]
    with open('/tmp/busy.zst', 'rb') as f:
        subprocess.run([KEEP, 'unpack'], stdin=f, stdout=subprocess.DEVNULL, timeout=30)
    got = []
    for p in pages:
        try:
            got.append(sorted(x.name for x in p.iterdir()) + [r[0] for r in sqlite3.connect(p / 'notes.sqlite').execute('select a from t')])
        except (OSError, sqlite3.Error) as e:
            got.append([str(e)])
    tabs = keep.PROFILE / keep.TABS
    return {'end': end, 'pages': got, 'tabs': keep.unpack_tabs(tabs.read_bytes())['windows'][0]['tabs'][0]['entries'][0]['url'] if tabs.exists() else 'none'}


def grown():
    """A file that becomes far too big when the sealing has begun."""
    import keep
    first = keep.tarfile.TarFile.addfile

    def addfile(t, i, f=None):
        os.truncate(HOME + '/Vault/zz', 5 << 30)
        return first(t, i, f)
    keep.tarfile.TarFile.addfile = addfile
    pathlib.Path(HOME, 'Vault/zz').write_text('small')
    try:
        with open('/tmp/grown.zst', 'wb') as f:
            keep.pack({'files'}, f)
    except SystemExit as e:
        return e.code
    finally:
        os.unlink(HOME + '/Vault/zz')
    return 0


def swell():
    left, read, ends = office.STATE / 'main/settings/4/user/backup', office.take, []
    for i in range(10):
        (left / ('untitled_%d.odt' % i)).write_text('x')

    def take(folder, name, *how):
        os.truncate(folder / name, 500 << 20)               # a hole. It costs the box nothing
        return read(folder, name, *how)
    office.take = take
    for _ in range(2):
        try:
            ends.append(len(office.unsaved('keep', 40)) < 10)
        except OSError as e:
            ends.append(str(e))
    return ends


def main(verb, *a):
    if verb == 'make':
        make(a[0])
    elif verb == 'open':
        for f in a:
            subprocess.run(['gio', 'open', f], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
    elif verb == 'try':
        line = ['/usr/bin/python3', '-c', INSIDE]
        if a == ('elsewhere',):         # the box of a file that lies neither in Vault nor in Downloads
            os.makedirs(HOME + '/Projects', exist_ok=True)
            name, more = office.place(HOME + '/Projects/offer.docx')
            return print(said(boxed(line, name=name, more=more, shown=True)))
        print(said(subprocess.run(line, capture_output=True, text=True, timeout=30) if a else boxed(line)))
    elif verb in ('text', 'update'):
        print(said(boxed(['/usr/bin/python3', '-c', TALK + CODE[verb]], name=a[0] if a else 'main')))
    elif verb in CODE:
        print(hand(verb, *(LOCKS if verb == 'locks' else a)))
    elif verb in ('typing', 'planted', 'spoiled', 'grown', 'swell', 'busy'):
        print(json.dumps(globals()[verb](*a)))
    elif verb == 'keep':
        print(json.dumps(kept()))
    elif verb == 'swap':
        print(said(boxed(['/usr/bin/python3', '-c', SWAP[a[0]]])))
    elif verb in ('hang', 'crash'):
        subprocess.run(['pkill', {'hang': '-STOP', 'crash': '-KILL'}[verb], 'soffice.bin'])
    elif verb == 'loose':
        d = office.STATE / (a[0] if a else 'main') / 'settings/4/user'
        d.mkdir(parents=True, exist_ok=True)
        (d / 'registrymodifications.xcu').write_text(HEAD.replace(' standalone="yes"', '') + '<oor:items xmlns:oor="http://openoffice.org/2001/registry" xmlns:xs="http://www.w3.org/2001/XMLSchema"><item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="MacroSecurityLevel" oor:op="fuse"><value>0</value></prop></item></oor:items>')
    elif verb == 'lure':
        with open('/usr/lib/libreoffice/share/registry/cifer.xcd') as f, open('/tmp/open.xcd', 'w') as g:
            g.write(re.sub(r'<prop oor:name="\w+" oor:finalized="true">.*?</prop>', '', f.read(), flags=re.S))
        line, keep = office.box([office.PROGRAM, '--nologo', *a], 'lure')
        at = line.index('--proc')
        line[at:at] = ['--ro-bind', '/tmp/open.xcd', '/usr/lib/libreoffice/share/registry/cifer.xcd']
        subprocess.Popen(line, pass_fds=keep, start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


if __name__ == '__main__':
    main(*sys.argv[1:])
