//! Stable, local artwork choices. Never consumes the simulation random state.
use crate::{Builder, City};
use std::collections::HashMap;

pub const FIRST: i32 = 3_000_000;
pub const SPAN: i32 = 1500;
const ABANDONED_FIRST: i32 = FIRST + SPAN;
const ABANDONED_END: i32 = ABANDONED_FIRST + 3 * SPAN;

pub const EXACT: i32 = ABANDONED_END;
const EXACT_END: i32 = EXACT + 2 * SPAN;

fn occupied_area(id: i32) -> Option<i32> {
    match id {
        112..=135 => Some(1),
        140..=165 => Some(2),
        174..=193 => Some(3),
        _ => None,
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FormerBuilding {
    pub x: i32,
    pub y: i32,
    pub tile: i32,
    pub flip: bool,
}

impl City {
    /// Records use the minimum map corner; painting uses the left screen corner.
    pub fn load_abandoned_history(&mut self, records: &[i32]) {
        for record in records.chunks_exact(2) {
            let tile = record[1] & 255;
            let Some(area) = occupied_area(tile) else { continue };
            if !(0..=511).contains(&record[1]) || !(0..self.edge * self.edge).contains(&record[0]) {
                continue;
            }
            let x = record[0] / self.edge;
            let y = record[0] % self.edge;
            if x + area > self.edge || y + area > self.edge {
                continue;
            }
            let cells = (x..x + area).flat_map(|cx| (y..y + area).map(move |cy| (cx, cy)));
            if !cells
                .clone()
                .all(|(cx, cy)| abandoned_tile(i32::from(self.buildings[self.index(cx, cy)])))
            {
                continue;
            }
            let site = FormerBuilding {
                x,
                y: y + area - 1,
                tile,
                flip: record[1] & 256 != 0,
            };
            for (cx, cy) in cells {
                self.former_buildings.insert(self.index(cx, cy), site);
            }
        }
    }
}

fn abandoned_tile(id: i32) -> bool {
    matches!(id % 500, 138 | 139 | 170..=173 | 196 | 197)
}

pub(super) fn weathered_sprite(id: i32) -> bool {
    ((ABANDONED_FIRST..ABANDONED_END).contains(&id) && abandoned_tile(id))
        || ((EXACT..EXACT_END).contains(&id) && occupied_area(id % 500).is_some())
}

#[derive(Default)]
pub struct Variants {
    pub seed: u32,
    pub original_weight: u32,
    pub abandoned_percent: u32,
    /// Original sprite ID -> (alternative sprite ID, relative weight).
    /// The asset loader sorts these by content identity, not filename/load order.
    pub choices: HashMap<i32, Vec<(i32, u32)>>,
}

impl Builder {
    fn parcel_center(&self, x: i32, y: i32, area: i32) -> (i32, i32) {
        // Each rotation uses another corner of a multi-cell footprint. Undo the
        // rotation of its center, in doubled coordinates to avoid rounding.
        let (x, y) = (2 * x + area - 1, 2 * y - area + 1);
        let last = 2 * (self.city.edge - 1);
        match self.city.rotation {
            1 => (last - y, x),
            2 => (last - x, last - y),
            3 => (y, last - x),
            _ => (x, y),
        }
    }

    fn variant_hash(&self, x: i32, y: i32, id: i32, area: i32) -> u32 {
        let (x, y) = self.parcel_center(x, y, area);
        let mut hash = (x as u32).wrapping_mul(374_761_393)
            ^ (y as u32).wrapping_mul(668_265_263)
            ^ ((id % 500) as u32).wrapping_mul(2_246_822_519)
            ^ self.sprites.variants.seed.wrapping_mul(3_266_489_917);
        hash = (hash ^ (hash >> 13)).wrapping_mul(1_274_126_177);
        hash ^= hash >> 16;
        hash
    }

    /// None allows legacy selection for unknown/missing artwork. Zero explicitly
    /// selects the normal abandoned lot, including its actual sub-lot corners.
    pub(super) fn former_sprite(&self, site: FormerBuilding) -> Option<i32> {
        let source = self.config.base() + site.tile;
        let chosen = self.building_variant(site.x, site.y, source);
        let alias = EXACT + source + if chosen == FIRST + source { SPAN } else { 0 };
        if !self.sprites.images.contains_key(&(alias as u64 * 2)) {
            return None;
        }
        let hash = self.variant_hash(site.x, site.y, source, occupied_area(site.tile)?);
        Some(if hash % 100 < self.sprites.variants.abandoned_percent {
            alias
        } else {
            0
        })
    }

    /// Every other cell toggles one bit. This gives each quadrant of a 4x4
    /// landmark a distinct site, stable across rotation, zoom and chunk seams.
    pub(super) fn landmark_site(&self, x: i32, y: i32, width: i32) -> i32 {
        let (cx, cy) = self.parcel_center(x, y, width);
        let (tile, rank) = if width == 2 {
            let slot = ((cx >> 2) & 1) | ((cy >> 1) & 2);
            // Interleave the two sources diagonally for an even mix.
            (166 + slot, [0, 2, 3, 1][slot as usize])
        } else {
            let hash = self.variant_hash(x, y, 194, width);
            (194 + (hash & 1) as i32, (hash >> 1) & 3)
        };
        let id = self.config.base() + tile;
        let variants = &self.sprites.variants;
        let Some(&(alternate, weight)) = variants.choices.get(&id).and_then(|v| v.first()) else {
            return id;
        };
        if (2 * rank + 1) * (weight + variants.original_weight) < 8 * weight {
            alternate
        } else {
            id
        }
    }

    pub(super) fn building_variant(&self, x: i32, y: i32, id: i32) -> i32 {
        // Ordinary zone construction keeps its selected graphics source.
        if matches!(id % 500, 166..=169 | 194..=195) {
            return id;
        }
        let variants = &self.sprites.variants;
        let Some(choices) = variants.choices.get(&id) else { return id };
        let Some(image) = self.sprites.images.get(&(id as u64 * 2)) else {
            return id;
        };
        let width = self.sprites.registration.get(&(id as u64 * 2)).map_or(image.w, |r| r[0]);
        let area = (width / (32 / self.config.divisor())).max(1);
        let anchor = self.city.index(x, y);
        let hash = self.variant_hash(x, y, id, area);
        if abandoned_tile(id) {
            if hash % 100 >= variants.abandoned_percent {
                return id;
            }
            let sector = match self.city.zones[anchor] & 15 {
                1 | 2 => 1,
                3 | 4 => 2,
                5 | 6 => 3,
                _ => 1 + ((hash / 100) % 3) as i32,
            };
            let alias = FIRST + sector * SPAN + id;
            return if choices.iter().any(|&(sprite, _)| sprite == alias) {
                alias
            } else {
                id
            };
        }
        let total = choices.iter().fold(variants.original_weight, |sum, &(_, weight)| sum + weight);
        if total == 0 {
            return id;
        }
        let mut selected = hash % total;
        if selected < variants.original_weight {
            return id;
        }
        selected -= variants.original_weight;
        for &(sprite, weight) in choices {
            if selected < weight {
                return sprite;
            }
            selected -= weight;
        }
        id
    }
}
