# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.BudgetForm do
  @moduledoc """
  **New budget** and **Budget of <name>** on Trust and budgets (#267, #37), as mishka_gervaz
  declares them: what it is for (the site, a project, a workflow, a team of bots or a person), the project, the workflows, the team or the
  person (searchable
  pickers that read a page at a time), the amount, the period (a day or a month), what happens when it is reached,
  where the owner is warned, the most one run may spend, how often a loop may go around, and why. A master on All sites picks the
  site first; a master with one site picked and a site admin work on their own site.

  It holds nothing of its own: `:save` writes `MishkaAutomation.Budget` as the person, so its
  policies decide who may set or raise it (the owner of the level above; `Spend.set_refused/2`,
  `Spend.raise_refused/2`), and a refusal is its sentence under the form.

    * a new budget for a thing that has one for the same period already says what that one is and
      saves nothing (`MishkaAutomation.Meanwhile.ask/2`); saved again it changes that one (the toast
      says so), so nobody's budget is replaced unseen and there is never a second one;
    * several workflows at once (the Workflows selection bar) get one budget each;
    * with `budget_id` (the page opens it from a budget row or "Change the site budget") it
      changes everything of that budget but its scope and period.

  The record it answers says what happened, for the page's toast: `outcome` (`:set`, `:existed`,
  `:site`, `:changed` or `:lifted`), the `name` of what it is for, `count` budgets written, the
  `amount` and `period`.

  The page opens it with `defaults`: `budget_id`, `scope`, `period`, `amount`, `at_limit`,
  `warn_at`, `per_run`, `per_loop` and `workflow_ids` as the form starts, and the words it shows: `spent`
  (what the budget spent, for "Budget of <name>"; nil for nothing yet), `unpriced` (whether some of
  its calls have no known price, which it does not count), `left` (what the site's month leaves), `about`
  (the note of a budget whose scope is fixed) and `site_note` (the site budget's note).

  **Delete this budget** (`remove/2`) deletes the one it changes, once the person said yes to a
  question that names what still limits its calls (`covered/1`), or that nothing does.

  ## Queries

  A new budget: one read of the budgets the save would replace (and one of their names when it asks
  first), one write each, one read of their names. A change: one read of the budget with what it spent, one write. Opening New budget reads
  the site's month budget once for its hints (`MishkaAutomationWeb.Trust.Budgets.Form.site_hints/2`,
  again when a master picks a site), and Workflow marks the workflows that have a budget already
  ("has a budget") in the picker's own query.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.FormState

  @scopes [:site, :project, :workflow, :team, :person]
  # What Amount takes, in US dollars. A person's may be nothing at all: they then start no run that
  # costs.
  @least_usd 1
  @least_usd_of_a_person 0
  @most_usd 5000
  @most 50

  @doc "What a new budget may be for on the form: the site, a project, a workflow, a team of bots or a person."
  @spec scopes() :: [atom()]
  def scopes, do: @scopes

  @doc "The most workflows one save sets a budget for."
  @spec most() :: pos_integer()
  def most, do: @most

  mishka_gervaz do
    form do
      identity do
        name :trust_budget
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :budget do
          fields [
            :opened,
            :site_id,
            :scope,
            :project_id,
            :workflow_ids,
            :team_id,
            :person_id,
            :amount,
            :period,
            :at_limit,
            :warn_at,
            :per_run,
            :per_loop,
            :why
          ]

          ui do
            columns 2
          end
        end
      end

      layout do
        notice :about do
          position {:before_group, :budget}
          type :neutral
          content fn state -> state.defaults[:about] end
          show_when &__MODULE__.changing?/1
        end

        notice :site_note do
          position {:after_group, :budget}
          type :neutral
          content fn state -> state.defaults[:site_note] end

          show_when fn state ->
            not changing?(state) and FormState.value(state, :scope, "workflow") == "site" and
              is_binary(state.defaults[:site_note])
          end
        end

        notice :needs_a_look do
          position :before_submit
          type :error
          bind_to :validation

          content &__MODULE__.needs_a_look/1
        end
      end

      fields do
        field :opened, :hidden

        field :budget_id, :hidden

        field :site_id, :relation do
          display_field :name
          search_field :name
          mode :search
          restricted true
          visible &__MODULE__.new?/1

          ui do
            span 2
            label &SiteField.label/0
          end
        end

        field :scope, :choice_cards do
          required true
          default "workflow"
          options &__MODULE__.scope_options/0
          visible &__MODULE__.new?/1
          marks_dirty false

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What is it for?") end
            class "grid grid-cols-1 gap-[9px] sm:grid-cols-5"
          end
        end

        field :project_id, :relation do
          resource MishkaAutomation.Project
          display_field &MishkaAutomationWeb.Pickers.project_label/2
          search_field :name
          mode :search
          load_action :pick
          depends_on :site_id
          load &MishkaAutomationWeb.Pickers.site_projects/2
          visible &__MODULE__.for?(&1, "project")

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the projects by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No project of this site matches") end

            description fn ->
              dgettext("mishka_gervaz", "Every run of a workflow in this project counts.")
            end
          end
        end

        field :workflow_ids, :relation do
          resource MishkaAutomation.Workflow
          display_field &__MODULE__.workflow_label/2
          search_field :name
          mode :search_multi
          load_action :pick
          depends_on :site_id
          load &__MODULE__.workflows/2
          visible &__MODULE__.for?(&1, "workflow")

          ui do
            span 2

            wrapper_class "flex flex-col gap-[5px] [&>label]:order-[-2] [&>[data-invalid]+div]:order-[-1] [&>[data-invalid]+div]:mt-0"

            label fn -> dgettext("mishka_gervaz", "Workflow") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the workflows by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No workflow of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Pick one, or more: each gets a budget of its own, of this amount."
              )
            end
          end
        end

        field :team_id, :relation do
          resource MishkaAutomation.BotTeam
          display_field :name
          search_field :name
          mode :search
          depends_on :site_id
          load &MishkaAutomation.Bots.Page.teams/2
          visible &__MODULE__.for?(&1, "team")

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Team") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the teams by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No team of this site matches") end
            description fn -> dgettext("mishka_gervaz", "Every call of its bots counts.") end
          end
        end

        field :person_id, :relation do
          resource MishkaCmsCore.Accounts.User
          display_field &MishkaAutomationWeb.Pickers.person_label/2
          search_field :email
          mode :search
          load_action :picker_read
          depends_on :site_id
          load &MishkaAutomationWeb.Pickers.site_people/2
          visible &__MODULE__.for?(&1, "person")

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Person") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Search the people by name or address")
            end

            empty_text fn -> dgettext("mishka_gervaz", "No person of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Runs this person starts by hand, the agent on their own machine and the runs of the bots they own."
              )
            end
          end
        end

        field :amount, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Amount") end
            placeholder "20"
            suffix "USD"
            description &__MODULE__.amount_help/1
          end
        end

        field :period, :select do
          default "month"
          options &__MODULE__.period_options/0
          visible &__MODULE__.new?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "For each") end
          end
        end

        field :at_limit, :select do
          default "cheaper"
          options &__MODULE__.at_limit_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "When it is reached") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A held run keeps its place. It goes on when the budget is raised or the period ends."
              )
            end
          end
        end

        field :warn_at, :select do
          default "80"
          options &__MODULE__.warn_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Warn the owner at") end
            description fn -> dgettext("mishka_gervaz", "This sets the mark on the bar.") end
          end
        end

        field :per_run, :number do
          default "0.50"

          ui do
            label fn -> dgettext("mishka_gervaz", "At most, for one run") end
            suffix "USD"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A run that would cost more stops and says so. Empty: no limit for one run."
              )
            end
          end
        end

        field :per_loop, :number do
          default "12"

          ui do
            label fn -> dgettext("mishka_gervaz", "A loop may go around at most") end
            suffix fn -> dgettext("mishka_gervaz", "times") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every loop has a cap. Under this budget one with an AI step goes around no more than this. Empty: only its own cap."
              )
            end
          end
        end

        field :why, :text do
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Why (kept with the change)") end

            placeholder fn ->
              dgettext("mishka_gervaz", "The release week needs more fixes")
            end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
        on_validate &MishkaAutomationWeb.Pickers.site_picked/2
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [
        :opened,
        :budget_id,
        :site_id,
        :scope,
        :project_id,
        :workflow_ids,
        :team_id,
        :person_id,
        :amount,
        :period,
        :at_limit,
        :warn_at,
        :per_run,
        :per_loop,
        :why
      ]

      validate MishkaAutomation.Trust.BudgetForm.Amount

      validate compare(:amount, greater_than_or_equal_to: @least_usd),
        where: [attribute_does_not_equal(:scope, :person)],
        message: dgettext_noop("mishka_gervaz", "At least 1 USD.")

      validate compare(:amount, greater_than_or_equal_to: @least_usd_of_a_person),
        where: [attribute_equals(:scope, :person)],
        message: dgettext_noop("mishka_gervaz", "At least 0 USD.")

      validate compare(:amount, less_than_or_equal_to: @most_usd),
        message: dgettext_noop("mishka_gervaz", "At most 5000 USD.")

      validate compare(:per_run, greater_than_or_equal_to: Decimal.new("0.01")),
        message: dgettext_noop("mishka_gervaz", "At least 0.01 USD.")

      validate compare(:per_run, less_than_or_equal_to: 50),
        message: dgettext_noop("mishka_gervaz", "At most 50 USD.")

      validate compare(:per_loop, greater_than_or_equal_to: 1),
        message: dgettext_noop("mishka_gervaz", "At least once.")

      validate compare(:per_loop, less_than_or_equal_to: 100),
        message: dgettext_noop("mishka_gervaz", "At most 100 times.")

      validate string_length(:why, max: 120),
        message: dgettext_noop("mishka_gervaz", "At most 120 characters.")

      validate MishkaAutomation.Trust.BudgetForm.Picked

      manual MishkaAutomation.Trust.BudgetForm.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What the record was when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :budget_id, :uuid, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :scope, :atom, public?: true, default: :workflow, constraints: [one_of: @scopes]
    attribute :project_id, :uuid, public?: true
    attribute :workflow_ids, {:array, :uuid}, public?: true, default: []
    attribute :team_id, :uuid, public?: true
    attribute :person_id, :uuid, public?: true
    attribute :amount, :decimal, public?: true

    attribute :period, :atom,
      public?: true,
      default: :month,
      constraints: [one_of: [:month, :day]]

    attribute :warn_at, :integer, public?: true, default: 80, constraints: [min: 1, max: 99]

    attribute :at_limit, :atom,
      public?: true,
      default: :cheaper,
      constraints: [one_of: [:cheaper, :hold, :ask]]

    attribute :per_run, :decimal, public?: true
    attribute :per_loop, :integer, public?: true
    attribute :why, :string, public?: true

    attribute :outcome, :atom do
      public? true
      constraints one_of: [:set, :existed, :site, :changed, :lifted]
      description "What the save did, for the page's toast."
    end

    attribute :name, :string, public?: true, description: "The name of what it is for."
    attribute :count, :integer, public?: true, description: "How many budgets it wrote."
  end

  @doc "Whether the form makes a new budget (no `budget_id` in its defaults)."
  @spec new?(map()) :: boolean()
  def new?(state), do: not changing?(state)

  @doc "Whether the form changes one budget (`budget_id` in its defaults): its scope is fixed."
  @spec changing?(map()) :: boolean()
  def changing?(state), do: is_binary(state |> Map.get(:defaults, %{}) |> Map.get(:budget_id))

  @doc ~s|Whether the new budget's scope is `scope` (`"project"`, `"workflow"`, `"team"`, `"person"`).|
  @spec for?(map(), String.t()) :: boolean()
  def for?(state, scope), do: new?(state) and FormState.value(state, :scope, "workflow") == scope

  @doc """
  The banner over Save after a refused save: how many fields have an error under them, so it
  never says one while two are flagged; only that nothing was saved when the refusal is the
  form's own (a policy's sentence under the form).
  """
  @spec needs_a_look(map()) :: String.t()
  def needs_a_look(state) do
    case flagged(state) do
      0 ->
        dgettext("mishka_gervaz", "Nothing was saved.")

      count ->
        dgettext(
          "mishka_gervaz",
          ".input {$count :number}\n.match $count\none {{One field needs a look. Nothing was saved.}}\n* {{{$count} fields need a look. Nothing was saved.}}",
          count: count
        )
    end
  end

  defp flagged(%{errors: errors}) when is_map(errors),
    do:
      Enum.count(errors, fn {field, messages} -> field != :base and messages not in [nil, []] end)

  defp flagged(_state), do: 0

  @doc """
  The workflows Workflow offers: `MishkaAutomationWeb.Pickers.workflows/2` without the archived
  ones, whose budget nobody sets, each read with whether it has a budget already (`budgeted`), in
  the picker's own query.
  """
  @spec workflows(Ash.Query.t(), map()) :: Ash.Query.t()
  def workflows(query, state) do
    query
    |> MishkaAutomationWeb.Pickers.workflows(state)
    |> MishkaAutomationWeb.Pickers.told_apart()
    |> Ash.Query.filter(state != :archived)
    |> Ash.Query.calculate(
      :budgeted,
      :boolean,
      Ash.Expr.expr(
        fragment(
          "EXISTS (SELECT 1 FROM mishka_automation_budgets AS b WHERE b.site_id = ? AND b.scope = 'workflow' AND b.scope_id = ?)",
          site_id,
          id
        )
      )
    )
  end

  @doc """
  What a workflow reads as in Workflow: `MishkaAutomationWeb.Pickers.workflow_label/2`, with
  "has a budget" when it has one already, so a save there asks before it changes that budget.
  """
  @spec workflow_label(map(), map()) :: String.t()
  def workflow_label(workflow, state) do
    label = MishkaAutomationWeb.Pickers.workflow_label(workflow, state)

    case workflow do
      %{calculations: %{budgeted: true}} ->
        dgettext("mishka_gervaz", "{$name} · has a budget", name: label)

      _no_budget ->
        label
    end
  end

  @doc "The choice cards of What is it for?"
  @spec scope_options() :: [map()]
  def scope_options do
    [
      %{value: "site", label: dgettext("mishka_gervaz", "The site"), icon: "coin"},
      %{value: "project", label: dgettext("mishka_gervaz", "A project"), icon: "folder"},
      %{value: "workflow", label: dgettext("mishka_gervaz", "A workflow"), icon: "flow"},
      %{value: "team", label: dgettext("mishka_gervaz", "A team of bots"), icon: "users"},
      %{value: "person", label: dgettext("mishka_gervaz", "A person"), icon: "user"}
    ]
  end

  @doc "The choices of For each: a day or a month."
  @spec period_options() :: [{String.t(), String.t()}]
  def period_options,
    do: [{dgettext("mishka_gervaz", "Day"), "day"}, {dgettext("mishka_gervaz", "Month"), "month"}]

  @doc "The choices of When it is reached: the cheaper model first, a stop, or a card to the owner."
  @spec at_limit_options() :: [{String.t(), String.t()}]
  def at_limit_options,
    do: [
      {dgettext("mishka_gervaz", "Switch to the cheaper model first, then hold"), "cheaper"},
      {dgettext("mishka_gervaz", "Hold and tell the owner"), "hold"},
      {dgettext("mishka_gervaz", "Ask the owner with a card"), "ask"}
    ]

  @doc "The choices of Warn the owner at: 50%, 80% or 95%."
  @spec warn_options() :: [{String.t(), String.t()}]
  def warn_options, do: [{"50%", "50"}, {"80%", "80"}, {"95%", "95"}]

  @doc """
  The help of Amount: what the budget spent already when it is changed ("An amount under $13.00
  holds it at once"), else what the site's month leaves; the least and the most it takes, as the
  save checks them (a person's may be 0); and that calls with no known price do not count, when it
  has any.
  """
  @spec amount_help(map()) :: String.t()
  def amount_help(%{defaults: defaults} = state) do
    [spend_help(defaults), Words.range(least(state), @most_usd), uncounted_help(defaults)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  def amount_help(_state), do: amount_help(%{defaults: %{}})

  defp spend_help(%{budget_id: id, spent: spent}) when is_binary(id) and is_binary(spent),
    do:
      dgettext(
        "mishka_gervaz",
        "Model and tool spend. An amount under {$spent} holds it at once, because that is spent already.",
        spent: spent
      )

  defp spend_help(%{left: left}) when is_binary(left),
    do:
      dgettext("mishka_gervaz", "Model and tool spend. The site has {$left} left this month.",
        left: left
      )

  defp spend_help(_defaults), do: dgettext("mishka_gervaz", "Model and tool spend.")

  defp uncounted_help(%{unpriced: true}), do: Words.not_counted()
  defp uncounted_help(_defaults), do: nil

  defp least(state) do
    case to_string(FormState.value(state, :scope, state.defaults[:scope])) do
      "person" -> @least_usd_of_a_person
      _other -> @least_usd
    end
  end

  @doc """
  The budgets that would still hold the calls of `budget` once it is deleted: its other period's,
  and its project's and the site's. One query, two for a workflow's (its project).
  """
  @spec covered(MishkaAutomation.Budget.t()) :: [MishkaAutomation.Budget.t()]
  def covered(%{id: id} = budget),
    do: budget |> counts() |> MishkaAutomation.Spend.applies() |> Enum.reject(&(&1.id == id))

  defp counts(%{scope: :workflow, scope_id: id, site_id: site_id} = budget) do
    %{workflow: workflow} =
      Ash.load!(budget, [workflow: [:project_id]], tenant: site_id, authorize?: false)

    %{site_id: site_id, workflow_id: id, project_id: workflow && workflow.project_id}
  end

  defp counts(%{scope: :project, scope_id: id, site_id: site_id}),
    do: %{site_id: site_id, project_id: id}

  defp counts(%{scope: :person, scope_id: id, site_id: site_id}),
    do: %{site_id: site_id, person_id: id}

  defp counts(%{scope: :team, scope_id: id, site_id: site_id}),
    do: %{site_id: site_id, team_id: id}

  defp counts(%{scope: :site, site_id: site_id}), do: %{site_id: site_id}

  @doc """
  Deletes the budget `id` as `actor`: its name for the toast (`Cells.short_name/1`), or the
  sentence that says why not.
  """
  @spec remove(String.t(), map()) :: {:ok, String.t()} | {:error, String.t()}
  defdelegate remove(id, actor), to: MishkaAutomation.Trust.BudgetForm.Save

  defmodule Amount do
    @moduledoc "Refuses an empty amount. One that is no number is refused by its type alone."
    use Ash.Resource.Validation
    use Gettext, backend: MishkaCmsCore.Gettext

    @impl true
    def validate(changeset, _opts, _context) do
      typed? = :amount in changeset.invalid_keys

      case Ash.Changeset.get_attribute(changeset, :amount) do
        nil when not typed? ->
          {:error, field: :amount, message: dgettext("mishka_gervaz", "This is needed.")}

        _given ->
          :ok
      end
    end
  end

  defmodule Picked do
    @moduledoc "Holds a new budget to the thing it is for: a project, one or more workflows, a team of bots, or a person."
    use Ash.Resource.Validation
    use Gettext, backend: MishkaCmsCore.Gettext

    @impl true
    def validate(changeset, _opts, _context) do
      get = &Ash.Changeset.get_attribute(changeset, &1)
      most = MishkaAutomation.Trust.BudgetForm.most()

      case {get.(:budget_id), get.(:scope), get.(:workflow_ids) || []} do
        {id, _scope, _ids} when is_binary(id) ->
          :ok

        {nil, :project, _ids} ->
          picked(get.(:project_id), :project_id, gettext("Pick a project."))

        {nil, :team, _ids} ->
          picked(get.(:team_id), :team_id, gettext("Pick a team."))

        {nil, :person, _ids} ->
          picked(get.(:person_id), :person_id, gettext("Pick a person."))

        {nil, :workflow, []} ->
          {:error, field: :workflow_ids, message: gettext("Pick a workflow.")}

        {nil, :workflow, ids} when length(ids) > most ->
          {:error,
           field: :workflow_ids,
           message: gettext("At most {$count} workflows at once.", count: most)}

        _site_or_workflows ->
          :ok
      end
    end

    defp picked(nil, field, message), do: {:error, field: field, message: message}
    defp picked(_id, _field, _message), do: :ok
  end

  defmodule Save do
    @moduledoc "Writes the budget, or the budgets, as the person on the page."
    use Ash.Resource.ManualCreate
    use Gettext, backend: MishkaCmsCore.Gettext

    require Ash.Query

    alias Ash.Error.Changes.InvalidAttribute
    alias MishkaAutomation.{Budget, Meanwhile, Scope, Spend}
    alias MishkaAutomation.Spend.Page, as: Money
    alias MishkaAutomation.Trust.BudgetForm
    alias MishkaAutomationWeb.Trust.Budgets.Cells
    alias MishkaCmsCore.Localized

    @impl true
    def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
      get = &Ash.Changeset.get_attribute(changeset, &1)

      fields = %{
        amount: get.(:amount),
        warn_at: get.(:warn_at) || 80,
        at_limit: get.(:at_limit) || :cheaper,
        per_run: get.(:per_run),
        per_loop: get.(:per_loop)
      }

      case get.(:budget_id) do
        id when is_binary(id) -> change(id, fields, get, actor)
        nil -> set(written(fields, get), get, actor)
      end
    end

    def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

    # The form calls the cap "amount".
    defp written(%{amount: cap} = fields, get),
      do: fields |> Map.delete(:amount) |> Map.merge(%{cap: cap, why: get.(:why)})

    @doc "What `budget` has for each field the form changes."
    @spec kept(Budget.t()) :: map()
    def kept(budget) do
      budget
      |> Map.take([:warn_at, :at_limit, :per_run, :per_loop])
      |> Map.put(:amount, budget.cap)
    end

    ## Change one budget

    defp change(id, fields, get, actor) do
      with {:ok, budget} <- one(id, actor),
           {:ok, mine} <- Meanwhile.mine(get.(:opened), fields, kept(budget)),
           {:ok, changed} <- Scope.update(budget, :change, written(mine, get), actor) do
        held? = Spend.state(budget, budget.spent) == :held
        lifted? = held? and Spend.state(changed, budget.spent) != :held

        {:ok,
         answer(get,
           outcome: (lifted? && :lifted) || :changed,
           name: Cells.short_name(budget),
           count: 1,
           period: budget.period,
           scope: budget.scope
         )}
      else
        {:error, [_one | _more] = errors} -> {:error, errors}
        {:error, error} -> {:error, refused(error)}
      end
    end

    @doc "See `MishkaAutomation.Trust.BudgetForm.remove/2`."
    @spec remove(String.t(), map()) :: {:ok, String.t()} | {:error, String.t()}
    def remove(id, actor) do
      with {:ok, budget} <- one(id, actor),
           :ok <- Scope.destroy(budget, :remove, actor) do
        {:ok, Cells.short_name(budget)}
      else
        {:error, %Ash.Error.Forbidden{}} -> {:error, Spend.remove_refused()}
        {:error, error} -> {:error, refused(error).message}
      end
    end

    defp one(id, actor) do
      today = actor |> Map.get(:site_id) |> Spend.today()

      Budget
      |> Ash.Query.for_read((Scope.master?(actor) && :every_site) || :read, %{}, reader(actor))
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.load(spent: %{today: today, first: Date.beginning_of_month(today)})
      |> Ash.Query.load(:name)
      |> Ash.read_one(reader(actor))
      |> case do
        {:ok, %Budget{} = budget} -> {:ok, budget}
        {:ok, nil} -> {:error, gone()}
        {:error, error} -> {:error, error}
      end
    end

    ## New budgets

    defp set(fields, get, actor) do
      scope = get.(:scope)
      period = get.(:period) || :month

      with {:ok, site_id} <- site(actor, get.(:site_id)),
           targets = targets(scope, get),
           {:ok, existing} <- existing(site_id, scope, targets, period, actor),
           :ok <- told(get.(:opened), existing, period, site_id, actor),
           {:ok, {:ok, written}} <-
             Ash.transact(Budget, fn ->
               write(targets, existing, scope, period, fields, site_id, actor)
             end) do
        names = names(written, actor, site_id)

        outcome =
          cond do
            scope == :site -> :site
            map_size(existing) > 0 and match?([_one], targets) -> :existed
            true -> :set
          end

        {:ok,
         answer(get,
           outcome: outcome,
           name: names,
           count: length(written),
           period: period,
           scope: scope,
           site_id: site_id
         )}
      else
        {:error, error} -> {:error, refused(error)}
      end
    end

    defp site(%{site_id: site_id}, _picked) when is_binary(site_id), do: {:ok, site_id}
    defp site(_master, picked) when is_binary(picked), do: {:ok, picked}

    defp site(_master, _none),
      do: {:error, InvalidAttribute.exception(field: :site_id, message: gettext("Pick a site."))}

    defp targets(:site, _get), do: [nil]
    defp targets(:project, get), do: [get.(:project_id)]
    defp targets(:team, get), do: [get.(:team_id)]
    defp targets(:person, get), do: [get.(:person_id)]
    defp targets(:workflow, get), do: Enum.uniq(get.(:workflow_ids) || [])

    # The budgets of the same things and period that exist already: one read.
    defp existing(site_id, scope, targets, period, actor) do
      ids = Enum.reject(targets, &is_nil/1)

      Budget
      |> Ash.Query.filter(scope == ^scope and period == ^period)
      |> of_targets(scope, ids)
      |> Ash.read(actor: actor, tenant: site_id, page: false)
      |> case do
        {:ok, budgets} -> {:ok, Map.new(budgets, &{&1.scope_id, &1})}
        {:error, error} -> {:error, error}
      end
    end

    # Another person's budget is replaced only once this one was told what it is.
    defp told(opened, existing, period, site_id, actor) do
      now = Map.new(existing, fn {_of, budget} -> {budget.id, kept(budget)} end)

      case Meanwhile.unseen(opened, now) do
        [] ->
          :ok

        ids ->
          existing
          |> Map.values()
          |> Enum.filter(&(&1.id in ids))
          |> Ash.load([:name], actor: actor, tenant: site_id, authorize?: false)
          |> case do
            {:ok, unseen} -> {:error, unseen |> there(period) |> Meanwhile.ask(now)}
            {:error, error} -> {:error, error}
          end
      end
    end

    @named 5
    defp there(budgets, period) do
      count = length(budgets)

      named =
        budgets
        |> Enum.map(&"#{Cells.short_name(&1)} (#{amount(&1.cap, period)})")
        |> Localized.sort()
        |> Enum.take(@named)

      more = if count > @named, do: [gettext("{$count} more", count: count - @named)], else: []

      gettext(
        ".input {$count :number}\n.match $count\none {{There is a budget already for {$budgets}. Save again to replace it with this one.}}\n* {{There are budgets already for {$budgets}. Save again to replace them with this one.}}",
        count: count,
        budgets: Localized.list(named ++ more)
      )
    end

    defp amount(cap, :day), do: gettext("{$amount} a day", amount: Money.money(cap))
    defp amount(cap, _month), do: gettext("{$amount} a month", amount: Money.money(cap))

    defp of_targets(query, :site, _ids), do: Ash.Query.filter(query, is_nil(scope_id))
    defp of_targets(query, _scope, ids), do: Ash.Query.filter(query, scope_id in ^ids)

    defp write(targets, existing, scope, period, fields, site_id, actor) do
      Enum.reduce_while(targets, {:ok, []}, fn target, {:ok, done} ->
        case one_write(Map.get(existing, target), target, scope, period, fields, site_id, actor) do
          {:ok, budget} -> {:cont, {:ok, [budget | done]}}
          {:error, error} -> {:halt, {:error, error}}
        end
      end)
    end

    defp one_write(%Budget{} = budget, _target, _scope, _period, fields, _site_id, actor),
      do: Scope.update(budget, :change, fields, actor)

    defp one_write(nil, target, scope, period, fields, site_id, actor) do
      params = Map.merge(fields, %{scope: scope, scope_id: target, period: period})
      Scope.create(Budget, :set, params, actor, site_id)
    end

    # The name the toast says: the one budget's thing, or how many workflows.
    defp names([%Budget{scope: :site}], _actor, _site_id), do: gettext("the site")

    defp names([budget], actor, site_id) do
      budget
      |> Ash.load([:name], actor: actor, tenant: site_id, authorize?: false)
      |> case do
        {:ok, loaded} -> Cells.short_name(loaded)
        {:error, _error} -> Cells.short_name(budget)
      end
    end

    defp names(budgets, _actor, _site_id),
      do: gettext("{$count} workflows", count: length(budgets))

    defp answer(get, values) do
      struct(BudgetForm, %{
        id: Ash.UUID.generate(),
        amount: get.(:amount),
        period: values[:period],
        scope: values[:scope],
        site_id: values[:site_id] || get.(:site_id),
        outcome: values[:outcome],
        name: values[:name],
        count: values[:count]
      })
    end

    defp reader(actor), do: [actor: actor, tenant: Map.get(actor, :site_id)]

    defp gone,
      do:
        InvalidAttribute.exception(
          field: :base,
          message: gettext("This budget is not here any more.")
        )

    # A refusal of the budget's policy is its own sentence under the form; a field's error stays
    # under its field.
    defp refused(%Ash.Error.Forbidden{errors: errors}) do
      errors
      |> Enum.find_value(fn
        %{custom_message: message} when is_binary(message) -> message
        _other -> nil
      end)
      |> Kernel.||(gettext("You may not change this budget."))
      |> then(&InvalidAttribute.exception(field: :base, message: &1))
    end

    defp refused(%Ash.Error.Invalid{errors: errors}),
      do: MishkaAutomation.Decisions.CardForm.refused(%{errors: errors}, BudgetForm)

    defp refused(%InvalidAttribute{} = error), do: error

    defp refused(_error),
      do:
        InvalidAttribute.exception(
          field: :base,
          message: gettext("The budget could not be saved. Try again.")
        )
  end
end
