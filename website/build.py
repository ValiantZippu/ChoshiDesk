#!/usr/bin/env python3
"""
ChoshiDesk website builder.

Generates the complete static website into ./dist from:

  config/     site, navigation, theme, homepage, roadmap, docs config
  content/    hand-written pages, documentation, Q&A entries
  templates/  Jinja2 templates (layouts + partials)
  assets/     styles, scripts, fonts, images (copied verbatim)

Dependencies (build-time only): jinja2, markdown, pygments.
Pillow is optional and only used for the raster favicons.

Usage:
    python build.py            # build into dist/
    python build.py --serve    # build, then serve dist/ on http://localhost:8000
"""

from __future__ import annotations

import html
import json
import pathlib
import re
import shutil
import sys
import time
from datetime import date

import markdown
from jinja2 import Environment, FileSystemLoader, select_autoescape
from markdown.extensions.toc import TocExtension

ROOT = pathlib.Path(__file__).resolve().parent
CONFIG_DIR = ROOT / "config"
CONTENT_DIR = ROOT / "content"
TEMPLATE_DIR = ROOT / "templates"
ASSET_DIR = ROOT / "assets"
DIST_DIR = ROOT / "dist"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------


def load_json(path: pathlib.Path) -> dict:
    with open(path, encoding="utf-8") as f:
        return json.load(f)


SITE = load_json(CONFIG_DIR / "site.json")
NAVIGATION = load_json(CONFIG_DIR / "navigation.json")
THEMES = load_json(CONFIG_DIR / "themes.json")
DOCUMENTATION = load_json(CONFIG_DIR / "documentation.json")

HOMEPAGE_PATH = CONFIG_DIR / "homepage.json"
HOMEPAGE = load_json(HOMEPAGE_PATH) if HOMEPAGE_PATH.is_file() else {}


def build_roadmap_data() -> list:
    """Structured roadmap phases for templates/layouts/roadmap.html."""
    path = CONFIG_DIR / "roadmap.json"
    if not path.is_file():
        print("  ! config/roadmap.json missing - roadmap timeline will be empty")
        return []
    data = load_json(path)
    phases = []
    for phase in data.get("phases", []):
        phase.setdefault("entries", [])
        phase.setdefault("links", [])
        phase.setdefault("progress", None)
        phase.setdefault("status", "future")
        phase.setdefault("status_label", phase.get("status", ""))
        phase.setdefault("track", phase.get("status", "future"))
        if phase["progress"] is not None:
            phase["progress"] = max(0, min(100, int(phase["progress"])))
        phases.append(phase)
    return phases


BASE_PATH = SITE["basePath"]
if not BASE_PATH.endswith("/"):
    BASE_PATH += "/"

YEAR = date.today().year

# Cache-busting query for asset URLs: changes on every build so a rebuilt
# site never serves stale CSS/JS from a visitor's browser cache.
ASSET_QUERY = str(int(time.time()))


def url(path: str) -> str:
    """Turn a site-absolute path (/docs/x/) into a basePath-relative URL."""
    return BASE_PATH + path.lstrip("/")


# ---------------------------------------------------------------------------
# Markdown
# ---------------------------------------------------------------------------


def make_markdown() -> markdown.Markdown:
    extensions = [
        "fenced_code",
        "tables",
        "attr_list",
        "md_in_html",
        "sane_lists",
        TocExtension(permalink=False, toc_depth="2-4"),
        "codehilite",
    ]
    extension_configs = {
        "codehilite": {
            "guess_lang": False,
            "css_class": "codehilite",
            "linenums": False,
            "noclasses": False,
        },
    }
    return markdown.Markdown(extensions=extensions, extension_configs=extension_configs)


MD = make_markdown()


def parse_frontmatter(text: str) -> tuple[dict, str]:
    if not text.startswith("---"):
        return {}, text
    match = re.match(r"^---\s*\n(.*?)\n---\s*\n", text, re.DOTALL)
    if not match:
        return {}, text
    frontmatter = {}
    for line in match.group(1).splitlines():
        if ":" in line:
            key, value = line.split(":", 1)
            frontmatter[key.strip()] = value.strip().strip('"').strip("'")
    return frontmatter, text[match.end():]


def prettify_title(filename: str) -> str:
    """content/docs/link/usb-speed.md -> 'Usb Speed'."""
    stem = re.sub(r"^\d+_", "", pathlib.Path(filename).stem)
    stem = stem.replace("_", " ").replace("-", " ")
    words = [w for w in stem.split(" ") if w]
    if not words:
        return filename
    return " ".join(w[:1].upper() + w[1:] for w in words)


def extract_h1(text: str) -> str | None:
    for line in text.splitlines():
        if line.startswith("# "):
            return line[2:].strip()
    return None


def extract_plain_text(html_source: str, limit: int = 260) -> str:
    text = re.sub(r"<[^>]+>", " ", html_source)
    text = html.unescape(re.sub(r"\s+", " ", text)).strip()
    return text[:limit]


def render_markdown(text: str) -> tuple[str, list]:
    """Render markdown to HTML, prefixing internal links with the basePath.

    Returns (body_html, toc_headings).
    """
    MD.reset()
    text = re.sub(r"\{#.*?#\}", "", text, flags=re.DOTALL)
    body = MD.convert(text)

    def fix_link(match):
        href = match.group(1)
        if href.startswith(("/", "http://", "https://", "mailto:", "#")):
            if href.startswith("/"):
                href = url(href.lstrip("/"))
        return f'href="{href}"'

    body = re.sub(r'href="([^"]+)"', fix_link, body)

    def fix_src(match):
        src = match.group(1)
        if src.startswith("/"):
            src = url(src.lstrip("/"))
        return f'src="{src}"'

    body = re.sub(r'src="([^"]+)"', fix_src, body)

    toc_html = MD.toc if hasattr(MD, "toc") else ""
    toc_headings = []
    toc_html = toc_html.replace("<div class='toc-contents'>", "").replace("</div>", "")
    for level, title, ident in re.findall(
        r'<li class="([^"]*)"><a href="#([^"]+)">(.*?)</a>', toc_html
    ):
        depth = int(level.split("_")[-1]) if "_" in level else 3
        toc_headings.append({"level": depth, "title": html.unescape(title), "id": ident})

    def wrap_code(match):
        classes = match.group(1) or ""
        lang_match = re.search(r"language-([\w-]+)", classes)
        lang = lang_match.group(1) if lang_match else "text"
        code = match.group(2)
        header = (
            '<div class="code-block-header">'
            f'<span class="code-block-lang">{html.escape(lang)}</span>'
            '<button class="copy-button" type="button" aria-label="Copy code">'
            '<svg class="icon" aria-hidden="true"><use href="#icon-copy"/></svg> Copy'
            "</button></div>"
        )
        return f'<div class="code-block">{header}{code}</div>'

    body = re.sub(
        r'<div class="codehilite(?: ([^"]*))?">(.*?)</div>', wrap_code, body, flags=re.DOTALL
    )
    return body, toc_headings


def title_from_slug(slug: str) -> str:
    return slug.replace("-", " ").title()


def first_paragraph_plain(md_text: str) -> str:
    for line in md_text.splitlines():
        stripped = line.strip()
        if stripped and not stripped.startswith(("#", ">", "-", "!", "|")):
            return re.sub(r"[*_`\[\]]", "", stripped)[:260]
    return ""


# ---------------------------------------------------------------------------
# Pages
# ---------------------------------------------------------------------------

PAGES: list[dict] = []
SEARCH_INDEX: list[dict] = []


def render_page(
    url_path: str,
    *,
    title: str,
    description: str = "",
    layout: str = "page.html",
    content_html: str = "",
    toc: list | None = None,
    breadcrumbs: list | None = None,
    prev: dict | None = None,
    next_page: dict | None = None,
    source_path: str | None = None,
    hide_title: bool = False,
    search: bool = True,
    search_type: str = "page",
    search_section: str = "",
    **extra,
) -> dict:
    page = {
        "url": url_path,
        "title": title,
        "description": description,
        "layout": layout,
        "content_html": content_html,
        "toc": toc or [],
        "breadcrumbs": breadcrumbs,
        "prev": prev,
        "next": next_page,
        "source_path": source_path,
        "hide_title": hide_title,
        "page_title": title,
        "page_description": description,
        "page_url": url_path,
        **extra,
    }
    if "main_class" not in page:
        page["main_class"] = (extra or {}).get("main_class", "")
    PAGES.append(page)
    if search and title:
        SEARCH_INDEX.append(
            {
                "type": search_type,
                "title": title,
                "url": url(url_path),
                "section": search_section,
                "excerpt": description,
                "icon": "file",
            }
        )
    return page


def render_page_file(
    md_path: pathlib.Path,
    url_path: str,
    *,
    layout_hint: str | None = None,
    breadcrumbs: list | None = None,
    prev: dict | None = None,
    next_page: dict | None = None,
    search_type: str = "page",
    search_section: str = "",
    **extra,
) -> dict:
    text = md_path.read_text(encoding="utf-8")
    frontmatter, md_text = parse_frontmatter(text)
    body, toc = render_markdown(md_text)
    title = frontmatter.get("title") or extract_h1(md_text) or prettify_title(md_path.name)
    description = frontmatter.get("description", "")
    layout = layout_hint or frontmatter.get("layout", "page.html")
    if layout and not layout.endswith(".html"):
        layout += ".html"
    return render_page(
        url_path,
        title=title,
        description=description,
        layout=layout,
        content_html=body,
        toc=toc,
        breadcrumbs=breadcrumbs,
        prev=prev,
        next_page=next_page,
        source_path=frontmatter.get(
            "source_path",
            f"website/{md_path.relative_to(ROOT).as_posix()}",
        ),
        hide_title=frontmatter.get("hide_title") == "true",
        search=frontmatter.get("search", "true") != "false",
        search_type=search_type,
        search_section=search_section,
        raw_content=md_text,
        **extra,
    )


# ---------------------------------------------------------------------------
# Documentation pipeline
# ---------------------------------------------------------------------------


def build_documentation():
    sections = []
    for section in DOCUMENTATION["sections"]:
        directory = CONTENT_DIR / "docs" / section["id"]
        files = sorted(directory.glob("*.md")) if directory.is_dir() else []
        if not files:
            print(f"  ! documentation section '{section['id']}' has no pages")
            continue
        pages = []
        for md_file in files:
            slug = md_file.stem.lower().replace("_", "-")
            pages.append(
                {
                    "rel": str(md_file.relative_to(ROOT)).replace("\\", "/"),
                    "slug": slug,
                    "url": f"docs/{section['id']}/{slug}/",
                    "source": md_file,
                }
            )
        sections.append({"section": section, "pages": pages})

    flat = [{"section": s["section"], "page": p} for s in sections for p in s["pages"]]

    for item in flat:
        entry = item["page"]
        text = entry["source"].read_text(encoding="utf-8")
        frontmatter, md_text = parse_frontmatter(text)
        item["text"] = text
        item["frontmatter"] = frontmatter
        item["md_text"] = md_text
        item["title"] = (
            frontmatter.get("title")
            or extract_h1(md_text)
            or prettify_title(entry["source"].name)
        )
        entry["title"] = item["title"]
        item["description"] = frontmatter.get("description", first_paragraph_plain(md_text))

    for index, item in enumerate(flat):
        entry = item["page"]
        body, toc = render_markdown(item["md_text"])
        prev = flat[index - 1] if index > 0 else None
        next_page = flat[index + 1] if index < len(flat) - 1 else None
        render_page(
            entry["url"],
            title=item["title"],
            description=item["description"],
            layout="docs.html",
            content_html=body,
            toc=toc,
            breadcrumbs=[
                {"title": "Documentation", "url": "docs/"},
                {"title": item["section"]["title"], "url": f"docs/{item['section']['id']}/"},
                {"title": item["title"], "url": None},
            ],
            prev={"title": prev["title"], "url": prev["page"]["url"]} if prev else None,
            next_page={"title": next_page["title"], "url": next_page["page"]["url"]}
            if next_page
            else None,
            source_path=entry["rel"],
            search=True,
            search_type="doc",
            search_section=item["section"]["title"],
            docs_tree=sections,
            current_library="docs",
            current_section=item["section"]["id"],
            current_url=entry["url"],
        )
        for heading in toc[:3]:
            SEARCH_INDEX.append(
                {
                    "type": "doc",
                    "title": f"{heading['title']} - {item['title']}",
                    "url": url(entry["url"]) + f"#{heading['id']}",
                    "section": item["section"]["title"],
                    "excerpt": heading["title"],
                    "icon": "book",
                }
            )

    # In-page children (first-level h2 headings) for the sidebar tree.
    h2_re = re.compile(r"^##\s+(.+)$", re.MULTILINE)
    slug_re = re.compile(r"[^a-z0-9\-]+", re.IGNORECASE)
    for item in flat:
        children = []
        for raw in h2_re.findall(item["md_text"]):
            title = raw.strip().replace("`", "")
            if not title or title.startswith("#"):
                continue
            slug = slug_re.sub("-", title.lower()).strip("-")
            children.append({"title": title, "slug": slug})
        item["page"]["children"] = children[:14]

    # Section index pages: every breadcrumb points at docs/{section}/.
    descriptions = {item["page"]["url"]: item["description"] for item in flat}
    for entry in sections:
        section = entry["section"]
        pages = entry["pages"]
        if not pages:
            continue
        section_url = f"docs/{section['id']}/"
        cards = "\n".join(
            f"<a class='card card-hover link-card' href='{url(page['url'])}' "
            f"style='display:block; padding: var(--space-5); margin-bottom: var(--space-4); text-decoration:none'>"
            f"<div class='card-title' style='margin-bottom: var(--space-2)'>{html.escape(page['title'])}</div>"
            f"<p class='card-description'>{html.escape(descriptions.get(page['url'], ''))}</p></a>"
            for page in pages
        )
        render_page(
            section_url,
            title=section["title"],
            description=section.get("description", ""),
            layout="docs.html",
            content_html=cards,
            breadcrumbs=[
                {"title": "Documentation", "url": "docs/"},
                {"title": section["title"], "url": None},
            ],
            search=False,
            docs_tree=sections,
            current_library="docs",
            current_section=section["id"],
            current_url=section_url,
        )

    return sections


# ---------------------------------------------------------------------------
# Q&A
# ---------------------------------------------------------------------------


def build_faq():
    faq_dir = CONTENT_DIR / "faq"
    categories = {}
    if not faq_dir.is_dir():
        return categories
    for md_file in sorted(faq_dir.glob("*.md")):
        text = md_file.read_text(encoding="utf-8")
        frontmatter, md_text = parse_frontmatter(text)
        category = frontmatter.get("category", "General")
        question = frontmatter.get("title") or md_file.stem
        body, _ = render_markdown(md_text)
        entry_id = md_file.stem.lower().replace("_", "-")
        categories.setdefault(category, []).append(
            {"question": question, "body": body, "id": entry_id}
        )
        SEARCH_INDEX.append(
            {
                "type": "faq",
                "title": question,
                "url": url("faq/") + f"#faq-{entry_id}",
                "section": category,
                "excerpt": first_paragraph_plain(md_text),
                "icon": "help",
            }
        )
    return categories


# ---------------------------------------------------------------------------
# Brand images
# ---------------------------------------------------------------------------

INK = (10, 10, 11)
PAPER = (242, 242, 242)


def write_brand_images(target: pathlib.Path):
    """Copy the brush-calligraphy mark and its pre-rendered favicons."""
    images = target / "assets" / "images"
    images.mkdir(parents=True, exist_ok=True)

    source = ASSET_DIR / "images" / "choshi-mark.svg"
    app_icon = ASSET_DIR / "images" / "choshi-app-icon.svg"
    if not source.is_file():
        print("  ! assets/images/choshi-mark.svg missing - favicon not written")
        return

    mark = source.read_text(encoding="utf-8")
    icon = app_icon.read_text(encoding="utf-8") if app_icon.is_file() else mark
    (images / "choshi-mark.svg").write_text(mark, encoding="utf-8")
    (images / "choshi-app-icon.svg").write_text(icon, encoding="utf-8")
    (images / "favicon.svg").write_text(icon, encoding="utf-8")

    (images / "og-cover.svg").write_text(
        '<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630" viewBox="0 0 1200 630">'
        '<defs><radialGradient id="ogGlow" cx="50%" cy="16%" r="72%">'
        '<stop offset="0" stop-color="#1A1A1A"/><stop offset="1" stop-color="#000000"/>'
        "</radialGradient></defs>"
        '<rect width="1200" height="630" fill="url(#ogGlow)"/>'
        f'<g transform="translate(487 38) scale(0.22)" color="#F2F2F2">{_mark_body(mark)}</g>'
        '<text x="600" y="330" text-anchor="middle" font-family="Segoe UI, Arial, sans-serif" '
        'font-size="58" font-weight="700" fill="#F2F2F2" letter-spacing="14">CHOSHIDESK</text>'
        '<text x="600" y="400" text-anchor="middle" font-family="Yu Gothic, Meiryo, sans-serif" '
        'font-size="34" fill="#9E9E9E" letter-spacing="16">\u6f84\u8996\u30c7\u30b9\u30af</text>'
        '<path d="M430 436 C540 430 660 430 770 436" fill="none" stroke="#3A3A3A" '
        'stroke-width="2" stroke-linecap="round"/>'
        '<text x="600" y="492" text-anchor="middle" font-family="Segoe UI, Arial, sans-serif" '
        'font-size="27" fill="#A0A0A0" letter-spacing="3">Your tablet, wired to your desk</text>'
        "</svg>",
        encoding="utf-8",
    )

    write_brand_pngs(images)
    print("  brand images synthesized (favicon, og-cover)")


def _mark_body(mark: str) -> str:
    """Strip the XML declaration and outer <svg> for inline nesting."""
    body = mark.split("?>", 1)[1] if mark.lstrip().startswith("<?xml") else mark
    body = re.sub(r"^\s*<svg[^>]*>", "", body.strip())
    body = re.sub(r"</svg>\s*$", "", body.strip())
    body = re.sub(r'\srole="img"', "", body)
    body = re.sub(r'\saria-label="[^"]*"', "", body)
    return body


def write_brand_pngs(images: pathlib.Path):
    """Copy the committed raster favicons generated from the brush mark."""
    for name in ("apple-touch-icon.png", "favicon-32x32.png"):
        source = ASSET_DIR / "images" / name
        if source.is_file():
            shutil.copyfile(source, images / name)
        else:
            print(f"  ! assets/images/{name} missing - raster favicon skipped")


def copy_assets():
    target = DIST_DIR / "assets"
    shutil.rmtree(target, ignore_errors=True)
    shutil.copytree(ASSET_DIR, target)
    write_brand_images(DIST_DIR)

    # ES-module imports have no ?v= query of their own, so a rebuilt
    # main.js can pair with a STALE cached utils.js. Rewrite intra-script
    # imports to carry the asset version.
    scripts = target / "scripts"
    if scripts.is_dir():
        for js in scripts.glob("*.js"):
            text = js.read_text(encoding="utf-8")
            patched = re.sub(
                r'(from\s+"\./[\w.-]+\.js)(")',
                rf"\1?v={ASSET_QUERY}\2",
                text,
            )
            if patched != text:
                js.write_text(patched, encoding="utf-8")


def make_env() -> Environment:
    env = Environment(
        loader=FileSystemLoader([str(TEMPLATE_DIR), str(TEMPLATE_DIR / "layouts")]),
        autoescape=select_autoescape(["html", "xml"]),
    )
    env.globals.update(
        basePath=BASE_PATH,
        site=SITE,
        navigation=NAVIGATION,
        themes=THEMES,
        year=YEAR,
        assetQuery=ASSET_QUERY,
        build_date=date.today().strftime("%d %b %Y"),
        project_tree=[
            {"title": item["title"], "url": item["url"], "icon": item.get("icon", "file")}
            for group in NAVIGATION["groups"]
            if group.get("id") == "project"
            for item in group["items"]
        ],
        footer_columns=[
            {
                "title": group["title"],
                "items": [
                    {"title": item["title"], "url": item["url"], "external": False}
                    for item in group["items"]
                ],
            }
            for group in NAVIGATION["groups"]
        ]
        + [
            {
                "title": "Community",
                "items": [
                    {"title": item["title"], "url": item["url"], "external": True}
                    for item in NAVIGATION["external"]
                ],
            }
        ],
    )
    return env


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------


def build():
    print(f"ChoshiDesk website builder - base path: {BASE_PATH}")
    if DIST_DIR.exists():
        shutil.rmtree(DIST_DIR)
    DIST_DIR.mkdir(parents=True)

    copy_assets()
    print("  assets copied")

    sections = build_documentation()
    print(
        f"  documentation: {sum(len(s['pages']) for s in sections)} pages "
        f"across {len(sections)} sections"
    )

    faq_categories = build_faq()
    print(f"  Q&A: {sum(len(v) for v in faq_categories.values())} entries")

    roadmap_data = build_roadmap_data()

    layouts_hint = {
        "index.md": "landing.html",
        "roadmap.md": "roadmap.html",
    }
    PROJECT_DOCS_SLUGS = {"about", "credits", "license", "privacy"}
    page_dir = CONTENT_DIR / "pages"
    for md_file in sorted(page_dir.glob("*.md")):
        slug = md_file.stem
        page_url = "index.html" if slug == "index" else f"{slug}/"
        extra = {}
        if md_file.name == "index.md":
            extra["homepage"] = HOMEPAGE
            extra["roadmap"] = roadmap_data
        if md_file.name == "roadmap.md":
            extra["roadmap"] = roadmap_data
        if slug in PROJECT_DOCS_SLUGS:
            extra["current_library"] = "project"
            extra["current_url"] = page_url
            extra["breadcrumbs"] = [
                {"title": "Documents", "url": "docs/"},
                {"title": "Project", "url": None},
                {"title": title_from_slug(slug), "url": None},
            ]
        render_page_file(
            md_file,
            page_url,
            layout_hint=(
                "docs.html"
                if slug in PROJECT_DOCS_SLUGS
                else layouts_hint.get(md_file.name, "page.html")
            ),
            search_type="page",
            **extra,
        )

    render_page(
        "faq/",
        title="Questions & answers",
        description="Wiring, cables, tablets, pens and privacy - the things people ask before the first link.",
        layout="faq.html",
        content_html="",
        search=False,
        faq_categories=faq_categories,
        current_library="faq",
        current_url="faq/",
    )

    env = make_env()
    env.globals.update(
        docs_tree=sections,
        faq_categories=faq_categories,
    )

    def canonical_path(page):
        return "" if page["url"] == "index.html" else page["url"]

    for page in PAGES:
        template = env.get_template(page["layout"])
        rendered = template.render(**page, canonical_path=canonical_path(page))
        out_path = DIST_DIR / page["url"]
        if out_path.suffix == "":
            out_path = out_path / "index.html"
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(rendered, encoding="utf-8")

    docs_index_template = env.get_template("layouts/docs-index.html")
    hub_tags = []
    seen_tags = set()
    for entry in sections:
        for page in entry["pages"][:1]:
            if page["slug"] not in seen_tags:
                seen_tags.add(page["slug"])
                hub_tags.append({"slug": page["slug"], "label": page["title"]})
    docs_index = docs_index_template.render(
        page_title="Documentation",
        page_description="How the link, the display, the pen and the build actually work.",
        page_url="docs/",
        canonical_path="docs/",
        site=SITE,
        basePath=BASE_PATH,
        sections=sections,
        hub_tags=hub_tags,
        docs_tree=sections,
        current_library="docs",
        current_url="docs/",
    )
    (DIST_DIR / "docs").mkdir(parents=True, exist_ok=True)
    (DIST_DIR / "docs" / "index.html").write_text(docs_index, encoding="utf-8")

    search_path = DIST_DIR / "assets" / "search"
    search_path.mkdir(parents=True, exist_ok=True)
    (search_path / "index.json").write_text(
        json.dumps(SEARCH_INDEX, ensure_ascii=False, indent=0), encoding="utf-8"
    )
    print(f"  search index: {len(SEARCH_INDEX)} entries")

    write_static_outputs(env)

    print(f"  pages: {len(PAGES)}")
    print(f"Done -> {DIST_DIR}")


def write_static_outputs(env: Environment):
    # sitemap.xml
    urls = []
    for page in PAGES:
        if page["url"] == "index.html":
            loc = SITE["url"].rstrip("/") + "/"
        else:
            loc = SITE["url"] + "/" + page["url"].replace("index.html", "")
        urls.append(f"  <url><loc>{loc}</loc></url>")
    (DIST_DIR / "sitemap.xml").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
        + "\n".join(sorted(urls))
        + "\n</urlset>\n",
        encoding="utf-8",
    )

    (DIST_DIR / "robots.txt").write_text(
        f"User-agent: *\nAllow: /\nSitemap: {SITE['url'].rstrip('/')}/sitemap.xml\n",
        encoding="utf-8",
    )

    for name, out in (("404.html", "404.html"), ("500.html", "500.html"), ("offline.html", "offline.html")):
        page = env.get_template(name).render(site=SITE, basePath=BASE_PATH, year=YEAR)
        (DIST_DIR / out).write_text(page, encoding="utf-8")


def serve():
    import http.server
    import os

    handler = http.server.SimpleHTTPRequestHandler
    os_path = str(DIST_DIR)
    old = os.getcwd()
    os.chdir(os_path)
    try:
        print(f"Serving {os_path} -> http://localhost:8000/{BASE_PATH.lstrip('/')}")
        http.server.HTTPServer(("127.0.0.1", 8000), handler).serve_forever()
    finally:
        os.chdir(old)


if __name__ == "__main__":
    build()
    if "--serve" in sys.argv:
        serve()
