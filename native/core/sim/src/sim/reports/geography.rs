//! Four-connected regions used by read-only city achievement reports.
use crate::sim::ids::{building_tile_ids as tiles, sc2tile_flags};

/// Region IDs start at one, in order of the first matching tile of each region.
pub fn labels(edge: usize, kind: i32, flags: &[u8], buildings: &[u8], zoning: &[u8]) -> Vec<i32> {
    let len = flags.len();
    if edge.checked_mul(edge) != Some(len) || len > i32::MAX as usize || buildings.len() != len || zoning.len() != len {
        return Vec::new();
    }
    let water = |i: usize| i64::from(flags[i]) & sc2tile_flags::WATER != 0;
    let mut result = Vec::with_capacity(len);
    for i in 0..len {
        let matches = match kind {
            1 => !water(i),
            2 => water(i),
            3 => (tiles::TREES_1..=tiles::SMALL_PARK).contains(&i64::from(buildings[i])) || i64::from(buildings[i]) == tiles::BIG_PARK,
            4 => zoning[i] == 1,
            5 => !water(i) && neighbors(i, edge, len).into_iter().flatten().any(water),
            _ => false,
        };
        result.push(-i32::from(matches));
    }
    let mut pending = Vec::new();
    let mut group = 0;
    for seed in 0..len {
        if result[seed] != -1 {
            continue;
        }
        group += 1;
        result[seed] = group;
        pending.push(seed);
        while let Some(tile) = pending.pop() {
            for next in neighbors(tile, edge, len).into_iter().flatten() {
                if result[next] == -1 {
                    result[next] = group;
                    pending.push(next);
                }
            }
        }
    }
    result
}

/// Number of developed tiles, then (block x, block y, pollution sum, count) per
/// shoreline block. Preserve first-seen order for the serialized yearly report.
pub fn annual_land(edge: usize, turns: usize, buildings: &[u8], flags: &[u8], pollution: &[u8], grid: usize) -> Vec<i32> {
    let len = buildings.len();
    if edge == 0 || edge > 4096 || edge * edge != len || flags.len() != len {
        return Vec::new();
    }
    let scale = if grid > 0 && grid <= edge && edge.is_multiple_of(grid) && grid * grid == pollution.len() {
        edge / grid
    } else {
        0
    };
    let blocks = edge.div_ceil(16);
    let mut offsets = vec![0_usize; blocks * blocks];
    let mut result = vec![0];
    let water = |i: usize| i64::from(flags[i]) & sc2tile_flags::WATER != 0;
    for (i, &id) in buildings.iter().enumerate() {
        let tile = i64::from(id);
        if tile < tiles::DEVELOPED_FIRST || matches!(tile, tiles::SMALL_PARK | tiles::BIG_PARK) {
            continue;
        }
        result[0] += 1;
        if scale == 0 || water(i) || !neighbors(i, edge, len).into_iter().flatten().any(water) {
            continue;
        }
        let (mut x, mut y) = (i / edge, i % edge);
        let value = pollution[(x / scale) * grid + y / scale];
        for _ in 0..turns % 4 {
            (x, y) = (edge - 1 - y, x);
        }
        let (bx, by) = (x / 16, y / 16);
        let slot = &mut offsets[bx * blocks + by];
        if *slot == 0 {
            *slot = result.len();
            result.extend_from_slice(&[bx as i32, by as i32, 0, 0]);
        }
        result[*slot + 2] += i32::from(value);
        result[*slot + 3] += 1;
    }
    result
}

/// Largest green component touching at least two distinct residential areas.
pub fn green_link(edge: usize, homes: &[i32], green: &[i32], neighborhoods: &[i32]) -> i32 {
    let len = green.len();
    if edge == 0 || edge.checked_mul(edge) != Some(len) || neighborhoods.len() != len || len > i32::MAX as usize {
        return 0;
    }
    // Component labels are dense, with zero reserved for non-green tiles.
    let groups = green.iter().copied().max().unwrap_or(0) as usize;
    if groups == 0 || groups > len {
        return 0;
    }
    let mut links = vec![0; groups + 1];
    let mut connected = false;
    for &home in homes {
        let i = home as usize;
        if i >= len || neighborhoods[i] <= 0 {
            continue;
        }
        for next in neighbors(i, edge, len).into_iter().flatten() {
            let group = green[next] as usize;
            if group == 0 || group > groups {
                continue;
            }
            if links[group] == 0 {
                links[group] = neighborhoods[i];
            } else if links[group] != neighborhoods[i] {
                links[group] = -1;
                connected = true;
            }
        }
    }
    if !connected {
        return 0;
    }
    // Reuse linked slots as negative counters, starting at -1.
    let mut best = 0;
    for &group in green {
        if let Some(count) = links.get_mut(group as usize)
            && *count < 0
        {
            *count -= 1;
            best = best.max(-1 - *count);
        }
    }
    best
}

/// Count each home inside the union of the service areas exactly once.
/// A row of a Manhattan diamond is a contiguous slice in city-file order.
pub fn nearby_homes(edge: usize, origins: &[i32], homes: &[i32], radius: usize) -> usize {
    if edge == 0 || edge > 4096 || homes.is_empty() || origins.is_empty() {
        return 0;
    }
    let len = edge * edge;
    let mut covered = vec![false; len];
    for &origin in origins {
        let index = origin as usize;
        if index >= len {
            continue;
        }
        let (x, y) = (index / edge, index % edge);
        for column in x.saturating_sub(radius)..=x.saturating_add(radius).min(edge - 1) {
            let reach = radius - column.abs_diff(x);
            let start = column * edge + y.saturating_sub(reach);
            let end = column * edge + y.saturating_add(reach).min(edge - 1);
            covered[start..=end].fill(true);
        }
    }
    homes.iter().filter(|&&home| covered.get(home as usize) == Some(&true)).count()
}

fn neighbors(i: usize, edge: usize, len: usize) -> [Option<usize>; 4] {
    let y = i % edge;
    [
        i.checked_sub(edge),
        (i + edge < len).then_some(i + edge),
        (y > 0).then(|| i - 1),
        (y + 1 < edge).then_some(i + 1),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn annual_shores_read_unrotated_samples_and_keep_block_order() {
        let mut buildings = vec![0; 32 * 32];
        let mut flags = vec![0; buildings.len()];
        for i in [31, 32, 33, 34, 1022, 1023] {
            buildings[i] = tiles::DEVELOPED_FIRST as u8;
        }
        buildings[35] = tiles::BIG_PARK as u8;
        buildings[1021] = tiles::SMALL_PARK as u8;
        for i in [32, 66, 1023] {
            flags[i] = sc2tile_flags::WATER as u8;
        }
        let pollution: Vec<_> = (0..=255).collect();
        // Tile 31 must not see the water at 32 across a column boundary.
        for (turns, (x, y)) in [(0, 0), (1, 0), (1, 1), (0, 1)].into_iter().enumerate() {
            assert_eq!(
                annual_land(32, turns, &buildings, &flags, &pollution, 16),
                [6, x, y, 1, 2, 1 - x, 1 - y, 255, 1]
            );
        }
        assert_eq!(annual_land(32, 0, &buildings, &flags, &[], 0), [6]);
        assert!(annual_land(32, 0, &buildings, &[], &[], 0).is_empty());
    }

    #[test]
    fn green_links_require_different_neighborhoods_and_do_not_wrap() {
        let green = [0, 1, 1, 0, 0, 1, 0, 0, 0];
        let homes = [1, 0, 0, 2, 0, 0, 0, 0, 3];
        assert_eq!(green_link(3, &[0, 3], &green, &homes), 0);
        assert_eq!(green_link(3, &[0, 8], &green, &homes), 3);
        assert_eq!(green_link(3, &[0, 0, -1, 11], &green, &homes), 0);
        assert_eq!(green_link(3, &[0, 8], &green, &[]), 0);
    }

    #[test]
    fn service_areas_match_manhattan_distance_at_edges_and_overlaps() {
        for edge in [1_usize, 3, 17, 128] {
            let homes: Vec<_> = (0..(edge * edge) as i32).step_by(2).collect();
            let origins = [0, edge as i32 - 1, (edge * edge / 2) as i32, 0];
            for radius in [0, 1, 6, 32] {
                let expected = homes
                    .iter()
                    .filter(|&&home| {
                        let h = home as usize;
                        origins.iter().any(|&origin| {
                            let o = origin as usize;
                            (h / edge).abs_diff(o / edge) + (h % edge).abs_diff(o % edge) <= radius
                        })
                    })
                    .count();
                assert_eq!(nearby_homes(edge, &origins, &homes, radius), expected);
            }
        }
        assert_eq!(nearby_homes(2, &[-1, 4], &[0, 1, 2, 3], 6), 0);
    }

    #[test]
    fn numbering_is_stable_across_diagonals_and_column_edges() {
        let homes = [1, 0, 1, 0, 1, 0, 0, 1, 1];
        assert_eq!(labels(3, 4, &[0; 9], &[0; 9], &homes), [1, 0, 2, 0, 3, 0, 0, 3, 3]);
        assert!(labels(4, 4, &[0; 9], &[0; 9], &homes).is_empty());
    }
}
