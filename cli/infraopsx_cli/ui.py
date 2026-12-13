"""Terminal UI and interactive prompt helpers."""

from __future__ import annotations

import os
import sys
from typing import Sequence


def _use_color() -> bool:
    return sys.stdout.isatty() and not os.environ.get("NO_COLOR")


def _fmt(code: str, text: str) -> str:
    if not _use_color():
        return text
    return f"\033[{code}m{text}\033[0m"


def heading(text: str) -> None:
    print(f"\n{_fmt('1;36', '== ' + text + ' ==')}")


def info(text: str) -> None:
    print(f"{_fmt('34', '[INFO]')} {text}")


def ok(text: str) -> None:
    print(f"{_fmt('32', '[OK]')}   {text}")


def warn(text: str) -> None:
    print(f"{_fmt('33', '[WARN]')} {text}")


def err(text: str) -> None:
    print(f"{_fmt('31', '[ERR]')}  {text}", file=sys.stderr)


def table(headers: Sequence[str], rows: Sequence[Sequence[str]]) -> None:
    widths = [len(h) for h in headers]
    for row in rows:
        for i, cell in enumerate(row):
            widths[i] = max(widths[i], len(str(cell)))
    sep = "  "
    print(sep.join(_fmt("1", str(h).ljust(widths[i])) for i, h in enumerate(headers)))
    print(sep.join("-" * w for w in widths))
    for row in rows:
        print(sep.join(str(cell).ljust(widths[i]) for i, cell in enumerate(row)))


def prompt_text(prompt: str, default: str | None = None, required: bool = False) -> str:
    suffix = f" [{default}]" if default not in (None, "") else ""
    while True:
        raw = input(f"{prompt}{suffix}: ").strip()
        if raw:
            return raw
        if default not in (None, ""):
            return str(default)
        if not required:
            return ""
        err("A value is required.")


def prompt_yes_no(prompt: str, default: bool = False) -> bool:
    hint = "Y/n" if default else "y/N"
    while True:
        raw = input(f"{prompt} [{hint}]: ").strip().lower()
        if not raw:
            return default
        if raw in ("y", "yes"):
            return True
        if raw in ("n", "no"):
            return False
        err("Please answer 'y' or 'n'.")


def prompt_choice(prompt: str, choices: Sequence[str], default: str) -> str:
    options = "/".join(choices)
    while True:
        raw = input(f"{prompt} ({options}) [{default}]: ").strip().lower()
        if not raw:
            return default
        if raw in choices:
            return raw
        err(f"Choose one of: {', '.join(choices)}.")
