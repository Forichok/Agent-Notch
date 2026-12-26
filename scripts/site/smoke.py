"""Exercise the published paths or a local copy with agent-browser."""
import argparse
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile


def browser(*args):
    return subprocess.check_output(
        ["agent-browser", "--session", f"notch-test-{os.getpid()}", *map(str, args)],
        text=True, env={**os.environ, "AGENT_BROWSER_ARGS": "--mute-audio"}).strip()


def evaluate(script):
    return json.loads(browser("eval", script))


def check(locale, home, downloads):
    browser("open", home + locale + "?theme=aurora#themes")
    browser("wait", "#sample")
    assert evaluate("document.documentElement.lang") == ("ru" if locale else "en")
    assert evaluate("document.querySelector('#themes-list [aria-pressed=true]').dataset.theme") == "aurora"
    assert evaluate("document.querySelector('#sample').decode().then(()=>true)")
    for width in [320, 390, 768, 912, 1024, 1440]:
        browser("set", "viewport", width, 900)
        metrics = evaluate("""(async () => {
          await document.fonts.ready;
          const panel = document.querySelector('#panel').getBoundingClientRect();
          const frame = document.querySelector('.screen').getBoundingClientRect();
          const overflow = [...document.querySelectorAll('button:not(#notch),a,summary')].filter(e => e.scrollWidth > e.clientWidth+1 && e.clientWidth > 0);
          return [innerWidth, document.documentElement.scrollWidth, panel.bottom < frame.bottom, overflow.map(e=>e.textContent)];
        })()""")
        assert metrics == [width, width, True, []], (locale, metrics)
    assert evaluate("""(async () => {
        const panel = document.querySelector('#sample');
        for (const btn of document.querySelectorAll('[data-theme]')) {
            btn.click();
            await panel.decode();
            if (panel.naturalWidth !== 824 || panel.naturalHeight < 968 ||
                new URL(location).searchParams.get('theme') !== btn.dataset.theme ||
                new URL(document.querySelector('#language').href).searchParams.get('theme') !== btn.dataset.theme ||
                btn.textContent.trim() !== document.querySelector('#current').textContent) throw Error(btn.dataset.theme);
        }
        return document.querySelectorAll('[data-theme]').length;
    })()""") == 23
    browser("click", "#next")
    assert evaluate("document.querySelector('[data-theme=pixel]').ariaPressed") == "true"
    card = downloads / ("ru.png" if locale else "en.png")
    browser("download", "#save", card)
    assert struct.unpack(">II", card.read_bytes()[16:24]) == (1200, 630)
    browser("click", "#notch")
    assert evaluate("document.querySelector('#panel').hidden")
    browser("click", "#notch")
    browser("click", "#deny")
    assert evaluate("document.querySelector('.screen').dataset.step") == "deny"
    browser("click", "#again")
    browser("click", "#allow")
    browser("wait", ".screen[data-step=done]")
    browser("click", "#reset")
    assert evaluate("document.querySelector('.screen').dataset.step") == "ask"
    browser("click", "#play")
    browser("wait", "--fn", "document.querySelector('#time').valueAsNumber > 0")
    browser("click", "#play")
    assert evaluate("document.querySelector('#play').ariaPressed") == "false"
    ids = evaluate("Array.from(document.querySelectorAll('[id]'),e=>e.id)")
    assert len(set(ids)) == len(ids)
    assert evaluate("[...document.querySelectorAll('a[href^=\"#\"]')].every(e=>document.getElementById(e.hash.slice(1)))")
    assert not browser("errors")
    print(f'{locale or "en/"} 6 viewports, 23 themes, saved PNG, demo and replay passed', flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("url", help="Site root, including the project path")
    url = parser.parse_args().url.rstrip("/") + "/"
    with tempfile.TemporaryDirectory() as folder:
        try:
            for language in ["", "ru/"]:
                check(language, url, Path(folder))
        finally:
            browser("close")
