//! The server's own updates as a front end keeps them until it can show them.
//!
//! The Linux front ends apply every update as it is read (`Linux/common/connection.cpp`, `readable` and `request`). A
//! front end that shows them later, when the app lets it change the text (an asynchronous edit session on Windows),
//! keeps what showing them all in order would leave: the text they commit, in order, and the last view. A view travels
//! whole, so the last one is all there is to show.
//!
//! An answer read after updates of the same input says everything they said about what is shown, but not what they
//! committed: their commits go in front of the answer's, and their view is dropped (`absorb`).

use std::collections::BTreeMap;

use crate::{Reply, View};

/// What the updates of one input left to show
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Pending {
    /// Text to commit, in order
    pub commits: Vec<String>,
    /// The last view
    pub view: Option<View>,
}

impl Pending {
    /// As one reply, commits first and the view after them, as a front end shows a reply
    pub fn into_reply(self, context: String) -> Reply {
        Reply {
            context: Some(context),
            commits: (!self.commits.is_empty()).then_some(self.commits),
            view: self.view,
            ..Reply::default()
        }
    }
}

/// The updates not shown yet, by input
#[derive(Clone, Debug, Default)]
pub struct Updates {
    by_input: BTreeMap<String, Pending>,
}

impl Updates {
    /// Keeps an update read from the server. False when it is not one (an answer, an error) or names no input
    pub fn push(&mut self, update: Reply) -> bool {
        if !update.is_update() {
            return false;
        }
        let Some(context) = update.context else {
            return false;
        };
        let pending = self.by_input.entry(context).or_default();
        pending.commits.extend(update.commits.into_iter().flatten().filter(|text| !text.is_empty()));
        if update.view.is_some() {
            pending.view = update.view;
        }
        true
    }

    /// An answer read after the updates kept: the commits of its input's updates go first in it. Their view is dropped
    /// when the answer has one (it is newer), and kept when it has none
    pub fn absorb(&mut self, answer: &mut Reply) {
        let Some(context) = answer.context.as_deref() else {
            return;
        };
        let Some(pending) = self.by_input.get_mut(context) else {
            return;
        };
        if !pending.commits.is_empty() {
            let mut commits = std::mem::take(&mut pending.commits);
            commits.extend(answer.commits.take().into_iter().flatten());
            answer.commits = Some(commits);
        }
        if answer.view.is_some() {
            pending.view = None;
        }
        if pending.view.is_none() {
            self.by_input.remove(context);
        }
    }

    /// What is left to show for an input, taken
    pub fn take(&mut self, context: &str) -> Option<Pending> {
        self.by_input.remove(context)
    }

    /// The inputs that have something left to show
    pub fn inputs(&self) -> impl Iterator<Item = &str> {
        self.by_input.keys().map(String::as_str)
    }

    pub fn is_empty(&self) -> bool {
        self.by_input.is_empty()
    }

    pub fn clear(&mut self) {
        self.by_input.clear();
    }
}
