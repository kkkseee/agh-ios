#!/usr/bin/env python3
"""Собирает «умный доп-список» для AdGuard Home и компактный доп-список для NextDNS:
только то, чего нет в списке My🩷 (wewwwr/AdblockMuse)."""
from __future__ import annotations

import ast
import io
import json
import re
import socket
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

MY_URL = "https://raw.githubusercontent.com/wewwwr/AdblockMuse/main/my_custom_blocklist_agh.txt"
MUSE_SCRIPT_URL = "https://raw.githubusercontent.com/wewwwr/AdblockMuse/main/update_list.py"

SOURCES = [
    # id, title, url, format
    ("hagezi-native-apple", "HaGeZi Native: Apple",
     "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/native.apple.txt", "adguard"),
    ("hagezi-native-lgwebos", "HaGeZi Native: LG webOS",
     "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/native.lgwebos.txt", "adguard"),
    ("hagezi-native-winoffice", "HaGeZi Native: Windows/Office",
     "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/native.winoffice.txt", "adguard"),
    ("hagezi-native-xiaomi", "HaGeZi Native: Xiaomi",
     "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/native.xiaomi.txt", "adguard"),
    ("adguard-dns", "AdGuard DNS filter",
     "https://adguardteam.github.io/AdGuardSDNSFilter/Filters/filter.txt", "adguard"),
    ("adguard-russian", "AdGuard Russian (RU AdList)",
     "https://raw.githubusercontent.com/AdguardTeam/FiltersRegistry/master/filters/filter_1_Russian/filter.txt", "adguard"),
    ("phishing-army", "Phishing Army",
     "https://phishing.army/download/phishing_army_blocklist_extended.txt", "domains"),
    ("nocoin", "NoCoin (криптомайнеры)",
     "https://raw.githubusercontent.com/hoshsadiq/adblock-nocoin-list/master/hosts.txt", "domains"),
    ("hagezi-tif", "HaGeZi Threat Intelligence Feeds",
     "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/tif.txt", "adguard"),
]

NATIVE_IDS = {"hagezi-native-apple", "hagezi-native-lgwebos",
              "hagezi-native-winoffice", "hagezi-native-xiaomi"}

UA = "AdGuardHomeManager-ExtraListBuilder/1.0 (+https://github.com/kkkseee/agh-ios)"
ROOT = Path(__file__).resolve().parent
AGH_OUT = ROOT / "extra_missing_agh.txt"
AGH_LIGHT_OUT = ROOT / "extra_missing_light.txt"
NEXTDNS_OUT = ROOT / "extra_nextdns_native.txt"
STATS_OUT = ROOT / "stats.json"

# Только «чистое» правило блокировки домена целиком: `||domain^` (допускается
# якорь конца адреса `||domain^|`). Правила с модификаторами после `^`
# (`$domain=…`, `$replace=…`, `$badfilter`, `$~script`, `$important`, `^*…`)
# НЕ подходят: у них другой смысл (например `||youtube.com^$domain=kinotochka.club`
# блокирует youtube только как встраиваемый плеер на чужом сайте), и превращать их
# в голую блокировку всего домена нельзя — иначе уезжает весь YouTube, mail.ru,
# drive.google.com, cloudfront.net.
ADGUARD_RULE = re.compile(r"^\|\|([a-z0-9._-]+)\^\|?$")
# Строка похожа на правило домена, но с модификатором — считаем такие, чтобы они были видны в stats.
ADGUARD_RULE_WITH_MODIFIERS = re.compile(r"^\|\|[a-z0-9._-]+\^.+")
HOSTS_LINE = re.compile(r"^(?:0\.0\.0\.0|127\.0\.0\.1|::1?|::)\s+([a-z0-9._-]+)$", re.I)
BARE_DOMAIN = re.compile(r"^[a-z0-9]([a-z0-9._-]*[a-z0-9])?$", re.I)


# Временный сбой зеркала (например, jsDelivr отвечает 503 Backend.max_conn reached)
# не должен ронять весь workflow: до 4 попыток с паузами 3, 8 и 15 секунд.
# Постоянные ошибки (401/403/404 и прочие) не повторяем — сразу наверх.
ATTEMPTS = 4
RETRY_DELAYS = (3, 8, 15)
RETRY_HTTP_CODES = frozenset({429, 500, 502, 503, 504})


def fetch(url: str) -> bytes:
    for attempt in range(1, ATTEMPTS + 1):
        req = urllib.request.Request(url, headers={"User-Agent": UA})
        try:
            with urllib.request.urlopen(req, timeout=120) as resp:
                return resp.read()
        except urllib.error.HTTPError as exc:
            if exc.code not in RETRY_HTTP_CODES or attempt == ATTEMPTS:
                raise
            error = f"HTTP {exc.code}: {exc.reason}"
            exc.close()
        except (urllib.error.URLError, TimeoutError, socket.timeout, ConnectionResetError) as exc:
            if attempt == ATTEMPTS:
                raise
            error = str(exc)
        delay = RETRY_DELAYS[attempt - 1]
        print(f"повтор {attempt}/{ATTEMPTS - 1} через {delay} с: {url} — {error}",
              file=sys.stderr, flush=True)
        time.sleep(delay)


def clean_domain(raw: str) -> str | None:
    d = raw.strip().lower().strip(".")
    if not d or "." not in d:
        return None
    if len(d) > 255 or " " in d or "/" in d:
        return None
    if not all(c.isalnum() or c in ".-_" for c in d):
        return None
    if any(not label for label in d.split(".")):
        return None
    return d


def strict_parents(domain: str):
    """Родители домена по меткам без него самого: a.b.example.com → b.example.com, example.com."""
    labels = domain.split(".")
    for i in range(1, len(labels) - 1):
        yield ".".join(labels[i:])


def suffix_chain(domain: str):
    """Домен и все его родители: a.b.example.com → a.b.example.com, b.example.com, example.com."""
    yield domain
    yield from strict_parents(domain)


def prune_redundant(domains: set[str]) -> tuple[set[str], int]:
    """Убирает поддомены, чей родитель уже есть в том же наборе.

    В AdGuard Home правило `||parent^` блокирует parent и все его поддомены,
    поэтому `||sub.parent^` рядом с `||parent^` — лишняя строка.
    """
    kept: set[str] = set()
    for d in domains:
        if any(p in domains for p in strict_parents(d)):
            continue
        kept.add(d)
    return kept, len(domains) - len(kept)


def parse_adguard(text: str) -> tuple[set[str], int]:
    """Домены из правил вида `||domain^` и число пропущенных правил с модификаторами.

    Правила с модификаторами после `^` (`$domain=`, `$replace=`, `$badfilter`,
    `$~script`, `$important`, `^*…` и т.п.) строго пропускаются: у них условный
    смысл, и как голая блокировка домена они ломают сайты.
    """
    out: set[str] = set()
    skipped = 0
    for line in text.splitlines():
        line = line.strip()
        if not line or line[0] in "!#":
            continue
        m = ADGUARD_RULE.match(line)
        if m:
            d = clean_domain(m.group(1))
            if d:
                out.add(d)
        elif ADGUARD_RULE_WITH_MODIFIERS.match(line):
            skipped += 1
    return out, skipped


def parse_domains(text: str) -> set[str]:
    out: set[str] = set()
    for line in text.splitlines():
        line = line.strip()
        if not line or line[0] in "#!;":
            continue
        m = HOSTS_LINE.match(line)
        candidate = m.group(1) if m else line
        if not BARE_DOMAIN.match(candidate):
            continue
        d = clean_domain(candidate)
        if d:
            out.add(d)
    return out


def parse_exclusions(text: str) -> set[str]:
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return set()
    for node in tree.body:
        if isinstance(node, ast.Assign) and any(
                isinstance(t, ast.Name) and t.id == "EXCLUSIONS" for t in node.targets):
            try:
                value = ast.literal_eval(node.value)
            except (ValueError, SyntaxError):
                return set()
            if isinstance(value, (set, frozenset, list, tuple)):
                return {str(v).strip().lower().strip(".") for v in value if str(v).strip()}
    return set()


def main() -> int:
    print("Загружаю My🩷…", file=sys.stderr)
    my_text = fetch(MY_URL).decode("utf-8", "replace")
    my_set, _ = parse_adguard(my_text)

    try:
        muse_script = fetch(MUSE_SCRIPT_URL).decode("utf-8", "replace")
        exclusions = parse_exclusions(muse_script)
    except Exception as exc:  # noqa: BLE001 — список соберётся и с пустыми исключениями
        print(f"EXCLUSIONS не получены ({exc}), беру встроенные", file=sys.stderr)
        exclusions = {"keysforgamers.com", "updates.maxmind.com", "browserleaks.com",
                      "browserleaks.org", "browserleaks.net", "addr.tools",
                      "dnscheck.tools", "graph.whatsapp.com", "antibot.wildberries.ru",
                      "strm.yandex.ru"}

    def covered(domain: str) -> bool:
        """Домен или любой его родитель уже есть в My🩷 (||domain^ = домен + поддомены)."""
        return any(s in my_set for s in suffix_chain(domain))

    def excluded(domain: str) -> bool:
        """Домен или любой его родитель в EXCLUSIONS — тоже не берём."""
        return any(s in exclusions for s in suffix_chain(domain))

    per_source = {}
    agh_rules: set[str] = set()
    light_rules: set[str] = set()
    all_natives: set[str] = set()
    for sid, title, url, fmt in SOURCES:
        print(f"Загружаю {title}…", file=sys.stderr)
        raw = fetch(url).decode("utf-8", "replace")
        skipped = 0
        if fmt == "adguard":
            found, skipped = parse_adguard(raw)
        else:
            found = parse_domains(raw)
        fresh = {d for d in found if not covered(d) and not excluded(d)}
        per_source[sid] = {"title": title, "url": url, "in_source": len(found),
                           "already_in_my": len(found) - len(fresh), "new": len(fresh)}
        if skipped:
            per_source[sid]["modifier_rules_skipped"] = skipped
        agh_rules.update(fresh)
        if sid != "hagezi-tif":
            light_rules.update(fresh)
        if sid in NATIVE_IDS:
            all_natives.update({d for d in found if not excluded(d)})

    # Внутри самих списков тоже бывают `parent` и `sub.parent` — оставляем только родителя.
    agh_rules, agh_pruned = prune_redundant(agh_rules)
    light_rules, light_pruned = prune_redundant(light_rules)
    all_natives, native_pruned = prune_redundant(all_natives)

    generated = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    header = [
        "! Title: agh-ios — умный доп-список (без дублей с My🩷)",
        f"! Generated: {generated}",
        "! Источники: HaGeZi Native Apple/LG webOS/Windows/Xiaomi, HaGeZi TIF,",
        "!   AdGuard DNS filter, AdGuard Russian, Phishing Army, NoCoin (криптомайнеры).",
        "! Берутся только правила `||domain^`; правила с $модификаторами ($domain=,",
        "!   $replace=, $badfilter, $~script, $important и др.) пропускаются целиком.",
        "! Из каждого источника вычтены домены (и поддомены), уже покрытые",
        "!   My🩷 (wewwwr/AdblockMuse/my_custom_blocklist_agh.txt), и EXCLUSIONS.",
        "! Сборка: https://github.com/kkkseee/agh-ios/blob/main/blocklist/build_extra.py",
        f"! Rules: {len(agh_rules)}",
        "",
    ]
    AGH_OUT.write_text("\n".join(header) + "\n".join(f"||{d}^" for d in sorted(agh_rules)) + "\n",
                       encoding="utf-8")

    light_header = [
        "! Title: agh-ios — умный доп-список, лёгкий (без TIF, без дублей с My🩷)",
        f"! Generated: {generated}",
        "! Источники: HaGeZi Native Apple/LG webOS/Windows/Xiaomi, AdGuard DNS filter,",
        "!   AdGuard Russian, Phishing Army, NoCoin. Без HaGeZi TIF — он добавляет сотни тысяч",
        "!   правил и заметно ест RAM на Flint 4.",
        "! Берутся только правила `||domain^`; правила с $модификаторами ($domain=,",
        "!   $replace=, $badfilter, $~script, $important и др.) пропускаются целиком.",
        "! Из каждого источника вычтены домены (и поддомены), уже покрытые My🩷,",
        "!   и EXCLUSIONS.",
        "! Сборка: https://github.com/kkkseee/agh-ios/blob/main/blocklist/build_extra.py",
        f"! Rules: {len(light_rules)}",
        "",
    ]
    AGH_LIGHT_OUT.write_text("\n".join(light_header) + "\n".join(f"||{d}^" for d in sorted(light_rules)) + "\n",
                             encoding="utf-8")

    nd_header = [
        "! Title: agh-ios — телеметрия Apple/LG/Windows/Xiaomi",
        f"! Generated: {generated}",
        "! Компактный список для denylist NextDNS: домены телеметрии из HaGeZi Native",
        "!   (Apple, LG webOS, Windows/Office, Xiaomi), без EXCLUSIONS.",
        "! My🩷 — это список AdGuard Home, в NextDNS его нет, поэтому дубли здесь не мешают:",
        "!   так телеметрия закрывается и на профиле NextDNS (телефон вне дома).",
        f"! Rules: {len(all_natives)}",
        "",
    ]
    NEXTDNS_OUT.write_text("\n".join(nd_header) + "\n".join(sorted(all_natives)) + "\n", encoding="utf-8")

    # Самоаудит: в готовых списках не должно остаться ни точных дублей с My🩷,
    # ни поддоменов, которые уже перекрыты родителем из My🩷.
    def audit(domains: set[str]) -> dict:
        exact = sum(1 for d in domains if d in my_set)
        covered_cnt = sum(1 for d in domains
                          if d not in my_set and any(p in my_set for p in strict_parents(d)))
        return {"rules": len(domains), "exact_dup": exact, "covered_by_parent": covered_cnt}

    checks = {"extra_missing_light.txt": audit(light_rules),
              "extra_missing_agh.txt": audit(agh_rules)}

    stats = {
        "generated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "generated_note": generated,
        "my_list_url": MY_URL,
        "my_rules": len(my_set),
        "exclusions": sorted(exclusions),
        "sources": per_source,
        "totals": {
            "in_sources": sum(s["in_source"] for s in per_source.values()),
            "already_in_my": sum(s["already_in_my"] for s in per_source.values()),
            "new_rules": len(agh_rules),
            "new_rules_light": len(light_rules),
            "nextdns_rules": len(all_natives),
            "pruned_subdomains": {"full": agh_pruned, "light": light_pruned,
                                  "nextdns": native_pruned},
        },
        "verify": checks,
        "files": {
            "extra_missing_agh.txt": {"url": "https://raw.githubusercontent.com/kkkseee/agh-ios/main/blocklist/extra_missing_agh.txt",
                                       "rules": len(agh_rules), "bytes": AGH_OUT.stat().st_size},
            "extra_missing_light.txt": {"url": "https://raw.githubusercontent.com/kkkseee/agh-ios/main/blocklist/extra_missing_light.txt",
                                        "rules": len(light_rules), "bytes": AGH_LIGHT_OUT.stat().st_size},
            "extra_nextdns_native.txt": {"url": "https://raw.githubusercontent.com/kkkseee/agh-ios/main/blocklist/extra_nextdns_native.txt",
                                          "rules": len(all_natives), "bytes": NEXTDNS_OUT.stat().st_size},
        },
    }
    STATS_OUT.write_text(json.dumps(stats, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(stats["totals"], ensure_ascii=False), file=sys.stderr)
    print("verify: " + json.dumps(checks, ensure_ascii=False), file=sys.stderr)

    if any(c["exact_dup"] or c["covered_by_parent"] for c in checks.values()):
        print("ОШИБКА: в списках остались дубли с My🩷 (см. verify выше)", file=sys.stderr)
        return 3
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
