# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Templates do
  @moduledoc """
  What a new bot or a new team may start from (#38, #59): the entries every plugin puts on
  `"automation:bots:templates"` (`MishkaAutomation.Events.bot_templates/0`), each a `MishkaAutomation.Bots.Template`.
  Automation's own are `MishkaAutomation.Hooks.BotTemplates`, like any other plugin's; one that a site switched off adds
  none there.

  An entry that is not a template is left out with one warning, and of two with one key the first stands. A template
  gives nobody more than they have: a tool its maker may not use themselves is left out
  (`MishkaAutomation.Bots.Tools.beyond/3`).
  """

  alias MishkaAutomation.{Bot, BotRule, BotTeam, Events, Scope}
  alias MishkaAutomation.Bots.{Template, Tools}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaInstaller.Event.Hook

  require Logger

  @doc "The templates of `kind`, `:bot` or `:team`, for `site_id`, as the plugins hand them over."
  @spec all(:bot | :team, String.t() | nil) :: [Template.t()]
  def all(kind, site_id) do
    case Hook.call(Events.bot_templates(), %{site_id: site_id, templates: []}) do
      %{templates: templates} when is_list(templates) ->
        templates
        |> Enum.flat_map(&read/1)
        |> Enum.filter(&(&1.kind == kind))
        |> Enum.uniq_by(& &1.key)

      _nothing ->
        []
    end
  end

  defp read(%Template{} = template), do: [template]

  defp read(entry) when is_map(entry) do
    case Template.builder(entry) do
      {:ok, template} ->
        [template]

      {:error, _why} ->
        Logger.warning(
          "[mishka_automation] a template of a bot is left out, it is not one: #{inspect(entry[:key])}"
        )

        []
    end
  end

  defp read(_no_entry), do: []

  @doc "The template `key` of `kind`, or nil."
  @spec named(:bot | :team, String.t() | nil, String.t() | nil) :: Template.t() | nil
  def named(_kind, key, _site_id) when key in [nil, ""], do: nil
  def named(kind, key, site_id), do: kind |> all(site_id) |> Enum.find(&(&1.key == key))

  @doc "What the form \"New bot\" starts with from `template`, for `person` on `site_id`."
  @spec facts(Template.t(), map() | nil, String.t() | nil) :: map()
  def facts(template, person, site_id) do
    template
    |> Map.take([:name, :job, :words, :persona, :schedule])
    |> Map.put(:tools, may_have(template.tools, person, site_id))
  end

  @doc "Those of the tools `names` that `person` may give a bot of `site_id`."
  @spec may_have([String.t()], map() | nil, String.t() | nil) :: [String.t()]
  def may_have([], _person, _site_id), do: []

  def may_have(names, person, site_id) do
    known = Enum.filter(names, &Tools.for_bots?(&1, site_id))
    known -- Tools.beyond(known, person && AccessPermissions.with_permissions(person), site_id)
  end

  @doc """
  Makes the bots of the templates `keys` members of the new `team`, and gives it the rules of the team's template
  `from`, as `person`, in the transaction of the team. A key nobody knows is passed over.
  """
  @spec join(BotTeam.t(), [String.t()], String.t() | nil, map() | nil) :: :ok | {:error, term()}
  def join(team, keys, from, person) do
    known = if keys == [], do: [], else: all(:bot, team.site_id)

    with :ok <-
           keys
           |> Enum.uniq()
           |> Enum.flat_map(fn key -> Enum.filter(known, &(&1.key == key)) end)
           |> each(&member(&1, team, person)),
         do: :team |> named(from, team.site_id) |> rules(team, person)
  end

  defp member(template, team, person) do
    params =
      template
      |> facts(person, team.site_id)
      |> Map.merge(%{owner_id: team.owner_id, level: team.level, team_id: team.id})

    Scope.create(Bot, :create, params, person, team.site_id, quiet())
  end

  defp rules(nil, _team, _person), do: :ok

  defp rules(%{rules: rules}, team, person) do
    each(rules, fn text ->
      Scope.create(BotRule, :keep, %{team_id: team.id, text: text}, person, team.site_id, quiet())
    end)
  end

  defp each(list, fun) do
    Enum.reduce_while(list, :ok, fn one, :ok ->
      case fun.(one) do
        {:ok, _made} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  # They are made with their team, in one transaction.
  defp quiet, do: [context: %{warn_on_transaction_hooks?: false}]
end
