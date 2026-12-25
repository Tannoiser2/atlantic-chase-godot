#!/usr/bin/env python3
"""Mette nelle Caselle Porto le Task Force che l'importazione aveva lasciato
fuori dalla mappa.

    python3 tools/fix_port_boxes.py            # corregge i dati
    python3 tools/fix_port_boxes.py --check    # esce con 1 se resta qualcosa

IL DIFETTO. `import_scenarios.py` legge la posizione di ogni pedina dal
salvataggio VASSAL e la porta all'esagono piu' vicino del reticolo. Per le
pedine in mare va bene. Ma negli scenari operativi parecchie Task Force
partono dentro una CASELLA PORTO, e le caselle sono stampate nel margine
della mappa, fuori dal mare: l'esagono "piu' vicino" e' un punto del reticolo
che non esiste nel grafo. Quelle Task Force comparivano nell'angolo della
mappa, non si potevano muovere, e siccome non uscivano mai di scena lo
scenario non poteva finire ("the Germans no longer have a Task Force in
play"). Hipper, Scheer, Graf Spee, Prinz Eugen e le due navi da battaglia di
Brest erano tutte li'.

LA CORREZIONE. Ogni coordinata fuori grafo corrisponde a una casella, e la
casella si legge sul diagramma di schieramento del fascicolo, dove ogni
cilindro ha il fumetto col nome del porto. La tabella qui sotto cita la
pagina su cui ho visto ciascuna. La Task Force va nell'esagono del porto con
`station_port` = nome: e' "nella Casella Porto" di RB p.8, da cui si esce
senza spendere un'Azione.

Non tocca gli scenari su mappa inserto: li' le coordinate sono un altro
reticolo e sono gia' giuste.
"""
import glob
import json
import os
import sys

RADICE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (q, r) fuori grafo -> porto, e dove l'ho letto (AC_TwoPlayer_Book_EN.pdf,
# numero di pagina del PDF, diagramma di schieramento).
BOXES = {
    (3, 0): ("Portsmouth", "Op2 p.8: 'Portsmouth BC' (Hood)"),
    (2, 1): ("Clyde", "Op2 p.8: 'Clyde/Liverpool Forbes 2 BB CA'; "
                      "Op4 p.16: 'Clyde/Liverpool BB' (Malaya); "
                      "Op6 p.24: 'Clyde/Liverpool Convoy'"),
    (2, 2): ("Clyde", "Op3 p.12: cilindro 'BC' (Renown) sulla casella "
                      "Clyde/Liverpool"),
    (3, 2): ("Africa", "Op2 p.8: 'Africa Convoy'"),
    (4, 1): ("Archangel", "Op6 p.24: 'Archangel CA' (London)"),
    (3, 3): ("Gibilterra", "Op7 p.28: 'Gibraltar Somerville, BB, BC, CA, "
                           "2 CL'"),
    (6, 8): ("Brest", "Op4 p.16: 'Brest CA' (Hipper); Op6 p.24: 'Brest CA' "
                      "(Prinz Eugen); Op7 p.28: 'Brest 2 BC, CA'"),
    (7, 8): ("South America", "Op2 p.8: 'South America PB' (Graf Spee); "
                              "Op4 p.16: 'South America PB' (Scheer)"),
    (4, 7): ("Wilhelmshaven", "Op3 p.12: 'Wilhelmshaven 2 BC DD'"),
    (4, 8): ("Kiel", "Op3 p.12: 'Kiel 3 CL Convoy'"),
    (5, 7): ("Kiel", "Op3 p.12: 'Kiel CA Convoy'"),
}


def main():
    check = "--check" in sys.argv
    graph = json.load(open(os.path.join(RADICE, "core/data/map_graph.json")))
    hexes = {(h["q"], h["r"]) for h in graph["hexes"]}
    port_hex = {p["name"]: (p["q"], p["r"]) for p in graph["ports"]}
    left = 0
    moved = 0
    for path in sorted(glob.glob(os.path.join(RADICE, "core/data/scenarios/Op*.json"))):
        doc = json.load(open(path, encoding="utf-8"))
        changed = False
        for tf in doc.get("task_forces", []):
            t = tf.get("trajectory", {})
            if t.get("segments"):
                continue
            at = (t.get("station_q"), t.get("station_r"))
            if at in hexes:
                continue
            if at not in BOXES:
                print("  %s: %s in %s - casella NON identificata"
                      % (os.path.basename(path), tf.get("name"), at))
                left += 1
                continue
            port, where = BOXES[at]
            if check:
                left += 1
                continue
            t["station_q"], t["station_r"] = port_hex[port]
            t["station_port"] = port
            tf["setup_note"] = ("Parte nella Casella Porto di %s (%s). "
                                "L'importazione l'aveva lasciata in %s, fuori "
                                "dalla mappa." % (port, where, list(at)))
            print("  %s: %s -> Casella Porto di %s"
                  % (os.path.basename(path)[:-5], tf.get("name"), port))
            changed = True
            moved += 1
        if changed:
            json.dump(doc, open(path, "w", encoding="utf-8"), indent=1,
                      ensure_ascii=False)
    if check:
        print("CASELLE PORTO: %s" % ("OK" if left == 0 else
                                     "%d Task Force ancora fuori mappa" % left))
        return 1 if left else 0
    print("%d Task Force spostate, %d non identificate." % (moved, left))
    return 0


if __name__ == "__main__":
    sys.exit(main())
