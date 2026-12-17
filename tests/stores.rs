use std::io;
use std::path::Path;
use wheel::v1_rewrite::RewriteStore;
use wheel::v2_fixed_length::FixedLengthStore;
use wheel::v3_directory::DirectoryStore;
use wheel::v4_log::LogStore;
use wheel::v5_indexed_log::IndexedLogStore;
use wheel::v6_compacting_log::CompactingLogStore;
use wheel::{Account, Store};

fn exercise<S: Store>(name: &str, open: impl Fn(&Path) -> io::Result<S>) {
    let p = std::env::temp_dir().join(format!("wheel-{}-{}", std::process::id(), name));
    let _ = std::fs::remove_file(&p);

    {
        let mut db = open(&p).unwrap();
        assert_eq!(db.get(2).unwrap(), None);

        for (id, balance) in [(1, 999), (3, -500), (1, 1000000), (1, 9)] {
            db.put(Account { id, balance }).unwrap();
        }
        assert_eq!(db.get(2).unwrap(), None);
        assert_eq!(
            db.get(3).unwrap(),
            Some(Account {
                id: 3,
                balance: -500
            })
        );
    }
    {
        let mut db = open(&p).unwrap();
        assert_eq!(db.get(1).unwrap(), Some(Account { id: 1, balance: 9 }));
    }
    std::fs::remove_file(p).unwrap();
}

#[test]
fn rewrite() {
    exercise("v1_rewrite", RewriteStore::open);
}

#[test]
fn fixed_length() {
    exercise("v2_fixed_length", FixedLengthStore::open);
}

#[test]
fn directory() {
    exercise("v3_directory", DirectoryStore::open);
}

#[test]
fn log() {
    exercise("v4_log", LogStore::open);
}

#[test]
fn indexed_log() {
    exercise("v5_indexed_log", IndexedLogStore::open);
}

#[test]
fn compacting_log() {
    exercise("v6_compacting_log", CompactingLogStore::open);
}

#[test]
fn compaction() {
    let path = std::env::temp_dir().join(format!("wheel-{}-compact", std::process::id()));
    let _ = std::fs::remove_file(&path);

    {
        let mut db = CompactingLogStore::open(&path).unwrap();
        for balance in 0..100 {
            db.put(Account { id: 1, balance }).unwrap();
        }
        db.put(Account {
            id: 2,
            balance: 123,
        })
        .unwrap();

        let size_before = std::fs::metadata(&path).unwrap().len();
        db.compact().unwrap();
        let size_after = std::fs::metadata(&path).unwrap().len();

        assert!(size_after < size_before);
        assert_eq!(db.get(1).unwrap(), Some(Account { id: 1, balance: 99 }));
        assert_eq!(
            db.get(2).unwrap(),
            Some(Account {
                id: 2,
                balance: 123
            })
        );
    }
    {
        let mut db = CompactingLogStore::open(&path).unwrap();
        assert_eq!(db.get(1).unwrap(), Some(Account { id: 1, balance: 99 }));
        assert_eq!(
            db.get(2).unwrap(),
            Some(Account {
                id: 2,
                balance: 123
            })
        );
    }

    std::fs::remove_file(path).unwrap();
}
