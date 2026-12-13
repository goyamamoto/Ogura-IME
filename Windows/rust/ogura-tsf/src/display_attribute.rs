//! How the text being typed looks: a plain solid underline in the app's own colours, and for the clause being converted
//! a bold underline on a light background (the colours of the Linux front ends' focused clause).
//!
//! Adapted from azooKey-Windows crates/client/src/tsf/display_attribute.rs (MIT, Copyright (c) 2026 fkunn1326).

use std::cell::Cell;

use windows::core::{implement, Result, BSTR, GUID};
use windows::Win32::Foundation::{COLORREF, E_INVALIDARG, FALSE, S_FALSE, TRUE};
use windows::Win32::UI::TextServices::{
    IEnumTfDisplayAttributeInfo, IEnumTfDisplayAttributeInfo_Impl, ITfDisplayAttributeInfo, ITfDisplayAttributeInfo_Impl,
    TF_ATTR_INPUT, TF_ATTR_TARGET_CONVERTED, TF_CT_COLORREF, TF_CT_NONE, TF_DA_COLOR, TF_DA_COLOR_0, TF_DISPLAYATTRIBUTE,
    TF_LS_SOLID,
};

use crate::globals::{ObjectCount, GUID_DISPLAY_ATTRIBUTE_FOCUSED, GUID_DISPLAY_ATTRIBUTE_INPUT};

const NO_COLOR: TF_DA_COLOR = TF_DA_COLOR { r#type: TF_CT_NONE, Anonymous: TF_DA_COLOR_0 { nIndex: 0 } };

const fn color(rgb: u32) -> TF_DA_COLOR {
    // COLORREF is 0x00BBGGRR
    let bgr = ((rgb & 0xFF) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 0xFF);
    TF_DA_COLOR { r#type: TF_CT_COLORREF, Anonymous: TF_DA_COLOR_0 { cr: COLORREF(bgr) } }
}

/// The text being typed: underlined, nothing else changed
pub const INPUT: TF_DISPLAYATTRIBUTE = TF_DISPLAYATTRIBUTE {
    crText: NO_COLOR,
    crBk: NO_COLOR,
    lsStyle: TF_LS_SOLID,
    fBoldLine: FALSE,
    crLine: NO_COLOR,
    bAttr: TF_ATTR_INPUT,
};

/// The clause being converted
pub const FOCUSED: TF_DISPLAYATTRIBUTE = TF_DISPLAYATTRIBUTE {
    crText: color(0x000000),
    crBk: color(0xD1EAFF),
    lsStyle: TF_LS_SOLID,
    fBoldLine: TRUE,
    crLine: NO_COLOR,
    bAttr: TF_ATTR_TARGET_CONVERTED,
};

/// The attributes, in the order the enumeration gives them
const ALL: [(GUID, TF_DISPLAYATTRIBUTE, &str); 2] =
    [(GUID_DISPLAY_ATTRIBUTE_INPUT, INPUT, "Ogura input"), (GUID_DISPLAY_ATTRIBUTE_FOCUSED, FOCUSED, "Ogura focused clause")];

pub fn info(guid: &GUID) -> Option<ITfDisplayAttributeInfo> {
    ALL.iter().position(|(known, _, _)| known == guid).map(|index| DisplayAttributeInfo::new(index).into())
}

pub fn enumeration() -> IEnumTfDisplayAttributeInfo {
    EnumDisplayAttributeInfo { next: Cell::new(0), _count: ObjectCount::new() }.into()
}

#[implement(ITfDisplayAttributeInfo)]
struct DisplayAttributeInfo {
    index: usize,
    attribute: Cell<TF_DISPLAYATTRIBUTE>,
    _count: ObjectCount,
}

impl DisplayAttributeInfo {
    fn new(index: usize) -> Self {
        Self { index, attribute: Cell::new(ALL[index].1), _count: ObjectCount::new() }
    }
}

impl ITfDisplayAttributeInfo_Impl for DisplayAttributeInfo_Impl {
    fn GetGUID(&self) -> Result<GUID> {
        Ok(ALL[self.index].0)
    }

    fn GetDescription(&self) -> Result<BSTR> {
        Ok(BSTR::from(ALL[self.index].2))
    }

    fn GetAttributeInfo(&self, attribute: *mut TF_DISPLAYATTRIBUTE) -> Result<()> {
        if attribute.is_null() {
            return Err(E_INVALIDARG.into());
        }
        unsafe { *attribute = self.attribute.get() };
        Ok(())
    }

    fn SetAttributeInfo(&self, attribute: *const TF_DISPLAYATTRIBUTE) -> Result<()> {
        if attribute.is_null() {
            return Err(E_INVALIDARG.into());
        }
        self.attribute.set(unsafe { *attribute });
        Ok(())
    }

    fn Reset(&self) -> Result<()> {
        self.attribute.set(ALL[self.index].1);
        Ok(())
    }
}

/// The attributes, as an enumeration
#[implement(IEnumTfDisplayAttributeInfo)]
struct EnumDisplayAttributeInfo {
    next: Cell<usize>,
    _count: ObjectCount,
}

impl IEnumTfDisplayAttributeInfo_Impl for EnumDisplayAttributeInfo_Impl {
    fn Clone(&self) -> Result<IEnumTfDisplayAttributeInfo> {
        Ok(EnumDisplayAttributeInfo { next: Cell::new(self.next.get()), _count: ObjectCount::new() }.into())
    }

    fn Next(&self, count: u32, infos: *mut Option<ITfDisplayAttributeInfo>, fetched: *mut u32) -> Result<()> {
        let mut taken = 0u32;
        if !infos.is_null() {
            while taken < count && self.next.get() < ALL.len() {
                unsafe { infos.add(taken as usize).write(Some(DisplayAttributeInfo::new(self.next.get()).into())) };
                self.next.set(self.next.get() + 1);
                taken += 1;
            }
        }
        if !fetched.is_null() {
            unsafe { *fetched = taken };
        }
        if taken == count {
            Ok(())
        } else {
            Err(S_FALSE.into())
        }
    }

    fn Reset(&self) -> Result<()> {
        self.next.set(0);
        Ok(())
    }

    fn Skip(&self, count: u32) -> Result<()> {
        let next = self.next.get().saturating_add(count as usize);
        self.next.set(next.min(ALL.len()));
        if next <= ALL.len() {
            Ok(())
        } else {
            Err(S_FALSE.into())
        }
    }
}
