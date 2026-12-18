use crate::{Account, Store, invalid, open_file};
use std::fs::File;
use std::io;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::Path;

/// Size of a database record
const RECORD_SIZE: usize = 12;
const RECORD_ID_SIZE: usize = 4;

pub struct FixedLengthStore {
    file: File,
}

impl FixedLengthStore {
    pub fn open(path: &Path) -> io::Result<Self> {
        Ok(Self {
            file: open_file(path)?,
        })
    }

    fn offset(id: u32) -> io::Result<u64> {
        let slot = id.checked_sub(1).ok_or_else(invalid)?;
        Ok(u64::from(slot) * RECORD_SIZE as u64)
    }
}

impl Store for FixedLengthStore {
    fn put(&mut self, a: Account) -> io::Result<()> {
        self.file.seek(SeekFrom::Start(Self::offset(a.id)?))?;
        self.file.write_all(&encode(&a))
    }

    fn get(&mut self, id: u32) -> io::Result<Option<Account>> {
        let offset = Self::offset(id)?;
        if offset >= self.file.metadata()?.len() {
            return Ok(None);
        }

        self.file.seek(SeekFrom::Start(offset))?;
        let mut buf = [0u8; RECORD_SIZE];
        self.file.read_exact(&mut buf)?;

        let (stored_id, balance) = decode(buf);
        if stored_id == 0 {
            return Ok(None);
        }
        if stored_id != id {
            return Err(invalid());
        }

        Ok(Some(Account { id, balance }))
    }
}

fn encode(a: &Account) -> [u8; RECORD_SIZE] {
    let mut buf = [0u8; RECORD_SIZE];
    buf[..RECORD_ID_SIZE].copy_from_slice(&a.id.to_le_bytes());
    buf[RECORD_ID_SIZE..].copy_from_slice(&a.balance.to_le_bytes());
    buf
}

fn decode(buf: [u8; RECORD_SIZE]) -> (u32, i64) {
    // Slicing buf produces a &[u8] dynamic slice. Compiler can't prove its length is RECORD_ID_SIZE at compile-time.
    // .try_into() converts &[u8] response into type Result<[u8; RECORD_ID_SIZE], Error>. This tells the compiler that
    // the conversion at run-time will either succeed at producing a byte array of RECORD_ID_SIZE or fail and raise an
    // Error. Compile-time guarantees restored.
    let id = u32::from_le_bytes(buf[..RECORD_ID_SIZE].try_into().unwrap());
    let balance = i64::from_le_bytes(buf[RECORD_ID_SIZE..].try_into().unwrap());
    (id, balance)
}
