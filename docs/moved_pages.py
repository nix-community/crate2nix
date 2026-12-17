"""Writes redirects for the pages that moved, see moved-pages.json and site.nix.

Usage: moved_pages.py SITE MOVED_JSON VERSION...

For each version that has the new page but not the old one, the old URL gets a
page that redirects to the new one. Sections that moved to other pages are
redirected by their anchor. check_site.py recognizes these pages by their
meta tag and checks their links.
"""

import html
import json
import sys
from pathlib import Path

BASE = "/crate2nix/"


def stub(targets, default):
    """A page that redirects to targets[anchor], or else to default + anchor."""
    # A default with an anchor of its own replaces the one of the old URL.
    keep = "" if "#" in default else " + location.hash"
    script = (
        f"var targets = {json.dumps(targets)};\n"
        "var anchor = decodeURIComponent(location.hash.slice(1));\n"
        f"location.replace(targets[anchor] || {json.dumps(default)}{keep});\n"
    )
    links = "\n".join(
        f'<a href="{html.escape(url)}">{html.escape(url)}</a>'
        for url in [default, *targets.values()]
    )
    return f"""<!doctype html>
<meta charset="utf-8">
<meta name="crate2nix-moved" content="{html.escape(default)}">
<title>crate2nix docs</title>
<link rel="canonical" href="https://nix-community.github.io{html.escape(default)}">
<script>
{script}</script>
<noscript><meta http-equiv="refresh" content="0; url={html.escape(default)}"></noscript>
{links}
"""


def main():
    site = Path(sys.argv[1])
    moved = json.loads(Path(sys.argv[2]).read_text())
    for version in sys.argv[3:]:
        root = site / version
        url = lambda path: f"{BASE}{version}/{path}"
        for old, new in moved["pages"].items():
            if (root / old / "index.html").exists():
                continue
            if not (root / new.partition("#")[0] / "index.html").exists():
                continue
            targets = {a: url(t) for a, t in moved["anchors"].get(old, {}).items()}
            (root / old).mkdir(parents=True, exist_ok=True)
            (root / old / "index.html").write_text(stub(targets, url(new)))


main()
