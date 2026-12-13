# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind.Meet do
  @moduledoc """
  The core pipe kind `meet`: the way one trigger's line joins another trigger's line at one of its
  groups, so a run from that trigger goes on there. It writes nothing and compiles to a plain edge,
  as `always` does.

    * It goes from one trigger's line into another's (rule 3); a meet inside one line is refused,
      and several lines may meet at one group. The group it enters stays in its own line only
      (`MishkaAutomation.Workflow.Draft.lines/1` walks no meet), so a run from the line it leaves
      never runs that line's groups before it.
    * A line leaves to another line once, from its last group: the group it leaves has no other
      pipe onwards but its failure paths and loops (rule 4). It has no `max_visits`, and a meet
      that would make a loop is refused as every loop without a cap is.
    * At the group it enters the run goes on at once; it never waits for the other line (rule 7).
      Waiting for several ways in stays the job of the Join step.

  The Builder offers it only for a pipe drawn across lines, and every other kind only for one
  inside a line (`MishkaAutomation.PipeKind.meets?/1`).

  One meet is one pipe from one group to one group: it never fans into several, though several
  meets may enter one group. Its badge names the group it enters, "Joins Check the request"
  (`words/1`, cut to 28 letters by `MishkaAutomation.PipeKind.fit/1`, the whole text in the
  badge's title), so four starts that meet one group read as four pipes to the same place.
  """
  use MishkaAutomation.PipeKind,
    key: "meet",
    label: "Joins another line",
    summary: "A run from this line goes on in another trigger's line, without waiting.",
    tone: "plain",
    icon: "flow",
    make_words: "Make it join the other line",
    made_words: "Joined the other line",
    meets?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.PipeKind

  @impl true
  def offered?(_pipe, ctx), do: ctx[:meets?] == true and ctx[:back?] != true

  @impl true
  def apply(_pipe, _params, _ctx), do: {:ok, %{}}

  @impl true
  def badge(_pipe, ctx), do: ctx |> Map.get(:target) |> words() |> PipeKind.fit()

  @doc """
  The whole words of a meet that enters the group named `target`: "Joins Check the request", or
  "Joins another line" when the group has no name.
  """
  @spec words(String.t() | nil) :: String.t()
  def words(target) when is_binary(target) and target != "",
    do: plain("default", gettext_noop("Joins {$group}"), group: target)

  def words(_target), do: gettext("Joins another line")
end
