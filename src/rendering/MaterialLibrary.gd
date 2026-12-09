class_name MaterialLibrary
extends RefCounted

var building_mat: ShaderMaterial
var road_terrain_mat: ShaderMaterial
var blob_shadow_mat: ShaderMaterial
var impostor_mat: ShaderMaterial


func _init() -> void:
	var bldg_shader: Shader = load("res://src/rendering/shaders/building_uber.gdshader") as Shader
	var road_shader: Shader = load("res://src/rendering/shaders/road_terrain_uber.gdshader") as Shader
	var blob_shader: Shader = load("res://src/rendering/shaders/fx_blob_shadow.gdshader") as Shader

	var bldg_albedo: Texture2D = load("res://assets/atlases/building_albedo.png") as Texture2D
	var bldg_orm: Texture2D = load("res://assets/atlases/building_orm.png") as Texture2D
	var road_albedo: Texture2D = load("res://assets/atlases/road_terrain_albedo.png") as Texture2D
	var road_orm: Texture2D = load("res://assets/atlases/road_terrain_orm.png") as Texture2D
	var blob_tex: Texture2D = load("res://assets/atlases/fx_blob_shadow.png") as Texture2D

	building_mat = ShaderMaterial.new()
	building_mat.shader = bldg_shader
	building_mat.set_shader_parameter("tex_albedo", bldg_albedo)
	building_mat.set_shader_parameter("tex_orm", bldg_orm)

	road_terrain_mat = ShaderMaterial.new()
	road_terrain_mat.shader = road_shader
	road_terrain_mat.set_shader_parameter("tex_albedo", road_albedo)
	road_terrain_mat.set_shader_parameter("tex_orm", road_orm)

	blob_shadow_mat = ShaderMaterial.new()
	blob_shadow_mat.shader = blob_shader
	blob_shadow_mat.set_shader_parameter("tex_blob", blob_tex)

	impostor_mat = building_mat.duplicate() as ShaderMaterial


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
