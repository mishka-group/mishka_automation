<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The seam of push mode (#24, ADR 0072), and the failure path for every failure

## The seam

- Shapes on the site: `Coding.Envelope`, `Coding.Order`, `Coding.Machines.Hello`, `Coding.Report`. On the runner:
  `Envelope`, `Order`, `Shape`, and the sums in `Try`. One file of each in `test/fixtures/coding/`, read by the
  tests of both sides.
- To change the envelope's file, make a new key pair, sign the new body and keep only the public key.
- **Not built on it yet.** The site makes no envelope for an agent, has no route for reports and sends no order
  with an id. The runner's `Try` keeps `tokens`, `spent` and `refused` empty until its door counts. Its hello
  leaves out `programs` until an adapter can say version, model and key. It does not know a `push` and says so
  in its log, without naming it as done. The shape of a push's own work belongs to the piece that pushes.
- `done` is kept in the memory of the runner. A runner that starts anew carries out an order again that the site
  still sends; for `restart` that is one more restart.
- A task without a repository gets an empty folder on the runner.

## "If it does not go well"

- `on: "any_failure"` of a pipe (`PipeKind.any_failure/0`). `Workflow.Draft` makes one edge for each failing
  outcome of the group's last step that no other plain pipe names. In a group that tries again, `error` stays
  the group's, and its last fallback leads to the pipe.
- The engine, the Audit and the run page know nothing of it: they see edges.
- The board draws no choice of an outcome. The choice stands in the Pipe tab's "When the step before it ends",
  first in the list, only where a step has failures of its own.
