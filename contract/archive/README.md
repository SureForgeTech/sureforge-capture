# Contract archives

These files are records, not build inputs: nothing in this repository reads
them, and no check depends on them. They are written by the external process
whose schema they name (`orc.contract-archive.v1`) as a snapshot of the
contract text a ticket was written against, kept here so the wording survives
after the ticket moves on the board.

## What is in a file

Every file here carries the same four top-level keys:

| key | contents |
| --- | --- |
| `schema` | `orc.contract-archive.v1`, identical in all seven files |
| `ticket` | the ticket number the contract was written for, as a string (`"433"`, `"909"`, `"910"`, `"911"`, `"914"`, `"915"`, `"987"`) |
| `provenance` | `pr`, `head_sha`, `done_when_total`, `machine_backed`, `checks`, `satisfied`, `class_counts`, `classified_ratio`, `clauses` |
| `contract` | `scope`, `depends_on`, `done_when`, `validation`, `references`, `acceptance_criteria` |

One file, `987.json`, carries extra keys inside `contract` — `user_story`,
`requirements`, `review_points`, `open_questions`, `design_pass`, `surfaces`,
`artifact_expectations`, `architecture_fit` and its own `checks` — so the
contract block grew within the same schema version rather than getting a new
one. `433.json` through `915.json` carry only the six core keys.

The `provenance` counts describe what the archiving process saw when it wrote
the file: how many clauses it classified, how many it considered satisfied and
how many checks it found. They are a record of that moment, not a status.

## What these files are not

- **Not status.** The status of a ticket lives on the external board, per this
  repository's rule that task state stays off repository Markdown. Nothing here
  says whether a ticket is open, done or blocked, and the files record no
  pull-request linkage of their own: `provenance.pr` and `provenance.head_sha`
  are `null` in every file. How the files themselves arrived, and what happened
  to the tickets afterwards, is history and board state — neither is asserted
  here.
- **Not inputs.** No script, test, gate or workflow reads `contract/`; the
  `contract-fixtures/` directory next door is a different thing and *is* read by
  both platforms' tests.
- **Not generated here.** `scripts/` contains no writer for these files; they
  arrive from the archiving process that owns the schema.

If a file here and the ticket on the board disagree, the board is current and
this directory is a record of what the contract said when it was archived.
