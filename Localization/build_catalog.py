"""Build VOLTFORM/Localizable.xcstrings (Xcode String Catalog).

Usage: python3 Localization/build_catalog.py            (from the repo root)

Keys = strings extracted from SwiftUI / String(localized:) / component calls
(extract_strings.py) + enum display values + exercise and programme names.
Translations come from Localization/translations/<code>.json ({key: value}).
Every non-English value is written with state "needs_review" and a comment,
so Xcode shows which translations still need a native speaker's review.
Prints per-language coverage; keys without a translation fall back to English.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(Path(__file__).resolve().parent))
from extract_strings import extract  # noqa: E402

LANGUAGES = ["it", "es", "fr", "de", "pt-BR", "nl", "sv", "nb", "da", "fi", "pl", "ro", "ru", "uk", "tr",
             "ar", "hi", "bn", "ta", "si", "ja", "ko", "zh-Hans", "zh-Hant", "th", "vi", "id", "ms"]


def extra_keys():
    keys = set()
    enums = (ROOT / "VOLTFORM/Models/Enums.swift").read_text()
    keys.update(re.findall(r'case \w+ = "([^"]+)"', enums))
    keys.update(re.findall(r'return "([^"\\]+)"', enums))
    components = (ROOT / "VOLTFORM/Components/Components.swift").read_text()
    keys.update(re.findall(r'case \w+ = "([^"]+)"', components))
    exercises = (ROOT / "VOLTFORM/Recovery/ExerciseDatabase.swift").read_text()
    keys.update(re.findall(r'def\("[a-z_]+", "([^"]+)"', exercises))
    program = (ROOT / "VOLTFORM/Services/AIProgramEngine.swift").read_text()
    keys.update(re.findall(r'\("([A-Z][A-Za-z &/+×0-9-]+)", "(?:push|pull|legs|upper|lower|fullBody|chestBack|shouldersArms|chest|back|shoulders|arms)"', program))
    keys.update(re.findall(r'tag: "([^"]+)"', program))
    keys.update(re.findall(r'name: "([A-Z][^"]+)"', program))
    for path in (ROOT / "VOLTFORM").rglob("*.swift"):
        for block in re.findall(r'options: \[([^\]]+)\]', path.read_text()):
            keys.update(re.findall(r'"([^"]+)"', block))
    # Onboarding's "Creating your plan" checklist (array literals looked up as keys).
    onboarding = (ROOT / "VOLTFORM/Views/OnboardingView.swift").read_text()
    for block in re.findall(r'\? \[([^\]]+)\]\s*: \[([^\]]+)\]', onboarding):
        for part in block:
            keys.update(re.findall(r'"([^"]+)"', part))
    return {k for k in keys if re.search(r"[A-Za-z]", k) and not k.startswith(("figure.", "dumbbell", "flame", "heart", "bolt", "house", "person"))}


def main():
    keys = set(extract(ROOT / "VOLTFORM")) | extra_keys()
    translations = {}
    for code in LANGUAGES:
        path = ROOT / "Localization/translations" / f"{code}.json"
        translations[code] = json.loads(path.read_text()) if path.exists() else {}

    # Semantic keys need an explicit English value, otherwise the source table returns the key itself.
    source_values = {
        "facing.front": "Front",
        "facing.back": "Back",
        "facing.side": "Side",
        "nav.back": "Back",
    }

    strings = {}
    for key in sorted(keys):
        entry = {"extractionState": "manual"}
        locs = {}
        if key in source_values:
            locs["en"] = {"stringUnit": {"state": "translated", "value": source_values[key]}}
        for code in LANGUAGES:
            value = translations[code].get(key)
            if value:
                locs[code] = {"stringUnit": {"state": "needs_review", "value": value}}
        if any(code != "en" for code in locs):
            entry["comment"] = "Machine-prepared translation — needs review by a native speaker."
        if locs:
            entry["localizations"] = locs
        strings[key] = entry

    catalog = {"sourceLanguage": "en", "strings": strings, "version": "1.0"}
    out = ROOT / "VOLTFORM/Localizable.xcstrings"
    out.write_text(json.dumps(catalog, ensure_ascii=False, indent=2, sort_keys=True) + "\n")

    print(f"{len(keys)} keys -> {out.relative_to(ROOT)}")
    report = {}
    for code in LANGUAGES:
        done = sum(1 for k in keys if translations[code].get(k))
        unknown = [k for k in translations[code] if k not in keys]
        report[code] = {"translated": done, "total": len(keys), "pct": round(100 * done / len(keys), 1), "orphans": len(unknown)}
        print(f"  {code:8s} {done:4d}/{len(keys)}  ({report[code]['pct']}%)" + (f"  {len(unknown)} orphan keys" if unknown else ""))
    (ROOT / "Localization/coverage.json").write_text(json.dumps(report, indent=1) + "\n")
    (ROOT / "Localization/all_keys.json").write_text(json.dumps(sorted(keys), ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    main()
