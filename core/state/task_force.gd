class_name TaskForce
extends RefCounted

## Una Task Force: un gruppo di navi rappresentato sulla mappa da una Stazione
## o da una Traiettoria.
##
## I colori corrispondono ai set di pedine del modulo:
##   Kriegsmarine -> GE 0..4
##   Royal Navy   -> Brown 0..2, Tan 0..3, Red 0..2

enum Side { KRIEGSMARINE, ROYAL_NAVY }

var id: int = 0
var side: int = Side.KRIEGSMARINE
var color: String = "GE"       ## "GE" | "Brown" | "Tan" | "Red"
var slot: int = 0              ## indice nel set colore
var name: String = ""

## Le navi della Task Force.
var ships: Array[Ship] = []

## Velocita' della TF: indice in TimeLapse.Speed.
## Regola: e' quella della nave piu' lenta. Se ci sono navi, viene ricalcolata;
## il campo resta impostabile a mano per gli scenari privi di elenco navi.
var speed: int = TimeLapse.Speed.MEDIUM

var trajectory: Trajectory = null

## Segnalini assegnati alla TF nel suo complesso (non a un segmento).
var evasive: bool = false

## La Task Force ha eseguito il Completamento e ha lasciato il gioco. Il porto
## resta segnato perche' in una Operazione di campagna le navi possono tornare
## in gioco piu' avanti, e da li' devono ripartire.
var completed: bool = false
var completed_port: String = ""
## Navi che hanno lasciato la mappa con un Completamento riuscito. `ships` viene
## svuotato perche' quelle pedine non sono piu' in gioco, ma il registro e il
## salvataggio devono poter spiegare che fine ha fatto la TF.
var completed_ships: Array[String] = []

## Task Force NON IDENTIFICATA, solo nel modo solitario.
##
## L'avversario immaginario muove Task Force di cui non si sa niente: non
## hanno navi nella loro casella del Display, perche' non e' ancora stato
## deciso quali siano. Finche' restano cosi' la loro velocita' e' "molto
## lenta" - non perche' siano lente, ma perche' non sapendo cosa contengono
## non si puo' presumere di piu'.
##
## Si identificano quando succede loro qualcosa che costringe a guardarci
## dentro: un risultato che tocca una delle loro navi, o il passaggio sulla
## Mappa di Battaglia. Allora si tira sulla tabella "Identificare la TF" e le
## navi compaiono.
var unidentified: bool = false
var leader: String = ""

## Stato speciale per scenari solitari. Le chiavi sono sempre esplicite e
## scenario-specifiche: meglio un flag nominato che una regola nascosta in UI.
var solo_flags: Dictionary = {}


func _init(p_id: int = 0, p_side: int = Side.KRIEGSMARINE) -> void:
	id = p_id
	side = p_side
	trajectory = Trajectory.new()


func is_station() -> bool:
	return trajectory.is_station()


func length() -> int:
	return trajectory.length()


func info_count() -> int:
	return trajectory.info_count()


## RB p.21: una TF con un segnalino Informazioni non puo' fare Completamento.
func can_complete() -> bool:
	return trajectory.info_count() == 0


## La velocita' della TF e' quella della sua nave piu' lenta (le navi affondate
## non contano). Senza elenco navi resta il valore impostato dallo scenario.
func recompute_speed() -> int:
	# Una Task Force non identificata e' "molto lenta" per definizione, non
	# perche' contenga navi lente: non sapendo cosa contiene, non si puo'
	# presumere di piu'. E' anche quello che la rende raggiungibile.
	if unidentified:
		speed = TimeLapse.Speed.VERY_SLOW
		return speed
	var slowest := -1
	for s in ships:
		if s.sunk:
			continue
		var sp := s.current_speed()
		if slowest < 0 or sp < slowest:
			slowest = sp
	if slowest >= 0:
		speed = slowest
	return speed


func afloat_ships() -> Array[Ship]:
	var out: Array[Ship] = []
	for s in ships:
		if not s.sunk:
			out.append(s)
	return out


func is_eliminated() -> bool:
	return not ships.is_empty() and afloat_ships().is_empty()


func display_name() -> String:
	if name != "":
		return name
	var s := "KM" if side == Side.KRIEGSMARINE else "RN"
	return "%s %s-%d" % [s, color, slot]


## Etichetta corta per il badge sulla mappa. Deve stare dentro un rettangolino
## di pochi pixel, quindi si tronca - NON si tiene solo la prima parola: gli
## scenari chiamano le Task Force "RN Brown-0", e la prima parola sarebbe la
## bandiera, cioe' l'unica cosa che il badge non ha bisogno di dire.
func short_name() -> String:
	if name != "":
		return name if name.length() <= 12 else name.substr(0, 11) + "."
	return "%s %d" % ["KM" if side == Side.KRIEGSMARINE else "RN", slot]


func to_dict() -> Dictionary:
	var sh: Array = []
	for s in ships:
		sh.append(s.to_dict())
	return {
		"id": id, "side": side, "color": color, "slot": slot, "name": name,
		"ships": sh, "speed": speed, "evasive": evasive, "leader": leader,
		"completed": completed, "completed_port": completed_port,
		"completed_ships": completed_ships.duplicate(),
		"unidentified": unidentified,
		"solo_flags": solo_flags.duplicate(true),
		"trajectory": trajectory.to_dict(),
	}


static func from_dict(d: Dictionary) -> TaskForce:
	var tf := TaskForce.new(int(d.get("id", 0)), int(d.get("side", 0)))
	tf.color = String(d.get("color", "GE"))
	tf.slot = int(d.get("slot", 0))
	tf.name = String(d.get("name", ""))
	# Gli scenari elencano le navi per NOME: le statistiche si prendono dal
	# ruolino (core/data/ships.json). Un nome sconosciuto produce comunque una
	# nave, ma senza statistiche, e il log lo dira' al primo Colpo.
	var ss: Array[Ship] = []
	for s_v: Variant in d.get("ships", []):
		if typeof(s_v) == TYPE_STRING:
			var from_roster := ShipRoster.shared().make(String(s_v))
			ss.append(from_roster if from_roster != null else Ship.new(String(s_v)))
		else:
			ss.append(Ship.from_variant(s_v))
	# Navi che il fascicolo schiera gia' Danneggiate (Op8 p.31: "Murmansk CA
	# (Damaged)"). Lo scenario le elenca per nome; in un salvataggio lo stato
	# sta gia' dentro la nave e questa lista non c'e'.
	for name_v: Variant in d.get("damaged_ships", []):
		for sh in ss:
			if sh.name == String(name_v) and not sh.damaged:
				sh.apply_damage()
	tf.ships = ss
	tf.speed = int(d.get("speed", TimeLapse.Speed.MEDIUM))
	# `unidentified` va letto PRIMA di ricalcolare la velocita': e' proprio
	# quel flag a deciderla, e leggerlo dopo la lasciava sbagliata
	tf.unidentified = bool(d.get("unidentified", false))
	if not ss.is_empty() or tf.unidentified:
		tf.recompute_speed()
	tf.evasive = bool(d.get("evasive", false))
	tf.completed = bool(d.get("completed", false))
	tf.completed_port = String(d.get("completed_port", ""))
	for name_v: Variant in d.get("completed_ships", []):
		tf.completed_ships.append(String(name_v))
	tf.leader = String(d.get("leader", ""))
	tf.solo_flags = (d.get("solo_flags", {}) as Dictionary).duplicate(true)
	tf.trajectory = Trajectory.from_dict(d.get("trajectory", {}))
	return tf
