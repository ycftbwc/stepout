class_name FeatureDescriptor
extends Resource

@export var id: StringName = &""
@export var display_name: String = ""
@export var tier: int = 0
@export var enabled_default: bool = true
@export var dependencies: PackedStringArray = PackedStringArray()
@export var shed_priority: int = 0
@export var min_preset: int = 0
@export var requires_crime_sandbox: bool = false

@export var est_ram_mb: float = 0.0
@export var est_vram_mb: float = 0.0
@export var est_cpu_ms: float = 0.0

@export var measured_ram_mb: float = -1.0
@export var measured_vram_mb: float = -1.0
@export var measured_cpu_ms: float = -1.0

var enabled: bool = false
var shed_by_aqm: bool = false
