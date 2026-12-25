#!/usr/bin/env python3
"""Schieramento dei nove scenari operativi, riletto sul fascicolo stampato.

I file di `core/data/scenarios/Op*.json` nascono dai salvataggi del modulo
VASSAL. Confrontati pagina per pagina con il fascicolo "Two-Player Scenario
Book" (GMT 2020, `docs/regolamento/AC_TwoPlayer_Book_EN.pdf`) hanno mostrato
differenze di tre tipi:

  - navi sbagliate o doppie (Op1, Op2, Op9) e uno scenario intero che era la
    copia di un altro (Op8);
  - le rotte dei Convogli, piazzate a occhio nel modulo, che non passano per
    gli esagoni disegnati nel fascicolo;
  - tutto quello che il modulo non salva insieme alle Task Force: Comandanti
    di parte, forze Furtive, Basi Aeree, meteo e Conto Iniziativa di partenza.

Questo strumento applica le correzioni, ognuna con la pagina STAMPATA da cui e'
letta. E' idempotente: rieseguirlo non cambia niente.

    python3 tools/fix_operational_setups.py          # applica
    python3 tools/fix_operational_setups.py --check  # esce con 1 se servirebbe

Come sono state lette le posizioni. Le illustrazioni di schieramento sono la
mappa del gioco rimpicciolita, sempre nello stesso punto della pagina: una
similitudine (scala 1,644 a 220 dpi) le riporta sulle coordinate della mappa,
e sopra si disegna il reticolo di `map_graph.json`. Un cilindro disegnato
SULLA mappa e' una Stazione in quell'esagono; uno disegnato in una Casella
Porto, a margine, sta nella Casella.

Due cose il fascicolo NON stampa, e qui restano dichiarate:

  - la piega fra le due pagine nasconde due esagoni di ogni rotta che
    attraversa l'Atlantico, fra (8,1) e (11,-1). I candidati sono tre coppie;
    si usa (9,0),(10,-1), che e' il tratto comune a tutte le rotte atlantiche
    del modulo VASSAL. `GUTTER` li segna, e la nota dello scenario lo dice;
  - le pedine "any" (una nave qualunque di quel tipo, a scelta del giocatore)
    sono tenute come le aveva scelte il modulo.
"""
import glob
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DIR = os.path.join(HERE, "..", "core", "data", "scenarios")

KM, RN = 0, 1
MINES, SUBMARINE, UBOAT = 0, 1, 2
GOOD, BAD = 0, 1

# I due esagoni nascosti dalla piega del fascicolo.
GUTTER = [(9, 0), (10, -1)]

ATLANTIC_TAIL = [(11, -1), (12, -2), (13, -3), (14, -4), (15, -4)]
ROUTE_NEW_YORK_CLYDE = [(4, 5), (5, 4), (6, 3), (7, 2), (8, 1)] + GUTTER + ATLANTIC_TAIL
ROUTE_HALIFAX_CLYDE = ROUTE_NEW_YORK_CLYDE[1:]
ROUTE_ST_JOHNS_CLYDE = ROUTE_NEW_YORK_CLYDE[2:]
ROUTE_HALIFAX_PORTSMOUTH = [(5, 4), (6, 3), (7, 2), (8, 1)] + GUTTER + [
    (11, -1), (12, -2), (13, -2), (14, -2), (15, -3), (16, -3)]
ROUTE_CLYDE_GIBRALTAR = [(15, -4), (14, -4), (13, -3), (13, -2), (12, -1),
                         (12, 0), (12, 1), (12, 2), (13, 2), (14, 2)]
ARCTIC_HEAD = [(13, -6), (12, -6), (13, -7), (14, -8), (15, -9), (16, -10),
               (17, -11), (18, -12), (19, -12)]
ROUTE_HVALFJORD_MURMANSK = ARCTIC_HEAD + [(20, -12)]
ROUTE_HVALFJORD_ARCHANGEL = ARCTIC_HEAD + [(20, -13), (21, -13), (22, -13)]

GUTTER_NOTE = ("Rotta %s (%s): il fascicolo la disegna a cavallo di due pagine "
               "e la piega nasconde due esagoni, fra (8,1) e (11,-1). Qui sono "
               "(9,0) e (10,-1): una scelta dichiarata, non una lettura.")
ANY_NOTE = ("Le pedine 'any' del fascicolo (%s) sono una nave qualunque di quel "
            "tipo, a scelta del giocatore: qui restano quelle del modulo VASSAL.")
MINES_NOTE = "Mine britanniche in (15,-6), lette sull'illustrazione di %s"
AIR_NOTE = ("Base Aerea tedesca: 'Trondheim or Narvik, German player chooses' "
            "(%s). Parte a Trondheim; la vista chiede la scelta all'inizio.")
UBOAT_BOX_NOTE = "Forza U-Boat nella Casella U-Boat (%s)"

MINES_15_6 = {"side": RN, "kind": MINES, "q": 15, "r": -6}
AIR_TRONDHEIM = {"side": KM, "q": 17, "r": -8}
AIR_CHOICE = {"kind": "air_base", "side": KM, "label": "Base Aerea tedesca",
              "hexes": [[17, -8], [17, -9]], "names": ["Trondheim", "Narvik"]}


def segs(route):
    return [{"q": q, "r": r, "info": False, "contact": False} for q, r in route]


def tf_named(doc, name):
    for t in doc["task_forces"]:
        if t["name"] == name:
            return t
    raise SystemExit("%s: manca la Task Force %s" % (doc["name"], name))


def set_route(doc, name, route):
    tr = tf_named(doc, name)["trajectory"]
    tr["segments"] = segs(route)
    tr["station_q"], tr["station_r"] = route[0]
    tr["station_port"] = ""


def station(q, r, port=""):
    return {"segments": [], "station_q": q, "station_r": r,
            "station_contact": False, "station_port": port}


def tf(ident, side, color, slot, ships, trajectory, leader="", **extra):
    out = {"id": ident, "side": side, "color": color, "slot": slot,
           "name": "%s %s-%d" % ("KM" if side == KM else "RN", color, slot),
           "ships": ships, "leader": leader, "speed": 2,
           "trajectory": trajectory}
    out.update(extra)
    return out


def note(doc, text):
    notes = doc.setdefault("setup_notes", [])
    if text not in notes:
        notes.append(text)


def drop_warning(doc, fragment):
    doc["import_warnings"] = [w for w in doc.get("import_warnings", [])
                              if fragment not in w]


def add_stealth(doc, force, text):
    forces = doc.setdefault("stealth_forces", [])
    wanted = dict(force, note=text)
    for f in forces:
        if all(f.get(k) == v for k, v in force.items()):
            f["note"] = text
            return
    forces.append(wanted)


def add_air_base(doc, marker, text):
    bases = doc.setdefault("air_base_markers", [])
    for b in bases:
        if all(b.get(k) == v for k, v in marker.items()):
            b["note"] = text
            return
    bases.append(dict(marker, note=text))


def add_option(doc, option):
    options = doc.setdefault("setup_options", [])
    for o in options:
        if o.get("kind") == option["kind"] and o.get("label") == option["label"]:
            o.update(option)
            return
    options.append(option)


def commanders(doc, names, page):
    doc["commanders"] = list(names)
    note(doc, "Comandanti di parte: %s (%s)." % (", ".join(names), page))


# ------------------------------------------------------------------ scenari --

def op1(doc):
    # p.5, British Task Force Display: la seconda Task Force e' Berwick e
    # Suffolk. Il modulo aveva Norfolk, che sta gia' nella prima.
    tf_named(doc, "RN Brown-1")["ships"] = ["Berwick", "Suffolk"]
    note(doc, "RN Brown-1 e' Berwick e Suffolk (p.5): il modulo VASSAL aveva "
              "Norfolk, che e' gia' in RN Brown-0.")
    # Le regole speciali della guerra non dichiarata (pp.3-4) stanno in
    # core/rules/homecoming.gd, che riconosce lo scenario da questo contatore.
    doc["solo_counters"] = {"op1": True}


def op2(doc):
    commanders(doc, ["Raeder"], "p.7")
    # Errata 1 del fascicolo: "Pg. 9, the image of the CL Aurora should be
    # deleted; that TF has two CAs in it."
    tf_named(doc, "RN Tan-1")["ships"] = ["Edinburgh", "Southampton"]
    note(doc, "RN Tan-1 e' Edinburgh e Southampton: l'Aurora e' tolta "
              "dall'errata 1 del fascicolo ('that TF has two CAs in it'). "
              "L'illustrazione di p.8 scrive ancora 'Scapa Flow 3 CA'.")
    set_route(doc, "RN Tan-3", ROUTE_HALIFAX_PORTSMOUTH)
    note(doc, GUTTER_NOTE % ("Halifax-Portsmouth", "pp.7-8, 12 segmenti"))
    add_option(doc, {"kind": "tf", "name": "RN Brown-1", "side": RN,
                     "label": "RN Brown-1 (2 CA)",
                     "hexes": [[13, -7], [16, -6]],
                     "page": "p.8: 'This TF may set-up in either hex, but not both hexes'"})


def op3(doc):
    commanders(doc, ["Raeder", "Pound"], "pp.11 e 13")
    # p.12: il segnalino del meteo e' "Bad weather". p.11: "Set the Initiative
    # Tally at '2'".
    doc["weather"] = BAD
    doc["initiative_count"] = 2
    note(doc, "Si comincia con Meteo Cattivo (p.12) e con il Conto Iniziativa "
              "a 2 (p.11).")
    set_route(doc, "RN Tan-3", ROUTE_HALIFAX_CLYDE)
    note(doc, GUTTER_NOTE % ("Halifax-Clyde/Liverpool", "pp.11-12, 11 segmenti"))
    add_stealth(doc, {"side": RN, "kind": SUBMARINE, "q": 17, "r": -6},
                "Sottomarino britannico nell'esagono di Bergen, letto "
                "sull'illustrazione di p.12")
    add_option(doc, {"kind": "tf", "name": "RN Brown-1", "side": RN,
                     "label": "RN Brown-1 (2 CA)",
                     "hexes": [[15, -6], [16, -6]],
                     "page": "p.12: 'this TF may set-up in either hex (not both hexes)'"})
    add_option(doc, {"kind": "tf", "name": "RN Red-0", "side": RN,
                     "label": "RN Red-0 (CA, CL)",
                     "hexes": [[13, -7], [14, -6]],
                     "page": "p.12: 'this TF may set-up in either hex (not both hexes)'"})
    note(doc, "LACUNA DICHIARATA: la forza Furtiva Mine che parte DENTRO la "
              "Task Force del Convoglio a Scapa Flow (p.13) e il segnalino Base "
              "Aerea portato dal Convoglio tedesco con l'Hipper (p.14) non sono "
              "pedine del motore: le Tabelle Operation R4 e Operation Weser "
              "vanno risolte a mano.")


def op4(doc):
    commanders(doc, ["Raeder"], "p.18")
    set_route(doc, "RN Tan-0", ROUTE_NEW_YORK_CLYDE)
    set_route(doc, "RN Tan-2", ROUTE_HALIFAX_CLYDE)
    note(doc, GUTTER_NOTE % ("New York-Clyde/Liverpool e Halifax-Clyde/Liverpool",
                             "pp.15-16, 12 e 11 segmenti"))
    add_stealth(doc, MINES_15_6, MINES_NOTE % "p.16")
    add_stealth(doc, {"side": KM, "kind": UBOAT, "box": True, "q": -9999, "r": -9999},
                UBOAT_BOX_NOTE % "p.15")
    add_air_base(doc, AIR_TRONDHEIM, AIR_NOTE % "p.16")
    add_option(doc, dict(AIR_CHOICE, page="p.16"))


def op5(doc):
    commanders(doc, ["Raeder"], "p.22")
    set_route(doc, "RN Tan-0", ROUTE_HALIFAX_CLYDE)
    note(doc, GUTTER_NOTE % ("Halifax-Clyde/Liverpool", "pp.19-20, 11 segmenti"))
    add_stealth(doc, MINES_15_6, MINES_NOTE % "p.20")
    add_stealth(doc, {"side": KM, "kind": UBOAT, "box": True, "q": -9999, "r": -9999},
                UBOAT_BOX_NOTE % "p.19")
    add_air_base(doc, AIR_TRONDHEIM, AIR_NOTE % "p.20")
    add_option(doc, dict(AIR_CHOICE, page="p.20"))
    note(doc, "I Gruppi di Rinforzo tedeschi A (Brest) e B (Kiel) esistono solo "
              "con la variante 'Jutland' (pp.19 e 22), per accordo fra i "
              "giocatori: ognuno toglie 1 VP al tedesco quando entra.")


def op6(doc):
    commanders(doc, ["Raeder"], "p.26")
    add_stealth(doc, MINES_15_6, MINES_NOTE % "p.24")
    add_stealth(doc, {"side": KM, "kind": UBOAT, "box": True, "q": -9999, "r": -9999},
                UBOAT_BOX_NOTE % "p.23")
    add_air_base(doc, AIR_TRONDHEIM, AIR_NOTE % "p.24")
    add_option(doc, dict(AIR_CHOICE, page="p.24"))


def op7(doc):
    commanders(doc, ["Raeder"], "p.30")
    # p.29: nella Task Force di Gibilterra c'e' la pedina di Somerville.
    tf_named(doc, "RN Brown-2")["leader"] = "Somerville"
    set_route(doc, "RN Tan-0", ROUTE_NEW_YORK_CLYDE)
    set_route(doc, "RN Tan-1", ROUTE_CLYDE_GIBRALTAR)
    set_route(doc, "RN Tan-2", ROUTE_HVALFJORD_MURMANSK)
    drop_warning(doc, "Tan-2")
    note(doc, GUTTER_NOTE % ("New York-Clyde/Liverpool", "pp.27-28, 12 segmenti"))
    note(doc, "Rotta Hvalfjord-Murmansk (p.28, 10 segmenti): da Hvalfjord gira "
              "a ovest dell'Islanda, (13,-6) (12,-6) (13,-7). Il modulo la "
              "faceva passare per il lato negato (13,-6)-(13,-7).")
    note(doc, ANY_NOTE % "p.29: due CA a Hvalfjord, un CA con Tovey, un CA e "
                         "un CL a Gibilterra, due CA nel Gruppo B")
    doc.setdefault("reinforcements", {})["KM Reinforcement A"] = ["Forza U-Boat"]
    note(doc, "Gruppo di Rinforzo tedesco A: una forza U-Boat. Entrando va "
              "nella Casella U-Boat, non in una Task Force (p.30).")
    add_stealth(doc, MINES_15_6, MINES_NOTE % "p.28")
    add_air_base(doc, AIR_TRONDHEIM, AIR_NOTE % "p.28")
    add_option(doc, dict(AIR_CHOICE, page="p.28"))


def op8(doc):
    """Tutto lo schieramento, dalle pp.31-34.

    Il file che c'era veniva da un salvataggio VASSAL che era quasi la copia di
    Op7: Scharnhorst, Gneisenau e Prinz Eugen a Brest (nel marzo 1942 non ci
    sono piu'), Somerville con una Task Force a Gibilterra, due CA americani e
    un Convoglio da New York. Il fascicolo ha tutt'altro.
    """
    doc["weather"] = GOOD          # p.32
    doc["initiative"] = KM         # p.31: "INITIATIVE: Germany."
    doc["round"] = 1
    doc["source"] = ("Fascicolo Scenari per 2 Giocatori (GMT 2020), pp.31-34. "
                     "Trascritto a mano da tools/fix_operational_setups.py: il "
                     "salvataggio VASSAL di questo scenario non corrispondeva "
                     "al fascicolo.")
    doc["import_warnings"] = []
    doc["task_forces"] = [
        # p.33 e p.32 'Scapa Flow: Tovey, BB, CV, 5 CA'
        tf(1, RN, "Brown", 0, ["Kgv", "Victorious", "Sheffield", "Trinidad",
                               "Berwick", "Edinburgh", "Liverpool"],
           station(15, -5), "Tovey"),
        # p.31 'New York: BB, CA (USA)'
        tf(2, RN, "Brown", 1, ["Washington", "Wichita"], station(4, 5)),
        # p.32 'Hvalfiord: BB, BC, CA'
        tf(3, RN, "Brown", 2, ["Doy", "Renown", "Kenya"], station(13, -6)),
        # p.31 'Murmansk: CA (Damaged)', nella Casella Porto
        tf(4, RN, "Red", 0, ["Nigeria"], station(20, -12, "Murmansk"),
           damaged_ships=["Nigeria"]),
        # p.32 '2 CA', a nord-ovest dell'Islanda
        tf(5, RN, "Red", 1, ["London", "Suffolk"], station(12, -6)),
        # p.32 'CA CL', a sud-est dell'Islanda
        tf(6, RN, "Red", 2, ["Manchester", "Arethusa"], station(14, -6)),
        # p.31 'St. Johns to Clyde/Liverpool, 9 segments'
        tf(7, RN, "Tan", 0, ["Convoy x3"], None, convoy_marker="Inbound"),
        # p.32 'Clyde/Liverpool to Gibraltar, 10 segments'
        tf(8, RN, "Tan", 1, ["Convoy x3"], None, convoy_marker="Gibraltar"),
        # p.32 'Hvalfiord to Murmansk, 10 segments'
        tf(9, RN, "Tan", 2, ["Convoy x3"], None, convoy_marker="USSR"),
        # p.32 'Trondheim: BB, PB'
        tf(10, KM, "GE", 0, ["Scheer", "Tirpitz"], station(17, -8)),
    ]
    for t in doc["task_forces"]:
        if t["trajectory"] is None:
            t["trajectory"] = station(0, 0)
    set_route(doc, "RN Tan-0", ROUTE_ST_JOHNS_CLYDE)
    set_route(doc, "RN Tan-1", ROUTE_CLYDE_GIBRALTAR)
    set_route(doc, "RN Tan-2", ROUTE_HVALFJORD_MURMANSK)
    doc["reinforcements"] = {
        "RN Reinforcement A": ["Nelson"],                                  # p.33
        "RN Reinforcement B": ["Malaya", "Newcastle", "Hermione", "Neptune"],  # p.33
        "KM Reinforcement A": ["Hipper"],                                  # p.34
        "KM Reinforcement B": ["Forza U-Boat"],                            # p.34
        "KM Reinforcement C": ["Preugen"],                                 # p.34
    }
    doc["setup_notes"] = []
    commanders(doc, ["Raeder", "Pound"], "pp.34 e 33")
    note(doc, GUTTER_NOTE % ("St. John's-Clyde/Liverpool", "pp.31-32"))
    note(doc, "LACUNA DICHIARATA DEL FASCICOLO: la rotta St. John's-"
              "Clyde/Liverpool e' scritta '9 segments' (p.31), ma i due porti "
              "distano nove esagoni e le pedine disegnate li occupano tutti e "
              "due: sono dieci segmenti. Qui sono dieci, come nel disegno.")
    note(doc, ANY_NOTE % "p.33: un CA con Tovey; un CA e due CL nel Gruppo B")
    add_stealth(doc, MINES_15_6, MINES_NOTE % "p.32")
    add_stealth(doc, {"side": KM, "kind": UBOAT, "box": True, "q": -9999, "r": -9999},
                "Forza U-Boat nella Casella U-Boat (p.32). In alternativa puo' "
                "partire in un esagono con un segmento britannico, che riceve "
                "un segnalino Informazioni, purche' senza porto o base aerea "
                "britannici: quella scelta non e' ancora offerta.")
    add_air_base(doc, AIR_TRONDHEIM, AIR_NOTE % "p.32")
    add_option(doc, dict(AIR_CHOICE, page="p.32"))
    doc["briefing"] = dict(doc.get("briefing", {}))


def op9(doc):
    commanders(doc, ["Raeder"], "p.38")
    # p.37: la terza Task Force rossa e' Norfolk, London, Wichita, Tuscaloosa.
    tf_named(doc, "RN Red-2")["ships"] = ["Norfolk", "London", "Wichita", "Tuscaloosa"]
    note(doc, "RN Red-2 e' Norfolk, London, Wichita e Tuscaloosa (p.37): il "
              "modulo VASSAL aveva Newcastle al posto di Norfolk.")
    set_route(doc, "RN Tan-0", ROUTE_HALIFAX_CLYDE)
    set_route(doc, "RN Tan-1", ROUTE_CLYDE_GIBRALTAR)
    set_route(doc, "RN Tan-2", ROUTE_HVALFJORD_ARCHANGEL)
    drop_warning(doc, "Tan-2")
    note(doc, GUTTER_NOTE % ("Halifax-Clyde/Liverpool", "pp.35-36, 11 segmenti"))
    note(doc, "Il Convoglio artico va da Hvalfjord ad ARCHANGEL, 12 segmenti "
              "(p.36), non a Murmansk: Murmansk e' chiuso ai Completamenti.")
    note(doc, ANY_NOTE % "p.37: due CA con Tovey; un CA e due CL nel Gruppo B")
    # p.36: "Trajectory segment & U-Boat force start in the same hex; attach an
    # Intel marker to the segment."
    add_stealth(doc, {"side": KM, "kind": UBOAT, "q": 18, "r": -12},
                "Forza U-Boat in (18,-12), nello stesso esagono di un segmento "
                "del Convoglio artico, che parte con un segnalino Informazioni "
                "(p.36)")
    for s in tf_named(doc, "RN Tan-2")["trajectory"]["segments"]:
        if (s["q"], s["r"]) == (18, -12):
            s["info"] = True
    reinf = doc.setdefault("reinforcements", {})
    reinf["KM Reinforcement B"] = ["Forza U-Boat"]
    add_stealth(doc, MINES_15_6, MINES_NOTE % "p.36")
    add_air_base(doc, AIR_TRONDHEIM, AIR_NOTE % "p.36")
    add_option(doc, dict(AIR_CHOICE, page="p.36"))


FIXES = {"Op1": op1, "Op2": op2, "Op3": op3, "Op4": op4, "Op5": op5,
         "Op6": op6, "Op7": op7, "Op8": op8, "Op9": op9}


def main():
    check = "--check" in sys.argv
    changed = []
    for path in sorted(glob.glob(os.path.join(DIR, "Op*.json"))):
        key = os.path.basename(path)[:3]
        with open(path, encoding="utf-8") as f:
            before = f.read()
        doc = json.loads(before)
        FIXES[key](doc)
        after = json.dumps(doc, ensure_ascii=False, indent=1)
        if after == before:
            continue
        changed.append(os.path.basename(path))
        if not check:
            with open(path, "w", encoding="utf-8") as f:
                f.write(after)
    if check and changed:
        print("SCHIERAMENTI OPERATIVI: da riapplicare - %s" % ", ".join(changed))
        sys.exit(1)
    print("SCHIERAMENTI OPERATIVI: %s" % (
        "OK" if not changed else "aggiornati %s" % ", ".join(changed)))


if __name__ == "__main__":
    main()
