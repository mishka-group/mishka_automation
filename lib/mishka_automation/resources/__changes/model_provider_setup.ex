# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ModelProviderSetup do
  @moduledoc """
  What `MishkaAutomation.ModelProvider`'s writes check and fill from what was typed:

    * `kind` names an installed provider plugin (`MishkaAutomation.Plugins`, `:model_providers`);
      a new row without a name takes the kind's label, and without a wire the kind's own;
    * `wire` is one the kind speaks (its own, or one of its `wires`);
    * `base_url`, when given, is an http or https address with a host, kept without its trailing
      `/`;
    * `embeds_url`, when given, is such an address too, on the host of the provider's own address
      (`MishkaAutomation.Connection.Address.same_host?/2`): its key goes to no other host. A changed
      `base_url` is held against it as well;
    * `headers` are at most 20, each a header name (letters, digits and `-`) with a text value of at
      most 500 characters, and never one whose name says it carries a secret (an
      `authorization`, an `api-key`, a `token`, a `secret`, a `password` or a `cookie` in it, such
      as `x-goog-api-key`): a key is a connection. `session_header` is not one of those either.
      Names are kept in lower case;
    * changed `limits` clear `cap_told_for`, so people hear of the new monthly cap too;
    * the `turned_off` argument turns it off now with its `reason`, or on again (the reason goes).

  Each refusal is one sentence under its field.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Resources.Changes.Helpers, only: [unless_given: 3, refuse: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Connection.Address
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.StepType.Net

  @most_headers 20

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> kind()
    |> address(:base_url)
    |> address(:embeds_url)
    |> embeds_on_its_host()
    |> headers()
    |> session_header()
    |> turned_off()
    |> told_again()
  end

  # Limits that changed: the next call its monthly cap stops is told of again.
  defp told_again(changeset) do
    case Changeset.changing_attribute?(changeset, :limits) do
      true -> Changeset.force_change_attribute(changeset, :cap_told_for, nil)
      false -> changeset
    end
  end

  defp kind(changeset) do
    case Plugins.fetch(:model_providers, Changeset.get_attribute(changeset, :kind)) do
      {:ok, module} ->
        values = Plugins.values(module)

        changeset
        |> unless_given(:name, values.label)
        |> unless_given(:wire, values.wire)
        |> wire([values.wire | values.wires])

      :error ->
        refuse(changeset, :kind, gettext("Choose a kind of provider that is installed."))
    end
  end

  defp wire(changeset, wires) do
    case Changeset.get_attribute(changeset, :wire) in wires do
      true -> changeset
      false -> refuse(changeset, :wire, gettext("This provider does not speak that wire."))
    end
  end

  defp address(changeset, field) do
    case Changeset.get_attribute(changeset, field) do
      nil ->
        changeset

      typed ->
        case Net.web_url?(typed) do
          true ->
            Changeset.force_change_attribute(
              changeset,
              field,
              String.trim_trailing(typed, "/")
            )

          false ->
            refuse(changeset, field, gettext("An address like https://models.example/v1."))
        end
    end
  end

  defp embeds_on_its_host(changeset) do
    embeds = Changeset.get_attribute(changeset, :embeds_url)
    own = Changeset.get_attribute(changeset, :base_url) || kind_address(changeset)

    # One that is no address was named already.
    named? = Enum.any?(changeset.errors, &(Map.get(&1, :field) == :embeds_url))

    case is_nil(embeds) or named? or (is_binary(own) and Address.same_host?(own, embeds)) do
      true ->
        changeset

      false ->
        refuse(
          changeset,
          :embeds_url,
          gettext(
            "This is on another host than the provider's address. Its key goes only to the host it was given for."
          )
        )
    end
  end

  defp kind_address(changeset) do
    case Plugins.fetch(:model_providers, Changeset.get_attribute(changeset, :kind)) do
      {:ok, module} -> Plugins.values(module).base_url
      :error -> nil
    end
  end

  defp headers(changeset) do
    headers = Changeset.get_attribute(changeset, :headers) || %{}

    kept =
      Map.new(headers, fn {name, value} -> {name |> to_string() |> String.downcase(), value} end)

    cond do
      map_size(kept) > @most_headers ->
        refuse(changeset, :headers, gettext("At most 20 extra headers."))

      Enum.any?(kept, fn {name, _value} -> secret?(name) end) ->
        refuse(
          changeset,
          :headers,
          gettext("A key never goes in a header here: it is a connection of the site.")
        )

      Enum.all?(kept, &header?/1) ->
        Changeset.force_change_attribute(changeset, :headers, kept)

      true ->
        refuse(
          changeset,
          :headers,
          gettext("A header is a name of letters, digits and dashes, with a short text value.")
        )
    end
  end

  defp secret?(nil), do: false

  defp secret?(name),
    do:
      Regex.match?(
        ~r/authorization|api-?key|token(?!s)|secret|password|cookie/,
        String.downcase(name)
      )

  defp header?({name, value}),
    do:
      Regex.match?(~r/^[a-z0-9][a-z0-9-]{0,79}$/, name) and is_binary(value) and
        String.length(value) <= 500

  defp session_header(changeset) do
    case changeset |> Changeset.get_attribute(:session_header) |> secret?() do
      true ->
        refuse(
          changeset,
          :session_header,
          gettext("A key never goes in a header here: it is a connection of the site.")
        )

      false ->
        changeset
    end
  end

  defp turned_off(changeset) do
    case {Changeset.get_argument(changeset, :turned_off), changeset.data.turned_off_at} do
      {true, nil} ->
        changeset
        |> Changeset.force_change_attribute(:turned_off_at, DateTime.utc_now())
        |> Changeset.force_change_attribute(
          :turned_off_reason,
          Changeset.get_argument(changeset, :reason)
        )

      {false, _when} ->
        changeset
        |> Changeset.force_change_attribute(:turned_off_at, nil)
        |> Changeset.force_change_attribute(:turned_off_reason, nil)

      _same ->
        changeset
    end
  end
end
