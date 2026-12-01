# Changelog

## 0.0.1

- Init
- Together and for-each groups run side by side as branches, joined by a count or all, with a failure rule, a window of branches at once and limits on items, steps and branches; waits, retries and cancel reach inside them.
- A group's modes, join rules and failure rules are plugins; a group's rules take their defaults from the workflow and the app.
- A loop at its cap can take the next pipe instead of failing the run.
- An ended run's Durable records are deleted; no engine job outlives Oban's Lifeline.
- A failed group can run again, then fall back: its failure pipe, carry on, stop, or ask a person; fallbacks are plugins.
- A group can sit inside a group.
- A run, a group and a step can have a time limit, or none; a long step can work in checkpointed calls.
- A for-each whose steps never wait runs its items in chunks of 50.
