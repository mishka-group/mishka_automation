# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.PictureFields do
  @moduledoc """
  The picture an AI step looks at, as a guarded_struct fragment of its `Settings`: `picture`, the id
  of a file of the site's media library or the `{{path}}` of one, sent before the prompt
  (`MishkaAutomation.AI.Picture`). Empty for a step that only reads words.
  """

  use Spark.Dsl.Fragment, of: GuardedStruct
  import GuardedStruct, only: [guardedstruct: 2]

  guardedstruct authorized_fields: true do
    field :picture, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=300])",
      doc:
        "A picture it looks at: the id of a file of the media library, most often a value of the run, as `{{input.id}}`."
  end
end
