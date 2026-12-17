use std::fs::{File, OpenOptions};
use std::io;
use std::path::Path;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Account {
    pub id: u32,
    pub balance: i64,
}

// Every storage engine implements this interface
pub trait Store {
    fn put(&mut self, account: Account) -> std::io::Result<()>;
    fn get(&mut self, id: u32) -> std::io::Result<Option<Account>>;
}

// Helpers

pub(super) fn open_file(path: &Path) -> io::Result<File> {
    OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(path)
}

pub(super) fn invalid() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, "Invalid record or identifier")
}

pub(super) fn line(a: &Account) -> String {
    format!("{},{}\n", a.id, a.balance)
}

pub(super) fn parse(s: &str) -> io::Result<Account> {
    let (id, balance) = s.trim_end().split_once(",").ok_or_else(invalid)?;
    Ok(Account {
        id: id.parse().map_err(|_| invalid())?,
        balance: balance.parse().map_err(|_| invalid())?,
    })
}
