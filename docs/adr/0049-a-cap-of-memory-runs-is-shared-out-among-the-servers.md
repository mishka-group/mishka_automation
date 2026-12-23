# 49. A cap of memory runs is shared out among the servers

2026-12-23. #159. Changes the "Caps hold for a node" consequence of ADR 0017.

## Why

Every cap of memory runs was counted on each server for itself, so with three servers a site that
may run 100 at once ran 300, and a workflow that may run once at a time ran three times. A memory run
is chosen because it costs no database query, so the count cannot live in a row, and ten thousand
starts a second must not go through one process.

## The decision

1. **Each server owns a part of every cap, and the parts add up to it.** A start inside its own
   server's part is one table write, as before, and asks nobody. With one server the part is the cap.
2. **A server whose part is full borrows.** It asks the others, one after the other, for a free
   place in theirs. A place lent is counted by the lender until the run ends. So a full cap is
   reached wherever the starts land, and never passed: a place exists once.
3. **No process stands between.** The question runs in a process of its own on the server asked,
   against its table, so any number are answered side by side.
4. **A full cap is remembered for 25 ms**, so refused starts do not each ask every server.
5. **What does not divide moves from key to key**: a cap of 1 is another server's for each workflow.
6. **What is counted so**: a workflow's own cap, a site's runs at once and its starts a second, and
   the calls a minute of a connection used in memory. A server's own cap stays that server's.
7. **What is lost comes back.** The places of a server that leaves are free at once. A place whose
   answer or return got lost is found by the lender, which asks each minute what is still held.

## What it does not promise

- **While a server joins**, the runs already going stay. For as long as they run there can be more
  than the cap: at most what the older servers hold above their new part, so with a second server at
  most half the cap more, and never longer than one run may take (`memory.max_run_ms`).
- **Servers that cannot see each other** each hold the whole cap, as each believes it is alone. So
  do servers that are not joined in one Erlang cluster at all.

## The cost, in numbers

- A start in its own part: no message and no query, only the one write to the server's own table
  that counted it before.
- A start past it: one question to one server when that one has room, at most one to each other server
  when none has. Never a query.
- A site's cap is still at most one server's share (`memory_share`), so a site
  that ran three times its cap on three servers now runs its cap, until a person raises it.

## Not chosen

- A cap divided by the number of servers and no more: the starts of a webhook land where the load
  balancer sends them, and a cap of 1 would refuse two of three calls with nothing running.
- Counting what the others said a second ago: at a thousand starts a second a cap of 100 is passed
  ten times before the next word.
- One owner of the count for each site: every start of a busy site would wait for one process.
- A row in the database: a memory run makes no query.

`test/mishka_automation/memory/cluster_test.exs` runs two real nodes.
