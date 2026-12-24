# Wheel

A simple database written in Swift.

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

The methodology followed throughout this project:

Requirement → Problem → Design → Visualisation → Trade-offs → Swift implementation → Experiments

## Architecture

Every database engine implements the `Database` protocol defined in `Sources/Wheel/Database.swift`. The end user 
application connects through this interface. This allows database developer to swap underlying storage engine without 
necessitating any app-level changes.

<img src="images/interface.png" height="300px">

```swift
protocol Database {
    mutating func put(_ account: Account) throws
    mutating func get(_ id: UInt32) throws -> Account?
}
```

We use a simple `Account` data model to represent data stored. For now balances are signed 64-bit integers representing
pennies. Account identifiers are positive 32-bit integers.

```swift
struct Account: Equatable {
    let id: UInt32
    let balance: Int64
}
```

## v1: Simplest persistent database

At its most fundamental level, a persistent database provides three capabilities:

- store information
- retrieve information
- modify information

None of these inherently requires sophisticated software.

Assume we are building a banking application. Our database can be simply a text file called `accounts.db`. 

<img src="./images/v1_rewrite.png" height="300px">

- To retrieve an account, the application opens the file, searches for the account identifier.
- To modify a balance, it changes the corresponding line and saves the file.

For a small application this is perfectly reasonable.

### Breaking point

If the database grows, searching and rewriting the entire file becomes prohibitively expensive.

- Write amplification = massive, entire file is rewritten to update a single record
- Read amplification = massive, entire file is read to fetch a single record

## v2: Fixed-width binary records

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

## v3: Variable-length records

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

Here's a byte-by-byte representation (`xxd -a`) of the database after a `Tests/v3-DirectoryTests.swift` run.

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

## v4: Append-only Log

Instead of maintaining a directory on disk, and updating existing records, let's just never overwrite anything. Open a
file and add every modification as a new entry at the end of the file.

The current balance of a particular account would be simply its most recent entry in the log.

<img src="./images/v4_log.png" height="200px">

Some decent benefits:

- writes are stored sequentially in the file and not scattered across the disk
- existing records are not overwritten
- retain previous versions of the data
- write path is extremely simple (see `AppendOnlyLog.swift`)

**How to handle deletions?** Append a special record noting that an account no longer exists. This is called a 
**tombstone**.

### Breaking Point

Reads are painfully slow. Every read starts at the top of the file and traverses it line by line to find the latest
entry for an account. Proper `O(N)` stuff.

Older versions of data can accumulate over time and take up a significant chunk of storage.

Tradeoff here is clear: no write amplification, very high read and space amplification.

## v5: Indexed log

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

## v6: Compacting Log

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

Got these numbers after running `swift run -c release wheel-benchmark` on my machine:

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

## The Turning Point

Compacting Log (`CompactingLog.swift`) is a decent database to be fair:

- Efficient point lookups
- Efficient sequential writes
- Support for variable-length records
- Reclamation of obsolete records through compaction
- Reconstruction of the index upon restart

For many applications, this is more than enough, no reason for further sophistry. But it does not scale well.

### Restarts take longer as data grows

Assume the database grows to 500GB. Every time v6 starts, it must scan the entire log to rebuild its index. At 500 MB/s
of read throughput, v6 will take well over 15 minutes to start up.

### Index will eventually grow bigger than RAM

Assume each index entry costs 24 bytes. For 500 million records, our index will be about 12GB large. And it will continue
growing. We cannot assume that our index will always fit inside RAM and **need to find a way to search an index that 
resides on disk**.

### Range queries are prohibitive

Suppose someone asks for all accounts with IDs between 10000 and 20000.

Our hash index cannot help with ranges: a hash function deliberately destroys key ordering, so the in-memory HashMap has
no way to jump to 10000 and walk forward to 20000. We have to probe each key individually (or scan the entire index).

Worse, an append-only log orders records by write time, not by ID. So finding a range of accounts turns into scattered, 
random reads instead of a single sequential scan.

## v7: Sorted Index Log

Solves three big problems with v6:

- long restart time
- index outgrowing RAM
- prohibitive range queries

by using a sorted, fixed-width index file that is persisted on disk. We make no changes to the data file, just the index
from v6.

Change this:

```swift
struct IndexedLog: Database {
    private let log: AppendOnlyLog
    private var offsets: [UInt32: UInt64]

    // ...
}
```

to:

```swift
struct SortedIndexedLog: Database {
    private let log: PositionalFile
    private let index: SortedIndex

    // ...
}
```

Index entries on file take this shape:

```swift
struct IndexEntry: Equatable {
    let id: UInt32
    let offset: UInt64

    // ...
}
```

Each entry is serialised into 12 bytes and stored in a separate file, ordered by account identifier.

<img src="./images/v7_sorted_index_log.png" height="300px">

Three benefits:

- Index is now persisted on disk, restart times slashed
- Index can be searched without loading it in RAM
- Because index keys are sorted, range queries work out of the box
  - e.g. range query for id 107-121
  - use binary search to locate 107 
  - read subsequent index entries till 121
  - fetch corresponding records from data file

The index entries are contiguous but data itself is scattered throughout the append-only log file.

### Breaking point

Sorting index keys makes finding them very efficient, but that efficiency does not carry over when accessing the actual
data itself. Those are still **at the mercy of random I/O**. This highlights the important distinction between 
**computational complexity** and **I/O complexity**.

Insertions are expensive. To maintain sorted order, all entries to the right of the new insert has to be shifted on disk.
Imagine you have a 50GB index file, and the new key fits at the very start in order. All those 50GB will need to be read
and rewritten to disk. That could easily take well over an hour.

<img src="./images/v7_sorted_index_log_insertion.png" height="200px">

We need some way of inserting new keys at arbitrary positions while preserving sorted order.

v7 is not universally better than v6. We have gained clean restart and range queries, but traded away efficient arbitrary
inserts.

## v8: Paged Index Log

v7 gave us a sorted index that is efficient to search but expensive to modify.

**Engineering question**: how to maintain sorted order in the index file without having to rearrange the entire file on 
every insertion?

### Iteration 1: Leave some space

Leave some deliberately empty slots between index entries. We are sacrificing a little storage efficiency to make inserts
cheaper.

<img src="./images/v8_iteration_1.png" height="200px">

Two problems with this:

- searching for a key becomes more complicated as some positions contain no keys
- inserts may not be uniformly distributed, heavily used region will eventually run of space, even when there is plenty
  of space left in low-traffic zones

Need a better way to manage spare capacity.

### Iteration 2: Sub-divide the index

Break up the index into smaller, independently sorted regions. E.g. each region could hold a maximum of four key entries.
This bounds the number of entries that must be moved during an insertion.

<img src="./images/v8_iteration_2_1.png" height="200px">
<img src="./images/v8_iteration_2_2.png" height="200px">

Another advantage: keys no longer need to be adjacent to their logical successor throughout the index file. The sorted
order needs to be maintained within a region only.

But where should these "regions" live on disk?

### Iteration 3: Page

We could make each region a separate file, but at scale that would mean juggling millions of files and paying I/O tithe.

Simpler to keep a single file divided into fixed-size regions. In this project, each region occupies 4,096 bytes. Having
fixed-size regions simplifies expansion and allow offset-based region lookup.

$$
\text{Region offset} = \text{Region ID} \times 4096
$$

We did this in v1 too. The difference is of scope: v1 fixed size of an individual record, v8 is fixing size of a 
**collection of records**. This collection or region in database engineering parlance is called a **page**.

When a page becomes full, we could shift entries onto neighbouring pages. But that reintroduces the problem seen in v7.
Instead, allocate a new page and divide the entries between the two pages. This is called **page splitting**.

<img src="./images/v8_iteration_3_1.png" height="300px">

And where should these new pages go physically? Append them to the end of the file. This results in a profound change: 
**the physical order of pages on disk no longer correspond to the logical sort order of the keys**. In other words, the
logical order of the index had become decoupled with the physical order of the file.

<img src="./images/v8_iteration_3_2.png" height="200px">

In v7 our index keys were ordered, which made searching for a given key efficient. Our keys are still sorted, but now
they reside within pages, and these pages are physically unordered.

We could create a linked list: page 0 -> page 1 -> page 2 and so on. That would be linear search, and it works well for
range queries **once we have located the starting page**.

```swift
struct IndexPage {
    var entries: [IndexEntry]
    var nextPageID: UInt64?
}
```

But how do we locate the starting page? How do I find out which page contains key ID 33?

Create an **index of pages**. A small directory (hello v3!) recording the lowest key boundary associated with each page.
Sort the directory by key boundary.

<img src="./images/v8_iteration_3_3.png" height="300px">
 
To find account `55`:

1. Perform binary search on page directory in RAM
2. Identify the largest boundary that does not exceed `55`: in this example `50`
3. Read page 3 from disk
4. Perform binary search within that page to fetch index entry `55`
5. Retrieve the account data from append-only log using the offset from index entry `55`

This design reduces the search of persistent index (the OG, on disk) to **one logical page read** as long as the page 
directory fits within RAM. In v7, the same lookup would have run binary search across the entire index, not a page.

Page directory is an example of a **sparse index**. Sparse indexes typically reference a group or subdivision instead of
individual records. They help in reducing the search space. In v8, the on-disk persisted index is dense because it points
at an individual record in append-only log. The new in-memory directory is sparse, because it points at a page which is
collection of index entries. The directory lookup alone isn't sufficient, its result must be searched for the target 
index entry.

Because sparse indexes only reference a subset of data, they are much smaller than dense indexes over the same dataset.

### The page format

Each page is 4,096 bytes large. It contains a 16-byte header made up of:

- 4-byte entry count `UInt32`
- 4-byte lower key boundary `UInt32`
- 8-byte next page ID `UInt64`

This page header could live in the page directory too.

The remaining 4080 bytes of space is reserved for index entries. An index entry takes up 12 bytes. So a single page can
hold up to 340 index entries.

Imagine if we had 1 billion accounts. Our on-disk persisted index has an entry for each account. Our page directory has
an entry for each page.

- Size of on-disk index = Size of index entry × number of accounts = 12 bytes × 1 billion = **12GB**
- Size of page directory = Size of a page header × (number of accounts / 340) = 16 bytes × 2.95 million = **47MB**

For insertion-heavy workload, v8 is superior to v7. v8 needs to write at most one or two index page. In v7, new key at 
the beginning was an `O(N)` operation. However, for workloads mainly dealing with existing-key updates, the improvements
are less impressive: v7 updates the individual entry, v8 writes an entire page (of 4 entries). No clear cut winner.

| Phase | v7 index bytes written | v8 index bytes written | v8 page splits |
|---|---:|---:|---:|
| Shuffled inserts | 299,188,188 | 41,119,744 | 39 |
| Existing-key updates | 120,000 | 40,960,000 | 0 |

v8 wrote 86.3% fewer index bytes for shuffled inserts. For existing-key updates, it wrote 341× as many bytes because it
rewrites a 4,096-byte page where v7 rewrites a 12-byte entry.

### Breaking point

<img src="./images/v8_paged_index_log.png" height="300px">

The page directory lives in RAM, which means it needs to be rebuilt when database starts. This will impact restart time.

The page directory, despite being a sparse index, could become too large for RAM.

We have encountered both these problems already in v6 (compacting log). v7 addressed those issues by storing the index
on disk. We could store the page directory on disk, but we know how that story ends.

## v9: B+ Tree Index Log

v7 had a sorted, disk-resident index. But adding new values into a contiguous, sorted structure was prohibitively
expensive.

v8 divided that index into indepdently manageable pages. These pages were tracked in an in-memory directory.

Pages ensure that index in v8 can grow independently, but the structure that indexes those pages (the page directory)
cannot. Directory remains a contiguously arranged data structure. v8 solved this problem for in-memory index. Now let's 
apply it to the page directory too.

First, we move the page directory from RAM to disk.

Now this on-disk page directory has extra cost when an index key needs to be inserted into the middle of the directory.
So let's apply the v8 design of paging.

We turn the page directory from a contiguous file into a paged structure itself.

<img src="./images/v9_b_tree_1.png" height="300px">

Ok now we have two directory pages, how do we know which directory page to consult? We need a **directory of directory
pages**. If that structure becomes too large? We create a directory of that structure again. We recursively apply the
page design until the highest directory consist of just **one page**.

We have invented the **B-tree**.

<img src="./images/v9_b_tree_2.png" height="300px">

Root page is the starting point. Intermediary pages that reference other pages in the index file are called **internal 
pages**. **Leaf pages** are index pages which contain the offset that point to actual data in the append-only log.

### Reading data

At each directory page, select the greatest lower bound that does not exceed the search key. Repeat the operation until
you reach a leaf.

E.g. let's search for account ID `125`. 

In v8, this is a simple calculation to find the right directory slot for the page + load one page + load data.

In v9, this takes the form of a tree traversal: Root -> D2 -> L4 -> load data. **v9 is not unconditionally faster than 
v8**.

<img src="./images/v9_b_tree_3_read.png" height="300px">

### Split propagation

In our design, a page is limited to 4,096 bytes, which works out at about 340 12-byte entries per page after the header.
So our root page can handle 340 children. What if a new internal page is added to root? Well it will need to be split 
two and a new root will be created above this layer which would reference the new parts.

This can happen at any depth in the tree and if pages are full, a single insert can trigger a series of splits which
cascase upwards. This is called **split propagation**. Interestingly, **the tree grows upwards** not downwards.

New index entry -> create a new leaf -> new leaf splits its parent internal page -> parent splits grandparent -> .. all
the way to the root.

All the leaf pages are guaranteed to be at the same level, and this is how **the tree remains balanced** as it grows. A
separate rebalancing operation for insertions is not needed.

### Where's the root

Every page can be found by following a pointer from its parent. But root has no parent, and it's location changes as the
tree grows upwards.

If the database is restarted how does it know where to begin? By reading the first page of the index file, which is
reserved for metadata. The metadata page has a permanently known location and contains the current root page ID.

<img src="./images/v9_b_tree_4_root.png" height="300px">

The permanently located metadata page is called a **meta page** or **superblock**.

### Breaking point

<img src="./images/v9_b_tree_5_break.png" height="200px">

Consider these back-to-back queries:
- `GET 125`
- `GET 140`
- `GET 180`
- `GET 125`

v9 repeatedly requests the same root and internal pages. It even requests the same leaf twice.

## v10: Bounded Buffer Pool

The collection of actively used pages is called the working set. A database can perform extremely well if its working
set fits comfortably in memory.

If it does, we can cache the working set in RAM, reducing physical disk reads significantly.

<img src="./images/v10_bounded_buffer_pool.png" height="500px">

## End of the road

v9 can maintain an enormous ordered index, search it efficiently, grow it incrementally, and reopen it without reconstructing an in-memory directory.

But it has substantially increased the number of requests database makes to the filesystem. The operating system does have a file system cache, and we choose to rely on it and stop reinventing the Wheel :)

If we continued, we'd "invent" page caches, buffer pools and other things along the way that are found in a proper production-ready modern database.

## References

The following resources represent elite ball knowledge on this matter:

- [Architecture of a Database System](https://dsf.berkeley.edu/papers/fntdb07-architecture.pdf) - foundational database architecture paper
- [CMU Database System](https://15445.courses.cs.cmu.edu/) - university course
- [Database Internals by Alex Petrov](https://www.databass.dev/) - physical storage and distributed database design
