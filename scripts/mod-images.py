#!/usr/bin/env python3
"""Each catalogue mod's pictures, from its own page: catalog/mods/*.json's
"images" (links, at most four), which MacAndreas shows in the mod's
dropdown, loaded from the page's site (never copied into MacAndreas).

  python3 -I scripts/mod-images.py [ID...]   (default: every mod with a link)

- LibertyCity: the file's own screenshots (its gallery's "fulls"; the other
  files' on the page are thumbnails only), else its preview (og:image).
- MixMods (WordPress): its preview (og:image), then the pictures in its post
  (not the sidebar's other posts, nor its download buttons).
- any other site: its preview (og:image).
A mod whose page gives none keeps what it had. Prints each mod's count.
"""

import json
import os
import re
import sys
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODS = os.path.join(ROOT, 'catalog', 'mods')
UA = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15'
MAX = 4


def fetch(url):
    req = urllib.request.Request(url, headers={'User-Agent': UA})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode('utf-8', 'replace')


def og_image(html):
    m = re.search(r'<meta[^>]+property="og:image"[^>]+content="([^"]+)"', html) or \
        re.search(r'<meta[^>]+content="([^"]+)"[^>]+property="og:image"', html)
    return m.group(1) if m else None


def unique(urls):
    seen, out = set(), []
    for u in urls:
        if u and u.startswith('https://') and u not in seen:
            seen.add(u)
            out.append(u)
    return out


def libertycity(html):
    shots = re.findall(r'https://files\.libertycity\.net/download/[^"\'\s)]+/fulls/[^"\'\s)]+\.(?:jpe?g|png|webp)', html)
    return unique(shots) or unique([og_image(html)])


def mixmods(html):
    pics = [og_image(html)]
    body = html
    m = re.search(r'<div[^>]+class="[^"]*entry-content[^"]*"', html)
    if m:
        end = html.find('</article>', m.end())
        body = html[m.end():end if end > 0 else len(html)]
    for u in re.findall(r'https://www\.mixmods\.com\.br/wp-content/uploads/[^"\'\s)]+\.(?:jpe?g|png|webp)', body):
        if re.search(r'-\d+x\d+\.(?:jpe?g|png|webp)$', u):
            u = re.sub(r'-\d+x\d+(\.(?:jpe?g|png|webp))$', r'\1', u)
        if re.search(r'download|baixar|logo|banner|icon|avatar', u, re.I):
            continue
        pics.append(u)
    return unique(pics)


def images_of(link):
    html = fetch(link)
    if 'libertycity.net' in link:
        return libertycity(html)
    if 'mixmods.com.br' in link:
        return mixmods(html)
    return unique([og_image(html)])


def main():
    want = set(sys.argv[1:])
    for name in sorted(os.listdir(MODS)):
        if not name.endswith('.json') or (want and name[:-5] not in want):
            continue
        path = os.path.join(MODS, name)
        m = json.load(open(path, encoding='utf-8'))
        link = m.get('link', '')
        if not link.startswith('https://') or 'github.com' in link or 'patreon.com' in link:
            continue
        try:
            pics = images_of(link)[:MAX]
        except Exception as e:
            print(f'{m["id"]}: {e}')
            continue
        if pics and pics != m.get('images'):
            m['images'] = pics
            with open(path, 'w', encoding='utf-8') as f:
                json.dump(m, f, ensure_ascii=False, indent=2)
                f.write('\n')
        print(f'{m["id"]}: {len(pics)} pictures')
        time.sleep(1)


if __name__ == '__main__':
    main()
