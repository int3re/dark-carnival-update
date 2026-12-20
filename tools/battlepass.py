"""Read the public Battlepass.ru Insanity build cards with a normal browser."""
import argparse
import re
import time
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASE = "https://battlepass.ru/dota2/temnyy-karnaval/balagan-bezumiya/geroi/"
SLUGS = {"bex": "bex-and-bogg", "shredder": "timbersaw", "windrunner": "windranger"}

CARDS = """panels => panels.map(panel => {
  const icons = css => [...panel.querySelectorAll(css)].map(i => i.getAttribute('src'))
  return {
    head: panel.querySelector('.p-head h3')?.textContent,
    description: panel.querySelector('.p-head p')?.textContent,
    count: [...panel.querySelectorAll('.kpi > div')].find(x => x.querySelector('dt')?.textContent.trim()==='Выборка')?.querySelector('dd')?.textContent,
    delta: panel.querySelector('.kpi .k-main dd')?.textContent,
    gear: icons('ul.items:not(.open) img'),
    opening: icons('ul.items.open img'),
    souvenirs: icons('.sv-start img, .sv-fin img')
  }
})"""


def read_cards(page, hero):
    slug = SLUGS.get(hero, hero.replace("_", "-"))
    url = BASE + slug
    response = page.goto(url, wait_until="domcontentloaded", timeout=22000)
    if not response or not response.ok:
        raise ValueError(f"{hero}: HTTP {response.status if response else 'no response'}")
    if page.url.rstrip("/") != url:
        raise ValueError(f"{hero}: unexpected redirect")

    # Insanity builds can disappear and return. The page's own tabs determine
    # how many panels must load. Never interpret a partial page as a delisting.
    tabs = page.locator(".bp .tabs .tab .t-top b")
    tabs.first.wait_for(state="attached", timeout=22000)
    names = [name.strip() for name in tabs.all_text_contents()]
    if not names or not all(names):
        raise ValueError(f"{hero}: empty build tabs")
    panels = page.locator(".bp article.panel:has(.p-head)")
    panels.nth(len(names)-1).wait_for(state="attached", timeout=22000)
    rows = panels.evaluate_all(CARDS)
    if [skill_name(row) for row in rows] != names:
        raise ValueError(f"{hero}: incomplete or mismatched build tabs")
    return rows


def skill_name(row):
    return row["head"].partition(" через ")[2].strip()


def collect(heroes):
    from playwright.sync_api import sync_playwright
    result = {}
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        context = browser.new_context(locale="ru-RU")
        # No textures, video or web fonts are required to read the cards.
        context.route("**/*", lambda route: route.abort() if route.request.resource_type
                      in {"image", "media", "font"} else route.continue_())
        for hero in heroes:
            for attempt in range(3):
                page = context.new_page()
                try:
                    result[hero] = read_cards(page, hero)
                    print(hero, len(result[hero]), flush=True)
                    break
                except Exception as exc:
                    print(hero, attempt+1, str(exc).splitlines()[0], flush=True)
                    if attempt == 2:
                        raise
                    time.sleep(3 * (attempt + 1))
                finally:
                    page.close()
            time.sleep(1)
        browser.close()
    return result


def catalog():
    source = (ROOT / "dark_carnival/shop/synergies.lua").read_text("utf8")
    routes = source.split("scope.B.meta_routes={", 1)[1].split("\n}", 1)[0]
    heroes = {}
    for hero, body in re.findall(r"\t(\w+)=\{(.*?)\n\t\},", routes, re.S):
        heroes[hero] = dict(re.findall(r'path\("([^"]+)","(\w+)"', body))
    if len(heroes) != 31 or sum(map(len, heroes.values())) != 117:
        raise ValueError("review embedded catalog")
    return heroes


ITEM_SOURCE = (ROOT / "dark_carnival/modern/build_data.lua").read_text("utf8")
TITLES = dict(re.findall(r'\["([^"]+)"\] = "item_(\w+)"', ITEM_SOURCE))
ITEMS = dict(re.findall(r'^\s*item_(\w+)\s*=\s*\{(c\s*=.*)$', ITEM_SOURCE, re.M))
BOOTS = {key for key, data in ITEMS.items() if re.search(r'\bboots\s*=\s*true', data)}


def item_key(key):
    # Battlepass omits the event prefix from icon URLs, even for relics
    # with a namesake in standard Dota (e.g. Apex and Timeless Relic).
    return "dc_" + key if "dc_" + key in ITEMS else key


def icons(paths, kind):
    result = []
    for path in paths:
        match = re.fullmatch(r"/img/dota-carnival/" + kind + r"/([a-z0-9_-]+)-\d+\.webp", path)
        if not match:
            raise ValueError(f"unrecognized {kind} icon")
        key = match[1].replace("-", "_")
        result.append(item_key(key) if kind == "items" else key)
    return result


def win_delta(value):
    value = value.strip().replace("−", "-").replace(",", ".")
    if value == "мало данных":
        return "_"
    if re.fullmatch(r"±0(?:\.0+)?\s*п\.п\.", value):
        return "0"
    match = re.fullmatch(r"([+-]?\d+(?:\.\d+)?)\s*п\.п\.", value)
    if not match:
        raise ValueError(f"invalid win rate difference {value!r}")
    return match[1].lstrip("+")


def previous_rows(raw, heroes):
    header, _, payload = raw.partition(b"\n")
    match = re.fullmatch(rb"DCMETA2\|[0-9]{14}\|([0-9]+)", header)
    if not match or zlib.adler32(payload) != int(match[1]) or not payload.endswith(b"\n"):
        raise ValueError("invalid previous Battlepass snapshot")
    expected = {(hero, str(i), prefix) for hero, skills in heroes.items()
                for i, prefix in enumerate(skills.values(), 1)}
    result = {}
    for line in payload.decode("ascii").splitlines():
        fields = line.split("|")
        key = tuple(fields[:3])
        if len(fields) != 9 or key not in expected:
            raise ValueError(f"unexpected previous row {key}")
        expected.remove(key)
        result[key] = line
    if expected:
        raise ValueError("incomplete previous Battlepass snapshot")
    return result


def encode(lines, stamp, version):
    payload = ("\n".join(lines)+"\n").encode("ascii")
    return f"DCMETA{version}|{stamp}|{zlib.adler32(payload)}\n".encode() + payload


def legacy_snapshot(full):
    header, payload = full.decode("ascii").split("\n", 1)
    lines = []
    for line in payload.splitlines():
        fields = line.split("|")
        fields[6] = " ".join(fields[6].split()[:3])
        lines.append("|".join(fields))
    return encode(lines, header.split("|")[1], 1)


def build(pages, stamp, *, previous=None):
    heroes = catalog()
    prior = previous_rows(previous, heroes) if previous is not None else {}
    lines = []
    retained = []
    for hero, skills in heroes.items():
        if not pages.get(hero):
            raise ValueError(f"{hero}: no live builds")
        seen = set()
        for row in pages[hero]:
            skill = skill_name(row)
            if skill not in skills or skill in seen:
                raise ValueError(f"{hero}: unknown or repeated build {skill}")
            seen.add(skill)
            description = row["description"]
            if "«Безумие»" not in description:
                raise ValueError(f"{hero}: unexpected difficulty")
            main = description.split("предметы — ", 1)[1].removesuffix(".").split(", ")
            core = [item_key(TITLES[name.upper()]) for name in main]
            count = int("".join(row["count"].split()))
            delta = win_delta(row["delta"])
            # The summary names only three items. Keep their order, followed by
            # every other end-of-run item, including situational relics.
            gear = icons(row["gear"], "items")
            boot = gear.pop(0) if gear and gear[0] in BOOTS else "_"
            if not (4 <= len(gear) <= 6 and len(set(gear)) == len(gear)
                    and len(core) == len(set(core)) == 3 and set(core) <= set(gear)):
                raise ValueError(f"{hero}/{skill}: incomplete end-of-run list {gear} vs {core}")
            core += [key for key in gear if key not in core]
            opening = icons(row["opening"], "items")
            relics = icons(row["souvenirs"], "souvenirs")
            lines.append("|".join((hero, str(list(skills).index(skill)+1), skills[skill], str(count), delta, boot,
                                   " ".join(core), " ".join(opening), " ".join(relics))))
        # Released clients require every catalog slot. Keep a delisted build
        # last, without displacing today's top pick. Prefix alone is not unique.
        for i, (skill, prefix) in enumerate(skills.items(), 1):
            if skill in seen:
                continue
            key = hero, str(i), prefix
            if key not in prior:
                raise ValueError(f"{hero}: missing build {skill} and no previous row")
            lines.append(prior[key])
            retained.append(f"{hero} / {skill}")
    print(f"Battlepass: {len(heroes)} heroes, {len(lines)-len(retained)} live, "
          f"{len(retained)} retained from previous snapshot", flush=True)
    for name in retained:
        print(f"Retained: {name}", flush=True)
    return encode(lines, stamp, 2)


if __name__ == "__main__":
    from datetime import datetime, timezone
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--legacy-output", type=Path)
    parser.add_argument("--previous", type=Path, help="Last published routes-full.txt")
    args = parser.parse_args()
    pages = collect(catalog())
    stamp = datetime.now(timezone.utc).strftime("%Y%m%d%H%M%S")
    full = build(pages, stamp, previous=args.previous.read_bytes() if args.previous else None)
    args.output.write_bytes(full)
    if args.legacy_output:
        args.legacy_output.write_bytes(legacy_snapshot(full))
