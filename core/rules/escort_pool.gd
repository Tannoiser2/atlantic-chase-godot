class_name EscortPool
extends RefCounted

## La Riserva di Scorta ("Escort Pool") degli scenari operativi dal quarto in
## poi. Fascicolo due giocatori pp.15, 19, 23, 27, 31, 35.
##
##   "At set-up, the British player selects as many as three ships, placing
##   them in the Escort Pool on the game board. They may only be taken from
##   one or more British TFs (but not from Reinforcement Groups). The first
##   time each Convoy is involved in Battle (and it is alone in its TF), the
##   British player rolls a die and applies the result indicated by the Escort
##   Table. Do this when the Convoy is shifted to the Battle Board, after
##   completing the Engage action. After rolling the die, the British player
##   may change the result by awarding 1 VP to the German player and declaring
##   the new result. If a ship is selected from the Escort Pool, place it in
##   the Convoy's Task Force, shifting it immediately to the Battle Board. It
##   returns to the Convoy's TF after Battle."
##
## Quante navi e che cosa dice la Tabella cambiano da scenario a scenario: sono
## un dato (`escort_pool` in core/data/victory/, scritto da write_victory.py).
## Questa classe e' pura: la Riserva sta in `GameState.escort_pool`, come navi
## serializzate, e chi sceglie quale nave lo decide chi chiama.

## Quanto costa al britannico cambiare il risultato del dado.
const CHANGE_COST_VP := 1.0


static func capacity(rule: Dictionary) -> int:
	return int(rule.get("max", 0))


static func room_left(state: GameState, rule: Dictionary) -> int:
	return maxi(0, capacity(rule) - state.escort_pool.size())


## Le navi che il britannico puo' mettere nella Riserva: quelle delle sue Task
## Force, non i Convogli. Ognuna e' { tf, ship }.
static func candidates(state: GameState) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for tf in state.forces_of(TaskForce.Side.ROYAL_NAVY):
		for ship in tf.ships:
			if ship.kind == Ship.Kind.WARSHIP and not ship.sunk:
				out.append({"tf": tf, "ship": ship})
	return out


## Sposta una nave da una Task Force alla Riserva. Una Task Force rimasta
## senza navi esce dal gioco: non ha piu' niente da rappresentare.
static func put(state: GameState, rule: Dictionary, tf: TaskForce,
		ship: Ship) -> String:
	if rule.is_empty():
		return "questo scenario non ha una Riserva di Scorta"
	if room_left(state, rule) <= 0:
		return "la Riserva di Scorta e' piena (%d navi)" % capacity(rule)
	if tf == null or tf.side != TaskForce.Side.ROYAL_NAVY:
		return "le navi si prendono solo dalle Task Force britanniche"
	if not tf.ships.has(ship) or ship.kind != Ship.Kind.WARSHIP:
		return "non e' una nave di quella Task Force"
	tf.ships.erase(ship)
	state.escort_pool.append(ship.to_dict())
	if tf.ships.is_empty():
		state.remove_task_force(tf)
	else:
		tf.recompute_speed()
	state.changed.emit()
	return ""


static func names(state: GameState) -> Array[String]:
	var out: Array[String] = []
	for d in state.escort_pool:
		out.append(String(d.get("name", "?")))
	return out


## Il Convoglio di questa Task Force deve tirare sulla Tabella? Solo la prima
## volta, solo se e' da solo nella sua Task Force, e solo se nella Riserva e'
## rimasto qualcosa da mandargli.
static func needs_roll(state: GameState, rule: Dictionary, tf: TaskForce) -> bool:
	if rule.is_empty() or tf == null or state.escort_pool.is_empty():
		return false
	if tf.side != TaskForce.Side.ROYAL_NAVY or tf.ships.size() != 1:
		return false
	if not Convoy.is_convoy(tf.ships[0]):
		return false
	return not state.escorted_convoys.has(tf.id)


## Fra le due Task Force di una Battaglia, quella col Convoglio che deve
## tirare, o null.
static func convoy_to_roll(state: GameState, rule: Dictionary, a: TaskForce,
		b: TaskForce) -> TaskForce:
	if needs_roll(state, rule, a):
		return a
	if needs_roll(state, rule, b):
		return b
	return null


## Il modificatore al dado (Op9 p.35: "-1 if Convoy is dispersed; -1 if
## Archangel destination port").
static func modifier(rule: Dictionary, tf: TaskForce, graph: MapGraph) -> int:
	var mods: Dictionary = rule.get("modifiers", {})
	var total := 0
	if mods.has("dispersed") and not tf.ships.is_empty() and tf.ships[0].dispersed:
		total += int(mods["dispersed"])
	var by_port: Dictionary = mods.get("destination", {})
	for port_v: Variant in by_port.keys():
		var port_hex := graph.port_hex(String(port_v))
		if port_hex != Vector2i.MAX and tf.trajectory.occupies(port_hex):
			total += int(by_port[port_v])
	return total


static func row_for(rule: Dictionary, value: int) -> Dictionary:
	for row_v: Variant in rule.get("rows", []):
		var row: Dictionary = row_v
		if value >= int(row.get("min", 0)) and value <= int(row.get("max", 0)):
			return row
	return {}


## Tira il dado del Convoglio e lo segna come gia' tirato.
## Ritorna { roll, modifier, total, row, log }.
static func roll(state: GameState, rule: Dictionary, tf: TaskForce,
		graph: MapGraph) -> Dictionary:
	var die := state.rng.d6("Riserva di Scorta, %s" % tf.display_name())
	var mod := modifier(rule, tf, graph)
	var row := row_for(rule, die + mod)
	state.escorted_convoys.append(tf.id)
	state.changed.emit()
	return {"roll": die, "modifier": mod, "total": die + mod, "row": row,
		"log": "Riserva di Scorta (%s): 1d6 = %d%s -> %s." % [
			String(rule.get("page", "")), die,
			"" if mod == 0 else " %+d = %d" % [mod, die + mod], row_text(row)]}


## Le righe della Tabella diverse da `row`: quelle che il britannico puo'
## dichiarare al posto del risultato, pagando 1 VP al tedesco.
static func other_rows(rule: Dictionary, row: Dictionary) -> Array:
	var out: Array = []
	for other_v: Variant in rule.get("rows", []):
		if other_v != row:
			out.append(other_v)
	return out


static func row_text(row: Dictionary) -> String:
	if row.is_empty():
		return "nessuna riga della Tabella"
	match String(row.get("who", "NONE")):
		"KRIEGSMARINE":
			return "il tedesco sceglie una nave dalla Riserva"
		"ROYAL_NAVY":
			if int(row.get("up_to", 0)) > int(row.get("count", 1)):
				return "il britannico sceglie una o due navi dalla Riserva"
			if int(row.get("count", 1)) >= 2:
				return "il britannico sceglie due navi dalla Riserva"
			return "il britannico sceglie una nave dalla Riserva"
	return "nessuna scorta"


## Chi sceglie, come TaskForce.Side, o -1 se la riga non manda nessuno.
static func chooser(row: Dictionary) -> int:
	match String(row.get("who", "NONE")):
		"KRIEGSMARINE":
			return TaskForce.Side.KRIEGSMARINE
		"ROYAL_NAVY":
			return TaskForce.Side.ROYAL_NAVY
	return -1


## Quante navi si devono, e quante al massimo si possono, mandare.
static func must_send(state: GameState, row: Dictionary) -> int:
	if chooser(row) < 0:
		return 0
	return mini(int(row.get("count", 1)), state.escort_pool.size())


static func may_send(state: GameState, row: Dictionary) -> int:
	if chooser(row) < 0:
		return 0
	return mini(maxi(int(row.get("count", 1)), int(row.get("up_to", 0))),
		state.escort_pool.size())


## Manda una nave della Riserva nella Task Force del Convoglio.
static func send(state: GameState, tf: TaskForce, ship_name: String) -> Ship:
	for i in state.escort_pool.size():
		if String(state.escort_pool[i].get("name", "")) == ship_name:
			var ship := Ship.from_dict(state.escort_pool[i])
			state.escort_pool.remove_at(i)
			tf.ships.append(ship)
			tf.recompute_speed()
			state.changed.emit()
			return ship
	return null


## Riempie la Riserva per chi non sceglie a mano: incrociatori presi dalle Task
## Force britanniche piu' numerose, una nave alla volta, lasciando a ognuna
## almeno due navi e senza toccare corazzate e portaerei. E' una policy - il
## fascicolo dice solo "as many as" - e serve al computer e alle partite
## giocate da sole. Ritorna i nomi delle navi spostate.
static func fill_by_policy(state: GameState, rule: Dictionary) -> Array[String]:
	var moved: Array[String] = []
	while room_left(state, rule) > 0:
		var best_tf: TaskForce = null
		var best_ship: Ship = null
		for tf in state.forces_of(TaskForce.Side.ROYAL_NAVY):
			if tf.ships.size() < 3:
				continue
			if best_tf != null and tf.ships.size() <= best_tf.ships.size():
				continue
			for ship in tf.ships:
				if ship.kind == Ship.Kind.WARSHIP and not ship.damaged \
						and ["CA", "CL"].has(ship.type_code):
					best_tf = tf
					best_ship = ship
		if best_tf == null:
			break
		if put(state, rule, best_tf, best_ship) != "":
			break
		moved.append(best_ship.name)
	return moved


## Il tiro e l'invio, per chi non sceglie a mano: il britannico non paga mai
## per cambiare il risultato, il tedesco manda la nave piu' debole, il
## britannico la piu' forte e tutte quelle che la riga gli concede. Ritorna le
## righe di registro.
static func resolve_by_policy(state: GameState, rule: Dictionary, a: TaskForce,
		b: TaskForce, graph: MapGraph) -> Array[String]:
	var lines: Array[String] = []
	var convoy := convoy_to_roll(state, rule, a, b)
	if convoy == null:
		return lines
	var r := roll(state, rule, convoy, graph)
	lines.append(String(r["log"]))
	var row: Dictionary = r["row"]
	var who := chooser(row)
	var count := may_send(state, row) if who == TaskForce.Side.ROYAL_NAVY \
		else must_send(state, row)
	for i in count:
		var ship := send(state, convoy,
			pick_by_strength(state, who == TaskForce.Side.KRIEGSMARINE))
		if ship != null:
			lines.append("%s lascia la Riserva e scorta %s." % [ship.name,
				convoy.display_name()])
	return lines


## La nave della Riserva che vale meno (`weakest`) o di piu': e' la policy di
## chi gioca da solo, non una regola. Il tedesco manda la piu' debole, il
## britannico la piu' forte.
static func pick_by_strength(state: GameState, weakest: bool) -> String:
	var best := ""
	var best_value := 0
	for d in state.escort_pool:
		var ship := Ship.from_dict(d)
		var value := ship.defense * 10 + int(ship.type_code == "BB") * 3 \
			+ int(ship.type_code == "BC") * 2 + int(ship.type_code == "CA")
		if best == "" or (value < best_value if weakest else value > best_value):
			best = ship.name
			best_value = value
	return best
