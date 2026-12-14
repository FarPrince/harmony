// What ListenBrainz's statistics say beyond the top lists, for the Charts page's Insights view: when the user listens (the
// hours of the week), the genres by the hour, the era the music is from, how the favorite artists came and went, where the
// artists are from, and ListenBrainz's own Year in Music. Last.fm exposed none of these.
use super::charts::{Client, Span};
use super::listenbrainz::{int, LbError};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::HashMap;

const WEEKDAYS: [&str; 7] = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];
const MONTHS: [&str; 12] = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

/// The listens of each hour of each weekday (Monday first, seven rows of 24).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Week {
    pub cells: Vec<Vec<i64>>,
}

impl Week {
    pub fn total(&self) -> i64 {
        self.cells.iter().flatten().sum()
    }
    /// The listens of each weekday and of each hour of the day.
    pub fn weekdays(&self) -> Vec<i64> {
        self.cells.iter().map(|d| d.iter().sum()).collect()
    }
    pub fn hours(&self) -> Vec<i64> {
        (0..24).map(|h| self.cells.iter().map(|d| d.get(h).copied().unwrap_or(0)).sum()).collect()
    }
}

/// The index of the largest number (the first of equals); None when none is above zero.
pub fn peak(v: &[i64]) -> Option<usize> {
    let (mut best, mut at) = (0, None);
    for (i, &n) in v.iter().enumerate() {
        if n > best {
            best = n;
            at = Some(i);
        }
    }
    at
}

/// stats/user/{u}/daily-activity: {"Monday": [{hour, listen_count}, …], …}.
/// ListenBrainz cuts its hours in UTC, so the cells are moved by [shift] hours (the local offset) to be local ones.
pub fn parse_week(reply: &Value, shift: i64) -> Week {
    let days = &reply["payload"]["daily_activity"];
    let mut cells = vec![vec![0i64; 24]; WEEKDAYS.len()];
    for (d, name) in WEEKDAYS.iter().enumerate() {
        for h in days[*name].as_array().into_iter().flatten() {
            if let Some(i) = int(h.get("hour")).filter(|h| (0..24).contains(h)) {
                let at = (d as i64 * 24 + i + shift).rem_euclid(WEEKDAYS.len() as i64 * 24);
                cells[(at / 24) as usize][(at % 24) as usize] += int(h.get("listen_count")).unwrap_or(0);
            }
        }
    }
    Week { cells }
}

/// The local offset from UTC in whole hours, which is what moves ListenBrainz's UTC hours to local ones (a zone at a
/// half hour is off by the half).
pub fn local_shift() -> i64 {
    let t = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as libc::time_t).unwrap_or(0);
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe { libc::localtime_r(&t, &mut tm) };
    (tm.tm_gmtoff as f64 / 3600.0).round() as i64
}

/// A genre and the listens it had in each hour of the day.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct GenreHours {
    pub name: String,
    pub hours: Vec<i64>,
    pub total: i64,
}

/// stats/user/{u}/genre-activity: [{genre, hour, listen_count}, …]; the [limit] genres with the most listens.
/// The hours are moved by [shift] like [parse_week]'s.
pub fn parse_genre_hours(reply: &Value, limit: usize, shift: i64) -> Vec<GenreHours> {
    let mut by: HashMap<String, GenreHours> = HashMap::new();
    for g in reply["payload"]["genre_activity"].as_array().into_iter().flatten() {
        let (Some(name), Some(h)) = (g.get("genre").and_then(Value::as_str).filter(|n| !n.is_empty()), int(g.get("hour")).filter(|h| (0..24).contains(h))) else {
            continue;
        };
        let n = int(g.get("listen_count")).unwrap_or(0);
        let e = by.entry(name.to_string()).or_insert_with(|| GenreHours { name: name.to_string(), hours: vec![0; 24], total: 0 });
        e.hours[(h + shift).rem_euclid(24) as usize] += n;
        e.total += n;
    }
    let mut out: Vec<GenreHours> = by.into_values().filter(|g| g.total > 0).collect();
    out.sort_by(|a, b| b.total.cmp(&a.total).then_with(|| a.name.cmp(&b.name)));
    out.truncate(limit);
    out
}

/// The listens of the artists played most in each slice of the period (a weekday, a day, a month or a year).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Evolution {
    pub units: Vec<String>,
    /// [artist, its listens in every unit], the most listened first.
    pub series: Vec<(String, Vec<i64>)>,
}

/// Where a unit sits in time: a year or a day of the month by its number, a weekday or a month by its place in the week
/// or the year.
fn unit_order(u: &str) -> i64 {
    if let Ok(n) = u.trim().parse::<i64>() {
        return n;
    }
    if let Some(i) = WEEKDAYS.iter().position(|d| d.eq_ignore_ascii_case(u)) {
        return i as i64;
    }
    MONTHS.iter().position(|m| m.eq_ignore_ascii_case(u)).map_or(i64::MAX, |i| i as i64)
}

/// stats/user/{u}/artist-evolution-activity: [{artist_name, listen_count, time_unit}, …]; the [limit] artists with the
/// most listens over all units.
pub fn parse_evolution(reply: &Value, limit: usize) -> Evolution {
    let rows: Vec<(&str, &str, i64)> = reply["payload"]["artist_evolution_activity"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|r| Some((r.get("artist_name")?.as_str()?, r.get("time_unit")?.as_str()?, int(r.get("listen_count"))?)))
        .collect();
    let mut units: Vec<String> = rows.iter().map(|r| r.1.to_string()).collect();
    units.sort_by(|a, b| unit_order(a).cmp(&unit_order(b)).then_with(|| a.cmp(b)));
    units.dedup();
    let mut by: HashMap<&str, Vec<i64>> = HashMap::new();
    for (artist, unit, n) in &rows {
        if let Some(i) = units.iter().position(|u| u == unit) {
            by.entry(artist).or_insert_with(|| vec![0; units.len()])[i] += n;
        }
    }
    let mut series: Vec<(String, Vec<i64>)> = by.into_iter().map(|(a, v)| (a.to_string(), v)).collect();
    series.sort_by(|a, b| b.1.iter().sum::<i64>().cmp(&a.1.iter().sum::<i64>()).then_with(|| a.0.cmp(&b.0)));
    series.truncate(limit);
    Evolution { units, series }
}

/// stats/user/{u}/era-activity: [{year, listen_count}, …] (the year the music was released), oldest first.
pub fn parse_era(reply: &Value) -> Vec<(i64, i64)> {
    let mut out: Vec<(i64, i64)> = reply["payload"]["era_activity"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|e| Some((int(e.get("year"))?, int(e.get("listen_count"))?)))
        .filter(|(y, n)| *y > 0 && *n > 0)
        .collect();
    out.sort();
    out
}

/// A country the artists are from, with how many there are and the most listened of them.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Country {
    pub code: String,
    pub name: String,
    pub artists: i64,
    pub listens: i64,
    pub top: Vec<String>,
}

/// stats/user/{u}/artist-map: [{country (ISO 3166-1 alpha-3), artist_count, listen_count, artists}, …]; the [limit]
/// countries with the most listens.
pub fn parse_map(reply: &Value, limit: usize) -> Vec<Country> {
    let mut out: Vec<Country> = reply["payload"]["artist_map"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|c| {
            let code = c.get("country")?.as_str()?;
            let mut top: Vec<(i64, &str)> =
                c["artists"].as_array().into_iter().flatten().filter_map(|a| Some((int(a.get("listen_count"))?, a.get("artist_name")?.as_str()?))).collect();
            top.sort_by(|a, b| b.0.cmp(&a.0));
            Some(Country {
                code: code.into(),
                name: country_name(code).unwrap_or(code).into(),
                artists: int(c.get("artist_count")).unwrap_or(0),
                listens: int(c.get("listen_count")).unwrap_or(0),
                top: top.into_iter().take(3).map(|t| t.1.to_string()).collect(),
            })
        })
        .collect();
    out.sort_by(|a, b| b.listens.cmp(&a.listens).then_with(|| a.name.cmp(&b.name)));
    out.truncate(limit);
    out
}

/// ISO 3166-1 alpha-3 → name, for the countries MusicBrainz artists are mostly from; any other shows its code.
pub fn country_name(code: &str) -> Option<&'static str> {
    Some(match code {
        "USA" => "United States", "GBR" => "United Kingdom", "CAN" => "Canada", "DEU" => "Germany", "FRA" => "France",
        "SWE" => "Sweden", "NOR" => "Norway", "FIN" => "Finland", "DNK" => "Denmark", "ISL" => "Iceland",
        "NLD" => "Netherlands", "BEL" => "Belgium", "ITA" => "Italy", "ESP" => "Spain", "PRT" => "Portugal",
        "IRL" => "Ireland", "AUT" => "Austria", "CHE" => "Switzerland", "POL" => "Poland", "CZE" => "Czechia",
        "HUN" => "Hungary", "ROU" => "Romania", "BGR" => "Bulgaria", "GRC" => "Greece", "TUR" => "Türkiye",
        "RUS" => "Russia", "UKR" => "Ukraine", "BLR" => "Belarus", "EST" => "Estonia", "LVA" => "Latvia",
        "LTU" => "Lithuania", "SRB" => "Serbia", "HRV" => "Croatia", "SVN" => "Slovenia", "SVK" => "Slovakia",
        "BIH" => "Bosnia and Herzegovina", "MKD" => "North Macedonia", "ALB" => "Albania", "AUS" => "Australia",
        "NZL" => "New Zealand", "JPN" => "Japan", "KOR" => "South Korea", "PRK" => "North Korea", "CHN" => "China",
        "TWN" => "Taiwan", "HKG" => "Hong Kong", "IND" => "India", "PAK" => "Pakistan", "BGD" => "Bangladesh",
        "LKA" => "Sri Lanka", "NPL" => "Nepal", "IDN" => "Indonesia", "MYS" => "Malaysia", "SGP" => "Singapore",
        "THA" => "Thailand", "VNM" => "Vietnam", "PHL" => "Philippines", "ISR" => "Israel", "LBN" => "Lebanon",
        "IRN" => "Iran", "IRQ" => "Iraq", "SAU" => "Saudi Arabia", "ARE" => "United Arab Emirates", "EGY" => "Egypt",
        "MAR" => "Morocco", "DZA" => "Algeria", "TUN" => "Tunisia", "NGA" => "Nigeria", "GHA" => "Ghana",
        "SEN" => "Senegal", "MLI" => "Mali", "ETH" => "Ethiopia", "KEN" => "Kenya", "ZAF" => "South Africa",
        "COD" => "DR Congo", "MEX" => "Mexico", "BRA" => "Brazil", "ARG" => "Argentina", "CHL" => "Chile",
        "COL" => "Colombia", "PER" => "Peru", "VEN" => "Venezuela", "URY" => "Uruguay", "CUB" => "Cuba",
        "JAM" => "Jamaica", "PRI" => "Puerto Rico", "DOM" => "Dominican Republic", "TTO" => "Trinidad and Tobago",
        "LUX" => "Luxembourg", "MLT" => "Malta", "CYP" => "Cyprus", "GEO" => "Georgia", "ARM" => "Armenia",
        "AZE" => "Azerbaijan", "KAZ" => "Kazakhstan", "MNG" => "Mongolia", "XWW" => "Worldwide", "XEU" => "Europe",
        _ => return None,
    })
}

/// ListenBrainz's own Year in Music of one year (stats/user/{u}/year-in-music/{year}), what of it the view shows.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct YearInMusic {
    pub year: i64,
    pub listens: i64,
    /// Seconds of listening.
    pub seconds: f64,
    pub artists: i64,
    pub new_artists: i64,
    pub recordings: i64,
    pub albums: i64,
    pub weekday: String,
    /// [name, listens] of the top artists, then the top albums as [name, artist, listens] and the top genres.
    pub top_artists: Vec<(String, i64)>,
    pub top_albums: Vec<(String, String, i64)>,
    pub top_genres: Vec<(String, f64)>,
}

pub fn parse_year(year: i64, reply: &Value) -> Option<YearInMusic> {
    let d = &reply["payload"]["data"];
    if d.as_object().map_or(true, |m| m.is_empty()) {
        return None;
    }
    let text = |v: &Value, k: &str| v.get(k).and_then(Value::as_str).unwrap_or_default().to_string();
    Some(YearInMusic {
        year,
        listens: int(d.get("total_listen_count")).unwrap_or(0),
        seconds: d.get("total_listening_time").and_then(Value::as_f64).unwrap_or(0.0),
        artists: int(d.get("total_artists_count")).unwrap_or(0),
        new_artists: int(d.get("total_new_artists_discovered")).unwrap_or(0),
        recordings: int(d.get("total_recordings_count")).unwrap_or(0),
        albums: int(d.get("total_release_groups_count")).unwrap_or(0),
        weekday: text(d, "day_of_week"),
        top_artists: d["top_artists"].as_array().into_iter().flatten().take(5).map(|a| (text(a, "artist_name"), int(a.get("listen_count")).unwrap_or(0))).collect(),
        top_albums: d["top_release_groups"]
            .as_array()
            .into_iter()
            .flatten()
            .take(5)
            .map(|a| (text(a, "release_group_name"), text(a, "artist_name"), int(a.get("listen_count")).unwrap_or(0)))
            .collect(),
        top_genres: d["top_genres"].as_array().into_iter().flatten().take(6).map(|g| (text(g, "genre"), g.get("genre_count_percent").and_then(Value::as_f64).unwrap_or(0.0))).collect(),
    })
}

impl Client {
    /// When the user listens, in the span.
    pub fn week(&self, span: &Span) -> Result<Week, LbError> {
        Ok(parse_week(&self.stats("daily-activity", span.range(), &[])?, local_shift()))
    }
    /// The genres by the hour of the day.
    pub fn genre_hours(&self, span: &Span) -> Result<Vec<GenreHours>, LbError> {
        Ok(parse_genre_hours(&self.stats("genre-activity", span.range(), &[])?, 8, local_shift()))
    }
    pub fn evolution(&self, span: &Span) -> Result<Evolution, LbError> {
        Ok(parse_evolution(&self.stats("artist-evolution-activity", span.range(), &[])?, 8))
    }
    pub fn era(&self, span: &Span) -> Result<Vec<(i64, i64)>, LbError> {
        Ok(parse_era(&self.stats("era-activity", span.range(), &[])?))
    }
    pub fn artist_map(&self, span: &Span) -> Result<Vec<Country>, LbError> {
        Ok(parse_map(&self.stats("artist-map", span.range(), &[])?, 12))
    }
    /// ListenBrainz's Year in Music for [year]; an error when it has made none (it makes them around the new year).
    pub fn year_in_music(&self, year: i64) -> Result<YearInMusic, LbError> {
        let j = self.conn.get_for(&format!("stats/user/{}/year-in-music/{year}", super::listenbrainz::segment(&self.user)), &[], 30)?;
        parse_year(year, &j).ok_or_else(|| LbError::new(204, format!("ListenBrainz has not made a Year in Music for {year}.")))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn utc_hours_move_to_local_ones_across_midnight_and_the_week() {
        let r = json!({"payload": {"daily_activity": {"Sunday": [{"hour": 22, "listen_count": 4}], "Monday": [{"hour": 1, "listen_count": 2}]}}});
        // Sunday 22:00 UTC is Monday 01:00 three hours east; Monday 01:00 UTC is Monday 04:00
        let w = parse_week(&r, 3);
        assert_eq!((w.cells[0][1], w.cells[0][4], w.cells[6][22], w.total()), (4, 2, 0, 6));
        // and Monday 01:00 UTC is Sunday 22:00 three hours west
        assert_eq!(parse_week(&r, -3).cells[6][22], 2);
    }

    #[test]
    fn the_week_is_seven_rows_of_hours() {
        let r = json!({"payload": {"daily_activity": {
            "Friday": [{"hour": 21, "listen_count": 5}, {"hour": 22, "listen_count": 1}],
            "Monday": [{"hour": 9, "listen_count": 2}, {"hour": 24, "listen_count": 99}]}}});
        let w = parse_week(&r, 0);
        assert_eq!((w.cells.len(), w.cells[0].len(), w.total()), (7, 24, 8));
        assert_eq!((peak(&w.weekdays()), peak(&w.hours())), (Some(4), Some(21)));
        assert_eq!(peak(&[0, 0]), None);
        assert_eq!(parse_week(&json!({}), 0).total(), 0);
    }

    #[test]
    fn genres_by_hour_keep_the_top_few() {
        let r = json!({"payload": {"genre_activity": [
            {"genre": "ambient", "hour": 3, "listen_count": 20}, {"genre": "rock", "hour": 3, "listen_count": 5},
            {"genre": "rock", "hour": 15, "listen_count": 30}, {"genre": "bad", "hour": 30, "listen_count": 99}]}});
        let g = parse_genre_hours(&r, 2, 0);
        assert_eq!(g.iter().map(|g| (g.name.as_str(), g.total)).collect::<Vec<_>>(), vec![("rock", 35), ("ambient", 20)]);
        assert_eq!((g[0].hours[3], g[0].hours[15], g[0].hours.len()), (5, 30, 24));
    }

    #[test]
    fn artists_over_time_are_ordered_by_the_calendar_not_the_alphabet() {
        let r = json!({"payload": {"artist_evolution_activity": [
            {"artist_name": "A", "time_unit": "March", "listen_count": 4}, {"artist_name": "A", "time_unit": "January", "listen_count": 1},
            {"artist_name": "B", "time_unit": "March", "listen_count": 9}, {"artist_name": "C", "time_unit": "June", "listen_count": 1}]}});
        let e = parse_evolution(&r, 2);
        assert_eq!(e.units, vec!["January", "March", "June"]);
        assert_eq!(e.series, vec![("B".to_string(), vec![0, 9, 0]), ("A".to_string(), vec![1, 4, 0])]);
        let y = parse_evolution(&json!({"payload": {"artist_evolution_activity": [
            {"artist_name": "A", "time_unit": "2026", "listen_count": 1}, {"artist_name": "A", "time_unit": "999", "listen_count": 1}]}}), 5);
        assert_eq!(y.units, vec!["999", "2026"]);
        assert_eq!(unit_order("Sunday"), 6);
    }

    #[test]
    fn era_and_map_are_read() {
        let e = parse_era(&json!({"payload": {"era_activity": [{"year": 1999, "listen_count": 3}, {"year": 1971, "listen_count": 8}, {"year": 1980, "listen_count": 0}]}}));
        assert_eq!(e, vec![(1971, 8), (1999, 3)]);
        let m = parse_map(
            &json!({"payload": {"artist_map": [
                {"country": "GBR", "artist_count": 13, "listen_count": 2373, "artists": [{"artist_name": "Low", "listen_count": 1}, {"artist_name": "High", "listen_count": 50}]},
                {"country": "ZZZ", "artist_count": 1, "listen_count": 9000, "artists": []}]}}),
            5,
        );
        assert_eq!((m[0].name.as_str(), m[1].name.as_str(), m[1].artists), ("ZZZ", "United Kingdom", 13));
        assert_eq!(m[1].top, vec!["High", "Low"]);
    }

    #[test]
    fn the_year_in_music_is_read_or_missing() {
        let r = json!({"payload": {"data": {"total_listen_count": 19919, "total_listening_time": 5606442.6, "total_artists_count": 1434,
            "total_new_artists_discovered": 227, "day_of_week": "Thursday",
            "top_artists": [{"artist_name": "Carbon Based Lifeforms", "listen_count": 1569}],
            "top_release_groups": [{"release_group_name": "Cell", "artist_name": "Cell", "listen_count": 12}],
            "top_genres": [{"genre": "electronic", "genre_count_percent": 8.9}]}}});
        let y = parse_year(2025, &r).unwrap();
        assert_eq!((y.listens, y.new_artists, y.weekday.as_str(), y.top_artists[0].1), (19919, 227, "Thursday", 1569));
        assert_eq!((y.top_albums[0].0.as_str(), y.top_genres[0].0.as_str()), ("Cell", "electronic"));
        assert!(parse_year(2025, &json!({"payload": {}})).is_none());
        assert!(parse_year(2025, &json!({"payload": {"data": {}, "year": 2025}})).is_none());
    }
}
