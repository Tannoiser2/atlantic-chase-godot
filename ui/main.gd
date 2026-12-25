extends Node2D

## Controller principale della mappa (M3) e editor del grafo (M1c).
##
## Due modalita' nella stessa scena:
##   GIOCO   - selezione TF, costruzione della Traiettoria, Scorrere del Tempo, undo
##   EDITOR  - correzione del grafo: esagoni giocabili, lati "not adjacent", salvataggio
##
## L'editor sta qui e non in un'applicazione separata perche' le correzioni del
## grafo si scoprono giocando ("questa mossa non dovrebbe essere legale"), e si
## vogliono fare subito, guardando la stessa mappa.

enum Mode { PLAY, EDITOR }

const SCENARIO_DIR := "res://core/data/scenarios/"
const MAP_INPUT_PROXY := preload("res://ui/map_view/map_input_proxy.gd")

signal _hex_choice_made(h: Vector2i)
signal _status_choice_made(index: int)

var graph: MapGraph
var state: GameState
var log: CommandLog
var engine: ActionEngine

var board: MapBoard
var traj_layer: TrajectoryRenderer
var cam: MapCamera
var hud: Control

var mode: int = Mode.PLAY
var selected_tf: TaskForce = null
var active_end: int = 1            ## capo su cui si estende: 0 testa, 1 coda
var edit_anchor: Vector2i = Vector2i.MAX

## Trascinamento per disegnare la Traiettoria: si tiene premuto su una Task
## Force (o su un capo della sua Traiettoria) e si trascina sugli esagoni; i
## segmenti si accumulano in anteprima e si confermano al rilascio. E' il gesto
## naturale per tracciare una rotta, invece di un clic per esagono.
var dragging: bool = false
var drag_end: int = 1
var drag_path: Array[Vector2i] = []
var _press_hex: Vector2i = Vector2i.MAX
var _press_shift: bool = false
var _trajectory_action_armed: bool = false

## Su schermo tattile non esiste il tasto destro: un tocco prolungato sullo
## stesso esagono fa la stessa cosa, cioe' rimuove un segmento dal capo piu'
## vicino. Il conto parte alla pressione e si annulla se il dito si sposta.
const LONG_PRESS_SECONDS := 0.55
var _press_time: float = 0.0
var _long_press_done: bool = false
var scenario_ids: Array[String] = []
var scenario_index: int = 0
var scenario: Scenario = null

## Tabella dei Punti Vittoria dello scenario in corso, e chi ci porta gli
## eventi. Restano null finche' lo scenario non ha una tabella trascritta: in
## quel caso si gioca lo stesso, semplicemente nessuno segna punti.
var victory: Victory = null
var vp_tracker: VictoryTracker = null
var solo: SoloOpponent = null

var _messages: Array[String] = []

## La partita in rete, se ce n'e' una: vedi ui/net/partita_in_rete.gd.
var _net: PartitaInRete = null
var _message_bot_trace: Array[int] = []
var _message_seq: int = 0
var _bot_trace_serial: int = 0
var _active_bot_trace: int = 0
var _expanded_bot_traces: Dictionary = {}
## Gruppi di righe di servizio aperti a mano, per indice dell'ultima riga.
var _expanded_service: Dictionary = {}
var _last_bot_summary: String = ""
var _battle_post_time_lapse: Array[TaskForce] = []
var _battle_post_bl2_incident: bool = false

## MS12 e' TRE Battaglie di due Round (fascicolo a due giocatori p.51). Qui si
## tiene il filo fra una Parte e l'altra: quale Parte si sta giocando, le navi
## che tornano col loro danno, se il Convoglio e' gia' stato bersagliato - che
## e' un modificatore del tiro delle Forze - e l'attitudine segreta scelta dal
## tedesco prima del tiro.
var _ms12: Ms12 = null
var _ms12_part: int = 0
var _ms12_carried: Dictionary = {}
var _ms12_convoy_targeted: bool = false
var _ms12_scharnhorst_attitude: int = -1
var _hex_choice_active: bool = false
var _hex_choice_options: Dictionary = {}
var _hex_choice_prompt: String = ""
var _bl1_fueling_running: bool = false

const MAP_TOP := 132.0
const MAP_LEFT := 310.0
const MAP_RIGHT := 410.0
const BOTTOM_H := 236.0
const MARGIN := 12.0

## Larghezze minime, sotto le quali trascinare un bordo non ha piu' senso:
## un pannello piu' stretto di cosi' non mostra piu' quello che contiene.
const MIN_INSET_W := 200.0
const MIN_LOG_W := 54.0
const MIN_BOTTOM_H := 90.0
const MIN_MAP_W := 320.0
const MIN_MAP_H := 240.0
## Quanto deve restare ai pannelli quando la mappa inserto si prende la
## sinistra. In quella disposizione i pannelli sono IMPILATI, non affiancati,
## quindi non serve la larghezza della scheda della Task Force: serve quella
## che rende leggibile una riga di testo.
const MIN_PANELS_W := 380.0

## Le tre misure dello spazio di lavoro. Erano costanti, e con loro il layout
## era quello e basta: la fascia inferiore restava alta 328 px anche quando
## conteneva quattro righe, e la colonna delle mappe inserto restava larga 310
## anche quando non c'era nessuna mappa da metterci. Adesso sono misure, i
## bordi si trascinano, e `_apply_layout()` e' l'unico posto che le applica -
## se no cinque pannelli finiscono a credere cose diverse su dov'e' il bordo.
## 0 = larghezza automatica (quella che fa riempire l'altezza alla mappa
## inserto); un valore positivo e' la scelta di chi ha trascinato il bordo.
var _inset_w_manual := 0.0
var _log_w := 350.0
var _bottom_h := BOTTOM_H

var _map_container: SubViewportContainer = null
var _map_viewport: SubViewport = null
var _map_frame: Panel = null
var _bottom_row: BoxContainer = null
var _grab_inset: Panel = null
var _grab_log: Panel = null
var _grab_bottom: Panel = null
var _dragging := ""
## "" = Mappa Operazionale, altrimenti la chiave dell'inserto in uso.
var _current_map_key: String = ""


func _build_map_viewport() -> void:
	var layer := CanvasLayer.new()
	layer.name = "MapSurface"
	layer.layer = 0
	add_child(layer)

	_map_frame = Panel.new()
	_map_frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_frame.offset_top = MAP_TOP
	_map_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var frame_style := StyleBoxFlat.new()
	frame_style.bg_color = Color(0.015, 0.02, 0.025, 1.0)
	frame_style.border_color = Color(0.32, 0.43, 0.50, 1.0)
	frame_style.set_border_width_all(1)
	_map_frame.add_theme_stylebox_override("panel", frame_style)
	layer.add_child(_map_frame)

	_map_container = SubViewportContainer.new()
	_map_container.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_container.offset_top = MAP_TOP + 1
	_map_container.stretch = true
	_map_container.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.add_child(_map_container)

	_map_viewport = SubViewport.new()
	_map_viewport.name = "MapViewport"
	_map_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_map_viewport.handle_input_locally = true
	_map_container.add_child(_map_viewport)
	_resize_map_viewport()
	get_viewport().size_changed.connect(_resize_map_viewport)


func _resize_map_viewport() -> void:
	# Con stretch attivo e' il Container ad assegnare automaticamente la
	# dimensione al SubViewport. Alla camera resta soltanto da ricalcolare i
	# limiti quando la finestra cambia forma.
	if cam != null:
		cam.call_deferred("_clamp_position")


## L'unico posto che decide dov'e' ogni bordo dello spazio di lavoro.
##
## Cinque controlli confinano sugli stessi bordi - cornice della mappa,
## SubViewport, colonna del registro, fascia dei pannelli e maniglie - e finche'
## ognuno teneva i suoi offset scritti a mano bastava cambiarne uno per lasciare
## gli altri a guardare un bordo che non c'era piu'.
##
## Ci sono DUE disposizioni, e a sceglierle e' la forma della mappa.
##
##   Mappa Operazionale: e' larga. Sta al centro, il registro a destra, i
##   pannelli in una fascia sotto.
##
##   Mappa inserto: e' ALTA. I cinque scenari inserto si giocavano su una mappa
##   verticale infilata in un riquadro orizzontale, con due fasce nere ai lati
##   e la mappa rimpicciolita per starci. Adesso la superficie di gioco prende
##   la colonna di sinistra, alta quanto la finestra e larga quanto serve alla
##   sua proporzione, e i pannelli si prendono il centro liberato - dove hanno
##   piu' spazio di quanto ne avessero nella fascia.
func _apply_layout() -> void:
	if _map_frame == null or _map_container == null:
		return
	var full := get_viewport_rect().size
	var right := _log_w if _log_expanded else MIN_LOG_W
	if _log_panel != null:
		_log_panel.offset_left = -_log_w if _log_expanded else -MIN_LOG_W
	if _inset_layout():
		var w := _inset_map_width(full)
		# I due pannelli si IMPILANO. Affiancati vivevano in una fascia larga
		# 1576; qui la colonna centrale ne ha meno di 500, e la scheda della
		# Task Force - che ne pretende 560 - schiacciava quello di stato a una
		# colonna di caratteri, una lettera per riga.
		_bottom_row.vertical = true
		_tf_row.vertical = true
		_tf_info.custom_minimum_size.y = 104.0
		_tf_panel.custom_minimum_size.x = 0.0
		_frame_map(MARGIN, full.x - MARGIN - w, MARGIN)
		if _log_panel != null:
			_log_panel.offset_bottom = -MARGIN
		if _bottom_row != null:
			_bottom_row.offset_left = w + 2.0 * MARGIN
			# Qui il registro e' alto quanto la finestra, non si ferma sopra
			# la fascia: se la fascia arrivasse al bordo destro come nell'altra
			# disposizione, la scheda della Task Force finirebbe SOPRA il
			# registro - e si leggevano tutti e due insieme.
			_bottom_row.offset_right = -(right + MARGIN)
			_bottom_row.offset_top = MAP_TOP - full.y
	else:
		_bottom_row.vertical = false
		_tf_row.vertical = false
		_tf_info.custom_minimum_size.y = 48.0
		_tf_panel.custom_minimum_size.x = 560.0
		var bottom := _bottom_height() + 2.0 * MARGIN
		_frame_map(MARGIN, right, bottom)
		if _log_panel != null:
			_log_panel.offset_bottom = -bottom
		if _bottom_row != null:
			_bottom_row.offset_left = MARGIN
			_bottom_row.offset_right = -MARGIN
			_bottom_row.offset_top = -(_bottom_height() + MARGIN)
	_place_guide(full, right)
	_place_grabbers()
	_resize_map_viewport()


## La striscia guida e gli strumenti della mappa stanno SOPRA la mappa, quindi
## la seguono quando cambia posto o misura.
func _place_guide(full: Vector2, right: float) -> void:
	if _map_tools == null:
		return
	var map_left := MARGIN
	var map_right := full.x - right
	var map_bottom := full.y - (_bottom_height() + 2.0 * MARGIN)
	if _inset_layout():
		map_right = MARGIN + _inset_map_width(full)
		map_bottom = full.y - MARGIN
	_map_tools.visible = _battle_view == null
	_map_tools.position = Vector2(map_left + 10.0,
		map_bottom - _map_tools.get_combined_minimum_size().y - 10.0)


func _frame_map(left: float, right: float, bottom: float) -> void:
	_map_frame.offset_left = left
	_map_frame.offset_right = -right
	_map_frame.offset_bottom = -bottom
	_map_container.offset_left = left + 1.0
	_map_container.offset_right = -right - 1.0
	_map_container.offset_bottom = -bottom - 1.0


## Si gioca su una mappa inserto?
func _inset_layout() -> bool:
	return _current_map_key != ""


## Quanto larga la colonna della mappa inserto.
##
## Di suo, quanto serve perche' la mappa riempia l'altezza disponibile alla sua
## proporzione: e' il motivo per cui la si sposta a sinistra. Chi trascina il
## bordo decide diversamente, e `_inset_w` tiene la sua scelta.
func _inset_map_width(full: Vector2) -> float:
	# Il tetto deve tenere conto ANCHE del registro, che in questa disposizione
	# e' alto quanto la finestra e sta accanto ai pannelli, non sopra di loro.
	# Contando solo i pannelli, la mappa si prendeva 675 px, ne restavano 479
	# ai pannelli che ne pretendono 593, e la scheda della Task Force sbordava
	# sopra il registro.
	var log_w := _log_w if _log_expanded else MIN_LOG_W
	var room := full.x - MIN_PANELS_W - log_w - 3.0 * MARGIN
	var top := maxf(MIN_INSET_W, room)
	if _inset_w_manual > 0.0:
		return clampf(_inset_w_manual, MIN_INSET_W, top)
	var height := full.y - MAP_TOP - 2.0 * MARGIN
	var aspect := 0.75
	if graph != null and graph.map_size.y > 0:
		aspect = float(graph.map_size.x) / float(graph.map_size.y)
	return clampf(height * aspect, MIN_INSET_W, top)


var _layout_queued := false


func _queue_layout() -> void:
	if _layout_queued:
		return
	_layout_queued = true
	_run_queued_layout.call_deferred()


func _run_queued_layout() -> void:
	_layout_queued = false
	_apply_layout()


func _bottom_height() -> float:
	if _bottom_row == null:
		return _bottom_h
	# Il riquadro delle scelte ha un testo che va a capo, e la sua altezza
	# minima dipende dalla larghezza: appena compare non e' ancora disposto, e
	# per un fotogramma chiede l'altezza di un testo largo zero - una lettera
	# per riga. Preso per buono, la fascia saliva fino in cima e la mappa
	# spariva. Una fascia non puo' comunque mangiarsi piu' di meta' finestra.
	var wanted := maxf(_bottom_h, _bottom_row.get_combined_minimum_size().y)
	return minf(wanted, get_viewport_rect().size.y * 0.5)


## Le maniglie, sui bordi che si possono spostare. Sono sottili ma non
## invisibili: un bordo trascinabile che non si vede non lo trascina nessuno.
## Quali esistono dipende dalla disposizione: con la mappa inserto a sinistra
## non c'e' nessuna fascia inferiore, e quindi nessun bordo inferiore.
func _place_grabbers() -> void:
	if _grab_bottom == null:
		return
	var full := get_viewport_rect().size
	var right := _log_w if _log_expanded else MIN_LOG_W
	_grab_log.offset_left = -right
	_grab_log.offset_right = -right + 8.0
	_grab_log.offset_top = MAP_TOP
	if _inset_layout():
		var w := _inset_map_width(full)
		_grab_inset.visible = true
		_grab_inset.offset_left = w + MARGIN
		_grab_inset.offset_right = w + 2.0 * MARGIN
		_grab_inset.offset_top = MAP_TOP
		_grab_inset.offset_bottom = -MARGIN
		_grab_log.offset_bottom = -MARGIN
		_grab_bottom.visible = false
		return
	var bottom := _bottom_height() + 2.0 * MARGIN
	_grab_inset.visible = false
	_grab_log.offset_bottom = -bottom
	_grab_bottom.visible = true
	_grab_bottom.offset_left = MARGIN
	_grab_bottom.offset_right = -right
	_grab_bottom.offset_top = -bottom
	_grab_bottom.offset_bottom = -bottom + 8.0


func _ready() -> void:
	UiTheme.install()
	graph = MapGraph.load_default()
	if graph.load_error != "":
		push_error(graph.load_error)
	state = GameState.new(graph, 20240114)
	engine = ActionEngine.load_default()

	_build_map_viewport()

	board = MapBoard.new()
	board.name = "Board"
	_map_viewport.add_child(board)
	board.setup(graph)

	traj_layer = TrajectoryRenderer.new()
	traj_layer.name = "Trajectories"
	traj_layer.z_index = 10
	_map_viewport.add_child(traj_layer)
	traj_layer.setup(graph, state)

	cam = MapCamera.new()
	cam.name = "Camera"
	_map_viewport.add_child(cam)
	cam.make_current()
	cam.setup(Vector2(graph.map_size))

	var input_proxy: Node = MAP_INPUT_PROXY.new()
	input_proxy.receiver = self
	_map_viewport.add_child(input_proxy)

	_build_hud()

	scenario_ids = Scenario.list_ids()
	_load_scenario_at(_default_scenario_index())

	log = CommandLog.new(state)
	_msg("Pronto.")
	if Session.resume_path != "":
		var resume := Session.resume_path
		Session.resume_path = ""
		_load_save_path(resume)
	_refresh()


# ------------------------------------------------------------------ scenari --

## Lo scenario scelto nella schermata iniziale; se manca (avvio diretto della
## scena di gioco, come nei test e negli screenshot) si parte da Rheinubung.
func _default_scenario_index() -> int:
	if Session.has_choice():
		var idx := scenario_ids.find(Session.scenario_id)
		if idx >= 0:
			return idx
	for i in scenario_ids.size():
		if scenario_ids[i].begins_with("Op5"):
			return i
	return 0


func _load_scenario_at(idx: int, offer_setup_choices: bool = true) -> void:
	if scenario_ids.is_empty():
		_msg("nessuno scenario (esegui tools/import_scenarios.py)")
		return
	scenario_index = wrapi(idx, 0, scenario_ids.size())
	scenario = Scenario.load_by_id(scenario_ids[scenario_index])
	if scenario.load_error != "":
		_msg(scenario.load_error)
		return
	# La superficie va scelta PRIMA di schierare: cinque scenari solitari si
	# giocano su una mappa inserto, non sulla Mappa Operazionale.
	_use_map_for(scenario)
	state.apply_dict(scenario.to_state_dict())
	state.configure_port_info_triggers(scenario.port_control())
	# apply_dict riparte dal dizionario dello scenario, che non sa nulla delle
	# Regole Avanzate: la scelta va rimessa dopo, se no cambiare scenario la
	# perde in silenzio.
	state.advanced_battle = Session.advanced_battle
	state.optional_rules = Session.optional_rules.duplicate()
	victory = Victory.from_scenario(scenario)
	vp_tracker = VictoryTracker.new(victory, state)
	solo = SoloOpponent.load_for(scenario.id)
	# Il computer gioca solo dove non c'e' gia' un avversario stampato (i
	# solitari hanno le loro tabelle) e dove c'e' una mappa da giocare.
	state.computer_side = Session.computer_side \
		if solo == null and _solo_player_side() < 0 \
			and not scenario.is_battle_scenario() else -1
	_select_first_initiative_force()
	log = CommandLog.new(state)
	if solo != null:
		solo.set_phase(state.solo_phase, state.solo_phase_reason)
	_msg("Scenario: %s  -  %d Task Force, %d navi"
		% [scenario.title, state.task_forces.size(), scenario.ship_count()])
	if state.computer_side >= 0:
		_msg("Il computer gioca la %s. Le Battaglie che apre nel suo turno si "
			% Initiative.side_name(state.computer_side)
			+ "risolvono da sole.")
	if solo != null:
		_msg("Solitario: tabelle caricate (%s). L'avversario immaginario agisce da solo quando riceve l'Iniziativa."
			% ("Tardi" if solo.phase == SoloOpponent.Phase.LATE else "Presto"))
	if not scenario.map_info.is_empty() and state.task_forces.is_empty():
		_msg("Scenario non ancora giocabile: %s. %s" % [
			String(scenario.map_info.get("name", "mappa speciale")),
			String(scenario.map_info.get("status", "schieramento non trascritto"))])
		if graph.is_inset():
			_msg("La mappa pero' c'e': %d esagoni, %d porti, %d frecce 'non adiacente'%s. "
				% [graph.hex_count(), graph.port_count(), graph.blocked_edge_count(),
					"" if graph.air_bases.is_empty()
					else ", %d basi aeree" % graph.air_bases.size()]
				+ "Premi G per vedere il reticolo.")
	if scenario.has_import_warnings():
		for w_v: Variant in scenario.import_warnings:
			_msg("  [avviso di import] %s" % String(w_v))
	_update_briefing()
	_focus_selected()
	_refresh()
	if scenario.is_battle_scenario():
		_open_scenario_battle()
	elif _solo_is_imaginary_turn():
		call_deferred("_kick_solo_opponent_turn", "inizio scenario")
	call_deferred("_kick_bl1_fueling_check")
	if offer_setup_choices and scenario.id == "BL2 Contain and Destroy":
		call_deferred("_choose_bl2_setup")
	if offer_setup_choices and Session.ask_setup_choices \
			and not scenario.setup_options.is_empty():
		call_deferred("_choose_setup_options")


## Le scelte di schieramento che il fascicolo lascia a un giocatore: una Task
## Force che puo' partire in uno di due esagoni ("this TF may set-up in either
## hex, but not both"), la Base Aerea tedesca a Trondheim o a Narvik.
##
## Lo scenario parte gia' con la prima alternativa, quindi chi non risponde -
## il computer, un test - gioca comunque una partita valida. Si chiede solo
## alla parte che un umano comanda davvero.
func _choose_setup_options() -> void:
	for option_v: Variant in scenario.setup_options:
		var option: Dictionary = option_v
		var side := int(option.get("side", -1))
		if state.computer_side == side:
			continue
		var hexes: Array = option.get("hexes", [])
		if hexes.size() < 2:
			continue
		var names: Array = option.get("names", [])
		var choices: Array = []
		for i in hexes.size():
			var h := Vector2i(int(hexes[i][0]), int(hexes[i][1]))
			var label := _hex_text(h)
			if i < names.size():
				label = "%s %s" % [String(names[i]), label]
			else:
				var here := graph.ports_in(h)
				if not here.is_empty():
					label = "%s %s" % [String(here[0]), label]
			choices.append({"label": label, "detail": ""})
		var pick: int = await Choice.ask(self, "Schieramento - %s"
			% Initiative.side_name(side),
			"[b]%s[/b]: dove parte? %s" % [String(option.get("label", "")),
				String(option.get("page", ""))], choices, false)
		if pick <= 0:
			continue
		var dest := Vector2i(int(hexes[pick][0]), int(hexes[pick][1]))
		var first := Vector2i(int(hexes[0][0]), int(hexes[0][1]))
		match String(option.get("kind", "")):
			"tf":
				for tf in state.task_forces:
					if tf.name == String(option.get("name", "")):
						tf.trajectory.become_station(dest)
						_msg("%s parte in %s." % [tf.display_name(), _hex_text(dest)])
			"air_base":
				AirBase.remove_at(state, first, side)
				AirBase.place(state, side, dest, String(option.get("page", "")))
				_msg("Base Aerea della %s a %s." % [Initiative.side_name(side),
					choices[pick]["label"]])
	await _choose_escort_pool()
	state.changed.emit()
	_refresh()


## BL2 lascia al giocatore quattro navi indicate come "any" e la posizione
## iniziale della Home Fleet. I nomi nel JSON sono soltanto il ripiego valido
## per test e avvii senza interazione; una partita normale chiede le scelte.
func _choose_bl2_setup() -> void:
	var home_fleet := _bl2_home_fleet()
	if home_fleet == null:
		_msg("BL2: Home Fleet non trovata; scelte di schieramento non disponibili.")
		return
	await _choose_bl2_home_fleet_ships(home_fleet)
	await _choose_bl2_home_fleet_station(home_fleet)
	_msg("BL2: Gruppo Rinforzi A con Rodney e Valiant nella casella Scapa Flow; "
		+ "non e' una TF finche' non entra con Riorganizzare.")
	_refresh()


func _bl2_home_fleet() -> TaskForce:
	for tf in state.task_forces:
		if tf.display_name() == "Home Fleet":
			return tf
	return null


func _choose_bl2_home_fleet_ships(home_fleet: TaskForce) -> void:
	var chosen: Array[String] = ["Repulse"]
	for spec_v: Variant in [{"type": "CA", "count": 3}, {"type": "CL", "count": 1}]:
		var spec: Dictionary = spec_v
		for index in int(spec["count"]):
			var candidates: Array[Ship] = []
			for roster_name_v: Variant in ShipRoster.shared().names():
				var ship := ShipRoster.shared().make(String(roster_name_v))
				if ship != null and ship.nation == "UK" \
						and ship.type_code == String(spec["type"]) \
						and not chosen.has(ship.name):
					candidates.append(ship)
			candidates.sort_custom(func(a: Ship, b: Ship) -> bool:
				return a.name < b.name)
			var options: Array = []
			for ship in candidates:
				options.append({"label": ship.name, "detail": ship.type_code})
			var picked: int = await Choice.ask(self, "Schieramento BL2 - Home Fleet",
				"Scegli %s %d di %d. Il fascicolo indica 'any'." % [
					String(spec["type"]), index + 1, int(spec["count"])], options)
			if picked < 0:
				_msg("BL2: scelta navi annullata; resta la composizione di ripiego valida.")
				return
			chosen.append(candidates[picked].name)
	var ships: Array[Ship] = []
	for ship_name in chosen:
		ships.append(ShipRoster.shared().make(ship_name))
	home_fleet.ships = ships
	home_fleet.recompute_speed()
	_msg("Schieramento BL2: Home Fleet contiene %s; Forbes e' assegnato alla TF."
		% ", ".join(chosen))


## BL2 lascia al giocatore la posizione iniziale della Home Fleet. La scelta
## usa soltanto porti e adiacenze calibrati; il valore nel JSON e' un ripiego
## legale per avvii headless, screenshot e annullamento.
func _choose_bl2_home_fleet_station(home_fleet: TaskForce = null) -> void:
	if scenario == null or scenario.id != "BL2 Contain and Destroy":
		return
	if home_fleet == null:
		home_fleet = _bl2_home_fleet()
	if home_fleet == null:
		_msg("BL2: Home Fleet non trovata; scelta di schieramento non disponibile.")
		return
	var legal := SoloAI.bl2_home_fleet_station_hexes(graph, scenario.port_control())
	if legal.is_empty():
		_msg("BL2: nessun esagono calibrato soddisfa lo schieramento della Home Fleet.")
		return
	var picked := await _pick_hex_on_map(legal,
		"Schieramento BL2: scegli l'esagono della Home Fleet, adiacente a un "
		+ "porto controllato britannico eccetto Scapa Flow e Methil. ESC mantiene "
		+ "il ripiego legale presso Clyde.")
	if picked == Vector2i.MAX:
		return
	home_fleet.trajectory.become_station(picked)
	selected_tf = home_fleet
	_msg("Schieramento BL2: Home Fleet piazzata in (%d,%d)." % [picked.x, picked.y])
	_focus_selected()
	_refresh()


func _process(delta: float) -> void:
	# Finche' il giocatore non sposta la vista, la mappa resta inquadrata per
	# intero anche se il suo riquadro cambia misura: all'avvio (il SubViewport
	# riceve la misura definitiva dopo che i pannelli hanno deciso la loro - e
	# con l'inquadratura presa troppo presto il fondo della mappa restava
	# tagliato), quando si trascina un bordo, quando si ruota un iPad.
	if cam != null and graph != null and not cam.user_moved:
		var view_size := cam.get_viewport_rect().size
		if view_size != _framed_size:
			_framed_size = view_size
			_frame_view()
	if traj_layer != null and cam != null:
		traj_layer.set_view_zoom(cam.zoom.x)
	# tocco prolungato = clic destro
	if _press_time > 0.0 and not _long_press_done:
		_press_time += delta
		if _press_time >= LONG_PRESS_SECONDS:
			_long_press_done = true
			dragging = false
			drag_path.clear()
			traj_layer.clear_preview()
			_on_right_click(_press_hex)
			_refresh()


# --------------------------------------------------------------------- input --

func _unhandled_input(event: InputEvent) -> void:
	# Il puntatore della mappa arriva dal suo SubViewport tramite
	# MapInputProxy. Qui restano tastiera e scorciatoie del workspace principale.
	if event is InputEventKey:
		_handle_game_input(event)


func _handle_map_input(event: InputEvent) -> void:
	_handle_game_input(event)


func _handle_game_input(event: InputEvent) -> void:
	# Durante una Battaglia i tasti li gestisce la sua vista, e vanno passati
	# PRIMA di tutto il resto: c'era un `return` secco qui sopra che tagliava
	# fuori anche il blocco della tastiera piu' in basso, e la Battaglia
	# restava sorda a SPAZIO. Si apriva e non andava piu' avanti.
	if _battle_view != null:
		if event is InputEventKey and (event as InputEventKey).pressed \
				and not (event as InputEventKey).echo:
			if _battle_view.handle_key(event as InputEventKey):
				get_viewport().set_input_as_handled()
		return
	# durante un pinch il mouse emulato dal primo dito va ignorato, altrimenti
	# si disegnerebbe una Traiettoria mentre si zooma
	if cam.multitouch_active():
		if dragging:
			dragging = false
			drag_path.clear()
			traj_layer.clear_preview()
		_press_time = 0.0
		_pan_candidate = false
		_pan_active = false
		return
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		# Trascinare sul mare sposta la mappa: con un dito su un iPad non c'e'
		# un tasto centrale, e chiedere due dita per un gesto cosi' comune era
		# il primo inciampo di chi apriva il gioco. Parte solo dopo qualche
		# pixel, cosi' un tocco fermo resta un tocco.
		if _pan_candidate and (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			if not _pan_active and motion.position.distance_to(_pan_start) > 9.0:
				_pan_active = true
				_press_time = 0.0
			if _pan_active:
				cam.pan_pixels(motion.relative)
				return
		var w := cam.world_from_screen((event as InputEventMouseMotion).position)
		var h := graph.pixel_to_hex(w)
		board.set_hover(h if graph.has_hex(h) else Vector2i.MAX)
		if h != _press_hex:
			_press_time = 0.0        # il dito si e' spostato: non e' piu' un tocco lungo
		if dragging:
			_extend_drag(h)
		else:
			_update_preview(h)
		_refresh()
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		var w := cam.world_from_screen(mb.position)
		var h := graph.pixel_to_hex(w)
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_press_hex = h
				_press_shift = mb.shift_pressed
				_press_time = 0.0001
				_long_press_done = false
				_begin_drag(h)
				_pan_candidate = not dragging
				_pan_active = false
				_pan_start = mb.position
			else:
				_press_time = 0.0
				_pan_candidate = false
				if _pan_active:
					_pan_active = false
					get_viewport().set_input_as_handled()
					return
				if _long_press_done:
					_long_press_done = false
					get_viewport().set_input_as_handled()
					return
				# un trascinamento senza percorso e' un clic: si comporta come
				# prima (seleziona una TF, oppure estende di un esagono)
				if drag_path.is_empty():
					dragging = false
					traj_layer.clear_preview()
					await _on_left_click(_press_hex, _press_shift)
				else:
					await _finish_drag()
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_on_right_click(h)
			get_viewport().set_input_as_handled()
		return

	if event is InputEventKey and (event as InputEventKey).pressed \
			and not (event as InputEventKey).echo:
		_on_key(event as InputEventKey)


func _on_key(k: InputEventKey) -> void:
	if _status_choice_active:
		if k.keycode == KEY_ESCAPE:
			_complete_status_choice(-1)
		elif k.keycode >= KEY_1 and k.keycode <= KEY_9:
			var option := int(k.keycode - KEY_1)
			if option < _status_choice_option_count:
				_complete_status_choice(option)
		return
	if k.keycode == KEY_ESCAPE and _menu_panel != null and _menu_panel.visible:
		_close_menu()
		return
	if _hex_choice_active and k.keycode == KEY_ESCAPE:
		_cancel_hex_choice()
		return
	if k.keycode == KEY_ESCAPE and _help != null and _help.visible:
		_help.visible = false
		return
	if k.keycode == KEY_ESCAPE and _briefing_panel != null \
			and _briefing_panel.visible:
		_briefing_panel.visible = false
		return
	match k.keycode:
		KEY_Z:
			if k.ctrl_pressed or k.meta_pressed:
				if k.shift_pressed:
					if log.redo():
						_msg("ripristinato")
				elif log.undo():
					_msg("annullato")
				_resync_selection()
				_refresh()
		KEY_TAB:
			_cycle_tf(1 if not k.shift_pressed else -1)
		KEY_G:
			board.set_grid_mode((board.grid_mode + 1) % 4)
			_msg("reticolo: %s" % ["nascosto", "leggero", "pieno", "editor"][board.grid_mode])
		KEY_E:
			_toggle_editor()
		KEY_F:
			active_end = 1 - active_end
			_msg("capo attivo: %s" % ("testa" if active_end == 0 else "coda"))
		KEY_S:
			if k.ctrl_pressed or k.meta_pressed:
				_save_graph()
		KEY_BRACKETLEFT:
			_load_scenario_at(scenario_index - 1)
		KEY_BRACKETRIGHT:
			_load_scenario_at(scenario_index + 1)
		KEY_W:
			if k.ctrl_pressed:
				state.weather = 1 - state.weather
				_msg("meteo: %s" % ("cattivo" if state.weather == 1 else "buono"))
		KEY_1:
			_declare_action("ENGAGE")
		KEY_2:
			_declare_action("NAVAL_SEARCH")
		KEY_3:
			_declare_action("AIR_STRIKE")
		KEY_4:
			_declare_action("STEALTH_ATTACK")
		KEY_5:
			_declare_action("TRAJECTORY")
		KEY_6:
			_declare_action("COMPLETION")
		KEY_7:
			_declare_action("PASS")
		KEY_8:
			_declare_action("REORGANIZE")
		KEY_9:
			_declare_action("SIGNAL")
		KEY_D:
			await _do_disperse()
		KEY_S:
			if k.ctrl_pressed or k.meta_pressed:
				await _do_save()
			else:
				await _do_load()
		KEY_V:
			if k.shift_pressed:
				await _edit_manual_awards()
			else:
				_show_outcome()
		KEY_O:
			await _do_solo()
		KEY_B:
			_toggle_briefing()
		KEY_0:
			# scorciatoia: apre una Battaglia fra la TF selezionata e la piu'
			# vicina avversaria, senza passare da un'azione. Serve a provare la
			# Mappa di Battaglia senza dipendere dal tiro di dadi.
			if selected_tf != null:
				var en := _nearest_enemy(selected_tf)
				if en != null and await _prepare_solo_battle(selected_tf, en):
					var t := selected_tf.trajectory
					_open_battle(Results.Battle.FULL, selected_tf, en,
						t.station_hex if t.is_station() else t.end_hex(0))
		KEY_F1:
			_toggle_help()
		KEY_HOME:
			_focus_selected()
		KEY_ESCAPE:
			_cancel_trajectory_action()
	_refresh()


## Dichiara un'azione. Le designazioni contano: la TF Coordinatrice e quella di
## Supporto Aereo entrano nel Totale Traiettoria (RB p.17), quindi le sceglie il
## giocatore. Le domande si saltano quando non c'e' nulla da scegliere.
func _declare_action(key: String) -> void:
	if _solo_is_imaginary_turn():
		await _maybe_run_solo_opponent_turn("turno dell'avversario immaginario")
		return
	if await _maybe_run_bl1_fueling():
		return
	var why := _action_unavailable_reason(key)
	if why != "":
		_msg("%s: %s" % [String(engine.action(key).get("label", key)), why])
		return
	# Dichiarare un'altra azione chiude il tracciamento della rotta.
	if key != "TRAJECTORY":
		_cancel_trajectory_action(false)

	# Azioni che non si risolvono su una tabella e non hanno un bersaglio:
	# hanno una procedura loro e prendono strade separate.
	match key:
		"COMPLETION":
			await _do_completion()
			return
		"PASS":
			await _do_pass()
			return
		"REORGANIZE":
			await _do_reorganize()
			return
		"SIGNAL":
			await _do_signal()
			return
		"TRAJECTORY":
			_arm_trajectory_action()
			_msg("Traiettoria: trascina dalla Task Force selezionata per "
				+ "disegnare la rotta, oppure clicca gli esagoni uno dopo "
				+ "l'altro. Tieni l'Iniziativa: ESC o un'altra azione chiude "
				+ "la rotta.")
			return

	var active := selected_tf
	var launch_hex := Vector2i.MAX
	var stealth_source: Dictionary = {}
	var air_base_source: Dictionary = {}

	# RB p.41: l'Attacco Furtivo lo esegue una FORZA FURTIVA - "il giocatore
	# Attivo deve designare una delle sue forze Furtive" - non una Task Force.
	# Qui si dichiarava con `selected_tf`, ed e' il difetto che nel registro si
	# leggeva come "Attacco Furtivo -> Totale Traiettoria 2": una forza Furtiva
	# ha Traiettoria ZERO.
	if key == "STEALTH_ATTACK":
		var side := selected_tf.side if selected_tf != null else state.initiative
		# RB p.41: l'azione Furtivo e' Ricognizione OPPURE Attacco. La
		# Ricognizione qui non c'era: il giocatore non poteva mai muovere i
		# suoi U-Boat ne' assegnare Informazioni con loro.
		var scouts := _recon_forces(side)
		if not scouts.is_empty():
			var what: int = await Choice.ask(self, "Azione Furtiva",
				"Ricognizione o Attacco: non entrambe nella stessa Azione (RB p.41).", [
				{"label": "Attacco Furtivo", "detail": "una forza Furtiva attacca "
					+ "una Task Force nemica nel proprio esagono"},
				{"label": "Ricognizione", "detail": "muovi una forza di U-Boat o "
					+ "Sottomarini; le Task Force nemiche nell'esagono di arrivo "
					+ "ricevono un segnalino Informazioni"}], true)
			if what < 0:
				return
			if what == 1:
				await _do_stealth_recon(scouts)
				return
		stealth_source = await _pick_stealth_force(side)
		if stealth_source.is_empty():
			return
		active = null

	if key == "AIR_STRIKE":
		# RB p.27: la fonte e' una TF con una CV integra OPPURE una base aerea.
		var chosen := await _pick_air_source(
			selected_tf.side if selected_tf != null else state.initiative)
		if chosen.is_empty():
			return
		if chosen.has("tf"):
			active = chosen["tf"]
			selected_tf = active
			traj_layer.selected_tf_id = active.id
			var launches := ActionEngine.air_launch_hexes(active)
			launch_hex = launches[0]
			if launches.size() > 1:
				launch_hex = await _pick_hex_on_map(launches,
					"Punto di Lancio: clicca un esagono evidenziato della TF con la CV.")
				if launch_hex == Vector2i.MAX:
					_msg("Attacco Aereo annullato: nessun Punto di Lancio scelto.")
					return
		else:
			air_base_source = chosen["air_base"]
			active = null
			launch_hex = AirBase.hex_of(air_base_source)

	var enemies := _eligible_targets_for_action(key, active, launch_hex,
		stealth_source, air_base_source)
	if enemies.is_empty():
		_msg("%s: %s" % [String(engine.action(key).get("label", key)),
			_enemy_action_unavailable_reason(key, active)])
		return
	var target := await _pick_tf(enemies, "Task Force Bersaglio",
		"Contro chi dichiari l'azione?", false)
	if target == null:
		return

	var dec := ActionEngine.Declaration.new()
	dec.action_key = key
	dec.active = active
	dec.active_stealth = stealth_source
	dec.active_air_base = air_base_source
	dec.target = target
	dec.launch_hex = launch_hex
	var target_hexes := _target_hexes_for_action(key, active, target, launch_hex,
		stealth_source)
	if target_hexes.is_empty():
		_msg("%s: nessun esagono bersaglio legale." % String(
			engine.action(key).get("label", key)))
		return
	dec.target_hex = target_hexes[0]
	if target_hexes.size() > 1:
		dec.target_hex = await _pick_hex_on_map(target_hexes,
			"Esagono Bersaglio: clicca uno degli esagoni evidenziati.")
		if dec.target_hex == Vector2i.MAX:
			_msg("%s annullata: nessun esagono Bersaglio scelto." % String(
				engine.action(key).get("label", key)))
			return
	if key == "AIR_STRIKE":
		traj_layer.set_air_action_markers(dec.acting_side(), launch_hex,
			dec.target_hex)

	# RB pp.45-47: prima l'Attivo, poi l'Inattivo, designano Coordinatrice e
	# Supporto Aereo; l'Inattivo puo' anche spendere le Manovre Evasive della
	# TF Bersaglio. Da queste designazioni escono i Modificatori Comuni.
	await _designate_supports_for(dec, dec.acting_side())
	await _designate_supports_for(dec, 1 - dec.acting_side())

	# Gensoul agisce sulle designazioni, quindi PRIMA della risoluzione:
	# l'Interruzione si tira sui segnalini Informazioni delle TF designate, e
	# toglierne uno dopo non servirebbe a niente.
	await _offer_gensoul(dec)
	await _offer_declared_leaders(dec)

	var res := engine.resolve(dec, state)
	var label := String(engine.action(key).get("label", key))
	if not res["ok"]:
		_msg("%s: %s" % [label, res["error"]])
		if key == "AIR_STRIKE":
			traj_layer.clear_air_action_markers()
		return
	_msg("%s -> %s" % [label, engine.describe(res)])
	if not _action_canceled_by_interruption(res):
		res = await _offer_six_replacer(res, dec, label)
	if _action_canceled_by_interruption(res):
		await _handle_interruption_cancel(res, dec)
		log.record("%s annullata da Interruzione (%s)"
			% [label, active.display_name()])
		state.changed.emit()
		if key == "AIR_STRIKE":
			traj_layer.clear_air_action_markers()
		_refresh()
		return

	var pending_battle := Results.Battle.NONE
	var initiative_changed := false
	for code_v: Variant in res["results"] as Array:
		var code := String(code_v)
		# Schermaglia (tabelle, e RB p.54): se la TF Attiva e' piu' veloce il
		# giocatore Attivo PUO' iniziare una Battaglia Limitata; se rinuncia
		# il risultato vale CONTATTO. Prima la Battaglia si apriva e basta.
		if code == "SKIRMISH" and active != null and target != null \
				and active.speed > target.speed and _can_control_tf(active):
			var fight: int = await Choice.ask(self, "Schermaglia",
				"%s e' piu' veloce di %s: puoi iniziare una Battaglia Limitata "
				% [active.display_name(), target.display_name()]
				+ "(un solo Round, dalle zone Lontane). Se rinunci, il "
				+ "risultato vale Contatto.", [
				{"label": "Inizia la Battaglia Limitata", "detail": ""},
				{"label": "Rinuncia: vale Contatto", "detail": ""}], false)
			if fight == 1:
				_msg("    Schermaglia: %s rinuncia alla Battaglia Limitata."
					% active.display_name())
				code = "CONTACT"
		var applied := Results.apply(code, active, target,
			dec.target_hex, state, _ship_chooser, _designated_active_info_count(dec),
			await _inactive_removal_choice(code, target, dec.target_hex))
		_msg("    %s" % applied["text"])
		if bool(applied.get("initiative_changes", false)):
			initiative_changed = true
		if applied["battle"] != Results.Battle.NONE:
			pending_battle = applied["battle"]
	_report_eliminated_forces(label)
	log.record("%s (%s)" % [label, dec.active.display_name()])
	state.changed.emit()
	if key == "AIR_STRIKE":
		_solo_maybe_go_late("air_strike", "e' stato eseguito un Attacco Aereo")
	elif key == "STEALTH_ATTACK":
		_solo_maybe_go_late("stealth_attack", "e' stato eseguito un Attacco Furtivo")
	if pending_battle != Results.Battle.NONE \
			and not await _prepare_solo_battle(dec.active, target):
		pending_battle = Results.Battle.NONE
	if pending_battle != Results.Battle.NONE:
		_battle_post_bl2_incident = _bl2_neutral_incident_required(key,
			dec.active, dec.target_hex)
		_solo_maybe_go_late("battle", "un risultato ha aperto una Battaglia")
		_battle_post_time_lapse.clear()
		_queue_supports_for_time_lapse(dec)
		if key == "AIR_STRIKE":
			traj_layer.clear_air_action_markers()
		_open_battle(pending_battle, dec.active, target, dec.target_hex)
	elif initiative_changed:
		await _maybe_bl2_neutral_incident(key, dec.active, dec.target_hex)
		if bool(engine.action(key).get("causes_time_lapse", false)):
			await _time_lapse_designated_active(dec)
		if key == "AIR_STRIKE":
			traj_layer.clear_air_action_markers()
		if _change_initiative_to(1 - dec.active.side):
			await _maybe_run_solo_opponent_turn("risultato dell'azione")
	else:
		await _maybe_bl2_neutral_incident(key, dec.active, dec.target_hex)
		await _post_table_action_flow(key, dec)
		if key == "AIR_STRIKE":
			traj_layer.clear_air_action_markers()
	_refresh()


## Chiede di scegliere una Task Force. Se ce n'e' una sola e non e' opzionale,
## non disturba il giocatore. Ritorna null se annullato o "nessuna".
func _pick_tf(candidates: Array[TaskForce], title: String, desc: String,
		optional: bool) -> TaskForce:
	if candidates.is_empty():
		return null
	if candidates.size() == 1 and not optional:
		return candidates[0]
	var options: Array = []
	for tf in candidates:
		var tj := tf.trajectory
		var kind := "Stazione" if tj.is_station() else "%d segmenti" % tj.length()
		var ships: Array[String] = []
		for sh in tf.ships:
			ships.append(sh.display())
		options.append({"label": "%s  (%s)" % [tf.display_name(), kind],
			"detail": ", ".join(ships) if not ships.is_empty() else "nessuna nave elencata"})
	if optional:
		options.append({"label": "Nessuna", "detail": ""})
	var i: int = await Choice.ask(self, title, desc, options, not optional)
	if i < 0:
		return null
	if optional and i == candidates.size():
		return null
	return candidates[i]


func _target_hexes_for_action(key: String, active: TaskForce, target: TaskForce,
		launch_hex: Vector2i = Vector2i.MAX,
		stealth_source: Dictionary = {}) -> Array[Vector2i]:
	if key == "AIR_STRIKE":
		return ActionEngine.air_target_hexes(launch_hex, target)
	var out: Array[Vector2i] = []
	if not stealth_source.is_empty():
		# L'esagono bersaglio di un Attacco Furtivo e' quello della forza: RB
		# p.41 lo chiama proprio "l'esagono bersaglio".
		out.append(Vector2i(int(stealth_source.get("q", 0)),
			int(stealth_source.get("r", 0))))
		return out
	if key == "ENGAGE" or key == "NAVAL_SEARCH":
		var occupied := [target.trajectory.station_hex] \
			if target.trajectory.is_station() else target.trajectory.hexes()
		for h_v: Variant in occupied:
			var h: Vector2i = h_v
			if active.trajectory.occupies(h):
				out.append(h)
		return out
	var t := target.trajectory
	out.append(t.station_hex if t.is_station() else t.end_hex(0))
	return out


## La fonte di un Attacco Aereo: una TF con una CV integra oppure una base
## aerea (RB p.27). Ritorna { "tf": TaskForce } o { "air_base": Dictionary },
## vuoto se il giocatore annulla o non ha nessuna fonte.
func _pick_air_source(side: int) -> Dictionary:
	var task_forces := _air_sources(side)
	var bases := AirBase.sources_for(state, graph, side)
	if task_forces.is_empty() and bases.is_empty():
		_msg("Attacco Aereo: non hai ne' una Task Force con una portaerei integra "
			+ "ne' una base aerea.")
		return {}
	var options: Array = []
	for tf in task_forces:
		options.append({"label": "%s (portaerei)" % tf.display_name(),
			"detail": "Punto di Lancio in un esagono della Task Force"})
	for b in bases:
		options.append({"label": "Base aerea in %s" % str(AirBase.hex_of(b)),
			"detail": String(b.get("note", "Punto di Lancio nell'esagono della base"))})
	if options.size() == 1:
		return {"tf": task_forces[0]} if not task_forces.is_empty() \
			else {"air_base": bases[0]}
	var i: int = await Choice.ask(self, "Attacco Aereo - fonte",
		"Da dove parte l'attacco? RB p.27: una Task Force con una portaerei "
		+ "integra, oppure una base aerea.", options, true)
	if i < 0:
		return {}
	if i < task_forces.size():
		return {"tf": task_forces[i]}
	return {"air_base": bases[i - task_forces.size()]}


## La forza Furtiva che esegue un Attacco Furtivo (RB p.41).
func _pick_stealth_force(side: int) -> Dictionary:
	var forces := Stealth.forces_of(state, side)
	var usable: Array[Dictionary] = []
	for f in forces:
		if not Stealth.targets_for(state, f).is_empty():
			usable.append(f)
	if usable.is_empty():
		if forces.is_empty():
			_msg("Attacco Furtivo: non hai nessuna forza Furtiva in gioco. "
				+ "RB p.41: l'attacco lo esegue una forza Furtiva, non una Task Force.")
		else:
			_msg("Attacco Furtivo: nessuna delle tue forze Furtive ha un bersaglio "
				+ "legale nel proprio esagono. RB p.41: si attacca una Stazione "
				+ "nemica, o un segmento con Contatto o Informazioni.")
		return {}
	if usable.size() == 1:
		return usable[0]
	var options: Array = []
	for f in usable:
		options.append({
			"label": "%s %s" % [Stealth.kind_name(int(f.get("kind", -1))),
				Stealth.place_text(f)],
			"detail": "%d bersagli legali" % Stealth.targets_for(state, f).size(),
		})
	var i: int = await Choice.ask(self, "Attacco Furtivo - forza",
		"Quale forza Furtiva attacca?", options, true)
	if i < 0:
		return {}
	return usable[i]


func _air_sources(side: int) -> Array[TaskForce]:
	var out: Array[TaskForce] = []
	for tf in state.forces_of(side):
		if Convoy.action_refusal(tf, "AIR_STRIKE") == "" \
				and not ActionEngine.air_launch_hexes(tf).is_empty():
			out.append(tf)
	return out


func _eligible_targets_for_action(key: String, active: TaskForce,
		launch_hex: Vector2i = Vector2i.MAX,
		stealth_source: Dictionary = {},
		air_base_source: Dictionary = {}) -> Array[TaskForce]:
	var out: Array[TaskForce] = []
	if not stealth_source.is_empty():
		# I bersagli legali di una forza Furtiva li conosce `Stealth`: Stazione
		# sempre, Traiettoria solo col Contatto o le Informazioni (RB p.41).
		return Stealth.targets_for(state, stealth_source)
	if not air_base_source.is_empty():
		var side := int(air_base_source.get("side", -1))
		for tf in state.forces_of(1 - side):
			if not ActionEngine.air_target_hexes(launch_hex, tf).is_empty():
				out.append(tf)
		return out
	if active == null:
		return out
	for tf in state.forces_of(1 - active.side):
		var target_hexes := _target_hexes_for_action(key, active, tf, launch_hex)
		if target_hexes.is_empty():
			continue
		var dec := ActionEngine.Declaration.new()
		dec.action_key = key
		dec.active = active
		dec.target = tf
		dec.launch_hex = launch_hex
		dec.target_hex = target_hexes[0]
		if engine.legality_error(dec, state) == "":
			out.append(tf)
	return out


func _sample_target_for_action(key: String, active: TaskForce) -> TaskForce:
	var eligible := _eligible_targets_for_action(key, active)
	if not eligible.is_empty():
		return eligible[0]
	return _nearest_enemy(active)


func _designated_active_info_count(dec: ActionEngine.Declaration) -> int:
	var n := 0
	for tf in dec.designated_active():
		if tf != null:
			n += tf.info_count()
	return n


func _enemy_action_unavailable_reason(key: String, active: TaskForce) -> String:
	if active == null:
		return "nessuna Task Force selezionata"
	if state.forces_of(1 - active.side).is_empty():
		if solo != null:
			return ("nessuna TF avversaria e' ancora in mappa: nel solitario "
				+ "compaiono quando la Tabella dell'avversario immaginario "
				+ "le fa entrare")
		return "nessuna Task Force avversaria in gioco"
	var dec := ActionEngine.Declaration.new()
	dec.action_key = key
	dec.active = active
	dec.target = _nearest_enemy(active)
	var err := engine.legality_error(dec, state)
	if err != "" and not err.contains("stesso esagono") \
			and not err.contains("Bersaglio") and not err.contains("Traiettoria"):
		return err
	match key:
		"ENGAGE":
			return "nessuna Stazione avversaria occupa lo stesso esagono della TF Attiva"
		"NAVAL_SEARCH":
			return "nessuna Traiettoria avversaria attraversa l'esagono della TF Attiva"
		"STEALTH_ATTACK":
			return "nessun segmento avversario con Contatto e' bersagliabile adesso"
		_:
			return "nessuna Task Force avversaria soddisfa le condizioni dell'azione"


func _action_canceled_by_interruption(res: Dictionary) -> bool:
	var ir: Dictionary = res.get("interruption", {})
	return not ir.is_empty() and bool(ir.get("triggered", false)) \
		and int(ir.get("result", Interruption.Result.ALERT)) != Interruption.Result.ALERT


func _handle_interruption_cancel(res: Dictionary, dec: ActionEngine.Declaration) -> void:
	var ir: Dictionary = res.get("interruption", {})
	_msg("    %s" % String(ir.get("effect", "Azione annullata.")))
	match int(ir.get("result", Interruption.Result.ALERT)):
		Interruption.Result.SLIP_AWAY:
			await _handle_slip_away(dec)
			if await _seek_initiative():
				await _maybe_run_solo_opponent_turn("Interruzione")
		Interruption.Result.VIE_FOR_INITIATIVE:
			if await _seek_initiative():
				await _maybe_run_solo_opponent_turn("Interruzione")
		Interruption.Result.INITIATIVE_CHANGE:
			if _change_initiative_to(1 - dec.acting_side()):
				await _maybe_run_solo_opponent_turn("Interruzione")


func _handle_slip_away(dec: ActionEngine.Declaration) -> void:
	# RB p.22 e p.54: in solitario la scelta dell'avversario immaginario la fa
	# un dado (1-4 Segnalazione, 5-6 Manovre Evasive). Prima veniva chiesta al
	# giocatore, che decideva per il proprio avversario.
	if solo != null and 1 - dec.acting_side() == _solo_imaginary_side():
		for line_v: Variant in SoloOpponent.apply_slip_away(state, dec):
			_msg("    %s" % String(line_v))
		state.changed.emit()
		return
	var opts: Array = [
		{"label": "Segnalazione", "detail": "contro la TF Attiva o una Coordinatrice"},
		{"label": "Manovre Evasive", "detail": "alla TF Bersaglio"},
	]
	var i: int = await Choice.ask(self, "Interruzione - Sfuggire",
		"L'Inattivo sceglie l'effetto prima che l'azione sia annullata.", opts)
	if i == 0:
		var cands: Array[TaskForce] = []
		for tf in [dec.active, dec.active_coordinating]:
			if tf != null and not SignalAction.target_hexes(tf).is_empty():
				cands.append(tf)
		if cands.is_empty():
			_msg("Sfuggire: nessuna TF Attiva/Coordinatrice ha segnalini Informazioni da segnalare.")
			return
		var target := await _pick_tf(cands, "Sfuggire - Segnalazione",
			"Quale TF viene localizzata?", false)
		if target == null:
			return
		var hexes := SignalAction.target_hexes(target)
		var at := hexes[0]
		if hexes.size() > 1:
			var choices: Array = []
			for h in hexes:
				choices.append({"label": str(h), "detail": ""})
			var j: int = await Choice.ask(self, "Sfuggire - quale segnalino?",
				"La Stazione viene posta su quel segnalino Informazioni.", choices)
			if j < 0:
				return
			at = hexes[j]
		_report(SignalAction.resolve(target, at))
	else:
		if dec.target != null:
			_report_initiative(Initiative.decline_steal_for_evasive(state, dec.target))
		else:
			_msg("Sfuggire: manca la TF Bersaglio per Manovre Evasive.")


func _post_table_action_flow(key: String, dec: ActionEngine.Declaration) -> void:
	if bool(engine.action(key).get("causes_time_lapse", false)):
		await _time_lapse_designated_active(dec)
	match key:
		"NAVAL_SEARCH":
			if await _offer_steal_initiative("Ricerca Navale"):
				await _maybe_run_solo_opponent_turn("Ricerca Navale")
		"ENGAGE", "AIR_STRIKE", "STEALTH_ATTACK":
			if await _seek_initiative():
				await _maybe_run_solo_opponent_turn("Cercare l'Iniziativa")


func _time_lapse_designated_active(dec: ActionEngine.Declaration) -> void:
	if dec.active != null and dec.active != dec.target:
		await _do_time_lapse_for(dec.active, true,
			dec.launch_hex if dec.action_key == "AIR_STRIKE" else Vector2i.MAX)
	await _time_lapse_supports(dec)


## Le TF di sostegno delle DUE parti, ognuna col segmento che non puo' perdere
## se non per ultimo (il Punto di Lancio del Supporto Aereo, RB p.45).
func _support_time_lapse_entries(dec: ActionEngine.Declaration) -> Array:
	var out: Array = []
	var seen: Array[TaskForce] = []
	for entry in [
			[dec.active_coordinating, Vector2i.MAX],
			[dec.active_air_support, CommonModifiers.active_air_hex(dec)],
			[dec.target_coordinating, Vector2i.MAX],
			[dec.target_air_support, CommonModifiers.target_air_hex(dec)]]:
		var tf: TaskForce = entry[0]
		if tf == null or tf == dec.active or tf == dec.target or seen.has(tf):
			continue
		seen.append(tf)
		out.append(entry)
	return out


## RB pp.27, 31, 33, 41: "ciascuna Task Force designata effettua lo Scorrere
## del Tempo ECCETTO la Task Force bersaglio". Prima lo faceva solo la TF
## Attiva (e, nel percorso del giocatore, le sue due spalle): le TF designate
## dal Bersaglio non lo facevano mai, perche' il Bersaglio non designava.
func _time_lapse_supports(dec: ActionEngine.Declaration) -> void:
	for entry in _support_time_lapse_entries(dec):
		await _time_lapse_any(entry[0], dec.target_hex, entry[1])


func _queue_supports_for_time_lapse(dec: ActionEngine.Declaration) -> void:
	for entry in _support_time_lapse_entries(dec):
		if not _battle_post_time_lapse.has(entry[0]):
			_battle_post_time_lapse.append(entry[0])


## RB p.24: sui risultati In Anticipo/In Ritardo e Seguire l'Inattivo puo'
## spendere le Manovre Evasive della TF Bersaglio per scegliere LUI quali
## segmenti perdere. Si chiede solo al giocatore e solo se c'e' davvero una
## scelta: l'avversario immaginario il suo segnalino lo ha gia' speso sul tiro,
## "appena puo'" (solitario p.2).
func _inactive_removal_choice(code: String, target: TaskForce,
		h: Vector2i) -> Dictionary:
	if target == null or not target.evasive or not _can_control_tf(target):
		return {}
	if code != "EARLY_LATE" and code != "SHADOW":
		return {}
	var preview := Results.removal_preview(code, target, h)
	if not bool(preview.get("choice", false)):
		return {}
	var opts: Array = [{"label": "Tieni il segnalino",
		"detail": "sceglie l'avversario quali segmenti perdi"}]
	if code == "EARLY_LATE":
		opts.append({"label": "Spendi: perdi il troncone di testa",
			"detail": "%d segmenti" % int(preview["front"])})
		opts.append({"label": "Spendi: perdi il troncone di coda",
			"detail": "%d segmenti" % int(preview["back"])})
	else:
		opts.append({"label": "Spendi: accorcia dalla testa",
			"detail": "%d segmenti in piu' dei 3 che restano" % int(preview["excess"])})
		opts.append({"label": "Spendi: accorcia dalla coda",
			"detail": "%d segmenti in piu' dei 3 che restano" % int(preview["excess"])})
	var i: int = await Choice.ask(self, "Manovre Evasive - %s" % target.display_name(),
		"Puoi spendere il segnalino per scegliere tu quali segmenti rimuovere (RB p.24).",
		opts)
	if i <= 0:
		return {}
	if code == "EARLY_LATE":
		return {"spend_evasive": true, "drop_front": i == 1}
	return {"spend_evasive": true, "remove_from_end": 0 if i == 1 else 1}


## Scorrere del Tempo di una TF di chiunque: il giocatore sceglie i segmenti
## sulla mappa, l'avversario immaginario col criterio della sua procedura.
func _time_lapse_any(tf: TaskForce, goal: Vector2i = Vector2i.MAX,
		protected_hex: Vector2i = Vector2i.MAX) -> void:
	if tf == null or state.task_force(tf.id) == null or tf.trajectory.is_station():
		return
	if _can_control_tf(tf):
		await _do_time_lapse_for(tf, true, protected_hex)
	else:
		await _solo_time_lapse(tf, goal, protected_hex)


## Le designazioni di sostegno di una parte: Coordinatrice, Supporto Aereo e -
## per chi subisce l'azione - le Manovre Evasive della TF Bersaglio.
##
## L'avversario immaginario designa tutto quello che puo' (AC Solo scenarios
## 2022 p.1) e spende il segnalino appena puo' (p.2). Il giocatore sceglie: una
## TF designata dovra' poi fare lo Scorrere del Tempo, quindi non e' gratis.
func _designate_supports_for(dec: ActionEngine.Declaration, side: int) -> void:
	if side < 0 or side > 1 or not CommonModifiers.applies_to(dec.action_key):
		return
	if solo != null and side == _solo_imaginary_side():
		CommonModifiers.designate_all(dec, state, graph, side, true)
		return
	var is_active := side == dec.acting_side()
	var who := "Attivo" if is_active else "Bersaglio"
	var o := CommonModifiers.options_for(dec, state, graph, side)

	var coord_tfs: Array[TaskForce] = o["coordinating_tfs"]
	var coord_stealth: Array[Dictionary] = o["coordinating_stealth"]
	if not coord_tfs.is_empty() or not coord_stealth.is_empty():
		var opts: Array = [{"label": "Nessuna", "detail": "niente Coordinamento"}]
		var value := CommonModifiers.coordination_value(state.weather, is_active)
		for tf in coord_tfs:
			opts.append({"label": tf.display_name(), "detail":
				"%+d al tiro; %d segmenti; fara' lo Scorrere del Tempo"
					% [value, tf.length()]})
		for f in coord_stealth:
			opts.append({"label": "Forza %s" % Stealth.kind_name(
				int(f.get("kind", -1))), "detail": "%+d al tiro" % value})
		var i: int = await Choice.ask(self, "Coordinamento - %s" % who,
			"%s puo' designare una forza Coordinatrice nell'esagono Bersaglio."
				% Initiative.side_name(side), opts)
		if i >= 1 and i <= coord_tfs.size():
			if is_active:
				dec.active_coordinating = coord_tfs[i - 1]
			else:
				dec.target_coordinating = coord_tfs[i - 1]
		elif i > coord_tfs.size():
			var f: Dictionary = coord_stealth[i - 1 - coord_tfs.size()]
			if is_active:
				dec.active_coordinating_stealth = f
			else:
				dec.target_coordinating_stealth = f

	var air: Array = []
	var coord_tf: TaskForce = dec.active_coordinating if is_active \
		else dec.target_coordinating
	for e_v: Variant in o["air_tfs"]:
		if (e_v as Dictionary)["tf"] != coord_tf:
			air.append(e_v)
	air.append_array(o["air_bases"])
	if not air.is_empty():
		var opts2: Array = [{"label": "Nessuno", "detail": "niente Supporto Aereo"}]
		for e_v: Variant in air:
			var e: Dictionary = e_v
			var v := CommonModifiers.air_support_value(int(e["distance"]), is_active)
			if e.has("tf"):
				opts2.append({"label": (e["tf"] as TaskForce).display_name(),
					"detail": "%+d al tiro, lancio da %s; fara' lo Scorrere del Tempo"
						% [v, str(e["hex"])]})
			else:
				opts2.append({"label": "Base aerea in %s" % str(e["hex"]),
					"detail": "%+d al tiro" % v})
		var j: int = await Choice.ask(self, "Supporto Aereo - %s" % who,
			"%s puo' designare una fonte di Supporto Aereo entro due esagoni."
				% Initiative.side_name(side), opts2)
		if j >= 1:
			CommonModifiers.set_air_support(dec, is_active, air[j - 1])

	if bool(o["evasive"]):
		var ev := CommonModifiers.evasive_value(state.weather)
		var k: int = await Choice.ask(self, "Manovre Evasive - Bersaglio",
			"%s ha un segnalino Manovre Evasive." % dec.target.display_name(), [
				{"label": "Tienilo", "detail": "resta per un altro uso"},
				{"label": "Spendilo", "detail": "%+d al tiro dell'avversario" % ev},
			])
		dec.target_spends_evasive = k == 1


func _do_time_lapse_for(tf: TaskForce, allow_bl1_fueling: bool = true,
		protected_hex: Vector2i = Vector2i.MAX) -> void:
	var old := selected_tf
	selected_tf = tf
	traj_layer.selected_tf_id = tf.id
	await _do_time_lapse(allow_bl1_fueling, protected_hex)
	selected_tf = old if old != null and state.task_force(old.id) != null else selected_tf
	traj_layer.selected_tf_id = selected_tf.id if selected_tf != null else -1


func _report_initiative(r: Dictionary) -> bool:
	for line_v: Variant in r.get("log", []):
		_msg(String(line_v))
	if bool(r.get("changed", false)):
		_select_first_initiative_force()
		return true
	return false


func _change_initiative_to(side: int) -> bool:
	if state.initiative == side:
		return false
	state.initiative = side
	state.initiative_count = 0
	var w := Initiative.weather_check(state)
	_msg("L'Iniziativa passa a %s; il conteggio torna a zero."
		% Initiative.side_name(side))
	_msg(String(w["log"]))
	_select_first_initiative_force()
	return true


## La TF dell'Inattivo che spende il proprio segnalino Manovre Evasive su un
## tiro di Iniziativa (RB p.24 e p.46: +1 col Meteo Buono, +2 con l'Avverso; per
## questo uso il segnalino puo' stare su qualsiasi TF dell'Inattivo).
##
## L'avversario immaginario lo spende appena puo' (AC Solo scenarios 2022 p.2).
## Il giocatore sceglie: e' una risorsa, e ha altri tre usi.
func _evasive_spender_for_initiative(what: String) -> TaskForce:
	var inactive := 1 - state.initiative
	if solo != null and inactive == _solo_imaginary_side():
		return SoloOpponent.evasive_holder(state, inactive)
	var holders: Array[TaskForce] = []
	for tf in state.forces_of(inactive):
		if tf.evasive and not tf.completed:
			holders.append(tf)
	if holders.is_empty():
		return null
	var opts: Array = [{"label": "Non spendere",
		"detail": "il segnalino resta alla sua Task Force"}]
	for tf in holders:
		opts.append({"label": "Spendi quello di %s" % tf.display_name(),
			"detail": "%+d al tiro" % Initiative.evasive_bonus(state, tf)})
	var i: int = await Choice.ask(self, "%s - Manovre Evasive" % what,
		"%s puo' spendere un segnalino Manovre Evasive per migliorare il tiro."
			% Initiative.side_name(inactive), opts)
	if i <= 0:
		return null
	return holders[i - 1]


func _seek_initiative() -> bool:
	var spender := await _evasive_spender_for_initiative("Cercare l'Iniziativa")
	return _report_initiative(Initiative.seek(state, spender))


func _offer_steal_initiative(reason: String) -> bool:
	var inactive := 1 - state.initiative
	if solo != null and inactive == _solo_imaginary_side():
		# AC Solo scenarios 2022 p.2: l'avversario immaginario tira un dado per
		# decidere fra il tentativo e il segnalino, salvo gli scenari che
		# stampano "tenta sempre". Prima tentava sempre, ovunque.
		var choice := solo.steal_choice(state, inactive)
		for line_v: Variant in choice["log"]:
			_msg("%s - Iniziativa: %s" % [reason, String(line_v)])
		if not bool(choice["attempt"]):
			_report_initiative(Initiative.decline_steal_for_evasive(state,
				choice["evasive_to"]))
			return false
		var auto := Initiative.steal(state, choice["spend_from"])
		_report_initiative(auto)
		return bool(auto.get("changed", false))
	if inactive == state.computer_side:
		# Il computer tenta sempre: e' la sua policy, non una regola.
		var cpu := Initiative.steal(state, null)
		_msg("%s - il computer tenta di Sottrarre l'Iniziativa." % reason)
		_report_initiative(cpu)
		return bool(cpu.get("changed", false))
	var opts: Array = [
		{"label": "Tenta di Sottrarre", "detail": "2d6 + Conto; con 9+ prende l'Iniziativa"},
		{"label": "Rinuncia: Manovre Evasive", "detail": "il Conto non aumenta"},
	]
	# Lutjens (RB p.10): una volta, il tentativo riesce senza tirare.
	var lutjens := LeaderRules.lutjens_force(state, inactive)
	if lutjens != null and (_can_control_tf(lutjens) or _net_is_remote(inactive)):
		opts.append({"label": "Lutjens: riesce automaticamente",
			"detail": "una volta sola; %s riceve Manovre Evasive e deve poi "
				% lutjens.display_name()
				+ "essere la TF Attiva di Completamento, Ingaggio, Ricerca "
				+ "Navale o Traiettoria"})
	var i: int = await _ask_side(inactive, "%s - Iniziativa" % reason,
		"L'Inattivo (%s) puo' tentare di Sottrarre l'Iniziativa."
			% Initiative.side_name(inactive), opts)
	if i == 2 and lutjens != null:
		var auto_r := Initiative.steal_automatic(state, lutjens)
		_report_initiative(auto_r)
		_msg("Lutjens: %s deve essere la TF Attiva della prossima azione "
			% lutjens.display_name()
			+ "(Completamento, Ingaggio, Ricerca Navale o Traiettoria).")
		return bool(auto_r.get("changed", false))
	if i == 0:
		var spender := await _evasive_spender_for_initiative("Sottrarre l'Iniziativa")
		var r := Initiative.steal(state, spender)
		_report_initiative(r)
		return bool(r.get("changed", false))
	if i == 1:
		var cands := state.forces_of(inactive)
		var tf := await _pick_tf(cands, "Manovre Evasive",
			"A quale Task Force dell'Inattivo assegni il segnalino?", true)
		_report_initiative(Initiative.decline_steal_for_evasive(state, tf))
	return false


## Apre la Mappa di Battaglia. RB p.55: le TF Coordinatrici e di Supporto Aereo
## non partecipano, quindi entrano solo la TF Attiva e quella Bersaglio.
func _open_battle(kind_result: int, active: TaskForce, target: TaskForce,
		hex: Vector2i) -> void:
	var kind := BattleState.Kind.BATTLE
	if kind_result == Results.Battle.SURPRISE:
		kind = BattleState.Kind.SURPRISE
	elif kind_result == Results.Battle.LIMITED:
		kind = BattleState.Kind.LIMITED

	if active.afloat_ships().is_empty() or target.afloat_ships().is_empty():
		_msg("Battaglia non aperta: una delle due Task Force non ha navi "
			+ "(lo scenario non ne elenca).")
		return

	# Op1 (p.3): prima della guerra il risultato che apre la Battaglia e'
	# ignorato, salvo provocarla; l'azione si chiude Cercando l'Iniziativa.
	if not Homecoming.before_battle(state, target):
		if await _seek_initiative():
			await _maybe_run_solo_opponent_turn("Cercare l'Iniziativa")
		_refresh()
		return
	await _escort_before_battle(active, target)
	var bstate := BattleState.new(kind, state.weather_at(hex))
	bstate.active_tf = active
	bstate.target_tf = target
	bstate.hex = hex
	_show_battle(bstate)


## La Riserva di Scorta, quando un Convoglio entra in Battaglia per la prima
## volta ed e' da solo nella sua Task Force (fascicolo due giocatori p.15 e le
## pagine corrispondenti degli scenari successivi). Le regole stanno in
## core/rules/escort_pool.gd; qui si chiede a chi spetta.
func _escort_before_battle(a: TaskForce, b: TaskForce) -> void:
	if scenario == null:
		return
	var rule := scenario.escort_pool()
	var convoy := EscortPool.convoy_to_roll(state, rule, a, b)
	if convoy == null:
		return
	var british := TaskForce.Side.ROYAL_NAVY
	var german := TaskForce.Side.KRIEGSMARINE
	var r := EscortPool.roll(state, rule, convoy, graph)
	_msg(String(r["log"]))
	var row: Dictionary = r["row"]
	# "After rolling the die, the British player may change the result by
	# awarding 1 VP to the German player and declaring the new result."
	if state.computer_side != british:
		var others := EscortPool.other_rows(rule, row)
		var change: Array = [{"label": "Tengo il risultato",
			"detail": EscortPool.row_text(row)}]
		for other_v: Variant in others:
			change.append({"label": "Cambio: %s" % EscortPool.row_text(other_v),
				"detail": "costa 1 VP, che va al tedesco"})
		var pick: int = await _ask_side(british, "Riserva di Scorta",
			"%s entra in Battaglia. Il dado dice: [b]%s[/b]. Il britannico puo' "
				% [convoy.display_name(), EscortPool.row_text(row)]
				+ "dichiarare un altro risultato dando 1 VP al tedesco.",
			change, false)
		if pick > 0 and pick <= others.size():
			row = others[pick - 1]
			state.add_vp(german, EscortPool.CHANGE_COST_VP, "Riserva di Scorta")
			_msg("Riserva di Scorta: il britannico dichiara \"%s\" e da' 1 VP "
				% EscortPool.row_text(row) + "al tedesco.")
	var who := EscortPool.chooser(row)
	if who < 0:
		return
	var must := EscortPool.must_send(state, row)
	var may := EscortPool.may_send(state, row)
	for i in may:
		var names := EscortPool.names(state)
		if names.is_empty():
			break
		var ship_name := ""
		if who == state.computer_side:
			# il tedesco-computer manda solo quante navi deve
			if who == german and i >= must:
				break
			ship_name = EscortPool.pick_by_strength(state, who == german)
		else:
			var options: Array = []
			for n in names:
				options.append({"label": n, "detail": ""})
			if i >= must:
				options.append({"label": "Basta cosi'", "detail": ""})
			var k: int = await _ask_side(who, "Riserva di Scorta",
				"La %s sceglie la nave che scorta %s."
					% [Initiative.side_name(who), convoy.display_name()],
				options, false)
			if k < 0 or k >= names.size():
				break
			ship_name = names[k]
		var ship := EscortPool.send(state, convoy, ship_name)
		if ship != null:
			_msg("%s lascia la Riserva e scorta %s: resta nella sua Task Force "
				% [ship.name, convoy.display_name()] + "anche dopo la Battaglia.")
	_refresh()


## All'inizio il britannico mette da parte la Riserva di Scorta: "as many as"
## tante navi, prese dalle sue Task Force e non dai Gruppi di Rinforzo.
func _choose_escort_pool() -> void:
	var rule := scenario.escort_pool()
	if rule.is_empty():
		return
	if state.computer_side == TaskForce.Side.ROYAL_NAVY:
		var moved := EscortPool.fill_by_policy(state, rule)
		if not moved.is_empty():
			_msg("Riserva di Scorta: il computer mette da parte %s."
				% ", ".join(moved))
		return
	while EscortPool.room_left(state, rule) > 0:
		var forces: Array[TaskForce] = []
		var options: Array = [{"label": "Basta cosi'",
			"detail": "nella Riserva: %s" % (", ".join(EscortPool.names(state))
				if not state.escort_pool.is_empty() else "nessuna nave")}]
		for tf in state.forces_of(TaskForce.Side.ROYAL_NAVY):
			var warships: Array[String] = []
			for ship in tf.ships:
				if ship.kind == Ship.Kind.WARSHIP:
					warships.append(ship.name)
			if warships.is_empty():
				continue
			forces.append(tf)
			options.append({"label": tf.display_name(), "detail": ", ".join(warships)})
		var which: int = await Choice.ask(self, "Riserva di Scorta - Royal Navy",
			("Puoi mettere da parte fino a [b]%d[/b] navi (%s): la prima volta "
				+ "che un Convoglio da solo entra in Battaglia, un dado dice chi "
				+ "gliene manda una. Nella Riserva: [b]%s[/b]. Da quale Task "
				+ "Force ne prendi una?") % [EscortPool.capacity(rule),
				String(rule.get("page", "")),
				", ".join(EscortPool.names(state))
					if not state.escort_pool.is_empty() else "nessuna"],
			options, false)
		if which <= 0:
			break
		var from: TaskForce = forces[which - 1]
		var ships: Array[Ship] = []
		var ship_options: Array = [{"label": "Nessuna: torno indietro", "detail": ""}]
		for ship in from.ships:
			if ship.kind == Ship.Kind.WARSHIP:
				ships.append(ship)
				ship_options.append({"label": "%s  %s" % [ship.type_code, ship.name],
					"detail": ""})
		var pick: int = await Choice.ask(self, "Riserva di Scorta - %s"
			% from.display_name(), "Quale nave va nella Riserva?", ship_options, false)
		if pick <= 0:
			continue
		var err := EscortPool.put(state, rule, from, ships[pick - 1])
		if err != "":
			_msg("Riserva di Scorta: %s." % err)
			break
		_msg("%s va nella Riserva di Scorta." % ships[pick - 1].name)
		_resync_selection()
		_refresh()


## Regole solitarie generali: una TF ignota viene identificata appena un
## risultato trasferisce le sue navi alla Mappa di Battaglia. La scelta delle
## navi e' del core; qui rendiamo leggibili tiro, applicazione ed eventuale gap.
## Mirror di `SoloRunner::_remove_stealth_after_attack`: la procedura stampata
## puo' far uscire di scena la forza Furtiva che ha appena attaccato.
func _remove_stealth_after_attack(decision: Dictionary,
		dec: ActionEngine.Declaration) -> void:
	if not bool(decision.get("stealth_removed_after", false)):
		return
	if dec.active_stealth.is_empty():
		return
	var h := Vector2i(int(dec.active_stealth.get("q", 0)),
		int(dec.active_stealth.get("r", 0)))
	if Stealth.remove_at(state, h, dec.acting_side()):
		_msg("Solitario AI: la forza Furtiva %s lascia il gioco dopo l'attacco, "
			% Stealth.kind_name(int(dec.active_stealth.get("kind", -1)))
			+ "come prescrive la procedura.")


func _prepare_solo_battle(active: TaskForce, target: TaskForce) -> bool:
	if solo == null:
		return true
	for tf_v: Variant in [active, target]:
		var tf: TaskForce = tf_v
		# Con un attaccante Furtivo l'Attiva non esiste: niente da identificare.
		if tf == null:
			continue
		var identified := SoloAI.identify_for_battle(solo, state, graph, engine,
			_port_control(), tf)
		if not bool(identified.get("needed", false)):
			continue
		_msg("Solitario - Identificazione automatica prima della Battaglia: %s"
			% tf.display_name())
		var roll: Dictionary = identified.get("roll", {})
		if not roll.is_empty():
			for line in SoloTable.describe(roll).split("\n"):
				_msg("  " + line)
		for line_v: Variant in identified.get("log", []):
			var line := String(line_v)
			if line != "":
				_msg("  " + line)
		if not bool(identified.get("ok", false)):
			var failure := "Identificazione automatica non applicabile."
			var failure_log: Array = identified.get("log", [])
			if not failure_log.is_empty():
				failure = String(failure_log[0])
			_msg("Battaglia non aperta: %s"
				% failure)
			log.record("Solitario: Identificazione automatica non riuscita")
			state.changed.emit()
			return false
		log.record("Solitario: Identificazione automatica di %s"
			% tf.display_name())
	_resync_selection()
	state.changed.emit()
	return true


## I dodici mini-scenari partono direttamente qui: sono Battaglie gia'
## schierate, senza una fase sulla mappa operazionale che le preceda.
func _open_scenario_battle() -> void:
	# MS12 non e' una Battaglia: sono TRE Battaglie di due Round, e prima di
	# ognuna il britannico tira per sapere con quale Forza combatte
	# (fascicolo a due giocatori p.51). Aprirlo come Battaglia singola era
	# giocabile ma non era MS12.
	if scenario.id.begins_with("MS12"):
		await _open_ms12_part(1)
		return
	var bstate := scenario.make_battle_state(state.weather)
	if bstate == null:
		return
	_msg("%s: Battaglia gia' schierata (%d navi contro %d)."
		% [scenario.title, bstate.active_tf.ships.size(),
			bstate.target_tf.ships.size()])
	_show_battle(bstate)


func _show_battle(bstate: BattleState, keep_advanced: bool = false) -> void:
	# Va deciso PRIMA di start(): la Verifica Snafu si tira una volta sola,
	# prima del Round Uno, e con le regole base non si tira affatto.
	#
	# `keep_advanced` serve a MS12, che le Regole Avanzate le PRESCRIVE: la sua
	# pagina stampa "Advanced Battle Rules: Snafu Checks & Disengagement
	# Checks", quindi la scelta fatta nella schermata iniziale non vale li'.
	if not keep_advanced:
		bstate.advanced = state.advanced_battle
		bstate.remove_evasive_on_exit = OptionalRules.enabled(state,
			"battle_removes_evasive")
	var b := Battle.new(bstate, state.rng, vp_tracker)
	b.start()

	_battle_layer = CanvasLayer.new()
	_battle_layer.layer = 20
	add_child(_battle_layer)
	_battle_view = BattleView.new()
	_battle_layer.add_child(_battle_view)
	var solo_side := victory.solo_side if victory != null \
		and victory.mode == Victory.Mode.DEBRIEFING else -1
	_battle_view.setup(b, solo_side)
	_battle_view.closed.connect(_close_battle.bind(b))
	var where := " in %s" % str(bstate.hex) if bstate.hex != Vector2i.ZERO else ""
	_msg("%s aperta%s." % [BattleState.KIND_LABELS[bstate.kind], where])


## MS12: apre la Parte `n` delle tre.
##
## L'ordine dei passi e' quello stampato e non e' indifferente: lo Scharnhorst
## sceglie l'attitudine SEGRETAMENTE PRIMA che il britannico tiri per la Forza.
## E' la sola informazione nascosta dello scenario, e chiederla dopo il tiro
## vorrebbe dire lasciargliela scegliere sapendo chi ha di fronte.
func _open_ms12_part(n: int) -> void:
	if _ms12 == null:
		_ms12 = Ms12.load_default()
		if _ms12.load_error != "":
			_msg("MS12: %s" % _ms12.load_error)
			return
	_ms12_part = n
	if n == 1:
		_ms12_carried.clear()
		_ms12_convoy_targeted = false
		await _ask_ms12_scharnhorst_attitude()

	var german_crippled := false
	var scharnhorst: Ship = _ms12_carried.get("Scharnhorst", null)
	if scharnhorst != null:
		german_crippled = AdvancedGunnery.is_crippled(scharnhorst)
	var roll := _ms12.roll_force(state.rng, _ms12_convoy_targeted, german_crippled)
	_msg("MS12 - Parte %d di %d. %s" % [n, _ms12.parts(), String(roll["log"])])

	var kept_out := await _ask_ms12_kept_out(String(roll["force"]))
	var part := _ms12.build_part(String(roll["force"]), state.weather,
		_ms12_carried, kept_out)
	if not bool(part["ok"]):
		_msg("MS12: %s" % String(part["error"]))
		return
	for line_v: Variant in part["log"]:
		_msg("  %s" % String(line_v))
	var bstate: BattleState = part["state"]
	# Le navi di questa Parte tornano nella prossima con il loro danno.
	for sh_v: Variant in part["ships"]:
		var sh: Ship = sh_v
		_ms12_carried[sh.name] = sh
	if _ms12_scharnhorst_attitude >= 0 and not bstate.target_tf.ships.is_empty():
		bstate.target_tf.ships[0].attitude = _ms12_scharnhorst_attitude
	if not state.advanced_battle:
		_msg("  MS12 prescrive le Regole Avanzate (Verifica Snafu e Verifiche "
			+ "del Disingaggio): questa Battaglia le usa comunque.")
	_show_battle(bstate, true)


## L'attitudine segreta dello Scharnhorst, scelta prima del tiro delle Forze.
func _ask_ms12_scharnhorst_attitude() -> void:
	var kinds := [Attitude.Kind.ACQUIRING, Attitude.Kind.CLOSING,
		Attitude.Kind.RUNNING]
	var options: Array = []
	for k in kinds:
		options.append({"label": Attitude.label(k),
			"detail": "attitudine dello Scharnhorst per questa Parte"})
	var i: int = await Choice.ask(self, "MS12 - attitudine dello Scharnhorst",
		"Il tedesco sceglie ADESSO, prima che il britannico sappia con quale "
		+ "Forza combattera'. E' la sola informazione nascosta dello scenario.",
		options, true)
	_ms12_scharnhorst_attitude = kinds[i] if i >= 0 and i < kinds.size() \
		else Attitude.Kind.CLOSING


## Chi resta fuori da questa Parte. Il fascicolo lo permette solo alle navi
## AZZOPPATE, e mai al Convoglio ne' allo Squadrone DD.
func _ask_ms12_kept_out(force: String) -> Array:
	var out: Array = []
	for name_v: Variant in _ms12.force_ships(force):
		var name := String(name_v)
		var sh: Ship = _ms12_carried.get(name, null)
		if sh == null or not _ms12.may_stay_out(sh):
			continue
		var i: int = await Choice.ask(self, "MS12 - %s e' azzoppata" % name,
			"Le navi azzoppate possono restare fuori da questa Parte. Tutte le "
			+ "altre devono partecipare, a prescindere dai Colpi presi prima.",
			[{"label": "Partecipa lo stesso", "detail": ""},
				{"label": "Resta fuori da questa Parte", "detail": ""}], true)
		if i == 1:
			out.append(name)
	return out


func _close_battle(b: Battle) -> void:
	var out := b.finish()
	for t_v: Variant in (out["sunk"] as Array):
		_msg("  affondata: %s" % String(t_v))
	_report_eliminated_forces("Battaglia")
	_msg("Battaglia conclusa: %s" % b.state.end_reason)
	for tf in _battle_post_time_lapse:
		await _time_lapse_any(tf)
	_battle_post_time_lapse.clear()
	if _battle_post_bl2_incident:
		_battle_post_bl2_incident = false
		await _roll_bl2_international_incident()
	if await _seek_initiative():
		await _maybe_run_solo_opponent_turn("fine Battaglia")
	if _battle_layer != null:
		_battle_layer.queue_free()
		_battle_layer = null
		_battle_view = null
	log.record("Battaglia in %s" % str(b.state.hex))
	state.changed.emit()
	_refresh()
	# MS12: finita una Parte se ne apre un'altra, fino alla terza.
	if _ms12 != null and _ms12_part > 0:
		if b.state.convoy_was_targeted:
			_ms12_convoy_targeted = true
		if _ms12_part < _ms12.parts():
			await _open_ms12_part(_ms12_part + 1)
		else:
			_ms12_part = 0
			_msg("MS12: le tre Parti sono concluse. Apri Punteggio per l'Esito.")


func _report_eliminated_forces(reason: String) -> void:
	var removed := state.remove_eliminated_forces(reason)
	for loss in removed:
		_msg("TF rimossa dalla mappa: %s (nessuna nave a galla)."
			% String(loss.get("tf_name", "Task Force")))
		if int(loss.get("convoys", 0)) > 0:
			_solo_maybe_go_late("convoy_destroyed", "un Convoglio e' stato distrutto")
	if not removed.is_empty():
		_resync_selection()


func _nearest_enemy(tf: TaskForce) -> TaskForce:
	var best: TaskForce = null
	var bestd := INF
	var t := tf.trajectory
	var from := graph.center_of(t.station_hex if t.is_station() else t.end_hex(0))
	for other in state.task_forces:
		if other.side == tf.side:
			continue
		var ot := other.trajectory
		var oh := ot.station_hex if ot.is_station() else ot.end_hex(0)
		var d := from.distance_to(graph.center_of(oh))
		if d < bestd:
			bestd = d
			best = other
	return best


func _on_left_click(h: Vector2i, shift: bool) -> void:
	# Le decisioni aperte nel pannello di stato sono modali rispetto alla
	# mappa: un clic non deve cambiare la TF mentre l'azione conserva gia'
	# la propria dichiarazione.
	if _status_choice_active:
		return
	if _hex_choice_active:
		if _hex_choice_options.has(h):
			_hex_choice_active = false
			_hex_choice_options.clear()
			board.set_highlight({})
			_hex_choice_made.emit(h)
			return
		else:
			_msg("Scegli uno degli esagoni evidenziati; ESC annulla.")
		return
	if mode == Mode.EDITOR:
		_editor_click(h, shift)
		return

	# 1) se c'e' una TF nell'esagono e non stiamo estendendo, selezionala
	var here := state.forces_in(h)
	if not here.is_empty() and (selected_tf == null or not _can_extend_to(h)):
		var idx := here.find(selected_tf)
		selected_tf = here[(idx + 1) % here.size()] if idx >= 0 else here[0]
		traj_layer.selected_tf_id = selected_tf.id
		_cancel_trajectory_action(false)
		_msg("selezionata %s (%d segmenti)"
			% [selected_tf.display_name(), selected_tf.length()])
		return

	# 2) un clic sul mare deseleziona. Se l'azione Traiettoria e' armata, invece,
	# quel clic resta il punto da aggiungere alla rotta.
	if selected_tf == null:
		return
	if not _trajectory_action_armed:
		selected_tf = null
		traj_layer.selected_tf_id = -1
		_tf_card_signature = ""
		_msg("Task Force deselezionata")
		return
	await _try_extend(h)


func _on_right_click(h: Vector2i) -> void:
	if _status_choice_active:
		return
	if mode == Mode.EDITOR:
		if graph.has_hex(h):
			edit_anchor = h
			board.selected_hex = h
			board.queue_redraw()
			_msg("ancora impostata su %s (clic sinistro su un vicino per bloccare il lato)"
				% str(h))
		return
	if selected_tf == null:
		return
	_msg("I segmenti si rimuovono soltanto quando un'Azione o un evento innesca "
		+ "lo Scorrere del Tempo. Per correggere l'ultima rotta usa Ctrl+Z.")


## Inizia un trascinamento se il punto premuto e' una TF selezionabile o un
## capo della Traiettoria gia' selezionata.
func _begin_drag(h: Vector2i) -> void:
	if _status_choice_active:
		return
	if mode != Mode.PLAY or selected_tf == null:
		return
	if not _trajectory_action_armed:
		return
	var t := selected_tf.trajectory
	var on_own := t.occupies(h)
	if not on_own and not _can_extend_to(h):
		return
	dragging = true
	drag_path.clear()
	# si estende dal capo piu' vicino al punto premuto
	if t.is_station():
		drag_end = 1
	else:
		var d0 := graph.center_of(t.end_hex(0)).distance_to(graph.center_of(h))
		var d1 := graph.center_of(t.end_hex(1)).distance_to(graph.center_of(h))
		drag_end = 0 if d0 <= d1 else 1


## Aggiunge un esagono al percorso in anteprima, se e' una prosecuzione legale.
func _extend_drag(h: Vector2i) -> void:
	if not dragging or selected_tf == null:
		return
	if not drag_path.is_empty() and drag_path[-1] == h:
		return
	# tornare indietro sull'ultimo esagono annulla quel passo
	if drag_path.size() >= 2 and drag_path[drag_path.size() - 2] == h:
		drag_path.remove_at(drag_path.size() - 1)
		_show_drag_preview(true)
		return
	if not _drag_step_legal(h):
		_show_drag_preview(false)
		return
	drag_path.append(h)
	_show_drag_preview(true)


## Un passo del trascinamento e' legale se lo sarebbe la corrispondente
## estensione, tenendo conto dei segmenti gia' accumulati in anteprima.
func _drag_step_legal(h: Vector2i) -> bool:
	var t := selected_tf.trajectory
	var from := drag_path[-1] if not drag_path.is_empty() else t.end_hex(drag_end)
	if drag_path.has(h) or t.occupies(h):
		return false
	var projected := t.length() + drag_path.size() + 1
	if t.is_station() and drag_path.is_empty() and not state.port_hexes().has(t.station_hex):
		projected += 1
	if projected > Trajectory.MAX_SEGMENTS:
		return false
	if state.port_hexes().has(h):
		return false
	return graph.is_adjacent_for(selected_tf.side, from, h)


func _show_drag_preview(valid: bool) -> void:
	var pts: Array[Vector2i] = []
	if selected_tf != null:
		pts.append(selected_tf.trajectory.end_hex(drag_end))
	pts.append_array(drag_path)
	traj_layer.set_preview(pts, valid)


## Al rilascio i segmenti accumulati diventano una mossa sola, annullabile in
## un colpo solo con Ctrl+Z.
func _finish_drag() -> void:
	if not dragging:
		return
	dragging = false
	if drag_path.is_empty() or selected_tf == null:
		traj_layer.clear_preview()
		return
	var t := selected_tf.trajectory
	var ports := state.port_hexes()
	var added := 0
	var infos := 0
	for h in drag_path:
		var info := state.triggers_info(h, selected_tf.side)
		var before := t.length()
		if t.extend(h, drag_end, graph, ports, info, selected_tf.side):
			added += t.length() - before
			if info:
				infos += 1
		else:
			break
	drag_path.clear()
	traj_layer.clear_preview()
	if added > 0:
		var extra := "" if infos == 0 else "  -> %d segnalino/i INFORMAZIONI" % infos
		_msg("%s estesa di %d segmenti (ora %d)%s"
			% [selected_tf.display_name(), added, t.length(), extra])
		log.record("estensione di %d segmenti (%s)"
			% [added, selected_tf.display_name()])
		state.changed.emit()
	_refresh()


func _can_extend_to(h: Vector2i) -> bool:
	if selected_tf == null:
		return false
	if not _can_control_tf(selected_tf):
		return false
	return selected_tf.trajectory.extend_error(
		h, active_end, graph, state.port_hexes(), selected_tf.side) == ""


func _try_extend(h: Vector2i) -> void:
	if not _trajectory_action_armed:
		_msg("Per tracciare una rotta dichiara prima l'azione Traiettoria (5).")
		return
	if not _can_control_tf(selected_tf):
		_msg("Traiettoria: questa Task Force appartiene all'avversario immaginario.")
		return
	var traj := selected_tf.trajectory
	var ports := state.port_hexes()
	# prova prima il capo attivo, poi l'altro: evita di dover premere F di continuo
	var ends := [active_end, 1 - active_end]
	for e_v: Variant in ends:
		var e: int = e_v
		var err := traj.extend_error(h, e, graph, ports, selected_tf.side)
		if err == "":
			var info := state.triggers_info(h, selected_tf.side)
			traj.extend(h, e, graph, ports, info, selected_tf.side)
			active_end = e
			var extra := ""
			if info:
				extra = "  -> segnalino INFORMAZIONI (%s)" \
					% ", ".join(state.info_reasons(h, selected_tf.side))
			_msg("%s estesa a %s (%d segmenti)%s"
				% [selected_tf.display_name(), str(h), traj.length(), extra])
			log.record("estensione (%s)" % selected_tf.display_name(),
				{"tf": selected_tf.id, "hex": [h.x, h.y]})
			state.changed.emit()
			# L'azione resta ARMATA: RB p.43, dopo la Traiettoria l'Attivo
			# tiene l'Iniziativa e "puo' effettuare piu' azioni Traiettoria,
			# una dopo l'altra". Prima ogni clic disarmava, e il clic seguente
			# - quello con cui si voleva proseguire la rotta - deselezionava
			# la Task Force.
			return
	_msg("mossa illegale: %s" % traj.extend_error(h, active_end, graph, ports, selected_tf.side))


# Qui c'era `_after_trajectory_action`, che dopo ogni Traiettoria offriva
# all'Inattivo il tentativo di Sottrarre l'Iniziativa. Non e' una regola: RB
# p.43 e il Menu delle Azioni dicono "Traiettoria - Tenete l'Iniziativa". Con
# la rotta tracciata a clic il tentativo scattava a OGNI esagono.


func _cycle_tf(step: int) -> void:
	if state.task_forces.is_empty():
		return
	var pool := _controllable_forces(state.task_forces)
	if pool.is_empty():
		for tf in state.task_forces:
			if not tf.completed:
				pool.append(tf)
	if pool.is_empty():
		return
	var i := pool.find(selected_tf)
	i = wrapi(i + step, 0, pool.size())
	selected_tf = pool[i]
	traj_layer.selected_tf_id = selected_tf.id
	_cancel_trajectory_action(false)
	_focus_selected()
	_msg("selezionata %s" % selected_tf.display_name())


func _focus_selected() -> void:
	if selected_tf == null:
		return
	var t := selected_tf.trajectory
	var h := t.station_hex if t.is_station() else t.end_hex(1)
	cam.focus_on(graph.center_of(h))


func _resync_selection() -> void:
	if selected_tf == null:
		return
	selected_tf = state.task_force(selected_tf.id)
	traj_layer.selected_tf_id = selected_tf.id if selected_tf else -1
	if selected_tf == null:
		_cancel_trajectory_action(false)


func _select_first_initiative_force() -> void:
	selected_tf = null
	for tf in _controllable_forces(state.task_forces):
		if tf.side == state.initiative:
			selected_tf = tf
			break
	var pool := _controllable_forces(state.task_forces)
	if selected_tf == null and not pool.is_empty():
		selected_tf = pool[0]
	if selected_tf == null:
		for tf in state.task_forces:
			if not tf.completed:
				selected_tf = tf
				break
	if traj_layer != null:
		traj_layer.selected_tf_id = selected_tf.id if selected_tf != null else -1


func _can_control_tf(tf: TaskForce) -> bool:
	if tf == null or tf.completed:
		return false
	var player := _solo_player_side()
	if player < 0:
		return tf.side != state.computer_side and not _net_is_remote(tf.side)
	return tf.side == player


func _controllable_forces(forces: Array) -> Array[TaskForce]:
	var out: Array[TaskForce] = []
	for tf_v: Variant in forces:
		var tf: TaskForce = tf_v
		if _can_control_tf(tf):
			out.append(tf)
	return out


func _arm_trajectory_action() -> void:
	if selected_tf == null:
		return
	if not _can_control_tf(selected_tf):
		_msg("Traiettoria: questa Task Force appartiene all'avversario immaginario.")
		return
	_trajectory_action_armed = true
	traj_layer.clear_preview()


func _cancel_trajectory_action(report: bool = true) -> void:
	if not _trajectory_action_armed:
		return
	_trajectory_action_armed = false
	dragging = false
	drag_path.clear()
	traj_layer.clear_preview()
	if report:
		_msg("Traiettoria annullata.")


# --------------------------------------------------------- Scorrere del Tempo --

# --------------------------------------------------------- salva / ricarica --

func _do_save() -> void:
	if scenario == null:
		return
	var slot := "%s - round %d" % [scenario.id, state.round_number]
	var r := SaveGame.save(state, scenario.id, scenario.title, slot)
	if not bool(r["ok"]):
		_msg("Salvataggio: %s" % String(r["error"]))
		return
	_msg("Partita salvata come \"%s\"." % slot)


func _do_load() -> void:
	var saves := SaveGame.list_saves()
	if saves.is_empty():
		_msg("Nessuna partita salvata. Si salva dal Menu.")
		return
	var opts: Array = []
	for sv in saves:
		opts.append({"label": String(sv["name"]),
			"detail": "%s  -  round %d  -  %s" % [String(sv["scenario"]),
				int(sv["round"]), String(sv["saved_at"])]})
	opts.append({"label": "Annulla", "detail": ""})
	var i: int = await Choice.ask(self, "Riprendere una partita",
		"Il salvataggio contiene anche lo stato dei dadi: ricaricare "
		+ "restituisce la stessa partita, non una simile.", opts)
	if i < 0 or i >= saves.size():
		return
	_load_save_path(String(saves[i]["path"]))


## Applica un salvataggio: prima lo scenario giusto, poi lo stato sopra.
func _load_save_path(path: String) -> void:
	var doc := SaveGame.read(path)
	if not bool(doc["ok"]):
		_msg("Ricarica: %s" % String(doc["error"]))
		return
	# prima si carica lo SCENARIO giusto, poi ci si applica sopra lo stato: se
	# no si applicherebbe una partita a una mappa che non e' la sua
	var idx := scenario_ids.find(String(doc["scenario"]))
	if idx < 0:
		_msg("Ricarica: lo scenario \"%s\" non esiste piu'." % String(doc["scenario"]))
		return
	_load_scenario_at(idx, false)
	state.apply_dict(doc["state"])
	# Aggiorna anche i vecchi salvataggi creati quando i porti nemici non
	# venivano ancora registrati come cause di Informazioni.
	state.configure_port_info_triggers(scenario.port_control())
	if solo != null:
		solo.set_phase(state.solo_phase, state.solo_phase_reason)
	log = CommandLog.new(state)
	_resync_selection()
	_msg("Partita ripresa: %s, round %d." % [scenario.title, state.round_number])
	_focus_selected()
	_refresh()


## Esito della partita, con le righe che il motore non puo' valutare da solo.
func _show_outcome() -> void:
	if victory == null:
		return
	_bl1_murmansk_before_debriefing()
	var description := victory.describe(state)
	var late := Endgame.notice(state, scenario.rules() if scenario != null
		else {}, graph, _port_control())
	var text := "[b]VALORI SULLA MAPPA[/b]\n"
	text += "Modificatori: [b]%+d[/b] (%s)    Conto Iniziativa: [b]%d[/b]\n" % [
		state.modifier_track_value,
		Initiative.side_name(state.modifier_track_side), state.initiative_count]
	text += "Punti: Kriegsmarine [b]%s[/b], Royal Navy [b]%s[/b]\n\n" % [
		state.vp_text(TaskForce.Side.KRIEGSMARINE),
		state.vp_text(TaskForce.Side.ROYAL_NAVY)]
	text += "[b]PUNTEGGIO ED ESITO CORRENTE[/b]\n" + description
	text += _manual_awards_text()
	if late != "":
		text += "\n\n[color=#ff9a3c][b]FINE PARTITA[/b]\n%s[/color]" % late
	_show_info_panel("Punteggio ed Esito", text)


## Le righe di Esito che il motore NON puo' valutare da solo - Mine posate,
## marcatore Base Aerea, zona di sicurezza USA, "la TF dell'Hipper ha eseguito
## un'azione Traiettoria" - con la loro spunta e il loro sottototale.
##
## Finora erano soltanto ELENCATE, e la somma la faceva il giocatore a mente.
## Adesso una riga spuntata entra davvero nel punteggio, e quante ne restano da
## guardare e' scritto: un punteggio incompleto si vede, invece di sembrare
## finito.
func _manual_awards_text() -> String:
	if victory == null:
		return ""
	var rows := victory.manual_awards()
	if rows.is_empty():
		return ""
	var out := "\n\n[b]CONDIZIONI DA SPUNTARE A MANO[/b]  [i](Shift+V per "
	out += "spuntarle)[/i]\n"
	for a in rows:
		var claimed: bool = state.manual_awards_claimed.has(String(a["label"]))
		var mark := "[color=#7ee081]V[/color]" if claimed else "[color=#8b8b8b]-[/color]"
		out += "  %s  %s  [b]%s[/b]  (%s)\n" % [mark, String(a["label"]),
			GameState.vp_str(float(a["points"])),
			Initiative.side_name(int(a["side"]))]
	var pending := victory.manual_pending_count(state)
	if pending > 0:
		out += "[color=#ffcc66]Restano %d righe da guardare: " % pending
		out += "il punteggio qui sopra non e' ancora completo.[/color]"
	else:
		out += "[color=#7ee081]Tutte guardate: il punteggio e' completo.[/color]"
	return out


## Spunta e despunta le righe manuali, una alla volta, finche' non si chiude.
func _edit_manual_awards() -> void:
	if victory == null:
		return
	var rows := victory.manual_awards()
	if rows.is_empty():
		_msg("Questo scenario non ha righe di Esito da spuntare a mano.")
		return
	while true:
		var options: Array = []
		for a in rows:
			var claimed: bool = state.manual_awards_claimed.has(String(a["label"]))
			options.append({
				"label": "%s  %s" % ["[V]" if claimed else "[  ]", String(a["label"])],
				"detail": "%s per %s%s" % [GameState.vp_str(float(a["points"])),
					Initiative.side_name(int(a["side"])),
					"  -  gia' spuntata" if claimed else ""],
			})
		options.append({"label": "Chiudi", "detail": "torna al Punteggio"})
		var i: int = await Choice.ask(self, "Condizioni da spuntare a mano",
			"Il motore non puo' valutarle da solo: le guardi tu sulla mappa e "
			+ "sul tabellone. Una riga spuntata entra nel punteggio, e la "
			+ "spunta resta nel salvataggio.", options, true)
		if i < 0 or i >= rows.size():
			break
		var label := String(rows[i]["label"])
		if state.manual_awards_claimed.has(label):
			state.manual_awards_claimed.erase(label)
			_msg("Condizione tolta: %s" % label)
		else:
			state.manual_awards_claimed.append(label)
			_msg("Condizione spuntata: %s (%s)" % [label,
				GameState.vp_str(float(rows[i]["points"]))])
		state.changed.emit()
	_show_outcome()


## BL1 p.8: la tabella Murmansk si tira PRIMA del Debriefing, una volta sola,
## se una TF tedesca vi ha Completato. Il pannello del Punteggio e' il momento
## in cui il giocatore lo guarda, quindi e' li' che va fatto.
func _bl1_murmansk_before_debriefing() -> void:
	if solo == null or not SoloAI.bl1_murmansk_pending(state):
		return
	var applied := SoloAI.bl1_murmansk_check(state, solo.table("murmansk"))
	_msg("BL1 - Murmansk? Una TF tedesca ha Completato a Murmansk: "
		+ "si tira prima del Debriefing.")
	var roll: Dictionary = applied.get("roll", {})
	if not roll.is_empty():
		for line in SoloTable.describe(roll).split("\n"):
			_msg("  " + line)
	for line_v: Variant in applied.get("log", []):
		_msg("  " + String(line_v))
	log.record("BL1: Murmansk?")
	state.changed.emit()


# --------------------------------------------------------------- solitario --

func _do_solo() -> void:
	if solo == null:
		_msg("Solitario: questo scenario non ha tabelle trascritte.")
		return
	if state.solo_ended:
		_msg("Solitario: lo scenario e' terminato. Apri Punteggio per il Debriefing.")
		return
	while true:
		var opts: Array = [
			{"label": "Tira Tabella delle Azioni",
				"detail": "fase %s" % _solo_phase_label()},
			{"label": "Identifica la TF selezionata",
				"detail": _solo_identify_detail()},
			{"label": "Passa alla tabella Tardi",
				"detail": state.solo_phase_reason if state.solo_phase == SoloOpponent.Phase.LATE else ""},
			{"label": "Leggi un'altra tabella",
				"detail": "Rifornimento, Murmansk, Incidente Internazionale, ecc."},
			{"label": "Crea TF non identificata in porto",
				"detail": "strumento manuale per le procedure del fascicolo"},
			{"label": _intel_marker_label(), "detail": _intel_marker_detail()},
			{"label": "Chiudi", "detail": ""},
		]
		var i: int = await Choice.ask(self, "Solitario - %s" % scenario.title,
			"L'avversario immaginario tira e mostra le procedure trascritte; "
			+ "le scelte discorsive restano al giocatore.", opts)
		match i:
			0:
				await _solo_roll_action()
			1:
				_solo_identify_selected()
			2:
				await _solo_go_late()
			3:
				await _solo_roll_any_table()
			4:
				await _solo_create_unidentified_tf()
			5:
				await _do_intel_marker()
			_:
				return
		_refresh()


## Gensoul (RB p.10): quando la sua Task Force e' designata Attiva, toglie un
## segnalino Informazioni da una TF britannica o francese designata nell'Azione
## corrente. Una volta per scenario, e la decisione e' del giocatore: qui si
## limita a offrirla quando le condizioni stampate ci sono davvero.
func _offer_gensoul(dec: ActionEngine.Declaration) -> void:
	if not LeaderRules.gensoul_available(state, dec):
		return
	var targets := LeaderRules.gensoul_targets(dec)
	var opts: Array = []
	for tf in targets:
		opts.append({"label": tf.display_name(),
			"detail": "%d segnalini Informazioni" % tf.info_count()})
	opts.append({"label": "Non usarlo ora", "detail": "resta per un'altra Azione"})
	var i: int = await Choice.ask(self, "Gensoul",
		LeaderRules.effect_text("Gensoul"), opts, false)
	if i < 0 or i >= targets.size():
		return
	var chosen := targets[i]
	var hexes: Array = []
	for seg_v: Variant in chosen.trajectory.segments:
		var seg: Dictionary = seg_v
		if bool(seg["info"]):
			hexes.append(seg["hex"])
	var picked: Vector2i = hexes[0]
	if hexes.size() > 1:
		picked = await _pick_hex_on_map(hexes,
			"Gensoul: clicca il segmento di %s da cui togliere il segnalino "
				% chosen.display_name() + "Informazioni.")
		if picked == Vector2i.MAX:
			return
	var applied := LeaderRules.gensoul_remove_info(state, chosen, picked)
	if not bool(applied["ok"]):
		_msg("Gensoul: %s" % String(applied["error"]))
		return
	for line_v: Variant in applied["log"]:
		_msg(String(line_v))
	log.record("Gensoul: Informazioni rimosse")
	state.changed.emit()
	_refresh()


## Il segnalino Informazioni che si piazza una volta per scenario: il B-Dienst
## tedesco di BL1 e il Bletchley Park britannico di A1 sono la stessa facolta'
## con le parti scambiate, e il nome lo dice il dato di scenario. La regola sta
## nel core; qui c'e' solo la scelta del segmento, che e' del giocatore.
func _intel_marker_label() -> String:
	if state.solo_intel_marker_once.is_empty():
		return "Segnalino Informazioni"
	return SoloAI.intel_marker_label(state)


func _intel_marker_detail() -> String:
	if state.solo_intel_marker_once.is_empty():
		return "questo scenario non lo prevede"
	if bool(state.solo_counters.get("intel_marker_once_used", false)):
		return "gia' usato: vale una volta sola per scenario"
	if state.initiative != SoloAI.intel_marker_side(state):
		return "serve l'Iniziativa di %s" % Initiative.side_name(
			SoloAI.intel_marker_side(state))
	return "un segnalino Informazioni su una Traiettoria avversaria"


func _do_intel_marker() -> void:
	var label := _intel_marker_label()
	if not SoloAI.intel_marker_available(state):
		_msg("%s: %s." % [label, _intel_marker_detail()])
		return
	var candidates := SoloAI.intel_marker_targets(state)
	if candidates.is_empty():
		_msg("%s: nessuna Traiettoria avversaria ha un segmento libero da "
			% label + "segnalini Informazioni.")
		return
	var tf := await _pick_tf(candidates, "%s - quale Traiettoria?" % label,
		"Solo Traiettorie avversarie con almeno un segmento senza Informazioni.",
		true)
	if tf == null:
		return
	var free_hexes: Array = []
	for seg_v: Variant in tf.trajectory.segments:
		var seg: Dictionary = seg_v
		if not bool(seg["info"]):
			free_hexes.append(seg["hex"])
	var picked := await _pick_hex_on_map(free_hexes,
		"%s: scegli il segmento di %s su cui mettere il segnalino Informazioni. "
			% [label, tf.display_name()] + "ESC annulla.")
	if picked == Vector2i.MAX:
		return
	var applied := SoloAI.intel_marker_apply(state, tf, picked)
	for line_v: Variant in applied.get("log", []):
		_msg(String(line_v))
	if bool(applied.get("ok", false)):
		log.record(label)
		state.changed.emit()
		_refresh()


func _solo_phase_label() -> String:
	if state.solo_phase == SoloOpponent.Phase.LATE:
		return "Tardi" + (" - " + state.solo_phase_reason
			if state.solo_phase_reason != "" else "")
	return "Presto"


## Quale riga della Tabella Azioni: e' una regola stampata e sta nel core
## (`SoloOpponent.action_row_selector`), non qui. La vista si limita a chiedere.
func _solo_selector_for(table_id: String) -> int:
	if solo == null:
		return state.convoys_completed
	return solo.action_row_selector(state, _solo_player_side(), table_id)


func _solo_selector_label(table_id: String) -> String:
	if solo == null:
		return "%d Completamenti riusciti" % state.convoys_completed
	return solo.action_row_selector_label(state, _solo_player_side(), table_id)


func _solo_player_side() -> int:
	if victory != null and victory.mode == Victory.Mode.DEBRIEFING:
		return victory.solo_side
	return -1


func _solo_imaginary_side() -> int:
	var player_side := _solo_player_side()
	if player_side < 0:
		return -1
	return 1 - player_side


func _solo_is_imaginary_turn() -> bool:
	var imaginary := _solo_imaginary_side()
	return solo != null and not state.solo_ended and imaginary >= 0 \
		and state.initiative == imaginary


func _maybe_run_solo_opponent_turn(reason: String = "") -> void:
	if not _solo_is_imaginary_turn():
		return
	if reason != "":
		_msg("Solitario: l'Iniziativa e' dell'avversario immaginario (%s)."
			% reason)
	await _solo_roll_action(true)


func _kick_solo_opponent_turn(reason: String = "") -> void:
	await _maybe_run_solo_opponent_turn(reason)


func _solo_modifiers(t: SoloTable) -> Array:
	var active: Array = []
	while true:
		var opts: Array = []
		for m in t.modifiers:
			var label := String(m["label"])
			opts.append({"label": "%s %s" % ["[x]" if active.has(label) else "[ ]", label],
				"detail": "%+d" % int(m["value"])})
		opts.append({"label": "Tira", "detail": "modificatore totale %+d" % t.modifier_total(active)})
		var i: int = await Choice.ask(self, "Modificatori",
			"Attiva solo le condizioni vere adesso.", opts)
		if i < 0:
			return []
		if i >= t.modifiers.size():
			return active
		var label := String((t.modifiers[i] as Dictionary)["label"])
		if active.has(label):
			active.erase(label)
		else:
			active.append(label)
	return active


func _solo_roll_action(auto: bool = false) -> void:
	if solo == null:
		return
	if state.solo_ended:
		if not auto:
			_msg("Solitario: lo scenario e' terminato. Apri Punteggio per il Debriefing.")
		return
	solo.set_phase(state.solo_phase, state.solo_phase_reason)
	var tid := solo.action_table_id()
	var t := solo.table(tid)
	if t == null:
		_msg("Solitario: lo scenario non ha una Tabella delle Azioni.")
		return
	if auto:
		_bot_trace_serial += 1
		_active_bot_trace = _bot_trace_serial
		_msg("Solitario: tiro automatico della Tabella delle Azioni. "
			+ "L'AI applica la procedura senza aprire scelte manuali.")
	var mods: Array = []
	if auto:
		var inferred := SoloAI.automatic_modifiers(t, state, _solo_imaginary_side())
		mods = inferred["active"]
		for line_v: Variant in inferred["explanations"]:
			_msg("  Modificatore automatico: %s" % String(line_v))
		for line_v: Variant in inferred["unresolved"]:
			_msg("  Dato non modellato, modificatore non applicato: %s" % String(line_v))
	else:
		mods = await _solo_modifiers(t)
	var result := solo.act(state.rng, _solo_selector_for(tid), mods)
	state.set_modifier_track(_solo_imaginary_side(), int(result.get("modifier", 0)))
	_msg("Solitario - %s (%s)" % [t.title, _solo_selector_label(tid)])
	for line in SoloTable.describe(result).split("\n"):
		_msg("  " + line)
	log.record("Solitario: %s" % String(result.get("code", "")))
	var bot_summary := await _apply_solo_ai_result(result)
	if auto:
		_last_bot_summary = bot_summary
		_msg("BOT - %s" % bot_summary)
		_active_bot_trace = 0
	state.changed.emit()


func _apply_solo_ai_result(result: Dictionary) -> String:
	var imaginary := _solo_imaginary_side()
	if imaginary < 0:
		return "nessuna parte avversaria configurata."
	if String(result.get("code", "")).to_upper() == "I":
		_solo_maybe_go_late("result_i", "la Tabella Azioni ha dato I")
	var decision := SoloAI.execute_code(String(result.get("code", "")),
		state, graph, engine, _port_control(), imaginary)
	return await _apply_solo_ai_decision(result, decision)


## Cammina i passi che `SoloSequence.steps_for` prescrive, aspettando quelli
## che aprono qualcosa a schermo.
##
## L'ORDINE non e' piu' qui: stava scritto anche in `SoloRunner`, e le due
## copie erano gia' divergute su una cosa che si vede solo giocando - il runner
## fermava la ricorsione delle continuazioni a MAX_FOLLOW_UPS, questo ciclo non
## la fermava affatto. Adesso l'elenco e' uno, e qui resta solo COME si esegue
## un passo: con i dialoghi, gli avvisi e la coda che il runner headless non ha.
func _apply_solo_ai_decision(result: Dictionary, decision: Dictionary,
		depth: int = 0) -> String:
	var imaginary := _solo_imaginary_side()
	if imaginary < 0:
		return "nessuna parte avversaria configurata."
	var code := String(result.get("code", "?"))
	var summary := "risultato %s; nessun effetto applicato." % code
	for step_v: Variant in SoloSequence.steps_for(decision, depth):
		var step: Dictionary = step_v
		match int(step["step"]):
			SoloSequence.Step.LOG:
				for line_v: Variant in step.get("lines", []):
					_msg(String(line_v))
			SoloSequence.Step.STEAL_CHECK:
				if not await _offer_steal_initiative(String(step.get("label", ""))):
					continue
				var refused := String(step.get("refused", ""))
				if refused != "":
					_msg("Solitario AI: " + refused)
					summary = "risultato %s: Completamento impedito; l'Iniziativa e' cambiata." % code
				for alt_v: Variant in step.get("on_steal", []):
					summary = await _run_solo_step(alt_v as Dictionary, result,
						decision, code, summary)
				return summary
			_:
				summary = await _run_solo_step(step, result, decision, code,
					summary)
				if _solo_step_stops(step):
					break
	# Una decisione di solo effetto puo' chiudere cedendo l'Iniziativa; la sua
	# riga di registro e' il riassunto migliore che abbiamo.
	var decision_log: Array = decision.get("log", [])
	if not decision_log.is_empty() and summary.begins_with("risultato %s;" % code):
		summary = "risultato %s: %s" % [code, String(decision_log[-1])]
	return summary


static func _solo_step_stops(step: Dictionary) -> bool:
	return int(step["step"]) in [SoloSequence.Step.COMPLETION,
		SoloSequence.Step.ACTION, SoloSequence.Step.ROLL_AGAIN,
		SoloSequence.Step.FOLLOW_UP, SoloSequence.Step.YIELD_INITIATIVE,
		SoloSequence.Step.KEEP_INITIATIVE]


func _run_solo_step(step: Dictionary, result: Dictionary, decision: Dictionary,
		code: String, summary: String) -> String:
	match int(step["step"]):
		SoloSequence.Step.TIME_LAPSE:
			var note := String(step.get("note", ""))
			if note != "":
				_msg("Solitario AI: " + note)
			await _solo_time_lapse(step.get("active", null),
				step.get("goal", Vector2i.MAX))
		SoloSequence.Step.COMPLETION:
			var comp := Completion.resolve(step["active"], step["port"],
				vp_tracker)
			for line_v: Variant in comp.get("log", []):
				_msg(String(line_v))
			log.record("Solitario AI: Completamento")
			_show_completed_notice(step["active"], comp, "BOT")
			state.changed.emit()
			_queue_next_solo_action("dopo il Completamento")
			return "risultato %s: %s ha Completato a %s." % [code,
				(step["active"] as TaskForce).display_name(),
				String((comp.get("port", {}) as Dictionary).get("name", "un porto"))]
		SoloSequence.Step.ACTION:
			return "risultato %s: %s" % [code,
				await _resolve_solo_ai_action(decision)]
		SoloSequence.Step.ROLL_AGAIN:
			log.record("Solitario AI: %s" % String(decision.get("turn_kind", "effetto")))
			state.changed.emit()
			_queue_next_solo_action("la tabella ordina un altro tiro")
		SoloSequence.Step.FOLLOW_UP:
			_msg("Solitario AI: continua la procedura prescritta senza ritirare la Tabella.")
			var next := SoloAI.continue_follow_up(decision, state, graph,
				engine, _port_control(), _solo_imaginary_side())
			return await _apply_solo_ai_decision(result, next,
				int(step.get("depth", 1)))
		SoloSequence.Step.KEEP_INITIATIVE:
			_queue_next_solo_action("il bot mantiene l'Iniziativa")
		SoloSequence.Step.YIELD_INITIATIVE:
			if String(step.get("reason", "")) == "senza effetto applicabile":
				_msg(("Solitario AI: risultato %s senza effetto applicabile; "
					+ "cede l'Iniziativa.") % code)
			if _solo_is_imaginary_turn():
				var player := _solo_player_side()
				if player >= 0:
					_change_initiative_to(player)
			return "risultato %s: l'Iniziativa passa al giocatore." % code
	return summary


func _show_solo_event(result: Dictionary, decision: Dictionary,
		actor: String = "BOT") -> void:
	if _solo_event_panel == null:
		return
	_solo_event_serial += 1
	var serial := _solo_event_serial
	var title := String(result.get("code", "?"))
	var table_name := String(result.get("table", "Tabella Solitario"))
	var lines: Array[String] = ["[b]%s - %s: risultato %s[/b]" % [actor, table_name, title]]
	var row := String(result.get("row_label", ""))
	if row != "":
		lines.append("Riga: %s; dado %d -> colonna %d." % [row,
			int(result.get("roll", 0)), int(result.get("column", 0))])
	var active: TaskForce = decision.get("active", null)
	var target: TaskForce = decision.get("target", null)
	if active != null:
		lines.append("Scelta: %s%s." % [active.display_name(),
			" contro " + target.display_name() if target != null else ""])
	var decision_log: Array = decision.get("log", [])
	if not decision_log.is_empty():
		lines.append(String(decision_log[-1]))
	_lbl_solo_event.text = "\n".join(lines)
	_solo_event_panel.visible = true
	var focus: Vector2i = decision.get("target_hex", Vector2i.MAX)
	if focus == Vector2i.MAX and active != null:
		focus = active.trajectory.station_hex if active.trajectory.is_station() \
			else active.trajectory.end_hex(0)
	if focus != Vector2i.MAX and graph.is_playable(focus):
		cam.focus_on(graph.center_of(focus))
		if not _hex_choice_active:
			board.set_highlight({focus: Color(1.0, 0.55, 0.12, 0.42)})
	await get_tree().create_timer(7.0).timeout
	if serial != _solo_event_serial:
		return
	_solo_event_panel.visible = false
	if not _hex_choice_active:
		board.set_highlight({})


func _show_completed_notice(tf: TaskForce, result: Dictionary,
		actor: String = "Giocatore") -> void:
	var port := String((result.get("port", {}) as Dictionary).get("name", "porto"))
	var ships: Array = result.get("ships", [])
	var manifest := ", ".join(ships) if not ships.is_empty() \
		else "composizione non identificata"
	_msg(("%s - %s ha Completato a %s: %s lascia la mappa e resta nel registro "
		+ "delle TF uscite.") % [actor, tf.display_name(), port, manifest])


func _resolve_solo_ai_action(decision: Dictionary) -> String:
	var key := String(decision.get("action_key", ""))
	var dec := SoloSequence.declaration_for(decision)
	if dec == null:
		return "azione incompleta: manca la TF attiva o il bersaglio."
	var active := dec.active
	var target := dec.target
	# RB p.41: l'Attacco Furtivo puo' essere eseguito dalla forza Furtiva, e
	# allora una TF Attiva non c'e'. Ogni riga che la nominava deve saperlo.
	var actor_name := "la Task Force"
	if active != null:
		actor_name = active.display_name()
	elif not dec.active_air_base.is_empty():
		actor_name = "la base aerea in %s" % str(AirBase.hex_of(dec.active_air_base))
	else:
		actor_name = "la forza Furtiva %s" % Stealth.kind_name(
			int(dec.active_stealth.get("kind", -1)))
	if not dec.active_air_base.is_empty():
		_msg("Solitario AI: l'Attacco Aereo parte da %s (Totale Traiettoria zero, "
			% actor_name + "RB p.27).")
	if not dec.active_stealth.is_empty():
		_msg("Solitario AI: l'azione la esegue %s (Totale Traiettoria zero, RB p.41)."
			% actor_name)
	await _designate_supports_for(dec, dec.acting_side())
	await _designate_supports_for(dec, 1 - dec.acting_side())
	if dec.active_coordinating != null:
		_msg("Solitario AI: %s coordina l'azione."
			% dec.active_coordinating.display_name())
	if key == "AIR_STRIKE":
		# I segnalini Lancio e Attacco si vedono anche quando la fonte e' una
		# base aerea: li' non c'e' una TF Attiva da cui leggere la parte.
		traj_layer.set_air_action_markers(dec.acting_side(), dec.launch_hex,
			dec.target_hex)
		await get_tree().create_timer(0.55).timeout
	var res := engine.resolve(dec, state)
	var label := String(engine.action(key).get("label", key))
	if not res["ok"]:
		_msg("Solitario AI - %s: %s" % [label, String(res["error"])])
		if key == "AIR_STRIKE":
			traj_layer.clear_air_action_markers()
		return "%s non eseguito: %s" % [label, String(res["error"])]
	_msg("Solitario AI - %s -> %s" % [label, engine.describe(res)])
	if _action_canceled_by_interruption(res):
		_msg("Solitario AI: azione annullata da Interruzione.")
		log.record("Solitario AI: %s annullata" % label)
		state.changed.emit()
		await _handle_interruption_cancel(res, dec)
		if key == "AIR_STRIKE":
			traj_layer.clear_air_action_markers()
		if _solo_is_imaginary_turn():
			_queue_next_solo_action("dopo l'Interruzione")
		return "%s di %s contro %s annullato da Interruzione." % [label,
			actor_name, target.display_name()]
	var pending_battle := Results.Battle.NONE
	var initiative_changes := false
	var applied_texts: Array[String] = []
	for code_v: Variant in res["results"] as Array:
		var code := String(code_v)
		var applied := Results.apply(code, active, target, dec.target_hex, state,
			Callable(), -1,
			await _inactive_removal_choice(code, target, dec.target_hex))
		_msg("    %s" % applied["text"])
		applied_texts.append(String(applied["text"]))
		if bool(applied.get("initiative_changes", false)):
			initiative_changes = true
		if applied["battle"] != Results.Battle.NONE:
			pending_battle = applied["battle"]
	_report_eliminated_forces("Solitario AI - %s" % label)
	# "After the attack ... the Submarine marker is removed from play" (N3
	# p.26). Dopo l'applicazione dei risultati, non prima.
	_remove_stealth_after_attack(decision, dec)
	log.record("Solitario AI: %s" % label)
	state.changed.emit()
	var late_event := SoloSequence.late_event_for_action(key)
	if late_event != "":
		_solo_maybe_go_late(late_event, "il bot ha eseguito %s" % label)
	if pending_battle != Results.Battle.NONE \
			and not await _prepare_solo_battle(active, target):
		pending_battle = Results.Battle.NONE
	if pending_battle != Results.Battle.NONE:
		_solo_maybe_go_late("battle", "un risultato del bot ha aperto una Battaglia")
		if key == "AIR_STRIKE":
			traj_layer.clear_air_action_markers()
		_battle_post_time_lapse.clear()
		_queue_supports_for_time_lapse(dec)
		_open_battle(pending_battle, active, target, dec.target_hex)
	else:
		if bool(engine.action(key).get("causes_time_lapse", false)):
			# Con un attaccante Furtivo non c'e' nessuna Traiettoria designata da
			# accorciare, e `active` nullo fa uscire subito la funzione.
			await _solo_time_lapse(active,
				decision.get("time_lapse_goal", dec.target_hex),
				dec.launch_hex if key == "AIR_STRIKE" else Vector2i.MAX,
				bool(decision.get("time_lapse_prefer_near", false)))
			await _time_lapse_supports(dec)
		if key == "AIR_STRIKE":
			traj_layer.clear_air_action_markers()
		match SoloSequence.after_action(key, initiative_changes):
			SoloSequence.AfterAction.CHANGE:
				# RB p.53: qui l'Iniziativa CAMBIA, non si Cerca. Questo ramo
				# mancava del tutto nel percorso del bot: il risultato Mancato
				# con Informazioni faceva tirare per Cercarla, e il Conto
				# dell'Iniziativa si comportava in modo diverso da quello del
				# percorso del giocatore, che la regola la applicava.
				if _change_initiative_to(1 - dec.acting_side()) \
						and _solo_is_imaginary_turn():
					_queue_next_solo_action("l'Iniziativa e' cambiata")
			SoloSequence.AfterAction.OFFER_STEAL:
				if not await _offer_steal_initiative("Ricerca Navale del bot"):
					_queue_next_solo_action("il bot mantiene l'Iniziativa")
			_:
				var changed: bool = await _seek_initiative()
				if not changed and _solo_is_imaginary_turn():
					_queue_next_solo_action("il bot vince la ricerca dell'Iniziativa")
	var outcome := "; ".join(applied_texts)
	if pending_battle != Results.Battle.NONE:
		outcome = "apre una Battaglia" if outcome == "" else outcome + "; apre una Battaglia"
	if outcome == "":
		outcome = engine.describe(res)
	return "%s con %s contro %s. Esito: %s" % [label,
		actor_name, target.display_name(), outcome]


func _queue_next_solo_action(reason: String) -> void:
	# Alcune procedure concludono lo scenario e, nello stesso frame, tentano di
	# accodare il tiro successivo. La fine va applicata qui, prima del deferred:
	# aspettare il refresh lascia partire un'intera azione oltre la fine.
	if SoloAI.enforce_scenario_end(state):
		_msg("Solitario - FINE SCENARIO: %s" % state.solo_end_reason)
		return
	if state.solo_ended:
		return
	if _solo_is_imaginary_turn():
		call_deferred("_kick_solo_opponent_turn", reason)


## Lo Scorrere del Tempo del bot usa una scelta deterministica: rimuove dal
## capo piu' lontano dall'obiettivo dichiarato dalla procedura. Se la TF
## diventa Stazione, sceglie fra gli esagoni liberati quello piu' vicino alla
## destinazione. Sono decisioni del bot, quindi non aprono dialoghi umani.
func _solo_time_lapse(tf: TaskForce, goal: Vector2i = Vector2i.MAX,
		protected_hex: Vector2i = Vector2i.MAX,
		prefer_near: bool = false) -> void:
	if tf == null or tf.trajectory.is_station():
		return
	# Nel caso misto della Linea Artica il bot usa la Tabella: e' una policy
	# (la regola lascia la scelta), la stessa del SoloRunner.
	var amount := TimeLapse.required_removal_for(tf, state)
	var opts := TimeLapse.removal_options(tf.trajectory, tf.speed, amount,
		protected_hex)
	if opts.is_empty():
		_msg("Solitario AI - Scorrere del Tempo: nessuna rimozione legale.")
		return
	# La preferenza stampata dalla procedura sta in `SoloSequence`: e' una
	# regola, e qui ne serve la stessa lettura del ciclo headless.
	var chosen: Dictionary = opts[SoloSequence.time_lapse_preference(
		opts, tf.trajectory, goal, prefer_near)]
	var freed := TimeLapse.apply(tf.trajectory, chosen)
	var station_note := ""
	if tf.trajectory.length() == 0 and not freed.is_empty():
		var station := freed[0]
		if protected_hex != Vector2i.MAX and freed.has(protected_hex):
			station = protected_hex
		elif goal != Vector2i.MAX:
			for h in freed:
				if Hex.distance(h, goal) < Hex.distance(station, goal):
					station = h
		tf.trajectory.become_station(station)
		station_note = "; Stazione in %s" % str(station)
	_msg("Solitario AI - Scorrere del Tempo: %s rimuove %s%s."
		% [tf.display_name(), String(chosen["label"]), station_note])
	state.changed.emit()


func _solo_roll_any_table() -> void:
	var keys: Array[String] = []
	var opts: Array = []
	for k_v: Variant in solo.tables.keys():
		var k := String(k_v)
		var t: SoloTable = solo.table(k)
		keys.append(k)
		opts.append({"label": t.title if t.title != "" else k,
			"detail": k})
	var i: int = await Choice.ask(self, "Tabella solitario",
		"Quale tabella vuoi leggere?", opts)
	if i < 0:
		return
	var t: SoloTable = solo.table(keys[i])
	var selector := _solo_selector_for(keys[i])
	if t.rows.size() > 1 and not keys[i].begins_with("actions"):
		var rows: Array = []
		for r in t.rows:
			rows.append({"label": String(r["label"]), "detail": ""})
		var j: int = await Choice.ask(self, "Riga della tabella",
			"Per questa tabella scegli la riga stampata applicabile.", rows)
		if j < 0:
			return
		selector = int((t.rows[j] as Dictionary)["min"])
	var mods := await _solo_modifiers(t)
	var result := t.roll_and_read(state.rng, selector, mods)
	state.set_modifier_track(_solo_imaginary_side(), int(result.get("modifier", 0)))
	_msg("Solitario - %s" % (t.title if t.title != "" else keys[i]))
	for line in SoloTable.describe(result).split("\n"):
		_msg("  " + line)
	log.record("Solitario: %s" % String(result.get("code", "")))
	if ["actions", "actions_early", "actions_late", "british_actions"].has(keys[i]):
		await _apply_solo_ai_result(result)
	else:
		await _apply_solo_table_result(keys[i], result, selected_tf)
	state.changed.emit()


func _solo_identify_detail() -> String:
	if selected_tf == null:
		return "nessuna TF selezionata"
	if not selected_tf.unidentified:
		return "%s e' gia' identificata" % selected_tf.display_name()
	return selected_tf.display_name()


func _solo_identify_selected() -> void:
	if selected_tf == null:
		_msg("Solitario: nessuna TF selezionata.")
		return
	var result := solo.identify(state.rng, selected_tf)
	_msg("Solitario - Identificare la TF")
	for line in SoloTable.describe(result).split("\n"):
		_msg("  " + line)
	var t := solo.table("identify")
	if t != null and t.note != "":
		_msg("  Nota: %s" % t.note)
	if bool(result.get("ok", false)):
		var applied := await _apply_solo_table_result("identify", result, selected_tf)
		if not bool(applied.get("ok", false)):
			_msg("  Aggiungi le navi indicate manualmente: il motore non sceglie sostituzioni non stampate.")
	log.record("Solitario: identificazione")
	state.changed.emit()


func _apply_solo_table_result(table_id: String, result: Dictionary,
		subject: TaskForce = null) -> Dictionary:
	var imaginary := _solo_imaginary_side()
	var decision := SoloAI.apply_table_result(table_id, result, state, graph, engine,
		_port_control(), imaginary, subject)
	for line_v: Variant in decision.get("log", []):
		var line := String(line_v)
		if line != "":
			_msg("  " + line)
	if bool(decision.get("ok", false)):
		log.record("Solitario AI: %s" % table_id)
		_resync_selection()
		_refresh()
	if String(decision.get("initiative", "")) == "vie":
		if await _seek_initiative():
			await _maybe_run_solo_opponent_turn("Tabella solitario")
	return decision


func _kick_bl1_fueling_check() -> void:
	await _maybe_run_bl1_fueling()


## BL1 p.6: il controllo non e' una scelta del giocatore. Appena le condizioni
## esistono, l'app tira la riga del meteo, applica l'effetto e mostra il luogo.
func _maybe_run_bl1_fueling() -> bool:
	if _bl1_fueling_running or solo == null:
		return false
	var candidates := SoloAI.bl1_fueling_candidates(state)
	if candidates.is_empty():
		return false
	var table := solo.table("fueling")
	if table == null:
		_msg("BL1: manca la Tabella del Rifornimento; controllo non risolto.")
		return false
	_bl1_fueling_running = true
	var resolved := false
	while not candidates.is_empty():
		var tf: TaskForce = candidates[0]
		var h := tf.trajectory.station_hex
		var result := table.roll_and_read(state.rng, state.weather, [])
		state.set_modifier_track(TaskForce.Side.KRIEGSMARINE,
			int(result.get("modifier", 0)))
		_msg("BL1 - Controllo Rifornimento obbligatorio: %s e' una Stazione sul marker RV in %s."
			% [tf.display_name(), str(h)])
		for line in SoloTable.describe(result).split("\n"):
			_msg("  " + line)
		var decision := await _apply_solo_table_result("fueling", result, tf)
		decision["active"] = tf
		decision["target_hex"] = h
		_show_solo_event(result, decision, "RIFORNIMENTO")
		resolved = bool(decision.get("ok", false)) or resolved
		if not bool(decision.get("ok", false)):
			break
		candidates = SoloAI.bl1_fueling_candidates(state)
	_bl1_fueling_running = false
	state.changed.emit()
	return resolved


func _solo_go_late() -> void:
	if state.solo_phase == SoloOpponent.Phase.LATE:
		_msg("Solitario: la tabella Tardi e' gia' attiva.")
		return
	var opts: Array = [
		{"label": "c'e' stata una Battaglia", "detail": ""},
		{"label": "un Convoglio e' stato distrutto", "detail": ""},
		{"label": "qualcuno ha eseguito un Attacco Aereo", "detail": ""},
		{"label": "istruzione dello scenario", "detail": ""},
	]
	var i: int = await Choice.ask(self, "Solitario - tabella Tardi",
		"Il passaggio e' permanente e finisce nel salvataggio.", opts)
	if i < 0:
		return
	state.solo_phase = SoloOpponent.Phase.LATE
	state.solo_phase_reason = String(opts[i]["label"])
	solo.set_phase(state.solo_phase, state.solo_phase_reason)
	_msg("Solitario: passa a Tardi (%s)." % state.solo_phase_reason)
	log.record("Solitario: Tardi")
	state.changed.emit()


func _solo_create_unidentified_tf() -> void:
	var side := await _pick_side("Solitario - parte della nuova TF")
	if side < 0:
		return
	var port := await _pick_port("Solitario - porto iniziale")
	if port.is_empty():
		return
	var h := graph.port_hex(port)
	if h == Vector2i.MAX:
		_msg("Solitario: porto non calibrato sulla mappa: %s" % port)
		return
	var tf := TaskForce.new(0, side)
	tf.unidentified = true
	tf.color = _solo_color_for(side)
	tf.slot = _solo_next_slot(tf.color)
	tf.name = "%s non identificata %d" % [
		"KM" if side == TaskForce.Side.KRIEGSMARINE else "RN", tf.slot]
	tf.trajectory.become_station(h)
	tf.trajectory.station_port = port
	tf.recompute_speed()
	state.add_task_force(tf)
	selected_tf = tf
	traj_layer.selected_tf_id = tf.id
	_msg("Solitario: creata %s in %s (%s)." % [tf.display_name(), port, str(h)])
	log.record("Solitario: nuova TF non identificata")
	state.changed.emit()


func _pick_side(title: String) -> int:
	var i: int = await Choice.ask(self, title, "Scegli la parte.",
		[{"label": "Kriegsmarine", "detail": ""},
			{"label": "Royal Navy", "detail": ""}])
	return i if i >= 0 else -1


func _pick_port(title: String) -> String:
	var names: Array[String] = []
	for k_v: Variant in graph.ports.keys():
		names.append(String(k_v))
	names.sort()
	var opts: Array = []
	for p in names:
		var h := graph.port_hex(p)
		opts.append({"label": p, "detail": str(h)})
	var i: int = await Choice.ask(self, title, "Scegli un porto gia' calibrato sulla mappa.", opts)
	return names[i] if i >= 0 else ""


func _solo_color_for(side: int) -> String:
	return "GE" if side == TaskForce.Side.KRIEGSMARINE else "Brown"


func _solo_next_slot(color: String) -> int:
	var slot := 0
	for tf in state.task_forces:
		if tf.color == color:
			slot = maxi(slot, tf.slot + 1)
	return slot


## Dispersione di un Convoglio (RB p.11). Non e' un'azione: e' una scelta che
## il proprietario fa quando ha l'Iniziativa, e non si puo' disfare.
func _do_disperse() -> void:
	if scenario == null:
		return
	var allowed := scenario.convoy_dispersal_allowed()
	var pool: Array[Ship] = []
	for tf in state.forces_of(state.initiative):
		for c in Convoy.convoys_in(tf):
			if not c.dispersed:
				pool.append(c)
	if pool.is_empty():
		_msg("Dispersione: nessun Convoglio da disperdere fra le Task Force "
			+ "di chi ha l'Iniziativa.")
		return
	if not allowed:
		_msg("Dispersione: le istruzioni di questo scenario non la "
			+ "consentono (o non sono ancora trascritte).")
		return
	var opts: Array = []
	for c in pool:
		opts.append({"label": c.name,
			"detail": "da disperso incassa un solo Colpo per attacco, "
				+ "ma vale un punto in meno se arriva"})
	opts.append({"label": "Annulla", "detail": ""})
	var i: int = await Choice.ask(self, "Disperdere un Convoglio",
		"La scelta non si puo' disfare: un Convoglio disperso resta disperso "
		+ "per tutto lo scenario.", opts)
	if i < 0 or i >= pool.size():
		return
	_report(Convoy.disperse(pool[i], allowed))


## Riorganizzazione (RB p.37). Con una sola dichiarazione si possono fare piu'
## cose, quindi il menu resta aperto finche' il giocatore non chiude - o finche'
## un tentativo di Rinforzo fallisce, che chiude l'azione e passa l'Iniziativa.
func _do_reorganize() -> void:
	while true:
		var opts: Array = [
			{"label": "Dividere una Task Force",
				"detail": Reorganize.split_refusal(state, selected_tf)},
			{"label": "Unire due Task Force",
				"detail": "servono due Stazioni nello stesso esagono"},
			{"label": "Tentativo di Rinforzo",
				"detail": "2d6, riesce con 7 o piu'; se fallisce l'Iniziativa passa"},
			{"label": "Chiudi la Riorganizzazione", "detail": ""},
		]
		var i: int = await Choice.ask(self, "Riorganizzazione - %s"
			% selected_tf.display_name(),
			"Caselle libere: [b]%d[/b] su %d." % [
				Reorganize.free_slots(state, selected_tf.side),
				Reorganize.max_task_forces(selected_tf.side)], opts)
		match i:
			0:
				await _reorg_split()
			1:
				await _reorg_merge()
			2:
				if await _reorg_reinforce():
					return       # fallito: l'azione finisce qui
			_:
				_msg("Riorganizzazione conclusa.")
				return
		_refresh()


func _reorg_split() -> void:
	var why := Reorganize.split_refusal(state, selected_tf)
	if why != "":
		_msg("Dividere: %s" % why)
		return
	# si sceglie una nave alla volta: e' il gesto del gioco da tavolo, dove le
	# pedine si spostano una per una da una casella all'altra
	var moving: Array[Ship] = []
	while true:
		var opts: Array = []
		var pool: Array[Ship] = []
		for s in selected_tf.ships:
			if not moving.has(s):
				pool.append(s)
				opts.append({"label": s.display(), "detail": ""})
		opts.append({"label": "Fatto (%d navi scelte)" % moving.size(),
			"detail": "almeno una nave deve restare in ciascuna Task Force"})
		var i: int = await Choice.ask(self, "Dividere - quali navi partono?",
			"Scelte finora: %s" % ("nessuna" if moving.is_empty()
				else ", ".join(_ship_names(moving))), opts)
		if i < 0 or i >= pool.size():
			break
		moving.append(pool[i])
	if moving.is_empty():
		_msg("Dividere annullato.")
		return

	var contact_to_new := false
	if selected_tf.trajectory.station_contact:
		contact_to_new = 1 == await Choice.ask(self, "Segnalino Contatto",
			"Dividere non genera nuovi segnalini: il Contatto resta a una "
			+ "sola delle due Task Force.",
			[{"label": "Resta a %s" % selected_tf.display_name(), "detail": ""},
				{"label": "Passa alla nuova Task Force", "detail": ""}])
	var evasive_to_new := false
	if selected_tf.evasive:
		evasive_to_new = 1 == await Choice.ask(self, "Manovre Evasive",
			"Anche le Manovre Evasive vanno a una sola delle due.",
			[{"label": "Restano a %s" % selected_tf.display_name(), "detail": ""},
				{"label": "Passano alla nuova", "detail": ""}])

	var r := Reorganize.split(state, selected_tf, moving, contact_to_new,
		evasive_to_new)
	_report(r)


func _reorg_merge() -> void:
	var here := selected_tf.trajectory
	if not here.is_station():
		_msg("Unire: %s e' una Traiettoria, non una Stazione." % selected_tf.display_name())
		return
	var others: Array[TaskForce] = []
	for tf in state.forces_of(selected_tf.side):
		if tf != selected_tf and Reorganize.merge_refusal(selected_tf, tf) == "":
			others.append(tf)
	if others.is_empty():
		_msg("Unire: nessun'altra Stazione in %s." % str(here.station_hex))
		return
	var other := await _pick_tf(others, "Unire - quale Task Force assorbire?",
		"Le sue navi passano a %s e la sua pedina torna disponibile."
			% selected_tf.display_name(), true)
	if other == null:
		return
	_report(Reorganize.merge(selected_tf, other))


## Ritorna true se il tentativo e' fallito e l'azione deve chiudersi.
func _reorg_reinforce() -> bool:
	var groups: Array = []
	var keys: Array[String] = []
	var mine := "KM" if selected_tf.side == TaskForce.Side.KRIEGSMARINE else "RN"
	for k_v: Variant in scenario.reinforcements.keys():
		var k := String(k_v)
		if not k.begins_with(mine):
			continue
		var ships: Array = scenario.reinforcements[k_v]
		if ships.is_empty():
			continue
		keys.append(k)
		var detail := ", ".join(ships)
		var optional := scenario.optional_groups()
		if optional.has(k):
			detail += " - solo con la %s" % String(optional[k])
		var costs := scenario.reinforcement_costs()
		if costs.has(k):
			var cost: Dictionary = costs[k]
			detail += " - costa: %s VP alla %s" % [
				str(float(cost.get("points", 0))).trim_suffix(".0"),
				"Royal Navy" if String(cost.get("side", "")) == "ROYAL_NAVY"
					else "Kriegsmarine"]
		groups.append({"label": k, "detail": detail})
	if groups.is_empty():
		_msg("Rinforzi: nessun Gruppo disponibile per questa parte.")
		return false
	groups.append({"label": "Annulla", "detail": ""})
	var i: int = await Choice.ask(self, "Tentativo di Rinforzo",
		"2d6: con [b]7 o piu'[/b] le navi entrano in gioco. Se fallisce, una "
		+ "Task Force effettua lo Scorrere del Tempo e l'Iniziativa passa.",
		groups)
	if i < 0 or i >= keys.size():
		return false

	var port := _reinforcement_port(keys[i])
	# Una forza U-Boat non entra in un porto: va nella Casella U-Boat.
	if port == Vector2i.MAX \
			and not Reorganize.is_uboat_group(scenario.reinforcements[keys[i]]):
		_msg("Rinforzi %s: il porto di questo Gruppo non e' trascritto. "
			% keys[i] + "E' stampato sulla mappa dello scenario nel "
			+ "fascicolo; va aggiunto a core/data/victory/. Meglio non "
			+ "farlo entrare che farlo entrare nel porto sbagliato.")
		return false
	var r := Reorganize.attempt_reinforcement(state, selected_tf.side, port,
		scenario.reinforcements[keys[i]], keys[i])
	_report(r)
	if not r["ok"]:
		return false
	if bool(r["initiative_passes"]):
		await _do_time_lapse()
		if _report_initiative(Initiative.pass_to_inactive(state)):
			await _maybe_run_solo_opponent_turn("Rinforzi falliti")
		return true
	if bool(r["success"]):
		for line in Reorganize.apply_group_entry(state, scenario, keys[i],
				r.get("tf", null)):
			_msg(line)
		scenario.reinforcements[keys[i]] = []
	return false


## Il porto di un Gruppo di Rinforzi. Il nome del gruppo non lo dice ("KM
## Reinforcement A"), quindi si guarda dove sta la Casella sul Display: e' il
## porto in cui il Gruppo e' stampato.
func _reinforcement_port(group: String) -> Vector2i:
	var meta: Dictionary = scenario.reinforcement_ports()
	if meta.has(group):
		return graph.port_hex(String(meta[group]))
	return Vector2i.MAX


func _ship_names(ships: Array[Ship]) -> Array[String]:
	var out: Array[String] = []
	for s in ships:
		out.append(s.name)
	return out


func _report(r: Dictionary) -> void:
	if not bool(r.get("ok", false)):
		_msg(String(r.get("error", "operazione non riuscita")))
		return
	for l_v: Variant in r.get("log", []):
		_msg(String(l_v))
	_resync_selection()
	_refresh()


## Le quattro coppie Presto/Tardi non hanno lo stesso innesco. Questi sono gli
## eventi stampati in AC Solo scenarios 2022 pp.10, 13, 18 e 22.
func _solo_maybe_go_late(event: String, reason: String) -> bool:
	if solo == null or state.solo_phase == SoloOpponent.Phase.LATE:
		return false
	if not solo.goes_late_after(event):
		return false
	state.solo_phase = SoloOpponent.Phase.LATE
	state.solo_phase_reason = reason
	solo.set_phase(state.solo_phase, state.solo_phase_reason)
	_msg("Solitario: passa automaticamente alla tabella Tardi: %s." % reason)
	state.changed.emit()
	return true


func _bl2_neutral_incident_required(action_key: String, active: TaskForce,
		target_hex: Vector2i) -> bool:
	if scenario == null or scenario.id != "BL2 Contain and Destroy" \
			or active == null or active.side != TaskForce.Side.ROYAL_NAVY \
			or not ["ENGAGE", "AIR_STRIKE"].has(action_key):
		return false
	return SoloAI.bl2_is_neutral_water(scenario.rules(), target_hex)


func _maybe_bl2_neutral_incident(action_key: String, active: TaskForce,
		target_hex: Vector2i) -> void:
	if _bl2_neutral_incident_required(action_key, active, target_hex):
		await _roll_bl2_international_incident()


## BL2 p.11: si tira dopo aver risolto Ingaggiare/Battaglia o Attacco Aereo.
func _roll_bl2_international_incident() -> void:
	if solo == null or not solo.has("incident"):
		_msg("BL2: Incidente Internazionale richiesto, ma tabella non disponibile.")
		return
	var table: SoloTable = solo.table("incident")
	var result := table.roll_and_read(state.rng, 0)
	_msg("Solitario - Incidente Internazionale nelle Acque Neutrali")
	for line in SoloTable.describe(result).split("\n"):
		_msg("  " + line)
	await _apply_solo_table_result("incident", result)
	log.record("BL2: Incidente Internazionale")


## Segnalazione (RB p.39): una Traiettoria nemica con un segnalino Informazioni
## collassa in una Stazione.
func _do_signal() -> void:
	if selected_tf == null:
		return
	var active := selected_tf
	var cands := SignalAction.candidates(state, selected_tf.side)
	if cands.is_empty():
		_msg("Segnalazione: nessuna Traiettoria avversaria ha un segnalino "
			+ "Informazioni. Senza, non c'e' niente da segnalare.")
		return
	var target := await _pick_tf(cands, "Segnalazione - quale Task Force?",
		"Solo le Traiettorie con almeno un segnalino Informazioni.", false)
	if target == null:
		return

	var hexes := SignalAction.target_hexes(target)
	var at := hexes[0]
	if hexes.size() > 1:
		var opts: Array = []
		for h in hexes:
			opts.append({"label": str(h),
				"detail": "la Stazione finisce qui, il resto della Traiettoria sparisce"})
		var i: int = await Choice.ask(self, "Segnalazione - quale segnalino?",
			"Il bersaglio ha piu' di un segnalino Informazioni.", opts)
		if i < 0:
			return
		at = hexes[i]
	_report(SignalAction.resolve(target, at))
	if active != null and state.task_force(active.id) != null \
			and not active.trajectory.is_station() and active.trajectory.occupies(at):
		var opts2: Array = [
			{"label": "Scorrere del Tempo", "detail": "la TF Attiva e' nell'esagono segnalato"},
			{"label": "No", "detail": "non effettua Scorrere del Tempo adesso"},
		]
		var j: int = await Choice.ask(self, "Segnalazione - TF Attiva",
			"La TF Attiva si trova nell'esagono bersaglio: puo' effettuare Scorrere del Tempo.",
			opts2)
		if j == 0:
			await _do_time_lapse_for(active)
	if await _offer_steal_initiative("Segnalazione"):
		await _maybe_run_solo_opponent_turn("Segnalazione")


## Completamento (RB p.29): le navi entrano in porto e lasciano il gioco.
## Se la Task Force tocca piu' di un porto amico, la scelta e' del giocatore.
## Sbarco in Norvegia, se lo scenario e la posizione lo permettono. Ritorna vero
## se ha gestito l'azione: il chiamante allora non prova il Completamento in
## porto.
##
## L'offerta e' esplicita e si puo' rifiutare, perche' le due azioni portano a
## esiti diversi e la scelta e' del giocatore: sbarcare tiene la Task Force in
## gioco, entrare in porto la toglie.
func _try_norway_completion() -> bool:
	if selected_tf == null or not scenario.id.begins_with("N"):
		return false
	var h := selected_tf.trajectory.station_hex if selected_tf.trajectory.is_station() \
		else Vector2i.MAX
	if h == Vector2i.MAX:
		return false
	if not Norway.can_complete(graph, selected_tf, h):
		return false
	var targets: Array = scenario.mines_targets()
	var lays_mines := not targets.is_empty() \
		and Stealth.can_lay_mines(state, targets, selected_tf, h)
	var detail := "La Task Force resta in gioco e fa Scorrere del Tempo."
	if lays_mines:
		detail += " Posa anche le Mine in questo esagono."
	var pick: int = await Choice.ask(self, "Completamento in Norvegia",
		"%s puo' sbarcare qui invece di entrare in porto. %s"
			% [selected_tf.display_name(), detail],
		[{"label": "Sbarca in Norvegia", "detail": detail},
			{"label": "No, cerca un porto",
				"detail": "Completamento normale: la Task Force esce di scena."}])
	if pick != 0:
		return false

	var acting := selected_tf
	if await _offer_steal_initiative("Completamento in Norvegia"):
		_msg("Sbarco impedito: l'Inattivo ha preso l'Iniziativa.")
		await _do_time_lapse_for(acting)
		await _maybe_run_solo_opponent_turn("Sbarco impedito")
		return true

	var done := Norway.complete(state, graph, acting, h, false)
	for line_v: Variant in done.get("log", []):
		_msg(String(line_v))
	if not bool(done.get("ok", false)):
		return true
	if lays_mines:
		var mines := Stealth.lay_mines(state, targets, acting, h)
		for line_v: Variant in mines.get("log", []):
			_msg(String(line_v))
	if bool(done.get("check_reaction", false)):
		var reaction := Norway.roll_reaction(state, graph, state.rng, scenario.id,
			acting, h)
		if bool(reaction.get("ok", false)):
			for line_v: Variant in reaction.get("log", []):
				_msg(String(line_v))
			var applied := Norway.apply_reaction(state, reaction, acting,
				graph, scenario.id, h)
			for line_v: Variant in applied.get("log", []):
				_msg(String(line_v))
			if int(applied.get("initiative_to", -1)) >= 0:
				state.initiative = int(applied["initiative_to"])
				_msg("L'Iniziativa passa a %s." % Initiative.side_name(state.initiative))
		else:
			_msg("Reazione Norvegese non tirata: %s" % String(reaction.get("reason", "")))
	if bool(done.get("time_lapse", false)):
		await _do_time_lapse_for(acting)
	_refresh()
	await _maybe_run_solo_opponent_turn("Sbarco in Norvegia")
	return true


func _do_completion() -> void:
	# Negli scenari 'N' un Completamento puo' essere uno SBARCO IN NORVEGIA, che
	# e' un'altra cosa: serve un Convoglio o uno Squadrone DD, la Task Force NON
	# esce di scena, e dopo si tira la Reazione Norvegese (fascicolo p.16).
	if await _try_norway_completion():
		return
	var opts := Completion.port_options(selected_tf, graph, _port_control())
	if opts.is_empty():
		_msg("Completamento: nessun porto amico raggiunto")
		return

	var completing_tf := selected_tf
	if await _offer_steal_initiative("Completamento"):
		_msg("Completamento fallito: l'Inattivo ha preso l'Iniziativa.")
		await _do_time_lapse_for(completing_tf)
		await _maybe_run_solo_opponent_turn("Completamento impedito")
		return

	var chosen: Dictionary = opts[0]
	if opts.size() > 1:
		var choices: Array = []
		for o in opts:
			choices.append({"label": String(o["name"]),
				"detail": "in %s" % String(o["country"])})
		var i: int = await Choice.ask(self, "Completamento - %s"
			% selected_tf.display_name(),
			"La Task Force tocca piu' di un porto amico. In quale entra?",
			choices)
		if i < 0:
			_msg("Completamento annullato")
			return
		chosen = opts[i]

	var ships := selected_tf.ships.size()
	var res := Completion.resolve(selected_tf, chosen, vp_tracker)
	if not res["ok"]:
		_msg("Completamento: %s" % String(res["error"]))
		return
	for line_v: Variant in res["log"]:
		_msg(String(line_v))
	_msg("%d navi in porto a %s." % [ships, String(chosen["name"])])
	_show_completed_notice(selected_tf, res)
	# Completion cambia la TF in un record storico fuori mappa. Senza questo
	# segnale il renderer conservava la linea gia' disegnata fino alla mossa
	# successiva, anche se il core l'aveva correttamente marcata completed.
	state.changed.emit()
	_select_first_initiative_force()
	_refresh()


## Passare (RB p.35): si designa una propria Traiettoria che effettua lo
## Scorrere del Tempo, poi l'Iniziativa passa all'avversario e il conteggio
## torna a zero. E' l'unica azione che si dichiara per cedere il turno.
func _do_pass() -> void:
	var pass_all_name := LeaderRules.pass_all_commander(state, state.initiative)
	var pass_all := false
	if pass_all_name != "":
		var options: Array = [
			{"label": "Passare con %s" % selected_tf.display_name(),
				"detail": "Scorrere del Tempo solo per la TF selezionata"},
			{"label": "Passare Tutto - %s" % pass_all_name,
				"detail": "Tutte le TF effettuano Scorrere del Tempo; restano %d utilizzi"
					% LeaderRules.uses_left(state, pass_all_name)},
		]
		var choice: int = await Choice.ask(self, "Passare",
			"Scegli nel pannello come usare l'azione.", options)
		if choice < 0:
			_msg("Passare annullato.")
			return
		pass_all = choice == 1
	if pass_all:
		for tf in state.forces_of(state.initiative):
			if not tf.trajectory.is_station():
				await _do_time_lapse_for(tf, false)
			else:
				_msg("Passare Tutto: %s e' gia' una Stazione." % tf.display_name())
		LeaderRules.spend(state, pass_all_name)
		_msg("%s usa Passare Tutto; utilizzi rimasti: %d."
			% [pass_all_name, LeaderRules.uses_left(state, pass_all_name)])
	else:
		# RB p.35: chi passa "deve anche designare una delle sue Traiettorie
		# perche' effettui lo Scorrere del Tempo". Con una Stazione
		# selezionata si passava senza accorciare niente, anche avendo altre
		# rotte in mare: un Passare gratuito che la regola non concede.
		var mover := selected_tf
		if mover.trajectory.is_station():
			var routes: Array[TaskForce] = []
			for tf in _controllable_forces(state.forces_of(state.initiative)):
				if not tf.trajectory.is_station():
					routes.append(tf)
			if not routes.is_empty():
				mover = await _pick_tf(routes, "Passare",
					"Chi passa deve designare una delle proprie Traiettorie "
					+ "per lo Scorrere del Tempo (RB p.35).", false)
				if mover == null:
					_msg("Passare annullato.")
					return
				selected_tf = mover
				traj_layer.selected_tf_id = mover.id
		if not mover.trajectory.is_station():
			await _do_time_lapse(false)
		else:
			_msg("Nessuna Traiettoria in gioco: Passare senza Scorrere del Tempo.")
	if _report_initiative(Initiative.pass_to_inactive(state)):
		await _maybe_run_solo_opponent_turn("Passare")
	_refresh()


func _do_time_lapse(allow_bl1_fueling: bool = true,
		protected_hex: Vector2i = Vector2i.MAX) -> void:
	if selected_tf == null:
		return
	if not _can_control_tf(selected_tf):
		_msg("Scorrere del Tempo: questa Task Force appartiene all'avversario immaginario.")
		return
	var traj := selected_tf.trajectory
	if traj.is_station():
		_msg("%s e' gia' una Stazione" % selected_tf.display_name())
		return
	var prefer_die := false
	if TimeLapse.arctic_choice(selected_tf, state):
		var pick: int = await Choice.ask(self, "Scorrere del Tempo - Linea Artica",
			"Alcuni segmenti di %s sono sulla Linea Artica: col Meteo Buono "
			% selected_tf.display_name()
			+ "puoi usare la Tabella oppure tirare un dado (RB p.20).", [
			{"label": "Usa la Tabella: %d segmenti"
				% TimeLapse.GOOD_REMOVAL[selected_tf.speed], "detail": ""},
			{"label": "Tira 1d6", "detail": "come col Meteo Avverso"}], false)
		prefer_die = pick == 1
	var amount := TimeLapse.required_removal_for(selected_tf, state, prefer_die)
	var opts := TimeLapse.removal_options(traj, selected_tf.speed, amount,
		protected_hex)
	if opts.is_empty():
		_msg("nessuna rimozione legale")
		return

	# RB p.19-20: la scelta e' del proprietario della Traiettoria, e conta:
	# invocare il Limite di Informazioni toglie un segnalino ma rimuove meno
	# segmenti. La decide il giocatore, non il codice.
	var chosen := await _pick_time_lapse_option(traj, opts, amount)
	if chosen.is_empty():
		_msg("Scorrere del Tempo annullato")
		return

	var freed := TimeLapse.apply(traj, chosen)
	var note := ""
	if traj.length() == 0 and not freed.is_empty():
		# RB p.14: la Stazione va in UNO QUALSIASI degli esagoni appena liberati
		var hex_choice := freed[0]
		if protected_hex != Vector2i.MAX and freed.has(protected_hex):
			hex_choice = protected_hex
			_msg("Attacco Aereo: la Stazione resta nel Punto di Lancio %s."
				% str(protected_hex))
		elif freed.size() > 1:
			var picked := await _pick_hex_on_map(freed,
				"Dove poni la Stazione? Clicca uno degli esagoni evidenziati.")
			if picked == Vector2i.MAX:
				_msg("Scelta annullata: Stazione nel primo esagono liberato.")
			else:
				hex_choice = picked
		traj.become_station(hex_choice)
		note = " -> diventa Stazione in %s" % str(hex_choice)
	_msg("Scorrere del Tempo (%s, meteo %s): richiesti %d, %s%s"
		% [TimeLapse.speed_label(selected_tf.speed),
			"cattivo" if state.weather == 1 else "buono",
			amount, chosen["label"], note])
	log.record("Scorrere del Tempo (%s)" % selected_tf.display_name())
	state.changed.emit()
	_refresh()
	if allow_bl1_fueling:
		await _maybe_run_bl1_fueling()


func _pick_time_lapse_option(traj: Trajectory, options: Array,
		amount: int) -> Dictionary:
	var candidates: Array = options.duplicate()
	var front := 0
	var back := 0
	var selected_marks := {}
	while not candidates.is_empty():
		var exact: Dictionary = {}
		var can_front := false
		var can_back := false
		for option_v: Variant in candidates:
			var option: Dictionary = option_v
			var ends: Array = option["ends"]
			if int(ends[0]) == front and int(ends[1]) == back:
				exact = option
			can_front = can_front or int(ends[0]) > front
			can_back = can_back or int(ends[1]) > back
		if not exact.is_empty() and not can_front and not can_back:
			return exact

		var clickable: Array = []
		var front_hex := Vector2i.MAX
		var back_hex := Vector2i.MAX
		if can_front:
			front_hex = traj.segments[front]["hex"] as Vector2i
			clickable.append(front_hex)
		if can_back:
			back_hex = traj.segments[traj.length() - 1 - back]["hex"] as Vector2i
			if not clickable.has(back_hex):
				clickable.append(back_hex)
		var prompt := ("Scorrere del Tempo: selezionati %d segmenti. "
			+ "Clicca un segmento terminale evidenziato; la scelta termina "
			+ "automaticamente quando la rimozione e' completa (richiesti %d).") \
			% [front + back, amount]
		var picked := await _pick_hex_on_map(clickable, prompt, selected_marks)
		if picked == Vector2i.MAX:
			return {}
		selected_marks[picked] = Color(1.0, 0.48, 0.16, 0.58)
		if picked == front_hex:
			front += 1
		elif picked == back_hex:
			back += 1
		var remaining: Array = []
		for option_v2: Variant in candidates:
			var ends2: Array = (option_v2 as Dictionary)["ends"]
			if int(ends2[0]) >= front and int(ends2[1]) >= back:
				remaining.append(option_v2)
		candidates = remaining
	return {}


func _pick_hex_on_map(hexes: Array, prompt: String,
		extra_highlights: Dictionary = {}) -> Vector2i:
	var highlights := {}
	for h_v: Variant in hexes:
		var h: Vector2i = h_v
		highlights[h] = Color(0.2, 0.95, 0.45, 0.36)
	_hex_choice_options = highlights.duplicate()
	for h_v: Variant in extra_highlights:
		highlights[h_v] = extra_highlights[h_v]
	_hex_choice_active = true
	_hex_choice_prompt = prompt
	board.set_highlight(highlights)
	_msg(prompt)
	_refresh()
	var picked: Vector2i = await _hex_choice_made
	_hex_choice_active = false
	_hex_choice_options.clear()
	_hex_choice_prompt = ""
	board.set_highlight({})
	_refresh()
	return picked


## Scelta della nave bersaglio quando una regola la lascia al giocatore.
## Passata a Results.apply come Callable: il core non sa che esiste una UI.
func _ship_chooser(candidates: Array, reason: String) -> Variant:
	# le scelte non-nave (quale troncone eliminare) passano un elenco vuoto
	if candidates.is_empty():
		return null
	var options: Array = []
	for c_v: Variant in candidates:
		var sh: Ship = c_v
		options.append({"label": sh.display(),
			"detail": "Difesa %d, Colpi %d, %s" % [
				sh.defense_damaged if sh.damaged else sh.defense, sh.hits,
				TimeLapse.speed_label(sh.current_speed())]})
	var i: int = await Choice.ask(self, "Scegli la nave", reason, options, false)
	return candidates[i] if i >= 0 else candidates[0]


# ------------------------------------------------------------------- editor --

func _editor_click(h: Vector2i, shift: bool) -> void:
	if shift and edit_anchor != Vector2i.MAX:
		if not Hex.are_adjacent(edit_anchor, h):
			_msg("i due esagoni non sono adiacenti")
			return
		var now := not graph.is_edge_blocked(edit_anchor, h)
		graph.block_edge(edit_anchor, h, now)
		_msg("lato %s-%s: %s" % [str(edit_anchor), str(h),
			"NEGATO ('not adjacent')" if now else "ripristinato"])
		board.queue_redraw()
		return
	edit_anchor = h
	board.selected_hex = h if graph.has_hex(h) else Vector2i.MAX
	board.queue_redraw()
	if graph.has_hex(h):
		_msg("ancora su %s. Shift+clic su un vicino per negare/ripristinare il lato."
			% str(h))
	else:
		_msg("%s non fa parte dell'area di gioco" % str(h))


func _save_graph() -> void:
	var src := FileAccess.open(MapGraph.DATA_PATH, FileAccess.READ)
	if src == null:
		_msg("impossibile rileggere map_graph.json")
		return
	var doc: Dictionary = JSON.parse_string(src.get_as_text())
	src.close()

	var edges: Array = []
	for h_v: Variant in graph.all_hexes():
		var h: Vector2i = h_v
		for d in 6:
			var n := Hex.neighbor(h, d)
			if not graph.has_hex(n):
				continue
			if graph.is_edge_blocked(h, n) and (h.x < n.x or (h.x == n.x and h.y < n.y)):
				edges.append({"aq": h.x, "ar": h.y, "bq": n.x, "br": n.y})
	doc["blocked_edges"] = edges

	var out := FileAccess.open(MapGraph.DATA_PATH, FileAccess.WRITE)
	if out == null:
		_msg("scrittura non riuscita (in un export il filesystem e' di sola lettura)")
		return
	out.store_string(JSON.stringify(doc, " "))
	out.close()
	_msg("map_graph.json salvato: %d lati negati" % edges.size())


# ------------------------------------------------------------------ anteprima --

func _update_preview(h: Vector2i) -> void:
	if mode != Mode.PLAY or selected_tf == null or not _trajectory_action_armed \
			or not graph.has_hex(h):
		traj_layer.clear_preview()
		return
	var traj := selected_tf.trajectory
	var ports := state.port_hexes()
	var err := traj.extend_error(h, active_end, graph, ports, selected_tf.side)
	var other := traj.extend_error(h, 1 - active_end, graph, ports, selected_tf.side)
	if err != "" and other != "":
		traj_layer.clear_preview()
		return
	var e := active_end if err == "" else 1 - active_end
	traj_layer.set_preview([traj.end_hex(e), h] as Array[Vector2i], true)


# ----------------------------------------------------------------------- HUD --

var _lbl_title: Label
var _lbl_info: RichTextLabel
var _lbl_log: RichTextLabel
var _lbl_roster: RichTextLabel
var _tf_panel: PanelContainer
var _tf_info: RichTextLabel
var _tf_ships: HFlowContainer
var _tf_buttons: HFlowContainer
var _tf_row: BoxContainer
var _guide_label: Label
var _guide_buttons: HBoxContainer
var _guide_signature: String = ""
var _map_tools: HBoxContainer
var _menu_panel: PanelContainer
var _menu_shade: Control
var _hint_signature: String = ""
var _pan_candidate := false
var _pan_active := false
var _pan_start := Vector2.ZERO
var _framed_size := Vector2.ZERO
var _autosave_seq: int = -1
var _autosave_at: int = 0
var _log_panel: PanelContainer
var _log_toggle: Button
var _log_scroll: ScrollContainer
var _log_expanded: bool = true
var _log_rendered_message_seq: int = -1
var _tf_card_signature: String = ""
var _tf_panel_tf_id: int = -1

## Pannello "ora tocca a": chi sta agendo, cosa aspetta il gioco, e cosa NON si
## puo' fare con il motivo accanto.
var _lbl_now: RichTextLabel
var _status_choice_box: VBoxContainer
var _status_choice_title: Label
var _status_choice_detail: RichTextLabel
var _status_choice_buttons: FlowContainer
var _status_choice_active: bool = false
var _status_choice_option_count: int = 0
var _solo_event_panel: PanelContainer
var _lbl_solo_event: RichTextLabel
var _solo_event_serial: int = 0
var _help: PanelContainer
var _briefing_panel: PanelContainer
var _lbl_briefing_title: Label
var _lbl_briefing: RichTextLabel
var _bar: ActionBar
var _battle_layer: CanvasLayer
var _battle_view: BattleView


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	layer.layer = 10
	add_child(layer)

	hud = Control.new()
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(hud)

	# Scheda della sola TF selezionata. Viene inserita piu' sotto, a destra del
	# pannello di stato, e sparisce quando si clicca sul mare.
	_tf_panel = PanelContainer.new()
	_tf_panel.custom_minimum_size = Vector2(560, 0)
	_tf_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tf_panel.size_flags_stretch_ratio = 0.75
	_tf_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_tf_panel.add_theme_stylebox_override("panel", _panel_style())
	_tf_panel.visible = false
	# Testo e comandi a sinistra, pedine a destra. Uno sopra l'altro, le
	# pedine coprivano le ultime righe della scheda: restavano 80 px per
	# cinque righe di testo.
	var tf_row := BoxContainer.new()
	_tf_row = tf_row
	tf_row.add_theme_constant_override("separation", 12)
	_tf_panel.add_child(tf_row)
	var tf_col := VBoxContainer.new()
	tf_col.add_theme_constant_override("separation", 6)
	tf_col.custom_minimum_size.x = 300
	tf_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tf_col.size_flags_stretch_ratio = 1.25
	tf_row.add_child(tf_col)
	_tf_info = RichTextLabel.new()
	_tf_info.bbcode_enabled = true
	# NON `fit_content`: cosi' la scheda pretendeva l'altezza del suo testo -
	# 95 px - e attraverso di lei la fascia inferiore pretendeva 246 px anche
	# quando non c'era niente da vedere. Adesso scorre, e l'altezza la decide
	# chi trascina il bordo.
	_tf_info.fit_content = false
	_tf_info.scroll_active = true
	_tf_info.custom_minimum_size = Vector2(0, 48)
	_tf_info.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tf_info.mouse_filter = Control.MOUSE_FILTER_PASS
	UiTheme.style_rich(_tf_info, 16)
	tf_col.add_child(_tf_info)
	_tf_buttons = HFlowContainer.new()
	_tf_buttons.add_theme_constant_override("h_separation", 6)
	_tf_buttons.add_theme_constant_override("v_separation", 6)
	tf_col.add_child(_tf_buttons)
	var ship_scroll := ScrollContainer.new()
	ship_scroll.custom_minimum_size = Vector2(246, 120)
	ship_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ship_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	ship_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	ship_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	ship_scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	tf_row.add_child(ship_scroll)
	_tf_ships = HFlowContainer.new()
	_tf_ships.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tf_ships.add_theme_constant_override("h_separation", 7)
	_tf_ships.add_theme_constant_override("v_separation", 7)
	ship_scroll.add_child(_tf_ships)

	# Il registro occupa una colonna richiudibile a destra. Il pulsante resta
	# sempre disponibile anche quando il testo e' nascosto.
	_log_panel = PanelContainer.new()
	_log_panel.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	_log_panel.offset_right = -MARGIN
	_log_panel.offset_top = MAP_TOP
	_log_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_log_panel.add_theme_stylebox_override("panel", _panel_style())
	hud.add_child(_log_panel)
	var log_col := VBoxContainer.new()
	_log_panel.add_child(log_col)
	var log_header := HBoxContainer.new()
	log_header.add_theme_constant_override("separation", 6)
	log_col.add_child(log_header)
	_log_toggle = Button.new()
	_log_toggle.text = "Registro: nascondi"
	_log_toggle.tooltip_text = "Comprimi il registro degli eventi"
	_log_toggle.focus_mode = Control.FOCUS_NONE
	_log_toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_toggle.pressed.connect(_toggle_log_panel)
	log_header.add_child(_log_toggle)
	var copy_log := Button.new()
	copy_log.text = "Copia"
	copy_log.tooltip_text = "Copia l'intero registro negli appunti"
	copy_log.focus_mode = Control.FOCUS_NONE
	copy_log.pressed.connect(_copy_full_log)
	log_header.add_child(copy_log)
	_log_scroll = ScrollContainer.new()
	_log_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_col.add_child(_log_scroll)
	_lbl_log = RichTextLabel.new()
	_lbl_log.bbcode_enabled = true
	_lbl_log.fit_content = true
	_lbl_log.custom_minimum_size.x = 250
	_lbl_log.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiTheme.style_rich(_lbl_log, 15)
	_lbl_log.selection_enabled = true
	_lbl_log.context_menu_enabled = true
	_lbl_log.mouse_filter = Control.MOUSE_FILTER_STOP
	_lbl_log.meta_clicked.connect(_on_log_meta_clicked)
	_log_scroll.add_child(_lbl_log)

	# Pannello "ora tocca a": prende il posto del vecchio registro in basso.
	#
	# Nasce da una critica precisa all'interfaccia: i motivi per cui un'azione
	# non si puo' dichiarare c'erano gia', ma uno alla volta, nel tooltip di
	# ogni pulsante. Per sapere perche' sei azioni su nove erano spente
	# bisognava passare il mouse su sei pulsanti, uno dopo l'altro. Qui si
	# vedono insieme, RAGGRUPPATE PER MOTIVO: quasi sempre e' un motivo solo che
	# ne blocca quattro, e detto cosi' si capisce cosa fare.
	# BoxContainer e non HBoxContainer: Godot rifiuta di ruotare un
	# HBoxContainer ("Can't change orientation of HBoxContainer"), e questa
	# fascia deve poter passare da affiancata a impilata quando la mappa
	# inserto si prende la sinistra.
	var bottom_row := BoxContainer.new()
	bottom_row.vertical = false
	bottom_row.name = "BottomWorkspace"
	bottom_row.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom_row.offset_right = -MARGIN
	bottom_row.offset_bottom = -MARGIN
	bottom_row.add_theme_constant_override("separation", 8)
	bottom_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(bottom_row)
	_bottom_row = bottom_row
	# Quando il contenuto della fascia cambia altezza (compare o sparisce una
	# scelta) la disposizione va rifatta: prima la rifaceva solo il prossimo
	# aggiornamento, e se non arrivava la fascia restava alta quanto aveva
	# chiesto nel fotogramma sbagliato.
	bottom_row.minimum_size_changed.connect(_queue_layout)

	var nowpanel := PanelContainer.new()
	nowpanel.name = "StatusPanel"
	nowpanel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nowpanel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	nowpanel.mouse_filter = Control.MOUSE_FILTER_STOP
	nowpanel.add_theme_stylebox_override("panel", _panel_style())
	bottom_row.add_child(nowpanel)
	var now_col := VBoxContainer.new()
	now_col.add_theme_constant_override("separation", 6)
	nowpanel.add_child(now_col)
	_lbl_now = RichTextLabel.new()
	_lbl_now.bbcode_enabled = true
	# un punto piu' piccolo del resto: e' un pannello di servizio, non deve
	# rubare l'occhio alla mappa
	UiTheme.style_rich(_lbl_now, 16)
	_lbl_now.scroll_active = true
	_lbl_now.selection_enabled = true
	_lbl_now.context_menu_enabled = true
	_lbl_now.mouse_filter = Control.MOUSE_FILTER_STOP
	_lbl_now.size_flags_vertical = Control.SIZE_EXPAND_FILL
	now_col.add_child(_lbl_now)

	_status_choice_box = VBoxContainer.new()
	_status_choice_box.add_theme_constant_override("separation", 3)
	_status_choice_box.visible = false
	now_col.add_child(_status_choice_box)
	_status_choice_title = Label.new()
	_status_choice_title.add_theme_font_override("font", UiTheme.stretto())
	_status_choice_title.add_theme_color_override("font_color", UiTheme.OTTONE)
	_status_choice_title.add_theme_font_size_override("font_size", 22)
	_status_choice_box.add_child(_status_choice_title)
	_status_choice_detail = RichTextLabel.new()
	_status_choice_detail.bbcode_enabled = true
	_status_choice_detail.fit_content = true
	_status_choice_detail.selection_enabled = true
	_status_choice_detail.context_menu_enabled = true
	_status_choice_detail.custom_minimum_size = Vector2(320, 22)
	_status_choice_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_choice_box.add_child(_status_choice_detail)
	_status_choice_buttons = FlowContainer.new()
	_status_choice_buttons.add_theme_constant_override("h_separation", 6)
	_status_choice_buttons.add_theme_constant_override("v_separation", 4)
	_status_choice_box.add_child(_status_choice_buttons)

	_tf_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tf_panel.name = "TaskForcePanel"
	bottom_row.add_child(_tf_panel)

	# Avviso non modale: porta l'occhio sull'esagono interessato e spiega la
	# catena tabella -> scelta -> effetto senza fermare il turno del bot.
	_solo_event_panel = PanelContainer.new()
	_solo_event_panel.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_solo_event_panel.offset_left = 12
	_solo_event_panel.offset_right = -430
	_solo_event_panel.offset_top = MAP_TOP + 8
	_solo_event_panel.offset_bottom = MAP_TOP + 136
	_solo_event_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_solo_event_panel.add_theme_stylebox_override("panel", _solo_event_style())
	_solo_event_panel.visible = false
	hud.add_child(_solo_event_panel)
	_lbl_solo_event = RichTextLabel.new()
	_lbl_solo_event.bbcode_enabled = true
	_lbl_solo_event.fit_content = false
	_lbl_solo_event.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiTheme.style_rich(_lbl_solo_event, 16)
	_solo_event_panel.add_child(_lbl_solo_event)

	_build_map_tools(hud)
	_build_action_bar(hud)
	_build_guide()
	now_col.add_child(_bar.make_status_row())
	now_col.move_child(now_col.get_child(now_col.get_child_count() - 1), 0)
	_build_grabbers(hud)
	_build_briefing(hud)
	_build_help(hud)
	_build_menu(hud)
	_apply_layout()


## Bordi trascinabili. Sono tre Panel sottili sui tre confini mobili: chi vuole
## piu' mappa restringe il registro, chi legge molto lo allarga.
func _build_grabbers(parent: Control) -> void:
	# LE ANCORE CONTANO, ed e' il difetto che ho pagato qui. Con
	# PRESET_FULL_RECT le ancore sono (0,0,1,1): `offset_left = -410` non vuol
	# dire "410 dal bordo destro", vuol dire x = -410. Cosi' ognuna delle tre
	# maniglie si allargava per meta' finestra sopra la mappa, e siccome sono
	# MOUSE_FILTER_STOP si mangiavano ogni clic: niente selezione delle Task
	# Force, niente zoom, niente trascinamento, e la freccetta di
	# ridimensionamento ovunque. I menu funzionavano perche' stanno sopra.
	#
	# Ogni maniglia va ancorata al bordo che segue: le due verticali al bordo
	# sinistro e a quello destro, quella orizzontale al bordo inferiore.
	_grab_inset = _make_grabber(parent, "GrabInset", true,
		"Trascina per cambiare la larghezza della mappa",
		Vector4(0.0, 0.0, 0.0, 1.0))
	_grab_log = _make_grabber(parent, "GrabLog", true,
		"Trascina per cambiare la larghezza del registro",
		Vector4(1.0, 0.0, 1.0, 1.0))
	_grab_bottom = _make_grabber(parent, "GrabBottom", false,
		"Trascina per cambiare l'altezza della fascia inferiore",
		Vector4(0.0, 1.0, 1.0, 1.0))


## `anchors` e' (sinistra, alto, destra, basso), ognuna 0 = bordo iniziale,
## 1 = bordo finale. Gli offset di `_place_grabbers()` sono scritti per queste.
func _make_grabber(parent: Control, node_name: String, vertical_seam: bool,
		tip: String, anchors: Vector4) -> Panel:
	var g := Panel.new()
	g.name = node_name
	g.anchor_left = anchors.x
	g.anchor_top = anchors.y
	g.anchor_right = anchors.z
	g.anchor_bottom = anchors.w
	g.mouse_filter = Control.MOUSE_FILTER_STOP
	g.mouse_default_cursor_shape = (Control.CURSOR_HSIZE if vertical_seam
		else Control.CURSOR_VSIZE)
	g.tooltip_text = tip
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.45, 0.60, 0.72, 0.22)
	sb.set_corner_radius_all(3)
	g.add_theme_stylebox_override("panel", sb)
	g.gui_input.connect(_on_grabber_input.bind(node_name))
	parent.add_child(g)
	return g


func _on_grabber_input(event: InputEvent, which: String) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = which if mb.pressed else ""
		return
	if _dragging != which or not (event is InputEventMouseMotion):
		return
	var at := get_viewport().get_mouse_position()
	var full := get_viewport_rect().size
	match which:
		"GrabInset":
			_inset_w_manual = clampf(at.x - MARGIN, MIN_INSET_W,
				full.x - MIN_PANELS_W)
		"GrabLog":
			_log_w = clampf(full.x - at.x, MIN_LOG_W, full.x - MIN_MAP_W)
		"GrabBottom":
			_bottom_h = clampf(full.y - at.y - 2.0 * MARGIN, MIN_BOTTOM_H,
				full.y - MAP_TOP - MIN_MAP_H)
	_apply_layout()


## Cambia la superficie di gioco: Mappa Operazionale o una delle due inserto.
##
## Il grafo e' condiviso da stato, tabellone, traiettorie e camera, quindi vanno
## ripuntati tutti insieme o restano a guardare la mappa di prima - e siccome i
## centri degli esagoni esistono su entrambe, non si vedrebbe un errore, si
## vedrebbe una partita giocata sulle coordinate sbagliate.
func _use_map_for(sc: Scenario) -> void:
	var key := sc.inset_key()
	if key == _current_map_key:
		return
	var g: MapGraph = MapGraph.load_default() if key == "" else MapGraph.load_inset(key)
	if g.load_error != "":
		push_error(g.load_error)
		_msg("mappa non caricata (%s): resto sulla Mappa Operazionale" % g.load_error)
		if _current_map_key == "":
			return
		g = MapGraph.load_default()
		key = ""
	_current_map_key = key
	graph = g
	state.graph = g
	board.setup(g)
	traj_layer.setup(g, state)
	# Cambiare superficie cambia la DISPOSIZIONE, non solo il contenuto: una
	# mappa inserto e' verticale e va a sinistra, la Mappa Operazionale e'
	# larga e sta al centro.
	_apply_layout()
	# L'inquadratura iniziale si calcola sulla misura del SubViewport, e il
	# SubViewport la riceve dal suo contenitore al passaggio di layout
	# SUCCESSIVO. Chiamandola qui si inquadrava il riquadro di prima: la mappa
	# inserto restava piccola in mezzo a due fasce nere, cioe' proprio il
	# difetto che spostarla a sinistra doveva togliere.
	# Due volte di proposito: subito, perche' un Control ancorato aggiorna la
	# sua misura appena gli si cambiano gli offset; e differito, per il caso in
	# cui il SubViewport la riceva solo al passaggio dopo.
	_fit_camera_to_map()
	call_deferred("_fit_camera_to_map")


func _fit_camera_to_map() -> void:
	if cam == null or graph == null:
		return
	_frame_view()
	_framed_size = cam.get_viewport_rect().size


func _toggle_log_panel() -> void:
	_log_expanded = not _log_expanded
	_log_scroll.visible = _log_expanded
	_log_toggle.text = "Registro: nascondi" if _log_expanded else "Reg."
	_log_toggle.tooltip_text = "Comprimi il registro degli eventi" \
		if _log_expanded else "Apri il registro degli eventi"
	_apply_layout()


func _on_log_meta_clicked(meta: Variant) -> void:
	var value := String(meta)
	if value.begins_with("service:"):
		var key := int(value.trim_prefix("service:"))
		if bool(_expanded_service.get(key, false)):
			_expanded_service.erase(key)
		else:
			_expanded_service[key] = true
		_refresh()
		return
	if not value.begins_with("bot_trace:"):
		return
	var trace_id := int(value.trim_prefix("bot_trace:"))
	if bool(_expanded_bot_traces.get(trace_id, false)):
		_expanded_bot_traces.erase(trace_id)
	else:
		_expanded_bot_traces[trace_id] = true
	_refresh()


func _copy_full_log() -> void:
	var lines: Array[String] = ["Mosse: %d" % log.applied_count() if log else ""]
	var newest_first := _messages.duplicate()
	newest_first.reverse()
	lines.append_array(newest_first)
	DisplayServer.clipboard_set("\n".join(lines))
	_msg("Registro completo copiato negli appunti.")
	_refresh()


func _status_choose(title: String, description: String, options: Array,
		allow_cancel: bool = true) -> int:
	if options.is_empty() or _status_choice_box == null:
		return -1
	if _status_choice_active:
		_msg("Completa prima la scelta gia' aperta nel pannello di stato.")
		return -1
	_status_choice_active = true
	_status_choice_option_count = options.size()
	_status_choice_title.text = title
	_status_choice_detail.text = description
	for child in _status_choice_buttons.get_children():
		child.queue_free()
	for i in options.size():
		var option: Dictionary = options[i]
		var button := Button.new()
		button.text = String(option.get("label", "Opzione %d" % (i + 1)))
		# Il tasto 1-9 sceglie l'opzione: lo si dice sul pulsante, dove serve.
		if i < 9:
			button.text = "%d.  %s" % [i + 1, button.text]
		button.tooltip_text = String(option.get("detail", ""))
		button.custom_minimum_size = Vector2(150, 46)
		_style_status_button(button, false)
		var index := i
		button.pressed.connect(func() -> void: _complete_status_choice(index))
		_status_choice_buttons.add_child(button)
	if allow_cancel:
		var cancel := Button.new()
		cancel.text = "Annulla"
		cancel.custom_minimum_size = Vector2(110, 46)
		_style_status_button(cancel, true)
		cancel.pressed.connect(func() -> void: _complete_status_choice(-1))
		_status_choice_buttons.add_child(cancel)
	_status_choice_box.visible = true
	_refresh_now()
	var chosen: int = await _status_choice_made
	_status_choice_active = false
	_status_choice_option_count = 0
	_status_choice_box.visible = false
	for child in _status_choice_buttons.get_children():
		child.queue_free()
	_refresh_now()
	return chosen


func _complete_status_choice(index: int) -> void:
	if not _status_choice_active:
		return
	_status_choice_made.emit(index)


func _style_status_button(button: Button, secondary: bool) -> void:
	button.focus_mode = Control.FOCUS_NONE
	UiTheme.style_button(button, "normale" if secondary else "primario")


func _solo_event_style() -> StyleBoxFlat:
	return UiTheme.panel_accent()


## Sfondo scuro semitrasparente: senza, il testo bianco sull'azzurro della
## mappa e' semplicemente illeggibile.
## Motivo per cui un'azione non e' dichiarabile ora (stringa vuota = si puo').
func _action_unavailable_reason(key: String) -> String:
	if mode == Mode.EDITOR:
		return "sei in modalita' editor del grafo"
	if state.solo_ended:
		return "lo scenario solitario e' terminato: apri Punteggio per il Debriefing"
	if _solo_is_imaginary_turn():
		return "e' il turno dell'avversario immaginario: l'app tira la Tabella Solitario"
	if _net_is_remote(state.initiative):
		return "l'Iniziativa e' di %s, che gioca in rete" % _net.peer_name
	var not_at_war := Homecoming.action_refusal(state, key)
	if not_at_war != "":
		return not_at_war
	if selected_tf == null:
		# L'Attacco Furtivo non lo esegue una Task Force (RB p.41): pretenderne
		# una selezionata solo per sapere di che parte sei renderebbe l'azione
		# indichiarabile a chi ha una forza Furtiva e nessuna TF sulla mappa.
		if key == "STEALTH_ATTACK" \
				and not Stealth.forces_of(state, state.initiative).is_empty():
			return ""
		return "nessuna Task Force selezionata"
	if not _can_control_tf(selected_tf):
		return "questa Task Force appartiene all'avversario immaginario"
	if selected_tf.side != state.initiative:
		if solo != null and state.forces_of(state.initiative).is_empty():
			return ("l'Iniziativa e' dell'avversario immaginario: la Tabella "
				+ "Solitario viene tirata automaticamente; O la riapre")
		return "l'Iniziativa e' di %s" % Initiative.side_name(state.initiative)
	var forced_actions: Array = selected_tf.solo_flags.get("bl1_actions_only", [])
	if not forced_actions.is_empty() and not forced_actions.has(key):
		return "BL1: i guasti meccanici consentono solo Traiettoria, Completamento e Passare"
	if key == "REORGANIZE" and bool(selected_tf.solo_flags.get("bl1_no_reorganize", false)):
		return "BL1: il Rifornimento vieta Riorganizzazione a questa TF"
	# Passare, Completamento e Traiettoria si dichiarano anche senza nemici in
	# vista: pretendere un bersaglio le renderebbe indichiarabili
	if not engine.is_verified(key):
		return String(engine.action(key).get("verified_note",
			"tabella non ancora trascritta"))
	var late := Endgame.action_refusal(state, scenario.rules() if scenario != null
		else {}, selected_tf.side, key)
	if late != "":
		return late
	# "If a German TF can perform Completion, it must do so": la seconda meta'
	# della clausola. Prima la si leggeva nell'avviso e basta - il tedesco
	# poteva continuare a tracciare rotte con una Task Force ferma nel porto.
	if key != "COMPLETION" and scenario != null:
		var forced := Endgame.must_complete(state, scenario.rules(), graph,
			_port_control())
		if not forced.is_empty() \
				and selected_tf.side == Endgame.restricted_side(scenario.rules()):
			var names: Array[String] = []
			for tf in forced:
				names.append(tf.display_name())
			return ("una Task Force che puo' Completare deve farlo: "
				+ "dichiara Completamento con %s" % ", ".join(names))
	if key == "SIGNAL" and SignalAction.candidates(state, selected_tf.side).is_empty():
		return ("nessuna Traiettoria avversaria ha un segnalino Informazioni; "
			+ "Segnalazione sostituisce quel segnalino con la Stazione bersaglio")
	if key == "AIR_STRIKE":
		if state.weather != TimeLapse.Weather.GOOD:
			return "Attacco Aereo richiede Condizioni Meteo Buone"
		var sources := _air_sources(selected_tf.side)
		var bases := AirBase.sources_for(state, graph, selected_tf.side)
		if sources.is_empty() and bases.is_empty():
			return "nessuna TF di questa parte ha una CV integra, e nessuna base aerea"
		for source in sources:
			for launch in ActionEngine.air_launch_hexes(source):
				if not _eligible_targets_for_action(key, source, launch).is_empty():
					return ""
		# RB p.27: anche una base aerea e' una fonte, e il suo Punto di Lancio e'
		# il proprio esagono.
		for b in bases:
			if not _eligible_targets_for_action(key, null,
					AirBase.hex_of(b), {}, b).is_empty():
				return ""
		return "nessuna TF nemica e' entro due esagoni da una CV integra"
	# La Ricognizione non ha bisogno di un bersaglio: basta una forza di
	# U-Boat o Sottomarini da muovere.
	if key == "STEALTH_ATTACK" and not _recon_forces(selected_tf.side).is_empty():
		return ""
	if ActionBar.needs_enemy(key) and _eligible_targets_for_action(key, selected_tf).is_empty():
		return _enemy_action_unavailable_reason(key, selected_tf)
	var dec := ActionEngine.Declaration.new()
	dec.action_key = key
	dec.active = selected_tf
	dec.target = _sample_target_for_action(key, selected_tf)
	var err := engine.legality_error(dec, state)
	if err != "":
		return err
	# il Completamento ha condizioni sue, che stanno nella regola e non nella
	# tabella: porto amico raggiunto, non piu' di 6 segmenti (RB p.29)
	if key == "COMPLETION":
		return Completion.refusal(selected_tf, graph, _port_control())
	return ""


## Il pannello "ora tocca a".
##
## Tre domande, in quest'ordine, che sono quelle che si fa chi guarda lo
## schermo senza sapere cosa succede:
##
##   chi sta agendo?      il lato che ha l'Iniziativa; la TF selezionata puo'
##                        essere ispezionata, ma agisce solo se e' di quel lato
##   cosa aspetta il gioco?   una frase, quella giusta per la situazione
##   cosa non posso fare, e perche'?
##
## L'ultima e' la ragione per cui questo pannello esiste. I motivi c'erano gia'
## tutti, ma nel tooltip di ogni pulsante, uno alla volta.
func _refresh_now() -> void:
	if _lbl_now == null:
		return
	var out: Array[String] = []

	if mode == Mode.EDITOR:
		_refresh_guide()
		_refresh_trajectory_hints()
		_lbl_now.text = ("[b]EDITOR DEL GRAFO[/b]\nSi modifica la mappa, non si "
			+ "gioca. Le coordinate sono al centro di ogni esagono; clic per "
			+ "selezionarlo, Shift+clic su un vicino per modificare il lato. "
			+ "E torna alla partita.")
		return

	_refresh_guide()
	_refresh_trajectory_hints()
	if state.solo_ended:
		out.append("[bgcolor=#4a241f][color=#ffd0a8][b]  FINE SCENARIO  [/b][/color]  "
			+ "[color=#ffffff][b]%s[/b] Apri Punteggio per il Debriefing.[/color][/bgcolor]"
			% state.solo_end_reason)
	if _last_bot_summary != "":
		out.append("[bgcolor=#183541][color=#7ee5ff][b]  ULTIMA AZIONE DEL BOT  [/b][/color]  "
			+ "[color=#ffffff][b]%s[/b][/color][/bgcolor]" % _last_bot_summary)
	if _hex_choice_active and _hex_choice_prompt != "":
		out.append("[bgcolor=#203c2d][color=#9af0b7][b]  SCELTA SULLA MAPPA  [/b][/color]  "
			+ "[color=#ffffff]%s[/color][/bgcolor]" % _hex_choice_prompt)
	var late := Endgame.notice(state, scenario.rules() if scenario != null
		else {}, graph, _port_control())
	if late != "":
		out.append("[color=#ff9a3c]%s[/color]" % late)

	if selected_tf == null:
		out.append("[b]Tocca a %s.[/b]" % Initiative.side_name(state.initiative))
		out.append("[color=#ffd27f]Tocca una Task Force sulla mappa.[/color] "
			+ "Finche' non ne scegli una, nessuna azione e' dichiarabile: "
			+ "in Atlantic Chase si dichiara sempre PER una forza.")
		_lbl_now.text = "\n".join(out)
		return

	var side_name := "Kriegsmarine" if selected_tf.side \
		== TaskForce.Side.KRIEGSMARINE else "Royal Navy"
	var has_init := state.initiative == selected_tf.side
	out.append("[b]%s[/b] - %s%s"
		% [selected_tf.display_name(), side_name,
		"   [color=#8fd0ff](ha l'Iniziativa)[/color]" if has_init else ""])
	if not has_init:
		if solo != null and state.forces_of(state.initiative).is_empty():
			out.append("[color=#ff9a3c]L'Iniziativa e' dell'avversario immaginario: "
				+ "la Tabella Solitario viene tirata automaticamente quando "
				+ "riceve il turno.[/color]")
		else:
			out.append("[color=#ff9a3c]Questa TF non puo' agire: l'Iniziativa e' di "
				+ "[b]%s[/b].[/color]" % Initiative.side_name(state.initiative))

	# che cosa aspetta il gioco, adesso
	var t := selected_tf.trajectory
	if t.is_station():
		if _trajectory_action_armed:
			out.append("[color=#8fd0ff][b]Stai tracciando la rotta.[/b][/color] "
				+ "Tocca uno degli esagoni verdi accanto alla Stazione, oppure "
				+ "trascina dalla Stazione lungo la rotta. Quando hai finito "
				+ "premi [b]Rotta finita[/b]: l'Iniziativa resta a te.")
		else:
			out.append("E' una [b]Stazione[/b]: ferma in un esagono. Per farla "
				+ "muovere dichiara [b]Traiettoria[/b] e traccia la rotta.")
	elif t.length() >= Trajectory.MAX_SEGMENTS:
		out.append("Traiettoria al massimo (%d segmenti): non puo' essere allungata "
			% Trajectory.MAX_SEGMENTS
			+ "finche' un'Azione o un evento non innesca [b]Scorrere del Tempo[/b].")
	else:
		if _trajectory_action_armed:
			out.append("[color=#8fd0ff][b]Stai tracciando la rotta.[/b][/color] "
				+ "Ha [b]%d[/b] segmenti su %d. Tocca un esagono verde accanto "
				% [t.length(), Trajectory.MAX_SEGMENTS]
				+ "a uno dei due capi per allungarla, poi [b]Rotta finita[/b].")
		else:
			out.append("Traiettoria di [b]%d[/b] segmenti. [b]Traiettoria[/b] la "
				% t.length()
				+ "allunga; [b]Passare[/b] la accorcia con lo Scorrere del "
				+ "Tempo e cede l'Iniziativa.")

	# I pulsanti in alto mostrano gia' le azioni disponibili. Qui restano solo
	# i motivi dei divieti, raggruppati per non ripetere la stessa spiegazione.
	var by_reason: Dictionary = {}
	for a in ActionBar.ACTIONS:
		var key := String(a[0])
		var label := String(a[1])
		var why := _action_unavailable_reason(key)
		if why != "":
			if not by_reason.has(why):
				by_reason[why] = []
			(by_reason[why] as Array).append(label)

	if not by_reason.is_empty():
		out.append("")
		for why_v: Variant in by_reason.keys():
			out.append("[color=#c8b8a0]%s[/color] - [i]%s[/i]"
				% [", ".join(by_reason[why_v] as Array), String(why_v)])

	_lbl_now.text = "\n".join(out)


## Chi controlla i porti nello scenario in corso.
func _port_control() -> Dictionary:
	return scenario.port_control() if scenario != null else {}


func _refresh_action_bar() -> void:
	if _bar == null:
		return
	var reasons := {}
	for a in ActionBar.ACTIONS:
		reasons[a[0]] = _action_unavailable_reason(String(a[0]))
	_bar.update_state(reasons, log != null and log.can_undo(),
		log != null and log.can_redo(), mode == Mode.EDITOR)
	var player := _solo_player_side()
	_bar.set_status(scenario.title if scenario != null else "Scenario",
		state.weather == 1, Initiative.side_name(state.initiative),
		player < 0 or state.initiative == player,
		"Solitario: %s" % _solo_phase_label() if solo != null else "",
		_score_chip())


func _panel_style() -> StyleBoxFlat:
	return UiTheme.panel(0.95)


## Pannello del briefing: iniziativa, meteo, fine partita e condizioni di
## vittoria dal fascicolo. Le condizioni di vittoria restano testo, applicate
## dai giocatori: in Atlantic Chase sono discorsive e piene di eccezioni.
func _build_action_bar(root: Control) -> void:
	_bar = ActionBar.new()
	# barra a tutta larghezza in alto, come una toolbar: cosi' non deborda
	# quando la finestra e' stretta e resta sempre nello stesso posto
	_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_bar.offset_left = 10
	_bar.offset_right = -10
	_bar.offset_top = 8
	root.add_child(_bar)
	_bar.action_requested.connect(_declare_action)
	_bar.disperse_requested.connect(_do_disperse)
	_bar.outcome_requested.connect(_show_outcome)
	_bar.undo_requested.connect(func() -> void:
		if log.undo():
			_msg("annullato")
		_resync_selection()
		_refresh())
	_bar.redo_requested.connect(func() -> void:
		if log.redo():
			_msg("ripristinato")
		_resync_selection()
		_refresh())
	_bar.briefing_toggled.connect(func() -> void:
		_toggle_briefing())
	_bar.help_toggled.connect(_toggle_help)
	_bar.menu_requested.connect(_toggle_menu)


func _toggle_editor() -> void:
	mode = Mode.EDITOR if mode == Mode.PLAY else Mode.PLAY
	board.set_grid_mode(MapBoard.GridMode.EDITOR if mode == Mode.EDITOR
		else MapBoard.GridMode.SUBTLE)
	edit_anchor = Vector2i.MAX
	board.selected_hex = Vector2i.MAX
	_msg("modalita': %s" % ("EDITOR del grafo" if mode == Mode.EDITOR else "gioco"))
	_refresh()


func _build_briefing(root: Control) -> void:
	_briefing_panel = PanelContainer.new()
	_briefing_panel.set_anchor(SIDE_LEFT, 0.14)
	_briefing_panel.set_anchor(SIDE_TOP, 0.08)
	_briefing_panel.set_anchor(SIDE_RIGHT, 0.86)
	_briefing_panel.set_anchor(SIDE_BOTTOM, 0.92)
	_briefing_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_briefing_panel.visible = false
	# Gli altri pannelli sono HUD e stanno sopra la mappa a 0.88: si guarda la
	# mappa attraverso. Questo invece si LEGGE - adesso porta la condizione di
	# fine, la Tabella dell'Esito e tutte le voci a punti - e leggere un
	# regolamento con la mappa che traspare dietro e' faticoso. Fondo pieno.
	var style := UiTheme.box(UiTheme.SCAFO, UiTheme.OTTONE, 2, 8, 18, 14)
	_briefing_panel.add_theme_stylebox_override("panel", style)
	root.add_child(_briefing_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	_briefing_panel.add_child(col)
	var header := HBoxContainer.new()
	col.add_child(header)
	_lbl_briefing_title = Label.new()
	_lbl_briefing_title.text = "Scenario"
	_lbl_briefing_title.add_theme_font_override("font", UiTheme.stretto())
	_lbl_briefing_title.add_theme_color_override("font_color", UiTheme.OTTONE)
	_lbl_briefing_title.add_theme_font_size_override("font_size", 26)
	_lbl_briefing_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_lbl_briefing_title)
	var close := Button.new()
	close.text = "Chiudi"
	close.tooltip_text = "Chiudi (ESC)"
	close.custom_minimum_size = Vector2(110, 42)
	close.focus_mode = Control.FOCUS_NONE
	UiTheme.style_button(close, "primario")
	close.pressed.connect(func() -> void: _briefing_panel.visible = false)
	header.add_child(close)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	_lbl_briefing = RichTextLabel.new()
	_lbl_briefing.bbcode_enabled = true
	_lbl_briefing.fit_content = true
	_lbl_briefing.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lbl_briefing.mouse_filter = Control.MOUSE_FILTER_PASS
	scroll.add_child(_lbl_briefing)


func _show_info_panel(title: String, text: String) -> void:
	_lbl_briefing_title.text = title
	_lbl_briefing.text = text
	_briefing_panel.visible = true


func _toggle_briefing() -> void:
	if _briefing_panel.visible and _lbl_briefing_title.text == "Scenario":
		_briefing_panel.visible = false
		return
	_update_briefing()
	_briefing_panel.visible = true


func _update_briefing() -> void:
	if _lbl_briefing == null or scenario == null:
		return
	var txt := scenario.briefing_text()
	txt += "\n\n[b]SCHIERAMENTO[/b]\n%d Task Force, %d navi" % [
		scenario.task_forces.size(), scenario.ship_count()]
	if scenario.reinforcement_count() > 0:
		txt += ", %d navi di rinforzo" % scenario.reinforcement_count()
	for note_v: Variant in scenario.raw_setup_notes():
		txt += "\n- " + String(note_v)
	if solo != null:
		var table_names: Array[String] = []
		for table_v: Variant in solo.tables.values():
			var table: SoloTable = table_v
			table_names.append(table.title if table.title != "" else "Tabella senza titolo")
		txt += "\n\n[b]AVVERSARIO IMMAGINARIO[/b]\nFase: [b]%s[/b]" % _solo_phase_label()
		if not table_names.is_empty():
			txt += "\nTabelle disponibili: " + ", ".join(table_names)
	if victory != null and not victory.notes.is_empty():
		txt += "\n\n[b]NOTE DI PUNTEGGIO[/b]"
		for note_v: Variant in victory.notes:
			txt += "\n- " + String(note_v)
	if scenario.has_import_warnings():
		txt += "\n\n[color=#ff9a3c][b]Avvisi di import[/b][/color]"
		for w_v: Variant in scenario.import_warnings:
			txt += "\n  " + String(w_v)
	_lbl_briefing_title.text = "Scenario"
	_lbl_briefing.text = txt


func _build_help(root: Control) -> void:
	_help = PanelContainer.new()
	_help.set_anchor(SIDE_LEFT, 0.16)
	_help.set_anchor(SIDE_TOP, 0.07)
	_help.set_anchor(SIDE_RIGHT, 0.84)
	_help.set_anchor(SIDE_BOTTOM, 0.93)
	_help.mouse_filter = Control.MOUSE_FILTER_STOP
	_help.visible = false
	_help.add_theme_stylebox_override("panel",
		UiTheme.box(UiTheme.SCAFO, UiTheme.OTTONE, 2, 8, 18, 14))
	root.add_child(_help)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	_help.add_child(col)
	var header := HBoxContainer.new()
	col.add_child(header)
	var title := UiTheme.heading("COME SI GIOCA", 26)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close := UiTheme.button("Chiudi", "primario", 42.0)
	close.custom_minimum_size.x = 110
	close.pressed.connect(func() -> void: _help.visible = false)
	header.add_child(close)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	var t := RichTextLabel.new()
	t.bbcode_enabled = true
	t.fit_content = true
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.custom_minimum_size.x = 400
	t.mouse_filter = Control.MOUSE_FILTER_PASS
	UiTheme.style_rich(t, 18)
	scroll.add_child(t)
	t.text = """[color=#e0aa4a][b]IL TURNO IN TRE PASSI[/b][/color]
[b]1.[/b] Tocca una tua Task Force sulla mappa. La riga in alto, bordata d'ottone, dice sempre che cosa aspetta il gioco e offre il pulsante per farlo.
[b]2.[/b] Scegli un'azione nella barra in alto. Quelle verdi si possono dichiarare; quelle spente no, e il riquadro in basso a sinistra spiega perche'.
[b]3.[/b] Rispondi alle domande che compaiono in basso (bersaglio, supporti, dadi). Chi tiene l'Iniziativa continua; chi la perde o passa cede il turno.

[color=#e0aa4a][b]LE NOVE AZIONI[/b][/color]
[b]Traiettoria[/b] - allunga la rotta di una Task Force. Tocca gli esagoni verdi, poi [b]Rotta finita[/b]. Tieni l'Iniziativa.
[b]Ricerca[/b] - cerca una Traiettoria nemica che attraversa il tuo esagono.
[b]Ingaggia[/b] - attacca una Stazione nemica: puo' aprire una Battaglia.
[b]Aereo[/b] - Attacco Aereo da una portaerei o da una base aerea.
[b]Furtivo[/b] - attacco di sommergibili, o Ricognizione.
[b]Completamento[/b] - porta a termine la missione di una Task Force arrivata.
[b]Passare[/b] - accorcia una tua rotta (Scorrere del Tempo) e cede l'Iniziativa.
[b]Riorganizza[/b] - dividi, unisci o rinforza le Task Force.
[b]Segnali[/b] - trasforma un segnalino Informazioni nemico in una Stazione.

[color=#e0aa4a][b]LA MAPPA[/b][/color]
[b]Spostare[/b] - trascina sul mare con un dito o col tasto sinistro. Anche WASD.
[b]Ingrandire[/b] - pizzica con due dita, usa la rotella, oppure i pulsanti + e - in basso a sinistra. "Le forze" inquadra le Task Force, "Tutta la mappa" l'intero mare.
[b]Scegliere[/b] - tocca una Task Force. Se nello stesso esagono ce ne sono piu' d'una, tocca ancora per passare alla successiva.
[b]Bordi[/b] - i bordi fra mappa, registro e riquadri in basso si trascinano.

[color=#e0aa4a][b]IL SOLITARIO[/b][/color]
Quando l'Iniziativa passa all'avversario immaginario, il gioco tira da solo la sua Tabella delle Azioni e applica il risultato. Il registro a destra riassume ogni sua mossa: tocca "Mostra procedura" per vedere dadi e calcoli. Le tabelle si riaprono a mano dal Menu.

[color=#e0aa4a][b]LA BATTAGLIA[/b][/color]
La Mappa di Battaglia si apre da sola. I pulsanti in alto a destra fanno avanzare le fasi (quello d'ottone e' il passo successivo); le navi si muovono trascinandole di una zona. Con le Regole Avanzate ogni fase ha i suoi comandi, sempre elencati nei pulsanti.

[color=#e0aa4a][b]PARTITE[/b][/color]
Il gioco salva da solo quando il turno torna a te. Dal Menu si salva e si carica a mano; dalla schermata iniziale, "Riprendi una partita".

[color=#e0aa4a][b]TASTIERA[/b][/color]
[b]1-9[/b] le nove azioni e le risposte numerate   [b]Tab[/b] prossima Task Force   [b]Home[/b] centra
[b]Ctrl+Z[/b] annulla   [b]Ctrl+Shift+Z[/b] rifai   [b]B[/b] scenario   [b]V[/b] punteggio   [b]Shift+V[/b] condizioni da spuntare a mano
[b]F[/b] cambia capo della rotta   [b]ESC[/b] annulla o chiude   [b]G[/b] reticolo   [b]F1[/b] questo aiuto
In Battaglia: [b]SPAZIO[/b] fase successiva   [b]S[/b] Fumo   [b]F / G[/b] Fuga   [b]A[/b] attitudine   [b]D[/b] dividi il fuoco   [b]K[/b] Confusione   [b]C[/b] Controllo Danni   [b]I[/b] Inseguimento"""


func _toggle_help() -> void:
	_help.visible = not _help.visible


## Le righe di SERVIZIO: richieste all'utente e conferme di quello che ha
## appena fatto lui. Non raccontano niente della partita - "clicca un segmento
## terminale", "selezionata la tale TF" - e ripetute a ogni clic seppelliscono
## le righe che invece contano. Restano nel registro, ma chiuse: si aprono
## cliccando la riga che le riassume.
##
## L'elenco sta qui e non sparso nei chiamanti di proposito: e' un criterio
## editoriale unico, e si legge tutto insieme.
const SERVICE_MARKERS := [
	"Scorrere del Tempo: selezionati",
	"Traiettoria: trascina dalla Task Force",
	"Dove poni la Stazione?",
	"selezionata ",
	"Task Force deselezionata",
	"Completa prima la scelta gia' aperta",
	"Pronto.",
	"Rotta chiusa",
	"Reticolo:",
]


static func _is_service_line(line: String) -> bool:
	# La riga porta il numero di mossa in testa: si guarda il testo.
	var text := line.substr(6) if line.length() > 6 else line
	for marker_v: Variant in SERVICE_MARKERS:
		if text.begins_with(String(marker_v)):
			return true
	return false


func _msg(s: String) -> void:
	_message_seq += 1
	_messages.append("%04d  %s" % [_message_seq, s])
	if _net != null:
		_net.note_line(s)
	_message_bot_trace.append(_active_bot_trace)


func _tf_card_text(tf: TaskForce) -> String:
	var t := tf.trajectory
	var lines: Array[String] = [
		"[font_size=22][b]%s[/b][/font_size]   [color=#9db0bf]%s[/color]" % [
			tf.display_name(), "Kriegsmarine" if tf.side == TaskForce.Side.KRIEGSMARINE
			else "Royal Navy"],
	]
	if t.is_station():
		var where := "Stazione in %s" % _hex_text(t.station_hex)
		if t.station_port != "":
			where = "Nella Casella Porto di [b]%s[/b]" % t.station_port
		lines.append("%s - velocita' [b]%s[/b]" % [where,
			TimeLapse.speed_label(tf.speed)])
	else:
		lines.append("Traiettoria di [b]%d[/b] segmenti su %d - velocita' [b]%s[/b]" % [
			t.length(), Trajectory.MAX_SEGMENTS, TimeLapse.speed_label(tf.speed)])
	var marks: Array[String] = ["Informazioni [b]%d[/b]" % t.info_count(),
		"Contatto [b]%d[/b]" % t.contact_count()]
	if tf.evasive:
		marks.append("[color=#9ee8ff][b]Manovre Evasive[/b][/color]")
	lines.append("   ".join(marks))
	if state.arctic_share(tf) > 0:
		lines.append("[color=#9ee8ff]Sulla Linea Artica: li' il meteo e' sempre "
			+ "Avverso[/color]")
	if tf.unidentified:
		lines.append("[color=#ffd27f]Non identificata: composizione nascosta[/color]")
	elif not _can_control_tf(tf) and solo != null:
		lines.append("[color=#ffd27f]Avversario immaginario: si guarda, non si comanda[/color]")
	if t.info_count() > 0:
		lines.append("[color=#ff9a3c]Il segnalino Informazioni impedisce il "
			+ "Completamento e la espone all'Interruzione[/color]")
	return "\n".join(lines)


## I comandi che riguardano SOLO la Task Force selezionata, accanto alla sua
## scheda: dove la si guarda, li' si trova cosa farne.
func _refresh_tf_buttons(tf: TaskForce) -> void:
	for child in _tf_buttons.get_children():
		child.queue_free()
	var centre := UiTheme.button("Centra sulla mappa", "normale", 38.0, 16)
	centre.pressed.connect(func() -> void: _focus_selected())
	_tf_buttons.add_child(centre)
	if not _can_control_tf(tf) or tf.side != state.initiative \
			or _solo_is_imaginary_turn():
		return
	# Casella Porto (RB p.8): entrare e uscire non e' un'Azione e non costa
	# niente, ma lo fa solo il giocatore Attivo.
	if PortBox.is_in_box(tf):
		var leave := UiTheme.button("Esci dalla Casella Porto", "normale", 38.0, 16)
		leave.tooltip_text = ("Torna nell'esagono del porto: di nuovo "
			+ "attaccabile, di nuovo capace di attaccare. Non e' un'Azione.")
		leave.pressed.connect(func() -> void: _port_box_move(tf, false))
		_tf_buttons.add_child(leave)
	else:
		var port := PortBox.enterable_port(tf, graph, _port_control())
		if port != "":
			var enter := UiTheme.button("Entra nella Casella Porto", "normale", 38.0, 16)
			enter.tooltip_text = ("%s: al sicuro da Ingaggiare, Attacco Aereo e "
				+ "Attacco Furtivo, ma non puo' attaccare ne' dare supporto. "
				+ "Non e' un'Azione (RB p.8).") % port
			enter.pressed.connect(func() -> void: _port_box_move(tf, true))
			_tf_buttons.add_child(enter)
	var open_convoys := 0
	for c in Convoy.convoys_in(tf):
		if not c.dispersed:
			open_convoys += 1
	if open_convoys > 0 and scenario != null and scenario.convoy_dispersal_allowed():
		var disperse := UiTheme.button("Disperdi il Convoglio", "normale", 38.0, 16)
		disperse.tooltip_text = ("Un Convoglio disperso incassa un solo Colpo per "
			+ "attacco, ma vale un punto in meno all'arrivo. Non si puo' disfare.")
		disperse.pressed.connect(func() -> void: _do_disperse())
		_tf_buttons.add_child(disperse)


func _port_box_move(tf: TaskForce, entering: bool) -> void:
	if tf == null or _status_choice_active:
		return
	if entering:
		var port := PortBox.enterable_port(tf, graph, _port_control())
		if port == "" or not PortBox.enter(tf, port):
			_msg("%s non puo' entrare in una Casella Porto qui." % tf.display_name())
			return
		_msg("%s entra nella Casella Porto di %s." % [tf.display_name(), port])
		log.record("Casella Porto: entra (%s)" % tf.display_name())
	else:
		var port := tf.trajectory.station_port
		if not PortBox.leave(tf):
			return
		_msg("%s esce dalla Casella Porto di %s." % [tf.display_name(), port])
		log.record("Casella Porto: esce (%s)" % tf.display_name())
	state.changed.emit()
	_tf_card_signature = ""
	_refresh()


func _refresh_tf_panel() -> void:
	if _tf_panel == null:
		return
	# Il minimo della fascia inferiore cambia con quello che c'e' dentro: la
	# scheda che compare, le pedine che vanno a capo. Il bordo va rimesso DOPO
	# che il contenitore ha ricalcolato, se no si assesta con un fotogramma di
	# ritardo e si vede saltare.
	call_deferred("_apply_layout")
	if mode == Mode.EDITOR or selected_tf == null or selected_tf.completed:
		_tf_panel.visible = false
		_tf_card_signature = ""
		_tf_panel_tf_id = -1
		return
	if _tf_panel_tf_id != selected_tf.id:
		_tf_panel_tf_id = selected_tf.id
	_tf_panel.visible = true
	var signature := JSON.stringify(selected_tf.to_dict()) + ":%d:%d:%s" % [
		active_end, state.initiative, _solo_is_imaginary_turn()]
	if signature == _tf_card_signature:
		return
	_tf_card_signature = signature
	_tf_info.text = _tf_card_text(selected_tf)
	_refresh_tf_buttons(selected_tf)
	for child in _tf_ships.get_children():
		child.queue_free()
	if selected_tf.unidentified:
		var hidden := Label.new()
		hidden.text = "Composizione non ancora identificata"
		hidden.custom_minimum_size = Vector2(390, 56)
		hidden.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_tf_ships.add_child(hidden)
		return
	_add_leader_counter(selected_tf)
	for ship in selected_tf.ships:
		var path := ShipRoster.shared().counter_path(ship.name, ship.damaged)
		if path == "" or not ResourceLoader.exists(path):
			var missing := Label.new()
			missing.text = ship.display()
			missing.custom_minimum_size = Vector2(116, 56)
			_tf_ships.add_child(missing)
			continue
		var counter := TextureRect.new()
		counter.texture = load(path)
		counter.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		counter.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		counter.custom_minimum_size = Vector2(116, 56)
		counter.tooltip_text = ship.display()
		counter.mouse_filter = Control.MOUSE_FILTER_PASS
		_tf_ships.add_child(counter)


const LEADER_COUNTERS := {
	"Raeder": "res://assets/counters/leader_ge_raeder.png",
	"Lutjens": "res://assets/counters/leader_ge_lutjens.png",
	"Krancke": "res://assets/counters/leader_ge_krancke.png",
	"Marschall": "res://assets/counters/leader_ge_marschall.png",
	"Prien": "res://assets/counters/leader_ge_prien.png",
	"Pound": "res://assets/counters/leader_uk_pound.png",
	"Forbes": "res://assets/counters/leader_uk_forbes.png",
	"Somerville": "res://assets/counters/leader_uk_somerville.png",
	"Tovey": "res://assets/counters/leader_uk_tovey.png",
	"Walker": "res://assets/counters/leader_uk_walker.png",
	"Gensoul": "res://assets/counters/leader_fr_gensoul.png",
}


func _add_leader_counter(tf: TaskForce) -> void:
	if tf.leader == "" or not LEADER_COUNTERS.has(tf.leader):
		return
	var path := String(LEADER_COUNTERS[tf.leader])
	if not ResourceLoader.exists(path):
		return
	var uses := LeaderRules.uses_left(state, tf.leader)
	var counter := TextureRect.new()
	counter.name = "LeaderCounter"
	counter.texture = load(path)
	counter.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	counter.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	counter.custom_minimum_size = Vector2(74, 74)
	counter.tooltip_text = "%s\n%s\nUtilizzi rimasti: %d%s" % [tf.leader,
		LeaderRules.effect_text(tf.leader), uses,
		"" if LeaderRules.is_implemented(tf.leader)
		else "\nEffetto non ancora automatizzato"]
	counter.mouse_filter = Control.MOUSE_FILTER_STOP
	_tf_ships.add_child(counter)

func _refresh() -> void:
	if state == null:
		return
	if scenario != null:
		Reorganize.forget_entered(state, scenario)
	for news_v: Variant in Homecoming.take_news(state):
		_msg(String(news_v))
	if SoloAI.enforce_scenario_end(state):
		_msg("FINE SCENARIO: %s Apri Punteggio per il conto finale."
			% state.solo_end_reason)
	_refresh_action_bar()
	_refresh_tf_panel()
	_refresh_now()
	_autosave()

	var lg: Array[String] = []
	var entries: Array[Dictionary] = []
	var trace_entries := {}
	for i in _messages.size():
		var trace_id := _message_bot_trace[i] if i < _message_bot_trace.size() else 0
		if trace_id > 0:
			if not trace_entries.has(trace_id):
				var entry := {"index": i, "trace": trace_id, "lines": [] as Array[String]}
				trace_entries[trace_id] = entry
				entries.append(entry)
			(trace_entries[trace_id]["lines"] as Array[String]).append(_messages[i])
			trace_entries[trace_id]["index"] = i
		elif _is_service_line(_messages[i]) and not entries.is_empty() \
				and bool(entries[entries.size() - 1].get("service", false)):
			# Le righe di servizio consecutive stanno in un gruppo solo.
			(entries[entries.size() - 1]["lines"] as Array[String]).append(_messages[i])
			entries[entries.size() - 1]["index"] = i
		elif _is_service_line(_messages[i]):
			entries.append({"index": i, "trace": 0, "service": true,
				"lines": [_messages[i]] as Array[String]})
		else:
			entries.append({"index": i, "trace": 0,
				"lines": [_messages[i]] as Array[String]})
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["index"]) > int(b["index"]))
	for entry in entries:
		var trace_id := int(entry["trace"])
		var lines: Array[String] = entry["lines"]
		if bool(entry.get("service", false)):
			var key := int(entry["index"])
			if bool(_expanded_service.get(key, false)):
				lg.append(("[url=service:%d][color=#718796]Nascondi %d righe di "
					+ "servizio[/color][/url]") % [key, lines.size()])
				for line in lines:
					lg.append("  [color=#6f7f88]%s[/color]" % line)
			else:
				lg.append(("[url=service:%d][color=#718796]%d righe di servizio "
					+ "(clicca per vederle)[/color][/url]") % [key, lines.size()])
			continue
		if trace_id <= 0:
			lg.append(_format_log_line(lines[0]))
			continue
		var expanded := bool(_expanded_bot_traces.get(trace_id, false))
		# Il riassunto e' la riga "BOT - ...", che dice che cosa ha FATTO il
		# bot. Quando non c'e' - procedura interrotta a meta', o che non
		# produce un riassunto - si ripiegava su "consulta i dettagli", cioe'
		# si diceva al giocatore di aprire il pannello per sapere una cosa che
		# il pannello aveva gia' sotto gli occhi. Meglio l'ultima riga che
		# racconta un'azione: e' l'ultima cosa che il bot ha fatto davvero.
		var summary := ""
		var details: Array[String] = []
		for line in lines:
			if line.contains("BOT - "):
				summary = line.get_slice("BOT - ", 1)
			else:
				details.append(line)
		if summary == "":
			summary = _last_action_line(details)
		var symbol := "Nascondi" if expanded else "Mostra"
		lg.append(("[url=bot_trace:%d][color=#9fd4ee][b]%s procedura BOT %02d[/b]"
			+ "[/color][/url]  [color=#718796](%d righe)[/color]") \
			% [trace_id, symbol, trace_id, details.size()])
		lg.append("[bgcolor=#173542][color=#7ee5ff][b]  AZIONE EFFETTIVA  [/b][/color]\n"
			+ "[color=#ffffff][b]  %s  [/b][/color][/bgcolor]" % summary)
		if expanded:
			for line in details:
				lg.append("  [color=#b9c7cf]%s[/color]" % line)
		lg.append("")
	if _lbl_log != null:
		var old_scroll := _log_scroll.scroll_vertical if _log_scroll != null else 0
		var has_new_messages := _log_rendered_message_seq != _message_seq
		_lbl_log.text = "\n".join(lg)
		_log_rendered_message_seq = _message_seq
		if has_new_messages:
			call_deferred("_set_log_scroll", 0)
		else:
			call_deferred("_set_log_scroll", old_scroll)


## L'ultima riga che racconta un'azione, fra i dettagli di una procedura.
## Si scartano i preamboli - il tiro, la lettura della tabella, il testo della
## procedura stampata - perche' dicono come ci si e' arrivati, non che cosa e'
## successo.
static func _last_action_line(details: Array[String]) -> String:
	for i in range(details.size() - 1, -1, -1):
		var text: String = details[i]
		text = text.substr(6) if text.length() > 6 else text
		text = text.strip_edges()
		if text == "" or text.begins_with("1d6") or text.begins_with("Solitario -") \
				or text.begins_with("Solitario:") or text.begins_with("AZIONE") \
				or text.begins_with("Dato non modellato") \
				or text.begins_with("Modificatore automatico"):
			continue
		return text
	return "procedura in corso"


func _format_log_line(line: String) -> String:
	if line.contains("BOT - "):
		return ("[bgcolor=#173542][color=#7ee5ff][b]  AZIONE EFFETTIVA  [/b][/color]\n"
			+ "[color=#ffffff][b]  %s  [/b][/color][/bgcolor]" \
			% line.get_slice("BOT - ", 1))
	return "  " + line


func _set_log_scroll(value: int) -> void:
	if _log_scroll == null or not _log_expanded:
		return
	_log_scroll.scroll_vertical = value


func _refresh_roster() -> void:
	if _lbl_roster == null:
		return
	var out: Array[String] = []
	out.append("[b]Task Force in gioco[/b]")
	if state == null or state.task_forces.is_empty():
		out.append("[color=#c8b8a0]Nessuna TF sulla mappa.[/color]")
	else:
		_append_rendezvous_markers(out)
		_append_roster_side(out, TaskForce.Side.KRIEGSMARINE, "Kriegsmarine")
		_append_roster_side(out, TaskForce.Side.ROYAL_NAVY, "Royal Navy")
		_append_completed_forces(out)
	_append_reinforcements(out)
	_append_escort_pool(out)
	_append_global_commanders(out)
	_lbl_roster.text = "\n".join(out)


func _append_roster_side(out: Array[String], side: int, label: String) -> void:
	var forces := state.forces_of(side)
	if forces.is_empty():
		return
	out.append("")
	out.append("[b]%s[/b]" % label)
	for tf in forces:
		var col := traj_layer.color_for(tf).to_html(false) if traj_layer != null else "ffffff"
		var selected := " [color=#8fd0ff](selezionata)[/color]" if tf == selected_tf else ""
		out.append("[color=#%s]*[/color] [b]%s[/b]%s - %s"
			% [col, tf.display_name(), selected, _tf_roster_position(tf)])
		out.append("  %s" % _tf_roster_contents(tf))
		if tf.leader != "" and not tf.unidentified:
			out.append("  Cmd: %s" % tf.leader)


func _tf_roster_position(tf: TaskForce) -> String:
	var t := tf.trajectory
	if t.is_station():
		var port := " %s" % t.station_port if t.station_port != "" else ""
		return "Stazione%s %s" % [port, _hex_text(t.station_hex)]
	var head := t.end_hex(0)
	var tail := t.end_hex(1)
	return "Traiettoria %d seg, testa %s, coda %s" \
		% [t.length(), _hex_text(head), _hex_text(tail)]


func _tf_roster_contents(tf: TaskForce) -> String:
	if tf.unidentified:
		return "[color=#ffd27f]TF non identificata: navi nascoste[/color]"
	if tf.ships.is_empty():
		return "[color=#c8b8a0]Nessuna nave elencata[/color]"
	var names: Array[String] = []
	for sh in tf.ships:
		names.append(sh.display())
	return ", ".join(names)


func _append_completed_forces(out: Array[String]) -> void:
	var completed: Array[TaskForce] = []
	for tf in state.task_forces:
		if tf.completed:
			completed.append(tf)
	if completed.is_empty():
		return
	out.append("")
	out.append("[b]TF uscite dal gioco (Completamento)[/b]")
	for tf in completed:
		var side := "KM" if tf.side == TaskForce.Side.KRIEGSMARINE else "RN"
		var contents := ", ".join(tf.completed_ships) \
			if not tf.completed_ships.is_empty() else "navi non registrate"
		out.append("[color=#8fb7c9]*[/color] %s %s -> [b]%s[/b]" % [
			side, tf.display_name(), tf.completed_port])
		out.append("  %s" % contents)


func _append_reinforcements(out: Array[String]) -> void:
	if scenario == null or scenario.reinforcements.is_empty():
		return
	var any := false
	for k_v: Variant in scenario.reinforcements.keys():
		var ships: Array = scenario.reinforcements[k_v]
		if not ships.is_empty():
			any = true
			break
	out.append("")
	out.append("[b]Box Rinforzi[/b]")
	if not any:
		out.append("[color=#c8b8a0]Tutti i gruppi disponibili sono gia' entrati o vuoti.[/color]")
		return
	var ports := scenario.reinforcement_ports()
	var leaders := scenario.reinforcement_leaders()
	for k_v: Variant in scenario.reinforcements.keys():
		var group := String(k_v)
		var ships: Array = scenario.reinforcements[k_v]
		if ships.is_empty():
			continue
		var port_txt := ""
		if ports.has(group):
			var p_v: Variant = ports[group]
			if typeof(p_v) == TYPE_DICTIONARY:
				port_txt = " -> %s" % String((p_v as Dictionary).get("port", "porto"))
			else:
				port_txt = " -> %s" % String(p_v)
		else:
			port_txt = " -> porto non trascritto"
		out.append("[b]%s[/b]%s" % [group, port_txt])
		out.append("  %s" % ", ".join(ships))
		if leaders.has(group):
			out.append("  Cmd: %s (entra assegnato al Gruppo)" % String(leaders[group]))


func _append_escort_pool(out: Array[String]) -> void:
	if scenario == null or scenario.escort_pool().is_empty():
		return
	out.append("")
	out.append("[b]Riserva di Scorta[/b]")
	if state.escort_pool.is_empty():
		out.append("[color=#c8b8a0]Nessuna nave nella Riserva.[/color]")
	else:
		out.append("  %s" % ", ".join(EscortPool.names(state)))


func _append_global_commanders(out: Array[String]) -> void:
	if state == null or state.commanders.is_empty():
		return
	out.append("")
	out.append("[b]Comandanti non assegnati[/b]")
	for commander in state.commanders:
		out.append("[b]%s[/b] - %s (utilizzi rimasti: %d)" % [commander,
			LeaderRules.effect_text(commander), LeaderRules.uses_left(state, commander)])


func _append_rendezvous_markers(out: Array[String]) -> void:
	if state == null or state.rendezvous_markers.is_empty():
		return
	var active: Array[String] = []
	for rv_v: Variant in state.rendezvous_markers:
		var rv: Dictionary = rv_v
		if not bool(rv.get("active", true)):
			continue
		var h := Vector2i(int(rv.get("q", 0)), int(rv.get("r", 0)))
		active.append("%s %s" % [String(rv.get("id", "RV")), _hex_text(h)])
	out.append("")
	out.append("[b]Marker RV[/b]")
	if active.is_empty():
		out.append("[color=#c8b8a0]Nessun marker RV attivo.[/color]")
	else:
		out.append("  %s" % ", ".join(active))


func _hex_text(h: Vector2i) -> String:
	return "(%d,%d)" % [h.x, h.y]


# ------------------------------------------------------- guida, menu, vista --

## La striscia "che cosa devo fare adesso".
##
## Il pannello in basso spiegava gia' tutto, ma in sei righe e lontano dalla
## mappa: chi apriva il gioco non sapeva da dove cominciare. Qui c'e' UNA
## frase, sopra la mappa dove si sta guardando, e accanto il pulsante che fa la
## cosa piu' probabile. Il resto - i motivi, i dettagli - resta in basso.
func _build_guide() -> void:
	var row: HBoxContainer = _bar.guide_box
	_guide_label = Label.new()
	_guide_label.add_theme_font_override("font", UiTheme.grassetto())
	_guide_label.add_theme_font_size_override("font_size", 19)
	_guide_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Larghezza minima e riempimento: un'etichetta che va a capo senza una
	# larghezza garantita si riduce a una colonna di lettere.
	_guide_label.custom_minimum_size = Vector2(240, 46)
	_guide_label.max_lines_visible = 2
	_guide_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_guide_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_guide_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_guide_label)
	_guide_buttons = HBoxContainer.new()
	_guide_buttons.add_theme_constant_override("separation", 8)
	row.add_child(_guide_buttons)


## Che cosa dire e quali pulsanti offrire, secondo il momento.
## Ritorna { text, buttons: [{ label, role, run: Callable }] }.
func _guide_content() -> Dictionary:
	var buttons: Array = []
	if mode == Mode.EDITOR:
		buttons.append({"label": "Esci dall'editor", "role": "primario",
			"run": _toggle_editor})
		return {"text": "Editor della mappa: qui si corregge il reticolo, non si gioca.",
			"buttons": buttons}
	if state.solo_ended:
		buttons.append({"label": "Apri il punteggio", "role": "primario",
			"run": _show_outcome})
		return {"text": "Scenario concluso. %s" % state.solo_end_reason,
			"buttons": buttons}
	if _status_choice_active:
		return {"text": "Decisione richiesta: %s. Rispondi nel riquadro in basso."
			% _status_choice_title.text, "buttons": buttons}
	if _hex_choice_active:
		buttons.append({"label": "Annulla", "role": "normale",
			"run": _cancel_hex_choice})
		return {"text": _hex_choice_prompt if _hex_choice_prompt != ""
			else "Tocca uno degli esagoni evidenziati.", "buttons": buttons}
	var who := Initiative.side_name(state.initiative)
	if _solo_is_imaginary_turn():
		buttons.append({"label": "Fai agire l'avversario", "role": "primario",
			"run": func() -> void:
				_maybe_run_solo_opponent_turn("richiesto dal giocatore")})
		return {"text": "Tocca all'avversario immaginario (%s)." % who,
			"buttons": buttons}
	if state.computer_side >= 0 and state.initiative == state.computer_side:
		buttons.append({"label": "Fai giocare il computer", "role": "primario",
			"run": _run_computer_turns})
		return {"text": "Tocca al computer (%s)." % who, "buttons": buttons}
	if _net != null and _net.waiting:
		return {"text": ("Partita in rete: stanza %s. Aspetto l'avversario."
			% _net.room_code) if _net.room_code != ""
			else "Partita in rete: mi collego...", "buttons": buttons}
	if _net_is_remote(state.initiative):
		return {"text": "Tocca a %s (%s), in rete: aspetta la sua mossa."
			% [_net.peer_name, who], "buttons": buttons}
	var next := {"label": "Prossima Task Force", "role": "normale",
		"run": func() -> void:
			_cycle_tf(1)
			_refresh()}
	if selected_tf == null:
		next["role"] = "primario"
		buttons.append(next)
		return {"text": "Tocca a %s: scegli una Task Force sulla mappa." % who,
			"buttons": buttons}
	if selected_tf.side != state.initiative or not _can_control_tf(selected_tf):
		next["role"] = "primario"
		buttons.append(next)
		return {"text": "%s non puo' agire adesso: l'Iniziativa e' di %s."
			% [selected_tf.display_name(), who], "buttons": buttons}
	if _trajectory_action_armed:
		if not selected_tf.trajectory.is_station():
			buttons.append({"label": "Cambia capo", "role": "normale",
				"run": func() -> void:
					active_end = 1 - active_end
					_refresh()})
		buttons.append({"label": "Rotta finita", "role": "primario",
			"run": func() -> void:
				_cancel_trajectory_action(false)
				_msg("Rotta chiusa: l'Iniziativa resta a %s." % who)
				_refresh()})
		var room := Trajectory.MAX_SEGMENTS - selected_tf.trajectory.length()
		if room <= 0:
			return {"text": "La rotta di %s e' al massimo: premi Rotta finita."
				% selected_tf.display_name(), "buttons": buttons}
		return {"text": "Traccia la rotta di %s: tocca un esagono verde."
			% selected_tf.display_name(), "buttons": buttons}
	if _action_unavailable_reason("TRAJECTORY") == "":
		buttons.append({"label": "Traccia la rotta", "role": "primario",
			"run": func() -> void: _declare_action("TRAJECTORY")})
	buttons.append(next)
	return {"text": "%s: scegli un'azione nella barra in alto."
		% selected_tf.display_name(), "buttons": buttons}


func _refresh_guide() -> void:
	if _guide_label == null:
		return
	var g := _guide_content()
	var labels: Array[String] = []
	for b_v: Variant in g["buttons"]:
		labels.append("%s/%s" % [String((b_v as Dictionary)["label"]),
			String((b_v as Dictionary)["role"])])
	var signature := String(g["text"]) + "|" + "|".join(labels)
	# Si ricostruisce solo se cambia: `_refresh` gira a ogni movimento del
	# mouse, e rifare i pulsanti ogni volta li distruggerebbe sotto il dito.
	if signature == _guide_signature:
		return
	_guide_signature = signature
	_guide_label.text = String(g["text"])
	for child in _guide_buttons.get_children():
		child.queue_free()
	for b_v: Variant in g["buttons"]:
		var spec: Dictionary = b_v
		var b := UiTheme.button(String(spec["label"]), String(spec["role"]), 42.0)
		var run: Callable = spec["run"]
		b.pressed.connect(func() -> void:
			# `await`: alcune di queste azioni aprono una domanda e finiscono
			# dopo. Lo schermo si aggiorna quando hanno finito davvero.
			await run.call()
			_refresh())
		_guide_buttons.add_child(b)


func _cancel_hex_choice() -> void:
	if not _hex_choice_active:
		return
	_hex_choice_active = false
	_hex_choice_options.clear()
	_hex_choice_prompt = ""
	board.set_highlight({})
	_msg("Scelta esagono annullata.")
	_hex_choice_made.emit(Vector2i.MAX)
	_refresh()


## Mentre si traccia una rotta, gli esagoni in cui si puo' andare sono verdi.
## Prima si scopriva che una mossa era illegale solo dopo averla tentata.
func _refresh_trajectory_hints() -> void:
	if board == null or _hex_choice_active:
		return
	var hints := {}
	if mode == Mode.PLAY and _trajectory_action_armed and selected_tf != null \
			and _can_control_tf(selected_tf) and _battle_view == null:
		var traj := selected_tf.trajectory
		var ports := state.port_hexes()
		for e in 2:
			var from := traj.end_hex(e)
			for d in 6:
				var n := Hex.neighbor(from, d)
				if graph.has_hex(n) and traj.extend_error(n, e, graph, ports,
						selected_tf.side) == "":
					hints[n] = Color(0.37, 0.84, 0.64, 0.42)
	var signature := str(hints.keys())
	if signature == _hint_signature:
		return
	_hint_signature = signature
	board.set_highlight(hints)


## Pulsanti della vista, nell'angolo della mappa. Rotella e pizzico restano,
## ma un comando che esiste solo come gesto non lo trova chi non lo conosce.
func _build_map_tools(parent: Control) -> void:
	_map_tools = HBoxContainer.new()
	_map_tools.name = "MapTools"
	_map_tools.add_theme_constant_override("separation", 6)
	parent.add_child(_map_tools)
	var specs := [
		["+", "Ingrandisci", func() -> void: cam.zoom_by(1.35)],
		["-", "Rimpicciolisci", func() -> void: cam.zoom_by(1.0 / 1.35)],
		["Le forze", "Inquadra le Task Force in gioco", func() -> void:
			_frame_view()],
		["Tutta la mappa", "Inquadra tutti gli esagoni", func() -> void:
			_frame_view(true)],
	]
	for spec_v: Variant in specs:
		var spec: Array = spec_v
		var b := UiTheme.button(String(spec[0]), "normale", 44.0, 20)
		b.custom_minimum_size.x = 48
		b.tooltip_text = String(spec[1])
		var run: Callable = spec[2]
		b.pressed.connect(func() -> void: run.call())
		_map_tools.add_child(b)


## Il menu: tutto cio' che non e' un'azione di gioco e non serve tenere sempre
## davanti. Compare sotto il suo pulsante e si chiude toccando altrove.
func _build_menu(parent: Control) -> void:
	_menu_shade = Control.new()
	_menu_shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu_shade.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu_shade.visible = false
	_menu_shade.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
			_close_menu())
	parent.add_child(_menu_shade)
	_menu_panel = PanelContainer.new()
	_menu_panel.name = "MenuPanel"
	_menu_panel.visible = false
	_menu_panel.add_theme_stylebox_override("panel", UiTheme.panel_accent())
	parent.add_child(_menu_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	col.custom_minimum_size.x = 320
	_menu_panel.add_child(col)
	col.add_child(UiTheme.heading("MENU"))
	_menu_item(col, "Salva la partita", "normale", func() -> void: _do_save())
	_menu_item(col, "Carica una partita", "normale", func() -> void: _do_load())
	col.add_child(HSeparator.new())
	_menu_item(col, "Partita in rete: apri una stanza", "normale",
		func() -> void: _net_host())
	_menu_item(col, "Partita in rete: entra con un codice", "normale",
		func() -> void: _net_join())
	col.add_child(HSeparator.new())
	_menu_item(col, "Reticolo degli esagoni: cambia", "normale", func() -> void:
		board.set_grid_mode((board.grid_mode + 1) % 3)
		_msg("Reticolo: %s." % ["nascosto", "leggero", "pieno"][board.grid_mode]))
	_menu_item(col, "Registro: apri o chiudi", "normale", _toggle_log_panel)
	_menu_item(col, "Tabelle del solitario", "normale", func() -> void: _do_solo())
	_menu_item(col, "Strumenti: editor della mappa", "normale", _toggle_editor)
	col.add_child(HSeparator.new())
	_menu_item(col, "Torna alla scelta dello scenario", "pericolo",
		func() -> void: _leave_to_menu())


# ------------------------------------------------------------ partita in rete --

func _net_is_remote(side: int) -> bool:
	return _net != null and _net.is_remote(side)


## Una scelta che spetta a `side`: se quella parte la gioca l'avversario in
## rete, la domanda va sul suo schermo.
func _ask_side(side: int, title: String, text: String, options: Array,
		allow_cancel: bool = true) -> int:
	if _net_is_remote(side):
		return await _net.ask_remote(title, text, options)
	return await Choice.ask(self, title, text, options, allow_cancel)


func _net_ready() -> bool:
	if _net == null:
		_net = PartitaInRete.new()
		_net.name = "PartitaInRete"
		add_child(_net)
		_net.setup(self)
		_net.status_changed.connect(_refresh)
	if not _net.available():
		_msg("La partita in rete funziona nella versione web del gioco, aperta "
			+ "nel browser: qui non c'e' una rete a cui collegarsi.")
		return false
	if solo != null or scenario == null or scenario.is_battle_scenario():
		_msg("In rete si giocano gli scenari a due giocatori sulla mappa: "
			+ "questo ha gia' il suo avversario, o e' una sola Battaglia.")
		return false
	return true


func _net_name() -> String:
	var known := _net.rete.recall("atlanticchase_nome")
	var name := _net.rete.ask_text("Il tuo nome, come lo vedra' l'avversario",
		known if known != "" else "Ammiraglio").strip_edges()
	if name == "":
		name = "Ammiraglio"
	_net.rete.remember("atlanticchase_nome", name)
	return name.left(16)


## Apre una stanza sullo scenario che si ha davanti, cosi' com'e': chi entra
## riceve lo stato intero, quindi si puo' anche continuare una partita salvata.
func _net_host() -> void:
	if not _net_ready():
		return
	var side: int = await Choice.ask(self, "Partita in rete",
		"Apri una stanza su [b]%s[/b]. Che parte giochi? L'altra va a chi entra."
			% scenario.title, [
		{"label": "Kriegsmarine", "detail": ""},
		{"label": "Royal Navy", "detail": ""}], true)
	if side < 0:
		return
	state.computer_side = -1
	_net.host(side, _net_name())
	_msg("Partita in rete: apro la stanza...")


func _net_join() -> void:
	if not _net_ready():
		return
	var code := _net.rete.ask_text("Il codice della stanza (quattro lettere)", "")
	code = code.strip_edges().to_upper()
	if code == "":
		return
	state.computer_side = -1
	_net.join(code, _net_name())
	_msg("Partita in rete: entro nella stanza %s..." % code)


## Lo stato arrivato dall'avversario. Come una ricarica: prima lo scenario
## giusto, poi lo stato sopra.
func _net_apply_state(scenario_id: String, incoming: Dictionary) -> void:
	if scenario == null or scenario.id != scenario_id:
		var idx := scenario_ids.find(scenario_id)
		if idx < 0:
			_msg("Rete: lo scenario \"%s\" qui non esiste." % scenario_id)
			return
		_load_scenario_at(idx, false)
	state.apply_dict(incoming)
	state.computer_side = -1
	state.configure_port_info_triggers(scenario.port_control())
	log = CommandLog.new(state)
	_resync_selection()
	if selected_tf == null or not _can_control_tf(selected_tf):
		_select_first_initiative_force()
	_refresh()


func _menu_item(parent: Control, text: String, role: String, run: Callable) -> void:
	var b := UiTheme.button(text, role, 46.0)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.pressed.connect(func() -> void:
		_close_menu()
		run.call()
		_refresh())
	parent.add_child(b)


func _toggle_menu() -> void:
	if _menu_panel.visible:
		_close_menu()
		return
	_menu_shade.visible = true
	_menu_panel.visible = true
	_menu_panel.reset_size()
	var anchor := _bar.menu_anchor()
	var size := _menu_panel.get_combined_minimum_size()
	_menu_panel.position = Vector2(anchor.x - size.x, anchor.y + 8.0)


func _close_menu() -> void:
	if _menu_panel != null:
		_menu_panel.visible = false
		_menu_shade.visible = false


## Tornare al menu butta via la partita in corso: si chiede, e si dice che il
## salvataggio automatico la conserva.
func _leave_to_menu() -> void:
	var i: int = await Choice.ask(self, "Lasciare la partita?",
		"La partita in corso resta nel salvataggio automatico: la ritrovi con "
		+ "\"Riprendi una partita\" nella schermata iniziale.", [
		{"label": "Si', torna alla scelta dello scenario", "detail": ""},
		{"label": "No, continuo a giocare", "detail": ""}], false)
	if i != 0:
		return
	_autosave(true)
	get_tree().change_scene_to_file("res://ui/splash/splash.tscn")


## Salvataggio automatico: uno per scenario, riscritto quando la partita
## cambia e il comando e' tornato al giocatore. Mai a meta' del turno del bot
## o con una decisione aperta: si ricaricherebbe una procedura monca.
func _autosave(force: bool = false) -> void:
	if scenario == null or state == null or log == null or mode == Mode.EDITOR:
		return
	if not force:
		if _message_seq == _autosave_seq or _status_choice_active \
				or _hex_choice_active or _battle_view != null \
				or _solo_is_imaginary_turn() or _bl1_fueling_running:
			return
		if Time.get_ticks_msec() - _autosave_at < 4000:
			return
	if log.applied_count() == 0 and not force:
		return
	_autosave_seq = _message_seq
	_autosave_at = Time.get_ticks_msec()
	SaveGame.save(state, scenario.id, scenario.title,
		"Automatico - %s" % scenario.id)


## Il rettangolo che contiene tutti gli esagoni: il mare in cui si gioca.
func _playable_rect() -> Rect2:
	var r := Rect2()
	var first := true
	for h_v: Variant in graph.all_hexes():
		var c := graph.center_of(h_v)
		if first:
			r = Rect2(c, Vector2.ZERO)
			first = false
		else:
			r = r.expand(c)
	if first:
		return Rect2(Vector2.ZERO, Vector2(graph.map_size))
	return r.grow(graph.inradius * 1.6)


## Inquadratura di partenza. La Mappa Operazionale si inquadra sulle forze in
## gioco; una mappa inserto e' gia' solo mare e riempie il suo riquadro.
##
## La mappa stampata e' molto piu' alta del riquadro in cui la si guarda, e
## porta in basso e a destra le tabelle e la Mappa di Battaglia: inquadrata
## tutta, il mare diventa un francobollo. Inquadrata sulle forze, si vede
## subito dove si gioca; "Tutta la mappa" resta a un tocco.
func _frame_view(whole: bool = false) -> void:
	cam.setup(Vector2(graph.map_size))
	if _inset_layout():
		return
	cam.frame_rect(_playable_rect() if whole else _forces_rect())


## Il rettangolo che contiene le Stazioni e le rotte in gioco, con qualche
## esagono d'aria intorno e una misura minima: con due sole navi nello stesso
## porto non si deve finire a guardare un esagono solo.
func _forces_rect() -> Rect2:
	var r := Rect2()
	var first := true
	for tf in state.task_forces:
		if tf.completed:
			continue
		var where: Array[Vector2i] = tf.trajectory.hexes()
		if tf.trajectory.is_station():
			where = [tf.trajectory.station_hex] as Array[Vector2i]
		for h in where:
			var c := graph.center_of(h)
			if first:
				r = Rect2(c, Vector2.ZERO)
				first = false
			else:
				r = r.expand(c)
	if first:
		return _playable_rect()
	r = r.grow(graph.inradius * 4.5)
	var min_size := Vector2(graph.map_size) * 0.5
	if r.size.x < min_size.x:
		r = r.grow_individual((min_size.x - r.size.x) * 0.5, 0,
			(min_size.x - r.size.x) * 0.5, 0)
	if r.size.y < min_size.y:
		r = r.grow_individual(0, (min_size.y - r.size.y) * 0.5, 0,
			(min_size.y - r.size.y) * 0.5)
	return r.intersection(Rect2(Vector2.ZERO, Vector2(graph.map_size)))


# ------------------------------------------------ regole cablate nella vista --

## Le forze Furtive di `side` che possono fare Ricognizione: U-Boat e
## Sottomarini, non le Mine (RB p.41).
func _recon_forces(side: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for f in Stealth.forces_of(state, side):
		if Stealth.can_recon(int(f.get("kind", -1))):
			out.append(f)
	return out


## Ricognizione Furtiva del giocatore (RB p.41): la forza designata va in un
## esagono della mappa - non conta da dove parte - e ogni Task Force nemica con
## una Stazione o un segmento li' riceve un segnalino Informazioni. Poi si
## Cerca l'Iniziativa.
##
## Prien (RB p.10), una volta: una forza di U-Boat puo' andare anche in un
## esagono con un porto o una base aerea nemici.
func _do_stealth_recon(scouts: Array[Dictionary]) -> void:
	var force: Dictionary = scouts[0]
	if scouts.size() > 1:
		var options: Array = []
		for f in scouts:
			options.append({"label": "%s %s" % [
				Stealth.kind_name(int(f.get("kind", -1))),
				Stealth.place_text(f)], "detail": ""})
		var i: int = await Choice.ask(self, "Ricognizione - forza",
			"Quale forza Furtiva muovi?", options, true)
		if i < 0:
			return
		force = scouts[i]
	var side := int(force.get("side", state.initiative))
	var from := Stealth.OFF_MAP if Stealth.in_box(force) \
		else Vector2i(int(force.get("q", 0)), int(force.get("r", 0)))
	var prien := false
	# Solo se lo scenario lo mette in gioco: `uses_left` da solo direbbe di si'
	# in ogni partita.
	if int(force.get("kind", -1)) == Stealth.Kind.UBOAT \
			and state.commanders.has("Prien") \
			and LeaderRules.uses_left(state, "Prien") > 0:
		var use: int = await Choice.ask(self, "Comandante Prien",
			LeaderRules.effect_text("Prien"), [
			{"label": "Usa Prien: anche porti e basi aeree nemici", "detail": ""},
			{"label": "Non usarlo adesso", "detail": ""}], false)
		prien = use == 0
	var hexes: Array = []
	for h_v: Variant in graph.all_hexes():
		var h: Vector2i = h_v
		if h != from and (prien
				or Stealth.can_place_at(state, graph, _port_control(), side, h)):
			hexes.append(h)
	if hexes.is_empty():
		_msg("Ricognizione: nessun esagono in cui la forza possa andare.")
		return
	var dest := await _pick_hex_on_map(hexes,
		"Ricognizione: tocca l'esagono in cui mandare la forza Furtiva.")
	if dest == Vector2i.MAX:
		_msg("Ricognizione annullata.")
		return
	# Prien si spende solo se e' servito: in un esagono comunque permesso la
	# Ricognizione e' quella di tutti.
	var needs_prien := prien and not Stealth.can_place_at(state, graph,
		_port_control(), side, dest)
	var r := Stealth.recon(state, graph, _port_control(), force, dest, needs_prien)
	for line_v: Variant in r.get("log", []):
		_msg(String(line_v))
	if not bool(r.get("ok", false)):
		_msg("Ricognizione rifiutata: %s" % String(r.get("reason", "")))
		return
	if needs_prien:
		LeaderRules.spend(state, "Prien")
		_msg("Prien: la Ricognizione entra in un esagono di porto o base aerea nemici.")
	log.record("Ricognizione Furtiva in %s" % _hex_text(dest))
	state.changed.emit()
	if await _seek_initiative():
		await _maybe_run_solo_opponent_turn("Cercare l'Iniziativa")
	_refresh()


## I benefici dei Comandanti che si scelgono mentre si dichiara (RB p.10):
## Walker e Somerville entrano nei modificatori, Krancke e Tovey spostano il
## Totale Traiettoria di 2d6. Si chiede solo a chi comanda davvero quella
## parte: il bot non li usa (lacuna dichiarata nel fascicolo solitario, che non
## ne parla).
func _offer_declared_leaders(dec: ActionEngine.Declaration) -> void:
	var side := dec.acting_side()
	var player := _solo_player_side()
	if player < 0 or side == player:
		for name in LeaderRules.declarable(state, dec, side):
			var i: int = await Choice.ask(self, "Comandante %s" % name,
				"%s Utilizzi rimasti: %d." % [LeaderRules.effect_text(name),
					LeaderRules.uses_left(state, name)], [
				{"label": "Usa %s in questa azione" % name, "detail": ""},
				{"label": "Non usarlo adesso", "detail": ""}], false)
			if i == 0:
				dec.leader_benefits.append(name)
				_msg("Comandante %s dichiarato per questa azione." % name)
	for s in [side, 1 - side]:
		if player >= 0 and s != player:
			continue
		if dec.trajectory_total_shift != 0:
			break
		var roller := LeaderRules.trajectory_total_roller(state, dec, s)
		if roller == "":
			continue
		# "Potete tirare prima di decidere se usarlo."
		var roll := state.rng.d6x2("%s: 2d6 sul Totale Traiettoria" % roller)
		var i: int = await Choice.ask(self, "Comandante %s: 2d6 = %d" % [roller, roll],
			LeaderRules.effect_text(roller), [
			{"label": "Aggiungi %d al Totale Traiettoria" % roll, "detail": ""},
			{"label": "Sottrai %d dal Totale Traiettoria" % roll, "detail": ""},
			{"label": "Non usarlo: resta disponibile", "detail": ""}], false)
		if i == 0 or i == 1:
			dec.trajectory_total_shift = roll if i == 0 else -roll
			dec.trajectory_total_shift_by = roller
			_msg("%s: 2d6 = %d, %s al Totale Traiettoria."
				% [roller, roll, "aggiunti" if i == 0 else "sottratti"])
		else:
			_msg("%s: 2d6 = %d, non usato." % [roller, roll])


## Forbes e Marschall (RB p.10): dopo il tiro, uno dei due dadi puo' diventare
## un 6. Si mostra che cosa cambierebbe PRIMA di chiedere: il beneficio e' uno
## solo, e sprecarlo su un risultato identico sarebbe una trappola.
func _offer_six_replacer(res: Dictionary, dec: ActionEngine.Declaration,
		label: String) -> Dictionary:
	var name := LeaderRules.six_replacer(state, dec)
	if name == "" or not _can_control_tf(dec.active):
		return res
	var alt := engine.reread_with_six(res, dec)
	if alt.is_empty():
		return res
	var now_labels: Array = res.get("result_labels", [])
	var alt_labels: Array = alt.get("result_labels", [])
	var i: int = await Choice.ask(self, "Comandante %s" % name,
		"%s\nAdesso: dadi %d, risultato %s.\nCol 6: dadi %d, risultato %s." % [
			LeaderRules.effect_text(name), int(res.get("dice", 0)),
			", ".join(now_labels), int(alt.get("dice", 0)), ", ".join(alt_labels)], [
		{"label": "Sostituisci il dado piu' basso con un 6", "detail": ""},
		{"label": "Tieni il tiro: %s resta disponibile" % name, "detail": ""}], false)
	if i != 0:
		return res
	LeaderRules.spend(state, name)
	_msg("%s: un dado diventa 6. %s -> %s" % [name, label, engine.describe(alt)])
	return alt


## Il punteggio in una riga, sempre in vista accanto a meteo e Iniziativa.
## Prima si vedeva solo aprendo il pannello del Punteggio. Vuoto dove lo
## scenario non conta punti (obiettivi, condizioni).
func _score_chip() -> String:
	if victory == null:
		return ""
	var o := victory.outcome(state)
	# L'asterisco: restano condizioni da spuntare a mano nel pannello Punteggio.
	var pending := "" if int(o.get("manual_pending", 0)) == 0 else " *"
	match victory.mode:
		Victory.Mode.DEBRIEFING:
			return "Punti %s%s" % [GameState.vp_str(float(o.get("score", 0.0))), pending]
		Victory.Mode.VP:
			return "Punti KM %s - RN %s%s" % [GameState.vp_str(float(o["km"])),
				GameState.vp_str(float(o["rn"])), pending]
	return ""


# ------------------------------------------------------ avversario computer --

## Il computer gioca i suoi turni, finche' tiene l'Iniziativa.
##
## Usa `DuelRunner`, la stessa policy che gioca da sola gli scenari operativi in
## `tools/replay_duel.gd`. Due cose da sapere, e sono limiti dichiarati:
##
##   - non e' un avversario del fascicolo: gli scenari a due giocatori non ne
##     hanno uno stampato. E' una policy semplice, che porta a casa i Convogli,
##     attacca quando conviene e altrimenti naviga verso l'obiettivo;
##   - quando il giocatore e' Inattivo, la scelta fra Sottrarre e Manovre
##     Evasive si fa una volta per tutto il turno del computer;
##   - le Battaglie che il computer apre nel SUO turno si risolvono da sole,
##     per tutte e due le parti, con le scelte del solitario (`SoloBattle`).
##     Quelle che apre il giocatore passano dalla Mappa di Battaglia come sempre.
func _run_computer_turns() -> void:
	if state.computer_side < 0 or state.initiative != state.computer_side \
			or _status_choice_active or _battle_view != null:
		return
	# Nel turno del computer il giocatore e' l'Inattivo, e ogni volta che puo'
	# Sottrarre l'Iniziativa la scelta e' sua. Il turno del computer gira
	# tutto insieme, quindi la si chiede prima, una volta: e' meno di cio' che
	# concede la regola (che lascia decidere caso per caso), ma e' una scelta
	# del giocatore e non piu' un automatismo.
	var stance: int = await Choice.ask(self, "Turno del computer",
		"Quando in questo turno potrai Sottrarre l'Iniziativa, che cosa fai?", [
		{"label": "Tento sempre di Sottrarre", "detail": "2d6 + Conto; con 9 "
			+ "o piu' l'Iniziativa passa a te"},
		{"label": "Rinuncio: Manovre Evasive", "detail": "il Conto non sale e "
			+ "una tua Task Force riceve il segnalino"}], false)
	var runner := DuelRunner.new()
	runner.attach(state, graph, engine, scenario, victory, vp_tracker)
	runner.inactive_declines_steal = stance == 1
	var lines := runner.play_turns_for(state.computer_side)
	_msg("--- Turno del computer (%s) ---"
		% Initiative.side_name(state.computer_side))
	for line in lines:
		var text := String(line).strip_edges()
		if text == "":
			continue
		_msg(text.replace("GIOCATORE (policy harness): ", "Computer: ")
			.replace("GIOCATORE   ", "Computer: ")
			.replace(" del giocatore:", " del computer:"))
	log.record("Turno del computer")
	selected_tf = null
	_select_first_initiative_force()
	state.changed.emit()
	_tf_card_signature = ""
	_refresh()
