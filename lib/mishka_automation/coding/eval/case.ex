# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Eval.Case do
  @moduledoc """
  The input of an example of the suite "Coding agents" (`MishkaAutomation.Coding.Eval.Subject`, #24): one small
  task on a repository, as a `MishkaAutomation.CodingTask` is made of it.

  `base` is the commit every try starts from, so two runs solve the same task. An empty `checks` are the usual
  ones of the site, as for any task. `dollars`, a text such as `"1.50"`, is the most one try may cost, and
  `minutes` how long it may take, its checks included.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Coding.{Checks, Repositories}
  alias MishkaAutomation.{Project, Shapes}

  @dollars Decimal.new("0.1")
  @most_dollars 50

  guardedstruct authorized_fields: true do
    field :project_id, String.t(), enforce: true, derives: "validate(uuid)"
    field :connection_id, String.t(), derives: "validate(optional=[uuid])"

    field :repository, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=200)"

    field :base, String.t(),
      derives: "sanitize(trim, downcase) validate(optional=[string, max_len=64])"

    field :title, String.t(),
      enforce: true,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=200)"

    field :body, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=20000)"

    field :checks, list(String.t()), default: [], derives: "validate(list, max_len=20)"
    field :check_options, map(), default: %{}, derives: "validate(map)"

    field :rounds, integer(),
      default: 2,
      derives: "validate(integer, min_len=0, max_len=5)",
      doc: "How many times its agent may mend what a check refused."

    field :dollars, String.t(), default: "1", derives: "validate(string, not_empty, max_len=10)"
    field :minutes, integer(), default: 30, derives: "validate(integer, min_len=5, max_len=240)"
  end

  @repository ~r/\A[\w.-]+(\/[\w.-]+)*\z/
  @commit ~r/\A([0-9a-f]{40}|[0-9a-f]{64})\z/

  @doc "The case an example's `input` holds, or what is wrong with it."
  @spec of(map()) :: {:ok, t()} | {:error, String.t()}
  def of(input) do
    case builder(input) do
      {:ok, kase} -> kase |> wrong() |> then(&if(&1, do: {:error, &1}, else: {:ok, kase}))
      {:error, _shape} -> {:error, shape()}
    end
  end

  defp shape,
    do:
      gettext(
        "A case needs a project, a repository, a title, what is wrong, at most 5 fix rounds, and between 5 and 240 minutes."
      )

  defp wrong(kase) do
    cond do
      not Regex.match?(@repository, kase.repository) ->
        gettext("A repository, like owner/name.")

      is_binary(kase.base) and not Regex.match?(@commit, kase.base) ->
        gettext("A commit is its whole hash, 40 or 64 letters.")

      not dollars?(kase.dollars) ->
        gettext("Between $0.10 and ${$most} for one try.", most: @most_dollars)

      not is_list(kase.checks) or Checks.wanted(kase) == [] ->
        gettext("None of the checks it names is on this site.")

      true ->
        nil
    end
  end

  defp dollars?(text) do
    case Decimal.parse(text) do
      {dollars, ""} ->
        not Decimal.lt?(dollars, @dollars) and not Decimal.gt?(dollars, @most_dollars)

      _no_number ->
        false
    end
  end

  @doc """
  `input` as an example keeps it, when `site_id` has its project and a connection to the place its code is kept.
  Two queries.
  """
  @spec kept(map(), String.t()) :: {:ok, map()} | {:error, String.t()}
  def kept(input, site_id) do
    with {:ok, kase} <- of(input),
         :ok <- project(kase.project_id, site_id),
         {:ok, _host, _connection} <-
           kase
           |> Map.take([:project_id, :connection_id])
           |> Map.put(:site_id, site_id)
           |> Repositories.host() do
      {:ok, Shapes.to_data(kase)}
    end
  end

  defp project(id, site_id) do
    Project
    |> Ash.Query.filter(id == ^id)
    |> Ash.exists?(tenant: site_id, authorize?: false)
    |> if(do: :ok, else: {:error, gettext("Its project is not here any more.")})
  end
end
