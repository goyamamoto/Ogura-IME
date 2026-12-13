//! What Ogura's candidate window shows and where it goes, as pure functions (the window itself is in `ogura-tsf`).
//!
//! The server decides the candidates, their order, which one is selected, whether they are numbered and how many a page
//! has (`View`); the window shows the page with the selected candidate, as the Linux front ends' lookup table does
//! (`Linux/ibus/src/engine.cpp`, showCandidates).
//!
//! The window is a list, one candidate a row, after the Mac's candidate window for horizontal text: its sizes and
//! colours are in `look`, the rows, the selection, the separators and the scroll indicator in `list`, and the rounded
//! shapes as pixels in `raster`.

pub mod list;
pub mod look;
pub mod raster;

use ogura_protocol::{Part, Style, View};

/// A rectangle on the screen, in pixels: left and top inside, right and bottom outside (as Win32's RECT)
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Rect {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

impl Rect {
    pub const fn new(left: i32, top: i32, right: i32, bottom: i32) -> Self {
        Self { left, top, right, bottom }
    }

    pub const fn width(&self) -> i32 {
        self.right - self.left
    }

    pub const fn height(&self) -> i32 {
        self.bottom - self.top
    }
}

/// Where a window of `width` × `height` goes for text at `anchor`: below it, `gap` apart, starting at its left; above it
/// when there is no room below in `work` (the monitor's work area); inside `work` in any case, as far as it fits
pub fn place(anchor: Rect, width: i32, height: i32, work: Rect, gap: i32) -> Rect {
    let below = anchor.bottom + gap;
    let above = anchor.top - gap - height;
    let top = if below + height <= work.bottom {
        below
    } else if above >= work.top {
        above
    } else {
        // Fits neither way: the side with more room, kept on the screen
        let room_below = work.bottom - below;
        let room_above = anchor.top - gap - work.top;
        let top = if room_below >= room_above { below } else { above };
        top.min(work.bottom - height).max(work.top)
    };
    let left = anchor.left.min(work.right - width).max(work.left);
    Rect::new(left, top, left + width, top + height)
}

/// The page of candidates shown
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Page {
    /// The candidates shown: `start..end` of all of them
    pub start: usize,
    pub end: usize,
    /// The selected candidate among those shown (its index from `start`), when one is selected
    pub highlighted: Option<usize>,
    /// How many candidates there are on all the pages
    pub total: usize,
}

/// No page has more candidates (the Linux front ends' limit)
pub const LONGEST_PAGE: usize = 16;

/// The page with the selected candidate (the first page when none is). None when there are no candidates
pub fn page(total: usize, selected: Option<i64>, page_size: i64) -> Option<Page> {
    if total == 0 {
        return None;
    }
    let size = usize::try_from(page_size).unwrap_or(1).clamp(1, LONGEST_PAGE);
    let selected = selected.and_then(|row| usize::try_from(row).ok()).filter(|&row| row < total);
    let start = selected.unwrap_or(0) / size * size;
    let end = (start + size).min(total);
    Some(Page { start, end, highlighted: selected.map(|row| row - start), total })
}

/// One candidate as the window shows it
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Cell {
    /// Its number on the page, when the candidates are numbered (the digit key that picks it)
    pub label: Option<String>,
    pub text: String,
    pub note: Option<String>,
}

/// What the window shows for a view
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Content {
    pub cells: Vec<Cell>,
    pub page: Page,
}

impl Content {
    /// None when the view has no candidates: the window is hidden
    pub fn of(view: &View) -> Option<Self> {
        let page = page(view.candidates.len(), view.selected, view.page_size)?;
        let cells = view.candidates[page.start..page.end]
            .iter()
            .enumerate()
            .map(|(index, candidate)| Cell {
                label: view.numbered.then(|| (index + 1).to_string()),
                text: candidate.text.clone(),
                note: candidate.note.clone().filter(|note| !note.is_empty()),
            })
            .collect();
        Some(Self { cells, page })
    }

    /// Whether the candidates are numbered (the digit keys pick them)
    pub fn numbered(&self) -> bool {
        self.cells.iter().any(|cell| cell.label.is_some())
    }
}

/// A piece of the text being typed, in UTF-16 code units from its start (as TSF counts)
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Span {
    pub start: usize,
    pub length: usize,
}

/// The clause being converted, when one is
pub fn focused_clause(parts: &[Part]) -> Option<Span> {
    let mut start = 0;
    for part in parts {
        let length = part.text.encode_utf16().count();
        if part.style == Style::Focused {
            return Some(Span { start, length });
        }
        start += length;
    }
    None
}

/// Each part of the text being typed with where it is, in UTF-16 code units
pub fn spans(parts: &[Part]) -> Vec<(Span, Style)> {
    let mut start = 0;
    parts
        .iter()
        .map(|part| {
            let length = part.text.encode_utf16().count();
            let span = Span { start, length };
            start += length;
            (span, part.style)
        })
        .collect()
}

/// A length at 96 dots per inch, at `dpi`, rounded as Windows' MulDiv rounds
pub fn scale(length: i32, dpi: u32) -> i32 {
    let scaled = i64::from(length) * i64::from(dpi);
    let half = 48 * scaled.signum();
    ((scaled + half) / 96) as i32
}
