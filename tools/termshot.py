#!/usr/bin/env python3
"""
termshot.py - draw terminal output as an SVG "screenshot" of a terminal window.

Usage:
  termshot.py [options] -- COMMAND [ARGS...]   run COMMAND (output captured with colour), draw it
  termshot.py [options] --tui -- COMMAND ...   run a full-screen COMMAND in tmux, draw its screen
  termshot.py [options] < FILE                 draw ANSI text from stdin

Options:
  -o FILE        write the SVG here (default: stdout)
  --prompt TEXT  show this command line above the output (default, with COMMAND: the command itself)
  --title TEXT   window title (default: none)
  --cols N       terminal width for --tui, and minimum drawn width (default 100)
  --rows N       terminal height for --tui (default 30)
  --keys KEYS    with --tui, keys to send (tmux send-keys syntax, space-separated) before capturing
  --light        light terminal colours (default dark)

Only the common SGR escapes are understood: reset, bold, dim, italic, underline, reverse,
the 16 basic colours, 256-colour and truecolour, and their resets. Other escapes are dropped.
Used for the screenshots on hledger.org's home page.
"""

import argparse
import html
import os
import re
import shlex
import subprocess
import sys
import time

FONT = "Menlo, 'DejaVu Sans Mono', Consolas, 'Liberation Mono', monospace"
FONTSIZE = 14
CW = 8.43      # Menlo's advance width at 14px
LH = 18        # line height
PAD = 14       # padding inside the window
TITLEBAR = 30
MARGIN = 0     # space around the window

DARK = dict(bg="#1e1f22", fg="#d4d4d4", title="#2b2d31", titlefg="#9a9da3", prompt="#7fd17f",
            palette=["#2e3436", "#f0605e", "#7fd17f", "#e5c07b", "#61a6ef", "#c678dd", "#56b6c2", "#d4d4d4",
                     "#7a7f85", "#ff7b78", "#98e698", "#f2d38f", "#80bfff", "#d891ef", "#6fcfda", "#ffffff"])
LIGHT = dict(bg="#ffffff", fg="#24292f", title="#ececec", titlefg="#6e7781", prompt="#1a7f37",
             palette=["#24292f", "#cf222e", "#116329", "#9a6700", "#0969da", "#8250df", "#1b7c83", "#6e7781",
                      "#57606a", "#a40e26", "#1a7f37", "#7d4e00", "#218bff", "#a475f9", "#3192aa", "#8c959f"])


def xterm256(n, palette):
    if n < 16:
        return palette[n]
    if n < 232:
        n -= 16
        steps = [0, 95, 135, 175, 215, 255]
        return "#%02x%02x%02x" % (steps[n // 36], steps[(n // 6) % 6], steps[n % 6])
    v = 8 + (n - 232) * 10
    return "#%02x%02x%02x" % (v, v, v)


class Style:
    def __init__(self):
        self.fg = self.bg = None
        self.bold = self.dim = self.italic = self.underline = self.reverse = False

    def copy(self):
        s = Style()
        s.__dict__.update(self.__dict__)
        return s

    def key(self):
        return tuple(sorted(self.__dict__.items()))


def apply_sgr(style, params, palette):
    ps = [int(p) if p else 0 for p in params.split(";")] if params else [0]
    i = 0
    while i < len(ps):
        p = ps[i]
        if p == 0: style = Style()
        elif p == 1: style.bold = True
        elif p == 2: style.dim = True
        elif p == 3: style.italic = True
        elif p == 4: style.underline = True
        elif p == 7: style.reverse = True
        elif p == 22: style.bold = style.dim = False
        elif p == 23: style.italic = False
        elif p == 24: style.underline = False
        elif p == 27: style.reverse = False
        elif 30 <= p <= 37: style.fg = palette[p - 30]
        elif 90 <= p <= 97: style.fg = palette[p - 90 + 8]
        elif p == 39: style.fg = None
        elif 40 <= p <= 47: style.bg = palette[p - 40]
        elif 100 <= p <= 107: style.bg = palette[p - 100 + 8]
        elif p == 49: style.bg = None
        elif p in (38, 48) and i + 1 < len(ps):
            if ps[i + 1] == 5 and i + 2 < len(ps):
                c = xterm256(ps[i + 2], palette); i += 2
            elif ps[i + 1] == 2 and i + 4 < len(ps):
                c = "#%02x%02x%02x" % tuple(ps[i + 2:i + 5]); i += 4
            else:
                c = None
            if p == 38: style.fg = c
            else: style.bg = c
        i += 1
    return style


ESC = re.compile(r"\x1b\[([0-9;?]*)([A-Za-z])|\x1b\][^\x07]*\x07|\x1b.")


def parse(text, palette):
    """ANSI text -> list of lines, each a list of (Style, str) runs."""
    lines, style = [], Style()
    for raw in text.rstrip("\n").split("\n"):
        runs, pos = [], 0
        raw = raw.rstrip("\r")
        for m in ESC.finditer(raw):
            if m.start() > pos:
                runs.append((style.copy(), raw[pos:m.start()]))
            if m.group(2) == "m":
                style = apply_sgr(style, m.group(1), palette)
            pos = m.end()
        if pos < len(raw):
            runs.append((style.copy(), raw[pos:]))
        lines.append(runs)
    return lines


def render(lines, cols, colors, title, prompt):
    width = max([cols] + [sum(len(t) for _, t in l) for l in lines])
    body = []
    if prompt is not None:
        body.append([(None, "$ "), ("prompt", prompt)])
    body += lines
    w = round(PAD * 2 + width * CW)
    h = round(TITLEBAR + PAD * 2 + len(body) * LH)
    W, H = w + 2 * MARGIN, h + 2 * MARGIN
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">',
           f'<rect x="{MARGIN}" y="{MARGIN}" width="{w}" height="{h}" rx="9" fill="{colors["bg"]}" stroke="#00000033"/>',
           f'<path d="M{MARGIN} {MARGIN + 9}a9 9 0 0 1 9 -9h{w - 18}a9 9 0 0 1 9 9v{TITLEBAR - 9}h-{w}z" fill="{colors["title"]}"/>']
    for i, c in enumerate(["#ff5f57", "#febc2e", "#28c840"]):
        out.append(f'<circle cx="{MARGIN + 18 + i * 20}" cy="{MARGIN + TITLEBAR / 2}" r="6" fill="{c}"/>')
    if title:
        out.append(f'<text x="{MARGIN + w / 2}" y="{MARGIN + TITLEBAR / 2 + 4.5}" text-anchor="middle" '
                   f'font-family="-apple-system, \'Segoe UI\', sans-serif" font-size="13" fill="{colors["titlefg"]}">'
                   f'{html.escape(title)}</text>')
    # Each text keeps its spaces with its own xml:space (browsers don't inherit it from the g).
    out.append(f'<g font-family="{FONT}" font-size="{FONTSIZE}">')
    x0, y0 = MARGIN + PAD, MARGIN + TITLEBAR + PAD
    for row, runs in enumerate(body):
        y = y0 + row * LH
        col, texts = 0, []
        for style, t in runs:
            if not t:
                continue
            x = x0 + col * CW
            if style == "prompt" or style is None:
                fill = colors["prompt"] if style is None else colors["fg"]
                texts.append(f'<text x="{x:.2f}" y="{y + 14}" fill="{fill}" xml:space="preserve">{html.escape(t)}</text>')
                col += len(t)
                continue
            fg, bg = style.fg or colors["fg"], style.bg
            if style.reverse:
                fg, bg = (style.bg or colors["bg"]), (style.fg or colors["fg"])
            if bg:
                out.append(f'<rect x="{x:.2f}" y="{y}" width="{len(t) * CW + 0.6:.2f}" height="{LH}" fill="{bg}"/>')
            if t.strip():
                attrs = f'x="{x:.2f}" y="{y + 14}" fill="{fg}" xml:space="preserve"'
                if style.bold: attrs += ' font-weight="bold"'
                if style.dim: attrs += ' opacity="0.6"'
                if style.italic: attrs += ' font-style="italic"'
                if style.underline: attrs += ' text-decoration="underline"'
                # pin each run's width, so other monospace fonts keep the columns aligned
                attrs += f' textLength="{len(t) * CW:.2f}" lengthAdjust="spacingAndGlyphs"'
                texts.append(f'<text {attrs}>{html.escape(t)}</text>')
            col += len(t)
        out += texts
    out += ["</g>", "</svg>"]
    return "\n".join(out) + "\n"


def screen_bg(lines, colors):
    """The background colour of most of the screen's cells (the terminal's own background, if that's most)."""
    counts = {}
    for runs in lines:
        for style, t in runs:
            bg = (style.fg or colors["fg"]) if style.reverse else (style.bg or colors["bg"])
            counts[bg] = counts.get(bg, 0) + len(t)
    return max(counts, key=counts.get) if counts else colors["bg"]


def run_tui(cmd, cols, rows, keys):
    session = f"termshot{os.getpid()}"
    subprocess.run(["tmux", "new-session", "-d", "-s", session, "-x", str(cols), "-y", str(rows),
                    "env", "TERM=xterm-256color", "COLORTERM=truecolor", *cmd], check=True)
    try:
        time.sleep(2)
        for k in keys:
            subprocess.run(["tmux", "send-keys", "-t", session, k], check=True)
            time.sleep(0.5)
        time.sleep(1)
        # -N keeps trailing spaces, so cells painted with a background colour keep it to the line's end
        return subprocess.run(["tmux", "capture-pane", "-p", "-e", "-N", "-t", session],
                              check=True, capture_output=True, text=True).stdout
    finally:
        subprocess.run(["tmux", "kill-session", "-t", session])


def main():
    ap = argparse.ArgumentParser(usage=__doc__)
    ap.add_argument("-o")
    ap.add_argument("--prompt")
    ap.add_argument("--title")
    ap.add_argument("--cols", type=int, default=100)
    ap.add_argument("--rows", type=int, default=30)
    ap.add_argument("--keys", default="")
    ap.add_argument("--tui", action="store_true")
    ap.add_argument("--light", action="store_true")
    ap.add_argument("cmd", nargs="*")
    a = ap.parse_args()
    colors = LIGHT if a.light else DARK
    prompt = a.prompt
    if a.cmd and a.tui:
        text = run_tui(a.cmd, a.cols, a.rows, a.keys.split())
    elif a.cmd:
        text = subprocess.run(a.cmd, capture_output=True, text=True, stdin=subprocess.DEVNULL).stdout
        if prompt is None:
            prompt = shlex.join(a.cmd)
    else:
        text = sys.stdin.read()
    lines = parse(text, colors["palette"])
    if a.tui:
        # A full-screen app usually paints its own background; use it for the whole window, padding included.
        colors = dict(colors, bg=screen_bg(lines, colors))
    svg = render(lines, a.cols, colors, a.title, prompt)
    if a.o:
        with open(a.o, "w") as f:
            f.write(svg)
    else:
        sys.stdout.write(svg)


if __name__ == "__main__":
    main()
