#!/usr/bin/env python3
"""Makes the scrubbed fixtures from a real Arc sidebar and Markdown export.

Usage:
  python3 -I scrub-arc-fixtures.py <StorableSidebar.json> <export.md> <out-dir>

Writes <out-dir>/ScrubbedSidebar.json and <out-dir>/ScrubbedExport.md.

- Every URL becomes https://example.com/<n>, with one mapping shared by both
  files, so a page that appears in each gets the same number. A javascript: URL
  becomes javascript:void(0). Other schemes (arc://, chrome://) keep only the
  scheme, so the reader's scheme filter is still exercised.
- Page titles become "Page <n>", custom tab names "Name <n>".
- Space and folder names, emoji and theme colours are kept.
- Device ids, sync state, dates and everything the reader doesn't need are dropped.

The script holds no data of its own. It reads only the paths it is given.
"""
import json
import re
import sys

url_map = {}
page_map = {}
name_map = {}


def scrub_url(raw):
    if not isinstance(raw, str):
        return raw
    url = raw.strip()
    if url == "":
        return ""
    lower = url.lower()
    if lower.startswith("javascript:"):
        return "javascript:void(0)"
    if not (lower.startswith("http://") or lower.startswith("https://")):
        scheme = url.split(":", 1)[0] if ":" in url else "unknown"
        return f"{scheme}://scrubbed"
    if url not in url_map:
        url_map[url] = f"https://example.com/{len(url_map) + 1}"
    return url_map[url]


def numbered(mapping, prefix, raw):
    if raw is None:
        return None
    if raw not in mapping:
        mapping[raw] = f"{prefix} {len(mapping) + 1}"
    return mapping[raw]


def scrub_profile(marker):
    """Keeps {"default": true} and the directory name; drops machineID."""
    if not isinstance(marker, dict):
        return marker
    if "custom" in marker:
        directory = (((marker.get("custom") or {}).get("_0")) or {}).get("directoryBasename")
        return {"custom": {"_0": {"directoryBasename": directory}}}
    return marker


def scrub_container_type(ct):
    if isinstance(ct, dict) and "topApps" in ct:
        return {"topApps": {"_0": scrub_profile((ct["topApps"] or {}).get("_0"))}}
    return ct


def scrub_item(item):
    if not isinstance(item, dict):
        return item
    data = item.get("data") or {}
    out = {
        "id": item.get("id"),
        "parentID": item.get("parentID"),
        "childrenIds": item.get("childrenIds", []),
    }
    if "tab" in data:
        tab = data["tab"] or {}
        out["title"] = numbered(name_map, "Name", item.get("title"))
        out["data"] = {"tab": {
            "savedURL": scrub_url(tab.get("savedURL")),
            "savedTitle": numbered(page_map, "Page", tab.get("savedTitle")),
        }}
    elif "itemContainer" in data:
        out["title"] = None
        container = data["itemContainer"] or {}
        out["data"] = {"itemContainer": {"containerType": scrub_container_type(container.get("containerType"))}}
    else:
        # list, splitView and anything else: the title is a folder name, kept.
        out["title"] = item.get("title")
        out["data"] = {key: {} for key in data}
    return out


def scrub_space(space):
    if not isinstance(space, dict):
        return space
    info = space.get("customInfo") or {}
    theme = info.get("windowTheme")
    out_info = {}
    if "iconType" in info:
        out_info["iconType"] = info["iconType"]
    if isinstance(theme, dict):
        out_info["windowTheme"] = {k: theme[k] for k in ("background", "primaryColorPalette") if k in theme}
    out = {
        "id": space.get("id"),
        "title": space.get("title"),
        "profile": scrub_profile(space.get("profile")),
        "customInfo": out_info,
    }
    for key in ("containerIDs", "newContainerIDs"):
        if key in space:
            out[key] = space[key]
    return out


def scrub_sidebar(sidebar):
    containers = (sidebar.get("sidebar") or {}).get("containers") or []
    out = []
    for i in range(0, len(containers) - 1, 2):
        kind, container = containers[i], containers[i + 1]
        if not (isinstance(kind, dict) and "global" in kind and isinstance(container, dict)):
            continue
        top = container.get("topAppsContainerIDs") or []
        out += [kind, {
            "topAppsContainerIDs": [scrub_profile(x) if isinstance(x, dict) else x for x in top],
            "items": [scrub_item(x) for x in container.get("items") or []],
            "spaces": [scrub_space(x) for x in container.get("spaces") or []],
        }]
    return {"version": sidebar.get("version"), "sidebar": {"containers": out}}


LINK = re.compile(r"^(\s*[-*]\s+)(.*?)\s*$")
TITLED = re.compile(r"^\[(.*)\]\((.*)\)$")


def scrub_markdown(text):
    lines = []
    for line in text.splitlines():
        match = LINK.match(line)
        if not match:
            lines.append(line)
            continue
        prefix, body = match.groups()
        titled = TITLED.match(body)
        if titled:
            title, url = titled.groups()
            lines.append(f"{prefix}[{numbered(page_map, 'Page', title)}]({scrub_url(url)})")
        elif body.startswith("<") and body.endswith(">"):
            lines.append(f"{prefix}<{scrub_url(body[1:-1])}>")
        else:
            lines.append(f"{prefix}{scrub_url(body)}")
    return "\n".join(lines) + "\n"


def main():
    sidebar_path, markdown_path, out_dir = sys.argv[1:4]
    with open(sidebar_path, encoding="utf-8") as f:
        sidebar = json.load(f)
    with open(markdown_path, encoding="utf-8") as f:
        markdown = f.read()
    scrubbed_sidebar = scrub_sidebar(sidebar)
    json_urls = set(url_map)
    scrubbed_markdown = scrub_markdown(markdown)
    md_only = set(url_map) - json_urls
    with open(f"{out_dir}/ScrubbedSidebar.json", "w", encoding="utf-8") as f:
        json.dump(scrubbed_sidebar, f, ensure_ascii=False, indent=1)
        f.write("\n")
    with open(f"{out_dir}/ScrubbedExport.md", "w", encoding="utf-8") as f:
        f.write(scrubbed_markdown)
    print(f"{len(url_map)} URLs, {len(page_map)} titles, {len(name_map)} names; "
          f"{len(md_only)} URLs only in the Markdown")


if __name__ == "__main__":
    main()
