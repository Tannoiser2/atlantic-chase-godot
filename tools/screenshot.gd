extends SceneTree

## Avvia la scena principale, lascia passare qualche frame e salva un PNG.
## Serve a verificare il rendering senza guardare a occhio una finestra:
##     godot --path . --script res://tools/screenshot.gd -- <output.png> [scenario]

var _frames := 0
var _out := "user://shot.png"
var _root_node: Node = null
var _args: PackedStringArray = PackedStringArray()


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out = args[0]
	# primo argomento opzionale "splash": fotografa la schermata iniziale
	var scene_path := "res://ui/main.tscn"
	if args.size() >= 2 and args[1] == "splash":
		scene_path = "res://ui/splash/splash.tscn"
	# "scen:<id>" sceglie lo scenario da fotografare, come farebbe la
	# schermata iniziale: serve per verificare i mini-scenari, che aprono
	# subito la Mappa di Battaglia
	for a in args:
		if a.begins_with("scen:"):
			Session.scenario_id = a.substr(5)
			# "chiedi": lascia aperte le domande di schieramento, per
			# fotografare il riquadro delle scelte
			Session.ask_setup_choices = args.has("chiedi")
	# "adv": gioca con le Regole Avanzate di Battaglia, come la casella nella
	# schermata iniziale
	Session.advanced_battle = args.has("adv")
	var packed: PackedScene = load(scene_path)
	_root_node = packed.instantiate()
	root.add_child(_root_node)
	_args = args


## A che fotogramma arriva l'ULTIMA pressione di SPAZIO. Lo scatto e' al 34:
## piu' e' vicino, piu' presto si coglie la bordata. "at:N" lo sposta.
func _late_frame() -> int:
	for a in _args:
		if a.begins_with("at:"):
			return int(a.substr(3))
	return 32


func _process(_delta: float) -> bool:
	_frames += 1
	# "scelta": apre una decisione di prova nel riquadro in basso, a partita
	# avviata, per fotografare la disposizione con una scelta aperta
	if _frames == 12 and _args.has("scelta") and _root_node.has_method("_status_choose"):
		_root_node.call("_status_choose", "Prova - Iniziativa",
			"L'Inattivo (Royal Navy) puo' tentare di Sottrarre l'Iniziativa.",
			[{"label": "Tenta di Sottrarre", "detail": ""},
				{"label": "Rinuncia: Manovre Evasive", "detail": ""}], true)
	# la configurazione va fatta dopo _ready() della scena, non in _initialize()
	if _frames == 2:
		# argomenti opzionali: <reticolo 0-3 | "splash"> <zoom> <centro_x> <centro_y>
		if _args.size() >= 2 and _args[1] == "splash":
			pass
		elif _args.size() >= 2:
			_root_node.board.set_grid_mode(int(_args[1]))
		if _args.size() >= 5:
			var cam: Camera2D = _root_node.cam
			var z := float(_args[2])
			cam.zoom = Vector2(z, z)
			cam.position = Vector2(float(_args[3]), float(_args[4]))
	# argomento 5: se vale "battle", apre una Battaglia di prova prima dello scatto
	if _frames == 6 and _args.size() >= 6 and _args[5] == "battle":
		var root_node: Node = _root_node
		var tf = root_node.selected_tf
		if tf != null:
			var en = root_node._nearest_enemy(tf)
			if en != null:
				var t = tf.trajectory
				root_node._open_battle(2, tf, en,
					t.station_hex if t.is_station() else t.end_hex(0))
	# Le texture salgono in VRAM al primo disegno: se lo scatto arriva subito
	# dopo, le pedine escono bianche. Si forza un ridisegno tardivo.
	if _frames == 6 and _args.size() >= 6 and _args[5] == "dialog":
		# seleziona una TF con una Traiettoria lunga e apre lo Scorrere del Tempo
		for tf in _root_node.state.task_forces:
			if tf.length() >= 5:
				_root_node.selected_tf = tf
				break
		_root_node._do_time_lapse()
	if _frames == 6 and _args.size() >= 6 and _args[5] == "help":
		_root_node._toggle_help()
	if _frames == 6 and _args.has("editor"):
		_root_node._toggle_editor()
	if _frames == 6 and _args.has("collapse-log"):
		_root_node._toggle_log_panel()
	if _frames == 6 and _args.has("tracks"):
		_root_node.state.modifier_track_side = TaskForce.Side.KRIEGSMARINE
		_root_node.state.modifier_track_value = 4
		_root_node.state.vp[TaskForce.Side.KRIEGSMARINE] = -8.0
		_root_node.state.vp[TaskForce.Side.ROYAL_NAVY] = 6.5
		_root_node.state.initiative = TaskForce.Side.KRIEGSMARINE
		_root_node.state.initiative_count = 3
		_root_node.state.changed.emit()
	if _frames == 8 and _args.has("outcome"):
		_root_node._show_outcome()
	if _frames == 8 and _args.has("briefing"):
		_root_node._toggle_briefing()
	# Forze Furtive e una Base Aerea piazzate, per guardarne le pedine.
	if _frames == 8 and _args.has("furtive"):
		var st: GameState = _root_node.state
		var tf0: TaskForce = _root_node.selected_tf
		var here := tf0.trajectory.station_hex if tf0.trajectory.is_station() \
			else tf0.trajectory.end_hex(0)
		var around: Array = _root_node.graph.adjacent_hexes(here)
		Stealth.place(st, TaskForce.Side.KRIEGSMARINE, Stealth.Kind.UBOAT, around[0])
		Stealth.place(st, TaskForce.Side.ROYAL_NAVY, Stealth.Kind.SUBMARINE, here)
		Stealth.place(st, TaskForce.Side.ROYAL_NAVY, Stealth.Kind.MINES, here)
		AirBase.place(st, TaskForce.Side.KRIEGSMARINE, around[1])
	# Le viste della nuova interfaccia: menu, aiuto, rotta in corso, scelta.
	if _frames == 8 and _args.has("menu"):
		_root_node._toggle_menu()
	if _frames == 8 and _args.has("aiuto"):
		_root_node._toggle_help()
	if _frames == 8 and _args.has("rotta"):
		_root_node._declare_action("TRAJECTORY")
		_root_node._refresh()
	if _frames == 8 and _args.has("scelta"):
		_root_node._status_choose("Ricerca Navale - Iniziativa",
			"L'Inattivo (Royal Navy) puo' tentare di Sottrarre l'Iniziativa.", [
			{"label": "Tenta di Sottrarre", "detail": "2d6 + Conto"},
			{"label": "Rinuncia: Manovre Evasive", "detail": ""}])
	if _frames == 12 and _args.has("evasive") and _root_node.selected_tf != null:
		_root_node.selected_tf.evasive = true
		_root_node.state.changed.emit()
	if _frames == 12 and _args.has("marker-demo"):
		var active: TaskForce = _root_node.selected_tf
		var target: TaskForce = _root_node._nearest_enemy(active) if active != null else null
		if active != null and target != null:
			active.evasive = true
			var launch := active.trajectory.station_hex if active.trajectory.is_station() \
				else active.trajectory.end_hex(0)
			var strike := target.trajectory.station_hex if target.trajectory.is_station() \
				else target.trajectory.end_hex(0)
			target.trajectory.set_contact_at(strike, true)
			_root_node.traj_layer.set_air_action_markers(active.side, launch, strike)
			_root_node.state.changed.emit()
	if _frames == 6 and _args.has("solo") and _root_node.solo != null:
		_root_node._change_initiative_to(_root_node._solo_imaginary_side())
		_root_node._solo_roll_action(true)
	if _frames == 6 and _args.has("bot-demo"):
		_root_node._bot_trace_serial = 1
		_root_node._active_bot_trace = 1
		_root_node._msg("Solitario - Tabella delle Azioni Britanniche")
		_root_node._msg("  1d6 = 2 -> A; applicazione dei modificatori e priorita'")
		_root_node._last_bot_summary = ("Risultato A: Attacco Furtivo con Forza francese "
			+ "contro Lutzow. Esito: Perdere il Contatto.")
		_root_node._msg("BOT - %s" % _root_node._last_bot_summary)
		_root_node._active_bot_trace = 0
		_root_node._refresh()
	if _frames == 6 and _args.has("intel-demo"):
		var tf: TaskForce = null
		for candidate in _root_node.state.task_forces:
			if candidate.side == TaskForce.Side.KRIEGSMARINE and not candidate.completed:
				tf = candidate
				break
		if tf != null:
			var port: Vector2i = _root_node.graph.port_hex("Portsmouth")
			var near: Vector2i = _root_node.graph.adjacent_hexes(port)[0]
			tf.trajectory = Trajectory.new()
			tf.trajectory.segments.append({"hex": near, "info": false, "contact": false})
			tf.trajectory.segments.append({"hex": port,
				"info": _root_node.state.triggers_info(port, tf.side), "contact": false})
			_root_node.selected_tf = tf
			_root_node.traj_layer.selected_tf_id = tf.id
			_root_node.cam.focus_on(_root_node.graph.center_of(port))
			_root_node.state.changed.emit()
			_root_node._refresh()
	if _frames == 6 and _args.has("fueling") and _root_node.solo != null:
		for tf in _root_node.state.task_forces:
			if tf.ships.any(func(ship: Ship) -> bool: return ship.name == "Lutzow"):
				tf.trajectory.become_station(Vector2i(10, 3))
				_root_node.state.rng.push_forced([6])
				_root_node._kick_bl1_fueling_check()
				break
	if _frames == 6 and _args.has("pass-all"):
		for tf in _root_node.state.task_forces:
			if tf.leader == "Raeder":
				_root_node.selected_tf = tf
				_root_node.traj_layer.selected_tf_id = tf.id
				_root_node._do_pass()
				break
	# "rounds:N": preme SPAZIO N volte per portare la Battaglia avanti invece di
	# fotografarla allo schieramento. Le prime N-1 pressioni sono subito, l'ULTIMA
	# arriva due fotogrammi prima dello scatto: e' l'unico modo di cogliere una
	# bordata in volo, visto che _advance_phase salta gli effetti ancora in corso.
	if _frames == 8 or _frames == _late_frame():
		for a in _args:
			if not a.begins_with("rounds:"):
				continue
			var n := int(a.substr(7))
			var times := (n - 1) if _frames == 8 else 1
			for i2 in times:
				var k := InputEventKey.new()
				k.keycode = KEY_SPACE
				k.pressed = true
				_root_node._unhandled_input(k)
	if _frames == 26 and _root_node != null and _root_node.get("_battle_view") != null:
		_root_node._battle_view.queue_redraw()
	# "wait:N" ritarda lo scatto: serve a cogliere uno schizzo o un'esplosione,
	# che arrivano qualche decimo dopo la bordata
	var shot_at := 34
	for a in _args:
		if a.begins_with("wait:"):
			shot_at = int(a.substr(5))
	if _frames < shot_at:
		return false
	var img := root.get_texture().get_image()
	var err := img.save_png(_out)
	if err != OK:
		printerr("salvataggio non riuscito: %d" % err)
	else:
		print("screenshot salvato in %s (%dx%d)" % [_out, img.get_width(), img.get_height()])
	return true
