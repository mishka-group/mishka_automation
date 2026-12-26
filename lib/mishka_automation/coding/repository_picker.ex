# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.RepositoryPicker do
  @moduledoc """
  The repositories a Setup form offers, such as a Coding agent step's
  (`MishkaAutomation.Coding.Step.SessionSetup`), read from the code host of the connection the form
  holds (`MishkaAutomation.Coding.Host`), a page at a time: a mishka_gervaz relation loader whose
  field has no resource.

  "New task" (`MishkaAutomation.Coding.Tasks.TaskForm`) has no workflow: there it is the connection its task
  will have (`MishkaAutomation.Coding.Repositories.host/1`), the picked one or the only one of the project.

  The connection is one the person may pick on the site, and "Who may use it" holds here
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
  alias MishkaAutomationWeb.{FormState, Pickers}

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

  defp read(state, text, opts) do
    with {:ok, host, connection} <- host(state),
         {:ok, page} <- host.repositories(connection, text, Keyword.get(opts, :page, 1)) do
      {:ok, Enum.map(page.repositories, &{&1.key, &1.key}), page.more?}
    else
      {:error, sentence} -> {:ok, [line(sentence)], false}
    end
  end

  # A step is in a workflow; a new task is in none.
  defp host(%{defaults: %{workflow_id: "" <> _id, actor: _person} = defaults} = state) do
    with name when name not in [nil, ""] <- FormState.value(state, :connection, nil),
         {:ok, connection} <- connection(name, defaults),
         {:ok, host} <- Repositories.host_of(connection) do
      {:ok, host, connection}
    else
      {:error, sentence} -> {:error, sentence}
      _none -> {:error, gettext("Pick a connection first.")}
    end
  end

  defp host(state) do
    site_id = Pickers.site_id(state)
    given = %{site_id: site_id, connection_id: picked(state, :connection_id)}

    with project_id when is_binary(project_id) and is_binary(site_id) <-
           picked(state, :project_id),
         {:ok, host, connection} <-
           given |> Map.put(:project_id, project_id) |> Repositories.host(),
         true <-
           offered?(to_string(connection.name), %{site_id: site_id, actor: state.current_user}) do
      {:ok, host, connection}
    else
      {:error, sentence} -> {:error, sentence}
      false -> {:error, not_offered()}
      _none -> {:error, gettext("Pick a project first.")}
    end
  end

  defp picked(state, field) do
    case state |> FormState.value(field, "") |> Ecto.UUID.cast() do
      {:ok, id} -> id
      :error -> nil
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
      _not_offered -> {:error, not_offered()}
    end
  end

  defp not_offered, do: gettext("This connection is not one you may choose here.")

  # Whole, since its host opens the secret for the one question it asks.
  defp named(name, site_id) do
    Connection
    |> Ash.Query.filter(name == ^name)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp offered?(name, defaults),
    do: Enum.any?(Repositories.connections(defaults), fn {_label, offered} -> offered == name end)
end
