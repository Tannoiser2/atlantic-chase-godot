class_name MapCamera
extends Camera2D

## Camera della mappa principale: trascinamento, zoom verso il cursore, limiti.
##
## La mappa e' 4203x2763, quindi il vincolo ai bordi conta: senza di esso e'
## facilissimo perdersi nel vuoto nero e non ritrovare l'Atlantico.

@export var min_zoom := 0.12
@export var max_zoom := 2.5
@export var zoom_step := 1.12
@export var keyboard_pan_speed := 900.0

var map_size := Vector2(4203, 2763)

## Vero da quando il giocatore sposta o ingrandisce la vista di persona. Finche'
## e' falso, chi usa la camera puo' reinquadrare la mappa senza togliergli
## niente; dopo, la vista e' sua e non si tocca.
var user_moved := false

var _dragging := false
var _drag_anchor := Vector2.ZERO
var _target_zoom := 1.0

## Touch: due dita spostano la mappa, e allontanandole o avvicinandole si
## zooma. Con un dito solo il gesto resta al gioco (selezione e disegno della
## Traiettoria), altrimenti si trascinerebbe la mappa invece di tracciare.
## Dopo un gesto a due dita, il dito rimasto non sposta la mappa (e non diventa un clic)
## finche' non si alzano tutte le dita: cosi' la mappa non salta quando si staccano.
var tocco := ToccoMappa.new()


func _ready() -> void:
	_target_zoom = zoom.x
	set_process(true)


## Vero mentre ci sono due o piu' dita sullo schermo, e dopo un gesto a due dita
## finche' non si alzano tutte (il dito rimasto non sposta e non clicca).
##
## Serve perche' Godot, per compatibilita', genera ANCHE eventi di mouse dal
## primo dito: senza questo controllo un pinch comincerebbe a disegnare una
## Traiettoria mentre si zooma. Chi gestisce il gioco lo interroga e ignora il
## mouse finche' e' vero.
func multitouch_active() -> bool:
	return tocco.attivo() and (tocco.tocchi.size() >= 2 or tocco._multiplo)


func setup(p_map_size: Vector2) -> void:
	user_moved = false
	map_size = p_map_size
	# parte inquadrando tutta la mappa
	var vp := get_viewport_rect().size
	var fit: float = minf(vp.x / map_size.x, vp.y / map_size.y)
	min_zoom = minf(min_zoom, fit * 0.9)
	_target_zoom = fit
	zoom = Vector2(fit, fit)
	position = map_size * 0.5
	_clamp_position()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		var g := tocco.evento(event)
		if event is InputEventScreenDrag and g["dita"] >= 2:
			# il punto della mappa sotto le dita resta sotto le dita
			if g["zoom"] != 1.0:
				_zoom_at(g["centro"] - g["sposta"], g["zoom"])
			if g["sposta"] != Vector2.ZERO:
				pan_pixels(g["sposta"])
		if multitouch_active():
			get_viewport().set_input_as_handled()
		return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_MIDDLE:
			_dragging = mb.pressed
			_drag_anchor = mb.position
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at(mb.position, zoom_step)
			get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at(mb.position, 1.0 / zoom_step)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		user_moved = true
		position -= mm.relative / zoom.x
		_clamp_position()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	var dir := Vector2(
		Input.get_action_strength("pan_right") - Input.get_action_strength("pan_left"),
		Input.get_action_strength("pan_down") - Input.get_action_strength("pan_up"))
	if dir != Vector2.ZERO:
		user_moved = true
		position += dir.normalized() * keyboard_pan_speed * delta / zoom.x
		_clamp_position()
	# zoom morbido
	var z: float = lerpf(zoom.x, _target_zoom, clampf(delta * 14.0, 0.0, 1.0))
	if absf(z - zoom.x) > 0.0001:
		zoom = Vector2(z, z)
		_clamp_position()


## Zoom mantenendo fermo il punto sotto il cursore: senza questo, zoomare su un
## dettaglio richiede di ricentrare a mano ogni volta.
func _zoom_at(screen_pos: Vector2, factor: float) -> void:
	user_moved = true
	var before := get_canvas_transform().affine_inverse() * screen_pos
	_target_zoom = clampf(_target_zoom * factor, min_zoom, max_zoom)
	zoom = Vector2(_target_zoom, _target_zoom)
	var after := get_canvas_transform().affine_inverse() * screen_pos
	position += before - after
	_clamp_position()


func _clamp_position() -> void:
	var half := get_viewport_rect().size * 0.5 / zoom.x
	var min_x: float = minf(half.x, map_size.x * 0.5)
	var max_x: float = maxf(map_size.x - half.x, map_size.x * 0.5)
	var min_y: float = minf(half.y, map_size.y * 0.5)
	var max_y: float = maxf(map_size.y - half.y, map_size.y * 0.5)
	position.x = clampf(position.x, min_x, max_x)
	position.y = clampf(position.y, min_y, max_y)


## Inquadra un rettangolo della mappa, con un po' d'aria intorno.
##
## La mappa stampata porta a destra la Mappa di Battaglia e le tabelle: a
## inquadrarla tutta, il mare in cui si gioca occupava meta' dello schermo.
func frame_rect(r: Rect2) -> void:
	var vp := get_viewport_rect().size
	if r.size.x <= 0.0 or r.size.y <= 0.0 or vp.x <= 0.0:
		return
	var fit: float = minf(vp.x / r.size.x, vp.y / r.size.y) * 0.97
	_target_zoom = clampf(fit, min_zoom, max_zoom)
	zoom = Vector2(_target_zoom, _target_zoom)
	position = r.get_center()
	_clamp_position()


## Sposta la vista di tanti pixel di schermo (trascinamento col dito).
func pan_pixels(relative: Vector2) -> void:
	user_moved = true
	position -= relative / zoom.x
	_clamp_position()


## Zoom dal centro della vista, per i pulsanti + e -.
func zoom_by(factor: float) -> void:
	_zoom_at(get_viewport_rect().size * 0.5, factor)


func world_from_screen(screen_pos: Vector2) -> Vector2:
	return get_canvas_transform().affine_inverse() * screen_pos


func focus_on(world_pos: Vector2) -> void:
	position = world_pos
	_clamp_position()
