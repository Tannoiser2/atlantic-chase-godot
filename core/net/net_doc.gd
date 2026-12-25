class_name NetDoc
extends RefCounted

## Il documento che i due giocatori di una partita in rete si scambiano.
##
## Ognuno scrive il suo nella propria stanza e legge quello dell'altro (vedi
## web/js/ponte.js). La stanza tiene solo l'ULTIMO documento, quindi un
## documento non e' un messaggio: e' una fotografia, e chi la riceve deve poter
## capire da sola che cosa c'e' di nuovo.
##
##   rev      numero dello stato. Lo aumenta solo chi lo cambia, cioe' chi ha
##            l'Iniziativa; chi riceve applica lo stato solo se e' piu' nuovo
##            del suo. Uno stato piu' vecchio in arrivo non e' un errore: e'
##            l'ultima fotografia di chi nel frattempo ha passato la mano.
##   stato    lo stato di gioco intero (GameState.to_dict), o assente quando
##            il documento porta solo una domanda o una risposta.
##   righe    le ultime righe di registro scritte da chi manda, con il numero
##            totale: chi riceve aggiunge solo quelle che non ha ancora visto.
##   domanda  una scelta che spetta all'altro giocatore: { id, titolo, testo,
##            opzioni }. Resta nel documento finche' non arriva la risposta.
##   risposta { id, scelta }: la risposta alla domanda con quell'id.
##
## Questa classe e' pura: costruisce e legge dizionari, non conosce ne' la rete
## ne' la vista. La provano i test.

## Quante righe di registro viaggiano in un documento.
const TAIL := 40


static func build(rev: int, side: int, name: String, scenario_id: String,
		state: Dictionary, lines: Array, lines_total: int,
		question: Dictionary, answer: Dictionary) -> Dictionary:
	var doc := {
		"v": 1,
		"rev": rev,
		"lato": side,
		"nome": name,
		"scenario": scenario_id,
		"righe": {"n": lines_total, "coda": tail(lines)},
	}
	if not state.is_empty():
		doc["stato"] = state
	if not question.is_empty():
		doc["domanda"] = question
	if not answer.is_empty():
		doc["risposta"] = answer
	return doc


static func tail(lines: Array) -> Array:
	if lines.size() <= TAIL:
		return lines.duplicate()
	return lines.slice(lines.size() - TAIL)


static func parse(text: String) -> Dictionary:
	# JSON.parse_string scrive un errore in console per ogni testo che non e'
	# JSON: qui un testo qualunque e' un caso previsto, non un errore.
	var json := JSON.new()
	if json.parse(text) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return {}
	var doc: Dictionary = json.data
	if int(doc.get("v", 0)) != 1:
		return {}
	return doc


## Lo stato del documento va applicato? Solo se c'e' ed e' piu' nuovo.
static func carries_newer_state(doc: Dictionary, local_rev: int) -> bool:
	return doc.has("stato") and typeof(doc["stato"]) == TYPE_DICTIONARY \
		and int(doc.get("rev", 0)) > local_rev


## Le righe di registro del documento che chi riceve non ha ancora visto.
## `seen` e' il totale che aveva visto l'ultima volta. Se ne sono passate piu'
## di quante ne porta la coda, quelle in mezzo sono perse e si prende la coda
## intera: meglio un buco dichiarato che righe ripetute.
static func new_lines(doc: Dictionary, seen: int) -> Array:
	var block: Dictionary = doc.get("righe", {})
	var total := int(block.get("n", 0))
	var coda: Array = block.get("coda", [])
	var fresh := total - seen
	if fresh <= 0:
		return []
	if fresh >= coda.size():
		return coda.duplicate()
	return coda.slice(coda.size() - fresh)


static func lines_total(doc: Dictionary) -> int:
	return int((doc.get("righe", {}) as Dictionary).get("n", 0))


## Una domanda nuova per chi riceve? `last_id` e' l'ultima a cui ha risposto.
static func open_question(doc: Dictionary, last_id: int) -> Dictionary:
	var q: Variant = doc.get("domanda", null)
	if typeof(q) != TYPE_DICTIONARY:
		return {}
	if int((q as Dictionary).get("id", 0)) <= last_id:
		return {}
	return q


## La risposta alla domanda `id`, o -1 se il documento non la porta.
static func answer_to(doc: Dictionary, id: int) -> int:
	var a: Variant = doc.get("risposta", null)
	if typeof(a) != TYPE_DICTIONARY:
		return -1
	if int((a as Dictionary).get("id", 0)) != id:
		return -1
	return int((a as Dictionary).get("scelta", -1))
