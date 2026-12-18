"""Static checks for a Windows host. Apple compilation happens separately on macOS."""
import json
import hashlib
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET
import zipfile

sys.path.insert(0, ".check")
from tree_sitter import Language, Parser
import tree_sitter_swift
import yaml
from openstep_parser import OpenStepDecoder

parser = Parser(Language(tree_sitter_swift.language()))
sources = list(Path("InkMind.swiftpm").rglob("*.swift")) + list(Path("Tests").glob("*.swift"))
for source in sources:
    data = source.read_bytes()
    node = parser.parse(data).root_node
    def inspect(node):
        if node.is_error or node.is_missing:
            raise ValueError(f"{source} {node.start_point} {node.type}: {node.text[:100]}")
        for child in node.children:
            if child.has_error:
                inspect(child)
    inspect(node)
    assert not node.has_error, source
print("Parsed", len(sources), "Swift files")
resources = Path("InkMind.swiftpm/Sources/Resources")
puzzles = (resources / "Sudoku.txt").read_bytes().splitlines()
assert len(puzzles) == len(set(puzzles)) == 10000
assert all(re.fullmatch(rb"[0-9]{81}", line) for line in puzzles)
print("Checked Sudoku pack layout and 10,000 distinct boards")
digits = (resources / "SudokuDigits.bin").read_bytes()
assert digits[:4] == b"IMD1" and len(digits) == 4 + 4*(257*96+97*10)
assert "10.24432/C5MG6K" in (resources / "SudokuDigits-LICENSE.txt").read_text(encoding="utf-8")
print("Checked offline digit recognition model layout and attribution")
assert hashlib.sha256((resources / "IBMPlexMono-Bold.ttf").read_bytes()).hexdigest() == "ac27abd6450a64dd94467580a02fe6235156d5b92f2926ebbc8e7489df64e0be"
assert "SIL Open Font License" in (resources / "IBMPlexMono-OFL.txt").read_text(encoding="utf-8")
font = (resources / "MarckScript-Regular.ttf").read_bytes()
assert hashlib.sha256(font).hexdigest() == "504de8cc6f919163bc9afb67b9bc208d258230c5e8d00cb82ec52474f9fafc3b"
assert "SIL Open Font License" in (resources / "OFL.txt").read_text(encoding="utf-8")
print("Verified Marck Script font and OFL license")
workflow = yaml.load(Path(".github/workflows/ipa.yml").read_text(), Loader=yaml.BaseLoader)
assert list(workflow["on"]) == ["workflow_dispatch"]
assert workflow["permissions"] == {"contents":"read"}
assert workflow["jobs"]["build"]["runs-on"] in {"macos-26", "macos-26-intel"}
files = Path("InkMind.xcodeproj/project.pbxproj").read_text()
project = OpenStepDecoder.ParseFromString(files)
objects = project["objects"]
target = objects[objects[project["rootObject"]]["targets"][0]]
assert target["name"] == "InkMind"
assert objects[target["fileSystemSynchronizedGroups"][0]]["path"] == "InkMind.swiftpm/Sources"
references = set(re.findall(r"\b[0-9A-F]{24}\b", files))
declarations = re.findall(r"^\s*([0-9A-F]{24}) = \{", files, re.MULTILINE)
assert references == set(declarations) and len(declarations) == len(references) == 23
assert "InkLocal.m" in files and "Vendor/llama.xcframework" in files
assert any(objects[phase]["isa"] == "PBXCopyFilesBuildPhase" for phase in target["buildPhases"])
assert "InkMind.swiftpm/Sources" in files
assert "InkRecognition.m" in files and "InkRecognition.h" in files
for variant in ("Regular","Italic","Bold","BoldItalic"):
    font_data = (resources / f"OpenDyslexic-{variant}.otf").read_bytes()
    assert font_data.startswith(b"OTTO") and len(font_data) > 100000
assert "SIL Open Font License" in (resources / "OpenDyslexic-OFL.txt").read_text(encoding="utf-8")
icons = Path("Assets.xcassets/AppIcon.appiconset")
for icon in json.loads((icons / "Contents.json").read_text())["images"]:
    header = (icons / icon["filename"]).read_bytes()[:26]
    assert header[16:24] == (1024).to_bytes(4, "big") * 2 and header[25] == 2
print("Checked project references, icon header and manual workflow")
ET.parse("build/fixtures/Test.fb2")
with zipfile.ZipFile("build/fixtures/Test.epub") as book:
    assert not book.testzip()
    for path in book.namelist():
        if path != "mimetype":
            ET.fromstring(book.read(path))
print("Verified XML and ZIP fixture integrity")
