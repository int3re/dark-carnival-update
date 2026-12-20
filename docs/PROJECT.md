# Балаган Безумия · Разработка Curtain Call

[Главная](../README.md) · [Карта модулей](Dark%20Carnival.md#карта-модулей) · [Примеры Umbrella API](Dark%20Carnival.md#примеры-umbrella-api) · [Проверка и выпуск](Dark%20Carnival.md#проверка-и-выпуск)

**Балаган Безумия** — кооперативный режим Dota 2. **Curtain Call** — название скрипта для этого режима. Меню Umbrella, файлы, теги и путь автообновления сохраняют имя **Dark Carnival**. Это позволяет обновлять уже установленные копии.

## С чего начать

| Задача | Точка входа |
| --- | --- |
| Разобраться в порядке запуска | [main.lua](../dark_carnival/main.lua) и [каталог модулей](../dark_carnival/core/catalog.lua) |
| Проверить способности и выбор цели | [Герои](../dark_carnival/heroes/) и [разбор автобоя](Автобой.md) |
| Проследить за выбором сборки и покупками | [План](../dark_carnival/shop/forecast.lua), [приоритеты](../dark_carnival/shop/lineup.lua) и [взаимодействия предметов](../dark_carnival/shop/synergies.lua) |
| Проверить совместимость автообновления | [Клиент](../dark_carnival/modern/updater.lua), [разбор файла](../dark_carnival/core/release.lua) и [упаковка](../tools/release_package.py) |

## Локальная проверка

Запустите из корня репозитория с Python 3.9+ и Lua 5.4. Тесты имитируют API Umbrella и работают без подключения к игре.

```sh
python tools/dark_carnival_modules.py check
python tools/dark_carnival_modules.py build
lua tests/dark_carnival_smoke.lua
python tools/release_package.py
```

В конце теста ожидается `dark_carnival_smoke: OK`. В `dist/` появятся файл автообновления, установочный ZIP, контрольная сумма SHA-256 и текст релиза. В ZIP входят загрузчик и модули из `dark_carnival/`.

## Сборки Battlepass

[Задание GitHub Actions](https://github.com/int3re/dark-carnival-update/actions/workflows/battlepass.yml) запускается по расписанию каждые шесть часов или вручную через **Run workflow → main**. Источник — [сборки героев «Балагана Безумия»](https://battlepass.ru/dota2/temnyy-karnaval/balagan-bezumiya/geroi/legion-commander) на сложности «Безумие».

1. Сборщик открывает страницы 31 героя, сверяет названия вкладок и карточек и сохраняет порядок сборок на сайте. Для предметов использует идентификаторы режима из игрового справочника.
2. Если сайт перестал показывать отдельную сборку, её последняя проверенная запись попадает в конец списка героя. В сводке задания строка **Retained** указывает такую сборку. При возвращении вкладки её данные снова берутся с сайта.
3. Если пропала страница целиком, не совпали вкладки и карточки или не прошла проверка базы, публикация останавливается. Установленные клиенты продолжают использовать предыдущую базу.
4. Перед публикацией [клиентский тест](../tests/battlepass.lua) проверяет все 117 записей и совместимость двух форматов. В [ветке данных](https://github.com/int3re/dark-carnival-update/tree/meta-data) лежат полный файл `routes-full.txt` и сокращённый `routes.txt` для старых версий. При одинаковом содержимом дата файлов сохраняется.
5. [Симулятор лавки](../tests/battlepass_shop.lua) проверяет выбор доступной вещи при ограниченном золоте для каждого из 31 героя. На каждую сборку приходятся прогоны с сувениром и примочками в двух режимах. Для запуска с загруженной базой укажите путь к ней в переменной окружения `DC_META_TEST` и выполните `lua5.4 tests/dark_carnival_smoke.lua`. Обычный прогон без этой переменной проверяет и встроенную базу, включая промежуточные рецепты и отложенные покупки.

Для проверки без браузера запустите в корне проекта `python -m unittest discover -s tests -p test_battlepass.py`. Для полного сбора передайте [сборщику](../tools/battlepass.py) параметр `--previous` с путём к последнему опубликованному файлу `routes-full.txt`.

## Публикация

[Build and release](https://github.com/int3re/dark-carnival-update/actions/workflows/ci.yml) проверяет изменения в `main`, запросы на слияние и теги `dark-carnival-v*`. Для тега дополнительно сверяет собранный файл и готовит GitHub Release. [Порядок выпуска](Dark%20Carnival.md#сборка-и-релизы)

Перед выпуском сверьте `latest.txt`, версию загрузки в журнале, заголовок `## Что изменилось в <версия>` и ссылку на ZIP в начале README. В адресе загрузки номер встречается дважды, в имени тега и в имени архива. Перенесите предыдущую запись в [журнал изменений](Dark%20Carnival.md#журнал-изменений), если её там ещё нет.

[Upstream](https://github.com/int3re/dark-carnival-update/actions/workflows/upstream.yml) раз в шесть часов и после обновления `main` сравнивает историю с исходным проектом. Решение о переносе изменений принимает разработчик после проверки кода.

## История и благодарности

- Основой послужили Dark Carnival 2.1 и [dark-carnival-update 3.5.0](https://github.com/vovchikscripts/dark-carnival-update/tree/081f875b30ce0208d22ec4f3acd2188a9fd857a0). История включает изменения до [3.6.1](https://github.com/vovchikscripts/dark-carnival-update/commit/df8bbc44adedc6f141a7ee9ed3f3f9c8d61b8ec7). [Сравнение версий](audit/Сравнение.md) описывает принятые решения и границы проверки.
- [Wintreist/dark-carnaval](https://github.com/Wintreist/dark-carnaval/tree/47f7f0f00fd9fce2605e326c39b8441de7430fcb) послужил источником тактических идей и данных о наградах.
- **Carnival Pilot 1.3.7** подсказал решения для истории забегов, выбора целей призванными юнитами и временного хранения настроек.
- [Руководство по API Umbrella](https://uczone.gitbook.io/api-v2.0) описывает установку и игровые события.
- Для автономных тестов в [tests/vendor/JSON.lua](../tests/vendor/JSON.lua) используется [JSON.lua Джеффри Фридла](http://regex.info/blog/lua/json) по лицензии [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).

[Архив описаний выпусков 3.8.2–4.1.10](https://github.com/int3re/dark-carnival-update/blob/0c1f798be12be92c163a16eeef559cbad50a6546/README.md#что-изменилось-в-4110) сохраняет прежний текст и ссылки на отчёты.
