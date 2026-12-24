# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Source do
  @moduledoc """
  The bundle a comparison or an import works on (`MishkaAutomation.Theme.Agent`): the one the call
  carries, or, when it names `from_site`, the one `themes.export` answers there, so a theme of two
  sites of one CMS never passes through the agent.

  The export is a call of its own through the hub's door (`MishkaAutomation.Hub.Call.run/4`) as the
  same caller, with `site`: only a master names another site, the rules and the switches of that site
  hold, a run stays on its own site, and that site's log has the row. An export that asks a person
  first there is refused in words here, since no card could hand its bundle on. A theme bigger than one
  bundle is read piece by piece (`MishkaAutomation.Theme.Cut`), a call each, up to what one import
  holds (`MishkaAutomation.Theme.Bundle.limits/0`).
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.{Call, Error}
  alias MishkaAutomation.Theme.Bundle

  @export "themes.export"

  @doc """
  The bundle `asked` (the action's arguments) means, `shared` the call's shared context. `:error`
  carries the argument it is about and its sentence.
  """
  @spec bundle(map(), map() | nil) :: {:ok, map()} | {:error, {atom(), String.t()}}
  def bundle(asked, shared) do
    narrowed =
      Map.reject(Map.take(asked, [:parts, :names]), fn {_key, value} -> is_nil(value) end)

    case {asked[:bundle], asked[:from_site]} do
      {%{} = bundle, nil} when narrowed == %{} ->
        case Bundle.carried(bundle) do
          :ok -> {:ok, bundle}
          {:error, sentence} -> {:error, {:bundle, sentence}}
        end

      {%{}, nil} ->
        {:error,
         {:parts,
          gettext(
            "parts and names narrow what is read from from_site. A bundle is taken as it is."
          )}}

      {nil, site} when is_binary(site) ->
        read(site, narrowed, shared, nil)

      _both_or_none ->
        {:error,
         {:bundle,
          gettext(
            "Give the bundle of themes.export, or from_site to read it from another site of this CMS: one of the two."
          )}}
    end
  end

  # `held` is what was read so far and where the next piece begins.
  defp read(site, narrowed, %{hub: %{caller: caller}} = shared, held) do
    {read, last} = held || {nil, ""}
    asked = %{"whole" => true, "after" => last}
    input = for {key, value} <- narrowed, into: asked, do: {to_string(key), value}
    args = %{"site" => site, "input" => input}

    with {:alone, _tool} <- Call.verdict(caller, @export, args),
         {:ok, %{"bundle" => piece} = said} <-
           Call.run(caller, @export, args, most: 2 * Bundle.limits()[:call_bytes]),
         {:ok, bundle} <- together(read, piece) do
      if next = said["next"],
        do: read(site, narrowed, shared, {bundle, next}),
        else: {:ok, bundle}
    else
      {:error, sentence} when is_binary(sentence) ->
        {:error, {:from_site, sentence}}

      {:ask, _tool} ->
        {:error,
         {:from_site,
          gettext(
            "That site asks a person before themes.export. Call themes.export there with site, and give its bundle here."
          )}}

      not_read ->
        why = not_read |> Error.of() |> Error.sentence_of()

        {:error,
         {:from_site,
          plain("default", gettext_noop("The theme of that site was not read: {$why}"), why: why)}}
    end
  end

  defp read(_site, _narrowed, _not_by_hub, _held),
    do: {:error, {:from_site, gettext("Only a call of the MCP hub names from_site.")}}

  defp together(nil, piece), do: {:ok, piece}
  defp together(read, piece), do: Bundle.merge(read, piece)
end
