# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.LongResultsForm do
  @moduledoc """
  "Long results" of the hub page (#36, design board Hub): how many tokens an answer of the hub's own
  tools may hold on a site, and what of a long text is kept (`MishkaAutomation.Hub.AnswerSize.of/1`).

  It writes the two rows of the Limits part of Automation's Settings page
  (`MishkaAutomation.Hooks.HubLimits.answer_rows/0`) through
  `MishkaAutomation.Settings.SiteLimits.save/4` as the person on the page, for their site or, for a
  master on All sites, for every site; so both places say the same, and the settings' own policies
  decide who may.

  A summary by a model is a choice nobody can pick yet, and says why.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{AnswerSize, Settings}
  alias MishkaAutomation.Meanwhile

  @doc "What the form opens with: how `site_id` has a long answer shortened now."
  @spec defaults(String.t() | nil) :: %{max: pos_integer(), how: String.t(), opened: String.t()}
  def defaults(site_id) do
    kept = kept(site_id)
    Map.put(kept, :opened, Meanwhile.opened(kept))
  end

  @doc "How `site_id` has a long answer shortened now, by the fields of the form."
  @spec kept(String.t() | nil) :: %{max: pos_integer(), how: String.t()}
  def kept(site_id) do
    %{tokens: tokens, ends?: ends?} = Settings.answer(site_id)
    %{max: tokens || AnswerSize.shipped_tokens(), how: if(ends?, do: "ends", else: "start")}
  end

  @doc "What of a long text an agent gets, as the form's cards."
  @spec how_options() :: [keyword()]
  def how_options do
    [
      [
        value: "ends",
        label: dgettext("mishka_gervaz", "The start and the end, with a note"),
        description: dgettext("mishka_gervaz", "The cut is said between them.")
      ],
      [
        value: "start",
        label: dgettext("mishka_gervaz", "Only the start, with a note"),
        description: dgettext("mishka_gervaz", "The agent reads on from where it was cut.")
      ],
      [
        value: "summary",
        label: dgettext("mishka_gervaz", "A summary by the cheaper model"),
        description:
          dgettext(
            "mishka_gervaz",
            "Not here yet: the hub calls no model, so an answer costs nothing and nothing is left out unsaid."
          ),
        disabled: true
      ]
    ]
  end

  mishka_gervaz do
    form do
      identity do
        name :hub_long_results
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :long do
          fields [:opened, :max, :how]
        end
      end

      fields do
        field :opened, :hidden

        field :max, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Shorten an answer longer than (tokens)") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "500 to 50,000. The answer says what was left out and how to read on."
              )
            end
          end
        end

        field :how, :choice_cards do
          options &__MODULE__.how_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "What the model gets of a long text") end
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
      accept [:opened, :max, :how]
      manual MishkaAutomation.Hub.Page.LongResultsForm.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What was kept when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :max, :integer,
      allow_nil?: false,
      public?: true,
      constraints: [min: 500, max: 50_000]

    attribute :how, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:ends, :start]]
  end
end

defmodule MishkaAutomation.Hub.Page.LongResultsForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Hub.Page.LongResultsForm` for the site of the person on the page
  (`MishkaAutomation.Helpers.FormSite`), as them.
  """

  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Hub.Page.LongResultsForm
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Settings.SiteLimits

  @tokens "hub.answer_tokens"
  @ends "hub.answer_ends"

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    typed = Map.new([:max, :how], &{&1, Ash.Changeset.get_attribute(changeset, &1)})
    opened = Ash.Changeset.get_attribute(changeset, :opened)

    with {:ok, site_id} <- FormSite.of(changeset.tenant, actor),
         {:ok, %{max: max, how: how}} <-
           Meanwhile.mine(opened, typed, LongResultsForm.kept(site_id)),
         rows = Enum.filter(SiteLimits.rows(site_id), &(&1.name in [@tokens, @ends])),
         typed = %{@tokens => max, @ends => to_string(how) == "ends"},
         {:ok, _values} <- SiteLimits.save(actor, site_id, rows, typed) do
      {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), max: max, how: how(how)})}
    else
      :error -> {:error, Ash.Error.Forbidden.exception([])}
      {:error, %{} = refused} when not is_struct(refused) -> {:error, refused(refused)}
      {:error, error} -> {:error, error}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp how(how) when is_atom(how), do: how
  defp how("ends"), do: :ends
  defp how(_start), do: :start

  defp refused(refused) do
    message = refused[@tokens] || refused[@ends]

    Ash.Error.to_error_class(
      Ash.Error.Changes.InvalidAttribute.exception(field: :max, message: message)
    )
  end
end
