# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.StarterPermission do
  @moduledoc """
  The one more CMS permission a workflow may ask of whoever starts it ("Who starts it also needs",
  its Settings tab), beside the role in its project: a role never widens what the starter's own CMS
  permissions allow (#10). It is kept on the workflow (`starter_permission`, a permission name of
  the CMS, empty for none), so a change holds at once, with no publish.

  `refusal/3` is the one answer for every door. The start of a run asks it
  (`MishkaAutomation.Engine.BeforeStart.rights/3`), so the button, a start of many, the API, the
  hub, a script, a workflow another one runs, and "Run it again" are refused alike; a memory run
  asks it through the trigger its node keeps (`MishkaAutomation.Memory.Triggers`). The pages ask it
  before the press, and the Audit asks it for the workflow's own person (`starter_permission`).

  The person who counts is the one the run acts as: who presses, whoever's hub key calls, and for
  a schedule, an event or a webhook the workflow's owner.

  A sandbox run is not refused, since it only writes down what it would do, unless one of its steps
  is set to run for real.

  Who holds the permission is read by its name, as the CMS grants it
  (`MishkaCmsCore.Accounts.Checks.AccessPermissions.beyond/2`): a wildcard above it holds it, on
  whichever surface the start came from. A workflow that asks for none costs nothing.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.Permission

  @doc "Whether `person` holds what `workflow` asks of whoever starts it."
  @spec holds?(map(), map() | nil) :: boolean()
  def holds?(%{starter_permission: nil}, _person), do: true

  def holds?(%{starter_permission: name}, person) when is_binary(name),
    do: AccessPermissions.beyond(person, [name]) == []

  @doc """
  Why `person` may not start `workflow`, in one sentence that names the permission in words; nil
  when they may. `who` is `:you` for a person who starts it, `:runs_as` for the person a trigger or
  another run starts it as. The permission's words are read only for a refusal.
  """
  @spec refusal(map(), map() | nil, :you | :runs_as) :: String.t() | nil
  def refusal(workflow, person, who \\ :you) do
    case holds?(workflow, person) do
      true -> nil
      false -> sentence(who, in_words(workflow.starter_permission))
    end
  end

  defp sentence(:you, permission),
    do:
      plain(
        "default",
        gettext_noop(
          "Starting this workflow also needs a CMS permission you do not hold: {$permission}."
        ),
        permission: permission
      )

  defp sentence(:runs_as, permission),
    do:
      plain(
        "default",
        gettext_noop(
          "Starting this workflow also needs a CMS permission the person it runs as does not hold: {$permission}."
        ),
        permission: permission
      )

  @doc "The permission `name` with what it lets a person do, as the CMS describes it. One read."
  @spec in_words(String.t()) :: String.t()
  def in_words(name), do: hd(all_in_words([name]))

  @doc "Each permission of `names` as `in_words/1` says it, in their order. One read for all of them."
  @spec all_in_words([String.t()]) :: [String.t()]
  def all_in_words(names) do
    labels =
      Permission
      |> Ash.Query.filter(name in ^names)
      |> Ash.Query.select([:name, :description])
      |> Ash.read!(authorize?: false, tenant: nil)
      |> Map.new(&{&1.name, label(&1)})

    Enum.map(names, &Map.get(labels, &1, &1))
  end

  @doc "A permission as a picker and a sentence show it: `admin:dashboard:blog:post (Writing posts)`."
  @spec label(map()) :: String.t()
  def label(%{name: name, description: text}) when is_binary(text) and text != "",
    do: name <> " (" <> String.trim_trailing(text, ".") <> ")"

  def label(%{name: name}), do: name
end
