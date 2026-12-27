# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.ExpiryForm do
  @moduledoc """
  "Set the expiry date" on Trust and budgets (#37): the day a raise ends, one, two or three months
  ahead (three is the longest, `MishkaAutomation.Workflow.Trust.latest_end/1`), as mishka_gervaz
  declares it. `:save` reads the request again as the person
  (`MishkaAutomation.Workflow.Trust.request/2`) and puts the gate's `expiry` line through the
  card's `:put_evidence`.

  The page opens it with `defaults`: `card_id`, `until` and `days` (`days/1`).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.SiteClock

  mishka_gervaz do
    form do
      identity do
        name :trust_expiry
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :card_id, :hidden

        field :until, :select do
          required true
          options fn state -> state.defaults[:days] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "The raise ends on") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "After this day it drops back until someone looks at it again."
              )
            end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:card_id, :until]

      validate present(:until),
        message: dgettext_noop("mishka_gervaz", "Choose the day the raise ends.")

      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :card_id, :string, public?: true
    attribute :until, :string, public?: true
  end

  @doc """
  The days a raise made at `now` may end on, one to three months ahead, as the select's choices
  (`{"12 Feb · 3 months, the longest", "2027-02-12T…"}`), the longest last.
  """
  @spec days(DateTime.t()) :: [{String.t(), String.t()}]
  def days(now \\ DateTime.utc_now()) do
    for months <- 1..3 do
      day = DateTime.shift(now, month: months)
      {label(SiteClock.text(day, "%-d %b"), months), DateTime.to_iso8601(day)}
    end
  end

  defp label(day, 3),
    do: dgettext("mishka_gervaz", "{$day} · 3 months, the longest", day: day)

  defp label(day, months),
    do:
      dgettext(
        "mishka_gervaz",
        ".input {$count :number}\n.match $count\none {{{$day} · 1 month}}\n* {{{$day} · {$count} months}}",
        day: day,
        count: months
      )

  defmodule Save do
    @moduledoc "Puts the day the raise ends on the request's record as the person on the page."
    use Ash.Resource.ManualCreate

    alias MishkaAutomation.Decisions.CardForm
    alias MishkaAutomation.Trust.ExpiryForm
    alias MishkaAutomation.Workflow.Trust

    @impl true
    def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
      get = &Ash.Changeset.get_attribute(changeset, &1)

      with {:ok, until, _offset} <- DateTime.from_iso8601(get.(:until) || ""),
           {:ok, card} <- Trust.request(get.(:card_id), actor),
           {:ok, put} <-
             MishkaAutomation.Scope.update(
               card,
               :put_evidence,
               %{line: "expiry", until: until},
               actor
             ) do
        {:ok, struct(ExpiryForm, %{id: Ash.UUID.generate(), card_id: put.id})}
      else
        {:error, error} -> {:error, CardForm.refused(error, ExpiryForm)}
      end
    end

    def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
  end
end
