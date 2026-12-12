extends SceneTree
## Prova dei gesti con le dita sulla mappa (partita vera, eventi passati da Input come su iPad):
## un dito sposta la mappa, due dita pizzicano, e dopo un pizzico il dito rimasto non sposta la mappa
## e non diventa un clic finche' non si alzano tutte le dita (la mappa non salta).
## La mappa 2D non ha la rotazione.
## godot --headless --path . -s tests/prova_tocco.gd

var errori := 0
var ok_n := 0
var m: Node        # schermata principale
var cam: MapCamera

func controlla(ok: bool, cosa: String) -> void:
	print(("OK    " if ok else "ERRORE ") + cosa)
	if ok:
		ok_n += 1
	else:
		errori += 1

## gli eventi arrivano in coordinate della finestra (senza schermo e' piccola e il gioco e' scalato)
func finestra(p: Vector2) -> Vector2:
	return root.get_final_transform() * p

func tocca(i: int, p: Vector2, giu: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = i
	e.position = finestra(p)
	e.pressed = giu
	Input.parse_input_event(e)
	await process_frame

func trascina(i: int, da: Vector2, a: Vector2) -> void:
	var passi := 10
	for k in passi:
		var e := InputEventScreenDrag.new()
		e.index = i
		var p0 := da.lerp(a, float(k) / passi)
		var p1 := da.lerp(a, float(k + 1) / passi)
		e.position = finestra(p1)
		e.relative = finestra(p1) - finestra(p0)
		Input.parse_input_event(e)
		await process_frame

func _initialize() -> void:
	Session.scenario_id = "Op5 Rheinubung"
	Session.advanced_battle = false
	Session.resume_path = ""
	m = (load("res://ui/main.tscn") as PackedScene).instantiate()
	root.add_child(m)
	for k in 25:
		await process_frame
	cam = m.cam
	cam.zoom_by(2.0)
	for k in 5:
		await process_frame
	var rect: Rect2 = m._map_container.get_global_rect()
	var c: Vector2 = rect.position + rect.size * Vector2(0.62, 0.62)   # mare libero, lontano dai pulsanti
	var tf = m.selected_tf

	# (b) due dita, pizzico, poi si stacca un dito e si trascina l'altro: la mappa non si muove
	var a := c + Vector2(-80, 0)
	var b := c + Vector2(80, 0)
	await tocca(0, a, true)
	await tocca(1, b, true)
	var z0: float = cam.zoom.x
	await trascina(1, b, b + Vector2(50, 0))
	await tocca(1, b + Vector2(50, 0), false)
	var prima: Vector2 = cam.position
	var zp: float = cam.zoom.x
	await trascina(0, a, a + Vector2(-100, -60))
	controlla(cam.position.distance_to(prima) < 0.5 and is_equal_approx(cam.zoom.x, zp), "2D: staccando un dito la mappa non salta (mossa di %.1f)" % cam.position.distance_to(prima))
	await tocca(0, a + Vector2(-100, -60), false)
	controlla(m.selected_tf == tf, "2D: alzando l'ultimo dito dopo il pizzico non parte un clic")
	# (d) il pizzico ha ingrandito
	controlla(zp > z0 * 1.15, "2D: il pizzico ingrandisce (%.3f -> %.3f)" % [z0, zp])
	# (c) un dito solo sposta la mappa
	for k in 3:
		await process_frame
	prima = cam.position
	await tocca(0, c, true)
	await trascina(0, c, c + Vector2(-120, -80))
	await tocca(0, c + Vector2(-120, -80), false)
	controlla(cam.position.distance_to(prima) > 20.0, "2D: un dito sposta la mappa (spostata di %.0f)" % cam.position.distance_to(prima))

	print("PROVA TOCCO: %d verifiche passate, " % ok_n, "tutto a posto" if errori == 0 else "%d errori" % errori)
	quit(1 if errori > 0 else 0)
