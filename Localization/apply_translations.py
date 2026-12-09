"""Merge translation batches into Localization/translations/<code>.json.

Batches live in Localization/batches/*.json as {"keys": "<key list file>",
"<code>": [values aligned with the key list], ...}. Each value is validated:
it must keep exactly the same format specifiers (%@, %lld, %%) as its key,
so a translation can never crash or garble String(format:) at runtime.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SPEC = re.compile(r"%(?:%|@|lld|ld|d|lf|f|\d+\$@|\d+\$lld)")


def specs(text):
    return sorted(SPEC.findall(text))


def main():
    errors = 0
    merged = {}
    for batch in sorted((ROOT / "batches").glob("*.json")):
        data = json.loads(batch.read_text())
        keys = json.loads((ROOT / data.pop("keys")).read_text())
        for code, values in data.items():
            if len(values) != len(keys):
                print(f"{batch.name} {code}: {len(values)} values for {len(keys)} keys")
                errors += 1
                continue
            table = merged.setdefault(code, {})
            for key, value in zip(keys, values):
                if specs(key) != specs(value):
                    print(f"{batch.name} {code}: specifier mismatch for {key!r} -> {value!r}")
                    errors += 1
                    continue
                table[key] = value
    out = ROOT / "translations"
    out.mkdir(exist_ok=True)
    for code, table in merged.items():
        path = out / f"{code}.json"
        existing = json.loads(path.read_text()) if path.exists() else {}
        existing.update(table)
        path.write_text(json.dumps(existing, ensure_ascii=False, indent=1, sort_keys=True) + "\n")
    print(f"merged {len(merged)} languages, {errors} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
