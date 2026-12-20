"""Offline regression checks for the Battlepass -> installed Lua client feed."""
import unittest
from unittest.mock import patch

from tools import battlepass as bp


STAMP = "20261220120000"


def card(skill):
    return {
        "head": "Marci через " + skill,
        "description": "Сложность «Безумие», предметы — Daedalus, Apex, Timeless Relic.",
        "count": "1\u00a0234",
        "delta": "±0п.п.",
        "gear": [f"/img/dota-carnival/items/{key}-88.webp" for key in
                 ("power-treads", "satanic", "apex", "greater-crit", "timeless-relic")],
        "opening": [f"/img/dota-carnival/items/{key}-88.webp" for key in
                    ("gloves", "belt-of-strength", "power-treads")],
        "souvenirs": [f"/img/dota-carnival/souvenirs/{key}-128.webp" for key in
                      ("royal-escort-sash", "tempest-wraps")],
    }


class BattlepassTest(unittest.TestCase):
    def setUp(self):
        # Both routes use the same prefix in released clients.
        self.skills = ["Bodyguard", "Bodyguard и Unleash"]
        self.pages = {"marci": [card(name) for name in self.skills]}
        heroes = {"marci": dict.fromkeys(self.skills, "marci_bodyguard")}
        mock = patch.object(bp, "catalog", return_value=heroes)
        mock.start()
        self.addCleanup(mock.stop)

    def test_signed_delta(self):
        for text, value in [("±0п.п.", "0"), ("±0,0 п.п.", "0"), ("+3,9п.п.", "3.9"),
                            ("−1,8 п.п.", "-1.8"), ("мало данных", "_")]:
            self.assertEqual(bp.win_delta(text), value)
        for text in ("±3 п.п.", "+-3п.п.", "0%", ""):
            with self.assertRaises(ValueError):
                bp.win_delta(text)

    def test_event_items_and_legacy_order(self):
        full = bp.build(self.pages, STAMP)
        fields = full.decode().splitlines()[1].split("|")
        self.assertEqual(fields[3:7], ["1234", "0", "power_treads",
                                       "greater_crit dc_apex dc_timeless_relic satanic"])
        legacy = bp.legacy_snapshot(full).decode().splitlines()
        self.assertEqual(legacy[0].split("|")[:2], ["DCMETA1", STAMP])
        self.assertEqual(legacy[1].split("|")[6], "greater_crit dc_apex dc_timeless_relic")
        self.assertEqual(bp.item_key("trident"), "dc_trident")
        self.assertEqual(bp.item_key("dc_trident"), "dc_trident")
        self.assertEqual(bp.item_key("ultimate_scepter"), "ultimate_scepter")

    def test_no_boot_keeps_first_item(self):
        self.pages["marci"][0]["gear"].pop(0)
        row = bp.build(self.pages, STAMP).decode().splitlines()[1].split("|")
        self.assertEqual(row[5], "_")
        self.assertIn("satanic", row[6])

    def test_missing_tab_keeps_only_its_previous_row_at_end_then_returns(self):
        previous = bp.build(self.pages, STAMP)
        first = self.pages["marci"].pop(0)
        self.pages["marci"][0]["count"] = "900"
        mixed = bp.build(self.pages, STAMP, previous=previous)
        rows = mixed.splitlines()
        self.assertIn(b"marci|2|marci_bodyguard|900|", rows[1])
        self.assertEqual(rows[2], previous.splitlines()[1])
        first["count"] = "9999"
        self.pages["marci"].insert(0, first)
        restored = bp.build(self.pages, STAMP, previous=mixed)
        self.assertIn(b"marci|1|marci_bodyguard|9999|", restored.splitlines()[1])

    def test_incomplete_or_corrupt_previous_cannot_fill_missing_build(self):
        previous = bp.build(self.pages, STAMP)
        self.pages["marci"].pop()
        line = previous.decode().splitlines()[1]
        for bad in (None, previous[:-2], previous.replace(b"1234", b"4321"),
                    bp.encode([line], STAMP, 2), bp.encode([line, line], STAMP, 2)):
            with self.assertRaises(ValueError):
                bp.build(self.pages, STAMP, previous=bad)

    def test_missing_hero_duplicate_unknown_and_incomplete_cards_fail_closed(self):
        previous = bp.build(self.pages, STAMP)
        first, second = self.pages["marci"]
        for rows in ([], [first, first], [card("Unknown")], [dict(second, gear=[])]):
            with self.assertRaises(ValueError):
                bp.build({"marci": rows}, STAMP, previous=previous)
