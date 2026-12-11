class_name MaterialLibrary
extends RefCounted

var building_mat: ShaderMaterial
var road_terrain_mat: ShaderMaterial
var blob_shadow_mat: ShaderMaterial
var impostor_mat: ShaderMaterial
var lamp_pool_mat: ShaderMaterial
var tree_sway_mat: ShaderMaterial


func _init() -> void:
	var bldg_shader: Shader = load("res://src/rendering/shaders/building_uber.gdshader") as Shader
	var road_shader: Shader = load("res://src/rendering/shaders/road_terrain_uber.gdshader") as Shader
	var blob_shader: Shader = load("res://src/rendering/shaders/fx_blob_shadow.gdshader") as Shader
	var lamp_shader: Shader = load("res://src/rendering/shaders/lamp_pool.gdshader") as Shader
	var tree_shader: Shader = load("res://src/rendering/shaders/tree_sway.gdshader") as Shader

	var bldg_albedo: Texture2D = load("res://assets/atlases/building_albedo.png") as Texture2D
	var bldg_orm: Texture2D = load("res://assets/atlases/building_orm.png") as Texture2D
	var bldg_normal: Texture2D = load("res://assets/atlases/building_normal.png") as Texture2D if ResourceLoader.exists("res://assets/atlases/building_normal.png") else null

	var road_albedo: Texture2D = load("res://assets/atlases/road_terrain_albedo.png") as Texture2D
	var road_orm: Texture2D = load("res://assets/atlases/road_terrain_orm.png") as Texture2D
	var road_normal: Texture2D = load("res://assets/atlases/road_terrain_normal.png") as Texture2D if ResourceLoader.exists("res://assets/atlases/road_terrain_normal.png") else null

	var blob_tex: Texture2D = load("res://assets/atlases/fx_blob_shadow.png") as Texture2D

	building_mat = ShaderMaterial.new()
	building_mat.shader = bldg_shader
	building_mat.set_shader_parameter("tex_albedo", bldg_albedo)
	building_mat.set_shader_parameter("tex_orm", bldg_orm)
	if bldg_normal != null:
		building_mat.set_shader_parameter("tex_normal", bldg_normal)

	road_terrain_mat = ShaderMaterial.new()
	road_terrain_mat.shader = road_shader
	road_terrain_mat.set_shader_parameter("tex_albedo", road_albedo)
	road_terrain_mat.set_shader_parameter("tex_orm", road_orm)
	if road_normal != null:
		road_terrain_mat.set_shader_parameter("tex_normal", road_normal)

	blob_shadow_mat = ShaderMaterial.new()
	blob_shadow_mat.shader = blob_shader
	blob_shadow_mat.set_shader_parameter("tex_blob", blob_tex)

	var impostor_shader: Shader = load("res://src/rendering/shaders/impostor_simple.gdshader") as Shader
	impostor_mat = ShaderMaterial.new()
	if impostor_shader != null:
		impostor_mat.shader = impostor_shader
	else:
		impostor_mat = building_mat.duplicate() as ShaderMaterial

	lamp_pool_mat = ShaderMaterial.new()
	if lamp_shader != null:
		lamp_pool_mat.shader = lamp_shader

	tree_sway_mat = ShaderMaterial.new()
	if tree_shader != null:
		tree_sway_mat.shader = tree_shader


func set_detail_level(detail_level: float) -> void:
	if building_mat != null:
		building_mat.set_shader_parameter("u_detail_level", detail_level)
	if impostor_mat != null:
		impostor_mat.set_shader_parameter("u_detail_level", 0.0)
	if road_terrain_mat != null:
		road_terrain_mat.set_shader_parameter("u_detail_level", detail_level)


func update_environment_uniforms(
	origin_offset_m: Vector2,
	wetness: float,
	night_factor: float,
	power_cut: float
) -> void:
	if building_mat != null:
		building_mat.set_shader_parameter("u_origin_offset_m", origin_offset_m)
		building_mat.set_shader_parameter("u_night_factor", night_factor)
		building_mat.set_shader_parameter("u_power_cut", power_cut)
	if impostor_mat != null:
		impostor_mat.set_shader_parameter("u_origin_offset_m", origin_offset_m)
		impostor_mat.set_shader_parameter("u_night_factor", night_factor)
		impostor_mat.set_shader_parameter("u_power_cut", power_cut)
	if road_terrain_mat != null:
		road_terrain_mat.set_shader_parameter("u_origin_offset_m", origin_offset_m)
		road_terrain_mat.set_shader_parameter("u_wetness", wetness)
	if lamp_pool_mat != null:
		lamp_pool_mat.set_shader_parameter("u_night_factor", night_factor)
		lamp_pool_mat.set_shader_parameter("u_power_cut", power_cut)
