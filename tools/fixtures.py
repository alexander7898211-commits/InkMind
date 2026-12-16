"""Small synthetic test books, never read from a personal library."""
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

dest = Path("build/fixtures")
dest.mkdir(parents=True, exist_ok=True)
data = """<?xml version="1.0" encoding="utf-8"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0">
<description><title-info><genre>sf_fantasy</genre><author><first-name>Ирина</first-name><last-name>Белова</last-name></author>
<book-title>Звёздный порт</book-title></title-info></description>
<body><section><title><p>Первая глава</p></title><p>Старая <emphasis>астролябия</emphasis> блестела на солнце.</p>
<p>Корабль изменил курс.</p></section></body></FictionBook>"""
(dest / "Test.fb2").write_text(data, encoding="utf8")
with ZipFile(dest / "Test.epub", "w") as archive:
    archive.writestr("mimetype", "application/epub+zip")
    archive.writestr("META-INF/container.xml", """<?xml version="1.0"?>
    <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
    <rootfiles><rootfile full-path="Book/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>""")
    archive.writestr("Book/package.opf", """<package xmlns="http://www.idpf.org/2007/opf" unique-identifier="id" version="3.0">
    <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="id">urn:uuid:38b87bc8-33b9-4adf-8403-78828941ce77</dc:identifier>
    <dc:title>Морской ветер</dc:title><dc:subject>Приключения</dc:subject><dc:language>ru</dc:language><dc:creator>Иван Синицын</dc:creator>
    <meta property="dcterms:modified">2026-01-01T00:00:00Z</meta></metadata>
    <manifest>
    <item id="b" href="b.xhtml" media-type="application/xhtml+xml"/>
    <item id="a" href="Chapters/first%20part.xhtml#start" media-type="application/xhtml+xml"/>
    <item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>
    </manifest><spine><itemref idref="a"/><itemref idref="b"/></spine></package>""", ZIP_DEFLATED)
    for name, body in [("Chapters/first part", '<p id="start">Старая <em>астролябия</em> блестела на солнце.</p>'),
                       ("b", "<p>Корабль изменил курс.</p>"),
                       ("nav", '<nav xmlns:epub="http://www.idpf.org/2007/ops" epub:type="toc"><ol><li><a href="b.xhtml">Курс</a></li></ol></nav>')]:
        archive.writestr(f"Book/{name}.xhtml", '<html xmlns="http://www.w3.org/1999/xhtml">'
                         '<head><title>Скрытый заголовок</title></head><body>' + body + '</body></html>', ZIP_DEFLATED)

with ZipFile(dest / "Test.docx", "w", ZIP_DEFLATED) as doc:
    doc.writestr("word/document.xml", '<w:document xmlns:w="urn:test"><w:body><w:p><w:r><w:t>Чернила</w:t></w:r></w:p></w:body></w:document>')
with ZipFile(dest / "Test.xlsx", "w", ZIP_DEFLATED) as doc:
    doc.writestr("xl/sharedStrings.xml", '<sst><si><t>Книга</t></si></sst>')
    doc.writestr("xl/worksheets/sheet1.xml", '<worksheet><sheetData><row><c r="A1" t="s"><v>0</v></c><c r="C1"><v>126</v></c></row></sheetData></worksheet>')
with ZipFile(dest / "Test.pptx", "w", ZIP_DEFLATED) as doc:
    doc.writestr("ppt/slides/slide1.xml", '<a:p xmlns:a="urn:test"><a:r><a:t>Слайд</a:t></a:r></a:p>')
