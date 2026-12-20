# Балаган Безумия · Проверка лавки в 4.1.11

[Снимок Battlepass.ru от 20 декабря 2026 года, 14:55 UTC](https://github.com/int3re/dark-carnival-update/blob/19fbb78265e0eb1a65cb5700c623018ba3bb39e4/routes-full.txt) содержит 117 веток для 31 героя. [Сборщик](https://github.com/int3re/dark-carnival-update/actions/runs/50640117339) получил 116 веток с сайта. Для Legion Commander сохранилась последняя известная сборка Press The Attack.

## Что выбрал планировщик

По одному примеру на героя из [теста лавки](../tests/battlepass_shop.lua). В адаптивном режиме на седьмом раунде герой без сувениров и примочек видит две цели своей основной сборки и дешёвую вещь вне плана. Золота хватает на одну из целей. В последнем столбце указана покупка, которую тест зафиксировал в смоделированном инвентаре.

| Герой | Основная ветка | Золото | Дорогая цель | Куплено |
| --- | --- | ---: | --- | --- |
| Arc Warden | Magnetic Field | 5 200 | Hydra’s Breath | **Daedalus** |
| Axe | Counter Helix | 3 800 | Aghanim’s Scepter | **Ristul’s Devotion** |
| Bex | Cosmic Horrors | 4 200 | Octarine Core | **Aghanim’s Scepter** |
| Crystal Maiden | Freezing Field | 4 200 | Octarine Core | **Aghanim’s Scepter** |
| Dark Seer | Ion Shell | 3 800 | Aghanim’s Scepter | **Ristul’s Devotion** |
| Dawnbreaker | Luminosity | 2 700 | Daedalus | **Echo Sabre** |
| Dazzle | Shallow Grave | 5 100 | Spell Prism | **Octarine Core** |
| Gyrocopter | Flak Cannon | 4 200 | Daedalus | **Aghanim’s Scepter** |
| Hoodwink | Acorn Shot | 5 200 | Hydra’s Breath | **Daedalus** |
| Invoker | Alacrity | 5 100 | Wind Waker | **Octarine Core** |
| Keeper of the Light | Chakra Magic | 5 100 | Wind Waker | **Octarine Core** |
| Kez | Falcon Rush | 5 200 | Trident | **Daedalus** |
| Kunkka | Ghostship | 4 200 | Octarine Core | **Aghanim’s Scepter** |
| Largo | Frogstomp | 3 800 | Aghanim’s Scepter | **Ristul’s Devotion** |
| Legion Commander | Gladiators, Unite! | 3 800 | Daedalus | **Ristul’s Devotion** |
| Lina | Fiery Soul | 5 200 | Hydra’s Breath | **Daedalus** |
| Marci | Unleash | 4 200 | Daedalus | **Aghanim’s Scepter** |
| Mars | Arena Of Blood | 3 800 | Aghanim’s Scepter | **Ristul’s Devotion** |
| Mirana | Solar Flare | 5 200 | Hydra’s Breath | **Daedalus** |
| Muerta | Gunslinger | 5 200 | Hydra’s Breath | **Daedalus** |
| Oracle | False Promise | 5 100 | Spell Prism | **Octarine Core** |
| Timbersaw | Chakram | 4 000 | Wind Waker | **Kaya and Sange** |
| Snapfire | Lil' Shredder | 5 200 | Ballista | **Daedalus** |
| Sniper | Headshot | 5 200 | Hydra’s Breath | **Daedalus** |
| Spirit Breaker | Charge of Darkness | 4 200 | Octarine Core | **Aghanim’s Scepter** |
| Techies | Proximity Mines | 5 100 | Wind Waker | **Octarine Core** |
| Troll Warlord | Fervor | 5 200 | Watcher’s Gaze | **Daedalus** |
| Ursa | Fury Swipes | 2 700 | Daedalus | **Echo Sabre** |
| Venomancer | Snakekiss | 5 100 | Wind Waker | **Octarine Core** |
| Void Spirit | Astral Step | 5 200 | Trident | **Daedalus** |
| Windranger | Focus Fire | 5 200 | Hydra’s Breath | **Daedalus** |

Цены взяты из игрового справочника в скрипте. В матче на стоимость влияют скидки, примочки и уже купленные детали. Таблица показывает решения при заданном бюджете. В другом ассортименте порядок покупок может измениться.

## Что ещё проверено

- **296 смешанных лавок.** В каждом из двух режимов проверены 31 стартовый план и 117 вариантов со стартовым сувениром и одной или двумя примочками из игрового справочника. Тест сверяет выбранную ветку, допустимость покупки, остаток золота и изменение инвентаря.
- **2 072 отдельные карточки.** При свободном инвентаре и 13 500 золота планировщик выбрал 1 942 доступных предмета. В 122 случаях он отложил Satanic до появления урона с руки, ещё в восьми отложил Moon Shard до заполнения слотов. Отдельно проверены Satanic после Daedalus и отказ при низкой доле урона с руки.
- **2 610 промежуточных карточек.** Проверены допустимые варианты рецептов, включая взаимоисключающие пары для Vambrace. В 12 случаях Techies и Oracle откладывают отдельную Yasha, затем покупают её при наличии Kaya and Sange для Trident.
- **856 стартовых покупок.** На втором раунде проверены предметы из начальной тройки Battlepass, которые нужны для дальнейшей сборки. Другие стартовые вещи не получают обязательного приоритета.
- **Обновление данных.** Тест сверяет встроенную базу с опубликованным снимком по каждому полю. При следующих обновлениях GitHub Actions проверяет новый состав лавки в обоих режимах. Старая локальная копия базы не может затереть более свежую встроенную.

Это симуляция на Lua с игровыми данными и заглушками API. Подтверждение сервером покупки в живом матче и изменения процента побед в эту проверку не входят.
