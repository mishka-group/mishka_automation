# Handoff: a run goes several ways at the same time

2027-01-01, the first part of [#453](https://github.com/mishka-group/mishka_automation/issues/453): the draft, the checks and the
engine. The design and its reasons: [ADR 0109](../adr/0109-a-group-sends-its-run-several-ways-at-once.md). The next part is the
builder.

- **Done**:
  - The pipe kind `split` ("At the same time"). Two or more of them out of a group are its ways. They compile into a made
    fan-out and a made join, and the draft comes back with the same arrows.
  - What cannot work is refused on the arrow; what may surprise is said at publish.
  - A group inside a branch reads what its branch answered before it.
- **For the builder**:
  - An arrow is `{"from", "to", "kind": "split"}` and nothing more. `PipeKind.splits?/1` asks any kind, a plugin's too.
  - The rules stand in the `rules.ways` of the group the ways leave: `join`, `count`, `on_failure`, `max_parallel`, `time_limit_seconds`,
    `join_options`, `failure_options`. "When the first is done" is `join: "count"` with `count: 1`. An empty one is filled as a group's is
    (`GroupRules.ways/3`).
  - `Workflow.Splits.all(pipes, starts)` says each split's group, its ways (`pipe`, the arrow's place from 1, `first` and `groups`) and
    where they meet (`meets`, nil for nowhere): what the badge at the meeting group and the question there need.
  - The Audit's rules on an arrow are `ways_alone`, `ways_beside`, `ways_twice`, `ways_meet`, `ways_entered`, `ways_left` and `ways_inside`, each with its
    sentence and no fix yet. `ways_alone` can be mended by making the arrow an ordinary one, `ways_beside` by making that arrow a way too.
    The warnings `skipped_read` and `skipped_effect` stand on a step.
  - A second arrow drawn by hand is still made a condition (`Builder.Document`, `path_edge/3`): the question of #453 goes there.
- **For the live view of a run**: the made steps are `<group>__ways__split` and `<group>__ways__join`, both with the group `<group>__ways`.
  `Workflow.Parts.ways?/1` knows such a key and `group_of/1` gives the group a person made. Each way is a branch of the first
  (`branch.gate`), its `key` the part before `__` of the first step of the way.
- **Not built**: the builder's controls, a split in a way ([#454](https://github.com/mishka-group/mishka_automation/issues/454)), ways in memory.
- **Migration**: none.
- **Files for agents**: `CHANGELOG.md`, `GLOSSARY.md`, `TODO.md`, ADR 0109.
