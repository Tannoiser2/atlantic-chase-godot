extends TestCase

## Il documento della partita in rete (core/net/net_doc.gd).
##
## La stanza di Firebase tiene solo l'ultimo documento scritto, quindi chi lo
## riceve deve capire da solo che cosa c'e' di nuovo: uno stato piu' recente,
## righe di registro non ancora viste, una domanda, una risposta. Queste sono
## le quattro decisioni, e qui sono provate senza rete.


func name() -> String:
	return "Partita in rete - il documento"


func run() -> void:
	test_state_revisions()
	test_registry_lines()
	test_questions_and_answers()
	test_a_real_state_survives_the_trip()
	test_entered_groups_survive_save_and_undo()


func test_state_revisions() -> void:
	_begin("lo stato si applica solo se e' piu' nuovo")
	var doc := NetDoc.build(5, TaskForce.Side.KRIEGSMARINE, "Anna", "Op5 Rheinubung",
		{"round": 3}, [], 0, {}, {})
	var back := NetDoc.parse(JSON.stringify(doc))
	false_(back.is_empty(), "il documento torna dal testo JSON")
	eq(int(back["lato"]), TaskForce.Side.KRIEGSMARINE, "dice che parte gioca chi lo manda")
	eq(String(back["scenario"]), "Op5 Rheinubung", "e su quale scenario")
	true_(NetDoc.carries_newer_state(back, 4), "revisione 5 su 4: si applica")
	false_(NetDoc.carries_newer_state(back, 5), "revisione 5 su 5: e' la stessa, non si applica")
	false_(NetDoc.carries_newer_state(back, 9), "revisione 5 su 9: e' vecchia")
	var no_state := NetDoc.build(8, 0, "Anna", "Op5 Rheinubung", {}, [], 0, {}, {})
	false_(NetDoc.carries_newer_state(no_state, 1),
		"un documento senza stato non ne applica nessuno")
	true_(NetDoc.parse("non e' JSON").is_empty(), "un testo qualunque non e' un documento")
	true_(NetDoc.parse("{\"v\": 7}").is_empty(), "ne' lo e' una versione sconosciuta")


func test_registry_lines() -> void:
	_begin("le righe di registro arrivano una volta sola")
	var lines: Array = []
	for i in 6:
		lines.append("riga %d" % (i + 1))
	var doc := NetDoc.build(1, 0, "Anna", "x", {}, lines, 6, {}, {})
	eq(NetDoc.new_lines(doc, 0).size(), 6, "la prima volta tutte")
	eq(NetDoc.new_lines(doc, 4), ["riga 5", "riga 6"], "poi solo le due nuove")
	eq(NetDoc.new_lines(doc, 6).size(), 0, "e nessuna se non ce ne sono")
	eq(NetDoc.new_lines(doc, 9).size(), 0, "neanche se il conto e' indietro")
	eq(NetDoc.lines_total(doc), 6, "il totale viaggia col documento")
	# piu' righe di quante ne porta la coda
	var many: Array = []
	for i in 100:
		many.append("r%d" % i)
	var long_doc := NetDoc.build(1, 0, "Anna", "x", {}, many, 100, {}, {})
	eq((long_doc["righe"]["coda"] as Array).size(), NetDoc.TAIL, "la coda e' limitata")
	eq(NetDoc.new_lines(long_doc, 0).size(), NetDoc.TAIL,
		"chi e' rimasto molto indietro riceve la coda intera, non righe inventate")
	eq(String(NetDoc.new_lines(long_doc, 98)[1]), "r99", "l'ultima riga e' l'ultima")


func test_questions_and_answers() -> void:
	_begin("domande all'Inattivo e risposte")
	var question := {"id": 3, "titolo": "Iniziativa", "testo": "Sottrarre?",
		"opzioni": [{"label": "Tenta", "detail": ""}, {"label": "Rinuncia", "detail": ""}]}
	var asking := NetDoc.parse(JSON.stringify(
		NetDoc.build(4, 0, "Anna", "x", {}, [], 0, question, {})))
	eq(int(NetDoc.open_question(asking, 2).get("id", 0)), 3, "una domanda nuova si vede")
	true_(NetDoc.open_question(asking, 3).is_empty(),
		"una a cui si e' gia' risposto no: il documento resta li', la domanda non si ripete")
	eq((NetDoc.open_question(asking, 0)["opzioni"] as Array).size(), 2, "con le sue opzioni")
	var answering := NetDoc.parse(JSON.stringify(
		NetDoc.build(4, 1, "Bruno", "x", {}, [], 0, {}, {"id": 3, "scelta": 1})))
	eq(NetDoc.answer_to(answering, 3), 1, "la risposta alla domanda 3 e' l'opzione 1")
	eq(NetDoc.answer_to(answering, 4), -1, "non e' la risposta alla domanda 4")
	eq(NetDoc.answer_to(asking, 3), -1, "un documento senza risposta non risponde")


func test_a_real_state_survives_the_trip() -> void:
	_begin("uno stato vero passa intero")
	var graph := MapGraph.load_default()
	var sc := Scenario.load_by_id("Op8 Cat and Mouse")
	var here := GameState.new(graph, 42)
	here.apply_dict(sc.to_state_dict())
	here.rng.d6("un tiro prima di partire")
	var text := JSON.stringify(NetDoc.build(1, 0, "Anna", sc.id, here.to_dict(),
		[], 0, {}, {}))
	true_(text.length() > 2000, "e' un documento vero (%d caratteri)" % text.length())
	var there := GameState.new(graph, 1)
	there.apply_dict(NetDoc.parse(text)["stato"])
	eq(there.task_forces.size(), here.task_forces.size(), "stesse Task Force")
	eq(there.stealth_forces.size(), here.stealth_forces.size(), "stesse forze Furtive")
	eq(there.placed_air_bases.size(), here.placed_air_bases.size(), "stesse Basi Aeree")
	eq(there.commanders, here.commanders, "stessi Comandanti")
	var damaged := false
	for tf in there.task_forces:
		for ship in tf.ships:
			if ship.name == "Nigeria":
				damaged = ship.damaged
	true_(damaged, "il CA danneggiato arriva danneggiato")
	eq(there.rng.d6("di la'"), here.rng.d6("di qua"),
		"e i dadi continuano uguali sui due schermi")


## I Gruppi di Rinforzo gia' entrati stanno nello stato: senza, una partita
## ricaricata li riaveva tutti e uno annullato restava perso.
func test_entered_groups_survive_save_and_undo() -> void:
	_begin("i Gruppi di Rinforzo entrati si ricordano")
	var graph := MapGraph.load_default()
	var sc := Scenario.load_by_id("Op6 New Friends")
	var st := GameState.new(graph, 3)
	st.apply_dict(sc.to_state_dict())
	var before := st.to_dict()
	Reorganize.apply_group_entry(st, sc, "KM Reinforcement A", null)
	sc.reinforcements["KM Reinforcement A"] = []
	true_(st.entered_groups.has("KM Reinforcement A"), "il Gruppo entrato e' nello stato")
	# ricarica: uno scenario nuovo ha tutti i Gruppi, lo stato dice quali no
	var sc2 := Scenario.load_by_id("Op6 New Friends")
	var st2 := GameState.new(graph, 3)
	st2.apply_dict(st.to_dict())
	false_((sc2.reinforcements["KM Reinforcement A"] as Array).is_empty(),
		"uno scenario appena caricato li ha tutti")
	Reorganize.forget_entered(st2, sc2)
	true_((sc2.reinforcements["KM Reinforcement A"] as Array).is_empty(),
		"dopo la ricarica il Gruppo entrato non e' piu' disponibile")
	false_((sc2.reinforcements["KM Reinforcement B"] as Array).is_empty(),
		"gli altri si'")
	# annulla: lo stato torna indietro e il Gruppo torna disponibile
	st.apply_dict(before)
	Reorganize.forget_entered(st, sc)
	eq((sc.reinforcements["KM Reinforcement A"] as Array), ["Tirpitz"],
		"dopo un Annulla il Gruppo e' di nuovo li', con le sue navi")
