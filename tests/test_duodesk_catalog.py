"""Validate all app catalog entries and every literal used with the runtime localizer."""
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = root / "ios/Henge"
formats = re.compile(r"%(?:@|%|(?:\d+\$)?(?:\.\d+)?[dfiu])")
literal = re.compile(r'L10n\.(?:text|format)\(\s*("(?:\\.|[^"\\])*")')
catalog = json.loads((app / "Resources/Localizable.xcstrings").read_text())
assert catalog["sourceLanguage"] == "en"
entries = catalog["strings"]
for key, item in entries.items():
    translations = item["localizations"]
    english = translations["en"]["stringUnit"]["value"]
    assert english.strip() and formats.findall(english) == formats.findall(key), key
    pt = translations["pt-BR"]["stringUnit"]
    assert pt["state"] == "translated" and pt["value"].strip(), key
    assert formats.findall(key) == formats.findall(pt["value"]), key
    assert re.findall(r"https://[^)]+", key) == re.findall(r"https://[^)]+", pt["value"]), key
keys = {json.loads(match) for path in app.rglob("*.swift") for match in literal.findall(path.read_text())}
assert not keys.difference(entries), keys.difference(entries)
assert {"Enable JIT", "Enabling JIT…", "App language", "US (Default)", "Brazilian (ABNT2)",
        "Recommended", "Best Performance"}.issubset(entries)
hid = (root / "devices/xhci.c").read_text().split("linux_to_hid[256] = {", 1)[1].split("};", 1)[0]
codes = [int(x, 16) for x in re.findall(r"0x[0-9a-f]+", hid)]
assert codes[86] == 0x64 and codes[89] == 0x87
print(f"Catalog checks passed: {len(entries)} pairs, {len(keys)} literal keys, ISO and ABNT2 HID codes")
about = entries["DuoDesk — macOS Virtualization for iPadOS & iOS"]["localizations"]
for language in ["en", "pt-BR"]:
    assert all(credit in about[language]["stringUnit"]["value"] for credit in ("DuoDesk", "iDream", "Jacob Salih", "Henge"))
assert 'By Dihtech instagram @dih_tech' in (app / 'SettingsView.swift').read_text()
