# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BuildTrigger do
  @moduledoc """
  What a `MishkaAutomation.Trigger` holds once its type and settings are given: the type must be
  installed (`MishkaAutomation.Plugins.fetch/2` of `:trigger_types`), the settings are built by the type's settings
  module (a refused value is an error on its own name, under `settings`), its title comes from the
  type, a webhook gets its secret the first time (sealed, the whole of it handed back once in the
  record's `:secret` metadata), and a type that fires on a clock gets its next time.

  A new trigger takes the site's defaults for what it does not say (`MishkaAutomation.Triggers.Defaults`:
  the time zone and the missed-time rule of a schedule). While the site says a webhook must be
  signed, a person cannot add or edit one to "Nothing".
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.{Plugins, SiteClock}
  alias MishkaAutomation.Triggers.{Defaults, Secret}

  @people [:add, :master_add, :edit, :master_edit]

  @impl true
  def change(changeset, _opts, _context) do
    type = Changeset.get_attribute(changeset, :type)

    case Plugins.fetch(:trigger_types, type) do
      {:ok, module} ->
        build(changeset, module)

      :error ->
        Changeset.add_error(changeset,
          field: :type,
          message: gettext("This kind of trigger is not installed.")
        )
    end
  end

  defp build(changeset, module) do
    given = changeset |> Changeset.get_attribute(:settings) |> given(changeset, module)

    case settings(module.info().settings, given) do
      {:ok, settings} ->
        changeset
        |> signed(module, settings)
        |> Changeset.force_change_attributes(%{settings: settings, title: module.title(settings)})
        |> secret(module)
        |> next_at(module, settings)

      {:error, errors} ->
        Enum.reduce(errors, changeset, fn error, changeset ->
          Changeset.add_error(changeset,
            field: Map.get(error, :field, :settings),
            path: [:settings],
            message: Map.get(error, :message, gettext("This value is not allowed."))
          )
        end)
    end
  end

  defp given(settings, %{action_type: :create, tenant: site_id}, module) do
    shipped =
      case Plugins.key(module) do
        "schedule" ->
          %{
            "timezone" => Defaults.get("timezone", site_id),
            "missed" => Defaults.get("missed", site_id)
          }

        _other ->
          %{}
      end

    Map.merge(shipped, Value.string_keys(settings || %{}))
  end

  defp given(settings, _changeset, _module), do: Value.string_keys(settings || %{})

  defp settings(nil, _given), do: {:ok, %{}}

  defp settings(module, given) do
    case module.builder(given) do
      {:ok, struct} ->
        {:ok,
         struct
         |> Map.from_struct()
         |> Value.string_keys()
         |> Map.reject(fn {_k, v} -> is_nil(v) end)}

      {:error, errors} ->
        {:error, List.wrap(errors)}
    end
  end

  defp signed(changeset, module, %{"verify" => "none"}) do
    case Plugins.key(module) == "webhook" and changeset.action.name in @people and
           Defaults.get("signed", changeset.tenant) do
      true ->
        Changeset.add_error(changeset,
          field: :verify,
          path: [:settings],
          message:
            gettext(
              "This site needs every webhook to be checked. Pick a signature or a secret address."
            )
        )

      false ->
        changeset
    end
  end

  defp signed(changeset, _module, _settings), do: changeset

  defp secret(changeset, module) do
    case {Plugins.key(module), Changeset.get_attribute(changeset, :secret)} do
      {"webhook", nil} ->
        secret = Secret.new()

        changeset
        |> Changeset.force_change_attributes(%{
          secret: Secret.seal(secret),
          secret_hint: Secret.hint(secret)
        })
        |> Changeset.after_action(fn _changeset, trigger ->
          {:ok, Ash.Resource.put_metadata(trigger, :secret, secret)}
        end)

      _kept ->
        changeset
    end
  end

  defp next_at(changeset, module, settings) do
    case function_exported?(module, :next_at, 2) and
           Changeset.get_attribute(changeset, :on) != false do
      true ->
        Changeset.force_change_attribute(
          changeset,
          :next_at,
          settings |> SiteClock.settled(changeset.tenant) |> module.next_at(DateTime.utc_now())
        )

      false ->
        Changeset.force_change_attribute(changeset, :next_at, nil)
    end
  end
end
