//! City file codec entry points.

use godot::prelude::*;

use sc2k_sim::formats::{rle, sc2};

/// Static Maxis RLE entry points for `MaxisRle`.
#[derive(GodotClass)]
#[class(no_init, base = Object)]
pub struct NativeMaxisRle {}

#[godot_api]
impl NativeMaxisRle {
    /// `{ok, data, error}`. A negative `expected_size` accepts any output size.
    #[func]
    fn decode(encoded: PackedByteArray, expected_size: i64) -> VarDictionary {
        let expected = usize::try_from(expected_size).ok();
        let mut result = VarDictionary::new();

        match rle::decode(encoded.as_slice(), expected) {
            Ok(decoded) => {
                result.set("ok", true);
                result.set("data", &PackedByteArray::from(decoded.as_slice()));
                result.set("error", "");
            }
            Err(error) => {
                result.set("ok", false);
                result.set("data", &PackedByteArray::new());
                result.set("error", error.as_str());
            }
        }

        result
    }

    #[func]
    fn encode(decoded: PackedByteArray) -> PackedByteArray {
        PackedByteArray::from(rle::encode(decoded.as_slice()).as_slice())
    }
}

/// Static city-array entry points for CityState.
#[derive(GodotClass)]
#[class(no_init, base = Object)]
pub struct NativeCityArrays {}

#[godot_api]
impl NativeCityArrays {
    #[func]
    fn annual_land(
        edge: i32,
        turns: i32,
        buildings: PackedByteArray,
        flags: PackedByteArray,
        pollution: PackedByteArray,
        grid: i32,
    ) -> PackedInt32Array {
        let blocks = sc2k_sim::sim::reports::geography::annual_land(
            edge.max(0) as usize,
            turns.rem_euclid(4) as usize,
            buildings.as_slice(),
            flags.as_slice(),
            pollution.as_slice(),
            grid.max(0) as usize,
        );
        PackedInt32Array::from(blocks.as_slice())
    }

    #[func]
    fn green_link(edge: i32, homes: PackedInt32Array, green: PackedInt32Array, neighborhoods: PackedInt32Array) -> i32 {
        sc2k_sim::sim::reports::geography::green_link(edge.max(0) as usize, homes.as_slice(), green.as_slice(), neighborhoods.as_slice())
    }

    #[func]
    fn nearby_homes(edge: i32, origins: PackedInt32Array, homes: PackedInt32Array, radius: i32) -> i32 {
        sc2k_sim::sim::reports::geography::nearby_homes(edge.max(0) as usize, origins.as_slice(), homes.as_slice(), radius.max(0) as usize)
            as i32
    }

    /// Land, water, green, housing or shore components in city-file order.
    #[func]
    fn achievement_labels(
        edge: i32,
        kind: i32,
        flags: PackedByteArray,
        buildings: PackedByteArray,
        zoning: PackedByteArray,
    ) -> PackedInt32Array {
        let labels = sc2k_sim::sim::reports::geography::labels(
            edge.max(0) as usize,
            kind,
            flags.as_slice(),
            buildings.as_slice(),
            zoning.as_slice(),
        );
        PackedInt32Array::from(labels.as_slice())
    }

    /// A content signature of `flags` with only the bits of `mask` in each
    /// byte. Equal masked content gives an equal signature.
    #[func]
    fn masked_signature(flags: PackedByteArray, mask: i64) -> i64 {
        sc2k_sim::sim::signature::masked_bytes(flags.as_slice(), mask as u8)
    }

    /// Gather a read-only achievement snapshot in tile order.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn achievement_stats(
        buildings: PackedByteArray,
        flags: PackedByteArray,
        zones: PackedByteArray,
        altitudes: PackedInt32Array,
        fire: PackedByteArray,
        edge: i64,
        fire_edge: i64,
        rules: PackedInt32Array,
        details: bool,
    ) -> VarDictionary {
        let mut result = VarDictionary::new();
        let Ok(edge) = usize::try_from(edge) else {
            return result;
        };
        let Ok(fire_edge) = usize::try_from(fire_edge) else {
            return result;
        };
        let [
            first,
            last_zone,
            park_small,
            park_big,
            tree_first,
            tree_last,
            hall,
            water,
            watered,
            zone_mask,
            height_mask,
        ] = rules.as_slice()
        else {
            return result;
        };
        let length = buildings.len();
        if edge == 0
            || edge.checked_mul(edge) != Some(length)
            || flags.len() != length
            || zones.len() != length
            || altitudes.len() != length
            || (fire_edge != 0 && (!edge.is_multiple_of(fire_edge) || fire_edge.checked_mul(fire_edge) != Some(fire.len())))
        {
            return result;
        }
        let flags = flags.as_slice();
        let zones = zones.as_slice();
        let altitudes = altitudes.as_slice();
        let fire = fire.as_slice();
        let scale = edge / fire_edge.max(1);
        let mut zoning = vec![0_u8; length];
        let mut counts = [0_i32; 256];
        let mut zone_counts = [0_i32; 3];
        let mut homes = Vec::new();
        let mut parks = Vec::new();
        let mut trees = Vec::new();
        let mut heights = VarDictionary::new();
        let mut wet_heights = VarDictionary::new();
        let mut land = 0_i64;
        let mut developed = 0_i64;
        let mut covered = 0_i64;
        let mut town_hall = -1_i64;
        for (index, &tile) in buildings.as_slice().iter().enumerate() {
            let id = i32::from(tile);
            let cell_flags = i32::from(flags[index]);
            counts[tile as usize] += 1;
            land += i64::from(cell_flags & water == 0);
            if id == *park_small || id == *park_big {
                parks.push(index as i32);
                continue;
            }
            if (*tree_first..=*tree_last).contains(&id) {
                trees.push(index as i32);
            }
            if id == *hall && town_hall < 0 {
                town_hall = index as i64;
            }
            if id < *first {
                continue;
            }
            developed += 1;
            let zone_type = i32::from(zones[index]) & zone_mask;
            let zone = if id <= *last_zone && (1..=6).contains(&zone_type) {
                (zone_type + 1) / 2
            } else {
                0
            };
            zoning[index] = zone as u8;
            if zone > 0 {
                zone_counts[zone as usize - 1] += 1;
            }
            if !details {
                continue;
            }
            let height = altitudes[index] & height_mask;
            if zone == 1 {
                homes.push(index as i32);
                let count = heights.get(height).map_or(0, |value| value.to::<i64>());
                heights.set(height, count + 1);
            }
            if cell_flags & watered != 0 {
                let count = wet_heights.get(height).map_or(0, |value| value.to::<i64>());
                wet_heights.set(height, count + 1);
            }
            if fire_edge != 0 {
                let cell = index / edge / scale * fire_edge + index % edge / scale;
                covered += i64::from(fire[cell] >= 128);
            }
        }
        result.set("zoning", &PackedByteArray::from(zoning.as_slice()));
        for (key, values) in [
            ("counts", counts.as_slice()),
            ("zone_counts", zone_counts.as_slice()),
            ("homes", homes.as_slice()),
            ("parks", parks.as_slice()),
            ("trees", trees.as_slice()),
        ] {
            result.set(key, &PackedInt32Array::from(values));
        }
        result.set("dry", land);
        result.set("developed", developed);
        result.set("covered", covered);
        result.set("town_hall", town_hall);
        result.set("heights", &heights);
        result.set("wet_heights", &wet_heights);
        result
    }

    /// Occupied RCI anchors replaced by abandoned lots in one committed XBLD plane.
    #[func]
    fn abandoned_anchors(before: PackedByteArray, after: PackedByteArray, zones: PackedByteArray, corner: i64) -> PackedInt32Array {
        let anchors: Vec<i32> = before
            .as_slice()
            .iter()
            .zip(after.as_slice())
            .zip(zones.as_slice())
            .enumerate()
            .filter(|(_, ((old, new), zone))| {
                matches!(**old, 112..=135 | 140..=165 | 174..=193)
                    && matches!(**new, 138 | 139 | 170..=173 | 196 | 197)
                    && (**old <= 135 || **zone & corner as u8 != 0)
            })
            .map(|(index, _)| index as i32)
            .collect();
        PackedInt32Array::from(anchors.as_slice())
    }

    /// OverlayData.sign_indices: the sign cells of `start..end` of an XTXT
    /// index. A negative `end` scans to the last cell.
    #[func]
    fn sign_indices(overlays: PackedByteArray, start: i64, end: i64) -> PackedInt32Array {
        PackedInt32Array::from(sc2k_sim::sim::overlay::sign_indices(overlays.as_slice(), start, end).as_slice())
    }

    /// The big-endian 16-bit ALTM words of every tile. A 4096-tile map has
    /// 16.7 million, too many for a GDScript loop.
    #[func]
    fn altitude_words(altitude: PackedByteArray) -> PackedInt32Array {
        let words: Vec<i32> = altitude
            .as_slice()
            .chunks_exact(2)
            .map(|word| i32::from(u16::from_be_bytes([word[0], word[1]])))
            .collect();

        PackedInt32Array::from(words.as_slice())
    }

    /// The land height of every tile: the low five bits of each ALTM word.
    #[func]
    fn land_heights(altitude: PackedByteArray) -> PackedInt32Array {
        let heights: Vec<i32> = altitude.as_slice().chunks_exact(2).map(|word| i32::from(word[1] & 0x1f)).collect();

        PackedInt32Array::from(heights.as_slice())
    }

    /// CityDataGrid.expand: one value per tile from a half or quarter grid, or an
    /// empty array for a grid of another size.
    #[func]
    fn expand_grid(data: PackedByteArray, map_edge: i64) -> PackedByteArray {
        let edge = map_edge.max(0) as usize;
        let bytes = data.as_slice();
        let Some(grid) = [edge, edge / 2, edge / 4]
            .into_iter()
            .find(|grid| *grid > 0 && grid * grid == bytes.len())
        else {
            return PackedByteArray::new();
        };
        let scale = edge / grid;
        let mut result = vec![0u8; edge * edge];

        for x in 0..edge {
            let source = &bytes[(x / scale) * grid..(x / scale + 1) * grid];

            for (y, value) in result[x * edge..(x + 1) * edge].iter_mut().enumerate() {
                *value = source[y / scale];
            }
        }

        PackedByteArray::from(result.as_slice())
    }
}

/// Static SC2, SCN, and SCLG file entry points for Sc2File.
#[derive(GodotClass)]
#[class(no_init, base = Object)]
pub struct NativeSc2Form {}

#[godot_api]
impl NativeSc2Form {
    /// The decoded size of a chunk of an SC2, SCN, or SCLG file, or -1.
    #[func]
    fn decoded_size(chunk_id: GString, map_size: i64, large_version: i64) -> i64 {
        sc2::decoded_size(&chunk_id.to_string(), map_size, large_version)
    }
}
