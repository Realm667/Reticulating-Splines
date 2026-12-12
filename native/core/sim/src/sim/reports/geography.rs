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
