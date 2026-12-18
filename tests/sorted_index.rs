use std::fs;
use std::path::PathBuf;
use wheel::v7_sorted_index_log::SortedIndexStore;
use wheel::{Account, Store};

const ENTRY_BYTES: u64 = 12;

struct TestFiles {
    log: PathBuf,
    idx: PathBuf,
}

impl TestFiles {
    fn new(name: &str) -> Self {
        let root = std::env::temp_dir().join(format!("wheel-sorted-{}-{name}", std::process::id()));
        let files = Self {
            log: root.with_extension("log"),
            idx: root.with_extension("idx"),
        };
        let _ = fs::remove_file(&files.log);
        let _ = fs::remove_file(&files.idx);
        files
    }
}

impl Drop for TestFiles {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.log);
        let _ = fs::remove_file(&self.idx);
    }
}

fn ids(accounts: &[Account]) -> Vec<u32> {
    accounts.iter().map(|a| a.id).collect()
}

#[test]
fn sorted_insert_update_range_reopen() {
    let files = TestFiles::new("basic");

    {
        let mut db = SortedIndexStore::open(&files.log, &files.idx).unwrap();
        assert_eq!(db.get(1).unwrap(), None);

        for id in [103, 115, 101, 107] {
            db.put(Account {
                id,
                balance: i64::from(id),
            })
            .unwrap();
        }
        db.put(Account {
            id: 103,
            balance: -900,
        })
        .unwrap();

        assert_eq!(db.len().unwrap(), 4);
        assert_eq!(
            db.get(103).unwrap(),
            Some(Account {
                id: 103,
                balance: -900,
            })
        );
        assert_eq!(db.get(104).unwrap(), None);
        assert_eq!(db.get(200).unwrap(), None);
        assert_eq!(ids(&db.range(102, 111).unwrap()), vec![103, 107]);
        assert!(db.range(120, 110).unwrap().is_empty());
    }

    {
        let mut db = SortedIndexStore::open(&files.log, &files.idx).unwrap();
        assert_eq!(
            db.get(103).unwrap(),
            Some(Account {
                id: 103,
                balance: -900,
            })
        );
        assert_eq!(
            ids(&db.range(0, u32::MAX).unwrap()),
            vec![101, 103, 107, 115]
        );
    }

    assert_eq!(fs::metadata(&files.idx).unwrap().len(), 4 * ENTRY_BYTES);
}

#[test]
fn shifts_across_multiple_chunks() {
    let files = TestFiles::new("shift");
    let mut db = SortedIndexStore::open(&files.log, &files.idx).unwrap();

    // 2,049 entries * 12 bytes = 24,588 bytes (> 2 × 12 KiB copy chunk),
    // so inserting id=1 at slot 0 forces multiple chunk copies in make_room.
    for id in 2..=2050 {
        db.put(Account {
            id,
            balance: i64::from(id),
        })
        .unwrap();
    }
    db.put(Account { id: 1, balance: -1 }).unwrap();

    let all = db.range(0, u32::MAX).unwrap();
    assert_eq!(all.len(), 2050);

    for (i, account) in all.iter().enumerate() {
        let expected_id = i as u32 + 1;
        let expected_balance = if expected_id == 1 {
            -1
        } else {
            i64::from(expected_id)
        };
        assert_eq!(
            account,
            &Account {
                id: expected_id,
                balance: expected_balance,
            }
        );
    }
}
