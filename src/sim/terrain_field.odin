// sim/terrain_field — renderer-free CETH heightfield loader + queries (used by the server).
package sim

import "core:os"

Terrain_Field :: struct {
	res:     int,
	size:    f32,
	outside: f32,
	heights: []f32,
}

@(private)
le_u32 :: proc(b: []u8) -> u32 {
	return u32(b[0]) | (u32(b[1]) << 8) | (u32(b[2]) << 16) | (u32(b[3]) << 24)
}

@(private)
le_f32 :: proc(b: []u8) -> f32 {
	return transmute(f32)le_u32(b)
}

// terrain_field_load parses a CETH heightmap (see docs/MANIFEST.md).
terrain_field_load :: proc(path: string, outside: f32, allocator := context.allocator) -> (tf: Terrain_Field, ok: bool) {
	data, err := os.read_entire_file(path, allocator)
	if err != nil {
		return tf, false
	}
	defer delete(data)
	if len(data) < 12 || !(data[0] == 'C' && data[1] == 'E' && data[2] == 'T' && data[3] == 'H') {
		return tf, false
	}
	res := int(le_u32(data[4:8]))
	size := le_f32(data[8:12])
	count := res * res
	if res < 2 || len(data) < 12 + count * 4 {
		return tf, false
	}
	tf.res = res
	tf.size = size
	tf.outside = outside
	tf.heights = make([]f32, count, allocator)
	off := 12
	for i in 0 ..< count {
		tf.heights[i] = le_f32(data[off:off + 4])
		off += 4
	}
	return tf, true
}

terrain_field_destroy :: proc(tf: ^Terrain_Field) {
	if tf.heights != nil {
		delete(tf.heights)
		tf.heights = nil
	}
}

terrain_field_height :: proc(tf: ^Terrain_Field, x, z: f32) -> f32 {
	if tf.res < 2 || tf.heights == nil {
		return tf.outside
	}
	half := tf.size * 0.5
	if x <= -half || x >= half || z <= -half || z >= half {
		return tf.outside
	}
	n := tf.res
	f := f32(n - 1)
	fx := (x + half) / tf.size * f
	fz := (z + half) / tf.size * f
	i := int(fx)
	j := int(fz)
	if i < 0 { i = 0 }
	if j < 0 { j = 0 }
	if i >= n - 1 { i = n - 2 }
	if j >= n - 1 { j = n - 2 }
	tx := fx - f32(i)
	tz := fz - f32(j)
	h00 := tf.heights[j * n + i]
	h10 := tf.heights[j * n + i + 1]
	h01 := tf.heights[(j + 1) * n + i]
	h11 := tf.heights[(j + 1) * n + i + 1]
	top := h00 + (h10 - h00) * tx
	bot := h01 + (h11 - h01) * tx
	return top + (bot - top) * tz
}

terrain_field_normal_y :: proc(tf: ^Terrain_Field, x, z: f32) -> f32 {
	e: f32 = 1.5
	hl := terrain_field_height(tf, x - e, z)
	hr := terrain_field_height(tf, x + e, z)
	hd := terrain_field_height(tf, x, z - e)
	hu := terrain_field_height(tf, x, z + e)
	nx := hl - hr
	ny := 2.0 * e
	nz := hd - hu
	ln := sqrt_f(nx * nx + ny * ny + nz * nz)
	return ny / ln if ln > 0 else 1.0
}

@(private)
tf_height_cb :: proc(ctx: rawptr, x, z: f32) -> f32 {
	return terrain_field_height((^Terrain_Field)(ctx), x, z)
}

@(private)
tf_normal_y_cb :: proc(ctx: rawptr, x, z: f32) -> f32 {
	return terrain_field_normal_y((^Terrain_Field)(ctx), x, z)
}

terrain_field_procs :: proc(tf: ^Terrain_Field) -> Terrain_Procs {
	return Terrain_Procs{ctx = tf, height_at = tf_height_cb, normal_y = tf_normal_y_cb}
}
