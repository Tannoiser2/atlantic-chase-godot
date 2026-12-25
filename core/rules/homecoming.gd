class_name Homecoming
extends RefCounted

## Le regole speciali di OP1 Homecoming, agosto 1939 (fascicolo due giocatori
## pp.3-4): la guerra non e' ancora scoppiata, e puo' scoppiare.
##
##   "The war has not yet started, but it may during this scenario. Until it
##   starts, Battle may not be fought and no Air Strikes are allowed (but Air
##   Support is allowed). Engage action results that trigger Battle are
##   ignored, unless the Bremen is in the target TF, in which case the Bremen
##   is captured and the scenario ends."
##
##   Weather Check: con un '1' la Germania ha invaso la Polonia e la guerra e'
##   dichiarata.
##   Provocation, Case 1: un Ingaggio il cui risultato aprirebbe una Battaglia
##   fa tirare un dado; con '1' la guerra e' dichiarata e la Battaglia si
##   combatte.
##   Provocation, Case 2: una Task Force britannica che dichiara un Ingaggio in
##   un esagono con Murmansk, Kiel o Wilhelmshaven tira PRIMA un dado; con '1'
##   e' un incidente diplomatico e il tedesco vince lo scenario.
##   Murmansk: se il Bremen Completa a Murmansk prima della guerra puo' essere
##   confiscato: un dado, '1' = confiscato; -1 al dado se il britannico ha
##   eseguito un Ingaggio durante lo scenario.
##
## Lo scenario si riconosce da `solo_counters["op1"]`, che lo schieramento
## mette a vero: i contatori sono nel salvataggio, quindi guerra, Ingaggi e
## esito sopravvivono a una ricarica e viaggiano in rete. La classe e' pura;
## quello che ha da dire lo accoda in `news`, che i due cicli (vista e bot)
## svuotano nel registro.
##
## Lacuna dichiarata: la confisca non ha un vincitore stampato. La Vittoria di
## p.4 dice che i tedeschi vincono se il Bremen Completa "and is not
## confiscated", e che i britannici vincono se lo CATTURANO: un Bremen
## confiscato dai sovietici non e' ne' l'uno ne' l'altro. Qui lo scenario
## finisce e l'esito dice soltanto che i tedeschi non hanno vinto.

const PROVOCATION_PORTS := ["Murmansk", "Kiel", "Wilhelmshaven"]
const HOME_PORTS := ["Kiel", "Wilhelmshaven", "Murmansk"]


static func active(state: GameState) -> bool:
	return bool(state.solo_counters.get("op1", false))


static func at_war(state: GameState) -> bool:
	return bool(state.solo_counters.get("op1_war", false))


static func _say(state: GameState, line: String) -> void:
	var news: Array = state.solo_counters.get("op1_news", [])
	news.append(line)
	state.solo_counters["op1_news"] = news


## Le righe che lo scenario ha da scrivere nel registro, una volta sola.
static func take_news(state: GameState) -> Array:
	var news: Array = state.solo_counters.get("op1_news", [])
	if news.is_empty():
		return []
	state.solo_counters["op1_news"] = []
	return news


static func _declare_war(state: GameState, why: String) -> void:
	state.solo_counters["op1_war"] = true
	_say(state, "GUERRA DICHIARATA: %s. Da adesso si combattono le Battaglie e "
		% why + "sono permessi gli Attacchi Aerei (p.3).")


static func _end(state: GameState, winner: String, text: String) -> void:
	if String(state.solo_counters.get("op1_outcome", "")) != "":
		return
	state.solo_counters["op1_outcome"] = text
	state.solo_counters["op1_winner"] = winner


static func has_bremen(tf: TaskForce) -> bool:
	if tf == null:
		return false
	for ship in tf.ships:
		if ship.name == "Bremen":
			return true
	return false


## Perche' l'azione non si puo' dichiarare. Stringa vuota = si puo'.
static func action_refusal(state: GameState, key: String) -> String:
	if not active(state) or at_war(state):
		return ""
	if key == "AIR_STRIKE":
		return ("la guerra non e' ancora dichiarata: nessun Attacco Aereo "
			+ "(il Supporto Aereo resta permesso, p.3)")
	return ""


## Il tiro della Verifica Meteo: con '1' scoppia la guerra.
static func on_weather_roll(state: GameState, roll: int) -> void:
	if active(state) and not at_war(state) and roll == 1:
		_declare_war(state, "la Verifica Meteo ha dato 1, la Germania ha "
			+ "invaso la Polonia")


## Un Ingaggio e' stato dichiarato: Provocazione, Caso 2, e il conto degli
## Ingaggi britannici che pesa sulla confisca di Murmansk.
static func on_engage_declared(state: GameState, side: int, target_hex: Vector2i) -> void:
	if not active(state) or side != TaskForce.Side.ROYAL_NAVY:
		return
	state.solo_counters["op1_british_engaged"] = true
	if at_war(state):
		return
	for port_v: Variant in PROVOCATION_PORTS:
		if state.graph.port_hex(String(port_v)) != target_hex:
			continue
		var roll := state.rng.d6("Provocazione, Caso 2 (%s)" % String(port_v))
		if roll == 1:
			_declare_war(state, "un Ingaggio britannico davanti a %s ha "
				% String(port_v) + "provocato un incidente diplomatico")
			_end(state, "KRIEGSMARINE", ("Provocazione, Caso 2: il britannico "
				+ "ha provocato la guerra davanti a %s (1d6 = 1). Vince il "
				+ "tedesco (p.3).") % String(port_v))
		else:
			_say(state, ("Provocazione, Caso 2: Ingaggio britannico davanti a "
				+ "%s, 1d6 = %d. Nessun incidente.") % [String(port_v), roll])
		return


## Un risultato aprirebbe una Battaglia. Ritorna vero se si combatte.
static func before_battle(state: GameState, target: TaskForce) -> bool:
	if not active(state) or at_war(state):
		return true
	if has_bremen(target):
		_end(state, "ROYAL_NAVY", "Il Bremen e' stato catturato con un "
			+ "Ingaggio: vince il britannico (pp.3-4).")
		_say(state, "Il Bremen e' nella Task Force bersaglio: e' catturato.")
		return false
	var roll := state.rng.d6("Provocazione, Caso 1")
	if roll == 1:
		_declare_war(state, "un Ingaggio che apriva una Battaglia ha provocato "
			+ "la guerra (Caso 1, 1d6 = 1)")
		return true
	_say(state, ("Provocazione, Caso 1: 1d6 = %d. La guerra non e' dichiarata e "
		+ "il risultato che apriva la Battaglia e' ignorato (p.3).") % roll)
	return false


## Controlla se lo scenario e' finito e, se si', lo chiude. Ritorna vero se lo
## ha chiuso adesso.
static func check_end(state: GameState) -> bool:
	if not active(state) or state.solo_ended:
		return false
	if String(state.solo_counters.get("op1_outcome", "")) == "":
		for tf in state.task_forces:
			# una Task Force che ha Completato non ha piu' navi: i loro nomi
			# stanno in `completed_ships`
			if tf.completed and HOME_PORTS.has(tf.completed_port) \
					and (has_bremen(tf) or tf.completed_ships.has("Bremen")):
				_bremen_home(state, tf.completed_port)
	var outcome := String(state.solo_counters.get("op1_outcome", ""))
	if outcome == "":
		return false
	# "Finally, if a German ship is Damaged or sunk, the British win
	# regardless of the Bremen's fate (this is only possible after war is
	# declared)."
	if _german_ship_hurt(state):
		state.solo_counters["op1_winner"] = "ROYAL_NAVY"
		outcome += (" Ma una nave tedesca e' stata Danneggiata o affondata: "
			+ "vince il britannico, qualunque sia la sorte del Bremen (p.4).")
		state.solo_counters["op1_outcome"] = outcome
	state.solo_ended = true
	state.solo_end_reason = outcome
	return true


static func _bremen_home(state: GameState, port: String) -> void:
	if port != "Murmansk" or at_war(state):
		_end(state, "KRIEGSMARINE", "Il Bremen ha Completato a %s: vince il "
			% port + "tedesco (p.4).")
		return
	var engaged := bool(state.solo_counters.get("op1_british_engaged", false))
	var roll := state.rng.d6("confisca del Bremen a Murmansk")
	var total := roll - (1 if engaged else 0)
	var detail := "1d6 = %d%s" % [roll, " -1 per l'Ingaggio britannico = %d" % total
		if engaged else ""]
	if total <= 1:
		_end(state, "", ("Il Bremen ha Completato a Murmansk prima della guerra "
			+ "ed e' stato CONFISCATO dai sovietici (%s): i tedeschi non "
			+ "vincono. Il fascicolo non nomina un vincitore per questo caso "
			+ "(p.3).") % detail)
	else:
		_end(state, "KRIEGSMARINE", ("Il Bremen ha Completato a Murmansk e i "
			+ "sovietici lo lasciano rifornire (%s): vince il tedesco (pp.3-4).")
			% detail)


static func _german_ship_hurt(state: GameState) -> bool:
	if state.sunk_count(TaskForce.Side.KRIEGSMARINE) > 0:
		return true
	for tf in state.task_forces:
		if tf.side != TaskForce.Side.KRIEGSMARINE:
			continue
		for ship in tf.ships:
			if ship.damaged or ship.sunk:
				return true
	return false


## L'esito, per il pannello del Punteggio. Vuoto finche' si gioca.
static func outcome_text(state: GameState) -> String:
	if not active(state):
		return ""
	var outcome := String(state.solo_counters.get("op1_outcome", ""))
	if outcome != "":
		return outcome
	return "La guerra %s." % ("e' dichiarata" if at_war(state)
		else "non e' ancora dichiarata: niente Battaglie ne' Attacchi Aerei")
