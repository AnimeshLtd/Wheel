# Storage Engine

Three important measures of database efficiency are:

| Measure | Meaning |
| - | - |
| Write amplification | How much additional data must be written relative to the logical update |
| Read amplification | How much additional data must be read to satisfy a logical request |
| Space amplifcation | How much storage is consumed relative to the useful data |

These will become important as we evolve our design.

## Simplest persistent database

At its most fundamental level, a persistent database provides three capabilities:

- store information
- retrieve information
- modify information

None of these inherently requires sophisticated software.

Assume we are building a banking application. Our database can be simply a text file called `accounts.db`. 

<img src="./images/v1_rewrite.png" height="300px"/>

- To retrieve an account, the application opens the file, searches for the account identifier.
- To modify a balance, it changes the corresponding file and saves the file.

For a small application this is perfectly reasonable.

### Breaking point

If the database grows, searching and rewriting the entire file becomes prohibitively expensive.

- Write amplification = massive, entire file is rewritten to update a single record
- Read amplification = massive, entire file is read to fetch a single record

