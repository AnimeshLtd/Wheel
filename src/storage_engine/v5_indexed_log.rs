use super::store::{Account, Store, invalid, line, open_file, parse};
use std::collections::HashMap;
use std::fs::File;
use std::io::{self, BufRead, BufReader, Seek, SeekFrom, Write};
use std::path::Path;

pub struct IndexedLogStore {
    file: File,
    index: HashMap<u32, u64>,
}

impl IndexedLogStore {
    pub fn open(path: &Path) -> io::Result<Self> {
        let mut file = open_file(path)?;
        let index = build_index(&mut file)?;
        Ok(Self { file, index })
    }

    pub(crate) fn ids(&self) -> Vec<u32> {
        self.index.keys().copied().collect()
    }
}

impl Store for IndexedLogStore {
    fn put(&mut self, a: Account) -> io::Result<()> {
        let offset = self.file.seek(SeekFrom::End(0))?;
        self.file.write_all(line(&a).as_bytes())?;
        self.index.insert(a.id, offset);
        Ok(())
    }

    fn get(&mut self, id: u32) -> io::Result<Option<Account>> {
        let Some(&offset) = self.index.get(&id) else {
            return Ok(None);
        };

        self.file.seek(SeekFrom::Start(offset))?;
        let mut raw_line = String::new();
        BufReader::new(&mut self.file).read_line(&mut raw_line)?;

        let account = parse(&raw_line)?;
        if account.id != id {
            return Err(invalid());
        }
        Ok(Some(account))
    }
}

fn build_index(file: &mut File) -> io::Result<HashMap<u32, u64>> {
    let mut index = HashMap::new();
    let mut reader = BufReader::new(file);
    let mut buf = String::new();
    let mut offset = 0;

    loop {
        buf.clear();
        let bytes_read = reader.read_line(&mut buf)?;
        if bytes_read == 0 {
            break;
        }
        if !buf.ends_with('\n') {
            return Err(invalid());
        }

        let account = parse(&buf)?;
        index.insert(account.id, offset);
        offset += bytes_read as u64;
    }

    Ok(index)
}
