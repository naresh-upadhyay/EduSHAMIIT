"""CSV formula-injection neutralization helpers for export endpoints."""

from __future__ import annotations

import csv
import re
from typing import Any, Iterable, Mapping, Sequence

_SAFE_NEGATIVE_NUM = re.compile(r"^-\d+(?:\.\d+)?$")
_FORMULA_PREFIXES = ("=", "+", "-", "@", "\t", "\r")


def safe_csv_cell(value: Any) -> Any:
    """Neutralize spreadsheet formula triggers unless the value is a plain negative number."""
    if value is None or isinstance(value, (int, float, bool)):
        return value
    text = str(value)
    if text and text[0] in _FORMULA_PREFIXES:
        if text[0] == "-" and _SAFE_NEGATIVE_NUM.match(text):
            return text
        return "'" + text
    return text


def safe_csv_row(row: Iterable[Any]) -> list[Any]:
    return [safe_csv_cell(v) for v in row]


class SafeCsvWriter:
    """Drop-in replacement around csv.writer that neutralizes dangerous formula prefixes."""

    def __init__(self, f: Any, **kwargs: Any) -> None:
        self._writer = csv.writer(f, **kwargs)

    def writerow(self, row: Iterable[Any]) -> Any:
        return self._writer.writerow(safe_csv_row(row))

    def writerows(self, rows: Iterable[Iterable[Any]]) -> None:
        for row in rows:
            self.writerow(row)


class SafeCsvDictWriter:
    """Drop-in replacement around csv.DictWriter that neutralizes dangerous formula prefixes."""

    def __init__(self, f: Any, fieldnames: Sequence[str], **kwargs: Any) -> None:
        self._writer = csv.DictWriter(f, fieldnames=fieldnames, **kwargs)

    def writeheader(self) -> Any:
        return self._writer.writeheader()

    def writerow(self, rowdict: Mapping[str, Any]) -> Any:
        return self._writer.writerow({k: safe_csv_cell(v) for k, v in rowdict.items()})

    def writerows(self, rowdicts: Iterable[Mapping[str, Any]]) -> None:
        for row in rowdicts:
            self.writerow(row)
