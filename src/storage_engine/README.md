# Storage Engine

Three important measures of database efficiency are:

| Measure | Meaning |
| - | - |
| Write amplification | How much additional data must be written relative to the logical update |
| Read amplification | How much additional data must be read to satisfy a logical request |
| Space amplifcation | How much storage is consumed relative to the useful data |

These will become important as we evolve our design.

## Architecture

Every storage engine implements the `Store` trait defined in `src/store.rs`. The end user application connects through 
this interface. This allows database developer to swap underlying storage engine without necessitating any app-level
changes.

<img src="images/interface.png" height="300px">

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

## Simplest persistent database

At its most fundamental level, a persistent database provides three capabilities:

- store information
- retrieve information
- modify information

None of these inherently requires sophisticated software.

Assume we are building a banking application. Our database can be simply a text file called `accounts.db`. 

<img src="./images/v1_rewrite.png" height="300px">

- To retrieve an account, the application opens the file, searches for the account identifier.
- To modify a balance, it changes the corresponding file and saves the file.

For a small application this is perfectly reasonable.

### Breaking point

If the database grows, searching and rewriting the entire file becomes prohibitively expensive.

- Write amplification = massive, entire file is rewritten to update a single record
- Read amplification = massive, entire file is read to fetch a single record

## Fixed-width binary records

Database records do not need to be represented as human-readable characters. They can be stored as binary integers.

Allocate 4 bytes for account identifier and 8 bytes for the balance expressed in pennies.

<img src="./images/v2_fixed_width.png" height="200px">

Keep identifiers consecutive and store records in identifier order, so that you can calculate the location of any
account:

$$
\text{Offset} = (\text{Account ID} - 1) \times 12
$$

This makes retrieval a direct seek rather than a search. Updating a balance requires overwriting only 8 logical bytes.

### Breaking point

Real-world data is rarely this predictable, and requirements change as businesses evolve. 4-byte account identifier
might prove insufficient after a while. Personal data such names and addresses are of varying lengths.

You could design for this by, say, allocating 2KB for every database field, irrespective of its actual length. That will
be supremely wasteful and a great example of egregious space amplification.
