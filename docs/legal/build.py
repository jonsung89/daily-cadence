#!/usr/bin/env python3
"""Makes terms.html and privacy.html from the text the app shows.

Run after changing apps/ios/DailyCadence/DailyCadence/Resources/legal.json:
    python3 docs/legal/build.py
"""
import datetime
import json
from html import escape
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCE = HERE.parents[1] / "apps/ios/DailyCadence/DailyCadence/Resources/legal.json"

PAGE = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title} | DailyCadence</title>
<style>
:root {{ color-scheme: light dark; --bg: #F5F3F0; --ink: #2C2620; --soft: #6B6259; }}
@media (prefers-color-scheme: dark) {{ :root {{ --bg: #1A1714; --ink: #F5F3F0; --soft: #A39D94; }} }}
body {{ margin: 0; background: var(--bg); color: var(--ink); font: 1rem/1.6 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }}
main {{ max-width: 42rem; margin: 0 auto; padding: 3rem 1.5rem 4rem; }}
h1, h2 {{ font-family: Georgia, serif; line-height: 1.25; }}
h1 {{ margin: 0 0 .5rem; font-size: 2rem; }}
h2 {{ margin: 2rem 0 .5rem; font-size: 1.25rem; }}
p, ul {{ margin: 0 0 .75rem; }}
ul {{ padding-left: 1.25rem; }}
li {{ margin-bottom: .4rem; }}
.date {{ color: var(--soft); font-size: .875rem; }}
</style>
</head>
<body>
<main>
<h1>{title}</h1>
<p class="date">DailyCadence. Last updated {date}</p>
{body}
</main>
</body>
</html>
"""


def paragraph(text):
    return f"<p>{escape(text, quote=False)}</p>"


def section(item):
    lines = [f"<h2>{escape(item['heading'], quote=False)}</h2>"]
    lines += [paragraph(text) for text in item.get("paragraphs", [])]
    if item.get("points"):
        lines += ["<ul>", *(f"<li>{escape(text, quote=False)}</li>" for text in item["points"]), "</ul>"]
    if item.get("closing"):
        lines.append(paragraph(item["closing"]))
    return "\n".join(lines)


source = json.loads(SOURCE.read_text(encoding="utf-8"))
day = datetime.date.fromisoformat(source["updated"])
for document in source["documents"]:
    body = "\n".join([paragraph(document["intro"]), *map(section, document["sections"])])
    page = PAGE.format(title=escape(document["title"]), date=f"{day:%B} {day.day}, {day.year}", body=body)
    (HERE / f"{document['id']}.html").write_text(page, encoding="utf-8")
