extends CharacterBody3D

@export var forward_speed: float = 34.0
@export var steer_speed: float = 18.5
@export var road_half_width: float = 5.6
@export var tilt_angle: float = 10.5

@onready var chassis: MeshInstance3D = $Chassis
@onready var cabin: MeshInstance3D = $Cabin
@onready var cam: Camera3D = $Camera3D

var car_visuals: Node3D
var headlight_beam: SpotLight3D
var wheels: Array[MeshInstance3D] = []
var tail_mat: StandardMaterial3D
var snow_particles: GPUParticles3D

func _ready() -> void:
	_setup_player_visuals()
	_setup_chase_camera()
	_setup_snow_particles()

func _setup_chase_camera() -> void:
	if not cam:
		return
	cam.position = Vector3(0.0, 4.6, 7.6)
	cam.rotation_degrees = Vector3(-20.0, 0.0, 0.0)
	cam.fov = 80.0
	cam.far = 500.0

func _setup_snow_particles() -> void:
	snow_particles = GPUParticles3D.new()
	snow_particles.amount = 280
	snow_particles.lifetime = 2.6
	snow_particles.emitting = false
	snow_particles.position = Vector3(0.0, 9.0, -24.0)
	snow_particles.visibility_aabb = AABB(Vector3(-25, -12, -45), Vector3(50, 24, 70))

	var proc_mat := ParticleProcessMaterial.new()
	proc_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	proc_mat.emission_box_extents = Vector3(22.0, 2.0, 38.0)
	proc_mat.direction = Vector3(-0.15, -1.0, 0.25)
	proc_mat.spread = 18.0
	proc_mat.initial_velocity_min = 4.5
	proc_mat.initial_velocity_max = 8.0
	proc_mat.gravity = Vector3(0.0, -2.5, 0.0)
	proc_mat.scale_min = 0.7
	proc_mat.scale_max = 1.4
	snow_particles.process_material = proc_mat

	var flake_mesh := BoxMesh.new()
	flake_mesh.size = Vector3(0.09, 0.09, 0.09)
	var flake_mat := StandardMaterial3D.new()
	flake_mat.albedo_color = Color(0.96, 0.98, 1.0, 0.9)
	flake_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flake_mesh.material = flake_mat
	snow_particles.draw_pass_1 = flake_mesh

	add_child(snow_particles)

func set_snow_intensity(winter_t: float) -> void:
	if not snow_particles:
		return
	var should_emit: bool = winter_t > 0.15
	if snow_particles.emitting != should_emit:
		snow_particles.emitting = should_emit
	if should_emit:
		snow_particles.amount_ratio = clampf((winter_t - 0.15) / 0.85, 0.1, 1.0)

func _setup_player_visuals() -> void:
	car_visuals = Node3D.new()
	add_child(car_visuals)

	chassis.reparent(car_visuals)
	cabin.reparent(car_visuals)

	var shadow := MeshInstance3D.new()
	var shadow_plane := PlaneMesh.new()
	shadow_plane.size = Vector2(2.35, 4.35)
	var shadow_mat := StandardMaterial3D.new()
	shadow_mat.albedo_color = Color(0.02, 0.03, 0.05, 0.62)
	shadow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shadow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shadow_plane.material = shadow_mat
	shadow.mesh = shadow_plane
	shadow.position = Vector3(0.0, 0.115, 0.0)
	car_visuals.add_child(shadow)

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color("#c82828")
	body_mat.metallic = 0.45
	body_mat.roughness = 0.26
	chassis.material_override = body_mat

	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color("#0c1220")
	glass_mat.metallic = 0.8
	glass_mat.roughness = 0.12
	cabin.material_override = glass_mat

	var spoiler := MeshInstance3D.new()
	var spoiler_box := BoxMesh.new()
	spoiler_box.size = Vector3(1.75, 0.08, 0.32)
	spoiler_box.material = body_mat
	spoiler.mesh = spoiler_box
	spoiler.position = Vector3(0.0, 0.92, 1.72)
	car_visuals.add_child(spoiler)

	var tire_mat := StandardMaterial3D.new()
	tire_mat.albedo_color = Color("#111827")
	tire_mat.roughness = 0.82

	var wheel_mesh := CylinderMesh.new()
	wheel_mesh.top_radius = 0.36
	wheel_mesh.bottom_radius = 0.36
	wheel_mesh.height = 0.28
	wheel_mesh.material = tire_mat

	for wx in [-0.92, 0.92]:
		for wz in [-1.22, 1.22]:
			var wheel := MeshInstance3D.new()
			wheel.mesh = wheel_mesh
			wheel.rotation_degrees.z = 90.0
			wheel.position = Vector3(wx, 0.36, wz)
			car_visuals.add_child(wheel)
			wheels.append(wheel)

	tail_mat = StandardMaterial3D.new()
	tail_mat.albedo_color = Color(1.0, 0.12, 0.12)
	tail_mat.emission_enabled = true
	tail_mat.emission = Color(1.0, 0.08, 0.08)
	tail_mat.emission_energy_multiplier = 2.4

	var tail_mesh := BoxMesh.new()
	tail_mesh.size = Vector3(0.55, 0.14, 0.08)
	tail_mesh.material = tail_mat

	for tx in [-0.56, 0.56]:
		var tl := MeshInstance3D.new()
		tl.mesh = tail_mesh
		tl.position = Vector3(tx, 0.56, 1.91)
		car_visuals.add_child(tl)

	var head_mat := StandardMaterial3D.new()
	head_mat.albedo_color = Color(1.0, 0.98, 0.92)
	head_mat.emission_enabled = true
	head_mat.emission = Color(1.0, 0.96, 0.85)
	head_mat.emission_energy_multiplier = 3.2

	var head_mesh := BoxMesh.new()
	head_mesh.size = Vector3(0.45, 0.16, 0.08)
	head_mesh.material = head_mat

	for hx in [-0.6, 0.6]:
		var hl := MeshInstance3D.new()
		hl.mesh = head_mesh
		hl.position = Vector3(hx, 0.52, -1.91)
		car_visuals.add_child(hl)

	headlight_beam = SpotLight3D.new()
	headlight_beam.position = Vector3(0.0, 0.92, -1.95)
	headlight_beam.light_color = Color(1.0, 0.97, 0.9)
	headlight_beam.light_energy = 2.8
	headlight_beam.spot_range = 95.0
	headlight_beam.spot_angle = 38.0
	headlight_beam.rotation_degrees = Vector3(-5.0, 0.0, 0.0)
	car_visuals.add_child(headlight_beam)

func set_night_factor(night_t: float) -> void:
	if headlight_beam:
		headlight_beam.light_energy = lerpf(1.8, 14.0, night_t)

func _physics_process(delta: float) -> void:
	var steer_input: float = Input.get_axis("ui_left", "ui_right")

	velocity.z = -forward_speed
	velocity.x = steer_input * steer_speed
	velocity.y = 0.0

	move_and_slide()

	global_position.x = clampf(global_position.x, -road_half_width, road_half_width)

	var spin_rate: float = (forward_speed / 0.36) * delta
	for w in wheels:
		w.rotate_x(-spin_rate)

	if tail_mat:
		var target_brake: float = 5.2 if absf(steer_input) > 0.15 else 2.2
		tail_mat.emission_energy_multiplier = lerpf(tail_mat.emission_energy_multiplier, target_brake, 10.0 * delta)

	var target_roll: float = deg_to_rad(-steer_input * tilt_angle)
	var target_yaw: float = deg_to_rad(-steer_input * 4.5)
	car_visuals.rotation.z = lerpf(car_visuals.rotation.z, target_roll, 11.0 * delta)
	car_visuals.rotation.y = lerpf(car_visuals.rotation.y, target_yaw, 11.0 * delta)

	if cam:
		var target_fov: float = 80.0 + maxf(0.0, (forward_speed - 34.0) * 0.45)
		cam.fov = lerpf(cam.fov, target_fov, 4.5 * delta)