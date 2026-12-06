# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.LimitsForm do
  @moduledoc """
  The form of a site's limits on the Settings page (#31): one gervaz form over a resource with no
  table, its one `:key_map` field drawing a control per row of `MishkaAutomation.Settings.SiteLimits`
  (Automation's and every extension's), so a row a plugin adds is drawn and saved with the rest.

  The form is opened with `rows` (the rows to draw) and `limits` (what each holds now, by name) in
  its `defaults`. Saving it saves every row at once for the actor's site, or for every site when a
  master looks at All sites (`MishkaAutomation.Settings.SiteLimits.save/4`); a value out of its range
  refuses the save with one sentence per row under the field, and nothing is saved.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.SiteLimits

  mishka_gervaz do
    form do
      identity do
        name :site_limits
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :limits, :key_map do
          live_errors true
          options fn state -> MishkaAutomation.Settings.LimitsForm.keys(state.defaults[:rows]) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Limits") end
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
      accept [:limits]
      manual MishkaAutomation.Settings.LimitsForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :limits, :map, public?: true
  end

  @doc "The `:key_map` keys of `rows`: a number for each count, a toggle for each switch."
  @spec keys([SiteLimits.Row.t()] | nil) :: [keyword()]
  def keys(rows) do
    for row <- rows || [] do
      [
        name: row.name,
        type: if(row.type == :boolean, do: :toggle, else: :number),
        label: label(row),
        placeholder: placeholder(row)
      ]
    end
  end

  defp label(%{unit: unit} = row) when is_binary(unit),
    do: "#{SiteLimits.text(row.label)} (#{SiteLimits.text(unit)})"

  defp label(row), do: SiteLimits.text(row.label)

  defp placeholder(%{type: :integer, default: default}) when is_integer(default),
    do: to_string(default)

  defp placeholder(_row), do: nil
end

defmodule MishkaAutomation.Settings.LimitsForm.Save do
  @moduledoc """
  Saves the limits form (`MishkaAutomation.Settings.LimitsForm`) for the actor's site. A switch
  left off is not posted by the form, so every switch it does not name is saved as off; a number
  left empty keeps what it holds.
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.SiteLimits

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    site_id = actor.site_id
    rows = SiteLimits.rows(site_id)
    typed = Ash.Changeset.get_attribute(changeset, :limits) || %{}

    switches = for %{type: :boolean, name: name} <- rows, into: %{}, do: {name, false}

    case SiteLimits.save(actor, site_id, rows, Map.merge(switches, typed)) do
      {:ok, values} ->
        {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), limits: values})}

      {:error, %{} = refused} when not is_struct(refused) ->
        {:error,
         Ash.Error.Changes.InvalidAttribute.exception(
           field: :limits,
           message: said(rows, refused)
         )}

      {:error, error} ->
        {:error, error}
    end
  end

  def create(_changeset, _opts, _context),
    do: {:error, Ash.Error.Forbidden.exception([])}

  defp said(rows, refused) do
    Enum.map_join(rows, " ", fn row ->
      case refused[row.name] do
        nil -> ""
        message -> "#{SiteLimits.text(row.label)}: #{message}"
      end
    end)
    |> String.trim()
    |> String.replace(~r/\s+/, " ")
  end
end
