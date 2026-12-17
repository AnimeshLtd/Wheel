use super::store::{Account, Store, invalid, line};
use super::v5_indexed_log::IndexedLogStore;
use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::path::{Path, PathBuf};

pub struct CompactingLogStore {
    path: PathBuf,
    inner: IndexedLogStore,
}

impl CompactingLogStore {
    pub fn open(path: &Path) -> io::Result<Self> {
        Ok(Self {
            path: path.into(),
            inner: IndexedLogStore::open(path)?,
        })
    }

    pub fn compact(&mut self) -> io::Result<()> {
        let tmp_path = temp_path_for(&self.path);
        let mut out = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&tmp_path)?;

        let mut ids = self.inner.ids();
        ids.sort_unstable();

        for id in ids {
            let account = self.inner.get(id)?.ok_or_else(invalid)?;
            out.write_all(line(&account).as_bytes())?;
        }
        drop(out);

        let replacement = IndexedLogStore::open(&tmp_path)?;
        fs::rename(&tmp_path, &self.path)?;
        self.inner = replacement;
        Ok(())
    }
}

impl Store for CompactingLogStore {
    fn put(&mut self, a: Account) -> io::Result<()> {
        self.inner.put(a)
    }

    fn get(&mut self, id: u32) -> io::Result<Option<Account>> {
        self.inner.get(id)
    }
}

fn temp_path_for(path: &Path) -> PathBuf {
    let mut os_str = path.as_os_str().to_os_string();
    os_str.push(".compact");
    PathBuf::from(os_str)
}
