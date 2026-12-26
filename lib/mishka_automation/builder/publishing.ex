# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Publishing do
  @moduledoc """
  The manual create of the builder's Roll back form (`MishkaAutomation.Builder.RollBack`): it
  reads the workflow as the actor and runs `:restore`, so every policy and rule stays the
  workflow's. The record it gives back names the version that is now live, and the draft's new
  stamp (`stamp`, the workflow's `draft_revision`) and `saved_at`, which the open builder takes.

  ## The builder's stage

  The workflow builder publishes through the builder's own stage
  (`MishkaCmsCore.Builder.Kind`'s `stage`): its button, its pill and its gates
  (`builder:publish:before`, `builder:publish:after`). The stage's window
  (`MishkaAutomationWeb.Builder.FormWindow.Publish`) asks what changed with
  `MishkaAutomation.Builder.PublishNote`, then the builder calls `publish/3` with it, which runs
  `:go_live` as the actor. `label/1` and `pill/1` are the stage's words, read from the workflow
  and its newest version: "Publish v3" while the draft differs from the live version, else
  "Published"; "v3 draft · v2 live", "v2 live", or "Draft, never published".

  The builder refuses a publish while the document has a finding that holds it (`holds?/1`: an
  `:error`, or a warning that says so), and counts the errors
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

  alias MishkaAutomation.Builder.{Unbuilt, WhatChanged}
  alias MishkaAutomation.Learning.Share
  alias MishkaAutomation.Resources.Calculations.VersionChanges
  alias MishkaAutomation.{Scope, Workflow}
  alias MishkaAutomation.Workflow.{Definition, Draft, Readable, ToDo}

  @impl true
  def create(changeset, opts, %{actor: actor}) do
    args = Map.merge(changeset.attributes, changeset.arguments)

    with {:ok, workflow} <-
           Ash.get(Workflow, args.workflow_id, action: :read_any, actor: actor),
         {:ok, done} <- run(opts[:action], workflow, args, actor),
         {:ok, done} <- Ash.load(done, [:live_version], actor: actor, tenant: workflow.site_id) do
      number = done.live_version && done.live_version.number

      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         workflow_id: done.id,
         number: number,
         draft: done.draft,
         stamp: done.draft_revision,
         saved_at: done.updated_at,
         said: said(opts[:action], number)
       })}
    end
  end

  defp run(:restore, workflow, args, actor),
    do:
      Scope.update(workflow, :restore, %{version_id: args.version_id, note: args[:reason]}, actor)

  defp said(:publish, number), do: gettext("v{$n} is live. New runs use it.", n: number)

  defp said(:restore, number),
    do: gettext("Rolled back: it is live again as v{$n}.", n: number)

  @doc """
  Publishes the workflow the builder has open (`ctx.id`) with what changed (`params["note"]`) and what
  the person decided about its examples (`unchecked`, `anyway`, `MishkaAutomation.Evals.Publish`), and
  whether the owner and the people who answer its cards are told (`tell`):
  `:go_live` as the actor, once its to-do list is done. The builder saved the draft first. A draft
  that is the live version still (`stage/1`'s `changed?`) makes no second version of the same.
  """
  @spec publish(map(), map(), map()) :: {:ok, %{said: String.t()}} | {:error, String.t()}
  def publish(_document, params, %{id: id, actor: actor}) when is_binary(id) do
    given = %{
      note: params["note"],
      unchecked: params["unchecked"] == true,
      anyway: params["anyway"],
      tell: params["tell"] == true
    }

    with {:ok, workflow} <- workflow(id, actor, [:to_do, :live_version]),
         :ok <- something_new(workflow),
         :ok <- done(workflow.to_do),
         {:ok, done} <- Scope.update(workflow, :go_live, given, actor),
         {:ok, done} <- Ash.load(done, [:live_version], actor: actor, tenant: workflow.site_id) do
      number = done.live_version.number

      :telemetry.execute(
        [:mishka_cms, :automation_builder, :published],
        %{number: number},
        %{workflow_id: id, how: :stage}
      )

      {:ok, %{said: said(:publish, number)}}
    else
      {:error, reason} when is_binary(reason) -> {:error, reason}
      {:error, error} -> {:error, MishkaAutomation.Workflow.States.message(error)}
    end
  end

  def publish(_document, _params, _ctx), do: {:error, gettext("This workflow could not be read.")}

  defp something_new(%{live_version: live} = workflow) do
    case changed?(workflow) do
      true -> :ok
      false -> {:error, same_as(live.number)}
    end
  end

  @doc "What is said where the draft is the live version `number` still."
  @spec same_as(pos_integer()) :: String.t()
  def same_as(number),
    do: gettext("The draft is the same as v{$n}: there is nothing to publish.", n: number)

  defp done(items) do
    case Enum.reject(items, & &1.done) do
      [] ->
        :ok

      open ->
        {:error,
         gettext(
           ".input {$count :number}\n.match $count\none {{Fix 1 thing first: {$things}.}}\n* {{Fix {$count} things first: {$things}.}}",
           things: Enum.map_join(open, ", ", &translated(&1.label)),
           count: length(open)
         )}
    end
  end

  @doc """
  Whether a finding of the Audit holds a publish: an error, or a warning that says so (`holds`):
  the first try in the sandbox, or a to-do item of the level `"warning"`, each a warning because
  an error would also stop the Preview.
  """
  @spec holds?(map()) :: boolean()
  def holds?(%{level: :error}), do: true
  def holds?(finding), do: finding[:holds] == true

  @doc """
  Whether `refused`, the answer to a press of Publish, only says again what `finding`, a finding
  that `holds?/1` the publish, says with its reason and its way out.
  """
  @spec says_again?(String.t(), map()) :: boolean()
  def says_again?(refused, %{rule: "sandbox"}),
    do: String.contains?(refused, translated(ToDo.sandbox_label()))

  def says_again?(refused, %{message: message} = finding),
    do:
      String.contains?(refused, String.trim_trailing(message, ".")) or
        (is_binary(finding[:to_do]) and String.contains?(refused, finding.to_do))

  @doc """
  The open to-do items of `draft` (`MishkaAutomation.Workflow.ToDo`) as the builder's findings
  (`MishkaAutomationWeb.Builder.Audit`), an `:error` or, for an item of the level `"warning"`, a
  warning that `holds?/1` a publish. Automation's own are read from the draft alone, with no query:
  every item but the draft's own problems (`steps`, `set_up`, already its findings) and the first
  try in the sandbox (a warning of the Audit). `ctx.id` and `ctx.site_id` name the workflow and its
  site for another extension's items.

  "Someone answers its cards" is one finding per step that asks a person and names no one
  (`MishkaAutomation.Workflow.ToDo.unanswered/1`), pinned on it (`:node`, which the Audit's row
  names), under "People", with the fix "Make me the answerer"; its row press puts the cursor in
  Who answers (`field`). Another extension's item is
  listed under its own `group` with its own `rule` (its key when it names none), once for each step
  it is pinned on (`places`), so a
  `builder:audit:fixes` plugin can offer a fix for it. It keeps the item's own words (`to_do`),
  which a refused publish names it by (`says_again?/2`).
  """
  @spec findings(map(), map()) :: [MishkaCmsCore.Builder.Kind.Document.problem()]
  def findings(draft, ctx) do
    %{
      id: ctx[:id],
      site_id: ctx[:site_id],
      draft: draft,
      draft_problems: [],
      tried_in_sandbox: true
    }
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
    found = %{
      rule: item.rule || item.key,
      level: if(item.level == "warning", do: :warning, else: :error),
      holds: true,
      group: translated(item.group || gettext_noop("Before you publish")),
      message: translated(item.label),
      detail: item.detail,
      to_do: translated(item.label),
      fixes: []
    }

    case item.places do
      [] -> [found]
      places -> Enum.map(places, &pinned(found, &1))
    end
  end

  # A place's own words over the item's, on its step.
  defp pinned(found, place) do
    %{
      node: place.node,
      field: place.field,
      message: place.message,
      detail: place.detail,
      suggestion: place.suggestion
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
    |> then(&Map.merge(found, &1))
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
  editor never fills a form that is refused; `locked/1` is what the dulled button says. Nobody
  publishes an archived workflow.
  """
  @spec may_publish?(map()) :: boolean()
  def may_publish?(%{stage: %{workflow: %Workflow{state: :archived}}}), do: false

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
  def locked(%{stage: %{workflow: %Workflow{state: :archived}}}),
    do: gettext("It is archived. Restore it on its page to publish it.")

  def locked(_ctx), do: gettext("A project publisher publishes it.")

  @doc ~s(The stage's button: "Publish v3" while the draft differs from the live version, else "Published".)
  @spec label(map()) :: String.t()
  def label(ctx) do
    case stage(ctx) do
      %{changed?: false} -> gettext("Published")
      %{next: next} -> gettext("Publish v{$n}", n: next)
    end
  end

  @doc ~s(The version pill: "v3 draft · v2 live", "v2 live", "Draft, never published", or "Archived".)
  @spec pill(map()) :: String.t()
  def pill(%{stage: %{workflow: %Workflow{state: :archived}}}), do: gettext("Archived")

  def pill(ctx) do
    case stage(ctx) do
      %{live: nil} ->
        gettext("Draft, never published")

      %{changed?: false, live: live} ->
        gettext("v{$live} live", live: live)

      %{next: next, live: live} ->
        gettext("v{$next} draft · v{$live} live", next: next, live: live)
    end
  end

  @doc """
  Where the workflow `ctx.id` stands: the live version's number (`nil` before the first
  publish), the number the next publish takes, and whether the draft differs from the live
  version: exactly when `changes/1` names something, so a stage never offers a version with nothing
  new in it, nor calls a draft published that has a change. Where the canvas draws things is no
  change, nor is the level: it is the workflow's own and changes without a publish. Two
  reads: the workflow with its live version, and its newest number.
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
    case workflow(id, actor, [:live_version, :candidate_version, :last_number]) do
      {:ok, workflow} ->
        live = workflow.live_version

        %{
          live: live && live.number,
          next: Share.next(workflow),
          changed?: changed?(workflow),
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

  @doc """
  What a publish of `workflow` (read with its `live_version`, as `read/1` hands it) changes, by
  name (`MishkaAutomation.Resources.Calculations.VersionChanges.named/2`): the draft built as the
  version would keep it, against the live version's definition in the shape of today
  (`MishkaAutomation.Workflow.Definition.today/1`), so an update of Automation changes no workflow;
  everything is new before the first publish. Its name and its sentence hold as they are saved, so
  after it they are no change. A draft that does not build is compared as it is
  stored, with the parts that leave out more than a default
  (`MishkaAutomation.Builder.Unbuilt`). No query.
  """
  @spec changes(Workflow.t() | nil) :: [%{kind: atom(), names: [String.t()]}]
  def changes(%Workflow{} = workflow) do
    case compared(workflow, :parts) do
      :same -> []
      {live, draft} -> VersionChanges.named(live, draft)
    end
  end

  def changes(_workflow), do: []

  @doc """
  `changes/1` with every part and field of it, its value on the live version and in the draft, as
  `actor` may read them. No query but for the names of what a changed field points at by id.
  """
  @spec changed_fields(Workflow.t(), map() | nil) :: [WhatChanged.change()]
  def changed_fields(%Workflow{} = workflow, actor \\ nil) do
    case compared(workflow, :values) do
      :same -> []
      {live, draft} -> told(live, draft, %{actor: actor, site_id: workflow.site_id})
    end
  end

  defp told(live, draft, reader),
    do: live |> VersionChanges.apart(draft) |> WhatChanged.told(reader)

  # The live version and the draft in one shape: two definitions, or two drafts when this one does not build.
  defp compared(workflow, depth) do
    stored = workflow.live_version && workflow.live_version.definition

    case definition(workflow) do
      {:ok, ^stored} -> :same
      {:ok, definition} -> steps_apart({today(stored), definition})
      :error -> workflow |> unbuilt(today(stored), depth) |> steps_apart()
    end
  end

  # Its name and its sentence are the workflow's own and hold as they are saved, so against a live
  # version they are no change that waits for a publish.
  defp steps_apart({nil, draft}), do: {nil, draft}
  defp steps_apart({live, draft}), do: {held_at_once(live), held_at_once(draft)}

  defp held_at_once(part), do: Map.delete(part, "meta")

  defp unbuilt(workflow, nil, _depth), do: {nil, Readable.of(workflow)}

  defp unbuilt(workflow, live, depth) do
    live = Draft.of(live)
    build = &definition(%{workflow | draft: &1})
    {live, workflow |> Readable.of() |> Unbuilt.settled(live, build, depth)}
  end

  defp today(nil), do: nil
  defp today(stored), do: Definition.today(stored)

  @doc """
  The mark of the version a publish of `workflow` would keep: two drafts with no change between them
  (`changes/1`) have the same one. No query.
  """
  @spec mark(Workflow.t()) :: non_neg_integer()
  def mark(%Workflow{} = workflow),
    do: workflow |> built() |> held_at_once() |> VersionChanges.mark()

  defp built(workflow) do
    case definition(workflow) do
      {:ok, definition} -> definition
      :error -> Readable.of(workflow)
    end
  end

  defp definition(workflow) do
    held = [step_retries: workflow.step_retries, run_mode: workflow.run_mode || :durable]

    case Draft.definition(workflow.draft, workflow.site_id, held) do
      {:ok, definition} -> {:ok, Definition.dump(definition)}
      {:error, _problems} -> :error
    end
  end

  @doc "Whether the draft of `workflow` differs from its live version: `changes/1` names something. No query."
  @spec changed?(Workflow.t()) :: boolean()
  def changed?(%Workflow{live_version: nil}), do: true
  def changed?(%Workflow{} = workflow), do: changes(workflow) != []
end
