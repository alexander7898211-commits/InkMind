"""Motion study for InkMask.swift, rendered with Pillow and NumPy without an Apple SDK."""
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFont

SCALE = 2
W, H = 736 * SCALE, 490 * SCALE
FONT = Path("InkMind.swiftpm/Sources/Resources/MarckScript-Regular.ttf")
PEN = ImageFont.truetype(str(FONT), 28 * SCALE)
COLOR = np.array([99, 22, 38], dtype=np.float32)
FACE = "C:/Windows/Fonts/georgia.ttf"
BOOK = ImageFont.truetype(FACE, 24 * SCALE)


def grain(x, y):
    seed = (x.astype(np.uint32) * np.uint32(0x9E3779B1)) ^ (y.astype(np.uint32) * np.uint32(0x85EBCA77))
    seed = (seed ^ (seed >> 16)) * np.uint32(0x7FEB352D)
    return (seed ^ (seed >> 15)).astype(np.int64)


def ink(lines):
    plate = Image.new("L", (W, H))
    pen = ImageDraw.Draw(plate)
    start = 0
    for i, phrase in enumerate(lines):
        x0 = 96 * SCALE
        for word in phrase.split():
            u = (x0/SCALE - 84 + PEN.getlength(word)/SCALE/2)/565
            dy = (u-.5)*(4.4*np.cos(i*2.45)-2.4) + 1.35*np.sin(u*5.3+i*1.7)+.43*np.sin(start*1.8)
            dx = 5.5*np.sin(i*2.1+.35)+.67*np.cos(start*.5)
            pen.text((x0+dx*SCALE, (194+i*41+dy)*SCALE), word, font=PEN, fill=255, anchor="ls")
            x0 += PEN.getlength(word+" ")
            start += len(word)+1
        assert x0 < 658*SCALE, (phrase, x0/SCALE)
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
    edge = np.minimum(90, np.maximum(0, imbalance - 128) * 90 // 768)
    xx, yy = x - 84*SCALE, y - 161*SCALE
    u, v, a, b = xx // 43, yy // 23, xx % 43, yy % 23
    def row(k):
        return (grain(u, k) % 57) * (43-a) + (grain(u+1, k) % 57) * a
    patch = (row(v) * (23-b) + row(v+1) * b) // (43*23)
    wave = xx*18//(565*SCALE) + yy*12//(len(lines)*41*SCALE)
    birth = edge + patch + grain(xx, yy) % 17 + wave + (255 - amount) // 16
    line = np.clip(yy//(41*SCALE),0,len(lines)-1)
    birth = birth // 3 + (line * 565*SCALE + xx) * 139 // (len(lines)*565*SCALE)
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
        select = line == j
        progress = opacity(.25)[select].sum() / amount[select].sum()
        if j == 0: assert progress > .1
        if j == len(lines)-1: assert progress < .05
        print("Line", j+1, "ink at 25% of emergence:", round(progress*100), "%")

    def render(t):
        frame = newer.copy()
        alpha = opacity(t)[:,None] / 255
        frame[y, x] = frame[y, x] * (1 - alpha) + COLOR * alpha
        return Image.fromarray(frame).resize((W//SCALE, H//SCALE), Image.Resampling.LANCZOS)
    return render


def backdrop():
    rng = np.random.default_rng(59)
    flecks = rng.uniform(-4, 4, (H, W))
    field = np.clip(np.array([225, 224, 217]) + flecks[:,:,None], 0, 255).astype("uint8")
    page = Image.fromarray(field)
    draw = ImageDraw.Draw(page)
    lines = [
        "На рассвете море отступило так далеко, что из воды",
        "показалась старая мостовая. Ещё вчера на этом",
        "месте рыбаки ставили сети, а сегодня можно было",
        "пройти пешком до самого острова. Только следов",
        "на мокром песке почему-то не оставалось.",
        "Между камнями поблёскивали лужицы. В одной",
        "из них лежала медная астролябия. Лида подняла",
        "её и протёрла стекло рукавом. На ободке тонкой",
        "вязью были выведены имена звёзд, и одна из них,",
        "самая маленькая, двигалась.",
        "— Не опоздай к приливу, — сказал за её спиной",
        "смотритель. Лида оглянулась. Старик стоял по",
        "щиколотку в воде, держа в руках башмаки."
    ]
    for i, text in enumerate(lines):
        draw.text((41*SCALE, (38+35*i)*SCALE), text, font=BOOK, fill="#242320", anchor="ls")
    return field, np.array(page)


def clearing():
    y,x = np.mgrid[0:H,0:W]/SCALE
    d = np.hypot(np.maximum(0, abs(x-366)-286), np.maximum(0, abs(y-244)-88))
    a = np.sin(.048*x+.031*y) + np.cos(.094*y-.015*x)
    b = np.cos(.093*x-.047*y) + np.sin(.215*x+.104*y)
    t = np.clip((d-24-6*a-3*b)/34,0,1)
    amount = 1-t*t*(3-2*t)
    start = np.clip(98*np.hypot(np.minimum(1.25,abs(x-366)/286), np.minimum(1.25,abs(y-244)/88))+14*a+8*b,0,174)
    assert np.all(amount[d == 0] == 1) and not amount[d>85].any()

    def render(t):
        phase = np.clip((t*256-start)/82,0,1)
        alpha = (amount * phase**2 * (3-2*phase))[:,:,None]
        return (older*(1-alpha)+paper*alpha).astype("uint8")
    return render


paper, older = backdrop()
depart = clearing()
newer = depart(1)
emerge = ink(["Астролябия — старинный прибор.", "С его помощью по высоте звёзд",
              "над горизонтом определяли время", "и широту места."])
preview = Path("dist")
preview.mkdir(exist_ok=True)
frames = [Image.fromarray(depart(i/22)).resize((W//2,H//2),Image.Resampling.LANCZOS)
          for i in range(23)] + [emerge(i/94) for i in range(1, 95)]
palette = frames[-1].quantize(colors=144)
indexed = [image.quantize(palette=palette, dither=Image.Dither.NONE) for image in frames]
durations = [40]*len(frames)
durations[0], durations[22], durations[-1] = 950, 170, 2650
out = preview / "InkMind-ink.gif"
indexed[0].save(out, save_all=True, append_images=indexed[1:], optimize=True, loop=0, duration=durations)
with Image.open(out) as gif:
    assert gif.n_frames >= 52
    print("Verified", gif.n_frames, "GIF frames")
check = Image.new("RGB", (W//2, (H//2)*4))
for n, i in enumerate([12, 24, 65, 116]):
    check.paste(frames[i], (0, n*H//2))
Path("build").mkdir(exist_ok=True)
check.save("build/ink-frames.png")
