<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Tasks for runners (#24, ADR 0077)

- `Coding.Dispatch.todo/2` answers a poll: checks, then tasks. `Dispatch.Ready.of/1` says what a machine lacks; the
  pages do not show its sentences yet.
- The runner has to say version 0.1.0 or later. An older one gets rounds of checks and no task.
- `tried` of a task is what is known of its last attempt (`Dispatch.Tried`); `starts` counts the starts in a row.
- The host makes a migration: `starts` and `tried` on the tasks, `programs`, `reach` and `restart_at` on the machines.
- `test/mishka_automation_web/coding/dispatch_test.exs` is the runner over HTTP. No real agent and no real model
  has done a task of a site yet.
- `CodingMachine :restart` is an action without a button yet.
- `push` is `Dispatch.Pushes`: `push`, `push_why` and `push_at` on the tasks, `pushes` on the machines. The runner has to
  say `pushes` in its hello before one goes out.
- Next: the pages.
