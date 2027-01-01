# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.ToolNeeds do
  @moduledoc """
  What a tool's page says of the workflows that cannot run without it (#348,
  `MishkaAutomation.Engine.Needs.Waiters`): before it is turned off or set to Never, that their new
  starts will wait (`before/1`); while it does not run, which wait and how many starts (`waits/1`); and
  once it runs again, that they go on (`on_again/1`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Engine.Needs.Waiters
  alias MishkaAutomation.WaitReason
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Needs, as: Story

  @doc "Who needs the tool `name` in `scope`, one site's id or a master for every site (`MishkaAutomation.Hub.Numbers.scope/2`)."
  @spec read(String.t(), MishkaAutomation.Hub.Numbers.scope()) :: Waiters.t()
  def read(name, scope), do: Waiters.of(need(name), scope)

  @doc "Why the tool `name` does not run on `site_id`, for `viewer`; `[]` when it runs, with no query then."
  @spec said(String.t(), String.t() | nil, map() | nil) :: [WaitReason.Said.t()]
  def said(_name, nil, _viewer), do: []

  def said(name, site_id, viewer),
    do: [need(name)] |> Needs.missing(site_id) |> Needs.said(site_id, viewer)

  defp need(name), do: "tool:" <> name

  @doc "Whether `run` waits, or waited to start, for the tool `name`."
  @spec waits?(map(), String.t()) :: boolean()
  def waits?(%{needs: needs}, name) when is_list(needs), do: need(name) in needs
  def waits?(_run, _name), do: false

  @doc "What a person reads before the tool stops running on the site, of the workflows that need it."
  @spec before(Waiters.t()) :: String.t()
  def before(%{live: 0}),
    do:
      gettext(
        "A run that reaches it waits at that step, for its workflow's hours at most, and its owner is told. An AI agent goes on without it."
      )

  def before(%{live: count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 live workflow can't run without it. Its new starts will wait}}\n* {{{$count} live workflows can't run without it. Their new starts will wait}}",
        count: count
      ) <>
        " " <>
        gettext(
          "until it runs again, for the workflow's hours at most, and the owner is told. A run under way waits at the step. An AI agent goes on without it."
        )

  @doc "What a person reads once the tool runs again: how many starts and runs go on; nil for none."
  @spec on_again(Waiters.t()) :: String.t() | nil
  def on_again(%{starts: 0, runs: 0}), do: nil
  def on_again(%{starts: starts, runs: 0}), do: starts_go_on(starts)
  def on_again(%{starts: 0, runs: runs}), do: runs_go_on(runs)

  def on_again(%{starts: starts, runs: runs}),
    do: starts_go_on(starts) <> " " <> runs_go_on(runs)

  defp starts_go_on(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 start goes on.}}\n* {{{$count} starts go on, in order.}}",
        count: count
      )

  defp runs_go_on(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 run goes on from its step.}}\n* {{{$count} runs go on from their step.}}",
        count: count
      )

  @doc """
  The band of a tool that does not run while workflows need it: how many starts and runs wait, why
  (left out with `story?` false, where the band above says it), and the workflows, each a link.
  """
  attr(:needed, :map, required: true, doc: "of `read/2`")
  attr(:said, :list, required: true, doc: "of `said/3`")
  attr(:site_id, :string, default: nil)
  attr(:story?, :boolean, default: true)

  @spec waits(map()) :: Phoenix.LiveView.Rendered.t()
  def waits(assigns) do
    ~H"""
    <section
      :if={@said != [] and (@needed.live > 0 or @needed.waiting > 0)}
      class="mk-in flex flex-wrap items-start gap-3 rounded-2xl border border-[#f0e1b8] bg-[#fffdf6] px-[18px] py-3.5"
      data-testid="tool-waits"
    >
      <span class="flex h-9 w-9 flex-none items-center justify-center rounded-[10px] bg-[#fbf0e3] text-[#8a5a00]">
        <Components.glyph name="pause" size={17} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div
          class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}
          data-testid="tool-waits-title"
        >
          {title(@needed)}
        </div>
        <div class="text-[#5c5a54]">
          <Story.story :if={@story?} said={@said} site_id={@site_id} />
          <ul
            :if={@needed.workflows != []}
            class="m-0 mt-1.5 flex list-none flex-col gap-1 p-0"
            data-testid="tool-waits-list"
          >
            <li
              :for={workflow <- @needed.workflows}
              class="flex flex-wrap items-baseline gap-x-2 text-[12.5px] font-medium"
              data-testid="tool-waits-workflow"
            >
              <.link
                navigate={Routes.workflow_path(workflow.id)}
                class="font-bold text-[#4f4bcc] no-underline [overflow-wrap:anywhere]"
              >
                {workflow.name}
              </.link>
              <span>{held(workflow)}</span>
            </li>
          </ul>
          <p
            :if={@needed.waiting > length(@needed.workflows)}
            class="m-0 mt-1 text-[12.5px] font-medium"
            data-testid="tool-waits-more"
          >
            {gettext("and {$count} more workflows",
              count: @needed.waiting - length(@needed.workflows)
            )}
          </p>
        </div>
      </div>
      <Components.action_button
        :if={@needed.starts + @needed.runs > 0}
        navigate={Routes.runs_path(state: "needs")}
        data-testid="tool-waits-runs"
      >
        {gettext("Show the runs that wait")}
      </Components.action_button>
    </section>
    """
  end

  defp title(%{starts: 0, runs: 0, live: count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{New starts of 1 workflow will wait for it}}\n* {{New starts of {$count} workflows will wait for it}}",
        count: count
      )

  defp title(needed), do: gettext("{$what} for it", what: held(needed))

  defp held(%{starts: starts, runs: runs}) do
    [if(starts > 0, do: starts_wait(starts)), if(runs > 0, do: runs_wait(runs))]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> gettext("New starts will wait")
      parts -> Enum.join(parts, ", ")
    end
  end

  defp starts_wait(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 start waits}}\n* {{{$count} starts wait}}",
        count: count
      )

  defp runs_wait(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 run waits at its step}}\n* {{{$count} runs wait at their step}}",
        count: count
      )
end
