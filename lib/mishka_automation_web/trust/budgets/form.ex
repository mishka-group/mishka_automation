# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Budgets.Form do
  @moduledoc """
  The window of **New budget** and **Budget of <name>** on Trust and budgets (#267, #37): the
  gervaz form `MishkaAutomation.Trust.BudgetForm` in the design's window, with its foot note "A
  budget is raised by the owner of the level above it. Its own owner may lower it." and **Save
  the budget**, and the toast each save says.

  Other pages open the same form on Trust and budgets through its address (`path/1`): Workflows'
  selection bar (#28) with the picked workflows, One workflow's Trust tab (#56) and One person
  (#62) with theirs, and a budget row with its budget.

  ## Test ids

  `trust-budget-window`, `trust-budget-save`, `trust-budget-cancel`, `trust-budget-delete`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Spend.Gate
  alias MishkaAutomation.Spend.Page, as: Money
  alias MishkaAutomation.Trust.BudgetForm
  alias MishkaAutomationWeb.{Components, Meanwhile, Routes, UIAdapter}
  alias MishkaAutomationWeb.Trust.Budgets.Cells
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.UIAdapters.Tailwind

  @window "trust-budget-window"

  @doc "The window's id."
  @spec id() :: String.t()
  def id, do: @window

  @doc """
  The address of Trust and budgets that opens the budget form: `:new`, or what it is for
  (`workflows: [id]`, `person: id`, `team: id`, `project: id`), or one budget to change (`budget: id`).
  """
  @spec path(:new | keyword()) :: String.t()
  def path(:new), do: Routes.trust_path(budget: "new")

  def path(workflows: ids) when is_list(ids),
    do: Routes.trust_path(budget: "new", workflows: Enum.join(ids, ","))

  def path(person: id), do: Routes.trust_path(budget: "new", person: id)
  def path(team: id), do: Routes.trust_path(budget: "new", team: id)
  def path(project: id), do: Routes.trust_path(budget: "new", project: id)
  def path(budget: id), do: Routes.trust_path(budget: id)

  @doc """
  What the form of a new budget starts with: the site the person works on (a master's picked
  one), what the address names it for (`picked`: a map of `:scope` and the picked ids), and what
  it says of that site (`site_hints/2`). A master on All sites has no site yet, so no hint.
  """
  @spec new_defaults(map(), map()) :: map()
  def new_defaults(user, picked \\ %{}) do
    %{
      site_id: user.site_id,
      scope: picked[:scope] || "workflow",
      workflow_ids: picked[:workflow_ids] || [],
      project_id: picked[:project_id],
      team_id: picked[:team_id],
      person_id: picked[:person_id]
    }
    |> Map.merge(site_hints(user, user.site_id))
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  @doc """
  What New budget says of the site `site_id` as `user` reads it, read by the form itself whichever
  view of the page it opens from: `left`, what the site's month budget leaves (Amount's help), and
  `site_note`, the note of the scope The site. Both nil with no site (a master on All sites until
  they pick one), and `left` nil while the site has no month budget. One query
  (`MishkaAutomation.Spend.Budgets.site_month/3`), none with no site.
  """
  @spec site_hints(map(), String.t() | nil) :: %{
          left: String.t() | nil,
          site_note: String.t() | nil
        }
  def site_hints(_user, nil), do: %{left: nil, site_note: nil}

  def site_hints(user, site_id) do
    month = MishkaAutomation.Spend.Budgets.site_month(site_id, user)
    %{left: left(month), site_note: site_note(site_id, month)}
  end

  @doc """
  What the form of one budget starts with: its id, amount, limits and warning line, what it spent,
  and the note that its scope cannot be changed, with the reason of its last change. Why starts
  empty, for the reason of this one. `budget` is read with `spent` and
  `name` (`MishkaAutomation.Budget :rows`).
  """
  @spec change_defaults(map()) :: map()
  def change_defaults(budget) do
    %{
      budget_id: budget.id,
      opened: budget |> BudgetForm.Save.kept() |> MishkaAutomation.Meanwhile.opened(),
      site_id: budget.site_id,
      scope: Atom.to_string(budget.scope),
      period: Atom.to_string(budget.period),
      amount: number(budget.cap),
      warn_at: to_string(budget.warn_at),
      at_limit: Atom.to_string(budget.at_limit),
      per_run: budget.per_run && number(budget.per_run),
      per_loop: budget.per_loop && to_string(budget.per_loop),
      spent: counted(Cells.spent(budget)),
      unpriced: Cells.unpriced?(budget),
      about: budget |> about() |> with_why(budget.why)
    }
  end

  # What Amount's help holds a smaller amount against; nil while the budget has counted nothing.
  defp counted(spent) do
    if Decimal.lt?(spent, Decimal.new("0.01")), do: nil, else: Money.money(spent)
  end

  @doc """
  The question before `budget` is deleted: which budgets still hold its calls
  (`MishkaAutomation.Trust.BudgetForm.covered/1`), or that nothing limits them any more.
  """
  @spec delete_question(map()) :: keyword()
  def delete_question(budget) do
    covered = BudgetForm.covered(budget)

    [
      title: gettext("Delete the budget of {$name}?", name: Cells.short_name(budget)),
      body:
        still_held(covered) <>
          " " <>
          gettext(
            "The runs that wait for room in it go on. What it spent is still counted. This cannot be taken back."
          ),
      tone: if(covered == [], do: :danger, else: :warn),
      confirm_label: gettext("Delete it"),
      cancel_label: gettext("Cancel")
    ]
  end

  defp still_held([]),
    do: gettext("No other budget covers its model calls, so nothing limits what they spend.")

  defp still_held(budgets),
    do:
      gettext("Its model calls are still held by {$budgets}.",
        budgets: Enum.map_join(budgets, ", ", &Gate.named/1)
      )

  defp number(decimal), do: decimal |> Decimal.normalize() |> Decimal.to_string(:normal)

  defp with_why(about, nil), do: about
  defp with_why(about, why), do: about <> " " <> gettext("Its last change: {$why}", why: why)

  defp about(%{scope: :site}),
    do: gettext("The site. The scope of a budget cannot be changed. Make a new budget instead.")

  defp about(budget),
    do:
      gettext(
        "{$kind}: {$name}. The scope of a budget cannot be changed. Make a new budget instead.",
        kind: kind_word(budget.scope),
        name: Cells.short_name(budget)
      )

  defp kind_word(:workflow), do: gettext("A workflow")
  defp kind_word(:project), do: gettext("A project")
  defp kind_word(:team), do: gettext("A team of bots")
  defp kind_word(:person), do: gettext("A person")

  defp left(%{cap: %Decimal{}, left: %Decimal{} = left}), do: Money.money(left)
  defp left(_month), do: nil

  defp site_note(site_id, %{cap: %Decimal{} = cap}),
    do:
      gettext(
        "The site budget is the ceiling for everything on {$site}. It is {$cap} a month now. Saving here asks before it replaces it.",
        site: name_of(site_id),
        cap: Money.money(cap)
      )

  defp site_note(site_id, _month),
    do:
      gettext(
        "The site budget is the ceiling for everything on {$site}. It has none yet: until it has one, only the other budgets hold.",
        site: name_of(site_id)
      )

  @doc "The name of the site a person works on, from memory (no query); nil on All sites."
  @spec site_name(map()) :: String.t() | nil
  def site_name(%{site_id: site_id}) when is_binary(site_id), do: name_of(site_id)
  def site_name(_master), do: gettext("the site")

  defp name_of(site_id) do
    case MishkaCmsCore.Runtime.States.SiteState.get(site_id) do
      {:ok, %{name: name}} -> name
      _gone -> gettext("this site")
    end
  end

  @doc "The toast of a save, `{tone, text}`, as the board words each outcome."
  @spec toast(BudgetForm.t() | map()) :: {:ok | :info, String.t()}
  def toast(%{outcome: :existed} = saved),
    do:
      {:info,
       gettext("There was a budget for {$name} already. It is {$amount} now.",
         name: saved.name,
         amount: Money.money(saved.amount)
       )}

  def toast(%{outcome: :lifted} = saved),
    do:
      {:ok,
       gettext("{$name} has {$amount} now. Its budget hold is lifted.",
         name: saved.name,
         amount: Money.money(saved.amount)
       )}

  def toast(%{outcome: :site, period: :day} = saved),
    do: {:ok, gettext("The site budget is {$amount} a day.", amount: Money.money(saved.amount))}

  def toast(%{outcome: :site} = saved),
    do: {:ok, gettext("The site budget is {$amount} a month.", amount: Money.money(saved.amount))}

  def toast(%{outcome: :changed, period: :day} = saved),
    do:
      {:ok,
       gettext("The budget of {$name} is {$amount} a day.",
         name: saved.name,
         amount: Money.money(saved.amount)
       )}

  def toast(%{outcome: :changed} = saved),
    do:
      {:ok,
       gettext("The budget of {$name} is {$amount} a month.",
         name: saved.name,
         amount: Money.money(saved.amount)
       )}

  def toast(%{period: :day} = saved),
    do:
      {:ok,
       gettext("A budget of {$amount} a day is set for {$name}.",
         name: saved.name,
         amount: Money.money(saved.amount)
       )}

  def toast(saved),
    do:
      {:ok,
       gettext("A budget of {$amount} a month is set for {$name}.",
         name: saved.name,
         amount: Money.money(saved.amount)
       )}

  @doc """
  The window: `form` is `%{defaults:, title:, sub:}` (nil: closed), with `focus`, the field it opens
  on, when that is not its first one, and `saved_by`, what is said when somebody else saved the budget
  while it is open (`MishkaAutomationWeb.Meanwhile.saved_words/2`); `round` remounts the form each time it opens.
  """
  attr(:form, :map, default: nil)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  def window(assigns) do
    ~H"""
    <.budget_window :if={@form} form={@form} round={@round} user={@user} />
    """
  end

  attr(:form, :map, required: true)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  defp budget_window(assigns) do
    assigns = assign(assigns, :form_id, "trust-budget-form-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id="trust-budget-window"
      icon="coin"
      title={@form.title}
      sub={@form.sub}
      request_close={Windows.ask_close("trust-budget-window")}
      class="sm:w-[min(760px,calc(100vw-48px))]"
    >
      <Meanwhile.saved_notice said={@form[:saved_by]} testid="trust-budget-saved-by" class="mb-3" />
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={BudgetForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@form.defaults}
        focus_field={@form[:focus]}
      />
      <:footer>
        <Components.action_button
          :if={@form.defaults[:budget_id]}
          variant={:danger_outline}
          phx-click="budget_delete"
          phx-value-id={@form.defaults[:budget_id]}
          class="flex-none text-[12.5px]!"
          data-testid="trust-budget-delete"
        >
          {gettext("Delete this budget")}
        </Components.action_button>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "A budget is raised by the owner of the level above it. Its own owner may lower it."
          )}
        </span>
        <button
          type="button"
          phx-click={Windows.ask_close("trust-budget-window")}
          class="h-10 rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
          data-testid="trust-budget-cancel"
        >
          {gettext("Cancel")}
        </button>
        <button
          type="submit"
          form={@form_id <> "-form"}
          data-testid="trust-budget-save"
          class={[
            "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95",
            Tailwind.working_class()
          ]}
        >
          <Tailwind.working label={gettext("Saving…")}>
            {gettext("Save the budget")}
          </Tailwind.working>
        </button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
