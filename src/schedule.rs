// When deliveries land. Slots sit on a grid of `every` minutes counted from
// local midnight, so 60 lands on the hour and 120 on even hours.

use chrono::{Duration, NaiveDateTime};

/// The intervals the EVERY switch offers. Each divides a day evenly.
pub const CHOICES: [u32; 3] = [60, 90, 120];

/// The first slot strictly after `t`.
pub fn next_slot(t: NaiveDateTime, every: u32) -> NaiveDateTime {
    let midnight = t.date().and_hms_opt(0, 0, 0).expect("midnight exists");
    let every = i64::from(every.max(1));
    let minutes = (t - midnight).num_minutes();
    midnight + Duration::minutes((minutes / every + 1) * every)
}

/// True once the slot after the last delivery has passed.
pub fn due(last: NaiveDateTime, now: NaiveDateTime, every: u32) -> bool {
    now >= next_slot(last, every)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(s: &str) -> NaiveDateTime {
        NaiveDateTime::parse_from_str(s, "%Y-%m-%d %H:%M:%S").unwrap()
    }

    #[test]
    fn hourly_lands_on_the_hour() {
        assert_eq!(next_slot(at("2026-11-28 09:59:59"), 60), at("2026-11-28 10:00:00"));
        assert_eq!(next_slot(at("2026-11-28 10:00:00"), 60), at("2026-11-28 11:00:00"));
        assert_eq!(next_slot(at("2026-11-28 10:20:30"), 60), at("2026-11-28 11:00:00"));
    }

    #[test]
    fn longer_intervals_keep_their_grid() {
        assert_eq!(next_slot(at("2026-11-28 10:31:00"), 90), at("2026-11-28 12:00:00"));
        assert_eq!(next_slot(at("2026-11-28 10:29:00"), 90), at("2026-11-28 10:30:00"));
        assert_eq!(next_slot(at("2026-11-28 23:30:00"), 120), at("2026-11-29 00:00:00"));
    }

    #[test]
    fn due_after_the_slot_passes_even_if_asleep() {
        let last = at("2026-11-28 10:00:00");
        assert!(!due(last, at("2026-11-28 10:59:59"), 60));
        assert!(due(last, at("2026-11-28 11:00:00"), 60));
        assert!(due(last, at("2026-11-28 14:37:00"), 60));
    }
}
