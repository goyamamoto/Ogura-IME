use ogura_candidates::*;
use ogura_protocol::{Candidate, Mode, Part, Style, View};

const WORK: Rect = Rect::new(0, 0, 800, 560);

#[test]
fn below_the_clause_from_its_left() {
    let clause = Rect::new(100, 200, 160, 220);
    assert_eq!(place(clause, 300, 40, WORK, 2), Rect::new(100, 222, 400, 262));
}

#[test]
fn above_the_clause_at_the_bottom_of_the_screen() {
    let clause = Rect::new(100, 530, 160, 550);
    // Below would end at 552 + 40 = 592 > 560
    assert_eq!(place(clause, 300, 40, WORK, 2), Rect::new(100, 488, 400, 528));
}

#[test]
fn exactly_fitting_below_stays_below() {
    let clause = Rect::new(0, 500, 10, 518);
    assert_eq!(place(clause, 100, 40, WORK, 2).top, 520);
}

#[test]
fn moved_left_at_the_right_edge_and_right_at_the_left_edge() {
    let right = Rect::new(700, 100, 720, 120);
    assert_eq!(place(right, 300, 40, WORK, 2), Rect::new(500, 122, 800, 162));
    let left = Rect::new(-50, 100, -10, 120);
    assert_eq!(place(left, 300, 40, WORK, 2).left, 0);
}

#[test]
fn a_work_area_not_at_the_origin() {
    // A second monitor to the left, its task bar at the top
    let work = Rect::new(-1920, 40, 0, 1080);
    let clause = Rect::new(-200, 1050, -150, 1070);
    assert_eq!(place(clause, 300, 60, work, 2), Rect::new(-300, 988, 0, 1048));
    let top = Rect::new(-1950, 30, -1900, 50);
    assert_eq!(place(top, 300, 60, work, 2), Rect::new(-1920, 52, -1620, 112));
}

#[test]
fn too_tall_for_either_side_stays_on_the_screen() {
    let work = Rect::new(0, 0, 800, 100);
    let clause = Rect::new(10, 40, 50, 60);
    let placed = place(clause, 200, 90, work, 2);
    assert!(placed.top >= 0 && placed.bottom <= 100, "{placed:?}");
    // Taller than the screen: from its top
    assert_eq!(place(clause, 200, 150, work, 2).top, 0);
}

#[test]
fn the_page_with_the_selected_candidate() {
    assert_eq!(page(20, Some(0), 9), Some(Page { start: 0, end: 9, highlighted: Some(0), total: 20 }));
    assert_eq!(page(20, Some(8), 9), Some(Page { start: 0, end: 9, highlighted: Some(8), total: 20 }));
    assert_eq!(page(20, Some(9), 9), Some(Page { start: 9, end: 18, highlighted: Some(0), total: 20 }));
    assert_eq!(page(20, Some(19), 9), Some(Page { start: 18, end: 20, highlighted: Some(1), total: 20 }));
    assert_eq!(page(9, Some(4), 9), Some(Page { start: 0, end: 9, highlighted: Some(4), total: 9 }));
}

#[test]
fn no_selection_shows_the_first_page_without_a_highlight() {
    assert_eq!(page(5, None, 9), Some(Page { start: 0, end: 5, highlighted: None, total: 5 }));
    // Out of range, as the Linux front ends take it
    assert_eq!(page(5, Some(7), 9), Some(Page { start: 0, end: 5, highlighted: None, total: 5 }));
    assert_eq!(page(5, Some(-1), 9).unwrap().highlighted, None);
}

#[test]
fn no_candidates_no_page_and_odd_page_sizes_are_bounded() {
    assert_eq!(page(0, Some(0), 9), None);
    assert_eq!(page(3, Some(2), 0).unwrap(), Page { start: 2, end: 3, highlighted: Some(0), total: 3 });
    assert_eq!(page(40, Some(0), 100).unwrap().end, LONGEST_PAGE);
}

fn view(count: usize, selected: Option<i64>, numbered: bool) -> View {
    View {
        preedit: vec![Part { text: "きょう".into(), style: Style::Focused }],
        cursor: 0,
        candidates: (0..count)
            .map(|index| Candidate { text: format!("c{index}"), note: (index == 1).then(|| "注".to_string()) })
            .collect(),
        selected,
        numbered,
        page_size: 9,
        mode: Mode::Japanese,
    }
}

#[test]
fn content_of_the_second_page_numbered_from_one() {
    let content = Content::of(&view(12, Some(10), true)).unwrap();
    assert_eq!(content.cells.len(), 3);
    assert_eq!(content.cells[0], Cell { label: Some("1".into()), text: "c9".into(), note: None });
    assert_eq!(content.cells[2].label.as_deref(), Some("3"));
    assert_eq!(content.page.highlighted, Some(1));
    assert_eq!((content.page.start, content.page.total), (9, 12));
    assert!(content.numbered());
}

#[test]
fn content_unnumbered_with_notes_and_one_page() {
    let content = Content::of(&view(3, None, false)).unwrap();
    assert!(content.cells.iter().all(|cell| cell.label.is_none()));
    assert_eq!(content.cells[1].note.as_deref(), Some("注"));
    assert!(!content.numbered());
    assert_eq!(Content::of(&view(0, None, true)), None);
}

fn part(text: &str, style: Style) -> Part {
    Part { text: text.into(), style }
}

#[test]
fn the_focused_clause_in_utf16_units() {
    let parts = [part("今日は", Style::Unfocused), part("𠮷野家", Style::Focused), part("に", Style::Unfocused)];
    // 𠮷 is two UTF-16 units
    assert_eq!(focused_clause(&parts), Some(Span { start: 3, length: 4 }));
    assert_eq!(focused_clause(&[part("きょう", Style::Plain)]), None);
    let spans = spans(&parts);
    assert_eq!(spans[2], (Span { start: 7, length: 1 }, Style::Unfocused));
}

#[test]
fn lengths_scaled_by_the_dots_per_inch() {
    assert_eq!(scale(10, 96), 10);
    assert_eq!(scale(10, 144), 15);
    assert_eq!(scale(5, 120), 6); // 6.25
    assert_eq!(scale(3, 144), 5); // 4.5 rounds up
    assert_eq!(scale(-3, 144), -5);
}
