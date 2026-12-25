class_name PartitaInRete
extends Node

## Una partita a due giocatori, ognuno sul suo schermo.
##
## Il modello e' quello di un tavolo condiviso: lo stato di gioco e' uno solo,
## lo cambia chi ha l'Iniziativa e l'altro lo riceve. Niente mosse replicate,
## niente motore che gira due volte: l'intero stato viaggia ogni volta, ed e'
## lo stesso dizionario che finisce in un salvataggio (dadi compresi), quindi
## i due schermi non possono divergere.
##
## Le scelte che il regolamento da' all'INATTIVO mentre l'altro gioca - in
## primo luogo Sottrarre l'Iniziativa o prendere le Manovre Evasive - partono
## come domanda verso il suo schermo e tornano come risposta (`ask_remote`).
## Se l'altro non risponde, chi sta giocando puo' rispondere al suo posto: una
## partita non deve fermarsi per una connessione caduta.
##
## Limite dichiarato: la Battaglia si gioca per intero sullo schermo di chi
## l'ha aperta, e l'altro ne vede l'esito e le righe del registro. Le scelte
## del difensore in Battaglia le inserisce quindi chi attacca, a voce.
##
## Il protocollo sta in core/net/net_doc.gd, il trasporto in ui/net/rete.gd.

signal answered(choice: int)
signal status_changed

const PUBLISH_EVERY_MS := 700

var rete: Rete = null
var main: Node = null

var active := false          ## collegato a un avversario
var waiting := false         ## stanza aperta, in attesa
var room_code := ""
var my_side := -1
var remote_side := -1
var my_name := ""
var peer_name := "l'avversario"

var rev := 0
var _driver := false
var _applying := false
var _injecting := false
var _dirty_state := false
var _dirty_doc := false
var _state_print := 0
var _published_at := 0
var _lines: Array[String] = []
var _lines_total := 0
var _seen_remote_lines := 0
var _question: Dictionary = {}
var _question_seq := 0
var _answer: Dictionary = {}
var _last_answered := 0
var _answering := false


func setup(main_node: Node) -> void:
	main = main_node
	rete = Rete.new()
	rete.name = "Rete"
	add_child(rete)
	rete.evento.connect(_on_event)


func available() -> bool:
	return rete != null and rete.available()


func is_remote(side: int) -> bool:
	return active and side == remote_side


## Apre una stanza e aspetta l'avversario. `side` e' la parte di chi apre.
func host(side: int, player_name: String) -> void:
	my_side = side
	my_name = player_name
	active = false
	waiting = true
	rete.open_room()


## Entra nella stanza di chi ha aperto: la parte la decide lui.
func join(code: String, player_name: String) -> void:
	my_name = player_name
	active = false
	waiting = true
	rete.join_room(code, player_name)


func leave() -> void:
	if rete != null:
		rete.close()
	active = false
	waiting = false
	room_code = ""
	remote_side = -1
	status_changed.emit()


## Una riga scritta nel registro di questo schermo: viaggia verso l'altro.
##
## Viaggiano solo le righe di chi sta giocando: i rifiuti e gli avvisi che
## l'interfaccia scrive a chi tocca qualcosa fuori turno restano sul suo
## schermo, e cosi' le righe di servizio della rete (`_say`).
func note_line(text: String) -> void:
	if not active or _injecting:
		return
	if not _driver and (main.get("state") as GameState).initiative != my_side:
		return
	_lines.append(text)
	_lines_total += 1
	if _lines.size() > NetDoc.TAIL * 2:
		_lines = _lines.slice(_lines.size() - NetDoc.TAIL)
	_dirty_doc = true


## Una scelta che spetta all'altro giocatore. Ritorna l'indice dell'opzione.
func ask_remote(title: String, text: String, options: Array) -> int:
	_question_seq += 1
	var plain: Array = []
	for o_v: Variant in options:
		var o: Dictionary = o_v
		plain.append({"label": String(o.get("label", "")),
			"detail": String(o.get("detail", ""))})
	_question = {"id": _question_seq, "titolo": title, "testo": text,
		"opzioni": plain}
	_publish()
	var relay := func(choice: int) -> void:
		main.call("_complete_status_choice", 1000 + choice)
	answered.connect(relay)
	var r: int = await main.call("_status_choose",
		"In attesa di %s" % peer_name,
		"%s\n[i]La scelta e' sua: e' arrivata sul suo schermo.[/i]" % text,
		[{"label": "Rispondo io al suo posto",
			"detail": "se non e' piu' collegato, o se ve lo siete detti a voce"}],
		false)
	answered.disconnect(relay)
	_question = {}
	_dirty_doc = true
	if r >= 1000:
		return r - 1000
	return await main.call("_status_choose", title, text, options, false)


## Scrive nel registro di questo schermo una riga che non deve viaggiare.
func _say(text: String) -> void:
	_injecting = true
	main.call("_msg", text)
	_injecting = false


func _process(_delta: float) -> void:
	if not active:
		return
	if Time.get_ticks_msec() - _published_at < PUBLISH_EVERY_MS:
		return
	_published_at = Time.get_ticks_msec()
	_look_for_changes()
	if _dirty_state or _dirty_doc:
		_publish()


## Lo stato e' cambiato da quando l'ho mandato o ricevuto?
##
## Non ci si fida del segnale `changed`: le regole di core/ cambiano lo stato
## senza sempre emetterlo (Passare, per dirne una), e una mossa non segnalata
## sarebbe una mossa che l'avversario non vede mai. Si confronta invece
## l'impronta dello stato intero, un paio di volte al secondo e solo per chi
## sta giocando.
func _look_for_changes() -> void:
	if _applying:
		return
	var state: GameState = main.get("state")
	# `_driver` copre l'ultimo cambiamento di chi ha appena passato la mano:
	# e' proprio quello che l'altro deve ricevere per poter cominciare.
	if not (_driver or state.initiative == my_side):
		return
	var print := state.to_dict().hash()
	if print != _state_print:
		_state_print = print
		_dirty_state = true


func _publish() -> void:
	if rete == null or not active:
		return
	var state: GameState = main.get("state")
	var scenario: Scenario = main.get("scenario")
	var with_state := _dirty_state
	if with_state:
		rev += 1
	var doc := NetDoc.build(rev, my_side, my_name,
		scenario.id if scenario != null else "",
		state.to_dict() if with_state else {}, _lines, _lines_total,
		_question, _answer)
	rete.publish(JSON.stringify(doc))
	if with_state:
		_state_print = state.to_dict().hash()
	_dirty_state = false
	_dirty_doc = false
	_published_at = Time.get_ticks_msec()
	_driver = state.initiative == my_side


func _on_event(e: Dictionary) -> void:
	match String(e.get("e", "")):
		"stanza":
			room_code = String(e.get("codice", ""))
			_say(("Stanza aperta: il codice e' %s. Dallo "
				+ "all'avversario, che entra dal Menu, \"Partita in rete: entra "
				+ "con un codice\".") % room_code)
			status_changed.emit()
		"ospite":
			peer_name = String(e.get("nome", "l'avversario"))
			remote_side = 1 - my_side
			active = true
			waiting = false
			_driver = true
			_dirty_state = true
			_say("%s e' entrato: gioca la %s. Si comincia."
				% [peer_name, Initiative.side_name(remote_side)])
			_publish()
			status_changed.emit()
		"dentro":
			room_code = String(e.get("codice", ""))
			_say("Sei nella stanza %s: arriva la partita." % room_code)
			status_changed.emit()
		"doc":
			_on_doc(NetDoc.parse(String(e.get("j", ""))))
		"uscito":
			_say("%s ha lasciato la stanza." % peer_name)
		"connessione":
			if not bool(e.get("ok", true)) and active:
				_say("Rete: collegamento perso. Si riprende da "
					+ "solo appena torna.")
		"errore":
			waiting = false
			_say("Rete: %s." % String(e.get("msg", "errore")))
			status_changed.emit()
	main.call("_refresh")


func _on_doc(doc: Dictionary) -> void:
	if doc.is_empty():
		return
	if not active:
		# Il primo documento di chi ha aperto la stanza: dice che parte gioca
		# lui, e quindi quale resta a me.
		remote_side = int(doc.get("lato", 0))
		my_side = 1 - remote_side
		peer_name = String(doc.get("nome", "l'avversario"))
		active = true
		waiting = false
		_say("Partita in rete con %s: tu giochi la %s."
			% [peer_name, Initiative.side_name(my_side)])
		status_changed.emit()
	elif String(doc.get("nome", "")) != "":
		peer_name = String(doc.get("nome", ""))
	if NetDoc.carries_newer_state(doc, rev):
		_applying = true
		main.call("_net_apply_state", String(doc.get("scenario", "")), doc["stato"])
		rev = int(doc.get("rev", rev))
		_applying = false
		_dirty_state = false
		_state_print = (main.get("state") as GameState).to_dict().hash()
		_driver = (main.get("state") as GameState).initiative == my_side
	for line_v: Variant in NetDoc.new_lines(doc, _seen_remote_lines):
		_say(String(line_v))
	_seen_remote_lines = NetDoc.lines_total(doc)
	if not _question.is_empty():
		var choice := NetDoc.answer_to(doc, int(_question["id"]))
		if choice >= 0:
			answered.emit(choice)
	var open := NetDoc.open_question(doc, _last_answered)
	if not open.is_empty() and not _answering:
		_answer_question(open)


func _answer_question(question: Dictionary) -> void:
	_answering = true
	var choice: int = await main.call("_status_choose",
		String(question.get("titolo", "Scelta")),
		String(question.get("testo", "")), question.get("opzioni", []), false)
	_last_answered = int(question.get("id", 0))
	_answer = {"id": _last_answered, "scelta": choice}
	_answering = false
	_publish()
