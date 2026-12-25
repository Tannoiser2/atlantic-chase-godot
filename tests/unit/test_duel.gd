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
		"Op1 resta un buco dichiarato: cattura e Provocazione non ci sono")

	# la partita NON finisce al primo turno, e finisce quando il tedesco esce
	var r := DuelRunner.new()
	r.load_scenario("Op5 Rheinubung", 4)
	false_(SoloAI.enforce_scenario_end(r.state), "all'inizio non e' finita")
	for tf in r.state.forces_of(TaskForce.Side.KRIEGSMARINE):
		tf.completed = true
	true_(r.state.forces_of(TaskForce.Side.KRIEGSMARINE).is_empty(),
		"una Task Force Completata non e' piu' in gioco")
	true_(SoloAI.enforce_scenario_end(r.state), "tutte Completate: finisce")
	true_(r.state.solo_end_reason.contains("p.20"), "e la ragione cita la pagina")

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
	eq(in_boxes, 19, "diciannove Task Force partono in una Casella Porto")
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
	true_(Endgame.restricted(st, op2.rules()), "Op2 p.8: a DUE Convogli scatta")
	false_(Endgame.restricted(st, op4.rules()), "Op4 p.16: a due non ancora")
	st.convoys_completed = 3
	true_(Endgame.restricted(st, op4.rules()), "Op4: a tre si'")
	ne(Endgame.action_refusal(st, op4.rules(), TaskForce.Side.KRIEGSMARINE, "ENGAGE"),
		"", "da li' il tedesco non Ingaggia piu'")
	eq(Endgame.action_refusal(st, op4.rules(), TaskForce.Side.ROYAL_NAVY, "ENGAGE"),
		"", "il britannico si'")
