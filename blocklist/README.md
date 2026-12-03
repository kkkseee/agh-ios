# Умный доп-список (без дублей с My🩷)

Свои блоклисты для `AdGuard Home` на роутере и для `NextDNS`, собранные скриптом
[`build_extra.py`](build_extra.py). Каждый день в 03:00 UTC GitHub Actions
[`update-blocklist.yml`](../.github/workflows/update-blocklist.yml) пересобирает их
по свежим источникам.

Логика: берём источники, вычитаем из них всё, что уже покрыто списком **My🩷**
([`wewwwr/AdblockMuse/my_custom_blocklist_agh.txt`](https://raw.githubusercontent.com/wewwwr/AdblockMuse/main/my_custom_blocklist_agh.txt),
734 тыс. правил: HaGeZi Ultimate, OISD Big, 1Hosts Lite, hBlock, StevenBlack,
blackmatrix7, anti-AD, Loyalsoldier, AWAvenue, noTrack, misha-tgshv), и исключения
из `EXCLUSIONS` в `update_list.py` того же репозитория. Домен считается покрытым,
если он сам или любой его родитель уже есть в My🩷 (`||domain^` = домен + поддомены).
Внутри самого списка из пары `parent` + `sub.parent` остаётся только родитель.
Из правил AdGuard берутся только «чистые» `||domain^`: правила с модификаторами после `^`
(`$domain=`, `$replace=`, `$badfilter`, `$~script`, `$important`, `^*…`) пропускаются целиком,
потому что они условные (например, `||youtube.com^$domain=kinotochka.club` — это блокировка
встроенного плеера на одном сайте, а не всего YouTube) и в виде голой блокировки домена
ломают сервисы.
После сборки скрипт проверяет результат и падает с кодом 3, если в готовых файлах
остался хоть один точный дубль с My🩷 или поддомен, перекрытый родителем из My🩷
(цифры проверки — в `stats.json` в блоке `verify`).

## Файлы

| Файл | Правил | Размер | Для чего |
| --- | ---: | ---: | --- |
| [`extra_missing_light.txt`](extra_missing_light.txt) | 1 923 | 66 КБ | **Рекомендуется.** Всё, чего не хватает в My🩷, кроме HaGeZi TIF: AdGuard DNS filter, AdGuard Russian, Phishing Army, NoCoin (криптомайнеры), HaGeZi Native Apple/LG webOS/Windows/Xiaomi. Лёгкий для RAM Flint 4. |
| [`extra_missing_agh.txt`](extra_missing_agh.txt) | 701 330 | 14,0 МБ | Полный вариант: то же плюс HaGeZi Threat Intelligence Feeds (ботнеты, C2, вредоносы). Тяжёлый — на Flint 4 заметно расходует память. |
| [`extra_nextdns_native.txt`](extra_nextdns_native.txt) | 1 384 | 41 КБ | Компактный список телеметрии Apple / LG webOS / Windows / Xiaomi для `denylist` NextDNS (у NextDNS нет My🩷, поэтому здесь дубли не вычитаются). |
| [`stats.json`](stats.json) | — | — | Дата сборки, сколько доменов в источниках, сколько уже было в My🩷, сколько реально новых, размеры файлов. Приложение показывает его в карточке «Умный доп-список». |

## Как подключить

**AdGuard Home (Flint 4):** «Фильтры → DNS-блоклисты → Добавить блоклист» и вставить
ссылку `https://raw.githubusercontent.com/kkkseee/agh-ios/main/blocklist/extra_missing_light.txt`
(или `.../extra_missing_agh.txt` для полного). В приложении AdGuard Home Manager
это делается одним тапом на экране «Блоклисты».

**NextDNS:** «Privacy → Denylist» или в приложении «Списки NextDNS → Импорт списка
из GitHub» — вставить ссылку на `extra_nextdns_native.txt`.

Списки только блокируют домены; ничего не разрешают и не переопределяют.
