class_name TunnelPropSet
extends Resource
## Your own meshes for the tunnel props. Any list left empty uses the built-in placeholders
## (Downhill Surf's town buildings, SolarPunkGlider's farm buildings, and the industrial and
## cave props in placeholders/industry_placeholders.gd). With several meshes in a list, each
## placed prop picks one from the seed.
##
## Buildings are used at their real size in metres, origin at the middle of the footprint on
## the ground, front facing +Z (they face the river). Trees, bushes, rocks, spires and reeds
## should be about 1 unit tall with their base at the origin; they are scaled when placed.
## Vertex colours and the meshes' own materials are kept if you set `use_mesh_materials`.

@export_group("Residential")
## Village cottages, town houses and city blocks.
@export var cottages: Array[Mesh] = []
@export var houses: Array[Mesh] = []
@export var blocks: Array[Mesh] = []

@export_group("Industrial")
@export var warehouses: Array[Mesh] = []
@export var tanks: Array[Mesh] = []
@export var stacks: Array[Mesh] = []

@export_group("Roads")
## Bridges over the river: road level at the origin, deck along +Z for 1 unit (stretched to
## the span), about 12 m wide.
@export var bridges: Array[Mesh] = []

@export_group("Farmland")
@export var farmhouses: Array[Mesh] = []
@export var barns: Array[Mesh] = []
@export var silos: Array[Mesh] = []
@export var sheds: Array[Mesh] = []

@export_group("Nature")
@export var trees: Array[Mesh] = []
@export var conifers: Array[Mesh] = []
@export var bushes: Array[Mesh] = []
@export var rocks: Array[Mesh] = []
@export var spires: Array[Mesh] = []
@export var reeds: Array[Mesh] = []
@export var park_lamps: Array[Mesh] = []

## Keep each mesh's own materials instead of the built-in vertex-colour prop shader.
@export var use_mesh_materials := false
## Amount of trees and bushes (1 = default).
@export_range(0.0, 3.0) var nature_density := 1.0
## Amount of buildings (1 = default).
@export_range(0.0, 2.0) var building_density := 1.0
