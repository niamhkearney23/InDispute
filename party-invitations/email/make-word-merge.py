# Builds mail-merge-email-word.docx: the invitation email for Word/Outlook mail merge,
# with real merge fields for First name, Invite link and Sender.
from docx import Document
from docx.shared import Pt, RGBColor, Cm
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.oxml.ns import qn
from docx.oxml import OxmlElement

INK = RGBColor(0x1B, 0x19, 0x15); RED = RGBColor(0xBF, 0x3A, 0x2F); MUTED = RGBColor(0x62, 0x5D, 0x54)
SERIF, MONO = 'Georgia', 'Courier New'

d = Document()
s = d.sections[0]
s.page_width, s.page_height = Cm(21), Cm(29.7)
s.left_margin = s.right_margin = Cm(3); s.top_margin = s.bottom_margin = Cm(2)
bg = OxmlElement('w:background'); bg.set(qn('w:color'), 'EAE4D8'); d.element.insert(0, bg)
d.settings.element.append(OxmlElement('w:displayBackgroundShape'))

def para(align=WD_ALIGN_PARAGRAPH.LEFT, before=0, after=0):
    p = d.add_paragraph(); p.alignment = align
    p.paragraph_format.space_before = Pt(before); p.paragraph_format.space_after = Pt(after)
    return p

def run(p, text, font=SERIF, size=12, color=INK, italic=False, bold=False, spacing=None):
    r = p.add_run(text); r.font.name = font; r.font.size = Pt(size); r.font.color.rgb = color
    r.italic = italic; r.bold = bold
    r._element.rPr.rFonts.set(qn('w:eastAsia'), font)
    if spacing:
        sp = OxmlElement('w:spacing'); sp.set(qn('w:val'), str(spacing)); r._element.rPr.append(sp)
    return r

def fld_char(p, kind, fmt):
    r = run(p, '', **fmt); fc = OxmlElement('w:fldChar'); fc.set(qn('w:fldCharType'), kind); r._element.append(fc)

def instr(p, text, fmt):
    r = run(p, '', **fmt); t = OxmlElement('w:instrText'); t.set(qn('xml:space'), 'preserve'); t.text = text; r._element.append(t)

def mergefield(p, name, fmt):
    fld_char(p, 'begin', fmt); instr(p, f' MERGEFIELD "{name}" ', fmt); fld_char(p, 'separate', fmt)
    run(p, f'«{name}»', **fmt); fld_char(p, 'end', fmt)

def border(p, side='bottom', sz=8, color='1B1915'):
    pPr = p._p.get_or_add_pPr(); b = pPr.find(qn('w:pBdr'))
    if b is None: b = OxmlElement('w:pBdr'); pPr.append(b)
    e = OxmlElement(f'w:{side}'); e.set(qn('w:val'), 'single'); e.set(qn('w:sz'), str(sz)); e.set(qn('w:space'), '6'); e.set(qn('w:color'), color); b.append(e)

# header strip
p = para(after=18); border(p)
run(p, 'FORM TP-27', MONO, 8, spacing=30); run(p, '\t', MONO, 8)
run(p, 'NOTICE OF APPLICATION', MONO, 8, spacing=30)
p.paragraph_format.tab_stops.add_tab_stop(Cm(15), 2)  # right tab

C = WD_ALIGN_PARAGRAPH.CENTER
run(para(C, 14), 'You’re invited to the', size=19, italic=True)
run(para(C, 4), '2027', size=32, color=RED)
p = para(C, 0); p.paragraph_format.line_spacing = 0.9
run(p, 'Opening', size=54, italic=True); run(p, '\n'); run(p, 'Statement', size=54)
run(para(C, 8, 20), 'New Year’s party by Thomas Philip', size=17, italic=True)

body = dict(font=SERIF, size=12)
p = para(after=10); run(p, 'Dear ', **body); mergefield(p, 'First name', body); run(p, ',', **body)
run(para(after=18), 'Thank you for the work and the trust you’ve given us this year. We’d love to start the new one with you.', **body)

# details table
rows = [('01  DATE', 'Friday, 8 January 2027'), ('02  TIME', '6:30pm onwards'),
        ('03  VENUE', 'Thomas Philip, 5-1, Jalan 22A/70A Wisma CKL, Desa Sri Hartamas, 50480 Kuala Lumpur'),
        ('04  RSVP BY', '15 December 2026')]
t = d.add_table(rows=len(rows), cols=2); t.alignment = WD_TABLE_ALIGNMENT.CENTER
tblPr = t._tbl.tblPr; bd = OxmlElement('w:tblBorders')
for side, sz, col in [('top', 10, '1B1915'), ('insideH', 4, 'B9B1A3'), ('bottom', 4, 'B9B1A3')]:
    e = OxmlElement(f'w:{side}'); e.set(qn('w:val'), 'single'); e.set(qn('w:sz'), str(sz)); e.set(qn('w:color'), col); bd.append(e)
tblPr.append(bd)
for i, (k, v) in enumerate(rows):
    a, b = t.rows[i].cells
    a.width, b.width = Cm(4), Cm(11)
    pa = a.paragraphs[0]; pa.paragraph_format.space_before = Pt(7); pa.paragraph_format.space_after = Pt(7)
    run(pa, k, MONO, 8, MUTED, spacing=30)
    pb = b.paragraphs[0]; pb.paragraph_format.space_before = Pt(5); pb.paragraph_format.space_after = Pt(5)
    run(pb, v, SERIF, 13)

# button: a hyperlink whose address is each guest's own invite link
btn = dict(font=MONO, size=10, color=RGBColor(0xEA, 0xE4, 0xD8), bold=True)
p = para(C, 24, 4)
fld_char(p, 'begin', btn); instr(p, ' HYPERLINK "', btn)
fld_char(p, 'begin', btn); instr(p, ' MERGEFIELD "Invite link" ', btn); fld_char(p, 'separate', btn)
run(p, 'https://rsvp.thomasphilip.com.my/', **btn); fld_char(p, 'end', btn)
instr(p, '" ', btn); fld_char(p, 'separate', btn)
r = run(p, '   OPEN YOUR INVITATION   ', spacing=40, **btn)
shd = OxmlElement('w:shd'); shd.set(qn('w:val'), 'clear'); shd.set(qn('w:fill'), '1B1915'); r._element.rPr.append(shd)
fld_char(p, 'end', btn)
run(para(C, 4, 22), 'rsvp.thomasphilip.com.my · it takes a minute', MONO, 9, MUTED)

p = para(C, 4, 22); run(p, 'With good company.', size=17, italic=True); run(p, '\n'); run(p, 'And that is TP’s guarantee.', size=17, italic=True)

p = para(after=0); run(p, 'Warm regards,\n', **body); mergefield(p, 'Sender', body); run(p, '\nThomas Philip', **body)

p = para(before=26); border(p, 'top', 4, 'B9B1A3')
run(p, 'OPENING STATEMENT · 08.01.2027 · KUALA LUMPUR', MONO, 7, MUTED, spacing=30)

d.save('mail-merge-email-word.docx')
print('saved')
