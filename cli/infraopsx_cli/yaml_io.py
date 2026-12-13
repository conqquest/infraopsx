"""YAML reading and writing with PyYAML and a zero-dependency fallback."""

from __future__ import annotations

from typing import Any

try:
    import yaml as _pyyaml  # type: ignore
except ImportError:  # pragma: no cover - exercised when PyYAML is absent
    _pyyaml = None


def _parse_scalar(token: str) -> Any:
    val = token.strip()
    if val in ("null", "~", ""):
        return None
    if val == "true":
        return True
    if val == "false":
        return False
    if (val.startswith('"') and val.endswith('"')) or (val.startswith("'") and val.endswith("'")):
        return val[1:-1]
    if val.isdigit() or (val.startswith("-") and val[1:].isdigit()):
        return int(val)
    return val


def _strip_comment(line: str) -> str:
    in_single = False
    in_double = False
    for idx, ch in enumerate(line):
        if ch == "'" and not in_double:
            in_single = not in_single
        elif ch == '"' and not in_single:
            in_double = not in_double
        elif ch == "#" and not in_single and not in_double:
            return line[:idx]
    return line


def _fallback_load(text: str) -> Any:
    raw_lines = []
    for raw in text.splitlines():
        cleaned = _strip_comment(raw).rstrip()
        if cleaned.strip():
            indent = len(cleaned) - len(cleaned.lstrip(" "))
            raw_lines.append((indent, cleaned.strip()))
    if not raw_lines:
        return {}

    def parse_block(index: int, expected_indent: int) -> tuple[Any, int]:
        if index >= len(raw_lines):
            return {}, index
        is_list = raw_lines[index][1].startswith("- ") or raw_lines[index][1] == "-"
        if is_list:
            items: list[Any] = []
            while index < len(raw_lines) and raw_lines[index][0] == expected_indent and (
                raw_lines[index][1].startswith("- ") or raw_lines[index][1] == "-"
            ):
                content = raw_lines[index][1][1:].strip()
                index += 1
                if not content:
                    if index < len(raw_lines) and raw_lines[index][0] > expected_indent:
                        nested, index = parse_block(index, raw_lines[index][0])
                        items.append(nested)
                    else:
                        items.append(None)
                elif ":" in content and not content.startswith(('"', "'")):
                    key, _, rest = content.partition(":")
                    entry: dict[str, Any] = {key.strip(): _parse_scalar(rest) if rest.strip() else None}
                    if index < len(raw_lines) and raw_lines[index][0] > expected_indent:
                        more, index = parse_block(index, raw_lines[index][0])
                        if isinstance(more, dict):
                            entry.update(more)
                    items.append(entry)
                else:
                    items.append(_parse_scalar(content))
            return items, index

        mapping: dict[str, Any] = {}
        while index < len(raw_lines) and raw_lines[index][0] == expected_indent:
            line = raw_lines[index][1]
            if line.startswith("- ") or ":" not in line:
                break
            key, _, rest = line.partition(":")
            key = key.strip()
            rest = rest.strip()
            index += 1
            if rest.startswith("[") and rest.endswith("]"):
                inner = rest[1:-1].strip()
                mapping[key] = [_parse_scalar(part) for part in inner.split(",") if part.strip()] if inner else []
            elif rest == "{}":
                mapping[key] = {}
            elif rest:
                mapping[key] = _parse_scalar(rest)
            elif index < len(raw_lines) and (
                raw_lines[index][0] > expected_indent
                or (
                    raw_lines[index][0] == expected_indent
                    and (raw_lines[index][1].startswith("- ") or raw_lines[index][1] == "-")
                )
            ):
                nested, index = parse_block(index, raw_lines[index][0])
                mapping[key] = nested
            else:
                mapping[key] = None
        return mapping, index

    parsed, _ = parse_block(0, raw_lines[0][0])
    return parsed


def _format_scalar(value: Any) -> str:
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    text = str(value)
    if text == "" or any(ch in text for ch in (":", "#", "{", "}", "[", "]", "\n")) or text.lower() in (
        "true",
        "false",
        "null",
        "yes",
        "no",
    ) or text.isdigit():
        escaped = text.replace('"', '\\"')
        return f'"{escaped}"'
    return text


def _fallback_dump(data: Any, indent: int = 0) -> str:
    pad = " " * indent
    if isinstance(data, dict):
        lines: list[str] = []
        for k, v in data.items():
            if isinstance(v, dict):
                if not v:
                    lines.append(f"{pad}{k}: {{}}")
                else:
                    lines.append(f"{pad}{k}:")
                    lines.append(_fallback_dump(v, indent + 2))
            elif isinstance(v, list):
                if not v:
                    lines.append(f"{pad}{k}: []")
                else:
                    lines.append(f"{pad}{k}:")
                    lines.append(_fallback_dump(v, indent + 2))
            else:
                lines.append(f"{pad}{k}: {_format_scalar(v)}")
        return "\n".join(lines)
    if isinstance(data, list):
        lines = []
        for item in data:
            if isinstance(item, (dict, list)):
                lines.append(f"{pad}-")
                lines.append(_fallback_dump(item, indent + 2))
            else:
                lines.append(f"{pad}- {_format_scalar(item)}")
        return "\n".join(lines)
    return f"{pad}{_format_scalar(data)}"


def load_yaml(text: str) -> Any:
    if _pyyaml is not None:
        return _pyyaml.safe_load(text) or {}
    return _fallback_load(text)


def dump_yaml(data: dict[str, Any]) -> str:
    if _pyyaml is not None:
        return _pyyaml.safe_dump(data, sort_keys=False, default_flow_style=False)
    return _fallback_dump(data) + "\n"
