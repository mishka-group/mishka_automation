# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Publishing do
  @moduledoc """
  The manual create of the builder's Roll back form (`MishkaAutomation.Builder.RollBack`): it
  reads the workflow as the actor and runs `:restore`, so every policy and rule stays the
  workflow's. The record it gives back names the version that is now live.

  ## The builder's stage

  The workflow builder publishes through the builder's own stage
  (`MishkaCmsCore.Builder.Kind`'s `stage`): its button, its pill and its gates
  (`builder:publish:before`, `builder:publish:after`). The stage's window
  (`MishkaAutomationWeb.Builder.FormWindow.Publish`) asks what changed with
  `MishkaAutomation.Builder.PublishNote`, then the builder calls `publish/3` with it, which runs
  `:go_live` as the actor. `label/1` and `pill/1` are the stage's words, read from the workflow
  and its newest version: "Publish v3" while the draft differs from the live version, else
  "Published"; "v3 draft · v2 live", "v2 live", or "Draft, never published".

  The builder refuses a publish while the document has an `:error` finding, and counts them
  ("Fix 2 things first"): the draft's own problems (`MishkaAutomationWeb.Builder.Document.problems/2`)
  and the open items of its to-do list that the draft itself decides (`findings/2`: someone answers
  its cards, and every item another extension adds on `"automation:workflow:to_do"`). "Try it once
  in the sandbox" is left out of the findings, because the same errors stop the Preview that does
  it; `publish/3` still refuses while it, or any item, is open, with how many and which ("Fix 1
  thing first: Try it once in the sandbox.").

  ## Telemetry

    * `[:mishka_cms, :automation_builder, :published]` after a publish from the builder's stage,
      with the measurement `:number` (the version now live) and the metadata `:workflow_id` and
      `:how` (`:stage`).
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Version, Workflow}
  alias MishkaAutomation.Workflow.{Draft, ToDo}

  @impl true
  def create(changeset, opts, %{actor: actor}) do
    args = Map.merge(changeset.attributes, changeset.arguments)

    with {:ok, workflow} <-
           Ash.get(Workflow, args.workflow_id, action: :read_any, actor: actor),
         {:ok, done} <- run(opts[:action], workflow, args, actor: actor, tenant: workflow.site_id),
         {:ok, done} <- Ash.load(done, [:live_version], actor: actor, tenant: workflow.site_id) do
      number = done.live_version && done.live_version.number

      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         workflow_id: done.id,
         number: number,
         draft: done.draft,
         said: said(opts[:action], number)
       })}
    end
  end

  defp run(:restore, workflow, args, opts),
    do: MishkaAutomation.restore_workflow(workflow, args.version_id, %{note: args[:reason]}, opts)

  defp said(:publish, number), do: gettext("v%{n} is live. New runs use it.", n: number)

  defp said(:restore, number),
    do: gettext("Rolled back: it is live again as v%{n}.", n: number)

  @doc """
  Publishes the workflow the builder has open (`ctx.id`) with what changed (`params["note"]`):
  `:go_live` as the actor, once its to-do list is done. The builder saved the draft first.
  """
  @spec publish(map(), map(), map()) :: {:ok, %{said: String.t()}} | {:error, String.t()}
  def publish(_document, params, %{id: id, actor: actor}) when is_binary(id) do
    note = params["note"]

    with {:ok, workflow} <- workflow(id, actor, [:to_do]),
         :ok <- done(workflow.to_do),
         {:ok, done} <-
           MishkaAutomation.go_live(workflow, %{note: note},
             actor: actor,
             tenant: workflow.site_id,
             load: [:live_version]
           ) do
      number = done.live_version.number

      :telemetry.execute(
        [:mishka_cms, :automation_builder, :published],
        %{number: number},
        %{workflow_id: id, how: :stage}
      )

      {:ok, %{said: said(:publish, number)}}
    else
      {:error, reason} when is_binary(reason) -> {:error, reason}
      {:error, error} -> {:error, MishkaGervaz.Errors.format_flash_message(error, Workflow)}
    end
  end

  def publish(_document, _params, _ctx), do: {:error, gettext("This workflow could not be read.")}

  defp done(items) do
    case Enum.reject(items, & &1.done) do
      [] ->
        :ok

      open ->
        {:error,
         ngettext(
           "Fix 1 thing first: %{things}.",
           "Fix %{count} things first: %{things}.",
           length(open),
           things: Enum.map_join(open, ", ", &translated(&1.label))
         )}
    end
  end

  @doc """
  The open to-do items of `draft` (`MishkaAutomation.Workflow.ToDo`) as the builder's `:error`
  findings (`MishkaAutomationWeb.Builder.Audit`), read from the draft alone, with no query: every
  item but the draft's own problems (`steps`, `set_up`, already its findings) and the first try in
  the sandbox (a warning of the Audit). `ctx.id` names the workflow for another extension's items.

  "Someone answers its cards" is one finding per step that asks a person and names no one
  (`MishkaAutomation.Workflow.ToDo.unanswered/1`), pinned on it (`:node`, which the Audit's row
  names), under "People", with the fix "Make me the answerer"; its row press puts the cursor in
  Who answers (`field`). Another extension's item is
  listed under its own `group` with its own `rule` (its key when it names none), so a
  `builder:audit:fixes` plugin can offer a fix for it.
  """
  @spec findings(map(), map()) :: [MishkaCmsCore.Builder.Kind.Document.problem()]
  def findings(draft, ctx) do
    %{id: ctx[:id], draft: draft, draft_problems: [], tried_in_sandbox: true}
    |> ToDo.items()
    |> Enum.reject(&(&1.done or &1.key in ~w(steps set_up sandbox)))
    |> Enum.flat_map(&finding(&1, draft))
  end

  defp finding(%{key: "answers"} = item, draft) do
    case ToDo.unanswered(draft) do
      [] ->
        [answers(item, %{message: translated(item.label)})]

      steps ->
        Enum.map(steps, &answers(item, %{message: translated(item.label), node: &1["id"]}))
    end
  end

  defp finding(item, _draft) do
    [
      %{
        rule: item.rule || item.key,
        level: :error,
        group: translated(item.group || gettext_noop("Before you publish")),
        message: translated(item.label),
        fixes: []
      }
    ]
  end

  defp answers(_item, found) do
    Map.merge(found, %{
      rule: "answers",
      level: :error,
      field: "answered_by",
      group: gettext("People"),
      detail:
        gettext(
          "A run stops at this step until a person answers its card. No one is named, so the card would wait until it expires."
        ),
      suggestion: gettext("Name a person or a role in Who answers."),
      fixes: [%{fix: "me", label: gettext("Make me the answerer")}]
    })
  end

  defp translated(text), do: Gettext.gettext(MishkaCmsCore.Gettext, text)

  @doc """
  Whether the editor's actor may publish the workflow `ctx.id` (the stage's `may`): whether
  `MishkaAutomation.Workflow`'s `:go_live` would let them, the publisher role in its project or
  more. When not, the builder dulls the publish button and draws none of its publish entries, so an
  editor never fills a form that is refused; `locked/1` is what the dulled button says.
  """
  @spec may_publish?(map()) :: boolean()
  def may_publish?(%{stage: %{workflow: %Workflow{} = workflow}, actor: actor}),
    do: Ash.can?({workflow, :go_live}, actor, tenant: workflow.site_id)

  def may_publish?(%{stage: %{workflow: nil}}), do: false

  def may_publish?(%{id: id, actor: actor}) when is_binary(id) do
    case workflow(id, actor) do
      {:ok, workflow} -> Ash.can?({workflow, :go_live}, actor, tenant: workflow.site_id)
      {:error, _gone} -> false
    end
  end

  def may_publish?(_ctx), do: false

  @doc ~s(The stage's `locked`: what the dulled publish button says to an editor `may_publish?/1` refuses.)
  @spec locked(map()) :: String.t()
  def locked(_ctx), do: gettext("A project publisher publishes it.")

  @doc ~s(The stage's button: "Publish v3" while the draft differs from the live version, else "Published".)
  @spec label(map()) :: String.t()
  def label(ctx) do
    case stage(ctx) do
      %{changed?: false} -> gettext("Published")
      %{next: next} -> gettext("Publish v%{n}", n: next)
    end
  end

  @doc ~s(The version pill: "v3 draft · v2 live", "v2 live", or "Draft, never published".)
  @spec pill(map()) :: String.t()
  def pill(ctx) do
    case stage(ctx) do
      %{live: nil} ->
        gettext("Draft, never published")

      %{changed?: false, live: live} ->
        gettext("v%{live} live", live: live)

      %{next: next, live: live} ->
        gettext("v%{next} draft · v%{live} live", next: next, live: live)
    end
  end

  @doc """
  Where the workflow `ctx.id` stands: the live version's number (`nil` before the first
  publish), the number the next publish takes, and whether the draft differs from the live
  version: the draft is the live version while it builds to the very definition the version
  keeps. Two reads: the workflow with its live version, and its newest number.
  """
  @spec stage(map()) :: %{live: pos_integer() | nil, next: pos_integer(), changed?: boolean()}
  def stage(%{stage: %{live: _live, next: _next, changed?: _changed} = read}),
    do: Map.take(read, [:live, :next, :changed?])

  def stage(ctx), do: ctx |> read() |> Map.take([:live, :next, :changed?])

  @doc """
  The stage's one read (the kind's `stage read`): `stage/1`'s numbers and the workflow itself
  (`nil` when it cannot be read), which the builder hands the label, the pill, the look and
  `may_publish?/1` in their ctx under `stage`, so a save reads the workflow once for all of them.
  """
  @spec read(map()) :: %{
          live: pos_integer() | nil,
          next: pos_integer(),
          changed?: boolean(),
          workflow: Workflow.t() | nil
        }
  def read(%{id: id, actor: actor}) when is_binary(id) do
    case workflow(id, actor, [:live_version]) do
      {:ok, workflow} ->
        live = workflow.live_version

        %{
          live: live && live.number,
          next: newest(workflow) + 1,
          changed?: changed?(workflow, live),
          workflow: workflow
        }

      {:error, _gone} ->
        %{live: nil, next: 1, changed?: true, workflow: nil}
    end
  end

  def read(_ctx), do: %{live: nil, next: 1, changed?: true, workflow: nil}

  @doc "The workflow `id` as `actor` reads it, with `load`, in its own site; a refusal is a sentence."
  @spec workflow(String.t(), map(), list()) :: {:ok, Workflow.t()} | {:error, String.t()}
  def workflow(id, actor, load \\ []) do
    case Ash.get(Workflow, id, action: :read_any, actor: actor, load: load) do
      {:ok, workflow} -> {:ok, workflow}
      {:error, _refused} -> {:error, gettext("This workflow could not be read.")}
    end
  end

  defp newest(workflow) do
    Version
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.max(:number, tenant: workflow.site_id, authorize?: false)
    |> case do
      {:ok, number} when is_integer(number) -> number
      _none -> 0
    end
  end

  defp changed?(_workflow, nil), do: true

  defp changed?(workflow, %Version{definition: stored}) do
    case Draft.definition(workflow.draft, workflow.site_id) do
      {:ok, definition} -> MishkaAutomation.Workflow.Definition.dump(definition) != stored
      {:error, _problems} -> true
    end
  end
end

defmodule MishkaAutomation.Builder.PublishNote do
  @moduledoc """
  What the builder's stage asks before it publishes a workflow (#33, "Publish v{n}"): what
  changed, at most 160 characters. Saving it writes nothing: its `after_save` hands the note to
  the window that asked (`MishkaAutomationWeb.Builder.FormWindow.Publish`), which hands it to the
  builder, which runs its gates and `MishkaAutomation.Builder.Publishing.publish/3`.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits

  mishka_gervaz do
    form do
      identity do
        name :publish_note
      end

      source do
        actions do
          create :ask
          read :read
        end

        access :update, false
      end

      fields do
        field :note, :textarea do
          required true
          max_length 160

          ui do
            label fn -> dgettext("mishka_gervaz", "What changed") end
            placeholder fn -> dgettext("mishka_gervaz", "Adds the fix loop after the checks") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Shown in the Versions tab and on the runs of this version."
              )
            end
          end
        end
      end

      hooks do
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :ask do
      accept [:note]
      manual MishkaAutomation.Builder.PublishNote.Keep

      validate present(:note), message: dgettext_noop("mishka_gervaz", "Say what changed.")

      validate string_length(:note, max: 160),
        message: dgettext_noop("mishka_gervaz", "At most 160 characters.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :note, :string, public?: true
  end
end

defmodule MishkaAutomation.Builder.PublishNote.Keep do
  @moduledoc "The manual create of `MishkaAutomation.Builder.PublishNote`: the note back, nothing written."
  use Ash.Resource.ManualCreate

  @impl true
  def create(changeset, _opts, _context) do
    note = changeset |> Ash.Changeset.get_attribute(:note) |> String.trim()
    {:ok, struct(changeset.resource, id: Ash.UUID.generate(), note: note)}
  end
end

defmodule MishkaAutomation.Builder.RollBack do
  @moduledoc """
  "Roll back to {v}?" (#33): why, then the old version is published again as a new version and
  becomes the draft (`MishkaAutomation.Workflow`'s `:restore`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{Edits, Publishing}

  mishka_gervaz do
    form do
      identity do
        name :roll_back
      end

      source do
        actions do
          create :roll_back
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden
        field :version_id, :hidden

        field :reason, :text do
          required true
          max_length 500

          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end

            placeholder fn ->
              dgettext("mishka_gervaz", "The new prompt made drafts too short")
            end
          end
        end
      end

      hooks do
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :roll_back do
      accept [:workflow_id, :version_id, :reason]
      manual {Publishing, action: :restore}

      validate present([:version_id, :reason]),
        message: dgettext_noop("mishka_gervaz", "Say why you roll back.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :version_id, :uuid, public?: true
    attribute :reason, :string, public?: true
    attribute :number, :integer, public?: true
    attribute :draft, :map, public?: true
    attribute :said, :string, public?: true
  end
end
