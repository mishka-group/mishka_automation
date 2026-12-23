# Bulk work and caps of the cluster, 2026-12-23

## Done

- **The caps of memory runs hold for all servers together** (#159, closed, ADR 0049):
  `Memory.Cluster` shares a cap between the nodes and moves places to the node that needs them. No
  query more per start, and no process that every start goes through. `memory/cluster_test.exs` runs
  two real nodes.
- **A bulk action over more than 50 workflows goes on in the background** (part of #143):
  `MishkaAutomation.Bulk`, `BulkWork`, `BulkRow`, `Bulk.Walk` and the page's `BulkBand`. 11 queries
  a workflow, 31 s for 1,000. `bulk_test.exs`, `workflows_page_test.exs`. Two new tables.
  A work that was stopped, an undo too, offers "Go on": the rows it had not reached (`not_reached`).
- **An outage says nothing about a connection's secret** (part of #54, ADR 0020 point 5):
  `Connection.Skips.verdict/1`. `connection/skips_test.exs`.

## Open

- #143: the Broadway part waits for the owner (Options A to D). `MishkaAutomation.Bulk` is taken, so
  its modules need another name. An event over `per_minute` is still lost; holding it needs a limit
  on how many wait, since `per_minute` also bounds what a flooded webhook can write.
- #54: connectors themselves. First question for the owner: HTTP only, or a browser too.

## Gotchas

- `Ash.transact/3` answers `{:ok, value}` and turns `{:error, term}` into an Ash error. In
  `Bulk.Walk` a refusal is told by its error (`InvalidChanges`, `StaleRecord` by its resource).
- Another bulk kind is one entry in `Bulk.kinds/0`, `Bulk.Words` and `Bulk.Walk`; the rows, the band, Stop and Undo
  stay as they are.
- Work of a server that is gone reads as running in Oban for half an hour. `BulkWork` has a beat of
  its own (`beat_at`), and the trigger takes the work over after two minutes.
