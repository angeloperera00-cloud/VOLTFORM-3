"""Extract user-facing string keys from VOLTFORM Swift sources.

Finds literals passed to SwiftUI text APIs, String(localized:), and the app's
own components that look their titles up as catalog keys. Interpolations are
converted to the format specifiers Xcode uses for String Catalog keys
(%lld for Int, %@ otherwise; a few known Double formatters become %@ because
they are pre-formatted Strings).

Usage: python3 extract_strings.py <VOLTFORM dir>  -> JSON list on stdout
"""
import json
import re
import sys
from pathlib import Path

CALLS = [
    r'Text\(', r'Label\(', r'Button\(', r'Toggle\(', r'TextField\(', r'Picker\(', r'Section\(',
    r'String\(localized:\s*', r'navigationTitle\(', r'accessibilityLabel\(Text\(', r'accessibilityHint\(Text\(',
    r'prompt:\s*Text\(', r'LocalizedStringKey\(', r'confirmationDialog\(\s*',
    # VOLTFORM components that look up their String titles as catalog keys
    r'DetailSection\(title:\s*', r'ToggleRow\(label:\s*', r'MetricCard\([^)]*?title:\s*', r'PrimaryButton\(title:\s*',
    r'DetailHeader\(title:\s*', r'NoteText\(text:\s*', r'StepHeader\([^)]*?title:\s*', r'StepHeader\([^)]*?subtitle:\s*',
    r'OptionCard\(\s*title:\s*', r'OptionCard\([^)]*?subtitle:\s*', r'SelectableRow\(title:\s*', r'insightRow\(\s*title:\s*', r'bodyStatRow\(title:\s*',
    r'overviewRow\([^)]*?label:\s*', r'StepperRow\(\s*label:\s*', r'row\(', r'sectionTitle\(',
]
LITERAL = r'"((?:[^"\\]|\\.)*)"'
INT_HINTS = ("Int(", "count", "days", "Days", ".level", "xp", "percent", "Count", "minutes", "Minutes", "sets", "Sets", "score", "Score", "done", "target", "workouts", "hours")


def specifier(expr):
    e = expr.strip()
    if e.startswith("Int(") or re.search(r'\b(count|days|level|xp|score|done|target|workouts|trainedGroups|durationMinutes|completedSets|plannedSets|index|step|delta|value|today|best|lastWeek|hoursAgo|percent|exerciseCount|estimatedMinutes|minutes|totalSets|sets)\b', e):
        if "String" not in e and "localizedName" not in e and "label" not in e and "rawValue" not in e and "formatted" not in e and "VoltFormat" not in e and "oneDecimal" not in e and "map" not in e:
            return "%lld"
    return "%@"


def to_key(raw):
    out, i = [], 0
    while i < len(raw):
        if raw.startswith("\\(", i):
            depth, j = 1, i + 2
            while j < len(raw) and depth:
                if raw[j] == "(":
                    depth += 1
                elif raw[j] == ")":
                    depth -= 1
                j += 1
            out.append(("SPEC", specifier(raw[i + 2:j - 1])))
            i = j
        else:
            out.append(raw[i])
            i += 1
    has_args = any(isinstance(p, tuple) for p in out)
    # With interpolations the key is a format string, so literal % becomes %%.
    key = "".join(p[1] if isinstance(p, tuple) else (p.replace("%", "%%") if has_args else p) for p in out)
    return key.replace('\\"', '"').replace("\\n", "\n")


def extract(root):
    keys = {}
    for path in sorted(Path(root).rglob("*.swift")):
        if "Preview" in path.name:
            continue
        src = path.read_text()
        for call in CALLS:
            for m in re.finditer(call + LITERAL, src):
                raw = m.group(1)
                if not raw.strip() or raw.startswith(("figure.", "voltform", "chevron")):
                    continue
                key = to_key(raw)
                if not re.search(r"[A-Za-z]", key):
                    continue
                keys.setdefault(key, set()).add(path.name)
    return {k: sorted(v) for k, v in sorted(keys.items())}


if __name__ == "__main__":
    print(json.dumps(extract(sys.argv[1]), indent=1, ensure_ascii=False))
