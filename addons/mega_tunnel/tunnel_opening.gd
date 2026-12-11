class_name TunnelOpening
extends RefCounted
## The rock collar round a tunnel mouth: a gentle bulge on the host's surface (a mountain
## side, an island's underside) that the tunnel opens through. It rises a little proud of
## the host round the mouth and dives back under the host's surface at `collar_radius`, so
## the seam is hidden inside the host. The host hides its own surface over the mouth with
## the cutout shader include (shaders/tunnel_cutout.gdshaderinc).
##
## Opening space: origin at the middle of the mouth, +Z out of the host, Y up.

var xf := Transform3D.IDENTITY
var inverse := Transform3D.IDENTITY
## Radius of the tunnel at the mouth.
var mouth_radius: float = 60.0
## Where the collar meets the host again.
var collar_radius: float = 120.0
## How far the collar stands out of the host at the mouth, and how far it dives under it.
var bulge: float = 8.0
var dive: float = 10.0
## Host fragments inside this radius (and less than cut_depth behind the mouth) are hidden.
var cut_radius: float = 100.0
var cut_depth: float = 200.0


func setup(transform: Transform3D, p_mouth_radius: float) -> void:
	xf = transform.orthonormalized()
	inverse = xf.affine_inverse()
	mouth_radius = p_mouth_radius
	collar_radius = p_mouth_radius * 1.9
	cut_radius = p_mouth_radius * 1.45
	bulge = p_mouth_radius * 0.12
	dive = p_mouth_radius * 0.2
	cut_depth = p_mouth_radius * 3.0


## Air in front of the host (negative), bounded by the collar surface.
func air_distance(p: Vector3) -> float:
	var l := inverse * p
	var r := sqrt(l.x * l.x + l.y * l.y)
	var surface := bulge * (1.0 - smoothstep(0.0, collar_radius, r)) - dive * smoothstep(collar_radius * 0.55, collar_radius, r)
	# Only a short puck of air in front of the mouth, so nothing reaches far out: its other
	# faces are never drawn (see clips()).
	return maxf(maxf(surface - l.z, r - collar_radius * 1.3), l.z - (bulge + mouth_radius * 2.0))


## True where the collar's surface must not be drawn: beyond the collar near the host
## surface (that part is the host's own), and anything out in front of the mouth.
func clips(p: Vector3, margin: float) -> bool:
	var l := inverse * p
	if l.z > bulge + margin:
		return true
	if l.z < -(dive + margin):
		return false
	return l.x * l.x + l.y * l.y > collar_radius * collar_radius


func world_centre() -> Vector3:
	return xf.origin


## True when every point within `radius` of p is clipped (so a chunk there has nothing to draw).
func clips_ball(p: Vector3, radius: float) -> bool:
	var l := inverse * p
	if l.z - radius > bulge:
		return true
	return sqrt(l.x * l.x + l.y * l.y) - radius > collar_radius and l.z - radius > -dive
