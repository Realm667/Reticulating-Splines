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
    fn numbering_is_stable_across_diagonals_and_column_edges() {
        let homes = [1, 0, 1, 0, 1, 0, 0, 1, 1];
        assert_eq!(labels(3, 4, &[0; 9], &[0; 9], &homes), [1, 0, 2, 0, 3, 0, 0, 3, 3]);
        assert!(labels(4, 4, &[0; 9], &[0; 9], &homes).is_empty());
    }
}
