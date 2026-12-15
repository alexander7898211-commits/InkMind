"""Motion study for InkMask.swift, rendered with Pillow and NumPy without an Apple SDK."""
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFont

SCALE = 2
W, H = 736 * SCALE, 348 * SCALE
FONT = Path("InkMind.swiftpm/Sources/Resources/MarckScript-Regular.ttf")
PEN = ImageFont.truetype(str(FONT), 38 * SCALE)
COLOR = np.array([43, 27, 18], dtype=np.float32)


def grain(x, y):
    seed = (x.astype(np.uint32) * np.uint32(0x9E3779B1)) ^ (y.astype(np.uint32) * np.uint32(0x85EBCA77))
    seed = (seed ^ (seed >> 16)) * np.uint32(0x7FEB352D)
    return (seed ^ (seed >> 15)).astype(np.int64)


def ink(lines):
    plate = Image.new("L", (W, H))
    pen = ImageDraw.Draw(plate)
    for index, phrase in enumerate(lines):
        pen.text((49 * SCALE, (151 + index * 50) * SCALE), phrase, font=PEN, fill=255, anchor="ls")
    coverage = np.asarray(plate, dtype=np.int32)
    y, x = np.nonzero(coverage)
    amount = coverage[y, x]

    def reach(dx, dy):
        total = np.zeros_like(amount)
        active = np.ones_like(amount, dtype=bool)
        for n in range(1, 9):
            value = coverage[y + n * dy, x + n * dx]
            total += value * active
            active &= value >= 128
        return total

    thickness = np.full_like(amount, 1_000_000)
    imbalance = np.zeros_like(amount)
    for dx, dy in [(1, 0), (0, 1), (1, 1), (1, -1)]:
        a, b = reach(-dx, -dy), reach(dx, dy)
        measured = (a + b + amount) * (10 if dx * dy == 0 else 14)
        imbalance = np.where(measured < thickness, np.abs(a - b), imbalance)
        thickness = np.minimum(thickness, measured)
    edge = np.minimum(106, np.maximum(0, imbalance - 128) * 106 // 768)
    birth = edge + grain(x // 9, y // 6) % 46 + grain(x, y) % 29 + y * 12 // H + (255 - amount) // 16
    assert birth.min() >= 0 and birth.max() <= 207

    def opacity(t):
        phase = np.clip((t * 300 - birth) / 92, 0, 1)
        return np.rint(255 * phase**2 * (3 - 2*phase)).astype(np.int32) * amount // 255

    # Stroke geometry must be stationary, monotone and exact at the endpoints.
    assert not opacity(0).any() and np.array_equal(opacity(1), amount)
    old = opacity(0)
    for tick in range(1, 31):
        new = opacity(tick / 30)
        assert np.all(new >= old)
        old = new
    for j in range(len(lines)):
        select = (y >= (115+j*50)*SCALE) & (y < (165+j*50)*SCALE)
        progress = opacity(.25)[select].sum() / amount[select].sum()
        assert .05 < progress < .65
        print("Line", j+1, "ink at 25% of emergence:", round(progress*100), "%")

    def render(t):
        frame = paper.copy()
        alpha = opacity(t)[:,None] / 255
        frame[y, x] = frame[y, x] * (1 - alpha) + COLOR * alpha
        return Image.fromarray(frame).resize((W//SCALE, H//SCALE), Image.Resampling.LANCZOS)
    return render


def backdrop():
    rng = np.random.default_rng(59)
    flecks = rng.normal(0, 4.3, (H, W))
    drift = np.asarray(Image.fromarray(rng.normal(0, 1.9, (11, 20)).astype("float32"))
                       .resize((W, H), Image.Resampling.BICUBIC))
    field = np.clip(np.array([249, 241, 220]) + (flecks+drift)[:,:,None], 0, 255).astype("uint8")
    page = Image.fromarray(field)
    draw = ImageDraw.Draw(page)
    draw.text((51*SCALE, 63*SCALE), "Астролябия", anchor="ls",
              font=ImageFont.truetype(str(FONT), 45*SCALE), fill="#163d38")
    draw.line((52*SCALE, 87*SCALE, W-52*SCALE, 87*SCALE), fill="#ccb995", width=SCALE)
    for i in [0,1]:
        x, y, r = (638+23*i)*SCALE, (51-14*i)*SCALE, (14-8*i)*SCALE
        draw.polygon([(x,y-r),(x+.22*r,y-.25*r),(x+r*.82,y),(x+.22*r,y+.25*r),
                      (x,y+r),(x-.22*r,y+.25*r),(x-r*.82,y),(x-.22*r,y-.25*r)],fill='#9d773e')
    return np.array(page)


paper = backdrop()
depart = ink(["Что значит «астролябия»?"])
emerge = ink(["Астролябия — старинный прибор.", "С его помощью по высоте звёзд",
              "над горизонтом определяли время", "и широту места."])
preview = Path("dist")
preview.mkdir(exist_ok=True)
frames = [depart(i/22) for i in range(22, -1, -1)] + [emerge(i/41) for i in range(1, 42)]
palette = frames[-1].quantize(colors=144)
indexed = [image.quantize(palette=palette, dither=Image.Dither.NONE) for image in frames]
durations = [40]*len(frames)
durations[0], durations[22], durations[-1] = 550, 170, 2650
out = preview / "InkMind-ink.gif"
indexed[0].save(out, save_all=True, append_images=indexed[1:], optimize=True, loop=0, duration=durations)
with Image.open(out) as gif:
    assert gif.n_frames >= 52
    print("Verified", gif.n_frames, "GIF frames")
check = Image.new("RGB", (W//2, (H//2)*4))
for n, i in enumerate([10, 31, 40, 63]):
    check.paste(frames[i], (0, n*H//2))
Path("build").mkdir(exist_ok=True)
check.save("build/ink-frames.png")
