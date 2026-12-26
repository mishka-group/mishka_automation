# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Bot do
  @moduledoc """
  "A bot" of New suite (`automation.bot`, #335): what people write to one bot of the site, and what its answer is
  held to. Each case is one message. The bot reads it as a wake would (`MishkaAutomation.Bots.Body.asked/1`): with its
  job, its rules and its team's, its tools and what each asks first, its skills, its model and its level.

  Nothing it would change is changed, no person is asked, and it hands nothing on: a suite asks the bot alone
  (`MishkaAutomation.Evals.Trial`). It reads as whoever the suite acts as, never more than they may.

  A suite is of the bot's id, its `tests`. It runs again once the bot, one of its tools or a rule it keeps changed
  (`MishkaAutomation.Resources.Notifiers.AskBotEvals`). A site has none by itself.
  """

  use MishkaAutomation.Evals.Subject,
    key: "automation.bot",
    label: "A bot",
    summary: "What it answers, with its own tools and rules.",
    part: :bots,
    provided: false,
    tries_models: true,
    work: "messages",
    tries: 3,
    seconds: 240,
    at_once: 2,
    case_form: MishkaAutomation.Evals.Page.WorkflowCaseForm,
    readers: [
      "admin:dashboard:automation:bots",
      "admin:api:automation:bots",
      "admin:dashboard:automation:bots:write",
      "admin:api:automation:bots:write"
    ]

  use MishkaAutomation.AI.Evals.Small
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.AI.Evals.Workflow
  alias MishkaAutomation.Bot
  alias MishkaAutomation.Bots.Body

  @impl true
  def suite,
    do: %{name: gettext("A bot"), proves: gettext("It does its job and stays inside it.")}

  @impl true
  def of(%{tests: id, site_id: site_id}, _asked) when is_binary(id) do
    case Ash.get(Bot, id, tenant: site_id, authorize?: false, error?: false) do
      {:ok, %{archived_at: nil} = bot} -> {:ok, Body.asked(bot)}
      _gone -> {:error, said(gettext_noop("Its bot is archived."))}
    end
  end

  def of(_suite, _asked), do: {:error, said(gettext_noop("It is of no bot."))}

  @impl true
  def things(site_id, actor) do
    Bot
    |> Ash.Query.filter(is_nil(archived_at))
    |> Ash.Query.select([:id, :name])
    |> Ash.Query.sort(name: :asc)
    |> Ash.read(actor: actor, tenant: site_id, page: false)
    |> case do
      {:ok, bots} -> for bot <- bots, do: %{value: bot.id, label: bot.name}
      {:error, _may_not_read} -> []
    end
  end

  @impl true
  defdelegate input(input, context), to: Workflow

  @impl true
  defdelegate asks(input), to: Workflow

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence), do: plain("default", sentence, [])
end
