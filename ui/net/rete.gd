class_name Rete
extends Node

## Il ponte fra il gioco e la pagina web (web/js/ponte.js): due stanze su
## Firebase, una per giocatore. Fuori dal browser la rete vera non c'e'; per
## le prove esiste il collegamento FINTO fra due istanze nello stesso
## processo, che percorre lo stesso identico protocollo senza passare da
## nessuna pagina.

signal evento(e: Dictionary)

var _ac: JavaScriptObject = null
var _peer: Rete = null
var _fake_code := ""


func _ready() -> void:
	if OS.has_feature("web"):
		_ac = JavaScriptBridge.get_interface("AC")


func available() -> bool:
	return _ac != null or _peer != null


func _process(_delta: float) -> void:
	if _ac == null:
		return
	var raw: Variant = _ac.preleva()
	if raw == null or str(raw) == "" or str(raw) == "[]":
		return
	var events: Variant = JSON.parse_string(str(raw))
	if typeof(events) != TYPE_ARRAY:
		return
	for e_v: Variant in events:
		if typeof(e_v) == TYPE_DICTIONARY:
			evento.emit(e_v)


## Collega due ponti fra loro, senza rete. Solo per le prove.
static func link_fake(a: Rete, b: Rete) -> void:
	a._peer = b
	b._peer = a
	a._fake_code = "AAAA"
	b._fake_code = "BBBB"


func open_room() -> void:
	if _ac != null:
		_ac.apri()
	elif _peer != null:
		_emit_later({"e": "stanza", "codice": _fake_code, "uid": _fake_code})


func join_room(code: String, player_name: String) -> void:
	if _ac != null:
		_ac.entra(code, player_name)
	elif _peer != null:
		if code.to_upper() != _peer._fake_code:
			_emit_later({"e": "errore", "msg": "la stanza %s non esiste" % code})
			return
		_emit_later({"e": "dentro", "codice": _peer._fake_code,
			"mia": _fake_code, "uid": _fake_code})
		_peer._emit_later({"e": "ospite", "nome": player_name, "stanza": _fake_code})


func publish(text: String) -> void:
	if _ac != null:
		_ac.pubblica(text)
	elif _peer != null:
		_peer._emit_later({"e": "doc", "j": text})


func close() -> void:
	if _ac != null:
		_ac.chiudi()


## Chiede un testo al giocatore con la finestra del browser.
func ask_text(question: String, proposal: String = "") -> String:
	if _ac != null:
		var r: Variant = _ac.chiedi(question, proposal)
		return "" if r == null else str(r)
	return proposal


func remember(key: String, value: String) -> void:
	if _ac != null:
		_ac.salva(key, value)


func recall(key: String) -> String:
	if _ac != null:
		var r: Variant = _ac.carica(key)
		return "" if r == null else str(r)
	return ""


func _emit_later(e: Dictionary) -> void:
	evento.emit.call_deferred(e)
