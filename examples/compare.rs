use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};
use wheel::v1_rewrite::RewriteStore;
use wheel::v2_fixed_length::FixedLengthStore;
use wheel::v3_directory::DirectoryStore;
use wheel::v4_log::LogStore;
use wheel::v5_indexed_log::IndexedLogStore;
use wheel::v6_compacting_log::CompactingLogStore;
use wheel::{Account, Store};

const INITIAL_ACCOUNTS: u32 = 1_000;
const OPS: u32 = 2_000;
// 37 is coprime to 1000, so `(i * 37) % 1000` cycles through all accounts
// in a deterministic, non-sequential order without needing an RNG crate.
const STRIDE: u32 = 37;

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
    let result = f()?;
    Ok((result, start.elapsed()))
}

fn target_id(step: u32) -> u32 {
    1 + (step * STRIDE) % INITIAL_ACCOUNTS
}

fn benchmark_store<S: Store>(
    root: &Path,
    name: &str,
    open: impl Fn(&Path) -> io::Result<S>,
) -> io::Result<()> {
    let path = root.join(name);
    let mut db = open(&path)?;

    let (_, insert) = timed(|| {
        for id in 1..=INITIAL_ACCOUNTS {
            db.put(Account {
                id,
                balance: i64::from(id) * 100,
            })?;
        }
        Ok(())
    })?;

    let (_, update) = timed(|| {
        for i in 0..OPS {
            db.put(Account {
                id: target_id(i),
                balance: i64::from(i) * 1000,
            })?;
        }
        Ok(())
    })?;

    let (_, read) = timed(|| {
        for i in 0..OPS {
            std::hint::black_box(db.get(target_id(i))?);
        }
        Ok(())
    })?;

    drop(db);
    let size = fs::metadata(&path)?.len();
    let (_, reopen) = timed(|| open(&path))?;

    println!("{name:14} {insert:12?} {update:12?} {read:12?} {reopen:12?} {size:10}");
    Ok(())
}

fn benchmark_compaction(path: &Path) -> io::Result<()> {
    let mut db = CompactingLogStore::open(path)?;
    let before = fs::metadata(path)?.len();
    let (_, elapsed) = timed(|| db.compact())?;
    let after = fs::metadata(path)?.len();
    println!("compaction: {elapsed:?}, {before} -> {after} bytes");
    Ok(())
}

fn main() -> io::Result<()> {
    let temp = TempDir::new("wheel-bench")?;

    println!("store          insert       update       read         reopen       bytes");
    benchmark_store(&temp.0, "rewrite", RewriteStore::open)?;
    benchmark_store(&temp.0, "fixed", FixedLengthStore::open)?;
    benchmark_store(&temp.0, "directory", DirectoryStore::open)?;
    benchmark_store(&temp.0, "log", LogStore::open)?;
    benchmark_store(&temp.0, "indexed", IndexedLogStore::open)?;
    benchmark_store(&temp.0, "compacting", CompactingLogStore::open)?;

    benchmark_compaction(&temp.0.join("compacting"))
}
