use std::fs;
use std::io;
use std::path::PathBuf;
use std::time::{Duration, Instant};
use wheel::v7_sorted_index_log::SortedIndexStore;
use wheel::{Account, Store};

const INITIAL_ACCOUNTS: u32 = 10_000;
const ENTRY_BYTES: u64 = 12;

struct TempDir(PathBuf);

impl TempDir {
    fn new(prefix: &str) -> io::Result<Self> {
        let path = std::env::temp_dir().join(format!("{prefix}-{}", std::process::id()));
        fs::create_dir(&path)?;
        Ok(Self(path))
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn timed<T>(f: impl FnOnce() -> io::Result<T>) -> io::Result<(T, Duration)> {
    let start = Instant::now();
    let value = f()?;
    Ok((value, start.elapsed()))
}

fn main() -> io::Result<()> {
    let temp = TempDir::new("wheel-sorted-demo")?;
    let log = temp.0.join("accounts.log");
    let idx = temp.0.join("accounts.idx");

    {
        let mut db = SortedIndexStore::open(&log, &idx)?;

        let (_, elapsed) = timed(|| {
            for id in 2..=INITIAL_ACCOUNTS + 1 {
                db.put(Account { id, balance: 100 })?;
            }
            Ok(())
        })?;
        println!("Ascending inserts: {elapsed:?}");

        let (_, elapsed) = timed(|| {
            db.put(Account {
                id: 1,
                balance: 200,
            })
        })?;
        let shifted = u64::from(INITIAL_ACCOUNTS) * ENTRY_BYTES;
        println!("Front insertion: {elapsed:?}; shifted {shifted} index bytes");

        let (_, elapsed) = timed(|| {
            db.put(Account {
                id: 1,
                balance: 300,
            })
        })?;
        println!("Existing-key update: {elapsed:?}; shifted 0 index bytes");

        println!("Range [2, 4]: {:?}", db.range(2, 4)?);
        println!("Index size: {} bytes", fs::metadata(&idx)?.len());
    }

    let mut db = SortedIndexStore::open(&log, &idx)?;
    println!("After clean restart: {:?}", db.get(1)?);
    Ok(())
}
