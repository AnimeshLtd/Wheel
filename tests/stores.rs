use std::io;
use std::path::Path;
use wheel::v1_rewrite::RewriteStore;
use wheel::v2_fixed_length::FixedLengthStore;
use wheel::v3_directory::DirectoryStore;
use wheel::v4_log::LogStore;
use wheel::v5_indexed_log::IndexedLogStore;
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
