# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.DayLimitsForm do
  @moduledoc """
  The "Limits" form of one trigger on a workflow's Triggers tab (#392, `MishkaAutomation.Guard.Limits`): how much somebody outside
  the site may start through it in a day. A box left empty follows the site, and says what the site has
  (`MishkaAutomation.Triggers.Defaults`). At a webhook it also asks which field of a call says who wrote it.

  It is opened with `defaults/1` and saves as the person (`MishkaAutomation.Trigger`'s `:set_limits`, or `:master_set_limits` for a
  master, on the trigger's own site). Two people who have it open at once write over nothing of each other
  (`MishkaAutomation.Meanwhile`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Guard.Limits
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Triggers.DayLimitsForm
  alias MishkaCmsCore.Localized

  @numbers Enum.map(Limits.names(), &String.to_atom/1)

  mishka_gervaz do
    form do
      identity do
        name :trigger_limits
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :whole do
          fields [:opened, :workflow_id, :trigger_id, :writer_in]
        end

        group :numbers do
          fields [
            :writer_day,
            :known_day,
            :door_day,
            :letters,
            :same_text,
            :new_account_days,
            :money_day
          ]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :opened, :hidden
        field :workflow_id, :hidden
        field :trigger_id, :hidden

        field :writer_in, :text do
          visible fn state -> state.defaults[:door] == "webhook" end

          ui do
            label fn -> dgettext("mishka_gervaz", "Who wrote it is in") end
            placeholder "sender.login"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The field of a call that names its writer, so one of them can't use up the day of all. Empty: only the numbers of the trigger as a whole hold."
              )
            end
          end
        end

        field :writer_day, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Messages of one writer a day") end
            suffix fn -> dgettext("mishka_gervaz", "messages") end
            description fn state -> DayLimitsForm.site_has(state, :writer_day) end
          end
        end

        field :known_day, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Messages of a writer you know, a day") end
            suffix fn -> dgettext("mishka_gervaz", "messages") end
            description fn state -> DayLimitsForm.site_has(state, :known_day) end
          end
        end

        field :door_day, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Messages through it a day") end
            suffix fn -> dgettext("mishka_gervaz", "messages") end
            description fn state -> DayLimitsForm.site_has(state, :door_day) end
          end
        end

        field :letters, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Letters of one message") end
            suffix fn -> dgettext("mishka_gervaz", "letters") end
            description fn state -> DayLimitsForm.site_has(state, :letters) end
          end
        end

        field :same_text, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "The same text of one writer, a day") end
            suffix fn -> dgettext("mishka_gervaz", "times") end
            description fn state -> DayLimitsForm.site_has(state, :same_text) end
          end
        end

        field :new_account_days, :number do
          visible fn state -> state.defaults[:door] != "webhook" end

          ui do
            label fn ->
              dgettext("mishka_gervaz", "A person looks first at accounts younger than")
            end

            suffix fn -> dgettext("mishka_gervaz", "days") end
            description fn state -> DayLimitsForm.site_has(state, :new_account_days) end
          end
        end

        field :money_day, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Models may cost it, a day") end
            suffix fn -> dgettext("mishka_gervaz", "US dollars") end
            description fn state -> DayLimitsForm.site_has(state, :money_day) end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "Saves how much somebody outside the site may start through one trigger in a day; an empty box follows the site."
      accept [:opened, :workflow_id, :trigger_id, :writer_in | @numbers]
      manual MishkaAutomation.Triggers.DayLimitsForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What the trigger had when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :workflow_id, :string, public?: true
    attribute :trigger_id, :string, public?: true
    attribute :title, :string, public?: true
    attribute :writer_in, :string, public?: true

    for name <- @numbers do
      attribute name, :string, public?: true
    end
  end

  @doc "The names of the form's boxes, `writer_in` among them."
  @spec names() :: [atom()]
  def names, do: [:writer_in | @numbers]

  @doc "What the form opens with for `trigger`: its own values, and what the site has for the others (`site:`)."
  @spec defaults(MishkaAutomation.Trigger.t()) :: map()
  def defaults(trigger) do
    of_site = Limits.of(%{trigger | limits: %{}})

    trigger
    |> kept()
    |> Map.new(fn {name, value} ->
      {name, if(is_number(value), do: to_string(value), else: value)}
    end)
    |> Map.merge(%{
      workflow_id: trigger.workflow_id,
      trigger_id: trigger.id,
      door: trigger.type,
      site: Map.new(@numbers, &{&1, of_site[to_string(&1)]}),
      opened: trigger |> kept() |> Meanwhile.opened()
    })
  end

  @doc "The values `trigger` has of its own, nil for one that follows the site."
  @spec kept(MishkaAutomation.Trigger.t()) :: map()
  def kept(trigger), do: Map.new(names(), &{&1, trigger.limits[to_string(&1)]})

  @doc "Under each box: what the site has, which an empty box follows."
  @spec site_has(map(), atom()) :: String.t()
  def site_has(state, name) do
    case get_in(state, [Access.key(:defaults), :site, name]) do
      0 ->
        dgettext("mishka_gervaz", "Empty follows the site: no limit. 0 is no limit too.")

      number ->
        dgettext("mishka_gervaz", "Empty follows the site: {$number}. 0 is no limit.",
          number: Localized.number(number || 0)
        )
    end
  end
end

defmodule MishkaAutomation.Triggers.DayLimitsForm.Save do
  @moduledoc """
  Saves the limits form (`MishkaAutomation.Triggers.DayLimitsForm`) on its trigger as the person. A refused value is drawn under its own box.
  """
  use Ash.Resource.ManualCreate

  alias Ash.Error.{Forbidden, Invalid}
  alias MishkaAutomation.{Meanwhile, Scope, Trigger, Workflow}
  alias MishkaAutomation.Triggers.DayLimitsForm

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    given = changeset.attributes
    typed = Map.new(DayLimitsForm.names(), &{&1, blank(given[&1])})

    with {:ok, trigger} <- trigger(given, actor),
         now = Map.new(DayLimitsForm.kept(trigger), fn {name, value} -> {name, text(value)} end),
         {:ok, mine} <- Meanwhile.mine(given[:opened], typed, now),
         {:ok, saved} <- Scope.update(trigger, :set_limits, %{limits: mine}, actor) do
      {:ok, struct(changeset.resource, %{id: saved.id, trigger_id: saved.id, title: saved.title})}
    else
      {:error, %Invalid{errors: errors}} -> {:error, errors}
      {:error, error} -> {:error, error}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Forbidden.exception([])}

  defp trigger(%{workflow_id: "" <> workflow_id, trigger_id: "" <> id}, actor) do
    with {:ok, workflow} <- Ash.get(Workflow, workflow_id, action: :read_any, actor: actor),
         {:ok, %{workflow_id: ^workflow_id} = trigger} <-
           Ash.get(Trigger, id, actor: actor, tenant: workflow.site_id) do
      {:ok, trigger}
    else
      {:ok, _another} -> {:error, Forbidden.exception([])}
      error -> error
    end
  end

  defp trigger(_nothing, _actor), do: {:error, Forbidden.exception([])}

  defp text(value) when is_number(value), do: to_string(value)
  defp text(value), do: value

  defp blank(value) do
    case value |> to_string() |> String.trim() do
      "" -> nil
      value -> value
    end
  end
end
