#!/bin/zsh
# Makes a throwaway folder with sample books and two pretend Kobos, then starts the app on it.
# Never touches your real Downloads, library or Kobo. The Test menu plays out situations. Usage: scripts/demo.sh [--setup-only]
set -e
cd "${0:A:h:h}"
demo="$PWD/build/demo"
rm -rf "$demo"
# The second Kobo starts unplugged; connect it from the Test menu.
mkdir -p "$demo"/{Downloads,Bibliotheek,Voorraad/{nieuw,titelloos,dubbel,kapot},"KOBOeReader/.kobo","los-KOBOeReader 1/.kobo"}
python3 -I - "$demo" <<'PY'
import sqlite3, struct, sys, zipfile, zlib
from pathlib import Path
demo = Path(sys.argv[1])
def cover(rgb):
    row = b"\0" + bytes(rgb) * 60
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">2I5B", 60, 90, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(row * 90)) + chunk(b"IEND", b"")
def epub(path, title, author, subject, rgb):
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("mimetype", "application/epub+zip", zipfile.ZIP_STORED)
        z.writestr("META-INF/container.xml", '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>')
        z.writestr("content.opf", f'<package xmlns="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>{title}</dc:title><dc:creator>{author}</dc:creator><dc:subject>{subject}</dc:subject></metadata><manifest><item id="k" href="kaft.png" media-type="image/png" properties="cover-image"/></manifest></package>')
        z.writestr("kaft.png", cover(rgb))
books = [("Max Havelaar", "Multatuli", "Fiction", (122, 74, 42)), ("De kleine Johannes", "Frederik van Eeden", "Fantasy", (56, 112, 88)),
         ("Eline Vere", "Couperus, Louis", "Fiction / Literary", (140, 60, 92)), ("De stille kracht", "Couperus, Louis", "Fiction", (40, 84, 120)),
         ("Camera Obscura", "Hildebrand", "Literatuur", (90, 90, 96)), ("Sherlock Holmes", "Arthur Conan Doyle", "Detective", (150, 110, 40))]
for i, b in enumerate(books): epub(demo / "Bibliotheek" / f"boek{i}.epub", *b)
new = [("De avonden", "Reve, Gerard", "Fiction", (84, 60, 110)), ("Het diner", "Koch, Herman", "Thriller", (170, 60, 50)),
       ("De ontdekking van de hemel", "Mulisch, Harry", "Fiction", (50, 90, 150)), ("Het gouden ei", "Krabbé, Tim", "Suspense", (180, 140, 50)),
       ("Turks fruit", "Wolkers, Jan", "Fiction", (190, 90, 60)), ("Oeroeg", "Haasse, Hella S.", "Fiction", (70, 120, 80)),
       ("De aanslag", "Mulisch, Harry", "Fiction", (80, 80, 90)), ("Karakter", "Bordewijk, F.", "Fiction", (60, 60, 120))]
stock = demo / "Voorraad"
for i, b in enumerate(new): epub(stock / "nieuw" / f"97890{i}4426276_8f3a1c{i}e_v2_NL_retail.epub", *b)
for i in range(3):
    epub(stock / "titelloos" / f"dl_77310{i}92.epub", f"978902531688{i}_01", "", "", (120, 120, 120))
    epub(stock / "dubbel" / f"97890235{i}_kopie.epub", *books[0])
    (stock / "kapot" / f"97890999{i}_x.epub").write_bytes(b"geen geldig boek")
for folder, serial, extra, rows in [
    ("KOBOeReader", "N100", [books[0], books[2], ("Nooit meer slapen", "W.F. Hermans", "Fiction", (70, 100, 60))], [(0, 2, 100), (1, 1, 37)]),
    ("los-KOBOeReader 1", "N200", [books[0]], [(0, 1, 12)])]:
    root = demo / folder
    for i, b in enumerate(extra): epub(root / f"boek{i}.epub", *b)
    (root / ".kobo/version").write_text(f"{serial},4.9.77,4.38.0")
    db = sqlite3.connect(root / ".kobo/KoboReader.sqlite")
    db.execute("CREATE TABLE content (ContentID TEXT, ContentType TEXT, Title TEXT, Attribution TEXT, ReadStatus INTEGER, ___PercentRead INTEGER, Accessibility INTEGER, IsDownloaded TEXT)")
    for i, status, percent in rows:
        db.execute("INSERT INTO content VALUES (?,?,?,?,?,?,-1,'true')", (f"file:///mnt/onboard/boek{i}.epub", "6", "", "", status, percent))
    db.commit()
PY
[[ "$1" == --setup-only ]] && exit
EBIEB_TESTMAP="$demo" build/ebieb.app/Contents/MacOS/ebieb
