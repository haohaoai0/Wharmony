"""Check named ArkUI resources, locale parity and dark theme coverage."""
from pathlib import Path
import json
import re

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "entry/src/main/resources"
TEST_RESOURCES = ROOT / "entry/src/ohosTest/resources"


def elements(locale, kind, resources=RESOURCES):
    path = resources / locale / "element" / f"{kind}.json"
    values = json.loads(path.read_text(encoding="utf-8-sig"))[kind]
    names = [value["name"] for value in values]
    assert len(names) == len(set(names)), f"Duplicate {locale}/{kind} resource"
    return set(names)


def main():
    names = {kind: elements("base", kind) for kind in ["string", "float", "color"]}
    assert names["string"] == elements("en_US", "string"), "Chinese/English string names differ"
    test_strings = elements("base", "string", TEST_RESOURCES)
    assert test_strings == elements("en_US", "string", TEST_RESOURCES), "Test target string names differ"
    assert not names["string"] & test_strings, "Test strings shadow production resources"
    dark = elements("dark", "color")
    assert names["color"] == dark, "Light/dark color names differ"
    media = {path.stem for path in (RESOURCES / "base/media").iterdir() if path.is_file()}
    names["media"] = media
    references = 0
    for file in (ROOT / "entry/src").rglob("*.ets"):
        if not ("main" in file.parts or "ohosTest" in file.parts):
            continue
        for kind, name in re.findall(r"\$r\('app\.(string|float|color|media)\.([^']+)'\)", file.read_text(encoding="utf-8-sig")):
            available = names[kind] | test_strings if kind == "string" and "ohosTest" in file.parts else names[kind]
            assert name in available, f"Unresolved {kind}/{name} in {file.relative_to(ROOT)}"
            references += 1
    print(json.dumps({"references": references, "stringsPerLocale": len(names["string"]),
                      "colorsPerAppearance": len(dark), "dimensions": len(names["float"]),
                      "media": len(media), "testStringsPerLocale": len(test_strings),
                      "localeParity": True, "darkCoverage": True}, indent=2))


if __name__ == "__main__":
    main()
