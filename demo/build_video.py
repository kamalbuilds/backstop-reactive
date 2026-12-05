#!/usr/bin/env python3
"""Builds demo/demo.mp4: narration (macOS say) + slides (Pillow) + real explorer screenshots (demo/shots), joined by ffmpeg.
Run from anywhere: python3 demo/build_video.py"""
import csv, re, subprocess, pathlib
from PIL import Image, ImageDraw, ImageFont

D = pathlib.Path(__file__).resolve().parent
ROOT = D.parent
SLIDES, AUDIO, SEG = D / "slides", D / "audio", D / "seg"
for p in (SLIDES, AUDIO, SEG):
    p.mkdir(exist_ok=True)
W, H = 1920, 1080
BG, PANEL, EDGE = (10, 14, 20), (18, 25, 35), (38, 50, 66)
TXT, MUTE = (232, 237, 242), (135, 149, 168)
AMBER, TEAL, BLUE, RED = (245, 165, 36), (45, 212, 191), (91, 140, 255), (255, 107, 107)

def hv(size, bold=False):
    return ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", size, index=1 if bold else 0)
def mono(size):
    return ImageFont.truetype("/System/Library/Fonts/Menlo.ttc", size)

def canvas():
    im = Image.new("RGB", (W, H), BG)
    return im, ImageDraw.Draw(im)

def wrap(d, text, font, width):
    out, line = [], ""
    for w in text.split():
        t = (line + " " + w).strip()
        if d.textlength(t, font=font) <= width:
            line = t
        else:
            out.append(line)
            line = w
    return out + [line]

def para(d, xy, text, font, fill, width, gap=1.3):
    x, y = xy
    for ln in wrap(d, text, font, width):
        d.text((x, y), ln, font=font, fill=fill)
        y += int(font.size * gap)
    return y

def box(d, xy, fill=PANEL, edge=EDGE, r=18, w=2):
    d.rounded_rectangle(xy, radius=r, fill=fill, outline=edge, width=w)

def arrow(d, pts, color, w=5, head=16, label=None, lfont=None, lpos=None):
    for a, b in zip(pts, pts[1:]):
        d.line([a, b], fill=color, width=w)
    (x0, y0), (x1, y1) = pts[-2], pts[-1]
    if abs(x1 - x0) >= abs(y1 - y0):
        s = 1 if x1 > x0 else -1
        tri = [(x1, y1), (x1 - s * head, y1 - head // 2 - 3), (x1 - s * head, y1 + head // 2 + 3)]
    else:
        s = 1 if y1 > y0 else -1
        tri = [(x1, y1), (x1 - head // 2 - 3, y1 - s * head), (x1 + head // 2 + 3, y1 - s * head)]
    d.polygon(tri, fill=color)
    if label:
        d.text(lpos, label, font=lfont, fill=color)

def header(d, kicker, title):
    d.text((80, 56), kicker, font=hv(26, True), fill=TEAL)
    d.text((80, 96), title, font=hv(58, True), fill=TXT)

def timeline(d, active):
    y = 985
    nodes = [("Base Sepolia", "price tick", "block 67,824,050", BLUE), ("Lasna", "react() runs", "block 10,024,773", TEAL), ("Base Sepolia", "liquidation", "block 67,824,053", AMBER)]
    xs = [300, 880, 1460]
    d.line([(xs[0], y), (xs[2], y)], fill=EDGE, width=4)
    for i, ((chain, what, blk, col), x) in enumerate(zip(nodes, xs)):
        on = i == active
        d.ellipse((x - 14, y - 14, x + 14, y + 14), fill=col if on else BG, outline=col, width=4)
        d.text((x + 30, y - 40), what, font=hv(26, True), fill=TXT if on else MUTE)
        d.text((x + 30, y + 2), chain + "  " + blk, font=mono(20), fill=col if on else MUTE)

# ---------- slides ----------
def s1():
    im, d = canvas()
    d.text((120, 250), "Backstop", font=hv(230, True), fill=TXT)
    d.text((126, 520), "Keeperless liquidation for Morpho Blue", font=hv(60), fill=AMBER)
    para(d, (126, 620), "A reactive contract rebuilds every borrower position, re-runs Morpho's health check on every price tick, and calls the vault that liquidates.", hv(36), MUTE, 1250)
    y = 880
    labels = ["price tick", "react()", "liquidated"]
    cols = [BLUE, TEAL, AMBER]
    xs = [200, 660, 1120]
    for i, (l, c, x) in enumerate(zip(labels, cols, xs)):
        box(d, (x, y, x + 300, y + 90), edge=c, w=3)
        d.text((x + 150 - d.textlength(l, font=mono(32)) / 2, y + 28), l, font=mono(32), fill=c)
        if i < 2:
            arrow(d, [(x + 300, y + 45), (xs[i + 1], y + 45)], MUTE, w=4)
    d.text((1480, y + 28), "1.1 s mean", font=hv(40, True), fill=AMBER)
    return im

def s2():
    im, d = canvas()
    header(d, "THE PROBLEM", "Morpho tells curators to run this themselves")
    box(d, (80, 220, 1840, 450), edge=AMBER, w=3)
    d.text((120, 240), "“", font=hv(150, True), fill=AMBER)
    d.text((230, 290), "Anyone can liquidate an unhealthy position, but no one has to.", font=hv(52, True), fill=TXT)
    d.text((230, 380), "Morpho docs, bad debt tutorial: docs.morpho.org/curate/tutorials-v2/bad-debt", font=mono(24), fill=MUTE)
    cards = [
        ("2,701", "liquidations in 24 hours on Base, 0 won by a production Morpho liquidation bot", "blog.masato25.com post-mortem, 2026-11-13", BLUE),
        ("89.52%", "of them were liquidated before the bot entered the race", "same post-mortem: 2,418 of 2,701 missed", RED),
        ("$7.70M", "of bad debt already written off by lenders, 58 stuck markets of 275", "morphowatch.com/bad-debt, 2026-11-30", AMBER),
    ]
    x = 80
    for big, txt, src, c in cards:
        box(d, (x, 500, x + 570, 960))
        d.rectangle((x, 500, x + 570, 512), fill=c)
        d.text((x + 36, 560), big, font=hv(120, True), fill=c)
        para(d, (x + 36, 720), txt, hv(34), TXT, 500)
        para(d, (x + 36, 880), src, mono(20), MUTE, 500, 1.25)
        x += 595
    return im

def s3():
    im, d = canvas()
    header(d, "HOW IT WORKS", "Origin event, reactive contract, callback")
    box(d, (60, 210, 680, 990), fill=(14, 20, 30), edge=BLUE, w=3)
    d.text((90, 228), "BASE SEPOLIA", font=hv(28, True), fill=BLUE)
    box(d, (120, 290, 620, 420), edge=BLUE)
    d.text((150, 312), "Morpho Blue market", font=hv(36, True), fill=TXT)
    d.text((150, 366), "borrow, repay, collateral", font=hv(26), fill=MUTE)
    box(d, (120, 500, 620, 630), edge=BLUE)
    d.text((150, 522), "Price oracle", font=hv(36, True), fill=TXT)
    d.text((150, 576), "emits PriceSet on every tick", font=hv(26), fill=MUTE)
    box(d, (120, 790, 620, 940), edge=AMBER, w=3)
    d.text((150, 812), "BackstopVault", font=hv(36, True), fill=TXT)
    d.text((150, 866), "pooled loan token, shared pro rata", font=hv(26), fill=MUTE)
    box(d, (1130, 270, 1860, 700), fill=(14, 20, 30), edge=TEAL, w=3)
    d.text((1160, 288), "REACTIVE LASNA", font=hv(28, True), fill=TEAL)
    box(d, (1170, 350, 1820, 670), edge=TEAL, w=3)
    d.text((1200, 372), "BackstopReactive", font=hv(40, True), fill=TXT)
    for i, t in enumerate(["rebuilds each borrower from events", "re-runs Morpho's health check", "on every price tick and position change", "requests the liquidation callback"]):
        d.text((1200, 450 + i * 52), t, font=hv(30), fill=MUTE if i != 3 else AMBER)
    lf = hv(24)
    arrow(d, [(620, 355), (1170, 420)], BLUE, label="6 market events", lfont=lf, lpos=(780, 345))
    arrow(d, [(620, 565), (1170, 600)], BLUE, label="PriceSet(price)", lfont=lf, lpos=(790, 590))
    arrow(d, [(1495, 670), (1495, 865), (620, 865)], AMBER, label="callback: liquidate(borrower, originBlock)", lfont=hv(28, True), lpos=(760, 815))
    arrow(d, [(120, 790), (90, 790), (90, 355), (120, 355)], AMBER)
    d.text((700, 905), "Vault calls Morpho.liquidate(). Seized collateral stays in the pool.", font=hv(28), fill=TXT)
    d.text((700, 950), "Depositors keep the liquidation incentive.", font=hv(28, True), fill=AMBER)
    return im

def s4():
    im, d = canvas()
    header(d, "WHAT THE REACTIVE CONTRACT COMPUTES", "Real work on every event, not a relay")
    cols = [
        ("1  REBUILD", BLUE, ["7 subscriptions on Base Sepolia:", "SupplyCollateral", "WithdrawCollateral", "Borrow", "Repay", "Liquidate", "AccrueInterest", "PriceSet (oracle)"], mono(28)),
        ("2  CHECK", TEAL, ["debt = ceil(borrowShares", "  x (totalBorrowAssets+1)", "  / (totalBorrowShares+1e6))", "", "maxDebt = collateral", "  x price / 1e36 x lltv", "", "unhealthy: maxDebt < debt"], mono(28)),
        ("3  ACT", AMBER, ["callback liquidate(borrower,", "  originBlock) to the vault", "", "gas limit 1,000,000", "no repeat request for 20", "blocks while one is pending", "", "Morpho re-checks health"], mono(28)),
    ]
    x = 80
    for t, c, lines, f in cols:
        box(d, (x, 250, x + 570, 900))
        d.rectangle((x, 250, x + 570, 262), fill=c)
        d.text((x + 36, 290), t, font=hv(40, True), fill=c)
        for i, ln in enumerate(lines):
            d.text((x + 36, 370 + i * 56), ln, font=f if i or t != "1  REBUILD" else hv(28), fill=TXT if i else MUTE)
        x += 595
    d.text((80, 940), "Rounding and virtual shares match Morpho Blue, so the verdict matches Morpho's own.", font=hv(34), fill=MUTE)
    return im

def shot(name, crop, scale, hl, title, kicker, big, lines, active, left_col):
    im, d = canvas()
    s = Image.open(D / "shots" / (name + ".png")).convert("RGB").crop(crop)
    s = s.resize((int(s.width * scale), int(s.height * scale)), Image.LANCZOS)
    sx, sy = 480, 150 + (780 - s.height) // 2
    sd = ImageDraw.Draw(s)
    for (x0, y0, x1, y1) in hl:
        sd.rounded_rectangle(((x0 - crop[0]) * scale, (y0 - crop[1]) * scale, (x1 - crop[0]) * scale, (y1 - crop[1]) * scale), radius=8, outline=AMBER, width=4)
    d.rectangle((sx - 6, sy - 6, sx + s.width + 6, sy + s.height + 6), fill=EDGE)
    im.paste(s, (sx, sy))
    d.text((60, 150), kicker, font=hv(26, True), fill=left_col)
    y = para(d, (60, 196), title, hv(48, True), TXT, 390, 1.15)
    d.text((60, y + 24), big, font=hv(44, True), fill=left_col)
    y += 100
    for ln in lines:
        y = para(d, (60, y), ln, hv(28), MUTE, 390, 1.3) + 14
    timeline(d, active)
    return im

def s5():
    return shot("origin", (280, 400, 1640, 900), 1.0, [(630, 478, 1200, 512), (630, 400, 1180, 432)], "Oracle price drops", "STEP 1  ORIGIN TX", "block 67,824,050", ["Base Sepolia. The oracle emits PriceSet, which BackstopReactive subscribes to.", "Status: Success"], 0, BLUE)

def s6():
    return shot("reactive", (208, 200, 1712, 1000), 0.9, [(718, 350, 1300, 372), (734, 900, 1316, 922), (232, 760, 950, 815)], "react() runs on Lasna", "STEP 2  REACTIVE TX", "block 10,024,773", ["The log from the Base oracle is delivered to the reactive contract.", "The callback to Base Sepolia shows requested, relayed, sent, included, confirmed, with its destination tx."], 1, TEAL)

def s7():
    return shot("callback", (280, 400, 1640, 1010), 1.0, [(630, 478, 1180, 512), (630, 870, 1620, 940)], "Vault liquidates the loan", "STEP 3  CALLBACK TX", "block 67,824,053", ["Same loop, 3 blocks and 1 second later.", "Debt repaid: 25,026 tUSD. Collateral seized: 9.675 tWETH."], 2, AMBER)

def s8():
    im, d = canvas()
    header(d, "LIVE LATENCY", "Price tick to liquidation, 10 loops")
    rows = list(csv.DictReader(open(ROOT / "evidence" / "loops.csv")))
    blocks = [int(r["blocks"]) for r in rows]
    secs = [int(r["seconds"]) for r in rows]
    assert len(rows) == 10 and sum(secs) / 10 == 1.1 and max(secs) == 2 and sum(blocks) / 10 == 5.4
    cx, cy, ch = 90, 960, 560
    box(d, (60, 230, 1280, 1010))
    unit = ch / 9
    for g in (0, 3, 6, 9):
        yy = cy - g * unit
        d.line([(cx + 60, yy), (1250, yy)], fill=EDGE, width=2)
        d.text((cx, yy - 14), str(g), font=mono(24), fill=MUTE)
    for i, (b, s_) in enumerate(zip(blocks, secs)):
        x0 = cx + 90 + i * 104
        d.rectangle((x0, cy - b * unit, x0 + 72, cy), fill=AMBER if s_ == 2 else TEAL)
        d.text((x0 + 36 - d.textlength(str(b), font=hv(32, True)) / 2, cy - b * unit - 44), str(b), font=hv(32, True), fill=TXT)
        d.text((x0 + 36 - d.textlength(str(i + 1), font=mono(24)) / 2, cy + 12), str(i + 1), font=mono(24), fill=MUTE)
    d.text((cx + 90, 252), "blocks from price tick to liquidation, by loop", font=hv(30), fill=MUTE)
    d.text((cx + 90, 296), "amber: the one loop that took 2 s. Every other loop took 1 s.", font=hv(26), fill=AMBER)
    stats = [("1.1 s", "mean seconds", TEAL), ("2 s", "max seconds", AMBER), ("5.4", "mean blocks, 200 ms each", BLUE), ("10 / 10", "loops liquidated", TXT)]
    y = 230
    for big, lab, c in stats:
        box(d, (1330, y, 1860, y + 180))
        d.text((1360, y + 16), big, font=hv(84, True), fill=c)
        d.text((1362, y + 126), lab, font=hv(30), fill=MUTE)
        y += 200
    return im

def s9():
    im, d = canvas()
    header(d, "TESTS", "6 fork tests on the real Morpho Blue deployment")
    items = [
        ("shadowLedgerMatchesMorphoAndLiquidatesOnCrash", "ledger equals Morpho after a day of interest; a crash triggers exactly one liquidation and the pool earns the incentive"),
        ("noDuplicateRequestWhilePending", "two price drops in a row still produce one callback request"),
        ("rejectsForeignCallbackSender", "only the callback proxy, relaying our reactive contract, can call the vault"),
        ("underwaterPositionRealizesBadDebt", "all collateral seized, residual debt realized, ledger matches Morpho"),
        ("dustPositionIsStillLiquidated", "a loan worth 30 cents is cleared"),
        ("healthyPositionIsNeverSeized", "Morpho refuses; the position stays open"),
    ]
    y = 230
    for n, t in items:
        box(d, (80, y, 1840, y + 108), r=14)
        d.text((110, y + 14), "PASS", font=mono(26), fill=TEAL)
        d.text((230, y + 12), n, font=mono(30), fill=TXT)
        d.text((230, y + 58), t if len(t) < 125 else t[:118].rsplit(" ", 1)[0] + " ...", font=hv(26), fill=MUTE)
        y += 124
    d.text((80, 990), "forge test: 6 passed, 0 failed", font=mono(34), fill=TEAL)
    return im

def s10():
    im, d = canvas()
    d.text((120, 170), "Backstop", font=hv(190, True), fill=TXT)
    d.text((126, 400), "Every second counts. Nobody has to run the keeper.", font=hv(52), fill=AMBER)
    rows = [("code", "github.com/kamalbuilds/backstop-reactive"), ("Base Sepolia vault", "0x74182E6da78a8bC148E9590D6E44BC5F0Cde3532"), ("Lasna reactive", "0x5299abD170Fe1a713Ec5FEb053A32b15ad0d77bd"), ("loop 1 callback", "0x721bbc554501d00fe0a39f60cffb8e7de607ce4b1818c8258cdc75c60686f0cd")]
    y = 560
    for k, v in rows:
        d.text((126, y + 6), k, font=hv(30, True), fill=MUTE)
        d.text((520, y), v, font=mono(30), fill=TXT)
        y += 80
    return im

SLIDE_FNS = {"1_title": s1, "2_problem": s2, "3_architecture": s3, "4_compute": s4, "5_origin": s5, "6_reactive": s6, "7_callback": s7, "8_latency": s8, "9_tests": s9, "10_close": s10}

def narration():
    txt = (D / "script.md").read_text()
    return [(m.group(1).strip().replace(" ", "_"), " ".join(m.group(2).split())) for m in re.finditer(r"^## ([^\n]+)\n(.*?)(?=^## |\Z)", txt, re.S | re.M)]

def run(*a):
    subprocess.run(list(map(str, a)), check=True, capture_output=True)

if __name__ == "__main__":
    segs = []
    for name, text in narration():
        SLIDE_FNS[name]().save(SLIDES / (name + ".png"))
        aiff = AUDIO / (name + ".aiff")
        run("say", "-v", "Samantha", "-r", "195", "-o", aiff, text)
        seg = SEG / (name + ".mp4")
        run("ffmpeg", "-y", "-loop", "1", "-framerate", "5", "-i", SLIDES / (name + ".png"), "-i", aiff, "-af", "apad=pad_dur=0.5", "-shortest",
            "-c:v", "libx264", "-tune", "stillimage", "-pix_fmt", "yuv420p", "-r", "25", "-c:a", "aac", "-b:a", "128k", "-ar", "44100", "-ac", "2", seg)
        segs.append(seg)
    lst = SEG / "list.txt"
    lst.write_text("".join(f"file '{s}'\n" for s in segs))
    run("ffmpeg", "-y", "-f", "concat", "-safe", "0", "-i", lst, "-c", "copy", D / "demo.mp4")
    print(subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", D / "demo.mp4"], text=True).strip())
