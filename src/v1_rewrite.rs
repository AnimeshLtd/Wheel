use crate::{Account, Store, line, open_file, parse};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

/// # File Rewrites
///
/// This is the simplest implementation of persistent data store.
/// Each database record is stored as a single line of text in a file on disk.
/// On updates, database loads the entire file, finds the appropriate record and rewrites the file.
///
/// ## Limitation
/// Both reading and writing require work proportional to the size of the database. A small logical update results in
/// enormouse write amplification.
pub struct RewriteStore {
    path: PathBuf,
}

impl RewriteStore {
    pub fn open(path: &Path) -> io::Result<Self> {
        open_file(path)?;
        Ok(Self { path: path.into() })
    }
    fn records(&self) -> io::Result<Vec<Account>> {
        fs::read_to_string(&self.path)?.lines().map(parse).collect()
    }
}

impl Store for RewriteStore {
    fn put(&mut self, a: Account) -> io::Result<()> {
        let mut records = self.records()?;
        if let Some(old) = records.iter_mut().find(|r| r.id == a.id) {
            *old = a;
        } else {
            records.push(a);
        }
        let text: String = records.iter().map(line).collect::<Vec<_>>().concat();
        fs::write(&self.path, text)
    }

    fn get(&mut self, id: u32) -> io::Result<Option<Account>> {
        Ok(self.records()?.into_iter().find(|a| a.id == id))
    }
}
