# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.ReceiptReader do
  @moduledoc """
  Which saved receipts (`MishkaAutomation.Receipt`) a reader may read, by the core's three tests
  (`MishkaCmsCore.Agent.Receipts.get/3`), as a filter, so a receipt that fails one is "not found",
  the same as one that does not exist:

    1. the reader holds `admin:<surface>:agent:receipts` (a full admin of the surface holds it),
       the surface being the one the read is asked from (`admin_surface: :api` in the shared
       context is the API, anything else the dashboard);
    2. the receipt's site is in the reader's reach: a master reads every site, a site user its own
       (`MishkaCmsCore.Activity.Helpers.reach/1`);
    3. the reader is a full admin of the surface (`admin:<surface>:*`), or holds one of the
       receipt's `visibility` names.

  The third test runs in the query: a name of the row's `visibility` equals one the reader holds
  on the surface, or falls under one of its wildcards (`held/2`), the way the core's
  `MishkaCmsCore.Accounts.Checks.AccessPermissions.match?/3` reads them, so a receipt of an
  operation no longer installed is read by the same rule. No reader is no receipt.
  """

  use Ash.Policy.FilterCheck

  alias MishkaAutomation.Helpers.Value
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Activity.Helpers

  @impl true
  def describe(_opts),
    do: "actor may read the receipt: its permission, its site and the operation's visibility"

  @impl true
  def filter(actor, authorizer, _opts) do
    surface = AccessPermissions.surface(%{subject: subject(authorizer)})
    context = if surface == :api, do: %{shared: %{admin_surface: :api}}, else: %{}
    reader = AccessPermissions.with_permissions(actor)

    with reach when reach != :nothing <- Helpers.reach(reader),
         true <- AccessPermissions.match?(reader, context, permissions: [read(surface)]) do
      reach
      |> in_reach()
      |> visible(reader, context, surface)
    else
      _nobody -> expr(false)
    end
  end

  @doc """
  Whether `reader` holds the permission to read receipts in the dashboard, the first test alone: what
  a page asks before it offers something about receipts. The rows are still filtered by all three.
  """
  @spec reads?(map() | nil) :: boolean()
  def reads?(reader) do
    reader
    |> AccessPermissions.with_permissions()
    |> AccessPermissions.match?(%{}, permissions: [read(:dashboard)])
  end

  defp subject(%{subject: %{} = subject}), do: subject
  defp subject(_authorizer), do: %{}

  defp read(:api), do: "admin:api:agent:receipts"
  defp read(_dashboard), do: "admin:dashboard:agent:receipts"

  defp full(:api), do: "admin:api:*"
  defp full(_dashboard), do: "admin:dashboard:*"

  defp surface_prefix(:api), do: "admin:api"
  defp surface_prefix(_dashboard), do: "admin:dashboard"

  defp in_reach(:everything), do: expr(true)
  defp in_reach({:site, site_id}), do: expr(site_id == ^site_id)

  defp visible(reach, reader, context, surface) do
    case AccessPermissions.match?(reader, context, permissions: [full(surface)]) do
      true ->
        reach

      false ->
        {exact, patterns} = held(reader, surface)

        expr(
          ^reach and
            fragment(
              "EXISTS (SELECT 1 FROM unnest(?) AS v WHERE v = ANY(?::text[]) OR v LIKE ANY(?::text[]))",
              visibility,
              ^exact,
              ^patterns
            )
        )
    end
  end

  @doc """
  The names `reader` holds on `surface` (`admin:<surface>:…`), as the row's `visibility` is matched
  against them: `{exact, patterns}`, the names it holds as they are, and a `LIKE` pattern for each
  wildcard (`admin:dashboard:blog:*` is `admin:dashboard:blog:%`), as the core's
  `MishkaCmsCore.Accounts.Checks.AccessPermissions.covers?/2` reads a held wildcard. A name of the
  other surface never counts, as in the core.
  """
  @spec held(map(), :dashboard | :api) :: {[String.t()], [String.t()]}
  def held(reader, surface) do
    prefix = surface_prefix(surface) <> ":"

    names =
      reader
      |> own()
      |> Enum.filter(&String.starts_with?(&1, prefix))

    {wildcards, exact} = Enum.split_with(names, &String.ends_with?(&1, "*"))
    {exact, Enum.map(wildcards, &pattern/1)}
  end

  defp pattern(wildcard),
    do: (wildcard |> String.trim_trailing("*") |> Value.escape_like()) <> "%"

  defp own(%{permissions: permissions}) when is_list(permissions),
    do: Enum.flat_map(permissions, &name/1)

  defp own(_reader), do: []

  defp name(%{name: name}) when is_binary(name), do: [name]
  defp name(name) when is_binary(name), do: [name]
  defp name(_other), do: []
end
