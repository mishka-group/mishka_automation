# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Subject do
  @moduledoc """
  What the assistant of an editor works on (`MishkaAutomation.AI.Assistant`), by the key of that
  editor: a workflow (`MishkaAutomation.Builder.Subject.Workflow`), or a page, a layout, an error page
  or a component of the page editor (`MishkaAutomation.Builder.Subject.Section`).

  A subject is the same map for each, so the talk, its run and its answer are written once:

    * `kind` and `id`: the editor's key and the record's id, as `MishkaAutomation.AssistantMessage`
      keeps them;
    * `site_id` and `name`: the site the talk is on, and what a person calls the record;
    * `project_id`: the project whose budget pays, nil for the site's oldest;
    * `record`: the record itself.

  `open/3` answers one only for a person who may change the record in that editor, asked as the editor
  asks before it opens.
  """

  alias MishkaAutomation.Builder.Subject.{Section, Workflow}

  @type t :: %{
          kind: String.t(),
          id: String.t(),
          site_id: String.t(),
          name: String.t(),
          project_id: String.t() | nil,
          record: struct()
        }

  @typedoc """
  Where an answer ended, for the sentence the person reads then: `:looked` says what was done when
  nothing was sent, the rest what the person can say or do next.
  """
  @type ending :: :looked | :asks | :answered | :mend | :ready | :stopped | :failed

  @doc "The editors' keys it serves."
  @callback kinds() :: [String.t()]

  @doc "The record `id` of the editor `kind`, when `person` may change it there."
  @callback open(kind :: String.t(), id :: String.t(), person :: map()) ::
              {:ok, t()} | {:error, String.t()}

  @doc "The hub's tools a model uses for a wish, not for a question about what is there."
  @callback building() :: [String.t()]

  @doc "The hub's tools a model finds pictures of the media library with there, none for a workflow."
  @callback finding() :: [String.t()]

  @doc "Whether there is something in the record a question could be about."
  @callback anything?(MishkaAutomation.AssistantMessage.t()) :: boolean()

  @doc "What the record's own Audit says of it as it stands, for the answer that changed it, read as who asked."
  @callback to_do(MishkaAutomation.AssistantMessage.t()) :: [map()]

  @doc "The sentence of an answer that ended so, as `plain/3` takes it (`gettext_noop`)."
  @callback says(ending()) :: String.t()

  @subjects [Workflow, Section]

  @doc "The module that serves the editor `kind`, nil for one the assistant does not work in."
  @spec of(String.t()) :: module() | nil
  def of(kind), do: Enum.find(@subjects, &(kind in &1.kinds()))

  @doc "The keys of every editor the assistant works in."
  @spec kinds() :: [String.t()]
  def kinds, do: Enum.flat_map(@subjects, & &1.kinds())

  @doc "The record `id` of the editor `kind` as a subject, when `person` may change it there."
  @spec open(String.t(), String.t(), map()) :: {:ok, t()} | {:error, String.t()}
  def open(kind, id, person) do
    case of(kind) do
      nil -> Workflow.refused()
      module -> module.open(kind, id, person)
    end
  end
end
