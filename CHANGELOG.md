# Changelog

## 0.0.1

- Init
- Together and for-each groups run side by side as branches, joined by a count or all, with a failure rule, a window of branches at once and limits on items, steps and branches; waits, retries and cancel reach inside them.
- A group's modes, join rules and failure rules are plugins; a group's rules take their defaults from the workflow and the app.
- A loop at its cap can take the next pipe instead of failing the run.
- An ended run's Durable records are deleted; no engine job outlives Oban's Lifeline.
