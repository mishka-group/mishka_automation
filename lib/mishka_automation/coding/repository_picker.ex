# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.RepositoryPicker do
  @moduledoc """
  The repositories a Setup form offers, such as a Coding agent step's
  (`MishkaAutomation.Coding.Step.SessionSetup`), read from the code host of the connection the form
  holds (`MishkaAutomation.Coding.Host`), a page at a time: a mishka_gervaz relation loader whose
  field has no resource.

  The connection is one the person may pick on the workflow's site, and "Who may use it" holds here
  as in a run of that workflow (`MishkaAutomation.Resources.Actions.Sign.allowed/3`), so nobody
  reads the names of repositories through a connection that is not for them. Four queries at
  most, then the host.

  A list that cannot be read is one line that says why, with nothing to pick. A field of the same form that
  has a resource, such as the machine of a Coding agent step, is read as mishka_gervaz reads it.
  """

  use MishkaGervaz.Form.Web.DataLoader.RelationLoader

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Coding.Repositories
  alias MishkaAutomation.Connection
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomationWeb.FormState

  @doc "The repositories pushed to last, page `opts[:page]`."
  @spec load_options(map(), map(), keyword()) :: {:ok, [{String.t(), String.t()}], boolean()}
  def load_options(field, state, opts \\ [])

  def load_options(%{resource: resource} = field, state, opts) when not is_nil(resource),
    do: super(field, state, opts)

  def load_options(_field, state, opts), do: read(state, "", opts)

  @doc "The repositories whose name holds `text`, page `opts[:page]`."
  @spec search_options(map(), map(), String.t(), keyword()) ::
          {:ok, [{String.t(), String.t()}], boolean()}
  def search_options(field, state, text, opts \\ [])

  def search_options(%{resource: resource} = field, state, text, opts)
      when not is_nil(resource),
      do: super(field, state, text, opts)

  def search_options(_field, state, text, opts), do: read(state, text, opts)

  @doc "A picked repository is its own label, so nothing is asked for it."
  @spec resolve_selected(map(), map(), [String.t()] | nil) :: {:ok, [{String.t(), String.t()}]}
  def resolve_selected(%{resource: resource} = field, state, keys) when not is_nil(resource),
    do: super(field, state, keys)

  def resolve_selected(_field, _state, keys),
    do: {:ok, for(key <- List.wrap(keys), do: {key, key})}

  defp read(%{defaults: defaults} = state, text, opts) do
    with name when name not in [nil, ""] <- FormState.value(state, :connection, nil),
         {:ok, connection} <- connection(name, defaults),
         {:ok, host} <- Repositories.host_of(connection),
         {:ok, page} <- host.repositories(connection, text, Keyword.get(opts, :page, 1)) do
      {:ok, Enum.map(page.repositories, &{&1.key, &1.key}), page.more?}
    else
      {:error, sentence} -> {:ok, [line(sentence)], false}
      _none -> {:ok, [line(gettext("Pick a connection first."))], false}
    end
  end

  @doc "An option that only says something: picking it picks nothing."
  @spec line(String.t()) :: {String.t(), String.t()}
  def line(sentence), do: {sentence, ""}

  defp connection(name, defaults) do
    workflow = fn -> Sign.workflow_of(defaults.site_id, defaults.workflow_id) end

    with true <- offered?(name, defaults),
         %Connection{} = connection <- named(name, defaults.site_id),
         :ok <- Sign.allowed(connection, :person, workflow) do
      {:ok, connection}
    else
      {:error, _why, sentence} -> {:error, sentence}
      _not_offered -> {:error, gettext("This connection is not one you may choose here.")}
    end
  end

  # Whole, since its host opens the secret for the one question it asks.
  defp named(name, site_id) do
    Connection
    |> Ash.Query.filter(name == ^name)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp offered?(name, defaults),
    do: Enum.any?(Repositories.connections(defaults), fn {_label, offered} -> offered == name end)
end
