# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.RepositoryPicker do
  @moduledoc """
  The repositories a Setup form offers
  (`MishkaAutomation.Coding.Hosts.GitHub.PullRequestSetup`), read from GitHub with the connection
  the form holds, a page at a time: a mishka_gervaz relation loader whose field has no resource.

  The connection is one the person may pick on the workflow's site, and "Who may use it" holds here
  as in a run of that workflow (`MishkaAutomation.Resources.Actions.Sign.allowed/3`), so nobody
  reads the names of repositories through a connection that is not for them. Three queries at
  most, then GitHub.

  A list that cannot be read is one line that says why, with nothing to pick.
  """

  use MishkaGervaz.Form.Web.DataLoader.RelationLoader

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Hosts.GitHub.{Api, PullRequest, Repository}
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomationWeb.FormState

  @doc "The repositories pushed to last, page `opts[:page]`."
  @spec load_options(map(), map(), keyword()) :: {:ok, [{String.t(), String.t()}], boolean()}
  def load_options(_field, state, opts \\ []), do: read(state, "", opts)

  @doc "The repositories whose name holds `text`, page `opts[:page]`."
  @spec search_options(map(), map(), String.t(), keyword()) ::
          {:ok, [{String.t(), String.t()}], boolean()}
  def search_options(_field, state, text, opts \\ []), do: read(state, text, opts)

  @doc "A picked repository is its own label, so nothing is asked for it."
  @spec resolve_selected(map(), map(), [String.t()] | nil) :: {:ok, [{String.t(), String.t()}]}
  def resolve_selected(_field, _state, keys),
    do: {:ok, for(key <- List.wrap(keys), do: {key, key})}

  defp read(%{defaults: defaults} = state, text, opts) do
    with name when name not in [nil, ""] <- FormState.value(state, :connection, nil),
         {:ok, client} <- client(name, defaults),
         {:ok, page} <- Repository.page(client, text, Keyword.get(opts, :page, 1)) do
      {:ok, Enum.map(page.repositories, &{&1.key, &1.key}), page.more?}
    else
      {:error, %{message: sentence}} -> {:ok, [line(sentence)], false}
      _none -> {:ok, [line(gettext("Pick a connection first."))], false}
    end
  end

  @doc "An option that only says something: picking it picks nothing."
  @spec line(String.t()) :: {String.t(), String.t()}
  def line(sentence), do: {sentence, ""}

  defp client(name, defaults) do
    workflow = fn -> Sign.workflow_of(defaults.site_id, defaults.workflow_id) end

    with true <- offered?(name, defaults),
         {:ok, %{connection: connection, attach: attach}} <-
           Sign.for_memory(defaults.site_id, name),
         :ok <- Sign.allowed(connection, :person, workflow) do
      {:ok, Api.client(connection, attach)}
    else
      false ->
        {:error, Api.final(gettext("This connection is not one you may choose here."))}

      {:error, _why, sentence} ->
        {:error, Api.final(sentence)}
    end
  end

  defp offered?(name, defaults),
    do: Enum.any?(PullRequest.connections(defaults), fn {_label, offered} -> offered == name end)
end
