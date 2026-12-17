# Wheel

A simple database written in Rust.

I wanted to learn database fundamentals from ground up and figured building one from a simple append-only file would be
a great way to do so. One of my friends dismissed the idea as why reinvent the wheel. Hence the name.

If you follow the Git history, you can track the evolution of a simple file into a proper database engine.

## Architecture

### Storage Engine

Every storage engine implements the `Store` trait defined in `src/store.rs`. The end user application connects through 
this interface. This allows database developer to swap underlying storage engine without necessitating any app-level
changes.

```rust
pub trait Store {
  fn put(&mut self, account: Account) -> std::io::Result<()>;
  fn get(&mut self, id: u32) -> std::io::Result<Option<Account>>;
}
```

We use a simple `Account` data model to represent data stored. For now balances are signed 64-bit integers representing
pennies. Account identifiers are positive 32-bit integers.

```rust
pub struct Account {
  pub id: u32,
  pub balance: i64,
}
```

## References

The following resources represent elite ball knowledge on this matter:

- [Architecture of a Database System](https://dsf.berkeley.edu/papers/fntdb07-architecture.pdf) - foundational database architecture paper
- [CMU Database System](https://15445.courses.cs.cmu.edu/) - university course
- [Database Internals by Alex Petrov](https://www.databass.dev/) - physical storage and distributed database design
