// Pure queue logic (no audio): ordering, shuffle, repeat, edits. Items are library track indexes.
use rand::Rng;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Repeat {
    Off,
    All,
    One,
}

impl Repeat {
    pub fn index(self) -> i64 {
        self as i64
    }
    pub fn from_index(i: i64) -> Repeat {
        match i {
            1 => Repeat::All,
            2 => Repeat::One,
            _ => Repeat::Off,
        }
    }
}

pub struct Queue {
    pub items: Vec<usize>,
    original: Option<Vec<usize>>,
    pub pos: i64,
    pub shuffle: bool,
    pub repeat: Repeat,
}

impl Default for Queue {
    fn default() -> Self {
        Queue {
            items: Vec::new(),
            original: None,
            pos: -1,
            shuffle: false,
            repeat: Repeat::Off,
        }
    }
}

fn shuffled(mut a: Vec<usize>) -> Vec<usize> {
    let mut rng = rand::rng();
    for i in (1..a.len()).rev() {
        let j = rng.random_range(0..=i);
        a.swap(i, j);
    }
    a
}

impl Queue {
    pub fn current(&self) -> Option<usize> {
        if self.pos >= 0 {
            self.items.get(self.pos as usize).copied()
        } else {
            None
        }
    }

    pub fn set_queue(&mut self, list: &[usize], start: usize) {
        if list.is_empty() {
            return;
        }
        if self.shuffle {
            self.original = Some(list.to_vec());
            let mut rest = list.to_vec();
            let first = rest.remove(start);
            self.items = std::iter::once(first).chain(shuffled(rest)).collect();
            self.pos = 0;
        } else {
            self.items = list.to_vec();
            self.original = None;
            self.pos = start as i64;
        }
    }

    pub fn set_shuffle(&mut self, on: bool) {
        if on == self.shuffle {
            return;
        }
        self.shuffle = on;
        let cur = self.current();
        if on {
            self.original = Some(self.items.clone());
            let mut rest = self.items.clone();
            if self.pos >= 0 {
                rest.remove(self.pos as usize);
            }
            self.items = cur.into_iter().chain(shuffled(rest)).collect();
            self.pos = if cur.is_some() { 0 } else { -1 };
        } else if let Some(orig) = self.original.take() {
            self.items = orig;
            self.pos = cur
                .and_then(|c| self.items.iter().position(|&x| x == c))
                .map_or(-1, |p| p as i64);
        }
    }

    pub fn cycle_repeat(&mut self) {
        self.repeat = match self.repeat {
            Repeat::Off => Repeat::All,
            Repeat::All => Repeat::One,
            Repeat::One => Repeat::Off,
        };
    }

    /// Index that follows the current track, or None at the end of the queue.
    pub fn next_index(&self, auto: bool) -> Option<i64> {
        if self.items.is_empty() {
            return None;
        }
        if auto && self.repeat == Repeat::One {
            return Some(self.pos);
        }
        if ((self.pos + 1) as usize) < self.items.len() {
            return Some(self.pos + 1);
        }
        if self.repeat == Repeat::All {
            return Some(0);
        }
        None
    }

    pub fn prev_index(&self) -> i64 {
        if self.pos <= 0 {
            self.items.len() as i64 - 1
        } else {
            self.pos - 1
        }
    }

    pub fn enqueue(&mut self, l: &[usize]) {
        self.items.extend_from_slice(l);
        if let Some(o) = self.original.as_mut() {
            o.extend_from_slice(l);
        }
        if self.pos < 0 && !self.items.is_empty() {
            self.pos = 0;
        }
    }

    pub fn play_next(&mut self, l: &[usize]) {
        let at = (self.pos + 1).max(0) as usize;
        let cur = self.current();
        self.items.splice(at..at, l.iter().copied());
        if let Some(o) = self.original.as_mut() {
            let anchor = cur.or(l.first().copied());
            let k = anchor
                .and_then(|a| o.iter().position(|&x| x == a))
                .map_or(o.len(), |k| k + 1);
            o.splice(k..k, l.iter().copied());
        }
        if self.pos < 0 && !self.items.is_empty() {
            self.pos = 0;
        }
    }

    /// Returns true when the removed entry was the playing one.
    pub fn remove_at(&mut self, i: usize) -> bool {
        if i >= self.items.len() {
            return false;
        }
        let t = self.items.remove(i);
        if let Some(o) = self.original.as_mut() {
            if let Some(k) = o.iter().position(|&x| x == t) {
                o.remove(k);
            }
        }
        let i = i as i64;
        if i < self.pos {
            self.pos -= 1;
        } else if i == self.pos {
            if self.pos >= self.items.len() as i64 {
                self.pos = self.items.len() as i64 - 1;
            }
            return true;
        }
        false
    }

    pub fn move_item(&mut self, from: usize, to: usize) {
        if from == to || from >= self.items.len() {
            return;
        }
        let cur_pos = self.pos;
        let t = self.items.remove(from);
        let to = to.min(self.items.len());
        self.items.insert(to, t);
        // the playing entry moves with itself, not with another entry for the same track
        if cur_pos >= 0 {
            let c = cur_pos as usize;
            self.pos = if c == from {
                to as i64
            } else {
                let mut p = c as i64;
                if from < c && to >= c {
                    p -= 1;
                } else if from > c && to <= c {
                    p += 1;
                }
                p
            };
        }
        self.original = None; // a manual order supersedes the un-shuffle order
    }

    pub fn clear_keep_current(&mut self) {
        let cur = self.current();
        self.items = cur.into_iter().collect();
        self.original = None;
        self.pos = if cur.is_some() { 0 } else { -1 };
    }

    /// Library indexes changed (a rescan): map every entry through [map], dropping the ones that are gone.
    pub fn remap(&mut self, map: &dyn Fn(usize) -> Option<usize>) {
        let cur_pos = self.pos;
        let mut new_pos = -1;
        let mut out = Vec::new();
        for (i, &t) in self.items.iter().enumerate() {
            if let Some(n) = map(t) {
                if i as i64 == cur_pos {
                    new_pos = out.len() as i64;
                }
                out.push(n);
            }
        }
        self.items = out;
        self.pos = if new_pos >= 0 {
            new_pos
        } else {
            (cur_pos.min(self.items.len() as i64 - 1)).max(-1)
        };
        self.original = self
            .original
            .take()
            .map(|o| o.into_iter().filter_map(map).collect());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shuffle_keeps_current_first_and_restores() {
        let mut q = Queue::default();
        q.set_queue(&[0, 1, 2, 3, 4], 2);
        q.set_shuffle(true);
        assert_eq!(q.current(), Some(2));
        assert_eq!(q.pos, 0);
        q.set_shuffle(false);
        assert_eq!(q.items, vec![0, 1, 2, 3, 4]);
        assert_eq!(q.pos, 2);
    }

    #[test]
    fn edits() {
        let mut q = Queue::default();
        q.set_queue(&[10, 11, 12], 1);
        q.play_next(&[20]);
        assert_eq!(q.items, vec![10, 11, 20, 12]);
        assert!(!q.remove_at(0));
        assert_eq!(q.pos, 0);
        assert!(q.remove_at(0));
        q.move_item(0, 2);
        assert_eq!(q.items, vec![12, 20]);
        q.repeat = Repeat::All;
        assert_eq!(q.next_index(false), Some(0));
    }
}
