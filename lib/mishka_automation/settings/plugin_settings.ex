# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.PluginSettings do
  @moduledoc """
  The settings an installed plugin declares for itself, shown on its page
  (`/admin/dashboard/automation/settings/plugins/<package>`, its Settings tab), saved there per site
  and read back by the plugin.

  A plugin declares its fields on the mishka_installer event `"automation:plugin:settings"`,
  handed `%{settings: %{package => fields}}`; it puts its own under its package's name (its
  OTP app, as the Plugins part names it). A field is a `MishkaAutomation.Settings.PluginSettings.Field`
  or the map its builder takes:

      defmodule MyPlugin.AutomationSettings do
        use MishkaInstaller.Event.Hook, event: "automation:plugin:settings", initial: %{priority: 50}

        @impl true
        def call(%{settings: settings} = data) do
          fields = [
            %{name: "region", type: :select, label: "Region", default: "eu",
              options: [{"Europe", "eu"}, {"America", "us"}]},
            %{name: "batch", type: :number, label: "Items in one batch", unit: "items",
              min: 1, max: 500, default: 50}
          ]

          {:reply, %{data | settings: Map.put(settings, "my_plugin", fields)}}
        end
      end

  The plugin reads what a site saved with `read/2` (`MishkaAutomation.Settings.PluginSettings.read("my_plugin", site_id)`):
  every field's saved value, the site's own over All sites', else its default. A field that does
  not build is dropped with one log line. Automation's Autonomy levels keep theirs in
  `MishkaAutomation.Workflow.Trust.settings/0`; `fields/1` answers either.

  A plugin that adds rows to the Settings page's Limits part (`"automation:settings:limits"`,
  `MishkaAutomation.Settings.SiteLimits`) with names starting with its package and a dot shows
  them on its page too (`limit_rows/2`).
  """

  require Logger

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Settings.{SiteLimits, StandIns}
  alias MishkaAutomation.Workflow.Trust

  @event MishkaAutomation.Events.plugin_settings()

  defmodule Field do
    @moduledoc """
    One setting a plugin declares:

      * `name` - unique in the plugin, the key `read/2` answers it under
      * `type` - `:number` (a whole number between `min` and `max`), `:toggle` or `:select` (one of
        `options`, each `{label, value}`)
      * `label`, `note`, `unit` - the words the page shows, translated by the plugin
      * `default` - what `read/2` answers when the site saved nothing
      * `span` - how many of the window's two columns it takes
    """
    use GuardedStruct

    guardedstruct do
      field(:name, String.t(), enforce: true, derives: "validate(string, not_empty)")
      field(:type, atom(), enforce: true, derives: "validate(enum=Atom[number::toggle::select])")
      field(:label, String.t(), enforce: true, derives: "validate(string, not_empty)")
      field(:note, String.t())
      field(:unit, String.t())
      field(:default, any())
      field(:min, integer())
      field(:max, integer())
      field(:options, list(), default: [])
      field(:span, integer(), default: 2)
    end
  end

  @doc "The event a plugin declares its settings on."
  @spec event() :: String.t()
  def event, do: @event

  @doc """
  Every installed plugin's declared fields, by package name, each field as the page's keyword
  list (`name`, `type`, `label`, `note`, `unit`, `default`, `min`, `max`, `options`, `span`). One
  run of the event.
  """
  @spec declared() :: %{String.t() => [keyword()]}
  def declared do
    case MishkaInstaller.Event.Hook.call(@event, %{settings: %{}}) do
      %{settings: %{} = settings} ->
        Map.new(settings, fn {id, fields} -> {to_string(id), built(id, List.wrap(fields))} end)

      _nothing ->
        %{}
    end
  end

  @doc "The fields of the plugin `id`: the Autonomy levels' own (`Trust.settings/0`), else what it declares."
  @spec fields(String.t()) :: [keyword()]
  def fields(id) do
    case Trust.plugin() do
      ^id -> Trust.settings()
      _installed -> Map.get(declared(), id, [])
    end
  end

  @doc """
  `{:ok, kept}` when the values `kept` of the plugin `id`, each right on its own, fit together, else
  `{:error, refused}`, a sentence by name: the Autonomy levels' (`MishkaAutomation.Workflow.Trust.refused/1`).
  """
  @spec together(String.t(), map()) :: {:ok, map()} | {:error, %{String.t() => String.t()}}
  def together(id, kept) do
    with ^id <- Trust.plugin(),
         refused when refused != %{} <- Trust.refused(kept) do
      {:error, refused}
    else
      _fits -> {:ok, kept}
    end
  end

  @doc """
  What `site_id` (nil: All sites) holds for each of the plugin `id`'s fields, by name: the site's
  own saved value, else All sites', else the field's default. The plugin's own read.
  """
  @spec read(String.t(), String.t() | nil) :: %{String.t() => term()}
  def read(id, site_id) do
    saved = StandIns.plugin_saved(id, site_id)
    Map.new(fields(id), &{&1[:name], Map.get(saved, &1[:name], &1[:default])})
  end

  @doc """
  The Limits rows the plugin `id` adds (their names start with `id` and a dot), each
  `%{label:, value:, unit:}` with `site_id`'s value.
  """
  @spec limit_rows(String.t(), String.t() | nil) :: [map()]
  def limit_rows(id, site_id) do
    rows = Enum.filter(SiteLimits.rows(site_id), &String.starts_with?(&1.name, id <> "."))
    values = SiteLimits.values(rows, site_id)

    Enum.map(rows, fn row ->
      %{
        label: SiteLimits.text(row.label),
        value: values[row.name],
        unit: SiteLimits.text(row.unit)
      }
    end)
  end

  defp built(id, fields) do
    Enum.flat_map(fields, fn field ->
      entry = if is_struct(field), do: Map.from_struct(field), else: field

      case is_map(entry) && Field.builder(entry) do
        {:ok, built} ->
          [built |> Map.from_struct() |> Enum.to_list()]

        _malformed ->
          Logger.warning(
            "dropped a malformed setting of the plugin #{id}: #{Raised.entry(field)}"
          )

          []
      end
    end)
  end
end
