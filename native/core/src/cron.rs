//! Schedules with five fields (minute, hour, day of month, month, weekday), as cron has them. It follows `plugins/Automations/AutomationCron.ahk`.
//! A time is the number of seconds from 1970-01-01 00:00 on the clock of the user, so there is no time zone here.

const DAY: i64 = 86_400;
const DAY_MINUTES: i64 = 1440;
/// The search for the next time ends after a leap year.
const SEARCH_MINUTES: i64 = 527_040;

/// The days from 1970-01-01 to this date of the Gregorian calendar.
pub fn days_of(year: i64, month: i64, day: i64) -> i64 {
    // The year starts in March here, so a leap day is the last day of a year.
    let year = if month <= 2 { year - 1 } else { year };
    let era = year.div_euclid(400);
    let year_of_era = year - era * 400;
    let day_of_year = (153 * ((month + 9) % 12) + 2) / 5 + day - 1;
    era * 146_097 + year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year - 719_468
}

/// The year, the month and the day of this number of days from 1970-01-01.
pub fn date_of(days: i64) -> (i64, i64, i64) {
    let days = days + 719_468;
    let era = days.div_euclid(146_097);
    let day_of_era = days - era * 146_097;
    let year_of_era = (day_of_era - day_of_era / 1460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let shifted_month = (5 * day_of_year + 2) / 153;
    let month = if shifted_month < 10 { shifted_month + 3 } else { shifted_month - 9 };
    (year_of_era + era * 400 + i64::from(month <= 2), month, day_of_year - (153 * shifted_month + 2) / 5 + 1)
}

/// The time of a date and a clock.
pub fn time_of(date: (i64, i64, i64), hour: i64, minute: i64, second: i64) -> i64 {
    days_of(date.0, date.1, date.2) * DAY + hour * 3600 + minute * 60 + second
}

/// The time as `2026-12-31 23:59:59`.
pub fn time_text(time: i64) -> String {
    let (year, month, day) = date_of(time.div_euclid(DAY));
    let second = time.rem_euclid(DAY);
    format!("{year:04}-{month:02}-{day:02} {:02}:{:02}:{:02}", second / 3600, second / 60 % 60, second % 60)
}

/// The time as `20261231235959`, the form that the page for automations reads.
pub fn time_digits(time: i64) -> String {
    time_text(time).chars().filter(char::is_ascii_digit).collect()
}

/// The last second of a day that is written as `2026-12-31`. None for another text or for a day that does not exist.
pub fn end_of_day(text: &str) -> Option<i64> {
    let is_date = text.len() == 10 && text.bytes().enumerate().all(|(place, byte)| if place == 4 || place == 7 { byte == b'-' } else { byte.is_ascii_digit() });
    if !is_date {
        return None;
    }
    let date = (text[..4].parse().ok()?, text[5..7].parse().ok()?, text[8..].parse().ok()?);
    let days = days_of(date.0, date.1, date.2);
    (date_of(days) == date).then_some(days * DAY + DAY - 1)
}

/// The values of one field as bits.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Field {
    values: u64,
    /// The field is not `*`.
    is_restricted: bool,
}

impl Field {
    fn has(self, value: i64) -> bool {
        self.values & (1 << value) != 0
    }

    fn parse(text: &str, first: u32, last: u32, name: &str) -> Result<Field, String> {
        let mut values = 0;
        for item in text.split(',') {
            let (base, step) = match item.split_once('/') {
                Some((base, step)) => (base, Some(step.parse::<u32>().ok().filter(|step| *step > 0).ok_or_else(|| format!("Invalid cron {name} step: {item}"))?)),
                None => (item, None),
            };
            let (start, end) = if base == "*" {
                (first, last)
            } else if let Some((start, end)) = base.split_once('-') {
                let number = |text: &str| text.parse::<u32>().map_err(|_| format!("Invalid cron {name} range: {item}"));
                (number(start)?, number(end)?)
            } else {
                let start = base.parse::<u32>().map_err(|_| format!("Invalid cron {name} value: {item}"))?;
                (start, if step.is_some() { last } else { start })
            };
            if start < first || end > last || start > end {
                return Err(format!("Cron {name} value is outside {first}-{last}: {item}"));
            }
            values |= (start..=end).step_by(step.unwrap_or(1) as usize).fold(0, |bits, value| bits | 1u64 << value);
        }
        Ok(Field { values, is_restricted: text != "*" })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Schedule {
    minute: Field,
    hour: Field,
    day: Field,
    month: Field,
    weekday: Field,
}

impl Schedule {
    pub fn parse(text: &str) -> Result<Schedule, String> {
        let fields: Vec<&str> = text.split([' ', '\t']).filter(|field| !field.is_empty()).collect();
        let [minute, hour, day, month, weekday] = fields[..] else { return Err("Cron schedule must contain five fields".to_string()) };
        let mut weekday = Field::parse(weekday, 0, 7, "weekday")?;
        // Sunday is 0 and also 7.
        if weekday.has(7) {
            weekday.values |= 1;
        }
        Ok(Schedule { minute: Field::parse(minute, 0, 59, "minute")?, hour: Field::parse(hour, 0, 23, "hour")?, day: Field::parse(day, 1, 31, "day of month")?, month: Field::parse(month, 1, 12, "month")?, weekday })
    }

    fn has_day(&self, days: i64) -> bool {
        let (_, month, day) = date_of(days);
        // 1970-01-01 was a Thursday.
        let (is_day, is_weekday) = (self.day.has(day), self.weekday.has((days + 4).rem_euclid(7)));
        // With both fields given one of them is enough, as in cron.
        self.month.has(month) && if self.day.is_restricted && self.weekday.is_restricted { is_day || is_weekday } else { is_day && is_weekday }
    }

    fn has_minute(&self, minute_of_day: i64) -> bool {
        self.hour.has(minute_of_day / 60) && self.minute.has(minute_of_day % 60)
    }

    /// True when the schedule runs in the minute of this time.
    pub fn matches(&self, time: i64) -> bool {
        let minute = time.div_euclid(60);
        self.has_minute(minute.rem_euclid(DAY_MINUTES)) && self.has_day(minute.div_euclid(DAY_MINUTES))
    }

    /// The newest run before the minute of `time` and not before `earliest`.
    pub fn latest_before(&self, time: i64, earliest: i64) -> Option<i64> {
        (1..).map(|back| (time.div_euclid(60) - back) * 60).take_while(|start| *start >= earliest).find(|start| self.matches(*start))
    }

    /// The first run after the minute of `time`. None when there is none in the next 366 days.
    pub fn next_after(&self, time: i64) -> Option<i64> {
        let first = time.div_euclid(60) + 1;
        let mut minute = first;
        while minute < first + SEARCH_MINUTES {
            let day = minute.div_euclid(DAY_MINUTES);
            if !self.has_day(day) {
                minute = (day + 1) * DAY_MINUTES;
            } else if self.has_minute(minute.rem_euclid(DAY_MINUTES)) {
                return Some(minute * 60);
            } else {
                minute += 1;
            }
        }
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(year: i64, month: i64, day: i64, hour: i64, minute: i64) -> i64 {
        time_of((year, month, day), hour, minute, 0)
    }

    #[test]
    fn dates_and_days_are_the_same_in_both_directions() {
        assert_eq!((days_of(1970, 1, 1), days_of(2000, 3, 1), days_of(2026, 12, 27)), (0, 11_017, 20_814));
        assert!((-800_000..800_000).step_by(97).all(|days| {
            let (year, month, day) = date_of(days);
            days_of(year, month, day) == days
        }));
        assert_eq!(end_of_day("2028-02-29"), Some(at(2028, 3, 1, 0, 0) - 1));
        assert_eq!([end_of_day("2026-02-29"), end_of_day("2026-13-01"), end_of_day("2026-1-01"), end_of_day("tomorrow!!")], [None; 4]);
    }

    #[test]
    fn two_restricted_day_fields_need_only_one() {
        let schedule = Schedule::parse("0 10 1 * 3").unwrap();
        assert!(schedule.matches(at(2026, 11, 4, 10, 0)), "a Wednesday");
        assert!(schedule.matches(at(2026, 12, 1, 10, 0)), "day one");
        assert!(!schedule.matches(at(2026, 11, 5, 10, 0)));
        // 2026-12-27 is a Sunday.
        assert!(Schedule::parse("* * * * 7").unwrap().matches(at(2026, 12, 27, 3, 4)) && Schedule::parse("* * * * 0").unwrap().matches(at(2026, 12, 27, 3, 4)));
    }

    #[test]
    fn fields_have_lists_ranges_and_steps() {
        let schedule = Schedule::parse(" 0,40-50/5\t 9   * * 1-5  ").unwrap();
        let runs: Vec<i64> = (0..60).filter(|minute| schedule.matches(at(2026, 11, 4, 9, *minute))).collect();
        assert_eq!(runs, [0, 40, 45, 50]);
        assert!(Schedule::parse("20/20 * * * *").unwrap().matches(at(2026, 11, 4, 9, 40)));
        let problem = |text: &str| Schedule::parse(text).unwrap_err();
        assert_eq!(problem("0 9 * * * extra"), "Cron schedule must contain five fields");
        assert_eq!(problem("*/0 * * * *"), "Invalid cron minute step: */0");
        assert_eq!(problem("* 1-x * * *"), "Invalid cron hour range: 1-x");
        assert_eq!(problem("* * 0 * *"), "Cron day of month value is outside 1-31: 0");
        assert_eq!(problem("* * * 5-2 *"), "Cron month value is outside 1-12: 5-2");
        assert_eq!(problem("* * * * 1,"), "Invalid cron weekday value: ");
    }

    #[test]
    fn the_runs_before_and_after_a_time_are_found() {
        let schedule = Schedule::parse("30 6 * * *").unwrap();
        let now = at(2026, 12, 27, 6, 30) + 20;
        assert_eq!(schedule.next_after(now), Some(at(2026, 12, 28, 6, 30)));
        assert_eq!(schedule.latest_before(now, now - DAY), None);
        assert_eq!(schedule.latest_before(now + 60, now - DAY), Some(at(2026, 12, 27, 6, 30)));
        assert_eq!(Schedule::parse("0 0 1 1 *").unwrap().next_after(now), Some(at(2027, 1, 1, 0, 0)));
        assert_eq!(Schedule::parse("0 0 30 2 *").unwrap().next_after(now), None);
    }
}
