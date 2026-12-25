class_name SoloAI
extends RefCounted

## Policy digitale per l'avversario immaginario.
##
## Le tabelle del fascicolo restano la fonte delle regole: scelgono il codice
## dell'azione. Questa classe decide invece le scelte che, nel gioco fisico,
## toccherebbero al giocatore che muove l'avversario immaginario: quale TF
## usare, verso quale obiettivo tracciare, e quando dichiarare un'azione gia'
## legalmente disponibile. Non pretende di essere una regola GMT: e' una policy
## esplicita, deterministica e testabile.

const ROUTE_STEP_LIMIT := Trajectory.MAX_SEGMENTS

const UK_TYPE_POOLS := {
	# Le BB britanniche LENTE, senza Nelson ne' Rodney: e' il vincolo che N2
	# (p.23) e N3 (p.27) stampano tutte e due, "a BB must be slow (not the
	# Rodney or Nelson)". Le veloci - King George V, Prince of Wales, Duke of
	# York - non entrano da questa porta.
	"BB": ["Valiant", "Warspite", "Malaya", "Ramilles", "Resolution",
		"Royal Oak"],
	"BC": ["Hood", "Renown", "Repulse"],
	"CA": ["Belfast", "Berwick", "Birmingham", "Cornwall", "Cumberland",
		"Devonshire", "Dorsetshire", "Exeter", "London", "Norfolk", "Sheffield",
		"Suffolk"],
	"CL": ["Achilles", "Ajax", "Arethusa", "Aurora", "Galatea", "Hermione",
		"Naiad", "Neptune"],
	"DD": ["DD Squadron"],
}

const GE_TYPE_POOLS := {
	"BC": ["Scharnhorst", "Gneisenau"],
	"PB": ["Graf Spee", "Lutzow", "Scheer"],
	"CA": ["Hipper", "Preugen"],
	"AC": ["Orion", "Widder"],
	"CL": ["Karlsruhe", "Koln", "Konigsberg", "Leipzig", "Nurnburg"],
	"CONVOY": ["Convoy x2"],
	"BB": ["Bismarck", "Tirpitz"],
	"DD": ["DD Squadron"],
	"CV": ["Grzeppelin"],
}


static func execute_code(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	var out := _empty("Solitario AI: nessuna decisione.")
	var raw := code.strip_edges()
	var normalized := _normalize_code(code)
	if state.scenario_name.begins_with("N1"):
		return _n1(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("N2"):
		return _n2(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("N3"):
		return _n3(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("N4"):
		return _n4(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("N5"):
		return _n5(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("N6"):
		return _n6(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("B1"):
		return _b1(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("B3"):
		return _b3(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("A2"):
		return _a2(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("A1"):
		return _a1(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("BL1"):
		return _bl1(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("BL2"):
		return _bl2(normalized, state, graph, engine, port_control, side)
	if state.scenario_name.begins_with("BL3"):
		return _bl3(normalized, state, graph, engine, port_control, side)
	match normalized:
		"A":
			out = _air_or_attack(state, graph, engine, side)
		"C":
			out = _completion_or_route(state, graph, engine, port_control, side)
		"CONV":
			out = _completion_or_route(state, graph, engine, port_control, side)
		"T":
			out = _trajectory_move(state, graph, side)
		"X":
			out = _decisive_attack(state, graph, engine, side, raw)
		"E":
			out = _empty("Solitario AI: risultato Fine; verifica le condizioni di fine scenario e torna al giocatore.")
			out["pass_initiative"] = true
		_:
			out["log"].append("Solitario AI: il codice '%s' non ha ancora una policy automatica." % code)
			out["pass_initiative"] = true
	return out


## Condizioni di fine stampate, verificate dopo qualunque cambiamento di stato.
## I risultati delle Tabelle Azioni aggiungono condizioni proprie, ma non
## sostituiscono quelle scritte nel riquadro "The End" di ciascuno scenario.
##
## Non sono scritte qui: stanno in `core/data/victory/<scenario>.json`, sotto
## `end_conditions`, insieme al testo inglese e alla pagina da cui vengono.
## Erano due rami di codice - uno per BL1, uno per BL2 - e gli altri tredici
## scenari semplicemente non finivano mai; con quindici rami sarebbe stato
## peggio. Il fascicolo usa poche forme ricorrenti, e quelle sono le uniche che
## l'interprete conosce: una forma nuova deve fallire in modo visibile, non
## essere approssimata a quella che le somiglia di piu'.
static func enforce_scenario_end(state: GameState) -> bool:
	if state.solo_ended:
		return false
	# Op1 finisce per regole sue (cattura, confisca, Provocazione): p.4.
	if Homecoming.check_end(state):
		return true
	var conditions: Dictionary = state.solo_end_conditions
	for rule_v: Variant in conditions.get("any", []):
		var rule: Dictionary = rule_v
		if not _end_rule_met(state, rule):
			continue
		state.solo_ended = true
		state.solo_end_reason = String(rule.get("reason", "Condizione di fine raggiunta."))
		return true
	return false


## Una regola e' soddisfatta solo se lo sono TUTTE le sue condizioni: il
## fascicolo scrive "two or fewer Rendezvous markers remain AND the Germans
## have no Task Forces in play", e le due cose valgono insieme. Le alternative
## stanno invece in voci separate di `any`.
static func _end_rule_met(state: GameState, rule: Dictionary) -> bool:
	var all: Array = rule.get("all", [])
	if all.is_empty():
		return false
	for cond_v: Variant in all:
		if not _end_condition_met(state, cond_v):
			return false
	return true


static func _end_condition_met(state: GameState, cond: Dictionary) -> bool:
	var value := int(cond.get("value", 0))
	match String(cond.get("kind", "")):
		"rendezvous_at_most":
			return state.active_rendezvous_count() <= value
		"no_task_forces":
			return state.forces_of(_side_from_name(String(cond.get("side", "")))).is_empty()
		"convoys_completed_total":
			return state.convoys_completed >= value
		"convoys_completed_by":
			return state.convoys_completed_for(
				_side_from_name(String(cond.get("side", "")))) >= value
		"ships_sunk_total":
			return state.sunk_count(TaskForce.Side.KRIEGSMARINE) \
				+ state.sunk_count(TaskForce.Side.ROYAL_NAVY) >= value
		"no_convoys_in_play":
			# N1 p.17: "the British have no Convoys in play (they have Completed
			# in Scapa Flow or been destroyed)". La parentesi non aggiunge una
			# condizione, spiega le due strade per cui un Convoglio esce di
			# scena: conta solo che non ce ne sia piu' nessuno sulla mappa.
			for tf in state.task_forces:
				if tf.side != _side_from_name(String(cond.get("side", ""))):
					continue
				if tf.completed:
					continue
				if _has_convoy(tf):
					return false
			return true
		"convoys_or_unidentified_resolved":
			# BL3 p.12: "two Convoys and/or Unidentified TFs have Completed or
			# been destroyed". Sono due categorie contate INSIEME, e sia il
			# Completamento sia la distruzione fanno punteggio: non basta
			# contare i Convogli Completati.
			var side2 := _side_from_name(String(cond.get("side", "")))
			var n := 0
			for tf in state.task_forces:
				if tf.side != side2 or not tf.completed:
					continue
				if tf.unidentified or _has_convoy(tf) \
						or tf.completed_ships.any(func(x: String) -> bool:
							return x.begins_with("Convoy")):
					n += 1
			for loss_v: Variant in state.casualties:
				var loss: Dictionary = loss_v
				if int(loss.get("side", -1)) != side2:
					continue
				if int(loss.get("convoys", 0)) > 0 \
						or bool(loss.get("unidentified", false)):
					n += 1
			return n >= value
		"completions_at_ports":
			# Op3 p.12: "the Germans perform three successful Completion
			# actions in Norway". Si contano le AZIONI di Completamento, cioe'
			# le Task Force uscite di scena in uno dei porti elencati; i porti
			# stanno nel dato, non qui.
			var at_side := _side_from_name(String(cond.get("side", "")))
			var ports: Array = cond.get("ports", [])
			var done := 0
			for tf in state.task_forces:
				if tf.side == at_side and tf.completed \
						and ports.has(tf.completed_port):
					done += 1
			return done >= value
		"any_force_lost_or_completed":
			# A2 p.63 scrive "no Task Forces in play (they are sunk or
			# Completed)": la parentesi non e' un commento, distingue "non ne
			# ha piu'" da "non ne ha ancora". Senza, A2 finirebbe al turno zero,
			# perche' il tedesco le sue navi le compra coi VP prima di agire.
			var side := _side_from_name(String(cond.get("side", "")))
			if state.sunk_count(side) > 0:
				return true
			for tf in state.task_forces:
				if tf.side == side and tf.completed:
					return true
			for loss_v: Variant in state.casualties:
				if int((loss_v as Dictionary).get("side", -1)) == side:
					return true
			return false
	# Una condizione che l'interprete non conosce NON viene ignorata in
	# silenzio: rende la regola non soddisfatta, cosi' lo scenario non finisce
	# per caso e il difetto si vede come una partita che non termina.
	return false


static func _side_from_name(name: String) -> int:
	return TaskForce.Side.ROYAL_NAVY if name == "ROYAL_NAVY" \
		else TaskForce.Side.KRIEGSMARINE


## Continua una sequenza stampata che richiede piu' azioni senza tirare di
## nuovo la Tabella. Ogni singola azione passa comunque dal normale flusso di
## Iniziativa nella UI prima che questa funzione venga richiamata.
static func continue_follow_up(previous: Dictionary, state: GameState,
		graph: MapGraph, engine: ActionEngine, port_control: Dictionary,
		side: int) -> Dictionary:
	var follow: Dictionary = previous.get("follow_up", {})
	var active: TaskForce = previous.get("active", null)
	if follow.is_empty() or active == null or active.completed:
		return _empty("Solitario AI: nessuna continuazione disponibile.")
	match String(follow.get("kind", "")):
		"attack":
			var target: TaskForce = state.task_force(int(follow.get("target_id", -1)))
			return _attack_or_route_selected(state, graph, engine, active, target,
				String(follow.get("note", "Solitario AI: continua la caccia")))
		"completion":
			return _attempt_completion_at_port(graph, port_control, active,
				String(follow.get("port_name", "")),
				String(follow.get("note", "Solitario AI: continua verso il porto")))
		"n2_norway":
			# N2 pp.22-23: dopo la rotta verso Andalsnes o Bud si tenta il
			# Completamento in Norvegia, e non si traccia una seconda Traiettoria.
			return _n2_norway_completion(state, graph, active,
				follow.get("hex", Vector2i.MAX), String(follow.get("place", "")),
				String(follow.get("note", "Solitario AI N2")))
		"n3_b_step2":
			# N3 p.26: il passo 2 della 'B' arriva dopo la Traiettoria e NON puo'
			# tracciarne un'altra. Sceglie fra Battaglia, Completamento a Bergen
			# e Passare, sulla rotta appena costruita.
			return _n3_b_step2(state, graph, engine, port_control, side, active)
		_:
			return _empty("Solitario AI: continuazione non riconosciuta.")


static func apply_table_result(table_id: String, result: Dictionary,
		state: GameState, graph: MapGraph, engine: ActionEngine,
		port_control: Dictionary, side: int, subject: TaskForce = null) -> Dictionary:
	if state.scenario_name.begins_with("BL1"):
		return _bl1_table_result(table_id, result, state, graph, engine,
			port_control, side, subject)
	if state.scenario_name.begins_with("BL2"):
		return _bl2_table_result(table_id, result, state, subject)
	if state.scenario_name.begins_with("BL3") and table_id == "identify":
		return _bl3_identify(state, subject, String(result.get("code", "")))
	# Tutti gli altri: tredici scenari stampano una tabella di identificazione e
	# solo tre erano collegati. Negli altri dieci la tabella TIRAVA, il registro
	# scriveva perfino la composizione uscita, e poi la Task Force restava
	# ignota e la Battaglia non si apriva. In una partita a B3 e' successo
	# quindici volte: Schermaglie, Battaglie e perfino una Sorpresa, tutte
	# buttate via.
	if table_id == "identify":
		return _identify_generic(state, subject, String(result.get("code", "")))
	var out := _empty("Solitario AI: la tabella '%s' e' trascritta ma non ha ancora effetti automatici." % table_id)
	out["pass_initiative"] = false
	return out


## Il segnalino Informazioni che si piazza UNA VOLTA per scenario.
##
## Due scenari lo stampano, ed e' la stessa facolta' con le parti scambiate:
## il **B-Dienst** tedesco di BL1 (p.5) - "When the Germans have Initiative,
## you may attach an Intel marker to a British Trajectory segment... only once
## during the scenario" - e il **Bletchley Park** britannico di A1 (p.59), che
## dice la stessa cosa a parti invertite. Erano due regole da scrivere due
## volte; adesso la parte variabile - chi puo' usarla e come si chiama - sta
## nel dato di scenario, sotto `intel_marker_once`.
##
## E' una facolta' del GIOCATORE, non una procedura del bot: qui c'e' solo la
## regola, mentre la scelta del segmento resta a chi gioca.
static func intel_marker_label(state: GameState) -> String:
	return String(state.solo_intel_marker_once.get("label", "Segnalino Informazioni"))


static func intel_marker_side(state: GameState) -> int:
	var name := String(state.solo_intel_marker_once.get("side", ""))
	return TaskForce.Side.ROYAL_NAVY if name == "ROYAL_NAVY" \
		else TaskForce.Side.KRIEGSMARINE


static func intel_marker_available(state: GameState) -> bool:
	if state.solo_intel_marker_once.is_empty():
		return false
	return state.initiative == intel_marker_side(state) \
		and not bool(state.solo_counters.get("intel_marker_once_used", false))


## Le Traiettorie AVVERSARIE su cui puo' agire adesso: solo Traiettorie (non
## Stazioni) e solo segmenti che non hanno gia' Informazioni.
static func intel_marker_targets(state: GameState) -> Array[TaskForce]:
	var out: Array[TaskForce] = []
	if not intel_marker_available(state):
		return out
	for tf in state.forces_of(1 - intel_marker_side(state)):
		if tf.trajectory.is_station():
			continue
		for i in tf.trajectory.segments.size():
			if not bool((tf.trajectory.segments[i] as Dictionary)["info"]):
				out.append(tf)
				break
	return out


## Applica il segnalino a un segmento. Ritorna { ok, error, log }.
static func intel_marker_apply(state: GameState, tf: TaskForce,
		h: Vector2i) -> Dictionary:
	var out := _empty("")
	var label := intel_marker_label(state)
	if not intel_marker_available(state):
		out["log"].append("%s: non disponibile (serve l'Iniziativa della propria parte, e si usa una volta sola)." % label)
		return out
	if tf == null or tf.side != 1 - intel_marker_side(state) \
			or tf.trajectory.is_station():
		out["log"].append("%s: il bersaglio deve essere una Traiettoria avversaria." % label)
		return out
	for i in tf.trajectory.segments.size():
		var seg: Dictionary = tf.trajectory.segments[i]
		if seg["hex"] != h:
			continue
		if bool(seg["info"]):
			out["log"].append("%s: quel segmento ha gia' un segnalino Informazioni." % label)
			return out
		tf.trajectory.set_info(i, true)
		state.solo_counters["intel_marker_once_used"] = true
		out["ok"] = true
		out["active"] = tf
		out["target_hex"] = h
		out["turn_kind"] = "intel_marker"
		out["log"].append(("%s: segnalino Informazioni sul segmento %s di %s. "
			+ "Si usa una volta sola per scenario.") % [label, str(h), tf.display_name()])
		return out
	out["log"].append("%s: %s non ha un segmento in %s." % [label, tf.display_name(), str(h)])
	return out


## BL1 p.8: "Before Debriefing, if a German TF Completed in Murmansk, roll a
## die and apply the result". Il tiro va fatto una volta sola, alla fine, e
## finora non lo faceva nessuno: la tabella c'era ma restava da leggere a mano.
static func bl1_murmansk_pending(state: GameState) -> bool:
	if not state.scenario_name.begins_with("BL1"):
		return false
	if bool(state.solo_counters.get("bl1_murmansk_rolled", false)):
		return false
	for tf in state.task_forces:
		if tf.side == TaskForce.Side.KRIEGSMARINE and tf.completed \
				and tf.completed_port == "Murmansk":
			return true
	return false


## Esegue il tiro e ne applica l'effetto. Ritorna { ok, roll, log }; `roll` e'
## il risultato di `SoloTable.roll_and_read`, cosi' il registro puo' mostrare
## dado, modificatore e casella come per ogni altra tabella.
static func bl1_murmansk_check(state: GameState, table: SoloTable) -> Dictionary:
	if table == null:
		return _empty("BL1: manca la tabella Murmansk; il controllo resta da fare a mano.")
	# "Modifier: -1 if 2 or more Convoys are destroyed". Il fascicolo non
	# distingue la parte: si contano i Convogli distrutti sul tabellone.
	var destroyed := state.sunk_count(TaskForce.Side.ROYAL_NAVY, true) \
		+ state.sunk_count(TaskForce.Side.KRIEGSMARINE, true)
	var mods: Array = []
	if destroyed >= 2:
		mods.append("due o piu' Convogli distrutti")
	var roll := table.roll_and_read(state.rng, 0, mods)
	state.solo_counters["bl1_murmansk_rolled"] = true
	var out := _bl1_murmansk(String(roll.get("code", "")), state)
	out["roll"] = roll
	if destroyed >= 2:
		out["log"].append("Modificatore -1: %d Convogli distrutti." % destroyed)
	return out


## BL1 p.6: il Controllo Rifornimento e' obbligatorio quando il tedesco ha
## l'Iniziativa e una sua Stazione occupa un esagono con un RV attivo.
static func bl1_fueling_candidates(state: GameState) -> Array[TaskForce]:
	var out: Array[TaskForce] = []
	if not state.scenario_name.begins_with("BL1") \
			or state.initiative != TaskForce.Side.KRIEGSMARINE:
		return out
	for tf in state.forces_of(TaskForce.Side.KRIEGSMARINE):
		if tf.trajectory.is_station() \
				and not bool(tf.solo_flags.get("bl1_no_more_fueling", false)) \
				and not state.rendezvous_at(tf.trajectory.station_hex).is_empty():
			out.append(tf)
	return out


## Condizioni che lo stato digitale puo' provare senza chiedere al giocatore.
## Ritorna anche le condizioni non modellate: il registro deve distinguere
## chiaramente "non applicabile" da "l'app non possiede ancora quel dato".
static func automatic_modifiers(table: SoloTable, state: GameState,
		imaginary_side: int) -> Dictionary:
	var active: Array[String] = []
	var explanations: Array[String] = []
	var unresolved: Array[String] = []
	for modifier in table.modifiers:
		var label := String(modifier["label"])
		var lower := label.to_lower()
		var side := TaskForce.Side.ROYAL_NAVY if lower.contains("britann") \
			else TaskForce.Side.KRIEGSMARINE
		var count := 0
		if lower.contains("danneggiat"):
			for tf in state.forces_of(side):
				for ship in tf.afloat_ships():
					if ship.damaged and (not lower.contains("non convoglio o dd") \
						or (ship.kind != Ship.Kind.CONVOY and ship.type_code != "DD")):
						count += 1
		if lower.contains("affondat") or lower.contains("distrutt"):
			var sunk := state.sunk_count(side, lower.contains("convogli distrutti") \
				or lower.contains("convoglio distrutto"))
			count = maxi(count, sunk)
		if lower.contains("nessun convoglio ha completato"):
			count = 1 if state.convoys_completed == 0 else 0
		if lower.contains("convoglio in gioco") and lower.contains("disperso"):
			for tf in state.task_forces:
				for ship in tf.afloat_ships():
					if ship.kind == Ship.Kind.CONVOY and ship.dispersed:
						count += 1
		if lower.contains("due o piu' convogli distrutti"):
			count = 1 if state.sunk_count(1 - imaginary_side, true) >= 2 else 0
		# BL2 stampa una sola condizione OR: il -1 si applica una volta, non
		# una volta per ciascuna nave che rende vera la condizione.
		if state.scenario_name.begins_with("BL2") \
				and table.id == "actions_late" and count > 0:
			count = 1
		# "each Aggressive Reaction". Non e' piu' un buco: quali risultati della
		# Reazione Norvegese siano Aggressivi lo dice il dato, che li marca uno
		# per uno, e `Norway.apply_reaction` li conta man mano. Prima il
		# registro dichiarava "modificatore non applicato" a OGNI tiro della
		# partita, anche quando la risposta era semplicemente zero.
		if lower.contains("reazione aggressiva"):
			count = int(state.solo_counters.get("aggressive_reactions", 0))
			for i in count:
				active.append(label)
			if count > 0:
				explanations.append("%s x%d (%+d)" % [label, count,
					int(modifier["value"]) * count])
			continue
		# Basi Aeree e Mine: la pedina c'e', quindi il conto si fa. Erano
		# dichiarate quando non esisteva ne' l'una ne' l'altra, e sono rimaste
		# dichiarate dopo. "in Norvegia" restringe: la pagina distingue fra
		# "sulla mappa" (N5) e "in Norvegia" (N6), e non e' la stessa cosa.
		if lower.contains("base aerea"):
			# "each German air base ON MAP" (N5, p.33) contro "ogni SEGNALINO
			# Base Aerea tedesca in Norvegia" (N6, p.39): la prima comprende
			# anche quelle stampate, la seconda no. Oggi il numero e' lo stesso
			# - il Mare di Norvegia, dove si gioca N5, non ne ha nessuna
			# stampata, e la Mappa Operazionale non ha basi tedesche stampate -
			# ma le due frasi non dicono la stessa cosa, e il codice le
			# distingue perche' il dato potrebbe cambiare.
			var bases: Array[Dictionary] = []
			if lower.contains("segnalino"):
				bases = AirBase.of_side(state, side)
			else:
				bases = AirBase.sources_for(state, state.graph, side)
			for m in bases:
				if lower.contains("norvegia") \
						and not Norway.is_norway_hex(state.graph, AirBase.hex_of(m)):
					continue
				count += 1
			for i in count:
				active.append(label)
			if count > 0:
				explanations.append("%s x%d (%+d)" % [label, count,
					int(modifier["value"]) * count])
			continue
		if lower.contains("mine"):
			# N2 p.23, letta a 300 dpi: "each Mines stealth force in play",
			# senza nazionalita'. Si contano tutte.
			for f in state.stealth_forces:
				if int(f.get("kind", -1)) == Stealth.Kind.MINES:
					count += 1
			for i in count:
				active.append(label)
			if count > 0:
				explanations.append("%s x%d (%+d)" % [label, count,
					int(modifier["value"]) * count])
			continue
		if lower.contains("puo' essere intercettata"):
			unresolved.append(label)
			continue
		for i in count:
			active.append(label)
		if count > 0:
			explanations.append("%s x%d (%+d)" % [label, count,
				int(modifier["value"]) * count])
	return {"active": active, "explanations": explanations,
		"unresolved": unresolved}


static func _bl1_table_result(table_id: String, result: Dictionary,
		state: GameState, graph: MapGraph, engine: ActionEngine,
		port_control: Dictionary, side: int, subject: TaskForce) -> Dictionary:
	var code := String(result.get("code", ""))
	match table_id:
		"identify":
			return _identify_unidentified_tf(state, subject, code,
				"Solitario AI BL1: Identificazione britannica")
		"murmansk":
			return _bl1_murmansk(code, state)
		"fueling":
			return _bl1_fueling(code, state, graph, engine, port_control, subject)
	return _empty("Solitario AI BL1: tabella '%s' non applicabile automaticamente." % table_id)


static func _bl2_table_result(table_id: String, result: Dictionary,
		state: GameState, subject: TaskForce) -> Dictionary:
	var code := String(result.get("code", ""))
	match table_id:
		"identify":
			return _bl2_identify(state, subject, code)
		"incident":
			var out := _empty("")
			out["ok"] = true
			match code:
				"backlash":
					state.add_vp(TaskForce.Side.ROYAL_NAVY, -2.0,
						"BL2 Contraccolpo Politico")
					out["log"].append("Solitario AI BL2: Contraccolpo Politico, -2 VP britannici.")
				"airbase":
					out["log"].append("Solitario AI BL2: la tabella piazza una Base Aerea tedesca a Trondheim; la pedina Base Aerea non e' ancora modellata e l'effetto resta dichiarato.")
				_:
					out["log"].append("Solitario AI BL2: Incidente Internazionale senza effetto negativo.")
			return out
	return _empty("Solitario AI BL2: tabella '%s' non applicabile automaticamente." % table_id)


## Le regole solitarie impongono di identificare immediatamente una TF ignota
## quando le sue navi devono passare alla Mappa di Battaglia. Il tiro e la sua
## applicazione restano qui, nel core, cosi' il flusso non dipende dalla UI.
static func identify_for_battle(opponent: SoloOpponent, state: GameState,
		graph: MapGraph, engine: ActionEngine, port_control: Dictionary,
		tf: TaskForce) -> Dictionary:
	if tf == null or not tf.unidentified:
		return {"ok": true, "needed": false, "roll": {},
			"log": [] as Array[String]}
	if opponent == null:
		return _empty("Identificazione automatica impossibile: modo solitario non caricato.")
	var roll := opponent.identify(state.rng, tf)
	if not bool(roll.get("ok", false)):
		var failed := _empty("Identificazione automatica impossibile: %s"
			% String(roll.get("error", "tabella non disponibile")))
		failed["needed"] = true
		failed["roll"] = roll
		return failed
	var applied := apply_table_result("identify", roll, state, graph, engine,
		port_control, tf.side, tf)
	applied["needed"] = true
	applied["roll"] = roll
	return applied


## BL2 p.9: la Home Fleet parte adiacente a qualunque porto controllato dal
## britannico eccetto Scapa Flow e Methil. Le acque norvegesi sono neutrali,
## quindi i loro porti non entrano nell'elenco tramite port_control.
static func bl2_home_fleet_station_hexes(graph: MapGraph,
		port_control: Dictionary) -> Array[Vector2i]:
	var port_hexes := {}
	for port_v: Variant in graph.ports.values():
		for h_v: Variant in (port_v as Dictionary).get("hexes", []):
			port_hexes[h_v] = true
	var legal: Array[Vector2i] = []
	for pname_v: Variant in graph.ports.keys():
		var pname := String(pname_v)
		if pname == "Scapa Flow" or pname == "Methil":
			continue
		var port: Dictionary = graph.ports[pname]
		if Completion.control_of(port, port_control) != "ROYAL_NAVY":
			continue
		for port_hex_v: Variant in port.get("hexes", []):
			for h in graph.adjacent_hexes(port_hex_v as Vector2i):
				if not port_hexes.has(h) and not legal.has(h):
					legal.append(h)
	legal.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.x < b.x or (a.x == b.x and a.y < b.y))
	return legal


static func bl2_is_neutral_water(rules: Dictionary, h: Vector2i) -> bool:
	for h_v: Variant in rules.get("neutral_waters", []):
		var entry: Dictionary = h_v
		if h == Vector2i(int(entry.get("q", 0)), int(entry.get("r", 0))):
			return true
	return false


## Identificare la TF britannica di BL3 (fascicolo p.14).
##
## La tabella c'era nel dato e non veniva applicata: `apply_table_result`
## smistava solo BL1 e BL2, e per BL3 rispondeva "trascritta ma non ha ancora
## effetti automatici". Chi ci finiva sopra restava con la TF ignota, e la
## Battaglia non si apriva - con una Schermaglia vinta e il diritto stampato a
## una Battaglia Limitata.
##
## Tre cose che la pagina dice e che le altre due tabelle non dicono:
##   - le celle mettono piu' navi su piu' righe, e il dato le separa con "/"
##     oppure con " + " ("CL + Convoglio"): valgono tutte e due;
##   - "A BB result must be either the Nelson or Rodney. If already in play, or
##     if they were in play, select any slow BB." E' l'OPPOSTO di N2 e N3, che
##     escludono proprio quelle due;
##   - "If the British TF is instructed by the Action Table result to Bring to
##     Battle, replace 'Convoy' with a BB." Vale quando a portare in Battaglia
##     e' la procedura britannica, non quando la Battaglia la apre il giocatore
##     tedesco: e' il contrassegno `bl3_bring_to_battle` a distinguerle.
const BL3_BB_FIRST := ["Nelson", "Rodney"]
const UK_CV_POOL := ["Ark Royal", "Victorious", "Furious", "Glorious"]


static func _bl3_identify(state: GameState, tf: TaskForce,
		code: String) -> Dictionary:
	if tf == null or not tf.unidentified:
		return _empty("Solitario AI BL3: nessuna TF britannica non identificata.")
	var specs: Array[String] = []
	for raw_v: Variant in code.replace("+", "/").split("/", false):
		var spec := String(raw_v).strip_edges().to_upper()
		if spec == "":
			continue
		if spec == "CONVOGLIO" or spec == "CONVOY":
			spec = "BB" if bool(tf.solo_flags.get("bl3_bring_to_battle", false)) \
				else "CONVOY"
		specs.append(spec)
	if specs.is_empty():
		return _empty("Solitario AI BL3: codice '%s' non interpretabile." % code)
	var ships: Array[Ship] = []
	var used := _ship_names_in_play(state)
	var notes: Array[String] = []
	for spec in specs:
		var sh := _bl3_ship_for(spec, used)
		if sh == null:
			return _empty(("Solitario AI BL3: nessuna nave britannica disponibile "
				+ "per il tipo %s; composizione non inventata.") % spec)
		ships.append(sh)
		used[sh.name] = true
	if specs.has("CONVOY"):
		notes.append("Il 'Convoglio' resta un Convoglio: la sostituzione con una "
			+ "BB vale solo quando e' la Tabella delle Azioni a ordinare di "
			+ "portare in Battaglia.")
	tf.ships = ships
	tf.unidentified = false
	tf.recompute_speed()
	var out := _empty("Solitario AI BL3: %s identificata come %s."
		% [tf.display_name(), ", ".join(_ship_names(ships))])
	(out["log"] as Array).append_array(notes)
	out["ok"] = true
	out["active"] = tf
	return out


## Una nave per il tipo chiesto, con le preferenze stampate di BL3.
static func _bl3_ship_for(spec: String, used: Dictionary) -> Ship:
	if spec == "CONVOY":
		return ShipRoster.shared().make("Convoy x3")
	if spec == "CV":
		return _make_available_ship_from_names(UK_CV_POOL, used)
	if spec == "BB":
		# "must be either the Nelson or Rodney. If already in play, OR IF THEY
		# WERE IN PLAY, select any slow BB." Le due meta' della condizione sono
		# gia' coperte da `used`: `_ship_names_in_play` scorre TUTTE le Task
		# Force, comprese quelle che hanno Completato e sono uscite di scena.
		var pick := _make_available_ship_from_names(BL3_BB_FIRST, used)
		if pick != null:
			return pick
		return _make_available_ship(spec, used)
	return _make_available_ship(spec, used)


static func _make_available_ship_from_names(names: Array, used: Dictionary) -> Ship:
	for name_v: Variant in names:
		var name := String(name_v)
		if used.has(name):
			continue
		var sh := ShipRoster.shared().make(name)
		if sh != null:
			return sh
	return null


static func _bl2_identify(state: GameState, tf: TaskForce, code: String) -> Dictionary:
	if tf == null or not tf.unidentified:
		return _empty("Solitario AI BL2: nessuna TF tedesca non identificata selezionata.")
	var specs: Array[String] = []
	if code == "Convoglio" and bool(tf.solo_flags.get("bl2_bring_to_battle", false)):
		specs.assign(["PB", "CA"])
	else:
		specs.append("CONVOY" if code == "Convoglio" else code.to_upper())
	var ships: Array[Ship] = []
	var used := _ship_names_in_play(state)
	for raw_spec in specs:
		var spec := _bl2_identification_replacement(state, raw_spec)
		var ship := _make_available_ship_from_pool(spec, GE_TYPE_POOLS, used)
		if ship == null:
			return _empty("Solitario AI BL2: nessuna nave tedesca disponibile per il tipo %s; composizione non inventata." % spec)
		ships.append(ship)
		used[ship.name] = true
		_bl2_record_type(state, spec)
	tf.ships = ships
	tf.unidentified = false
	tf.recompute_speed()
	var out := _empty("Solitario AI BL2: %s identificata come %s."
		% [tf.display_name(), ", ".join(_ship_names(ships))])
	out["ok"] = true
	out["active"] = tf
	return out


static func _identify_unidentified_tf(state: GameState, tf: TaskForce,
		code: String, note: String) -> Dictionary:
	if tf == null:
		return _empty("%s: nessuna TF selezionata." % note)
	if not tf.unidentified:
		return _empty("%s: %s e' gia' identificata." % [note, tf.display_name()])
	var specs := code.split("/", false)
	var ships: Array[Ship] = []
	var used := _ship_names_in_play(state)
	for spec_v in specs:
		var spec := String(spec_v).strip_edges().to_upper()
		var sh := _make_available_ship(spec, used)
		if sh != null:
			ships.append(sh)
			used[sh.name] = true
	if ships.is_empty():
		return _empty("%s: codice '%s' senza nave disponibile nel ruolino." % [note, code])
	tf.ships = ships
	tf.unidentified = false
	tf.recompute_speed()
	var out := _empty("%s: %s rivela %s." % [note, tf.display_name(),
		", ".join(_ship_names(ships))])
	out["ok"] = true
	out["active"] = tf
	return out


## L'identificazione generale, per i dieci scenari che non hanno una regola
## propria stampata.
##
## I codici sono tutti dello stesso genere - tipi separati da "/" - piu' due
## casi a parte: "Convoglio", che non e' un tipo del ruolino, e "F.R.", il
## falso rapporto di B4, che non identifica niente e toglie la Task Force.
## La parte da cui pescare e' quella della TF stessa.
static func _identify_generic(state: GameState, tf: TaskForce,
		code: String) -> Dictionary:
	if tf == null or not tf.unidentified:
		return _empty("Identificazione: nessuna Task Force ignota da identificare.")
	if code.to_upper().begins_with("F.R") or code.to_upper() == "FR":
		# B4 p.57: "F.R.: False report. Remove the Task Force."
		var gone := _empty("Falso rapporto: %s viene tolta dal gioco."
			% tf.display_name())
		state.remove_task_force(tf)
		gone["ok"] = true
		return gone
	var pools: Dictionary = UK_TYPE_POOLS \
		if tf.side == TaskForce.Side.ROYAL_NAVY else GE_TYPE_POOLS
	var ships: Array[Ship] = []
	var used := _ship_names_in_play(state)
	for raw_v: Variant in code.replace("+", "/").split("/", false):
		var spec := String(raw_v).strip_edges().to_upper()
		if spec == "":
			continue
		if spec == "CONVOGLIO":
			spec = "CONVOY"
		var sh := _make_available_ship_from_pool(spec, pools, used)
		if sh == null:
			return _empty(("Identificazione: nessuna nave disponibile per il "
				+ "tipo %s; composizione non inventata.") % spec)
		ships.append(sh)
		used[sh.name] = true
	if ships.is_empty():
		return _empty("Identificazione: codice '%s' non interpretabile." % code)
	tf.ships = ships
	tf.unidentified = false
	tf.recompute_speed()
	var out := _empty("Identificazione: %s rivela %s."
		% [tf.display_name(), ", ".join(_ship_names(ships))])
	out["ok"] = true
	out["active"] = tf
	return out


static func _make_available_ship(type_code: String, used: Dictionary) -> Ship:
	var pool: Array = UK_TYPE_POOLS.get(type_code, [])
	for name_v: Variant in pool:
		var name := String(name_v)
		if used.has(name):
			continue
		var sh := ShipRoster.shared().make(name)
		if sh != null:
			return sh
	return null


static func _ship_names_in_play(state: GameState) -> Dictionary:
	var used := {}
	for tf in state.task_forces:
		for s in tf.ships:
			used[s.name] = true
	return used


static func _ship_names(ships: Array[Ship]) -> Array[String]:
	var out: Array[String] = []
	for s in ships:
		out.append(s.display())
	return out


static func _bl1_murmansk(code: String, state: GameState) -> Dictionary:
	var out := _empty("")
	match code:
		"confisca":
			state.add_vp(TaskForce.Side.KRIEGSMARINE, -3.0, "BL1 Murmansk: confisca")
			out["log"].append("Solitario AI BL1 Murmansk: confisca, -3 VP tedeschi.")
		"incidente":
			state.add_vp(TaskForce.Side.KRIEGSMARINE, -1.0, "BL1 Murmansk: incidente")
			out["log"].append("Solitario AI BL1 Murmansk: Incidente Internazionale, -1 VP tedesco.")
		"salvi":
			out["log"].append("Solitario AI BL1 Murmansk: rifornimento riuscito senza perdita di VP.")
		_:
			out["log"].append("Solitario AI BL1 Murmansk: codice '%s' non riconosciuto." % code)
			return out
	out["ok"] = true
	return out


static func _bl1_fueling(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, tf: TaskForce) -> Dictionary:
	if tf == null:
		return _empty("Solitario AI BL1 Rifornimento: seleziona una TF tedesca.")
	if tf.side != TaskForce.Side.KRIEGSMARINE:
		return _empty("Solitario AI BL1 Rifornimento: %s non e' tedesca." % tf.display_name())
	if not tf.trajectory.is_station():
		return _empty("Solitario AI BL1 Rifornimento: %s non e' una Stazione." % tf.display_name())
	var h := tf.trajectory.station_hex
	if bool(tf.solo_flags.get("bl1_no_more_fueling", false)):
		return _empty("Solitario AI BL1 Rifornimento: %s non puo' effettuare altri Controlli." % tf.display_name())
	if state.rendezvous_at(h).is_empty():
		return _empty("Solitario AI BL1 Rifornimento: nessun marker RV attivo in %s." % str(h))
	var out := _empty("Solitario AI BL1 Rifornimento %s su %s." % [code, tf.display_name()])
	var rv_removed := false
	match code:
		"a":
			rv_removed = state.remove_rendezvous_at(h)
			_repair_one_hit(tf, out)
			tf.solo_flags["bl1_completion_port"] = "South America"
			tf.solo_flags["bl1_no_reorganize"] = true
			tf.solo_flags["bl1_no_more_fueling"] = true
			out["log"].append("Nuovo obiettivo: %s potra' Completare solo in South America." % tf.display_name())
			_bl1_british_in_hex_effect(state, h, tf, out)
		"b":
			rv_removed = state.remove_rendezvous_at(h)
			if _count_convoys_in_play(state, TaskForce.Side.ROYAL_NAVY) < 3:
				var conv := _create_force_at(state, graph, TaskForce.Side.ROYAL_NAVY,
					"Bordeaux", ["Convoy x3"], false)
				var cl := _make_available_ship("CL", _ship_names_in_play(state))
				if cl != null:
					conv.ships.append(cl)
					conv.recompute_speed()
				out["log"].append("News: creata TF Convoglio britannica Bordeaux-Africa.")
				var r := _complete_or_route_to_port(state, graph, port_control, conv,
					"Africa", "Solitario AI BL1 Rifornimento b")
				out["log"].append_array(r.get("log", []))
		"c":
			_move_rv_by_policy(state, graph, h, tf, out)
			if _enemy_in_same_hex(state, tf.side, tf) == null:
				out["initiative"] = "vie"
				out["log"].append("Policy digitale BL1: va tentato Cercare l'Iniziativa.")
			else:
				out["international_incident"] = true
				out["log"].append("Incidente Internazionale: TF britannica nell'esagono.")
		"d":
			rv_removed = state.remove_rendezvous_at(h)
			tf.evasive = false
			tf.solo_flags["bl1_mechanical_problems"] = true
			tf.solo_flags["bl1_actions_only"] = ["TRAJECTORY", "COMPLETION", "PASS"]
			tf.solo_flags["bl1_no_evasive"] = true
			out["log"].append("Guasti meccanici: consentite solo Traiettoria, Completamento e Passare.")
			if _enemy_in_same_hex(state, tf.side, tf) != null:
				out["initiative"] = "vie"
		"e":
			rv_removed = state.remove_rendezvous_at(h)
			if state.weather == TimeLapse.Weather.GOOD:
				tf.evasive = false
				out["log"].append("Meteo buono: rimosse Manovre Evasive, se presenti.")
		"f":
			rv_removed = state.remove_rendezvous_at(h)
			out["log"].append("Nessun altro effetto.")
		"g":
			_move_rv_by_policy(state, graph, h, tf, out)
			if _enemy_in_same_hex(state, tf.side, tf) != null:
				out["initiative"] = "vie"
		_:
			out["log"].append("Codice Rifornimento non riconosciuto: %s." % code)
			return out
	if rv_removed:
		out["log"].append("Marker RV rimosso dall'esagono %s." % str(h))
	elif ["a", "b", "d", "e", "f"].has(code):
		out["log"].append("Nessun marker RV calibrato in %s: effetto applicato alla TF, marker non rimosso." % str(h))
	out["ok"] = true
	return out


static func _repair_one_hit(tf: TaskForce, out: Dictionary) -> void:
	for s in tf.ships:
		if s.hits > 0:
			s.hits -= 1
			out["log"].append("Riparato 1 Colpo da %s." % s.name)
			return
	out["log"].append("Nessun Colpo da riparare.")


static func _count_convoys_in_play(state: GameState, side: int) -> int:
	var n := 0
	for tf in state.forces_of(side):
		if _has_convoy(tf):
			n += 1
	return n


static func _bl1_british_in_hex_effect(state: GameState, h: Vector2i,
		tf: TaskForce, out: Dictionary) -> void:
	if _enemy_in_same_hex(state, tf.side, tf) == null:
		return
	if tf.trajectory.station_contact:
		state.add_info_trigger(h, "side:1")
		out["log"].append("TF britannica presente: Contatto gia' presente, aggiunta base aerea britannica.")
	else:
		tf.trajectory.station_contact = true
		out["log"].append("TF britannica presente: assegnato Contatto alla TF tedesca.")


static func _move_rv_by_policy(state: GameState, graph: MapGraph, from: Vector2i,
		tf: TaskForce, out: Dictionary) -> void:
	var best := Vector2i.MAX
	var bestd := 999999
	var target := _enemy_center(state, tf.side)
	for h in graph.adjacent_hexes(from):
		if not graph.is_playable(h) or state.port_hexes().has(h):
			continue
		var d := Hex.distance(h, target)
		if d < bestd:
			bestd = d
			best = h
	if best == Vector2i.MAX:
		out["log"].append("Policy digitale BL1: nessun esagono adiacente valido per spostare l'RV.")
		return
	if state.move_rendezvous_at(from, best):
		out["log"].append("Policy digitale BL1: RV spostato da %s a %s." % [str(from), str(best)])
	else:
		out["log"].append("Nessun marker RV calibrato in %s: spostamento registrato solo nel log." % str(from))


## N1 Operazione Wilfred, Tabelle di Azione Tedesche di p.18 lette sulle
## pagine renderizzate. Il giocatore e' il BRITANNICO; il tedesco NON parte con
## nessuna Task Force in gioco, quindi quasi ogni procedura sa anche crearne
## una.
##
## Quattro risultati su sette rimandano a un ALTRO risultato in almeno un ramo
## - la 'C' senza TF diventa 'M', la 'M' in Murmansk diventa 'N' o 'D' - e i
## rimandi vanno applicati davvero, se no la procedura non e' quella stampata.
static func _n1(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"C":
			return _n1_completion(state, graph, engine, port_control, side)
		"D":
			return _n1_denmark_strait(state, graph, port_control, side)
		"I":
			return _n1_interception(state, graph, engine, side)
		"M":
			return _n1_murmansk(state, graph, engine, port_control, side)
		"N":
			return _n1_trajectory_to(state, graph, port_control, side, "Narvik")
		"T":
			return _n1_trondheim(state, graph, port_control, side)
		"X":
			return _n1_bring_on_battle(state, graph, engine, side)
	return _completion_or_route(state, graph, engine, port_control, side)


## 'C' - AZIONE DI COMPLETAMENTO verso... dove? (p.18)
static func _n1_completion(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	var forces := state.forces_of(side)
	if forces.is_empty():
		var as_m := _n1_murmansk(state, graph, engine, port_control, side)
		(as_m["log"] as Array).push_front("Solitario AI N1 - C: nessuna TF tedesca in "
			+ "gioco, quindi si applica un risultato 'M'.")
		return as_m
	var tf: TaskForce = null
	var why := ""
	if forces.size() == 1:
		tf = forces[0]
		why = "l'unica TF tedesca in gioco"
	else:
		tf = _first_damaged_force(state, side)
		why = "la TF con una nave Danneggiata"
		if tf == null:
			tf = _shortest_force_with_convoy(state, side)
			why = "la TF con un Convoglio"
		if tf == null:
			tf = _shortest_force(state, side)
			why = "ne' Danneggiate ne' Convogli: la Traiettoria piu' corta"
	var port := _n1_port_table(state, tf)
	var out := _complete_or_route_to_port(state, graph, port_control, tf, port,
		"Solitario AI N1 - C (%s): Completamento a %s" % [why, port])
	out["time_lapse_goal"] = graph.place_hex(port)
	if bool(out.get("completion", false)):
		_n1_international_incident(state, out)
	return out


## La Tabella del Porto di p.18. "If Damaged or a Convoy, do not roll a die:
## its destination port is Kiel."
static func _n1_port_table(state: GameState, tf: TaskForce) -> String:
	if tf != null and (_has_damaged(tf) or _has_convoy(tf)):
		return "Kiel"
	var roll := state.rng.d6("Solitario N1 Tabella del Porto")
	if roll == 1:
		return "Murmansk"
	if roll == 2:
		return "Kiel"
	if roll <= 4:
		return "Trondheim"
	return "Narvik"


## 'D' - AZIONE DI COMPLETAMENTO verso il DENMARK STRAIT (p.18).
static func _n1_denmark_strait(state: GameState, graph: MapGraph,
		port_control: Dictionary, side: int) -> Dictionary:
	var goal := graph.place_hex("Denmark Strait")
	if goal == Vector2i.MAX:
		goal = _denmark_strait_reference(graph)
	# "The selected TF may not have a Convoy or Damaged ship."
	var tf: TaskForce = null
	var bestd := 1 << 30
	for candidate in state.forces_of(side):
		if _has_convoy(candidate) or _has_damaged(candidate):
			continue
		var dist := Hex.distance(_anchor_hex(candidate), goal) \
			if goal != Vector2i.MAX else 0
		if dist < bestd:
			bestd = dist
			tf = candidate
	var out := _empty("")
	if tf == null:
		tf = _create_force_at(state, graph, side, "Kiel", ["Scheer"], false)
		(out["log"] as Array).append("Solitario AI N1 - D: nessuna TF idonea, quindi "
			+ "entra una nuova TF con una PB a Kiel.")
	if tf == null or goal == Vector2i.MAX:
		(out["log"] as Array).append("Solitario AI N1 - D: il Denmark Strait non e' un "
			+ "porto di questa mappa e non c'e' una TF idonea; il tedesco Passa.")
		out["pass_initiative"] = true
		return out
	# Il Denmark Strait NON e' un porto su nessuna mappa del gioco: e' un tratto
	# di mare. Il Completamento va quindi verso il suo esagono, e se la
	# Traiettoria ci arriva la procedura lo dichiara invece di fingere un porto
	# che non esiste.
	if not tf.trajectory.occupies(goal):
		var route := _route_toward_hex(state, graph, tf, goal,
			"Solitario AI N1 - D: rotta verso l'esagono di porto del Denmark Strait")
		route["log"] = (out["log"] as Array) + (route["log"] as Array)
		route["time_lapse_goal"] = goal
		return route
	(out["log"] as Array).append(("Solitario AI N1 - D: %s e' nell'esagono del Denmark "
		+ "Strait %s. LACUNA DICHIARATA: il fascicolo lo chiama 'port hex', ma il "
		+ "Denmark Strait non e' un porto su nessuna mappa del gioco e non ha un "
		+ "controllo stampato, quindi il Completamento non e' risolvibile qui.")
		% [tf.display_name(), str(goal)])
	out["ok"] = true
	out["active"] = tf
	out["turn_kind"] = "pass"
	out["pass_initiative"] = true
	out["time_lapse_before_pass"] = true
	out["time_lapse_goal"] = goal
	return out


## 'I' - INTERCETTAZIONE (p.18). Porta dentro una fine stampata.
static func _n1_interception(state: GameState, graph: MapGraph,
		engine: ActionEngine, side: int) -> Dictionary:
	var out := _empty("")
	var tf := _nearest_force_to_place(state, side, graph, "Narvik")
	if tf == null:
		tf = _create_unidentified_at(state, graph, side, "Kiel")
		(out["log"] as Array).append("Solitario AI N1 - I: nessuna TF tedesca in "
			+ "gioco, quindi ne entra una nuova a Kiel.")
	if tf == null:
		(out["log"] as Array).append("Solitario AI N1 - I: nessuna TF creabile; Passare.")
		out["pass_initiative"] = true
		return out
	if tf.unidentified:
		for line in _n1_identify_new_german_tf(state, tf):
			(out["log"] as Array).append(line)
	# "Target an enemy Station (but not one in Scapa Flow). If none, target a
	# Trajectory nearest to Trondheim."
	var scapa := graph.place_hex("Scapa Flow")
	var target: TaskForce = null
	var bestd := 1 << 30
	for enemy in state.forces_of(1 - side):
		if enemy.completed or not enemy.trajectory.is_station():
			continue
		if scapa != Vector2i.MAX and enemy.trajectory.station_hex == scapa:
			continue
		var dist := Hex.distance(_anchor_hex(tf), enemy.trajectory.station_hex)
		if dist < bestd:
			bestd = dist
			target = enemy
	if target == null:
		var trondheim := graph.place_hex("Trondheim")
		bestd = 1 << 30
		for enemy in state.forces_of(1 - side):
			if enemy.completed or enemy.trajectory.is_station():
				continue
			var dist2 := Hex.distance(_anchor_hex(enemy), trondheim) \
				if trondheim != Vector2i.MAX else 0
			if dist2 < bestd:
				bestd = dist2
				target = enemy
	if target == null:
		# "If no TF to target, the scenario ends. Proceed to Debriefing."
		state.solo_ended = true
		state.solo_end_reason = ("Risultato 'I' senza nessuna Task Force britannica "
			+ "da intercettare (p.18).")
		var over := _empty("Solitario AI N1 - I: LO SCENARIO FINISCE. "
			+ state.solo_end_reason)
		(over["log"] as Array).append_array(out["log"] as Array)
		over["ok"] = true
		over["turn_kind"] = "end"
		over["end_scenario"] = true
		return over
	var decision := _attack_or_route_selected(state, graph, engine, tf, target,
		"Solitario AI N1 - I: Intercettazione di %s" % target.display_name())
	decision["log"] = (out["log"] as Array) + (decision["log"] as Array)
	decision["time_lapse_goal"] = graph.place_hex("Kiel")
	decision["time_lapse_prefer_near"] = true
	return decision


## La tabella Nuova TF Tedesca di p.18, dentro il risultato 'I'.
static func _n1_identify_new_german_tf(state: GameState,
		tf: TaskForce) -> Array[String]:
	var roll := state.rng.d6("Solitario N1 nuova TF tedesca")
	var wanted: Array[String] = []
	if roll <= 2:
		wanted = ["BC", "BC"]
	elif roll == 3:
		wanted = ["BC", "CA"]
	elif roll == 4:
		wanted = ["BC"]
	elif roll == 5:
		wanted = ["PB", "CL"]
	else:
		wanted = ["CA"]
	return _n1_fill_german_tf(state, tf, wanted, roll, "Nuova TF Tedesca")


## La tabella X - Identificazione della TF Tedesca di p.19.
static func _n1_identify_for_x(state: GameState, tf: TaskForce) -> Array[String]:
	var roll := state.rng.d6("Solitario N1 X - identificazione")
	var wanted: Array[String] = []
	if roll <= 3:
		wanted = ["BC", "BC"]
	elif roll == 4:
		wanted = ["BC", "PB"]
	elif roll == 5:
		wanted = ["BC", "CA"]
	else:
		wanted = ["PB", "CA"]
	return _n1_fill_german_tf(state, tf, wanted, roll, "X - Identificazione")


## "If two BCs are already in play, treat a 'BC' result as a 'CL' result
## instead" - la clausola che tutte e tre le tabelle di N1 ripetono.
static func _n1_fill_german_tf(state: GameState, tf: TaskForce,
		wanted: Array[String], roll: int, table: String) -> Array[String]:
	var out: Array[String] = []
	if tf == null:
		return out
	var bc_in_play := _count_ships_of_type(state, TaskForce.Side.KRIEGSMARINE, "BC")
	var used := _ship_names_in_play(state)
	var names: Array[String] = []
	for type_code in wanted:
		var actual := type_code
		if actual == "BC" and bc_in_play >= 2:
			actual = "CL"
		var ship := _make_available_ship_from_pool(actual, GE_TYPE_POOLS, used)
		if ship == null:
			continue
		if actual == "BC":
			bc_in_play += 1
		used[ship.name] = true
		tf.ships.append(ship)
		names.append(ship.name)
	tf.unidentified = false
	out.append("Solitario AI N1 - %s: 1d6=%d -> %s." % [table, roll,
		", ".join(names) if not names.is_empty() else "nessuna nave disponibile"])
	return out


## 'M' - AZIONE TRAIETTORIA verso MURMANSK (p.19). I due rimandi di testa sono
## la parte che si perde piu' facilmente.
static func _n1_murmansk(state: GameState, graph: MapGraph, engine: ActionEngine,
		port_control: Dictionary, side: int) -> Dictionary:
	var murmansk := graph.place_hex("Murmansk")
	if murmansk != Vector2i.MAX:
		for tf_in in state.forces_of(side):
			if not tf_in.trajectory.occupies(murmansk):
				continue
			# "If an unidentified TF or a TF with a Convoy is in Murmansk, treat
			# as 'N' instead."
			if tf_in.unidentified or _has_convoy(tf_in):
				var as_n := _n1_trajectory_to(state, graph, port_control, side, "Narvik")
				(as_n["log"] as Array).push_front(("Solitario AI N1 - M: %s e' gia' IN "
					+ "Murmansk con un Convoglio o non identificata, quindi si applica "
					+ "un risultato 'N'.") % tf_in.display_name())
				return as_n
			# "If a TF with an undamaged BC (and no Convoy) is in Murmansk, treat
			# as 'D' instead."
			if _has_undamaged_type(tf_in, "BC"):
				var as_d := _n1_denmark_strait(state, graph, port_control, side)
				(as_d["log"] as Array).push_front(("Solitario AI N1 - M: %s e' IN "
					+ "Murmansk con un BC integro e senza Convoglio, quindi si applica "
					+ "un risultato 'D'.") % tf_in.display_name())
				return as_d
	var out := _n1_trajectory_to(state, graph, port_control, side, "Murmansk")
	# "Time Lapse: Remove segments nearest to Kiel." - la 'M' e' l'unica delle
	# tre che guarda Kiel invece del porto di destinazione.
	out["time_lapse_goal"] = graph.place_hex("Kiel")
	out["time_lapse_prefer_near"] = true
	return out


## 'N' e la seconda meta' della 'M' (p.19): stessa scelta, stessa azione, porto
## diverso.
static func _n1_trajectory_to(state: GameState, graph: MapGraph,
		port_control: Dictionary, side: int, place: String) -> Dictionary:
	var tf := _best_unidentified(state, side)
	var why := "una TF tedesca non identificata"
	if tf == null:
		tf = _shortest_force_with_convoy(state, side)
		why = "nessuna incognita: una TF con un Convoglio"
	if tf == null:
		tf = _create_unidentified_at(state, graph, side, "Kiel")
		why = "nessuna TF in gioco: ne entra una non identificata a Kiel"
	if tf == null:
		var no := _empty("Solitario AI N1 - %s: nessuna TF da scegliere; Passare." % place)
		no["pass_initiative"] = true
		return no
	var out := _complete_or_route_to_port(state, graph, port_control, tf, place,
		"Solitario AI N1 - %s (%s): Completamento a %s" % [place, why, place])
	out["time_lapse_goal"] = graph.place_hex(place)
	if bool(out.get("completion", false)):
		_n1_international_incident(state, out)
	return out


## 'T' - AZIONE TRAIETTORIA verso TRONDHEIM (p.19). La coda e' diversa da tutte
## le altre: dopo il Completamento una TF identificata torna a Kiel.
static func _n1_trondheim(state: GameState, graph: MapGraph,
		port_control: Dictionary, side: int) -> Dictionary:
	var tf := _nearest_unidentified_to_place(state, side, graph, "Trondheim")
	var why := "la TF tedesca non identificata piu' vicina a Trondheim"
	if tf == null:
		tf = _shortest_force_with_convoy(state, side)
		why = "nessuna incognita: una TF con un Convoglio"
	if tf == null:
		tf = _create_unidentified_at(state, graph, side, "Kiel")
		why = "nessuna TF in gioco: ne entra una non identificata a Kiel"
	if tf == null:
		var no := _empty("Solitario AI N1 - T: nessuna TF da scegliere; Passare.")
		no["pass_initiative"] = true
		return no
	var was_unidentified := tf.unidentified
	var out := _complete_or_route_to_port(state, graph, port_control, tf,
		"Trondheim", "Solitario AI N1 - T (%s): Completamento a Trondheim" % why)
	out["time_lapse_goal"] = graph.place_hex("Trondheim")
	if bool(out.get("completion", false)):
		# "if the selected TF is unidentified, remove the TF; if identified, it
		# immediately performs a Trajectory action to Kiel, and then a
		# Completion action in Kiel."
		if was_unidentified:
			(out["log"] as Array).append(("Solitario AI N1 - T: %s e' non identificata, "
				+ "quindi dopo il Completamento esce dal gioco.") % tf.display_name())
		else:
			out["follow_up"] = {"kind": "completion", "port_name": "Kiel",
				"note": "Solitario AI N1 - T: identificata, quindi rientra a Kiel"}
			(out["log"] as Array).append("Solitario AI N1 - T: %s e' identificata, "
				% tf.display_name() + "quindi dopo il Completamento punta su Kiel.")
		_n1_international_incident(state, out)
	return out


## 'X' - PORTARE IN BATTAGLIA (p.19).
static func _n1_bring_on_battle(state: GameState, graph: MapGraph,
		engine: ActionEngine, side: int) -> Dictionary:
	var out := _empty("")
	_remove_damaged_ships(state, side)
	for loss in state.remove_eliminated_forces("Solitario AI N1 - X"):
		(out["log"] as Array).append("Solitario AI N1 - X: %s resta senza navi e "
			% String(loss.get("tf_name", "Task Force")) + "lascia la mappa.")
	# "select a German TF with a BC, PB, or CA in it (select a BC before a PB, a
	# PB before a CA)"
	var tf := _best_type_priority(state, side, ["BC", "PB", "CA"])
	if tf == null or _has_convoy(tf):
		tf = _create_unidentified_at(state, graph, side, "Kiel")
		if tf != null:
			for line in _n1_identify_for_x(state, tf):
				(out["log"] as Array).append(line)
	if tf == null:
		(out["log"] as Array).append("Solitario AI N1 - X: nessuna TF disponibile; Passare.")
		out["pass_initiative"] = true
		return out
	# "targeting a British TF nearest a port. To determine which port, roll a
	# die and refer to the Port Table"
	var port := _n1_port_table(state, null)
	var port_hex := graph.place_hex(port)
	(out["log"] as Array).append("Solitario AI N1 - X: la Tabella del Porto indica %s."
		% port)
	var target := _nearest_enemy_to_hex(state, side, port_hex)
	if target == null:
		(out["log"] as Array).append("Solitario AI N1 - X: nessuna TF britannica da "
			+ "portare in Battaglia; Passare.")
		out["pass_initiative"] = true
		return out
	var decision := _attack_or_route_selected(state, graph, engine, tf, target,
		"Solitario AI N1 - X: Portare in Battaglia %s" % target.display_name())
	decision["log"] = (out["log"] as Array) + (decision["log"] as Array)
	decision["time_lapse_goal"] = graph.place_hex("Kiel")
	decision["time_lapse_prefer_near"] = true
	return decision


## Il riquadro verde 'IC': Incidente Internazionale. In N1 il fascicolo non gli
## assegna nessun effetto stampato, quindi si conta e si dichiara.
static func _n1_international_incident(state: GameState, out: Dictionary) -> void:
	var n := int(state.solo_counters.get("n1_international_incidents", 0)) + 1
	state.solo_counters["n1_international_incidents"] = n
	(out["log"] as Array).append(("Incidente Internazionale numero %d. In N1 il "
		+ "fascicolo non gli assegna nessun effetto stampato.") % n)


static func _nearest_unidentified_to_place(state: GameState, side: int,
		graph: MapGraph, place: String) -> TaskForce:
	var h := graph.place_hex(place)
	var best: TaskForce = null
	var bestd := 1 << 30
	for tf in state.forces_of(side):
		if not tf.unidentified:
			continue
		var d := Hex.distance(_anchor_hex(tf), h) if h != Vector2i.MAX else 0
		if d < bestd:
			bestd = d
			best = tf
	return best


## N2 Operazione Weser (nord), Tabelle di Azione Britanniche di p.22 lette
## sulle pagine renderizzate. Il giocatore e' il TEDESCO.
##
## N2 e' il gemello di N3 sull'altro inserto, e le sue procedure erano tutte
## approssimate: AA e Bd puntavano a Bergen e Trondheim, cioe' ai porti della
## Mappa Operazionale che erano stati usati come sostituti quando l'inserto non
## era calibrato, e non ad Andalsnes e Bud.
static func _n2(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"AA":
			return _n2_port_action(state, graph, engine, port_control, side,
				"Andalsnes")
		"BD":
			return _n2_port_action(state, graph, engine, port_control, side, "Bud")
		"N":
			return _n2_port_action(state, graph, engine, port_control, side,
				"Narvik")
		"T":
			return _n2_trondheim(state, graph, engine, port_control, side)
		"C":
			return _n2_scapa_flow(state, graph, port_control, side)
		"P":
			return _n2_pass(state, graph, side)
		"MINE":
			return _n2_mines(state, graph, engine, port_control, side)
		"R4":
			return _n2_r4(state, graph, engine, port_control, side)
		"X":
			return _n2_bring_to_battle(state, graph, engine, side)
	return _air_or_attack(state, graph, engine, side)


## 'AA', 'Bd' e 'N' (p.22-23) sono la stessa procedura con un porto diverso:
## se un tedesco e' nell'esagono si va in Battaglia, se no si Completa li'.
static func _n2_port_action(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int,
		place: String) -> Dictionary:
	var h := graph.place_hex(place)
	var tf := _force_in_hex(state, side, h)
	var why := "una TF britannica IN %s" % place
	if tf == null:
		tf = _longest_force(state, side)
		why = "nessuna TF in %s: la Traiettoria britannica piu' lunga" % place
	if tf == null:
		tf = _create_unidentified_at(state, graph, side, "Scapa Flow")
		why = "nessuna TF britannica in gioco: ne entra una non identificata a Scapa Flow"
	if tf == null:
		var no := _empty("Solitario AI N2 - %s: nessuna TF da scegliere; Passare." % place)
		no["pass_initiative"] = true
		return no
	var note := "Solitario AI N2 - %s (%s)" % [place, why]
	var enemy := _enemy_in_same_hex(state, side, tf)
	if enemy != null:
		var out := _empty("")
		# "if the selected TF has a Convoy, replace the Convoy with a BC"
		for line in _replace_convoy_or_damaged(state, tf, "BC", false,
				"Solitario AI N2"):
			(out["log"] as Array).append(line)
		for key in ["ENGAGE", "NAVAL_SEARCH"]:
			var d := _legal_action_for(state, engine, key, tf, enemy)
			if bool(d["ok"]):
				d["log"] = (out["log"] as Array) + (d["log"] as Array)
				(d["log"] as Array).append("%s: %s porta in Battaglia %s."
					% [note, tf.display_name(), enemy.display_name()])
				d["time_lapse_goal"] = h
				return d
		out["ok"] = true
		out["active"] = tf
		out["turn_kind"] = "pass"
		out["pass_initiative"] = true
		out["time_lapse_before_pass"] = true
		out["time_lapse_goal"] = h
		(out["log"] as Array).append("%s: nessuna azione legale contro %s; Passa."
			% [note, enemy.display_name()])
		return out
	# Andalsnes e Bud sono Punti di Interesse, non porti: li' il Completamento e'
	# quello IN NORVEGIA di p.16, che vuole un Convoglio o uno Squadrone DD nella
	# Task Force. Senza questo ramo la procedura dichiarava "porto non calibrato"
	# e passava, cioe' non completava mai.
	if graph.port_hex(place) == Vector2i.MAX:
		return _n2_norway_completion(state, graph, tf, h, place, note)
	var done := _complete_or_route_to_port(state, graph, port_control, tf, place,
		"%s: Completamento a %s" % [note, place])
	done["time_lapse_goal"] = h
	return done


## Il Completamento in un esagono di Norvegia che non e' un porto (p.16): serve
## arrivarci, e serve avere a bordo un Convoglio o uno Squadrone DD.
static func _n2_norway_completion(state: GameState, graph: MapGraph,
		tf: TaskForce, h: Vector2i, place: String, note: String) -> Dictionary:
	if h == Vector2i.MAX:
		var unknown := _empty("%s: %s non e' un luogo di questa mappa; Passare."
			% [note, place])
		unknown["pass_initiative"] = true
		return unknown
	if not tf.trajectory.occupies(h):
		var route := _route_toward_hex(state, graph, tf, h,
			"%s: rotta verso %s" % [note, place])
		if bool(route.get("ok", false)):
			route["follow_up"] = {"kind": "n2_norway", "hex": h, "place": place,
				"note": note}
		route["time_lapse_goal"] = h
		return route
	var why := Norway.completion_error(graph, tf, h)
	if why != "":
		var passed := _empty("%s: Completamento in Norvegia impossibile (%s); Passa."
			% [note, why])
		passed["ok"] = true
		passed["active"] = tf
		passed["turn_kind"] = "pass"
		passed["pass_initiative"] = true
		passed["time_lapse_before_pass"] = true
		passed["time_lapse_goal"] = h
		return passed
	var out := _empty("")
	# L'avversario immaginario perde la Task Force quando Completa in Norvegia
	# (p.16): e' la meta' della regola che vale per lui.
	var done := Norway.complete(state, graph, tf, h, true)
	(out["log"] as Array).append_array(done.get("log", []))
	(out["log"] as Array).push_front("%s: Completamento in Norvegia a %s."
		% [note, place])
	out["ok"] = bool(done.get("ok", false))
	out["pass_initiative"] = true
	out["time_lapse_goal"] = h
	return out


## 'T' - AZIONE DI COMPLETAMENTO a TRONDHEIM (p.23). La cascata di scelta
## rimanda a due ALTRI risultati, e i due rimandi vanno applicati davvero.
static func _n2_trondheim(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	var tf := _shortest_force_with_convoy(state, side)
	var why := "una TF britannica con un Convoglio"
	if tf == null:
		tf = _best_unidentified(state, side)
		why = "nessun Convoglio: una TF britannica non identificata"
	if tf == null:
		# "select the British TF nearest to Trondheim (and then apply an 'X'
		# result instead, using that TF as the selected TF)"
		var near := _nearest_force_to_place(state, side, graph, "Trondheim")
		if near != null:
			var as_x := _n2_bring_to_battle(state, graph, engine, side, near)
			(as_x["log"] as Array).push_front("Solitario AI N2 - T: ne' Convoglio ne' "
				+ "TF non identificata, quindi si usa la piu' vicina a Trondheim e si "
				+ "applica un risultato 'X'.")
			return as_x
		# "If no British TF is in play, apply an 'N' result instead."
		var as_n := _n2_port_action(state, graph, engine, port_control, side, "Narvik")
		(as_n["log"] as Array).push_front("Solitario AI N2 - T: nessuna TF britannica "
			+ "in gioco, quindi si applica un risultato 'N'.")
		return as_n
	var out := _complete_or_route_to_port(state, graph, port_control, tf,
		"Trondheim", "Solitario AI N2 - T (%s)" % why)
	out["time_lapse_goal"] = graph.place_hex("Trondheim")
	if bool(out.get("completion", false)):
		_n2_international_incident(state, out)
	return out


## 'C' - AZIONE DI COMPLETAMENTO a SCAPA FLOW (p.22).
static func _n2_scapa_flow(state: GameState, graph: MapGraph,
		port_control: Dictionary, side: int) -> Dictionary:
	var tf := _first_damaged_force(state, side)
	var why := "la TF britannica con una nave Danneggiata"
	if tf == null:
		tf = _longest_force(state, side)
		why = "nessuna Danneggiata: la Traiettoria britannica piu' lunga"
	if tf == null:
		var no := _empty("Solitario AI N2 - C: nessuna TF britannica in gioco; Passare.")
		no["pass_initiative"] = true
		return no
	var out := _complete_or_route_to_port(state, graph, port_control, tf,
		"Scapa Flow", "Solitario AI N2 - C (%s)" % why)
	out["time_lapse_goal"] = graph.place_hex("Scapa Flow")
	if bool(out.get("completion", false)):
		_n2_international_incident(state, out)
	return out


## 'P' - PASSARE (p.23). "If no British TF in play, do not perform Time Lapse."
static func _n2_pass(state: GameState, graph: MapGraph, side: int) -> Dictionary:
	var tf := _longest_force(state, side)
	var out := _empty("Solitario AI N2 - P: il britannico esegue un Passare.")
	out["ok"] = true
	out["turn_kind"] = "pass"
	out["pass_initiative"] = true
	if tf != null:
		out["active"] = tf
		out["time_lapse_before_pass"] = true
		out["time_lapse_goal"] = graph.place_hex("Scapa Flow")
	else:
		(out["log"] as Array).append("Solitario AI N2 - P: nessuna TF britannica in "
			+ "gioco, quindi non si fa Scorrere del Tempo.")
	return out


## 'mine' - IL BRITANNICO POSA MINE (p.22). L'esagono lo sceglie un dado, e la
## procedura NON e' una Ricognizione: non si attaccano segnalini Informazioni.
static func _n2_mines(state: GameState, graph: MapGraph, engine: ActionEngine,
		port_control: Dictionary, side: int) -> Dictionary:
	var out := _empty("")
	var roll := state.rng.d6("Solitario N2 esagono delle Mine")
	var place := "Bud"
	if roll == 1:
		place = "Bud"
	elif roll <= 3:
		place = "Andalsnes"
	elif roll <= 5:
		place = "Trondheim"
	else:
		place = "Narvik"
	var h := graph.place_hex(place)
	(out["log"] as Array).append("Solitario AI N2 - mine: 1d6=%d -> l'esagono e' %s %s."
		% [roll, place, str(h)])
	if h == Vector2i.MAX:
		(out["log"] as Array).append("Solitario AI N2 - mine: %s non e' un luogo di "
			% place + "questa mappa; il britannico Passa.")
		out["pass_initiative"] = true
		return out
	var already := false
	for f in Stealth.forces_of(state, side):
		if int(f.get("kind", -1)) == Stealth.Kind.MINES \
				and Vector2i(int(f.get("q", 0)), int(f.get("r", 0))) == h:
			already = true
	if not already:
		# "place one (this is not Recon; do not attach Intel markers)"
		Stealth.place(state, side, Stealth.Kind.MINES, h,
			"Mine britanniche posate dal risultato 'mine' di N2 (p.22)")
		(out["log"] as Array).append("Solitario AI N2 - mine: forza Furtiva Mine "
			+ "britannica posata in %s (non e' una Ricognizione: niente Informazioni)."
			% str(h))
		_n2_international_incident(state, out)
		out["ok"] = true
		out["pass_initiative"] = true
		state.changed.emit()
		return out
	# "If it already has a Mines force in the hex, attach a Contact marker to
	# the nearest German TF... If one already has a Contact marker, apply an 'X'
	# result using that German TF as the target."
	var nearest: Array[TaskForce] = []
	var best := 1 << 30
	for tf in state.forces_of(1 - side):
		if tf.completed:
			continue
		var d := Hex.distance(_anchor_hex(tf), h)
		if d < best:
			best = d
			nearest = [tf] as Array[TaskForce]
		elif d == best:
			nearest.append(tf)
	if nearest.is_empty():
		(out["log"] as Array).append("Solitario AI N2 - mine: le Mine ci sono gia' e "
			+ "non c'e' nessuna TF tedesca a cui attaccare un Contatto; Passare.")
		out["ok"] = true
		out["pass_initiative"] = true
		return out
	for tf in nearest:
		if tf.trajectory.contact_count() > 0:
			var as_x := _n2_bring_to_battle(state, graph, engine, side, null, tf)
			(as_x["log"] as Array).push_front(("Solitario AI N2 - mine: %s ha gia' un "
				+ "segnalino Contatto, quindi si applica un risultato 'X' contro di lei.")
				% tf.display_name())
			(as_x["log"] as Array).push_front(String((out["log"] as Array)[0]))
			return as_x
	for tf in nearest:
		var where := _closest_hex_of(tf, h)
		tf.trajectory.set_contact_at(where, true)
		(out["log"] as Array).append("Solitario AI N2 - mine: segnalino Contatto su "
			+ "%s in %s." % [tf.display_name(), str(where)])
	_n2_international_incident(state, out)
	out["ok"] = true
	out["pass_initiative"] = true
	state.changed.emit()
	return out


## 'R4' - OPERAZIONE R4 (p.23).
static func _n2_r4(state: GameState, graph: MapGraph, engine: ActionEngine,
		port_control: Dictionary, side: int) -> Dictionary:
	# "If R4 has already been garnered on the Action Table and it is garnered
	# again, treat as 'X' instead."
	var seen := int(state.solo_counters.get("n2_r4_results", 0))
	state.solo_counters["n2_r4_results"] = seen + 1
	if seen > 0:
		var as_x := _n2_bring_to_battle(state, graph, engine, side)
		(as_x["log"] as Array).push_front("Solitario AI N2 - R4: e' gia' uscito una "
			+ "volta, quindi questo vale come una 'X'.")
		return as_x
	var used := _ship_names_in_play(state)
	var tf1_ships: Array[String] = []
	for _i in range(4):
		var ca := _make_available_ship("CA", used)
		if ca == null:
			break
		used[ca.name] = true
		tf1_ships.append(ca.name)
	var tf2_ships: Array[String] = ["Nelson", "Rodney"]
	var extra := _make_available_ship("CA", used)
	if extra != null:
		tf2_ships.append(extra.name)
	var tf1 := _create_force_at(state, graph, side, "Scapa Flow", tf1_ships, false)
	var tf2 := _create_force_at(state, graph, side, "Scapa Flow", tf2_ships, false)
	var out := _empty("Solitario AI N2 - R4: entrano due nuove TF britanniche a "
		+ "Scapa Flow, TF1 con quattro CA e TF2 con Nelson, Rodney e un CA.")
	var r1 := _route_toward_hex(state, graph, tf1, graph.place_hex("Trondheim"),
		"Solitario AI N2 - R4: TF1 verso Trondheim")
	var r2 := _route_toward_hex(state, graph, tf2, graph.place_hex("Narvik"),
		"Solitario AI N2 - R4: TF2 verso Narvik")
	(out["log"] as Array).append_array(r1.get("log", []))
	(out["log"] as Array).append_array(r2.get("log", []))
	# "Then: If a German TF has an Intel marker attached, TF1 or TF2, whichever
	# is nearest, performs another Trajectory action to the nearest Intel marker
	# and then performs a Signals action targeting that marker."
	var intel_target: TaskForce = null
	var intel_hex := Vector2i.MAX
	var best := 1 << 30
	for tf in state.forces_of(1 - side):
		if tf.completed or tf.info_count() <= 0:
			continue
		for i in tf.trajectory.segments.size():
			if not bool((tf.trajectory.segments[i] as Dictionary).get("info", false)):
				continue
			var h: Vector2i = (tf.trajectory.segments[i] as Dictionary)["hex"]
			for candidate in [tf1, tf2]:
				if candidate == null:
					continue
				var d := Hex.distance(_anchor_hex(candidate), h)
				if d < best:
					best = d
					intel_target = tf
					intel_hex = h
	if intel_target != null:
		var mover := tf1 if Hex.distance(_anchor_hex(tf1), intel_hex) \
			<= Hex.distance(_anchor_hex(tf2), intel_hex) else tf2
		var signal_decision := _legal_action_for(state, engine, "SIGNAL", mover,
			intel_target)
		signal_decision["target_hex"] = intel_hex
		if bool(signal_decision["ok"]):
			signal_decision["log"] = (out["log"] as Array) \
				+ (signal_decision["log"] as Array)
			(signal_decision["log"] as Array).append(("Solitario AI N2 - R4: %s esegue "
				+ "una Segnalazione contro il segnalino Informazioni di %s in %s.")
				% [mover.display_name(), intel_target.display_name(), str(intel_hex)])
			signal_decision["time_lapse_goal"] = graph.place_hex("Scapa Flow")
			signal_decision["time_lapse_prefer_near"] = true
			return signal_decision
		(out["log"] as Array).append("Solitario AI N2 - R4: la Segnalazione contro "
			+ "%s non e' dichiarabile adesso." % intel_target.display_name())
	# "No German Intel marker? Roll a die: If the number rolled is EVEN, select
	# TF2; if ODD, select TF1."
	var swing := state.rng.d6("Solitario N2 R4 scelta della TF")
	var chosen := tf2 if swing % 2 == 0 else tf1
	(out["log"] as Array).append("Solitario AI N2 - R4: 1d6=%d %s, quindi agisce %s."
		% [swing, "PARI" if swing % 2 == 0 else "DISPARI",
			"TF2" if swing % 2 == 0 else "TF1"])
	var target := _nearest_enemy_to_hex(state, side, graph.place_hex("Narvik"))
	if chosen == null or target == null:
		out["ok"] = bool(r1.get("ok", false)) or bool(r2.get("ok", false))
		out["pass_initiative"] = true
		return out
	var decision := _attack_or_route_selected(state, graph, engine, chosen, target,
		"Solitario AI N2 - R4: Portare in Battaglia la TF piu' vicina a Narvik")
	decision["log"] = (out["log"] as Array) + (decision["log"] as Array)
	decision["time_lapse_goal"] = graph.place_hex("Scapa Flow")
	decision["time_lapse_prefer_near"] = true
	return decision


## 'X' - PORTARE IN BATTAGLIA (p.23). `forced_active` e `forced_target` servono
## ai due rimandi stampati - la 'T' senza Convoglio e il 'mine' su una TF che
## ha gia' un Contatto - che applicano una 'X' con la TF gia' scelta.
static func _n2_bring_to_battle(state: GameState, graph: MapGraph,
		engine: ActionEngine, side: int, forced_active: TaskForce = null,
		forced_target: TaskForce = null) -> Dictionary:
	var out := _empty("")
	var tf := forced_active
	if tf == null:
		tf = _shortest_force_with_type(state, side, "BB")
	if tf == null:
		var ships := _n2_new_british_tf_ships(state, out)
		tf = _create_force_at(state, graph, side, "Scapa Flow", ships, false)
	if tf == null:
		out["log"].append("Solitario AI N2 - X: nessuna TF britannica disponibile; Passare.")
		out["pass_initiative"] = true
		return out
	var target := forced_target
	if target == null:
		target = _best_contact_or_port_target(state, graph, side, "Narvik")
	if target == null:
		out["log"].append("Solitario AI N2 - X: nessuna TF tedesca da portare in "
			+ "Battaglia; Passare.")
		out["pass_initiative"] = true
		return out
	var decision := _attack_or_route_selected(state, graph, engine, tf, target,
		"Solitario AI N2 - X: Portare in Battaglia %s" % target.display_name())
	decision["log"] = (out["log"] as Array) + (decision["log"] as Array)
	decision["time_lapse_goal"] = graph.place_hex("Scapa Flow")
	return decision


## La tabella Nuova TF Britannica di p.23, dentro il risultato 'X'. Le BB
## disponibili sono gia' solo quelle LENTE, come prescrive la nota.
static func _n2_new_british_tf_ships(state: GameState,
		out: Dictionary) -> Array[String]:
	var roll := state.rng.d6("Solitario N2 nuova TF britannica")
	var wanted: Array[String] = []
	if roll <= 2:
		wanted = ["BC", "BB", "BB"]
	elif roll == 3:
		wanted = ["BB", "BB", "CA"]
	elif roll == 4:
		wanted = ["BB", "CA", "CA"]
	elif roll == 5:
		wanted = ["CA", "CA", "CA"]
	else:
		wanted = ["CA", "CL"]
	var used := _ship_names_in_play(state)
	var names: Array[String] = []
	for type_code in wanted:
		var ship := _make_available_ship(type_code, used)
		if ship == null:
			continue
		used[ship.name] = true
		names.append(ship.name)
	(out["log"] as Array).append("Solitario AI N2 - X: 1d6=%d -> nuova TF a Scapa "
		% roll + "Flow con %s." % ", ".join(names))
	return names


## Il riquadro verde 'IC': Incidente Internazionale. In N2 il fascicolo non gli
## assegna nessun effetto stampato, quindi si conta e si dichiara.
static func _n2_international_incident(state: GameState, out: Dictionary) -> void:
	var n := int(state.solo_counters.get("n2_international_incidents", 0)) + 1
	state.solo_counters["n2_international_incidents"] = n
	(out["log"] as Array).append(("Incidente Internazionale numero %d. In N2 il "
		+ "fascicolo non gli assegna nessun effetto stampato.") % n)


## L'esagono di una TF piu' vicino a un altro esagono: dove si attacca un
## segnalino quando la procedura dice "il piu' vicino".
static func _closest_hex_of(tf: TaskForce, h: Vector2i) -> Vector2i:
	var t := tf.trajectory
	if t.is_station():
		return t.station_hex
	var best := t.end_hex(0)
	var bestd := Hex.distance(best, h)
	for candidate in t.hexes():
		var d := Hex.distance(candidate, h)
		if d < bestd:
			bestd = d
			best = candidate
	return best


## La TF di una parte piu' VICINA a un luogo stampato.
static func _nearest_force_to_place(state: GameState, side: int,
		graph: MapGraph, place: String) -> TaskForce:
	var h := graph.place_hex(place)
	if h == Vector2i.MAX:
		return null
	var best: TaskForce = null
	var bestd := 1 << 30
	for tf in state.forces_of(side):
		var d := Hex.distance(_anchor_hex(tf), h)
		if d < bestd:
			bestd = d
			best = tf
	return best


## N3 Operazione Weser (sud), Tabella di Azione Britannica di p.26 letta sulla
## pagina renderizzata. Il giocatore e' il TEDESCO: queste sono le procedure
## dell'avversario immaginario britannico.
##
## Le sei procedure girano attorno al Sommergibile britannico, che e' l'unica
## forza Furtiva stampata nello scenario: 'SA' lo fa attaccare, 'SR' lo piazza,
## 'X' misura la distanza dei bersagli DA LUI. Prima erano tutte e tre
## approssimate con la policy generica, e la 'SA' in particolare finiva su un
## Attacco Furtivo dichiarato da una Task Force - che e' il difetto chiuso nel
## commit precedente.
static func _n3(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"B":
			return _n3_b(state, graph, engine, port_control, side)
		"C":
			return _n3_c(state, graph, engine, port_control, side)
		"CONTATTO":
			return _n3_contact(state, graph, side)
		"SA":
			return _n3_sa(state, graph, engine, port_control, side)
		"SR":
			return _n3_sr(state, graph, engine, port_control, side)
		"X":
			return _n3_x(state, graph, engine, side)
	return _air_or_attack(state, graph, engine, side)


## 'B' - AZIONE TRAIETTORIA verso BERGEN (p.26).
##
## E' una procedura in due passi, e il secondo NON e' una seconda Traiettoria:
## e' la trappola che il registro BL2 aveva gia' scoperto una volta. Il passo 1
## costruisce la rotta, il passo 2 arriva come continuazione prescritta.
static func _n3_b(state: GameState, graph: MapGraph, engine: ActionEngine,
		port_control: Dictionary, side: int) -> Dictionary:
	var bergen := graph.place_hex("Bergen")
	# "Select a British TF in Bergen. If none, select the longest Trajectory.
	# If no TF is in play, create a new unidentified TF in Methil."
	var tf := _force_in_hex(state, side, bergen)
	var why := "una TF britannica IN Bergen"
	if tf == null:
		tf = _longest_force(state, side)
		why = "nessuna TF in Bergen: la Traiettoria britannica piu' lunga"
	if tf == null:
		tf = _create_unidentified_at(state, graph, side, "Methil")
		why = "nessuna TF britannica in gioco: ne entra una non identificata a Methil"
	if tf == null:
		var no := _empty("Solitario AI N3 - B: non c'e' nessuna TF da scegliere; Passare.")
		no["pass_initiative"] = true
		return no
	var note := "Solitario AI N3 - B (%s)" % why
	# "(if already in Bergen, skip to step 2)"
	if bergen != Vector2i.MAX and tf.trajectory.occupies(bergen):
		var direct := _n3_b_step2(state, graph, engine, port_control, side, tf)
		(direct["log"] as Array).push_front(
			"%s: %s e' gia' in Bergen, quindi si va dritti al passo 2."
			% [note, tf.display_name()])
		return direct
	var route := _route_toward_hex(state, graph, tf, bergen, note)
	if bool(route.get("ok", false)):
		route["follow_up"] = {"kind": "n3_b_step2", "note": note}
	return route


## 'B', passo 2 (p.26). Qui la rotta e' gia' costruita: la procedura sceglie
## fra Portare in Battaglia, Completare a Bergen e Passare, e nessuno dei tre
## puo' tracciare un'altra Traiettoria.
static func _n3_b_step2(state: GameState, graph: MapGraph, engine: ActionEngine,
		port_control: Dictionary, side: int, tf: TaskForce) -> Dictionary:
	var note := "Solitario AI N3 - B passo 2"
	# "if a German TF is in the same hex as the selected British TF (in any hex,
	# not just Bergen), the TF attempts to bring to Battle that German TF"
	var enemy := _enemy_in_same_hex(state, side, tf)
	if enemy != null:
		var out := _empty("")
		# "if the selected TF has a Convoy or damaged ship, replace
		# Convoy/damaged ship with a CA"
		for line in _replace_convoy_or_damaged(state, tf, "CA", true,
				"Solitario AI N3"):
			(out["log"] as Array).append(line)
		var hex := _shared_hex(tf, enemy)
		for key in ["ENGAGE", "NAVAL_SEARCH"]:
			var d := _legal_action_for(state, engine, key, tf, enemy)
			if bool(d["ok"]):
				d["log"] = (out["log"] as Array) + (d["log"] as Array)
				(d["log"] as Array).append(
					"%s: %s e' nell'esagono %s di %s e la porta in Battaglia."
					% [note, tf.display_name(), str(hex), enemy.display_name()])
				d["time_lapse_goal"] = graph.place_hex("Bergen")
				return d
		out["ok"] = true
		out["active"] = tf
		out["turn_kind"] = "pass"
		out["pass_initiative"] = true
		out["time_lapse_before_pass"] = true
		(out["log"] as Array).append(
			"%s: %s non puo' dichiarare nessuna azione legale contro %s; Passa."
			% [note, tf.display_name(), enemy.display_name()])
		return out
	# "if a Convoy or unidentified, it attempts a Completion action in Bergen...
	# If it contains any other ship type, it Passes."
	if _has_convoy(tf) or tf.unidentified:
		var done := _attempt_completion_at_port(graph, port_control, tf, "Bergen",
			"%s: %s ha un Convoglio o e' non identificata" % [note, tf.display_name()])
		done["time_lapse_goal"] = graph.place_hex("Bergen")
		return done
	var passed := _empty(
		"%s: %s non ha ne' Convoglio ne' incognita e nel suo esagono non c'e' nessun tedesco; Passa."
		% [note, tf.display_name()])
	passed["ok"] = true
	passed["active"] = tf
	passed["turn_kind"] = "pass"
	passed["pass_initiative"] = true
	passed["time_lapse_before_pass"] = true
	passed["time_lapse_goal"] = graph.place_hex("Bergen")
	return passed


## "if the selected TF has a Convoy or damaged ship, replace Convoy/damaged
## ship with a CA; the Convoy turned back to port, or was never really there
## despite intelligence to the contrary" (N3 p.26; N2 p.22 dice la stessa cosa
## col solo Convoglio e con un BC al suo posto).
##
## E' una sostituzione vera, non una nota: la nave esce dalla Task Force e ne
## entra un'altra, altrimenti il Convoglio finirebbe in Battaglia proprio dove
## la procedura dice che non c'e'.
static func _replace_convoy_or_damaged(state: GameState, tf: TaskForce,
		type_code: String, include_damaged: bool,
		note: String) -> Array[String]:
	var out: Array[String] = []
	if tf == null:
		return out
	var used := _ship_names_in_play(state)
	for i in range(tf.ships.size() - 1, -1, -1):
		var ship: Ship = tf.ships[i]
		if ship.sunk:
			continue
		var is_convoy := ship.kind == Ship.Kind.CONVOY
		if not is_convoy and not (include_damaged and ship.damaged):
			continue
		var replacement := _make_available_ship(type_code, used)
		if replacement == null:
			out.append("%s: nessun %s disponibile nel ruolino, quindi %s resta "
				% [note, type_code, ship.name] + "nella TF.")
			continue
		used[replacement.name] = true
		tf.ships[i] = replacement
		out.append("%s: %s esce dalla TF e al suo posto entra %s (il Convoglio era "
			% [note, ship.name, replacement.name]
			+ "tornato in porto, o non c'era mai stato).")
	return out


## 'C' - AZIONE DI COMPLETAMENTO verso SCAPA FLOW (p.26).
##
## Porta con se' una FINE STAMPATA che non stava nel riquadro "The End": senza
## TF britanniche e senza Attacco Aereo possibile, se le truppe tedesche sono
## arrivate in Norvegia lo scenario finisce.
static func _n3_c(state: GameState, graph: MapGraph, engine: ActionEngine,
		port_control: Dictionary, side: int) -> Dictionary:
	var tf := _first_damaged_force(state, side)
	var why := "una TF britannica con una nave Danneggiata"
	if tf == null:
		tf = _longest_force(state, side)
		why = "nessuna Danneggiata: la Traiettoria britannica piu' lunga"
	if tf == null:
		# "If no British TF is in play, perform an Air Strike action (if Bad
		# Weather or no German TF in range, and the German Convoy and DD
		# Squadron delivered troops to Norway, the scenario ends; otherwise,
		# the British Pass)."
		if state.weather != TimeLapse.Weather.BAD:
			var air := _best_legal_action(state, engine, side, "AIR_STRIKE")
			if bool(air["ok"]):
				(air["log"] as Array).append(
					"Solitario AI N3 - C: nessuna TF britannica in gioco, quindi Attacco Aereo.")
				return air
		if _n3_troops_delivered(state, graph):
			state.solo_ended = true
			state.solo_end_reason = ("Nessuna Task Force britannica in gioco, nessun "
				+ "Attacco Aereo possibile, e il Convoglio e lo Squadrone DD tedeschi "
				+ "hanno consegnato le truppe in Norvegia (p.26).")
			var over := _empty("Solitario AI N3 - C: LO SCENARIO FINISCE. " + state.solo_end_reason)
			over["ok"] = true
			over["turn_kind"] = "end"
			over["end_scenario"] = true
			return over
		var no := _empty("Solitario AI N3 - C: nessuna TF britannica e nessun Attacco "
			+ "Aereo possibile, ma le truppe tedesche non sono arrivate in Norvegia; "
			+ "il britannico Passa.")
		no["pass_initiative"] = true
		return no
	var out := _complete_or_route_to_port(state, graph, port_control, tf,
		"Scapa Flow", "Solitario AI N3 - C (%s)" % why)
	out["time_lapse_goal"] = graph.place_hex("Scapa Flow")
	# "After Completion action: IC"
	if bool(out.get("completion", false)):
		_n3_international_incident(state, out)
	return out


## Il Convoglio e lo Squadrone DD tedeschi hanno consegnato le truppe?
##
## L'obiettivo di p.25 dice dove: "The Convoy must complete in Bergen while the
## DD Squadron must complete in Kristiansand". Kristiansand e' un Punto di
## Interesse, non un porto, e ci si Completa con la regola di p.16 - per questo
## si guarda l'ESAGONO e non il nome del porto.
static func _n3_troops_delivered(state: GameState, graph: MapGraph) -> bool:
	var german := TaskForce.Side.KRIEGSMARINE
	var convoy_done := false
	var dd_done := false
	for tf in state.task_forces:
		if tf.side != german or not tf.completed:
			continue
		var where := String(tf.completed_port)
		for name_v: Variant in tf.completed_ships:
			var ship_name := String(name_v)
			if ship_name.begins_with("Convoy") and where == "Bergen":
				convoy_done = true
			if ship_name.begins_with("DD") and where == "Kristiansand":
				dd_done = true
	return convoy_done and dd_done


## Il riquadro verde 'IC' delle procedure: Incidente Internazionale.
##
## In N3 non ha nessun effetto STAMPATO - non compare fra i modificatori della
## Tabella delle Azioni ne' fra i termini dell'Esito di p.27 - quindi qui si
## conta e si dichiara, invece di inventargli una conseguenza.
static func _n3_international_incident(state: GameState, out: Dictionary) -> void:
	var n := int(state.solo_counters.get("n3_international_incidents", 0)) + 1
	state.solo_counters["n3_international_incidents"] = n
	(out["log"] as Array).append(("Incidente Internazionale numero %d. In N3 il "
		+ "fascicolo non gli assegna nessun effetto: ne' un modificatore della "
		+ "Tabella delle Azioni, ne' un termine dell'Esito di p.27.") % n)


## Il simbolo dell'occhio della Tabella - CONTATTO (p.26).
##
## Non e' un'azione: cambia lo stato e basta. Era anche l'unico risultato che
## non arrivava mai qui, perche' la sua cella era vuota nel dato.
static func _n3_contact(state: GameState, graph: MapGraph,
		side: int) -> Dictionary:
	var out := _empty("")
	var german := 1 - side
	var touched := 0
	var already := 0
	for place in ["Bergen", "Kristiansand"]:
		var h := graph.place_hex(place)
		if h == Vector2i.MAX:
			(out["log"] as Array).append(
				"Solitario AI N3 - CONTATTO: %s non e' un luogo di questa mappa." % place)
			continue
		for tf in state.task_forces:
			if tf.side != german or tf.completed:
				continue
			if not tf.trajectory.occupies(h):
				continue
			# "attach to station or segment in the port hex"
			if tf.trajectory.has_contact_at(h):
				already += 1
				(out["log"] as Array).append(
					"Solitario AI N3 - CONTATTO: %s in %s ha gia' un segnalino Contatto."
					% [tf.display_name(), place])
				continue
			tf.trajectory.set_contact_at(h, true)
			touched += 1
			(out["log"] as Array).append(
				"Solitario AI N3 - CONTATTO: segnalino Contatto su %s in %s."
				% [tf.display_name(), place])
	if touched == 0 and already == 0:
		(out["log"] as Array).append("Solitario AI N3 - CONTATTO: nessuna TF tedesca "
			+ "in Bergen o Kristiansand, quindi nessun segnalino da attaccare.")
	# La pagina stampa l'Incidente due volte, ed e' voluto: "Then: IC" chiude il
	# risultato, e "If a German TF already has a Contact marker attached: IC" ne
	# aggiunge uno per ciascuna TF che ne aveva gia' uno.
	for _i in range(1 + already):
		_n3_international_incident(state, out)
	out["ok"] = true
	out["pass_initiative"] = true
	state.changed.emit()
	return out


## 'SA' - ATTACCO FURTIVO (p.26).
##
## E' il risultato che il commit precedente ha reso eseguibile: l'attaccante e'
## il Sommergibile, non una Task Force, e il +3 stampato arriva davvero al tiro.
static func _n3_sa(state: GameState, graph: MapGraph, engine: ActionEngine,
		port_control: Dictionary, side: int) -> Dictionary:
	var force := _n3_submarine(state, side)
	if force.is_empty():
		var as_sr := _n3_sr(state, graph, engine, port_control, side)
		(as_sr["log"] as Array).push_front("Solitario AI N3 - SA: il Sommergibile "
			+ "non e' in gioco, quindi il risultato vale come 'SR'.")
		return as_sr
	var targets := Stealth.targets_for(state, force)
	if targets.is_empty():
		var fallback := _n3_sr(state, graph, engine, port_control, side)
		(fallback["log"] as Array).push_front("Solitario AI N3 - SA: il Sommergibile "
			+ "non ha bersagli nel suo esagono (nessuna Stazione tedesca, e nessun "
			+ "segmento con Informazioni o Contatto), quindi il risultato vale come 'SR'.")
		return fallback
	var target := targets[0]
	for t in targets:
		if _target_score(t) > _target_score(target):
			target = t
	var h := Vector2i(int(force.get("q", 0)), int(force.get("r", 0)))
	var out := _empty("")
	out["ok"] = true
	out["action_key"] = "STEALTH_ATTACK"
	out["active"] = null
	out["active_stealth"] = force
	out["target"] = target
	out["target_hex"] = h
	# "gets a +3 modifier on the Stealth Attack Table"
	out["modifier"] = 3
	# "British use Coordination if there is a British TF in the target hex."
	var coordinating := _force_in_hex(state, side, h)
	if coordinating != null:
		out["coordinating"] = coordinating
		(out["log"] as Array).append("Solitario AI N3 - SA: %s e' nell'esagono "
			% coordinating.display_name() + "bersaglio e coordina l'attacco.")
	# "After the attack the Submarine marker is removed from play"
	out["stealth_removed_after"] = true
	(out["log"] as Array).append(("Solitario AI N3 - SA: il Sommergibile attacca %s "
		+ "in %s col +3 stampato; dopo l'attacco lascia il gioco e potra' tornarci "
		+ "con un altro 'SA' o 'SR'.") % [target.display_name(), str(h)])
	return out


## 'SR' - RICOGNIZIONE FURTIVA (p.26).
##
## "It does not matter where it is": e' un PIAZZAMENTO, non un movimento, ed e'
## anche la strada per cui il Sommergibile rimosso da un 'SA' rientra in gioco.
static func _n3_sr(state: GameState, graph: MapGraph, engine: ActionEngine,
		port_control: Dictionary, side: int) -> Dictionary:
	var bergen := graph.place_hex("Bergen")
	var german := 1 - side
	var force := _n3_submarine(state, side)
	# "If the Sub force is already in Bergen, treat as CONTACT instead."
	if not force.is_empty() and bergen != Vector2i.MAX \
			and Vector2i(int(force.get("q", 0)), int(force.get("r", 0))) == bergen:
		var as_contact := _n3_contact(state, graph, side)
		(as_contact["log"] as Array).push_front("Solitario AI N3 - SR: il Sommergibile "
			+ "e' gia' in Bergen, quindi il risultato vale come CONTATTO.")
		return as_contact
	# "Place the Submarine stealth force in a hex with a German TF... If more
	# than one option for placement, choose the hex nearest Bergen."
	var best := Vector2i.MAX
	var best_distance := 1 << 30
	for tf in state.task_forces:
		if tf.side != german or tf.completed:
			continue
		var hexes := tf.trajectory.hexes()
		if tf.trajectory.is_station():
			hexes = [tf.trajectory.station_hex] as Array[Vector2i]
		for h in hexes:
			if not Stealth.can_place_at(state, graph, port_control, side, h):
				continue
			var d := Hex.distance(h, bergen) if bergen != Vector2i.MAX else 0
			if d < best_distance:
				best_distance = d
				best = h
	if best == Vector2i.MAX:
		var no := _empty("Solitario AI N3 - SR: nessun esagono con una TF tedesca "
			+ "dove il Sommergibile possa essere piazzato; il britannico Passa.")
		no["pass_initiative"] = true
		return no
	var out := _empty("")
	if force.is_empty():
		force = Stealth.place(state, side, Stealth.Kind.SUBMARINE, best,
			"Sommergibile britannico rientrato in gioco con un risultato SR (p.26)")
		(out["log"] as Array).append(
			"Solitario AI N3 - SR: il Sommergibile rientra in gioco in %s." % str(best))
	var recon := Stealth.recon(state, graph, port_control, force, best)
	(out["log"] as Array).append_array(recon.get("log", []))
	if not bool(recon.get("ok", false)):
		(out["log"] as Array).append("Solitario AI N3 - SR: Ricognizione rifiutata (%s)."
			% String(recon.get("reason", "")))
	out["ok"] = true
	out["pass_initiative"] = true
	return out


## 'X' - PORTARE IN BATTAGLIA (p.26).
##
## Il bersaglio si misura DAL SOMMERGIBILE, non dalla TF che attacca: e' la
## clausola che rende la 'X' diversa da una caccia generica.
static func _n3_x(state: GameState, graph: MapGraph, engine: ActionEngine,
		side: int) -> Dictionary:
	var out_log: Array[String] = []
	# "Select a British TF with a BB in it. If none, create a new TF in Scapa
	# Flow (place 2 BBs, 1BC, and 2CAs in it)."
	var tf := _shortest_force_with_type(state, side, "BB")
	if tf == null:
		tf = _create_force_at(state, graph, side, "Scapa Flow",
			["Nelson", "Rodney", "Renown", "Norfolk", "Suffolk"], false)
		out_log.append("Solitario AI N3 - X: nessuna TF britannica con una BB, "
			+ "quindi ne entra una nuova a Scapa Flow con 2 BB, 1 BC e 2 CA.")
	# "First, remove all Damaged British ships from TFs (if this empties a TF,
	# remove that TF from play)."
	_remove_damaged_ships(state, side)
	for loss in state.remove_eliminated_forces("Solitario AI N3 - X"):
		out_log.append("Solitario AI N3 - X: %s resta senza navi e lascia la mappa."
			% String(loss.get("tf_name", "Task Force")))
	if not state.task_forces.has(tf) or tf.completed:
		tf = _shortest_force_with_type(state, side, "BB")
	if tf == null:
		var no := _empty("Solitario AI N3 - X: nessuna TF britannica rimasta; Passare.")
		(no["log"] as Array).append_array(out_log)
		no["pass_initiative"] = true
		return no
	# "targeting a German TF nearest to the Submarine force (if the Submarine
	# force is not on the map, nearest to Bergen instead)"
	var force := _n3_submarine(state, side)
	var origin := graph.place_hex("Bergen")
	var origin_note := "a Bergen, perche' il Sommergibile non e' sulla mappa"
	if not force.is_empty():
		origin = Vector2i(int(force.get("q", 0)), int(force.get("r", 0)))
		origin_note = "al Sommergibile in %s" % str(origin)
	var target := _nearest_enemy_to_hex(state, side, origin)
	if target == null:
		var none := _empty("Solitario AI N3 - X: nessuna TF tedesca da portare in "
			+ "Battaglia; il britannico Passa.")
		(none["log"] as Array).append_array(out_log)
		none["pass_initiative"] = true
		return none
	var decision := _attack_or_route_selected(state, graph, engine, tf, target,
		"Solitario AI N3 - X: bersaglio piu' vicino %s" % origin_note)
	(decision["log"] as Array).append_array(out_log)
	# "Time Lapse: Remove segments nearest to Scapa Flow." E' la frase al
	# contrario di tutte le altre, ed e' il motivo per cui la preferenza dello
	# Scorrere del Tempo ha una direzione.
	decision["time_lapse_goal"] = graph.place_hex("Scapa Flow")
	decision["time_lapse_prefer_near"] = true
	return decision


## La forza Furtiva Sommergibile di una parte, o {} se non e' in gioco.
static func _n3_submarine(state: GameState, side: int) -> Dictionary:
	for f in Stealth.forces_of(state, side):
		if int(f.get("kind", -1)) == Stealth.Kind.SUBMARINE:
			return f
	return {}


## La TF di una parte che occupa un esagono, o null.
static func _force_in_hex(state: GameState, side: int, h: Vector2i) -> TaskForce:
	if h == Vector2i.MAX:
		return null
	for tf in state.forces_of(side):
		if tf.trajectory.occupies(h):
			return tf
	return null


static func _n4(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"C":
			var tf_c := _shortest_force_with_convoy(state, side)
			if tf_c == null:
				tf_c = _first_damaged_force(state, side)
			if tf_c == null:
				var air := _best_legal_action(state, engine, side, "AIR_STRIKE")
				if bool(air["ok"]):
					return air
				tf_c = _longest_force(state, side)
			var port := "Methil" if _has_convoy(tf_c) else "Scapa Flow"
			return _complete_or_route_to_port(state, graph, port_control, tf_c, port,
				"Solitario AI N4: Completamento britannico")
		"CONV":
			# p.29: "If the R4 Action Table result was garnered previously,
			# treat this as 'R4' instead."
			if _n4_r4_count(state) > 0:
				var as_r4 := _n4_r4(state, graph, engine, port_control, side)
				as_r4["log"].append("Solitario AI N4: R4 e' gia' uscito, quindi il risultato Convoglio diventa un R4.")
				return as_r4
			var convoy := _shortest_force_with_convoy(state, side)
			if convoy == null:
				convoy = _create_force_at(state, graph, side, "Bergen",
					["Convoy x3"], false)
			return _complete_or_route_to_port(state, graph, port_control, convoy,
				"Methil", "Solitario AI N4: Convoglio britannico")
		"MINE":
			return _n4_mines(state, graph, engine, port_control, side)
		"R4":
			return _n4_r4(state, graph, engine, port_control, side)
		"SA":
			var stealth := _best_legal_action(state, engine, side, "STEALTH_ATTACK")
			if bool(stealth["ok"]):
				stealth["log"].append("Solitario AI N4: Attacco Furtivo.")
				return stealth
			var no := _empty("Solitario AI N4: nessun bersaglio furtivo; All Pass.")
			no["pass_initiative"] = true
			return no
		"X":
			return _n4_x(state, graph, engine, port_control, side)
	return _air_or_attack(state, graph, engine, side)


## 'Mine' di N4 (p.30): l'ultima casella che l'audit dichiarava come buco.
##
## La procedura ha tre gradini, e ognuno aspettava un pezzo che adesso c'e': la
## forza Furtiva Mine, il marcatore Base Aerea, e la Base Aerea come fonte di un
## Attacco Aereo.
static func _n4_mines(state: GameState, graph: MapGraph, engine: ActionEngine,
		port_control: Dictionary, side: int) -> Dictionary:
	var out := _empty("")
	var roll := state.rng.d6("Solitario N4 esagono delle Mine")
	var place := "Bergen" if roll == 1 else ("Trondheim" if roll <= 3 else "Narvik")
	var h := graph.place_hex(place)
	(out["log"] as Array).append("Solitario AI N4 - Mine: 1d6=%d -> l'esagono e' %s."
		% [roll, place])
	if h == Vector2i.MAX:
		(out["log"] as Array).append("Solitario AI N4 - Mine: %s non e' un luogo di "
			% place + "questa mappa; il britannico Passa.")
		out["pass_initiative"] = true
		return out
	# "se l'esagono scelto non ha una forza furtiva Mine britannica, piazzane una"
	var mines: Dictionary = {}
	for f in Stealth.forces_of(state, side):
		if int(f.get("kind", -1)) == Stealth.Kind.MINES \
				and Vector2i(int(f.get("q", 0)), int(f.get("r", 0))) == h:
			mines = f
	if mines.is_empty():
		var placed := Stealth.place(state, side, Stealth.Kind.MINES, h,
			"Mine britanniche posate dal risultato Mine di N4 (p.30)")
		(out["log"] as Array).append_array(
			_recon_informs(state, graph, port_control, placed, h))
		_n4_international_incident(state, out)
		out["ok"] = true
		out["pass_initiative"] = true
		state.changed.emit()
		return out
	# "Se ha gia' una forza Mine, quella forza esegue un Attacco Furtivo contro
	# una TF tedesca NELL'esagono."
	var targets := Stealth.targets_for(state, mines)
	if not targets.is_empty():
		var target := targets[0]
		for t in targets:
			if _target_score(t) > _target_score(target):
				target = t
		out["ok"] = true
		out["action_key"] = "STEALTH_ATTACK"
		out["active"] = null
		out["active_stealth"] = mines
		out["target"] = target
		out["target_hex"] = h
		(out["log"] as Array).append(("Solitario AI N4 - Mine: le Mine ci sono gia', "
			+ "quindi eseguono un Attacco Furtivo contro %s in %s.")
			% [target.display_name(), str(h)])
		return out
	# "Se non c'e' nessuna TF tedesca nell'esagono, o se l'attacco non e'
	# eseguibile, piazza un marcatore di base aerea britannica nell'esagono."
	if not AirBase.at(state, h):
		AirBase.place(state, side, h,
			"Base Aerea britannica posata dal risultato Mine di N4 (p.30)")
		(out["log"] as Array).append("Solitario AI N4 - Mine: nessun bersaglio per le "
			+ "Mine, quindi entra un marcatore Base Aerea britannica in %s." % str(h))
		_n4_international_incident(state, out)
		out["ok"] = true
		out["pass_initiative"] = true
		state.changed.emit()
		return out
	# "Se nell'esagono c'e' gia' un marcatore di base aerea, piazza invece un
	# segnalino Contatto sul bersaglio."
	var nearest: Array[TaskForce] = []
	var best := 1 << 30
	for tf in state.forces_of(1 - side):
		if tf.completed:
			continue
		var d := Hex.distance(_anchor_hex(tf), h)
		if d < best:
			best = d
			nearest = [tf] as Array[TaskForce]
		elif d == best:
			nearest.append(tf)
	for tf in nearest:
		var where := _closest_hex_of(tf, h)
		tf.trajectory.set_contact_at(where, true)
		(out["log"] as Array).append("Solitario AI N4 - Mine: segnalino Contatto su "
			+ "%s in %s." % [tf.display_name(), str(where)])
	if nearest.is_empty():
		(out["log"] as Array).append("Solitario AI N4 - Mine: base aerea gia' "
			+ "presente e nessuna TF tedesca a cui attaccare un Contatto.")
	_n4_international_incident(state, out)
	out["ok"] = true
	out["pass_initiative"] = true
	state.changed.emit()
	return out


static func _n4_international_incident(state: GameState, out: Dictionary) -> void:
	var n := int(state.solo_counters.get("n4_international_incidents", 0)) + 1
	state.solo_counters["n4_international_incidents"] = n
	(out["log"] as Array).append("Incidente Internazionale numero %d." % n)


## La Ricognizione che accompagna una posa: assegna Informazioni alle TF nemiche
## nell'esagono. N2 lo vieta esplicitamente ("this is not Recon"), N4 no.
static func _recon_informs(state: GameState, graph: MapGraph,
		port_control: Dictionary, force: Dictionary, h: Vector2i) -> Array[String]:
	var out: Array[String] = []
	var done := Stealth.recon(state, graph, port_control, force, h)
	for line_v: Variant in done.get("log", []):
		out.append(String(line_v))
	return out


## L'Attacco Aereo dichiarato da una base aerea, nella forma che il ciclo sa
## risolvere. RB p.27: la base e' la TF Attiva, il Punto di Lancio e' il suo
## esagono, e non c'e' nessuna Traiettoria da accorciare.
static func _air_strike_from_base(strike: Dictionary, out: Dictionary,
		note: String) -> Dictionary:
	var target: TaskForce = strike["target"]
	out["ok"] = true
	out["action_key"] = "AIR_STRIKE"
	out["active"] = null
	out["active_air_base"] = strike["base"]
	out["target"] = target
	out["launch_hex"] = strike["launch_hex"]
	out["target_hex"] = strike["target_hex"]
	(out["log"] as Array).append("%s in %s contro %s."
		% [note, str(strike["launch_hex"]), target.display_name()])
	return out


## Quante volte e' gia' uscito il risultato R4 di N4. Tre procedure diverse
## dipendono da questo conto - R4 stesso, Convoglio e X - quindi il contatore
## e' uno solo e sta nello stato, che e' anche l'unico posto in cui sopravvive
## a un salvataggio.
static func _n4_r4_count(state: GameState) -> int:
	return int(state.solo_counters.get("n4_r4_results", 0))


static func _n4_note_r4(state: GameState) -> int:
	var n := _n4_r4_count(state) + 1
	state.solo_counters["n4_r4_results"] = n
	return n


## AC Solo scenarios 2022 p.30, primo R4: "If a German DD Squadron has not yet
## completed in Trondheim, create a third new British TF in Methil".
static func _n4_german_dd_completed_at(state: GameState, port_name: String) -> bool:
	for tf in state.task_forces:
		if tf.side != TaskForce.Side.KRIEGSMARINE or not tf.completed:
			continue
		if tf.completed_port != port_name:
			continue
		for ship_name_v: Variant in tf.completed_ships:
			if String(ship_name_v).contains("DD"):
				return true
	return false


static func _n4_british_completed_at(state: GameState, port_name: String) -> bool:
	for tf in state.task_forces:
		if tf.side == TaskForce.Side.ROYAL_NAVY and tf.completed \
				and tf.completed_port == port_name:
			return true
	return false


## N5 Meglio Tardi che Mai, Tabella di Azione Tedesca di p.33 letta sulla
## pagina renderizzata. Il giocatore e' il BRITANNICO; queste sono le procedure
## dell'avversario immaginario tedesco, che non parte con nessuna TF in gioco.
##
## Prima N5 non aveva nessuna policy propria: cadeva nel ripiego generico in
## fondo a `execute_code`, quindi la 'A' non piazzava nessuna Base Aerea, la
## 'Conv' non tirava per il porto norvegese, e soprattutto la fine stampata
## DENTRO la 'X' non veniva mai verificata.
static func _n5(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"A":
			return _n5_air_strike(state, graph, engine, port_control, side)
		"C":
			return _n5_completion(state, graph, port_control, side)
		"CONV":
			return _n5_convoy(state, graph, port_control, side)
		"X":
			return _n5_bring_on_battle(state, graph, engine, side)
	return _air_or_attack(state, graph, engine, side)


## 'A' - ATTACCO AEREO (p.33).
##
## Col Meteo Cattivo e' tutta posa di marcatori, e N5 comincia col Meteo
## Cattivo. Col Meteo Buono arriva al passo Bersaglio, e li' serve una cosa che
## il motore non ha: una Base Aerea che LANCI un Attacco Aereo (RB p.27).
## Quella resta dichiarata.
static func _n5_air_strike(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	var out := _empty("")
	var british := 1 - side
	if state.weather == TimeLapse.Weather.BAD:
		# "Place a German Airbase marker in Trondheim. If one is already there,
		# place one in Narvik. If a German airbase is already in Narvik, place a
		# Contact marker on one British TF in Air Strike range."
		var placed := false
		for place in ["Trondheim", "Narvik"]:
			var h := graph.place_hex(place)
			if h == Vector2i.MAX:
				(out["log"] as Array).append(
					"Solitario AI N5 - A: %s non e' un luogo di questa mappa." % place)
				continue
			if AirBase.at(state, h, side):
				continue
			# "However, if a British Airbase marker is in the placement hex,
			# remove the British marker and do not place a German marker there."
			if AirBase.at(state, h, british):
				AirBase.remove_at(state, h, british)
				(out["log"] as Array).append(("Solitario AI N5 - A: a %s c'era un "
					+ "marcatore Base Aerea britannico: si toglie quello e non se ne "
					+ "piazza uno tedesco.") % place)
				placed = true
				break
			AirBase.place(state, side, h,
				"Base Aerea tedesca posata dal risultato A di N5 (p.33)")
			(out["log"] as Array).append(
				"Solitario AI N5 - A: marcatore Base Aerea tedesca a %s %s."
				% [place, str(h)])
			placed = true
			break
		if not placed:
			# Trondheim e Narvik hanno gia' una base tedesca: si passa al Contatto.
			var touched := _n5_contact_in_air_range(state, graph, side, out)
			if not touched:
				(out["log"] as Array).append("Solitario AI N5 - A: basi aeree gia' a "
					+ "Trondheim e Narvik, e nessuna TF britannica a portata: nessun "
					+ "segnalino Contatto da attaccare.")
		_n5_international_incident(state, out)
		out["ok"] = true
		out["pass_initiative"] = true
		state.changed.emit()
		return out
	# METEO BUONO
	if AirBase.count_of(state, side) == 0:
		var trondheim := graph.place_hex("Trondheim")
		if trondheim != Vector2i.MAX:
			AirBase.place(state, side, trondheim,
				"Base Aerea tedesca posata dal risultato A di N5 col Meteo Buono (p.33)")
			(out["log"] as Array).append("Solitario AI N5 - A: col Meteo Buono e "
				+ "nessuna base sulla mappa, ne entra una a Trondheim.")
		_n5_international_incident(state, out)
		out["ok"] = true
		out["pass_initiative"] = true
		state.changed.emit()
		return out
	# "Target: Select a British TF in range of a German air base (if more than
	# one target, choose the shortest Trajectory). If none in range, treat this
	# as an 'X' result instead."
	var strike := AirBase.best_strike(state, graph, engine, side)
	if strike.is_empty():
		var as_x := _n5_bring_on_battle(state, graph, engine, side)
		(as_x["log"] as Array).push_front("Solitario AI N5 - A: nessuna TF "
			+ "britannica a portata di una base aerea tedesca, quindi il risultato "
			+ "vale come 'X'.")
		return as_x
	return _air_strike_from_base(strike, out,
		"Solitario AI N5 - A: Attacco Aereo dalla base aerea tedesca")


## "place a Contact marker on one British TF in Air Strike range" (p.33).
static func _n5_contact_in_air_range(state: GameState, graph: MapGraph,
		side: int, out: Dictionary) -> bool:
	var target := AirBase.target_in_range(state, side, 1 - side)
	if target == null:
		return false
	var h := _anchor_hex(target)
	for m in AirBase.of_side(state, side):
		var base_hex := AirBase.hex_of(m)
		var hexes := target.trajectory.hexes()
		if target.trajectory.is_station():
			hexes = [target.trajectory.station_hex] as Array[Vector2i]
		for th in hexes:
			if Hex.distance(base_hex, th) <= AirBase.STRIKE_RANGE:
				h = th
				break
	target.trajectory.set_contact_at(h, true)
	(out["log"] as Array).append(
		"Solitario AI N5 - A: segnalino Contatto su %s in %s, a portata di una "
		% [target.display_name(), str(h)] + "base aerea tedesca.")
	return true


## 'C' - AZIONE DI COMPLETAMENTO (p.33).
static func _n5_completion(state: GameState, graph: MapGraph,
		port_control: Dictionary, side: int) -> Dictionary:
	var tf := _shortest_force_with_convoy(state, side)
	var why := "una TF tedesca con un Convoglio"
	if tf == null:
		tf = _first_damaged_force(state, side)
		why = "nessun Convoglio: una TF con una nave Danneggiata"
	if tf == null:
		tf = _longest_force(state, side)
		why = "nessuna Danneggiata: la Traiettoria tedesca piu' lunga"
	if tf == null:
		# "If no German TFs are in play, treat as a 'Convoy' result instead."
		var as_convoy := _n5_convoy(state, graph, port_control, side)
		(as_convoy["log"] as Array).push_front("Solitario AI N5 - C: nessuna TF "
			+ "tedesca in gioco, quindi il risultato vale come 'Convoglio'.")
		return as_convoy
	var port := "Kiel"
	if _has_convoy(tf):
		# "it attempts to complete in Narvik... However, if a British Convoy
		# already performed a successful Completion action in Narvik, the German
		# Convoy attempts to complete in Trondheim instead."
		port = "Trondheim" if _n5_british_convoy_completed_at(state, side, "Narvik") \
			else "Narvik"
	var out := _complete_or_route_to_port(state, graph, port_control, tf, port,
		"Solitario AI N5 - C (%s): Completamento a %s" % [why, port])
	out["time_lapse_goal"] = graph.place_hex(port)
	if bool(out.get("completion", false)):
		_n5_international_incident(state, out)
	return out


## 'Convoglio' (p.33). Il porto lo sceglie un dado, non la geografia.
static func _n5_convoy(state: GameState, graph: MapGraph,
		port_control: Dictionary, side: int) -> Dictionary:
	var out := _empty("")
	var tf := _shortest_force_with_convoy(state, side)
	if tf == null:
		# "create a new TF in Kiel with a Convoy and a DD Squadron... If a DD
		# Squadron is already in play, place only the Convoy in the TF."
		var ships: Array[String] = ["Convoy x3"]
		if not _n5_has_dd_squadron(state, side):
			ships.append("DD Squadron")
		else:
			(out["log"] as Array).append("Solitario AI N5 - Convoglio: uno Squadrone "
				+ "DD e' gia' in gioco, quindi la nuova TF porta solo il Convoglio.")
		tf = _create_force_at(state, graph, side, "Kiel", ships, false)
		(out["log"] as Array).append(
			"Solitario AI N5 - Convoglio: nuova TF tedesca a Kiel.")
	if tf == null:
		out["log"].append("Solitario AI N5 - Convoglio: nessuna TF creabile; Passare.")
		out["pass_initiative"] = true
		return out
	# "To determine which port, roll a die: 0-3 Trondheim, 4-6 Narvik.
	# Modifier: -1 if British performed a successful Completion action in or
	# adjacent to Trondheim."
	var roll := state.rng.d6("Solitario N5 porto del Convoglio")
	var modifier := 0
	if _n5_british_completed_in_or_next_to(state, graph, side, "Trondheim"):
		modifier = -1
	var total := roll + modifier
	var port := "Trondheim" if total <= 3 else "Narvik"
	(out["log"] as Array).append(("Solitario AI N5 - Convoglio: 1d6=%d%s -> %d, "
		+ "quindi il porto e' %s.") % [roll,
		"" if modifier == 0 else " %+d (Completamento britannico a Trondheim o "
			% modifier + "adiacente)", total, port])
	var done := _complete_or_route_to_port(state, graph, port_control, tf, port,
		"Solitario AI N5 - Convoglio verso %s" % port)
	done["log"] = (out["log"] as Array) + (done["log"] as Array)
	done["time_lapse_goal"] = graph.place_hex(port)
	if bool(done.get("completion", false)):
		_n5_international_incident(state, done)
	return done


## 'X' - PORTARE IN BATTAGLIA (p.33). Porta dentro una fine stampata: se
## l'unico bersaglio e' una Stazione a Scapa Flow, l'azione e' annullata e lo
## scenario finisce.
static func _n5_bring_on_battle(state: GameState, graph: MapGraph,
		engine: ActionEngine, side: int) -> Dictionary:
	var out := _empty("")
	_remove_damaged_ships(state, side)
	for loss in state.remove_eliminated_forces("Solitario AI N5 - X"):
		(out["log"] as Array).append("Solitario AI N5 - X: %s resta senza navi e "
			% String(loss.get("tf_name", "Task Force")) + "lascia la mappa.")
	var tf := _best_non_convoy(state, side)
	if tf == null:
		tf = _create_unidentified_at(state, graph, side, "Kiel")
		(out["log"] as Array).append("Solitario AI N5 - X: nessuna TF tedesca senza "
			+ "Convoglio, quindi ne entra una NON IDENTIFICATA a Kiel.")
	if tf == null:
		out["log"].append("Solitario AI N5 - X: nessuna TF disponibile; Passare.")
		out["pass_initiative"] = true
		return out
	# "If the selected TF has a BC or PB in it, roll a die: if EVEN, it performs
	# a Trajectory action to the nearest Denmark Strait port hex... Then, a
	# Completion action."
	if _has_type(tf, "BC") or _has_type(tf, "PB"):
		var roll := state.rng.d6("Solitario N5 X con BC o PB")
		if roll % 2 == 0:
			var goal := _denmark_strait_reference(graph)
			var route := _complete_or_route_to_port(state, graph, {}, tf,
				"Denmark Strait",
				"Solitario AI N5 - X: 1d6=%d PARI, rotta verso il Denmark Strait" % roll)
			if not bool(route.get("ok", false)) and goal != Vector2i.MAX:
				route = _route_toward_hex(state, graph, tf, goal,
					"Solitario AI N5 - X: 1d6=%d PARI, rotta verso il Denmark Strait"
						% roll)
				if bool(route.get("ok", false)):
					route["follow_up"] = {"kind": "completion",
						"port_name": "Denmark Strait",
						"note": "Solitario AI N5 - X: Completamento nel Denmark Strait"}
			route["log"] = (out["log"] as Array) + (route["log"] as Array)
			route["time_lapse_goal"] = graph.place_hex("Kiel")
			route["time_lapse_prefer_near"] = true
			return route
		(out["log"] as Array).append("Solitario AI N5 - X: 1d6=%d DISPARI, quindi "
			% roll + "si prosegue col Portare in Battaglia.")
	# "the selected TF performs actions designed to bring on a Battle targeting
	# the nearest British TF with a Convoy. If none in play, it targets the
	# nearest TF."
	var target := _best_convoy_target(state, side, tf)
	if target == null:
		target = _nearest_enemy_to_hex(state, side, _anchor_hex(tf))
	if target == null:
		out["log"].append("Solitario AI N5 - X: nessuna TF britannica da prendere "
			+ "di mira; il tedesco Passa.")
		out["pass_initiative"] = true
		return out
	# "If the only target is a Station in Scapa Flow (or has but one segment and
	# it is in Scapa Flow), this action is cancelled and the scenario ends."
	if _n5_only_target_is_scapa(state, graph, side):
		state.solo_ended = true
		state.solo_end_reason = ("L'unico bersaglio britannico e' una Stazione a "
			+ "Scapa Flow: l'azione 'X' e' annullata e lo scenario finisce (p.33).")
		var over := _empty("Solitario AI N5 - X: LO SCENARIO FINISCE. "
			+ state.solo_end_reason)
		(over["log"] as Array).append_array(out["log"] as Array)
		over["ok"] = true
		over["turn_kind"] = "end"
		over["end_scenario"] = true
		return over
	var decision := _attack_or_route_selected(state, graph, engine, tf, target,
		"Solitario AI N5 - X: Portare in Battaglia")
	decision["log"] = (out["log"] as Array) + (decision["log"] as Array)
	# "Time Lapse: Remove segments nearest to Kiel."
	decision["time_lapse_goal"] = graph.place_hex("Kiel")
	decision["time_lapse_prefer_near"] = true
	return decision


## Ogni bersaglio britannico e' una Stazione a Scapa Flow, oppure una
## Traiettoria di un solo segmento a Scapa Flow? (p.33)
static func _n5_only_target_is_scapa(state: GameState, graph: MapGraph,
		side: int) -> bool:
	var scapa := graph.place_hex("Scapa Flow")
	if scapa == Vector2i.MAX:
		return false
	var any := false
	for tf in state.forces_of(1 - side):
		if tf.completed:
			continue
		any = true
		var t := tf.trajectory
		if t.is_station() and t.station_hex == scapa:
			continue
		if not t.is_station() and t.length() == 1 and t.occupies(scapa):
			continue
		return false
	return any


static func _n5_has_dd_squadron(state: GameState, side: int) -> bool:
	for tf in state.forces_of(side):
		for s in tf.ships:
			if s.kind == Ship.Kind.DD_SQUADRON and not s.sunk:
				return true
	return false


## Un Convoglio britannico ha gia' Completato in quel porto? (p.33)
static func _n5_british_convoy_completed_at(state: GameState, side: int,
		port_name: String) -> bool:
	var british := 1 - side
	for tf in state.task_forces:
		if tf.side != british or not tf.completed:
			continue
		if String(tf.completed_port) != port_name:
			continue
		for name_v: Variant in tf.completed_ships:
			if String(name_v).begins_with("Convoy"):
				return true
	return false


## Il britannico ha Completato NEL porto o in un esagono ADIACENTE? E' il
## modificatore -1 del dado del Convoglio, e la clausola "adiacente" viene dal
## riquadro di p.32 che permette lo sbarco accanto a Narvik e Trondheim.
static func _n5_british_completed_in_or_next_to(state: GameState,
		graph: MapGraph, side: int, port_name: String) -> bool:
	if _n5_british_convoy_completed_at(state, side, port_name):
		return true
	# Uno sbarco in Norvegia non scrive `completed_port`, perche' la Task Force
	# del giocatore resta in gioco: la traccia sta in `Norway.landings_of`.
	return Norway.landed_in_or_next_to(state, 1 - side, graph.place_hex(port_name))


## Il riquadro verde 'IC': Incidente Internazionale. In N5 il fascicolo non gli
## assegna nessun effetto stampato - non e' un modificatore della Tabella delle
## Azioni ne' un termine dell'Esito di p.34 - quindi si conta e si dichiara.
static func _n5_international_incident(state: GameState, out: Dictionary) -> void:
	var n := int(state.solo_counters.get("n5_international_incidents", 0)) + 1
	state.solo_counters["n5_international_incidents"] = n
	(out["log"] as Array).append(("Incidente Internazionale numero %d. In N5 il "
		+ "fascicolo non gli assegna nessun effetto stampato.") % n)


## N6 (AC Solo scenarios 2022 pp.36-38). Il giocatore e' britannico; le tabelle
## muovono il tedesco, che NON parte con nessuna Task Force in gioco.
##
## Due risultati portano dentro la propria condizione di fine, ed e' il "It may
## also end by the German Action Table" del riquadro The End: la 'T' finisce lo
## scenario se due Convogli tedeschi hanno Completato in Norvegia, la 'X' se
## tre o piu' navi tedesche sono state affondate o distrutte. Prima N6 non
## aveva nessuna policy propria e cadeva nel ripiego generico, quindi nessuna
## delle due veniva mai verificata.
static func _n6(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"A":
			# p.37: col Meteo Cattivo la 'A' diventa una 'X'. Il ramo di Meteo
			# Buono chiede le Basi Aeree tedesche, che non sono modellate.
			if state.weather == TimeLapse.Weather.BAD:
				var as_x := _n6("X", state, graph, engine, port_control, side)
				as_x["log"].append("Solitario AI N6: Meteo Cattivo, la 'A' diventa una 'X'.")
				return as_x
			var air := _best_legal_action(state, engine, side, "AIR_STRIKE")
			if bool(air["ok"]):
				air["log"].append("Solitario AI N6: Attacco Aereo tedesco.")
				return air
			return _marker_not_modeled("Solitario AI N6 - A: segnalino Base Aerea tedesca a Bergen o Trondheim")
		"C":
			return _n6_completion(state, graph, engine, port_control, side)
		"T":
			return _n6_trajectory(state, graph, engine, port_control, side)
		"X":
			return _n6_intercept(state, graph, engine, port_control, side)
	return _air_or_attack(state, graph, engine, side)


## Quanti Convogli tedeschi hanno Completato in un porto norvegese. E' il conto
## che chiude lo scenario sulla 'T' e che sceglie la riga della Tabella Azioni.
static func _n6_german_convoys_completed_in_norway(state: GameState) -> int:
	var norwegian := ["Bergen", "Trondheim", "Narvik"]
	var n := 0
	for tf in state.task_forces:
		if tf.side != TaskForce.Side.KRIEGSMARINE or not tf.completed:
			continue
		if not norwegian.has(tf.completed_port):
			continue
		for ship_name_v: Variant in tf.completed_ships:
			if String(ship_name_v).contains("Convoy"):
				n += 1
				break
	return n


static func _n6_end(state: GameState, reason: String) -> Dictionary:
	state.solo_ended = true
	state.solo_end_reason = reason
	var out := _empty("Solitario AI N6 - FINE SCENARIO: %s" % reason)
	out["ok"] = true
	out["turn_kind"] = "end"
	out["end_scenario"] = true
	return out


static func _n6_completion(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	var tf := _shortest_force_with_convoy(state, side)
	if tf == null:
		tf = _longest_force(state, side)
	if tf == null:
		# p.37: senza TF tedesche la 'C' diventa una 'A'; col Meteo Cattivo si
		# crea invece una TF a Wilhelmshaven con un Convoglio e una scorta
		# tirata sul dado.
		if state.weather != TimeLapse.Weather.BAD:
			var as_a := _n6("A", state, graph, engine, port_control, side)
			as_a["log"].append("Solitario AI N6: nessuna TF tedesca, la 'C' diventa una 'A'.")
			return as_a
		var escort_roll := state.rng.d6("Solitario N6 scorta del nuovo Convoglio")
		var used := _ship_names_in_play(state)
		var ships: Array[String] = ["Convoy x2"]
		var wanted := 1
		var type_code := "CA"
		if escort_roll >= 5:
			type_code = "CL"
			wanted = 2
		elif escort_roll >= 3:
			type_code = "CL"
		for i in wanted:
			var escort := _make_available_ship_from_pool(type_code, GE_TYPE_POOLS, used)
			if escort != null:
				ships.append(escort.name)
				used[escort.name] = true
		tf = _create_force_at(state, graph, side, "Wilhelmshaven", ships, false)
		if tf == null:
			return _empty("Solitario AI N6: Wilhelmshaven non e' nel grafo calibrato.")
	var port := "Wilhelmshaven"
	if _has_convoy(tf):
		port = _n6_convoy_destination(state)
	elif tf.unidentified:
		port = _nearest_named_port(graph, _anchor_hex(tf),
			["South America", "Murmansk"])
	return _complete_or_route_to_port(state, graph, port_control, tf, port,
		"Solitario AI N6: Completamento tedesco verso %s" % port)


## Riga "Convoglio" della Tabella della Traiettoria Tedesca (p.37): il porto di
## destinazione di un Convoglio tedesco si tira, non si sceglie.
static func _n6_convoy_destination(state: GameState) -> String:
	var roll := state.rng.d6("Solitario N6 porto del Convoglio")
	if roll <= 2:
		return "Bergen"
	if roll == 3:
		return "Trondheim"
	if roll <= 5:
		return "Trondheim"
	return "Narvik"


static func _n6_trajectory(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	if _n6_german_convoys_completed_in_norway(state) >= 2:
		return _n6_end(state, "Due Convogli tedeschi hanno Completato in Norvegia (p.37).")
	var removed := _remove_damaged_ships_of_side(state, side, "N6", "n6_removed_ships")
	var tf := _longest_force(state, side)
	if tf == null:
		tf = _create_unidentified_at(state, graph, side, "Wilhelmshaven")
	# p.38: con 15 segmenti gia' tracciati il tedesco Passa invece di estendere.
	if tf.length() >= 15:
		var passed := _empty("Solitario AI N6 - T: %s ha gia' 15 segmenti; il tedesco Passa."
			% tf.display_name())
		passed["ok"] = true
		passed["active"] = tf
		passed["turn_kind"] = "pass"
		passed["pass_initiative"] = true
		passed["time_lapse_before_pass"] = true
		(passed["log"] as Array).append_array(removed)
		return passed
	var goal := _n6_trajectory_goal(state, graph, tf, side)
	var route := _route_toward_hex(state, graph, tf, goal,
		"Solitario AI N6 - T: rotta tedesca")
	(route["log"] as Array).append_array(removed)
	return route


## Tabella della Traiettoria Tedesca (p.37): la destinazione si tira, e la riga
## dipende dalla lunghezza attuale della Traiettoria - salvo che la TF abbia un
## Convoglio, e allora si usa sempre la riga "Convoglio".
static func _n6_trajectory_goal(state: GameState, graph: MapGraph,
		tf: TaskForce, side: int) -> Vector2i:
	var roll := state.rng.d6("Solitario N6 Traiettoria tedesca")
	if _has_convoy(tf):
		return _port_hex(graph, _n6_convoy_destination_for_roll(roll))
	if tf.length() >= 8:
		if roll <= 2:
			return _port_hex(graph, "Gibilterra")   # le Azzorre non sono calibrate
		if roll <= 4:
			return _port_hex(graph, "South America")
		var convoy := _best_convoy_target(state, side, tf)
		return _anchor_hex(convoy) if convoy != null else _enemy_center(state, side)
	if roll <= 2:
		return _port_hex(graph, "Narvik")
	if roll <= 4:
		return _port_hex(graph, "Murmansk")         # Jan Mayen non e' calibrata
	if roll == 5:
		return _port_hex(graph, "Gibilterra")
	return _enemy_center(state, side)


static func _n6_convoy_destination_for_roll(roll: int) -> String:
	if roll <= 2:
		return "Bergen"
	if roll <= 5:
		return "Trondheim"
	return "Narvik"


static func _n6_intercept(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	if state.sunk_count(TaskForce.Side.KRIEGSMARINE) >= 3:
		return _n6_end(state,
			"Tre o piu' navi tedesche affondate o distrutte, Convogli compresi (p.38).")
	var tf := _best_non_convoy(state, side)
	if tf != null and _has_damaged(tf):
		tf = null
	if tf == null:
		tf = _create_unidentified_at(state, graph, side, "Kiel")
	var target := _best_convoy_target(state, side, tf)
	if target == null:
		target = _best_enemy_target(state, side, tf)
	if target == null:
		var as_a := _n6("A", state, graph, engine, port_control, side)
		as_a["log"].append("Solitario AI N6: nessuna TF britannica bersagliabile, la 'X' diventa una 'A'.")
		return as_a
	return _attack_or_route_selected(state, graph, engine, tf, target,
		"Solitario AI N6 - X: Intercettazione")


## Una corazzata tedesca e' uscita di scena? Affondata oppure entrata in porto
## con un Completamento: A1 mette le due cose sullo stesso piano (p.62).
static func _a1_german_bb_gone(state: GameState) -> bool:
	for tf in state.task_forces:
		if tf.side != TaskForce.Side.KRIEGSMARINE:
			continue
		if tf.completed:
			for ship_name_v: Variant in tf.completed_ships:
				var sh := ShipRoster.shared().make(String(ship_name_v))
				if sh != null and sh.type_code == "BB":
					return true
		for ship in tf.ships:
			if ship.sunk and ship.type_code == "BB":
				return true
	for loss_v: Variant in state.casualties:
		if int((loss_v as Dictionary).get("side", -1)) != TaskForce.Side.KRIEGSMARINE:
			continue
		for name_v: Variant in (loss_v as Dictionary).get("ships", []):
			var lost := ShipRoster.shared().make(String(name_v))
			if lost != null and lost.type_code == "BB":
				return true
	return false


static func _a1(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"C":
			var tf := _first_damaged_force(state, side)
			if tf == null:
				tf = _best_unidentified(state, side)
			if tf == null:
				tf = _shortest_force(state, side)
			if tf == null:
				return _air_or_attack(state, graph, engine, side)
			var port_name := ""
			if _has_damaged(tf):
				var p := _nearest_friendly_port(graph, port_control, side, _anchor_hex(tf))
				port_name = String(p.get("name", ""))
			else:
				port_name = _nearest_named_port(graph, _anchor_hex(tf), ["Narvik", "St. Nazaire"])
			return _complete_or_route_to_port(state, graph, port_control, tf, port_name,
				"Solitario AI A1: Completamento tedesco")
		"X":
			# p.62: "End? If a German BB has Completed or was sunk, the
			# scenario ends. Proceed to Debriefing." Non era verificata.
			if _a1_german_bb_gone(state):
				state.solo_ended = true
				state.solo_end_reason = ("Una BB tedesca e' stata affondata o ha "
					+ "Completato (p.62).")
				var over := _empty("Solitario AI A1 - FINE SCENARIO: %s"
					% state.solo_end_reason)
				over["ok"] = true
				over["turn_kind"] = "end"
				over["end_scenario"] = true
				return over
			var active := _nearest_force_to_convoy(state, side)
			if active == null:
				var r := state.rng.d6("Solitario A1 nuova TF X")
				active = _create_unidentified_at(state, graph, side,
					"Narvik" if r <= 3 else ("Trondheim" if r <= 5 else "St. Nazaire"))
			if _has_damaged(active):
				return _a1("C", state, graph, engine, port_control, side)
			var convoy := _best_convoy_target(state, side, active)
			if convoy == null:
				var no := _empty("Solitario AI A1: nessun Convoglio bersagliabile; tratta come C e sottrae 1 VP al giocatore.")
				state.add_vp(1 - side, -1.0, "A1: nessun Convoglio bersagliabile")
				no["pass_initiative"] = true
				return no
			return _attack_or_route_selected(state, graph, engine, active, convoy,
				"Solitario AI A1: X intercetta il Convoglio piu' vicino")
		_:
			return _air_or_attack(state, graph, engine, side)


static func _b1(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"A":
			if state.weather == TimeLapse.Weather.BAD:
				_remove_damaged_ships(state, side)
				return _b1("X" if state.rng.d6("Solitario B1 meteo cattivo A") % 2 == 0
					else "convoy", state, graph, engine, port_control, side)
			var air := _best_legal_action(state, engine, side, "AIR_STRIKE")
			if bool(air["ok"]):
				air["log"].append("Solitario AI B1: Attacco Aereo britannico col meteo buono.")
				return air
			var roll := state.rng.d6("Solitario B1 nessun bersaglio A")
			var hunter: TaskForce = null
			if roll % 2 == 0:
				hunter = _nearest_force_with_type(state, side, "CA", _enemy_center(state, side))
				if hunter == null:
					hunter = _create_force_at(state, graph, side, "Scapa Flow",
						["Birmingham", "Sheffield", "Berwick", "London"], false)
			else:
				hunter = _create_force_at(state, graph, side, "Gibilterra",
					["Malaya", "London", "Suffolk", "Victorious"], false)
			return _attack_or_route_selected(state, graph, engine, hunter,
				_best_enemy_target(state, side, hunter), "Solitario AI B1: A caccia la TF tedesca piu' vicina")
		"C":
			_remove_damaged_ships(state, side)
			var convoy := _shortest_force_with_convoy(state, side)
			if convoy == null:
				return _b1("convoy" if state.rng.d6("Solitario B1 C senza Convoglio") % 2 == 0
					else "A", state, graph, engine, port_control, side)
			return _complete_or_route_to_port(state, graph, port_control, convoy,
				_b1_convoy_destination(graph, convoy),
				"Solitario AI B1: Completamento Convoglio britannico")
		"E":
			return _b1_end_result(state, graph, engine, port_control, side)
		"X":
			# p.43: "End? If three British Convoys have successfully Completed,
			# the scenario ends." Il ramo X non lo verificava.
			if state.convoys_completed_for(TaskForce.Side.ROYAL_NAVY) >= 3:
				return _b1_scenario_end(state,
					"Tre Convogli britannici hanno Completato (p.43).")
			_remove_damaged_ships(state, side)
			var hunter_x := _nearest_heavy_without_convoy(state, side, _enemy_center(state, side))
			if hunter_x == null:
				hunter_x = _best_unidentified(state, side)
			if hunter_x == null:
				hunter_x = _create_unidentified_at(state, graph, side, "Scapa Flow")
			var target := _best_enemy_target(state, side, hunter_x)
			if target == null:
				return _b1("convoy", state, graph, engine, port_control, side)
			return _attack_or_route_selected(state, graph, engine, hunter_x, target,
				"Solitario AI B1: X intercetta la TF tedesca piu' vicina")
		_:
			var existing := _shortest_force_with_convoy(state, side)
			if existing != null:
				return _b1("C", state, graph, engine, port_control, side)
			var port := "New York" if state.rng.d6("Solitario B1 nuovo Convoglio") % 2 == 0 \
				else "Africa"
			var tf := _create_force_at(state, graph, side, port, ["Convoy x3"], false)
			return _complete_or_route_to_port(state, graph, port_control, tf,
				"Clyde", "Solitario AI B1: nuovo Convoglio verso Clyde/Liverpool")


## B3 Operazione Reno (AC Solo scenarios 2022 pp.49-53). Come N6, non aveva
## nessuna policy propria e cadeva nel ripiego generico: la condizione di fine
## che il fascicolo stampa dentro il risultato 'X' non veniva quindi mai
## verificata. E' il "It may also end as a result of the British Action Table"
## del riquadro The End.
static func _b3(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"A":
			_remove_damaged_ships(state, side)
			if state.weather == TimeLapse.Weather.BAD:
				var swing := state.rng.d6("Solitario B3 A col Meteo Cattivo")
				var branch := "X" if swing % 2 == 0 else "CONV"
				var bad := _b3(branch, state, graph, engine, port_control, side)
				bad["log"].append("Solitario AI B3: Meteo Cattivo, 1d6=%d: la 'A' diventa una '%s'."
					% [swing, branch])
				return bad
			var air := _best_legal_action(state, engine, side, "AIR_STRIKE")
			if bool(air["ok"]):
				air["log"].append("Solitario AI B3: Attacco Aereo britannico col Meteo Buono.")
				return air
			# p.52: senza bersaglio si va sulla 'X', ma NON con la Tabella di
			# Scelta: si tira questo dado dedicato.
			var pick := state.rng.d6("Solitario B3 A senza bersaglio")
			var hunter: TaskForce = null
			if pick <= 2:
				hunter = _nearest_force_with_type(state, side, "CA", _enemy_center(state, side))
			elif pick <= 4:
				hunter = _nearest_force_with_type(state, side, "CV", _enemy_center(state, side))
			else:
				hunter = _best_unidentified(state, side)
				if hunter == null:
					hunter = _create_unidentified_at(state, graph, side, "St. John's")
			if hunter == null:
				hunter = _nearest_heavy_without_convoy(state, side, _enemy_center(state, side))
			if hunter == null:
				return _b3("X", state, graph, engine, port_control, side)
			var no_target := _attack_or_route_selected(state, graph, engine, hunter,
				_best_enemy_target(state, side, hunter),
				"Solitario AI B3: nessun bersaglio aereo, 1d6=%d" % pick)
			return no_target
		"C":
			var convoy := _shortest_force_with_convoy(state, side)
			if convoy == null:
				convoy = _first_damaged_force(state, side)
			if convoy == null:
				return _b3("CONV", state, graph, engine, port_control, side)
			var port := _b1_convoy_destination(graph, convoy)
			if not _has_convoy(convoy):
				# "If a TF with a Damaged ship, the nearest British controlled
				# port." `_nearest_friendly_port` ritorna il porto intero, non
				# il solo nome.
				var nearest := _nearest_friendly_port(graph, port_control, side,
					_anchor_hex(convoy))
				if not nearest.is_empty():
					port = String(nearest.get("name", port))
			return _complete_or_route_to_port(state, graph, port_control, convoy, port,
				"Solitario AI B3: Completamento britannico verso %s" % port)
		"X":
			# "End? If the Bismarck is sunk or Completed, or three Convoys have
			# successfully Completed, the scenario ends."
			if _b3_bismarck_gone(state):
				return _b3_scenario_end(state,
					"La Bismarck e' affondata o ha Completato (p.53).")
			if state.convoys_completed >= 3:
				return _b3_scenario_end(state,
					"Tre Convogli hanno Completato con successo (p.53).")
			_remove_damaged_ships(state, side)
			var hunter_x := _nearest_heavy_without_convoy(state, side,
				_enemy_center(state, side))
			if hunter_x == null:
				hunter_x = _best_unidentified(state, side)
			if hunter_x == null:
				hunter_x = _create_unidentified_at(state, graph, side, "Scapa Flow")
			# "Which German target? ... 1-4 = select the TF with a BB in it;
			# 5-6 = select the nearest German TF."
			var which := state.rng.d6("Solitario B3 quale bersaglio tedesco")
			var target: TaskForce = null
			if which <= 4:
				target = _nearest_force_with_type(state, 1 - side, "BB",
					_anchor_hex(hunter_x))
			if target == null:
				target = _best_enemy_target(state, side, hunter_x)
			if target == null:
				return _b3("CONV", state, graph, engine, port_control, side)
			return _attack_or_route_selected(state, graph, engine, hunter_x, target,
				"Solitario AI B3 - X: Intercettazione (1d6=%d)" % which)
	# Risultato Convoglio.
	var existing := _shortest_force_with_convoy(state, side)
	if existing != null:
		var swing2 := state.rng.d6("Solitario B3 Convoglio in gioco")
		var branch2 := "X" if swing2 % 2 == 0 else "C"
		var redirect := _b3(branch2, state, graph, engine, port_control, side)
		redirect["log"].append("Solitario AI B3: c'e' gia' un Convoglio, 1d6=%d: diventa una '%s'."
			% [swing2, branch2])
		return redirect
	var fresh := _create_force_at(state, graph, side, "New York", ["Convoy x3"], false)
	var routed := _complete_or_route_to_port(state, graph, port_control, fresh,
		"Clyde", "Solitario AI B3: nuovo Convoglio da New York verso Clyde/Liverpool")
	routed["roll_again"] = true
	routed["log"].append("Solitario AI B3: dopo la Traiettoria si ritira sulla Tabella delle Azioni.")
	return routed


## La Bismarck e' fuori gioco? Affondata, oppure entrata in porto con un
## Completamento: il fascicolo mette le due cose sullo stesso piano.
static func _b3_bismarck_gone(state: GameState) -> bool:
	for tf in state.task_forces:
		if tf.completed and tf.completed_ships.has("Bismarck"):
			return true
		for ship in tf.ships:
			if ship.name == "Bismarck" and ship.sunk:
				return true
	for loss_v: Variant in state.casualties:
		for name_v: Variant in (loss_v as Dictionary).get("ships", []):
			if String(name_v).contains("Bismarck"):
				return true
	return false


static func _b3_scenario_end(state: GameState, reason: String) -> Dictionary:
	state.solo_ended = true
	state.solo_end_reason = reason
	var out := _empty("Solitario AI B3 - FINE SCENARIO: %s" % reason)
	out["ok"] = true
	out["turn_kind"] = "end"
	out["end_scenario"] = true
	return out


## Tabella di Azione Britannica di A2 "L'Ultima Battaglia"
## (AC Solo scenarios 2022 pp.67-68). Il britannico e' il bot; il giocatore e'
## il tedesco. Due delle quattro caselle portano una fine STAMPATA dello
## scenario, ed e' il motivo per cui questa policy esiste: senza di lei A2
## poteva finire solo per "il tedesco non ha piu' Task Force in gioco", che e'
## la condizione di p.63, non le due della Tabella.
static func _a2(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"A":
			# "Bad Weather: if the Weather is Bad, treat as an 'X' result."
			if state.weather == TimeLapse.Weather.BAD:
				var as_x := _a2("X", state, graph, engine, port_control, side)
				as_x["log"].append("Solitario AI A2 - A: Meteo Cattivo, trattata come una 'X'.")
				return as_x
			var air := _best_legal_action(state, engine, side, "AIR_STRIKE")
			if bool(air["ok"]):
				air["log"].append("Solitario AI A2 - A: Attacco Aereo col Meteo Buono.")
				return air
			# "No Target? ... treat as an 'X' result (and a 'c.' result on the
			# X Selection Table)": il fascicolo salta il tiro di scelta e
			# impone la riga 'c.', la TF piu' vicina con un CV.
			var no_target := _a2_interception(state, graph, engine, port_control, side, "c")
			no_target["log"].append(
				"Solitario AI A2 - A: nessun bersaglio aereo, 'X' con la riga 'c.' imposta.")
			return no_target
		"C":
			return _a2_completion(state, graph, engine, port_control, side)
		"E":
			return _a2_end_result(state, graph, engine, port_control, side)
		"X":
			return _a2_interception(state, graph, engine, port_control, side, "")
	return _a2_completion(state, graph, engine, port_control, side)


## Risultato 'E' (p.67). Le due meta' non sono simmetriche: col Meteo Cattivo
## si consuma un marker Rendezvous, col Meteo Buono un marker U-Boat, e i due
## rilanci vanno su caselle diverse ('X'/'C' contro 'A'/'C').
static func _a2_end_result(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	if state.weather == TimeLapse.Weather.BAD:
		var freed := state.remove_any_rendezvous()
		if freed == Vector2i.MAX:
			return _a2_scenario_end(state,
				"Meteo Cattivo e nessun marker Rendezvous da rimuovere (p.67).")
		var roll_bad := state.rng.d6("Solitario A2 rilancio E col Meteo Cattivo")
		var branch_bad := "X" if roll_bad % 2 == 0 else "C"
		var after_bad := _a2(branch_bad, state, graph, engine, port_control, side)
		after_bad["log"].append(
			"Solitario AI A2 - E, Meteo Cattivo: marker Rendezvous rimosso da %s (ne restano %d); 1d6=%d, diventa una '%s'."
			% [str(freed), state.active_rendezvous_count(), roll_bad, branch_bad])
		return after_bad
	var left := _a2_uboats(state)
	if left <= 0:
		return _a2_scenario_end(state,
			"Meteo Buono e nessun marker U-Boat da rimuovere (p.67).")
	state.solo_counters["a2_uboat_markers"] = left - 1
	var roll_good := state.rng.d6("Solitario A2 rilancio E col Meteo Buono")
	var branch_good := "A" if roll_good % 2 == 0 else "C"
	var after_good := _a2(branch_good, state, graph, engine, port_control, side)
	after_good["log"].append(
		"Solitario AI A2 - E, Meteo Buono: marker U-Boat rimosso (ne restano %d); 1d6=%d, diventa una '%s'."
		% [left - 1, roll_good, branch_good])
	return after_good


## Quanti marker U-Boat restano. Il fascicolo ne da' due gratis allo
## schieramento (p.65) e il motore ne tiene solo il CONTEGGIO: la pedina sulla
## mappa e' una lacuna dichiarata nel dato dello scenario.
static func _a2_uboats(state: GameState) -> int:
	return int(state.solo_counters.get("a2_uboat_markers", 0))


## Risultato 'C' (p.67). L'ordine e' quello stampato: prima si tolgono le navi
## britanniche Danneggiate, poi si guarda se servono Convogli nuovi, poi si
## sceglie il Convoglio con la Traiettoria piu' corta.
static func _a2_completion(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	_remove_damaged_ships(state, side)
	var note := ""
	if _a2_convoys_in_play(state, side) < 2:
		var fresh := _a2_new_convoy_force(state, graph, side)
		if not fresh.is_empty():
			var tf_new: TaskForce = fresh["tf"]
			return _complete_or_route_to_port(state, graph, port_control, tf_new,
				String(fresh["destination"]),
				"Solitario AI A2 - C: nuovo Convoglio %s (1d6=%d)"
					% [String(fresh["route"]), int(fresh["roll"])])
	var convoy := _shortest_force_with_convoy(state, side)
	if convoy == null:
		var passed := _empty(
			"Solitario AI A2 - C: nessuna TF britannica con un Convoglio, il britannico Passa.")
		passed["ok"] = true
		passed["turn_kind"] = "pass"
		passed["pass_initiative"] = true
		passed["time_lapse_before_pass"] = true
		return passed
	var port := _b1_convoy_destination(graph, convoy)
	return _complete_or_route_to_port(state, graph, port_control, convoy, port,
		"Solitario AI A2 - C: Completamento britannico verso %s%s" % [port, note])


## Quanti Convogli britannici sono in gioco. Il fascicolo conta i CONVOGLI, non
## le Task Force: una TF con due segnalini Convoglio ne vale due.
static func _a2_convoys_in_play(state: GameState, side: int) -> int:
	var total := 0
	for tf in state.forces_of(side):
		if tf.completed:
			continue
		for sh in tf.ships:
			if sh.kind == Ship.Kind.CONVOY and not sh.sunk:
				total += 1
	return total


## "New Convoy? If there are less than 2 Convoys in play, create and select a
## new TF and place a Convoy and a CA in it. Roll a die and find its starting
## port and destination port in the New Convoy TF table" (p.67).
static func _a2_new_convoy_force(state: GameState, graph: MapGraph,
		side: int) -> Dictionary:
	var roll := state.rng.d6("Solitario A2 TF Nuovo Convoglio")
	var origin := "Hvalfjordur"
	var destination := "Murmansk"
	if roll >= 6:
		origin = "Archangel"
		destination = "Hvalfjordur"
	elif roll >= 4:
		origin = "St. John's"
		destination = "Clyde"
	if not graph.ports.has(origin):
		return {}
	var ships: Array[String] = ["Convoy x2"]
	var escort := _make_available_ship("CA", _ship_names_in_play(state))
	if escort != null:
		ships.append(escort.name)
	var tf := _create_force_at(state, graph, side, origin, ships, false)
	return {
		"tf": tf,
		"roll": roll,
		"route": "%s -> %s" % [origin, destination],
		"destination": destination,
	}


## Risultato 'X' (pp.67-68). `forced_row` non vuoto salta il tiro sulla Tabella
## di Scelta: serve al risultato 'A' senza bersaglio aereo, che il fascicolo
## manda qui imponendo la riga 'c.'.
static func _a2_interception(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int,
		forced_row: String) -> Dictionary:
	# "End? If a German BB is sunk, or three German ships are sunk, or four
	# Convoys have successfully Completed, the scenario ends."
	var german := 1 - side
	if _a2_german_bb_sunk(state, german):
		return _a2_scenario_end(state, "Una corazzata tedesca e' affondata (p.67).")
	if state.sunk_count(german) >= 3:
		return _a2_scenario_end(state, "Tre navi tedesche sono affondate (p.67).")
	if state.convoys_completed >= 4:
		return _a2_scenario_end(state,
			"Quattro Convogli hanno Completato con successo (p.67).")
	_remove_damaged_ships(state, side)
	# Passo 1: se una TF con Convoglio non e' ancora arrivata, si allunga la sua
	# Traiettoria verso il porto di destinazione.
	var convoy := _shortest_force_with_convoy(state, side)
	if convoy == null:
		var fallback := _a2_completion(state, graph, engine, port_control, side)
		fallback["log"].append(
			"Solitario AI A2 - X: nessuna TF britannica con un Convoglio, trattata come una 'C'.")
		return fallback
	# Passo 2: scelta della TF che porta in Battaglia.
	var row := forced_row
	var roll := 0
	if row == "":
		roll = state.rng.d6("Solitario A2 Tabella di Scelta della X")
		row = _a2_selection_row(roll)
	var hunter := _a2_hunter_for_row(state, side, row)
	if hunter == null:
		hunter = _nearest_heavy_without_convoy(state, side, _enemy_center(state, side))
	if hunter == null:
		var no_hunter := _a2_completion(state, graph, engine, port_control, side)
		no_hunter["log"].append(
			"Solitario AI A2 - X: nessuna TF britannica disponibile per l'Intercettazione, trattata come una 'C'.")
		return no_hunter
	# "Which German target? 1-4 = select the TF with a BB in it; 5-6 = select
	# the German TF nearest a British Convoy."
	var which := state.rng.d6("Solitario A2 quale bersaglio tedesco")
	var target: TaskForce = null
	if which <= 4:
		target = _nearest_force_with_type(state, german, "BB", _anchor_hex(hunter))
	if target == null:
		target = _nearest_heavy_without_convoy(state, german, _anchor_hex(convoy))
	if target == null:
		target = _best_enemy_target(state, side, hunter)
	if target == null:
		var no_target := _a2_completion(state, graph, engine, port_control, side)
		no_target["log"].append(
			"Solitario AI A2 - X: nessuna TF tedesca da intercettare, trattata come una 'C'.")
		return no_target
	var out := _attack_or_route_selected(state, graph, engine, hunter, target,
		"Solitario AI A2 - X: Intercettazione, riga '%s'%s (bersaglio 1d6=%d)"
			% [row, "" if roll == 0 else " (1d6=%d)" % roll, which])
	if row.ends_with("*"):
		# La stella chiede una TF Coordinatrice quando nell'esagono bersaglio
		# non c'e' gia' un Convoglio. Il tiro di scelta della CTF e' stampato,
		# ma la designazione passa da ActionEngine e non e' automatizzata qui:
		# resta una lacuna dichiarata, non un tiro inventato.
		out["log"].append(
			"Solitario AI A2 - X: il risultato ha la stella; la TF Coordinatrice va designata a mano (p.68).")
	return out


## Tabella di Scelta della X (p.68, nessun modificatore): 1-2 = n., 3 = a.,
## 4 = a.*, 5 = b.*, 6 = c.
static func _a2_selection_row(roll: int) -> String:
	if roll <= 2:
		return "n"
	if roll == 3:
		return "a"
	if roll == 4:
		return "a*"
	if roll == 5:
		return "b*"
	return "c"


## La TF britannica che la riga della Tabella di Scelta indica. "Piu' vicina"
## e' misurata dal centro dello schieramento nemico, come nelle altre policy.
static func _a2_hunter_for_row(state: GameState, side: int, row: String) -> TaskForce:
	var toward := _enemy_center(state, side)
	match row.trim_suffix("*"):
		"a":
			return _nearest_force_with_type(state, side, "BC", toward)
		"b":
			return _nearest_force_with_type(state, side, "BB", toward)
		"c":
			return _nearest_force_with_type(state, side, "CV", toward)
		"n":
			var bb := _nearest_force_with_type(state, side, "BB", toward)
			if bb != null:
				return bb
			return _nearest_force_with_type(state, side, "BC", toward)
	return null


## La sola BB tedesca del listino di A2 e' la Tirpitz (p.65): il resto sono BC,
## PB, CA e lo Squadrone DD. Percio' "a German BB is sunk" si verifica per
## classe sulle navi in gioco e per nome sulle TF gia' eliminate, dove la
## cronologia conserva i nomi ma non le classi.
static func _a2_german_bb_sunk(state: GameState, german: int) -> bool:
	for tf in state.task_forces:
		if tf.side != german:
			continue
		for sh in tf.ships:
			if sh.sunk and sh.type_code == "BB":
				return true
	for loss_v: Variant in state.casualties:
		var loss: Dictionary = loss_v
		if int(loss.get("side", -1)) != german:
			continue
		for name_v: Variant in loss.get("ships", []):
			if String(name_v) == "Tirpitz":
				return true
	return false


static func _a2_scenario_end(state: GameState, reason: String) -> Dictionary:
	state.solo_ended = true
	state.solo_end_reason = reason
	var out := _empty("Solitario AI A2 - FINE SCENARIO: %s" % reason)
	out["ok"] = true
	out["turn_kind"] = "end"
	out["end_scenario"] = true
	return out


## Risultato E di B1 (AC Solo scenarios 2022 p.43). Non c'era: il codice non
## aveva un ramo "E" e il risultato finiva nel ripiego, che lo trattava come un
## Convoglio. E' l'unico modo in cui il BRITANNICO toglie marker Rendezvous
## dalla mappa, quindi senza di lui la condizione di fine stampata - due o meno
## marker e nessuna TF tedesca - dipendeva solo dai Controlli Rifornimento del
## giocatore.
static func _b1_end_result(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	if state.weather == TimeLapse.Weather.BAD:
		return _b1_remove_rendezvous(state,
			"Solitario AI B1 - E, Meteo Cattivo: rimuove un marker Rendezvous.")
	var roll := state.rng.d6("Solitario B1 risultato E col meteo buono")
	if roll == 1:
		var removed := _b1_remove_rendezvous(state,
			"Solitario AI B1 - E, 1d6=1: rimuove un marker Rendezvous.")
		if bool(removed.get("end_scenario", false)):
			return removed
		# "...then roll again on the British Action Table."
		removed["roll_again"] = true
		return removed
	if roll <= 4:
		var as_x := _b1("X", state, graph, engine, port_control, side)
		as_x["log"].append("Solitario AI B1 - E, 1d6=%d: trattato come una 'X'." % roll)
		return as_x
	var as_a := _b1("A", state, graph, engine, port_control, side)
	as_a["log"].append("Solitario AI B1 - E, 1d6=%d: trattato come una 'A'." % roll)
	return as_a


static func _b1_remove_rendezvous(state: GameState, note: String) -> Dictionary:
	var freed := state.remove_any_rendezvous()
	if freed == Vector2i.MAX:
		# "If none in play, the scenario ends."
		return _b1_scenario_end(state,
			"Nessun marker Rendezvous da rimuovere sulla Mappa Operazionale (p.43).")
	var out := _empty(note)
	out["ok"] = true
	out["turn_kind"] = "rendezvous"
	out["target_hex"] = freed
	out["log"].append("Marker Rendezvous rimosso da %s; ne restano %d."
		% [str(freed), state.active_rendezvous_count()])
	return out


static func _b1_scenario_end(state: GameState, reason: String) -> Dictionary:
	state.solo_ended = true
	state.solo_end_reason = reason
	var out := _empty("Solitario AI B1 - FINE SCENARIO: %s" % reason)
	out["ok"] = true
	out["turn_kind"] = "end"
	out["end_scenario"] = true
	return out


## Quanti Convogli britannici hanno Completato in BL1. E' il conto che regola
## sia la riga della Tabella Azioni sia le due soglie dei Limiti di Carburante.
static func bl1_british_convoy_completions(state: GameState) -> int:
	return state.convoys_completed_for(TaskForce.Side.ROYAL_NAVY)


## Limiti di Carburante (AC Solo scenarios 2022 p.8): li invoca la Tabella
## delle Azioni Britanniche, con la riga "End?" dei risultati F e X. Da quel
## momento le uniche azioni permesse al tedesco sono Completamento, Passare e
## Traiettoria. Non e' la fine dello scenario: e' un cambio di regime.
static func _bl1_fuel_limits(state: GameState, threshold: int,
		out: Dictionary) -> void:
	if bool(state.solo_counters.get("bl1_fuel_limits", false)):
		return
	if bl1_british_convoy_completions(state) < threshold:
		return
	state.solo_counters["bl1_fuel_limits"] = true
	out["log"].append(("Fine? %d Convogli britannici hanno Completato: da ora "
		+ "valgono i Limiti di Carburante. Il tedesco puo' solo Completamento, "
		+ "Passare e Traiettoria.") % threshold)


## Il fascicolo p.7 fa dipendere il ramo di Meteo Cattivo dalla presenza di un
## CA britannico: con un CA in gioco e' una 'X' (e la TF con il CA e' quella
## scelta), senza CA e' una 'B'. La versione precedente andava sempre su 'X',
## e con nessun CA in gioco il Blocco non veniva mai creato.
static func _bl1_has_british_ca(state: GameState, side: int) -> TaskForce:
	for tf in state.forces_of(side):
		if _has_type(tf, "CA"):
			return tf
	return null


static func _bl1(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"A":
			if state.weather == TimeLapse.Weather.BAD:
				var with_ca := _bl1_has_british_ca(state, side)
				if with_ca == null:
					var blockade := _bl1("B", state, graph, engine, port_control, side)
					blockade["log"].append("Solitario AI BL1: Meteo Cattivo senza "
						+ "nessun CA britannico in gioco: la 'A' diventa una 'B'.")
					return blockade
				var decisive := _attack_or_route_selected(state, graph, engine,
					with_ca, _best_enemy_target(state, side, with_ca),
					"Solitario AI BL1: Meteo Cattivo, la 'A' diventa una 'X' con la TF che ha il CA")
				_bl1_fuel_limits(state, 2, decisive)
				return decisive
			var air := _best_legal_action(state, engine, side, "AIR_STRIKE")
			if bool(air["ok"]):
				air["log"].append("Solitario AI BL1: col meteo buono prova l'Attacco Aereo.")
				return air
			# "4+ CAs? If there are four or more British CAs in play, and there
			# is no target for an Air Strike, treat this as BOTH an 'A' and an
			# 'F' result. The French TF will be the Active TF and the British
			# TF the Coordinating TF." (p.7)
			var french_tf := _force_with_ship_name(state, side, "Dunkerque")
			if _count_ships_of_type(state, side, "CA") >= 4 and french_tf != null:
				var coordinating := _nearest_force_with_type(state, side, "CA",
					_enemy_center(state, side))
				var german_target := _best_enemy_target(state, side, french_tf)
				if german_target != null:
					var both := _attack_or_route_selected(state, graph, engine,
						french_tf, german_target,
						"Solitario AI BL1: quattro o piu' CA e nessun bersaglio aereo, 'A' e 'F' insieme")
					if coordinating != null and coordinating != french_tf:
						both["coordinating"] = coordinating
						both["log"].append(("La TF francese e' l'Attiva, %s e' la "
							+ "Coordinatrice.") % coordinating.display_name())
					_bl1_fuel_limits(state, 3, both)
					return both
			var ca := _nearest_force_with_type(state, side, "CA", _enemy_center(state, side))
			if ca == null:
				ca = _create_unidentified_at(state, graph, side, "Portsmouth")
			return _attack_or_route_selected(state, graph, engine, ca,
				_best_enemy_target(state, side, ca), "Solitario AI BL1: caccia con CA/TF Portsmouth")
		"C":
			var removed := _remove_damaged_ships_of_side(state, side, "BL1",
				"bl1_removed_ships")
			var convoy := _shortest_force_with_convoy(state, side)
			if convoy == null:
				var as_convoy := _bl1("CONV", state, graph, engine, port_control, side)
				(as_convoy["log"] as Array).append_array(removed)
				as_convoy["log"].append("Solitario AI BL1: nessun Convoglio in gioco: la 'C' diventa un risultato Convoglio.")
				return as_convoy
			var port := _nearest_named_port(graph, _anchor_hex(convoy),
				["Clyde", "Liverpool", "Portsmouth"])
			var completion := _complete_or_route_to_port(state, graph, port_control,
				convoy, port,
				"Solitario AI BL1: Convoglio verso il porto britannico piu' vicino")
			(completion["log"] as Array).append_array(removed)
			if bool(completion.get("completion", false)):
				_bl1_international_incident(state, completion)
			return completion
		"CONV":
			# CONVOGLIO (p.7). Il fascicolo stampa due rami distinti, e finora
			# nessuno dei due era implementato: il codice cadeva nel ripiego
			# generico `_completion_or_route`, che non tira il dado e non crea
			# la nuova TF.
			var convoy_removed := _remove_damaged_ships_of_side(state, side,
				"BL1", "bl1_removed_ships")
			var existing := _shortest_force_with_convoy(state, side)
			if existing != null:
				var branch := state.rng.d6("Solitario BL1 Convoglio")
				var redirect := "A" if branch <= 2 else ("C" if branch <= 5 else "F")
				var result := _bl1(redirect, state, graph, engine, port_control, side)
				(result["log"] as Array).append_array(convoy_removed)
				result["log"].append(("Solitario AI BL1 Convoglio: c'e' gia' una TF "
					+ "con un Convoglio; 1d6=%d -> risultato '%s'.")
					% [branch, redirect])
				return result
			var where := state.rng.d6("Solitario BL1 nuovo Convoglio")
			var origin := "Africa" if where % 2 == 0 else "Halifax"
			if not graph.ports.has(origin):
				var gap := _empty(("Solitario AI BL1 Convoglio: il porto %s non e' "
					+ "nel grafo calibrato; nessuna TF creata.") % origin)
				gap["pass_initiative"] = true
				(gap["log"] as Array).append_array(convoy_removed)
				return gap
			var new_tf := _create_force_at(state, graph, side, origin,
				["Convoy x3"], false)
			var escort := _make_available_ship("CL", _ship_names_in_play(state))
			if escort != null:
				new_tf.ships.append(escort)
				new_tf.recompute_speed()
			var destination := _nearest_named_port(graph, _anchor_hex(new_tf),
				["Portsmouth", "Clyde", "Liverpool"])
			var route := _complete_or_route_to_port(state, graph, port_control,
				new_tf, destination,
				"Solitario AI BL1 Convoglio: nuova TF verso il porto britannico piu' vicino")
			(route["log"] as Array).append_array(convoy_removed)
			route["log"].append(("Solitario AI BL1 Convoglio: 1d6=%d (%s) -> nuova TF "
				+ "in %s con Convoglio%s.") % [where,
				"PARI" if where % 2 == 0 else "DISPARI", origin,
				" e " + escort.name if escort != null else ""])
			_bl1_international_incident(state, route)
			return route
		"B":
			# AC Solo scenarios 2022 p.7: il cilindro rosso e' nel primo
			# esagono a NE di Scapa Flow. La griglia calibrata lo identifica
			# come (16,-6); non e' una posizione dedotta dalla geografia.
			var blockade_hex := Vector2i(16, -6)
			for tf in state.forces_of(side):
				if tf.trajectory.is_station() \
						and tf.trajectory.station_hex == blockade_hex:
					return _bl1("X", state, graph, engine, port_control, side)
			var ships: Array[String] = []
			var used := _ship_names_in_play(state)
			for i in 3:
				var ca := _make_available_ship("CA", used)
				if ca != null:
					ships.append(ca.name)
					used[ca.name] = true
			var block := _create_force_in_hex(state, side, blockade_hex, ships,
				"Blocco britannico")
			var out := _empty("Solitario AI BL1 - B: creata %s con tre CA in %s; "
				% [block.display_name(), str(blockade_hex)]
				+ "la procedura ordina un altro tiro immediato sulla Tabella Azioni.")
			out["ok"] = true
			out["active"] = block
			out["target_hex"] = blockade_hex
			out["turn_kind"] = "setup"
			out["roll_again"] = true
			return out
		"F":
			# "End? If three British Convoys have successfully Completed, Fuel
			# Limits are now in effect" (p.8): la verifica viene prima
			# dell'azione, e vale anche se poi la procedura ripiega su 'C'.
			var french_out := _empty("")
			_bl1_fuel_limits(state, 3, french_out)
			var french := _force_with_ship_name(state, side, "Dunkerque")
			var german := _best_enemy_target(state, side, french) if french != null \
				else null
			var french_result := _bl1("C", state, graph, engine, port_control, side) \
				if french == null or german == null \
				else _attack_or_route_selected(state, graph, engine, french, german,
					"Solitario AI BL1: Azione francese verso la TF tedesca piu' vicina a un Convoglio")
			(french_result["log"] as Array).append_array(french_out["log"])
			return french_result
		"X":
			var decisive_out := _empty("")
			_bl1_fuel_limits(state, 2, decisive_out)
			var bc := _shortest_force_with_type(state, side, "BC", true)
			if bc == null:
				bc = _best_unidentified(state, side)
			if bc == null:
				bc = _create_unidentified_at(state, graph, side,
					_closer_port_to_enemy(graph, state, side, ["Scapa Flow", "Gibilterra"]))
			var decisive_result := _attack_or_route_selected(state, graph, engine, bc,
				_best_enemy_target(state, side, bc),
				"Solitario AI BL1: azione decisiva con BC/TF ignota")
			(decisive_result["log"] as Array).append_array(decisive_out["log"])
			return decisive_result
		_:
			return _completion_or_route(state, graph, engine, port_control, side)


static func _bl2(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"A":
			var removed_log := _bl2_remove_damaged_ships(state, side)
			if state.weather == TimeLapse.Weather.BAD:
				var bad := _bl2("T", state, graph, engine, port_control, side)
				bad["log"].append_array(removed_log)
				return bad
			var air := _best_legal_action(state, engine, side, "AIR_STRIKE")
			if bool(air["ok"]):
				air["log"].append("Solitario AI BL2: col meteo buono prova l'Attacco Aereo.")
				air["log"].append_array(removed_log)
				return air
			var no_target_roll := state.rng.d6("Solitario BL2 A senza bersaglio")
			if no_target_roll <= 2:
				var convoy := _create_force_at(state, graph, side, "South America",
					["Convoy x2"], false)
				var gap := _empty("Solitario AI BL2: A senza bersaglio, 1d6=%d: creato un Convoglio in South America. La rotta stampata Azzorre-Faroe non ha esagoni calibrati nel grafo; il bot non inventa la posizione e non tira di nuovo la Tabella." % no_target_roll)
				gap["ok"] = true
				gap["active"] = convoy
				gap["turn_kind"] = "declared_gap"
				gap["pass_initiative"] = true
				gap["log"].append_array(removed_log)
				return gap
			var x := _bl2("X", state, graph, engine, port_control, side)
			x["log"].append("Solitario AI BL2: A senza bersaglio, 1d6=%d: tratta come X." % no_target_roll)
			x["log"].append_array(removed_log)
			return x
		"C":
			var damaged := _first_damaged_force(state, side)
			var tf := _shortest_force_with_convoy(state, side)
			if tf == null:
				tf = damaged
			if tf == null:
				tf = _shortest_force(state, side)
			if tf == null:
				return _bl2("A", state, graph, engine, port_control, side)
			var port_name := "South America" if _has_undamaged_type(tf, "PB") else "Kiel"
			return _complete_or_route_to_port(state, graph, port_control, tf, port_name,
				"Solitario AI BL2: Completamento secondo priorita' Convoglio/Danneggiata/corta")
		"CONV":
			var convoy_tf := _shortest_force_with_convoy(state, side)
			if convoy_tf == null:
				convoy_tf = _create_force_at(state, graph, side, "Narvik",
					["Convoy x2"], false)
			return _complete_or_route_to_port(state, graph, port_control, convoy_tf,
				"Kiel", "Solitario AI BL2: risultato Convoglio verso Kiel")
		"T":
			var tf_t := _best_unidentified(state, side)
			if tf_t == null:
				tf_t = _create_unidentified_at(state, graph, side, "Murmansk")
			var roll := state.rng.d6("Solitario BL2 destinazione T")
			if roll <= 3:
				return _complete_or_route_to_port(state, graph, port_control, tf_t,
					"South America", "Solitario AI BL2: T verso South America")
			if roll <= 5:
				return _complete_or_route_to_port(state, graph, port_control, tf_t,
					"Kiel", "Solitario AI BL2: T verso Kiel")
			var out := _empty("Solitario AI BL2: T porta alle Azzorre, ma l'esagono non e' calibrato nella mappa dati; passa senza inventare coordinate.")
			out["pass_initiative"] = true
			return out
		"E":
			return _bl2_end_action(state, graph, engine, port_control, side)
		"X":
			var tf_x := _shortest_force_with_type(state, side, "BC")
			if tf_x == null:
				tf_x = _best_non_convoy(state, side)
			if tf_x == null:
				var r := state.rng.d6("Solitario BL2 nuova TF X")
				tf_x = _create_unidentified_at(state, graph, side,
					"Kiel" if r <= 4 else ("Narvik" if r == 5 else "South America"))
				tf_x.solo_flags["bl2_bring_to_battle"] = true
			if _has_damaged(tf_x):
				var damaged_port := "South America" if _has_undamaged_type(tf_x, "PB") else "Kiel"
				return _complete_or_route_to_port(state, graph, port_control, tf_x,
					damaged_port, "Solitario AI BL2: X danneggiata trattata come C con la stessa TF")
			var convoy_target := _best_convoy_target(state, side, tf_x)
			if convoy_target == null:
				return _bl2("E", state, graph, engine, port_control, side)
			return _attack_or_route_selected(state, graph, engine, tf_x, convoy_target,
				"Solitario AI BL2: X punta al Convoglio britannico")
		_:
			return _completion_or_route(state, graph, engine, port_control, side)


static func _bl2_end_action(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	var count := int(state.solo_counters.get("bl2_e_results", 0)) + 1
	state.solo_counters["bl2_e_results"] = count
	if state.weather == TimeLapse.Weather.BAD:
		var german_convoy := _shortest_force_with_convoy(state, side)
		if german_convoy != null:
			_bl2_automatic_convoy_completion(state, german_convoy)
			return _bl2_end(state, "Meteo Cattivo: un Convoglio tedesco Completa automaticamente.")
		if state.sunk_count(TaskForce.Side.KRIEGSMARINE) \
				+ state.sunk_count(TaskForce.Side.ROYAL_NAVY) >= 2:
			return _bl2_end(state, "Meteo Cattivo: almeno due navi o Convogli sono stati distrutti.")
	var target := _shortest_force_with_convoy(state, 1 - side)
	if target == null:
		return _bl2_end(state, "Non ci sono Convogli britannici in gioco.")
	var bc_tf := _shortest_force_with_type(state, side, "BC")
	if bc_tf == null:
		bc_tf = _create_force_at(state, graph, side, "Wilhelmshaven",
			["Scharnhorst"], false)
		_bl2_record_type(state, "BC")
	elif _count_type(bc_tf, "BC") < 2:
		var used := _ship_names_in_play(state)
		var second := _make_available_ship_from_pool("BC", GE_TYPE_POOLS, used)
		if second != null:
			bc_tf.ships.append(second)
			bc_tf.recompute_speed()
			_bl2_record_type(state, "BC")
	else:
		var remove_index := -1
		for i in bc_tf.ships.size():
			var ship: Ship = bc_tf.ships[i]
			if ship.type_code == "BC" and ship.damaged:
				remove_index = i
				break
		if remove_index < 0:
			for i in bc_tf.ships.size():
				if (bc_tf.ships[i] as Ship).type_code == "BC":
					remove_index = i
					break
		if remove_index >= 0:
			bc_tf.ships.remove_at(remove_index)
			bc_tf.recompute_speed()
	bc_tf.solo_flags["bl2_bring_to_battle"] = true
	var action := _attack_or_route_selected(state, graph, engine, bc_tf, target,
		"Solitario AI BL2: E porta il BC contro il Convoglio britannico piu' vicino")
	action["log"].append("Solitario AI BL2: risultato E numero %d." % count)
	return action


static func _bl2_end(state: GameState, reason: String) -> Dictionary:
	state.solo_ended = true
	state.solo_end_reason = reason
	var out := _empty("Solitario AI BL2 - FINE SCENARIO: %s Vai al Debriefing." % reason)
	out["ok"] = true
	out["turn_kind"] = "end"
	out["end_scenario"] = true
	return out


static func _bl2_automatic_convoy_completion(state: GameState, tf: TaskForce) -> void:
	var names: Array[String] = []
	for ship in tf.ships:
		names.append(ship.name)
	tf.completed_ships = names
	tf.ships.clear()
	tf.completed = true
	tf.completed_port = "automatico BL2-E"
	state.count_convoy_completed(tf.side)
	state.add_vp(TaskForce.Side.ROYAL_NAVY, -2.0,
		"BL2 Convoglio tedesco Completato automaticamente")


static func _bl2_remove_damaged_ships(state: GameState, side: int) -> Array[String]:
	return _remove_damaged_ships_of_side(state, side, "BL2", "bl2_removed_ships")


## "Remove Damaged British ships. If this empties a TF, remove it." Compare
## identica in BL1 (risultati C e Convoglio, p.7) e in BL2 (risultato A, p.10).
##
## La nave rimossa NON e' affondata: le tabelle degli Esiti la contano fra le
## Danneggiate ("damaged, includes removed ships"), e il registro deve dirlo,
## se no il conto dei VP a fine partita sembra sbagliato.
static func _remove_damaged_ships_of_side(state: GameState, side: int,
		label: String, counter_key: String) -> Array[String]:
	var lines: Array[String] = []
	var removed := 0
	for tf in state.forces_of(side).duplicate():
		var keep: Array[Ship] = []
		for ship in tf.ships:
			if ship.damaged and not ship.sunk:
				removed += 1
				lines.append(("Solitario AI %s: rimossa %s Danneggiata da %s; "
					+ "conta come Danneggiata, non affondata, per i VP.")
					% [label, ship.name, tf.display_name()])
			else:
				keep.append(ship)
		tf.ships = keep
		tf.recompute_speed()
		if tf.ships.is_empty() and not tf.unidentified:
			state.remove_task_force(tf)
	state.solo_counters[counter_key] = \
		int(state.solo_counters.get(counter_key, 0)) + removed
	return lines


## Incidente Internazionale in BL1 (p.4): "There is no immediate effect ... but
## it may have an effect on the Action Table and on Debriefing". Non c'e' una
## tabella da tirare come in BL2: si tiene il conto, e basta.
static func _bl1_international_incident(state: GameState,
		out: Dictionary) -> void:
	var n := int(state.solo_counters.get("bl1_international_incidents", 0)) + 1
	state.solo_counters["bl1_international_incidents"] = n
	out["log"].append(("Incidente Internazionale numero %d. In BL1 non ha "
		+ "effetto immediato: pesa sul Debriefing.") % n)


static func _bl2_identification_replacement(state: GameState, spec: String) -> String:
	var out := spec
	var threshold := 999
	if spec == "AC":
		threshold = 1
	elif spec == "PB" or spec == "CA":
		threshold = 2
	if _bl2_type_history(state, spec) >= threshold:
		out = "BC"
	if out == "BC" and _bl2_type_history(state, "BC") >= 2:
		out = "CL"
	return out


static func _bl2_type_history(state: GameState, type_code: String) -> int:
	var current := 0
	for tf in state.task_forces:
		current += _count_type(tf, type_code)
	return maxi(current, int(state.solo_counters.get("bl2_type_%s" % type_code, 0)))


static func _bl2_record_type(state: GameState, type_code: String) -> void:
	var key := "bl2_type_%s" % type_code
	state.solo_counters[key] = int(state.solo_counters.get(key, 0)) + 1


static func _count_type(tf: TaskForce, type_code: String) -> int:
	var count := 0
	if tf != null:
		for ship in tf.ships:
			if ship.type_code == type_code and not ship.sunk:
				count += 1
	return count


## Quante navi di un tipo ha una parte su TUTTA la mappa. Serve alla clausola
## "4+ CAs" di BL1, che conta i CA in gioco, non quelli di una singola TF.
static func _count_ships_of_type(state: GameState, side: int,
		type_code: String) -> int:
	var total := 0
	for tf in state.forces_of(side):
		total += _count_type(tf, type_code)
	return total


static func _make_available_ship_from_pool(type_code: String, pools: Dictionary,
		used: Dictionary) -> Ship:
	for name_v: Variant in pools.get(type_code, []):
		var name := String(name_v)
		if used.has(name):
			continue
		var ship := ShipRoster.shared().make(name)
		if ship != null:
			return ship
	return null


static func _bl3(code: String, state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	match code:
		"A":
			if state.weather == TimeLapse.Weather.BAD:
				if _nearest_force_with_type(state, side, "CA", _enemy_center(state, side)) != null:
					return _bl3("X", state, graph, engine, port_control, side)
				var ca_tf := _create_force_at(state, graph, side, "Portsmouth",
					["Birmingham", "Sheffield"], false)
				return _complete_or_route_to_port(state, graph, port_control, ca_tf,
					"Scapa Flow", "Solitario AI BL3: crea 2 CA a Portsmouth e rotta verso Scapa Flow")
			return _air_or_attack(state, graph, engine, side)
		"C":
			var tf_c := _shortest_force_with_convoy(state, side)
			if tf_c == null:
				tf_c = _best_unidentified(state, side)
			if tf_c == null:
				tf_c = _shortest_force(state, side)
			if tf_c == null:
				return _bl3("A", state, graph, engine, port_control, side)
			var port_name := "Scapa Flow" if state.solo_phase == SoloOpponent.Phase.LATE else "Methil"
			return _complete_or_route_to_port(state, graph, port_control, tf_c, port_name,
				"Solitario AI BL3: Completamento al porto previsto dalla fase")
		"X":
			_remove_damaged_ships(state, side)
			var tf_x := _shortest_force_with_type(state, side, "BC")
			if tf_x == null:
				tf_x = _shortest_force_with_type(state, side, "BB")
			if tf_x == null:
				tf_x = _best_unidentified(state, side)
			if tf_x == null:
				tf_x = _create_unidentified_at(state, graph, side, "Scapa Flow")
			return _attack_or_route_selected(state, graph, engine, tf_x,
				_best_enemy_target(state, side, tf_x), "Solitario AI BL3: azione decisiva")
		_:
			return _completion_or_route(state, graph, engine, port_control, side)


static func _empty(note: String = "") -> Dictionary:
	var out := {
		"ok": false,
		"action_key": "",
		"active": null,
		"target": null,
		"launch_hex": Vector2i.MAX,
		"target_hex": Vector2i.MAX,
		"completion": false,
		"completion_port": {},
		"turn_kind": "",
		"pass_initiative": false,
		"follow_up": {},
		"log": [] as Array[String],
	}
	if note != "":
		out["log"].append(note)
	return out


static func _normalize_code(code: String) -> String:
	var c := code.strip_edges().to_upper()
	if c.begins_with("CONV"):
		return "CONV"
	if c.begins_with("X"):
		return "X"
	return c


static func _n_complete_with_priority(state: GameState, graph: MapGraph,
		port_control: Dictionary, side: int, port_name: String,
		note: String) -> Dictionary:
	var tf := _best_unidentified(state, side)
	if tf == null:
		tf = _shortest_force_with_convoy(state, side)
	if tf == null:
		tf = _create_unidentified_at(state, graph, side, "Kiel")
	return _complete_or_route_to_port(state, graph, port_control, tf, port_name, note)


static func _n_british_port_action(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int,
		port_name: String, printed_name: String, note: String) -> Dictionary:
	var tf := _force_at_port(state, side, graph, port_name)
	if tf == null:
		tf = _longest_force(state, side)
	if tf == null:
		tf = _create_unidentified_at(state, graph, side, "Scapa Flow")
	var same_hex := _enemy_in_same_hex(state, side, tf)
	if same_hex != null:
		return _attack_or_route_selected(state, graph, engine, tf, same_hex,
			"%s: nemico nello stesso esagono di %s" % [note, printed_name])
	return _complete_or_route_to_port(state, graph, port_control, tf, port_name,
		"%s: Completamento a %s" % [note, printed_name])


## OPERAZIONE R4 (p.30). Il fascicolo stampa due procedure diverse sotto la
## stessa lettera, e quale si applichi dipende da quante volte R4 e' gia'
## uscito. La versione precedente eseguiva sempre la prima: alla seconda uscita
## ricreava daccapo TF4 e TF5, invece di far Completare a Narvik quelle che
## aveva gia' mandato li'.
static func _n4_r4(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	var occurrence := _n4_note_r4(state)
	if occurrence > 1:
		return _n4_r4_again(state, graph, engine, port_control, side, occurrence)

	var used := _ship_names_in_play(state)
	var tf4 := _create_force_at(state, graph, side, "Liverpool",
		["Convoy x3", "Sheffield"], false)
	# p.30: TF5 e' "Furious (CV), French CL, and a British CA". Il CL francese
	# mancava del tutto, e al suo posto c'era un secondo CA britannico.
	var french_cl := _make_available_ship_from_pool("CL",
		{"CL": ["G Leygues", "Gloire", "Montcalm"]}, used)
	var tf5_ships: Array[String] = ["Furious"]
	if french_cl != null:
		tf5_ships.append(french_cl.name)
	tf5_ships.append("Belfast")
	var tf5 := _create_force_at(state, graph, side, "Scapa Flow", tf5_ships, false)

	var out := _empty("Solitario AI N4 - primo R4: crea le Task Force previste dal fascicolo.")
	if french_cl == null:
		out["log"].append("Solitario AI N4: nessun CL francese disponibile nel ruolino; TF5 entra senza.")
	var r4 := _route_toward_hex(state, graph, tf4, _port_hex(graph, "Narvik"),
		"Solitario AI N4: R4 TF4 verso Narvik")
	var r5 := _route_toward_hex(state, graph, tf5, _port_hex(graph, "Narvik"),
		"Solitario AI N4: R4 TF5 verso Narvik")
	out["log"].append_array(r4.get("log", []))
	out["log"].append_array(r5.get("log", []))

	# "If a German DD Squadron has not yet completed in Trondheim, create a
	# third new British TF in Methil (TF6 - Convoy)." Poi e' TF6 a Completare
	# a Trondheim, e solo se non c'e' tocca a TF4 a Narvik.
	var tf6: TaskForce = null
	if not _n4_german_dd_completed_at(state, "Trondheim"):
		tf6 = _create_force_at(state, graph, side, "Methil", ["Convoy x3"], false)
		var r6 := _route_toward_hex(state, graph, tf6, _port_hex(graph, "Trondheim"),
			"Solitario AI N4: R4 TF6 verso Trondheim")
		out["log"].append_array(r6.get("log", []))
	else:
		out["log"].append("Solitario AI N4: un DD tedesco ha gia' Completato a Trondheim, quindi TF6 non entra.")

	var completing := tf6 if tf6 != null else tf4
	var destination := "Trondheim" if tf6 != null else "Narvik"
	var completion := _attempt_completion_at_port(graph, port_control, completing,
		destination, "Solitario AI N4 - R4")
	completion["log"] = (out["log"] as Array) + (completion["log"] as Array)
	completion["active"] = completing
	return completion


## SECONDO R4 e oltre (p.30): non si creano piu' Task Force, si porta a casa
## quello che si e' mandato in Norvegia.
static func _n4_r4_again(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int,
		occurrence: int) -> Dictionary:
	var convoy := _shortest_force_with_convoy(state, side)
	if convoy != null:
		# "If a British TF already successfully completed in Narvik, it will
		# attempt to complete in Scapa Flow instead."
		var port := "Scapa Flow" if _n4_british_completed_at(state, "Narvik") \
			else "Narvik"
		var done := _complete_or_route_to_port(state, graph, port_control, convoy,
			port, "Solitario AI N4 - R4 numero %d: Convoglio verso %s"
				% [occurrence, port])
		return done
	var carrier := _nearest_force_with_type(state, side, "CV",
		_enemy_center(state, side))
	if carrier == null:
		var as_x := _n4_x(state, graph, engine, port_control, side)
		as_x["log"].append("Solitario AI N4: nessun Convoglio ne' CV in gioco: R4 diventa una X.")
		return as_x
	if state.weather == TimeLapse.Weather.BAD:
		return _complete_or_route_to_port(state, graph, port_control, carrier,
			"Scapa Flow",
			"Solitario AI N4 - R4 numero %d: Meteo Cattivo, la CV rientra a Scapa Flow"
				% occurrence)
	var air := _legal_action_for(state, engine, "AIR_STRIKE", carrier,
		_best_enemy_target(state, side, carrier))
	if bool(air["ok"]):
		air["log"].append("Solitario AI N4 - R4 numero %d: Attacco Aereo dalla CV."
			% occurrence)
		return air
	return _complete_or_route_to_port(state, graph, port_control, carrier,
		"Scapa Flow",
		"Solitario AI N4 - R4 numero %d: nessun Attacco Aereo possibile, la CV rientra"
			% occurrence)


## PORTARE IN BATTAGLIA (p.30). Due clausole stampate mancavano: il rimando a
## R4 con dado PARI, e soprattutto "If no target, the scenario ends" - che e'
## poi il "(or possibly by Action Table result 'X')" del riquadro The End.
static func _n4_x(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	if _n4_r4_count(state) > 0:
		var swing := state.rng.d6("Solitario N4 X dopo R4")
		if swing % 2 == 0:
			var as_r4 := _n4_r4(state, graph, engine, port_control, side)
			as_r4["log"].append("Solitario AI N4: R4 gia' uscito, 1d6=%d PARI: la X diventa un R4." % swing)
			return as_r4
		# DISPARI: si prosegue con la X vera e propria.
	_remove_damaged_ships(state, side)
	# "Select the British TF with Forbes." Veniva ignorato: si andava dritti
	# al Renown, che il fascicolo mette al secondo posto.
	var tf := _force_with_leader(state, side, "Forbes")
	if tf == null:
		tf = _force_with_ship_name(state, side, "Renown")
	if tf == null:
		tf = _best_type_priority(state, side, ["BB", "BC", "CA"])
	if tf == null:
		tf = _create_force_at(state, graph, side, "Scapa Flow",
			["Nelson", "Rodney"], false)
	var target := _best_contact_or_port_target(state, graph, side, "Narvik")
	if target == null:
		# Il fascicolo e' esplicito: senza bersaglio lo scenario finisce. Senza
		# questa riga N4 restava aperto e il replay lo segnalava come stallo.
		state.solo_ended = true
		state.solo_end_reason = ("Risultato X senza nessuna Task Force tedesca "
			+ "da portare in Battaglia (p.30).")
		var over := _empty("Solitario AI N4 - X: nessun bersaglio tedesco, lo scenario finisce.")
		over["ok"] = true
		over["turn_kind"] = "end"
		over["end_scenario"] = true
		return over
	return _attack_or_route_selected(state, graph, engine, tf, target,
		"Solitario AI N4: Bring on Battle")


static func _force_with_leader(state: GameState, side: int,
		leader: String) -> TaskForce:
	for tf in state.forces_of(side):
		if tf.leader == leader:
			return tf
	return null


static func _marker_not_modeled(note: String) -> Dictionary:
	var out := _empty(note + ": Mine, basi aeree e forze furtive permanenti non sono ancora pedine modellate; il bot registra l'effetto e passa senza inventare pezzi.")
	out["pass_initiative"] = true
	return out


static func _air_or_attack(state: GameState, graph: MapGraph,
		engine: ActionEngine, side: int) -> Dictionary:
	var air := _best_legal_action(state, engine, side, "AIR_STRIKE")
	if bool(air["ok"]):
		air["log"].append("Solitario AI: Attacco Aereo col bersaglio piu' vulnerabile disponibile.")
		return air
	return _decisive_attack(state, graph, engine, side)


static func _decisive_attack(state: GameState, graph: MapGraph,
		engine: ActionEngine, side: int, code_hint: String = "") -> Dictionary:
	var preferred := _preferred_hunter_for_code(state, side, code_hint)
	if preferred != null:
		return _attack_or_route_selected(state, graph, engine, preferred,
			_best_enemy_target(state, side, preferred),
			"Solitario AI: %s usa la TF indicata dal codice" % code_hint)
	for key in ["ENGAGE", "NAVAL_SEARCH"]:
		var action := _best_legal_action(state, engine, side, key)
		if bool(action["ok"]):
			action["log"].append("Solitario AI: dichiara %s contro il bersaglio migliore."
				% String(engine.action(key).get("label", key)))
			return action
	var active := _best_hunter(state, side)
	var target := _best_enemy_target(state, side, active)
	if active == null or target == null:
		var no := _empty("Solitario AI: nessuna TF o nessun bersaglio utile; passa.")
		no["pass_initiative"] = true
		return no
	return _route_toward_tf(state, graph, active, target,
		"Solitario AI: rotta di caccia verso %s." % target.display_name())


static func _trajectory_move(state: GameState, graph: MapGraph, side: int) -> Dictionary:
	var active := _best_unidentified(state, side)
	if active == null:
		active = _best_hunter(state, side)
	var target := _best_enemy_target(state, side, active)
	if active == null or target == null:
		var no := _empty("Solitario AI: nessuna rotta utile; passa.")
		no["pass_initiative"] = true
		return no
	return _route_toward_tf(state, graph, active, target,
		"Solitario AI: azione Traiettoria verso %s." % target.display_name())


static func _completion_or_route(state: GameState, graph: MapGraph,
		engine: ActionEngine, port_control: Dictionary, side: int) -> Dictionary:
	var cands := state.forces_of(side)
	cands.sort_custom(func(a: TaskForce, b: TaskForce) -> bool:
		var ac := _has_convoy(a)
		var bc := _has_convoy(b)
		if ac != bc:
			return ac
		var ad := _has_damaged(a)
		var bd := _has_damaged(b)
		if ad != bd:
			return ad
		return a.length() < b.length())
	for tf in cands:
		var opts := Completion.port_options(tf, graph, port_control)
		if Completion.refusal(tf, graph, port_control) == "" and not opts.is_empty():
			var done := _empty("")
			done["ok"] = true
			done["completion"] = true
			done["turn_kind"] = "completion"
			done["active"] = tf
			done["completion_port"] = opts[0]
			done["log"].append("Solitario AI: %s completa a %s."
				% [tf.display_name(), String(opts[0]["name"])])
			return done
	var active := cands[0] if not cands.is_empty() else null
	if active == null:
		var no := _empty("Solitario AI: nessuna TF da completare; passa.")
		no["pass_initiative"] = true
		return no
	var port := _nearest_friendly_port(graph, port_control, side, _anchor_hex(active))
	if port.is_empty():
		var fallback := _decisive_attack(state, graph, engine, side)
		fallback["log"].append("Solitario AI: nessun porto amico raggiungibile noto, passa alla caccia.")
		return fallback
	var note := "Solitario AI: rotta di rientro verso %s." % String(port["name"])
	var route := _route_toward_hex(state, graph, active,
		port["hex"] as Vector2i, note)
	if bool(route.get("ok", false)):
		route["follow_up"] = {"kind": "completion",
			"port_name": String(port["name"]), "note": note}
	return route


static func _complete_or_route_to_port(state: GameState, graph: MapGraph,
		port_control: Dictionary, tf: TaskForce, port_name: String,
		note: String) -> Dictionary:
	if tf == null:
		var no_tf := _empty("%s: nessuna TF selezionabile; passa." % note)
		no_tf["pass_initiative"] = true
		return no_tf
	var option := _completion_port_option(tf, graph, port_control, port_name)
	if not option.is_empty():
		return _attempt_completion_at_port(graph, port_control, tf, port_name, note)
	if not graph.ports.has(port_name):
		var unknown := _empty("%s: porto '%s' non calibrato; passa." % [note, port_name])
		unknown["pass_initiative"] = true
		return unknown
	var p2: Dictionary = graph.ports[port_name]
	var route := _route_toward_hex(state, graph, tf,
		p2["hex"] as Vector2i, note)
	if bool(route.get("ok", false)):
		route["follow_up"] = {"kind": "completion",
			"port_name": port_name, "note": note}
	return route


## Seconda meta' di una procedura Traiettoria -> Completamento. A questo punto
## non e' piu' permesso pianificare un'altra Traiettoria: la tabella ordina di
## tentare il Completamento sulla rotta appena costruita oppure Passare.
static func _attempt_completion_at_port(graph: MapGraph, port_control: Dictionary,
		tf: TaskForce, port_name: String, note: String) -> Dictionary:
	if tf == null:
		var missing := _empty("%s: manca la TF; Passare." % note)
		missing["pass_initiative"] = true
		return missing
	var reason := ""
	var option := _completion_port_option(tf, graph, port_control, port_name)
	if option.is_empty():
		reason = "la Traiettoria non raggiunge %s" % port_name
	elif not tf.can_complete():
		reason = "la TF ha un segnalino Informazioni"
	elif not tf.trajectory.is_station() \
			and tf.trajectory.length() > Completion.MAX_SEGMENTS:
		reason = "la Traiettoria ha %d segmenti, oltre il massimo di %d" \
			% [tf.trajectory.length(), Completion.MAX_SEGMENTS]
	elif tf.ships.is_empty() and not tf.unidentified:
		reason = "la TF non ha navi"
	if reason != "":
		var passed := _empty("%s: Completamento impossibile (%s); %s Passa."
			% [note, reason, tf.display_name()])
		passed["ok"] = true
		passed["active"] = tf
		passed["turn_kind"] = "pass"
		passed["pass_initiative"] = true
		passed["time_lapse_before_pass"] = true
		return passed
	var done := _empty("")
	done["ok"] = true
	done["completion"] = true
	done["turn_kind"] = "completion"
	done["active"] = tf
	done["completion_port"] = option
	done["log"].append("%s %s puo' tentare il Completamento a %s."
		% [_lead_in(note), tf.display_name(), String(option["name"])])
	return done


## Una nota da premettere a una frase. Alcune finiscono gia' con un punto
## ("...rotta di rientro verso Bergen."), altre no ("...la Traiettoria piu'
## lunga"): incollare ": " a tutte dava "verso Bergen.: TF britannica...".
static func _lead_in(note: String) -> String:
	var t := note.strip_edges()
	if t == "":
		return ""
	return t if t.ends_with(".") or t.ends_with(":") else t + ":"


static func _completion_port_option(tf: TaskForce, graph: MapGraph,
		port_control: Dictionary, port_name: String) -> Dictionary:
	for p in Completion.port_options(tf, graph, port_control):
		var found := String(p["name"])
		if found == port_name or (port_name == "Clyde" and found == "Liverpool"):
			return p
	return {}


static func _attack_or_route_selected(state: GameState, graph: MapGraph,
		engine: ActionEngine, active: TaskForce, target: TaskForce,
		note: String) -> Dictionary:
	if active == null or target == null:
		var no := _empty("%s: manca una TF o un bersaglio; passa." % note)
		no["pass_initiative"] = true
		return no
	for key in ["ENGAGE", "NAVAL_SEARCH"]:
		var d := _legal_action_for(state, engine, key, active, target)
		if bool(d["ok"]):
			d["log"].append("%s: azione legale immediata." % note)
			return d
	var route := _route_toward_tf(state, graph, active, target, note)
	if bool(route.get("ok", false)):
		route["follow_up"] = {"kind": "attack", "target_id": target.id,
			"note": note}
	return route


static func _legal_action_for(state: GameState, engine: ActionEngine,
		key: String, active: TaskForce, target: TaskForce) -> Dictionary:
	var out := _empty("")
	var dec := ActionEngine.Declaration.new()
	dec.action_key = key
	dec.active = active
	dec.target = target
	dec.target_hex = _shared_hex(active, target)
	if dec.target_hex == Vector2i.MAX:
		dec.target_hex = _anchor_hex(target)
	if engine.legality_error(dec, state) != "":
		return out
	out["ok"] = true
	out["action_key"] = key
	out["active"] = active
	out["target"] = target
	out["target_hex"] = dec.target_hex
	return out


static func _best_legal_action(state: GameState, engine: ActionEngine,
		side: int, key: String) -> Dictionary:
	var best := _empty("")
	var best_score := -INF
	for active in state.forces_of(side):
		for target in state.forces_of(1 - side):
			var launches: Array[Vector2i] = [Vector2i.MAX] as Array[Vector2i]
			if key == "AIR_STRIKE":
				launches = ActionEngine.air_launch_hexes(active)
			for launch in launches:
				var targets: Array[Vector2i] = []
				if key == "AIR_STRIKE":
					targets = ActionEngine.air_target_hexes(launch, target)
				else:
					var at := _shared_hex(active, target)
					targets.append(at if at != Vector2i.MAX else _anchor_hex(target))
				for target_hex in targets:
					var dec := ActionEngine.Declaration.new()
					dec.action_key = key
					dec.active = active
					dec.target = target
					dec.launch_hex = launch
					dec.target_hex = target_hex
					if engine.legality_error(dec, state) != "":
						continue
					var score := _target_score(target) - float(active.info_count()) * 4.0
					if score > best_score:
						best_score = score
						best["ok"] = true
						best["action_key"] = key
						best["active"] = active
						best["target"] = target
						best["launch_hex"] = launch
						best["target_hex"] = target_hex
						best["pass_initiative"] = false
	if not bool(best["ok"]):
		best["log"].append("Solitario AI: %s non ha bersagli legali." % key)
	return best


static func _route_toward_tf(state: GameState, graph: MapGraph,
		active: TaskForce, target: TaskForce, note: String) -> Dictionary:
	return _route_toward_hex(state, graph, active,
		_intercept_hex(active, target), note)


## L'esagono del bersaglio a cui puntare per portarlo in Battaglia.
##
## E' l'esagono PIU' VICINO della sua Traiettoria, non la testa. La differenza
## non e' teorica: in BL2 una TF tedesca nel Mare di Norvegia ha attraversato
## tutto l'Atlantico per raggiungere il capo occidentale di un Convoglio che le
## passava accanto a est, undici segmenti invece di pochi. Il fascicolo lo
## scrive: "The selected TF will target the NEAREST hex while avoiding intel
## triggers if possible" (BL2, p.11), e le altre ventitre' procedure che
## passano di qui dicono tutte "intercetta / porta in Battaglia la piu'
## VICINA": nessuna chiede un capo in particolare.
##
## La distanza si misura dai due capi della TF Attiva, perche' e' da li' che
## puo' allungarsi. A parita' vince l'esagono con (q, r) minore: serve un
## criterio stabile, se no la stessa partita con lo stesso seme puo' scegliere
## un bersaglio diverso.
static func _intercept_hex(active: TaskForce, target: TaskForce) -> Vector2i:
	if target == null:
		return Vector2i.ZERO
	var t := target.trajectory
	if t.is_station():
		return t.station_hex
	var candidates := t.hexes()
	if candidates.is_empty():
		return _anchor_hex(target)
	var from: Array[Vector2i] = []
	if active != null:
		for end in [0, 1]:
			var h := active.trajectory.end_hex(end)
			if h != Vector2i.MAX and not from.has(h):
				from.append(h)
	if from.is_empty():
		return candidates[0]
	var best := Vector2i.MAX
	var best_d := 1 << 30
	for h in candidates:
		var d := 1 << 30
		for f in from:
			d = mini(d, Hex.distance(f, h))
		if d < best_d or (d == best_d and (h.x < best.x
				or (h.x == best.x and h.y < best.y))):
			best_d = d
			best = h
	return best


static func _route_toward_hex(state: GameState, graph: MapGraph,
		active: TaskForce, goal: Vector2i, note: String) -> Dictionary:
	var out := _empty("")
	var plan := best_route(state, graph, active, goal)
	out["active"] = active
	out["target_hex"] = goal
	if plan.is_empty():
		out["log"].append("%s Nessuna rotta legale: passa." % note)
		out["pass_initiative"] = true
		return out
	var end := int(plan["end"])
	var steps: Array = plan["steps"]
	var added := 0
	var was_station := active.trajectory.is_station()
	for h_v: Variant in steps:
		if active.length() >= Trajectory.MAX_SEGMENTS:
			break
		var h: Vector2i = h_v
		var info := state.triggers_info(h, active.side)
		if active.trajectory.extend(h, end, graph, state.port_hexes(), info, active.side):
			added += 1
			# La prima estensione di una Stazione accoda il nuovo segmento.
			# Le tappe successive devono quindi proseguire da quel capo.
			if was_station:
				end = 1
				was_station = false
		else:
			break
	out["ok"] = added > 0
	out["turn_kind"] = "trajectory"
	out["log"].append("%s %s aggiunge %d segmenti verso %s%s."
		% [note, active.display_name(), added, str(goal),
			" evitando Informazioni quando possibile" if bool(plan["avoids_info"]) else ""])
	return out


static func best_route(state: GameState, graph: MapGraph,
		tf: TaskForce, goal: Vector2i) -> Dictionary:
	if tf == null or not graph.is_playable(goal):
		return {}
	var best := {}
	var best_len := 9999
	for end in [0, 1]:
		var start := tf.trajectory.end_hex(end)
		var r := _path(state, graph, tf, start, goal, true)
		var avoids := true
		if r.is_empty():
			r = _path(state, graph, tf, start, goal, false)
			avoids = false
		if r.is_empty():
			continue
		if r.size() < best_len:
			best_len = r.size()
			best = {"end": end, "steps": r, "avoids_info": avoids}
	return best


static func _path(state: GameState, graph: MapGraph, tf: TaskForce,
		start: Vector2i, goal: Vector2i, avoid_info: bool) -> Array[Vector2i]:
	var queue: Array[Vector2i] = [start]
	var prev := {start: Vector2i.MAX}
	while not queue.is_empty():
		var cur := queue.pop_front() as Vector2i
		if cur == goal:
			break
		for n in graph.adjacent_hexes(cur):
			if prev.has(n):
				continue
			if not graph.is_adjacent_for(tf.side, cur, n):
				continue
			if state.port_hexes().has(n) and n != goal:
				continue
			if tf.trajectory.occupies(n):
				continue
			if avoid_info and n != goal and state.triggers_info(n, tf.side):
				continue
			prev[n] = cur
			queue.append(n)
	if not prev.has(goal):
		return [] as Array[Vector2i]
	var out: Array[Vector2i] = []
	var h := goal
	while h != start:
		out.push_front(h)
		h = prev[h] as Vector2i
	return out


static func _nearest_friendly_port(graph: MapGraph, port_control: Dictionary,
		side: int, from: Vector2i) -> Dictionary:
	var best := {}
	var bestd := 999999
	for name_v: Variant in graph.ports.keys():
		var p: Dictionary = graph.ports[name_v]
		if not Completion._side_can(Completion.control_of(p, port_control), side):
			continue
		var h := p["hex"] as Vector2i
		var d := Hex.distance(from, h)
		if d < bestd:
			bestd = d
			best = p.duplicate()
			best["name"] = String(name_v)
	return best


static func _nearest_named_port(graph: MapGraph, from: Vector2i,
		names: Array[String]) -> String:
	var best := ""
	var bestd := 999999
	for name in names:
		if not graph.ports.has(name):
			continue
		var h := (graph.ports[name] as Dictionary)["hex"] as Vector2i
		var d := Hex.distance(from, h)
		if d < bestd:
			bestd = d
			best = name
	return best


static func _b1_convoy_destination(graph: MapGraph, tf: TaskForce) -> String:
	var current := _anchor_hex(tf)
	if graph.ports.has("Gibilterra") and current == (graph.ports["Gibilterra"] as Dictionary)["hex"]:
		return "Gibilterra"
	if graph.ports.has("Africa") and current == (graph.ports["Africa"] as Dictionary)["hex"]:
		return "Gibilterra"
	return _nearest_named_port(graph, current, ["Clyde", "Liverpool", "Gibilterra"])


static func _port_hex(graph: MapGraph, port_name: String) -> Vector2i:
	if not graph.ports.has(port_name):
		return Vector2i.MAX
	return (graph.ports[port_name] as Dictionary)["hex"] as Vector2i


static func _force_at_port(state: GameState, side: int,
		graph: MapGraph, port_name: String) -> TaskForce:
	var h := _port_hex(graph, port_name)
	if h == Vector2i.MAX:
		return null
	for tf in state.forces_of(side):
		if tf.trajectory.occupies(h):
			return tf
	return null


static func _nearest_force_to_port(state: GameState, side: int,
		graph: MapGraph, port_name: String) -> TaskForce:
	var h := _port_hex(graph, port_name)
	if h == Vector2i.MAX:
		return null
	var best: TaskForce = null
	var bestd := 999999
	for tf in state.forces_of(side):
		var d := Hex.distance(_anchor_hex(tf), h)
		if d < bestd:
			bestd = d
			best = tf
	return best


static func _longest_force(state: GameState, side: int) -> TaskForce:
	var best: TaskForce = null
	for tf in state.forces_of(side):
		if best == null or tf.length() > best.length():
			best = tf
	return best


static func _best_type_priority(state: GameState, side: int,
		types: Array[String]) -> TaskForce:
	for type_code in types:
		var tf := _shortest_force_with_type(state, side, type_code)
		if tf != null:
			return tf
	return null


static func _force_with_ship_name(state: GameState, side: int,
		ship_name: String) -> TaskForce:
	for tf in state.forces_of(side):
		for s in tf.ships:
			if s.name == ship_name and not s.sunk:
				return tf
	return null


static func _enemy_in_same_hex(state: GameState, side: int,
		tf: TaskForce) -> TaskForce:
	if tf == null:
		return null
	for enemy in state.forces_of(1 - side):
		if _shared_hex(tf, enemy) != Vector2i.MAX:
			return enemy
	return null


static func _best_contact_or_port_target(state: GameState, graph: MapGraph,
		side: int, port_name: String) -> TaskForce:
	var best_contact: TaskForce = null
	var bestd := 999999
	# `place_hex` e non `port_hex`: sugli inserti i luoghi che le procedure
	# nominano possono essere Punti di Interesse o caselle fuori mappa.
	var port := graph.place_hex(port_name)
	for tf in state.forces_of(1 - side):
		if tf.trajectory.contact_count() <= 0:
			continue
		var d := Hex.distance(_anchor_hex(tf), port) if port != Vector2i.MAX else 0
		if d < bestd:
			bestd = d
			best_contact = tf
	if best_contact != null:
		return best_contact
	return _nearest_enemy_to_hex(state, side, port)


static func _nearest_enemy_to_hex(state: GameState, side: int,
		h: Vector2i) -> TaskForce:
	var best: TaskForce = null
	var bestd := 999999
	for tf in state.forces_of(1 - side):
		var d := Hex.distance(_anchor_hex(tf), h)
		if d < bestd:
			bestd = d
			best = tf
	return best


static func _nearest_eligible_denmark_strait_force(state: GameState,
		side: int) -> TaskForce:
	var best: TaskForce = null
	var ref := Vector2i(13, -6)
	var bestd := 999999
	for tf in state.forces_of(side):
		if _has_convoy(tf) or _has_damaged(tf):
			continue
		var d := Hex.distance(_anchor_hex(tf), ref)
		if d < bestd:
			bestd = d
			best = tf
	return best


static func _denmark_strait_reference(graph: MapGraph) -> Vector2i:
	return _port_hex(graph, "Hvalfjordur")


static func _closer_port_to_enemy(graph: MapGraph, state: GameState,
		side: int, names: Array[String]) -> String:
	return _nearest_named_port(graph, _enemy_center(state, side), names)


static func _enemy_center(state: GameState, side: int) -> Vector2i:
	var enemies := state.forces_of(1 - side)
	if enemies.is_empty():
		return Vector2i.ZERO
	return _anchor_hex(enemies[0])


static func _create_unidentified_at(state: GameState, graph: MapGraph,
		side: int, port_name: String) -> TaskForce:
	return _create_force_at(state, graph, side, port_name, [], true)


static func _create_force_at(state: GameState, graph: MapGraph, side: int,
		port_name: String, ships: Array[String], unidentified: bool) -> TaskForce:
	var tf := TaskForce.new(0, side)
	tf.color = _color_for(side)
	tf.slot = _next_slot(state, tf.color)
	tf.name = "%s %s" % ["TF ignota" if unidentified else "TF solitaria", port_name]
	tf.unidentified = unidentified
	for s_name in ships:
		var sh := ShipRoster.shared().make(s_name)
		if sh != null:
			tf.ships.append(sh)
	if not tf.ships.is_empty() or tf.unidentified:
		tf.recompute_speed()
	if graph.ports.has(port_name):
		var p: Dictionary = graph.ports[port_name]
		tf.trajectory.become_station(p["hex"] as Vector2i)
		tf.trajectory.station_port = port_name
	state.add_task_force(tf)
	return tf


static func _create_force_in_hex(state: GameState, side: int, h: Vector2i,
		ships: Array[String], force_name: String) -> TaskForce:
	var tf := TaskForce.new(0, side)
	tf.color = _color_for(side)
	tf.slot = _next_slot(state, tf.color)
	tf.name = force_name
	for ship_name in ships:
		var ship := ShipRoster.shared().make(ship_name)
		if ship != null:
			tf.ships.append(ship)
	tf.recompute_speed()
	tf.trajectory.become_station(h)
	state.add_task_force(tf)
	return tf


static func _color_for(side: int) -> String:
	return "GE" if side == TaskForce.Side.KRIEGSMARINE else "Brown"


static func _next_slot(state: GameState, color: String) -> int:
	var out := 0
	for tf in state.task_forces:
		if tf.color == color:
			out = maxi(out, tf.slot + 1)
	return out


static func _best_hunter(state: GameState, side: int) -> TaskForce:
	var best: TaskForce = null
	var best_score := -9999.0
	for tf in state.forces_of(side):
		var score := _force_score(tf)
		if _has_convoy(tf):
			score -= 8.0
		if score > best_score:
			best_score = score
			best = tf
	return best


static func _preferred_hunter_for_code(state: GameState, side: int,
		code_hint: String) -> TaskForce:
	var h := code_hint.to_upper()
	if h.contains("XU"):
		return _best_unidentified(state, side)
	for type_code in ["BC", "PB", "CA", "BB", "CV"]:
		if h.contains(type_code):
			return _shortest_force_with_type(state, side, type_code)
	return null


static func _shortest_force(state: GameState, side: int) -> TaskForce:
	var best: TaskForce = null
	for tf in state.forces_of(side):
		if best == null or tf.length() < best.length():
			best = tf
	return best


static func _best_non_convoy(state: GameState, side: int) -> TaskForce:
	var best: TaskForce = null
	var best_score := -9999.0
	for tf in state.forces_of(side):
		if _has_convoy(tf):
			continue
		var score := _force_score(tf)
		if score > best_score:
			best_score = score
			best = tf
	return best


static func _best_unidentified(state: GameState, side: int) -> TaskForce:
	for tf in state.forces_of(side):
		if tf.unidentified:
			return tf
	return null


static func _shortest_force_with_convoy(state: GameState, side: int) -> TaskForce:
	var best: TaskForce = null
	for tf in state.forces_of(side):
		if not _has_convoy(tf):
			continue
		if best == null or tf.length() < best.length():
			best = tf
	return best


static func _shortest_force_with_type(state: GameState, side: int,
		type_code: String, exclude_red: bool = false) -> TaskForce:
	var best: TaskForce = null
	for tf in state.forces_of(side):
		if exclude_red and tf.color == "Red":
			continue
		if not _has_type(tf, type_code):
			continue
		if best == null or tf.length() < best.length():
			best = tf
	return best


static func _nearest_force_with_type(state: GameState, side: int,
		type_code: String, from: Vector2i) -> TaskForce:
	var best: TaskForce = null
	var bestd := 999999
	for tf in state.forces_of(side):
		if not _has_type(tf, type_code):
			continue
		var d := Hex.distance(from, _anchor_hex(tf))
		if d < bestd:
			bestd = d
			best = tf
	return best


static func _nearest_heavy_without_convoy(state: GameState, side: int,
		from: Vector2i) -> TaskForce:
	var best: TaskForce = null
	var bestd := 999999
	for tf in state.forces_of(side):
		if _has_convoy(tf):
			continue
		if not (_has_type(tf, "BB") or _has_type(tf, "BC")):
			continue
		var d := Hex.distance(from, _anchor_hex(tf))
		if d < bestd:
			bestd = d
			best = tf
	return best


static func _best_enemy_target(state: GameState, side: int, active: TaskForce) -> TaskForce:
	var best: TaskForce = null
	var best_score := -INF
	var from := _anchor_hex(active) if active != null else Vector2i.ZERO
	for tf in state.forces_of(1 - side):
		var score := _target_score(tf) - float(Hex.distance(from, _anchor_hex(tf))) * 0.25
		if score > best_score:
			best_score = score
			best = tf
	return best


static func _best_convoy_target(state: GameState, side: int, active: TaskForce) -> TaskForce:
	var best: TaskForce = null
	var bestd := 999999
	var from := _anchor_hex(active) if active != null else Vector2i.ZERO
	for tf in state.forces_of(1 - side):
		if not _has_convoy(tf):
			continue
		var d := Hex.distance(from, _anchor_hex(tf))
		if d < bestd:
			bestd = d
			best = tf
	return best


static func _nearest_force_to_convoy(state: GameState, side: int) -> TaskForce:
	var best: TaskForce = null
	var bestd := 999999
	for tf in state.forces_of(side):
		var target := _best_convoy_target(state, side, tf)
		if target == null:
			continue
		var d := Hex.distance(_anchor_hex(tf), _anchor_hex(target))
		if d < bestd:
			bestd = d
			best = tf
	return best


static func _target_score(tf: TaskForce) -> float:
	return _force_score(tf) + (10.0 if _has_convoy(tf) else 0.0) \
		+ (3.0 if tf.unidentified else 0.0)


static func _force_score(tf: TaskForce) -> float:
	if tf == null:
		return -9999.0
	var score := 0.0
	for s in tf.afloat_ships():
		match s.type_code:
			"BB":
				score += 8.0
			"BC":
				score += 7.0
			"PB":
				score += 6.0
			"CA":
				score += 4.0
			"CL":
				score += 3.0
			"CV":
				score += 5.0
			_:
				score += 1.0
		if s.kind == Ship.Kind.CONVOY:
			score += 6.0
		if s.damaged:
			score -= 1.0
	if tf.unidentified:
		score += 2.0
	return score


static func _has_convoy(tf: TaskForce) -> bool:
	if tf == null:
		return false
	for s in tf.ships:
		if s.kind == Ship.Kind.CONVOY:
			return true
	return false


static func _has_type(tf: TaskForce, type_code: String) -> bool:
	if tf == null:
		return false
	for s in tf.afloat_ships():
		if s.type_code == type_code:
			return true
	return false


static func _has_undamaged_type(tf: TaskForce, type_code: String) -> bool:
	if tf == null:
		return false
	for s in tf.afloat_ships():
		if s.type_code == type_code and not s.damaged:
			return true
	return false


static func _has_damaged(tf: TaskForce) -> bool:
	if tf == null:
		return false
	for s in tf.ships:
		if s.damaged and not s.sunk:
			return true
	return false


static func _first_damaged_force(state: GameState, side: int) -> TaskForce:
	for tf in state.forces_of(side):
		if _has_damaged(tf):
			return tf
	return null


## Le procedure che la chiamano lo scrivono tutte per esteso: "Remove Damaged
## British ships. If this empties one or more TFs, remove them". E p.1, in
## generale: "If an identified TF loses all its ships and becomes empty, remove
## it. It does not become unidentified."
##
## La seconda meta' qui mancava: la TF restava sulla mappa IDENTIFICATA e senza
## navi. Si vedeva in B3: il giocatore la Ingaggiava, la Battaglia non si apriva
## ("una delle due TF non ha navi") e l'azione si ripeteva all'infinito; intanto
## la stessa nave tornava disponibile e veniva "rivelata" in un'altra TF.
static func _remove_damaged_ships(state: GameState, side: int) -> void:
	for tf in state.forces_of(side).duplicate():
		var keep: Array[Ship] = []
		for s in tf.ships:
			if not (s.damaged and not s.sunk):
				keep.append(s)
		var emptied: bool = keep.size() < tf.ships.size() and keep.is_empty()
		tf.ships = keep
		tf.recompute_speed()
		if emptied and not tf.unidentified:
			state.remove_task_force(tf)


static func _anchor_hex(tf: TaskForce) -> Vector2i:
	if tf == null:
		return Vector2i.ZERO
	var t := tf.trajectory
	return t.station_hex if t.is_station() else t.end_hex(0)


static func _shared_hex(a: TaskForce, b: TaskForce) -> Vector2i:
	if a == null or b == null:
		return Vector2i.MAX
	var ah := a.trajectory.hexes()
	if a.trajectory.is_station():
		ah.append(a.trajectory.station_hex)
	for h in ah:
		if b.trajectory.occupies(h):
			return h
	return Vector2i.MAX
