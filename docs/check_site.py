"""Checks the published docs, see site.nix.

Usage: check_site.py SITE VERSIONS_JSON CURRENT_VERSION [FILE_OR_DIR...]

The files are searched for URLs of the docs, which must exist too.
"""

import json
import os
import re
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit

HOST = "nix-community.github.io"
BASE = "/crate2nix/"


class Page(HTMLParser):
    def __init__(self, text):
        super().__init__()
        self.links = []
        self.ids = set()
        self.options = []
        self.selected = []
        self.banner = False
        self.in_banner = False
        self.banner_links = []
        # A redirect of a page that moved, see moved_pages.py.
        self.moved = False
        self.feed(text)

    def handle_starttag(self, tag, attributes):
        attributes = dict(attributes)
        self.ids.add(attributes.get("id"))
        if tag == "meta" and attributes.get("name") == "crate2nix-moved":
            self.moved = True
        if "sl-banner" in (attributes.get("class") or "").split():
            self.banner = self.in_banner = True
        link = attributes.get("href") or attributes.get("src")
        if link:
            (self.banner_links if self.in_banner else self.links).append(link)
        if tag == "option" and re.fullmatch(r"\d+\.\d+", attributes.get("value") or ""):
            self.options.append(attributes["value"])
            if "selected" in attributes:
                self.selected.append(attributes["value"])

    def handle_endtag(self, tag):
        if tag == "div":
            self.in_banner = False


def main():
    site = Path(sys.argv[1])
    versions = json.loads(sys.argv[2])
    current = sys.argv[3]
    names = [v["version"] for v in versions]
    latest = next(v["version"] for v in versions if v["latest"])
    errors = []

    # Not Path.exists: macOS ignores the case, GitHub Pages doesn't.
    files = {
        (Path(directory) / name).relative_to(site).as_posix()
        for directory, _, found in os.walk(site)
        for name in found
    }
    pages = {f: Page((site / f).read_text()) for f in files if f.endswith(".html")}

    def resolve(path):
        """The file that GitHub Pages serves for a path below BASE."""
        path = unquote(path)
        if path in files:
            return path
        index = f"{path.rstrip('/')}/index.html".lstrip("/")
        return index if index in files else None

    def check_url(path, fragment):
        target = resolve(path)
        if target is None:
            return "doesn't exist"
        if path.split("/", 1)[0] not in names:
            # A redirect. The docs of the current version must have the page,
            # with the anchor.
            target = resolve(f"{current}/{path}")
            if target is None:
                return f"doesn't exist in {current}"
        if fragment and target in pages and fragment not in pages[target].ids | {"_top"}:
            return "has no such anchor"
        return None

    def check_link(file, link, version):
        url = urlsplit(urljoin(f"https://{HOST}{BASE}{file.removesuffix('index.html')}", link))
        if url.scheme not in ("http", "https") or url.netloc != HOST:
            return None
        full = re.match("https?://", link)
        if not f"{url.path}/".startswith(BASE):
            # Other projects have their docs on the same host.
            return None if full else "leaves the docs"
        path = url.path.removeprefix(BASE.rstrip("/")).removeprefix("/")
        # Full URLs may be without a version on purpose.
        if not full and not path.startswith(f"{version}/"):
            return "leaves the version"
        return check_url(path, unquote(url.fragment))

    for version in names:
        # Only the 404.html at the root is used.
        own = sorted(f for f in pages if f.startswith(f"{version}/") and f != f"{version}/404.html")
        if f"{version}/index.html" not in own:
            errors.append(f"{version} has no home page")
        for file in own:
            page = pages[file]
            for link in page.links:
                problem = check_link(file, link, version)
                if problem is None:
                    continue
                message = f"{file}: {link} {problem}"
                # The content of releases is fixed, with its broken links.
                if version == current or problem == "leaves the version":
                    errors.append(message)
                else:
                    print(f"warning: {message}")
            if page.moved:
                continue
            if page.options != names or page.selected != [version]:
                errors.append(f"{file}: wrong version select: {page.options}, selected {page.selected}")
            # Pages can have their own banner instead, but not the home page.
            if version != latest and not page.banner:
                errors.append(f"{file}: no banner")
            if file == f"{version}/index.html":
                expected = [] if version == latest else [f"{BASE}{latest}/"]
                if page.banner_links != expected:
                    errors.append(f"{file}: wrong links in the banner: {page.banner_links}")
            if version != current and any("/edit/master/" in link for link in page.links):
                errors.append(f"{file}: edit link in the docs of a release")
        if version == current and not any(
            "/edit/master/" in link for file in own for link in pages[file].links
        ):
            errors.append(f"{version}: no edit links")

    # Every page is available without a version: from the latest release or
    # else the newest version that has it.
    order = [latest] + [name for name in names if name != latest]
    unversioned = {
        f.split("/", 1)[1]
        for f in pages
        if f.split("/", 1)[0] in names and f.endswith("index.html")
    }
    for page in sorted(unversioned):
        version = next(v for v in order if f"{v}/{page}" in pages)
        target = f'location.replace("{BASE}{version}/{page.removesuffix("index.html")}" + location.hash)'
        if page not in pages or target not in (site / page).read_text():
            errors.append(f"{page} doesn't redirect to {version}")
    if "404.html" not in files:
        errors.append("no 404.html")

    # The URLs of the docs elsewhere in the repository.
    count = 0
    for root in map(Path, sys.argv[4:]):
        for file in [root] if root.is_file() else sorted(p for p in root.rglob("*") if p.is_file()):
            text = file.read_text(errors="ignore")
            for path in re.findall(rf"https://{re.escape(HOST)}{BASE}([\w./#%-]*)", text):
                count += 1
                path, _, fragment = path.rstrip(".").partition("#")
                problem = check_url(path, fragment)
                if problem:
                    errors.append(f"{file}: {path}#{fragment} {problem}")
    if count == 0:
        errors.append("found no URLs of the docs in the repository")

    for error in errors:
        print(f"error: {error}", file=sys.stderr)
    print(f"checked {len(pages)} pages and {count} URLs in the repository")
    sys.exit(bool(errors))


main()
