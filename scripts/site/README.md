# Agent Notch site

GitHub Pages serves the contents of `site/` at [forichok.github.io/Agent-Notch](https://forichok.github.io/Agent-Notch/). Visitors need no account. The demo changes local UI state and the browser draws the theme cards on a canvas.

## Edit and check

Edit both translations in `scripts/site/page.html`. Each `[[English|Русский]]` pair produces one string per language. The generator takes the latest stable version from `CHANGELOG.md` and theme names from `SettingsText.swift`. CSS, JavaScript and media live directly in `site/`.

```sh
python3 scripts/build-site.py
python3 scripts/build-site.py --check
python3 -m http.server 8271 --bind 127.0.0.1 --directory site
```

With the local server running, use [agent-browser](https://github.com/vercel-labs/agent-browser) in a second terminal.

```sh
python3 scripts/site/smoke.py http://127.0.0.1:8271/
```

The check loads both languages at six viewport widths. It opens all 23 panels, saves a PNG for each locale, exercises both decisions and plays the harbor replay.

## Refresh the media

- Run `sh scripts/site-themes.sh` on macOS with Xcode and `cwebp` to render the English panels. Both pages use the same two fictional projects. The script compiles an isolated copy in `.build/gallery/`.
- Run `node scripts/site-harbor.mjs` with Node 22.2 or newer to redraw the wallpaper.
- The sample in `site/media/day.gif` came from the app’s My day export. Its 97 frames use the same artwork at three times the resolution of the original pixel grid. To rebuild the scrubber strip, run the following commands at the project root.

```sh
mkdir -p .build
ffmpeg -v error -i site/media/day.gif -vf 'scale=216:48:flags=neighbor,tile=1x97' -frames:v 1 -update 1 .build/day.png
cwebp -lossless -m 5 .build/day.png -o site/media/day.webp
```

The link previews and README covers use the site's card generator. Open the local English page and run this in the browser console. Move the two downloaded files into `site/media/`.

```js
for (const lang of ['en', 'ru']) {
  const canvas = await drawNotchCard({ name: 'Pixel', theme: 'pixel', lang, base: './', cover: true })
  const link = document.createElement('a')
  link.download = lang === 'ru' ? 'preview-ru.png' : 'preview.png'
  link.href = canvas.toDataURL()
  link.click()
}
```

## Publish

After a release, update the versioned download and checksum links in both READMEs and rebuild the pages. Run the checks and review the new links. With publication approved, push the reviewed site subtree to the Pages branch from the commit that contains it.

```sh
git subtree push --prefix=site origin gh-pages
python3 scripts/site/smoke.py https://forichok.github.io/Agent-Notch/
```
