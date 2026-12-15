#!/usr/bin/env python3
"""
termcast.py - record a scripted terminal session as an asciinema cast (asciicast v2).

Usage:
  termcast.py [options] SCRIPT

It starts bash in a pseudo-terminal, in a fresh temporary home directory, types each command from SCRIPT
as a person would, and records what appears. Timestamps come from a synthetic clock (typing speed and pauses
are set by this script, not by how long commands take), so regenerating a cast gives the same timing.

SCRIPT lines:
  $ COMMAND       type COMMAND at the shell prompt, press Enter, and wait for the prompt to return
  > TEXT          type TEXT and Enter into the running program (eg hledger add); a bare > just presses Enter
  ! COMMAND       run COMMAND in the home directory before recording starts (setup, not shown)
  env NAME=VALUE  set an environment variable for the session (not shown); ~ in VALUE means the temporary home
  pause SECONDS   wait this long (on the cast's clock) before the next step
  # ...           a comment; blank lines are ignored too
Lines from the first `$` on are recorded; `!` and `env` lines must come before it.
After each command, the cast pauses for reading, longer for longer output (or as set by a following pause line).

Options:
  -o FILE        write the cast here (default: stdout)
  --cols N       terminal width (default 100)
  --rows N       terminal height (default 30)
  --title TEXT   the cast's title
  --home NAME    show the temporary home directory as NAME in the output (default: ~)
  --dir DIR      files to copy into the home directory before the setup lines run
  --step-text N FILE  also save the Nth command's line and output (counting $ lines from 1) as ANSI text,
                 eg for drawing a poster image with termshot.py

hledger is found on PATH; run this with `stack exec --` to use the development build.
The user's own hledger config, and other dotfiles, are not read, since HOME is the temporary directory.
"""

import argparse
import codecs
import fcntl
import json
import os
import pty
import random
import re
import select
import shutil
import struct
import subprocess
import sys
import tempfile
import termios
import time

PROMPT = '$ '


def parse_args():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument('script')
    p.add_argument('-o', '--output')
    p.add_argument('--cols', type=int, default=100)
    p.add_argument('--rows', type=int, default=30)
    p.add_argument('--title')
    p.add_argument('--home', default='~')
    p.add_argument('--dir')
    p.add_argument('--step-text', nargs=2, metavar=('N', 'FILE'))
    return p.parse_args()


class Recorder:
    """A bash session in a pseudo-terminal, with the output recorded against a synthetic clock."""

    def __init__(self, home, homename, env, cols, rows):
        self.events = []
        self.homename = homename
        # Decodes incrementally, since a read can end in the middle of a multi-byte character.
        self.decoder = codecs.getincrementaldecoder('utf-8')(errors='replace')
        self.t = 0.0
        self.rng = random.Random(1)
        self.homepaths = sorted({home, os.path.realpath(home)}, key=len, reverse=True)
        pid, fd = pty.fork()
        if pid == 0:
            os.chdir(home)
            os.execvpe('bash', ['bash', '--norc', '--noprofile', '-i'], env)
        self.pid, self.fd = pid, fd
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack('HHHH', rows, cols, 0, 0))
        # Wait for the first prompt, recording it.
        self.record(self.read_until(lambda out: out.endswith(PROMPT)))

    def read_until(self, done, timeout=60, quiet=0.15):
        """Read output until done(output) is true and no more arrives for a moment, or timeout seconds pass."""
        out, deadline, last = '', time.monotonic() + timeout, time.monotonic()
        while time.monotonic() < deadline:
            r, _, _ = select.select([self.fd], [], [], 0.02)
            if r:
                try:
                    chunk = os.read(self.fd, 65536)
                except OSError:
                    break
                if not chunk:
                    break
                out += self.decoder.decode(chunk)
                last = time.monotonic()
            elif done(out) and time.monotonic() - last > quiet:
                break
        return out

    def record(self, out):
        if out:
            for h in self.homepaths:
                out = out.replace(h, self.homename)
            self.events.append([round(self.t, 3), 'o', out])

    def type_text(self, text):
        """Type text one character at a time, recording the echo."""
        for c in text:
            os.write(self.fd, c.encode())
            self.record(self.read_until(lambda out: out != '', timeout=2, quiet=0.01))
            self.t += self.rng.uniform(0.04, 0.11)

    def press_enter(self, done, quiet):
        self.t += 0.35
        os.write(self.fd, b'\r')
        out = self.read_until(done, quiet=quiet)
        self.t += 0.05
        self.record(out)
        return out

    def command(self, cmd):
        self.t += 0.6
        self.type_text(cmd)
        return self.press_enter(lambda out: out.endswith(PROMPT), quiet=0.15)

    def input(self, text):
        self.t += 0.5
        self.type_text(text)
        return self.press_enter(lambda out: out != '', quiet=0.4)

    def pause_for(self, out):
        """A reading pause after some output: longer for more lines."""
        lines = out.count('\n')
        self.t += min(1.2 + 0.12 * lines, 6.0)

    def close(self):
        os.write(self.fd, b'exit\r')
        try:
            self.read_until(lambda out: False, timeout=2)
        finally:
            os.close(self.fd)
            os.waitpid(self.pid, 0)


def main():
    args = parse_args()
    with open(args.script) as f:
        lines = [l.rstrip('\n') for l in f]

    with tempfile.TemporaryDirectory(prefix='termcast') as home:
        if args.dir:
            shutil.copytree(args.dir, home, dirs_exist_ok=True)
        env = {
            'HOME': home, 'PATH': os.environ['PATH'], 'TERM': 'xterm-256color', 'LANG': 'en_US.UTF-8',
            'PS1': PROMPT, 'PS2': '> ', 'HISTFILE': '/dev/null', 'PAGER': 'cat', 'LESS': '-FRX',
        }
        steps = []
        for line in lines:
            if not line.strip() or line.startswith('#'):
                continue
            if line.startswith('env '):
                name, _, value = line[4:].partition('=')
                env[name.strip()] = re.sub(r'(^|(?<=[:=]))~', home, value.strip())
            elif line.startswith('! '):
                if steps:
                    sys.exit(f'termcast: setup line after the first command: {line}')
                subprocess.run(line[2:], shell=True, cwd=home, env=env, check=True)
            else:
                steps.append(line)

        rec = Recorder(home, args.home, env, args.cols, args.rows)
        ncommands, steptext = 0, None
        for i, step in enumerate(steps):
            nextstep = steps[i + 1] if i + 1 < len(steps) else ''
            if step.startswith('$ '):
                ncommands += 1
                firstevent = len(rec.events)
                out = rec.command(step[2:])
                if args.step_text and ncommands == int(args.step_text[0]):
                    steptext = PROMPT + ''.join(e[2] for e in rec.events[firstevent:])
            elif step == '>' or step.startswith('> '):
                out = rec.input(step[2:])
            elif step.startswith('pause '):
                rec.t += float(step.split()[1])
                continue
            else:
                sys.exit(f'termcast: unrecognised line: {step}')
            if not nextstep.startswith(('pause ', '> ')) and nextstep != '>':
                rec.pause_for(out)
        rec.close()
        if args.step_text:
            if steptext is None:
                sys.exit(f'termcast: there is no command {args.step_text[0]}')
            # Drop the bracketed paste mode escapes, carriage returns and the final prompt.
            steptext = re.sub(r'\x1b\[\?2004[hl]', '', steptext).replace('\r', '')
            with open(args.step_text[1], 'w') as f:
                f.write(steptext.removesuffix(PROMPT).rstrip('\n') + '\n')

    header = {'version': 2, 'width': args.cols, 'height': args.rows, 'env': {'TERM': 'xterm-256color'}}
    if args.title:
        header['title'] = args.title
    out = open(args.output, 'w') if args.output else sys.stdout
    with out:
        out.write(json.dumps(header) + '\n')
        for e in rec.events:
            out.write(json.dumps(e, ensure_ascii=False) + '\n')


if __name__ == '__main__':
    main()
