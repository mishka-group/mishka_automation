# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WaitReason do
  @moduledoc """
  A reason why a workflow's starts wait (#348, ADR 0055): something a step cannot run without that
  the site does not give now. The core has four. `tool` (`MishkaAutomation.WaitReason.Tool`): the tool of
  a "Use a CMS tool" step is off, never allowed here, a person's only, or gone. `connection`
  (`MishkaAutomation.WaitReason.Connection`): a connection is refused, and the workflow keeps its starts
  waiting. `answer` (`MishkaAutomation.WaitReason.Answer`): the service of a step answers another way than
  its good answers, and a person is asked. `workflow` (`MishkaAutomation.WaitReason.Workflow`): the
  workflow a step runs is archived, paused, never published or gone. An extension adds its own on `"automation:wait_reasons"` (`MishkaAutomation.Plugins`):

      defmodule Shop.WaitReason.OpenHours do
        use MishkaAutomation.WaitReason,
          key: "shop.open_hours",
          label: "The shop is closed",
          summary: "A step that calls the warehouse waits while nobody is there."

        @impl true
        def needs(%{"type" => "shop.warehouse"}), do: ["warehouse"]
        def needs(_step), do: []

        @impl true
        def missing(["warehouse"], site_id),
          do: if(Shop.Hours.open?(site_id), do: %{}, else: %{"warehouse" => :closed})

        @impl true
        def short("warehouse", :closed), do: "the warehouse is closed"

        @impl true
        def said(held, _asker) do
          for {name, state} <- held do
            %{what: short(name, state), next: "They go on when it opens at 08:00.", link: "/admin/shop"}
          end
        end
      end

  A reason is no second queue. `MishkaAutomation.Engine.Needs` asks every installed one:

    * when a version is published, which of its steps need what (`c:needs/1`);
    * when a workflow is started, and before a step runs, what of that is missing (`c:missing/2`). A
      start whose every way needs a missing thing waits as a start over its minute does
      (`MishkaAutomation.Triggers.Waiting`), a run waits at the step;
    * when a page, a notice or a log line says why (`c:short/2`, `c:said/2`).

  `c:missing/2` is on the way of every start of a workflow that needs something, so it reads memory,
  never a table when it can help it. When the thing is back, call
  `changed/0`: what waited goes on at once. Without the
  call it goes on at the next look, within five minutes.

  A reason that raises holds what needs it: nothing runs on a guess. The log names the plugin.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  @typedoc "A step as data, with string keys: its `id`, `type`, `settings`, `checks` and `workflow_id`."
  @type step :: %{String.t() => term()}

  @typedoc "How a missing thing stands, the reason's own word for it; `:unknown` is the engine's when the reason raised."
  @type state :: term()

  guardedstruct do
    callback :needs, [step :: step()], [String.t()],
      doc:
        "The names of what `step` cannot run without, `[]` for a step it says nothing about. Pure."

    callback :missing, [names :: [String.t()], site_id :: String.t()], %{String.t() => state()},
      doc: "Of `names`, those the site does not give now, each with how it stands."

    callback :short, [name :: String.t(), state :: state()], String.t(),
      doc: """
      What is missing as a part of a sentence, with no query and no full stop: `"Publish a post" is
      off`. It stands in a run's log, a notice and a list's row.
      """

    callback :said,
             [
               held :: [{String.t(), state()}],
               asker :: %{site_id: String.t(), viewer: map() | nil}
             ],
             [map()],
             doc: """
             The whole story of each, for a person who opens a page: the fields of
             `MishkaAutomation.WaitReason.Said`, in the order of `held`.
             """

    callback :refresh, [site_id :: String.t()], term(),
      optional: true,
      doc: """
      Reads again what this node remembers of the site, before the engine lets go what waited: the
      change may have been made on another node a moment ago.
      """
  end

  @doc """
  Something a reason reads changed: what waited for it goes on, by a job of its own once the
  transaction this is called in commits.
  """
  @spec changed() :: :ok
  defdelegate changed(), to: MishkaAutomation.Engine.Needs
end
