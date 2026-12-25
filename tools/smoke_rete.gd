extends SceneTree

## Prova di fumo della partita in rete.
##
##     godot --headless --path . --script res://tools/smoke_rete.gd
##
## Due schermi di gioco nello stesso processo, collegati dal ponte FINTO di
## ui/net/rete.gd: lo stesso protocollo della rete vera (un documento a testa,
## l'ultimo sostituisce il precedente), senza browser e senza Firebase. Quello
## che NON prova e' proprio Firebase: le regole del database e la pagina web.
##
## Controlla che: chi entra riceva scenario e parte, ognuno comandi solo le
## sue Task Force, l'Iniziativa passata su uno schermo arrivi sull'altro con il
## registro, e una domanda all'Inattivo torni con la risposta data di la'.

var _f := 0
var _a: Node
var _b: Node
var _failures: Array[String] = []
var _answer := -9


func _initialize() -> void:
	Session.scenario_id = "Op5 Rheinubung"
	Session.computer_side = -1
	Session.advanced_battle = false
	Session.resume_path = ""
	Session.ask_setup_choices = false
	_a = (load("res://ui/main.tscn") as PackedScene).instantiate()
	root.add_child(_a)


func _expect(cond: bool, what: String) -> void:
	if not cond:
		_failures.append(what)


## I passi sono scanditi dall'orologio, non dai fotogrammi: la rete pubblica
## a intervalli di tempo vero, e senza finestra i fotogrammi volano.
const STEP_MS := 400


func _process(_delta: float) -> bool:
	var due := int(Time.get_ticks_msec() / float(STEP_MS)) + 1
	if due <= _f:
		return false
	_f += 1
	# Passare apre le sue domande (Raeder e il Passare Tutto, quale Traiettoria
	# accorciare): non sono materia di questa prova, si prende la prima.
	if _f > 8 and _f < 20:
		for screen: Node in [_a, _b]:
			if screen._status_choice_active:
				screen._complete_status_choice(0)
	match _f:
		2:
			# il secondo schermo parte su un altro scenario: deve arrivare
			# quello giusto
			Session.scenario_id = "Op2 First Test"
			_b = (load("res://ui/main.tscn") as PackedScene).instantiate()
			root.add_child(_b)
		4:
			_expect(_a.scenario.id == "Op5 Rheinubung", "il primo schermo e' su Rheinubung")
			_expect(_b.scenario.id == "Op2 First Test", "il secondo schermo parte altrove")
			_a._net_ready()
			_b._net_ready()
			Rete.link_fake(_a._net.rete, _b._net.rete)
			_a._net.host(TaskForce.Side.KRIEGSMARINE, "Anna")
		6:
			_expect(_a._net.waiting and _a._net.room_code == "AAAA",
				"chi apre ha una stanza e aspetta")
			_expect(String(_a._guide_label.text).contains("AAAA"),
				"e la guida mostra il codice (%s)" % _a._guide_label.text)
			_b._net.join("aaaa", "Bruno")
		9:
			_expect(_a._net.active and _b._net.active, "i due schermi sono collegati")
			_expect(_b.scenario.id == "Op5 Rheinubung",
				"chi entra riceve lo scenario di chi ha aperto (%s)" % _b.scenario.id)
			_expect(_b._net.my_side == TaskForce.Side.ROYAL_NAVY,
				"e la parte rimasta, la Royal Navy")
			_expect(_b.state.task_forces.size() == _a.state.task_forces.size(),
				"con le stesse Task Force")
			for tf in _a.state.forces_of(TaskForce.Side.KRIEGSMARINE):
				_expect(_a._can_control_tf(tf), "Anna comanda %s" % tf.display_name())
			for tf in _a.state.forces_of(TaskForce.Side.ROYAL_NAVY):
				_expect(not _a._can_control_tf(tf), "ma non %s" % tf.display_name())
			for tf in _b.state.forces_of(TaskForce.Side.ROYAL_NAVY):
				_expect(_b._can_control_tf(tf), "Bruno comanda %s" % tf.display_name())
			_expect(_b._action_unavailable_reason("PASS") != "",
				"finche' l'Iniziativa e' tedesca Bruno non dichiara azioni")
			_expect(String(_b._guide_label.text).contains("Anna"),
				"e la guida gli dice chi sta giocando (%s)" % _b._guide_label.text)
			_a._declare_action("PASS")
		14:
			_expect(_a.state.initiative == TaskForce.Side.ROYAL_NAVY,
				"Anna passa: l'Iniziativa e' britannica")
			_expect(_b.state.initiative == TaskForce.Side.ROYAL_NAVY,
				"e lo e' anche sullo schermo di Bruno")
			_expect(_b._action_unavailable_reason("PASS") == ""
				or _b.selected_tf != null, "che adesso puo' giocare")
			_expect(_a._action_unavailable_reason("PASS") != "",
				"mentre Anna aspetta")
			var told := false
			for line in _b._messages:
				if String(line).contains("Iniziativa") and String(line).contains("Royal Navy"):
					told = true
			_expect(told, "il registro di Bruno racconta la mossa di Anna")
			for line in _a._messages:
				_expect(not String(line).contains("tu giochi la Royal Navy"),
					"le righe di servizio di Bruno non arrivano ad Anna")
			_expect(String(_b.state.rng.to_dict()["state"])
				== String(_a.state.rng.to_dict()["state"]),
				"i dadi sono allo stesso punto sui due schermi")
			# La mossa di Bruno: lo stato cambia sul suo schermo. Non si passa
			# dal pulsante perche' il Passare britannico chiede di toccare un
			# segmento sulla mappa, e qui non c'e' un dito; quello che si prova
			# e' il viaggio dello stato, non l'azione.
			_b._report_initiative(Initiative.pass_to_inactive(_b.state))
			_b._refresh()
		20:
			_expect(_a.state.initiative == TaskForce.Side.KRIEGSMARINE,
				"Bruno passa a sua volta: l'Iniziativa torna da Anna")
			_expect(_a._net.rev == _b._net.rev and _a._net.rev >= 3,
				"e le revisioni dello stato coincidono (%d, %d)"
					% [_a._net.rev, _b._net.rev])
			# una domanda all'Inattivo: parte da Anna, risponde Bruno
			_ask()
		24:
			_expect(_a._status_choice_active
				and String(_a._status_choice_title.text).contains("Bruno"),
				"Anna vede che si aspetta Bruno")
			_expect(_b._status_choice_active
				and String(_b._status_choice_title.text) == "Prova - Iniziativa",
				"e la domanda e' arrivata a Bruno (%s)" % _b._status_choice_title.text)
			_b._complete_status_choice(1)
		28:
			_expect(_answer == 1, "la risposta di Bruno torna ad Anna (%d)" % _answer)
			_expect(not _a._status_choice_active, "e l'attesa si chiude")
			return _finish()
	return false


func _ask() -> void:
	_answer = await _a._ask_side(TaskForce.Side.ROYAL_NAVY, "Prova - Iniziativa",
		"Tenti di Sottrarre?", [{"label": "Tenta", "detail": ""},
			{"label": "Rinuncia", "detail": ""}])


func _finish() -> bool:
	if not _failures.is_empty():
		print("--- registro di Anna")
		for line in _a._messages:
			print("   ", line)
		print("--- registro di Bruno")
		for line in _b._messages:
			print("   ", line)
		print("--- scelta aperta: Anna [%s] Bruno [%s]" % [
			_a._status_choice_title.text if _a._status_choice_active else "",
			_b._status_choice_title.text if _b._status_choice_active else ""])
	if _failures.is_empty():
		print("\nPARTITA IN RETE: OK - stanza, scenario e parte, turni alternati, "
			+ "registro, domanda all'Inattivo")
		quit(0)
	else:
		print("\nPARTITA IN RETE: %d difetti" % _failures.size())
		for f in _failures:
			print("  - %s" % f)
		quit(1)
	return true
