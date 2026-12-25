class_name Session
extends RefCounted

## Ponte fra la schermata iniziale e la partita.
##
## Serve solo a portare la scelta dello scenario da una scena all'altra:
## change_scene_to_packed() non permette di impostare proprieta' sul nodo prima
## che parta il suo _ready(), quindi la scelta si parcheggia qui.

static var scenario_id: String = ""
static var seed_value: int = 0

## Regole Avanzate di Battaglia: si accettano prima di cominciare e valgono per
## tutta la partita. Vive qui e non in GameState solo per arrivare dalla
## schermata iniziale; GameState ne tiene la propria copia, che e' quella che
## finisce nel salvataggio.
## Le Battaglie avanzate sono l'esperienza completa e il valore predefinito.
## La schermata iniziale permette comunque di disattivarle per giocare il
## regolamento base.
static var advanced_battle: bool = true

## Regole Opzionali scelte nella schermata iniziale (RB p.62): chiave -> bool.
## Come per le Battaglie avanzate, la copia che conta e' quella di GameState.
static var optional_rules: Dictionary = {}

## La parte che gioca il computer negli scenari a due giocatori: -1 nessuna,
## altrimenti TaskForce.Side. Scelta nella schermata iniziale.
static var computer_side: int = -1

## Salvataggio da riprendere appena la scena di gioco e' pronta, o "".
static var resume_path: String = ""

## Le scelte di schieramento che il fascicolo lascia al giocatore (una Task
## Force in uno di due esagoni, la Base Aerea a Trondheim o a Narvik) si
## chiedono all'inizio. Una prova automatica che non le riguarda le spegne: lo
## scenario parte allora con la prima alternativa stampata.
static var ask_setup_choices: bool = true


static func start(p_scenario_id: String, p_seed: int = 0) -> void:
	scenario_id = p_scenario_id
	seed_value = p_seed if p_seed != 0 else int(Time.get_unix_time_from_system())


static func has_choice() -> bool:
	return scenario_id != ""
