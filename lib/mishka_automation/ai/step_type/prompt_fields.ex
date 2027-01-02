# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.PromptFields do
  @moduledoc """
  What an AI step that asks in its author's own words takes beside
  `MishkaAutomation.AI.StepType.CallFields`, as a guarded_struct fragment of its `Settings`:

    * `prompt`: what the step asks, its `{{path}}` placeholders filled from the run
      (`MishkaAutomation.StepType.Helpers.written/2`), sent last;
    * `notes`: what it reads before it asks: the approved lessons in its reach (`lessons`, on unless
      set to false) and the site's notes (`on`, off unless set): what it looks for (`about`, its placeholders filled; the start of the
      prompt when empty), the memories it narrows the workflow's to (`memory_ids`) and how many
      notes at most (`limit`, 1 to 10, 5 unless set). `given` is what the step pipeline's "Add notes
      and lessons" read for this call (`MishkaAutomation.Knowledge.StepNotes`), never saved: the
      request sends it after the prompt as data (`MishkaAutomation.AI.Prompt.messages/3`);
    * `keep`: whether its answer is kept as a note after it (`on`, off unless set), of this run or
      of its workflow (`scope`, `run` unless set), by the pipeline's "Write memory".
  """

  use Spark.Dsl.Fragment, of: GuardedStruct
  import GuardedStruct, only: [guardedstruct: 2]

  guardedstruct authorized_fields: true do
    field :prompt, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=100000)",
      doc: "What the step asks, its `{{path}}` placeholders filled from the run."

    sub_field :notes, struct(), authorized_fields: true do
      field :on, boolean(),
        default: false,
        derives: "validate(boolean)",
        doc: "Whether it reads the notes that fit before it asks."

      field :lessons, boolean(),
        default: true,
        derives: "validate(boolean)",
        doc: "Whether it reads the approved lessons in its reach before it asks."

      field :about, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=500])",
        doc: "What it looks for; the start of its prompt when empty."

      field :memory_ids, list(String.t()),
        default: [],
        derives: "sanitize(uniq) validate(list, max_len=50, each=[uuid])",
        doc: "The memories it narrows the workflow's to; none: every one the workflow reads."

      field :limit, integer(),
        default: 5,
        derives: "validate(integer, min_len=1, max_len=10)",
        doc: "The most notes it is given."

      sub_field :given, struct(), authorized_fields: true do
        sub_field :lessons, list(struct()), structs: true, authorized_fields: true do
          field :title, String.t(), derives: "validate(optional=[string])"
          field :text, String.t(), derives: "validate(optional=[string])"
          field :from, String.t(), derives: "validate(optional=[string])"
          field :note_id, String.t(), derives: "validate(optional=[string])"
          field :version, integer(), derives: "validate(optional=[integer])"
        end

        sub_field :notes, list(struct()), structs: true, authorized_fields: true do
          field :title, String.t(), derives: "validate(optional=[string])"
          field :text, String.t(), derives: "validate(optional=[string])"
          field :from, String.t(), derives: "validate(optional=[string])"
          field :note_id, String.t(), derives: "validate(optional=[string])"
          field :version, integer(), derives: "validate(optional=[integer])"
          field :from_outside, boolean(), derives: "validate(optional=[boolean])"
          field :date, String.t(), derives: "validate(optional=[string])"
        end
      end
    end

    sub_field :keep, struct(), authorized_fields: true do
      field :on, boolean(),
        default: false,
        derives: "validate(boolean)",
        doc: "Whether its answer is kept as a note."

      field :scope, String.t(),
        default: "run",
        derives: "sanitize(trim, downcase) validate(enum=String[run::workflow])",
        doc: "Who the note is for: this run, or its workflow."
    end
  end
end
