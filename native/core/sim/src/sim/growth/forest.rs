//! Optional annual forest changes, in the column-major order used by city files.
use crate::sim::ids::{building_tile_ids as tiles, sc2tile_flags, sc2zone_layout, terrain_tile_ids};

/// Read only last year's map so a new sapling cannot seed another in the same year.
pub fn changed_tiles(edge: usize, year: i64, buildings: &[u8], flags: &[u8], terrain: &[u8], zones: &[u8], underground: &[u8]) -> Vec<i32> {
    let mut changed = Vec::new();
    let Some(cells) = edge.checked_mul(edge) else { return changed };
    if cells > i32::MAX as usize
        || [buildings, flags, terrain, zones, underground]
            .iter()
            .any(|plane| plane.len() < cells)
    {
        return changed;
    }
    let year = year.rem_euclid(8) as usize;
    let established = |tile: u8| (tiles::TREES_3..=tiles::TREE_LAST).contains(&i64::from(tile));
    for x in 0..edge {
        // Both calendar schedules require the same parity of y.
        for y in (((year + x) & 1)..edge).step_by(2) {
            let i = x * edge + y;
            let tile = i64::from(buildings[i]);
            let grows = if tile == tiles::EMPTY {
                (year + 3 * x + 5 * y).is_multiple_of(8)
                    && underground[i] == 0
                    && ((x > 0 && established(buildings[i - edge]))
                        || (x + 1 < edge && established(buildings[i + edge]))
                        || (y > 0 && established(buildings[i - 1]))
                        || (y + 1 < edge && established(buildings[i + 1])))
            } else {
                (tiles::TREE_FIRST..tiles::TREE_LAST).contains(&tile) && (year + x + 3 * y).is_multiple_of(4)
            };
            if grows
                && i64::from(flags[i]) & sc2tile_flags::WATER == 0
                && i64::from(terrain[i]) <= terrain_tile_ids::RAISED
                && i64::from(zones[i]) & sc2zone_layout::TYPE_MASK == 0
            {
                changed.push(i as i32);
            }
        }
    }
    changed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_mature_tree_does_not_seed_across_a_column_boundary() {
        let edge = 4;
        let empty = [0; 16];
        let mut buildings = empty;
        buildings[3] = tiles::TREE_LAST as u8;
        // Index 4 is (1, 0), whose eight-year schedule includes year -3.
        assert!(!changed_tiles(edge, -3, &buildings, &empty, &empty, &empty, &empty).contains(&4));
        buildings[0] = tiles::TREE_LAST as u8;
        assert!(changed_tiles(edge, -3, &buildings, &empty, &empty, &empty, &empty).contains(&4));
        assert!(changed_tiles(edge, -3, &buildings, &empty, &empty, &empty, &[]).is_empty());
    }
}
