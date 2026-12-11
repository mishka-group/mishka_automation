# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.RecordForm do
  @moduledoc """
  "Put the proof on record" on Trust and budgets (#37): one line of a request's gate, as
  mishka_gervaz declares it: what was done or seen, when, by whom (one of the people who may
  raise it, or the person on the page) and a run or a page that shows it. It holds nothing of its
  own: `:save` reads the request again as the person (`MishkaAutomation.Workflow.Trust.request/2`)
  and puts the line through the card's `:put_evidence`
  (`MishkaAutomation.Resources.Changes.PutEvidence`), whose refusal is drawn in the form.

  The page opens it with `defaults`: `card_id`, `line` (one of
  `MishkaAutomation.Workflow.Trust.person_lines/0` but the expiry date, which
  `MishkaAutomation.Trust.ExpiryForm` sets), `by_id` and `people` (the choices of By).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :trust_record
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :record do
          fields [:text, :at, :by_id, :link]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :card_id, :hidden
        field :line, :hidden

        field :text, :textarea do
          required true
          max_length 500

          ui do
            span 2
            rows 3
            label fn -> dgettext("mishka_gervaz", "What was done or seen") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "Unpublished the test post and restored its last version. The page was back in 4 seconds."
              )
            end
          end
        end

        field :at, :text do
          required true
          max_length 60
          default "today"

          ui do
            label fn -> dgettext("mishka_gervaz", "When") end
          end
        end

        field :by_id, :select do
          options fn state -> state.defaults[:people] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "By") end
          end
        end

        field :link, :text do
          max_length 120

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "A run or a page that shows it") end
            placeholder fn -> dgettext("mishka_gervaz", "run #48,214") end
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
      accept [:card_id, :line, :text, :at, :by_id, :link]

      validate present(:text),
        message: dgettext_noop("mishka_gervaz", "Say what was done or seen.")

      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :card_id, :string, public?: true
    attribute :line, :string, public?: true
    attribute :text, :string, public?: true, constraints: [max_length: 500]
    attribute :at, :string, public?: true, constraints: [max_length: 60]
    attribute :by_id, :uuid, public?: true
    attribute :link, :string, public?: true, constraints: [max_length: 120]
  end

  defmodule Save do
    @moduledoc "Puts the line on the request's record as the person on the page."
    use Ash.Resource.ManualCreate

    alias MishkaAutomation.Decisions.CardForm
    alias MishkaAutomation.Trust.RecordForm
    alias MishkaAutomation.Workflow.Trust

    @impl true
    def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
      get = &Ash.Changeset.get_attribute(changeset, &1)

      params = %{
        line: get.(:line),
        text: get.(:text),
        at: get.(:at),
        by_id: get.(:by_id),
        link: get.(:link)
      }

      with {:ok, card} <- Trust.request(get.(:card_id), actor),
           {:ok, put} <- MishkaAutomation.Scope.update(card, :put_evidence, params, actor) do
        {:ok, struct(RecordForm, %{id: Ash.UUID.generate(), card_id: put.id, line: params.line})}
      else
        {:error, error} -> {:error, CardForm.refused(error, RecordForm)}
      end
    end

    def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
  end
end
