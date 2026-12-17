"""Build the offline discovery index from a pinned, unextracted GitHub ZIP.

python tools/classics.py .check/classics.zip
Archive: https://codeload.github.com/victorvwier/russian_literature/zip/<REVISION>
Only titles (first lines for unnamed poems), metadata and hashes ship in InkMind.
"""
import hashlib
import json
from pathlib import Path
import re
import sys
import zipfile

REVISION = "7683621eb9f4fe235041064eeccd33bc3503e8d3"
INDEX = Path("InkMind.swiftpm/Sources/Resources/Classics.json")
ALIASES = {"Чехов": "Антон Чехов", "М. Горький": "Максим Горький",
           "Федор Достоевский": "Фёдор Достоевский"}
TITLES = {11: "Война и мир", 991: "Мцыри", 1011: "Сокровенный человек",
          455: "Сказка о царе Салтане", 472: "Вишнёвый сад", 78: "Мёртвые души",
          2174: "Пётр Первый", 61: "Записки из Мёртвого дома"}
# The archive contains no genre field. Prefer known editions, then broad categories.
TYPES = {
    "Роман": {11, 12, 17, 30, 60, 64, 67, 69, 94, 96, 107, 436, 475, 479, 1099, 1165,
              1198, 1199, 1201, 1248, 1462, 1485, 1544, 1647, 1648, 1694, 2173, 2174, 4320},
    "Повесть": {6, 7, 9, 15, 18, 21, 29, 44, 77, 474, 480, 491, 980, 1006, 1009,
                1010, 1011, 1022, 1179, 1180, 1203, 1310, 1334, 1335, 1337, 1339,
                1377, 1539, 1543, 1565, 1646, 1720, 1757, 1764, 1854, 2402, 3221, 4302, 4308},
    "Пьеса": {5, 465, 472, 473, 971, 972, 973, 994, 1202, 1644},
    "Поэзия": {13, 78, 440, 991, 1149, 1158, 1232, 1239, 2175},
    "Сборник": {89, 1070, 1088, 1161, 1204, 1338},
    "Фантастика": {1494, 4316, 4257},
    "Приключения": {1845},
    "Публицистика": {66, 1007, 1850, 2378},
    "Рассказ": {65, 76, 464, 976, 986, 987, 1016, 1146, 1250, 1545},
}
GENRES = {key: genre for genre, keys in TYPES.items() for key in keys}


def classify(uid, author, title, lines):
    if uid in GENRES:
        return GENRES[uid]
    if title.lower().startswith(("сказка", "сказки")):
        return "Сказки"
    if author == "Александр Островский" or re.search(
            r"^(комедия|трагедия|драма|водевиль|пьеса)\b", lines[0], re.I):
        return "Пьеса"
    if author in {"Антон Чехов", "О. Генри"}:
        return "Рассказ"
    if sum(len(s) < 60 for s in lines) >= 0.83 * len(lines):
        return "Поэзия"
    if author in {"Александр Куприн", "Иван Бунин", "Андрей Платонов", "Максим Горький",
                  "Леонид Андреев", "Всеволод Гаршин"}:
        return "Рассказ"
    return "Проза"


def build(archive):
    rows = []
    with zipfile.ZipFile(archive) as source:
        for name in sorted(source.namelist()):
            if "/books/" not in name or name.endswith("/"):
                continue
            root, path = name.split("/", 1)
            assert root.endswith("-" + REVISION)
            folder, original, filename = path.split("/")
            assert folder == "books" and original not in {"", ".", ".."}
            title, suffix = filename.rsplit("_", 1)
            uid = int(suffix)
            data = source.read(name)
            lines = [s.strip() for s in data.decode("utf-8-sig").splitlines() if s.strip()]
            if not lines:
                print("Empty entry skipped:", uid)
                continue
            author = ALIASES.get(original.strip(), original.strip())
            title = TITLES.get(uid, " ".join(title.split()))
            if not any(ch.isalnum() for ch in title):
                first = next((s for s in lines if s != original and any(c.isalpha() for c in s)), "")
                title = (first[:75].rstrip(".,;: ") + "…") if first else f"Без названия · {uid}"
            genre = classify(uid, author, title, lines)
            words = len(re.findall(r"[^\W_]+(?:[-’'][^\W_]+)*", "\n".join(lines)))
            assert words > 0 and len(data) < 8 * 1024 * 1024 and len(title) <= 220
            rows.append(dict(id=uid, path=path, title=title, author=author, genre=genre,
                             words=words, bytes=len(data), digest=hashlib.sha256(data).hexdigest()))
    assert len(rows) == len({row["id"] for row in rows}) == 3752
    payload = ",\n".join(json.dumps(row, ensure_ascii=False, separators=(",", ":")) for row in rows)
    INDEX.write_text('{"revision":"' + REVISION + '","items":[\n' + payload + '\n]}\n',
                     encoding="utf-8", newline="\n")
    print(len(rows), "works,", len({row["author"] for row in rows}), "author bylines")


if __name__ == "__main__":
    build(sys.argv[1])
