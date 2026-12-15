//! Independent Expanded architecture competitions. EXP3 appends to the EXP2
//! layout so ordinary reward identifiers and undo payloads stay stable.
use super::bytes::{read_u32_be as read, write_u32_be as write};
use super::city::City;
use super::expanded;
use super::ids::sc2budget_layout as budget;

pub const FEATURE: &str = "rs.landmarks.v1";
pub const COUNT: usize = 14;
pub const FIRST: usize = expanded::COUNT;
pub const END: usize = FIRST + COUNT;
pub const SIZE: usize = 456;
pub const PRICE: [i64; COUNT] = [
    150000, 120000, 100000, 80000, 110000, 90000, 65000, 85000, 125000, 100000, 140000, 130000, 175000, 75000,
];
pub const YEARS: [i64; COUNT] = [8, 6, 5, 4, 6, 5, 4, 5, 7, 6, 8, 7, 10, 4];
pub const WIDTH: [i64; COUNT] = [4, 4, 4, 4, 4, 4, 3, 3, 4, 4, 4, 4, 4, 4];
// The competition day and completion dates use day + 1 (zero means absent).
const ROUND: i64 = 404;
const OFFERS: i64 = 408;
const PROJECT: i64 = 412;
const FINANCE: i64 = 416;
const RESTORE: i64 = 420;
const START: i64 = 424;
const MONTHS: i64 = 428;
const NEXT: i64 = 432;
const PAUSED: i64 = 436;
const COST: i64 = 440;
const TERM: i64 = 444;
const REBUILD: i64 = 448;
const SEED: i64 = 452;
const DECADE: i64 = 3000;
const ALL: i64 = (1 << COUNT) - 1;

pub fn record(kind: usize) -> i64 {
    180 + 16 * (kind - FIRST) as i64
}
pub fn present(city: &City) -> bool {
    city.xexp.present && city.xexp.data.len() == SIZE && city.xexp.data.starts_with(b"EXP3")
}
pub fn active(city: &City, i: usize) -> bool {
    if !present(city) || i >= COUNT {
        return false;
    }
    let o = record(FIRST + i);
    read(&city.xexp.data, o) != 0 && read(&city.xexp.data, o + 12) != 0
}
pub fn constructing(city: &City, kind: usize) -> bool {
    (FIRST..END).contains(&kind) && present(city) && read(&city.xexp.data, PROJECT) == (kind - FIRST + 1) as i64
}
fn repair(city: &City, i: usize) -> bool {
    present(city) && read(&city.xexp.data, RESTORE) & (1 << i) != 0
}
pub fn available(city: &City, i: usize) -> bool {
    i < COUNT
        && present(city)
        && read(&city.xexp.data, PROJECT) == 0
        && !active(city, i)
        && (repair(city, i) || read(&city.xexp.data, OFFERS) & (1 << i) != 0)
}
pub fn price(city: &City, slot: usize) -> i64 {
    let i = slot % COUNT;
    PRICE[i] / if repair(city, i) { 2 } else { 1 } / if slot >= COUNT { 5 } else { 1 }
}

fn competition(city: &mut City, day: i64) {
    let data = &city.xexp.data;
    let first = !present(city);
    if first && read(data, 4) < 50000 {
        return;
    }
    let mut due = if first { day } else { read(data, ROUND) - 1 + DECADE };
    if day < due {
        return;
    }
    let mut seed = if first {
        city.cnam.data.iter().fold((read(data, 4) ^ day ^ 0x7b13cc2d) as u32, |h, &c| {
            h.wrapping_mul(16777619) ^ c as u32
        })
    } else {
        read(data, SEED) as u32
    };
    let data = city.xexp.mutate();
    if first {
        data.resize(SIZE, 0);
        data[..4].copy_from_slice(b"EXP3");
    }
    due += ((day - due) / DECADE) * DECADE;
    let mut pool = Vec::new();
    for i in 0..COUNT {
        if read(data, record(FIRST + i)) == 0 && read(data, RESTORE) & (1 << i) == 0 {
            pool.push(i);
        }
    }
    // Private draw stream: loading, redrawing and simulation RNG cannot reroll a slate.
    let mut offers = 0;
    for _ in 0..pool.len().min(3) {
        seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
        let index = ((seed as u64 * pool.len() as u64) >> 32) as usize;
        offers |= 1 << pool.swap_remove(index);
    }
    write(data, ROUND, due + 1);
    write(data, OFFERS, offers);
    write(data, SEED, seed as i64);
}

pub fn start(city: &mut City, slot: usize) {
    let i = slot % COUNT;
    let rebuild = repair(city, i);
    let divisor = if rebuild { 2 } else { 1 };
    let day = city.age_in_days();
    let data = city.xexp.mutate();
    if !rebuild {
        write(data, OFFERS, 0);
    }
    let mask = read(data, RESTORE);
    write(data, RESTORE, mask & !(1 << i));
    write(data, PROJECT, i as i64 + 1);
    write(data, FINANCE, i64::from(slot >= COUNT));
    write(data, REBUILD, i64::from(rebuild));
    write(data, START, day);
    write(data, MONTHS, 0);
    write(data, NEXT, day + 25);
    write(data, PAUSED, 0);
    write(data, COST, PRICE[i] / divisor);
    write(data, TERM, YEARS[i] * 12 / divisor);
    write(data, record(FIRST + i) + 12, 0);
}

// Equal principal, 4% annual interest on the opening balance. Round cumulative
// amounts only once so the last payment and the cancellation quote agree.
fn interest(data: &[u8], months: i64) -> i64 {
    let term = read(data, TERM);
    let principal = read(data, COST) * 4 / 5;
    (principal * months * (2 * term - months + 1) + 300 * term) / (600 * term).max(1)
}
pub fn penalty(city: &City, kind: usize) -> i64 {
    let data = &city.xexp.data;
    if !constructing(city, kind) || read(data, FINANCE) == 0 {
        return 0;
    }
    interest(data, read(data, TERM)) - interest(data, read(data, MONTHS))
}
pub fn clear(city: &mut City, kind: usize, damage: bool) {
    let i = kind - FIRST;
    let building = constructing(city, kind);
    let data = city.xexp.mutate();
    let restore = damage || building && read(data, REBUILD) != 0;
    if restore {
        let mask = read(data, RESTORE);
        write(data, RESTORE, mask | (1 << i));
    }
    if building {
        write(data, PROJECT, 0);
    }
    data[record(kind) as usize..record(kind) as usize + 16].fill(0);
}

pub fn advance(city: &mut City) {
    if !expanded::enabled(city) {
        return;
    }
    let day = city.age_in_days();
    if present(city) {
        let project = read(&city.xexp.data, PROJECT);
        if project > 0 && project <= COUNT as i64 {
            loop {
                let data = &city.xexp.data;
                let due = read(data, NEXT);
                if day < due {
                    break;
                }
                let n = read(data, MONTHS);
                let term = read(data, TERM);
                if term == 0 || n >= term {
                    break;
                }
                if read(data, FINANCE) != 0 {
                    let principal = read(data, COST) * 4 / 5;
                    let rate = principal * (n + 1) / term - principal * n / term + interest(data, n + 1) - interest(data, n);
                    if city.funds() < rate {
                        let data = city.xexp.mutate();
                        write(data, PAUSED, 1);
                        write(data, NEXT, due + 25 * ((day - due) / 25 + 1));
                        break;
                    }
                    city.set_funds(city.funds() - rate);
                }
                let data = city.xexp.mutate();
                write(data, PAUSED, 0);
                write(data, MONTHS, n + 1);
                write(data, NEXT, due + 25);
                if n + 1 == term {
                    write(data, record(FIRST + project as usize - 1) + 12, due + 1);
                    write(data, PROJECT, 0);
                    break;
                }
            }
        }
    }
    competition(city, day);
}

pub fn validate(city: &City) -> Result<(), String> {
    if !present(city) {
        return Ok(());
    }
    let d = &city.xexp.data;
    let project = read(d, PROJECT);
    let offers = read(d, OFFERS);
    let repairs = read(d, RESTORE);
    let error = "Invalid landmark project.";
    if read(d, ROUND) == 0 || offers > ALL || repairs > ALL || offers & repairs != 0 || offers.count_ones() > 3 || project > COUNT as i64 {
        return Err(error.into());
    }
    for i in 0..COUNT {
        let record = record(FIRST + i);
        let placed = read(d, record) != 0;
        let underway = project == i as i64 + 1;
        if (placed && (offers | repairs) & (1 << i) != 0) || underway != (placed && read(d, record + 12) == 0) {
            return Err(error.into());
        }
        if underway {
            let divisor = 1 + read(d, REBUILD);
            if divisor > 2
                || read(d, FINANCE) > 1
                || read(d, PAUSED) > 1
                || read(d, COST) != PRICE[i] / divisor
                || read(d, TERM) != YEARS[i] * 12 / divisor
                || read(d, MONTHS) >= read(d, TERM)
                || read(d, NEXT) < read(d, START) + 25 * (read(d, MONTHS) + 1)
            {
                return Err(error.into());
            }
        }
    }
    Ok(())
}

// Keep the bond count intact, even for one outstanding bond. The second operand
// stores the fixed-point interest rate. Other rows retain the player's funding.
pub fn monthly_terms(city: &City, category: i64, value: i64, funding: i64) -> (i64, i64) {
    match category {
        budget::RESIDENTIAL..=budget::INDUSTRIAL if active(city, 4) => (value * 105 / 100, funding),
        budget::BONDS if active(city, 3) => (value, funding * 90 / 100),
        budget::ROAD..=budget::TUNNEL if active(city, 10) => (value * 85 / 100, funding),
        _ => (value, funding),
    }
}
pub fn building_cost(city: &City, cost: i64) -> i64 {
    if cost > 0 && active(city, 11) { (cost * 9 + 5) / 10 } else { cost }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sim::{
        geom::Vec2i,
        ids::sc2misc_layout as misc,
        random::SimRandom,
        testing::empty_city,
        tools::commands::{ToolArgs, demolish},
    };
    fn city() -> City {
        let mut c = empty_city(64);
        c.set_funds(2_000_000);
        c.set_misc_u32(misc::NORMAL_POPULATION, 49999);
        expanded::enable(&mut c);
        advance(&mut c);
        assert!(!present(&c));
        c.set_misc_u32(misc::NORMAL_POPULATION, 50000);
        expanded::unlock(&mut c);
        advance(&mut c);
        c
    }
    fn tick(c: &mut City, day: i64) {
        c.set_misc_u32(misc::CITY_DAYS, day);
        advance(c);
        assert!(expanded::validate(c).is_ok());
    }
    fn first(c: &City) -> usize {
        read(&c.xexp.data, OFFERS).trailing_zeros() as usize
    }
    #[test]
    fn architecture_draw_all_fourteen_rotation_and_repair() {
        let mut c = city();
        for n in 0..COUNT {
            let day = n as i64 * DECADE;
            tick(&mut c, day);
            let mask = read(&c.xexp.data, OFFERS);
            assert_eq!(mask.count_ones() as usize, (COUNT - n).min(3));
            let i = first(&c);
            let p = Vec2i::new(6 + (n % 6) as i64 * 8, 6 + (n / 6) as i64 * 8);
            let result = expanded::place(&mut c, FIRST + i, p, 0, 0);
            assert!(result.base.ok);
            assert!(!active(&c, i));
            assert_eq!(result.base.cost, PRICE[i]);
            assert_eq!(read(&c.xexp.data, OFFERS), 0);
            tick(&mut c, day + 300 * YEARS[i] - 1);
            assert!(!active(&c, i));
            tick(&mut c, day + 300 * YEARS[i]);
            assert!(active(&c, i));
        }
        assert!((0..COUNT).all(|i| active(&c, i)));
        assert_eq!(monthly_terms(&c, budget::BONDS, 1, 50000), (1, 45000));
        assert_eq!(monthly_terms(&c, budget::RAIL, 100, 75), (85, 75));
        assert_eq!(monthly_terms(&c, budget::RESIDENTIAL, 100, 7), (105, 7));
        assert_eq!(building_cost(&c, 100), 90);
        let before = c.xexp.data.clone();
        for _ in 0..4 {
            crate::sim::tools::rotation::rotate(&mut c, true);
            assert!(expanded::validate(&c).is_ok());
        }
        assert_eq!(before, c.xexp.data);
        let index = expanded::indices(&c, expanded::site(&c, FIRST).unwrap())[0];
        c.xbld.mutate()[index as usize] = 1;
        expanded::reconcile(&mut c);
        assert!(!active(&c, 0) && available(&c, 0));
        c.set_funds(100000);
        assert_eq!(expanded::place(&mut c, FIRST, Vec2i::new(45, 50), 0, 0).base.cost, PRICE[0] / 2);
        let end = c.age_in_days() + YEARS[0] * 150;
        tick(&mut c, end);
        assert!(active(&c, 0));
    }
    #[test]
    fn financing_pause_no_double_payment_and_cancellation() {
        let mut c = city();
        let i = first(&c);
        let p = Vec2i::new(16, 16);
        let start = expanded::place(&mut c, FIRST + COUNT + i, p, 0, 0);
        assert!(start.base.ok);
        assert_eq!(start.base.cost, PRICE[i] / 5);
        let total = penalty(&c, FIRST + i);
        assert!(total > 0);
        c.set_funds(0);
        tick(&mut c, 25);
        assert_eq!(read(&c.xexp.data, PAUSED), 1);
        assert_eq!(read(&c.xexp.data, MONTHS), 0);
        c.set_funds(500000);
        tick(&mut c, 50);
        let left = c.funds();
        tick(&mut c, 50);
        assert_eq!(left, c.funds());
        let fee = penalty(&c, FIRST + i);
        assert_eq!(500000 - left + fee, PRICE[i] * 4 / 5 / (YEARS[i] * 12) + total);
        let mut full = c.clone();
        tick(&mut full, 25 + 300 * YEARS[i]);
        assert!(active(&full, i));
        assert_eq!(full.funds(), 500000 - PRICE[i] * 4 / 5 - total);
        let args = ToolArgs {
            group: 0,
            subtool: 0,
            cost: 1,
            free_mode: false,
        };
        let result = demolish::apply(&mut c, &args, &[p], &mut SimRandom::new(22), false, false);
        assert!(result.base.ok);
        assert_eq!(result.base.cost, fee);
        assert_eq!(c.funds(), left - fee);
        tick(&mut c, DECADE - 1);
        assert_eq!(read(&c.xexp.data, OFFERS), 0);
        tick(&mut c, DECADE);
        assert_eq!(read(&c.xexp.data, OFFERS).count_ones(), 3);
        assert_eq!(c.funds(), left - fee);
    }
}
