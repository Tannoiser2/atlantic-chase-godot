extends TestCase

## Gli scenari operativi a due giocatori, giocati da soli da `DuelRunner`.
##
## Non verifica chi vince: verifica che lo scenario REGGA una partita. Prima
## del 2026-11 dei nove scenari operativi si sapeva solo che si aprivano.


func name() -> String:
	return "Scenari a due giocatori (DuelRunner)"


func run() -> void:
	test_all_operations_play()
	test_same_seed_same_game()
	test_attach_plays_one_side()
	test_pass_designates_a_trajectory()
	test_mini_scenarios_fight_to_the_end()
	test_printed_end_conditions()
	test_no_force_starts_off_the_map()
	test_endgame_clause()
	test_setups_follow_the_booklet()
	test_uboats_box_and_reinforcement_groups()
	test_escort_pool()
	test_homecoming()


const OPS := ["Op1 Homecoming", "Op2 First Test", "Op3 Norway", "Op4 Berlin",
	"Op5 Rheinubung", "Op6 New Friends", "Op7 Non Compos Mentis",
	"Op8 Cat and Mouse", "Op9 Actic Calamity"]


func test_all_operations_play() -> void:
	_begin("i nove scenari operativi reggono una partita")
	for id in OPS:
		var r := DuelRunner.new()
		true_(r.load_scenario(id, 20261119), "%s si carica (%s)" % [id, r.load_error])
		if r.state == null:
			continue
		var out := r.run(40)
		true_(int(out["turns"]) >= 10 or String(out["stop"]) == "vuota"
			or String(out["stop"]) == "fine",
			"%s: almeno dieci turni, o la fine (%d, %s)"
				% [id, int(out["turns"]), String(out["stopped"])])
		true_(r.state.rng.log.size() > 0, "%s: si tirano dadi" % id)
		var moved := false
		for line in r.transcript:
			if String(line).contains("Traiettoria di") \
					or String(line).contains("Completamento"):
				moved = true
		true_(moved, "%s: qualcuno traccia una rotta o Completa" % id)
		for tf in r.state.task_forces:
			true_(tf.trajectory.length() <= Trajectory.MAX_SEGMENTS,
				"%s: nessuna rotta oltre il massimo (%s)" % [id, tf.display_name()])


func test_same_seed_same_game() -> void:
	_begin("stesso seme, stessa partita")
	var a := DuelRunner.new()
	var b := DuelRunner.new()
	a.load_scenario("Op5 Rheinubung", 7)
	b.load_scenario("Op5 Rheinubung", 7)
	a.run(30)
	b.run(30)
	eq(a.transcript.size(), b.transcript.size(), "stesso numero di righe")
	var same := true
	for i in mini(a.transcript.size(), b.transcript.size()):
		if a.transcript[i] != b.transcript[i]:
			same = false
	true_(same, "riga per riga")
	var c := DuelRunner.new()
	c.load_scenario("Op5 Rheinubung", 8)
	c.run(30)
	ne("\n".join(c.transcript), "\n".join(a.transcript), "un seme diverso da' un'altra partita")


func test_attach_plays_one_side() -> void:
	_begin("agganciato a una partita, gioca solo la sua parte")
	var host := DuelRunner.new()
	host.load_scenario("Op5 Rheinubung", 11)
	var st := host.state
	st.initiative = TaskForce.Side.ROYAL_NAVY
	var km_before: Array[String] = []
	for tf in st.forces_of(TaskForce.Side.KRIEGSMARINE):
		km_before.append("%d:%s:%d" % [tf.id, str(tf.trajectory.station_hex),
			tf.trajectory.length()])
	var cpu := DuelRunner.new()
	cpu.attach(st, host.graph, host.engine, host.scenario, host.victory,
		host.vp_tracker)
	var lines := cpu.play_turns_for(TaskForce.Side.ROYAL_NAVY, 3)
	true_(lines.size() > 0, "produce righe di trascrizione")
	var km_after: Array[String] = []
	for tf in st.forces_of(TaskForce.Side.KRIEGSMARINE):
		km_after.append("%d:%s:%d" % [tf.id, str(tf.trajectory.station_hex),
			tf.trajectory.length()])
	var battles_fought: int = cpu.battles
	true_(battles_fought > 0 or km_after == km_before,
		"senza una Battaglia le Task Force tedesche restano dov'erano")
	eq(cpu.play_turns_for(TaskForce.Side.KRIEGSMARINE if st.initiative
		== TaskForce.Side.ROYAL_NAVY else TaskForce.Side.ROYAL_NAVY, 3).size(), 0,
		"e non gioca se l'Iniziativa non e' della parte richiesta")


func test_pass_designates_a_trajectory() -> void:
	_begin("RB p.35: chi passa designa una Traiettoria")
	var r := DuelRunner.new()
	r.load_scenario("Op5 Rheinubung", 3)
	r.player_side = TaskForce.Side.ROYAL_NAVY
	r.imaginary_side = TaskForce.Side.KRIEGSMARINE
	var longest: TaskForce = null
	var has_station := false
	for tf in r.state.forces_of(TaskForce.Side.ROYAL_NAVY):
		if tf.trajectory.is_station():
			has_station = true
		elif longest == null or tf.trajectory.length() > longest.trajectory.length():
			longest = tf
	true_(has_station and longest != null,
		"Rheinubung: la Royal Navy ha sia Stazioni sia rotte")
	if longest != null:
		var picked := r._pass_trajectory()
		false_(picked.trajectory.is_station(),
			"con rotte in mare si designa una rotta, non una Stazione")
		for tf in r.state.forces_of(TaskForce.Side.ROYAL_NAVY):
			if not tf.trajectory.is_station():
				tf.trajectory.become_station(tf.trajectory.end_hex(0))
		true_(r._pass_trajectory() == null or r._pass_trajectory().trajectory.is_station(),
			"senza rotte non c'e' niente da designare")


func test_mini_scenarios_fight_to_the_end() -> void:
	_begin("i dodici mini-scenari: la Battaglia arriva in fondo")
	var seen := 0
	for id in Scenario.list_ids():
		if not id.begins_with("MS"):
			continue
		var sc := Scenario.load_by_id(id)
		if sc == null or not sc.is_battle_scenario():
			continue
		seen += 1
		var bs := sc.make_battle_state()
		true_(bs != null, "%s: lo stato di Battaglia si costruisce" % id)
		if bs == null:
			continue
		var r := DuelRunner.new()
		r.state = GameState.new(MapGraph.load_default(), 5)
		r.player_side = TaskForce.Side.KRIEGSMARINE
		r.imaginary_side = TaskForce.Side.ROYAL_NAVY
		var b := Battle.new(bs, r.state.rng, null)
		b.start()
		var steps := 0
		while not bs.ended and steps < SoloRunner.MAX_BATTLE_STEPS:
			steps += 1
			r._battle_step(b, bs)
		true_(bs.ended, "%s: la Battaglia finisce (%d fasi)" % [id, steps])
	eq(seen, 12, "dodici mini-scenari")


const WITH_END := ["Op2 First Test", "Op3 Norway", "Op4 Berlin", "Op5 Rheinubung",
	"Op6 New Friends", "Op7 Non Compos Mentis", "Op8 Cat and Mouse",
	"Op9 Actic Calamity"]


func test_printed_end_conditions() -> void:
	_begin("la fine stampata degli scenari operativi (riquadro SCENARIO ENDS)")
	for id in WITH_END:
		var sc := Scenario.load_by_id(id)
		var ec := sc.end_conditions()
		false_(ec.is_empty(), "%s ha la sua condizione di fine" % id)
		true_(String(ec.get("_source", "")).contains("AC_TwoPlayer_Book_EN.pdf p."),
			"%s cita la pagina" % id)
		var germans_gone := false
		for rule_v: Variant in ec.get("any", []):
			for cond_v: Variant in (rule_v as Dictionary).get("all", []):
				var cond: Dictionary = cond_v
				if String(cond.get("kind", "")) == "no_task_forces" \
						and String(cond.get("side", "")) == "KRIEGSMARINE":
					germans_gone = true
		true_(germans_gone, "%s finisce quando il tedesco non ha piu' Task Force" % id)
	true_(Scenario.load_by_id("Op1 Homecoming").end_conditions().is_empty(),
		"Op1 non ha condizioni nel dato: le sue sono regole, in Homecoming")

	# la partita NON finisce al primo turno, e finisce quando il tedesco esce
	var r := DuelRunner.new()
	r.load_scenario("Op5 Rheinubung", 4)
	false_(SoloAI.enforce_scenario_end(r.state), "all'inizio non e' finita")
	for tf in r.state.forces_of(TaskForce.Side.KRIEGSMARINE):
		tf.completed = true
	true_(r.state.forces_of(TaskForce.Side.KRIEGSMARINE).is_empty(),
		"una Task Force Completata non e' piu' in gioco")
	true_(SoloAI.enforce_scenario_end(r.state), "tutte Completate: finisce")
	true_(r.state.solo_end_reason.contains("p.19"), "e la ragione cita la pagina")

	# Op3: le tre strade
	var n := DuelRunner.new()
	n.load_scenario("Op3 Norway", 4)
	n.state.convoys_completed_by_side[str(TaskForce.Side.ROYAL_NAVY)] = 2
	n.state.convoys_completed_by_side[str(TaskForce.Side.KRIEGSMARINE)] = 5
	false_(SoloAI.enforce_scenario_end(n.state),
		"Op3: due Convogli britannici non bastano, e quelli tedeschi non contano")
	n.state.convoys_completed_by_side[str(TaskForce.Side.ROYAL_NAVY)] = 3
	true_(SoloAI.enforce_scenario_end(n.state), "Op3: il terzo Convoglio britannico chiude")
	var m := DuelRunner.new()
	m.load_scenario("Op3 Norway", 4)
	var km := m.state.forces_of(TaskForce.Side.KRIEGSMARINE)
	eq(km.size(), 3, "Op3: tre Task Force tedesche")
	km[0].completed = true
	km[0].completed_port = "Narvik"
	km[1].completed = true
	km[1].completed_port = "Kiel"
	false_(SoloAI.enforce_scenario_end(m.state),
		"Op3: un Completamento a Kiel non e' in Norvegia")
	km[1].completed_port = "Bergen"
	false_(SoloAI.enforce_scenario_end(m.state), "Op3: due in Norvegia non bastano")
	# la terza: con tre Completate scatterebbe anche "nessuna TF"; qui conta
	# che la ragione sia quella norvegese, che nel dato viene prima
	km[2].completed = true
	km[2].completed_port = "Trondheim"
	true_(SoloAI.enforce_scenario_end(m.state), "Op3: il terzo Completamento in Norvegia chiude")
	true_(m.state.solo_end_reason.contains("Norvegia"), "e lo dice")

	# una partita intera arriva alla fine stampata
	var full := DuelRunner.new()
	full.load_scenario("Op5 Rheinubung", 20261119)
	var out := full.run(300)
	eq(String(out["stop"]), "fine", "Rheinubung giocata da sola chiude sulla "
		+ "condizione stampata (%s)" % String(out["stopped"]))


## Lo specchio di `tools/fix_port_boxes.py --check`.
func test_no_force_starts_off_the_map() -> void:
	_begin("nessuna Task Force parte fuori dalla mappa")
	var graph := MapGraph.load_default()
	var in_boxes := 0
	for id in Scenario.list_ids():
		if not id.begins_with("Op"):
			continue
		var r := DuelRunner.new()
		if not r.load_scenario(id, 1):
			continue
		for tf in r.state.task_forces:
			var where: Array[Vector2i] = tf.trajectory.hexes()
			if tf.trajectory.is_station():
				where = [tf.trajectory.station_hex] as Array[Vector2i]
			for h in where:
				true_(graph.has_hex(h), "%s: %s e' in un esagono vero (%s)"
					% [id, tf.display_name(), str(h)])
			if PortBox.is_in_box(tf):
				in_boxes += 1
				true_(graph.ports_in(tf.trajectory.station_hex)
					.has(tf.trajectory.station_port),
					"%s: %s e' nella Casella di un porto di quell'esagono"
						% [id, tf.display_name()])
	# erano 19 con lo schieramento VASSAL di Op8; quello del fascicolo ne ha
	# una sola in Casella (il CA danneggiato a Murmansk) invece di due
	eq(in_boxes, 18, "diciotto Task Force partono in una Casella Porto")
	# Hipper a Brest e Scheer in Sud America (Op4 p.16)
	var op4 := DuelRunner.new()
	op4.load_scenario("Op4 Berlin", 1)
	var found := {}
	for tf in op4.state.task_forces:
		for ship in tf.ships:
			found[ship.name] = tf.trajectory.station_port
	eq(String(found.get("Hipper", "?")), "Brest", "Op4: l'Hipper parte da Brest")
	eq(String(found.get("Scheer", "?")), "South America", "Op4: lo Scheer dal Sud America")
	# uscire dalla Casella tracciando una rotta
	for tf in op4.state.task_forces:
		if tf.trajectory.station_port == "Brest":
			var from := tf.trajectory.station_hex
			var step := Vector2i.MAX
			for n in graph.adjacent_hexes(from):
				if tf.trajectory.extend_error(n, 0, graph, op4.state.port_hexes(),
						tf.side) == "":
					step = n
					break
			true_(step != Vector2i.MAX, "dalla Casella di Brest c'e' una mossa legale")
			if step != Vector2i.MAX:
				tf.trajectory.extend(step, 0, graph)
				false_(PortBox.is_in_box(tf), "e tracciando la rotta si esce dalla Casella")


func test_endgame_clause() -> void:
	_begin("la clausola di fine partita: limite dei Convogli per scenario")
	var op2 := Scenario.load_by_id("Op2 First Test")
	var op4 := Scenario.load_by_id("Op4 Berlin")
	var st := GameState.new(MapGraph.load_default(), 1)
	st.convoys_completed = 2
	true_(Endgame.restricted(st, op2.rules()), "Op2 p.7: a DUE Convogli scatta")
	false_(Endgame.restricted(st, op4.rules()), "Op4 p.16: a due non ancora")
	st.convoys_completed = 3
	true_(Endgame.restricted(st, op4.rules()), "Op4: a tre si'")
	ne(Endgame.action_refusal(st, op4.rules(), TaskForce.Side.KRIEGSMARINE, "ENGAGE"),
		"", "da li' il tedesco non Ingaggia piu'")
	eq(Endgame.action_refusal(st, op4.rules(), TaskForce.Side.ROYAL_NAVY, "ENGAGE"),
		"", "il britannico si'")


## Lo schieramento dei nove operativi riletto sul fascicolo stampato
## (`tools/fix_operational_setups.py`): navi, rotte, Comandanti, forze Furtive.
func test_setups_follow_the_booklet() -> void:
	_begin("lo schieramento degli operativi segue il fascicolo")
	var graph := MapGraph.load_default()
	# ogni rotta di Convoglio e' una linea vera sul grafo: esagoni esistenti,
	# passi adiacenti, nessun lato negato
	for id in OPS:
		var sc := Scenario.load_by_id(id)
		var st := GameState.new(graph, 1)
		st.apply_dict(sc.to_state_dict())
		for tf in st.task_forces:
			if tf.trajectory.is_station():
				continue
			var problems := tf.trajectory.validate(graph)
			true_(problems.is_empty(), "%s: la rotta di %s e' valida (%s)"
				% [id, tf.display_name(), ", ".join(problems)])
		false_(sc.has_import_warnings() and id != "Op6 New Friends",
			"%s: nessuna rotta ricostruita male" % id)

	# Op1 p.5, Op2 errata 1, Op9 p.37
	eq(_ships_of("Op1 Homecoming", "RN Brown-1"), ["Berwick", "Suffolk"],
		"Op1: la seconda Task Force e' Berwick e Suffolk")
	eq(_ships_of("Op2 First Test", "RN Tan-1"), ["Edinburgh", "Southampton"],
		"Op2: l'Aurora e' tolta dall'errata")
	eq(_ships_of("Op9 Actic Calamity", "RN Red-2"),
		["Norfolk", "London", "Wichita", "Tuscaloosa"], "Op9: quattro CA, con Norfolk")

	# Comandanti di parte: Raeder dappertutto tranne Op1, Pound in Op3 e Op8
	false_(Scenario.load_by_id("Op1 Homecoming").commanders.has("Raeder"),
		"Op1 non ha Comandanti")
	for id in ["Op2 First Test", "Op3 Norway", "Op4 Berlin", "Op5 Rheinubung",
			"Op6 New Friends", "Op7 Non Compos Mentis", "Op8 Cat and Mouse",
			"Op9 Actic Calamity"]:
		true_(Scenario.load_by_id(id).commanders.has("Raeder"), "%s: Raeder" % id)
	true_(Scenario.load_by_id("Op3 Norway").commanders.has("Pound"), "Op3: Pound")
	true_(Scenario.load_by_id("Op8 Cat and Mouse").commanders.has("Pound"), "Op8: Pound")

	# Op3 pp.11-12: Meteo Cattivo e Conto a 2
	var op3 := GameState.new(graph, 1)
	op3.apply_dict(Scenario.load_by_id("Op3 Norway").to_state_dict())
	eq(op3.weather, TimeLapse.Weather.BAD, "Op3 comincia col Meteo Cattivo")
	eq(op3.initiative_count, 2, "Op3 comincia col Conto Iniziativa a 2")
	eq(Stealth.forces_at(op3, Vector2i(17, -6)).size(), 1,
		"Op3: il Sottomarino britannico e' a Bergen")

	# Op8 pp.31-34: non e' piu' la copia di Op7
	var sc8 := Scenario.load_by_id("Op8 Cat and Mouse")
	var op8 := GameState.new(graph, 1)
	op8.apply_dict(sc8.to_state_dict())
	var where := {}
	var damaged := {}
	for tf in op8.task_forces:
		for ship in tf.ships:
			where[ship.name] = tf
			damaged[ship.name] = ship.damaged
	for gone in ["Gneisenau", "Scharnhorst", "Tuscaloosa", "Rodney"]:
		false_(where.has(gone), "Op8: %s non e' in gioco" % gone)
	eq(op8.forces_of(TaskForce.Side.KRIEGSMARINE).size(), 1,
		"Op8: una sola Task Force tedesca in mappa")
	eq((where["Tirpitz"] as TaskForce).trajectory.station_hex, Vector2i(17, -8),
		"Op8: Tirpitz e Scheer a Trondheim")
	eq((where["Washington"] as TaskForce).trajectory.station_hex, Vector2i(4, 5),
		"Op8: Washington e Wichita a New York")
	eq((where["Doy"] as TaskForce).trajectory.station_hex, Vector2i(13, -6),
		"Op8: Duke of York, Renown e Kenya a Hvalfjord")
	eq((where["Kgv"] as TaskForce).leader, "Tovey", "Op8: Tovey a Scapa Flow")
	eq((where["Kgv"] as TaskForce).ships.size(), 7, "Op8: BB, CV e cinque CA con Tovey")
	eq((where["Nigeria"] as TaskForce).trajectory.station_port, "Murmansk",
		"Op8: il CA di Murmansk e' nella Casella Porto")
	true_(bool(damaged["Nigeria"]), "Op8: ed e' Danneggiato")
	false_(bool(damaged["Kgv"]), "Op8: le altre navi no")
	var convoys := 0
	for tf in op8.task_forces:
		if tf.trajectory.is_trajectory():
			convoys += 1
			eq(tf.trajectory.length(), 10, "Op8: %s ha dieci segmenti" % tf.display_name())
	eq(convoys, 3, "Op8: tre Convogli in rotta")
	eq((sc8.reinforcements["KM Reinforcement A"] as Array), ["Hipper"], "Op8: Hipper di Rinforzo")
	eq((sc8.reinforcements["KM Reinforcement C"] as Array), ["Preugen"],
		"Op8: Prinz Eugen di Rinforzo")
	eq(String(sc8.reinforcement_ports().get("KM Reinforcement C", "")), "Trondheim",
		"Op8: che entra a Trondheim")
	eq((sc8.reinforcements["RN Reinforcement A"] as Array), ["Nelson"], "Op8: Nelson di Rinforzo")
	eq(AirBase.count_of(op8, TaskForce.Side.KRIEGSMARINE), 1, "Op8: una Base Aerea tedesca")
	eq(Stealth.forces_at(op8, Vector2i(15, -6)).size(), 1, "Op8: le Mine britanniche")
	eq(int(sc8.escort_pool().get("max", 0)), 4, "Op8: Riserva di Scorta da quattro navi")

	# Op9 p.36: il Convoglio va ad Archangel e parte gia' avvistato
	var op9 := GameState.new(graph, 1)
	op9.apply_dict(Scenario.load_by_id("Op9 Actic Calamity").to_state_dict())
	var arctic: TaskForce = null
	for tf in op9.task_forces:
		if tf.trajectory.is_trajectory() and tf.trajectory.occupies(Vector2i(22, -13)):
			arctic = tf
	true_(arctic != null, "Op9: il Convoglio artico arriva ad Archangel")
	if arctic != null:
		eq(arctic.trajectory.length(), 12, "Op9: dodici segmenti")
		eq(arctic.trajectory.info_count(), 1, "Op9: con un segnalino Informazioni")
		eq(Stealth.forces_at(op9, Vector2i(18, -12)).size(), 1,
			"Op9: sopra la forza U-Boat")

	# le scelte lasciate al giocatore sono un dato
	eq(Scenario.load_by_id("Op3 Norway").setup_options.size(), 2,
		"Op3: due Task Force a scelta fra due esagoni")
	eq(Scenario.load_by_id("Op4 Berlin").setup_options.size(), 1,
		"Op4: la Base Aerea a Trondheim o a Narvik")


func _ships_of(id: String, tf_name: String) -> Array:
	var st := GameState.new(MapGraph.load_default(), 1)
	st.apply_dict(Scenario.load_by_id(id).to_state_dict())
	for tf in st.task_forces:
		if tf.name == tf_name:
			var out: Array = []
			for ship in tf.ships:
				out.append(ship.name)
			return out
	return []


## La Casella U-Boat (RB p.41) e i Gruppi di Rinforzo che non sono navi.
func test_uboats_box_and_reinforcement_groups() -> void:
	_begin("Casella U-Boat e Gruppi di Rinforzo")
	var graph := MapGraph.load_default()
	var sc := Scenario.load_by_id("Op8 Cat and Mouse")
	var st := GameState.new(graph, 1)
	st.apply_dict(sc.to_state_dict())
	var boxed: Dictionary = {}
	for f in Stealth.forces_of(st, TaskForce.Side.KRIEGSMARINE):
		if Stealth.in_box(f):
			boxed = f
	false_(boxed.is_empty(), "Op8: la forza U-Boat parte nella Casella")
	eq(Stealth.place_text(boxed), "nella Casella U-Boat", "e lo dice a parole")
	var on_map := 0
	for h_v: Variant in graph.all_hexes():
		for f in Stealth.forces_at(st, h_v):
			if Stealth.in_box(f):
				on_map += 1
	eq(on_map, 0, "una forza nella Casella non e' in nessun esagono")
	true_(Stealth.targets_for(st, boxed).is_empty(), "e non ha bersagli")
	# la Ricognizione la fa uscire: (12,-2) e' un segmento del Convoglio in arrivo
	var r := Stealth.recon(st, graph, sc.port_control(), boxed, Vector2i(12, -2))
	true_(bool(r["ok"]), "la Ricognizione la porta in mappa (%s)" % String(r["reason"]))
	false_(Stealth.in_box(boxed), "non e' piu' nella Casella")
	eq(Stealth.forces_at(st, Vector2i(12, -2)).size(), 1, "sta nell'esagono scelto")
	eq((r["informed"] as Array).size(), 1, "e il Convoglio riceve le Informazioni")
	true_(String((r["log"] as Array)[0]).contains("dalla Casella U-Boat"), "il registro lo dice")

	# il Gruppo B tedesco e' una forza U-Boat: entra nella Casella, non in porto
	var ships: Array = sc.reinforcements["KM Reinforcement B"]
	true_(Reorganize.is_uboat_group(ships), "il Gruppo B e' una forza U-Boat")
	var before := Stealth.forces_of(st, TaskForce.Side.KRIEGSMARINE).size()
	var tfs_before := st.task_forces.size()
	st.rng.push_forced([4, 4])
	var entry := Reorganize.attempt_reinforcement(st, TaskForce.Side.KRIEGSMARINE,
		Vector2i.MAX, ships, "KM Reinforcement B")
	true_(bool(entry["success"]), "con 8 il Gruppo entra")
	eq(Stealth.forces_of(st, TaskForce.Side.KRIEGSMARINE).size(), before + 1,
		"una forza U-Boat in piu'")
	eq(st.task_forces.size(), tfs_before, "e nessuna Task Force nuova")
	st.rng.push_forced([1, 2])
	var failed := Reorganize.attempt_reinforcement(st, TaskForce.Side.KRIEGSMARINE,
		Vector2i.MAX, ships, "KM Reinforcement B")
	true_(bool(failed["initiative_passes"]), "con 3 fallisce come ogni Rinforzo")

	# il costo d'ingresso e il Comandante stampato nella Casella del Gruppo
	var sc6 := Scenario.load_by_id("Op6 New Friends")
	var st6 := GameState.new(graph, 1)
	st6.apply_dict(sc6.to_state_dict())
	var lines := Reorganize.apply_group_entry(st6, sc6, "KM Reinforcement C", null)
	eq(st6.vp_of(TaskForce.Side.ROYAL_NAVY), 1.0, "Op6: il Gruppo C costa 1 VP, al britannico")
	eq(lines.size(), 1, "e il registro lo dice")
	Reorganize.apply_group_entry(st6, sc6, "KM Reinforcement A", null)
	eq(st6.vp_of(TaskForce.Side.ROYAL_NAVY), 1.0, "Op6: il Gruppo A (Tirpitz) non costa niente")
	var host := st6.forces_of(TaskForce.Side.ROYAL_NAVY)[0]
	Reorganize.apply_group_entry(st6, sc6, "RN Reinforcement B", host)
	eq(host.leader, "Somerville", "Op6: Somerville entra col Gruppo B di Gibilterra")
	var sc5 := Scenario.load_by_id("Op5 Rheinubung")
	var st5 := GameState.new(graph, 1)
	st5.apply_dict(sc5.to_state_dict())
	Reorganize.apply_group_entry(st5, sc5, "KM Reinforcement A", null)
	eq(st5.vp_of(TaskForce.Side.KRIEGSMARINE), -1.0, "Op5, variante Jutland: -1 VP al tedesco")
	true_(sc5.optional_groups().has("KM Reinforcement A"), "ed e' un Gruppo facoltativo")
	var runner := DuelRunner.new()
	runner.load_scenario("Op5 Rheinubung", 7)
	runner.run(60)
	false_((runner.scenario.reinforcements["KM Reinforcement A"] as Array).is_empty(),
		"il computer non fa entrare un Gruppo che richiede un accordo")


## La Riserva di Scorta (fascicolo due giocatori pp.15, 19, 23, 27, 31, 35).
func test_escort_pool() -> void:
	_begin("la Riserva di Scorta")
	var graph := MapGraph.load_default()
	var sc := Scenario.load_by_id("Op4 Berlin")
	var rule := sc.escort_pool()
	eq(EscortPool.capacity(rule), 3, "Op4: tre navi al massimo")
	true_(Scenario.load_by_id("Op3 Norway").escort_pool().is_empty(),
		"Op3 non ha una Riserva")
	var st := GameState.new(graph, 5)
	st.apply_dict(sc.to_state_dict())
	for c in EscortPool.candidates(st):
		false_(Convoy.is_convoy(c["ship"]), "un Convoglio non va nella Riserva")
	var tovey: TaskForce = null
	var hermione: TaskForce = null
	var convoy: TaskForce = null
	for tf in st.task_forces:
		if tf.leader == "Tovey":
			tovey = tf
		if tf.ships.size() == 1 and tf.ships[0].name == "Hermione":
			hermione = tf
		if tf.ships.size() == 1 and Convoy.is_convoy(tf.ships[0]) and convoy == null:
			convoy = tf
	false_(EscortPool.needs_roll(st, rule, convoy),
		"con la Riserva vuota il Convoglio non tira")
	var before := tovey.ships.size()
	eq(EscortPool.put(st, rule, tovey, _ship(tovey, "Kenya")), "", "Kenya nella Riserva")
	eq(EscortPool.put(st, rule, tovey, _ship(tovey, "Fiji")), "", "Fiji nella Riserva")
	eq(tovey.ships.size(), before - 2, "lasciano la loro Task Force")
	var tfs := st.task_forces.size()
	eq(EscortPool.put(st, rule, hermione, hermione.ships[0]), "", "Hermione nella Riserva")
	eq(st.task_forces.size(), tfs - 1, "una Task Force rimasta senza navi esce dal gioco")
	true_(EscortPool.put(st, rule, tovey, _ship(tovey, "Nigeria")) != "",
		"la quarta nave e' rifiutata")
	eq(EscortPool.names(st), ["Kenya", "Fiji", "Hermione"], "tre navi nella Riserva")

	# il salvataggio la conserva
	var back := GameState.new(graph, 1)
	back.apply_dict(JSON.parse_string(JSON.stringify(st.to_dict())))
	eq(EscortPool.names(back), ["Kenya", "Fiji", "Hermione"], "la Riserva e' nel salvataggio")

	# la Tabella di Op4: 1 nessuna, 2-4 sceglie il tedesco, 5-6 il britannico
	true_(EscortPool.needs_roll(st, rule, convoy), "adesso il Convoglio da solo tira")
	false_(EscortPool.needs_roll(st, rule, tovey), "una Task Force di navi da guerra no")
	eq(EscortPool.chooser(EscortPool.row_for(rule, 1)), -1, "Op4, 1: nessuna scorta")
	for v in [2, 3, 4]:
		eq(EscortPool.chooser(EscortPool.row_for(rule, v)), TaskForce.Side.KRIEGSMARINE,
			"Op4, %d: sceglie il tedesco" % v)
	for v in [5, 6]:
		eq(EscortPool.chooser(EscortPool.row_for(rule, v)), TaskForce.Side.ROYAL_NAVY,
			"Op4, %d: sceglie il britannico" % v)
	st.rng.push_forced([3])
	var r := EscortPool.roll(st, rule, convoy, graph)
	eq(int(r["roll"]), 3, "il dado forzato")
	eq(EscortPool.chooser(r["row"]), TaskForce.Side.KRIEGSMARINE, "3: sceglie il tedesco")
	eq(EscortPool.must_send(st, r["row"]), 1, "una nave")
	eq(EscortPool.other_rows(rule, r["row"]).size(), 2,
		"il britannico puo' dichiarare una delle altre due righe")
	false_(EscortPool.needs_roll(st, rule, convoy), "il Convoglio tira una volta sola")
	eq(EscortPool.pick_by_strength(st, true), "Hermione", "la policy tedesca manda il CL")
	var sent := EscortPool.send(st, convoy, "Hermione")
	true_(sent != null and convoy.ships.has(sent), "la nave entra nella Task Force del Convoglio")
	eq(EscortPool.names(st), ["Kenya", "Fiji"], "e lascia la Riserva")
	false_(EscortPool.needs_roll(st, rule, convoy), "un Convoglio scortato non e' piu' da solo")
	back.apply_dict(JSON.parse_string(JSON.stringify(st.to_dict())))
	true_(back.escorted_convoys.has(convoy.id), "anche il tiro fatto e' nel salvataggio")

	# le altre Tabelle, riga per riga
	var op5 := Scenario.load_by_id("Op5 Rheinubung").escort_pool()
	eq(_who(op5, [1, 2, 3, 4, 5, 6]), [-1, 0, 0, 1, 1, 1], "Op5: 1 / 2-3 / 4-6")
	var op6 := Scenario.load_by_id("Op6 New Friends").escort_pool()
	eq(_who(op6, [1, 2, 3, 4, 5, 6]), [0, 0, 1, 1, 1, 1], "Op6: 1-2 / 3-5 / 6")
	eq(int(EscortPool.row_for(op6, 6).get("count", 0)), 2, "Op6, 6: due navi")
	eq(EscortPool.capacity(op6), 4, "Op6: quattro navi")
	var op7 := Scenario.load_by_id("Op7 Non Compos Mentis").escort_pool()
	eq(_who(op7, [1, 2, 3, 4, 5, 6]), [0, 0, 0, 0, 1, 1], "Op7: 1-4 / 5-6")
	eq(int(EscortPool.row_for(op7, 5).get("up_to", 0)), 2, "Op7, 5-6: una o due navi")
	var op8 := Scenario.load_by_id("Op8 Cat and Mouse").escort_pool()
	eq(_who(op8, [1, 2, 3, 4, 5, 6]), [0, 0, 0, 1, 1, 1], "Op8: 1-3 / 4-6")
	var sc9 := Scenario.load_by_id("Op9 Actic Calamity")
	var op9 := sc9.escort_pool()
	eq(_who(op9, [0, 1, 2, 3, 4, 5, 6]), [-1, -1, 1, 1, 1, 1, 1], "Op9: <=1 / 2-4 / 5-6")
	var st9 := GameState.new(graph, 5)
	st9.apply_dict(sc9.to_state_dict())
	var arctic: TaskForce = null
	var inbound: TaskForce = null
	for tf in st9.task_forces:
		if tf.trajectory.is_trajectory() and tf.trajectory.occupies(Vector2i(22, -13)):
			arctic = tf
		elif tf.trajectory.is_trajectory() and tf.trajectory.occupies(Vector2i(5, 4)):
			inbound = tf
	eq(EscortPool.modifier(op9, arctic, graph), -1, "Op9: -1 al Convoglio per Archangel")
	eq(EscortPool.modifier(op9, inbound, graph), 0, "Op9: nessun modificatore agli altri")
	arctic.ships[0].dispersed = true
	eq(EscortPool.modifier(op9, arctic, graph), -2, "Op9: e -1 ancora se e' disperso")

	# la policy di chi gioca da solo
	var auto := GameState.new(graph, 5)
	auto.apply_dict(sc.to_state_dict())
	var moved := EscortPool.fill_by_policy(auto, rule)
	eq(moved.size(), 3, "la policy riempie la Riserva")
	for d in auto.escort_pool:
		true_(["CA", "CL"].has(String(d.get("type_code", d.get("type", "")))),
			"solo incrociatori: %s" % String(d.get("name", "")))
	var lone: TaskForce = null
	var raider: TaskForce = null
	for tf in auto.task_forces:
		if tf.ships.size() == 1 and Convoy.is_convoy(tf.ships[0]) and lone == null:
			lone = tf
		if tf.side == TaskForce.Side.KRIEGSMARINE and raider == null:
			raider = tf
	auto.rng.push_forced([6])
	var lines := EscortPool.resolve_by_policy(auto, rule, raider, lone, graph)
	eq(lines.size(), 2, "tiro e invio finiscono nel registro")
	eq(lone.ships.size(), 2, "con 6 il britannico manda una nave al Convoglio")
	eq(EscortPool.resolve_by_policy(auto, rule, raider, lone, graph).size(), 0,
		"e la seconda Battaglia non tira piu'")


func _ship(tf: TaskForce, ship_name: String) -> Ship:
	for ship in tf.ships:
		if ship.name == ship_name:
			return ship
	return null


func _who(rule: Dictionary, values: Array) -> Array:
	var out: Array = []
	for v in values:
		out.append(EscortPool.chooser(EscortPool.row_for(rule, int(v))))
	return out


## OP1 Homecoming: la guerra non dichiarata (fascicolo due giocatori pp.3-4).
func test_homecoming() -> void:
	_begin("Op1 Homecoming - la guerra che puo' scoppiare")
	var graph := MapGraph.load_default()
	var sc := Scenario.load_by_id("Op1 Homecoming")
	var st := _op1(graph, sc)
	true_(Homecoming.active(st), "Op1 e' riconosciuto")
	false_(Homecoming.at_war(st), "e comincia in pace")
	false_(Homecoming.active(_fresh(graph, "Op2 First Test")), "Op2 non e' Op1")
	true_(Homecoming.action_refusal(st, "AIR_STRIKE") != "", "in pace niente Attacco Aereo")
	eq(Homecoming.action_refusal(st, "ENGAGE"), "", "l'Ingaggio si puo' dichiarare")
	eq(Homecoming.action_refusal(_fresh(graph, "Op2 First Test"), "AIR_STRIKE"), "",
		"negli altri scenari la regola non c'e'")

	# la Verifica Meteo: 1 = guerra
	st.rng.push_forced([3])
	Initiative.weather_check(st)
	false_(Homecoming.at_war(st), "Verifica Meteo 3: ancora pace")
	st.rng.push_forced([1])
	Initiative.weather_check(st)
	true_(Homecoming.at_war(st), "Verifica Meteo 1: guerra")
	eq(Homecoming.action_refusal(st, "AIR_STRIKE"), "", "in guerra l'Attacco Aereo torna")
	eq(Homecoming.take_news(st).size(), 1, "e il registro lo viene a sapere")
	eq(Homecoming.take_news(st).size(), 0, "una volta sola")
	var bremen: TaskForce = null
	var graf_spee: TaskForce = null
	for tf in st.task_forces:
		if Homecoming.has_bremen(tf):
			bremen = tf
		elif tf.side == TaskForce.Side.KRIEGSMARINE:
			graf_spee = tf
	true_(Homecoming.before_battle(st, graf_spee), "in guerra le Battaglie si combattono")

	# Caso 1: l'Ingaggio che aprirebbe una Battaglia
	var peace := _op1(graph, sc)
	var spee: TaskForce = null
	var liner: TaskForce = null
	for tf in peace.task_forces:
		if Homecoming.has_bremen(tf):
			liner = tf
		elif tf.side == TaskForce.Side.KRIEGSMARINE:
			spee = tf
	peace.rng.push_forced([4])
	false_(Homecoming.before_battle(peace, spee), "Caso 1 con 4: il risultato e' ignorato")
	false_(Homecoming.at_war(peace), "e resta la pace")
	false_(SoloAI.enforce_scenario_end(peace), "lo scenario continua")
	peace.rng.push_forced([1])
	true_(Homecoming.before_battle(peace, spee), "Caso 1 con 1: la Battaglia si combatte")
	true_(Homecoming.at_war(peace), "perche' la guerra e' dichiarata")
	false_(SoloAI.enforce_scenario_end(peace), "ma il Caso 1 non chiude lo scenario")

	# il Bremen bersaglio: catturato, fine
	var hunt := _op1(graph, sc)
	var prey: TaskForce = null
	for tf in hunt.task_forces:
		if Homecoming.has_bremen(tf):
			prey = tf
	var rolls := hunt.rng.log.size()
	false_(Homecoming.before_battle(hunt, prey), "col Bremen bersaglio non c'e' Battaglia")
	eq(hunt.rng.log.size(), rolls, "e non si tira nessun dado")
	true_(SoloAI.enforce_scenario_end(hunt), "lo scenario finisce")
	eq(String(hunt.solo_counters["op1_winner"]), "ROYAL_NAVY", "vince il britannico")
	true_(hunt.solo_end_reason.contains("catturato"), "e la ragione lo dice")

	# Caso 2: Ingaggio britannico davanti a un porto tedesco o a Murmansk
	var kiel := graph.port_hex("Kiel")
	var calm := _op1(graph, sc)
	calm.rng.push_forced([3])
	Homecoming.on_engage_declared(calm, TaskForce.Side.ROYAL_NAVY, kiel)
	true_(bool(calm.solo_counters.get("op1_british_engaged", false)),
		"l'Ingaggio britannico e' annotato")
	false_(SoloAI.enforce_scenario_end(calm), "Caso 2 con 3: nessun incidente")
	var incident := _op1(graph, sc)
	incident.rng.push_forced([1])
	Homecoming.on_engage_declared(incident, TaskForce.Side.ROYAL_NAVY, kiel)
	true_(SoloAI.enforce_scenario_end(incident), "Caso 2 con 1: lo scenario finisce")
	eq(String(incident.solo_counters["op1_winner"]), "KRIEGSMARINE", "e vince il tedesco")
	var german := _op1(graph, sc)
	var before := german.rng.log.size()
	Homecoming.on_engage_declared(german, TaskForce.Side.KRIEGSMARINE, kiel)
	eq(german.rng.log.size(), before, "un Ingaggio TEDESCO davanti a Kiel non tira niente")
	var open_sea := _op1(graph, sc)
	before = open_sea.rng.log.size()
	Homecoming.on_engage_declared(open_sea, TaskForce.Side.ROYAL_NAVY, Vector2i(12, -3))
	eq(open_sea.rng.log.size(), before, "in mare aperto il Caso 2 non c'entra")

	# il Bremen a casa
	var home := _op1(graph, sc)
	_complete_bremen(home, "Kiel")
	true_(SoloAI.enforce_scenario_end(home), "il Bremen Completa a Kiel: fine")
	eq(String(home.solo_counters["op1_winner"]), "KRIEGSMARINE", "vince il tedesco")
	var hurt := _op1(graph, sc)
	_complete_bremen(hurt, "Wilhelmshaven")
	for tf in hurt.task_forces:
		if tf.side == TaskForce.Side.KRIEGSMARINE and not Homecoming.has_bremen(tf):
			tf.ships[0].apply_damage()
	true_(SoloAI.enforce_scenario_end(hurt), "a casa, ma con una nave tedesca Danneggiata")
	eq(String(hurt.solo_counters["op1_winner"]), "ROYAL_NAVY",
		"vince il britannico qualunque sia la sorte del Bremen")
	var elsewhere := _op1(graph, sc)
	_complete_bremen(elsewhere, "Bergen")
	false_(SoloAI.enforce_scenario_end(elsewhere), "Bergen non e' uno dei tre porti")

	# Murmansk: la confisca
	var seized := _op1(graph, sc)
	seized.solo_counters["op1_british_engaged"] = true
	_complete_bremen(seized, "Murmansk")
	seized.rng.push_forced([2])
	true_(SoloAI.enforce_scenario_end(seized), "Murmansk in pace: si tira e finisce")
	eq(String(seized.solo_counters["op1_winner"]), "",
		"2 -1 per l'Ingaggio britannico = 1: confiscato, il tedesco non vince")
	true_(seized.solo_end_reason.contains("CONFISCATO"), "e la ragione lo dice")
	var refuel := _op1(graph, sc)
	_complete_bremen(refuel, "Murmansk")
	refuel.rng.push_forced([2])
	SoloAI.enforce_scenario_end(refuel)
	eq(String(refuel.solo_counters["op1_winner"]), "KRIEGSMARINE",
		"senza Ingaggi britannici lo stesso 2 lo lascia rifornire")
	var wartime := _op1(graph, sc)
	wartime.solo_counters["op1_war"] = true
	_complete_bremen(wartime, "Murmansk")
	before = wartime.rng.log.size()
	SoloAI.enforce_scenario_end(wartime)
	eq(wartime.rng.log.size(), before, "in guerra a Murmansk non si tira")
	eq(String(wartime.solo_counters["op1_winner"]), "KRIEGSMARINE", "e vince il tedesco")

	# Bremen da solo
	var both := _op1(graph, sc)
	var a: TaskForce = null
	var b: TaskForce = null
	for tf in both.task_forces:
		if Homecoming.has_bremen(tf):
			a = tf
		elif tf.side == TaskForce.Side.KRIEGSMARINE:
			b = tf
	b.trajectory.become_station(a.trajectory.station_hex)
	true_(Reorganize.merge_refusal(a, b).contains("Bremen"),
		"il Bremen non si unisce a un'altra Task Force")

	# guerra ed esito sono nel salvataggio
	var saved := GameState.new(graph, 1)
	saved.apply_dict(JSON.parse_string(JSON.stringify(hunt.to_dict())))
	true_(saved.solo_ended and String(saved.solo_counters["op1_winner"]) == "ROYAL_NAVY",
		"l'esito sopravvive al salvataggio")

	# una partita intera chiude per regole sue
	var full := DuelRunner.new()
	full.load_scenario("Op1 Homecoming", 20261225)
	var out := full.run(300)
	eq(String(out["stop"]), "fine", "Homecoming giocato da solo arriva alla sua fine (%s)"
		% String(out["stopped"]))


func _fresh(graph: MapGraph, id: String) -> GameState:
	var st := GameState.new(graph, 9)
	st.apply_dict(Scenario.load_by_id(id).to_state_dict())
	return st


func _op1(graph: MapGraph, sc: Scenario) -> GameState:
	var st := GameState.new(graph, 9)
	st.apply_dict(sc.to_state_dict())
	return st


func _complete_bremen(st: GameState, port: String) -> void:
	for tf in st.task_forces:
		if Homecoming.has_bremen(tf):
			tf.completed = true
			tf.completed_port = port
