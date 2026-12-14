extends Node
## Quickdrive VR MOD (OpenXR)
## Non-destructive Godot 4 Autoload MOD for Steam Quickdrive.
##
## Features:
##   - OpenXR stereo rendering with camera position locked to the non-VR camera position
##     (regardless of head position), linking only head orientation (rotation) to the HMD
##   - Disables Quickdrive's screen-locked cabin shader (seat_clip) in VR so the car interior
##     never tilts or follows headset rotation
##   - Full native OpenXR action map for Steam Frame Controllers (+ Oculus Touch / Generic):
##       View button            -> Back (Reset Car / Restart, vanilla default)
##       A / B / X / Y          -> A / B / X / Y (vanilla default)
##       D-pad Up/Down/Left/Right -> D-pad (vanilla default)
##       LB / RB (Bumper/Grip)  -> LB / RB (vanilla default)
##       LT / RT (Triggers)     -> Brake / Accelerate (vanilla default)
##       Left / Right Stick     -> Steering / Menu (instant stop on release, no sticky drift)
##       L3 + R3                -> Recenter VR forward direction
##   - Right VR controller laser pointer for direct point-and-click operation on menus

const MOD_VERSION := "1.8.0"
const CONFIG_PATH := "user://quickdrive_vr_config.cfg"
const DEFAULT_SEAT_OFFSET := Vector3(0.0, 0.0, -0.08)

const HUD_WIDTH := 2.15
const HUD_HEIGHT := 2.15 * (1080.0 / 1920.0)
const HUD_RADIUS := 3.6

enum HorizonMode {
	SOFT_LOCK = 0,   # 70% horizon stabilized, 30% car tilt (recommended)
	FULL_LOCK = 1,   # 100% horizon stabilized (maximum comfort)
	CAR_LOCK = 2,    # 100% locked to vehicle pitch/roll
}

enum HudMode {
	CAR_FIXED = 0,   # Fixed in front of vehicle / camera direction
	HEAD_FOLLOW = 1, # Follows HMD gaze gently
	HIDDEN = 2,      # Hidden during driving
}


## Runs at priority -1000 (BEFORE Raser._process) so VR controller input
## reaches the game on the very same frame without queue buildup.
class VRInputPump extends Node:
	var owner_mod: Node = null

	func _enter_tree() -> void:
		set_process_priority(-1000)
		process_mode = Node.PROCESS_MODE_ALWAYS

	func _process(delta: float) -> void:
		if is_instance_valid(owner_mod):
			owner_mod.call("_pump_xr_input_early", delta)


# OpenXR state
var _xr_interface: XRInterface = null
var _vr_active: bool = false
var _xr_origin: XROrigin3D = null
var _xr_camera: XRCamera3D = null
var _xr_left: XRController3D = null
var _xr_right: XRController3D = null
var _input_pump: VRInputPump = null

# Laser pointer visuals (active only when menus are open and pointing at VR UI)
var _laser_mesh: MeshInstance3D = null
var _laser_dot: MeshInstance3D = null
var _laser_dot_mat: StandardMaterial3D = null
var _laser_hitting: bool = false
var _laser_trigger_down: bool = false
var _laser_last_uv: Vector2 = Vector2(-1.0, -1.0)

# Game references
var _raser: Node = null
var _game_camera: Camera3D = null
var _original_cam_near: float = 0.12

# VR HUD (2D CanvasLayer -> SubViewport -> Curved 3D Screen)
var _ui_viewport: SubViewport = null
var _ui_mesh: MeshInstance3D = null
var _ui_material: StandardMaterial3D = null
var _captured_layers: Array[Dictionary] = [] # [{ "node": CanvasLayer, "parent": Node }]
var _ui_scan_timer: float = 0.0
var _is_forwarding_input: bool = false
var _is_emitting_virtual_xr: bool = false

# 3D Toast notification inside VR
var _toast_label: Label3D = null
var _toast_timer: float = 0.0

# Orientation recenter & optional manual offset (position is locked slightly forward of non-VR camera)
var _recenter_yaw: float = 0.0
var _needs_initial_recenter: bool = true
var _seat_offset: Vector3 = DEFAULT_SEAT_OFFSET

# Comfort & UI settings (saved to config)
var _horizon_mode: int = HorizonMode.SOFT_LOCK
var _hud_mode: int = HudMode.CAR_FIXED
var _hud_distance: float = 1.65
var _hud_scale: float = 1.0
var _hud_height: float = 0.02
var _hide_driver_body: bool = false
var _auto_enable_vr: bool = true

# Controller & menu state
var _gamepad_recenter_latched: bool = false
var _xr_recenter_latched: bool = false
var _head_hud_basis: Basis = Basis.IDENTITY

# OpenXR -> Vanilla Gamepad state tracking
var _prev_xr_axes: Dictionary = {}    # int (JoyAxis) -> float
var _prev_xr_buttons: Dictionary = {} # int (JoyButton) -> bool
var _xr_axes_active: Dictionary = {}  # int (JoyAxis) -> bool
var _physical_pad_active_until: int = 0

# Live VR diagnostic mode (-- --vr-diag)
var _diag_mode: bool = false
var _diag_timer: float = 0.0
var _diag_focused_timer: float = 0.0
var _diag_focused: bool = false
var _diag_frames: int = 0
var _diag_max_pos_err: float = 0.0
var _diag_left_seen: bool = false
var _diag_right_seen: bool = false
var _diag_reported: bool = false
# Stick-to-UI navigation (single source of truth for stick menu nav, stops immediately on release)
var _stick_nav_dir: Vector2i = Vector2i.ZERO
var _stick_nav_timer: float = 0.0
var _stick_nav_initial: bool = true
var _menu_visible_cached: bool = true
var _menu_check_timer: float = 0.0


func _enter_tree() -> void:
	# Run camera sync AFTER Raser._process so camera transform and seat_eye override are applied last
	process_priority = 1000
	process_mode = Node.PROCESS_MODE_ALWAYS
	print("[QuickdriveVR] v%s loaded." % MOD_VERSION)


func _ready() -> void:
	_load_config()
	_input_pump = VRInputPump.new()
	_input_pump.name = "QuickdriveVRInputPump"
	_input_pump.owner_mod = self
	add_child(_input_pump)
	call_deferred("_deferred_init")


func _deferred_init() -> void:
	_raser = get_tree().root.get_node_or_null("Raser")
	_diag_mode = "--vr-diag" in OS.get_cmdline_user_args()

	if _raser != null:
		var builtin_vr = _raser.get("_vr")
		if builtin_vr != null and builtin_vr.get("_on") == true:
			print("[QuickdriveVR] Built-in Raser._vr is active; QuickdriveVR will stay on standby.")
			return

	var launch_mode := _detect_launch_mode()
	if launch_mode == "off":
		print("[QuickdriveVR] Non-VR mode selected via launch options. Staying inactive.")
		return

	var oxr := XRServer.find_interface("OpenXR")
	var oxr_ready := (oxr != null and oxr.is_initialized())

	if launch_mode == "on" or oxr_ready:
		print("[QuickdriveVR] VR mode selected via launch options (engine_xr_ready=%s)." % str(oxr_ready))
		_enable_vr()
	else:
		if bool(ProjectSettings.get_setting("xr/openxr/enabled", false)) and _auto_enable_vr:
			_enable_vr()
		else:
			print("[QuickdriveVR] Launched in Non-VR mode (pass --xr-mode on to launch in VR).")


func _detect_launch_mode() -> String:
	var all_args: PackedStringArray = []
	all_args.append_array(OS.get_cmdline_args())
	all_args.append_array(OS.get_cmdline_user_args())

	var i := 0
	while i < all_args.size():
		var arg := all_args[i].to_lower()
		if arg == "--xr-mode" and i + 1 < all_args.size():
			var val := all_args[i + 1].to_lower()
			if val == "on":
				return "on"
			elif val == "off":
				return "off"
			i += 2
			continue
		elif arg == "--xr-mode=on" or arg == "--vr-mod":
			return "on"
		elif arg == "--xr-mode=off" or arg == "--novr" or arg == "--flat":
			return "off"
		i += 1
	return "default"


func _exit_tree() -> void:
	_disable_vr()
	_save_config()


# ==============================================================================
# OpenXR Lifecycle
# ==============================================================================

func _enable_vr() -> bool:
	if _vr_active:
		return true

	_xr_interface = XRServer.find_interface("OpenXR")
	if _xr_interface == null:
		push_warning("[QuickdriveVR] OpenXR interface not found in XRServer.")
		return false

	if not _xr_interface.is_initialized():
		var ok := _xr_interface.initialize()
		if not ok:
			print("[QuickdriveVR] OpenXR could not initialize (HMD not connected or runtime offline). Running in flat mode. Press F2 to retry.")
			return false

	# IMPORTANT: Do NOT connect "pose_recentered" from SteamVR/OpenXR.
	_connect_xr_signal("session_begun", _on_xr_session_begun)
	_connect_xr_signal("session_focussed", _on_xr_session_focussed)

	# IMPORTANT: Do NOT call DisplayServer.window_set_vsync_mode() at runtime here.
	Engine.max_fps = 0

	var root_vp := get_tree().root
	root_vp.physics_object_picking = false
	root_vp.use_xr = true

	_create_xr_rig()
	_create_ui_projection()
	_capture_canvas_layers()
	_apply_driver_visibility()

	_vr_active = true
	_needs_initial_recenter = true
	_menu_visible_cached = true
	print("[QuickdriveVR] OpenXR VR mode ENABLED (v%s: seat_clip disabled, View=Restart, laser menus)." % MOD_VERSION)
	_show_toast("Quickdrive VR ON  |  L3+R3 or F1: Recenter  |  F3: Horizon  |  F4: HUD")
	return true


func _disable_vr() -> void:
	if not _vr_active:
		return

	_vr_active = false
	_hide_laser()
	_release_virtual_xr_inputs()
	_restore_canvas_layers()

	var root_vp := get_tree().root
	if is_instance_valid(root_vp):
		root_vp.use_xr = false

	if is_instance_valid(_game_camera):
		_game_camera.current = true

	if is_instance_valid(_ui_mesh):
		_ui_mesh.queue_free()
		_ui_mesh = null
	if is_instance_valid(_ui_viewport):
		_ui_viewport.queue_free()
		_ui_viewport = null
	if is_instance_valid(_xr_origin):
		_xr_origin.queue_free()
		_xr_origin = null
		_xr_camera = null
		_xr_left = null
		_xr_right = null
		_laser_mesh = null
		_laser_dot = null
		_laser_dot_mat = null
		_toast_label = null

	if _hide_driver_body:
		_set_driver_nodes_visible(true)

	print("[QuickdriveVR] VR mode DISABLED (flat screen restored).")


func _connect_xr_signal(sig_name: StringName, callable: Callable) -> void:
	if _xr_interface != null and _xr_interface.has_signal(sig_name):
		if not _xr_interface.is_connected(sig_name, callable):
			_xr_interface.connect(sig_name, callable)


func _on_xr_session_begun() -> void:
	print("[QuickdriveVR] OpenXR session begun.")
	if not _vr_active:
		_needs_initial_recenter = true


func _on_xr_session_focussed() -> void:
	print("[QuickdriveVR] OpenXR session focussed.")
	_diag_focused = true


# ==============================================================================
# XR Rig, Controllers, Laser Pointer & Curved 3D HUD Screen
# ==============================================================================

func _create_xr_rig() -> void:
	if is_instance_valid(_xr_origin):
		return

	_xr_origin = XROrigin3D.new()
	_xr_origin.name = "QuickdriveVROrigin"

	_xr_camera = XRCamera3D.new()
	_xr_camera.name = "QuickdriveVRCamera"
	_xr_camera.near = 0.04
	_xr_camera.far = 6000.0
	_xr_camera.current = true
	_xr_origin.add_child(_xr_camera)

	# Left & Right OpenXR Controllers (Godot maps pose="aim" -> "aim_pose" automatically)
	_xr_left = XRController3D.new()
	_xr_left.name = "QuickdriveVRLeftHand"
	_xr_left.tracker = &"left_hand"
	_xr_left.pose = &"aim"
	_xr_origin.add_child(_xr_left)

	_xr_right = XRController3D.new()
	_xr_right.name = "QuickdriveVRRightHand"
	_xr_right.tracker = &"right_hand"
	_xr_right.pose = &"aim"
	_xr_origin.add_child(_xr_right)

	# Right controller laser beam & dot (only visible while aiming at open menus)
	_laser_mesh = MeshInstance3D.new()
	_laser_mesh.name = "QuickdriveVRLaser"
	var beam := BoxMesh.new()
	beam.size = Vector3(0.004, 0.004, 1.0)
	_laser_mesh.mesh = beam
	var beam_mat := StandardMaterial3D.new()
	beam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beam_mat.albedo_color = Color(0.25, 0.88, 1.0, 0.8)
	beam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	beam_mat.no_depth_test = true
	beam_mat.render_priority = 110
	_laser_mesh.material_override = beam_mat
	_laser_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_laser_mesh.visible = false
	_xr_right.add_child(_laser_mesh)

	_laser_dot = MeshInstance3D.new()
	_laser_dot.name = "QuickdriveVRLaserDot"
	var dot := SphereMesh.new()
	dot.radius = 0.013
	dot.height = 0.026
	_laser_dot.mesh = dot
	_laser_dot_mat = StandardMaterial3D.new()
	_laser_dot_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_laser_dot_mat.albedo_color = Color(1.0, 0.95, 0.25, 0.98)
	_laser_dot_mat.no_depth_test = true
	_laser_dot_mat.render_priority = 115
	_laser_dot.material_override = _laser_dot_mat
	_laser_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_laser_dot.visible = false
	_xr_origin.add_child(_laser_dot)

	# 3D Toast label attached to HMD gaze (bottom center)
	_toast_label = Label3D.new()
	_toast_label.name = "QuickdriveVRToast"
	_toast_label.position = Vector3(0.0, -0.24, -1.15)
	_toast_label.pixel_size = 0.0018
	_toast_label.font_size = 32
	_toast_label.outline_size = 8
	_toast_label.modulate = Color(1.0, 1.0, 1.0, 0.95)
	_toast_label.outline_modulate = Color(0.0, 0.0, 0.0, 0.9)
	_toast_label.no_depth_test = true
	_toast_label.render_priority = 120
	_toast_label.visible = false
	_xr_camera.add_child(_toast_label)

	var parent: Node = _raser if is_instance_valid(_raser) else get_tree().root
	parent.add_child(_xr_origin)


func _create_ui_projection() -> void:
	if is_instance_valid(_ui_viewport):
		return

	_ui_viewport = SubViewport.new()
	_ui_viewport.name = "QuickdriveVRUIViewport"
	_ui_viewport.size = Vector2i(1920, 1080)
	_ui_viewport.transparent_bg = true
	_ui_viewport.handle_input_locally = true
	_ui_viewport.gui_embed_subwindows = true
	_ui_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_ui_viewport)

	_ui_mesh = MeshInstance3D.new()
	_ui_mesh.name = "QuickdriveVRUIScreen"
	_ui_mesh.mesh = _build_curved_quad_mesh(HUD_WIDTH, HUD_HEIGHT, HUD_RADIUS, 28)
	_ui_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_ui_material = StandardMaterial3D.new()
	_ui_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ui_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ui_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_ui_material.no_depth_test = true
	_ui_material.render_priority = 100
	_ui_material.albedo_texture = _ui_viewport.get_texture()
	_ui_mesh.material_override = _ui_material

	_xr_origin.add_child(_ui_mesh)
	_update_ui_mesh_placement(1.0)


func _build_curved_quad_mesh(width: float, height: float, radius: float, segments: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var half_angle := (width / radius) * 0.5
	var half_h := height * 0.5

	for i in range(segments):
		var t0 := float(i) / float(segments)
		var t1 := float(i + 1) / float(segments)
		var a0 := lerpf(-half_angle, half_angle, t0)
		var a1 := lerpf(-half_angle, half_angle, t1)

		var x0 := sin(a0) * radius
		var z0 := radius - cos(a0) * radius
		var x1 := sin(a1) * radius
		var z1 := radius - cos(a1) * radius

		var v_tl := Vector3(x0, half_h, z0)
		var v_tr := Vector3(x1, half_h, z1)
		var v_bl := Vector3(x0, -half_h, z0)
		var v_br := Vector3(x1, -half_h, z1)

		var uv_tl := Vector2(t0, 0.0)
		var uv_tr := Vector2(t1, 0.0)
		var uv_bl := Vector2(t0, 1.0)
		var uv_br := Vector2(t1, 1.0)

		st.set_uv(uv_tl); st.add_vertex(v_tl)
		st.set_uv(uv_tr); st.add_vertex(v_tr)
		st.set_uv(uv_br); st.add_vertex(v_br)

		st.set_uv(uv_tl); st.add_vertex(v_tl)
		st.set_uv(uv_br); st.add_vertex(v_br)
		st.set_uv(uv_bl); st.add_vertex(v_bl)

	st.generate_normals()
	return st.commit()


# ==============================================================================
# CanvasLayer Capture (2D UI -> VR 3D Panel)
# ==============================================================================

func _capture_canvas_layers() -> void:
	if not is_instance_valid(_ui_viewport):
		return
	if not is_instance_valid(_raser):
		_raser = get_tree().root.get_node_or_null("Raser")
	if not is_instance_valid(_raser):
		return

	var to_move: Array[CanvasLayer] = []
	for child in _raser.get_children():
		if child is CanvasLayer and child.layer >= 0:
			to_move.append(child)

	for cl in to_move:
		var orig_parent := cl.get_parent()
		if orig_parent == _ui_viewport:
			continue
		_captured_layers.append({ "node": cl, "parent": orig_parent })
		cl.reparent(_ui_viewport, false)


func _restore_canvas_layers() -> void:
	for entry in _captured_layers:
		var cl: Node = entry.get("node")
		var orig_parent: Node = entry.get("parent")
		if is_instance_valid(cl) and is_instance_valid(orig_parent):
			if cl.get_parent() != orig_parent:
				cl.reparent(orig_parent, false)
	_captured_layers.clear()


# ==============================================================================
# Early Input Pump (runs BEFORE Raser at priority -1000)
# ==============================================================================

func _pump_xr_input_early(delta: float) -> void:
	if not _vr_active:
		return

	_menu_check_timer += delta
	if _menu_check_timer >= 0.10:
		_menu_check_timer = 0.0
		var was_menu := _menu_visible_cached
		_menu_visible_cached = _compute_any_menu_visible()
		# Clear stick axes cleanly when entering a menu so nothing keeps scrolling
		if _menu_visible_cached and not was_menu:
			_zero_stick_axes()

	_poll_xr_controllers(delta)
	if _menu_visible_cached:
		_update_stick_menu_navigation(delta)
	else:
		_stick_nav_dir = Vector2i.ZERO
		_stick_nav_timer = 0.0
		_stick_nav_initial = true


# ==============================================================================
# Late Frame Update (runs AFTER Raser at priority +1000)
# ==============================================================================

func _process(delta: float) -> void:
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0 and is_instance_valid(_toast_label):
			_toast_label.visible = false

	_poll_gamepad_recenter()

	if not _vr_active:
		return

	_ui_scan_timer += delta
	if _ui_scan_timer >= 0.5:
		_ui_scan_timer = 0.0
		_capture_canvas_layers()

	_sync_camera_and_origin(delta)
	_update_laser_pointer()
	_apply_driver_visibility()

	if _diag_mode and not _diag_reported:
		_run_vr_diag(delta)


func _find_game_camera() -> Camera3D:
	if is_instance_valid(_game_camera) and _game_camera != _xr_camera and _game_camera.is_inside_tree():
		return _game_camera

	if not is_instance_valid(_raser):
		_raser = get_tree().root.get_node_or_null("Raser")

	if is_instance_valid(_raser):
		var cam = _raser.get("_camera")
		if cam is Camera3D and cam != _xr_camera:
			_game_camera = cam
			_original_cam_near = cam.near
			return _game_camera

	var found := _search_main_camera(get_tree().root)
	if found != null:
		_game_camera = found
		_original_cam_near = found.near
	return _game_camera


func _search_main_camera(node: Node) -> Camera3D:
	if node is SubViewport:
		return null
	if node is Camera3D and node != _xr_camera:
		return node
	for child in node.get_children():
		var res := _search_main_camera(child)
		if res != null:
			return res
	return null


func _sync_camera_and_origin(delta: float) -> void:
	if not is_instance_valid(_xr_origin) or not is_instance_valid(_xr_camera):
		return

	# CRITICAL FIX: Disable Quickdrive's screen-locked cabin shader (res://raser/seat.gdshaderinc).
	# seat_clip() checks `distance(CAMERA_POSITION_WORLD, seat_eye) <= 0.05` and bypasses VIEW_MATRIX,
	# pinning the entire car interior to the flat projection matrix (making the car tilt & move with HMD).
	# Moving global uniform `seat_eye` far away forces all cabin/mirror/wiper meshes to render through
	# normal 3D stereo VIEW_MATRIX so the car stays rock-solid in 3D space regardless of head tilt!
	RenderingServer.global_shader_parameter_set(&"seat_eye", Vector3(1e9, 1e9, 1e9))

	var cam := _find_game_camera()
	if not is_instance_valid(cam):
		return

	_xr_camera.cull_mask = cam.cull_mask
	_xr_camera.near = minf(cam.near, 0.04)
	_xr_camera.far = maxf(cam.far, 6000.0)
	_xr_camera.environment = cam.environment
	_xr_camera.attributes = cam.attributes
	_xr_camera.doppler_tracking = cam.doppler_tracking

	if not _xr_camera.current:
		_xr_camera.current = true

	var hmd_tf := _xr_camera.transform
	if _needs_initial_recenter:
		if not hmd_tf.basis.is_equal_approx(Basis.IDENTITY) or hmd_tf.origin.length_squared() > 0.00001:
			_recenter_view(true)
			_needs_initial_recenter = false

	# Position-locked 3DoF VR tracking:
	# Lock VR eye world position to exact non-VR camera position (+ optional manual offset),
	# cancelling out HMD positional translation so only head orientation links to the HMD.
	var cam_tf := cam.global_transform
	var target_basis := _compute_horizon_basis(cam_tf.basis)
	var origin_basis := (target_basis * Basis(Vector3.UP, -_recenter_yaw)).orthonormalized()
	var target_pos := cam_tf.origin + target_basis * _seat_offset
	var origin_pos := target_pos - (origin_basis * hmd_tf.origin)

	_xr_origin.global_transform = Transform3D(origin_basis, origin_pos)

	_update_ui_mesh_placement(delta)


func _compute_horizon_basis(cam_basis: Basis) -> Basis:
	if _horizon_mode == HorizonMode.CAR_LOCK:
		return cam_basis.orthonormalized()

	var fwd := -cam_basis.z
	var flat_fwd := Vector3(fwd.x, 0.0, fwd.z)
	if flat_fwd.length_squared() < 0.0001:
		return cam_basis.orthonormalized()

	flat_fwd = flat_fwd.normalized()
	var flat_basis := Basis.looking_at(flat_fwd, Vector3.UP)

	if _horizon_mode == HorizonMode.FULL_LOCK:
		return flat_basis

	return cam_basis.orthonormalized().slerp(flat_basis, 0.70)


func _update_ui_mesh_placement(delta: float) -> void:
	if not is_instance_valid(_ui_mesh) or not is_instance_valid(_xr_origin) or not is_instance_valid(_xr_camera):
		return

	if _hud_mode == HudMode.HIDDEN:
		_ui_mesh.visible = false
		return

	_ui_mesh.visible = true
	_ui_mesh.scale = Vector3.ONE * _hud_scale

	var hmd_tf := _xr_camera.transform
	if _hud_mode == HudMode.CAR_FIXED:
		var seat_rot := Basis(Vector3.UP, _recenter_yaw)
		var base_pos := hmd_tf.origin + seat_rot * Vector3(0.0, _hud_height, -_hud_distance)
		_ui_mesh.transform = Transform3D(seat_rot, base_pos)
	elif _hud_mode == HudMode.HEAD_FOLLOW:
		var fwd := -hmd_tf.basis.z
		var flat_fwd := Vector3(fwd.x, 0.0, fwd.z)
		if flat_fwd.length_squared() > 0.0001:
			var desired := Basis.looking_at(flat_fwd.normalized(), Vector3.UP)
			_head_hud_basis = _head_hud_basis.orthonormalized().slerp(desired, clampf(delta * 5.0, 0.0, 1.0))
		var pos := hmd_tf.origin + _head_hud_basis * Vector3(0.0, _hud_height, -_hud_distance)
		_ui_mesh.transform = Transform3D(_head_hud_basis, pos)


# ==============================================================================
# OpenXR VR Controllers -> 1:1 Vanilla Gamepad Bridge (Steam Frame / Touch / Generic)
# ==============================================================================

func _get_active_joy_device() -> int:
	if is_instance_valid(_raser):
		var pd = _raser.get("_pad_device")
		if typeof(pd) == TYPE_INT and pd >= 0:
			return pd
	var pads := Input.get_connected_joypads()
	if pads.size() > 0:
		return pads[0]
	return 0


func _btn_either(action: StringName, left_ok: bool, right_ok: bool) -> bool:
	return (left_ok and _xr_left.is_button_pressed(action)) or (right_ok and _xr_right.is_button_pressed(action))


func _poll_xr_controllers(_delta: float) -> void:
	var left_ok := is_instance_valid(_xr_left) and _xr_left.get_is_active()
	var right_ok := is_instance_valid(_xr_right) and _xr_right.get_is_active()
	if not left_ok and not right_ok:
		return

	var l_stick := _xr_left.get_vector2(&"primary") if left_ok else Vector2.ZERO
	var l_trig := _xr_left.get_float(&"trigger") if left_ok else 0.0
	var l_lb := (_xr_left.is_button_pressed(&"bumper_click") or _xr_left.is_button_pressed(&"grip_click") or _xr_left.get_float(&"grip_force") > 0.65) if left_ok else false
	var l_stick_click := _xr_left.is_button_pressed(&"primary_click") if left_ok else false

	var r_stick := _xr_right.get_vector2(&"primary") if right_ok else Vector2.ZERO
	var r_trig := _xr_right.get_float(&"trigger") if right_ok else 0.0
	var r_rb := (_xr_right.is_button_pressed(&"bumper_click") or _xr_right.is_button_pressed(&"grip_click") or _xr_right.get_float(&"grip_force") > 0.65) if right_ok else false
	var r_stick_click := _xr_right.is_button_pressed(&"primary_click") if right_ok else false

	# Face buttons, View, Menu, D-pad (supports both Steam Frame all-ABXY-on-right and Touch split layout)
	var btn_a := _btn_either(&"a_button", left_ok, right_ok) or (right_ok and _xr_right.is_button_pressed(&"ax_button"))
	var btn_b := _btn_either(&"b_button", left_ok, right_ok) or (right_ok and _xr_right.is_button_pressed(&"by_button"))
	var btn_x := _btn_either(&"x_button", left_ok, right_ok) or (left_ok and _xr_left.is_button_pressed(&"ax_button"))
	var btn_y := _btn_either(&"y_button", left_ok, right_ok) or (left_ok and _xr_left.is_button_pressed(&"by_button"))
	var btn_view := _btn_either(&"view_button", left_ok, right_ok)
	var btn_menu := _btn_either(&"menu_button", left_ok, right_ok)

	var dpad_u := left_ok and _xr_left.is_button_pressed(&"dpad_up")
	var dpad_d := left_ok and _xr_left.is_button_pressed(&"dpad_down")
	var dpad_l := left_ok and _xr_left.is_button_pressed(&"dpad_left")
	var dpad_r := left_ok and _xr_left.is_button_pressed(&"dpad_right")

	# Both thumbsticks click -> Recenter VR direction
	var both_clicks := l_stick_click and r_stick_click
	if both_clicks and not _xr_recenter_latched:
		_xr_recenter_latched = true
		_recenter_view(false)
	elif not both_clicks:
		_xr_recenter_latched = false

	var xr_active_now := (
		l_stick.length() > 0.12 or r_stick.length() > 0.12 or
		l_trig > 0.08 or r_trig > 0.08 or
		l_lb or r_rb or btn_a or btn_b or btn_x or btn_y or btn_view or btn_menu or
		dpad_u or dpad_d or dpad_l or dpad_r or l_stick_click or r_stick_click
	)
	if xr_active_now:
		_physical_pad_active_until = 0
	elif Time.get_ticks_msec() < _physical_pad_active_until:
		return

	var dev := _get_active_joy_device()

	# While a menu is open, do NOT spam JOY_AXIS_LEFT_X/Y into RaserStickSteps
	# (prevents queued/sticky scrolling after releasing stick). Stick menu nav is
	# handled cleanly in _update_stick_menu_navigation() with instant stop on release.
	if _menu_visible_cached:
		_emit_xr_joy_axis(dev, JOY_AXIS_LEFT_X, 0.0)
		_emit_xr_joy_axis(dev, JOY_AXIS_LEFT_Y, 0.0)
		_emit_xr_joy_axis(dev, JOY_AXIS_RIGHT_X, 0.0)
		_emit_xr_joy_axis(dev, JOY_AXIS_RIGHT_Y, 0.0)
	else:
		_emit_xr_joy_axis(dev, JOY_AXIS_LEFT_X, l_stick.x)
		_emit_xr_joy_axis(dev, JOY_AXIS_LEFT_Y, -l_stick.y)
		_emit_xr_joy_axis(dev, JOY_AXIS_RIGHT_X, r_stick.x)
		_emit_xr_joy_axis(dev, JOY_AXIS_RIGHT_Y, -r_stick.y)

	var gas_val := 0.0 if (_menu_visible_cached and _laser_hitting) else r_trig
	_emit_xr_joy_axis(dev, JOY_AXIS_TRIGGER_LEFT, l_trig)
	_emit_xr_joy_axis(dev, JOY_AXIS_TRIGGER_RIGHT, gas_val)

	# 1:1 vanilla Xbox controller buttons:
	#   View -> JOY_BUTTON_BACK (Reset Car / Restart)
	#   Menu -> JOY_BUTTON_START
	#   A / B / X / Y -> A / B / X / Y
	#   LB / RB -> Left / Right Shoulder
	#   D-pad -> D-pad Up / Down / Left / Right
	_emit_xr_joy_button(dev, JOY_BUTTON_A, btn_a)
	_emit_xr_joy_button(dev, JOY_BUTTON_B, btn_b)
	_emit_xr_joy_button(dev, JOY_BUTTON_X, btn_x)
	_emit_xr_joy_button(dev, JOY_BUTTON_Y, btn_y)
	_emit_xr_joy_button(dev, JOY_BUTTON_LEFT_SHOULDER, l_lb)
	_emit_xr_joy_button(dev, JOY_BUTTON_RIGHT_SHOULDER, r_rb)
	_emit_xr_joy_button(dev, JOY_BUTTON_BACK, btn_view)
	_emit_xr_joy_button(dev, JOY_BUTTON_START, btn_menu)
	_emit_xr_joy_button(dev, JOY_BUTTON_DPAD_UP, dpad_u)
	_emit_xr_joy_button(dev, JOY_BUTTON_DPAD_DOWN, dpad_d)
	_emit_xr_joy_button(dev, JOY_BUTTON_DPAD_LEFT, dpad_l)
	_emit_xr_joy_button(dev, JOY_BUTTON_DPAD_RIGHT, dpad_r)
	if not both_clicks:
		_emit_xr_joy_button(dev, JOY_BUTTON_LEFT_STICK, l_stick_click)
		_emit_xr_joy_button(dev, JOY_BUTTON_RIGHT_STICK, r_stick_click)


func _zero_stick_axes() -> void:
	var dev := _get_active_joy_device()
	for ax in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y, JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y]:
		_emit_xr_joy_axis(dev, ax, 0.0)


func _emit_xr_joy_axis(device: int, axis: JoyAxis, value: float) -> void:
	var clamped := clampf(value, -1.0, 1.0)
	if absf(clamped) < 0.015:
		clamped = 0.0

	var prev: float = float(_prev_xr_axes.get(axis, 0.0))
	var was_active: bool = bool(_xr_axes_active.get(axis, false))
	var is_active := absf(clamped) > 0.0

	if not is_active and not was_active:
		return

	_prev_xr_axes[axis] = clamped
	_xr_axes_active[axis] = is_active

	if is_active or absf(clamped - prev) > 0.0001:
		_send_joy_axis_event(device, axis, clamped)


func _send_joy_axis_event(device: int, axis: JoyAxis, value: float) -> void:
	var ev := InputEventJoypadMotion.new()
	ev.device = device
	ev.axis = axis
	ev.axis_value = value
	_is_emitting_virtual_xr = true
	Input.parse_input_event(ev)
	_is_emitting_virtual_xr = false


func _emit_xr_joy_button(device: int, button: JoyButton, pressed: bool) -> void:
	var prev: bool = bool(_prev_xr_buttons.get(button, false))
	if pressed == prev:
		return
	_prev_xr_buttons[button] = pressed

	var ev := InputEventJoypadButton.new()
	ev.device = device
	ev.button_index = button
	ev.pressed = pressed
	ev.pressure = 1.0 if pressed else 0.0
	_is_emitting_virtual_xr = true
	Input.parse_input_event(ev)
	_is_emitting_virtual_xr = false


func _release_virtual_xr_inputs() -> void:
	var dev := _get_active_joy_device()
	_is_emitting_virtual_xr = true
	for axis in _prev_xr_axes.keys():
		if absf(float(_prev_xr_axes[axis])) > 0.0:
			var ev := InputEventJoypadMotion.new()
			ev.device = dev
			ev.axis = axis
			ev.axis_value = 0.0
			Input.parse_input_event(ev)
	_prev_xr_axes.clear()
	_xr_axes_active.clear()

	for btn in _prev_xr_buttons.keys():
		if bool(_prev_xr_buttons[btn]):
			var ev := InputEventJoypadButton.new()
			ev.device = dev
			ev.button_index = btn
			ev.pressed = false
			Input.parse_input_event(ev)
	_prev_xr_buttons.clear()
	_is_emitting_virtual_xr = false


# ==============================================================================
# Left Stick -> SubViewport Menu Navigation (Single Source, Instant Release Stop)
# ==============================================================================

func _compute_any_menu_visible() -> bool:
	if is_instance_valid(_raser):
		var m = _raser.get("_menu")
		if m is Control and is_instance_valid(m) and m.is_visible_in_tree():
			return true
	if is_instance_valid(_ui_viewport):
		return _find_first_focusable(_ui_viewport) != null
	return false


func _update_stick_menu_navigation(delta: float) -> void:
	if not is_instance_valid(_ui_viewport):
		return

	var sx := 0.0
	var sy := 0.0
	if is_instance_valid(_xr_left) and _xr_left.get_is_active():
		var ls := _xr_left.get_vector2(&"primary")
		sx = ls.x
		sy = -ls.y
	if Time.get_ticks_msec() < _physical_pad_active_until:
		for joy_id in Input.get_connected_joypads():
			var jx := Input.get_joy_axis(joy_id, JOY_AXIS_LEFT_X)
			var jy := Input.get_joy_axis(joy_id, JOY_AXIS_LEFT_Y)
			if absf(jx) > absf(sx): sx = jx
			if absf(jy) > absf(sy): sy = jy

	# Hysteresis deadzone: engage at 0.55, release immediately below 0.35
	var thresh := 0.35 if _stick_nav_dir != Vector2i.ZERO else 0.55
	var dir := Vector2i.ZERO
	if absf(sy) >= absf(sx):
		if sy < -thresh: dir.y = -1
		elif sy > thresh: dir.y = 1
	else:
		if sx < -thresh: dir.x = -1
		elif sx > thresh: dir.x = 1

	if dir == Vector2i.ZERO:
		_stick_nav_dir = Vector2i.ZERO
		_stick_nav_timer = 0.0
		_stick_nav_initial = true
		return

	if dir != _stick_nav_dir:
		_stick_nav_dir = dir
		_stick_nav_timer = 0.0
		_stick_nav_initial = true
		_push_ui_nav_action(dir)
	else:
		_stick_nav_timer += delta
		var repeat_delay := 0.36 if _stick_nav_initial else 0.14
		if _stick_nav_timer >= repeat_delay:
			_stick_nav_timer = 0.0
			_stick_nav_initial = false
			_push_ui_nav_action(dir)


func _push_ui_nav_action(dir: Vector2i) -> void:
	if not is_instance_valid(_ui_viewport):
		return
	_ensure_ui_focus()

	var action_name := &""
	if dir.y < 0: action_name = &"ui_up"
	elif dir.y > 0: action_name = &"ui_down"
	elif dir.x < 0: action_name = &"ui_left"
	elif dir.x > 0: action_name = &"ui_right"
	if action_name == &"":
		return

	var ev_down := InputEventAction.new()
	ev_down.action = action_name
	ev_down.pressed = true
	var ev_up := InputEventAction.new()
	ev_up.action = action_name
	ev_up.pressed = false

	_is_forwarding_input = true
	_ui_viewport.push_input(ev_down)
	_ui_viewport.push_input(ev_up)
	_is_forwarding_input = false


func _ensure_ui_focus() -> void:
	if not is_instance_valid(_ui_viewport):
		return
	var cur := _ui_viewport.gui_get_focus_owner()
	if is_instance_valid(cur) and cur.is_visible_in_tree():
		return
	var first := _find_first_focusable(_ui_viewport)
	if is_instance_valid(first):
		first.grab_focus()


func _find_first_focusable(node: Node) -> Control:
	if node is Control:
		var ctrl := node as Control
		if not ctrl.visible:
			return null
		if ctrl is BaseButton and not ctrl.disabled and ctrl.focus_mode != Control.FOCUS_NONE and ctrl.is_visible_in_tree():
			return ctrl
	for child in node.get_children():
		var found := _find_first_focusable(child)
		if found != null:
			return found
	return null


# ==============================================================================
# Right VR Controller Laser Pointer -> Curved 3D Menu Screen
# ==============================================================================

func _update_laser_pointer() -> void:
	_laser_hitting = false
	if not is_instance_valid(_xr_right) or not is_instance_valid(_ui_mesh) or not is_instance_valid(_ui_viewport):
		return
	if not _xr_right.get_is_active() or not _ui_mesh.visible or not _menu_visible_cached:
		_hide_laser()
		return

	var ray_global := _xr_right.global_transform
	var mesh_inv := _ui_mesh.global_transform.affine_inverse()
	var o := mesh_inv * ray_global.origin
	var d := (mesh_inv.basis * (-ray_global.basis.z)).normalized()

	var hit := _intersect_curved_hud(o, d)
	if not hit.get("hit", false):
		_hide_laser()
		return

	_laser_hitting = true
	var local_pt: Vector3 = hit["point"]
	var uv: Vector2 = hit["uv"]
	var world_pt := _ui_mesh.global_transform * local_pt
	var dist := ray_global.origin.distance_to(world_pt)

	if is_instance_valid(_laser_mesh):
		_laser_mesh.visible = true
		_laser_mesh.scale = Vector3(1.0, 1.0, maxf(dist, 0.05))
		_laser_mesh.position = Vector3(0.0, 0.0, -dist * 0.5)
	if is_instance_valid(_laser_dot):
		_laser_dot.visible = true
		_laser_dot.global_position = world_pt

	var vp_pos := Vector2(uv.x * float(_ui_viewport.size.x), uv.y * float(_ui_viewport.size.y))
	if _laser_last_uv.distance_to(uv) > 0.0004:
		_laser_last_uv = uv
		var mm := InputEventMouseMotion.new()
		mm.position = vp_pos
		mm.global_position = vp_pos
		_is_forwarding_input = true
		_ui_viewport.push_input(mm)
		_is_forwarding_input = false

	var trig_now := _xr_right.get_float(&"trigger") > 0.55
	if is_instance_valid(_laser_dot_mat):
		_laser_dot_mat.albedo_color = Color(0.35, 1.0, 0.45, 1.0) if trig_now else Color(1.0, 0.95, 0.25, 0.98)

	if trig_now != _laser_trigger_down:
		_laser_trigger_down = trig_now
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		mb.pressed = trig_now
		mb.position = vp_pos
		mb.global_position = vp_pos
		_is_forwarding_input = true
		_ui_viewport.push_input(mb)
		_is_forwarding_input = false


func _hide_laser() -> void:
	if is_instance_valid(_laser_mesh):
		_laser_mesh.visible = false
	if is_instance_valid(_laser_dot):
		_laser_dot.visible = false
	if _laser_trigger_down and is_instance_valid(_ui_viewport):
		_laser_trigger_down = false
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		mb.pressed = false
		_is_forwarding_input = true
		_ui_viewport.push_input(mb)
		_is_forwarding_input = false


func _intersect_curved_hud(o: Vector3, d: Vector3) -> Dictionary:
	var r := HUD_RADIUS
	var half_angle := (HUD_WIDTH / r) * 0.5
	var half_h := HUD_HEIGHT * 0.5

	var ox := o.x
	var oz := o.z - r
	var a := d.x * d.x + d.z * d.z
	if a < 0.000001:
		return { "hit": false }

	var b := 2.0 * (ox * d.x + oz * d.z)
	var c := ox * ox + oz * oz - r * r
	var disc := b * b - 4.0 * a * c
	if disc < 0.0:
		return { "hit": false }

	var sqrt_d := sqrt(disc)
	var candidates: Array[float] = [(-b - sqrt_d) / (2.0 * a), (-b + sqrt_d) / (2.0 * a)]
	var best_t := INF
	var best_pt := Vector3.ZERO
	var best_uv := Vector2.ZERO

	for t: float in candidates:
		if t <= 0.05 or t > 8.0:
			continue
		var p: Vector3 = o + d * t
		if absf(p.y) > half_h:
			continue
		var angle := atan2(p.x, r - p.z)
		if absf(angle) > half_angle:
			continue
		if t < best_t:
			best_t = t
			best_pt = p
			var u: float = (angle + half_angle) / (2.0 * half_angle)
			var v: float = (half_h - p.y) / (2.0 * half_h)
			best_uv = Vector2(clampf(u, 0.0, 1.0), clampf(v, 0.0, 1.0))

	if best_t < INF:
		return { "hit": true, "point": best_pt, "uv": best_uv }
	return { "hit": false }


# ==============================================================================
# Driver Body Visibility Helper
# ==============================================================================

func _apply_driver_visibility() -> void:
	if not _hide_driver_body:
		return
	_set_driver_nodes_visible(false)


func _set_driver_nodes_visible(vis: bool) -> void:
	if not is_instance_valid(_raser):
		return
	for prop_name in ["_driver_body", "_rig_driver"]:
		var n = _raser.get(prop_name)
		if n is Node3D and is_instance_valid(n):
			n.visible = vis


# ==============================================================================
# Recenter & Input Handling
# ==============================================================================

func _recenter_view(silent: bool = false) -> void:
	if not is_instance_valid(_xr_camera):
		return

	var hmd_tf := _xr_camera.transform
	var fwd := -hmd_tf.basis.z
	_recenter_yaw = atan2(-fwd.x, -fwd.z)

	if not silent:
		_show_toast("VR Direction Recentered")
	print("[QuickdriveVR] Direction recentered (yaw=%.1f deg)" % rad_to_deg(_recenter_yaw))


func _poll_gamepad_recenter() -> void:
	if not _vr_active:
		return
	var any_combo := false
	for joy_id in Input.get_connected_joypads():
		if Input.is_joy_button_pressed(joy_id, JOY_BUTTON_LEFT_STICK) and Input.is_joy_button_pressed(joy_id, JOY_BUTTON_RIGHT_STICK):
			any_combo = true
			break
	if any_combo and not _gamepad_recenter_latched:
		_gamepad_recenter_latched = true
		_recenter_view(false)
	elif not any_combo:
		_gamepad_recenter_latched = false


func _input(event: InputEvent) -> void:
	if _is_forwarding_input:
		return

	if not _is_emitting_virtual_xr:
		if event is InputEventJoypadButton:
			_physical_pad_active_until = Time.get_ticks_msec() + 2000
		elif event is InputEventJoypadMotion and absf((event as InputEventJoypadMotion).axis_value) > 0.25:
			_physical_pad_active_until = Time.get_ticks_msec() + 2000

	if _vr_active and is_instance_valid(_ui_viewport):
		_forward_event_to_ui_viewport(event)

	if not (event is InputEventKey):
		return
	var key_ev := event as InputEventKey
	if not key_ev.pressed or key_ev.echo:
		return

	var step := 0.03
	var ctrl := key_ev.ctrl_pressed

	match key_ev.keycode:
		KEY_F1, KEY_HOME:
			if not ctrl and _vr_active:
				_recenter_view(false)
			elif ctrl and key_ev.keycode == KEY_HOME and _vr_active:
				_seat_offset = DEFAULT_SEAT_OFFSET
				_save_config()
				_show_toast("Camera Offset Reset (Default)")
		KEY_F2:
			if _vr_active:
				_disable_vr()
			else:
				_enable_vr()
		KEY_F3:
			if _vr_active:
				_horizon_mode = (_horizon_mode + 1) % 3
				_save_config()
				var names := ["Soft Horizon Lock (70%)", "Full Horizon Lock (100%)", "Car-Locked (0%)"]
				_show_toast("Horizon: " + names[_horizon_mode])
		KEY_F4:
			if _vr_active:
				_hud_mode = (_hud_mode + 1) % 3
				_save_config()
				var names := ["Car-Fixed", "Head-Follow", "Hidden"]
				_show_toast("VR HUD: " + names[_hud_mode])
		KEY_F5:
			if _vr_active:
				_hide_driver_body = not _hide_driver_body
				_set_driver_nodes_visible(not _hide_driver_body)
				_save_config()
				_show_toast("Driver Model: " + ("Hidden" if _hide_driver_body else "Visible"))
		KEY_F6:
			if _vr_active:
				_hud_distance = clampf(_hud_distance - 0.15, 0.7, 4.0)
				_save_config()
				_show_toast("HUD Distance: %.2fm" % _hud_distance)
		KEY_F7:
			if _vr_active:
				_hud_distance = clampf(_hud_distance + 0.15, 0.7, 4.0)
				_save_config()
				_show_toast("HUD Distance: %.2fm" % _hud_distance)
		KEY_KP_8:
			if _vr_active: _adjust_seat(Vector3(0.0, step, 0.0))
		KEY_KP_2:
			if _vr_active: _adjust_seat(Vector3(0.0, -step, 0.0))
		KEY_KP_4:
			if _vr_active: _adjust_seat(Vector3(-step, 0.0, 0.0))
		KEY_KP_6:
			if _vr_active: _adjust_seat(Vector3(step, 0.0, 0.0))
		KEY_KP_ADD:
			if _vr_active: _adjust_seat(Vector3(0.0, 0.0, -step))
		KEY_KP_SUBTRACT:
			if _vr_active: _adjust_seat(Vector3(0.0, 0.0, step))
		KEY_KP_5:
			if _vr_active:
				_seat_offset = DEFAULT_SEAT_OFFSET
				_save_config()
				_show_toast("Camera Offset Reset (Default)")
		KEY_UP:
			if _vr_active and ctrl: _adjust_seat(Vector3(0.0, step, 0.0))
		KEY_DOWN:
			if _vr_active and ctrl: _adjust_seat(Vector3(0.0, -step, 0.0))
		KEY_LEFT:
			if _vr_active and ctrl: _adjust_seat(Vector3(-step, 0.0, 0.0))
		KEY_RIGHT:
			if _vr_active and ctrl: _adjust_seat(Vector3(step, 0.0, 0.0))
		KEY_PAGEUP:
			if _vr_active and ctrl: _adjust_seat(Vector3(0.0, 0.0, -step))
		KEY_PAGEDOWN:
			if _vr_active and ctrl: _adjust_seat(Vector3(0.0, 0.0, step))


func _forward_event_to_ui_viewport(event: InputEvent) -> void:
	if event is InputEventMouse:
		var win_size := Vector2(get_tree().root.size)
		if win_size.x > 0.0 and win_size.y > 0.0:
			var dup := event.duplicate() as InputEventMouse
			var scale_v := Vector2(_ui_viewport.size) / win_size
			dup.position = event.position * scale_v
			dup.global_position = event.global_position * scale_v
			_is_forwarding_input = true
			_ui_viewport.push_input(dup)
			_is_forwarding_input = false
		return

	if event is InputEventJoypadMotion:
		return

	if event is InputEventKey or event is InputEventJoypadButton or event is InputEventAction:
		if not _menu_visible_cached:
			if event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"ui_accept"):
				_menu_visible_cached = _compute_any_menu_visible()
			if not _menu_visible_cached:
				return

		if event.is_action_pressed(&"ui_up") or event.is_action_pressed(&"ui_down") or event.is_action_pressed(&"ui_left") or event.is_action_pressed(&"ui_right") or event.is_action_pressed(&"ui_accept"):
			_ensure_ui_focus()

		_is_forwarding_input = true
		_ui_viewport.push_input(event.duplicate())
		_is_forwarding_input = false


func _adjust_seat(delta_vec: Vector3) -> void:
	_seat_offset += delta_vec
	_save_config()
	_show_toast("Camera Offset: X %.2f  Y %.2f  Z %.2f" % [_seat_offset.x, _seat_offset.y, _seat_offset.z])


func _show_toast(msg: String) -> void:
	print("[QuickdriveVR] ", msg)
	if is_instance_valid(_toast_label):
		_toast_label.text = msg
		_toast_label.visible = true
		_toast_timer = 2.8


# ==============================================================================
# Persistent Configuration
# ==============================================================================

func _load_config() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		return
	_auto_enable_vr = cfg.get_value("vr", "auto_enable", true)
	_horizon_mode = clampi(int(cfg.get_value("vr", "horizon_mode", HorizonMode.SOFT_LOCK)), 0, 2)
	_hud_mode = clampi(int(cfg.get_value("hud", "mode", HudMode.CAR_FIXED)), 0, 2)
	_hud_distance = clampf(float(cfg.get_value("hud", "distance", 1.65)), 0.7, 4.0)
	_hud_scale = clampf(float(cfg.get_value("hud", "scale", 1.0)), 0.4, 2.5)
	_hud_height = clampf(float(cfg.get_value("hud", "height", 0.02)), -0.8, 0.8)
	_hide_driver_body = bool(cfg.get_value("vr", "hide_driver_body", false))
	_seat_offset = Vector3(
		float(cfg.get_value("seat", "offset_x", DEFAULT_SEAT_OFFSET.x)),
		float(cfg.get_value("seat", "offset_y", DEFAULT_SEAT_OFFSET.y)),
		float(cfg.get_value("seat", "offset_z", DEFAULT_SEAT_OFFSET.z))
	)


func _save_config() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("vr", "auto_enable", _auto_enable_vr)
	cfg.set_value("vr", "horizon_mode", _horizon_mode)
	cfg.set_value("vr", "hide_driver_body", _hide_driver_body)
	cfg.set_value("hud", "mode", _hud_mode)
	cfg.set_value("hud", "distance", _hud_distance)
	cfg.set_value("hud", "scale", _hud_scale)
	cfg.set_value("hud", "height", _hud_height)
	cfg.set_value("seat", "offset_x", _seat_offset.x)
	cfg.set_value("seat", "offset_y", _seat_offset.y)
	cfg.set_value("seat", "offset_z", _seat_offset.z)
	cfg.save(CONFIG_PATH)


func _run_vr_diag(delta: float) -> void:
	_diag_timer += delta
	_diag_frames += 1
	if _diag_focused:
		_diag_focused_timer += delta

	if is_instance_valid(_xr_left) and _xr_left.get_is_active():
		_diag_left_seen = true
	if is_instance_valid(_xr_right) and _xr_right.get_is_active():
		_diag_right_seen = true

	var cam := _find_game_camera()
	if is_instance_valid(cam) and is_instance_valid(_xr_camera):
		var err := _xr_camera.global_position.distance_to(cam.global_position)
		if err > _diag_max_pos_err:
			_diag_max_pos_err = err

	if (_diag_focused and _diag_focused_timer >= 3.0) or _diag_timer >= 18.0:
		_diag_reported = true
		var lines: PackedStringArray = []
		lines.append("=== QUICKDRIVE VR LIVE DIAGNOSTIC (Steam Frame / OpenXR) ===")
		lines.append("version: " + MOD_VERSION)
		lines.append("vr_active: " + str(_vr_active))
		lines.append("xr_initialized: " + str(_xr_interface != null and _xr_interface.is_initialized()))
		lines.append("session_focussed: " + str(_diag_focused))
		lines.append("frames_rendered: " + str(_diag_frames))
		lines.append("root_use_xr: " + str(get_tree().root.use_xr))
		lines.append("xr_camera_current: " + str(is_instance_valid(_xr_camera) and _xr_camera.current))
		lines.append("hmd_local_pos: " + (str(_xr_camera.transform.origin) if is_instance_valid(_xr_camera) else "null"))
		lines.append("hmd_local_euler_deg: " + (str(_xr_camera.transform.basis.get_euler() * (180.0 / PI)) if is_instance_valid(_xr_camera) else "null"))
		lines.append("max_eye_pos_error_vs_nonvr_m: %.6f" % _diag_max_pos_err)
		lines.append("left_controller_active: " + str(_diag_left_seen))
		lines.append("right_controller_active: " + str(_diag_right_seen))
		var trackers := XRServer.get_trackers(XRServer.TRACKER_ANY)
		lines.append("xr_trackers: " + str(trackers.keys()))
		for tk_name in trackers.keys():
			var tk = trackers[tk_name]
			if tk is XRPositionalTracker:
				var p_aim = tk.get_pose(&"aim")
				var p_aim_pose = tk.get_pose(&"aim_pose")
				var p_def = tk.get_pose(&"default")
				lines.append("  tracker %s: aim=%s aim_pose=%s default=%s" % [
					str(tk_name),
					str(p_aim.transform.origin if p_aim else "null"),
					str(p_aim_pose.transform.origin if p_aim_pose else "null"),
					str(p_def.transform.origin if p_def else "null")
				])
		if is_instance_valid(_xr_left):
			lines.append("left_has_tracking: " + str(_xr_left.get_has_tracking_data()) + " pos=" + str(_xr_left.transform.origin))
		if is_instance_valid(_xr_right):
			lines.append("right_has_tracking: " + str(_xr_right.get_has_tracking_data()) + " pos=" + str(_xr_right.transform.origin))
		lines.append("menu_visible_cached: " + str(_menu_visible_cached))
		lines.append("captured_canvas_layers: " + str(_captured_layers.size()))
		lines.append("laser_hitting: " + str(_laser_hitting))
		var f := FileAccess.open("user://logs/vr_live_diag.txt", FileAccess.WRITE)
		if f:
			f.store_string("\n".join(lines))
			f.close()
		print("[QuickdriveVR] Live diagnostic written to user://logs/vr_live_diag.txt -> quitting cleanly.")
		get_tree().quit()
