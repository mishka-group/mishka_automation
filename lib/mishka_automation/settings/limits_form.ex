# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.LimitsForm do
  @moduledoc """
  The form of a site's limits on the Settings page (#31): one gervaz form over a resource with no
  table, its one field drawing a control per row of `MishkaAutomation.Settings.SiteLimits`
  (Automation's and every extension's, `MishkaAutomationWeb.FieldTypes.LimitRows`), so a row a
  plugin adds is drawn and saved with the rest.

  The form is opened with `rows` (the rows to draw) and `limits` (what each holds now, by name) in
  its `defaults`. Saving it saves every row at once for the actor's site, or for every site when a
  master looks at All sites (`MishkaAutomation.Settings.SiteLimits.save/4`); a value out of its range,
  or a number row left empty, refuses the save with one sentence under that row, and nothing is
  saved. A `clearable` row left empty is saved as unset. With `opened`, what the rows held when the form
  opened, a row somebody else saved meanwhile stays, and one both changed asks first
  (`MishkaAutomation.Meanwhile`).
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

      groups do
        group :rows do
          fields [:opened, :limits]
        end
      end

      fields do
        field :opened, :hidden

        field :limits, MishkaAutomationWeb.FieldTypes.LimitRows do
          live_errors true
          options fn state -> MishkaAutomation.Settings.LimitsForm.keys(state.defaults[:rows]) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Limits") end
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
      description "Saves every limit row of the site at once, or every site's when it is called with no site; a value out of its range saves nothing."
      accept [:opened, :limits]
      manual MishkaAutomation.Settings.LimitsForm.Save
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
      constraints trim?: false, max_length: 20_000
      description "What was kept when the form opened (`MishkaAutomation.Meanwhile`)."
    end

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

  defp label(row), do: SiteLimits.text(row.label)

  defp placeholder(%{type: :integer, default: default}) when is_integer(default),
    do: to_string(default)

  defp placeholder(_row), do: nil
end

defmodule MishkaAutomation.Settings.LimitsForm.Save do
  @moduledoc """
  Saves the limits form (`MishkaAutomation.Settings.LimitsForm`) for its site
  (`MishkaAutomation.Helpers.FormSite`). A switch
  left off is not posted by the form, so every switch it does not name is saved as off. A number
  left empty is dropped by gervaz's `:key_map` before it gets here, so every number row the form
  does not name is checked as empty: it is refused with "A whole number is needed." under that
  row, and nothing is saved, unless the row is `clearable`, when the site's own value goes.
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Settings.SiteLimits

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    case FormSite.of(changeset.tenant, actor) do
      {:ok, site_id} -> saved(changeset, actor, site_id)
      :error -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context),
    do: {:error, Ash.Error.Forbidden.exception([])}

  defp saved(changeset, actor, site_id) do
    rows = SiteLimits.rows(site_id)
    typed = Ash.Changeset.get_attribute(changeset, :limits) || %{}
    opened = Ash.Changeset.get_attribute(changeset, :opened)

    left = for %{type: type, name: name} <- rows, into: %{}, do: {name, left_value(type)}
    mine = Meanwhile.rows(:limits, Map.merge(left, typed))
    now = Meanwhile.rows(:limits, SiteLimits.values(rows, site_id))

    with {:ok, mine} <- Meanwhile.mine(opened, mine, now),
         mine = Map.new(Meanwhile.of_rows(mine, :limits), &emptied/1),
         {:ok, values} <- SiteLimits.save(actor, site_id, rows, mine) do
      {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), limits: values})}
    else
      {:error, %{} = refused} when not is_struct(refused) ->
        {:error, Ash.Error.to_error_class(said(rows, refused))}

      {:error, error} ->
        {:error, error}
    end
  end

  # A row somebody else emptied is saved as empty too.
  defp emptied({name, nil}), do: {name, ""}
  defp emptied(row), do: row

  defp left_value(:boolean), do: false
  defp left_value(_number), do: ""

  defp said(rows, refused) do
    for %{name: name} <- rows, message = refused[name], message != nil do
      Ash.Error.Changes.InvalidAttribute.exception(field: name, path: [:limits], message: message)
    end
  end
end
