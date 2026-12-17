use super::store::{Account, Store, invalid, open_file};
use std::fs::File;
use std::io::{self, Read, Write, Seek, SeekFrom};
use std::mem::size_of;
use std::path::Path;

/// Total number of directory slots
const SLOTS: u32 = 4096;
/// Each record's file offset is 8 byte
const OFFSET_BYTES: usize = size_of::<u64>();
/// Each record is 4-byte long
const LENGTH_BYTES: usize = size_of::<u32>();
/// One directory entry is 12 bytes long
const ENTRY_BYTES: usize = OFFSET_BYTES + LENGTH_BYTES;
/// Reserved fixed-size directory header lives at the top of the database file.
/// All entries live at offset >= HEADER_BYTES.
const HEADER_BYTES: u64 = SLOTS as u64 * ENTRY_BYTES as u64;

/// Balance stored as UTF-8 to allow for variable-length inputs.
/// Shortest/longest i64 in ASCII: i64::MIN is `-9223372036854775808` (20 bytes)
/// This is the longest balance 'string' that can exist in the application. It takes up 20 bytes.
const MAX_BYTES_FOR_BALANCE: u32 = 20;

struct Entry {
    offset: u64,
    length: u32,
}

impl Entry {
    fn from_bytes(buf: [u8; ENTRY_BYTES]) -> Self {
        let offset = u64::from_le_bytes(buf[..OFFSET_BYTES].try_into().unwrap());
        let length = u32::from_le_bytes(buf[OFFSET_BYTES..].try_into().unwrap());
        Self { offset, length }
    }

    fn to_bytes(&self) -> [u8; ENTRY_BYTES] {
        let mut buf = [0u8; ENTRY_BYTES];
        buf[..OFFSET_BYTES].copy_from_slice(&self.offset.to_le_bytes());
        buf[OFFSET_BYTES..].copy_from_slice(&self.length.to_le_bytes());
        buf
    }

    fn is_empty(&self) -> bool {
        self.length == 0
    }

    fn can_fit(&self, needed: usize) -> bool {
        !self.is_empty() && needed <= self.length as usize
    }
}

pub struct DirectoryStore {
    file: File
}

impl DirectoryStore {
    pub fn open(path: &Path) -> io::Result<Self> {
        let file = open_file(path)?;
        let len = file.metadata()?.len();

        if len == 0 {
            file.set_len(HEADER_BYTES)?;
        } else if len < HEADER_BYTES {
            return Err(invalid());
        }

        Ok(Self { file })
    }

    fn slot_offset(id: u32) -> io::Result<u64> {
        if id == 0 || id > SLOTS {
            return Err(invalid());
        }
        Ok(u64::from(id - 1) * ENTRY_BYTES as u64)
    }

    fn read_entry(&mut self, id: u32) -> io::Result<Entry> {
        self.file.seek(SeekFrom::Start(Self::slot_offset(id)?))?;
        let mut buf = [0u8; ENTRY_BYTES];
        self.file.read_exact(&mut buf)?;
        Ok(Entry::from_bytes(buf))
    }

    fn write_entry(&mut self, id: u32, entry: Entry) -> io::Result<()> {
        self.file.seek(SeekFrom::Start(Self::slot_offset(id)?))?;
        self.file.write_all(&entry.to_bytes())
    }

    fn validate_span(&self, entry: &Entry) -> io::Result<()> {
        let end = entry
            .offset
            .checked_add(u64::from(entry.length))
            .ok_or_else(invalid)?;
        let file_len = self.file.metadata()?.len();

        if entry.offset < HEADER_BYTES || entry.length > MAX_BYTES_FOR_BALANCE || end > file_len {
            return Err(invalid());
        }
        
        Ok(())
    }
}

impl Store for DirectoryStore {
    fn put(&mut self, a: Account) -> io::Result<()> {
        let existing = self.read_entry(a.id)?;
        let data = a.balance.to_string();

        let target = if existing.can_fit(data.len()) {
            SeekFrom::Start(existing.offset)
        } else {
            SeekFrom::End(0)
        };

        let offset = self.file.seek(target)?;
        self.file.write_all(data.as_bytes())?;

        let updated = Entry {
            offset,
            length: data.len() as u32
        };

        self.write_entry(a.id, updated)
    }

    fn get(&mut self, id: u32) -> io::Result<Option<Account>> {
        let entry = self.read_entry(id)?;
        if entry.is_empty() {
            return Ok(None);
        }
        self.validate_span(&entry)?;

        self.file.seek(SeekFrom::Start(entry.offset))?;
        let mut buf = vec![0u8; entry.length as usize];
        self.file.read_exact(&mut buf)?;

        let text = std::str::from_utf8(&buf).map_err(|_| invalid())?;
        let balance = text.parse().map_err(|_| invalid())?;
        
        Ok(Some(Account { id, balance }))
    }
}