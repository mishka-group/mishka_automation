# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PublishNote do
  @moduledoc """
  What the builder's stage asks before it publishes a workflow (#33, "Publish v{n}"): what
  changed, at most 160 characters, and whether the owner and the people who answer its cards are told
  (`MishkaAutomation.Workflow.PublishNotice`). Saving it writes nothing: its `after_save` hands both to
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

            extra fn state -> %{writer: state.defaults[:writer]} end
          end
        end

        field :tell, :toggle do
          default true

          ui do
            label fn ->
              dgettext("mishka_gervaz", "Tell the owner and the people who answer its cards")
            end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "In the bell of the admin, with the version and this note."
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
      accept [:note, :tell]
      manual MishkaAutomation.Builder.PublishNote.Keep

      validate present(:note), message: dgettext_noop("mishka_gervaz", "Say what changed.")

      validate string_length(:note, max: 160),
        message: dgettext_noop("mishka_gervaz", "At most 160 characters.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :note, :string, public?: true
    attribute :tell, :boolean, public?: true, default: true
  end
end

defmodule MishkaAutomation.Builder.PublishNote.Keep do
  @moduledoc "The manual create of `MishkaAutomation.Builder.PublishNote`: what was given back, nothing written."
  use Ash.Resource.ManualCreate

  @impl true
  def create(changeset, _opts, _context) do
    note = changeset |> Ash.Changeset.get_attribute(:note) |> String.trim()
    tell = Ash.Changeset.get_attribute(changeset, :tell)
    {:ok, struct(changeset.resource, id: Ash.UUID.generate(), note: note, tell: tell)}
  end
end

defmodule MishkaAutomation.Builder.PublishNote.Writer do
  @moduledoc """
  The note of a publish written by a model (`MishkaAutomation.ChangeNote`): what it is told of the workflow.

  It reads what the window lists, the live version against the draft
  (`MishkaAutomation.Builder.Publishing.changed_fields/2`), each part with its short texts before and now.
  A value under a name that reads like a secret is named, never told, and so is one written for the machine
  (`MishkaAutomation.Builder.WhatChanged.code?/1`): a model quotes what it reads, and nobody reads
  `30 14 * * *`. A start is told by when it starts, "Every day at 14:30". A workflow that was never published
  is told by its own description, what starts it and its steps. Only a person who may publish the
  workflow gets a note, and a draft with nothing new in it asks no model.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{Publishing, WhatChanged}
  alias MishkaAutomation.{ChangeNote, Plugins}
  alias MishkaAutomation.Engine.Lines

  @doc "The note of what a publish of the workflow `id` changes, by `model_id` or the site's own model for it."
  @spec write(String.t(), map(), String.t() | nil) :: {:ok, String.t()} | {:error, String.t()}
  def write(id, actor, model_id \\ nil) do
    with {:ok, workflow} <- Publishing.workflow(id, actor, [:live_version]),
         :ok <- may(workflow, actor),
         {:ok, changes} <- changes(workflow, actor) do
      ChangeNote.write(%{
        site_id: workflow.site_id,
        actor: actor,
        of: "a workflow",
        first?: is_nil(workflow.live_version),
        changes: changes,
        model_id: model_id
      })
    end
  end

  defp may(workflow, actor) do
    ctx = %{stage: %{workflow: workflow}, actor: actor}

    case Publishing.may_publish?(ctx) do
      true -> :ok
      false -> {:error, Publishing.locked(ctx)}
    end
  end

  defp changes(%{live_version: nil} = workflow, _actor), do: {:ok, about(workflow)}

  defp changes(%{live_version: live} = workflow, actor) do
    case Publishing.changed_fields(workflow, actor) do
      [] -> {:error, Publishing.same_as(live.number)}
      changes -> {:ok, Enum.flat_map(changes, &lines/1)}
    end
  end

  @doc """
  One part that differs, as lines the model reads: its heading, then each field before and now, in words a
  person would use. A start that became one of another kind, or that starts at another time, says that alone
  of what its title says.
  """
  @spec lines(WhatChanged.change()) :: [String.t()]
  def lines(%{starts: starts} = change) do
    title = WhatChanged.title(%{change | name: starts.now || starts.before})
    [title | started(change)]
  end

  def lines(%{fields: fields} = change),
    do: [WhatChanged.title(change) | Enum.map(fields, &field/1)]

  defp started(%{how: :changed, fields: fields, starts: %{before: same, now: same}}),
    do: Enum.map(fields, &field/1)

  defp started(%{how: :changed, fields: fields, starts: starts}) do
    beside = if(starts.one_type?, do: Enum.reject(fields, &coded?/1), else: [])
    ["- Starts: before: #{starts.before} | now: #{starts.now}" | Enum.map(beside, &field/1)]
  end

  defp started(_added_or_removed), do: []

  defp field(%{hidden?: true, label: label}), do: "- #{label}: changed, and its value is hidden"

  defp field(%{label: label, before: before, now: now} = field) do
    case coded?(field) do
      true -> "- #{label}: changed"
      false -> "- #{label}: before: #{before || "nothing"} | now: #{now || "nothing"}"
    end
  end

  defp coded?(%{before: before, now: now}),
    do: WhatChanged.code?(before) or WhatChanged.code?(now)

  # Nothing stands before the first version, so it is told by what it is.
  defp about(%{draft: draft}) do
    said = Lines.received_text(get_in(draft, ["meta", "description"]) || "")

    starts =
      for trigger <- draft["triggers"] || [],
          do: "Starts: #{WhatChanged.start_words(trigger)}"

    steps =
      for step <- draft["steps"] || [], do: "Step: #{step["name"] || step["id"]}#{type(step)}"

    if(said == "", do: [], else: ["What it says of itself: #{said}"]) ++ starts ++ steps
  end

  defp type(%{"type" => type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> " (#{module.info().label})"
      :error -> ""
    end
  end

  defp type(_step), do: ""
end
