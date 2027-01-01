# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.TrialPage do
  @moduledoc """
  A page of its own for one try of a wish in the page editor (`MishkaAutomation.AI.Evals.Builder`), since the
  talk about a page the site has belongs to the people who work on it.

  `open/4` makes an inactive page that nothing compiles and no workflow or list hears of, and opens it in an
  editor session as the person's page does. `heex/1` is the page as the session holds it now, `title/2` the one
  its draft has, `undo/1` the person's Undo and `close/2` the end: the session and the page are gone. A page
  whose try died with its node is removed by the next run (`sweep/1`).
  """

  require Ash.Query

  alias MishkaAutomation.AI.Assistant
  alias MishkaCmsBuilder.EditorSession
  alias MishkaCmsCore.Runtime.Authoring.{Drafts, Section, Tree}
  alias MishkaCmsCore.Runtime.Authoring.Tree.Serializer
  alias MishkaCmsCore.Runtime.Page

  @kind "page"
  @path "/automation-trial-"
  @quiet [context: %{defer_runtime: true}, authorize?: false]

  @doc "Opens a new page that holds `heex`, called `name`, for `person`."
  @spec open(String.t(), String.t(), String.t(), map()) ::
          {:ok, Assistant.document()} | {:error, term()}
  def open(site_id, name, heex, person) do
    with {:ok, tree} <- Tree.parse(heex),
         {:ok, template} <- Serializer.to_heex(tree),
         {:ok, page} <- made(site_id, name, template),
         {:ok, session} <- session(page, person) do
      :ok = MishkaCmsBuilder.Assistant.seat(session.token, person)
      {:ok, %{kind: @kind, id: page.id, token: session.token}}
    end
  end

  # Its notifications are handed back and dropped, so no workflow starts on it.
  defp made(site_id, name, template) do
    Page
    |> Ash.Changeset.for_create(
      :create,
      %{title: name, path: @path <> Ash.UUIDv7.generate(), template: template, active: false},
      [tenant: site_id] ++ @quiet
    )
    |> Ash.create(return_notifications?: true)
    |> case do
      {:ok, page, _unsent} -> {:ok, page}
      refused -> refused
    end
  end

  defp session(page, person) do
    status = Section.editing_status(@kind, page, [])

    EditorSession.open(%{
      section: Section.to_underscored(@kind),
      resource_id: page.id,
      site_id: page.site_id,
      actor_id: person.id,
      status: status,
      template: Section.template(@kind, page, status: status)
    })
  end

  @doc "The markup of the page as its session holds it now."
  @spec heex(Assistant.document()) :: String.t()
  def heex(%{token: token}) do
    {:ok, %{tree: tree}} = EditorSession.fetch(token)
    Serializer.serialize(tree)
  end

  @doc "The title in the page's draft, as `person` reads it; nil with no draft."
  @spec title(Assistant.document(), map()) :: String.t() | nil
  def title(%{id: id}, person) do
    case Drafts.list(@kind, %{id: id}, person) do
      [%{title: title} | _older] -> title
      [] -> nil
    end
  end

  @doc "Takes the last change back, as the person's Undo does."
  @spec undo(Assistant.document()) :: :ok | {:error, term()}
  def undo(%{token: token}) do
    with {:ok, _session} <- EditorSession.undo(token), do: :ok
  end

  @doc "Closes the session and removes the page of `site_id` with its drafts."
  @spec close(Assistant.document(), String.t()) :: :ok
  def close(%{id: id, token: token}, site_id) do
    :ok = EditorSession.close(token)
    Page |> Ash.Query.filter(id == ^id) |> remove(site_id)
  end

  @doc "Removes the pages of `site_id` whose try ended with no `close/2`, an hour after they were made."
  @spec sweep(String.t()) :: :ok
  def sweep(site_id) do
    Page
    |> Ash.Query.filter(string_starts_with(path, ^@path) and inserted_at < ago(1, :hour))
    |> remove(site_id)
  end

  defp remove(query, site_id) do
    %Ash.BulkResult{status: :success} =
      Ash.bulk_destroy!(
        query,
        :permanent_destroy,
        %{},
        @quiet ++ [tenant: site_id, strategy: [:stream], notify?: false, return_errors?: true]
      )

    :ok
  end
end
