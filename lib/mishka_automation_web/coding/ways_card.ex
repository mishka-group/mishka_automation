# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.WaysCard do
  @moduledoc """
  "Use your own agent in a workflow, instead of the API" (#40) on the page Coding agents: the two ways
  a step of a workflow reaches a person's own agent. The runner's is drawn pale while no machine of the site
  starts agents, with what is missing (`MishkaAutomation.Coding.Dispatch.Ready.kinds/1`).

  ## Test ids

  `coding-ways`, each `coding-way` (`data-way`), `coding-way-copy`,
  `coding-way-later`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  attr(:command, :map, required: true, doc: "`Pairing.connect/1`'s, nil on All sites")

  attr(:runner, :any,
    required: true,
    doc: "`Dispatch.Ready.kinds/1`'s for a machine with a runner"
  )

  @doc "The card."
  def card(assigns) do
    assigns = assign(assigns, :ways, ways(assigns.runner))

    ~H"""
    <Components.card
      icon="spark"
      title={gettext("Use your own agent in a workflow, instead of the API")}
      sub={
        gettext(
          "In the builder, Generate, Extract, Classify and Answer from notes have \"Who does the work\": pick \"My own agent\" and that step runs on your machine. The step Coding agent gives it a whole task."
        )
      }
      more={gettext("Set it on a step")}
      more_navigate={Routes.workflows_path()}
      testid="coding-ways"
    >
      <div class="grid grid-cols-2 gap-3 max-[980px]:grid-cols-1">
        <div
          :for={way <- @ways}
          class={[
            "flex min-w-0 flex-col rounded-[14px] border px-4 py-3.5",
            (way.why && "border-dashed border-[#dcdad3] bg-[#fcfbf9]") ||
              "border-[#ecebe6] bg-[#faf9f6]"
          ]}
          data-testid="coding-way"
          data-way={way.key}
        >
          <div class="flex items-center gap-2.5">
            <span class={[
              "flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px]",
              (way.why && "bg-[#f2f1ec] text-[#6f6d68]") || "bg-[#e9f6ef] text-[#177a53]"
            ]}>
              <Components.glyph name={way.icon} size={16} />
            </span>
            <div class="min-w-0 flex-1">
              <h3 class={[
                "m-0 text-[15px] font-semibold",
                Components.space_font(),
                (way.why && "text-[#5c5a54]") || "text-[#17161a]"
              ]}>
                {way.name}
              </h3>
              <div class="text-[11.5px] font-medium text-[#6f6d68]">{way.sub}</div>
            </div>
            <span class={[
              "flex-none whitespace-nowrap rounded-full px-2.5 py-1 text-[11px] font-bold",
              (way.why && "bg-[#f2f1ec] text-[#6f6d68]") || "bg-[#edf7f1] text-[#177a53]"
            ]}>
              {way.pill}
            </span>
          </div>

          <ol class="mt-3 mb-0 flex list-none flex-wrap items-center gap-1.5 p-0">
            <li
              :for={{step, index} <- Enum.with_index(way.steps)}
              class="inline-flex items-center gap-1.5"
            >
              <span :if={index > 0} class="text-[11px] text-[#8a877f]" aria-hidden="true">›</span>
              <span class="rounded-full border border-[#ecebe6] bg-white px-2.5 py-1 text-[11px] font-bold text-[#5c5a54]">
                {step}
              </span>
            </li>
          </ol>

          <div class="mt-auto pt-3">
            <div class="flex flex-wrap items-center gap-2.5 border-t border-[#ecebe6] pt-3">
              <dl class="m-0 grid min-w-[240px] flex-1 grid-cols-3 gap-2.5">
                <div :for={{label, value} <- way.facts} class="min-w-0">
                  <dt class="text-[10px] font-bold uppercase tracking-[0.08em] text-[#6f6d68]">
                    {label}
                  </dt>
                  <dd class="m-0 mt-0.5 text-[12px] font-bold text-[#17161a]">{value}</dd>
                </div>
              </dl>
              <Components.action_button
                :if={way.key == "pull" and @command}
                variant={:secondary}
                icon="copy"
                phx-click={LivePage.copy(@command.command)}
                data-testid="coding-way-copy"
              >
                {gettext("Copy the command")}
              </Components.action_button>
            </div>
            <p
              :if={way.why}
              class="mt-2 mb-0 text-[11.5px] font-bold text-[#6f6d68]"
              data-testid="coding-way-later"
              data-role="later"
            >
              {way.why}
            </p>
          </div>
        </div>
      </div>

      <p class="mt-3 mb-0 text-[11.5px] font-medium leading-[1.5] text-[#6f6d68]">
        {gettext(
          "Your agent works through the hub, so the tool policy and the log are the same as with an API model. If no machine takes the step in time, an AI step uses the API model or stops, as the step says, and a Coding agent step ends as late."
        )}
      </p>
    </Components.card>
    """
  end

  defp ways(runner) do
    none = gettext("None")

    [
      %{
        key: "pull",
        icon: "laptop",
        name: gettext("Your agent pulls the step"),
        sub: gettext("MCP mode · you start the agent yourself"),
        pill: gettext("Your own login"),
        why: nil,
        steps: [
          gettext("The run waits at the step"),
          gettext("It shows as a task in your agent"),
          gettext("The agent claims it and works"),
          gettext("It submits, the step checks the answer")
        ],
        facts: [
          {gettext("Signs in with"), gettext("Your own login, plan or key")},
          {gettext("Someone must be there"), gettext("Yes, you start the agent")},
          {gettext("Cost on the site key"), none}
        ]
      },
      %{
        key: "runner",
        icon: "plug",
        name: gettext("The runner sends it to your machine"),
        sub: gettext("A paired machine · nobody has to be there"),
        pill: gettext("Unattended"),
        why: lacks(runner),
        steps: [
          gettext("The run reaches the step"),
          gettext("A signed task goes to your runner"),
          gettext("The runner starts the agent"),
          gettext("The result returns, the server checks")
        ],
        facts: [
          {gettext("Signs in with"), gettext("A key on that machine, which pays")},
          {gettext("Someone must be there"), gettext("No")},
          {gettext("Cost on the site key"), none}
        ]
      }
    ]
  end

  defp lacks({:error, why}), do: why
  defp lacks(_ready_or_not_read), do: nil
end
