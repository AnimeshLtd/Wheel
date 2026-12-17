# Wheel

A simple database written in Rust.

I wanted to learn database fundamentals from ground up and figured building one from a simple append-only file would be
a great way to do so. One of my friends dismissed the idea as why reinvent the wheel. Hence the name.

If you follow the Git history, you can track the evolution of a simple file into a proper database engine.

## Architectural Crossroads

### Update in-place or append?

| Property | In-place updates | Append-only log |
| - | - | - |
| Writes | Potentially random | Sequential |
| Old versions | Generally overwritten | Retained until reclaimed |
| Space reclamation | Free-space management | Compaction |
| Retrieval | Direct location or index | Index or log scan |
| Primary challenge | Safe, efficient modification | Efficient retrieval and reclamation |

## References

The following resources represent elite ball knowledge on this matter:

- [Architecture of a Database System](https://dsf.berkeley.edu/papers/fntdb07-architecture.pdf) - foundational database architecture paper
- [CMU Database System](https://15445.courses.cs.cmu.edu/) - university course
- [Database Internals by Alex Petrov](https://www.databass.dev/) - physical storage and distributed database design
