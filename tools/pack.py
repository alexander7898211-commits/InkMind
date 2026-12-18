"""Package only the app code, bundled catalogues, fonts and licenses."""
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

root = Path("InkMind.swiftpm")
paths = [root / "Package.swift", *sorted((root / "Sources").glob("*.swift"))]
paths += [root / "Sources/Resources" / name for name in ("Classics.json","Sudoku.txt","SudokuDigits.bin","SudokuDigits-LICENSE.txt")]
paths += [root / "Sources/Resources" / name for name in ("MarckScript-Regular.ttf", "OFL.txt", "IBMPlexMono-Bold.ttf", "IBMPlexMono-OFL.txt", "llama-LICENSE.txt", "Qwen-LICENSE.txt")]
for face in ("ptserif","ptsans","literata","merriweather","roboto","lora","opensans"):
    paths += [root / "Sources/Resources" / (face+suffix) for suffix in (".ttf","-OFL.txt")]
paths += [root / "Sources/Resources" / ("OpenDyslexic-" + name)
          for name in ("Regular.otf","Bold.otf","Italic.otf","BoldItalic.otf","OFL.txt")]
assert len(paths) > 5
Path("dist").mkdir(exist_ok=True)
with ZipFile("dist/InkMind-iPad.zip", "w", ZIP_DEFLATED) as out:
    for source in paths:
        out.write(source, source.as_posix())
with ZipFile("dist/InkMind-iPad.zip") as out:
    assert not out.testzip()
    assert out.namelist() == [p.as_posix() for p in paths]
    assert all(out.read(p.as_posix()) == p.read_bytes() for p in paths)
print(f"Verified {len(paths)} files in dist/InkMind-iPad.zip")
