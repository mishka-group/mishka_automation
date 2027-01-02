# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.DefaultsForm do
  @moduledoc """
  The "Defaults for triggers" form of the Settings page's Triggers part (#31): one gervaz form over
  a resource with no table, saving every default at once for the person's site, or for every site
  when a master looks at All sites (`MishkaAutomation.Triggers.Defaults.save/3`). A value out of
  its range is refused under its own field and nothing is saved. It is opened with the site's
  values in its `defaults`.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Meanwhile, SiteClock}
  alias MishkaAutomation.Triggers.{Defaults, DefaultsForm}
  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :trigger_defaults
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :defaults do
          fields [
            :opened,
            :site_id,
            :timezone,
            :missed,
            :signed,
            :dedupe_hours,
            :per_minute,
            :starts_wait_most,
            :starts_wait_hours,
            :signal_days
          ]

          ui do
            columns 2
          end
        end

        group :outside do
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
            label fn -> dgettext("mishka_gervaz", "Words from outside") end

            description dgettext_noop(
                          "mishka_gervaz",
                          "How much somebody outside the site may start in a day. A trigger may have its own numbers."
                        )
          end
        end
      end

      fields do
        field :opened, :hidden

        field :site_id, :hidden

        field :timezone, :select do
          mode :search
          options &DefaultsForm.zones/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Time zone of schedules") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "What a new schedule starts with. Each schedule can name its own."
              )
            end
          end
        end

        field :missed, :select do
          options &MishkaAutomation.Triggers.TriggerForm.missed_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "When a time was missed") end
          end
        end

        field :signed, :toggle do
          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "A webhook must be signed") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "A new webhook trigger cannot choose \"nothing\". An unsigned call is refused."
              )
            end
          end
        end

        field :dedupe_hours, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "The same event twice starts one run, for") end
            placeholder "24"
            suffix fn -> dgettext("mishka_gervaz", "hours") end
          end
        end

        field :per_minute, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Starts a minute, for one workflow") end
            placeholder "60"
            suffix fn -> dgettext("mishka_gervaz", "runs") end
            description fn -> dgettext("mishka_gervaz", "More than this wait in the queue.") end
          end
        end

        field :starts_wait_most, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Starts that may wait, of one workflow") end
            placeholder "5000"
            suffix fn -> dgettext("mishka_gervaz", "starts") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Past this, new events and calls are turned away and counted; a webhook is told to try again."
              )
            end
          end
        end

        field :starts_wait_hours, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "A start waits at most") end
            placeholder "24"
            suffix fn -> dgettext("mishka_gervaz", "hours") end

            description fn ->
              dgettext("mishka_gervaz", "Then it is not started. You can still run it by hand.")
            end
          end
        end

        field :signal_days, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Keep signals for") end
            placeholder "30"
            suffix fn -> dgettext("mishka_gervaz", "days") end
          end
        end

        field :writer_day, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Messages of one writer a day") end
            placeholder "20"
            suffix fn -> dgettext("mishka_gervaz", "messages") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "More than this start nothing, and the writer is told to try again tomorrow. 0 is no limit."
              )
            end
          end
        end

        field :known_day, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Messages of a writer you know, a day") end
            placeholder "200"
            suffix fn -> dgettext("mishka_gervaz", "messages") end

            description fn ->
              dgettext("mishka_gervaz", "Each trigger has its own list of them on its card.")
            end
          end
        end

        field :door_day, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Messages through one trigger a day") end
            placeholder "1000"
            suffix fn -> dgettext("mishka_gervaz", "messages") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "More than this wait for the next day, or for a person who lets them begin. 0 is no limit."
              )
            end
          end
        end

        field :letters, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Letters of one message") end
            placeholder "50000"
            suffix fn -> dgettext("mishka_gervaz", "letters") end
            description fn -> dgettext("mishka_gervaz", "A longer one starts nothing.") end
          end
        end

        field :same_text, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "The same text of one writer, a day") end
            placeholder "3"
            suffix fn -> dgettext("mishka_gervaz", "times") end
          end
        end

        field :new_account_days, :number do
          ui do
            label fn ->
              dgettext("mishka_gervaz", "A person looks first at accounts younger than")
            end

            placeholder "0"
            suffix fn -> dgettext("mishka_gervaz", "days") end

            description fn ->
              dgettext("mishka_gervaz", "Where the site knows the account. 0 asks nobody.")
            end
          end
        end

        field :money_day, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Models may cost one trigger, a day") end
            placeholder "0"
            suffix fn -> dgettext("mishka_gervaz", "US dollars") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Then its messages wait for the next day or a person. Runs that had begun end. 0 is no limit."
              )
            end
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
      description "Saves the site's defaults for triggers: time zone, missed times, signed webhooks, repeated events, starts a minute, how many starts wait and for how long, how long signals are kept, and how much somebody outside the site may start in a day."

      accept [
        :opened,
        :site_id,
        :timezone,
        :missed,
        :signed,
        :dedupe_hours,
        :per_minute,
        :starts_wait_most,
        :starts_wait_hours,
        :signal_days,
        :writer_day,
        :known_day,
        :door_day,
        :letters,
        :same_text,
        :new_account_days,
        :money_day
      ]

      manual MishkaAutomation.Triggers.DefaultsForm.Save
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
      description "What was kept when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :site_id, :string, public?: true
    attribute :timezone, :string, public?: true
    attribute :missed, :string, public?: true
    attribute :signed, :boolean, public?: true
    attribute :dedupe_hours, :string, public?: true
    attribute :per_minute, :string, public?: true
    attribute :starts_wait_most, :string, public?: true
    attribute :starts_wait_hours, :string, public?: true
    attribute :signal_days, :string, public?: true
    attribute :writer_day, :string, public?: true
    attribute :known_day, :string, public?: true
    attribute :door_day, :string, public?: true
    attribute :letters, :string, public?: true
    attribute :same_text, :string, public?: true
    attribute :new_account_days, :string, public?: true
    attribute :money_day, :string, public?: true
  end

  @doc "What the form opens with: the defaults of `site_id`, the numbers as its boxes hold them."
  @spec defaults(String.t() | nil) :: map()
  def defaults(site_id) do
    values = Defaults.all(site_id)

    values
    |> Map.new(fn {name, value} -> {String.to_existing_atom(name), shown(value)} end)
    |> Map.merge(%{site_id: site_id, opened: Meanwhile.opened(values)})
  end

  @doc """
  The time zones the form of `state` offers: "Same as the site" first
  (`MishkaAutomation.SiteClock.options/1`).
  """
  @spec zones(map()) :: [{String.t(), String.t()}]
  def zones(state), do: state |> FormState.site_id() |> SiteClock.options()

  @doc "A default as the form's box holds it."
  @spec shown(term()) :: term()
  def shown(value) when is_number(value), do: to_string(value)
  def shown(value), do: value
end

defmodule MishkaAutomation.Triggers.DefaultsForm.Save do
  @moduledoc """
  Saves the trigger defaults form (`MishkaAutomation.Triggers.DefaultsForm`) for its site
  (`MishkaAutomation.Helpers.FormSite`): the person's own, or the tenant it is called with; a master saves for the site the page shows (its hidden `site_id`), or for every
  site on All sites. A switch left off is not posted, so "A webhook must be signed" is saved as off
  when the form does not name it.
  """
  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Helpers.{FormSite, Value}
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Triggers.{Defaults, DefaultsForm}
  alias MishkaAutomationWeb.FormState

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    {%{site_id: site_id, opened: opened}, attributes} =
      %{site_id: nil, opened: nil}
      |> Map.merge(changeset.attributes)
      |> Map.split([:site_id, :opened])

    typed =
      attributes
      |> Map.new(fn {name, value} -> {to_string(name), value} end)
      |> Map.reject(fn {_name, value} -> value in [nil, ""] end)
      |> Map.put_new("signed", false)

    with {:ok, site} <- FormSite.of(changeset.tenant, actor),
         site = site || Value.blank(site_id),
         {:ok, mine} <- mine(opened, typed, Defaults.all(site)),
         {:ok, values} <- Defaults.save(actor, site, Map.take(mine, Map.keys(typed))) do
      saved =
        Map.new(values, fn {name, value} ->
          {String.to_existing_atom(name), DefaultsForm.shown(value)}
        end)

      {:ok, struct(changeset.resource, Map.put(saved, :id, Ash.UUID.generate()))}
    else
      :error ->
        {:error, Ash.Error.Forbidden.exception([])}

      {:error, %{} = refused} when not is_struct(refused) ->
        {:error,
         Enum.map(refused, fn {name, message} ->
           Ash.Error.Changes.InvalidAttribute.exception(
             field: String.to_existing_atom(name),
             message: message
           )
         end)}

      {:error, error} ->
        {:error, error}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  # What a caller leaves out stays as it is. A refusal names the form's own field.
  defp mine(opened, typed, now) do
    with {:error, errors} <- Meanwhile.mine(opened, Map.merge(now, typed), now),
         do: {:error, Enum.map(errors, &on_field/1)}
  end

  defp on_field(%{private_vars: [meanwhile: now, who: who]} = error) do
    %{
      error
      | field: String.to_existing_atom(error.field),
        private_vars: [meanwhile: by_field(now), who: by_field(who)]
    }
  end

  defp by_field(values),
    do: Map.new(values, fn {name, value} -> {String.to_existing_atom(name), value} end)
end
