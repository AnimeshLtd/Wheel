use crate::{Account, Store, invalid, line, open_file, parse};
use std::fs::File;
use std::io::{self, BufRead, BufReader, Read, Seek, SeekFrom, Write};
use std::mem::size_of;
use std::path::Path;

const ID_BYTES: usize = size_of::<u32>();
const OFFSET_BYTES: usize = size_of::<u64>();
const ENTRY_BYTES: usize = ID_BYTES + OFFSET_BYTES;
const ENTRY_SIZE: u64 = ENTRY_BYTES as u64;
const COPY_CHUNK_BYTES: usize = ENTRY_BYTES * 1024;

struct IndexEntry {
    id: u32,
    offset: u64,
}

impl IndexEntry {
    fn from_bytes(buf: [u8; ENTRY_BYTES]) -> Self {
        let id = u32::from_le_bytes(buf[..ID_BYTES].try_into().unwrap());
        let offset = u64::from_le_bytes(buf[ID_BYTES..].try_into().unwrap());
        Self { id, offset }
    }

    fn to_bytes(&self) -> [u8; ENTRY_BYTES] {
        let mut buf = [0u8; ENTRY_BYTES];
        buf[..ID_BYTES].copy_from_slice(&self.id.to_le_bytes());
        buf[ID_BYTES..].copy_from_slice(&self.offset.to_le_bytes());
        buf
    }
}

pub struct SortedIndexStore {
    log: File,
    index: File,
}

impl SortedIndexStore {
    /// Both paths must be fresh, or the paired files of an existing store
    pub fn open(log_path: &Path, index_path: &Path) -> io::Result<Self> {
        if log_path == index_path || log_path.exists() != index_path.exists() {
            return Err(invalid());
        }

        let log = open_file(log_path)?;
        let index = open_file(index_path)?;
        let index_len = index.metadata()?.len();
        let log_len = log.metadata()?.len();

        if index_len % ENTRY_SIZE != 0 || { index_len == 0 } != { log_len == 0 } {
            return Err(invalid());
        }

        Ok(Self { log, index })
    }

    pub fn len(&self) -> io::Result<u64> {
        Ok(self.index.metadata()?.len() / ENTRY_SIZE)
    }

    pub fn is_empty(&self) -> io::Result<bool> {
        Ok(self.len()? == 0)
    }

    /// The first slot whose identifier is >= id; len() if none
    pub fn lower_bound(&mut self, id: u32) -> io::Result<u64> {
        let mut lo = 0;
        let mut hi = self.len()?;

        while lo < hi {
            let mid = lo + (hi - lo) / 2;
            if self.read_entry(mid)?.id < id {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }

        Ok(lo)
    }

    /// Inclusive range, returned in key order
    pub fn range(&mut self, first: u32, last: u32) -> io::Result<Vec<Account>> {
        let mut result = Vec::new();
        if first > last {
            return Ok(result);
        }

        let count = self.len()?;
        let mut slot = self.lower_bound(first)?;
        while slot < count {
            let entry = self.read_entry(slot)?;
            if entry.id > last {
                break;
            }
            result.push(self.read_record(entry.id, entry.offset)?);
            slot += 1;
        }
        Ok(result)
    }

    fn read_entry(&mut self, slot: u64) -> io::Result<IndexEntry> {
        self.index.seek(SeekFrom::Start(slot * ENTRY_SIZE))?;
        let mut buf = [0u8; ENTRY_BYTES];
        self.index.read_exact(&mut buf)?;
        Ok(IndexEntry::from_bytes(buf))
    }

    fn write_entry(&mut self, slot: u64, entry: IndexEntry) -> io::Result<()> {
        self.index.seek(SeekFrom::Start(slot * ENTRY_SIZE))?;
        self.index.write_all(&entry.to_bytes())
    }

    fn read_record(&mut self, expected_id: u32, offset: u64) -> io::Result<Account> {
        self.log.seek(SeekFrom::Start(offset))?;
        let mut raw_line = String::new();
        BufReader::new(&mut self.log).read_line(&mut raw_line)?;
        if !raw_line.ends_with('\n') {
            return Err(invalid());
        }

        let account = parse(&raw_line)?;
        if account.id != expected_id {
            return Err(invalid());
        }

        Ok(account)
    }

    /// Shifts entries in `[slot..count]` right by one slot, copying from back to front in bounded chunks so as to never
    /// overwrite read bytes.
    fn make_room(&mut self, slot: u64, count: u64) -> io::Result<()> {
        let start = slot * ENTRY_SIZE;
        let mut end = count * ENTRY_SIZE;
        let mut buf = [0u8; COPY_CHUNK_BYTES];

        while end > start {
            let chunk_len = (end - start).min(COPY_CHUNK_BYTES as u64) as usize;
            let from = end - chunk_len as u64;

            self.index.seek(SeekFrom::Start(from))?;
            self.index.read_exact(&mut buf[..chunk_len])?;
            self.index.seek(SeekFrom::Start(from + ENTRY_SIZE))?;
            self.index.write_all(&buf[..chunk_len])?;

            end = from;
        }
        Ok(())
    }
}

impl Store for SortedIndexStore {
    fn get(&mut self, id: u32) -> io::Result<Option<Account>> {
        let count = self.len()?;
        let slot = self.lower_bound(id)?;
        if slot == count {
            return Ok(None);
        }

        let entry = self.read_entry(slot)?;
        if entry.id != id {
            return Ok(None);
        }
        Ok(Some(self.read_record(id, entry.offset)?))
    }

    fn put(&mut self, a: Account) -> io::Result<()> {
        if a.id == 0 {
            return Err(invalid());
        }

        let count = self.len()?;
        let slot = self.lower_bound(a.id)?;
        let exists = slot < count && self.read_entry(slot)?.id == a.id;

        let offset = self.log.seek(SeekFrom::End(0))?;
        self.log.write_all(line(&a).as_bytes())?;

        if !exists {
            self.make_room(slot, count)?;
        }
        self.write_entry(slot, IndexEntry { id: a.id, offset })
    }
}
