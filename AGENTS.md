# Notes for agents

## Writing or changing SQL

Before writing or changing SQL in this repo, read the index in PETL's SQL performance guide:
https://github.com/PIH/petl/tree/master/docs/sql-performance (start with the rules,
https://github.com/PIH/petl/blob/master/docs/sql-performance/sql-patterns.md). It lists the patterns that are slow or that give different
results on different MySQL versions, with what to write instead and how to find them. Check new and
changed SQL against it, and cite a rule's ID (for example "P7") in the commit message or a comment when
a change follows one.

To compare a job's results and timing on two database servers, see `evaluating-an-engine.md` in the
same folder.
