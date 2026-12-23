<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# A rule about input, one question for every way to a tool

## Where things are

- `hub/rules.ex` `called/5`: the one question for a call with its input, asked by the hub's door
  (`Hub.Call`) and by a workflow's tool step (`StepType.ToolCall` `stands/4`). `could_be/5` is the
  Audit's, for values only a run knows.
- `tools.ex` `of/1` reads the catalogue's entry, so an operation an extension wrote by hand carries
  its rules in a step too.
- `hub/input_rules_contract_test.exs`: every file that calls a tool has its case. A new one fails
  the test until it has.
- `builder/audit.ex` rule `tool_values`.
- `test/support/blog_desk.ex` has the blog's own rules.

## The line of an email

- The run ends before its email is on its way, so `StepType.SendEmail` writes its `made` line again
  (`StepRun` `:say_made`) when the core's mail events answer (`Hooks.EmailTaken`, `EmailRefused`,
  `EmailNoProvider`), or when the outbox gives up (`c:StepType.undelivered/3`). The email is about
  the step's own record (`StepRun`), which is how its answer finds the line.
- What a later step reads of it (`steps.<id>.output.made`) stays "waiting to be sent".

## Try it

- `Hub.Page.ToolArgs` asks the tool's own action before anything is called
  (`Hub.DryRun.refused/3`), and `Hub.Tryout.refused/2` moves to the first refused field.

## Good to know

- A Lua script step reads only what is marked for scripts, and asks what the site never allows; its
  two Knowledge calls are the same as a Knowledge step's.
- The builder's assistant runs only the builder's own actions, on a draft.
