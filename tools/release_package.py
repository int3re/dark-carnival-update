"""Package the tested modules. Optionally require an identical delivery tag."""
import argparse
import hashlib
import re
import subprocess
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from dark_carnival_modules import BASE, ROOT, bundle, collect

DIST = ROOT / "dist"
DELIVERY = "dark_carnival/dark_carnival.lua"


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def verify_tag(tag, version, data):
    if tag != "dark-carnival-v" + version:
        raise ValueError(f"{tag} does not match latest.txt ({version})")
    commit = git("rev-parse", "--verify", "refs/tags/" + tag + "^{commit}").decode().strip()
    if git("show", f"{commit}:{DELIVERY}") != data:
        raise ValueError("Tagged updater differs from the tested bundle")
    git("diff", "--exit-code", "--quiet", commit, "HEAD", "--", "latest.txt",
        "dark_carnival.lua", "dark_carnival", ":(exclude)" + DELIVERY)
    git("diff", "--exit-code", "--quiet", commit + "^1", commit, "--",
        ".", ":(exclude)" + DELIVERY)
    print("Verified", tag, commit)


def package(tag=None):
    version, modules = collect()
    data = bundle(version, modules)
    if data != (DIST / "dark_carnival.lua").read_bytes():
        raise ValueError("Rebuild dist/dark_carnival.lua before packaging")
    if tag:
        verify_tag(tag, version, data)
    names = ["dark_carnival.lua"] + [f"dark_carnival/{name}.lua" for name in modules]
    archive = DIST / f"Dark-Carnival-{version}.zip"
    with ZipFile(archive, "w") as out:
        for name in sorted(names):
            entry = ZipInfo("scripts/" + name)
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            out.writestr(entry, (BASE / name).read_bytes(), compress_type=ZIP_DEFLATED)
    with ZipFile(archive) as check:
        if check.testzip() or len(check.namelist()) != len(names):
            raise ValueError("Corrupt install ZIP")
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    archive.with_suffix(".zip.sha256").write_bytes(f"{digest}  {archive.name}\n".encode())
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    heading = f"## Что изменилось в {version}\n"
    if heading not in readme:
        raise ValueError(f"Missing release notes for {version} in README.md")
    changes = re.split(r"^## ", readme.split(heading, 1)[1], maxsplit=1, flags=re.M)[0].strip()
    if not changes:
        raise ValueError("Empty release notes")
    guides = "https://github.com/int3re/dark-carnival-update/blob/main/docs"
    notes = (
        f"{changes}\n\n### Установка · Installation\n\n"
        f"[**Русский — установка и первый запуск**]({guides}/INSTALL.ru.md) · "
        f"[**English setup guide**]({guides}/INSTALL.en.md)\n\n"
        f"**RU** · Распакуйте `{archive.name}` и откройте `scripts`. "
        "Скопируйте **папку `dark_carnival` целиком и файл `dark_carnival.lua`** "
        "в `Umbrella\\scripts`. В главном меню Dota 2 нажмите **Reload ScriptSystem**.\n\n"
        f"**EN** · Extract `{archive.name}` and open `scripts`. "
        "Copy **the entire `dark_carnival` folder and the `dark_carnival.lua` file** "
        "into `Umbrella\\scripts`. At the Dota 2 main menu, click **Reload ScriptSystem**.\n\n"
        "**Miscellaneous → Other → Dark Carnival**\n\n"
        "- **RU** · Вкладка **Dark Carnival → Быстрый старт → Автоматическое прохождение**. "
        "Запустите поиск матча, выберите героя и нажмите **Готов**.\n"
        "- **EN** · **Dark Carnival** tab → **Quick start → Automatic run**. "
        "Start matchmaking, pick your hero and click **Ready**.\n\n"
        f"SHA-256 · `{archive.name}` · `{digest}`\n"
    )
    (DIST / "release.md").write_bytes(notes.encode())
    print(archive.name, len(names), digest)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", help="Verify an existing tag before release")
    package(parser.parse_args().tag)
