# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Month do
  @moduledoc """
  What the evals of a site may spend in a month (#334): "Evals may spend at most a month" of the site
  limits (`MishkaAutomation.Settings.SiteLimits.eval_month/1`), less what its runs and its prompts in shadow
  (`MishkaAutomation.PromptShadow`) cost since the first day of the month in the site's own time zone.

  It holds every run that pays a model, whatever asked it, beside the cap of its suite and of its night
  (`MishkaAutomation.Evals.Runner`). Once it is used a night's suites end without asking, and a run
  before a publish says "Not checked". Runs that go on at the same moment each see what was left as they
  began, so together they may pass it by less than their own caps.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{EvalRun, PromptShadowAnswer}
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.Workflow.Trust

  @doc "What is left of the month of `site_id`, never under zero. Two queries."
  @spec left(String.t()) :: Decimal.t()
  def left(site_id),
    do: site_id |> SiteLimits.eval_month() |> Decimal.sub(spent(site_id)) |> Decimal.max(0)

  # What its eval runs and its prompts in shadow cost this month, in US dollars.
  defp spent(site_id) do
    since = Trust.month_start(site_id)
    Decimal.add(cost(EvalRun, since, site_id), cost(PromptShadowAnswer, since, site_id))
  end

  defp cost(resource, since, site_id) do
    resource
    |> Ash.Query.filter(inserted_at >= ^since and not is_nil(cost))
    |> Ash.sum!(:cost, tenant: site_id, authorize?: false, default: Decimal.new(0))
  end

  @doc "Whether the month of `site_id` is used up; never for all sites together (nil)."
  @spec used_up?(String.t() | nil) :: boolean()
  def used_up?(nil), do: false
  def used_up?(site_id), do: Decimal.eq?(left(site_id), 0)

  @doc "Why a run held by the month could not ask, as it is kept."
  @spec sentence(String.t()) :: String.t()
  def sentence(limit),
    do:
      plain(
        "default",
        gettext_noop("The ${$limit} that evals may spend in a month is used."),
        limit: limit
      )
end
