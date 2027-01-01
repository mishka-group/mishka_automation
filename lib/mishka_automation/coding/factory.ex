# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Factory do
  @moduledoc """
  The workflows of the software factory as the page Coding agents shows them (#40), in the order
  the design has them: those that are a template of the gallery
  (`MishkaAutomation.Hooks.CodingTemplates`) with how often the workflows made from them ran in the last
  seven days, and those this site has no template of, which say so.

  The count is one query, read as the system: it counts runs and shows none of them. A try in the
  sandbox does not count.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Plugins, Run}
  alias MishkaAutomation.Template.Page.Entry

  @typedoc "A card: `why` is the reason nobody may use it yet, `runs` nil then."
  @type card :: %{
          key: String.t(),
          name: String.t(),
          text: String.t(),
          icon: String.t(),
          tint: atom(),
          mix: [atom()],
          runs: non_neg_integer() | nil,
          why: String.t() | nil
        }

  # In the board's order, then the one it came before.
  @keys [
    :issue_to_pr,
    :pr_babysitter,
    :cve_watch,
    :post_deploy,
    :dedupe,
    :check_issues,
    :flaky_tests
  ]

  @doc "The cards for `user`'s site, or for every site to a master on All sites."
  @spec read(map()) :: [card()]
  def read(user) do
    cards = Enum.map(@keys, &{&1, card(Atom.to_string(&1))})
    counts = for({key, %{why: nil}} <- cards, do: key) |> counts(user)
    Enum.map(cards, fn {key, card} -> %{card | runs: counts[key]} end)
  end

  defp card(key) do
    case Plugins.fetch(:templates, key) do
      {:ok, module} -> module |> Entry.of_module() |> of_entry()
      :error -> later(key)
    end
  end

  defp of_entry(%Entry{} = entry),
    do: %{
      key: entry.key,
      name: entry.name,
      text: entry.description,
      icon: entry.icon,
      tint: entry.tint,
      mix: entry.mix,
      runs: nil,
      why: entry.refused
    }

  defp later(key) do
    {name, text, icon, tint} = about(key)

    %{
      key: key,
      name: name,
      text: text,
      icon: icon,
      tint: tint,
      mix: [],
      runs: nil,
      why: gettext("Not here yet.")
    }
  end

  defp about("issue_to_pr"),
    do:
      {gettext("Issue to pull request"),
       gettext("Reproduce, the smallest fix, evidence before and after, then a person."), "git",
       :lavender}

  defp about("pr_babysitter"),
    do:
      {gettext("Pull request babysitter"),
       gettext("Watches comments and CI, and answers or fixes what it can."), "eye", :blue}

  defp about("cve_watch"),
    do:
      {gettext("CVE watch"),
       gettext("Matches advisories to the lock files and ends in a pull request."), "shield",
       :lavender}

  defp about("post_deploy"),
    do:
      {gettext("Post-deploy check"),
       gettext("Checks the live site after a deploy. A failure comes back as a new signal."),
       "pulse", :green}

  defp about("dedupe"),
    do:
      {gettext("De-duplicate first"),
       gettext("Looks for an open task or pull request before anyone builds it twice."), "copy",
       :peach}

  defp about("check_issues"),
    do:
      {gettext("Check new issues first"),
       gettext("Sorts out spam and harmful issues before a coding agent hears of them."),
       "shield", :green}

  defp about("flaky_tests"),
    do:
      {gettext("Find flaky tests"),
       gettext("Lists the tests that failed and passed on the same code."), "beaker", :green}

  defp counts([], _user), do: %{}

  defp counts(keys, user) do
    week = DateTime.add(DateTime.utc_now(), -7, :day)

    aggregates =
      for key <- keys,
          template = Atom.to_string(key),
          do: {key, :count, query: Ash.Query.filter(Run, workflow.template_key == ^template)}

    user
    |> runs()
    |> Ash.Query.filter(inserted_at >= ^week and sandbox == false)
    |> Ash.aggregate!(aggregates)
  end

  defp runs(%{site_id: nil} = master),
    do: Ash.Query.for_read(Run, :master_list, %{}, actor: master, authorize?: false)

  defp runs(%{site_id: site_id} = user),
    do: Ash.Query.for_read(Run, :read, %{}, actor: user, tenant: site_id, authorize?: false)
end
