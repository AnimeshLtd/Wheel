use super::store::{Account, Store, line, open_file, parse};
use std::fs::File;
use std::io::{self, BufRead, BufReader, Seek, SeekFrom, Write};
use std::path::Path;

pub struct LogStore {
    file: File,
}

impl LogStore {
    pub fn open(path: &Path) -> io::Result<Self> {
        Ok(Self {
            file: open_file(path)?,
        })
    }
}

impl Store for LogStore {
    fn put(&mut self, a: Account) -> io::Result<()> {
        self.file.seek(SeekFrom::End(0))?;
        self.file.write_all(line(&a).as_bytes())
    }

    fn get(&mut self, id: u32) -> io::Result<Option<Account>> {
        self.file.seek(SeekFrom::Start(0))?;

        let mut latest = None;
        for raw_line in BufReader::new(&mut self.file).lines() {
            let account = parse(&raw_line?)?;
            if account.id == id {
                latest = Some(account);
            }
        }
        Ok(latest)
    }
}
