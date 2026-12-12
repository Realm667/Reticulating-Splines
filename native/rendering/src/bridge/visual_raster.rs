//! Bulk presentation-only light raster operations. No city or simulation state.
use godot::{
    classes::{Image, image::Format},
    prelude::*,
};

#[derive(GodotClass)]
#[class(base=Object, no_init)]
pub struct NativeVisualRaster {}

struct FigurePose {
    atlas: Vector4,
    position: Vector2,
    previous: Vector2,
    anchor: Vector2,
    opacity: f32,
    shear: f32,
}

fn float_at(data: &[u8], offset: usize) -> f32 {
    f32::from_le_bytes(data[offset..offset + 4].try_into().expect("float image pixel"))
}

fn image(size: Vector2i, format: Format, data: &[u8]) -> Option<Gd<Image>> {
    Image::create_from_data(size.x, size.y, false, format, &PackedByteArray::from(data))
}

fn encode_patch(output: &mut [u8], size: Vector2i, source: &Gd<Image>, destination: Vector2i, world_origin: Vector2) {
    let source_size = source.get_size();
    let overlap = Rect2i::new(destination, source_size)
        .intersect(Rect2i::new(Vector2i::ZERO, size))
        .unwrap_or_default();
    let input = source.get_data();
    let input = input.as_slice();
    for y in overlap.position.y..overlap.end().y {
        for x in overlap.position.x..overlap.end().x {
            let at = (((y - destination.y) * source_size.x + x - destination.x) * 16) as usize;
            if float_at(input, at + 12) <= 0.0 {
                continue;
            }
            let local = Vector2::new(float_at(input, at), float_at(input, at + 4)) - world_origin + Vector2::new(4.0, 4.0);
            let u = (local.x * 512.0).round().clamp(0.0, 4095.0) as u32;
            let v = (local.y * 512.0).round().clamp(0.0, 4095.0) as u32;
            let out = ((y * size.x + x) * 4) as usize;
            output[out..out + 4].copy_from_slice(&[(u >> 4) as u8, (((u & 15) << 4) | (v >> 8)) as u8, (v & 255) as u8, 255]);
        }
    }
}

#[godot_api]
impl NativeVisualRaster {
    /// Rasterize one already-projected road plane, preserving RGBAF world coordinates.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn road_patch(
        bounds: Rect2i,
        inverse: Transform2D,
        scale: i64,
        tile: Vector2,
        start: Vector2,
        along: Vector2,
        side: Vector2,
        diagonal: bool,
    ) -> Option<Gd<Image>> {
        if bounds.size.x <= 0 || bounds.size.y <= 0 || scale <= 0 {
            return None;
        }
        let mut pixels = vec![0_u8; (bounds.size.x as usize) * (bounds.size.y as usize) * 16];
        for y in 0..bounds.size.y {
            for x in 0..bounds.size.x {
                let point = Vector2::new((bounds.position.x + x) as f32 + 0.5, (bounds.position.y + y) as f32 + 0.5) / scale as f32;
                let uv = inverse * point;
                let local = start + along * uv.x + side * (uv.y - 0.5);
                let covered = (0.0..=1.0).contains(&uv.y)
                    && if diagonal {
                        local.x.abs() <= 0.5 && local.y.abs() <= 0.5
                    } else {
                        (0.0..=1.0).contains(&uv.x)
                    };
                if !covered {
                    continue;
                }
                let world = tile + local;
                let offset = ((y * bounds.size.x + x) * 16) as usize;
                for (channel, value) in [world.x, world.y, 0.0, 1.0].into_iter().enumerate() {
                    pixels[offset + channel * 4..offset + channel * 4 + 4].copy_from_slice(&value.to_le_bytes());
                }
            }
        }
        image(bounds.size, Format::RGBAF, &pixels)
    }

    /// Encode a clipped world-coordinate road into the compact HD receiver.
    #[func]
    fn encode_receiver(mut target: Gd<Image>, source: Gd<Image>, destination: Vector2i, world_origin: Vector2) {
        if target.get_format() != Format::RGBA8 || source.get_format() != Format::RGBAF {
            return;
        }
        let size = target.get_size();
        let mut output = target.get_data().to_vec();
        encode_patch(&mut output, size, &source, destination, world_origin);
        target.set_data(size.x, size.y, false, Format::RGBA8, &PackedByteArray::from(output.as_slice()));
    }

    /// Compose all road patches into one buffer, avoiding a receiver copy per patch.
    #[func]
    fn headlight_receiver(size: Vector2i, origin: Vector2i, patches: VarArray, world_origin: Vector2) -> Option<Gd<Image>> {
        if size.x <= 0 || size.y <= 0 {
            return None;
        }
        let mut pixels = vec![0_u8; size.x as usize * size.y as usize * 4];
        for value in patches.iter_shared() {
            let patch = value.try_to::<VarDictionary>().ok()?;
            let source: Gd<Image> = patch.get("image")?.try_to().ok()?;
            let position: Vector2i = patch.get("origin")?.try_to().ok()?;
            if source.get_format() != Format::RGBAF {
                return None;
            }
            encode_patch(&mut pixels, size, &source, position - origin, world_origin);
        }
        image(size, Format::RGBA8, &pixels)
    }

    /// Coverage requires one channel, not four color channels per mask texel.
    #[func]
    fn alpha_mask(source: Gd<Image>) -> Option<Gd<Image>> {
        if source.get_format() != Format::RGBA8 {
            return None;
        }
        let data = source.get_data();
        let coverage: Vec<u8> = data.as_slice().chunks_exact(4).map(|pixel| pixel[3]).collect();
        image(source.get_size(), Format::R8, &coverage)
    }

    /// Assemble small instance streams in bulk; images and masks remain shared.
    #[func]
    fn figure_buffers(
        entries: VarArray,
        rectangles: VarDictionary,
        mask_origins: PackedVector2Array,
        layers: PackedInt32Array,
        origin: Vector2i,
        scale: i64,
        group_size: i64,
    ) -> Array<PackedFloat32Array> {
        Self::pack_figures::<false>(entries, rectangles, mask_origins, layers, origin, scale, group_size)
    }

    /// Include road shear and interpolation bounds while the pose is in registers.
    #[func]
    fn figure_frame(
        entries: VarArray,
        rectangles: VarDictionary,
        mask_origins: PackedVector2Array,
        layers: PackedInt32Array,
        origin: Vector2i,
        scale: i64,
        group_size: i64,
    ) -> Array<PackedFloat32Array> {
        Self::pack_figures::<true>(entries, rectangles, mask_origins, layers, origin, scale, group_size)
    }

    /// Three rows per instance: atlas rectangle, current/previous world
    /// positions, then the sprite anchor with its opacity and road shear.
    #[func]
    fn figure_snapshots(
        poses: PackedVector4Array,
        mask_origins: PackedVector2Array,
        layers: PackedInt32Array,
        origin: Vector2i,
        scale: i64,
        group_size: i64,
    ) -> Array<PackedFloat32Array> {
        let rows = poses.as_slice().chunks_exact(3);
        if !rows.remainder().is_empty()
            || rows.len() != layers.len()
            || rows.len() != mask_origins.len()
            || scale <= 0
            || !(1..=65536).contains(&group_size)
        {
            return Array::new();
        }
        let packed = rows.map(|row| FigurePose {
            atlas: row[0],
            position: Vector2::new(row[1].x, row[1].y),
            previous: Vector2::new(row[1].z, row[1].w),
            anchor: Vector2::new(row[2].x, row[2].y),
            opacity: row[2].z,
            shear: row[2].w,
        });
        Self::figure_streams::<true>(
            packed,
            mask_origins.as_slice(),
            layers.as_slice(),
            origin,
            scale,
            group_size as usize,
        )
    }

    /// Pack instance values after the script has resolved their road textures.
    #[func]
    fn headlight_group(
        surfaces: VarArray,
        layers: PackedInt32Array,
        poses: PackedVector4Array,
        deltas: PackedVector2Array,
        transforms: PackedFloat32Array,
        parameters: PackedFloat32Array,
        context: Vector4i,
    ) -> Array<PackedFloat32Array> {
        if surfaces.len() != layers.len() {
            return Array::new();
        }
        let origin_key = "origin".to_variant();
        let world_key = "world_origin".to_variant();
        let crop_key = "draw_rect".to_variant();
        let receivers = surfaces.iter_shared().map(|surface| {
            let surface = surface.to::<VarDictionary>();
            (
                surface.get(&origin_key).expect("receiver origin").to::<Vector2i>(),
                surface.get(&world_key).expect("receiver world origin").to::<Vector2>(),
                surface.get(&crop_key).expect("receiver crop").to::<Rect2i>(),
            )
        });
        Self::headlight_streams(receivers, layers.as_slice(), poses, deltas, transforms, parameters, context)
    }

    /// Two immutable rows per assigned receiver slot, independent of painter order.
    #[func]
    fn headlight_layers(
        layout: PackedVector4Array,
        layers: PackedInt32Array,
        poses: PackedVector4Array,
        deltas: PackedVector2Array,
        transforms: PackedFloat32Array,
        parameters: PackedFloat32Array,
        context: Vector4i,
    ) -> Array<PackedFloat32Array> {
        if context.w <= 0 || (context.w as usize).checked_mul(2) != Some(layout.len()) {
            return Array::new();
        }
        let rows = layout.as_slice();
        // The shared writer checks the slot range before consuming this iterator.
        let receivers = layers.as_slice().iter().map(|&layer| {
            let origin = rows[layer as usize * 2];
            let crop = rows[layer as usize * 2 + 1];
            (
                Vector2i::new(origin.x as i32, origin.y as i32),
                Vector2::new(origin.z, origin.w),
                Rect2i::new(
                    Vector2i::new(crop.x as i32, crop.y as i32),
                    Vector2i::new(crop.z as i32, crop.w as i32),
                ),
            )
        });
        Self::headlight_streams(receivers, layers.as_slice(), poses, deltas, transforms, parameters, context)
    }

    fn headlight_streams(
        receivers: impl Iterator<Item = (Vector2i, Vector2, Rect2i)>,
        layers: &[i32],
        poses: PackedVector4Array,
        deltas: PackedVector2Array,
        mut transforms: PackedFloat32Array,
        mut parameters: PackedFloat32Array,
        context: Vector4i,
    ) -> Array<PackedFloat32Array> {
        let mut result = Array::new();
        let Ok(group_size) = usize::try_from(context.w) else {
            return result;
        };
        let count = layers.len();
        let poses = poses.as_slice();
        let deltas = deltas.as_slice();
        if group_size == 0
            || context.z <= 0
            || group_size.checked_mul(8) != Some(transforms.len())
            || group_size.checked_mul(24) != Some(parameters.len())
            || poses.len() != count
            || deltas.len() != count
            || layers.iter().any(|&layer| layer < 0 || layer as usize >= group_size)
        {
            return result;
        }
        let offset = Vector2i::new(context.x, context.y);
        let scale = context.z;
        let receiver_size = 96.0 * f64::from(scale);
        let transform_data = transforms.as_mut_slice();
        let parameter_data = parameters.as_mut_slice();
        let mut bounds = Rect2::default();
        for (index, (origin, world, crop)) in receivers.enumerate() {
            let point = (origin - offset).to_vector2() + crop.position.to_vector2() / scale as f32;
            let extent = Rect2::new(point, crop.size.to_vector2() / scale as f32);
            bounds = if bounds.has_area() { bounds.merge(extent) } else { extent };

            let slot = layers[index] as usize;
            let transform = slot * 8;
            let size = |value| (f64::from(value) / receiver_size) as f32;
            transform_data[transform] = size(crop.size.x);
            transform_data[transform + 3] = point.x;
            transform_data[transform + 5] = size(crop.size.y);
            transform_data[transform + 7] = point.y;

            let row = slot * 4;
            let pose = poses[index];
            parameter_data[row..row + 4].copy_from_slice(&[pose.x, pose.y, pose.z, pose.w]);
            let delta = deltas[index];
            let row = row + group_size * 4;
            parameter_data[row..row + 4].copy_from_slice(&[delta.x, delta.y, world.x, world.y]);
            let row = row + group_size * 4;
            parameter_data[row..row + 4].copy_from_slice(&[
                size(crop.position.x),
                size(crop.position.y),
                size(crop.size.x),
                size(crop.size.y),
            ]);
        }
        let packed_bounds = [bounds.position.x, bounds.position.y, bounds.size.x, bounds.size.y];
        result.push(&transforms);
        result.push(&parameters);
        result.push(&PackedFloat32Array::from(packed_bounds.as_slice()));
        result
    }

    /// Shade an approach once. First patch owns overlapping road pixels.
    #[func]
    fn night_receiver(size: Vector2i, origin: Vector2i, patches: VarArray, lights: VarArray) -> Option<Gd<Image>> {
        if size.x <= 0 || size.y <= 0 {
            return None;
        }
        let mut pixels = vec![0_u8; (size.x as usize) * (size.y as usize) * 4];
        let lamps: Vec<(Vector2, Color, f64, f64)> = lights
            .iter_shared()
            .filter_map(|value| {
                let light = value.try_to::<VarDictionary>().ok()?;
                Some((
                    light.get("position")?.try_to().ok()?,
                    light.get("color")?.try_to().ok()?,
                    light.get("radius")?.try_to().ok()?,
                    light.get("intensity")?.try_to().ok()?,
                ))
            })
            .collect();
        for value in patches.iter_shared() {
            let patch = value.try_to::<VarDictionary>().ok()?;
            let source: Gd<Image> = patch.get("image")?.try_to().ok()?;
            let position: Vector2i = patch.get("origin")?.try_to().ok()?;
            if source.get_format() != Format::RGBAF {
                return None;
            }
            let source_size = source.get_size();
            let data = source.get_data();
            let data = data.as_slice();
            let placement = position - origin;
            let overlap = Rect2i::new(placement, source_size)
                .intersect(Rect2i::new(Vector2i::ZERO, size))
                .unwrap_or_default();
            for y in overlap.position.y..overlap.end().y {
                for x in overlap.position.x..overlap.end().x {
                    let out = ((y * size.x + x) * 4) as usize;
                    let at = (((y - placement.y) * source_size.x + x - placement.x) * 16) as usize;
                    if pixels[out + 3] != 0 || float_at(data, at + 12) <= 0.0 {
                        continue;
                    }
                    let world = Vector2::new(float_at(data, at), float_at(data, at + 4));
                    let mut color = Color::from_rgba(0.0, 0.0, 0.0, 1.0);
                    for &(position, tint, radius, intensity) in &lamps {
                        let distance = f64::from(world.distance_to(position));
                        let falloff = (1.0 - distance / radius).max(0.0).powf(1.6);
                        color += tint * falloff as f32 * intensity as f32;
                    }
                    for (channel, value) in [color.r, color.g, color.b].into_iter().enumerate() {
                        pixels[out + channel] = (value * 255.0).clamp(0.0, 255.0) as u8;
                    }
                    pixels[out + 3] = 255;
                }
            }
        }
        image(size, Format::RGBA8, &pixels)
    }
}

impl NativeVisualRaster {
    fn pack_figures<const WITH_BOUNDS: bool>(
        entries: VarArray,
        rectangles: VarDictionary,
        mask_origins: PackedVector2Array,
        layers: PackedInt32Array,
        origin: Vector2i,
        scale: i64,
        group_size: i64,
    ) -> Array<PackedFloat32Array> {
        let count = entries.len();
        let mask_origins = mask_origins.as_slice();
        let layers = layers.as_slice();
        if scale <= 0 || group_size <= 0 || mask_origins.len() != count || layers.len() != count {
            return Array::new();
        }
        // The script names are identical for every actor in this publication.
        // Reuse the argument variants and interned names across the batch.
        let sprite_key = "sprite".to_variant();
        let figure_key = "figure".to_variant();
        let origin_key = "origin".to_variant();
        let opacity_key = "opacity".to_variant();
        let shear_key = "shear".to_variant();
        let position_key = StringName::from("position");
        let previous_key = StringName::from("previous_position");
        let has_previous_key = StringName::from("has_previous_position");
        let has_previous = true.to_variant();
        let poses = entries.iter_shared().map(|value| {
            let entry = value.to::<VarDictionary>();
            let sprite = entry.get(&sprite_key).unwrap().to::<Gd<Image>>();
            let rect = rectangles.get(sprite.instance_id().to_i64()).unwrap().to::<Rect2i>();
            let mut figure = entry.get(&figure_key).unwrap().to::<Gd<RefCounted>>();
            let position = figure.get(&position_key).to::<Vector2>();
            let previous = if figure.get(&has_previous_key).to::<bool>() {
                figure.get(&previous_key).to::<Vector2>()
            } else {
                position
            };
            figure.set(&previous_key, &position.to_variant());
            figure.set(&has_previous_key, &has_previous);
            FigurePose {
                atlas: Vector4::new(
                    rect.position.x as f32,
                    rect.position.y as f32,
                    rect.size.x as f32,
                    rect.size.y as f32,
                ),
                position,
                previous,
                anchor: entry.get(&origin_key).unwrap().to::<Vector2i>().to_vector2(),
                opacity: entry.get(&opacity_key).unwrap().to::<f64>() as f32,
                shear: if WITH_BOUNDS {
                    entry.get(&shear_key).map_or(0.0, |v| v.to::<f32>())
                } else {
                    0.0
                },
            }
        });
        Self::figure_streams::<WITH_BOUNDS>(poses, mask_origins, layers, origin, scale, group_size as usize)
    }

    fn figure_streams<const WITH_BOUNDS: bool>(
        poses: impl Iterator<Item = FigurePose>,
        mask_origins: &[Vector2],
        layers: &[i32],
        origin: Vector2i,
        scale: i64,
        group_size: usize,
    ) -> Array<PackedFloat32Array> {
        let mut result = Array::new();
        let count = layers.len();
        let origin = origin.to_vector2();
        let mut transforms = vec![0.0_f32; group_size * 8];
        let mut parameters = vec![0.0_f32; group_size * if WITH_BOUNDS { 16 } else { 12 }];
        let mut low = Vector2::new(f32::INFINITY, f32::INFINITY);
        let mut high = -low;
        for (index, pose) in poses.enumerate() {
            let FigurePose {
                atlas,
                position,
                previous,
                anchor,
                opacity,
                shear,
            } = pose;
            let mut visual = anchor;
            // Movement precision is independent of the selected artwork resolution.
            visual += position - position.round();
            let destination = visual - origin;
            let slot = index % group_size;
            let at = slot * 8;
            transforms[at] = (atlas.z as i64 / scale) as f32;
            transforms[at + 3] = destination.x;
            transforms[at + 5] = (atlas.w as i64 / scale) as f32;
            transforms[at + 7] = destination.y;
            let at = slot * 4;
            parameters[at..at + 4].copy_from_slice(&[atlas.x, atlas.y, atlas.z, atlas.w]);
            let at = group_size * 4 + at;
            parameters[at..at + 4].copy_from_slice(&[visual.x, visual.y, previous.x - position.x, previous.y - position.y]);
            let at = group_size * 8 + slot * 4;
            let mask = mask_origins[index];
            parameters[at..at + 4].copy_from_slice(&[mask.x, mask.y, layers[index] as f32, opacity]);
            if WITH_BOUNDS {
                parameters[group_size * 12 + slot * 4] = shear;
                let width = transforms[slot * 8];
                let height = transforms[slot * 8 + 5];
                let half = (width * 0.5).floor();
                let left = -half * shear;
                let right = (width + 1.0 - half) * shear;
                let from = destination + Vector2::new(0.0, left.min(right));
                let to = destination + Vector2::new(width, height) + Vector2::new(1.0, 1.0 + left.max(right));
                let delta = previous - position;
                low.x = low.x.min(from.x.min(from.x + delta.x));
                low.y = low.y.min(from.y.min(from.y + delta.y));
                high.x = high.x.max(to.x.max(to.x + delta.x));
                high.y = high.y.max(to.y.max(to.y + delta.y));
            }
            if slot + 1 == group_size || index + 1 == count {
                result.push(&PackedFloat32Array::from(transforms.as_slice()));
                result.push(&PackedFloat32Array::from(parameters.as_slice()));
                if WITH_BOUNDS {
                    let limits = [low.x - 1.0, low.y - 1.0, high.x + 1.0, high.y + 1.0];
                    result.push(&PackedFloat32Array::from(limits.as_slice()));
                    low = Vector2::new(f32::INFINITY, f32::INFINITY);
                    high = -low;
                }
                transforms.fill(0.0);
                parameters.fill(0.0);
            }
        }
        result
    }
}
