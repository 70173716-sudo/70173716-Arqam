extends Node3D

@export var segment_length: float = 200.0
@export var base_spawn_interval: float = 1.05
@export var traffic_speed: float = 19.0
@export var full_world_loop_meters: float = 3850.0

const ROAD_WIDTH: float = 14.4
const LANES: Array[float] = [-4.4, 0.0, 4.4]
const SCENERY_SIDE: float = -1.0   # Left: Ocean, Dense Forest, Meadows & Mountains
const BUILDING_SIDE: float = 1.0   # Right: Houses, Resorts, Cabins

enum Biome { CITY, BEACH, FOREST, DARK_NIGHT, LIT_NIGHT, NATURE, WINTER, TWILIGHT_CITY }

@onready var player: CharacterBody3D = $Player
@onready var base_highway: StaticBody3D = $Highway

var road_segments: Array[Node3D] = []
var active_hazards: Array[Area3D] = []
var animated_pedestrians: Array[Dictionary] = []
var animated_animals: Array[Dictionary] = []

var spawn_timer: float = 0.0
var distance_driven: float = 0.0
var is_game_over: bool = false
var start_z: float = 0.0
var shake_intensity: float = 0.0
var last_blocked_lanes: Array[int] = []
var current_biome: int = Biome.CITY

var score_label: Label
var speed_label: Label
var zone_label: Label
var game_over_panel: ColorRect
var final_score_label: Label

var flare_texture: GradientTexture2D
var terrain_texture: NoiseTexture2D
var asphalt_texture: NoiseTexture2D
var asphalt_bump: NoiseTexture2D

var sky_mat: ProceduralSkyMaterial
var env_res: Environment
var sun_light: DirectionalLight3D
var streetlamp_mat: StandardMaterial3D

func _ready() -> void:
	randomize()
	process_mode = Node.PROCESS_MODE_ALWAYS
	start_z = player.global_position.z

	_create_procedural_textures()
	_setup_aaa_environment()
	_widen_and_texture_base_highway()
	_setup_infinite_highway()
	_setup_procedural_hud()
	var db_http := HTTPRequest.new()
	db_http.name = "DBHttp"
	add_child(db_http)

func _get_biome_for_distance(dist: float) -> int:
	var loop_d: float = fmod(maxf(0.0, dist), full_world_loop_meters)
	if loop_d < 400.0:
		return Biome.CITY
	elif loop_d < 820.0:
		return Biome.BEACH
	elif loop_d < 1240.0:
		return Biome.FOREST
	elif loop_d < 1720.0:
		return Biome.DARK_NIGHT
	elif loop_d < 2220.0:
		return Biome.LIT_NIGHT
	elif loop_d < 2680.0:
		return Biome.NATURE
	elif loop_d < 3250.0:
		return Biome.WINTER
	else:
		return Biome.TWILIGHT_CITY

func _get_smooth_night_weight(dist: float) -> float:
	var loop_d: float = fmod(maxf(0.0, dist), full_world_loop_meters)
	if loop_d < 1100.0:
		return 0.0
	elif loop_d < 1300.0:
		return smoothstep(1100.0, 1300.0, loop_d)
	elif loop_d < 2100.0:
		return 1.0
	elif loop_d < 2300.0:
		return 1.0 - smoothstep(2100.0, 2300.0, loop_d)
	elif loop_d < 3220.0:
		return 0.0
	elif loop_d < 3420.0:
		# Smooth dusk/twilight entry for the late-loop evening suburban scene
		return smoothstep(3220.0, 3420.0, loop_d) * 0.72
	elif loop_d < 3700.0:
		return 0.72
	else:
		return 0.72 * (1.0 - smoothstep(3700.0, 3850.0, loop_d))

func _get_smooth_lamp_weight(dist: float) -> float:
	var loop_d: float = fmod(maxf(0.0, dist), full_world_loop_meters)
	if loop_d < 1240.0:
		return 1.0
	elif loop_d < 1320.0:
		return 1.0 - smoothstep(1240.0, 1320.0, loop_d)
	elif loop_d < 1680.0:
		return 0.0
	elif loop_d < 1800.0:
		return smoothstep(1680.0, 1800.0, loop_d)
	else:
		return 1.0

func _get_smooth_winter_weight(dist: float) -> float:
	var loop_d: float = fmod(maxf(0.0, dist), full_world_loop_meters)
	if loop_d < 2520.0:
		return 0.0
	elif loop_d < 2760.0:
		return smoothstep(2520.0, 2760.0, loop_d)
	elif loop_d < 3080.0:
		return 1.0
	else:
		return 1.0 - smoothstep(3080.0, 3250.0, loop_d)

func _create_procedural_textures() -> void:
	var grad := Gradient.new()
	grad.colors = PackedColorArray([
		Color(1.0, 0.98, 0.92, 0.95),
		Color(1.0, 0.95, 0.82, 0.42),
		Color(1.0, 0.92, 0.75, 0.0)
	])
	grad.offsets = PackedFloat32Array([0.0, 0.38, 1.0])

	flare_texture = GradientTexture2D.new()
	flare_texture.gradient = grad
	flare_texture.fill = GradientTexture2D.FILL_RADIAL
	flare_texture.fill_from = Vector2(0.5, 0.5)
	flare_texture.fill_to = Vector2(0.5, 0.0)
	flare_texture.width = 96
	flare_texture.height = 96

	var road_noise := FastNoiseLite.new()
	road_noise.seed = 42
	road_noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	road_noise.frequency = 0.28
	road_noise.fractal_octaves = 2

	var road_grad := Gradient.new()
	road_grad.colors = PackedColorArray([Color("#1c2026"), Color("#292e36"), Color("#373d47")])
	road_grad.offsets = PackedFloat32Array([0.0, 0.55, 1.0])

	asphalt_texture = NoiseTexture2D.new()
	asphalt_texture.noise = road_noise
	asphalt_texture.color_ramp = road_grad
	asphalt_texture.seamless = true
	asphalt_texture.width = 256
	asphalt_texture.height = 256

	asphalt_bump = NoiseTexture2D.new()
	asphalt_bump.noise = road_noise
	asphalt_bump.seamless = true
	asphalt_bump.as_normal_map = true
	asphalt_bump.bump_strength = 3.2
	asphalt_bump.width = 256
	asphalt_bump.height = 256

	var grass_noise := FastNoiseLite.new()
	grass_noise.seed = 99
	grass_noise.frequency = 0.055
	grass_noise.fractal_octaves = 3

	var grass_grad := Gradient.new()
	grass_grad.colors = PackedColorArray([Color("#6b7a62"), Color("#8fa182"), Color("#b8c4ab")])
	grass_grad.offsets = PackedFloat32Array([0.0, 0.5, 1.0])

	terrain_texture = NoiseTexture2D.new()
	terrain_texture.noise = grass_noise
	terrain_texture.color_ramp = grass_grad
	terrain_texture.seamless = true
	terrain_texture.width = 256
	terrain_texture.height = 256

func _setup_aaa_environment() -> void:
	get_viewport().msaa_3d = Viewport.MSAA_2X

	var world_env := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if not world_env:
		world_env = WorldEnvironment.new()
		add_child(world_env)

	env_res = Environment.new()
	env_res.background_mode = Environment.BG_SKY

	sky_mat = ProceduralSkyMaterial.new()
	sky_mat.sun_angle_max = 16.0

	var sky := Sky.new()
	sky.sky_material = sky_mat
	env_res.sky = sky

	env_res.tonemap_mode = Environment.TONE_MAPPER_ACES
	env_res.glow_enabled = true
	env_res.glow_intensity = 0.35
	env_res.glow_strength = 0.72
	env_res.glow_bloom = 0.04
	env_res.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT

	env_res.fog_enabled = true
	env_res.fog_density = 0.0011
	env_res.fog_sky_affect = 0.45

	world_env.environment = env_res

	sun_light = get_node_or_null("DirectionalLight3D") as DirectionalLight3D
	if sun_light:
		sun_light.shadow_enabled = true

	_apply_atmosphere(0.0, 0.0, 1.0)

func _apply_atmosphere(night_t: float, winter_t: float, lamp_t: float) -> void:
	var day_top: Color = Color("#3a6085").lerp(Color("#6488a8"), winter_t)
	var day_hor: Color = Color("#c8b69e").lerp(Color("#cbd5e1"), winter_t)
	var day_gnd: Color = Color("#282e21").lerp(Color("#cbd5e1"), winter_t)
	var day_fog: Color = Color("#b5a590").lerp(Color("#cbd5e1"), winter_t)

	if sky_mat:
		sky_mat.sky_top_color = day_top.lerp(Color("#010206"), night_t)
		sky_mat.sky_horizon_color = day_hor.lerp(Color("#050812"), night_t)
		sky_mat.ground_bottom_color = day_gnd.lerp(Color("#010204"), night_t)
		sky_mat.ground_horizon_color = day_hor.lerp(Color("#04060d"), night_t)

	if env_res:
		env_res.fog_light_color = day_fog.lerp(Color("#03050a"), night_t)
		env_res.fog_density = lerpf(lerpf(0.0011, 0.0016, winter_t), 0.0020, night_t)
		env_res.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		var night_amb: float = lerpf(0.035, 0.11, lamp_t)
		env_res.ambient_light_energy = lerpf(lerpf(0.85, 0.92, winter_t), night_amb, night_t)

	if sun_light:
		var day_sun: Color = Color("#fff1d6").lerp(Color("#f1f5f9"), winter_t)
		sun_light.light_color = day_sun.lerp(Color("#1e293b"), night_t)
		sun_light.light_energy = lerpf(1.45, 0.0, night_t)
		sun_light.rotation_degrees.x = lerpf(-34.0, -58.0, night_t)

	if streetlamp_mat:
		streetlamp_mat.albedo_color = Color(1.0, 0.97, 0.88)
		streetlamp_mat.emission = Color(1.0, 0.94, 0.78)
		streetlamp_mat.emission_energy_multiplier = lerpf(0.4, 3.6 * lamp_t, night_t)

	if is_instance_valid(player):
		if player.has_method("set_night_factor"):
			player.set_night_factor(night_t)
		if player.has_method("set_snow_intensity"):
			player.set_snow_intensity(winter_t)

func _widen_and_texture_base_highway() -> void:
	var road_mesh_inst := base_highway.get_node_or_null("MeshInstance3D") as MeshInstance3D
	if road_mesh_inst:
		var wider_box := BoxMesh.new()
		wider_box.size = Vector3(ROAD_WIDTH, 0.2, segment_length)

		var road_mat := StandardMaterial3D.new()
		road_mat.albedo_texture = asphalt_texture
		road_mat.normal_enabled = true
		road_mat.normal_texture = asphalt_bump
		road_mat.uv1_scale = Vector3(6.0, 84.0, 1.0)
		road_mat.roughness = 0.85
		wider_box.material = road_mat
		road_mesh_inst.mesh = wider_box
		road_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var left_line := base_highway.get_node_or_null("LeftLine") as MeshInstance3D
	if left_line:
		left_line.position.x = -6.65
		left_line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var right_line := base_highway.get_node_or_null("RightLine") as MeshInstance3D
	if right_line:
		right_line.position.x = 6.65
		right_line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _setup_infinite_highway() -> void:
	var clean_template: StaticBody3D = base_highway.duplicate()
	road_segments.append(base_highway)

	for i in range(1, 3):
		var clone: StaticBody3D = clean_template.duplicate()
		clone.position.z = base_highway.position.z - (segment_length * i)
		add_child(clone)
		road_segments.append(clone)

	clean_template.queue_free()

	for i in range(road_segments.size()):
		_build_segment_scenery(road_segments[i], segment_length * i)

func _disable_scenery_shadows(node: Node) -> void:
	if node is GeometryInstance3D:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child in node.get_children():
		_disable_scenery_shadows(child)

func _build_segment_scenery(road: Node3D, seg_start_dist: float) -> void:
	var old_scenery := road.get_node_or_null("DynamicScenery")
	if old_scenery:
		for i in range(animated_pedestrians.size() - 1, -1, -1):
			var ped_node: Node3D = animated_pedestrians[i]["node"]
			if not is_instance_valid(ped_node) or old_scenery.is_ancestor_of(ped_node):
				animated_pedestrians.remove_at(i)
		for i in range(animated_animals.size() - 1, -1, -1):
			var anim_node: Node3D = animated_animals[i]["node"]
			if not is_instance_valid(anim_node) or old_scenery.is_ancestor_of(anim_node):
				animated_animals.remove_at(i)
		old_scenery.queue_free()

	var root := Node3D.new()
	root.name = "DynamicScenery"
	road.add_child(root)

	var mid_dist: float = seg_start_dist + (segment_length * 0.5)
	var biome: int = _get_biome_for_distance(mid_dist)
	var winter_blend: float = _get_smooth_winter_weight(mid_dist)
	var is_dark_night: bool = (biome == Biome.DARK_NIGHT)
	var is_lit_night: bool = (biome == Biome.LIT_NIGHT)
	var is_any_night: bool = is_dark_night or is_lit_night

	var dash_mesh := BoxMesh.new()
	dash_mesh.size = Vector3(0.22, 0.02, 4.6)
	var dash_mat := StandardMaterial3D.new()
	dash_mat.albedo_color = Color(0.93, 0.92, 0.88)
	dash_mat.roughness = 0.72
	dash_mesh.material = dash_mat

	for lane_x in [-2.2, 2.2]:
		var z: float = -segment_length * 0.5 + 5.0
		while z < segment_length * 0.5:
			var dash := MeshInstance3D.new()
			dash.mesh = dash_mesh
			dash.position = Vector3(lane_x, 0.11, z)
			root.add_child(dash)
			z += 10.0

	var rail_x: float = 7.45
	var rail_mesh := BoxMesh.new()
	rail_mesh.size = Vector3(0.22, 0.45, segment_length)
	var rail_mat := StandardMaterial3D.new()
	rail_mat.albedo_color = Color("#9ca3af")
	rail_mat.metallic = 0.35
	rail_mat.roughness = 0.5
	rail_mesh.material = rail_mat

	var post_mesh := BoxMesh.new()
	post_mesh.size = Vector3(0.24, 0.75, 0.24)
	var reflector_mesh := BoxMesh.new()
	reflector_mesh.size = Vector3(0.26, 0.12, 0.3)
	var reflector_mat := StandardMaterial3D.new()
	reflector_mat.albedo_color = Color("#f59e0b")
	reflector_mat.emission_enabled = true
	reflector_mat.emission = Color("#d97706")
	reflector_mat.emission_energy_multiplier = 0.55 if is_dark_night else 0.75
	reflector_mesh.material = reflector_mat

	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.08
	pole_mesh.bottom_radius = 0.13
	pole_mesh.height = 7.8
	pole_mesh.material = rail_mat

	var arm_mesh := BoxMesh.new()
	arm_mesh.size = Vector3(2.8, 0.11, 0.13)
	arm_mesh.material = rail_mat

	var lamp_mesh := BoxMesh.new()
	lamp_mesh.size = Vector3(0.72, 0.09, 0.28)
	if not streetlamp_mat:
		streetlamp_mat = StandardMaterial3D.new()
		streetlamp_mat.albedo_color = Color(1.0, 0.97, 0.88)
		streetlamp_mat.emission_enabled = true
		streetlamp_mat.emission = Color(1.0, 0.94, 0.78)
		streetlamp_mat.emission_energy_multiplier = 0.45
	lamp_mesh.material = streetlamp_mat

	for side in [-1.0, 1.0]:
		var rail := MeshInstance3D.new()
		rail.mesh = rail_mesh
		rail.position = Vector3(side * rail_x, 0.55, 0.0)
		root.add_child(rail)

		var pz: float = -segment_length * 0.5 + 10.0
		while pz < segment_length * 0.5:
			var post := MeshInstance3D.new()
			post.mesh = post_mesh
			post.position = Vector3(side * (rail_x + 0.05), 0.38, pz)
			root.add_child(post)

			var ref := MeshInstance3D.new()
			ref.mesh = reflector_mesh
			ref.position = Vector3(side * (rail_x - 0.07), 0.58, pz)
			root.add_child(ref)
			pz += 20.0

		if not is_dark_night:
			var lz: float = -segment_length * 0.5 + 18.0
			var lamp_step: float = 28.0 if is_lit_night else 50.0
			while lz < segment_length * 0.5:
				var world_z_dist: float = seg_start_dist + (segment_length * 0.5 + lz)
				var lamp_strength: float = _get_smooth_lamp_weight(world_z_dist)

				var pole := MeshInstance3D.new()
				pole.mesh = pole_mesh
				pole.position = Vector3(side * (rail_x + 0.55), 3.9, lz)
				root.add_child(pole)

				var arm := MeshInstance3D.new()
				arm.mesh = arm_mesh
				arm.position = Vector3(side * (rail_x - 0.75), 7.75, lz)
				root.add_child(arm)

				var lamp := MeshInstance3D.new()
				lamp.mesh = lamp_mesh
				lamp.position = Vector3(side * (rail_x - 2.05), 7.68, lz)
				root.add_child(lamp)

				if is_lit_night and lamp_strength > 0.05:
					var spot := SpotLight3D.new()
					spot.position = Vector3(side * (rail_x - 2.2), 7.6, lz)
					spot.rotation_degrees = Vector3(-86.0, 0.0, 0.0)
					spot.light_color = Color(1.0, 0.94, 0.80)
					spot.light_energy = 11.5 * lamp_strength
					spot.spot_range = 34.0
					spot.spot_angle = 72.0
					spot.spot_attenuation = 0.85
					root.add_child(spot)

				lz += lamp_step

	if biome == Biome.CITY or biome == Biome.TWILIGHT_CITY:
		_build_city_ground_and_scenery(root)
	elif biome == Biome.BEACH:
		_build_coastal_beach_scenery(root)
	elif biome == Biome.FOREST:
		_build_wildlife_forest_scenery(root, false, seg_start_dist)
	elif is_any_night:
		_build_wildlife_forest_scenery(root, true, seg_start_dist)
	else:
		_build_countryside_or_winter_scenery(root, seg_start_dist)

	if not is_any_night:
		if randf() > 0.45:
			_add_concrete_overpass(root)
		else:
			_add_highway_gantry(root, rail_mat, winter_blend >= 0.5)

	_disable_scenery_shadows(root)

func _create_articulated_person(coat_color: Color, pants_color: Color, scale_mult: float = 1.32) -> Dictionary:
	var person := Node3D.new()
	person.scale = Vector3.ONE * scale_mult

	var skin_mat := StandardMaterial3D.new()
	skin_mat.albedo_color = [Color("#e0ac8b"), Color("#c68642"), Color("#f1c27d"), Color("#8d5524")].pick_random()
	skin_mat.roughness = 0.58

	var coat_mat := StandardMaterial3D.new()
	coat_mat.albedo_color = coat_color
	coat_mat.roughness = 0.7

	var pants_mat := StandardMaterial3D.new()
	pants_mat.albedo_color = pants_color
	pants_mat.roughness = 0.8

	var shoe_mat := StandardMaterial3D.new()
	shoe_mat.albedo_color = Color("#18181b")

	var hair_mat := StandardMaterial3D.new()
	hair_mat.albedo_color = [Color("#1c1917"), Color("#451a03"), Color("#78350f"), Color("#d97706")].pick_random()

	var left_leg_pivot := Node3D.new()
	left_leg_pivot.position = Vector3(-0.11, 0.84, 0.0)
	person.add_child(left_leg_pivot)

	var right_leg_pivot := Node3D.new()
	right_leg_pivot.position = Vector3(0.11, 0.84, 0.0)
	person.add_child(right_leg_pivot)

	for pivot in [left_leg_pivot, right_leg_pivot]:
		var leg := MeshInstance3D.new()
		var l_cyl := CylinderMesh.new()
		l_cyl.top_radius = 0.082
		l_cyl.bottom_radius = 0.068
		l_cyl.height = 0.78
		l_cyl.material = pants_mat
		leg.mesh = l_cyl
		leg.position = Vector3(0.0, -0.39, 0.0)
		pivot.add_child(leg)

		var shoe := MeshInstance3D.new()
		var s_box := BoxMesh.new()
		s_box.size = Vector3(0.13, 0.09, 0.24)
		s_box.material = shoe_mat
		shoe.mesh = s_box
		shoe.position = Vector3(0.0, -0.8, 0.05)
		pivot.add_child(shoe)

	var torso := MeshInstance3D.new()
	var t_cap := CapsuleMesh.new()
	t_cap.radius = 0.205
	t_cap.height = 0.74
	t_cap.material = coat_mat
	torso.mesh = t_cap
	torso.position = Vector3(0.0, 1.18, 0.0)
	person.add_child(torso)

	var belt := MeshInstance3D.new()
	var b_cyl := CylinderMesh.new()
	b_cyl.top_radius = 0.21
	b_cyl.bottom_radius = 0.21
	b_cyl.height = 0.07
	b_cyl.material = shoe_mat
	belt.mesh = b_cyl
	belt.position = Vector3(0.0, 0.86, 0.0)
	person.add_child(belt)

	var left_arm_pivot := Node3D.new()
	left_arm_pivot.position = Vector3(-0.26, 1.46, 0.0)
	person.add_child(left_arm_pivot)

	var right_arm_pivot := Node3D.new()
	right_arm_pivot.position = Vector3(0.26, 1.46, 0.0)
	person.add_child(right_arm_pivot)

	for arm_pivot in [left_arm_pivot, right_arm_pivot]:
		var arm := MeshInstance3D.new()
		var a_cyl := CylinderMesh.new()
		a_cyl.top_radius = 0.06
		a_cyl.bottom_radius = 0.05
		a_cyl.height = 0.56
		a_cyl.material = coat_mat
		arm.mesh = a_cyl
		arm.position = Vector3(0.0, -0.28, 0.0)
		arm_pivot.add_child(arm)

		var hand := MeshInstance3D.new()
		var hd_sph := SphereMesh.new()
		hd_sph.radius = 0.055
		hd_sph.material = skin_mat
		hand.mesh = hd_sph
		hand.position = Vector3(0.0, -0.58, 0.0)
		arm_pivot.add_child(hand)

	var neck := MeshInstance3D.new()
	var n_cyl := CylinderMesh.new()
	n_cyl.top_radius = 0.065
	n_cyl.bottom_radius = 0.075
	n_cyl.height = 0.14
	n_cyl.material = skin_mat
	neck.mesh = n_cyl
	neck.position = Vector3(0.0, 1.56, 0.0)
	person.add_child(neck)

	var head := MeshInstance3D.new()
	var h_sph := SphereMesh.new()
	h_sph.radius = 0.145
	h_sph.height = 0.31
	h_sph.material = skin_mat
	head.mesh = h_sph
	head.position = Vector3(0.0, 1.72, 0.0)
	person.add_child(head)

	var hair := MeshInstance3D.new()
	var hair_sph := SphereMesh.new()
	hair_sph.radius = 0.155
	hair_sph.height = 0.23
	hair_sph.material = hair_mat
	hair.mesh = hair_sph
	hair.position = Vector3(0.0, 1.79, -0.02)
	person.add_child(hair)

	return {
		"node": person,
		"left_leg": left_leg_pivot,
		"right_leg": right_leg_pivot,
		"left_arm": left_arm_pivot,
		"right_arm": right_arm_pivot
	}

func _create_3d_window_watcher(shirt_color: Color) -> Node3D:
	var watcher := Node3D.new()

	var skin_mat := StandardMaterial3D.new()
	skin_mat.albedo_color = Color("#e0ac8b")
	skin_mat.roughness = 0.58

	var shirt_mat := StandardMaterial3D.new()
	shirt_mat.albedo_color = shirt_color
	shirt_mat.roughness = 0.7

	var hair_mat := StandardMaterial3D.new()
	hair_mat.albedo_color = [Color("#1c1917"), Color("#451a03"), Color("#78350f")].pick_random()

	var torso := MeshInstance3D.new()
	var t_cap := CapsuleMesh.new()
	t_cap.radius = 0.24
	t_cap.height = 0.75
	t_cap.material = shirt_mat
	torso.mesh = t_cap
	torso.position = Vector3(0.0, -0.1, 0.08)
	torso.rotation_degrees.z = -12.0
	watcher.add_child(torso)

	var head := MeshInstance3D.new()
	var h_sph := SphereMesh.new()
	h_sph.radius = 0.18
	h_sph.height = 0.36
	h_sph.material = skin_mat
	head.mesh = h_sph
	head.position = Vector3(0.12, 0.36, 0.0)
	watcher.add_child(head)

	var hair := MeshInstance3D.new()
	var hair_sph := SphereMesh.new()
	hair_sph.radius = 0.19
	hair_sph.height = 0.25
	hair_sph.material = hair_mat
	hair.mesh = hair_sph
	hair.position = Vector3(0.09, 0.44, 0.0)
	watcher.add_child(hair)

	for az in [-0.22, 0.22]:
		var arm := MeshInstance3D.new()
		var a_cyl := CylinderMesh.new()
		a_cyl.top_radius = 0.065
		a_cyl.bottom_radius = 0.065
		a_cyl.height = 0.42
		a_cyl.material = skin_mat
		arm.mesh = a_cyl
		arm.rotation_degrees.z = 90.0
		arm.position = Vector3(0.24, -0.18, az)
		watcher.add_child(arm)

	return watcher

func _build_city_ground_and_scenery(root: Node3D) -> void:
	var ground_mesh := BoxMesh.new()
	ground_mesh.size = Vector3(280.0, 0.2, segment_length)
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color("#3a3f47")
	ground_mat.roughness = 0.9
	ground_mesh.material = ground_mat

	var walk_mesh := BoxMesh.new()
	walk_mesh.size = Vector3(4.2, 0.24, segment_length)
	var walk_mat := StandardMaterial3D.new()
	walk_mat.albedo_color = Color("#a8a29e")
	walk_mat.roughness = 0.85
	walk_mesh.material = walk_mat

	var wall_colors: Array[Color] = [
		Color("#d6cfc2"), Color("#c8b6a6"), Color("#b8c0c8"),
		Color("#d9c2a3"), Color("#a89f91"), Color("#c9b199")
	]
	var roof_colors: Array[Color] = [
		Color("#5c3a2e"), Color("#3f4752"), Color("#6e473b"), Color("#4b5563")
	]
	var coat_colors: Array[Color] = [
		Color("#2563eb"), Color("#dc2626"), Color("#eab308"),
		Color("#16a34a"), Color("#9333ea"), Color("#f8fafc"), Color("#0284c7")
	]
	var pants_colors: Array[Color] = [
		Color("#1e293b"), Color("#334155"), Color("#3f3f46"), Color("#1e3a5f")
	]

	var win_interior_mat := StandardMaterial3D.new()
	win_interior_mat.albedo_color = Color("#fef08a")
	win_interior_mat.emission_enabled = true
	win_interior_mat.emission = Color("#fde047")
	win_interior_mat.emission_energy_multiplier = 1.05

	var win_glass_mat := StandardMaterial3D.new()
	win_glass_mat.albedo_color = Color("#1e293b")
	win_glass_mat.metallic = 0.65
	win_glass_mat.roughness = 0.18

	var frame_mat := StandardMaterial3D.new()
	frame_mat.albedo_color = Color("#f5f5f4")
	frame_mat.roughness = 0.6

	var door_mat := StandardMaterial3D.new()
	door_mat.albedo_color = Color("#451a03")
	door_mat.roughness = 0.7

	var bark_mat := StandardMaterial3D.new()
	bark_mat.albedo_color = Color("#4d3829")
	var tree_mat := StandardMaterial3D.new()
	tree_mat.albedo_color = Color("#3f5e36")
	tree_mat.roughness = 0.85

	var fence_mat := StandardMaterial3D.new()
	fence_mat.albedo_color = Color("#78716c")

	for side in [SCENERY_SIDE, BUILDING_SIDE]:
		var ground := MeshInstance3D.new()
		ground.mesh = ground_mesh
		ground.position = Vector3(side * 147.0, -0.05, 0.0)
		root.add_child(ground)

		var sidewalk := MeshInstance3D.new()
		sidewalk.mesh = walk_mesh
		sidewalk.position = Vector3(side * 9.3, -0.01, 0.0)
		root.add_child(sidewalk)

		var pz_walk: float = -segment_length * 0.5 + 14.0
		while pz_walk < segment_length * 0.5 - 14.0:
			var ped_dict: Dictionary = _create_articulated_person(
				coat_colors.pick_random(),
				pants_colors.pick_random(),
				1.32
			)
			var walker: Node3D = ped_dict["node"]
			var walk_dir: float = 1.0 if randf() > 0.5 else -1.0
			walker.position = Vector3(side * randf_range(8.8, 10.2), 0.12, pz_walk)
			walker.rotation_degrees.y = 0.0 if walk_dir > 0.0 else 180.0
			root.add_child(walker)

			ped_dict["dir"] = walk_dir
			ped_dict["speed"] = randf_range(2.2, 3.4)
			ped_dict["phase"] = randf() * TAU
			animated_pedestrians.append(ped_dict)
			pz_walk += randf_range(22.0, 36.0)

		var hz: float = -segment_length * 0.5 + 14.0
		while hz < segment_length * 0.5 - 10.0:
			var house_w: float = randf_range(8.0, 11.5)
			var house_h: float = randf_range(5.0, 7.6)
			var house_d: float = randf_range(9.0, 13.5)
			var house_x: float = side * randf_range(17.2, 20.8)

			var house := Node3D.new()
			house.position = Vector3(house_x, 0.0, hz)

			var body := MeshInstance3D.new()
			var b_box := BoxMesh.new()
			b_box.size = Vector3(house_w, house_h, house_d)
			var w_mat := StandardMaterial3D.new()
			w_mat.albedo_color = wall_colors.pick_random()
			w_mat.roughness = 0.85
			b_box.material = w_mat
			body.mesh = b_box
			body.position.y = house_h * 0.5
			house.add_child(body)

			var roof := MeshInstance3D.new()
			var r_prism := PrismMesh.new()
			r_prism.size = Vector3(house_w + 1.1, 2.5, house_d + 1.1)
			var r_mat := StandardMaterial3D.new()
			r_mat.albedo_color = roof_colors.pick_random()
			r_mat.roughness = 0.8
			r_prism.material = r_mat
			roof.mesh = r_prism
			roof.position.y = house_h + 1.25
			house.add_child(roof)

			var eave := MeshInstance3D.new()
			var e_box := BoxMesh.new()
			e_box.size = Vector3(house_w + 1.2, 0.22, house_d + 1.2)
			e_box.material = frame_mat
			eave.mesh = e_box
			eave.position.y = house_h + 0.05
			house.add_child(eave)

			var face_x: float = -side * (house_w * 0.5)
			var door := MeshInstance3D.new()
			var d_box := BoxMesh.new()
			d_box.size = Vector3(0.16, 2.15, 1.15)
			d_box.material = door_mat
			door.mesh = d_box
			door.position = Vector3(face_x - side * 0.06, 1.15, 0.0)
			house.add_child(door)

			var stoop := MeshInstance3D.new()
			var st_box := BoxMesh.new()
			st_box.size = Vector3(1.1, 0.28, 1.8)
			st_box.material = walk_mat
			stoop.mesh = st_box
			stoop.position = Vector3(face_x - side * 0.55, 0.14, 0.0)
			house.add_child(stoop)

			for wy in [2.1, 4.7]:
				if wy > house_h - 0.85:
					continue
				for wz in [-house_d * 0.28, house_d * 0.28]:
					var is_open_lit: bool = randf() > 0.3
					var win_group := Node3D.new()
					win_group.position = Vector3(face_x, wy, wz)
					win_group.rotation_degrees.y = 0.0 if side < 0.0 else 180.0

					var pane := MeshInstance3D.new()
					var p_box := BoxMesh.new()
					p_box.size = Vector3(0.06, 1.35, 1.55)
					p_box.material = win_interior_mat if is_open_lit else win_glass_mat
					pane.mesh = p_box
					pane.position = Vector3(0.03, 0.0, 0.0)
					win_group.add_child(pane)

					var sill := MeshInstance3D.new()
					var s_box := BoxMesh.new()
					s_box.size = Vector3(0.28, 0.12, 1.72)
					s_box.material = frame_mat
					sill.mesh = s_box
					sill.position = Vector3(0.12, -0.7, 0.0)
					win_group.add_child(sill)

					var top_frame := MeshInstance3D.new()
					top_frame.mesh = s_box
					top_frame.position = Vector3(0.12, 0.7, 0.0)
					win_group.add_child(top_frame)

					if is_open_lit and randf() > 0.45:
						var watcher: Node3D = _create_3d_window_watcher(coat_colors.pick_random())
						watcher.position = Vector3(0.1, -0.25, randf_range(-0.22, 0.22))
						win_group.add_child(watcher)

					house.add_child(win_group)

			var yard_wall := MeshInstance3D.new()
			var y_box := BoxMesh.new()
			y_box.size = Vector3(0.35, 1.05, house_d + 2.0)
			y_box.material = fence_mat
			yard_wall.mesh = y_box
			yard_wall.position = Vector3(-side * (house_w * 0.5 + 2.2), 0.52, 0.0)
			house.add_child(yard_wall)

			root.add_child(house)

			var bg_building := MeshInstance3D.new()
			var bg_box := BoxMesh.new()
			var bg_h: float = randf_range(14.0, 26.0)
			bg_box.size = Vector3(randf_range(10.0, 15.0), bg_h, randf_range(12.0, 18.0))
			var bg_mat := StandardMaterial3D.new()
			bg_mat.albedo_color = Color("#4b5563").lerp(Color("#6b7280"), randf())
			bg_mat.roughness = 0.85
			bg_box.material = bg_mat
			bg_building.mesh = bg_box
			bg_building.position = Vector3(side * randf_range(35.0, 50.0), bg_h * 0.5, hz + 5.0)
			root.add_child(bg_building)

			var st_tree := Node3D.new()
			st_tree.position = Vector3(side * 11.4, 0.0, hz + house_d * 0.5 + 2.2)
			var trunk := MeshInstance3D.new()
			var t_cyl := CylinderMesh.new()
			t_cyl.top_radius = 0.12
			t_cyl.bottom_radius = 0.2
			t_cyl.height = 2.6
			t_cyl.material = bark_mat
			trunk.mesh = t_cyl
			trunk.position.y = 1.3
			st_tree.add_child(trunk)

			var crown := MeshInstance3D.new()
			var ico := SphereMesh.new()
			ico.radius = 1.35
			ico.height = 2.2
			ico.radial_segments = 6
			ico.rings = 3
			ico.material = tree_mat
			crown.mesh = ico
			crown.position.y = 3.2
			st_tree.add_child(crown)
			root.add_child(st_tree)

			hz += house_d + randf_range(5.5, 9.0)

func _build_coastal_beach_scenery(root: Node3D) -> void:
	# LEFT SIDE (-1.0): Boardwalk, Golden Sand, Surf Foam & Open Ocean
	var boardwalk := MeshInstance3D.new()
	var bw_box := BoxMesh.new()
	bw_box.size = Vector3(3.6, 0.24, segment_length)
	var bw_mat := StandardMaterial3D.new()
	bw_mat.albedo_color = Color("#926c49")
	bw_mat.roughness = 0.85
	bw_box.material = bw_mat
	boardwalk.mesh = bw_box
	boardwalk.position = Vector3(SCENERY_SIDE * 9.0, -0.01, 0.0)
	root.add_child(boardwalk)

	var sand := MeshInstance3D.new()
	var sand_box := BoxMesh.new()
	sand_box.size = Vector3(26.0, 0.2, segment_length)
	var sand_mat := StandardMaterial3D.new()
	sand_mat.albedo_color = Color("#e7cfa1")
	sand_mat.roughness = 0.92
	sand_box.material = sand_mat
	sand.mesh = sand_box
	sand.position = Vector3(SCENERY_SIDE * 23.8, -0.06, 0.0)
	root.add_child(sand)

	var foam := MeshInstance3D.new()
	var foam_box := BoxMesh.new()
	foam_box.size = Vector3(2.2, 0.16, segment_length)
	var foam_mat := StandardMaterial3D.new()
	foam_mat.albedo_color = Color("#e0f2fe")
	foam_mat.roughness = 0.4
	foam_box.material = foam_mat
	foam.mesh = foam_box
	foam.position = Vector3(SCENERY_SIDE * 37.8, -0.08, 0.0)
	root.add_child(foam)

	var ocean := MeshInstance3D.new()
	var ocean_box := BoxMesh.new()
	ocean_box.size = Vector3(240.0, 0.14, segment_length)
	var ocean_mat := StandardMaterial3D.new()
	ocean_mat.albedo_color = Color("#0284c7")
	ocean_mat.metallic = 0.35
	ocean_mat.roughness = 0.18
	ocean_box.material = ocean_mat
	ocean.mesh = ocean_box
	ocean.position = Vector3(SCENERY_SIDE * 158.8, -0.1, 0.0)
	root.add_child(ocean)

	var swim_colors: Array[Color] = [
		Color("#f43f5e"), Color("#38bdf8"), Color("#facc15"),
		Color("#fb923c"), Color("#a855f7"), Color("#f8fafc")
	]
	var umbrella_colors: Array[Color] = [
		Color("#ef4444"), Color("#0ea5e9"), Color("#f59e0b"), Color("#10b981")
	]

	var bz: float = -segment_length * 0.5 + 16.0
	while bz < segment_length * 0.5 - 16.0:
		var beach_ped: Dictionary = _create_articulated_person(
			swim_colors.pick_random(),
			Color("#d97706"),
			1.32
		)
		var b_node: Node3D = beach_ped["node"]
		var walk_dir: float = 1.0 if randf() > 0.5 else -1.0
		b_node.position = Vector3(SCENERY_SIDE * randf_range(14.0, 28.0), 0.06, bz)
		b_node.rotation_degrees.y = 0.0 if walk_dir > 0.0 else 180.0
		root.add_child(b_node)
		beach_ped["dir"] = walk_dir
		beach_ped["speed"] = randf_range(1.6, 2.5)
		beach_ped["phase"] = randf() * TAU
		animated_pedestrians.append(beach_ped)

		var umb_x: float = SCENERY_SIDE * randf_range(16.0, 31.0)
		var umb_z: float = bz + 7.5
		var pole := MeshInstance3D.new()
		var p_cyl := CylinderMesh.new()
		p_cyl.top_radius = 0.05
		p_cyl.bottom_radius = 0.05
		p_cyl.height = 2.5
		pole.mesh = p_cyl
		pole.position = Vector3(umb_x, 1.25, umb_z)
		root.add_child(pole)

		var canopy := MeshInstance3D.new()
		var c_cone := CylinderMesh.new()
		c_cone.top_radius = 0.12
		c_cone.bottom_radius = 1.85
		c_cone.height = 0.65
		c_cone.radial_segments = 8
		var u_mat := StandardMaterial3D.new()
		u_mat.albedo_color = umbrella_colors.pick_random()
		c_cone.material = u_mat
		canopy.mesh = c_cone
		canopy.position = Vector3(umb_x, 2.45, umb_z)
		root.add_child(canopy)

		var towel := MeshInstance3D.new()
		var tw_box := BoxMesh.new()
		tw_box.size = Vector3(1.1, 0.04, 2.1)
		tw_box.material = u_mat
		towel.mesh = tw_box
		towel.position = Vector3(umb_x + SCENERY_SIDE * 1.2, 0.06, umb_z)
		root.add_child(towel)

		bz += randf_range(22.0, 34.0)

	# RIGHT SIDE (+1.0): Natural paved stone sidewalk & lush ground (no bright white sheet) + tightly packed beachfront resorts close to the road
	var right_walk := MeshInstance3D.new()
	var rw_box := BoxMesh.new()
	rw_box.size = Vector3(4.2, 0.24, segment_length)
	var rw_mat := StandardMaterial3D.new()
	rw_mat.albedo_color = Color("#8c857e")
	rw_mat.roughness = 0.88
	rw_box.material = rw_mat
	right_walk.mesh = rw_box
	right_walk.position = Vector3(BUILDING_SIDE * 9.3, -0.01, 0.0)
	root.add_child(right_walk)

	var right_ground := MeshInstance3D.new()
	var rg_box := BoxMesh.new()
	rg_box.size = Vector3(280.0, 0.2, segment_length)
	var rg_mat := StandardMaterial3D.new()
	rg_mat.albedo_color = Color("#4a5844")
	rg_mat.roughness = 0.92
	rg_box.material = rg_mat
	right_ground.mesh = rg_box
	right_ground.position = Vector3(BUILDING_SIDE * 147.0, -0.05, 0.0)
	root.add_child(right_ground)

	var coastal_colors: Array[Color] = [
		Color("#e8dfd1"), Color("#f5e6c8"), Color("#d6e4ec"),
		Color("#ebd8c8"), Color("#f2dec4")
	]
	var trim_mat := StandardMaterial3D.new()
	trim_mat.albedo_color = Color("#d6d3d1")
	trim_mat.roughness = 0.65

	var win_lit_mat := StandardMaterial3D.new()
	win_lit_mat.albedo_color = Color("#fef08a")
	win_lit_mat.emission_enabled = true
	win_lit_mat.emission = Color("#fde047")
	win_lit_mat.emission_energy_multiplier = 0.95

	var palm_trunk_mat := StandardMaterial3D.new()
	palm_trunk_mat.albedo_color = Color("#78553a")
	var palm_leaf_mat := StandardMaterial3D.new()
	palm_leaf_mat.albedo_color = Color("#3f6212")

	var rz: float = -segment_length * 0.5 + 8.0
	while rz < segment_length * 0.5 - 6.0:
		var bw: float = randf_range(9.5, 13.0)
		var bh: float = randf_range(8.5, 16.0)
		var bd: float = randf_range(12.5, 17.5)
		# Placed right next to the sidewalk (inner face at x ~ 11.4m) so there is zero empty gap
		var bx: float = BUILDING_SIDE * (11.4 + bw * 0.5)

		var resort := MeshInstance3D.new()
		var r_box := BoxMesh.new()
		r_box.size = Vector3(bw, bh, bd)
		var r_mat := StandardMaterial3D.new()
		r_mat.albedo_color = coastal_colors.pick_random()
		r_mat.roughness = 0.78
		r_box.material = r_mat
		resort.mesh = r_box
		resort.position = Vector3(bx, bh * 0.5, rz)
		root.add_child(resort)

		var cornice := MeshInstance3D.new()
		var c_box := BoxMesh.new()
		c_box.size = Vector3(bw + 0.7, 0.42, bd + 0.7)
		c_box.material = trim_mat
		cornice.mesh = c_box
		cornice.position = Vector3(bx, bh + 0.21, rz)
		root.add_child(cornice)

		var penthouse := MeshInstance3D.new()
		var ph_box := BoxMesh.new()
		ph_box.size = Vector3(bw * 0.58, 1.7, bd * 0.55)
		ph_box.material = r_mat
		penthouse.mesh = ph_box
		penthouse.position = Vector3(bx, bh + 1.05, rz)
		root.add_child(penthouse)

		for wy in [3.0, 6.2, 9.4, 12.6]:
			if wy > bh - 1.2:
				continue
			var balcony := MeshInstance3D.new()
			var bal_box := BoxMesh.new()
			bal_box.size = Vector3(0.75, 0.22, bd - 0.5)
			bal_box.material = trim_mat
			balcony.mesh = bal_box
			balcony.position = Vector3(bx - BUILDING_SIDE * (bw * 0.5 + 0.3), wy - 0.75, rz)
			root.add_child(balcony)

			for wz in [-bd * 0.32, 0.0, bd * 0.32]:
				var w := MeshInstance3D.new()
				var wb := BoxMesh.new()
				wb.size = Vector3(0.1, 1.35, 1.75)
				wb.material = win_lit_mat
				w.mesh = wb
				w.position = Vector3(bx - BUILDING_SIDE * (bw * 0.5 + 0.04), wy, rz + wz)
				root.add_child(w)

		# Palm tree tucked into the narrow gap between adjacent beachfront buildings
		var palm := Node3D.new()
		palm.position = Vector3(BUILDING_SIDE * 10.6, 0.0, rz + bd * 0.5 + 0.8)
		var p_trunk := MeshInstance3D.new()
		var pt_cyl := CylinderMesh.new()
		pt_cyl.top_radius = 0.14
		pt_cyl.bottom_radius = 0.24
		pt_cyl.height = 5.4
		pt_cyl.material = palm_trunk_mat
		p_trunk.mesh = pt_cyl
		p_trunk.position.y = 2.7
		p_trunk.rotation_degrees.z = BUILDING_SIDE * 6.0
		palm.add_child(p_trunk)

		for angle_idx in range(5):
			var frond := MeshInstance3D.new()
			var f_box := BoxMesh.new()
			f_box.size = Vector3(2.4, 0.12, 0.55)
			f_box.material = palm_leaf_mat
			frond.mesh = f_box
			frond.position = Vector3(-BUILDING_SIDE * 0.3, 5.4, 0.0)
			frond.rotation_degrees.y = angle_idx * 72.0
			frond.rotation_degrees.z = -18.0
			palm.add_child(frond)
		root.add_child(palm)

		# Tight spacing so buildings sit close together along the avenue
		rz += bd + randf_range(1.6, 3.0)

func _build_wildlife_forest_scenery(root: Node3D, is_night: bool, seg_start_dist: float) -> void:
	var ground_mesh := BoxMesh.new()
	ground_mesh.size = Vector3(280.0, 0.2, segment_length)
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color("#131d14") if is_night else Color("#243822")
	ground_mat.roughness = 0.95
	ground_mesh.material = ground_mat

	var dirt_mesh := BoxMesh.new()
	dirt_mesh.size = Vector3(3.8, 0.22, segment_length)
	var dirt_mat := StandardMaterial3D.new()
	dirt_mat.albedo_color = Color("#26201b") if is_night else Color("#4a3b2c")
	dirt_mat.roughness = 0.92
	dirt_mesh.material = dirt_mat

	var bark_mat := StandardMaterial3D.new()
	bark_mat.albedo_color = Color("#241911") if is_night else Color("#3e2b1d")

	var forest_mats: Array[StandardMaterial3D] = []
	var hexes: Array[String]
	if is_night:
		hexes = ["#0e2114", "#142b1a", "#19331f"]
	else:
		hexes = ["#1b4328", "#265331", "#336136", "#3d6b39", "#1f3d26"]
	for hex in hexes:
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(hex)
		m.roughness = 0.86
		forest_mats.append(m)

	var deer_mat := StandardMaterial3D.new()
	deer_mat.albedo_color = Color("#9a6b43")
	deer_mat.roughness = 0.78

	var fox_mat := StandardMaterial3D.new()
	fox_mat.albedo_color = Color("#d95b26")
	fox_mat.roughness = 0.78

	var antler_mat := StandardMaterial3D.new()
	antler_mat.albedo_color = Color("#f3ead8")

	for side in [SCENERY_SIDE, BUILDING_SIDE]:
		var ground := MeshInstance3D.new()
		ground.mesh = ground_mesh
		ground.position = Vector3(side * 147.0, -0.05, 0.0)
		root.add_child(ground)

		var dirt := MeshInstance3D.new()
		dirt.mesh = dirt_mesh
		dirt.position = Vector3(side * 9.1, -0.02, 0.0)
		root.add_child(dirt)

		var rows: Array[Vector2] = [
			Vector2(10.8, 15.5),
			Vector2(16.5, 26.0),
			Vector2(27.0, 44.0)
		]
		for row_bounds in rows:
			var tz: float = -segment_length * 0.5 + randf_range(2.0, 5.0)
			while tz < segment_length * 0.5:
				var world_d: float = seg_start_dist + (segment_length * 0.5 + tz)
				var entry_t: float = smoothstep(820.0, 940.0, fmod(world_d, full_world_loop_meters))
				var exit_t: float = 1.0 - smoothstep(2140.0, 2220.0, fmod(world_d, full_world_loop_meters))
				var density_t: float = minf(entry_t, exit_t)

				if randf() > density_t:
					tz += randf_range(5.0, 8.0)
					continue

				var tx: float = side * randf_range(row_bounds.x, row_bounds.y)
				var s: float = randf_range(1.15, 1.9) * lerpf(0.65, 1.0, density_t)
				var tree := Node3D.new()
				tree.position = Vector3(tx, 0.0, tz)
				tree.scale = Vector3.ONE * s
				tree.rotation_degrees.y = randf_range(0.0, 360.0)

				var trunk := MeshInstance3D.new()
				var t_cyl := CylinderMesh.new()
				t_cyl.top_radius = 0.16
				t_cyl.bottom_radius = 0.28
				t_cyl.height = 3.4
				t_cyl.radial_segments = 6
				t_cyl.material = bark_mat
				trunk.mesh = t_cyl
				trunk.position.y = 1.7
				tree.add_child(trunk)

				var f_mat: StandardMaterial3D = forest_mats.pick_random()
				if randf() > 0.35:
					for tier in range(3):
						var frond := MeshInstance3D.new()
						var f_cyl := CylinderMesh.new()
						f_cyl.top_radius = 0.55 - (tier * 0.12)
						f_cyl.bottom_radius = 2.15 - (tier * 0.35)
						f_cyl.height = 1.95
						f_cyl.radial_segments = 6
						f_cyl.material = f_mat
						frond.mesh = f_cyl
						frond.position.y = 2.9 + (tier * 1.45)
						tree.add_child(frond)
				else:
					for c_pos in [Vector3(0, 4.1, 0), Vector3(1.1, 3.5, 0.5), Vector3(-1.0, 3.6, -0.4)]:
						var crown := MeshInstance3D.new()
						var ico := SphereMesh.new()
						ico.radius = 1.65
						ico.height = 2.6
						ico.radial_segments = 6
						ico.rings = 3
						ico.material = f_mat
						crown.mesh = ico
						crown.position = c_pos
						tree.add_child(crown)

				root.add_child(tree)
				tz += randf_range(4.2, 6.8)

		var az: float = -segment_length * 0.5 + 14.0
		while az < segment_length * 0.5 - 14.0:
			var is_deer: bool = randf() > 0.35
			var base_x: float = side * randf_range(8.9, 9.7)

			var cover := MeshInstance3D.new()
			var bush_sph := SphereMesh.new()
			bush_sph.radius = 0.9
			bush_sph.height = 1.3
			bush_sph.radial_segments = 6
			bush_sph.rings = 3
			bush_sph.material = forest_mats.pick_random()
			cover.mesh = bush_sph
			cover.position = Vector3(base_x + side * 0.9, 0.55, az + 1.1)
			root.add_child(cover)

			var animal := Node3D.new()
			animal.position = Vector3(base_x, 0.1, az)
			animal.scale = Vector3.ONE * 1.25
			animal.rotation_degrees.y = -90.0 if side > 0.0 else 90.0

			var head_pivot := Node3D.new()

			if is_deer:
				var body := MeshInstance3D.new()
				var b_cap := CapsuleMesh.new()
				b_cap.radius = 0.31
				b_cap.height = 1.25
				b_cap.material = deer_mat
				body.mesh = b_cap
				body.rotation_degrees.x = 90.0
				body.position.y = 0.88
				animal.add_child(body)

				for lx in [-0.16, 0.16]:
					for lz in [-0.38, 0.38]:
						var leg := MeshInstance3D.new()
						var l_cyl := CylinderMesh.new()
						l_cyl.top_radius = 0.055
						l_cyl.bottom_radius = 0.045
						l_cyl.height = 0.85
						l_cyl.material = deer_mat
						leg.mesh = l_cyl
						leg.position = Vector3(lx, 0.42, lz)
						animal.add_child(leg)

				head_pivot.position = Vector3(0.0, 1.15, 0.45)
				animal.add_child(head_pivot)

				var neck := MeshInstance3D.new()
				var n_cyl := CylinderMesh.new()
				n_cyl.top_radius = 0.12
				n_cyl.bottom_radius = 0.16
				n_cyl.height = 0.62
				n_cyl.material = deer_mat
				neck.mesh = n_cyl
				neck.position = Vector3(0.0, 0.25, 0.1)
				neck.rotation_degrees.x = 18.0
				head_pivot.add_child(neck)

				var head := MeshInstance3D.new()
				var h_box := BoxMesh.new()
				h_box.size = Vector3(0.25, 0.25, 0.44)
				h_box.material = deer_mat
				head.mesh = h_box
				head.position = Vector3(0.0, 0.52, 0.24)
				head_pivot.add_child(head)

				for ax in [-0.1, 0.1]:
					var antler := MeshInstance3D.new()
					var a_box := BoxMesh.new()
					a_box.size = Vector3(0.04, 0.4, 0.18)
					a_box.material = antler_mat
					antler.mesh = a_box
					antler.position = Vector3(ax, 0.78, 0.16)
					head_pivot.add_child(antler)
			else:
				var body := MeshInstance3D.new()
				var b_cap := CapsuleMesh.new()
				b_cap.radius = 0.21
				b_cap.height = 0.88
				b_cap.material = fox_mat
				body.mesh = b_cap
				body.rotation_degrees.x = 90.0
				body.position.y = 0.44
				animal.add_child(body)

				head_pivot.position = Vector3(0.0, 0.56, 0.36)
				animal.add_child(head_pivot)

				var head := MeshInstance3D.new()
				var h_sph := SphereMesh.new()
				h_sph.radius = 0.19
				h_sph.material = fox_mat
				head.mesh = h_sph
				head.position = Vector3(0.0, 0.1, 0.12)
				head_pivot.add_child(head)

				var tail := MeshInstance3D.new()
				var t_cap := CapsuleMesh.new()
				t_cap.radius = 0.13
				t_cap.height = 0.68
				t_cap.material = fox_mat
				tail.mesh = t_cap
				tail.position = Vector3(0.0, 0.5, -0.52)
				tail.rotation_degrees.x = -35.0
				animal.add_child(tail)

			root.add_child(animal)
			animated_animals.append({
				"node": animal,
				"head_pivot": head_pivot,
				"base_x": base_x,
				"side": side,
				"phase": randf() * TAU,
				"peek_speed": randf_range(1.6, 2.8)
			})

			az += randf_range(18.0, 28.0)

func _build_countryside_or_winter_scenery(root: Node3D, seg_start_dist: float) -> void:
	var mid_dist: float = seg_start_dist + (segment_length * 0.5)
	var winter_blend: float = _get_smooth_winter_weight(mid_dist)
	var is_winter: bool = winter_blend >= 0.45

	var ground_mesh := BoxMesh.new()
	ground_mesh.size = Vector3(280.0, 0.2, segment_length)
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_texture = terrain_texture
	ground_mat.uv1_scale = Vector3(18.0, 18.0, 1.0)
	ground_mat.albedo_color = Color("#5f7348").lerp(Color("#d8e4f2"), winter_blend)
	ground_mat.roughness = lerpf(0.95, 0.84, winter_blend)
	ground_mesh.material = ground_mat

	var gravel_mesh := BoxMesh.new()
	gravel_mesh.size = Vector3(3.4, 0.22, segment_length)
	var gravel_mat := StandardMaterial3D.new()
	gravel_mat.albedo_color = Color("#575046").lerp(Color("#94a3b8"), winter_blend)
	gravel_mat.roughness = lerpf(0.92, 0.86, winter_blend)
	gravel_mesh.material = gravel_mat

	var bark_mat := StandardMaterial3D.new()
	bark_mat.albedo_color = Color("#4d3829").lerp(Color("#3b2d24"), winter_blend)
	bark_mat.roughness = 0.92

	var hex_list: Array[String]
	if is_winter:
		hex_list = ["#cbd5e1", "#94a3b8", "#334e48", "#47635c", "#e2e8f0"]
	else:
		hex_list = ["#3a5233", "#4c633b", "#5c6e3e", "#6e733b", "#7c6d39", "#2f4730"]

	var foliage_palette: Array[StandardMaterial3D] = []
	for hex in hex_list:
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(hex)
		m.roughness = 0.85
		foliage_palette.append(m)

	var fence_wood_mat := StandardMaterial3D.new()
	fence_wood_mat.albedo_color = Color("#6b4c35").lerp(Color("#8c857e"), winter_blend)
	fence_wood_mat.roughness = 0.9

	var hill_mat := StandardMaterial3D.new()
	hill_mat.albedo_texture = terrain_texture
	hill_mat.uv1_scale = Vector3(6.0, 6.0, 1.0)
	hill_mat.albedo_color = Color("#5c6b48").lerp(Color("#cbd5e1"), winter_blend)
	hill_mat.roughness = 0.92

	var mountain_mat := StandardMaterial3D.new()
	mountain_mat.albedo_color = Color("#595652").lerp(Color("#64748b"), winter_blend)
	mountain_mat.roughness = 0.9

	var snow_mat := StandardMaterial3D.new()
	snow_mat.albedo_color = Color("#e8dfd5").lerp(Color("#eef4fa"), winter_blend)
	snow_mat.roughness = 0.82

	var cabin_wall_mat := StandardMaterial3D.new()
	cabin_wall_mat.albedo_color = Color("#7c4a2d").lerp(Color("#b8c4d0"), winter_blend * 0.45)
	var cabin_roof_mat := StandardMaterial3D.new()
	cabin_roof_mat.albedo_color = Color("#451a03").lerp(Color("#e2e8f0"), winter_blend)
	var chimney_mat := StandardMaterial3D.new()
	chimney_mat.albedo_color = Color("#64748b")
	var cabin_win_mat := StandardMaterial3D.new()
	cabin_win_mat.albedo_color = Color("#fef08a")
	cabin_win_mat.emission_enabled = true
	cabin_win_mat.emission = Color("#fde047")
	cabin_win_mat.emission_energy_multiplier = 1.1

	for side in [SCENERY_SIDE, BUILDING_SIDE]:
		var ground := MeshInstance3D.new()
		ground.mesh = ground_mesh
		ground.position = Vector3(side * 147.0, -0.05, 0.0)
		root.add_child(ground)

		var gravel := MeshInstance3D.new()
		gravel.mesh = gravel_mesh
		gravel.position = Vector3(side * 8.9, -0.02, 0.0)
		root.add_child(gravel)

		if winter_blend > 0.05:
			var patch_z: float = -segment_length * 0.5 + 8.0
			while patch_z < segment_length * 0.5 - 8.0:
				var local_d: float = seg_start_dist + (segment_length * 0.5 + patch_z)
				var local_w: float = _get_smooth_winter_weight(local_d)
				if local_w > 0.08:
					var drift := MeshInstance3D.new()
					var d_sph := SphereMesh.new()
					d_sph.radius = randf_range(3.5, 7.5) * local_w
					d_sph.height = randf_range(0.5, 1.3) * local_w
					d_sph.radial_segments = 6
					d_sph.rings = 2
					d_sph.material = snow_mat if local_w < 0.6 else hill_mat
					drift.mesh = d_sph
					drift.position = Vector3(side * randf_range(11.5, 36.0), 0.08, patch_z)
					root.add_child(drift)
				patch_z += randf_range(11.0, 18.0)

	var cz: float = -segment_length * 0.5 + 18.0
	while cz < segment_length * 0.5 - 16.0:
		var cabin := Node3D.new()
		cabin.position = Vector3(BUILDING_SIDE * randf_range(16.8, 21.2), 0.0, cz)

		var body := MeshInstance3D.new()
		var b_box := BoxMesh.new()
		b_box.size = Vector3(8.0, 4.4, 9.0)
		b_box.material = cabin_wall_mat
		body.mesh = b_box
		body.position.y = 2.2
		cabin.add_child(body)

		var roof := MeshInstance3D.new()
		var r_prism := PrismMesh.new()
		r_prism.size = Vector3(9.0, 2.6, 10.0)
		r_prism.material = cabin_roof_mat
		roof.mesh = r_prism
		roof.position.y = 5.65
		cabin.add_child(roof)

		var chimney := MeshInstance3D.new()
		var ch_box := BoxMesh.new()
		ch_box.size = Vector3(0.95, 2.6, 0.95)
		ch_box.material = chimney_mat
		chimney.mesh = ch_box
		chimney.position = Vector3(1.8, 6.2, -2.2)
		cabin.add_child(chimney)

		var porch := MeshInstance3D.new()
		var p_box := BoxMesh.new()
		p_box.size = Vector3(1.8, 0.35, 8.6)
		p_box.material = fence_wood_mat
		porch.mesh = p_box
		porch.position = Vector3(-4.8, 0.18, 0.0)
		cabin.add_child(porch)

		for wz in [-2.4, 2.4]:
			var c_win := MeshInstance3D.new()
			var cw_box := BoxMesh.new()
			cw_box.size = Vector3(0.12, 1.35, 1.55)
			cw_box.material = cabin_win_mat
			c_win.mesh = cw_box
			c_win.position = Vector3(-4.04, 2.3, wz)
			cabin.add_child(c_win)

		root.add_child(cabin)
		cz += randf_range(26.0, 38.0)

	var rail_bar := MeshInstance3D.new()
	var rb_box := BoxMesh.new()
	rb_box.size = Vector3(0.12, 0.12, segment_length)
	rb_box.material = fence_wood_mat
	rail_bar.mesh = rb_box
	rail_bar.position = Vector3(SCENERY_SIDE * 10.6, 0.85, 0.0)
	root.add_child(rail_bar)

	var tz: float = -segment_length * 0.5 + 7.0
	while tz < segment_length * 0.5:
		var pos_x: float = SCENERY_SIDE * randf_range(12.2, 46.0)
		var s: float = randf_range(0.95, 1.55)
		var cedar := Node3D.new()
		cedar.position = Vector3(pos_x, 0.0, tz)
		cedar.scale = Vector3(s, s * randf_range(1.0, 1.35), s)

		var trunk := MeshInstance3D.new()
		var t_cyl := CylinderMesh.new()
		t_cyl.top_radius = 0.14
		t_cyl.bottom_radius = 0.24
		t_cyl.height = 2.6
		t_cyl.radial_segments = 6
		t_cyl.material = bark_mat
		trunk.mesh = t_cyl
		trunk.position.y = 1.3
		cedar.add_child(trunk)

		var c_mat: StandardMaterial3D = foliage_palette.pick_random()
		for tier in range(3):
			var frond := MeshInstance3D.new()
			var f_cyl := CylinderMesh.new()
			f_cyl.top_radius = 0.65 - (tier * 0.14)
			f_cyl.bottom_radius = 1.85 - (tier * 0.35)
			f_cyl.height = 1.75
			f_cyl.radial_segments = 6
			f_cyl.material = c_mat
			frond.mesh = f_cyl
			frond.position.y = 2.6 + (tier * 1.35)
			cedar.add_child(frond)
		root.add_child(cedar)
		tz += randf_range(8.0, 13.5)

	for fz in [-65.0, 15.0, 80.0]:
		var hill := MeshInstance3D.new()
		var h_mesh := CylinderMesh.new()
		h_mesh.top_radius = randf_range(10.0, 18.0)
		h_mesh.bottom_radius = randf_range(38.0, 56.0)
		h_mesh.height = randf_range(11.0, 18.0)
		h_mesh.radial_segments = 6
		h_mesh.material = hill_mat
		hill.mesh = h_mesh
		hill.position = Vector3(SCENERY_SIDE * randf_range(72.0, 96.0), h_mesh.height * 0.45, fz)
		hill.scale = Vector3(1.0, 1.0, randf_range(1.25, 1.75))
		root.add_child(hill)

	for mz in [-45.0, 55.0]:
		var m_height: float = randf_range(30.0, 44.0)
		var m_radius: float = randf_range(44.0, 62.0)
		var ridge := Node3D.new()
		ridge.position = Vector3(SCENERY_SIDE * randf_range(125.0, 155.0), 0.0, mz)
		ridge.scale = Vector3(1.0, 1.0, randf_range(1.2, 1.7))

		var m_body := MeshInstance3D.new()
		var m_cyl := CylinderMesh.new()
		m_cyl.top_radius = randf_range(6.0, 11.0)
		m_cyl.bottom_radius = m_radius
		m_cyl.height = m_height
		m_cyl.radial_segments = 6
		m_cyl.material = mountain_mat
		m_body.mesh = m_cyl
		m_body.position.y = m_height * 0.48
		ridge.add_child(m_body)

		var cap := MeshInstance3D.new()
		var s_cyl := CylinderMesh.new()
		s_cyl.top_radius = randf_range(5.5, 10.5)
		s_cyl.bottom_radius = m_radius * lerpf(0.38, 0.65, winter_blend)
		s_cyl.height = m_height * lerpf(0.26, 0.50, winter_blend)
		s_cyl.radial_segments = 6
		s_cyl.material = snow_mat
		cap.mesh = s_cyl
		cap.position.y = m_height * lerpf(0.85, 0.73, winter_blend)
		ridge.add_child(cap)
		root.add_child(ridge)

func _add_concrete_overpass(root: Node3D) -> void:
	var bridge_z: float = -35.0
	var conc_mat := StandardMaterial3D.new()
	conc_mat.albedo_color = Color("#9ca3af")
	conc_mat.roughness = 0.88

	for side in [-1.0, 1.0]:
		var pier := MeshInstance3D.new()
		var p_box := BoxMesh.new()
		p_box.size = Vector3(1.1, 7.6, 2.2)
		p_box.material = conc_mat
		pier.mesh = p_box
		pier.position = Vector3(side * 8.4, 3.8, bridge_z)
		root.add_child(pier)

	var deck := MeshInstance3D.new()
	var d_box := BoxMesh.new()
	d_box.size = Vector3(36.0, 1.15, 5.2)
	d_box.material = conc_mat
	deck.mesh = d_box
	deck.position = Vector3(0.0, 8.1, bridge_z)
	root.add_child(deck)

func _add_highway_gantry(root: Node3D, rail_mat: StandardMaterial3D, is_winter: bool) -> void:
	var gantry_z: float = -40.0
	var gantry_pillar := CylinderMesh.new()
	gantry_pillar.top_radius = 0.22
	gantry_pillar.bottom_radius = 0.26
	gantry_pillar.height = 8.6
	gantry_pillar.material = rail_mat

	for side in [-1.0, 1.0]:
		var pillar := MeshInstance3D.new()
		pillar.mesh = gantry_pillar
		pillar.position = Vector3(side * 8.1, 4.3, gantry_z)
		root.add_child(pillar)

	var crossbeam := MeshInstance3D.new()
	var beam_box := BoxMesh.new()
	beam_box.size = Vector3(16.6, 0.45, 0.45)
	beam_box.material = rail_mat
	crossbeam.mesh = beam_box
	crossbeam.position = Vector3(0.0, 8.4, gantry_z)
	root.add_child(crossbeam)

	var sign_board := MeshInstance3D.new()
	var sign_box := BoxMesh.new()
	sign_box.size = Vector3(8.2, 1.7, 0.16)
	var sign_mat := StandardMaterial3D.new()
	sign_mat.albedo_color = Color("#1e3a5f") if is_winter else Color("#1e463a")
	sign_mat.roughness = 0.4
	sign_box.material = sign_mat
	sign_board.mesh = sign_box
	sign_board.position = Vector3(0.0, 8.4, gantry_z + 0.32)
	root.add_child(sign_board)

func _setup_procedural_hud() -> void:
	var hud := CanvasLayer.new()
	add_child(hud)

	score_label = Label.new()
	score_label.position = Vector2(24, 20)
	score_label.add_theme_font_size_override("font_size", 30)
	score_label.add_theme_color_override("font_color", Color.WHITE)
	score_label.add_theme_color_override("font_outline_color", Color.BLACK)
	score_label.add_theme_constant_override("outline_size", 6)
	hud.add_child(score_label)

	speed_label = Label.new()
	speed_label.position = Vector2(24, 60)
	speed_label.add_theme_font_size_override("font_size", 18)
	speed_label.add_theme_color_override("font_color", Color("#facc15"))
	speed_label.add_theme_color_override("font_outline_color", Color.BLACK)
	speed_label.add_theme_constant_override("outline_size", 4)
	hud.add_child(speed_label)

	zone_label = Label.new()
	zone_label.position = Vector2(24, 86)
	zone_label.add_theme_font_size_override("font_size", 16)
	zone_label.add_theme_color_override("font_color", Color("#93c5fd"))
	zone_label.add_theme_color_override("font_outline_color", Color.BLACK)
	zone_label.add_theme_constant_override("outline_size", 4)
	hud.add_child(zone_label)

	game_over_panel = ColorRect.new()
	game_over_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	game_over_panel.color = Color(0.04, 0.06, 0.1, 0.82)
	game_over_panel.visible = false
	hud.add_child(game_over_panel)

	var vbox := VBoxContainer.new()
	vbox.set_anchors_preset(Control.PRESET_CENTER)
	vbox.grow_horizontal = Control.GROW_DIRECTION_BOTH
	vbox.grow_vertical = Control.GROW_DIRECTION_BOTH
	vbox.add_theme_constant_override("separation", 18)
	game_over_panel.add_child(vbox)

	var title := Label.new()
	title.text = "WRECKED!"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 56)
	title.add_theme_color_override("font_color", Color("#ef4444"))
	vbox.add_child(title)

	final_score_label = Label.new()
	final_score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	final_score_label.add_theme_font_size_override("font_size", 26)
	final_score_label.add_theme_color_override("font_color", Color.WHITE)
	vbox.add_child(final_score_label)

	var restart_btn := Button.new()
	restart_btn.text = "  DRIVE AGAIN (SPACE / ENTER)  "
	restart_btn.add_theme_font_size_override("font_size", 22)
	restart_btn.pressed.connect(_restart_game)
	vbox.add_child(restart_btn)

func _process(delta: float) -> void:
	if shake_intensity > 0.0 and is_instance_valid(player):
		var cam := player.get_node_or_null("Camera3D") as Camera3D
		if cam:
			cam.h_offset = randf_range(-shake_intensity, shake_intensity)
			cam.v_offset = randf_range(-shake_intensity, shake_intensity)
		shake_intensity = maxf(0.0, shake_intensity - 2.5 * delta)

	if is_game_over:
		if Input.is_action_just_pressed("ui_accept"):
			_restart_game()
		return

	if not is_instance_valid(player):
		return

	distance_driven = maxf(0.0, start_z - player.global_position.z)
	var current_score: int = int(distance_driven)
	var speed_boost: float = minf(38.0, distance_driven * 0.018)
	player.forward_speed = 34.0 + speed_boost

	current_biome = _get_biome_for_distance(distance_driven + 100.0)
	var night_t: float = _get_smooth_night_weight(distance_driven + 100.0)
	var lamp_t: float = _get_smooth_lamp_weight(distance_driven + 100.0)
	var winter_t: float = _get_smooth_winter_weight(distance_driven + 100.0)
	_apply_atmosphere(night_t, winter_t, lamp_t)

	score_label.text = "DISTANCE: %d m" % current_score
	speed_label.text = "SPEED: %d KM/H" % int(player.forward_speed * 3.6)
	match current_biome:
		Biome.CITY:
			zone_label.text = "ZONE: SUBURBAN CITY"
		Biome.BEACH:
			zone_label.text = "ZONE: COASTAL BEACH"
		Biome.FOREST:
			zone_label.text = "ZONE: WILDLIFE FOREST"
		Biome.DARK_NIGHT:
			zone_label.text = "ZONE: PITCH-BLACK NIGHT HIGHWAY"
		Biome.LIT_NIGHT:
			zone_label.text = "ZONE: WARM-LIT NIGHT HIGHWAY"
		Biome.NATURE:
			zone_label.text = "ZONE: COUNTRYSIDE VALLEY"
		Biome.WINTER:
			zone_label.text = "ZONE: ALPINE WINTER"
		Biome.TWILIGHT_CITY:
			zone_label.text = "ZONE: EVENING SUBURBAN CITY"

	for ped_info in animated_pedestrians:
		var p_node: Node3D = ped_info["node"]
		if is_instance_valid(p_node):
			p_node.position.z += ped_info["dir"] * ped_info["speed"] * delta
			ped_info["phase"] += 7.5 * delta
			var swing: float = sin(ped_info["phase"]) * 0.58
			ped_info["left_leg"].rotation.x = swing
			ped_info["right_leg"].rotation.x = -swing
			ped_info["left_arm"].rotation.x = -swing * 0.75
			ped_info["right_arm"].rotation.x = swing * 0.75
			p_node.position.y = 0.12 + absf(cos(ped_info["phase"])) * 0.05

	for anim_info in animated_animals:
		var a_node: Node3D = anim_info["node"]
		var h_piv: Node3D = anim_info["head_pivot"]
		if is_instance_valid(a_node) and is_instance_valid(h_piv):
			anim_info["phase"] += anim_info["peek_speed"] * delta
			var peek_offset: float = (0.5 + 0.5 * sin(anim_info["phase"])) * 0.45
			a_node.position.x = anim_info["base_x"] - (anim_info["side"] * peek_offset)
			h_piv.rotation.y = sin(anim_info["phase"] * 1.45) * 0.55
			h_piv.rotation.x = cos(anim_info["phase"] * 0.9) * 0.16

	for seg in road_segments:
		if player.global_position.z < seg.global_position.z - (segment_length * 0.72):
			seg.global_position.z -= segment_length * road_segments.size()
			var upcoming_dist: float = start_z - seg.global_position.z
			_build_segment_scenery(seg, upcoming_dist)

	spawn_timer -= delta
	if spawn_timer <= 0.0:
		var dynamic_interval: float = maxf(0.52, base_spawn_interval - (distance_driven * 0.0003))
		spawn_timer = dynamic_interval
		_spawn_hazard()

	for i in range(active_hazards.size() - 1, -1, -1):
		var hazard: Area3D = active_hazards[i]
		if not is_instance_valid(hazard):
			active_hazards.remove_at(i)
			continue
		if hazard.get_meta("is_car", false):
			hazard.position.z += (traffic_speed + speed_boost * 0.35) * delta
		if hazard.global_position.z > player.global_position.z + 20.0:
			hazard.queue_free()
			active_hazards.remove_at(i)

func _spawn_hazard() -> void:
	var available_lanes: Array[int] = []
	for idx in range(LANES.size()):
		if not last_blocked_lanes.has(idx):
			available_lanes.append(idx)
	if available_lanes.is_empty():
		available_lanes = [0, 1, 2]

	var chosen_lane_idx: int = available_lanes.pick_random()
	last_blocked_lanes.append(chosen_lane_idx)
	if last_blocked_lanes.size() > 2:
		last_blocked_lanes.pop_front()

	var is_car: bool = randf() > 0.28
	var lane_x: float = LANES[chosen_lane_idx]
	var spawn_z: float = player.global_position.z - 340.0

	var hazard := Area3D.new()
	hazard.set_meta("is_car", is_car)
	hazard.position = Vector3(lane_x, 0.1, spawn_z)

	var body_mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	var mat := StandardMaterial3D.new()

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()

	if is_car:
		var is_truck: bool = randf() > 0.72
		var car_color: Color = [
			Color("#38bdf8"), Color("#facc15"), Color("#f8fafc"),
			Color("#4ade80"), Color("#fb7185"), Color("#a78bfa")
		].pick_random()

		var body_w: float = 2.28 if is_truck else 2.12
		var body_h: float = 0.95 if is_truck else 0.82
		var body_l: float = 6.2 if is_truck else 4.35

		box.size = Vector3(body_w, body_h, body_l)
		mat.albedo_color = car_color
		mat.metallic = 0.22
		mat.roughness = 0.34
		body_mesh.position.y = body_h * 0.5 + 0.18
		shape.size = Vector3(body_w - 0.12, 1.9 if is_truck else 1.5, body_l - 0.1)
		col.position.y = 1.0 if is_truck else 0.85

		var shadow := MeshInstance3D.new()
		var s_plane := PlaneMesh.new()
		s_plane.size = Vector2(body_w + 0.4, body_l + 0.4)
		var s_mat := StandardMaterial3D.new()
		s_mat.albedo_color = Color(0.02, 0.03, 0.05, 0.6)
		s_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		s_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		s_plane.material = s_mat
		shadow.mesh = s_plane
		shadow.position = Vector3(0.0, 0.015, 0.0)
		hazard.add_child(shadow)

		if is_truck:
			var cargo := MeshInstance3D.new()
			var c_box := BoxMesh.new()
			c_box.size = Vector3(2.24, 1.75, 4.3)
			var c_mat := StandardMaterial3D.new()
			c_mat.albedo_color = Color("#e2e8f0")
			c_mat.roughness = 0.45
			c_box.material = c_mat
			cargo.mesh = c_box
			cargo.position = Vector3(0.0, 1.85, -0.8)
			hazard.add_child(cargo)

			var cab := MeshInstance3D.new()
			var cab_box := BoxMesh.new()
			cab_box.size = Vector3(2.15, 1.25, 1.55)
			cab_box.material = mat
			cab.mesh = cab_box
			cab.position = Vector3(0.0, 1.55, 2.15)
			hazard.add_child(cab)

			var ws := MeshInstance3D.new()
			var ws_box := BoxMesh.new()
			ws_box.size = Vector3(1.9, 0.65, 0.1)
			var ws_mat := StandardMaterial3D.new()
			ws_mat.albedo_color = Color("#bae6fd")
			ws_mat.metallic = 0.75
			ws_box.material = ws_mat
			ws.mesh = ws_box
			ws.position = Vector3(0.0, 1.65, 2.94)
			hazard.add_child(ws)

			for cx in [-0.7, 0.0, 0.7]:
				var marker := MeshInstance3D.new()
				var m_box := BoxMesh.new()
				m_box.size = Vector3(0.22, 0.14, 0.16)
				var m_mat := StandardMaterial3D.new()
				m_mat.albedo_color = Color("#fef08a")
				m_mat.emission_enabled = true
				m_mat.emission = Color("#fde047")
				m_mat.emission_energy_multiplier = 2.0
				m_box.material = m_mat
				marker.mesh = m_box
				marker.position = Vector3(cx, 2.8, 1.38)
				hazard.add_child(marker)
		else:
			var roof := MeshInstance3D.new()
			var roof_box := BoxMesh.new()
			roof_box.size = Vector3(1.78, 0.64, 2.25)
			var roof_mat := StandardMaterial3D.new()
			roof_mat.albedo_color = car_color.lightened(0.12)
			roof_mat.roughness = 0.32
			roof_box.material = roof_mat
			roof.mesh = roof_box
			roof.position = Vector3(0.0, body_h + 0.48, -0.15)
			hazard.add_child(roof)

			var windshield := MeshInstance3D.new()
			var ws_box := BoxMesh.new()
			ws_box.size = Vector3(1.62, 0.54, 0.1)
			var ws_mat := StandardMaterial3D.new()
			ws_mat.albedo_color = Color("#bae6fd")
			ws_mat.metallic = 0.75
			ws_mat.roughness = 0.12
			ws_box.material = ws_mat
			windshield.mesh = ws_box
			windshield.position = Vector3(0.0, body_h + 0.46, 0.96)
			windshield.rotation_degrees.x = -16.0
			hazard.add_child(windshield)

			var beacon := MeshInstance3D.new()
			var beacon_box := BoxMesh.new()
			beacon_box.size = Vector3(1.25, 0.16, 0.24)
			var beacon_mat := StandardMaterial3D.new()
			beacon_mat.albedo_color = Color("#fef08a")
			beacon_mat.emission_enabled = true
			beacon_mat.emission = Color("#fde047")
			beacon_mat.emission_energy_multiplier = 1.9
			beacon_box.material = beacon_mat
			beacon.mesh = beacon_box
			beacon.position = Vector3(0.0, body_h + 0.88, 0.35)
			hazard.add_child(beacon)

		var wheel_mat := StandardMaterial3D.new()
		wheel_mat.albedo_color = Color("#090d16")
		wheel_mat.roughness = 0.85
		var wheel_mesh := CylinderMesh.new()
		wheel_mesh.top_radius = 0.42
		wheel_mesh.bottom_radius = 0.42
		wheel_mesh.height = 0.3
		wheel_mesh.material = wheel_mat
		var z_off: float = body_l * 0.34
		for wx in [-(body_w * 0.5), body_w * 0.5]:
			for wz in [-z_off, z_off]:
				var w := MeshInstance3D.new()
				w.mesh = wheel_mesh
				w.rotation_degrees.z = 90.0
				w.position = Vector3(wx, 0.42, wz)
				hazard.add_child(w)

		var hl_mesh := BoxMesh.new()
		hl_mesh.size = Vector3(0.5, 0.26, 0.12)
		var hl_mat := StandardMaterial3D.new()
		hl_mat.albedo_color = Color.WHITE
		hl_mat.emission_enabled = true
		hl_mat.emission = Color(1.0, 0.97, 0.88)
		hl_mat.emission_energy_multiplier = 2.6
		hl_mesh.material = hl_mat

		for side_x in [-(body_w * 0.36), body_w * 0.36]:
			var hl := MeshInstance3D.new()
			hl.mesh = hl_mesh
			hl.position = Vector3(side_x, 0.62, body_l * 0.5 + 0.02)
			hazard.add_child(hl)

			var flare := Sprite3D.new()
			flare.texture = flare_texture
			flare.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			flare.modulate = Color(1.0, 0.97, 0.85, 0.9)
			flare.pixel_size = 0.017
			flare.position = Vector3(side_x, 0.68, body_l * 0.5 + 0.12)
			hazard.add_child(flare)
	else:
		var shadow := MeshInstance3D.new()
		var s_plane := PlaneMesh.new()
		s_plane.size = Vector2(3.1, 1.1)
		var s_mat := StandardMaterial3D.new()
		s_mat.albedo_color = Color(0.02, 0.03, 0.05, 0.55)
		s_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		s_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		s_plane.material = s_mat
		shadow.mesh = s_plane
		shadow.position = Vector3(0.0, 0.015, 0.0)
		hazard.add_child(shadow)

		box.size = Vector3(2.85, 0.96, 0.78)
		mat.albedo_color = Color("#ea580c")
		mat.roughness = 0.45
		mat.emission_enabled = true
		mat.emission = Color("#ea580c")
		mat.emission_energy_multiplier = 0.3
		body_mesh.position.y = 0.48
		shape.size = Vector3(2.75, 0.96, 0.72)
		col.position.y = 0.48

		var stripe := MeshInstance3D.new()
		var stripe_box := BoxMesh.new()
		stripe_box.size = Vector3(2.88, 0.24, 0.81)
		var stripe_mat := StandardMaterial3D.new()
		stripe_mat.albedo_color = Color("#f8fafc")
		stripe_mat.roughness = 0.5
		stripe_box.material = stripe_mat
		stripe.mesh = stripe_box
		stripe.position = Vector3(0.0, 0.62, 0.0)
		hazard.add_child(stripe)

	box.material = mat
	body_mesh.mesh = box
	col.shape = shape

	hazard.add_child(body_mesh)
	hazard.add_child(col)
	hazard.body_entered.connect(_on_hazard_hit)
	add_child(hazard)
	active_hazards.append(hazard)

func _on_hazard_hit(body: Node3D) -> void:
	if body == player and not is_game_over:
		shake_intensity = 0.65
		is_game_over = true
		get_tree().paused = true
		var final_dist: int = int(distance_driven)
		final_score_label.text = "FINAL DISTANCE: %d m" % final_dist
		game_over_panel.visible = true
		var db_http := get_node_or_null("DBHttp") as HTTPRequest
		if db_http:
			var payload := JSON.stringify({
				"distance": final_dist,
				"speed": int(player.forward_speed * 3.6),
				"zone": zone_label.text.replace("ZONE: ", "")
			})
			db_http.request("http://127.0.0.1:5050/save_run", ["Content-Type: application/json"], HTTPClient.METHOD_POST, payload)

func _restart_game() -> void:
	get_tree().paused = false
	get_tree().reload_current_scene()
