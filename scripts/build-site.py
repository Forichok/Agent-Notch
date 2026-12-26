#!/usr/bin/env python3
"""Build the two static, dependency-free pages. Text pairs use [[English|Русский]]."""
import argparse
import json
from pathlib import Path
import re
from html import escape

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "site"
WEB = "https://forichok.github.io/Agent-Notch/"
REPO = "https://github.com/Forichok/Agent-Notch"
VERSION = re.search(r"^## \[(\d+\.\d+\.\d+)\]", (ROOT / "CHANGELOG.md").read_text(), re.M)[1]
DMG = f"{REPO}/releases/download/v{VERSION}/AgentNotch-{VERSION}.dmg"
BREW = "brew install --cask forichok/tap/agent-notch"

# The label comes from the Mac app. The swatches reflect each panel's palette.
PALETTES = {
    "pixel": "342e7c 79a1ff ffd16b", "sakura": "743e64 ff9cbe ffe6cc",
    "glass": "436795 8ecbfc e0f7ff", "ducks": "1574ab 44d8e6 ffd033",
    "kintsugi": "25283d 997040 f4d889", "aurora": "1e2960 776bdb 57fabe",
    "paper": "ae6839 e7c49c fff3d8", "synthwave": "6312be f647c1 56e7fb",
    "blueprint": "143b9b 4a9cfb bce2ff", "matcha": "2a5b44 9cca82 f7efd5",
    "observatory": "1c2358 7479e6 dbbc72", "terminal": "1f1f23 6d6d73 f5ad50",
    "cassette": "503774 ec596e feb861", "reef": "094565 13ccbf ff8c77",
    "midnight": "25244b 6853bf bfa6ff", "brutal": "33333b e5e2dc f6ed33",
    "risograph": "2b58a3 ff603e fce4c3", "console": "324340 85ada6 f8ab6a",
    "metro": "df4251 58ae91 f0cb57", "wasteland": "403b28 ac8843 d1f083",
    "phosphor": "173721 4aa857 9bff83", "cathedral": "4347b6 c23d6f f5c267",
    "hologram": "454387 55e2ec d29bfe"
}


def theme_list(ru):
    swift = (ROOT / "Sources/AgentsNotch/SettingsText.swift").read_text()
    labels = {key: (en, local)[ru] for key, en, local in
              re.findall(r'case \.(\w+): Loc.t\("([^"]+)", "([^"]+)"\)', swift)
              if key in PALETTES}
    markup = []
    for key, colors in PALETTES.items():
        a, b, c = colors.split()
        selected = str(key == "pixel").lower()
        markup.append(f'<button type="button" data-theme="{key}" aria-pressed="{selected}" '
                      f'style="--a:#{a};--b:#{b};--c:#{c}">'
                      f'<i aria-hidden="true"></i>{escape(labels[key])}</button>')
    return "\n          ".join(markup)


def render(lang):
    ru = lang == "ru"
    src = (ROOT / "scripts/site/page.html").read_text()
    src = src.replace("{{demo}}", (ROOT / "scripts/site/demo.html").read_text().strip())
    src = re.sub(r"\[\[([^|\n]+)\|([^\n]+?)\]\]", lambda m: m[1 + ru], src)
    title = ("Agent Notch — Claude Code, Codex и ZCode в чёлке MacBook" if ru else
             "Agent Notch — Claude Code, Codex & ZCode in your MacBook notch")
    desc = ("Следите за работой агентов и разрешайте команды прямо из чёлки или строки меню Mac. "
            "Попробуйте демо и выберите одну из 23 тем. Бесплатно, с открытым кодом." if ru else
            "Monitor coding agents and approve commands from your MacBook notch or Mac menu bar. "
            "Try a sample request and explore 23 themes. Free and open source.")
    url = WEB + ("ru/" if ru else "")
    schema = {
        "@context": "https://schema.org", "@type": "SoftwareApplication",
        "name": "Agent Notch", "url": url, "description": desc, "inLanguage": lang,
        "operatingSystem": "macOS 14 or later", "processorRequirements": "Apple silicon",
        "applicationCategory": "DeveloperApplication", "softwareVersion": VERSION,
        "downloadUrl": DMG, "image": WEB + ("media/preview-ru.png" if ru else "media/preview.png"),
        "license": REPO + "/blob/master/LICENSE", "isAccessibleForFree": True,
        "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"}
    }
    fields = dict(lang=lang, base="../" if ru else "./", url=url, web=WEB, repo=REPO,
                  title=escape(title), desc=escape(desc), version=VERSION, dmg=DMG, brew=BREW,
                  themes=theme_list(ru), schema=json.dumps(schema, ensure_ascii=False))
    result = re.sub(r"{{(\w+)}}", lambda m: fields[m[1]], src)
    if "[[" in result or "{{" in result:
        raise ValueError(f"Unresolved template in {lang}")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail if generated files differ")
    args = parser.parse_args()
    outputs = {"index.html": render("en"), "ru/index.html": render("ru"), ".nojekyll": "",
               "sitemap.xml": '<?xml version="1.0" encoding="UTF-8"?>\n'
               '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
               f'  <url><loc>{WEB}</loc></url>\n  <url><loc>{WEB}ru/</loc></url>\n</urlset>\n'}
    for rel, content in outputs.items():
        target = OUT / rel
        if args.check:
            if not target.is_file() or target.read_text() != content:
                raise SystemExit(f"Regenerate {target} with python3 scripts/build-site.py")
        else:
            target.parent.mkdir(exist_ok=True, parents=True)
            target.write_text(content)
    if args.check:
        required = ["harbor.png", "icon.png", "preview.png", "preview-ru.png", "day.webp", "day.gif"] + [f"themes/{k}.webp" for k in PALETTES]
        skins = (OUT / "skins.css").read_text()
        generated = skins.split("/* Generated by scripts/site/render-skins.sh")[-1]
        if set(re.findall(r"\.skin\[data-skin=([a-z]+)\]", generated)) != set(PALETTES):
            raise SystemExit("Regenerate the interactive themes with sh scripts/site/render-skins.sh")
        required.extend(re.findall(r'url\("media/(skins/[^"]+)"\)', generated))
        for name in required:
            if not (OUT / "media" / name).stat().st_size:
                raise SystemExit(f"Missing media/{name}")


if __name__ == "__main__":
    main()
