//! Events of one day placed side by side where they overlap: each takes the first free column of
//! its cluster, and a cluster's events share the width (port of DayLayout.swift).

use super::Span;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Place {
    pub column: usize,
    pub of: usize,
}

/// One place per span, in the order given.
pub fn columns(spans: &[Span]) -> Vec<Place> {
    let mut out = vec![Place { column: 0, of: 1 }; spans.len()];
    let mut cluster: Vec<(usize, usize)> = vec![];
    let mut cluster_end = None;
    let flush = |cluster: &mut Vec<(usize, usize)>, out: &mut Vec<Place>| {
        let of = cluster.iter().map(|c| c.1).max().unwrap_or(0) + 1;
        for &(i, column) in cluster.iter() {
            out[i] = Place { column, of };
        }
        cluster.clear();
    };
    let mut order: Vec<usize> = (0..spans.len()).collect();
    order.sort_by_key(|&i| spans[i].start);
    for i in order {
        let s = &spans[i];
        if cluster_end.is_none_or(|end| s.start >= end) {
            flush(&mut cluster, &mut out);
        }
        let mut column = 0;
        while cluster.iter().any(|&(j, c)| c == column && spans[j].end > s.start) {
            column += 1;
        }
        cluster.push((i, column));
        cluster_end = Some(cluster_end.map_or(s.end, |e: chrono::DateTime<chrono::Utc>| e.max(s.end)));
    }
    flush(&mut cluster, &mut out);
    out
}

#[cfg(test)]
mod tests {
    use chrono::{DateTime, Utc};

    use super::*;

    // DayLayoutTests.swift
    fn at(h: f64) -> DateTime<Utc> {
        DateTime::from_timestamp((h * 3600.0) as i64, 0).unwrap()
    }
    fn place(column: usize, of: usize) -> Place {
        Place { column, of }
    }

    #[test]
    fn overlaps_share_alones_dont() {
        let spans = [at(9.0)..at(10.0), at(9.5)..at(11.0), at(10.0)..at(10.5), at(12.0)..at(13.0)];
        // 9–10 and 9:30–11 overlap; 10–10:30 reuses the first column; 12–13 is alone.
        assert_eq!(columns(&spans), [place(0, 2), place(1, 2), place(0, 2), place(0, 1)]);
    }

    #[test]
    fn back_to_back_is_not_overlap() {
        assert_eq!(columns(&[at(9.0)..at(10.0), at(10.0)..at(11.0)]), [place(0, 1), place(0, 1)]);
        assert!(columns(&[]).is_empty());
    }
}
