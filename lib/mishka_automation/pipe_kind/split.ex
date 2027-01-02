# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind.Split do
  @moduledoc """
  The core pipe kind `split`, shown as "At the same time": a run takes every such pipe out of a
  group at once, each one a way of its own (`MishkaAutomation.Workflow.Splits`, ADR 0109). It writes
  nothing: what the ways wait for where they meet, and what a failed one does, are the rules of the
  group they leave (`rules.ways`). It is drawn teal by default, so two ways at once never read as two
  paths of which a run takes one.
  """
  use MishkaAutomation.PipeKind,
    key: "split",
    label: "At the same time",
    summary:
      "The run takes this way together with the other ways like it, not one after the other.",
    tone: "teal",
    icon: "route",
    make_words: "Make it run at the same time",
    made_words: "Made it run at the same time",
    splits?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true and ctx[:meets?] != true

  @impl true
  def apply(_pipe, _params, _ctx), do: {:ok, %{}}

  @impl true
  def badge(_pipe, _ctx), do: gettext("At the same time")
end
