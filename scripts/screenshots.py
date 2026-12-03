#!/usr/bin/env python3
"""Erstellt die Screenshots für das README aus dem lokalen Prototyp.

Voraussetzung:  pip install playwright && playwright install chromium
Aufruf:         python3 scripts/screenshots.py [--chrome /pfad/zu/chrome]
"""
import argparse
import re
from pathlib import Path
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
PROTO = (ROOT / "docs" / "prototype" / "index.html").as_uri()
OUT = ROOT / "docs" / "screenshots"

ap = argparse.ArgumentParser()
ap.add_argument("--chrome", help="Pfad zu einem lokalen Chrome/Chromium (optional)")
args = ap.parse_args()
OUT.mkdir(parents=True, exist_ok=True)


def shot(page, name, full=False):
    page.wait_for_timeout(250)
    page.screenshot(path=str(OUT / name), full_page=full)
    print("  ", name)


with sync_playwright() as p:
    browser = p.chromium.launch(executable_path=args.chrome) if args.chrome else p.chromium.launch()
    page = browser.new_page(viewport={"width": 1440, "height": 900}, device_scale_factor=1)
    page.goto(PROTO)
    btn = lambda name: page.get_by_role("button", name=name, exact=True)

    shot(page, "01-uebersicht.png")

    page.select_option("header select", "muster")
    btn("Snapshots").click()
    shot(page, "02-snapshots.png")

    page.get_by_role("button", name="Öffnen").last.click()
    shot(page, "03-archivstand.png")

    btn("← Zurück zu den Snapshots").click()
    boxes = page.locator("main input[type=checkbox]")
    boxes.first.check()
    boxes.last.check()
    page.get_by_role("button", name="Vergleichen (2/2)").click()
    shot(page, "04-vergleich.png")

    btn("Baselines").click()
    btn("Neue Vorlage").click()
    btn("Weiter").click()
    shot(page, "05-baseline-ressourcen.png", full=True)
    btn("Weiter").click()
    shot(page, "06-baseline-zuweisen.png", full=True)
    btn("Abbrechen").click()

    page.select_option("header select", "alle")
    page.get_by_role("button", name="Drifts (8)").click()
    page.locator("main button", has_text="Remote-Domain").first.click()
    shot(page, "07-drift-detail.png")

    btn("Ausnahme erfassen").click()
    page.locator("main input[type=text]").fill("Weiterleitung an Disponenten bis Projektende nötig")
    page.locator("main input[type=text]").dispatch_event("change")
    shot(page, "08-ausnahme-erfassen.png")
    btn("Zur Freigabe einreichen").click()
    shot(page, "13-vier-augen.png")
    btn("Antrag zurückziehen").click()
    btn("Ausgenommen").click()
    shot(page, "09-ausnahme-aktiv.png")

    btn("Übersicht").click()
    btn("Lauf simulieren").click()
    shot(page, "10-simulation.png")

    # Preview-Funktionen (Graph beta): Drift korrigieren, einmal anwenden, TCM-Vorlage
    page.get_by_role("button", name=re.compile(r"^Drifts \(\d+\)$")).click()
    btn("Aktiv").click()
    page.locator("main button", has_text="MFA für Admins").first.click()
    btn("Drift korrigieren").click()
    shot(page, "11-drift-korrigieren.png", full=True)
    btn("Abbrechen").click()

    btn("Baselines").click()
    btn("Neue Vorlage").click()
    btn("Weiter").click()
    btn("Weiter").click()
    page.get_by_role("radio", name=re.compile("Einmal anwenden")).click()
    page.get_by_label(re.compile("Zusätzlich als TCM-Vorlage")).check()
    shot(page, "12-einmal-anwenden.png", full=True)

    browser.close()
