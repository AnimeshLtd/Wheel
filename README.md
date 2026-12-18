# Wheel

A simple database written in Rust.

I wanted to learn database fundamentals from ground up and figured building one from a simple append-only file would be
a great way to do so. One of my friends dismissed the idea as why reinvent the wheel. Hence the name.

If you follow the Git history, you can track the evolution of a simple file into a proper database engine.

Three important measures of database efficiency are:

| Measure | Meaning |
| - | - |
| Write amplification | How much additional data must be written relative to the logical update |
| Read amplification | How much additional data must be read to satisfy a logical request |
| Space amplifcation | How much storage is consumed relative to the useful data |

These will become important as we evolve our design.

## Architecture

Every database engine implements the `Store` trait defined in `src/lib.rs`. The end user application connects through 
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

## Variable-length records

Separate the location of a record from its identity by introducing a record directory.

<img src="./images/v3_directory.png" height="300px">

If A001 grows beyond its allocated space, append the new record to the end of the file and change the corresponding 
directory entry. Neighbouring records do not need to move.

<img src="./images/v3_directory_before_update.png" height="200px">
<img src="./images/v3_directory_after_update.png" height="200px">

This is called **indirection**. In the fixed-length design, we computed the offset from `id` and looked it up directly.
Here, `id` points to a fixed directory *slot*, which contains a variable `offset` and `length`. That's how we go from
fixed-length to variable-length fields.

### Breaking point

**Space amplification**: Repeated updates leave behind unused portions of the file. The file grows even if the amount of 
useful information remains roughly constant.

Here's a byte-by-byte representation (`xxd -a`) of the database after a `tests/stores.ts` run.

```
00000000: 07c0 0000 0000 0000 0100 0000 0000 0000  ................
00000010: 0000 0000 0000 0000 03c0 0000 0000 0000  ................
00000020: 0400 0000 0000 0000 0000 0000 0000 0000  ................
00000030: 0000 0000 0000 0000 0000 0000 0000 0000  ................
*
0000c000: 3939 392d 3530 3039 3030 3030 3030       999-5009000000
```

The tests make four `db.put` calls with (`id`, `balance`) tuples in this order:

1. (`1`, `999`)
2. (`3`, `-500`)
3. (`1`, `1000000`)
4. (`1`, `9`)

ID 1, starts off as `999`. Then next record ID 3 is written next to it with a balance of -500. This leaves not enough
room for next update `1000000` for ID 1 so it's written to the end of the file. Finally, ID 1 balance is updated to `9`.
At this point, the database changes the `1` in `1000000` to `9` and `length` in the directory entry to `1`. The dangling
0s pose no threat as they won't be read by database logic.

<img src="./images/v3_directory_fragmentation.png" height="400px">

Almost 2/3rd of space used by our database has unreferenced, stale data. This is **fragmentation**.

## Append-only Log

Instead of maintaining a directory on disk, and updating existing records, let's just never overwrite anything. Open a
file and add every modification as a new entry at the end of the file.

The current balance of a particular account would be simply its most recent entry in the log.

<img src="./images/v4_log.png" height="200px">

Some decent benefits:

- writes are stored sequentially in the file and not scattered across the disk
- existing records are not overwritten
- retain previous versions of the data
- write path is extremely simple (see `v4_log.rs`)

**How to handle deletions?** Append a special record noting that an account no longer exists. This is called a 
**tombstone**.

### Breaking Point

Reads are painfully slow. Every read starts at the top of the file and traverses it line by line to find the latest
entry for an account. Proper `O(N)` stuff.

Older versions of data can accumulate over time and take up a significant chunk of storage.

Tradeoff here is clear: no write amplification, very high read and space amplification.

## Indexed log

The retrieval problem of the append-only log can be solved by maintaining an in-memory hash table that maps each account
ID to the offset of its most recent record.

When a write arrives:

1. Append the new record to the file
2. Update the corresponding hash table entry

When a read arrives, look up the hash table and seek directly to the record on disk.

If the database restarts, reconstruct the hash table by scanning the log.

<img src="./images//v5_indexed_log.png" height="300px">

This is pretty close to how Riak's storage engine [Bitcask](https://docs.riak.com/riak/kv/2.2.3/setup/planning/backend/bitcask/index.html)
works.

### Breaking point

Space amplification remains unresolved. We do not reclaim space occupied by stale data. For oft-update data, old versions
will significantly outnumber latest data.

## Compaction

Obsolete data occupying disk space remains a problem.

Compaction addresses it in this way:

1. Read the old log
2. Copy only the latest versions of each record into new file
3. Update the index
4. Delete the old file

<img src="./images/v6_compaction.png" height="300px">

### Breaking point

There's a tradeoff here: we're optimising for space amplification by allowing for some read and write amplification.

Compaction reclaims storage by performing additonal reads and writes in the background. If the database generates 50MB
of stale data every second, but reclaims only 30MB/s, it accumulates 20MB of garbage per second, i.e. 72GB per hour.
Unmanaged this could lead to disk exhaustion.

## Milestone 1: Update in-place vs append-only logs

Got these numbers after running `examples/compare.rs` on my machine:

```
store          insert       update       read         reopen            bytes
------------------------------------------------------------------------------
rewrite        128.810458ms 358.831334ms 78.623792ms  19.417µs          11893
fixed          2.472084ms   3.52325ms    2.27275ms    39.583µs          12000
directory      5.467084ms   9.608583ms   3.917375ms   59.583µs          66475
log            2.979416ms   5.012375ms   378.226542ms 35.209µs          32459
indexed        2.92725ms    5.508791ms   1.945ms      230.667µs         32459
compacting     2.833416ms   5.328167ms   1.891958ms   193.625µs         32459

compaction: 4.093875ms, 32459 -> 11893 bytes
```

The benchmark executes the same workload against every implementation:

- 1,000 initial insertions
- 2,000 updates
- 2,000 point reads

## References

The following resources represent elite ball knowledge on this matter:

- [Architecture of a Database System](https://dsf.berkeley.edu/papers/fntdb07-architecture.pdf) - foundational database architecture paper
- [CMU Database System](https://15445.courses.cs.cmu.edu/) - university course
- [Database Internals by Alex Petrov](https://www.databass.dev/) - physical storage and distributed database design
